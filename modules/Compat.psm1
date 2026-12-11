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
# Translucent Windows: matriz de niveles por proceso. Listas en config.json -> compat.glassApps / compat.noGlassApps /
# compat.textFixApps / compat.untouchedApps (las cuatro editables en el asistente, Efectos de ventana; V2-006).
# BUG-006/BUG-007 (10/12/2026): el cristal interior es una LISTA BLANCA. Fuera de ella, solo marco nativo por diseño.
# Orden de evaluacion: N4 > N3 > navegadores > N1 > N2 (predeterminado). Las listas no se solapan: un programa
# puesto a mano en noGlassApps sale de la lista blanca (exclusion explicita).
#   Nivel 1 - Cristal completo (glassApps; si config.json no la tiene: Explorador y Configuracion, que en Windows 11
#             dibuja su marco ApplicationFrameHost.exe). Los navegadores, con cristal pero sin el renderizado del mod
#             (campos <input> legibles).
#   Nivel 2 - Solo marco nativo, PREDETERMINADO para todo lo demas: ThemeBackground=0 (interior y colores nativos del
#             programa, sin cristal en el area cliente) y el efecto solo en barra de titulo y bordes. En cualquier
#             proceso, las familias #32770 y TkTopLevel conservan el cristal interior con tinte (parche zk19).
#   Nivel 3 - Arreglo de texto (textFixApps): cristal completo + recomposicion de texto RichEdit/Static/#32770 SOLO en
#             motores de instalacion. Admite * y rutas (Inno Setup: *\is-*.tmp\*.tmp). NSIS se detecta solo (.ndata).
#   Nivel 4 - Sin intervencion (untouchedApps): el mod no toca el proceso. Notepad++ (tema nativo con NotepadPP.ps1).
# Los niveles 2 y 3 los ejecuta el parche de Windhawk.psm1 (ajustes ZkFrameOnlyApps / ZkTextFixApps). Con el mod
# original sin parche, ConvertTo-ZKUnpatchedSafeSettings degrada: nivel 2 -> sin cristal con colores; nivel 3 -> sin
# intervencion (texto nativo legible).
$script:UntouchedDefault = @('notepad++.exe', 'ZK-Custom.exe', 'ZK-BatteryBar.exe')
$script:OwnThemeApps     = @('notepad++.exe', 'ZK-Custom.exe', 'ZK-BatteryBar.exe')   # siempre nivel 4 (tema propio)
# control.exe solo abre el Panel de control: su ventana vive en explorer.exe (nivel 1). Se mantiene en la lista porque
# algunos applets (.cpl) se quedan en su proceso.
# Inno Setup (*\is-*.tmp\*.tmp) y NSIS (deteccion .ndata en el parche) son nivel 2: medido el 30/11/2026 con los
# instaladores oficiales, la recomposicion de texto del nivel 3 no sirve con sus controles (1,1-2:1 de contraste).
$script:FrameOnlyDefault = @('mmc.exe', 'regedit.exe', 'taskmgr.exe', 'msconfig.exe', 'dxdiag.exe', 'wordpad.exe', 'rundll32.exe', 'control.exe', '*\is-*.tmp\*.tmp')
# El instalador de Windows, MediaCreationTool y Rufus conservan el cristal completo (02/12/2026): con el tinte minimo B0
# (Windhawk.psm1) su texto mide >= 4,5:1 incluso con un fondo blanco detras. Nunca se degradan para 'arreglar' la lectura.
$script:TextFixDefault   = @('msiexec.exe', 'setup.exe', 'setupprep.exe', 'setuphost.exe', 'mediacreationtool*.exe')
# Nombres literales para degradar el nivel 3 con el mod original (sus reglas no admiten comodines)
$script:TextFixLiteral   = @('msiexec.exe', 'setup.exe', 'setupprep.exe', 'setuphost.exe', 'mediacreationtool.exe', 'mediacreationtool_22h2.exe',
                             'mediacreationtool22h2.exe', 'mediacreationtoolw11.exe')
$script:WebBrowserApps   = @('opera.exe', 'chrome.exe', 'msedge.exe', 'brave.exe', 'vivaldi.exe', 'firefox.exe')
# Nivel 1 (lista blanca) si config.json no trae compat.glassApps: solo procesos cubiertos por la bateria de terceros
$script:GlassDefault     = @('explorer.exe', 'SystemSettings.exe', 'ApplicationFrameHost.exe')
function Get-ZKCaptionGlassApps { @($script:FrameOnlyDefault) }   # compatibilidad: lista predeterminada del nivel 2
function Get-ZKTextFixLiteral { @($script:TextFixLiteral) }

