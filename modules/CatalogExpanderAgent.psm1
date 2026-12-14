# CatalogExpanderAgent.psm1 - Agente Ampliador de Catálogo (Automático + Bajo Demanda) para ZK-Custom.
# Incorpora nuevas opciones reales y persistentes en catalog\generated\imported-catalog.json y caché local en assets\imported\.
# Reglas estrictas:
#  - Nunca bloquea la interfaz WPF (ejecución en Runspace en segundo plano).
#  - Respeta Bajos recursos (desactiva el sondeo automático al iniciar).
#  - Respeta caché de 24 h de GitHub y solo descarga imágenes/packs verificados (jamás ejecuta .exe).

$_arcSafeMod = Join-Path $PSScriptRoot 'ArchiveSafe.psm1'
if (Test-Path -LiteralPath $_arcSafeMod) { Import-Module $_arcSafeMod -Force -DisableNameChecking }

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
    if (-not (Test-Path -LiteralPath $path)) { return $empty }
    try {
        $raw = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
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
    if (-not (Test-Path -LiteralPath $dest) -or (Get-Item -LiteralPath $dest).Length -lt 512) {
        Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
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

# Expand-ZKSafeArchive y Test-ZKArchiveSignature viven ahora en modules\ArchiveSafe.psm1 (desacoplamiento P2) y se reexportan aqui.

$script:ZKVstUserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
$script:ZKVstTargets = @(
    @{ Section = 'startbtn';   Base = 'https://vsthemes.org/en/icon/startorb/' }
    @{ Section = 'icons';      Base = 'https://vsthemes.org/en/icons/' }
    @{ Section = 'icons';      Base = 'https://vsthemes.org/en/icon/' }
    @{ Section = 'cursors';    Base = 'https://vsthemes.org/en/cursors/' }
    # live-wallpaper/ devuelve la portada genérica (sin fichas): los fondos animados se importan a mano o desde Lively
    @{ Section = 'wallpaper';  Base = 'https://vsthemes.org/en/wallpapers/' }
    @{ Section = 'sounds';     Base = 'https://vsthemes.org/en/sounds/'; Match = '/en/themes/sounds/' }   # las fichas de sonidos cuelgan de /themes/sounds/
    @{ Section = 'themes_ref'; Base = 'https://vsthemes.org/en/themes/windows11/' }
)

# ---------- Control de peticiones a vsthemes.org (presupuesto diario adaptativo + pausa creciente) ----------
# Un único estado para TODAS las peticiones (listados, robots, sitemaps, miniaturas, fichas y descargas), guardado en
# profiles\vsthemes-netstate.json para que limpiar la caché o reiniciar de fábrica no borre una pausa en curso.
#  - Presupuesto: empieza en 150 peticiones/día; +25 tras cada sincronización sin problemas (máx. 300). Ante un 429 o
#    falta de respuesta baja a lo gastado ese día (el límite real observado, mín. 40).
#  - Pausa creciente: 1 h -> 6 h -> 24 h -> 72 h (o el Retry-After del servidor si es mayor).
$script:ZKVstNetRoot = $null
$script:ZKVstCooldowns = @(1, 6, 24, 72)

function Get-ZKVSThemesNetStatePath {
    param([string]$Root)
    if ($Root) { $script:ZKVstNetRoot = $Root }
    if (-not $script:ZKVstNetRoot) { return $null }
    Join-Path $script:ZKVstNetRoot 'profiles\vsthemes-netstate.json'
}

function Get-ZKVSThemesNetState {
    param([string]$Root)
    $p = Get-ZKVSThemesNetStatePath -Root $Root
    $st = [ordered]@{ day = (Get-Date -Format 'yyyy-MM-dd'); used = 0; budget = 150; failLevel = 0; cooldownUntil = $null; reason = '' }
    if ($script:ZKVstPendingState) {
        # El ultimo estado no se pudo guardar (archivo bloqueado): manda el de memoria (p. ej. una pausa por 429)
        foreach ($k in @($st.Keys)) { if ($script:ZKVstPendingState.Contains($k)) { $st[$k] = $script:ZKVstPendingState[$k] } }
        $script:ZKVstPendingState = $null
    } elseif ($p -and (Test-Path -LiteralPath $p)) {
        try {
            $j = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($k in @($st.Keys)) { if ($j.PSObject.Properties[$k] -and $null -ne $j.$k) { $st[$k] = $j.$k } }
        } catch { }
    }
    if ([string]$st.day -ne (Get-Date -Format 'yyyy-MM-dd')) { $st.day = Get-Date -Format 'yyyy-MM-dd'; $st.used = 0 }
    $st.budget = [int]$st.budget; $st.used = [int]$st.used; $st.failLevel = [int]$st.failLevel
    $st
}

function Save-ZKVSThemesNetState {
    param([Parameter(Mandatory)]$State, [string]$Root)
    $p = Get-ZKVSThemesNetStatePath -Root $Root
    if (-not $p) { return }
    New-Item -ItemType Directory -Force -Path (Split-Path $p) | Out-Null
    # Otro proceso (otra sincronizacion, antivirus, editor) puede tener el archivo abierto en exclusiva: 5 reintentos
    # breves; si sigue bloqueado se continua sin romper la sincronizacion (el estado se guarda en el siguiente evento).
    $json = ConvertTo-Json $State -Depth 4
    for ($try = 0; $try -lt 5; $try++) {
        try { [IO.File]::WriteAllText($p, $json, (New-Object Text.UTF8Encoding($false))); return }
        catch [IO.IOException] { Start-Sleep -Milliseconds (80 * ($try + 1)) }
    }
    $script:ZKVstPendingState = $State
}

function Get-ZKVSThemesWait {
    <# $null si se puede usar la red ahora; si no, el motivo y hasta cuándo esperar. #>
    param([string]$Root)
    $st = Get-ZKVSThemesNetState -Root $Root
    if ($st.cooldownUntil) {
        $until = [datetime]::MinValue
        if ([datetime]::TryParse([string]$st.cooldownUntil, [ref]$until) -and $until -gt (Get-Date)) {
            $why = switch ([string]$st.reason) { '429' { 'vsthemes.org pidió esperar por exceso de solicitudes' } 'timeout' { 'vsthemes.org no responde (posible límite de solicitudes)' } default { 'pausa de seguridad' } }
            return [pscustomobject]@{ Until = $until; Reason = [string]$st.reason; Message = "$why. Próximo intento: $($until.ToString('dd/MM HH:mm'))." }
        }
    }
    if ($st.used -ge $st.budget) {
        $tomorrow = (Get-Date).Date.AddDays(1)
        return [pscustomobject]@{ Until = $tomorrow; Reason = 'budget'; Message = "Presupuesto diario de vsthemes.org agotado ($($st.used)/$($st.budget) solicitudes). Se reanuda mañana a las 00:00." }
    }
    $null
}

function Request-ZKVSThemesSlot {
    <# Reserva una petición del presupuesto. $false si hay pausa activa o el presupuesto del día está agotado. #>
    param([string]$Root)
    if (Get-ZKVSThemesWait -Root $Root) { return $false }
    $st = Get-ZKVSThemesNetState -Root $Root
    $st.used = [int]$st.used + 1
    Save-ZKVSThemesNetState -State $st -Root $Root
    $true
}

function Register-ZKVSThemesNetEvent {
    <# ok = sincronización sin problemas (sube el presupuesto y resetea la pausa); limited = 429; timeout = sin respuesta. #>
    param([Parameter(Mandatory)][ValidateSet('ok', 'limited', 'timeout')][string]$Kind, [int]$RetryAfter = 0, [string]$Root)
    $st = Get-ZKVSThemesNetState -Root $Root
    if ($Kind -eq 'ok') {
        $st.failLevel = 0; $st.cooldownUntil = $null; $st.reason = ''
        $st.budget = [Math]::Min(300, [int]$st.budget + 25)
    } else {
        $lvl = [Math]::Min([int]$st.failLevel, $script:ZKVstCooldowns.Count - 1)
        $hours = $script:ZKVstCooldowns[$lvl]
        $until = (Get-Date).AddHours($hours)
        if ($RetryAfter -gt 0 -and (Get-Date).AddSeconds($RetryAfter) -gt $until) { $until = (Get-Date).AddSeconds($RetryAfter) }
        $st.cooldownUntil = $until.ToString('o')
        $st.reason = $(if ($Kind -eq 'limited') { '429' } else { 'timeout' })
        $st.failLevel = [int]$st.failLevel + 1
        # El límite real está cerca de lo gastado hoy: el presupuesto baja ahí para no volver a superarlo
        # (si hoy apenas se ha pedido nada, el fallo no es por nuestro volumen: el presupuesto no se toca)
        if ([int]$st.used -ge 20) { $st.budget = [Math]::Max(40, [Math]::Min([int]$st.budget, [int]$st.used)) }
    }
    Save-ZKVSThemesNetState -State $st -Root $Root
    $st
}

function Get-ZKVSThemesDom {
    <# Descarga el DOM renderizado con Edge headless (HTTP/1.1: con HTTP/2 el servidor corta la conexion con
       ERR_HTTP2_PROTOCOL_ERROR). Devuelve $null si no hay Edge, si tarda demasiado o si el servidor limita (429). #>
    param([Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$CacheDir, [int]$TimeoutMs = 30000)
    # Presupuesto diario / pausa: sin hueco no se sale a la red
    if (-not (Request-ZKVSThemesSlot)) { return [pscustomobject]@{ Html = $null; Limited = $false; RetryAfter = 0; Blocked = $true } }
    $edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    $html = $null; $limited = $false; $retryAfter = 0; $edgeTimedOut = $false
    if ($edge) {
        # Perfil temporal fuera de cache\: Edge guarda ahí sus extensiones internas (.js) y nada de eso debe quedarse en el proyecto
        $prof = Join-Path $env:TEMP 'zk-vsthemes-edge'
        New-Item -ItemType Directory -Force -Path $prof | Out-Null
        $psi = New-Object Diagnostics.ProcessStartInfo
        $psi.FileName = $edge
        $psi.Arguments = "--headless=new --disable-gpu --disable-http2 --no-first-run --no-default-browser-check --user-data-dir=`"$prof`" --user-agent=`"$script:ZKVstUserAgent`" --virtual-time-budget=6000 --dump-dom `"$Url`""
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
        try {
            $proc = [Diagnostics.Process]::Start($psi)
            $outTask = $proc.StandardOutput.ReadToEndAsync(); [void]$proc.StandardError.ReadToEndAsync()
            if ($proc.WaitForExit($TimeoutMs)) { $html = $outTask.Result } else { try { $proc.Kill() } catch { }; $edgeTimedOut = $true }
        } catch { $html = $null }
    }
    # Sin Edge, o Edge no devolvio nada (fallo real: Edge headless no arranca en un proceso ELEVADO y ZK-Custom siempre
    # lo es; volvia en 0,1 s vacio y se contaba como "sin respuesta" -> pausa de vsthemes.org): peticion .NET HTTP/1.1.
    # Si Edge agoto el tiempo, el servidor no responde: no se repite la espera (antes: 30 s + 30 s por peticion)
    if (-not $html -and -not $edgeTimedOut) {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $html = (Invoke-WebRequest -Uri $Url -UseBasicParsing -Headers @{ 'User-Agent' = $script:ZKVstUserAgent } -TimeoutSec ([Math]::Max(5, [int]($TimeoutMs / 1000)))).Content
        } catch {
            $resp = $_.Exception.Response
            if ($resp -and [int]$resp.StatusCode -eq 429) {
                $limited = $true
                $ra = 0; [void][int]::TryParse([string]$resp.Headers['Retry-After'], [ref]$ra); $retryAfter = $ra
            }
        }
    }
    if ($html -and ($html.Length -lt 800 -or $html -match '<title>\s*(429|Too Many Requests)')) { $limited = $true; $html = $null }
    [pscustomobject]@{ Html = $html; Limited = $limited; RetryAfter = $retryAfter; Blocked = $false }
}

function Get-ZKVSThemesRobotsRules {
    <# robots.txt de vsthemes.org (cache 7 dias). Devuelve las reglas Allow/Disallow de "User-agent: *". #>
    param([Parameter(Mandatory)][string]$CacheDir, [switch]$OfflineOnly, [string]$RobotsText)
    $rp = Join-Path $CacheDir 'robots.txt'
    $txt = $RobotsText
    if (-not $txt -and (Test-Path -LiteralPath $rp) -and ((Get-Date) - (Get-Item -LiteralPath $rp).LastWriteTime).TotalDays -lt 7) { $txt = Get-Content -LiteralPath $rp -Raw -Encoding UTF8 }
    if (-not $txt -and -not $OfflineOnly) {
        $r = Get-ZKVSThemesDom -Url 'https://vsthemes.org/robots.txt' -CacheDir $CacheDir
        if ($r.Html) { $txt = [Net.WebUtility]::HtmlDecode(($r.Html -replace '<[^>]+>', '')); [IO.File]::WriteAllText($rp, $txt, (New-Object Text.UTF8Encoding($false))) }
    }
    $rules = New-Object System.Collections.Generic.List[object]
    if (-not $txt) { return $null }   # sin robots.txt conocido no se rastrea (se respeta la politica del sitio)
    $inStar = $false
    foreach ($line in ($txt -split "`r?`n")) {
        $l = ($line -replace '#.*$', '').Trim()
        if ($l -match '^(?i)user-agent:\s*(.+)$') { $inStar = ($Matches[1].Trim() -eq '*') ; continue }
        if (-not $inStar) { continue }
        if ($l -match '^(?i)(allow|disallow):\s*(\S*)$' -and $Matches[2]) { $rules.Add([pscustomobject]@{ Allow = ($Matches[1] -ieq 'allow'); Path = $Matches[2] }) }
    }
    , $rules.ToArray()
}

function Test-ZKRobotsAllowed {
    <# Regla mas larga gana (Allow ante empate), con comodines * y $ como en el estandar de robots.txt. #>
    param([Parameter(Mandatory)][string]$Url, $Rules)
    if ($null -eq $Rules) { return $false }
    try { $u = [uri]$Url; $path = $u.AbsolutePath + $u.Query } catch { return $false }
    $best = $null
    foreach ($r in @($Rules)) {
        $rx = '^' + ([regex]::Escape($r.Path) -replace '\\\*', '.*' -replace '\\\$$', '$')
        if ($path -match $rx) {
            if (-not $best -or $r.Path.Length -gt $best.Path.Length -or ($r.Path.Length -eq $best.Path.Length -and $r.Allow)) { $best = $r }
        }
    }
    (-not $best) -or $best.Allow
}

function ConvertFrom-ZKVSThemesListing {
    <# Extrae las fichas reales (id-slug.html) de una pagina de listado: titulo, miniatura y URL. Ignora enlaces de
       navegacion (login, about, privacy...) y fichas de otra categoria. #>
    param([Parameter(Mandatory)][string]$Html, [Parameter(Mandatory)][string]$Base, [Parameter(Mandatory)][string]$Section, [string]$Match)
    $basePath = if ($Match) { $Match } else { ([uri]$Base).AbsolutePath }
    $out = New-Object System.Collections.Generic.List[object]
    $seen = New-Object System.Collections.Generic.HashSet[string]
    $rxCard = '<a href="(https://vsthemes\.org(/en/[^"]+?/(\d+)-([\w-]+)\.html))"[^>]*?title="([^"]*)"[^>]*>\s*<img src="([^"]+)"'
    foreach ($m in [regex]::Matches($Html, $rxCard)) {
        $url = $m.Groups[1].Value; $path = $m.Groups[2].Value
        if (-not $path.StartsWith($basePath)) { continue }
        # Iconos: fuera orbs, temas de WinRAR y paquetes 'ipack' (son instaladores .exe: no se conservaria nada aplicable)
        if ($Section -eq 'icons' -and $path -match '/(startorb|winrar|ipack)/') { continue }
        if (-not $seen.Add($url)) { continue }
        $title = [Net.WebUtility]::HtmlDecode($m.Groups[5].Value)
        if ($title -match '«([^»]+)»') { $title = $Matches[1] }
        $out.Add([pscustomobject]@{ Url = $url; NumId = $m.Groups[3].Value; Slug = $m.Groups[4].Value; Title = $title.Trim(); Thumb = [Net.WebUtility]::HtmlDecode($m.Groups[6].Value) })
    }
    $out.ToArray()
}

function ConvertFrom-ZKVSThemesSitemap {
    <# Extrae fichas de un sitemap de vsthemes.org (<url><loc>…</loc>…<image:loc>…</image:loc></url>), clasificadas por
       sección. Las URL del sitemap no llevan /en/: se usa la versión en inglés /en/<misma ruta>. #>
    param([Parameter(Mandatory)][string]$Xml)
    $map = @(
        @{ Section = 'startbtn';   Rx = '^/icon/startorb/' }
        @{ Section = 'icons';      Rx = '^/icon/(?!startorb/|winrar/|ipack/)' }
        @{ Section = 'cursors';    Rx = '^/cursors/' }
        @{ Section = 'wallpaper';  Rx = '^/wallpapers/' }
        @{ Section = 'sounds';     Rx = '^/themes/sounds/' }
        @{ Section = 'themes_ref'; Rx = '^/themes/windows11/' }
    )
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($m in [regex]::Matches($Xml, '<url><loc>https://vsthemes\.org(/[^<]+?/(\d+)-([\w-]+)\.html)</loc>(.*?)</url>')) {
        $path = $m.Groups[1].Value
        $sec = $null; foreach ($mp in $map) { if ($path -match $mp.Rx) { $sec = $mp.Section; break } }
        if (-not $sec) { continue }
        $img = [regex]::Match($m.Groups[4].Value, '<image:loc>(https://vsthemes\.org/uploads/[^<]+)</image:loc>').Groups[1].Value
        $slug = $m.Groups[3].Value -replace '-', ' '
        $out.Add([pscustomobject]@{ Section = $sec; NumId = $m.Groups[2].Value; Url = "https://vsthemes.org/en$path"
            Title = $(if ($slug) { $slug.Substring(0, 1).ToUpper() + $slug.Substring(1) } else { "VSThemes $($m.Groups[2].Value)" }); Thumb = $img })
    }
    $out.ToArray()
}

function Import-ZKVSThemesSitemap {
    <# Amplía el índice con TODAS las fichas recientes del sitemap oficial de vsthemes.org (permitido y anunciado en su
       robots.txt), ordenadas de la más nueva a la más antigua: miles de diseños reales sin tocar la paginación /page/
       prohibida. Sitemaps cacheados 7 días, pausa de 3-5 s entre descargas y parada ante un 429. #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)]$IndexedItems, $Rules, [int]$MaxPerSection = 1500, [int]$MinDelayMs = 3000, [int]$MaxDelayMs = 5000)
    $cacheDir = Join-Path $Root 'cache\vsthemes'
    $added = @{}
    $limited = $false
    $candidates = New-Object System.Collections.Generic.List[object]
    foreach ($sm in 'news_pages.xml', 'news_pages2.xml', 'news_pages3.xml') {
        $url = "https://vsthemes.org/$sm"
        if ($Rules -and -not (Test-ZKRobotsAllowed -Url $url -Rules $Rules)) { continue }
        $cf = Join-Path $cacheDir "sitemap_$($sm -replace '\.xml$', '').xml"
        $xml = $null
        if ((Test-Path $cf) -and ((Get-Date) - (Get-Item $cf).LastWriteTime).TotalDays -lt 7) { $xml = [IO.File]::ReadAllText($cf) }
        else {
            Start-Sleep -Milliseconds (Get-Random -Minimum $MinDelayMs -Maximum ($MaxDelayMs + 1))
            $r = Get-ZKVSThemesDom -Url $url -CacheDir $cacheDir -TimeoutMs 90000
            if ($r.Blocked) { break }
            if ($r.Limited) { $limited = $true; break }
            $xml = $r.Html
            if ($xml) { [IO.File]::WriteAllText($cf, $xml, (New-Object Text.UTF8Encoding($false))) }
        }
        if (-not $xml) { continue }
        foreach ($e in @(ConvertFrom-ZKVSThemesSitemap -Xml $xml)) {
            if ($IndexedItems.Contains($e.Section)) { $candidates.Add($e) }
        }
    }
    # Indexar en O(N) con List + HashSet, priorizando las fichas más recientes (NumId descendente)
    $lists = @{}; $seen = @{}
    foreach ($sk in @($IndexedItems.Keys)) {
        $l = New-Object System.Collections.Generic.List[object]
        $s = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
        foreach ($ex in @($IndexedItems[$sk])) {
            if ($ex -and $ex.id -and $s.Add([string]$ex.id)) { $l.Add($ex) }
        }
        $lists[$sk] = $l; $seen[$sk] = $s
    }
    $sorted = @($candidates | Sort-Object { [int]$_.NumId } -Descending)
    foreach ($e in $sorted) {
        $l = $lists[$e.Section]; $s = $seen[$e.Section]
        if ($l.Count -ge $MaxPerSection) { continue }
        $id = "vst-$($e.Section)-$($e.NumId)"
        if ($s.Contains($id)) { continue }
        if ($Rules -and -not (Test-ZKRobotsAllowed -Url $e.Url -Rules $Rules)) { continue }
        [void]$s.Add($id)
        $l.Add([ordered]@{
            id = $id; name = $e.Title
            description = 'Recurso de VSThemes. Clic: abre la ficha y, al pulsar Descargar en tu navegador, ZK-Custom lo importa automáticamente.'
            category = 'VSThemes'; source = 'VSThemes'; page = 0; reference = $e.Url; downloadUrl = $e.Url
            preview = $e.Thumb; vsthemesHydrated = $false
            apply = [ordered]@{ type = 'vsthemes-pending'; section = $e.Section; url = $e.Url; title = $e.Title } })
        $added[$e.Section] = 1 + [int]$added[$e.Section]
    }
    foreach ($sk in @($lists.Keys)) { $IndexedItems[$sk] = $lists[$sk].ToArray() }
    [pscustomobject]@{ Added = $added; RateLimited = $limited }
}

