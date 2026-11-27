# SearchAgents.psm1 - Agentes inteligentes de búsqueda de personalización para TODAS las secciones (ZK-Custom).
# Arquitectura:
#  1. Router de intención (Resolve-SearchIntent): interpreta lenguaje natural (español/inglés)
#     y extrae color objetivo, paletas cercanas, color Wallhaven, polaridad, acabado y categorías.
#  2. Sub-agentes concurrentes con PowerShell Runspaces (sin bloquear WPF):
#     - Sub-agente Local: distancia cromática (Delta-E / HSL) y metadatos sobre search-index.json (todas las secciones)
#     - Sub-agente Wallhaven: API pública SFW (>= 1920x1080) con etiquetas limpias + parámetro colors (fondos y animados)
#     - Sub-agente DeviantArt Orbs: búsqueda + oEmbed priorizando PNG transparentes y tiras de 3 estados (botón Inicio)
#     - Sub-agente GitHub Packs & Estilos: búsqueda con caché estricta de 24 h en cache\github\ para:
#         * packs de iconos y cursores (solo .zip/.inf seguros, jamás .exe)
#         * Nerd Fonts / fuentes monoespaciadas
#         * estilos de Windhawk en repos oficiales ramensoftware/windows-11-*-styling-guide
#         * packs de fondos animados compatibles con Lively (HTML/GIF/MP4)
#  3. Búsqueda enfocada por sección (Start-ZKSectionWebSearch): permite buscar assets online desde cualquier sección del Wizard.

$script:WallhavenColors = @(
    '660000','990000','cc0000','cc3333','ea4c88','993399','663399','333399',
    '0066cc','0099cc','66cccc','77cc33','669900','336600','666600','999900',
    'cccc33','ffff00','ffcc33','ff9900','ff6600','cc6633','996633','663300',
    '000000','999999','cccccc','ffffff','424153'
)

$script:ColorLexicon = [ordered]@{
    'morado neon'   = @{ hex = '#B5179E'; en = 'purple neon' }
    'violeta neon'  = @{ hex = '#9D4EDD'; en = 'violet neon' }
    'rosa neon'     = @{ hex = '#FF2E97'; en = 'pink neon' }
    'azul neon'     = @{ hex = '#00B4D8'; en = 'blue neon' }
    'verde neon'    = @{ hex = '#00FF41'; en = 'green neon' }
    'verde bosque'  = @{ hex = '#2D6A4F'; en = 'forest green' }
    'verde salvia'  = @{ hex = '#8EC07C'; en = 'sage green' }
    'azul noche'    = @{ hex = '#1D3557'; en = 'midnight blue' }
    'azul hielo'    = @{ hex = '#7DCFFF'; en = 'ice blue' }
    'rojo sangre'   = @{ hex = '#C1121F'; en = 'crimson red' }
    'morado'        = @{ hex = '#9D4EDD'; en = 'purple' }
    'purpura'       = @{ hex = '#9D4EDD'; en = 'purple' }
    'violeta'       = @{ hex = '#8338EC'; en = 'violet' }
    'lavanda'       = @{ hex = '#BB9AF7'; en = 'lavender' }
    'lila'          = @{ hex = '#C77DFF'; en = 'lilac' }
    'magenta'       = @{ hex = '#FF2E97'; en = 'magenta' }
    'fucsia'        = @{ hex = '#FF006E'; en = 'fuchsia' }
    'rosa'          = @{ hex = '#FF6188'; en = 'pink' }
    'azul'          = @{ hex = '#3A86FF'; en = 'blue' }
    'celeste'       = @{ hex = '#7DCFFF'; en = 'sky blue' }
    'cian'          = @{ hex = '#00F0FF'; en = 'cyan' }
    'turquesa'      = @{ hex = '#2EC4B6'; en = 'turquoise' }
    'verde'         = @{ hex = '#40916C'; en = 'green' }
    'esmeralda'     = @{ hex = '#10B981'; en = 'emerald' }
    'bosque'        = @{ hex = '#2D6A4F'; en = 'forest' }
    'rojo'          = @{ hex = '#E53950'; en = 'red' }
    'carmesi'       = @{ hex = '#D90429'; en = 'crimson' }
    'naranja'       = @{ hex = '#FE8019'; en = 'orange' }
    'coral'         = @{ hex = '#FF7849'; en = 'coral' }
    'ambar'         = @{ hex = '#FFB347'; en = 'amber' }
    'dorado'        = @{ hex = '#FABD2F'; en = 'gold' }
    'amarillo'      = @{ hex = '#FFD866'; en = 'yellow' }
    'marron'        = @{ hex = '#8D5B4C'; en = 'brown' }
    'gris'          = @{ hex = '#8B95A5'; en = 'gray' }
    'blanco'        = @{ hex = '#F2F4F8'; en = 'white' }
    'negro'         = @{ hex = '#14161D'; en = 'black' }
    'purple'        = @{ hex = '#9D4EDD'; en = 'purple' }
    'violet'        = @{ hex = '#8338EC'; en = 'violet' }
    'pink'          = @{ hex = '#FF6188'; en = 'pink' }
    'blue'          = @{ hex = '#3A86FF'; en = 'blue' }
    'cyan'          = @{ hex = '#00F0FF'; en = 'cyan' }
    'green'         = @{ hex = '#40916C'; en = 'green' }
    'forest'        = @{ hex = '#2D6A4F'; en = 'forest' }
    'red'           = @{ hex = '#E53950'; en = 'red' }
    'orange'        = @{ hex = '#FE8019'; en = 'orange' }
    'gold'          = @{ hex = '#FABD2F'; en = 'gold' }
    'yellow'        = @{ hex = '#FFD866'; en = 'yellow' }
}