function Get-ZKGlassRules($Compat) {
    <# Listas efectivas de los niveles 1-4. Si config.json no las tiene, las predeterminadas. Los programas con tema
       propio pasan siempre a nivel 4. Un programa solo esta en un nivel (prioridad 4 > 3 > 2 explicito > 1). #>
    $read = { param($key, $default)
        $has = if ($Compat -is [Collections.IDictionary]) { $Compat.Contains($key) } elseif ($Compat) { [bool]$Compat.PSObject.Properties[$key] } else { $false }
        $l = if ($has) { @(Get-ZKProp $Compat $key) } else { $default }
        @($l | Where-Object { $_ } | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ }) }
    $untouched = @(& $read 'untouchedApps' $script:UntouchedDefault)
    $noGlass   = @(& $read 'noGlassApps' $script:FrameOnlyDefault)
    $textFix   = @(& $read 'textFixApps' $script:TextFixDefault)
    $glass     = @(& $read 'glassApps' $script:GlassDefault)
    $untouched = @(@($untouched) + @(@($noGlass) + @($textFix) + @($glass) | Where-Object { $_ -in $script:OwnThemeApps }) | Select-Object -Unique)
    $textFix   = @($textFix | Where-Object { $_ -notin $untouched } | Select-Object -Unique)
    $noGlass   = @($noGlass | Where-Object { $_ -notin $untouched -and $_ -notin $textFix } | Select-Object -Unique)
    $glass     = @($glass | Where-Object { $_ -notin $untouched -and $_ -notin $textFix -and $_ -notin $noGlass } | Select-Object -Unique)
    [pscustomobject]@{ NoGlass = $noGlass; Untouched = $untouched; TextFix = $textFix; Glass = $glass; Caption = $noGlass }
}

function Get-ZKTranslucentSettings {
    param(
        [Parameter(Mandatory)][string]$Type,
        [string[]]$NoGlass = $null,      # $null = listas predeterminadas
        [string[]]$Untouched = $null,
        [string[]]$TextFix = $null,
        [string[]]$Glass = $null,
        [string[]]$Caption = $null,      # obsoleto (antes "cristal en el marco"): se trata como NoGlass
        [string]$BlurTint = 'B0232323',   # opacidad minima B0: legible incluso con un fondo blanco detras (ver Windhawk.psm1)
        [int]$Flyouts = 1
    )
    if ($null -eq $Untouched) { $Untouched = $script:UntouchedDefault }
    if ($null -eq $NoGlass)   { $NoGlass = if ($null -ne $Caption) { $Caption } else { $script:FrameOnlyDefault } }
    if ($null -eq $TextFix)   { $TextFix = $script:TextFixDefault }
    if ($null -eq $Glass)     { $Glass = $script:GlassDefault }
    $Untouched = @($Untouched | Where-Object { $_ } | Select-Object -Unique)
    $TextFix   = @($TextFix | Where-Object { $_ -and $_ -notin $Untouched } | Select-Object -Unique)
    $NoGlass   = @($NoGlass | Where-Object { $_ -and $_ -notin $Untouched -and $_ -notin $TextFix } | Select-Object -Unique)
    $Glass     = @($Glass | Where-Object { $_ -and $_ -notin $Untouched -and $_ -notin $TextFix -and $_ -notin $NoGlass } | Select-Object -Unique)
    $browsers  = @($script:WebBrowserApps | Where-Object { $_ -notin $Untouched -and $_ -notin $NoGlass -and $_ -notin $TextFix })
    # Global = nivel 2 predeterminado: interior nativo (ThemeBackground=0, sin acento del mod) y el efecto en el marco.
    # ZkGlassApps es la lista blanca que el parche lee (solo N1); fuera de ella y de N3/N4, solo marco. Los navegadores
    # tienen su propia regla (ThemeBackground=0 + efecto) y, sin estar en la lista, el parche les deja el efecto en el marco.
    $s = [ordered]@{ 'RenderingMod.ThemeBackground' = 0; 'RenderingMod.SysColors' = 0; 'RenderingMod.AccentColorControls' = 0
                     'BackgroundEffects.type' = $Type; 'BackgroundEffects.AccentBlurBehind' = $BlurTint; 'FlyoutsEffects' = $Flyouts
                     'ZkUntouchedApps' = ($Untouched -join ';'); 'ZkFrameOnlyApps' = ($NoGlass -join ';'); 'ZkTextFixApps' = ($TextFix -join ';')
                     'ZkGlassApps' = ($Glass -join ';') }
    $i = 0
    $rule = { param($app, [int]$colors, [string]$bgType = 'none')
        $s["RuledPrograms[$i].target"] = $app
        $s["RuledPrograms[$i].RenderingMod.ThemeBackground"] = $colors
        $s["RuledPrograms[$i].RenderingMod.AccentColorControls"] = $colors
        $s["RuledPrograms[$i].BackgroundEffects.type"] = $bgType
        $s["RuledPrograms[$i].BackgroundEffects.AccentBlurBehind"] = $BlurTint }
    # Nivel 4: el mod no interviene (comodines gestionados por ZkUntouchedApps en el parche zk12)
    foreach ($app in @($Untouched | Where-Object { $_ -notmatch '[*?]' })) { . $rule $app 0 'none'; $i++ }
    # Nivel 3 (instaladores): cristal completo con el renderizado del mod. Las reglas del mod no admiten comodines:
    # cada comodin se cubre con los nombres literales conocidos (Get-ZKTextFixLiteral)
    $fixNames = @(foreach ($f in $TextFix) { if ($f -match '[*?\\]') { @($script:TextFixLiteral | Where-Object { $_ -like $f }) } else { $f } })
    foreach ($app in @($fixNames | Select-Object -Unique)) { . $rule $app 1 $Type; $i++ }
    # Navegadores: efecto en la barra sin renderizado del mod (campos <input> legibles)
    foreach ($br in $browsers) { . $rule $br 0 $Type; $i++ }
    # Nivel 1 (lista blanca): cristal completo con el renderizado del mod
    foreach ($app in @($Glass | Where-Object { $_ -notmatch '[*?]' })) { . $rule $app 1 $Type; $i++ }
    # Nivel 2 (noGlassApps y todo lo demas): sin regla; el global ya es interior nativo y el parche limita el efecto al marco
    $s
}