function Get-ZKUserDownloadsFolder {
    <# Devuelve la carpeta real de Descargas del usuario (respeta si la movió a otro disco). #>
    try {
        $reg = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -Name '{374DE290-123F-4565-9164-39C4925E467B}' -ErrorAction SilentlyContinue
        if ($reg -and $reg.'{374DE290-123F-4565-9164-39C4925E467B}') {
            $p = [Environment]::ExpandEnvironmentVariables([string]$reg.'{374DE290-123F-4565-9164-39C4925E467B}')
            if (Test-Path -LiteralPath $p) { return $p }
        }
    } catch { }
    Join-Path $env:USERPROFILE 'Downloads'
}

function Find-ZKNewVSThemesDownload {
    <# Detecta en Descargas un archivo comprimido (.zip/.rar/.7z/.7tsp) nuevo y ya terminado de descargar por el
       navegador del usuario (ignora .crdownload/.part/.tmp, archivos bloqueados o HTML). #>
    param(
        [Parameter(Mandatory)][string]$DownloadsDir,
        [Parameter(Mandatory)][datetime]$Since,
        [string[]]$IgnorePaths = @()
    )
    if (-not (Test-Path -LiteralPath $DownloadsDir)) { return $null }
    $ign = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)
    foreach ($ip in @($IgnorePaths)) { if ($ip) { [void]$ign.Add($ip) } }
    $cutoff = $Since.AddSeconds(-2)
    $cands = @(Get-ChildItem -LiteralPath $DownloadsDir -File -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Extension.ToLowerInvariant() -in '.zip', '.rar', '.7z', '.7tsp' -and
            $_.Length -ge 256 -and
            $_.LastWriteTime -ge $cutoff -and
            (-not $ign.Contains($_.FullName))
        } | Sort-Object @{ Expression = { if ($_.Name -match '(?i)vsthemes') { 0 } else { 1 } } }, LastWriteTime -Descending)
    foreach ($f in $cands) {
        # Si el navegador aún está escribiendo un temporal al lado, esperar al siguiente tick
        if ((Test-Path -LiteralPath ($f.FullName + '.crdownload')) -or (Test-Path -LiteralPath ($f.FullName + '.part')) -or (Test-Path -LiteralPath ($f.FullName + '.tmp'))) { continue }
        try {
            $fs = [IO.File]::Open($f.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
            $fs.Dispose()
        } catch { continue }
        if (Test-ZKArchiveSignature -Path $f.FullName) { return $f.FullName }
    }
    $null
}

