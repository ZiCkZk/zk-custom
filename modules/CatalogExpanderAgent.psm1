# CatalogExpanderAgent.psm1 - Agente Ampliador de Catálogo (Automático + Bajo Demanda) para ZK-Custom.
# Incorpora nuevas opciones reales y persistentes en catalog\generated\imported-catalog.json y caché local en assets\imported\.
# Reglas estrictas:
#  - Nunca bloquea la interfaz WPF (ejecución en Runspace en segundo plano).
#  - Respeta Bajos recursos (desactiva el sondeo automático al iniciar).
#  - Respeta caché de 24 h de GitHub y solo descarga imágenes/packs verificados (jamás ejecuta .exe).

$script:PriorityThemes = @(
    [ordered]@{ Key = 'gaming-hud';    Name = 'Gaming HUD';         Query = 'valorant cyberpunk sci-fi hud neon dark' }
    [ordered]@{ Key = 'anime';         Name = 'Anime';              Query = 'anime render stylized dark neon aesthetic' }
    [ordered]@{ Key = 'minimal-dark';  Name = 'Minimalista Oscuro'; Query = 'minimal dark oled monochrome clean' }
    [ordered]@{ Key = 'glass-mica';    Name = 'Cristal y Mica';     Query = 'glass translucent acrylic mica frosted' }
    [ordered]@{ Key = 'retro-synth';   Name = 'Retro y Synthwave';  Query = 'retro synthwave vaporwave outrun pixel' }
)

function Get-ZKPriorityThemes {
    $script:PriorityThemes
}

function Get-ZKImportedCatalogPath {
    param([Parameter(Mandatory)][string]$Root)
    Join-Path $Root 'catalog\generated\imported-catalog.json'
}

function Read-ZKImportedCatalogStore {
    param([Parameter(Mandatory)][string]$Root)
    $path = Get-ZKImportedCatalogPath -Root $Root
    $empty = [ordered]@{
        version     = 1
        lastAutoRun = $null
        themeCursor = 0
        sections    = [ordered]@{}
    }
    if (-not (Test-Path $path)) { return $empty }
    try {
        $raw = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json
        $secs = [ordered]@{}
        if ($raw.sections) {
            foreach ($p in $raw.sections.PSObject.Properties) {
                $arr = if ($p.Value -is [Array]) { @($p.Value) } elseif ($p.Value) { @($p.Value) } else { @() }
                $secs[$p.Name] = $arr
            }
        }
        return [ordered]@{
            version     = $(if ($raw.version) { [int]$raw.version } else { 1 })
            lastAutoRun = $raw.lastAutoRun
            themeCursor = $(if ($null -ne $raw.themeCursor) { [int]$raw.themeCursor } else { 0 })
            sections    = $secs
        }
    } catch {
        return $empty
    }
}

function Save-ZKImportedCatalogStore {
    param([Parameter(Mandatory)]$Store, [Parameter(Mandatory)][string]$Root)
    $path = Get-ZKImportedCatalogPath -Root $Root
    New-Item -ItemType Directory -Force -Path (Split-Path $path -Parent) | Out-Null
    $utf8NoBom = New-Object Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($path, (ConvertTo-Json $Store -Depth 12), $utf8NoBom)
    $path
}

function Get-ZKImportedCatalogItems {
    <# Devuelve los elementos importados persistentes para una sección específica (o todos si se omite). #>
    param([Parameter(Mandatory)][string]$Root, [string]$SectionKey = '')
    $store = Read-ZKImportedCatalogStore -Root $Root
    if ($SectionKey) {
        if ($store.sections.Contains($SectionKey)) { return @($store.sections[$SectionKey]) }
        return @()
    }
    $all = New-Object System.Collections.Generic.List[object]
    foreach ($k in $store.sections.Keys) {
        foreach ($it in @($store.sections[$k])) { $all.Add($it) }
    }
    $all.ToArray()
}

function ConvertTo-ZKCatalogEntryFromSearch {
    <# Convierte un resultado de SearchAgents.psm1 en una entrada persistente lista para las tarjetas del menú. #>
    param($Hit, [string]$ThemeTag = 'Importado IA')
    if (-not $Hit -or -not $Hit.Id -or -not $Hit.StepKey) { return $null }
    $sk = [string]$Hit.StepKey
    $apply = $null
    if ($Hit.ApplyPayload) {
        $apply = $Hit.ApplyPayload
    } elseif ($sk -in 'taskbar','startmenu','notifications','explorer','settingsapp') {
        $modMap = @{
            taskbar       = @('windows-11-taskbar-styler', 'Windows 11 Taskbar Styler')
            startmenu     = @('windows-11-start-menu-styler', 'Windows 11 Start Menu Styler')
            notifications = @('windows-11-notification-center-styler', 'Windows 11 Notification Center Styler')
            explorer      = @('windows-11-file-explorer-styler', 'Windows 11 File Explorer Styler')
            settingsapp   = @('windows-11-settings-styler', 'Windows 11 Settings Styler')
        }
        $mm = $modMap[$sk]
        $apply = [ordered]@{ type = 'windhawk'; mod = $mm[0]; modName = $mm[1]; settings = [ordered]@{ theme = [string]$Hit.Id } }
    } else {
        return $null
    }

    [ordered]@{
        id           = [string]$Hit.Id
        name         = [string]$Hit.Name
        description  = [string]$Hit.Description
        category     = $ThemeTag
        preview      = $Hit.Preview
        previewLarge = $(if ($Hit.PreviewLarge) { $Hit.PreviewLarge } else { $Hit.Preview })
        reference    = $Hit.Reference
        source       = [string]$Hit.Source
        importedAt   = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        apply        = $apply
    }
}