# ---------- Vigilancia del Explorador tras aplicar ----------
# Fallo real (29/11/2026): avisos "Exception Processing Message 0xc0000005 - Unexpected parameters" (System, ID 26) en
# ventanas de carpeta durante aplicaciones completas; cierres reales (Application, ID 1000) en KERNELBASE.dll +0xb5fd0 el
# 25/11. Si el modulo con error es el DLL de un mod de Windhawk (<id>_<version>_<hash>.dll), ese mod se pone en
# "perfil seguro": se desactiva y Repair-ZKConfig lo mantiene desactivado (cache\zk-safe-mode.json) hasta que el
# usuario lo vuelva a elegir; asi no hay bucles de reinicio.
function Get-ZKSafeModePath([string]$Root) { Join-Path $Root 'cache\zk-safe-mode.json' }

function Get-ZKModIdFromModule([string]$Module) {
    if ($Module -match '^(?<id>(local@)?[a-z0-9][a-z0-9\-@.]*?)_[^_]+_\d+\.dll$') { return $Matches.id }
    $null
}

function Test-ZKExplorerHealth {
    <# Espera hasta $Since + $WaitSec y devuelve los cierres (ID 1000) y avisos (ID 26) de explorer.exe desde $Since. #>
    param([Parameter(Mandatory)][datetime]$Since, [int]$WaitSec = 10)
    $left = ($Since.AddSeconds($WaitSec) - (Get-Date)).TotalMilliseconds
    if ($left -gt 0) { Start-Sleep -Milliseconds ([int]$left) }
    $crashes = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1000 } -MaxEvents 50 -ErrorAction SilentlyContinue |
        Where-Object { $_.TimeCreated -ge $Since -and [string]$_.Properties[0].Value -eq 'explorer.exe' } |
        ForEach-Object { [pscustomobject]@{ Time = $_.TimeCreated; Module = [string]$_.Properties[3].Value; Code = [string]$_.Properties[6].Value; Offset = [string]$_.Properties[7].Value
                                            ModId = Get-ZKModIdFromModule ([string]$_.Properties[3].Value) } })
    $popups = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 26 } -MaxEvents 50 -ErrorAction SilentlyContinue |
        Where-Object { $_.TimeCreated -ge $Since -and $_.Message -match 'explorer\.exe' -and $_.Message -match '0xc0000005' } |
        ForEach-Object { [pscustomobject]@{ Time = $_.TimeCreated; Text = ($_.Message -replace '\s+', ' ') } })
    [pscustomobject]@{ Healthy = (-not $crashes -and -not $popups); Crashes = $crashes; Popups = $popups
                       SuspectMods = @($crashes | Where-Object ModId | ForEach-Object ModId | Select-Object -Unique) }
}