function Limit-ZKVSThemesSection {
    <# Recorta una sección del índice: convertidos/importados (payload nativo) y página 1 siempre; del sitemap (page 0)
       solo los primeros hasta llegar a $Max en total. #>
    param([object[]]$Items, [int]$Max = 120)
    $keep = New-Object System.Collections.Generic.List[object]
    $rest = New-Object System.Collections.Generic.List[object]
    foreach ($it in @($Items)) {
        if (-not $it) { continue }
        $isNative = $it.apply -and [string]$it.apply.type -and [string]$it.apply.type -ne 'vsthemes-pending'
        if ($isNative -or [int]$it.page -ge 1) { $keep.Add($it) } else { $rest.Add($it) }
    }
    $room = [Math]::Max(0, $Max - $keep.Count)
    foreach ($it in @($rest.ToArray() | Select-Object -First $room)) { $keep.Add($it) }
    $keep.ToArray()
}

function Invoke-ZKVSThemesCrawl {
    <# Crawler de vsthemes.org que RESPETA robots.txt: solo rastrea las rutas permitidas (la pagina 1 de cada categoria;
       la paginacion /page/, las descargas /dnew/ y las URL con parametros estan prohibidas por el sitio), espera de 3 a
       5 s entre peticiones, se detiene ante un 429 (enfriamiento minimo de 60 s o el Retry-After) y cachea 24 h.
       Nunca descarga ni conserva .exe/.dll/.msstyles. #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [switch]$OfflineOnly,
        [int]$MinDelayMs = 3000,
        [int]$MaxDelayMs = 5000
    )
    $cacheDir = Join-Path $Root 'cache\vsthemes'
    $dlDir    = Join-Path $cacheDir 'downloads'
    New-Item -ItemType Directory -Force -Path $cacheDir, $dlDir | Out-Null
    $summary = [ordered]@{ startbtn = 0; cursors = 0; icons = 0; animated = 0; wallpaper = 0; sounds = 0; themes_ref = 0; cached = 0; fetched = 0; thumbs = 0; sitemapAdded = 0; skippedByRobots = 0; unreachable = $false; budgetStop = $false; waitMessage = ''; waitUntil = $null; budgetUsed = 0; budget = 0; purgedUnsafe = 0; indexedTotal = 0; rateLimited = $false; cooldownUntil = $null; errors = @() }
    $idxPath = Join-Path $Root 'catalog\generated\vsthemes-index.json'
    $indexedItems = [ordered]@{ startbtn = @(); icons = @(); cursors = @(); animated = @(); wallpaper = @(); sounds = @(); themes_ref = @() }
    if (Test-Path -LiteralPath $idxPath) {
        try {
            $oldIdx = Get-Content -LiteralPath $idxPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($sk in @($indexedItems.Keys)) { if ($oldIdx.sections.PSObject.Properties[$sk]) { $indexedItems[$sk] = @($oldIdx.sections.$sk) } }
        } catch { }
    }
    if ($OfflineOnly) {
        foreach ($sk in $indexedItems.Keys) { $summary[$sk] = @($indexedItems[$sk]).Count; $summary.indexedTotal += $summary[$sk] }
        return [pscustomobject]$summary
    }

    # Pausa activa o presupuesto del día agotado: no se toca la red y la app avisa de cuándo se reintenta
    [void](Get-ZKVSThemesNetStatePath -Root $Root)
    $wait = Get-ZKVSThemesWait -Root $Root
    if ($wait) {
        $summary.rateLimited = ($wait.Reason -in '429', 'timeout'); $summary.waitMessage = $wait.Message; $summary.waitUntil = $wait.Until.ToString('o')
        $summary.cooldownUntil = $wait.Until.ToString('dd/MM HH:mm'); $summary.errors += $wait.Message
        foreach ($sk in $indexedItems.Keys) { $summary[$sk] = @($indexedItems[$sk]).Count; $summary.indexedTotal += $summary[$sk] }
        return [pscustomobject]$summary
    }

    $rules = Get-ZKVSThemesRobotsRules -CacheDir $cacheDir
    if ($null -eq $rules) {
        $summary.errors += 'No se pudo leer robots.txt de vsthemes.org: no se rastrea nada (política del sitio desconocida)'
        foreach ($sk in $indexedItems.Keys) { $summary[$sk] = @($indexedItems[$sk]).Count; $summary.indexedTotal += $summary[$sk] }
        return [pscustomobject]$summary
    }

    $first = $true
    $netFails = 0
    $thumbFails = 0   # 3 fallos seguidos = el servidor de imágenes no responde: se deja para la próxima sincronización
    foreach ($t in $script:ZKVstTargets) {
        $url = $t.Base
        if (-not (Test-ZKRobotsAllowed -Url $url -Rules $rules)) { $summary.skippedByRobots++; continue }
        $cf = Join-Path $cacheDir (($t.Section + '_' + (([uri]$url).AbsolutePath -replace '[^\w]+', '_')).Trim('_') + '.html')
        $html = $null
        if ((Test-Path $cf) -and ((Get-Date) - (Get-Item $cf).LastWriteTime).TotalHours -lt 24) {
            $html = Get-Content $cf -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
            $summary.cached++
        } else {
            if (-not $first) { Start-Sleep -Milliseconds (Get-Random -Minimum $MinDelayMs -Maximum ($MaxDelayMs + 1)) }
            $first = $false
            $r = Get-ZKVSThemesDom -Url $url -CacheDir $cacheDir
            if ($r.Blocked) { $summary.budgetStop = $true; break }
            if ($r.Limited) {
                [void](Register-ZKVSThemesNetEvent -Kind limited -RetryAfter ([int]$r.RetryAfter) -Root $Root)
                $summary.rateLimited = $true
                break
            }
            $html = $r.Html
            if ($html) { [IO.File]::WriteAllText($cf, $html, (New-Object Text.UTF8Encoding($false))); $summary.fetched++ }
            # Sitio caído o sin respuesta: 2 conexiones fallidas seguidas detienen la sincronización (se reintenta otro día)
            if (-not $html) { $netFails++; if ($netFails -ge 2) { [void](Register-ZKVSThemesNetEvent -Kind timeout -Root $Root); $summary.unreachable = $true; break } } else { $netFails = 0 }
        }
        if (-not $html) { continue }

        $secList = New-Object System.Collections.Generic.List[object]
        $seenUrls = New-Object System.Collections.Generic.HashSet[string]
        foreach ($ex in @($indexedItems[$t.Section])) {
            # Limpia entradas antiguas que no eran fichas reales (login.html, about.html...)
            # Paquetes importados a mano o ya convertidos (payload nativo): se conservan SIEMPRE, aunque no tengan ficha
            if ($ex -and $ex.apply -and [string]$ex.apply.type -and [string]$ex.apply.type -ne 'vsthemes-pending') { $secList.Add($ex); if ($ex.reference) { [void]$seenUrls.Add([string]$ex.reference) }; continue }
            if ($ex -and $ex.reference -and ([string]$ex.reference -match '/\d+-[\w-]+\.html$') -and ([string]$ex.reference -notmatch '/(winrar|ipack)/') -and $seenUrls.Add([string]$ex.reference)) { $secList.Add($ex) }
        }
        foreach ($c in @(ConvertFrom-ZKVSThemesListing -Html $html -Base $t.Base -Section $t.Section -Match ([string]$t.Match))) {
            if (-not $seenUrls.Add($c.Url)) { continue }
            $secList.Add([ordered]@{
                id               = "vst-$($t.Section)-$($c.NumId)"
                name             = $c.Title
                description      = 'Recurso de VSThemes. Clic: abre la ficha y, al pulsar Descargar en tu navegador, ZK-Custom lo importa automáticamente.'
                category         = 'VSThemes'
                source           = 'VSThemes'
                page             = 1
                reference        = $c.Url
                downloadUrl      = $c.Url
                preview          = $c.Thumb
                vsthemesHydrated = $false
                apply            = [ordered]@{ type = 'vsthemes-pending'; section = $t.Section; url = $c.Url; title = $c.Title }
            })
        }
        $indexedItems[$t.Section] = $secList.ToArray()
        $summary[$t.Section] = $secList.Count
        # Miniaturas en local (assets\thumbs\vsthemes\): pausa corta entre imágenes
        foreach ($ni in $secList.ToArray()) {
            $nid = [string]$ni.id; $nu = [string]$ni.preview
            # Máximo 60 por sincronización y parada tras 3 fallos seguidos: el resto se guarda al verlas (assets\thumbs\)
            if ($summary.thumbs -lt 60 -and $thumbFails -lt 3 -and $nu -match '^https://' -and -not (Test-Path -LiteralPath (Get-ZKVSThemesThumbPath -Root $Root -Id $nid))) {
                if (Save-ZKVSThemesThumb -Root $Root -Id $nid -Url $nu) { $summary.thumbs++; $thumbFails = 0 }
                else { $thumbFails++; if ($thumbFails -ge 3 -and -not (Get-ZKVSThemesWait -Root $Root)) { [void](Register-ZKVSThemesNetEvent -Kind timeout -Root $Root); $summary.unreachable = $true } }
                Start-Sleep -Milliseconds (Get-Random -Minimum 250 -Maximum 450)
            }
        }
    }
    # Más allá de la página 1: sitemap oficial (permitido). La paginación /page/ sigue prohibida y no se usa.
    if (-not $summary.rateLimited -and -not $summary.unreachable -and -not $summary.budgetStop) {
        $smRes = Import-ZKVSThemesSitemap -Root $Root -IndexedItems $indexedItems -Rules $rules -MinDelayMs $MinDelayMs -MaxDelayMs $MaxDelayMs
        foreach ($sk in @($smRes.Added.Keys)) { $summary[$sk] = @($indexedItems[$sk]).Count }
        $summary.sitemapAdded = (@($smRes.Added.Values) | Measure-Object -Sum).Sum
        if ($smRes.RateLimited) { [void](Register-ZKVSThemesNetEvent -Kind limited -Root $Root); $summary.rateLimited = $true }
    }
    # Paginas 2-8: robots.txt de vsthemes.org prohibe /*/page/ -> se contabilizan como omitidas por politica del sitio
    foreach ($t in $script:ZKVstTargets) { foreach ($pg in 2..8) { if (-not (Test-ZKRobotsAllowed -Url "$($t.Base)page/$pg/" -Rules $rules)) { $summary.skippedByRobots++ } } }

    # Límite firme al guardar: se conservan SIEMPRE los paquetes ya convertidos/importados y las fichas de la página 1;
    # de las del sitemap, como mucho hasta completar 120 por sección
    foreach ($sk in @($indexedItems.Keys)) { $indexedItems[$sk] = @(Limit-ZKVSThemesSection -Items @($indexedItems[$sk]) -Max 120) }
    $totalIdx = 0
    foreach ($sk in $indexedItems.Keys) { $totalIdx += @($indexedItems[$sk]).Count }
    $summary.indexedTotal = $totalIdx
    $idxObj = [ordered]@{ updatedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); total = $totalIdx; sections = $indexedItems }
    New-Item -ItemType Directory -Force -Path (Split-Path $idxPath) | Out-Null
    [IO.File]::WriteAllText($idxPath, (ConvertTo-Json $idxObj -Depth 8), (New-Object Text.UTF8Encoding($false)))
    if (-not $summary.rateLimited -and -not $summary.unreachable) {
        [IO.File]::WriteAllText((Join-Path $cacheDir '_last_sync.txt'), (Get-Date -Format 'o'), (New-Object Text.UTF8Encoding($false)))
        if (-not $summary.budgetStop -and $summary.fetched -gt 0) { [void](Register-ZKVSThemesNetEvent -Kind ok -Root $Root) }
    }
    $endWait = Get-ZKVSThemesWait -Root $Root
    if ($endWait) { $summary.waitMessage = $endWait.Message; $summary.waitUntil = $endWait.Until.ToString('o'); $summary.cooldownUntil = $endWait.Until.ToString('dd/MM HH:mm') }
    $nsEnd = Get-ZKVSThemesNetState -Root $Root; $summary.budgetUsed = $nsEnd.used; $summary.budget = $nsEnd.budget
    foreach ($bad in @(Get-ChildItem -LiteralPath $dlDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension.ToLowerInvariant() -in '.exe','.dll','.msstyles' })) {
        Remove-Item -LiteralPath $bad.FullName -Force -ErrorAction SilentlyContinue
        $summary.purgedUnsafe++
    }
    Remove-Item -LiteralPath (Join-Path $env:TEMP 'zk-vsthemes-edge') -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Join-Path $cacheDir 'edge-profile') -Recurse -Force -ErrorAction SilentlyContinue   # perfiles de versiones anteriores
    [pscustomobject]$summary
}