$script:SectionSearchMeta = @{
    wallpaper     = @{ Label = 'Fondos de pantalla';   Sources = @('Local','Wallhaven','GitHubWallpapers') }
    animated      = @{ Label = 'Fondo animado';        Sources = @('Local','GitHubAnimated','Wallhaven') }
    startbtn      = @{ Label = 'Botón Inicio / Orbs';  Sources = @('Local','VSThemes','LocalPacks') }
    icons         = @{ Label = 'Packs de iconos';      Sources = @('Local','GitHubPacks') }
    cursors       = @{ Label = 'Cursores';             Sources = @('Local','GitHubPacks') }
    fonts         = @{ Label = 'Fuentes de terminal';  Sources = @('Local','GitHubFonts') }
    taskbar       = @{ Label = 'Barra de tareas';      Sources = @('Local','GitHubWindhawk') }
    startmenu     = @{ Label = 'Menú Inicio';          Sources = @('Local','GitHubWindhawk') }
    notifications = @{ Label = 'Notificaciones';       Sources = @('Local','GitHubWindhawk') }
    explorer      = @{ Label = 'Explorador';           Sources = @('Local','GitHubWindhawk') }
    settingsapp   = @{ Label = 'App Configuración';    Sources = @('Local','GitHubWindhawk') }
    palette       = @{ Label = 'Paleta de colores';    Sources = @('Local','Wallhaven') }
    effects       = @{ Label = 'Efectos de ventana';   Sources = @('Local','GitHubWindhawk') }
    corners       = @{ Label = 'Esquinas';             Sources = @('Local','GitHubWindhawk') }
    borders       = @{ Label = 'Bordes de ventana';    Sources = @('Local','GitHubWindhawk') }
    menus         = @{ Label = 'Menús contextuales';   Sources = @('Local','GitHubWindhawk') }
    clock         = @{ Label = 'Reloj de la barra';    Sources = @('Local','GitHubWindhawk') }
    lockclock     = @{ Label = 'Reloj de bloqueo';     Sources = @('Local','GitHubWindhawk') }
    trail         = @{ Label = 'Estela del ratón';     Sources = @('Local','GitHubWindhawk') }
    selection     = @{ Label = 'Rectángulo selección'; Sources = @('Local','GitHubWindhawk') }
    tbsize        = @{ Label = 'Tamaño de la barra';   Sources = @('Local','GitHubWindhawk') }
    battery       = @{ Label = 'Batería inalámbrica';  Sources = @('Local') }
    daynight      = @{ Label = 'Día y noche';          Sources = @('Local') }
    themes        = @{ Label = 'Temas listos';         Sources = @('Local','Wallhaven','GitHubPacks','GitHubWindhawk') }
}

function Get-ZKSectionSearchCapabilities {
    <# Devuelve qué fuentes online y locales están disponibles para una sección del Wizard. #>
    param([string]$SectionKey)
    if ($SectionKey -and $script:SectionSearchMeta.ContainsKey($SectionKey)) {
        return [pscustomobject]$script:SectionSearchMeta[$SectionKey]
    }
    [pscustomobject]@{ Label = 'Todas las secciones'; Sources = @('Local','Wallhaven','GitHubPacks','GitHubWindhawk','GitHubFonts') }
}