function Add-ZKImportedCatalogItems {
    <# Añade elementos de forma estrictamente aditiva y deduplicada a catalog\generated\imported-catalog.json. #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$SectionKey,
        [object[]]$Items,
        [switch]$UpdateAutoStamp,
        [int]$NextCursor = -1
    )
    $store = Read-ZKImportedCatalogStore -Root $Root
    if (-not $store.sections.Contains($SectionKey)) { $store.sections[$SectionKey] = @() }
    $existing = New-Object System.Collections.Generic.List[object]
    $seenIds = New-Object System.Collections.Generic.HashSet[string]
    foreach ($ex in @($store.sections[$SectionKey])) {
        if ($ex -and $ex.id -and $seenIds.Add([string]$ex.id)) { $existing.Add($ex) }
    }

    if (-not (Get-Command Test-ZKCatalogItemValid -ErrorAction SilentlyContinue)) {
        $corePath = Join-Path $Root 'modules\Core.psm1'
        if (Test-Path $corePath) { Import-Module $corePath -Force -DisableNameChecking -ErrorAction SilentlyContinue }
    }
    $added = 0
    foreach ($it in @($Items)) {
        if (-not $it -or -not $it.id) { continue }
        if (Get-Command Test-ZKCatalogItemValid -ErrorAction SilentlyContinue) {
            if (-not (Test-ZKCatalogItemValid -Item $it -SectionKey $SectionKey -Root $Root)) { continue }
        }
        if ($seenIds.Add([string]$it.id)) {
            $existing.Add($it)
            $added++
        }
    }
    $store.sections[$SectionKey] = $existing.ToArray()
    if ($UpdateAutoStamp) { $store.lastAutoRun = (Get-Date -Format 'o') }
    if ($NextCursor -ge 0) { $store.themeCursor = $NextCursor }
    [void](Save-ZKImportedCatalogStore -Store $store -Root $Root)
    $added
}

function Save-ZKStartMenuArtFromUrl {
    <# Descarga de forma segura una imagen PNG/JPG para arte HUD del Menú Inicio en assets\startmenu\ (jamás ejecuta .exe). #>
    param(
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][string]$Root
    )
    if ($Url -notmatch '^https?://') { throw 'URL inválida para imagen de arte.' }
    $dir = Join-Path $Root 'assets\startmenu'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $slug = (($Title -replace '[^\w\- ]', '') -replace '\s+', '-').Trim('-').ToLowerInvariant()
    if (-not $slug) { $slug = 'hud-art' }
    if ($slug.Length -gt 36) { $slug = $slug.Substring(0, 36) }
    $ext = if ($Url -match '\.jpe?g(\?|$)') { '.jpg' } elseif ($Url -match '\.webp(\?|$)') { '.webp' } else { '.png' }
    $name = "$slug-$(Get-Date -Format 'yyyyMMddHHmmss')$ext"
    $dest = Join-Path $dir $name
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $Url -OutFile $dest -UseBasicParsing -Headers @{ 'User-Agent' = 'Mozilla/5.0 zk-custom' } -TimeoutSec 20
    if (-not (Test-Path $dest) -or (Get-Item $dest).Length -lt 512) {
        Remove-Item $dest -Force -ErrorAction SilentlyContinue
        throw 'La imagen descargada no es válida o está vacía.'
    }
    "assets/startmenu/$name"
}

function Test-ZKCatalogExpandNeeded {
    <# Comprueba si corresponde ejecutar el sondeo automático al abrir Wizard.ps1 (nunca en Bajos recursos). #>
    param([Parameter(Mandatory)][string]$Root, [switch]$LowResources, [int]$IntervalHours = 12)
    if ($LowResources) { return $false }
    $store = Read-ZKImportedCatalogStore -Root $Root
    if (-not $store.lastAutoRun) { return $true }
    try {
        $last = [datetime]::Parse([string]$store.lastAutoRun)
        return ((Get-Date) - $last).TotalHours -ge $IntervalHours
    } catch {
        return $true
    }
}