function Set-ZKSafeMode {
    <# Desactiva en Windhawk los mods culpables y los apunta en cache\zk-safe-mode.json. #>
    param([Parameter(Mandatory)][string]$Root, [string[]]$ModIds, [string]$Reason)
    if (-not $ModIds) { return }
    $p = Get-ZKSafeModePath $Root
    $cur = @(); if (Test-Path $p) { try { $cur = @((Get-Content $p -Raw | ConvertFrom-Json).mods) } catch { } }
    $all = @(@($cur) + @($ModIds | ForEach-Object { $_ -replace '^local@', '' }) | Where-Object { $_ } | Select-Object -Unique)
    $data = [ordered]@{ mods = $all; reason = $Reason; when = (Get-Date -Format 's') }
    New-Item -ItemType Directory -Force -Path (Split-Path $p) | Out-Null
    [IO.File]::WriteAllText($p, (ConvertTo-Json $data), (New-Object Text.UTF8Encoding($false)))
    foreach ($id in $ModIds) {
        if (Get-Command Invoke-WindhawkCli -ErrorAction SilentlyContinue) { Invoke-WindhawkCli -Arguments @('mod', 'disable', $id, '--quiet') -AllowFailure | Out-Null }
    }
}

function Get-ZKSafeModeMods([string]$Root) {
    $p = Get-ZKSafeModePath $Root
    if (-not (Test-Path $p)) { return @() }
    try { @((Get-Content $p -Raw | ConvertFrom-Json).mods) } catch { @() }
}

# ---------- Acceso uniforme a PSCustomObject (Install) y hashtables ----------

