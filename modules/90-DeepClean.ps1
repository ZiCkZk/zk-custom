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

function Test-ZKRestorableBackupDir {
    <# $true si la carpeta de backups\ tiene algo que Restore.ps1 pueda deshacer (mismos marcadores que Restore.ps1). #>
    param([string]$Dir)
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir)) { return $false }
    foreach ($m in '*.reg', 'missing-keys.txt', 'windhawk-before.zip', 'windhawk-added-mods.txt', 'created-files.txt',
                   'notepadpp-config.xml', 'folders-before.json', 'animated-set.txt', 'daynight-task.txt', 'battery-task.txt') {
        if (Get-ChildItem -LiteralPath $Dir -Filter $m -File -ErrorAction SilentlyContinue | Select-Object -First 1) { return $true }
    }
    $false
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
        # «En uso» = lo nombra config.json O alguna tarjeta del catálogo (paquetes de VSThemes importados que aún no has elegido)
        $refRaw = $cfgRaw
        foreach ($ix in 'catalog\generated\vsthemes-index.json', 'catalog\generated\imported-catalog.json') { $ixp = Join-Path $Root $ix; if (Test-Path -LiteralPath $ixp) { $refRaw += "`n" + (Get-Content -LiteralPath $ixp -Raw -Encoding UTF8 -ErrorAction SilentlyContinue) } }
        $cfgNorm = if ($refRaw) { ($refRaw -replace '\\\\', '/' -replace '\\', '/').ToLowerInvariant() } else { '' }
        foreach ($af in @(Get-ChildItem -LiteralPath $impAssetsDir -Recurse -File -ErrorAction SilentlyContinue)) {
            $relFwd = $af.FullName.Substring($Root.Length).TrimStart('\') -replace '\\', '/'
            # En uso si config.json nombra el archivo o CUALQUIER carpeta que lo contiene (packs de cursores por localDir,
            # DLL de iconos por ruta absoluta, etc.)
            $inUse = $false
            if ($cfgNorm) {
                if ($cfgNorm.Contains($af.Name.ToLowerInvariant())) { $inUse = $true }
                else {
                    $relDir = ($relFwd -replace '/[^/]+$', '').ToLowerInvariant()
                    # Solo carpetas de pack (assets/imported/<tipo>/<pack>...): la de tipo marcaria en uso todos los packs
                    while ($relDir -and @($relDir -split '/').Count -ge 4) {
                        if ($cfgNorm.Contains($relDir + '"') -or $cfgNorm.Contains($relDir + '/')) { $inUse = $true; break }
                        $relDir = $relDir -replace '/?[^/]+$', ''
                    }
                }
            }
            if (-not $inUse) {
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
    # Se conserva la copia RESTAURABLE mas reciente (una carpeta de simulacion con solo install.log no cuenta)
    $restorableBackups = @($allBackups | Where-Object { Test-ZKRestorableBackupDir $_.FullName })
    $keepBackup = if ($restorableBackups.Count) { $restorableBackups[0] } else { $null }
    $oldBackups = @($allBackups | Where-Object { -not $keepBackup -or $_.FullName -ne $keepBackup.FullName })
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
            LatestDir  = if ($keepBackup) { $keepBackup.FullName } else { $null }
            RestorableCount = $restorableBackups.Count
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
                    $keepUsed = { param($items) @(@($items) | Where-Object { $_ -and $_.id -and $cfgRaw -and ($cfgRaw -match [regex]::Escape([string]$_.id)) }) }
                    $cleanObj = [ordered]@{}
                    if ($impData.PSObject.Properties['sections']) {
                        # Esquema actual: { version, lastAutoRun, themeCursor, sections: { <seccion>: [items] } }
                        # Los metadatos se conservan tal cual; solo se filtran las listas de cada seccion.
                        foreach ($prop in $impData.PSObject.Properties) { if ($prop.Name -ne 'sections') { $cleanObj[$prop.Name] = $prop.Value } }
                        $secs = [ordered]@{}
                        if ($impData.sections) { foreach ($sp in $impData.sections.PSObject.Properties) { $secs[$sp.Name] = & $keepUsed $sp.Value } }
                        $cleanObj['sections'] = $secs
                    } else {
                        # Esquema antiguo: secciones en la raiz
                        foreach ($prop in $impData.PSObject.Properties) {
                            if ($prop.Name -in '_meta', 'version', 'lastAutoRun', 'themeCursor') { $cleanObj[$prop.Name] = $prop.Value; continue }
                            $cleanObj[$prop.Name] = & $keepUsed $prop.Value
                        }
                    }
                    [IO.File]::WriteAllText($impJsonPath, (ConvertTo-Json $cleanObj -Depth 12), (New-Object Text.UTF8Encoding($false)))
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

    # 1. Revertir TODAS las aplicaciones en Windows (de la mas nueva a la mas antigua) con Restore.ps1 -All.
    #    Si la restauracion falla, se aborta: borrar backups\ sin haber revertido dejaria los cambios sin vuelta atras.
    $restoreScript = Join-Path $Root 'Restore.ps1'
    if ($rep.Backups.RestorableCount -gt 0 -and (Test-Path -LiteralPath $restoreScript)) {
        if ($DryRun) {
            $steps.Add("[DryRun] Ejecutaría Restore.ps1 -All -Force ($($rep.Backups.RestorableCount) copia(s) restaurable(s))")
        } else {
            $restoreCode = 1
            try {
                & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $restoreScript -All -Force | Out-Null
                $restoreCode = $LASTEXITCODE
            } catch { $steps.Add("Aviso Restore.ps1: $($_.Exception.Message)") }
            if ($restoreCode -ne 0) {
                $steps.Add("Restore.ps1 terminó con código $($restoreCode): reinicio de fábrica cancelado, backups\ y config.json se conservan intactos")
                return [pscustomobject]@{
                    DryRun              = $false
                    Aborted             = $true
                    ThemesJsonPreserved = (Test-Path -LiteralPath (Join-Path $Root 'catalog\static\themes.json'))
                    Steps               = $steps.ToArray()
                }
            }
            $steps.Add("Restore.ps1 -All ejecutado ($($rep.Backups.RestorableCount) copia(s) revertidas)")
        }
    } else {
        $steps.Add('Sin cambios previos aplicados en Windows (Restore.ps1 omitido)')
    }

    # 1b. Procesos y tareas de ZK-Custom que pudieran quedar huérfanos (por ejemplo, un monitor de batería relanzado a
    #     mano después de aplicar): de fábrica no queda nada en segundo plano
    if (-not $DryRun) {
        Get-Process -Name 'ZK-BatteryBar' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        foreach ($tn in 'ZK-Custom Bateria inalambrica', 'ZK-Custom-UpdateGuard') {
            if (Get-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue) { try { Unregister-ScheduledTask -TaskName $tn -Confirm:$false -ErrorAction Stop; $steps.Add("Tarea '$tn' quitada") } catch { } }
        }
    } else { $steps.Add('[DryRun] Detendría ZK-BatteryBar y quitaría sus tareas programadas') }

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
            meta        = [ordered]@{ name = 'Por defecto'; version = '1.0'; minBuild = 22000 }
            palette     = [ordered]@{ base = '#1A1B26'; surface = '#24283B'; primary = '#7AA2F7'; secondary = '#BB9AF7'; highlight = '#7DCFFF'; text = '#C0CAF5' }
            modules     = [ordered]@{ Theme = $false; Tweaks = $false; Taskbar = $false; Windhawk = $false; Cursors = $false; Fonts = $false; Wallpaper = $false; Terminal = $false; Animated = $false; DayNight = $false; Folders = $false; BatteryMonitor = $false; Sounds = $false }
            wizard      = [ordered]@{ selections = [ordered]@{}; options = [ordered]@{} }
            windhawk    = [ordered]@{ mods = @(); files = @() }
            taskbar     = [ordered]@{ alignment = 'center'; hideSearch = $false; hideTaskView = $false; hideWidgets = $false }
            terminal    = [ordered]@{ font = 'Cascadia Mono'; fontSize = 11; opacity = 92 }
            wallpaper   = [ordered]@{ file = $null; url = $null; style = 'Fill'; lockScreen = $false }
            theme       = [ordered]@{ darkMode = $true; transparency = $true }
            tweaks      = [ordered]@{}
            animated    = [ordered]@{ style = 'none' }
            battery     = [ordered]@{ enabled = $false; style = 'compact' }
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
        Aborted               = $false
        ThemesJsonPreserved   = (Test-Path -LiteralPath (Join-Path $Root 'catalog\static\themes.json'))
        Steps                 = $steps.ToArray()
    }
}
