# Compat.psm1 - evita fallos graficos por combinaciones de estilos y aplica el modo de bajos recursos.
# Se ejecuta en Install.ps1 justo antes de los modulos: corrige config.json en memoria (no en disco)
# y deja en el registro de la aplicacion que se cambio y por que.
#
# Reglas (cada una nace de un fallo real):
#  - Temas de Explorador que vacian el fondo esperan el mod Translucent Windows; sin el, la ventana sale negra o con restos.
#  - Mica / Acrilico del sistema solo existen desde la build 22621; antes no pintan nada.
#  - Con las transparencias de Windows apagadas, los efectos de cristal caen a negro y el texto desaparece.
#  - Menus "transparentes" sin tinte: el texto se pierde sobre el fondo de pantalla.
#  - Iconos de la barra mas grandes que la barra: se recortan y se solapan.
#  - Radios de esquina de mas de 20 px: bordes rotos con escalado alto.
#  - Dos mods para lo mismo (bordes de color + sin borde, orb + color del logo) se pelean entre si.
#  - Cristal casi invisible en Inicio, notificaciones, Explorador y Configuracion: texto ilegible.
#  - Modo de bajos recursos: sin desenfoques ni transparencias por ventana, sin estela y sin fondo animado.

$script:NeedsBackdrop = @('Translucent Explorer11', 'MicaBar', 'MicaTabless')
$script:GlassThemeRx  = 'Glass|Translucent|Mica|Frosty|Tinted|Lucent|Liquid|Aero|Fluid'
$script:StylerMods    = @('windows-11-taskbar-styler', 'windows-11-start-menu-styler', 'windows-11-notification-center-styler',
                          'windows-11-file-explorer-styler', 'windows-11-settings-styler')
# Translucent Windows: el efecto elegido (Cristal = acrylicblur) en TODO Windows, con colores (ThemeBackground y
# AccentColorControls) y efectos en menus. Para programas que se ven mal hay dos reglas de proceso (RuledPrograms):
#   - Sin Cristal: quita solo el fondo translucido y conserva modo oscuro y acento (programas GDI clasicos).
#   - Sin intervencion: el mod no toca nada en ese proceso (renderizado, acento y fondo apagados). Para programas
#     con motor de tema propio como Notepad++: con los colores del mod la pestana activa queda blanca con texto
#     invisible y se pierde el margen izquierdo del editor.
# Listas editables en el asistente (Efectos de ventana > "Programas excluidos del Cristal") y guardadas en
# config.json -> compat.noGlassApps / compat.untouchedApps.
$script:UntouchedDefault = @('notepad++.exe')
$script:OwnThemeApps     = @('notepad++.exe')   # nunca con los colores del mod aunque esten en "Sin Cristal"

function Get-ZKGlassRules($Compat) {
    <# Listas efectivas. Si config.json no las tiene, las predeterminadas. Los programas con tema propio pasan
       siempre a "Sin intervencion". #>
    $read = { param($key, $default)
        $has = if ($Compat -is [Collections.IDictionary]) { $Compat.Contains($key) } elseif ($Compat) { [bool]$Compat.PSObject.Properties[$key] } else { $false }
        $l = if ($has) { @(Get-ZKProp $Compat $key) } else { $default }
        @($l | Where-Object { $_ } | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ }) }
    $untouched = @(& $read 'untouchedApps' $script:UntouchedDefault)
    $noGlass   = @(& $read 'noGlassApps' @())
    $untouched = @(@($untouched) + @($noGlass | Where-Object { $_ -in $script:OwnThemeApps }) | Select-Object -Unique)
    $noGlass   = @($noGlass | Where-Object { $_ -notin $untouched } | Select-Object -Unique)
    [pscustomobject]@{ NoGlass = $noGlass; Untouched = $untouched }
}