function Get-ZKProp($o, [string]$n) {
    if ($null -eq $o) { return $null }
    if ($o -is [Collections.IDictionary]) { return $o[$n] }
    $p = $o.PSObject.Properties[$n]; if ($p) { $p.Value } else { $null }
}
function Resolve-ZKTranslucentEffect {
    <# Efecto de Translucent Windows a partir de sus ajustes (funcion pura, solo lectura). Sin -Process: el efecto que
       Repair-ZKConfig mantiene (global; configs antiguas con el global en none toman la primera regla con efecto; si no
       hay ninguno, acrylicblur). Con -Process: el efecto que el mod aplica a ese ejecutable (BUG-009): manda la regla
       RuledPrograms[i] cuyo target coincide, incluido 'none'; si no hay regla, el global ('none' si esta vacio).
       Mica y el acrilico del sistema no existen antes de la build 22621: ahi pasan a acrylicblur. #>
    param($Settings, [bool]$ModernBackdrop = $true, [string]$Process = '')
    $fallback = { param([string]$t) if (-not $ModernBackdrop -and $t -in 'mica', 'mica_tabbed', 'acrylicsystem') { 'acrylicblur' } else { $t } }
    $global = [string](Get-ZKProp $Settings 'BackgroundEffects.type')
    if ($Process) {
        # Igual que LoadWindowProcessRules del mod: la lista acaba en el primer target vacio; vale el nombre del
        # ejecutable, su ruta completa o una carpeta que la contenga. -Process puede ser nombre o ruta completa.
        $leaf = Split-Path $Process -Leaf
        for ($i = 0; $i -le 200; $i++) {
            $target = [string](Get-ZKProp $Settings "RuledPrograms[$i].target")
            if (-not $target) { break }
            $hit = ($target -ieq $leaf) -or ($target -ieq $Process) -or
                   ($Process.Contains('\') -and $Process.StartsWith($target.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase))
            if ($hit) {
                $t = [string](Get-ZKProp $Settings "RuledPrograms[$i].BackgroundEffects.type")
                if (-not $t) { $t = 'none' }
                return (& $fallback $t)
            }
        }
        if (-not $global) { return 'none' }
        return (& $fallback $global)
    }
    $type = $global
    if (-not $type -or $type -eq 'none') {   # configs de versiones anteriores (global en none + reglas)
        foreach ($k in @(0..40 | ForEach-Object { "RuledPrograms[$_].BackgroundEffects.type" })) {
            $v = [string](Get-ZKProp $Settings $k); if ($v -and $v -ne 'none') { $type = $v; break }
        }
    }
    if (-not $type -or $type -eq 'none') { $type = 'acrylicblur' }
    & $fallback $type
}
function Set-ZKProp($o, [string]$n, $v) {
    if ($o -is [Collections.IDictionary]) { $o[$n] = $v; return }
    if ($o.PSObject.Properties[$n]) { $o.$n = $v } else { $o | Add-Member -NotePropertyName $n -NotePropertyValue $v -Force }
}

function Get-ZKSystemProfile {
    <# Datos del equipo para decidir automaticamente si conviene el modo de bajos recursos. #>
    $ram = 0; $gpus = @(); $vramMB = 0
    try { $ram = [Math]::Round((Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 5 -ErrorAction Stop).TotalPhysicalMemory / 1GB, 1) } catch { }
    try {
        $vcs = @(Get-CimInstance Win32_VideoController -OperationTimeoutSec 5 -ErrorAction Stop)
        $gpus = @($vcs | ForEach-Object { $_.Name })
        $maxV = ($vcs | ForEach-Object { [long]$_.AdapterRAM } | Measure-Object -Maximum).Maximum
        if ($maxV -gt 0) { $vramMB = [int][Math]::Round($maxV / 1MB) }
    } catch { }
    $cores = [Environment]::ProcessorCount
    $wpfTier = 2
    try { $wpfTier = ([System.Windows.Media.RenderCapability]::Tier -shr 16) } catch { $wpfTier = 2 }
    $transp = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue).EnableTransparency
    $reasons = @()
    if ($ram -gt 0 -and $ram -le 8.1) { $reasons += "$ram GB de RAM" }
    if ($ram -eq 0 -and -not $gpus) { $reasons += 'no se pudo leer el hardware' }
    if ($cores -le 4) { $reasons += "$cores nucleos" }
    if ($wpfTier -lt 2) { $reasons += "aceleracion grafica limitada (WPF Tier $wpfTier)" }
    if (@($gpus | Where-Object { $_ -match 'Basic Display|Basic Render|VMware|VirtualBox|Hyper-V|HD Graphics\s*(2000|3000|4000|4400|500|510|520|530|610|620)|UHD Graphics\s*600|Radeon R[2-5]\b' }).Count) {
        $reasons += 'grafica basica, integrada antigua o virtual'
    }
    $machineKey = "$($env:COMPUTERNAME)|$ram|$cores|$wpfTier"
    [pscustomobject]@{
        RamGB        = $ram
        Cores        = $cores
        Gpus         = $gpus
        VramMB       = $vramMB
        WpfTier      = $wpfTier
        Transparency = ($transp -ne 0)
        LowEnd       = [bool]$reasons.Count
        Reasons      = $reasons
        MachineKey   = $machineKey
    }
}

function Repair-ZKConfig {
    <# Corrige en memoria las combinaciones que dan fallos graficos. Devuelve que mods y modulos hay que
       (re)aplicar por culpa de las correcciones y la lista de mensajes. #>
    param([Parameter(Mandatory)]$Config, [int]$Build = 0, [switch]$LowResources, [string[]]$SafeModeMods = @())
    if (-not $Build) { $Build = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').CurrentBuild }
    $osCaps = if (Get-Command Get-ZKOsCapabilities -ErrorAction SilentlyContinue) { Get-ZKOsCapabilities -OverrideBuild $Build } else { $null }
    $res = [pscustomobject]@{ Fixes = New-Object System.Collections.Generic.List[string]
                              Mods = New-Object System.Collections.Generic.HashSet[string]
                              Modules = New-Object System.Collections.Generic.HashSet[string]
                              Capabilities = $osCaps }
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
    # Perfil seguro: mods que tumbaron explorer.exe tras una aplicacion (Test-ZKExplorerHealth) siguen desactivados
    foreach ($sid in @($SafeModeMods | Where-Object { $_ })) {
        $sm = & $find $sid
        if (& $isOn $sm) { & $disable $sm; & $fix $sm "Perfil seguro: el mod $sid cerro el Explorador tras una aplicacion anterior y sigue desactivado (cache\zk-safe-mode.json)" }
    }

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
            $changed = $false; $removedArt = $false
            $propNames = if ($s -is [Collections.IDictionary]) { @($s.Keys) } else { @($s.PSObject.Properties | ForEach-Object { $_.Name }) }
            foreach ($pn in @($propNames | Where-Object { $_ -like 'controlStyles*styles*' })) {
                $v = [string](Get-ZKProp $s $pn); $new = $v
                if ($v -match '^(\w+):=<WindhawkBlur[^>]*TintColor="#[0-9A-Fa-f]{2}([0-9A-Fa-f]{6})"') { $new = "$($Matches[1])=#FF$($Matches[2])" }
                # TintColor puede venir como #RRGGBB o #AARRGGBB (antes el formato ARGB se quedaba con desenfoque)
                elseif ($v -match '^(\w+):=<AcrylicBrush[^>]*TintColor="#(?:[0-9A-Fa-f]{2})?([0-9A-Fa-f]{6})"') { $new = "$($Matches[1])=#FF$($Matches[2])" }
                elseif ($v -match '^(\w+):=<ImageBrush\b') {
                    $baseHex = if ($Config.palette -and (Get-ZKProp $Config.palette 'base')) { ([string](Get-ZKProp $Config.palette 'base')).TrimStart('#') } else { '1A1B26' }
                    $new = "$($Matches[1])=#F2$baseHex"
                    $removedArt = $true
                }
                if ($new -ne $v) { Set-ZKProp $s $pn $new; $changed = $true }
            }
            if ($removedArt) { & $fix $m "Bajos recursos: imagen PNG superpuesta retirada en $id para mantener dibujo ligero" }
            elseif ($changed) { & $fix $m "Bajos recursos: colores solidos en lugar de desenfoque ($id)" }
        }
        $perf = Get-ZKProp $Config 'performance'
        if (-not $perf) { $perf = [pscustomobject]@{}; Set-ZKProp $Config 'performance' $perf }
        if (-not [bool](Get-ZKProp $perf 'disableAutoExpand')) {
            Set-ZKProp $perf 'disableAutoExpand' $true
            $res.Fixes.Add('Bajos recursos: sondeo automatico de catalogo en internet desactivado al iniciar')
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
        $type = Resolve-ZKTranslucentEffect -Settings $ts -ModernBackdrop $modernBackdrop
        $rules = Get-ZKGlassRules (Get-ZKProp $Config 'compat')
        $want = [pscustomobject](Get-ZKTranslucentSettings -Type $type -NoGlass $rules.NoGlass -Untouched $rules.Untouched -TextFix $rules.TextFix -Glass $rules.Glass)
        if ((ConvertTo-Json $ts -Compress) -ne (ConvertTo-Json $want -Compress)) {
            Set-ZKProp $tw 'settings' $want
            $u = if ($rules.Untouched) { $rules.Untouched -join ', ' } else { 'ninguno' }
            $n = if ($rules.NoGlass) { $rules.NoGlass -join ', ' } else { 'ninguno' }
            $f3 = if ($rules.TextFix) { $rules.TextFix -join ', ' } else { 'ninguno' }
            $g1 = if ($rules.Glass) { $rules.Glass -join ', ' } else { 'ninguno' }
            & $fix $tw "Cristal ($type): interior solo en la lista blanca ($g1) y en dialogos/Tk; el resto, solo marco nativo. Nivel 4 sin intervencion: $u. Nivel 2 a mano: $n. Nivel 3 arreglo de texto: $f3"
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
    # Reloj de 3 lineas: limpiar claves no declaradas (controlStyles*) y exigir altura minima de barra de 48 px
    $clk = & $find 'taskbar-clock-customization'
    if (& $isOn $clk) {
        $clkSet = Get-ZKProp $clk 'settings'
        if ($clkSet) {
            $clkKeys = if ($clkSet -is [Collections.IDictionary]) { @($clkSet.Keys) } else { @($clkSet.PSObject.Properties | ForEach-Object { $_.Name }) }
            $badClkKeys = @($clkKeys | Where-Object { $_ -like 'controlStyles*' -or $_ -like 'resourceVariables*' })
            if ($badClkKeys.Count -gt 0) {
                foreach ($bk in $badClkKeys) {
                    if ($clkSet -is [Collections.IDictionary]) { $clkSet.Remove($bk) }
                    else { $clkSet.PSObject.Properties.Remove($bk) }
                }
                & $fix $clk 'Reloj de la barra: eliminadas claves XAML no declaradas en taskbar-clock-customization'
            }
        }
        $topL = [string](& $setting $clk 'TopLine')
        $midL = [string](& $setting $clk 'MiddleLine')
        $botL = [string](& $setting $clk 'BottomLine')
        $activeLines = 0
        if ($topL.Trim()) { $activeLines += ([regex]::Matches($topL, '%newline%|\\n|`n')).Count + 1 }
        if ($midL.Trim()) { $activeLines += ([regex]::Matches($midL, '%newline%|\\n|`n')).Count + 1 }
        if ($botL.Trim()) { $activeLines += ([regex]::Matches($botL, '%newline%|\\n|`n')).Count + 1 }
        if ($activeLines -ge 3) {
            $tb = & $find 'taskbar-icon-size'
            if (-not (& $isOn $tb)) {
                $tb = & $addMod 'taskbar-icon-size' 'Taskbar height and icon size' @{ TaskbarHeight = 48; IconSize = 24; TaskbarButtonWidth = 44 }
                & $fix $tb 'Reloj de 3 lineas: altura minima de la barra fijada en 48 px para evitar recortes'
            } else {
                $curH = [int](& $setting $tb 'TaskbarHeight')
                if ($curH -lt 48) {
                    & $setSetting $tb 'TaskbarHeight' 48
                    $curIc = [int](& $setting $tb 'IconSize')
                    if ($curIc -le 0) { & $setSetting $tb 'IconSize' 24; & $setSetting $tb 'TaskbarButtonWidth' 44 }
                    & $fix $tb "Reloj de 3 lineas: altura de la barra subida de $curH px a 48 px para evitar recortes"
                }
            }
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
        # Claves por igual para hashtables (asistente) y PSCustomObject (config.json): con PSObject.Properties de una
        # hashtable solo salen Count/Keys/Values y la regla se saltaba en silencio
        $sKeys = if ($s -is [Collections.IDictionary]) { @($s.Keys) } else { @($s.PSObject.Properties | ForEach-Object { $_.Name }) }
        foreach ($pn in @($sKeys | Where-Object { $_ -like 'controlStyles*styles*' })) {
            $v = [string](Get-ZKProp $s $pn)
            if ($v -match 'TintColor="#([0-9A-Fa-f]{2})([0-9A-Fa-f]{6})"' -and [Convert]::ToInt32($Matches[1], 16) -lt 0x4D) {
                Set-ZKProp $s $pn ($v -replace 'TintColor="#[0-9A-Fa-f]{2}', 'TintColor="#4D'); $changed = $true
            }
            if ($v -match 'TintOpacity="([\d.]+)"' -and [double]::Parse($Matches[1], [Globalization.CultureInfo]::InvariantCulture) -lt 0.3) {
                Set-ZKProp $s $pn ([string](Get-ZKProp $s $pn) -replace 'TintOpacity="[\d.]+"', 'TintOpacity="0.3"'); $changed = $true
            }
        }
        if ($changed) { & $fix $m "Transparencia limitada al 70 % en $id para que el texto se lea" }
    }

    # Monitor de bateria inalambrica: legibilidad sobre barras transparentes/translucidas y modo bajos recursos
    $bat = Get-ZKProp $Config 'battery'
    if ($bat -and [bool](Get-ZKProp $bat 'enabled')) {
        if ($LowResources) {
            $poll = [int](Get-ZKProp $bat 'pollSeconds')
            $needLow = ($poll -lt 120) -or (-not [bool](Get-ZKProp $bat 'lowResources'))
            if ($needLow) {
                if ($poll -lt 120) { Set-ZKProp $bat 'pollSeconds' 120 }
                Set-ZKProp $bat 'lowResources' $true
                Set-ZKProp $mods 'BatteryMonitor' $true
                [void]$res.Modules.Add('BatteryMonitor')
                $res.Fixes.Add('Bajos recursos: monitor de bateria en modo ligero (sondeo cada 120 s)')
            }
        }

        $tbStyler = & $find 'windows-11-taskbar-styler'
        $tbTransparent = $false
        if (& $isOn $tbStyler) {
            $tbTheme = [string](& $setting $tbStyler 'theme')
            if ($tbTheme -match ($script:GlassThemeRx + '|Transparent|Clear|Bubbles|DockLike|CleanSlate|Borderless|OS26')) {
                $tbTransparent = $true
            }
            $tbSettings = Get-ZKProp $tbStyler 'settings'
            if (-not $tbTransparent -and $tbSettings) {
                $props = if ($tbSettings -is [Collections.IDictionary]) { $tbSettings.Values } else { $tbSettings.PSObject.Properties | ForEach-Object { $_.Value } }
                foreach ($v in @($props)) {
                    $sv = [string]$v
                    if ($sv -match 'WindhawkBlur|AcrylicBrush') { $tbTransparent = $true; break }
                    if ($sv -match 'TintColor="#([0-9A-Fa-f]{2})[0-9A-Fa-f]{6}"' -and [Convert]::ToInt32($Matches[1], 16) -lt 0xE0) { $tbTransparent = $true; break }
                }
            }
        }
        $wiz = Get-ZKProp $Config 'wizard'
        $wizOpts = if ($wiz) { Get-ZKProp $wiz 'options' } else { $null }
        $tbOpt = if ($wizOpts) { Get-ZKProp $wizOpts 'taskbar' } else { $null }
        if (-not $tbTransparent -and $tbOpt -and ([bool](Get-ZKProp $tbOpt 'usePalette') -or [bool](Get-ZKProp $tbOpt 'bg')) -and [int](Get-ZKProp $tbOpt 'transp') -ge 15) {
            $tbTransparent = $true
        }
        if (-not $tbTransparent -and (& $isOn $tw)) { $tbTransparent = $true }

        if ($tbTransparent -and -not [bool](Get-ZKProp $bat 'backdrop')) {
            Set-ZKProp $bat 'backdrop' $true
            Set-ZKProp $mods 'BatteryMonitor' $true
            [void]$res.Modules.Add('BatteryMonitor')
            $res.Fixes.Add('Monitor de bateria: fondo pildora activado automaticamente para garantizar legibilidad sobre barra transparente')
        }
    }

    # Menu Inicio con imagen PNG decorativa: exigir velo oscuro detras de iconos y textos para mantener contraste
    $smMod = & $find 'windows-11-start-menu-styler'
    if (-not $LowResources -and (& $isOn $smMod)) {
        $smSet = Get-ZKProp $smMod 'settings'
        if ($smSet) {
            $smKeys = if ($smSet -is [Collections.IDictionary]) { @($smSet.Keys) } else { @($smSet.PSObject.Properties | ForEach-Object { $_.Name }) }
            $hasPngBg = $false; $hasScrim = $false; $maxCs = -1
            foreach ($k in $smKeys) {
                if ($k -match '^controlStyles\[(\d+)\]\.') {
                    $idxNum = [int]$Matches[1]; if ($idxNum -gt $maxCs) { $maxCs = $idxNum }
                }
                $val = [string](Get-ZKProp $smSet $k)
                if ($val -match '<ImageBrush\b') { $hasPngBg = $true }
                if ($k -match '^controlStyles\[(\d+)\]\.target$' -and $val -match 'StartInnerFrame|TopLevelSuggestionsListView|PinnedList') {
                    $st0 = [string](Get-ZKProp $smSet "controlStyles[$($Matches[1])].styles[0]")
                    if ($st0 -match 'Background=#[3-9A-Fa-f][0-9A-Fa-f]{7}|Background:=<SolidColorBrush') { $hasScrim = $true }
                }
            }
            if ($hasPngBg -and -not $hasScrim) {
                $nextIdx = $maxCs + 1
                & $setSetting $smMod "controlStyles[$nextIdx].target" 'StartMenu.StartInnerFrame'
                & $setSetting $smMod "controlStyles[$nextIdx].styles[0]" 'Background=#540D1017'
                & $setSetting $smMod "controlStyles[$nextIdx].styles[1]" 'CornerRadius=8'
                & $fix $smMod 'Menu Inicio con imagen PNG: velo oscuro aplicado detras de los iconos para garantizar legibilidad'
            }
        }
    }

    # Explorador con marca de agua PNG: velo oscuro de contraste en modo normal; retirada automatica en Bajos recursos
    if (& $isOn $expl) {
        $exSet = Get-ZKProp $expl 'settings'
        if ($exSet) {
            $exKeys = if ($exSet -is [Collections.IDictionary]) { @($exSet.Keys) } else { @($exSet.PSObject.Properties | ForEach-Object { $_.Name }) }
            $hasExPng = $false; $hasExScrim = $false; $maxExCs = -1
            foreach ($k in $exKeys) {
                if ($k -match '^controlStyles\[(\d+)\]\.') { $idxN = [int]$Matches[1]; if ($idxN -gt $maxExCs) { $maxExCs = $idxN } }
                $val = [string](Get-ZKProp $exSet $k)
                if ($val -match '<ImageBrush\b') {
                    $hasExPng = $true
                    if ($LowResources) {
                        Set-ZKProp $exSet $k 'Background=Transparent'
                        & $fix $expl 'Bajos recursos: marca de agua PNG retirada del Explorador'
                    }
                }
                if ($k -match '^controlStyles\[(\d+)\]\.target$' -and $val -match 'ItemsView|ShellTab|NavigationBarControlGrid') {
                    $st0 = [string](Get-ZKProp $exSet "controlStyles[$($Matches[1])].styles[0]")
                    if ($st0 -match 'Background=#[89A-Fa-f][0-9A-Fa-f]{7}') { $hasExScrim = $true }
                }
            }
            if ($hasExPng -and -not $LowResources -and -not $hasExScrim) {
                $nextEx = $maxExCs + 1
                & $setSetting $expl "controlStyles[$nextEx].target" 'ItemsView'
                & $setSetting $expl "controlStyles[$nextEx].styles[0]" 'Background=#B80D1017'
                & $fix $expl 'Explorador con marca de agua PNG: velo oscuro aplicado detras de las listas para mantener contraste >= 4.5:1'
            }
        }
    }
    $res
}

Export-ModuleMember -Function Get-ZKProp, Set-ZKProp, Resolve-ZKTranslucentEffect, Get-ZKSystemProfile, Repair-ZKConfig, Get-ZKTranslucentSettings, Get-ZKGlassRules, Get-ZKCaptionGlassApps, Get-ZKTextFixLiteral, Test-ZKExplorerHealth, Set-ZKSafeMode, Get-ZKSafeModeMods, Get-ZKSafeModePath, Get-ZKModIdFromModule