function Start-ZKAutoCatalogExpand {
    <# Modo Automático al iniciar (no bloqueante): consulta un lote ligero de las 5 temáticas prioritarias
       en un Runspace en segundo plano y guarda los nuevos ítems en imported-catalog.json. #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [switch]$LowResources,
        [switch]$LocalOnly,
        [switch]$Force
    )
    if ($LowResources) { return $null }
    if (-not $Force -and -not (Test-ZKCatalogExpandNeeded -Root $Root -LowResources:$LowResources)) { return $null }

    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($RootArg, $LocalOnlyArg)
        Import-Module (Join-Path $RootArg 'modules\SearchAgents.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $RootArg 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking

        $impDir = Join-Path $RootArg 'assets\imported'
        New-Item -ItemType Directory -Force -Path $impDir | Out-Null

        $themes = @(Get-ZKPriorityThemes)
        $store = Read-ZKImportedCatalogStore -Root $RootArg
        $cursor = [int]$store.themeCursor % $themes.Count
        # Lote ligero: procesa 2 temáticas por arranque para ser veloz y no agotar límites de API
        $batch = @($themes[$cursor], $themes[($cursor + 1) % $themes.Count])
        $nextCursor = ($cursor + 2) % $themes.Count

        $totalAdded = 0
        $bySection = [ordered]@{}
        foreach ($th in $batch) {
            try {
                $sr = Invoke-ZKSmartSearch -Query $th.Query -Root $RootArg -LocalOnly:$LocalOnlyArg -TimeoutMs 10000
                if (-not $sr -or -not $sr.Groups) { continue }
                foreach ($grp in $sr.Groups) {
                    $sk = [string]$grp.Category
                    if ($sk -notin 'wallpaper','taskbar','startmenu','startbtn','icons','cursors','fonts') { continue }
                    $toAdd = New-Object System.Collections.Generic.List[object]
                    foreach ($hit in (@($grp.Items) | Where-Object { $_.External -or $_.Source -eq 'Windhawk-GitHub' } | Select-Object -First 3)) {
                        $entry = ConvertTo-ZKCatalogEntryFromSearch -Hit $hit -ThemeTag $th.Name
                        if ($entry) { $toAdd.Add($entry) }
                    }
                    if ($toAdd.Count -gt 0) {
                        $n = Add-ZKImportedCatalogItems -Root $RootArg -SectionKey $sk -Items $toAdd.ToArray()
                        $totalAdded += $n
                        if (-not $bySection.Contains($sk)) { $bySection[$sk] = 0 }
                        $bySection[$sk] += $n
                    }
                }
            } catch { }
        }
        $store2 = Read-ZKImportedCatalogStore -Root $RootArg
        $store2.lastAutoRun = (Get-Date -Format 'o')
        $store2.themeCursor = $nextCursor
        [void](Save-ZKImportedCatalogStore -Store $store2 -Root $RootArg)

        [pscustomobject]@{
            Mode       = 'auto'
            AddedCount = $totalAdded
            BySection  = $bySection
            ThemesUsed = @($batch | ForEach-Object { $_.Name })
        }
    }).AddArgument($Root).AddArgument([bool]$LocalOnly)

    [pscustomobject]@{ Shell = $ps; Handle = $ps.BeginInvoke(); Mode = 'auto'; Section = '' }
}

function Start-ZKSectionCatalogExpand {
    <# Modo Bajo Demanda por sección: botón «+ Buscar más opciones» que busca en internet para esa sección
       e incorpora inmediatamente los hallazgos a catalog\generated\imported-catalog.json. #>
    param(
        [Parameter(Mandatory)][string]$SectionKey,
        [Parameter(Mandatory)][string]$Root,
        [string]$Query = '',
        [switch]$LocalOnly
    )
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($SecArg, $RootArg, $QueryArg, $LocalOnlyArg)
        Import-Module (Join-Path $RootArg 'modules\SearchAgents.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $RootArg 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking

        $q = if ($QueryArg) { $QueryArg.Trim() } else { @('anime dark','gaming neon','cyberpunk','minimal dark','synthwave')[(Get-Random -Maximum 5)] }
        $sr = Invoke-ZKSmartSearch -Query $q -Root $RootArg -SectionScope $SecArg -LocalOnly:$LocalOnlyArg -TimeoutMs 14000
        $applicableTypes = @('wallpaper','windhawk','windhawk-hud','cursor-pack','font')
        $toAdd = New-Object System.Collections.Generic.List[object]
        $rawHits = New-Object System.Collections.Generic.List[object]
        if ($sr -and $sr.Groups) {
            foreach ($grp in $sr.Groups) {
                foreach ($hit in @($grp.Items)) {
                    $rawHits.Add($hit)
                    if ($hit.External -or $hit.Source -eq 'Windhawk-GitHub') {
                        $entry = ConvertTo-ZKCatalogEntryFromSearch -Hit $hit -ThemeTag '★ Nuevo'
                        if ($entry -and $entry.apply -and ($entry.apply.type -in $applicableTypes)) { $toAdd.Add($entry) }
                    }
                }
            }
        }
        $added = 0
        if ($toAdd.Count -gt 0) {
            $added = Add-ZKImportedCatalogItems -Root $RootArg -SectionKey $SecArg -Items $toAdd.ToArray()
        }
        [pscustomobject]@{
            Mode       = 'section'
            Section    = $SecArg
            Query      = $q
            AddedCount = $added
            TotalFound = $rawHits.Count
            Items      = $toAdd.ToArray()
        }
    }).AddArgument($SectionKey).AddArgument($Root).AddArgument($Query).AddArgument([bool]$LocalOnly)

    [pscustomobject]@{ Shell = $ps; Handle = $ps.BeginInvoke(); Mode = 'section'; Section = $SectionKey }
}

function Test-ZKCatalogExpandCompleted {
    param([Parameter(Mandatory)]$Job)
    [bool]$Job.Handle.IsCompleted
}

function Get-ZKCatalogExpandResult {
    param([Parameter(Mandatory)]$Job)
    try {
        $Job.Shell.EndInvoke($Job.Handle) | Select-Object -First 1
    } finally {
        try { $Job.Shell.Dispose() } catch { }
    }
}