function Remove-ZKDiacritics([string]$Text) {
    if (-not $Text) { return '' }
    $norm = $Text.Normalize([Text.NormalizationForm]::FormD)
    $sb = New-Object Text.StringBuilder
    foreach ($ch in $norm.ToCharArray()) {
        if ([Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch) -ne [Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$sb.Append($ch)
        }
    }
    $sb.ToString().Normalize([Text.NormalizationForm]::FormC)
}

function ConvertFrom-ZKHexToRgb([string]$Hex) {
    if (-not $Hex) { return @{ R = 0; G = 0; B = 0 } }
    $h = $Hex.Trim().TrimStart('#')
    if ($h.Length -ne 6) { return @{ R = 0; G = 0; B = 0 } }
    @{
        R = [Convert]::ToInt32($h.Substring(0, 2), 16)
        G = [Convert]::ToInt32($h.Substring(2, 2), 16)
        B = [Convert]::ToInt32($h.Substring(4, 2), 16)
    }
}

function ConvertFrom-ZKRgbToHsl([int]$R, [int]$G, [int]$B) {
    $rf = $R / 255.0; $gf = $G / 255.0; $bf = $B / 255.0
    $max = [Math]::Max($rf, [Math]::Max($gf, $bf))
    $min = [Math]::Min($rf, [Math]::Min($gf, $bf))
    $d = $max - $min
    $l = ($max + $min) / 2.0
    $h = 0.0; $s = 0.0
    if ($d -gt 0.0001) {
        $s = if ($l -gt 0.5) { $d / (2.0 - $max - $min) } else { $d / ($max + $min) }
        if ($max -eq $rf)     { $h = (($gf - $bf) / $d) + $(if ($gf -lt $bf) { 6.0 } else { 0.0 }) }
        elseif ($max -eq $gf) { $h = (($bf - $rf) / $d) + 2.0 }
        else                  { $h = (($rf - $gf) / $d) + 4.0 }
        $h *= 60.0
    }
    @{ H = ([int][Math]::Round($h) % 360); S = [int][Math]::Round($s * 100); L = [int][Math]::Round($l * 100) }
}

function ConvertFrom-ZKRgbToLab([int]$R, [int]$G, [int]$B) {
    $lin = { param($c) $v = $c / 255.0; if ($v -gt 0.04045) { [Math]::Pow(($v + 0.055) / 1.055, 2.4) } else { $v / 12.92 } }
    $rl = & $lin $R; $gl = & $lin $G; $bl = & $lin $B
    $x = ($rl * 0.4124 + $gl * 0.3576 + $bl * 0.1805) / 0.95047
    $y = ($rl * 0.2126 + $gl * 0.7152 + $bl * 0.0722) / 1.00000
    $z = ($rl * 0.0193 + $gl * 0.1192 + $bl * 0.9505) / 1.08883
    $f = { param($t) if ($t -gt 0.008856) { [Math]::Pow($t, 1.0 / 3.0) } else { (7.787 * $t) + (16.0 / 116.0) } }
    $fx = & $f $x; $fy = & $f $y; $fz = & $f $z
    @{ L = (116.0 * $fy) - 16.0; A = 500.0 * ($fx - $fy); B = 200.0 * ($fy - $fz) }
}

function Get-ZKColorDeltaE([string]$HexA, [string]$HexB) {
    $a = ConvertFrom-ZKHexToRgb $HexA; $b = ConvertFrom-ZKHexToRgb $HexB
    $la = ConvertFrom-ZKRgbToLab $a.R $a.G $a.B
    $lb = ConvertFrom-ZKRgbToLab $b.R $b.G $b.B
    [Math]::Sqrt([Math]::Pow($la.L - $lb.L, 2) + [Math]::Pow($la.A - $lb.A, 2) + [Math]::Pow($la.B - $lb.B, 2))
}

function Get-ZKWallhavenColor([string]$Hex) {
    if (-not $Hex) { return $null }
    $h = $Hex.Trim().TrimStart('#')
    if ($h.Length -ne 6) { return $null }
    $best = $null; $bestD = [double]::MaxValue
    foreach ($c in $script:WallhavenColors) {
        $d = Get-ZKColorDeltaE "#$h" "#$c"
        if ($d -lt $bestD) { $bestD = $d; $best = $c }
    }
    $best
}

function Resolve-SearchIntent {
    <# Agente Router de Intención: analiza lenguaje natural y produce parámetros estructurados para todos los sub-agentes. #>
    param(
        [Parameter(Mandatory)][string]$Query,
        [Parameter(Mandatory)][string]$Root,
        [string]$SectionScope = ''
    )
    $raw = $Query.Trim()
    $norm = (Remove-ZKDiacritics $raw).ToLowerInvariant()

    # 1. Polaridad (oscuro / claro)
    $polarity = 'any'
    if ($norm -match '\b(oscuro|oscura|dark|noche|night|negro|nocturno|shadow|cyberpunk|neon|amoled|midnight)\b') { $polarity = 'dark' }
    elseif ($norm -match '\b(claro|clara|light|dia|blanco|pastel|suave claro|latte|dawn|clean white)\b') { $polarity = 'light' }

    # 2. Acabado (cristal / mica / sólido)
    $finish = 'any'
    if ($norm -match '\b(cristal|glass|transparente|translucido|acrilico|acrylic|blur|vidrio|liquid|aero|frosty)\b') { $finish = 'glass' }
    elseif ($norm -match '\b(mica)\b') { $finish = 'mica' }
    elseif ($norm -match '\b(solido|solid|mate|flat|opaco|minimalista|minimal|limpio)\b') { $finish = 'solid' }

    # 3. Color objetivo (hex explícito o léxico natural)
    $targetHex = $null; $colorName = $null; $colorEn = ''
    if ($raw -match '#([0-9A-Fa-f]{6})\b') {
        $targetHex = '#' + $Matches[1].ToUpper()
        $colorName = $targetHex
    } else {
        foreach ($k in $script:ColorLexicon.Keys) {
            if ($norm -match "(^|[^a-z])$([regex]::Escape($k))([^a-z]|$)") {
                $targetHex = $script:ColorLexicon[$k].hex
                $colorName = $k
                $colorEn = $script:ColorLexicon[$k].en
                break
            }
        }
    }

    if ($targetHex -and $norm -match '\b(suave|pastel|relajante|soft)\b' -and $norm -notmatch '\bneon\b') {
        $rgb = ConvertFrom-ZKHexToRgb $targetHex
        $mix = if ($polarity -eq 'light') { 225 } else { 90 }
        $targetHex = '#{0:X2}{1:X2}{2:X2}' -f [int]($rgb.R * 0.72 + $mix * 0.28), [int]($rgb.G * 0.72 + $mix * 0.28), [int]($rgb.B * 0.72 + $mix * 0.28)
    }

    # 4. Moods y etiquetas limpias en inglés para APIs externas
    $moods = New-Object System.Collections.Generic.List[string]
    $enTerms = New-Object System.Collections.Generic.List[string]
    if ($colorEn) { $enTerms.Add($colorEn) }
    $vocabMap = @(
        @('neon',       'neon|brillante|glow|laser',          'neon'),
        @('minimal',    'minimalista|minimal|limpio|simple',  'minimal'),
        @('cyberpunk',  'cyberpunk|futurista|scifi|synthwave|outrun|vaporwave', 'cyberpunk'),
        @('nature',     'bosque|naturaleza|forest|montana|mountain|mar|ocean|flores|cerezo|cherry', 'nature'),
        @('retro',      'retro|vintage|pixel|8bit|80s|gruvbox|aero', 'retro'),
        @('anime',      'anime|manga|japon|japan|tokyo|samurai|evangelion', 'anime'),
        @('space',      'espacio|space|galaxia|galaxy|astronauta|estrellas|cosmos', 'space'),
        @('warm',       'calido|warm|atardecer|sunset|otono|autumn|fuego|fire', 'warm'),
        @('cold',       'frio|cold|hielo|ice|nieve|snow|nord|nordico|invierno', 'winter'),
        @('macos',      'mac|macos|apple|tahoe|sonoma|dock', 'macos'),
        @('gaming',     'gaming|gamer|zelda|mario|halo|sonic|hollow|playstation|xbox|elden|minecraft|pokemon|cyber', 'gaming')
    )
    foreach ($v in $vocabMap) {
        if ($norm -match $v[1]) { $moods.Add($v[0]); $enTerms.Add($v[2]) }
    }
    if ($polarity -eq 'dark') { $enTerms.Add('dark') }
    elseif ($polarity -eq 'light') { $enTerms.Add('light') }

    $stop = @('setup','tema','estilo','con','para','de','del','la','el','los','las','un','una','y','en','por','mas','muy','mi','windows','oscuro','claro','suave','modo','fondo','fondos','icono','iconos','cursor','cursores','barra','fuente','fuentes','orb','orbs','cristal','solido','mica','animado','reloj','menu','notificaciones','explorador')
    $rawTokens = @($norm -replace '[^a-z0-9 ]', ' ' -split '\s+' | Where-Object { $_.Length -ge 3 -and $_ -notin $stop -and -not $script:ColorLexicon.Contains($_.ToString()) })
    foreach ($tk in ($rawTokens | Select-Object -First 4)) {
        if ($enTerms -notcontains $tk) { $enTerms.Add($tk) }
    }
    $cleanKeywords = (@($enTerms | Select-Object -Unique) -join ' ').Trim()

    # 5. Categorías objetivo (respetando SectionScope si se busca desde una sección específica)
    $cats = New-Object System.Collections.Generic.List[string]
    if ($SectionScope -and $SectionScope -ne 'themes') {
        $cats.Add($SectionScope)
        if ($SectionScope -eq 'startbtn') { $cats.Add('orbs') }
    } else {
        if ($norm -match '\b(fondo|wallpaper|wallpapers|pantalla)\b') { $cats.Add('wallpaper') }
        if ($norm -match '\b(animado|animated|lively|video|gif)\b') { $cats.Add('animated') }
        if ($norm -match '\b(icono|iconos|icon|icons|carpeta)\b') { $cats.Add('icons') }
        if ($norm -match '\b(cursor|cursores|puntero|raton)\b') { $cats.Add('cursors') }
        if ($norm -match '\b(orb|orbs|boton inicio|start button)\b') { $cats.Add('orbs'); $cats.Add('startbtn') }
        if ($norm -match '\b(fuente|fuentes|font|fonts|tipografia|terminal)\b') { $cats.Add('fonts') }
        if ($norm -match '\b(barra|taskbar|dock)\b') { $cats.Add('taskbar') }
        if ($norm -match '\b(inicio|startmenu|menu inicio)\b') { $cats.Add('startmenu') }
        if ($norm -match '\b(notificacion|notificaciones|calendario)\b') { $cats.Add('notifications') }
        if ($norm -match '\b(explorador|explorer|ventana)\b') { $cats.Add('explorer') }
        if ($norm -match '\b(configuracion|settings)\b') { $cats.Add('settingsapp') }
        if ($norm -match '\b(paleta|color|colores)\b') { $cats.Add('palette') }
        if ($norm -match '\b(bateria|battery|inalambric)\b') { $cats.Add('battery') }
        if ($norm -match '\b(reloj|clock|bloqueo)\b') { $cats.Add('clock'); $cats.Add('lockclock') }
        if ($cats.Count -eq 0) {
            foreach ($c in @('palette','wallpaper','animated','taskbar','startmenu','notifications','explorer','settingsapp','icons','cursors','fonts','orbs','startbtn','effects','lockclock','battery')) {
                $cats.Add($c)
            }
        }
    }

    # 6. Emparejar contra las 25 paletas internas
    $palPath = Join-Path $Root 'catalog\static\palettes.json'
    $matchedPalettes = @()
    if (Test-Path $palPath) {
        $rawPals = Get-Content $palPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $pals = if ($rawPals -is [Array]) { $rawPals } else { @($rawPals) }
        $scored = foreach ($pl in $pals) {
            if (-not $pl.apply -or -not $pl.apply.palette) { continue }
            $score = 0.0
            $pMode = if ($pl.apply.mode -eq 'light') { 'light' } else { 'dark' }
            if ($polarity -ne 'any') {
                $score += if ($pMode -eq $polarity) { 35 } else { -40 }
            }
            if ($targetHex) {
                $d1 = Get-ZKColorDeltaE $targetHex ([string]$pl.apply.palette.primary)
                $d2 = Get-ZKColorDeltaE $targetHex ([string]$pl.apply.palette.secondary)
                $d3 = Get-ZKColorDeltaE $targetHex ([string]$pl.apply.palette.highlight)
                $minD = [Math]::Min($d1, [Math]::Min($d2 * 1.1, $d3 * 1.15))
                $score += [Math]::Max(0, 100 - $minD * 1.3)
            }
            $pText = (Remove-ZKDiacritics "$($pl.id) $($pl.name) $($pl.description)").ToLowerInvariant()
            foreach ($tk in $rawTokens) { if ($pText -match [regex]::Escape($tk)) { $score += 30 } }
            foreach ($m in $moods) { if ($pText -match $m) { $score += 18 } }
            [pscustomobject]@{
                id      = [string]$pl.id
                name    = [string]$pl.name
                mode    = $pMode
                primary = [string]$pl.apply.palette.primary
                base    = [string]$pl.apply.palette.base
                score   = [Math]::Round($score, 1)
            }
        }
        $matchedPalettes = @($scored | Sort-Object score -Descending | Select-Object -First 3)
        if (-not $targetHex -and $matchedPalettes.Count -gt 0) {
            $targetHex = $matchedPalettes[0].primary
        }
    }

    $whColor = if ($targetHex) { Get-ZKWallhavenColor $targetHex } else { $null }

    [pscustomobject]@{
        OriginalQuery    = $raw
        NormalizedQuery  = $norm
        CleanKeywords    = $cleanKeywords
        ColorName        = $colorName
        TargetHex        = $targetHex
        WallhavenColor   = $whColor
        Polarity         = $polarity
        Finish           = $finish
        Moods            = @($moods | Select-Object -Unique)
        Tokens           = @($rawTokens | Select-Object -Unique)
        TargetCategories = @($cats | Select-Object -Unique)
        SectionScope     = $SectionScope
        MatchedPalettes  = $matchedPalettes
    }
}

function Start-ZKSmartSearch {
    <# Lanza todos los sub-agentes aplicables (Local + Wallhaven + DeviantArt + GitHub Packs/Fonts/Windhawk/Animated)
       en paralelo usando un RunspacePool sin bloquear el hilo de UI. #>
    param(
        [Parameter(Mandatory)][string]$Query,
        [Parameter(Mandatory)][string]$Root,
        [string]$SectionScope = '',
        [switch]$LocalOnly,
        [int]$MaxPerGroup = 10
    )
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $intent = Resolve-SearchIntent -Query $Query -Root $Root -SectionScope $SectionScope

    $pool = [runspacefactory]::CreateRunspacePool(1, 6)
    $pool.Open()
    $jobs = New-Object System.Collections.Generic.List[object]

    $launch = {
        param([string]$Name, [scriptblock]$Script, [object[]]$ArgsList)
        $ps = [powershell]::Create()
        $ps.RunspacePool = $pool
        [void]$ps.AddScript($Script)
        foreach ($a in $ArgsList) { [void]$ps.AddArgument($a) }
        $handle = $ps.BeginInvoke()
        $jobs.Add([pscustomobject]@{ Name = $Name; Shell = $ps; Handle = $handle })
    }

    # --- Sub-agente 1: Local (Delta-E / HSL + metadatos sobre search-index.json para todas las secciones) ---
    $localScript = {
        param($RootPath, $IntentObj, $Limit)
        $idxPath = Join-Path $RootPath 'catalog\generated\search-index.json'
        $items = @()
        if (Test-Path $idxPath) {
            try {
                $idxParsed = (Get-Content $idxPath -Raw -Encoding UTF8 | ConvertFrom-Json).items
                $items = if ($idxParsed -is [Array]) { $idxParsed } elseif ($idxParsed) { @($idxParsed) } else { @() }
            } catch { $items = @() }
        }
        if ($items.Count -eq 0) {
            $pairs = @(
                @('palette', 'catalog\static\palettes.json'),
                @('wallpaper', 'catalog\generated\wallpapers.json'),
                @('animated', 'catalog\static\animated.json'),
                @('taskbar', 'catalog\generated\taskbar.json'),
                @('startmenu', 'catalog\generated\startmenu.json'),
                @('notifications', 'catalog\generated\notifications.json'),
                @('explorer', 'catalog\generated\explorer.json'),
                @('settingsapp', 'catalog\generated\settings.json'),
                @('icons', 'catalog\generated\icons.json'),
                @('cursors', 'catalog\static\cursors.json'),
                @('fonts', 'catalog\static\fonts.json'),
                @('effects', 'catalog\static\effects.json'),
                @('lockclock', 'catalog\static\lockclock.json'),
                @('battery', 'catalog\static\battery.json')
            )
            $tmp = New-Object System.Collections.Generic.List[object]
            foreach ($pr in $pairs) {
                $fp = Join-Path $RootPath $pr[1]
                if (-not (Test-Path $fp)) { continue }
                $rawCat = Get-Content $fp -Raw -Encoding UTF8 | ConvertFrom-Json
                $catArr = if ($rawCat -is [Array]) { $rawCat } elseif ($rawCat) { @($rawCat) } else { @() }
                foreach ($x in $catArr) {
                    if (-not $x -or -not $x.id -or $x.id -eq 'none') { continue }
                    $cols = @()
                    if ($pr[0] -eq 'palette' -and $x.apply -and $x.apply.palette) {
                        $cols = @(@{ hex = $x.apply.palette.primary; h = 0; s = 70; l = 50 })
                    }
                    $tmp.Add([pscustomobject]@{
                        cat = $pr[0]; id = $x.id; name = $x.name; description = $x.description; category = $x.category
                        preview = $x.preview; previewLarge = $x.previewLarge
                        polarity = $(if ($x.apply.mode -eq 'light') { 'light' } else { 'any' })
                        finish = 'any'; tags = @(); colors = $cols
                    })
                }
            }
            $items = $tmp.ToArray()
        }

        $hexToLab = {
            param([string]$hex)
            $h = $hex.Trim().TrimStart('#')
            $r = [Convert]::ToInt32($h.Substring(0,2),16) / 255.0
            $g = [Convert]::ToInt32($h.Substring(2,2),16) / 255.0
            $b = [Convert]::ToInt32($h.Substring(4,2),16) / 255.0
            $r = if ($r -gt 0.04045) { [Math]::Pow(($r + 0.055)/1.055, 2.4) } else { $r/12.92 }
            $g = if ($g -gt 0.04045) { [Math]::Pow(($g + 0.055)/1.055, 2.4) } else { $g/12.92 }
            $b = if ($b -gt 0.04045) { [Math]::Pow(($b + 0.055)/1.055, 2.4) } else { $b/12.92 }
            $x = ($r*0.4124 + $g*0.3576 + $b*0.1805)/0.95047
            $y = ($r*0.2126 + $g*0.7152 + $b*0.0722)
            $z = ($r*0.0193 + $g*0.1192 + $b*0.9505)/1.08883
            $x = if ($x -gt 0.008856) { [Math]::Pow($x, 1.0/3.0) } else { 7.787*$x + 16.0/116.0 }
            $y = if ($y -gt 0.008856) { [Math]::Pow($y, 1.0/3.0) } else { 7.787*$y + 16.0/116.0 }
            $z = if ($z -gt 0.008856) { [Math]::Pow($z, 1.0/3.0) } else { 7.787*$z + 16.0/116.0 }
            @((116.0*$y)-16.0, 500.0*($x-$y), 200.0*($y-$z))
        }
        $targetLab = if ($IntentObj.TargetHex) { & $hexToLab $IntentObj.TargetHex } else { $null }
        $allowedCats = @($IntentObj.TargetCategories)
        $tokens = @($IntentObj.Tokens)
        $moods = @($IntentObj.Moods)
        $wantPol = [string]$IntentObj.Polarity
        $wantFin = [string]$IntentObj.Finish
        $colorWords = @()
        if ($IntentObj.ColorName) { $colorWords += $IntentObj.ColorName }
        if ($IntentObj.CleanKeywords) { $colorWords += ($IntentObj.CleanKeywords -split '\s+') }
        $colorWords = @($colorWords | Where-Object { $_.Length -ge 3 } | Select-Object -Unique)

        $byCat = @{}
        foreach ($it in $items) {
            if (-not $it -or $it.id -eq 'none') { continue }
            if ($allowedCats.Count -gt 0 -and $it.cat -notin $allowedCats -and ($IntentObj.SectionScope -or $it.cat -ne 'themes')) { continue }

            $score = 0.0
            $blob = ("$($it.id) $($it.name) $($it.description) $($it.category) $(@($it.tags) -join ' ')").ToLowerInvariant()

            if ($wantPol -ne 'any' -and $it.polarity -and $it.polarity -ne 'any') {
                $score += if ($it.polarity -eq $wantPol) { 18.0 } else { -22.0 }
            }
            if ($wantFin -ne 'any' -and $it.finish -and $it.finish -ne 'any') {
                $score += if ($it.finish -eq $wantFin) { 26.0 } else { -10.0 }
            }
            foreach ($m in $moods) {
                if (@($it.tags) -contains $m -or $blob -match [regex]::Escape($m)) { $score += 22.0 }
            }
            foreach ($tk in $tokens) {
                if ($blob -match [regex]::Escape($tk)) { $score += 28.0 }
            }
            foreach ($cw in $colorWords) {
                if ($blob -match [regex]::Escape($cw)) { $score += 12.0 }
            }
            if ($targetLab -and $it.colors -and @($it.colors).Count -gt 0) {
                $bestDe = 999.0
                foreach ($c in @($it.colors)) {
                    if ($c.hex -and $c.hex -match '^#[0-9A-Fa-f]{6}$') {
                        $clab = & $hexToLab $c.hex
                        $de = [Math]::Sqrt([Math]::Pow($targetLab[0]-$clab[0],2) + [Math]::Pow($targetLab[1]-$clab[1],2) + [Math]::Pow($targetLab[2]-$clab[2],2))
                        if ($de -lt $bestDe) { $bestDe = $de }
                    }
                }
                if ($bestDe -lt 999) {
                    $score += [Math]::Max(-10.0, 55.0 - $bestDe * 0.9)
                }
            }

            if ($score -gt 5) {
                if (-not $byCat.ContainsKey($it.cat)) { $byCat[$it.cat] = New-Object System.Collections.Generic.List[object] }
                $byCat[$it.cat].Add([pscustomobject]@{
                    StepKey      = [string]$it.cat
                    Id           = [string]$it.id
                    Name         = [string]$it.name
                    Description  = [string]$it.description
                    Preview      = $it.preview
                    PreviewLarge = $it.previewLarge
                    Source       = 'Local'
                    Score        = [Math]::Round($score, 1)
                    Colors       = $it.colors
                    External     = $false
                    ApplyPayload = $null
                })
            }
        }

        $out = @{}
        foreach ($k in $byCat.Keys) {
            $out[$k] = @($byCat[$k] | Sort-Object Score -Descending | Select-Object -First $Limit)
        }
        $out
    }
    & $launch 'Local' $localScript @($Root, $intent, $MaxPerGroup)

    if (-not $LocalOnly) {
        $cats = @($intent.TargetCategories)

        # --- Sub-agente 2: Wallhaven (API pública SFW >= 1920x1080 + colors) ---
        if ('wallpaper' -in $cats -or 'palette' -in $cats -or 'animated' -in $cats) {
            $whScript = {
                param($IntentObj, $Limit)
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $baseUrl = 'https://wallhaven.cc/api/v1/search?categories=110&purity=100&atleast=1920x1080&page=1'
                $kw = [string]$IntentObj.CleanKeywords
                $tryUrls = New-Object System.Collections.Generic.List[string]
                if ($kw) {
                    $u1 = $baseUrl + '&sorting=relevance&q=' + [uri]::EscapeDataString($kw)
                    if ($IntentObj.WallhavenColor) { $tryUrls.Add($u1 + '&colors=' + $IntentObj.WallhavenColor) }
                    $tryUrls.Add($u1)
                    $shortKw = (($kw -split '\s+' | Select-Object -Last 2) -join ' ').Trim()
                    if ($shortKw -and $shortKw -ne $kw) { $tryUrls.Add($baseUrl + '&sorting=relevance&q=' + [uri]::EscapeDataString($shortKw)) }
                    $firstKw = ($kw -split '\s+' | Select-Object -First 1)
                    if ($firstKw -and $firstKw -ne $kw -and $firstKw -ne $shortKw) { $tryUrls.Add($baseUrl + '&sorting=relevance&q=' + [uri]::EscapeDataString($firstKw)) }
                } else {
                    $u1 = $baseUrl + '&sorting=toplist'
                    if ($IntentObj.WallhavenColor) { $tryUrls.Add($u1 + '&colors=' + $IntentObj.WallhavenColor) }
                    $tryUrls.Add($u1)
                }
                $res = $null
                foreach ($u in $tryUrls) {
                    try {
                        $cand = Invoke-RestMethod $u -Headers @{ 'User-Agent' = 'Mozilla/5.0 zk-custom' } -TimeoutSec 12
                        if ($cand -and $cand.data -and @($cand.data).Count -gt 0) { $res = $cand; break }
                    } catch { }
                }
                $list = New-Object System.Collections.Generic.List[object]
                foreach ($w in (@($res.data) | Select-Object -First $Limit)) {
                    if (-not $w.path) { continue }
                    $mb = [Math]::Round([double]$w.file_size / 1MB, 1)
                    $list.Add([pscustomobject]@{
                        StepKey      = 'wallpaper'
                        Id           = "wh-$($w.id)"
                        Name         = "Wallhaven $($w.id)"
                        Description  = "$($w.resolution) · $mb MB · Wallhaven"
                        Preview      = $w.thumbs.small
                        PreviewLarge = $w.thumbs.large
                        Reference    = $w.url
                        Source       = 'Wallhaven'
                        Score        = 85.0
                        External     = $true
                        ApplyPayload = [ordered]@{ type = 'wallpaper'; url = $w.path; size = [long]$w.file_size; name = "Wallhaven $($w.id)"; preview = $w.thumbs.small; previewLarge = $w.thumbs.large }
                    })
                }
                $list.ToArray()
            }
            & $launch 'Wallhaven' $whScript @($intent, [Math]::Min(8, $MaxPerGroup))
        }

        # --- Sub-agente 3: Orbs (DeviantArt desconectado; solo Vector HD, VSThemes startorb y assets\orbs\packs\) ---

        # --- Sub-agente 4: GitHub Packs (Iconos, Cursores con .zip/.inf seguros, Fuentes Nerd/Mono y Fondos Animados) ---
        if ('icons' -in $cats -or 'cursors' -in $cats -or 'fonts' -in $cats -or 'animated' -in $cats) {
            $ghScript = {
                param($RootPath, $IntentObj, $Limit)
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $cacheDir = Join-Path $RootPath 'cache\github'
                New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
                $scopeTag = if ($IntentObj.SectionScope) { $IntentObj.SectionScope } else { 'packs' }
                $qKey = (($scopeTag + '_' + $IntentObj.CleanKeywords -replace '[^\w]+', '_').Trim('_')).ToLowerInvariant()
                $cacheFile = Join-Path $cacheDir "search_$qKey.json"

                $data = $null
                if ((Test-Path $cacheFile) -and ((Get-Date) - (Get-Item $cacheFile).LastWriteTime).TotalHours -lt 24) {
                    try { $data = Get-Content $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $data = $null }
                }
                if (-not $data) {
                    $topicQuery = switch ($IntentObj.SectionScope) {
                        'fonts'    { 'nerd font OR monospace programming font ttf' }
                        'cursors'  { 'windows cursor theme inf zip' }
                        'icons'    { 'windows 11 icon theme pack' }
                        'animated' { 'lively wallpaper animated html OR video' }
                        default    { 'windows cursor OR icon theme' }
                    }
                    $q = [uri]::EscapeDataString((($IntentObj.CleanKeywords + ' ' + $topicQuery).Trim()))
                    $url = "https://api.github.com/search/repositories?q=$q&sort=stars&order=desc&per_page=8"
                    $raw = (Invoke-WebRequest $url -Headers @{ 'User-Agent' = 'zk-custom'; 'Accept' = 'application/vnd.github+json' } -UseBasicParsing -TimeoutSec 10).Content
                    [IO.File]::WriteAllText($cacheFile, $raw, (New-Object Text.UTF8Encoding($false)))
                    $data = $raw | ConvertFrom-Json
                }

                $list = New-Object System.Collections.Generic.List[object]
                foreach ($r in (@($data.items) | Select-Object -First $Limit)) {
                    if (-not $r.full_name) { continue }
                    $blob = "$($r.name) $($r.description)"
                    $sk = switch ($IntentObj.SectionScope) {
                        'fonts'    { 'fonts' }
                        'cursors'  { 'cursors' }
                        'icons'    { 'icons' }
                        'animated' { 'animated' }
                        default    { if ($blob -match 'font|mono|nerd') { 'fonts' } elseif ($blob -match 'cursor|pointer') { 'cursors' } elseif ($blob -match 'lively|animated') { 'animated' } else { 'icons' } }
                    }
                    $list.Add([pscustomobject]@{
                        StepKey      = $sk
                        Id           = "gh-$($r.id)"
                        Name         = [string]$r.full_name
                        Description  = "GitHub ★ $($r.stargazers_count) · $($r.description)"
                        Preview      = $r.owner.avatar_url
                        PreviewLarge = $r.owner.avatar_url
                        Reference    = $r.html_url
                        Source       = 'GitHub'
                        Score        = [Math]::Min(100.0, 42.0 + [Math]::Log10([Math]::Max(1, [double]$r.stargazers_count)) * 18.0)
                        External     = $true
                        ApplyPayload = [ordered]@{ type = 'github-ref'; repo = [string]$r.full_name; url = [string]$r.html_url; section = $sk }
                    })
                }
                $list.ToArray()
            }
            & $launch 'GitHubPacks' $ghScript @($Root, $intent, [Math]::Min(6, $MaxPerGroup))
        }

        # --- Sub-agente 5: GitHub Windhawk Stylers (temas comunitarios en repos oficiales de Windhawk, caché 24 h) ---
        $whSections = @('taskbar','startmenu','notifications','explorer','settingsapp','effects','corners','borders','menus','clock','lockclock','trail','selection','tbsize')
        $matchWh = @($cats | Where-Object { $_ -in $whSections })
        if ($matchWh.Count -gt 0) {
            $whRepoScript = {
                param($RootPath, $IntentObj, $WhCats, $Limit)
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $cacheDir = Join-Path $RootPath 'cache\github'
                New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null

                $repoMap = @{
                    taskbar       = 'ramensoftware/windows-11-taskbar-styling-guide'
                    startmenu     = 'ramensoftware/windows-11-start-menu-styling-guide'
                    notifications = 'ramensoftware/windows-11-notification-center-styling-guide'
                    explorer      = 'ramensoftware/windows-11-file-explorer-styling-guide'
                    settingsapp   = 'ramensoftware/windows-11-settings-styling-guide'
                }
                $cdn = 'https://cdn.jsdelivr.net/gh'
                $terms = @($IntentObj.Tokens + $IntentObj.Moods + @($IntentObj.Finish)) | Where-Object { $_ -and $_ -ne 'any' } | Select-Object -Unique
                $list = New-Object System.Collections.Generic.List[object]

                foreach ($cat in ($WhCats | Select-Object -First 2)) {
                    if (-not $repoMap.ContainsKey($cat)) { continue }
                    $repo = $repoMap[$cat]
                    $cf = Join-Path $cacheDir ("tree_" + ($repo -replace '[^\w]+', '_') + '.json')
                    $tree = $null
                    if ((Test-Path $cf) -and ((Get-Date) - (Get-Item $cf).LastWriteTime).TotalHours -lt 24) {
                        try { $tree = (Get-Content $cf -Raw -Encoding UTF8 | ConvertFrom-Json).tree } catch { $tree = $null }
                    }
                    if (-not $tree) {
                        try {
                            $raw = (Invoke-WebRequest "https://api.github.com/repos/$repo/git/trees/main?recursive=1" -Headers @{ 'User-Agent' = 'zk-custom' } -UseBasicParsing -TimeoutSec 10).Content
                            [IO.File]::WriteAllText($cf, $raw, (New-Object Text.UTF8Encoding($false)))
                            $tree = ($raw | ConvertFrom-Json).tree
                        } catch { continue }
                    }
                    $shots = @{}
                    foreach ($node in @($tree)) {
                        if ($node.path -match '^Themes/([^/]+)/screenshot\.(png|jpg|gif)$') { $shots[$Matches[1]] = $node.path }
                    }
                    foreach ($themeName in $shots.Keys) {
                        $sc = 45.0
                        $tnLow = $themeName.ToLowerInvariant()
                        foreach ($t in $terms) {
                            if ($tnLow -match [regex]::Escape($t)) { $sc += 28.0 }
                        }
                        if ($IntentObj.Finish -eq 'glass' -and $tnLow -match 'glass|translucent|frosty|liquid|lucent|aero|fluid') { $sc += 25.0 }
                        elseif ($IntentObj.Finish -eq 'mica' -and $tnLow -match 'mica|fluent|clean') { $sc += 25.0 }
                        elseif ($IntentObj.Finish -eq 'solid' -and $tnLow -match 'matter|dark|minimal|borderless|slate') { $sc += 25.0 }
                        if ($sc -le 45.0) { continue }
                        $esc = ($shots[$themeName] -split '/' | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
                        $imgUrl = "$cdn/$repo@main/$esc"
                        $thumb = 'https://wsrv.nl/?url=' + [uri]::EscapeDataString(($imgUrl -replace '^https://', '')) + '&w=480&output=jpg&q=80'
                        $list.Add([pscustomobject]@{
                            StepKey      = $cat
                            Id           = $themeName
                            Name         = "$themeName (Windhawk Online)"
                            Description  = "Guía oficial $repo"
                            Preview      = $thumb
                            PreviewLarge = $imgUrl
                            Reference    = "https://github.com/$repo/tree/main/Themes/$themeName"
                            Source       = 'Windhawk-GitHub'
                            Score        = $sc
                            External     = $false
                            ApplyPayload = $null
                        })
                    }
                }
                @($list | Sort-Object Score -Descending | Select-Object -First $Limit)
            }
            & $launch 'GitHubWindhawk' $whRepoScript @($Root, $intent, $matchWh, [Math]::Min(6, $MaxPerGroup))
        }
    }

    [pscustomobject]@{
        Intent    = $intent
        Pool      = $pool
        Jobs      = $jobs.ToArray()
        Stopwatch = $sw
        Completed = $false
    }
}

function Start-ZKSectionWebSearch {
    <# Búsqueda inteligente acotada a una sección concreta del Wizard (ej. icons, cursors, fonts, taskbar, wallpaper, startbtn...). #>
    param(
        [Parameter(Mandatory)][string]$SectionKey,
        [Parameter(Mandatory)][string]$Query,
        [Parameter(Mandatory)][string]$Root,
        [switch]$LocalOnly,
        [int]$MaxResults = 12
    )
    Start-ZKSmartSearch -Query $Query -Root $Root -SectionScope $SectionKey -LocalOnly:$LocalOnly -MaxPerGroup $MaxResults
}

function Test-ZKSmartSearchCompleted {
    param([Parameter(Mandatory)]$SearchHandle)
    if ($SearchHandle.Completed) { return $true }
    foreach ($j in $SearchHandle.Jobs) {
        if (-not $j.Handle.IsCompleted) { return $false }
    }
    return $true
}

function Get-ZKSmartSearchResult {
    <# Recoge los resultados de los sub-agentes paralelos y libera el RunspacePool. #>
    param([Parameter(Mandatory)]$SearchHandle)

    $catLabels = [ordered]@{
        palette       = 'Paletas de colores'
        wallpaper     = 'Fondos de pantalla'
        animated      = 'Fondos animados'
        taskbar       = 'Barra de tareas'
        startmenu     = 'Menú Inicio'
        notifications = 'Notificaciones'
        explorer      = 'Explorador'
        settingsapp   = 'App Configuración'
        icons         = 'Packs de iconos'
        cursors       = 'Cursores'
        startbtn      = 'Orbs / Botón Inicio'
        fonts         = 'Fuentes de terminal'
        effects       = 'Efectos de ventana'
        corners       = 'Esquinas'
        borders       = 'Bordes de ventana'
        menus         = 'Menús contextuales'
        clock         = 'Reloj de la barra'
        lockclock     = 'Reloj de bloqueo'
        trail         = 'Estela del ratón'
        selection     = 'Rectángulo de selección'
        tbsize        = 'Tamaño de la barra'
        battery       = 'Batería inalámbrica'
        themes        = 'Temas listos'
    }

    $merged = [ordered]@{}
    foreach ($k in $catLabels.Keys) { $merged[$k] = New-Object System.Collections.Generic.List[object] }

    $errors = New-Object System.Collections.Generic.List[string]
    $localCount = 0; $remoteCount = 0
    $seen = New-Object System.Collections.Generic.HashSet[string]

    foreach ($j in $SearchHandle.Jobs) {
        try {
            $res = $j.Shell.EndInvoke($j.Handle)
            if ($j.Name -eq 'Local') {
                $dict = $res | Select-Object -First 1
                if ($dict -is [Collections.IDictionary]) {
                    foreach ($k in $dict.Keys) {
                        if (-not $merged.Contains($k)) { $merged[$k] = New-Object System.Collections.Generic.List[object] }
                        foreach ($it in @($dict[$k])) {
                            if ($seen.Add("$k|$($it.Id)")) { $merged[$k].Add($it); $localCount++ }
                        }
                    }
                }
            } else {
                $flat = New-Object System.Collections.Generic.List[object]
                foreach ($el in @($res)) {
                    if ($el -is [System.Collections.IEnumerable] -and -not ($el -is [string]) -and -not ($el -is [Collections.IDictionary])) {
                        foreach ($sub in $el) { if ($sub) { $flat.Add($sub) } }
                    } elseif ($el) {
                        $flat.Add($el)
                    }
                }
                foreach ($it in $flat) {
                    if (-not $it -or -not $it.PSObject.Properties['StepKey'] -or -not $it.StepKey) { continue }
                    $k = [string]$it.StepKey
                    if (-not $merged.Contains($k)) { $merged[$k] = New-Object System.Collections.Generic.List[object] }
                    if ($seen.Add("$k|$($it.Id)")) { $merged[$k].Add($it); $remoteCount++ }
                }
            }
        } catch {
            $errors.Add("$($j.Name): $($_.Exception.Message)")
        } finally {
            try { $j.Shell.Dispose() } catch { }
        }
    }
    try { $SearchHandle.Pool.Close(); $SearchHandle.Pool.Dispose() } catch { }
    $SearchHandle.Stopwatch.Stop()
    $SearchHandle.Completed = $true

    $groups = New-Object System.Collections.Generic.List[object]
    foreach ($k in $merged.Keys) {
        if ($merged[$k].Count -eq 0) { continue }
        $label = if ($catLabels.Contains($k)) { $catLabels[$k] } else { $k }
        $groups.Add([pscustomobject]@{
            Category = $k
            Label    = $label
            Count    = $merged[$k].Count
            Items    = @($merged[$k] | Sort-Object Score -Descending)
        })
    }

    [pscustomobject]@{
        Intent = $SearchHandle.Intent
        Groups = $groups.ToArray()
        Stats  = [pscustomobject]@{
            ElapsedMs   = [int]$SearchHandle.Stopwatch.ElapsedMilliseconds
            LocalCount  = $localCount
            RemoteCount = $remoteCount
            TotalCount  = $localCount + $remoteCount
            Errors      = $errors.ToArray()
        }
    }
}

function Invoke-ZKSmartSearch {
    <# Envoltorio síncrono útil para scripts, ThemeComposerAgent y -SelfTest. #>
    param(
        [Parameter(Mandatory)][string]$Query,
        [Parameter(Mandatory)][string]$Root,
        [string]$SectionScope = '',
        [switch]$LocalOnly,
        [int]$TimeoutMs = 15000
    )
    $h = Start-ZKSmartSearch -Query $Query -Root $Root -SectionScope $SectionScope -LocalOnly:$LocalOnly
    $until = (Get-Date).AddMilliseconds($TimeoutMs)
    while (-not (Test-ZKSmartSearchCompleted $h) -and (Get-Date) -lt $until) {
        Start-Sleep -Milliseconds 30
    }
    Get-ZKSmartSearchResult $h
}

Export-ModuleMember -Function Get-ZKSectionSearchCapabilities, Resolve-SearchIntent, Start-ZKSmartSearch, Start-ZKSectionWebSearch, Test-ZKSmartSearchCompleted, Get-ZKSmartSearchResult, Invoke-ZKSmartSearch, Get-ZKColorDeltaE, Get-ZKWallhavenColor, ConvertFrom-ZKHexToRgb, ConvertFrom-ZKRgbToHsl, Remove-ZKDiacritics
