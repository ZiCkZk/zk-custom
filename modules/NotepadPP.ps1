# NotepadPP.ps1 - Notepad++ personalizado con su propio motor de temas (lo llama 70-Terminal.ps1).
# Translucent Windows no puede tocar Notepad++ (sus colores rompen pestanas y margen, y el cristal borra el texto),
# asi que la personalizacion se hace por dentro:
#   - Tema de sintaxis "ZK-Custom.xml" generado desde la paleta (fondo, texto, acentos, comentarios, pestanas,
#     linea actual, seleccion, margenes) y con la fuente de la terminal.
#   - Modo oscuro de Notepad++ con colores personalizados (menus, barras, bordes) de la paleta.
# Notepad++ guarda config.xml al cerrarse: si esta abierto, se deja el tema listo y se avisa para cerrarlo.
param($Config, $Root)

$ctx = Get-ZKContext
$p = $Config.palette
if (-not $p -or -not $p.base) { return }

$exe = @("$env:ProgramFiles\Notepad++\notepad++.exe", "${env:ProgramFiles(x86)}\Notepad++\notepad++.exe") | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $exe) {
    try { $exe = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\notepad++.exe' -ErrorAction Stop).'(default)' } catch { }
}
if (-not $exe -or -not (Test-Path $exe)) { Write-Step 'Notepad++ no esta instalado' -Level Skip; return }
$inst = Split-Path $exe
$confDir = if (Test-Path (Join-Path $inst 'doLocalConf.xml')) { $inst } else { Join-Path $env:APPDATA 'Notepad++' }
$dark = $Config.theme.darkMode -ne $false
$src = if ($dark) { Join-Path $inst 'themes\DarkModeDefault.xml' } else { Join-Path $inst 'stylers.model.xml' }
if (-not (Test-Path $src)) { Write-Step "Notepad++: no se encontro $([IO.Path]::GetFileName($src)) para crear el tema" -Level Warn; return }

# ---------- Colores ----------
$H = { param($h) ([string]$h).TrimStart('#').ToUpper() }
$ansi = $p.ansi
$col = @{
    base = & $H $p.base; surface = & $H $p.surface; text = & $H $p.text; muted = & $H $(if ($p.muted) { $p.muted } else { $p.surface })
    primary = & $H $p.primary; secondary = & $H $p.secondary; highlight = & $H $(if ($p.highlight) { $p.highlight } else { $p.secondary })
    red = & $H $(if ($ansi.red) { $ansi.red } else { 'F7768E' })
}
$syntax = @($p.primary, $p.secondary, $p.highlight, $ansi.red, $ansi.green, $ansi.yellow, $ansi.blue, $ansi.purple, $ansi.cyan) |
          Where-Object { $_ } | ForEach-Object { & $H $_ } | Select-Object -Unique
$rgb = { param($h) @([Convert]::ToInt32($h.Substring(0, 2), 16), [Convert]::ToInt32($h.Substring(2, 2), 16), [Convert]::ToInt32($h.Substring(4, 2), 16)) }
$nearest = { param($h)
    if ($h -notmatch '^[0-9A-F]{6}$') { return $h }
    $a = & $rgb $h; $best = $syntax[0]; $bd = [double]::MaxValue
    foreach ($c in $syntax) { $b = & $rgb $c; $d = [Math]::Pow($a[0] - $b[0], 2) * 0.3 + [Math]::Pow($a[1] - $b[1], 2) * 0.59 + [Math]::Pow($a[2] - $b[2], 2) * 0.11
        if ($d -lt $bd) { $bd = $d; $best = $c } }
    $best }
$colorRef = { param($h) $c = & $rgb $h; [string]($c[0] + $c[1] * 256 + $c[2] * 65536) }   # COLORREF (BGR) en decimal

# ---------- Tema de sintaxis ----------
[xml]$x = [IO.File]::ReadAllText($src)
$def = @($x.SelectNodes('//GlobalStyles/WidgetStyle') | Where-Object { $_.GetAttribute('name') -eq 'Default Style' })[0]
$oldBg = if ($def) { $def.GetAttribute('bgColor').ToUpper() } else { '' }
$oldFg = if ($def) { $def.GetAttribute('fgColor').ToUpper() } else { '' }
foreach ($n in @($x.SelectNodes('//WordsStyle | //WidgetStyle'))) {
    $bg = $n.GetAttribute('bgColor').ToUpper(); $fg = $n.GetAttribute('fgColor').ToUpper()
    if ($bg -and $bg -eq $oldBg) { $n.SetAttribute('bgColor', $col.base) }
    if ($fg) {
        $new = if ($fg -eq $oldFg) { $col.text } elseif ($n.GetAttribute('name') -match 'COMMENT') { $col.muted } else { & $nearest $fg }
        $n.SetAttribute('fgColor', $new)
    }
}
$set = @{
    'Default Style'                  = @{ fgColor = $col.text; bgColor = $col.base }
    'Current line background colour' = @{ bgColor = $col.surface }
    'Selected text colour'           = @{ bgColor = $col.muted }
    'Caret colour'                   = @{ fgColor = $col.primary }
    'Line number margin'             = @{ fgColor = $col.muted; bgColor = $col.base }
    'Fold'                           = @{ fgColor = $col.muted; bgColor = $col.base }
    'Fold active'                    = @{ fgColor = $col.primary }
    'Fold margin'                    = @{ fgColor = $col.base; bgColor = $col.base }
    'Bookmark margin'                = @{ bgColor = $col.base }
    'Change History margin'          = @{ bgColor = $col.base }
    'Edge colour'                    = @{ fgColor = $col.surface }
    'Brace highlight style'          = @{ fgColor = $col.highlight; bgColor = $col.base }
    'Bad brace colour'               = @{ fgColor = $col.red; bgColor = $col.base }
    'Smart HighLighting'             = @{ bgColor = $col.secondary }
    'Find Mark Style'                = @{ bgColor = $col.highlight }
    'Incremental highlight all'      = @{ bgColor = $col.secondary }
    'URL hovered'                    = @{ fgColor = $col.secondary }
    'Active tab focused indicator'   = @{ fgColor = $col.primary }
    'Active tab unfocused indicator' = @{ fgColor = $col.muted }
    'Active tab text'                = @{ fgColor = $col.text }
    'Inactive tabs'                  = @{ fgColor = $col.muted; bgColor = $col.surface }
}
foreach ($n in @($x.SelectNodes('//GlobalStyles/WidgetStyle'))) {
    $v = $set[$n.GetAttribute('name')]
    if ($v) { foreach ($k in $v.Keys) { $n.SetAttribute($k, $v[$k]) } }
}
if ($def -and $Config.terminal.font) { $def.SetAttribute('fontName', [string]$Config.terminal.font) }

$themeDir = Join-Path $confDir 'themes'
$themePath = Join-Path $themeDir 'ZK-Custom.xml'
if ($ctx.DryRun) { Write-Step "Notepad++: tema $themePath con la paleta '$($Config.meta.name)'" -Level Skip; return }
New-Item -ItemType Directory -Force -Path $themeDir | Out-Null
if (-not (Test-Path $themePath)) { Register-CreatedFile $themePath }
$x.Save($themePath)
Write-Step "Notepad++: tema 'ZK-Custom' con la paleta $($Config.meta.name)" -Level Ok

# ---------- Activarlo (modo oscuro personalizado + tema) ----------
$cfgPath = Join-Path $confDir 'config.xml'
if (-not (Test-Path $cfgPath)) { Write-Step 'Notepad++: abrelo una vez y vuelve a aplicar para activar el tema' -Level Warn; return }
if (Get-Process notepad++ -ErrorAction SilentlyContinue) {
    Write-Step 'Notepad++ esta abierto y guarda su configuracion al cerrarse: cierralo y pulsa Aplicar otra vez (o elige ZK-Custom en Configuracion > Configurador de estilos)' -Level Warn
    return
}
$bak = Join-Path $ctx.BackupDir 'notepadpp-config.xml'
if (-not (Test-Path $bak)) { Copy-Item $cfgPath $bak -Force; Set-Content (Join-Path $ctx.BackupDir 'notepadpp-config.path') $cfgPath -Encoding UTF8 }
[xml]$c = [IO.File]::ReadAllText($cfgPath)
$gui = $c.SelectSingleNode('//GUIConfigs')
if (-not $gui) { Write-Step 'Notepad++: config.xml con un formato desconocido; elige ZK-Custom en el Configurador de estilos' -Level Warn; return }
$node = { param($name)
    $e = @($gui.SelectNodes('GUIConfig') | Where-Object { $_.GetAttribute('name') -eq $name })[0]
    if (-not $e) { $e = $c.CreateElement('GUIConfig'); $e.SetAttribute('name', $name); [void]$gui.AppendChild($e) }
    $e }
$dm = & $node 'DarkMode'
$dm.SetAttribute('enable', $(if ($dark) { 'yes' } else { 'no' }))
if ($dark) {
    $dm.SetAttribute('colorTone', '32')   # 32 = colores personalizados
    $custom = [ordered]@{ customColorTop = $col.surface; customColorMenuHotTrack = $col.muted; customColorActive = $col.surface
        customColorMain = $col.base; customColorError = $col.red; customColorText = $col.text; customColorDarkText = $col.muted
        customColorDisabledText = $col.muted; customColorLinkText = $col.secondary; customColorEdge = $col.muted
        customColorHotEdge = $col.primary; customColorDisabledEdge = $col.surface }
    foreach ($k in $custom.Keys) { $dm.SetAttribute($k, (& $colorRef $custom[$k])) }
    $dm.SetAttribute('darkThemeName', 'ZK-Custom.xml')
} else { $dm.SetAttribute('lightThemeName', 'ZK-Custom.xml') }
$dm.SetAttribute('enableWindowsMode', 'no')
(& $node 'stylerTheme').SetAttribute('path', $themePath)
$c.Save($cfgPath)
Write-Step "Notepad++: modo $(if ($dark) { 'oscuro' } else { 'claro' }) con los colores de la paleta y tema ZK-Custom activados" -Level Ok