function Expand-ZKSafeArchive {
    <# Extrae un archivo (.zip/.7z/.rar/.tar) con tar.exe conservando UNICAMENTE extensiones seguras de la lista blanca
       (.png,.bmp,.cur,.ani,.inf,.ico,.jpg,.mp4,.webm) y borrando al instante el comprimido original y cualquier .exe/.dll/.msstyles. #>
    param(
        [Parameter(Mandatory)][string]$ArchivePath,
        [Parameter(Mandatory)][string]$DestDir,
        [switch]$KeepArchive
    )
    $whitelist = @('.png', '.bmp', '.cur', '.ani', '.inf', '.ico', '.jpg', '.jpeg', '.mp4', '.webm')
    $forbidden = @('.exe', '.dll', '.msstyles', '.msi', '.bat', '.cmd', '.vbs', '.js', '.ps1', '.scr', '.com')
    New-Item -ItemType Directory -Force -Path $DestDir | Out-Null
    $stage = Join-Path $DestDir ('_stage_' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    $kept = New-Object System.Collections.Generic.List[string]
    $purged = 0
    try {
        $tar = Get-Command 'tar.exe' -ErrorAction SilentlyContinue
        if ($tar) {
            & $tar.Source -xf $ArchivePath -C $stage 2>$null
        } elseif ($ArchivePath -like '*.zip') {
            Expand-Archive -LiteralPath $ArchivePath -DestinationPath $stage -Force -ErrorAction SilentlyContinue
        }
        foreach ($f in @(Get-ChildItem -LiteralPath $stage -Recurse -File -ErrorAction SilentlyContinue)) {
            $ext = $f.Extension.ToLowerInvariant()
            if ($ext -in $forbidden -or $ext -notin $whitelist) {
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
                $purged++
                continue
            }
            $target = Join-Path $DestDir $f.Name
            if (Test-Path -LiteralPath $target) {
                $target = Join-Path $DestDir ($f.BaseName + '_' + [Guid]::NewGuid().ToString('N').Substring(0, 4) + $f.Extension)
            }
            Move-Item -LiteralPath $f.FullName -Destination $target -Force
            $kept.Add($target)
        }
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
        if (-not $KeepArchive -and (Test-Path -LiteralPath $ArchivePath)) {
            Remove-Item -LiteralPath $ArchivePath -Force -ErrorAction SilentlyContinue
        }
    }
    [pscustomobject]@{ KeptFiles = $kept.ToArray(); PurgedCount = $purged }
}

function Invoke-ZKVSThemesCrawl {
    <# Crawler seguro de vsthemes.org con msedge.exe --headless --dump-dom y cache de 24 h en cache\vsthemes\.
       Solo extrae recursos de la lista blanca y jamas conserva .exe/.dll/.msstyles. #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [switch]$OfflineOnly
    )
    $cacheDir = Join-Path $Root 'cache\vsthemes'
    $dlDir    = Join-Path $cacheDir 'downloads'
    New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
    New-Item -ItemType Directory -Force -Path $dlDir | Out-Null

    $targets = @(
        @{ Section = 'startbtn';   Base = 'https://vsthemes.org/en/icon/startorb/';    Pages = 1..8 }
        @{ Section = 'icons';      Base = 'https://vsthemes.org/en/icons/';            Pages = 1..8 }
        @{ Section = 'icons';      Base = 'https://vsthemes.org/en/icon/';             Pages = 1..4 }
        @{ Section = 'cursors';    Base = 'https://vsthemes.org/en/cursors/';          Pages = 1..8 }
        @{ Section = 'animated';   Base = 'https://vsthemes.org/en/live-wallpaper/';   Pages = 1..8 }
        @{ Section = 'wallpaper';  Base = 'https://vsthemes.org/en/wallpapers/';       Pages = 1..8 }
        @{ Section = 'sounds';     Base = 'https://vsthemes.org/en/sounds/';           Pages = 1..8 }
        @{ Section = 'themes_ref'; Base = 'https://vsthemes.org/en/themes/windows11/'; Pages = 1..8 }
    )
    $edge = @("$env:ProgramFiles (x86)\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    $summary = [ordered]@{ startbtn = 0; cursors = 0; icons = 0; animated = 0; wallpaper = 0; sounds = 0; themes_ref = 0; cached = 0; purgedUnsafe = 0; indexedTotal = 0; errors = @() }
    $idxPath = Join-Path $Root 'catalog\generated\vsthemes-index.json'
    $indexedItems = [ordered]@{ startbtn = @(); icons = @(); cursors = @(); animated = @(); wallpaper = @(); sounds = @(); themes_ref = @() }
    if (Test-Path -LiteralPath $idxPath) {
        try {
            $oldIdx = Get-Content -LiteralPath $idxPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($oldIdx -and $oldIdx.sections) {
                foreach ($sk in @($indexedItems.Keys)) {
                    if ($oldIdx.sections.PSObject.Properties[$sk]) { $indexedItems[$sk] = @($oldIdx.sections.$sk) }
                }
            }
        } catch { }
    }

    if ($OfflineOnly) {
        foreach ($sk in $indexedItems.Keys) { $summary[$sk] = @($indexedItems[$sk]).Count; $summary.indexedTotal += $summary[$sk] }
        return [pscustomobject]$summary
    }

    $ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36 Edg/126.0.0.0'
    foreach ($t in $targets) {
        foreach ($pg in $t.Pages) {
            $url = if ($pg -eq 1) { $t.Base } else { "$($t.Base)page/$pg/" }
            $cf = Join-Path $cacheDir ("$($t.Section)_p$pg.html")
            $html = $null
            if ((Test-Path $cf) -and ((Get-Date) - (Get-Item $cf).LastWriteTime).TotalHours -lt 24) {
                $html = Get-Content $cf -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                $summary.cached++
            } else {
                for ($try = 1; $try -le 2; $try++) {
                    try {
                        if ($edge) {
                            $pInfo = New-Object Diagnostics.ProcessStartInfo
                            $pInfo.FileName = $edge
                            $pInfo.Arguments = "--headless=new --disable-gpu --no-sandbox --user-agent=`"$ua`" --dump-dom `"$url`""
                            $pInfo.RedirectStandardOutput = $true; $pInfo.RedirectStandardError = $true; $pInfo.UseShellExecute = $false; $pInfo.CreateNoWindow = $true
                            $proc = [Diagnostics.Process]::Start($pInfo)
                            if ($proc.WaitForExit(14000)) {
                                $outHtml = $proc.StandardOutput.ReadToEnd()
                                if ($outHtml -and $outHtml.Length -gt 800) { $html = $outHtml; break }
                            } else { try { $proc.Kill() } catch { } }
                        } else {
                            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                            $html = (Invoke-WebRequest -Uri $url -UseBasicParsing -Headers @{ 'User-Agent' = $ua } -TimeoutSec 12).Content
                            if ($html) { break }
                        }
                    } catch { }
                }
                if ($html) { [IO.File]::WriteAllText($cf, $html, (New-Object Text.UTF8Encoding($false))) }
            }
            if (-not $html) { continue }
            $links = [regex]::Matches($html, 'https://vsthemes\.org/en/[^"''<> ]+\.html') | ForEach-Object { $_.Value } | Select-Object -Unique
            $seenUrls = New-Object System.Collections.Generic.HashSet[string]
            foreach ($ex in @($indexedItems[$t.Section])) { if ($ex.reference) { [void]$seenUrls.Add([string]$ex.reference) } }
            $secList = New-Object System.Collections.Generic.List[object]
            foreach ($ex in @($indexedItems[$t.Section])) { $secList.Add($ex) }
            foreach ($lk in $links) {
                if (-not $seenUrls.Add([string]$lk)) { continue }
                $slug = ([IO.Path]::GetFileNameWithoutExtension($lk) -replace '^\d+\-', '' -replace '\-', ' ').Trim()
                if (-not $slug -or $slug.Length -lt 2) { continue }
                $title = $slug.Substring(0, 1).ToUpper() + $slug.Substring(1)
                $secList.Add([ordered]@{
                    id               = "vst-$($t.Section)-$(($slug -replace '[^\w]+','-').ToLowerInvariant())"
                    name             = $title
                    description      = "Recurso indexado de VSThemes (pág. $pg). Clic para descargar y preparar."
                    category         = 'VSThemes'
                    source           = 'VSThemes'
                    page             = $pg
                    reference        = $lk
                    downloadUrl      = $lk
                    preview          = $null
                    vsthemesHydrated = $false
                    apply            = [ordered]@{ type = 'vsthemes-pending'; section = $t.Section; url = $lk; title = $title }
                })
            }
            $indexedItems[$t.Section] = $secList.ToArray()
            $summary[$t.Section] = $secList.Count
        }
    }
    # Guardar vsthemes-index.json + marca de tiempo de 24 h
    $totalIdx = 0
    foreach ($sk in $indexedItems.Keys) { $totalIdx += @($indexedItems[$sk]).Count }
    $summary.indexedTotal = $totalIdx
    $idxObj = [ordered]@{ updatedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); total = $totalIdx; sections = $indexedItems }
    New-Item -ItemType Directory -Force -Path (Split-Path $idxPath) | Out-Null
    [IO.File]::WriteAllText($idxPath, (ConvertTo-Json $idxObj -Depth 8), (New-Object Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText((Join-Path $cacheDir '_last_sync.txt'), (Get-Date -Format 'o'), (New-Object Text.UTF8Encoding($false)))
    # Limpiar cualquier archivo inseguro residual en cache\vsthemes\downloads
    foreach ($bad in @(Get-ChildItem -LiteralPath $dlDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension.ToLowerInvariant() -in '.exe','.dll','.msstyles' })) {
        Remove-Item -LiteralPath $bad.FullName -Force -ErrorAction SilentlyContinue
        $summary.purgedUnsafe++
    }
    [pscustomobject]$summary
}

function Get-ZKVSThemesIndexItems {
    param([Parameter(Mandatory)][string]$Root, [string]$SectionKey = '')
    $idxPath = Join-Path $Root 'catalog\generated\vsthemes-index.json'
    if (-not (Test-Path -LiteralPath $idxPath)) { return @() }
    try {
        $obj = Get-Content -LiteralPath $idxPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $obj -or -not $obj.sections) { return @() }
        if ($SectionKey) {
            if ($obj.sections.PSObject.Properties[$SectionKey]) { return @($obj.sections.$SectionKey) }
            return @()
        }
        $all = New-Object System.Collections.Generic.List[object]
        foreach ($p in $obj.sections.PSObject.Properties) { foreach ($it in @($p.Value)) { $all.Add($it) } }
        return $all.ToArray()
    } catch { return @() }
}