function Get-ZKVSThemesThumbPath {
    <# Ruta local persistente de la miniatura de una ficha (assets\thumbs\vsthemes\<id>.png). No vive en cache\: la
       limpieza de caché no la borra. #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Id)
    Join-Path $Root ("assets\thumbs\vsthemes\" + ($Id -replace '[^\w\-]+', '_') + '.png')
}

function Save-ZKVSThemesThumb {
    <# Descarga la miniatura (WebP/JPG/PNG) y la guarda como PNG local de 480 px de ancho como máximo (WIC decodifica
       WebP de forma nativa en Windows 11). Devuelve la ruta relativa a catalog\ para las tarjetas, o $null. #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Id, [string]$Url)
    $dst = Get-ZKVSThemesThumbPath -Root $Root -Id $Id
    $rel = '..\' + $dst.Substring($Root.Length).TrimStart('\')
    if (Test-Path -LiteralPath $dst) { return $rel }
    if (-not $Url -or $Url -notmatch '^https://([\w-]+\.)?vsthemes\.org/') { return $null }
    if (-not (Request-ZKVSThemesSlot -Root $Root)) { return $null }
    $tmp = Join-Path $env:TEMP ('zk-vst-thumb-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    if (([uri]$Url).Host -eq 'vsthemes.org') {
        # El dominio principal no responde a clientes HTTP simples (se agota el tiempo): se usa Edge (HTTP/1.1), que sí
        # funciona, capturando la imagen en una página local de 480x270
        $edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
        if (-not $edge) { return $null }
        $wrap = "$tmp.html"; $shot = "$tmp.png"
        [IO.File]::WriteAllText($wrap, "<html><body style=`"margin:0;background:#16161E`"><img src=`"$Url`" style=`"width:100vw;height:100vh;object-fit:cover`"></body></html>", (New-Object Text.UTF8Encoding($false)))
        try {
            $psi = New-Object Diagnostics.ProcessStartInfo
            $psi.FileName = $edge
            $psi.Arguments = "--headless=new --disable-gpu --disable-http2 --no-first-run --hide-scrollbars --mute-audio --user-data-dir=`"$(Join-Path $env:TEMP 'zk-vsthemes-edge')`" --window-size=480,270 --virtual-time-budget=4000 --screenshot=`"$shot`" `"$(([uri]$wrap).AbsoluteUri)`""
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardOutput = $true
            $pr = [Diagnostics.Process]::Start($psi); [void]$pr.StandardOutput.ReadToEndAsync(); [void]$pr.StandardError.ReadToEndAsync()
            if (-not $pr.WaitForExit(25000)) { try { $pr.Kill() } catch { } }
            # Una captura casi vacía (< 3 KB) es el fondo liso: la imagen no cargó
            if ((Test-Path -LiteralPath $shot) -and (Get-Item -LiteralPath $shot).Length -gt 3000) {
                New-Item -ItemType Directory -Force -Path (Split-Path $dst) | Out-Null
                Move-Item -LiteralPath $shot -Destination $dst -Force
                return $rel
            }
            return $null
        } catch { return $null } finally { Remove-Item -LiteralPath $wrap, $shot -Force -ErrorAction SilentlyContinue }
    }
    try {
        if ($Url -match '\.webp(\?|$)' -and (Get-Command Get-ZKOsCapabilities -ErrorAction SilentlyContinue) -and -not (Get-ZKOsCapabilities).SupportsWicWebP) {
            return $null   # Windows 10 sin codec WebP WIC: evitar excepcion silenciosa de BitmapDecoder
        }
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $Url -OutFile $tmp -UseBasicParsing -TimeoutSec 15 -Headers @{ 'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'; 'Referer' = 'https://vsthemes.org/' }
        Add-Type -AssemblyName PresentationCore, WindowsBase
        $fs = [IO.File]::OpenRead($tmp)
        try {
            $dec = [Windows.Media.Imaging.BitmapDecoder]::Create($fs, 'None', 'OnLoad')
            $frame = $dec.Frames[0]
            $scale = [Math]::Min(1.0, 480.0 / [Math]::Max(1, $frame.PixelWidth))
            $src = if ($scale -lt 1.0) { New-Object Windows.Media.Imaging.TransformedBitmap $frame, (New-Object Windows.Media.ScaleTransform $scale, $scale) } else { $frame }
            $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
            $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($src))
            New-Item -ItemType Directory -Force -Path (Split-Path $dst) | Out-Null
            $ms = New-Object IO.MemoryStream; $enc.Save($ms); [IO.File]::WriteAllBytes($dst, $ms.ToArray()); $ms.Dispose()
        } finally { $fs.Dispose() }
        $rel
    } catch { $null } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}