function Get-ZKTranslucentSettings {
    param([Parameter(Mandatory)][string]$Type, [string[]]$NoGlass = @(), [string[]]$Untouched = @())
    $s = [ordered]@{ 'RenderingMod.ThemeBackground' = 1; 'RenderingMod.SysColors' = 0; 'RenderingMod.AccentColorControls' = 1
                     'BackgroundEffects.type' = $Type; 'BackgroundEffects.AccentBlurBehind' = '3A232323'; 'FlyoutsEffects' = 1 }
    $i = 0
    $rule = { param($app, [int]$colors)
        $s["RuledPrograms[$i].target"] = $app
        $s["RuledPrograms[$i].RenderingMod.ThemeBackground"] = $colors
        $s["RuledPrograms[$i].RenderingMod.AccentColorControls"] = $colors
        $s["RuledPrograms[$i].BackgroundEffects.type"] = 'none'
        $s["RuledPrograms[$i].BackgroundEffects.AccentBlurBehind"] = '3A232323' }
    foreach ($app in @($Untouched | Where-Object { $_ } | Select-Object -Unique)) { . $rule $app 0; $i++ }
    foreach ($app in @($NoGlass | Where-Object { $_ -and $_ -notin $Untouched } | Select-Object -Unique)) { . $rule $app 1; $i++ }
    $s
}

# ---------- Acceso uniforme a PSCustomObject (Install) y hashtables ----------

function Get-ZKProp($o, [string]$n) {
    if ($null -eq $o) { return $null }
    if ($o -is [Collections.IDictionary]) { return $o[$n] }
    $p = $o.PSObject.Properties[$n]; if ($p) { $p.Value } else { $null }
}
function Set-ZKProp($o, [string]$n, $v) {
    if ($o -is [Collections.IDictionary]) { $o[$n] = $v; return }
    if ($o.PSObject.Properties[$n]) { $o.$n = $v } else { $o | Add-Member -NotePropertyName $n -NotePropertyValue $v -Force }
}

function Get-ZKSystemProfile {
    <# Datos del equipo para decidir si conviene el modo de bajos recursos. #>
    $ram = 0; $gpus = @()
    try { $ram = [Math]::Round((Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 5 -ErrorAction Stop).TotalPhysicalMemory / 1GB, 1) } catch { }
    try { $gpus = @(Get-CimInstance Win32_VideoController -OperationTimeoutSec 5 -ErrorAction Stop | ForEach-Object { $_.Name }) } catch { }
    $cores = [Environment]::ProcessorCount
    $transp = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue).EnableTransparency
    $reasons = @()
    if ($ram -gt 0 -and $ram -lt 8) { $reasons += "$ram GB de RAM" }
    if ($ram -eq 0 -and -not $gpus) { $reasons += 'no se pudo leer el hardware' }   # WMI roto: mejor ir a lo seguro
    if ($cores -le 4) { $reasons += "$cores nucleos" }
    if (@($gpus | Where-Object { $_ -match 'Basic Display|Basic Render|VMware|VirtualBox|Hyper-V' }).Count) { $reasons += 'grafica basica o virtual' }
    [pscustomobject]@{ RamGB = $ram; Cores = $cores; Gpus = $gpus; Transparency = ($transp -ne 0); LowEnd = [bool]$reasons.Count; Reasons = $reasons }
}

