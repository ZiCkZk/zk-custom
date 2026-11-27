#Requires -Version 5.1
# 90-DeepClean.ps1 - Diagnóstico de almacenamiento, limpieza profunda granular y reinicio de fábrica de ZK-Custom.
# Cero daños al sistema: únicamente opera dentro del directorio de ZK-Custom y usa Restore.ps1 para revertir HKCU/Windhawk.

function Get-ZKFolderStats {
    param([string]$Path, [string[]]$ExcludeDirs = @())
    $bytes = 0L; $count = 0
    if ($Path -and (Test-Path -LiteralPath $Path)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $Path -Recurse -File -ErrorAction SilentlyContinue)) {
            $skip = $false
            foreach ($ex in $ExcludeDirs) {
                if ($ex -and $f.FullName -like "$ex*") { $skip = $true; break }
            }
            if ($skip) { continue }
            $bytes += $f.Length; $count++
        }
    }
    [pscustomobject]@{
        Bytes = $bytes
        MB    = [Math]::Round($bytes / 1MB, 2)
        Count = $count
    }
}

function Get-ZKDeepCleanReport {
    <# Calcula en tiempo real tamaño (MB) y cantidad de elementos de caché, temas nunca usados,
       recursos importados huérfanos y copias de seguridad antiguas. #>
    param([Parameter(Mandatory)][string]$Root)

    $cfgPath = Join-Path $Root 'config.json'
    $cfgRaw = if (Test-Path -LiteralPath $cfgPath) { Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue } else { '' }
    $cfgObj = $null
    try { if ($cfgRaw) { $cfgObj = $cfgRaw | ConvertFrom-Json } } catch { }

    # 1. Caché y descargas temporales
    $cacheDir = Join-Path $Root 'cache'
    $cacheStats = Get-ZKFolderStats -Path $cacheDir

    # 2. Temas generados nunca usados (profiles\custom-themes\ que no son favoritos ni el tema activo en config.json)
    $customThemesDir = Join-Path $Root 'profiles\custom-themes'
    $activeThemeId = if ($cfgObj -and $cfgObj.wizard -and $cfgObj.wizard.selections) { [string]$cfgObj.wizard.selections.themes } else { '' }
    $unusedThemeFiles = New-Object System.Collections.Generic.List[string]
    $unusedThemeBytes = 0L
    if (Test-Path -LiteralPath $customThemesDir) {
        foreach ($tf in @(Get-ChildItem -LiteralPath $customThemesDir -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
            if ($tf.Name -eq 'manifest.json') { continue }
            $isUsed = $false
            try {
                $td = Get-Content -LiteralPath $tf.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($td.favorite -eq $true -or ($activeThemeId -and $td.id -eq $activeThemeId)) { $isUsed = $true }
            } catch { }
            if (-not $isUsed) {
                $unusedThemeFiles.Add($tf.FullName)
                $unusedThemeBytes += $tf.Length
            }
        }
    }

    # 3. Recursos importados no utilizados (assets\imported\ + entradas huérfanas en imported-catalog.json)
    $impAssetsDir = Join-Path $Root 'assets\imported'
    $unusedAssetFiles = New-Object System.Collections.Generic.List[string]
    $unusedAssetBytes = 0L
    if (Test-Path -LiteralPath $impAssetsDir) {
        foreach ($af in @(Get-ChildItem -LiteralPath $impAssetsDir -Recurse -File -ErrorAction SilentlyContinue)) {
            $relFwd = $af.FullName.Substring($Root.Length).TrimStart('\') -replace '\\', '/'
            if (-not $cfgRaw -or ($cfgRaw -notmatch [regex]::Escape($af.Name) -and $cfgRaw -notmatch [regex]::Escape($relFwd))) {
                $unusedAssetFiles.Add($af.FullName)
                $unusedAssetBytes += $af.Length
            }
        }
    }
    $impJsonPath = Join-Path $Root 'catalog\generated\imported-catalog.json'
    $orphanCatalogEntries = 0
    if (Test-Path -LiteralPath $impJsonPath) {
        try {
            $impData = Get-Content -LiteralPath $impJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $secHost = if ($impData.PSObject.Properties['sections'] -and $impData.sections) { $impData.sections } else { $impData }
            foreach ($prop in $secHost.PSObject.Properties) {
                if ($prop.Name -in '_meta','version','lastAutoRun','themeCursor') { continue }
                foreach ($it in @($prop.Value)) {
                    if ($it -and $it.id -and (-not $cfgRaw -or $cfgRaw -notmatch [regex]::Escape([string]$it.id))) {
                        $orphanCatalogEntries++
                    }
                }
            }
        } catch { }
    }

    # 4. Copias de seguridad antiguas (backups\)
    $backupsDir = Join-Path $Root 'backups'
    $allBackups = @(Get-ChildItem -LiteralPath $backupsDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    $oldBackups = if ($allBackups.Count -gt 1) { @($allBackups | Select-Object -Skip 1) } else { @() }
    $oldBakBytes = 0L; $allBakBytes = 0L
    foreach ($b in $allBackups) {
        $bs = Get-ZKFolderStats -Path $b.FullName
        $allBakBytes += $bs.Bytes
        if ($oldBackups -contains $b) { $oldBakBytes += $bs.Bytes }
    }

    $totalReclaimable = $cacheStats.Bytes + $unusedThemeBytes + $unusedAssetBytes + $oldBakBytes
    [pscustomobject]@{
        Cache = [pscustomobject]@{
            MB    = $cacheStats.MB
            Bytes = $cacheStats.Bytes
            Count = $cacheStats.Count
        }
        UnusedThemes = [pscustomobject]@{
            MB    = [Math]::Round($unusedThemeBytes / 1MB, 2)
            Bytes = $unusedThemeBytes
            Count = $unusedThemeFiles.Count
            Files = $unusedThemeFiles.ToArray()
        }
        UnusedImports = [pscustomobject]@{
            MB            = [Math]::Round($unusedAssetBytes / 1MB, 2)
            Bytes         = $unusedAssetBytes
            FileCount     = $unusedAssetFiles.Count
            OrphanEntries = $orphanCatalogEntries
            Count         = $unusedAssetFiles.Count + $orphanCatalogEntries
            Files         = $unusedAssetFiles.ToArray()
        }
        Backups = [pscustomobject]@{
            TotalCount = $allBackups.Count
            OldCount   = $oldBackups.Count
            TotalMB    = [Math]::Round($allBakBytes / 1MB, 2)
            OldMB      = [Math]::Round($oldBakBytes / 1MB, 2)
            OldDirs    = @($oldBackups | ForEach-Object { $_.FullName })
            AllDirs    = @($allBackups | ForEach-Object { $_.FullName })
            LatestDir  = if ($allBackups.Count -gt 0) { $allBackups[0].FullName } else { $null }
        }
        TotalReclaimableMB = [Math]::Round($totalReclaimable / 1MB, 2)
    }
}

function Invoke-ZKDeepClean {
    <# Ejecuta la limpieza granular o total. Con -DryRun simula sin borrar archivos reales. #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [ValidateSet('Cache','UnusedThemes','UnusedImports','OldBackups','AllBackups','Total')]
        [string]$Target = 'Total',
        [switch]$DryRun
    )
    $rep = Get-ZKDeepCleanReport -Root $Root
    $freedBytes = 0L; $removedItems = 0; $actions = New-Object System.Collections.Generic.List[string]

    $doCache   = $Target -in 'Cache', 'Total'
    $doThemes  = $Target -in 'UnusedThemes', 'Total'
    $doImports = $Target -in 'UnusedImports', 'Total'
    $doOldBak  = $Target -in 'OldBackups', 'Total'
    $doAllBak  = $Target -eq 'AllBackups'

    if ($doCache) {
        $cacheDir = Join-Path $Root 'cache'
        $freedBytes += $rep.Cache.Bytes; $removedItems += $rep.Cache.Count
        if (-not $DryRun -and (Test-Path -LiteralPath $cacheDir)) {
            Get-ChildItem -LiteralPath $cacheDir -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        }
        $actions.Add("Caché y temporales: $($rep.Cache.Count) archivo(s) ($($rep.Cache.MB) MB)")
    }

    if ($doThemes) {
        $freedBytes += $rep.UnusedThemes.Bytes; $removedItems += $rep.UnusedThemes.Count
        if (-not $DryRun) {
            foreach ($f in @($rep.UnusedThemes.Files)) {
                Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
            }
            $mfPath = Join-Path $Root 'profiles\custom-themes\manifest.json'
            if (Test-Path -LiteralPath $mfPath) {
                try {
                    $mf = Get-Content -LiteralPath $mfPath -Raw -Encoding UTF8 | ConvertFrom-Json
                    $kept = @($mf.themes | Where-Object { $_.file -and (Test-Path (Join-Path (Split-Path $mfPath) $_.file)) })
                    $mf.themes = $kept
                    [IO.File]::WriteAllText($mfPath, (ConvertTo-Json $mf -Depth 8), (New-Object Text.UTF8Encoding($false)))
                } catch { }
            }
        }
        $actions.Add("Temas generados nunca usados: $($rep.UnusedThemes.Count) tema(s) ($($rep.UnusedThemes.MB) MB)")
    }

    if ($doImports) {
        $freedBytes += $rep.UnusedImports.Bytes; $removedItems += $rep.UnusedImports.Count
        if (-not $DryRun) {
            foreach ($f in @($rep.UnusedImports.Files)) {
                Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
            }
            $impJsonPath = Join-Path $Root 'catalog\generated\imported-catalog.json'
            $cfgPath = Join-Path $Root 'config.json'
            $cfgRaw = if (Test-Path -LiteralPath $cfgPath) { Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 -ErrorAction SilentlyContinue } else { '' }
            if (Test-Path -LiteralPath $impJsonPath) {
                try {
                    $impData = Get-Content -LiteralPath $impJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
                    $cleanObj = [ordered]@{}
                    foreach ($prop in $impData.PSObject.Properties) {
                        if ($prop.Name -eq '_meta') { $cleanObj['_meta'] = $prop.Value; continue }
                        $keptItems = @($prop.Value | Where-Object { $_ -and $_.id -and $cfgRaw -and ($cfgRaw -match [regex]::Escape([string]$_.id)) })
                        $cleanObj[$prop.Name] = $keptItems
                    }
                    [IO.File]::WriteAllText($impJsonPath, (ConvertTo-Json $cleanObj -Depth 10), (New-Object Text.UTF8Encoding($false)))
                } catch { }
            }
        }
        $actions.Add("Recursos importados no usados: $($rep.UnusedImports.FileCount) archivo(s) + $($rep.UnusedImports.OrphanEntries) entrada(s) huérfana(s)")
    }

    if ($doOldBak -or $doAllBak) {
        $dirs = if ($doAllBak) { @($rep.Backups.AllDirs) } else { @($rep.Backups.OldDirs) }
        $mb   = if ($doAllBak) { $rep.Backups.TotalMB } else { $rep.Backups.OldMB }
        $removedItems += $dirs.Count
        $freedBytes += [long]($mb * 1MB)
        if (-not $DryRun) {
            foreach ($d in $dirs) { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }
        }
        $lbl = if ($doAllBak) { 'Todas las copias de seguridad' } else { 'Copias de seguridad antiguas' }
        $actions.Add("${lbl}: $($dirs.Count) carpeta(s) ($mb MB)")
    }

    [pscustomobject]@{
        Target       = $Target
        DryRun       = [bool]$DryRun
        RemovedCount = $removedItems
        FreedMB      = [Math]::Round($freedBytes / 1MB, 2)
        Actions      = $actions.ToArray()
    }
}

function Invoke-ZKFactoryReset {
    <# Reinicia ZK-Custom de fábrica: ejecuta Restore.ps1 si hay cambios aplicados, elimina config.json,
       vacía cache\, backups\, assets\imported\ y profiles\custom-themes\ (respetando catalog\static\themes.json)
       y regenera el catálogo limpio de fábrica. Con -DryRun simula el flujo completo sin modificar nada. #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [switch]$DryRun,
        [switch]$Relaunch
    )
    $steps = New-Object System.Collections.Generic.List[string]
    $rep = Get-ZKDeepCleanReport -Root $Root

    # 1. Revertir cambios aplicados en Windows con Restore.ps1 si hay respaldos
    $restoreScript = Join-Path $Root 'Restore.ps1'
    if ($rep.Backups.LatestDir -and (Test-Path -LiteralPath $restoreScript)) {
        if ($DryRun) {
            $steps.Add("[DryRun] Ejecutaría Restore.ps1 -BackupDir `"$($rep.Backups.LatestDir)`"")
        } else {
            try {
                & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $restoreScript -BackupDir $rep.Backups.LatestDir | Out-Null
                $steps.Add("Restore.ps1 ejecutado desde $($rep.Backups.LatestDir)")
            } catch {
                $steps.Add("Aviso Restore.ps1: $($_.Exception.Message)")
            }
        }
    } else {
        $steps.Add('Sin cambios previos aplicados en Windows (Restore.ps1 omitido)')
    }

    # 2. Eliminar config.json y vaciar cache\, backups\, assets\imported\, profiles\custom-themes\
    $cfgPath = Join-Path $Root 'config.json'
    $dirsToEmpty = @(
        (Join-Path $Root 'cache'),
        (Join-Path $Root 'backups'),
        (Join-Path $Root 'assets\imported'),
        (Join-Path $Root 'profiles\custom-themes')
    )
    if ($DryRun) {
        $steps.Add('[DryRun] Eliminaría config.json y vaciaría cache\, backups\, assets\imported\ y profiles\custom-themes\ (preservando catalog\static\themes.json)')
    } else {
        if (Test-Path -LiteralPath $cfgPath) { Remove-Item -LiteralPath $cfgPath -Force -ErrorAction SilentlyContinue }
        foreach ($d in $dirsToEmpty) {
            if (Test-Path -LiteralPath $d) {
                Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        $impJson = Join-Path $Root 'catalog\generated\imported-catalog.json'
        if (Test-Path -LiteralPath $impJson) { Remove-Item -LiteralPath $impJson -Force -ErrorAction SilentlyContinue }
        # Recrear config.json limpio de fábrica para que Wizard.ps1 abra sin errores
        $cleanCfg = [ordered]@{
            meta        = [ordered]@{ name = 'ZK-Custom'; version = (Get-Date -Format 'yyyy.MM.dd') }
            modules     = [ordered]@{ Theme = $false; Tweaks = $false; Taskbar = $false; Windhawk = $false; Cursors = $false; Fonts = $false; Wallpaper = $false; Terminal = $false; Animated = $false; DayNight = $false; Folders = $false; BatteryMonitor = $false; Sounds = $false }
            wizard      = [ordered]@{ selections = [ordered]@{}; options = [ordered]@{} }
            windhawk    = [ordered]@{ mods = @() }
            taskbar     = [ordered]@{ alignment = 'center'; hideSearch = $false; hideTaskView = $false; hideWidgets = $false }
            terminal    = [ordered]@{}
            wallpaper   = [ordered]@{}
            theme       = [ordered]@{}
            tweaks      = [ordered]@{}
            animated    = [ordered]@{}
            battery     = [ordered]@{}
            performance = [ordered]@{}
        }
        [IO.File]::WriteAllText($cfgPath, (ConvertTo-Json $cleanCfg -Depth 10), (New-Object Text.UTF8Encoding($false)))
        $steps.Add('config.json regenerado de fábrica y carpetas temporales/importadas vaciadas (catalog\static\themes.json intacto)')
    }

    # 3. Regenerar catálogo limpio de fábrica
    $buildScript = Join-Path $Root 'catalog\Build-Catalog.ps1'
    if ($DryRun) {
        $steps.Add('[DryRun] Regeneraría catálogo limpio de fábrica con Build-Catalog.ps1 -IndexOnly')
    } elseif (Test-Path -LiteralPath $buildScript) {
        try {
            & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File $buildScript -IndexOnly | Out-Null
            $steps.Add('Catálogo limpio de fábrica regenerado')
        } catch {
            $steps.Add("Aviso Build-Catalog: $($_.Exception.Message)")
        }
    }

    # 4. Relanzar Wizard.ps1 si se solicitó
    if ($Relaunch -and -not $DryRun) {
        $wiz = Join-Path $Root 'Wizard.ps1'
        if (Test-Path -LiteralPath $wiz) {
            Start-Process powershell.exe -ArgumentList @('-NoProfile','-STA','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File',"`"$wiz`"")
            $steps.Add('Wizard.ps1 relanzado')
        }
    }

    [pscustomobject]@{
        DryRun                = [bool]$DryRun
        ThemesJsonPreserved   = (Test-Path -LiteralPath (Join-Path $Root 'catalog\static\themes.json'))
        Steps                 = $steps.ToArray()
    }
}