function Sync-ZKVSThemesThumbs {
    <# Guarda en local las miniaturas de todas las fichas (índice + semilla) que aún no las tengan. Pausa corta entre
       descargas para no saturar el servidor de imágenes. #>
    param([Parameter(Mandatory)][string]$Root, [int]$MaxNew = 200, [int]$DelayMs = 350)
    $done = 0; $failed = 0
    foreach ($it in @(Get-ZKVSThemesIndexItems -Root $Root)) {
        if ($done -ge $MaxNew) { break }
        if (-not $it.id -or (Test-Path -LiteralPath (Get-ZKVSThemesThumbPath -Root $Root -Id ([string]$it.id)))) { continue }
        $u = if ($it.previewRemote) { [string]$it.previewRemote } else { [string]$it.preview }
        if ($u -notmatch '^https://') { continue }
        if (Save-ZKVSThemesThumb -Root $Root -Id ([string]$it.id) -Url $u) { $done++ } else { $failed++ }
        Start-Sleep -Milliseconds $DelayMs
    }
    [pscustomobject]@{ Saved = $done; Failed = $failed }
}

function Get-ZKVSThemesIndexItems {
    <# Tarjetas de VSThemes de una seccion: indice sincronizado (catalog\generated\vsthemes-index.json) + semilla
       estatica (catalog\static\vsthemes-seed.json), para que siempre haya tarjetas aunque el servidor limite las
       consultas. Las entradas del indice ganan por id; solo se aceptan fichas reales (/<id>-<slug>.html). #>
    param([Parameter(Mandatory)][string]$Root, [string]$SectionKey = '')
    $out = New-Object System.Collections.Generic.List[object]
    $seen = New-Object System.Collections.Generic.HashSet[string]
    foreach ($src in @((Join-Path $Root 'catalog\generated\vsthemes-index.json'), (Join-Path $Root 'catalog\static\vsthemes-seed.json'))) {
        if (-not (Test-Path -LiteralPath $src)) { continue }
        try {
            $obj = Get-Content -LiteralPath $src -Raw -Encoding UTF8 | ConvertFrom-Json
            if (-not $obj -or -not $obj.sections) { continue }
            foreach ($p in $obj.sections.PSObject.Properties) {
                if ($SectionKey -and $p.Name -ne $SectionKey) { continue }
                foreach ($it in @($p.Value)) {
                    if (-not $it -or -not $it.id) { continue }
                    $isReal = ([string]$it.reference -match '/\d+-[\w-]+\.html$') -or ($it.apply -and $it.apply.type -ne 'vsthemes-pending')
                    if ($isReal -and [string]$it.reference -match '/(winrar|ipack)/') { $isReal = $false }   # instaladores / temas de WinRAR: no aplicables
                    if ($isReal -and $seen.Add([string]$it.id)) {
                        # Miniatura local persistente (assets\thumbs\vsthemes\) si ya se descargó: no depende de la red
                        $lt = Join-Path $Root ("assets\thumbs\vsthemes\" + ([string]$it.id -replace '[^\w\-]+', '_') + '.png')
                        if ((Test-Path -LiteralPath $lt) -and [string]$it.preview -match '^https?://') {
                            $it | Add-Member -NotePropertyName previewRemote -NotePropertyValue ([string]$it.preview) -Force
                            $it.preview = '..\' + $lt.Substring($Root.Length).TrimStart('\')
                        }
                        $out.Add($it)
                    }
                }
            }
        } catch { }
    }
    $out.ToArray()
}

function Add-ZKVSThemesIndexItem {
    <# Inserta (o reemplaza por id) una tarjeta en vsthemes-index.json: se usa al importar un paquete descargado a mano. #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Section, [Parameter(Mandatory)]$Item)
    $idxPath = Join-Path $Root 'catalog\generated\vsthemes-index.json'
    $obj = $null
    if (Test-Path -LiteralPath $idxPath) { try { $obj = Get-Content -LiteralPath $idxPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $obj = $null } }
    $secs = [ordered]@{}
    if ($obj -and $obj.sections) { foreach ($p in $obj.sections.PSObject.Properties) { $secs[$p.Name] = @($p.Value) } }
    $list = @(@($secs[$Section]) | Where-Object { $_ -and [string]$_.id -ne [string]$Item.id })
    $secs[$Section] = @(@($Item) + $list)
    $total = 0; foreach ($k in $secs.Keys) { $total += @($secs[$k]).Count }
    New-Item -ItemType Directory -Force -Path (Split-Path $idxPath) | Out-Null
    [IO.File]::WriteAllText($idxPath, (ConvertTo-Json ([ordered]@{ updatedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); total = $total; sections = $secs }) -Depth 10), (New-Object Text.UTF8Encoding($false)))
    $true
}