function Test-ZKVSThemesAutoSyncNeeded {
    param([Parameter(Mandatory)][string]$Root)
    $stamp = Join-Path $Root 'cache\vsthemes\_last_sync.txt'
    if (-not (Test-Path -LiteralPath $stamp)) { return $true }
    try { (((Get-Date) - (Get-Item -LiteralPath $stamp).LastWriteTime).TotalHours -ge 24) } catch { $true }
}

function Ensure-ZKVSThemeItemReady {
    <# Hidratacion bajo demanda (paginas 4-8 o descarga diferida): descarga/extrae de forma segura con tar.exe
       (conservando solo la lista blanca y eliminando .exe/.dll/.msstyles + archivo comprimido) y convierte
       el recurso al formato nativo 100% aplicable de ZK-Custom segun su seccion. #>
    param(
        [Parameter(Mandatory)]$Item,
        [Parameter(Mandatory)][string]$Root,
        [string]$LocalArchivePath = '',
        [switch]$OfflineOnly
    )
    $sec = if ($Item.apply -and $Item.apply.section) { [string]$Item.apply.section } elseif ($Item.section) { [string]$Item.section } else { 'wallpaper' }
    $title = if ($Item.name) { [string]$Item.name } else { 'vst-item' }
    $slug = ($title -replace '[^\w\-]+', '-').Trim('-').ToLowerInvariant()
    if (-not $slug) { $slug = 'vst-' + (Get-Date -Format 'HHmmss') }

    $dlDir = Join-Path $Root 'cache\vsthemes\downloads'
    $workDir = Join-Path $Root ("cache\vsthemes\hydrate_" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $dlDir, $workDir | Out-Null

    $archivePath = $LocalArchivePath
    if (-not $archivePath -and -not $OfflineOnly -and $Item.downloadUrl) {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $tmpArch = Join-Path $dlDir "$slug.zip"
            Invoke-WebRequest -Uri ([string]$Item.downloadUrl) -OutFile $tmpArch -UseBasicParsing -Headers @{ 'User-Agent' = 'Mozilla/5.0 zk-custom' } -TimeoutSec 20
            if (Test-Path -LiteralPath $tmpArch) { $archivePath = $tmpArch }
        } catch { $archivePath = '' }
    }
    if (-not $archivePath -or -not (Test-Path -LiteralPath $archivePath)) {
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
        return [pscustomobject]@{ Ready = $false; Reason = 'Archivo no disponible para hidratación'; Item = $Item; PurgedUnsafe = 0 }
    }

    # Extraccion estricta con lista blanca (0 .exe/.dll/.msstyles externos conservados)
    $extRes = Expand-ZKSafeArchive -ArchivePath $archivePath -DestDir $workDir
    $readyPayload = $null; $extraMeta = @{}
    try {
        switch ($sec) {
            'icons' {
                . (Join-Path $Root 'modules\IconTools.ps1')
                $dllRes = Build-ZKIconPackDll -IcoDir $workDir -PackName $slug -Root $Root
                $readyPayload = [ordered]@{ type = 'icon-dll'; dll = $dllRes.DllPath; pack = $dllRes.PackName; preview = $dllRes.PreviewPath }
                $extraMeta = @{ DllPath = $dllRes.DllPath; IconCount = $dllRes.IconCount }
            }
            'startbtn' {
                . (Join-Path $Root 'modules\OrbArt.ps1')
                . (Join-Path $Root 'modules\OrbPremium.ps1')
                $orbRes = Import-ZKVSThemesOrbPack -SourceDir $workDir -PackName $title -Root $Root
                $readyPayload = [ordered]@{ type = 'orb'; mode = $orbRes.Mode; count = $orbRes.Count; cards = $orbRes.Cards }
                $extraMeta = @{ OrbMode = $orbRes.Mode; OrbCount = $orbRes.Count }
            }
            'cursors' {
                $curDest = Join-Path $Root "assets\imported\cursors\$slug"
                New-Item -ItemType Directory -Force -Path $curDest | Out-Null
                foreach ($cf in @(Get-ChildItem -LiteralPath $workDir -Recurse -File | Where-Object { $_.Extension -in '.cur','.ani','.inf' })) {
                    Copy-Item -LiteralPath $cf.FullName -Destination (Join-Path $curDest $cf.Name) -Force
                }
                . (Join-Path $Root 'modules\40-Cursors.ps1') -Config $null -Root $Root
                $infFile = Get-ChildItem -LiteralPath $curDest -Filter '*.inf' -File | Select-Object -First 1
                if (-not $infFile) { $infPath = New-ZKAutoCursorInf -Dir $curDest -SchemeName $title } else { $infPath = $infFile.FullName }
                $readyPayload = [ordered]@{ type = 'cursor-local'; localDir = "assets/imported/cursors/$slug"; inf = $infPath; name = $title }
                $extraMeta = @{ InfPath = $infPath; LocalDir = $curDest }
            }
            'sounds' {
                $sndDest = Join-Path $Root "assets\sounds\imported\$slug"
                New-Item -ItemType Directory -Force -Path $sndDest | Out-Null
                . (Join-Path $Root 'modules\22-Sounds.ps1') -Config $null -Root $Root
                $wCount = 0
                foreach ($wf in @(Get-ChildItem -LiteralPath $workDir -Recurse -Filter '*.wav' -File)) {
                    [void](ConvertTo-ZKNormalizedWav -InputPath $wf.FullName -OutputPath (Join-Path $sndDest $wf.Name) -PeakRatio 0.90)
                    $wCount++
                }
                $readyPayload = [ordered]@{ type = 'sounds'; scheme = $slug }
                $extraMeta = @{ WavCount = $wCount }
            }
            'animated' {
                $vid = Get-ChildItem -LiteralPath $workDir -Recurse -File | Where-Object { $_.Extension -in '.mp4','.webm' } | Select-Object -First 1
                if ($vid) {
                    $dstDir = Join-Path $Root 'assets\animated'; New-Item -ItemType Directory -Force -Path $dstDir | Out-Null
                    $dstVid = Join-Path $dstDir "$slug$($vid.Extension)"
                    Copy-Item -LiteralPath $vid.FullName -Destination $dstVid -Force
                    $readyPayload = [ordered]@{ type = 'animated'; style = 'video'; file = "assets/animated/$slug$($vid.Extension)" }
                }
            }
            default {
                $img = Get-ChildItem -LiteralPath $workDir -Recurse -File | Where-Object { $_.Extension -in '.jpg','.jpeg','.png' } | Select-Object -First 1
                if ($img) {
                    $dstDir = Join-Path $Root 'assets\imported\wallpapers'; New-Item -ItemType Directory -Force -Path $dstDir | Out-Null
                    $dstImg = Join-Path $dstDir "$slug$($img.Extension)"
                    Copy-Item -LiteralPath $img.FullName -Destination $dstImg -Force
                    $readyPayload = [ordered]@{ type = 'wallpaper-local'; file = "assets/imported/wallpapers/$slug$($img.Extension)"; name = $title }
                }
            }
        }
    } finally {
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    [pscustomobject]@{
        Ready        = ($null -ne $readyPayload)
        Section      = $sec
        Payload      = $readyPayload
        PurgedUnsafe = $extRes.PurgedCount
        Meta         = $extraMeta
    }
}

function Start-ZKCatalogSyncJob {
    <# Sincronizador asincrono del boton «Actualizar catalogo» (Runspace independiente; nunca congela WPF). #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [switch]$LowResources,
        [switch]$OfflineOnly
    )
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($RootArg, $LowArg, $OffArg)
        Import-Module (Join-Path $RootArg 'modules\Core.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $RootArg 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking
        . (Join-Path $RootArg 'modules\OrbArt.ps1')
        . (Join-Path $RootArg 'modules\OrbPremium.ps1')

        $packsAdded = 0
        try {
            $pk = Import-ZKOrbPacksFromFolder -Root $RootArg
            if ($pk) { $packsAdded = if ($null -ne $pk.Imported) { [int]$pk.Imported } else { [int]$pk.Added } }
        } catch { }

        $vsRes = $null
        if (-not $LowArg -and -not $OffArg) {
            try { $vsRes = Invoke-ZKVSThemesCrawl -Root $RootArg } catch { $vsRes = $null }
        }

        $idxOk = $false
        try {
            & (Join-Path $RootArg 'catalog\Build-Catalog.ps1') -IndexOnly | Out-Null
            $idxOk = $true
        } catch { }

        $sumParts = @()
        if ($packsAdded -gt 0) { $sumParts += "+$packsAdded orb(s) locales" }
        if ($vsRes) {
            $vsTotal = [int]$vsRes.startbtn + [int]$vsRes.cursors + [int]$vsRes.icons + [int]$vsRes.animated + [int]$vsRes.themes_ref
            $sumParts += "VSThemes ($vsTotal refs: orbs $($vsRes.startbtn), cursores $($vsRes.cursors), iconos $($vsRes.icons), animados $($vsRes.animated))"
        }
        if ($idxOk) { $sumParts += 'índice actualizado' }
        $summaryText = if ($sumParts.Count -gt 0) { $sumParts -join ' · ' } else { 'sin cambios nuevos' }

        [pscustomobject]@{
            Mode       = 'sync'
            IndexOk    = $idxOk
            PacksAdded = $packsAdded
            VSThemes   = $vsRes
            Summary    = $summaryText
            FinishedAt = (Get-Date -Format 'HH:mm:ss')
        }
    }).AddArgument($Root).AddArgument([bool]$LowResources).AddArgument([bool]$OfflineOnly)
    [pscustomobject]@{ Shell = $ps; Handle = $ps.BeginInvoke(); Mode = 'sync'; StartedAt = (Get-Date) }
}