function Repair-ZKConfig {
    <# Corrige en memoria las combinaciones que dan fallos graficos. Devuelve que mods y modulos hay que
       (re)aplicar por culpa de las correcciones y la lista de mensajes. #>
    param([Parameter(Mandatory)]$Config, [int]$Build = 0, [switch]$LowResources)
    if (-not $Build) { $Build = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').CurrentBuild }
    $res = [pscustomobject]@{ Fixes = New-Object System.Collections.Generic.List[string]
                              Mods = New-Object System.Collections.Generic.HashSet[string]
                              Modules = New-Object System.Collections.Generic.HashSet[string] }
    $wh = Get-ZKProp $Config 'windhawk'
    if (-not $wh) { $wh = [pscustomobject]@{ mods = @() }; Set-ZKProp $Config 'windhawk' $wh }
    $modsOf = { @(Get-ZKProp $wh 'mods') | Where-Object { $_ -and (Get-ZKProp $_ 'id') } }
    $find = { param($id) foreach ($x in @(& $modsOf)) { if ((Get-ZKProp $x 'id') -eq $id) { return $x } } }
    $isOn = { param($m) $m -and (Get-ZKProp $m 'enabled') -ne $false }
    $setting = { param($m, $k) Get-ZKProp (Get-ZKProp $m 'settings') $k }
    $fix = { param($m, [string]$msg)
        if ($m) { [void]$res.Mods.Add((Get-ZKProp $m 'id')); [void]$res.Modules.Add('Windhawk') }
        $res.Fixes.Add($msg) }
    $setSetting = { param($m, $k, $v)
        $s = Get-ZKProp $m 'settings'
        if (-not $s) { $s = [pscustomobject]@{}; Set-ZKProp $m 'settings' $s }
        Set-ZKProp $s $k $v }
    $disable = { param($m) Set-ZKProp $m 'enabled' $false }
    $addMod = { param($id, $name, $settings)
        $e = [pscustomobject]@{ id = $id; name = $name; enabled = $true; settings = [pscustomobject]$settings }
        Set-ZKProp $wh 'mods' @(@(& $modsOf | Where-Object { (Get-ZKProp $_ 'id') -ne $id }) + $e)
        $e }
    $mods = Get-ZKProp $Config 'modules'
    if (-not $mods) { $mods = [pscustomobject]@{}; Set-ZKProp $Config 'modules' $mods }

    $tw    = & $find 'translucent-windows'
    $menus = & $find 'explorer-translucent-menus'
    $expl  = & $find 'windows-11-file-explorer-styler'
    $explTheme = if (& $isOn $expl) { [string](& $setting $expl 'theme') } else { '' }

    # ---------------- Modo de bajos recursos ----------------
    if ($LowResources) {
        if (& $isOn $tw) { & $disable $tw; & $fix $tw 'Bajos recursos: sin efecto de cristal en las ventanas (Translucent Windows desactivado)' }
        if ((& $isOn $menus) -and (& $setting $menus 'backgroundEffect') -ne 'solid') {
            & $setSetting $menus 'backgroundEffect' 'solid'; & $fix $menus 'Bajos recursos: menus del clic derecho solidos, sin desenfoque'
        }
        $trail = & $find 'cursor-trail'
        if (& $isOn $trail) { & $disable $trail; & $fix $trail 'Bajos recursos: estela del raton desactivada' }
        foreach ($id in $script:StylerMods) {
            $m = & $find $id; if (-not (& $isOn $m)) { continue }
            $s = Get-ZKProp $m 'settings'; if (-not $s) { continue }
            $changed = $false
            foreach ($p in @($s.PSObject.Properties | Where-Object { $_.Name -like 'controlStyles*styles*' })) {
                $v = [string]$p.Value; $new = $v
                if ($v -match '^(\w+):=<WindhawkBlur[^>]*TintColor="#[0-9A-Fa-f]{2}([0-9A-Fa-f]{6})"') { $new = "$($Matches[1])=#FF$($Matches[2])" }
                elseif ($v -match '^(\w+):=<AcrylicBrush[^>]*TintColor="#([0-9A-Fa-f]{6})"') { $new = "$($Matches[1])=#FF$($Matches[2])" }
                if ($new -ne $v) { Set-ZKProp $s $p.Name $new; $changed = $true }
            }
            if ($changed) { & $fix $m "Bajos recursos: colores solidos en lugar de desenfoque ($id)" }
        }
        if ($explTheme -in $script:NeedsBackdrop) {
            & $setSetting $expl 'theme' ''; $explTheme = ''
            & $fix $expl "Bajos recursos: el tema de Explorador transparente se cambia por el de Windows (sin cristal no se veria)"
        }
        $an = Get-ZKProp $Config 'animated'
        if ($an -and (Get-ZKProp $an 'style') -and (Get-ZKProp $an 'style') -ne 'none') {
            Set-ZKProp $an 'style' 'none'; Set-ZKProp $an 'screensaver' $false; Set-ZKProp $mods 'Animated' $true
            [void]$res.Modules.Add('Animated'); $res.Fixes.Add('Bajos recursos: fondo animado y salvapantallas de Lively quitados')
        }
        # Sin transparencias de Windows: Mica/acrilico pasan a color solido y la GPU descansa
        $th = Get-ZKProp $Config 'theme'
        if ($th -and (Get-ZKProp $th 'transparency') -ne $false) {
            Set-ZKProp $th 'transparency' $false; Set-ZKProp $mods 'Theme' $true; [void]$res.Modules.Add('Theme')
            $res.Fixes.Add('Bajos recursos: transparencias de Windows apagadas (paneles solidos)')
        }
        $tw = & $find 'translucent-windows'
    }

    # ---------------- Siempre: combinaciones que rompen el dibujo ----------------
    $modernBackdrop = $Build -ge 22621

    # Explorador transparente sin nada detras = ventana negra o con restos
    if ($explTheme -in $script:NeedsBackdrop -and -not (& $isOn $tw)) {
        $type = if ($modernBackdrop) { 'mica' } else { 'acrylicblur' }
        $tw = & $addMod 'translucent-windows' 'Translucent Windows' @{ 'BackgroundEffects.type' = $type }
        & $fix $tw "El tema de Explorador '$explTheme' necesita cristal detras: se activa Translucent Windows ($type)"
    }
    if (-not $modernBackdrop) {
        if ((& $isOn $tw) -and (@(& $setting $tw 'BackgroundEffects.type') + @(& $setting $tw 'RuledPrograms[0].BackgroundEffects.type')) -match '^(mica|mica_tabbed|acrylicsystem)$') {
            $res.Fixes.Add("Mica y Acrilico del sistema no existen en la build ${Build}: se usa cristal desenfocado")
        }
        if ((& $isOn $menus) -and (& $setting $menus 'backgroundEffect') -in 'mica', 'mica-alt', 'modern-acrylic') {
            & $setSetting $menus 'backgroundEffect' 'acrylic'
            & $fix $menus "Menus: Mica no existe en la build $Build, se usa acrilico"
        }
    }
    # Menus transparentes sin tinte: texto ilegible
    if ((& $isOn $menus) -and (& $setting $menus 'backgroundEffect') -eq 'transparent' -and [int](& $setting $menus 'tintOpacity') -lt 40) {
        & $setSetting $menus 'tintOpacity' 40
        & $fix $menus 'Menus transparentes: tinte minimo del 40 % para que el texto se lea'
    }
    # Cristal en cualquier sitio exige las transparencias de Windows encendidas (si no, cae a negro)
    $glassUsed = (& $isOn $tw) -or ((& $isOn $menus) -and (& $setting $menus 'backgroundEffect') -ne 'solid')
    foreach ($id in $script:StylerMods) { $m = & $find $id; if ((& $isOn $m) -and [string](& $setting $m 'theme') -match $script:GlassThemeRx) { $glassUsed = $true } }
    $theme = Get-ZKProp $Config 'theme'
    if (-not $LowResources -and $glassUsed -and $theme -and (Get-ZKProp $theme 'transparency') -eq $false) {
        Set-ZKProp $theme 'transparency' $true; Set-ZKProp $mods 'Theme' $true; [void]$res.Modules.Add('Theme')
        $res.Fixes.Add('Hay efectos de cristal elegidos: se encienden las transparencias de Windows (apagadas se ven negros)')
    }
    # Translucent Windows: efecto global + reglas de proceso para los programas GDI de la lista
    if (& $isOn $tw) {
        $ts = Get-ZKProp $tw 'settings'
        $type = [string](Get-ZKProp $ts 'BackgroundEffects.type')
        if (-not $type -or $type -eq 'none') {   # configs de versiones anteriores (global en none + reglas)
            foreach ($k in @(0..40 | ForEach-Object { "RuledPrograms[$_].BackgroundEffects.type" })) {
                $v = [string](Get-ZKProp $ts $k); if ($v -and $v -ne 'none') { $type = $v; break }
            }
        }
        if (-not $type -or $type -eq 'none') { $type = 'acrylicblur' }
        if (-not $modernBackdrop -and $type -in 'mica', 'mica_tabbed', 'acrylicsystem') { $type = 'acrylicblur' }
        $rules = Get-ZKGlassRules (Get-ZKProp $Config 'compat')
        $want = [pscustomobject](Get-ZKTranslucentSettings -Type $type -NoGlass $rules.NoGlass -Untouched $rules.Untouched)
        if ((ConvertTo-Json $ts -Compress) -ne (ConvertTo-Json $want -Compress)) {
            Set-ZKProp $tw 'settings' $want
            $u = if ($rules.Untouched) { $rules.Untouched -join ', ' } else { 'ninguno' }
            $n = if ($rules.NoGlass) { $rules.NoGlass -join ', ' } else { 'ninguno' }
            & $fix $tw "Cristal ($type) en todo Windows. Sin intervencion del mod: $u. Sin Cristal (con colores): $n"
        }
    }
    # Iconos mas grandes que la barra
    $tb = & $find 'taskbar-icon-size'
    if (& $isOn $tb) {
        $h = [int](& $setting $tb 'TaskbarHeight'); $ic = [int](& $setting $tb 'IconSize')
        if ($h -gt 0 -and $ic -gt ($h - 12)) {
            $ic = [Math]::Max(16, $h - 12)
            & $setSetting $tb 'IconSize' $ic; & $setSetting $tb 'TaskbarButtonWidth' ([int]($ic * 1.6 + 6))
            & $fix $tb "Barra de $h px: iconos reducidos a $ic px para que no se recorten"
        }
    }
    # Esquinas demasiado redondas
    $cr = & $find 'custom-corner-radius'
    if ((& $isOn $cr) -and [int](& $setting $cr 'radius') -gt 20) {
        & $setSetting $cr 'radius' 20; & $setSetting $cr 'smallRadius' 10
        & $fix $cr 'Esquinas: maximo 20 px (con mas se rompen los bordes con escalado alto)'
    }
    # Mods que se pisan entre si
    $acc = & $find 'win11-accent-border'; $inv = & $find 'invisible-borders'
    if ((& $isOn $acc) -and (& $isOn $inv)) { & $disable $inv; & $fix $inv 'Bordes: no se puede tener borde de color y sin borde a la vez; se deja el de color' }
    $orb = & $find 'start-button-replacer'; $col = & $find 'taskbar-start-button-colorizer'
    if ((& $isOn $orb) -and (& $isOn $col)) { & $disable $col; & $fix $col 'Boton Inicio: el orb sustituye al logo, se quita el coloreado del logo' }
    # Cristal casi invisible en paneles con texto (Inicio, notificaciones, Explorador, Configuracion)
    foreach ($id in @($script:StylerMods | Where-Object { $_ -ne 'windows-11-taskbar-styler' })) {
        $m = & $find $id; if (-not (& $isOn $m)) { continue }
        $s = Get-ZKProp $m 'settings'; if (-not $s) { continue }
        $changed = $false
        foreach ($p in @($s.PSObject.Properties | Where-Object { $_.Name -like 'controlStyles*styles*' })) {
            $v = [string]$p.Value
            if ($v -match 'TintColor="#([0-9A-Fa-f]{2})([0-9A-Fa-f]{6})"' -and [Convert]::ToInt32($Matches[1], 16) -lt 0x4D) {
                Set-ZKProp $s $p.Name ($v -replace 'TintColor="#[0-9A-Fa-f]{2}', 'TintColor="#4D'); $changed = $true
            }
            if ($v -match 'TintOpacity="([\d.]+)"' -and [double]$Matches[1] -lt 0.3) {
                Set-ZKProp $s $p.Name ([string](Get-ZKProp $s $p.Name) -replace 'TintOpacity="[\d.]+"', 'TintOpacity="0.3"'); $changed = $true
            }
        }
        if ($changed) { & $fix $m "Transparencia limitada al 70 % en $id para que el texto se lea" }
    }
    $res
}

Export-ModuleMember -Function Get-ZKProp, Set-ZKProp, Get-ZKSystemProfile, Repair-ZKConfig, Get-ZKTranslucentSettings, Get-ZKGlassRules