function Test-ZKVSThemesAutoSyncNeeded {
    param([Parameter(Mandatory)][string]$Root)
    if (Get-ZKVSThemesWait -Root $Root) { return $false }   # en pausa o sin presupuesto: no se reintenta
    $stamp = Join-Path $Root 'cache\vsthemes\_last_sync.txt'
    if (-not (Test-Path -LiteralPath $stamp)) { return $true }
    try { (((Get-Date) - (Get-Item -LiteralPath $stamp).LastWriteTime).TotalHours -ge 24) } catch { $true }
}

# Test-ZKArchiveSignature se importa desde modules\ArchiveSafe.psm1.

function Resolve-ZKVSThemesDownloadUrl {
    <# Devuelve la URL del comprimido descargable a partir de la ficha .html de vsthemes.org (o la misma URL si ya
       apunta a un .zip/.rar/.7z). Solo se aceptan enlaces https de vsthemes.org y sus subdominios. Con -Html se
       analiza ese contenido sin conectarse (pruebas sin conexion). #>
    param([Parameter(Mandatory)][string]$Url, [string]$Html, [string]$RobotsText)
    $isAllowed = {
        param([string]$u)
        try { $x = [uri]$u; return ($x.Scheme -eq 'https' -and $x.Host -match '(^|\.)vsthemes\.org$') } catch { return $false }
    }
    if (-not (& $isAllowed $Url)) { return $null }
    # robots.txt del sitio: nunca se siguen rutas prohibidas (/dnew/, /go/, URL con parametros...)
    $rbRules = Get-ZKVSThemesRobotsRules -CacheDir (Join-Path $env:TEMP 'zk-vsthemes-robots') -OfflineOnly:([bool]$Html) -RobotsText $RobotsText
    if ($null -ne $rbRules -and -not (Test-ZKRobotsAllowed -Url $Url -Rules $rbRules)) { return $null }
    if ($Url -match '\.(zip|rar|7z)(\?|$)') { return $Url }
    if (-not $Html -and -not (Request-ZKVSThemesSlot)) { return $null }
    if (-not $Html) {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $Html = (Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 20 -Headers @{ 'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36' }).Content
        } catch { $Html = $null }
    }
    if (-not $Html) { return $null }
    $base = [uri]$Url
    $cands = New-Object System.Collections.Generic.List[string]
    foreach ($rx in @('href="([^"]+?\.(?:zip|rar|7z)(?:\?[^"]*)?)"',
                      'href="([^"]*(?:/engine/download\.php|[?&]do=download|/download/)[^"]*)"')) {
        foreach ($m in [regex]::Matches($Html, $rx, 'IgnoreCase')) {
            $raw = [Net.WebUtility]::HtmlDecode($m.Groups[1].Value)
            try { $abs = (New-Object Uri($base, $raw)).AbsoluteUri } catch { continue }
            $okRobots = ($null -eq $rbRules) -or (Test-ZKRobotsAllowed -Url $abs -Rules $rbRules)
            if ((& $isAllowed $abs) -and $okRobots -and -not $cands.Contains($abs)) { $cands.Add($abs) }
        }
    }
    if ($cands.Count) { return $cands[0] }
    $null
}

function Set-ZKVSThemesIndexItemReady {
    <# Persiste en vsthemes-index.json que un recurso ya se descargo y convirtio: la tarjeta pasa a tener su payload
       nativo (wallpaper-local, cursor-local, icon-dll, sounds, animated) y deja de depender de la red. #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Id, [Parameter(Mandatory)]$Payload, [string]$Preview)
    $idxPath = Join-Path $Root 'catalog\generated\vsthemes-index.json'
    if (-not (Test-Path -LiteralPath $idxPath)) { return $false }
    try {
        $obj = Get-Content -LiteralPath $idxPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $hit = $false
        foreach ($sp in $obj.sections.PSObject.Properties) {
            foreach ($it in @($sp.Value)) {
                if ($it -and [string]$it.id -eq $Id) {
                    $it.apply = $Payload
                    $it.vsthemesHydrated = $true
                    $it.description = 'Recurso de VSThemes descargado y convertido (listo sin conexión).'
                    if ($Preview) { if ($it.PSObject.Properties['preview']) { $it.preview = $Preview } else { $it | Add-Member -NotePropertyName preview -NotePropertyValue $Preview } }
                    $hit = $true
                }
            }
        }
        if ($hit) { [IO.File]::WriteAllText($idxPath, (ConvertTo-Json $obj -Depth 10), (New-Object Text.UTF8Encoding($false))) }
        $hit
    } catch { $false }
}