function Test-ZKCatalogSyncCompleted {
    param([Parameter(Mandatory)]$Job)
    [bool]$Job.Handle.IsCompleted
}

function Get-ZKCatalogSyncResult {
    param([Parameter(Mandatory)]$Job)
    try { $Job.Shell.EndInvoke($Job.Handle) | Select-Object -First 1 }
    finally { try { $Job.Shell.Dispose() } catch { } }
}

function Import-ZKVSThemesSoundPack {
    <# Extrae unicamente archivos .wav de un paquete de vsthemes.org/en/sounds/ hacia assets\sounds\imported\<PackName>\,
       normaliza su volumen al 90 % pico y elimina al instante el archivo comprimido y cualquier .exe/.dll/.msstyles. #>
    param(
        [Parameter(Mandatory)][string]$ArchivePath,
        [Parameter(Mandatory)][string]$PackName,
        [Parameter(Mandatory)][string]$Root
    )
    $safeName = ($PackName -replace '[^\w\-]+', '-').Trim('-')
    if (-not $safeName) { $safeName = 'soundpack-' + (Get-Date -Format 'HHmmss') }
    $destDir = Join-Path $Root "assets\sounds\imported\$safeName"
    $stageDir = Join-Path $Root ("cache\vsthemes\snd_stage_" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $destDir, $stageDir | Out-Null
    $keptWavs = New-Object System.Collections.Generic.List[string]
    $purged = 0
    try {
        $tar = Get-Command 'tar.exe' -ErrorAction SilentlyContinue
        if ($tar) { & $tar.Source -xf $ArchivePath -C $stageDir 2>$null }
        elseif ($ArchivePath -like '*.zip') {
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [IO.Compression.ZipFile]::ExtractToDirectory($ArchivePath, $stageDir)
        }
        $sndMod = Join-Path $Root 'modules\22-Sounds.ps1'
        if (Test-Path $sndMod) { . $sndMod -Config $null -Root $Root }
        foreach ($f in @(Get-ChildItem -LiteralPath $stageDir -Recurse -File -ErrorAction SilentlyContinue)) {
            $ext = $f.Extension.ToLowerInvariant()
            if ($ext -ne '.wav') {
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
                $purged++
                continue
            }
            $dst = Join-Path $destDir $f.Name
            if (Get-Command ConvertTo-ZKNormalizedWav -ErrorAction SilentlyContinue) {
                [void](ConvertTo-ZKNormalizedWav -InputPath $f.FullName -OutputPath $dst -PeakRatio 0.90)
            } else {
                Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
            }
            $keptWavs.Add($dst)
        }
    } finally {
        Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $ArchivePath) { Remove-Item -LiteralPath $ArchivePath -Force -ErrorAction SilentlyContinue }
    }
    [pscustomobject]@{ PackName = $safeName; DestDir = $destDir; WavCount = $keptWavs.Count; PurgedUnsafe = $purged; Files = $keptWavs.ToArray() }
}

function Import-ZKWindhawkGuideThemes {
    <# Importa con cache de 24 h (cache\github\) los temas oficiales de /Themes/ de los repositorios
       windows-11-file-explorer-styling-guide y windows-11-notification-center-styling-guide. #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [ValidateSet('explorer','notifications')][string]$SectionKey,
        [switch]$OfflineOnly
    )
    $meta = if ($SectionKey -eq 'explorer') {
        @{ Repo = 'ramensoftware/windows-11-file-explorer-styling-guide'; Mod = 'windows-11-file-explorer-styler'; ModName = 'Windows 11 File Explorer Styler'; Label = 'el Explorador' }
    } else {
        @{ Repo = 'ramensoftware/windows-11-notification-center-styling-guide'; Mod = 'windows-11-notification-center-styler'; ModName = 'Windows 11 Notification Center Styler'; Label = 'el centro de notificaciones y control' }
    }
    $cacheDir = Join-Path $Root 'cache\github'
    New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
    $cacheFile = Join-Path $cacheDir ("guide-$SectionKey-tree.json")
    $tree = $null
    if ((Test-Path $cacheFile) -and ((Get-Date) - (Get-Item $cacheFile).LastWriteTime).TotalHours -lt 24) {
        try { $tree = Get-Content $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $tree = $null }
    }
    if (-not $tree -and -not $OfflineOnly) {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $resp = Invoke-RestMethod "https://api.github.com/repos/$($meta.Repo)/git/trees/main?recursive=1" -Headers @{ 'User-Agent' = 'zk-custom' } -TimeoutSec 10
            if ($resp -and $resp.tree) {
                $tree = $resp.tree
                [IO.File]::WriteAllText($cacheFile, (ConvertTo-Json $tree -Depth 5 -Compress), (New-Object Text.UTF8Encoding($false)))
            }
        } catch { $tree = $null }
    }
    $out = New-Object System.Collections.Generic.List[object]
    if ($tree) {
        $shots = @{}; $themeNames = New-Object System.Collections.Generic.HashSet[string]
        foreach ($node in @($tree)) {
            $p = [string]$node.path
            if ($p -match '^Themes/([^/]+)/screenshot\.(png|jpg|gif)$') { $shots[$Matches[1]] = $p }
            if ($p -match '^Themes/([^/]+)/') { [void]$themeNames.Add($Matches[1]) }
        }
        $cdn = 'https://cdn.jsdelivr.net/gh'
        foreach ($tn in ($themeNames | Sort-Object)) {
            $prev = if ($shots.ContainsKey($tn)) { "$cdn/$($meta.Repo)@main/" + (($shots[$tn] -split '/' | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/') } else { $null }
            $ent = [ordered]@{
                id          = $tn
                name        = (($tn -creplace '([a-z])([A-Z])', '$1 $2') -replace '_', ' ').Trim()
                description = "Tema oficial de la guía Windhawk para $($meta.Label)."
                preview     = $prev
                previewLarge = $prev
                reference   = "https://github.com/$($meta.Repo)/tree/main/Themes/$tn"
                apply       = [ordered]@{ type = 'windhawk'; mod = $meta.Mod; modName = $meta.ModName; settings = [ordered]@{ theme = $tn } }
            }
            if (-not (Get-Command Test-ZKCatalogItemValid -ErrorAction SilentlyContinue) -or (Test-ZKCatalogItemValid -Item $ent -SectionKey $SectionKey -Root $Root)) {
                $out.Add($ent)
            }
        }
    }
    $out.ToArray()
}

Export-ModuleMember -Function Get-ZKPriorityThemes, Get-ZKImportedCatalogPath, Read-ZKImportedCatalogStore, Get-ZKImportedCatalogItems, ConvertTo-ZKCatalogEntryFromSearch, Add-ZKImportedCatalogItems, Save-ZKStartMenuArtFromUrl, Test-ZKCatalogExpandNeeded, Start-ZKAutoCatalogExpand, Start-ZKSectionCatalogExpand, Test-ZKCatalogExpandCompleted, Get-ZKCatalogExpandResult, Expand-ZKSafeArchive, Invoke-ZKVSThemesCrawl, Start-ZKCatalogSyncJob, Test-ZKCatalogSyncCompleted, Get-ZKCatalogSyncResult, Import-ZKVSThemesSoundPack, Import-ZKWindhawkGuideThemes, Get-ZKVSThemesIndexItems, Test-ZKVSThemesAutoSyncNeeded, Ensure-ZKVSThemeItemReady