function Ensure-ZKVSThemeItemReady {
    <# Hidratacion bajo demanda (paginas 4-8 o descarga diferida): descarga/extrae de forma segura con tar.exe
       (conservando solo la lista blanca y eliminando .exe/.dll/.msstyles + archivo comprimido) y convierte
       el recurso al formato nativo 100% aplicable de ZK-Custom segun su seccion. #>
    param(
        [Parameter(Mandatory)]$Item,
        [Parameter(Mandatory)][string]$Root,
        [string]$LocalArchivePath = '',
        [switch]$OfflineOnly,
        # V2-009: raiz de los destinos (por defecto <Root>\assets): imported\icons|cursors|wallpapers, sounds\imported,
        # animated y orbs\library. -SelfTest la apunta a $env:TEMP. Vacia = error, nunca cae a la real
        [string]$AssetsDir
    )
    if ($PSBoundParameters.ContainsKey('AssetsDir') -and [string]::IsNullOrWhiteSpace($AssetsDir)) {
        throw 'Ensure-ZKVSThemeItemReady: -AssetsDir se paso vacio; no se usa la carpeta assets real del repositorio en su lugar.'
    }
    $assetsRoot = if ($PSBoundParameters.ContainsKey('AssetsDir')) { $AssetsDir } else { Join-Path $Root 'assets' }
    $sec = if ($Item.apply -and $Item.apply.section) { [string]$Item.apply.section } elseif ($Item.section) { [string]$Item.section } else { 'wallpaper' }
    $title = if ($Item.name) { [string]$Item.name } else { 'vst-item' }
    $slug = ($title -replace '[^\w\-]+', '-').Trim('-').ToLowerInvariant()
    if (-not $slug) { $slug = 'vst-' + (Get-Date -Format 'HHmmss') }

    $dlDir = Join-Path $Root 'cache\vsthemes\downloads'
    $workDir = Join-Path $Root ("cache\vsthemes\hydrate_" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $dlDir, $workDir | Out-Null

    $archivePath = $LocalArchivePath
    $failReason = 'Archivo no disponible para hidratación'
    if (-not $archivePath -and -not $OfflineOnly -and $Item.downloadUrl) {
        try {
            # El indice guarda la URL de la FICHA (.html); el comprimido real se resuelve leyendo esa pagina
            [void](Get-ZKVSThemesNetStatePath -Root $Root)
            $netWait = Get-ZKVSThemesWait -Root $Root
            $arcUrl = if ($netWait) { $null } else { Resolve-ZKVSThemesDownloadUrl -Url ([string]$Item.downloadUrl) }
            if ($netWait) { $failReason = $netWait.Message }
            if (-not $arcUrl) { if (-not $netWait) { $failReason = 'La ficha de VSThemes no ofrece un enlace de descarga directo (o el sitio limitó las peticiones)' } }
            elseif (-not (Request-ZKVSThemesSlot -Root $Root)) { $failReason = (Get-ZKVSThemesWait -Root $Root).Message }
            else {
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $tmpArch = Join-Path $dlDir "$slug.bin"
                Invoke-WebRequest -Uri $arcUrl -OutFile $tmpArch -UseBasicParsing -Headers @{ 'User-Agent' = 'Mozilla/5.0 zk-custom'; 'Referer' = [string]$Item.downloadUrl } -TimeoutSec 30
                if (Test-Path -LiteralPath $tmpArch) {
                    if (Test-ZKArchiveSignature -Path $tmpArch) { $archivePath = $tmpArch }
                    else { Remove-Item -LiteralPath $tmpArch -Force -ErrorAction SilentlyContinue; $failReason = 'La descarga no es un archivo comprimido válido (.zip/.rar/.7z); se descartó' }
                }
            }
        } catch { $archivePath = ''; $failReason = "Sin conexión con VSThemes: $($_.Exception.Message)" }
    } elseif (-not $archivePath -and $OfflineOnly) { $failReason = 'Modo sin conexión: no se descarga nada' }
    if (-not $archivePath -or -not (Test-Path -LiteralPath $archivePath)) {
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
        return [pscustomobject]@{ Ready = $false; Reason = $failReason; Item = $Item; PurgedUnsafe = 0 }
    }

    # Extraccion estricta con lista blanca (0 .exe/.dll/.msstyles externos conservados)
    $extRes = Expand-ZKSafeArchive -ArchivePath $archivePath -DestDir $workDir
    $readyPayload = $null; $extraMeta = @{}; $secFailReason = $null
    try {
        switch ($sec) {
            'icons' {
                . (Join-Path $Root 'modules\IconTools.ps1')
                if (Get-ChildItem -LiteralPath $workDir -Recurse -Filter '*.ico' -File -ErrorAction SilentlyContinue | Select-Object -First 1) {
                    $dllRes = Build-ZKIconPackDll -IcoDir $workDir -PackName $slug -Root $Root -IconsDir (Join-Path $assetsRoot 'imported\icons')
                    $readyPayload = [ordered]@{ type = 'icon-dll'; dll = $dllRes.DllPath; pack = $dllRes.PackName; preview = $dllRes.PreviewPath }
                    $extraMeta = @{ DllPath = $dllRes.DllPath; IconCount = $dllRes.IconCount }
                } elseif (Get-ChildItem -LiteralPath $workDir -Recurse -Filter '*.res' -File -ErrorAction SilentlyContinue | Select-Object -First 1) {
                    # Pack 7tsp: una DLL limpia por archivo de Windows, redirigidas por icon-resource-redirect
                    $t7 = Build-ZKIconDllsFrom7tsp -ResDir $workDir -PackName $slug -Root $Root -IconsDir (Join-Path $assetsRoot 'imported\icons')
                    if ($t7.Redirects.Count) {
                        $readyPayload = [ordered]@{ type = 'icon-dll'; dll = $t7.DllPath; pack = $t7.PackName; preview = $t7.PreviewPath
                            redirects = @($t7.Redirects | ForEach-Object { [ordered]@{ original = $_.Original; redirect = $_.Redirect } }) }
                    }
                    $extraMeta = @{ DllPath = $t7.DllPath; IconCount = $t7.IconCount; Redirects = $t7.Redirects.Count }
                }
            }
            'startbtn' {
                . (Join-Path $Root 'modules\OrbArt.ps1')
                . (Join-Path $Root 'modules\OrbPremium.ps1')
                $orbRes = Import-ZKVSThemesOrbPack -SourceDir $workDir -PackName $title -Root $Root -LibraryDir (Join-Path $assetsRoot 'orbs\library')
                # Ningún orb válido: no se da por bueno (antes se mostraba «0 orbs añadidos» sin explicar por qué)
                if ($orbRes.Count -gt 0) { $readyPayload = [ordered]@{ type = 'orb'; mode = $orbRes.Mode; count = $orbRes.Count; cards = $orbRes.Cards } }
                else { $secFailReason = "Ningún orb válido en el paquete ($($orbRes.Rejected) imagen(es) rechazadas). Ejemplo: $($orbRes.Reason)" }
                $extraMeta = @{ OrbMode = $orbRes.Mode; OrbCount = $orbRes.Count }
            }
            'cursors' {
                $curDest = Join-Path $assetsRoot "imported\cursors\$slug"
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
                $sndDest = Join-Path $assetsRoot "sounds\imported\$slug"
                New-Item -ItemType Directory -Force -Path $sndDest | Out-Null
                . (Join-Path $Root 'modules\22-Sounds.ps1') -Config $null -Root $Root
                $wCount = 0
                foreach ($wf in @(Get-ChildItem -LiteralPath $workDir -Recurse -Filter '*.wav' -File)) {
                    [void](ConvertTo-ZKNormalizedWav -InputPath $wf.FullName -OutputPath (Join-Path $sndDest $wf.Name) -PeakRatio 0.90)
                    $wCount++
                }
                # BUG-011: sin ningún .wav no hay pack; antes se creaba una tarjeta vacía que sonaba como Windows por defecto
                if ($wCount -gt 0) { $readyPayload = [ordered]@{ type = 'sounds'; scheme = $slug } }
                else {
                    if (-not (Get-ChildItem -LiteralPath $sndDest -Force -ErrorAction SilentlyContinue | Select-Object -First 1)) { Remove-Item -LiteralPath $sndDest -Force -ErrorAction SilentlyContinue }
                    $secFailReason = 'El paquete no trae ningún sonido .wav (ZK-Custom solo conserva .wav; .mp3, .exe e instaladores se descartan)'
                }
                $extraMeta = @{ WavCount = $wCount }
            }
            'animated' {
                $vid = Get-ChildItem -LiteralPath $workDir -Recurse -File | Where-Object { $_.Extension -in '.mp4','.webm' } | Select-Object -First 1
                if ($vid) {
                    $dstDir = Join-Path $assetsRoot 'animated'; New-Item -ItemType Directory -Force -Path $dstDir | Out-Null
                    $dstVid = Join-Path $dstDir "$slug$($vid.Extension)"
                    Copy-Item -LiteralPath $vid.FullName -Destination $dstVid -Force
                    $readyPayload = [ordered]@{ type = 'animated'; style = 'video'; file = "assets/animated/$slug$($vid.Extension)" }
                }
            }
            default {
                $img = Get-ChildItem -LiteralPath $workDir -Recurse -File | Where-Object { $_.Extension -in '.jpg','.jpeg','.png' } | Select-Object -First 1
                if ($img) {
                    $dstDir = Join-Path $assetsRoot 'imported\wallpapers'; New-Item -ItemType Directory -Force -Path $dstDir | Out-Null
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
        Reason       = $(if ($null -eq $readyPayload) { if ($secFailReason) { $secFailReason } else { 'El paquete no contenía recursos aplicables para esta sección (solo se conservan imágenes, cursores, iconos, vídeos y .wav)' } } else { '' })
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
        [switch]$OfflineOnly,
        # Carpeta donde escribir search-index.json (por defecto catalog\generated\). -SelfTest pasa una temporal
        [string]$IndexOutDir,
        # V2-005: origen (packs) y destino («Mis orbs») de la importacion de orbs. Van juntas: con ellas la
        # sincronizacion no toca assets\orbs\ (Build-Catalog.ps1 recibe -SkipOrbAssets). -SelfTest las apunta a $env:TEMP
        [string]$OrbPacksDir,
        [string]$OrbLibraryDir
    )
    $orbIsolated = $PSBoundParameters.ContainsKey('OrbPacksDir') -or $PSBoundParameters.ContainsKey('OrbLibraryDir')
    if ($orbIsolated -and ([string]::IsNullOrWhiteSpace($OrbPacksDir) -or [string]::IsNullOrWhiteSpace($OrbLibraryDir))) {
        throw 'Start-ZKCatalogSyncJob: -OrbPacksDir y -OrbLibraryDir van juntas y no pueden estar vacias (no se usan las carpetas reales en su lugar).'
    }
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($RootArg, $LowArg, $OffArg, $IdxDirArg, $OrbIsoArg, $OrbPacksArg, $OrbLibArg)
        Import-Module (Join-Path $RootArg 'modules\Core.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $RootArg 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking
        . (Join-Path $RootArg 'modules\OrbArt.ps1')
        . (Join-Path $RootArg 'modules\OrbPremium.ps1')

        $packsAdded = 0; $orbErr = $null
        try {
            $orbArgs = @{ Root = $RootArg }
            if ($OrbIsoArg) { $orbArgs.PacksDir = $OrbPacksArg; $orbArgs.LibraryDir = $OrbLibArg }
            $pk = Import-ZKOrbPacksFromFolder @orbArgs
            if ($pk) { $packsAdded = if ($null -ne $pk.Imported) { [int]$pk.Imported } else { [int]$pk.Added } }
        } catch { $orbErr = $_.Exception.Message }

        $vsRes = $null
        if (-not $LowArg -and -not $OffArg) {
            try { $vsRes = Invoke-ZKVSThemesCrawl -Root $RootArg } catch { $vsRes = $null }
        }

        $idxOk = $false
        try {
            $bcArgs = @{ IndexOnly = $true }
            if ($IdxDirArg) { $bcArgs.IndexOutDir = $IdxDirArg }
            if ($OrbIsoArg) { $bcArgs.SkipOrbAssets = $true }
            & (Join-Path $RootArg 'catalog\Build-Catalog.ps1') @bcArgs | Out-Null
            $idxOk = $true
        } catch { }

        $sumParts = @()
        if ($packsAdded -gt 0) { $sumParts += "+$packsAdded orb(s) locales" }
        if ($vsRes) {
            $vsTotal = [int]$vsRes.startbtn + [int]$vsRes.cursors + [int]$vsRes.icons + [int]$vsRes.wallpaper + [int]$vsRes.sounds + [int]$vsRes.themes_ref
            $sumParts += "VSThemes ($vsTotal fichas: orbs $($vsRes.startbtn), cursores $($vsRes.cursors), iconos $($vsRes.icons), fondos $($vsRes.wallpaper), sonidos $($vsRes.sounds))"
            if ($vsRes.waitMessage) { $sumParts += [string]$vsRes.waitMessage }
            elseif ($vsRes.budget) { $sumParts += "solicitudes hoy: $($vsRes.budgetUsed)/$($vsRes.budget)" }
            if ($vsRes.sitemapAdded) { $sumParts += "+$($vsRes.sitemapAdded) fichas desde el sitemap oficial" }
            if ($vsRes.skippedByRobots) { $sumParts += "$($vsRes.skippedByRobots) página(s) omitidas por robots.txt" }
        }
        if ($idxOk) { $sumParts += 'índice actualizado' }
        $summaryText = if ($sumParts.Count -gt 0) { $sumParts -join ' · ' } else { 'sin cambios nuevos' }

        [pscustomobject]@{
            Mode       = 'sync'
            IndexOk    = $idxOk
            PacksAdded = $packsAdded
            OrbError   = $orbErr
            VSThemes   = $vsRes
            Summary    = $summaryText
            FinishedAt = (Get-Date -Format 'HH:mm:ss')
        }
    }).AddArgument($Root).AddArgument([bool]$LowResources).AddArgument([bool]$OfflineOnly).AddArgument($IndexOutDir).AddArgument([bool]$orbIsolated).AddArgument($OrbPacksDir).AddArgument($OrbLibraryDir)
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
        [Parameter(Mandatory)][string]$Root,
        # V2-009: carpeta padre de los packs (por defecto assets\sounds\imported). -SelfTest usa $env:TEMP; vacia = error
        [string]$SoundsDir
    )
    if ($PSBoundParameters.ContainsKey('SoundsDir') -and [string]::IsNullOrWhiteSpace($SoundsDir)) {
        throw 'Import-ZKVSThemesSoundPack: -SoundsDir se paso vacio; no se usa la carpeta de sonidos real del repositorio en su lugar.'
    }
    $soundsRoot = if ($PSBoundParameters.ContainsKey('SoundsDir')) { $SoundsDir } else { Join-Path $Root 'assets\sounds\imported' }
    $safeName = ($PackName -replace '[^\w\-]+', '-').Trim('-')
    if (-not $safeName) { $safeName = 'soundpack-' + (Get-Date -Format 'HHmmss') }
    $destDir = Join-Path $soundsRoot $safeName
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

Export-ModuleMember -Function Get-ZKPriorityThemes, Get-ZKImportedCatalogPath, Read-ZKImportedCatalogStore, Get-ZKImportedCatalogItems, ConvertTo-ZKCatalogEntryFromSearch, Add-ZKImportedCatalogItems, Save-ZKStartMenuArtFromUrl, Test-ZKCatalogExpandNeeded, Start-ZKAutoCatalogExpand, Start-ZKSectionCatalogExpand, Test-ZKCatalogExpandCompleted, Get-ZKCatalogExpandResult, Expand-ZKSafeArchive, Invoke-ZKVSThemesCrawl, Start-ZKCatalogSyncJob, Test-ZKCatalogSyncCompleted, Get-ZKCatalogSyncResult, Import-ZKVSThemesSoundPack, Import-ZKWindhawkGuideThemes, Get-ZKVSThemesIndexItems, Test-ZKVSThemesAutoSyncNeeded, Ensure-ZKVSThemeItemReady, Resolve-ZKVSThemesDownloadUrl, Test-ZKArchiveSignature, Set-ZKVSThemesIndexItemReady, Add-ZKVSThemesIndexItem, Limit-ZKVSThemesSection, Get-ZKVSThemesNetState, Get-ZKVSThemesNetStatePath, Get-ZKVSThemesWait, Request-ZKVSThemesSlot, Register-ZKVSThemesNetEvent, Save-ZKVSThemesNetState, Get-ZKVSThemesThumbPath, Save-ZKVSThemesThumb, Sync-ZKVSThemesThumbs, Get-ZKVSThemesRobotsRules, Test-ZKRobotsAllowed, ConvertFrom-ZKVSThemesSitemap, Import-ZKVSThemesSitemap, ConvertFrom-ZKVSThemesListing, Get-ZKVSThemesDom, Get-ZKUserDownloadsFolder, Find-ZKNewVSThemesDownload
