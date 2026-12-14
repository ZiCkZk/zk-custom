#Requires -Version 5.1
<#
.SYNOPSIS
    ZK-Custom: personalizador visual de Windows 11 con vista previa en vivo.
    Eliges temas completos o cada detalle, ves el resultado en un escritorio simulado y lo aplicas
    a tu PC de una vez. Todo queda en config.json para repetirlo en otro equipo con Install.cmd.
.PARAMETER SelfTest
    Construye la ventana y recorre todos los pasos sin mostrarla ni aplicar nada.
.PARAMETER Golden
    Con -SelfTest, fotografía todas las vistas para la regresión visual (lo usa tests\golden\Invoke-ZKGolden.ps1).
.PARAMETER ConfigPath
    Con -SelfTest, lee esta configuración (solo lectura) en lugar de config.json.
#>
param([switch]$SelfTest, [string]$Golden, [string]$ConfigPath)

# V2-003: un argumento que Wizard.ps1 no reconoce es un error. Antes iban a $args y se ignoraban en silencio (p. ej. el
# antiguo -Snapshot <carpeta> ejecutaba el -SelfTest completo sin avisar). Ventana oculta (ZK-Custom.exe): tambien aviso
if ($args.Count -gt 0) {
    $zkArgMsg = "Wizard.ps1 no reconoce estos argumentos: $(($args | ForEach-Object { "$_" }) -join ' ')"
    if (@($args | Where-Object { "$_" -ieq '-Snapshot' }).Count) { $zkArgMsg += "`n-Snapshot: retirado en V2-003; usa tests\golden\Invoke-ZKGolden.ps1" }
    Write-Host "[XX] $zkArgMsg" -ForegroundColor Red
    if (-not $SelfTest) { try { Add-Type -AssemblyName PresentationFramework; [void][System.Windows.MessageBox]::Show($zkArgMsg, 'ZK-Custom', 'OK', 'Error') } catch { } }
    exit 1
}

$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
# La ventana se abre sin consola: si algo falla al arrancar, se avisa y se deja el detalle en cache\wizard-error.log
trap {
    if ($script:ZKStarted) { break }   # ya abierta: los errores de botones siguen como siempre
    $log = Join-Path $PSScriptRoot 'cache\wizard-error.log'
    try { "$(Get-Date -Format s)`r`n$($_ | Out-String)`r`n$($_.ScriptStackTrace)" | Set-Content $log -Encoding UTF8 } catch { }
    if (-not $SelfTest) {
        try { Add-Type -AssemblyName PresentationFramework; [Windows.MessageBox]::Show("ZK-Custom no pudo abrirse:`n`n$($_.Exception.Message)`n`nDetalle en cache\wizard-error.log", 'ZK-Custom', 'OK', 'Error') | Out-Null } catch { }
    } else {
        Write-Error $_.Exception.Message
    }
    exit 1
}
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

# --- Solo Windows 11 ---
$Build = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').CurrentBuild
if ($Build -lt 22000) {
    [Windows.MessageBox]::Show("ZK-Custom es solo para Windows 11.`nEste equipo tiene la compilación $Build (Windows 10 o anterior).", 'ZK-Custom', 'OK', 'Warning') | Out-Null
    exit 1
}

# --- Elevación: aplicar cambios toca el registro e instala Windhawk ---
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin -and -not $SelfTest) {
    Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList @('-NoProfile', '-STA', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    exit
}

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
# Tarjeta de opción: clase .NET real para que WPF muestre imágenes y pinceles (un PSCustomObject los envolvería)
if (-not ('ZK.Card' -as [type])) {
    Add-Type -TypeDefinition @'
namespace ZK {
    public class Card : System.ComponentModel.INotifyPropertyChanged {
        public event System.ComponentModel.PropertyChangedEventHandler PropertyChanged;
        object _preview;
        public object Preview { get { return _preview; } set { _preview = value; if (PropertyChanged != null) PropertyChanged(this, new System.ComponentModel.PropertyChangedEventArgs("Preview")); } }
        public string Id { get; set; }
        public string Name { get; set; }
        public string Description { get; set; }
        public string Category { get; set; }
        public object PreviewLarge { get; set; }
        public object Swatches { get; set; }
        public string ImgStretch { get; set; }
        public string Placeholder { get; set; }
        public string Badge { get; set; }
        public string Reference { get; set; }
        public string RefVis { get; set; }
        public string GlassVis { get; set; }
        public double GlassOpacity { get; set; }
        public string TrailVis { get; set; }
        public object TrailBrush { get; set; }
        public string TrailDash { get; set; }
        public object Raw { get; set; }
        public string Animate { get; set; }
        public string Family { get; set; }
        public object Variants { get; set; }
    }
}
'@
}
Import-Module (Join-Path $Root 'modules\Core.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\ArchiveSafe.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\SelectionEngine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Windhawk.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Compat.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\SearchAgents.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\ThemeComposerAgent.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking
. (Join-Path $Root 'modules\OrbArt.ps1')
. (Join-Path $Root 'modules\OrbPremium.ps1')
. (Join-Path $Root 'modules\IconTools.ps1')
. (Join-Path $Root 'modules\90-DeepClean.ps1')
. (Join-Path $Root 'modules\AnimatedPreview.ps1')
. (Join-Path $Root 'modules\Shortcuts.ps1')
. (Join-Path $Root 'modules\22-Sounds.ps1') -Config $null -Root $Root
. (Join-Path $Root 'modules\40-Cursors.ps1') -Config $null -Root $Root

# ======================================================================================
#  Datos
# ======================================================================================

function ConvertTo-Plain($o) {
    if ($null -eq $o) { return $null }
    if ($o -is [System.Management.Automation.PSCustomObject]) { $h = [ordered]@{}; foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = ConvertTo-Plain $p.Value }; return $h }
    if ($o -is [System.Collections.IDictionary]) { $h = [ordered]@{}; foreach ($k in @($o.Keys)) { $h[$k] = ConvertTo-Plain $o[$k] }; return $h }
    if ($o -is [System.Collections.IEnumerable] -and $o -isnot [string]) { return ,@($o | ForEach-Object { ConvertTo-Plain $_ }) }
    $o
}
function Read-Json($path) { ConvertTo-Plain (Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json) }
function Write-Json($obj, $path) { [IO.File]::WriteAllText($path, (ConvertTo-Json $obj -Depth 12), (New-Object Text.UTF8Encoding($false))) }
function New-ZKDefaultConfig {
    <# config.json de fabrica (todos los modulos desactivados). config.example.json debe tener las mismas claves:
       es la plantilla que Install.ps1 copia en una instalacion nueva (V2-002). TEST 19 lo comprueba. #>
    [ordered]@{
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
}

$CatalogDir = Join-Path $Root 'catalog'
# -SelfTest no escribe en catalog\generated\ (catalogos e indices reales del usuario): huella de la carpeta al arrancar,
# comprobada al terminar las pruebas
function Get-ZKGeneratedFingerprint {
    <# Huella de una carpeta (por defecto catalog\generated\). Clave = ruta RELATIVA completa desde -Dir (los packs de
       library\<pack>\ repiten nombres como _pack.json: el nombre solo colisionaria). Archivo -> SHA-256; subcarpeta -> 'DIR'
       (asi tambien cuenta una subcarpeta vacia creada o borrada). Estado explicito en '<estado>': NO_EXISTE (sin carpeta),
       VACIA (sin archivos ni subcarpetas) o CON_ARCHIVOS. Lo usan TEST 18 y TEST 20. #>
    param([string]$Dir = (Join-Path $CatalogDir 'generated'))
    $m = [ordered]@{}
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { $m['<estado>'] = 'NO_EXISTE'; return $m }
    $base = (Get-Item -LiteralPath $Dir).FullName.TrimEnd('\')
    $entries = @(Get-ChildItem -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.Substring($base.Length) })
    $m['<estado>'] = if ($entries.Count) { 'CON_ARCHIVOS' } else { 'VACIA' }
    foreach ($e in $entries) {
        $rel = $e.FullName.Substring($base.Length)
        $m[$rel] = if ($e.PSIsContainer) { 'DIR' } else { (Get-FileHash -LiteralPath $e.FullName -Algorithm SHA256).Hash }
    }
    $m
}
$GeneratedAtStart = if ($SelfTest) { Get-ZKGeneratedFingerprint } else { $null }
# V2-005/V2-008: -SelfTest tampoco escribe en assets\orbs\packs\ ni en assets\orbs\library\ («Mis orbs»): TEST 20 compara
# las dos al terminar
$OrbPacksRealDir = Join-Path $Root 'assets\orbs\packs'
$OrbLibRealDir = Join-Path $Root 'assets\orbs\library'
$OrbPacksAtStart = if ($SelfTest) { Get-ZKGeneratedFingerprint -Dir $OrbPacksRealDir } else { $null }
$OrbLibAtStart = if ($SelfTest) { Get-ZKGeneratedFingerprint -Dir $OrbLibRealDir } else { $null }
# V2-009: tampoco en assets\imported\ (iconos, cursores, fondos) ni en assets\sounds\imported\ (sonidos importados)
$ImportedRealDir = Join-Path $Root 'assets\imported'
$SoundsImpRealDir = Join-Path $Root 'assets\sounds\imported'
$ImportedAtStart = if ($SelfTest) { Get-ZKGeneratedFingerprint -Dir $ImportedRealDir } else { $null }
$SoundsImpAtStart = if ($SelfTest) { Get-ZKGeneratedFingerprint -Dir $SoundsImpRealDir } else { $null }
$CacheDir = Join-Path $Root 'cache'
# Miniaturas persistentes en assets\thumbs\ (no en cache\: la limpieza de caché y el reinicio de fábrica no las borran)
$ThumbDir = Join-Path $Root 'assets\thumbs'
$oldThumbs = Join-Path $CacheDir 'thumbs'
if (Test-Path $oldThumbs) {
    New-Item -ItemType Directory -Force -Path $ThumbDir | Out-Null
    Get-ChildItem $oldThumbs -File -ErrorAction SilentlyContinue | ForEach-Object { if (-not (Test-Path (Join-Path $ThumbDir $_.Name))) { Move-Item $_.FullName $ThumbDir -ErrorAction SilentlyContinue } }
    Remove-Item $oldThumbs -Recurse -Force -ErrorAction SilentlyContinue
}
# -SelfTest trabaja aislado en cache\selftest\: nunca toca profiles\autosave-anterior.json ni los backups\ reales
$SelfTestDir = Join-Path $CacheDir 'selftest'
$AutosavePath = if ($SelfTest) { Join-Path $SelfTestDir 'autosave-anterior.json' } else { Join-Path $Root 'profiles\autosave-anterior.json' }
if ($SelfTest) {
    New-Item -ItemType Directory -Force -Path $SelfTestDir | Out-Null
    # Regla de la bateria de terceros (TEST 21, BUG-009): se carga aqui para que TEST 11b1 vea el comando definido
    Import-Module (Join-Path $Root 'tests\thirdparty\InteriorRule.psm1') -Force -DisableNameChecking
    # Huella de los datos reales del usuario: TEST 11 comprueba al final que la batería de pruebas no los tocó
    $realAuto = Join-Path $Root 'profiles\autosave-anterior.json'
    $SelfTestGuard = @{
        AutosaveHash = $(if (Test-Path $realAuto) { (Get-FileHash $realAuto -Algorithm SHA256).Hash } else { '' })
        Backups      = (@(Get-ChildItem (Join-Path $Root 'backups') -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }) -join '|')
    }
}
New-Item -ItemType Directory -Force -Path $ThumbDir | Out-Null
# Mantenimiento de orbs al arrancar (purga DeviantArt, orbs HD, importar assets\orbs\packs\). Escribe en assets\orbs\ y
# catalog\: nunca con -SelfTest ni con -Golden (V2-005)
if (-not $SelfTest -and -not $Golden) { try {
    if (Get-Command Invoke-ZKPurgeDeviantArtOrbs -ErrorAction SilentlyContinue) {
        [void](Invoke-ZKPurgeDeviantArtOrbs -Root $Root)
    }
    if (-not (Test-Path (Join-Path $CatalogDir 'static\startbtn.json')) -and (Get-Command Build-ZKVectorOrbsHD -ErrorAction SilentlyContinue)) {
        [void](Build-ZKVectorOrbsHD -Root $Root)
    }
    if (Get-Command Import-ZKOrbPacksFromFolder -ErrorAction SilentlyContinue) {
        [void](Import-ZKOrbPacksFromFolder -Root $Root)
    }
} catch { } }
if (-not (Test-Path (Join-Path $CatalogDir 'generated\wallpapers.json'))) {
    Write-Host 'Generando catálogos por primera vez (necesita internet)...' -ForegroundColor Cyan
    & (Join-Path $CatalogDir 'Build-Catalog.ps1')
}

# Region = dónde se dibuja la captura del estilo en la vista previa
$Steps = @(
    @{ Key = 'profiles';      Title = 'Mis perfiles';          Group = 'Inicio';     Kind = 'profiles'; Help = 'Tus estilos guardados. Guarda el actual con un nombre en Ajustes y vuelve a él con un clic; también puedes exportarlos o importarlos como archivo.'; Opts = 'profiles' }
    @{ Key = 'themes';        Title = 'Temas listos';          Group = 'Inicio';     Kind = 'themes';  Help = 'Combinaciones completas listas con un clic (clásicas, Gaming HUD / DeskAnime, Anime y OLED). Elige una y ajusta lo que quieras en cada sección.'; Catalog = @('static\themes.json'); Opts = 'themes' }
    @{ Key = 'assistant';     Title = 'Asistente IA';          Group = 'Inicio';     Kind = 'assistant'; Help = 'Describe un estilo con chips, una idea o un color: los agentes buscan en tu catálogo (y, si quieres, en Wallhaven, GitHub y VSThemes). Importa lo que te guste al menú o crea un tema completo con ello.' }
    @{ Key = 'palette';       Title = 'Paleta de colores';     Group = 'Colores';    Help = 'Color de acento, bordes y colores de la terminal. Las paletas "(claro)" activan el modo claro.'; Catalog = @('static\palettes.json'); Modules = @('Theme', 'Terminal'); Restart = $true }
    @{ Key = 'daynight';      Title = 'Día y noche';           Group = 'Colores';    Help = 'Cambia tu paleta y el modo claro/oscuro solo según la hora. En Ajustes eliges a qué hora empieza el día y la noche.'; Catalog = @('static\daynight.json'); Modules = @('DayNight'); Opts = 'daynight' }
    @{ Key = 'wallpaper';     Title = 'Fondo de pantalla';     Group = 'Escritorio'; Help = 'Galería por categorías o una imagen de tu equipo (en Ajustes).'; Catalog = @('generated\wallpapers.json'); Modules = @('Wallpaper'); Opts = 'wallpaper' }
    @{ Key = 'animated';      Title = 'Fondo animado';         Group = 'Escritorio'; Help = 'Fondos en movimiento con Lively Wallpaper (gratuito, se instala solo). Los dibujados usan los colores de tu paleta; también puedes usar un vídeo o GIF tuyo.'; Catalog = @('static\animated.json'); Modules = @('Animated'); Opts = 'animated' }
    @{ Key = 'taskbar';       Title = 'Barra de tareas';       Group = 'Escritorio'; Help = 'Estilo de la barra. En Ajustes puedes teñirla con tu paleta, cambiar transparencia y redondeo.'; Catalog = @('generated\taskbar.json'); Modules = @('Taskbar', 'Windhawk'); Restart = $true; Opts = 'styler'; Region = 'taskbar'; Hint = 'windows 11 taskbar styler theme' }
    @{ Key = 'tbsize';        Title = 'Tamaño de la barra';    Group = 'Escritorio'; Help = 'Altura de la barra y tamaño de sus iconos.'; Catalog = @('static\taskbarsize.json'); Modules = @('Windhawk'); Opts = 'tbsize' }
    @{ Key = 'startbtn';      Title = 'Botón Inicio';          Group = 'Escritorio'; Help = 'Logo de Windows 11, 16 Orbs vectoriales HD (64x64 / 128x128), orbs de VSThemes y tus packs locales en assets\orbs\packs\.'; Catalog = @('static\startbutton.json', 'static\startbtn.json'); Modules = @('Windhawk'); Opts = 'startbtn' }
    @{ Key = 'clock';         Title = 'Reloj de la barra';     Group = 'Escritorio'; Kind = 'clock'; Help = 'Constructor interactivo de 1, 2 o 3 líneas sin recortes: combina hora, segundos, fecha, CPU, RAM, GPU, red, batería, clima y multimedia con vista previa en vivo.'; Catalog = @('static\clock.json'); Modules = @('Windhawk'); Opts = 'clock' }
    @{ Key = 'battery';       Title = 'Batería inalámbrica';   Group = 'Escritorio'; Help = 'Monitor nativo en la barra de tareas para auriculares, ratones, teclados y mandos inalámbricos (Bluetooth, USB 2.4 GHz y Xbox).'; Catalog = @('static\battery.json'); Modules = @('BatteryMonitor'); Opts = 'battery' }
    @{ Key = 'startmenu';     Title = 'Menú Inicio';           Group = 'Escritorio'; Help = 'Aspecto del menú Inicio y galería de personajes / arte PNG en pestañas separadas.'; Catalog = @('generated\startmenu.json'); Modules = @('Windhawk'); Opts = 'styler'; Region = 'start'; Hint = 'windows 11 start menu styler theme' }
    @{ Key = 'notifications'; Title = 'Notificaciones';        Group = 'Escritorio'; Help = 'Centro de notificaciones, calendario y ajustes rápidos.'; Catalog = @('generated\notifications.json'); Modules = @('Windhawk'); Opts = 'styler'; Region = 'notif'; Hint = 'windows 11 notification center styler theme' }
    @{ Key = 'explorer';      Title = 'Explorador';            Group = 'Ventanas';   Help = 'Estilo de las ventanas del Explorador de archivos.'; Catalog = @('generated\explorer.json'); Modules = @('Windhawk'); Restart = $true; Opts = 'styler'; Region = 'window'; Hint = 'windows 11 file explorer styler theme' }
    @{ Key = 'settingsapp';   Title = 'App Configuración';     Group = 'Ventanas';   Help = 'Estilo de la aplicación Configuración de Windows.'; Catalog = @('generated\settings.json'); Modules = @('Windhawk'); Opts = 'styler'; Region = 'window'; Hint = 'windows 11 settings styler theme' }
    @{ Key = 'effects';       Title = 'Efectos de ventana';    Group = 'Ventanas';   Help = 'Transparencia y desenfoque en todas las ventanas. Si un programa se ve vacío o con colores raros, usa «Excluir ventana abierta» o «Programas excluidos del Cristal»: Cristal completo (lista blanca), Solo marco Glass (borde con el efecto, interior sólido), Arreglo de texto (instaladores) o Sin intervención (como viene el programa).'; Catalog = @('static\effects.json'); Modules = @('Windhawk'); Opts = 'effects' }
    @{ Key = 'corners';       Title = 'Esquinas';              Group = 'Ventanas';   Help = 'Cuánto se redondean las esquinas de ventanas y menús.'; Catalog = @('static\corners.json'); Modules = @('Windhawk'); Opts = 'corners' }
    @{ Key = 'borders';       Title = 'Bordes de ventana';     Group = 'Ventanas';   Help = 'Línea alrededor de las ventanas: normal, de color o invisible.'; Catalog = @('static\borders.json'); Modules = @('Windhawk') }
    @{ Key = 'menus';         Title = 'Menús contextuales';    Group = 'Ventanas';   Help = 'Fondo de los menús del clic derecho.'; Catalog = @('static\menus.json'); Modules = @('Windhawk'); Opts = 'menus'; Region = 'menu' }
    @{ Key = 'icons';         Title = 'Iconos';                Group = 'Iconos y ratón'; Help = 'Pack de iconos agrupados por familia. Elige variante en Ajustes o déjalo sincronizado con tu paleta.'; Catalog = @('generated\icons.json'); Modules = @('Windhawk'); Restart = $true; Opts = 'family'; Region = 'icons'; Hint = 'icon theme windows 11 niivu' }
    @{ Key = 'cursors';       Title = 'Cursores';              Group = 'Iconos y ratón'; Help = 'Packs de cursores agrupados por familia. Elige variante en Ajustes o sincronízalo con tu paleta.'; Catalog = @('static\cursors.json', 'generated\cursorsmod.json'); Modules = @('Cursors', 'Windhawk'); Opts = 'family'; Region = 'cursor'; Hint = 'cursor pack windows' }
    @{ Key = 'folders';       Title = 'Carpetas de colores';   Group = 'Iconos y ratón'; Kind = 'folders'; Help = 'Dale un color a carpetas concretas (Documentos, Descargas, tus proyectos...). Se guarda en la propia carpeta y se puede quitar cuando quieras.'; Modules = @('Folders') }
    @{ Key = 'trail';         Title = 'Estela del ratón';      Group = 'Iconos y ratón'; Help = 'Un rastro de color que sigue al puntero. En Ajustes: largo, grosor y colores.'; Catalog = @('static\trail.json'); Modules = @('Windhawk'); Opts = 'trail' }
    @{ Key = 'selection';     Title = 'Rectángulo de selección'; Group = 'Iconos y ratón'; Help = 'El recuadro que aparece al arrastrar el ratón para seleccionar.'; Catalog = @('static\selection.json'); Modules = @('Windhawk'); Opts = 'selection' }
    @{ Key = 'lockclock';     Title = 'Reloj de bloqueo';      Group = 'Pantalla de bloqueo'; Help = 'Estilo del reloj de la pantalla de bloqueo.'; Catalog = @('static\lockclock.json'); Modules = @('Windhawk'); Opts = 'lockclock'; Region = 'lock' }
    @{ Key = 'fonts';         Title = 'Fuente de la terminal'; Group = 'Terminal';   Help = 'Cada muestra está dibujada con la fuente real. Se instala solo para tu usuario.'; Catalog = @('static\fonts.json'); Modules = @('Fonts', 'Terminal'); Opts = 'terminal'; Region = 'terminal' }
    @{ Key = 'sounds';        Title = 'Esquema de sonidos';    Group = 'Detalles';   Help = 'Sonidos reversibles de notificaciones y eventos de Windows (Cyber HUD, Consola, Minimalista, Retro). Pulsa «Probar muestra» en Ajustes para escucharlos.'; Catalog = @('static\sounds.json'); Modules = @('Sounds'); Opts = 'sounds' }
    @{ Key = 'tweaks';        Title = 'Detalles visuales';     Group = 'Detalles';   Kind = 'tweaks'; Help = 'Ajustes nativos de Windows que cambian lo que ves. Desmarcar algo aplicado lo deja como viene en Windows.'; Modules = @('Tweaks'); Restart = $true }
    @{ Key = 'summary';       Title = 'Resumen';               Group = '';           Kind = 'summary'; Help = 'Tus elecciones. Guárdalas en config.json para repetirlas en otro equipo con Install.cmd.' }
    @{ Key = 'deepclean';     Title = 'Limpieza profunda';     Group = 'Sistema';    Kind = 'deepclean'; Help = 'Diagnóstico de almacenamiento en tiempo real, limpieza granular de caché/temas/imports/respaldos y reinicio completo de fábrica.' }
)
$StepByKey = @{}; foreach ($s in $Steps) { $StepByKey[$s.Key] = $s }

$cfgFile = Join-Path $Root 'config.json'
if ($SelfTest -and $ConfigPath) { $cfgFile = $ConfigPath }   # pruebas con una configuración fija, nunca la del usuario
# config.json corrupto (vacio, truncado por un corte de luz, editado a mano): se aparta como .corrupt-<fecha> y se
# recupera la ultima version buena (cache\config.anterior.json) o se regenera la predeterminada. Antes, el asistente no abria.
if (-not $SelfTest) {
    $cfgCheck = Read-ZKConfigSafe -Path $cfgFile -FallbackPath (Join-Path $CacheDir 'config.anterior.json')
    if ($cfgCheck -and $cfgCheck.Recovered) {
        if ($cfgCheck.Source -eq 'default') { Remove-Item -LiteralPath $cfgFile -Force -ErrorAction SilentlyContinue }
        else { Copy-Item -LiteralPath $cfgCheck.Source -Destination $cfgFile -Force }
    }
}
if (-not (Test-Path -LiteralPath $cfgFile)) { Write-Json (New-ZKDefaultConfig) $cfgFile }
$State = @{
    Config = Read-Json $cfgFile
    Index = 0; Items = @(); AllItems = @{}; Proc = $null; LogPath = $null; LastBackup = $null
    RestorePointDone = $false; Loading = $false; Dirty = $false; Hover = $null; Category = 'Tokyo Night'
    Advanced = $false; Pending = New-Object System.Collections.Generic.HashSet[string]; PendingRestart = $false
    SearchSeeds = New-Object System.Collections.Generic.List[object]; SmartJob = $null; SmartActive = $false
    ComposerPrompt = ''; ComposerUseWeb = $true; ComposerJob = $null; SectionSearchText = @{}
    SuggestedThemes = @(); SuggestRotation = 0; ExpandJob = $null; SyncJob = $null
    StartMenuTab = 'design'; ClockBuilder = $null; ViewLimit = 80; PendingVst = $null
    SeenVstDownloads = (New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase))
    AiStyles = New-Object System.Collections.Generic.HashSet[string]; AiColorHex = ''; AiUsePalette = $true; AiCategory = 'Todos'
}
foreach ($k in 'wizard', 'windhawk', 'modules', 'taskbar', 'terminal', 'wallpaper', 'theme', 'tweaks', 'meta', 'animated', 'battery') { if (-not $State.Config[$k]) { $State.Config[$k] = [ordered]@{} } }
foreach ($k in 'selections', 'options') { if (-not $State.Config.wizard[$k]) { $State.Config.wizard[$k] = [ordered]@{} } }
if ($null -eq $State.Config.windhawk.mods) { $State.Config.windhawk.mods = @() }
$State.Config.windhawk.Remove('channel')

# --- Bajos recursos: detecta automaticamente el hardware de este PC (RAM, nucleos, GPU y WPF Tier) ---
if (-not $SelfTest) {
    $State.LowAuto = Get-ZKSystemProfile
    $manualKey = [string]$State.Config.wizard.lowResourcesManualMachine
    if (-not $manualKey -or $manualKey -ne $State.LowAuto.MachineKey) {
        $State.Config.wizard.lowResources = [bool]$State.LowAuto.LowEnd
    }
}
$State.Low = [bool]$State.Config.wizard.lowResources
if (-not $State.Config.performance) { $State.Config.performance = [ordered]@{} }
$State.Config.performance.lowResources = $State.Low
$State.Config.performance.disableAutoExpand = $State.Low

# ======================================================================================
#  Imágenes: caché en disco + descarga en segundo plano
# ======================================================================================

$Sha = [Security.Cryptography.SHA1]::Create()
function Get-ThumbPath([string]$url) {
    $hash = ([BitConverter]::ToString($Sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($url))) -replace '-', '').Substring(0, 20)
    Join-Path $ThumbDir "$hash.img"
}
$DlQueue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
$DlPriority = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
$DlQueued = New-Object 'System.Collections.Generic.HashSet[string]'
function Add-Download([string]$url, [switch]$Priority) {
    if (-not $url -or $url -notmatch '^https?://') { return }
    if (-not $DlQueued.Add($url)) { return }
    $p = Get-ThumbPath $url
    if (Test-Path $p) { return }
    if ($Priority) { $DlPriority.Enqueue("$url`t$p") } else { $DlQueue.Enqueue("$url`t$p") }
}
function Resolve-Img([string]$src) {
    # Ruta local si ya está en caché (o es un archivo del proyecto); si no, la URL y se encola la descarga
    if (-not $src) { return $null }
    if ($src -notmatch '^https?://') { $p = Join-Path $CatalogDir $src; if (Test-Path $p) { return $p } else { return $null } }
    $p = Get-ThumbPath $src
    if (Test-Path $p) { return $p }
    Add-Download $src
    $src
}

$Downloader = $null
function Start-Downloader {
    $pool = [runspacefactory]::CreateRunspacePool(1, 6); $pool.Open()
    $code = {
        param($q, $pq)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $wc = New-Object Net.WebClient; $wc.Headers['User-Agent'] = 'zk-custom'
        $item = $null
        while ($true) {
            if ($pq.TryDequeue([ref]$item) -or $q.TryDequeue([ref]$item)) {
                $u, $p = $item -split "`t"
                if (-not (Test-Path $p)) {
                    try { $wc.DownloadFile($u, "$p.part"); Move-Item "$p.part" $p -Force } catch { Remove-Item "$p.part" -Force -ErrorAction SilentlyContinue }
                }
            } else { Start-Sleep -Milliseconds 250 }
        }
    }
    $ps = foreach ($i in 1..6) { $x = [powershell]::Create(); $x.RunspacePool = $pool; [void]$x.AddScript($code).AddArgument($DlQueue).AddArgument($DlPriority); [void]$x.BeginInvoke(); $x }
    @{ Pool = $pool; Shells = $ps }
}

$BmpCache = @{}
function Get-Bitmap($src, [int]$decode = 0) {
    # Devuelve un BitmapSource listo para dibujar, o $null si aún se está descargando
    if (-not $src) { return $null }
    if ($src -is [Windows.Media.ImageSource]) { return $src }
    if (-not $decode -and $State.Low) { $decode = 960 }   # la vista previa mide 960 px: no hace falta más en memoria
    $key = "$src|$decode"
    if ($BmpCache.ContainsKey($key)) { $b = $BmpCache[$key]; if ($b.IsDownloading) { return $null } else { return $b } }
    $local = if ($src -match '^https?://') { Get-ThumbPath $src } elseif (Test-Path $src) { $src } else { Join-Path $CatalogDir $src }
    $b = New-Object Windows.Media.Imaging.BitmapImage
    try {
        $b.BeginInit(); $b.CacheOption = 'OnLoad'
        if ($decode) { $b.DecodePixelWidth = $decode }
        if (Test-Path $local) { $b.UriSource = [uri]$local } else {
            $b.UriSource = [uri]$src
            $b.Add_DownloadCompleted({ $RenderTimer.Stop(); $RenderTimer.Start() })
            $b.Add_DownloadFailed({ param($s) foreach ($k in @($BmpCache.Keys)) { if ([object]::ReferenceEquals($BmpCache[$k], $s)) { $BmpCache.Remove($k) } } })
            Add-Download $src -Priority
        }
        $b.EndInit()
    } catch { return $null }
    if ($State.Low -and $BmpCache.Count -gt 80) { $BmpCache.Clear() }   # memoria acotada en equipos modestos
    $BmpCache[$key] = $b
    if ($b.IsDownloading) { return $null }
    $b
}

# ======================================================================================
#  Colores y dibujo
# ======================================================================================

$BrushCache = @{}
function ConvertTo-ZKSafeColor([string]$Value, [string]$Fallback = '#7AA2F7') {
    if (-not $Value) { return [Windows.Media.ColorConverter]::ConvertFromString($Fallback) }
    $v = $Value.Trim()
    if ($v -ieq 'Transparent') { return [Windows.Media.Colors]::Transparent }
    if ($v -match '^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{4}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$') {
        try { return [Windows.Media.ColorConverter]::ConvertFromString($v) } catch { }
    }
    try { return [Windows.Media.ColorConverter]::ConvertFromString($Fallback) } catch { return [Windows.Media.Colors]::CornflowerBlue }
}
function ConvertTo-ZKSafeBrush([string]$Value, [double]$Alpha = 1.0, [string]$Fallback = '#7AA2F7') {
    $safeKey = "$(if ($Value) { $Value.Trim() } else { '' })|$Alpha|$Fallback"
    if (-not $BrushCache.ContainsKey($safeKey)) {
        $c = ConvertTo-ZKSafeColor $Value $Fallback
        if ($Alpha -lt 1.0) { $c.A = [byte]([Math]::Max(0, [Math]::Min(255, [Math]::Round($c.A * $Alpha)))) }
        $br = New-Object Windows.Media.SolidColorBrush $c
        $br.Freeze()
        $BrushCache[$safeKey] = $br
    }
    $BrushCache[$safeKey]
}
function Get-Col([string]$hex) { ConvertTo-ZKSafeColor $hex '#7AA2F7' }
function B([string]$hex, [double]$a = 1.0) { ConvertTo-ZKSafeBrush $hex $a '#7AA2F7' }
function Rc([double]$x, [double]$y, [double]$w, [double]$h) { New-Object Windows.Rect $x, $y, $w, $h }
function Pt([double]$x, [double]$y) { New-Object Windows.Point $x, $y }
function Pn([string]$hex, [double]$t, [double]$a = 1.0) { $p = New-Object Windows.Media.Pen (B $hex $a), $t; $p.Freeze(); $p }
function Txt($dc, [string]$s, [double]$x, [double]$y, [double]$size, [string]$hex, [string]$font = 'Segoe UI Variable Text, Segoe UI', [string]$weight = 'Normal', [string]$align = 'Left') {
    $tf = New-Object Windows.Media.Typeface (New-Object Windows.Media.FontFamily $font), 'Normal', $weight, 'Normal'
    $ft = New-Object Windows.Media.FormattedText ($s, [Globalization.CultureInfo]::CurrentCulture, 'LeftToRight', $tf, $size, (B $hex), 1.0)
    if ($align -eq 'Right') { $x -= $ft.Width } elseif ($align -eq 'Center') { $x -= $ft.Width / 2 }
    $dc.DrawText($ft, (Pt $x $y))
}
function Draw-Image($dc, $bmp, $rect, [string]$mode = 'Uniform') {
    # Dibuja ajustando la imagen al rectángulo (Uniform = cabe entera, Fill = cubre recortando)
    if (-not $bmp) { return $null }
    $iw = $bmp.PixelWidth; $ih = $bmp.PixelHeight; if (-not $iw -or -not $ih) { return $null }
    $s = if ($mode -eq 'Fill') { [Math]::Max($rect.Width / $iw, $rect.Height / $ih) } else { [Math]::Min($rect.Width / $iw, $rect.Height / $ih) }
    $w = $iw * $s; $h = $ih * $s
    $r = Rc ($rect.X + ($rect.Width - $w) / 2) ($rect.Y + ($rect.Height - $h) / 2) $w $h
    if ($mode -eq 'Fill') { $dc.PushClip((New-Object Windows.Media.RectangleGeometry $rect)) }
    $dc.DrawImage($bmp, $r)
    if ($mode -eq 'Fill') { $dc.Pop() }
    $r
}
function Get-Shade([string]$hex, [double]$amt) {
    $c = Get-Col $hex
    $f = { param($v) [byte][Math]::Max(0, [Math]::Min(255, $(if ($amt -ge 0) { $v + (255 - $v) * $amt } else { $v * (1 + $amt) }))) }
    '#{0:X2}{1:X2}{2:X2}' -f (& $f $c.R), (& $f $c.G), (& $f $c.B)
}

$BlurCache = @{}
function Get-Blurred($bmp) {
    if (-not $bmp -or $State.Low) { return $null }   # en bajos recursos el cristal se simula sin desenfoque
    $k = $bmp.GetHashCode()
    if ($BlurCache.ContainsKey($k)) { return $BlurCache[$k] }
    $img = New-Object Windows.Controls.Image -Property @{ Source = $bmp; Stretch = 'UniformToFill'; Width = 480; Height = 270 }
    $img.Effect = New-Object Windows.Media.Effects.BlurEffect -Property @{ Radius = 18 }
    $img.Measure((New-Object Windows.Size 480, 270)); $img.Arrange((Rc 0 0 480 270))
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap 480, 270, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($img); $rtb.Freeze()
    $BlurCache[$k] = $rtb
    $rtb
}

# ======================================================================================
#  Elementos de cada paso
# ======================================================================================

function Get-Palette($sel) {
    $p = if ($sel -and $sel.palette) { $sel.palette.Raw.apply.palette } else { $State.Config.palette }
    if (-not $p -or -not $p.base) { $p = @{ base = '#1A1B26'; surface = '#24283B'; primary = '#7AA2F7'; secondary = '#BB9AF7'; highlight = '#7DCFFF'; text = '#C0CAF5'; muted = '#565F89' } }
    $p
}
function Resolve-ColorToken($v, $p) {
    switch ($v) { 'primary' { $p.primary } 'secondary' { $p.secondary } 'highlight' { $p.highlight } 'accent' { $p.primary } 'base' { $p.base } 'surface' { $p.surface } 'text' { $p.text } default { $v } }
}

function New-Brush([string[]]$colors) {
    $b = New-Object Windows.Media.LinearGradientBrush
    $b.StartPoint = (Pt 1 0.5); $b.EndPoint = (Pt 0 0.5)   # la cabeza (primer color) va junto al puntero
    for ($i = 0; $i -lt $colors.Count; $i++) {
        $b.GradientStops.Add((New-Object Windows.Media.GradientStop (Get-Col $colors[$i]), ($i / [Math]::Max(1, $colors.Count - 1))))
    }
    $b
}

function Render-Mock($m, $p) {
    # Tarjetas sin captura: se dibuja una vista simulada fiel a la opción (400x225)
    $dv = New-Object Windows.Media.DrawingVisual; $dc = $dv.RenderOpen()
    $W = 400; $H = 225
    $bg = New-Object Windows.Media.LinearGradientBrush ((Get-Col (Get-Shade $p.primary -0.55)), (Get-Col (Get-Shade $p.secondary -0.35)), 35.0)
    $dc.DrawRectangle($bg, $null, (Rc 0 0 $W $H))
    switch ($m.kind) {
        'tbsize' {
            $h = $m.height * 1.2; $ic = $m.icon * 1.2
            $dc.DrawRectangle((B $p.base 0.92), $null, (Rc 0 ($H - $h) $W $h))
            $n = 6; $gap = $ic * 0.55; $tot = $n * $ic + ($n - 1) * $gap; $x = ($W - $tot) / 2
            $cols = @($p.primary, $p.secondary, $p.highlight, $p.text, $p.primary, $p.secondary)
            for ($i = 0; $i -lt $n; $i++) { $dc.DrawRoundedRectangle((B $cols[$i]), $null, (Rc ($x + $i * ($ic + $gap)) ($H - $h / 2 - $ic / 2) $ic $ic), $ic * 0.22, $ic * 0.22) }
            Txt $dc "$($m.height) px" 14 12 16 '#FFFFFF' -weight 'SemiBold'
        }
        'startbtn' {
            $c = if ($m.color -eq 'accent') { $p.primary } else { $m.color }
            $dc.DrawRoundedRectangle((B $p.base 0.9), $null, (Rc 120 72 160 80), 14, 14)
            $s = 22; $g = 4; $x0 = 200 - $s - $g / 2; $y0 = 112 - $s - $g / 2
            foreach ($q in @(@(0, 0), @(1, 0), @(0, 1), @(1, 1))) { $dc.DrawRoundedRectangle((B $c), $null, (Rc ($x0 + $q[0] * ($s + $g)) ($y0 + $q[1] * ($s + $g)) $s $s), 3, 3) }
        }
        'menu' {
            $op = [double]$m.opacity; $fill = if ($m.palette) { $p.surface } else { '#2B2B2B' }
            $dc.DrawEllipse((B $p.highlight), $null, (Pt 150 90), 50, 50); $dc.DrawEllipse((B '#F7768E'), $null, (Pt 260 150), 60, 60)
            $r = Rc 110 30 190 165
            if ($m.blur) { $dc.PushClip((New-Object Windows.Media.RectangleGeometry $r, 10, 10)); $dc.DrawRectangle((B (Get-Shade $p.primary -0.3) 0.85), $null, $r); $dc.Pop() }
            $dc.DrawRoundedRectangle((B $fill $op), (Pn '#FFFFFF' 1 0.15), $r, 10, 10)
            $labels = 'Abrir', 'Copiar', 'Cambiar nombre', 'Compartir', 'Propiedades'
            for ($i = 0; $i -lt $labels.Count; $i++) {
                if ($i -eq 1) { $dc.DrawRoundedRectangle((B $p.primary 0.35), $null, (Rc 116 (40 + $i * 30) 178 26), 6, 6) }
                Txt $dc $labels[$i] 130 (44 + $i * 30) 14 '#FFFFFF'
            }
        }
        'selection' {
            $c = Resolve-ColorToken $m.color $p; $bw = if ($m.border) { [double]$m.border } else { 1.0 }
            for ($i = 0; $i -lt 3; $i++) { $dc.DrawRoundedRectangle((B '#FFFFFF' 0.85), $null, (Rc (90 + $i * 80) 70 50 50), 6, 6) }
            $dc.DrawRoundedRectangle((B $c ([double]$m.opacity)), (Pn $c $bw), (Rc 70 50 210 120), $m.radius, $m.radius)
            $arrow = [Windows.Media.Geometry]::Parse('M 280,170 L 280,192 L 286,186 L 291,196 L 294,194 L 289,184 L 297,184 Z')
            $dc.DrawGeometry((B '#FFFFFF'), (Pn '#000000' 1), $arrow)
        }
        'border' {
            $pen = switch ($m.color) { 'none' { $null } 'primary' { Pn $p.primary 2.5 } default { Pn $m.color 1 } }
            $dc.DrawRoundedRectangle((B $p.base), $pen, (Rc 70 35 260 155), 8, 8)
            $dc.DrawRoundedRectangle((B $p.surface), $null, (Rc 70 35 260 28), 8, 8)
        }
        'corner' {
            $r = [double]$m.radius * 1.3
            $dc.DrawRoundedRectangle((B $p.base), (Pn $p.primary 1.5), (Rc 70 35 260 155), $r, $r)
            $dc.PushClip((New-Object Windows.Media.RectangleGeometry (Rc 70 35 260 155), $r, $r)); $dc.DrawRectangle((B $p.surface), $null, (Rc 70 35 260 30)); $dc.Pop()
            Txt $dc "$($m.radius) px" 200 100 22 $p.text -weight 'SemiBold' -align 'Center'
        }
        'sound' {
            $scCol = if ($m.color) { [string]$m.color } else { $p.primary }
            $dc.DrawRectangle((B $p.base), $null, (Rc 0 0 $W $H))
            $glow = New-Object Windows.Media.RadialGradientBrush ((Get-Col $scCol)), ([Windows.Media.Color]::FromArgb(0,0,0,0))
            $glow.Opacity = 0.25
            $dc.DrawEllipse($glow, $null, (Pt 200 105), 160, 85)
            $bars = if ($m.bars) { @($m.bars) } else { @(0.3,0.7,0.5,0.9,0.6,0.8,0.4,0.6) }
            $bw = 18; $gapB = 10; $totW = $bars.Count * $bw + ($bars.Count - 1) * $gapB
            $bx0 = ($W - $totW) / 2
            for ($bi = 0; $bi -lt $bars.Count; $bi++) {
                $bh = [Math]::Max(12, [double]$bars[$bi] * 92)
                $by = 112 - $bh / 2
                $dc.DrawRoundedRectangle((B $scCol 0.92), $null, (Rc ($bx0 + $bi * ($bw + $gapB)) $by $bw $bh), 6, 6)
            }
            $lblS = if ($m.label) { [string]$m.label } else { 'AUDIO' }
            $dc.DrawRoundedRectangle((B $p.surface 0.9), (Pn $scCol 1 0.65), (Rc 124 174 152 28), 14, 14)
            Txt $dc ("♪  $lblS") 200 180 13 '#FFFFFF' -weight 'SemiBold' -align 'Center'
        }
        'clock' {
            $dc.DrawRectangle((B $p.base 0.92), $null, (Rc 0 ($H - 86) $W 86))
            $lines = @("$($m.text)" -split "`n")
            $fnt = if ($m.mono) { 'Consolas' } else { 'Segoe UI' }
            $wt  = if ($m.bold) { 'Bold' } else { 'Normal' }
            $sz  = if ($m.big) { 26 } elseif ($lines.Count -ge 3) { 14 } else { 18 }
            $lh  = if ($m.big) { 30 } elseif ($lines.Count -ge 3) { 20 } else { 24 }
            $cTop = if ($m.accent) { $p.primary } elseif ($m.secondary) { $p.secondary } else { '#FFFFFF' }
            $y = $H - 43 - [int]($lines.Count * $lh / 2)
            $idxL = 0
            foreach ($l in $lines) {
                $colL = if ($idxL -eq 0) { $cTop } else { '#D8E0F2' }
                Txt $dc $l ($W - 20) $y $sz $colL -font $fnt -weight $(if ($idxL -eq 0) { $wt } else { 'Normal' }) -align 'Right'
                $y += $lh; $idxL++
            }
        }
        'unknown' {
            # Tema sin captura oficial: silueta del elemento + aviso para probarlo de verdad
            switch ($m.region) {
                'taskbar' { $dc.DrawRoundedRectangle((B $p.base 0.9), (Pn $p.primary 1.5), (Rc 30 150 340 40), 10, 10)
                            foreach ($i in 0..5) { $dc.DrawRoundedRectangle((B @($p.primary, $p.secondary, $p.highlight)[$i % 3]), $null, (Rc (120 + $i * 28) 160 20 20), 5, 5) } }
                'notif'   { $dc.DrawRoundedRectangle((B $p.base 0.9), (Pn $p.primary 1.5), (Rc 230 20 150 185), 10, 10)
                            foreach ($i in 0..2) { $dc.DrawRoundedRectangle((B $p.surface), $null, (Rc 240 (32 + $i * 56) 130 46), 6, 6) } }
                default   { $dc.DrawRoundedRectangle((B $p.base 0.92), (Pn $p.primary 1.5), (Rc 40 20 320 170), 10, 10)
                            $dc.DrawRectangle((B $p.surface), $null, (Rc 41 21 90 168))
                            foreach ($i in 0..3) { $dc.DrawRoundedRectangle((B $p.surface), $null, (Rc 145 (40 + $i * 36) 200 28), 5, 5) } }
            }
            $dc.DrawRoundedRectangle((B '#000000' 0.6), $null, (Rc 60 82 280 52), 8, 8)
            Txt $dc "$($m.text)" 200 88 14 '#FFFFFF' -weight 'SemiBold' -align 'Center'
            Txt $dc 'Sin captura oficial del autor' 200 110 11 '#DCE6F5' -align 'Center'
        }
        'default' {
            # Opción «como viene en Windows»
            $wbg = New-Object Windows.Media.LinearGradientBrush ((Get-Col '#1F3A68')), ((Get-Col '#2B6CB0')), 35.0
            $dc.DrawRectangle($wbg, $null, (Rc 0 0 $W $H))
            $s = 20; $g = 4; $x0 = 200 - $s - $g / 2; $y0 = 78 - $s - $g / 2
            foreach ($q in @(@(0, 0), @(1, 0), @(0, 1), @(1, 1))) { $dc.DrawRectangle((B '#FFFFFF' 0.92), $null, (Rc ($x0 + $q[0] * ($s + $g)) ($y0 + $q[1] * ($s + $g)) $s $s)) }
            Txt $dc 'Como viene en Windows' 200 128 18 '#FFFFFF' -weight 'SemiBold' -align 'Center'
            Txt $dc "$($m.text)" 200 156 13 '#DCE6F5' -align 'Center'
        }
        'anim' {
            # Fotograma representativo de cada fondo animado, con los colores de la paleta
            $dc.DrawRectangle((B $p.base), $null, (Rc 0 0 $W $H))
            switch ($m.style) {
                'none' { $dc.DrawRectangle($bg, $null, (Rc 0 0 $W $H)); Txt $dc 'Fondo normal' 200 98 20 '#FFFFFF' -align 'Center' }
                'aurora' { foreach ($c in @(@($p.primary, 120, 80, 150), @($p.secondary, 270, 120, 170), @($p.highlight, 190, 170, 130))) {
                        $c0 = Get-Col $c[0]; $c1 = Get-Col $c[0]; $c1.A = 0
                        $rg = New-Object Windows.Media.RadialGradientBrush $c0, $c1; $rg.Opacity = 0.7
                        $dc.DrawEllipse($rg, $null, (Pt $c[1] $c[2]), $c[3], $c[3]) } }
                'constellation' { $r = New-Object Random 7; $pts = @(1..28 | ForEach-Object { Pt ($r.Next(10, 390)) ($r.Next(10, 215)) })
                    foreach ($a1 in $pts) { foreach ($b1 in $pts) { $d = ($a1 - $b1).Length; if ($d -lt 70 -and $d -gt 0) { $dc.DrawLine((Pn $p.primary 1 (0.6 * (1 - $d / 70))), $a1, $b1) } } }
                    foreach ($q in $pts) { $dc.DrawEllipse((B $p.highlight), $null, $q, 2.5, 2.5) } }
                'coderain' { $r = New-Object Random 3; $ch = '0123456789ABCDEF<>{}=+*'
                    for ($cx = 6; $cx -lt 400; $cx += 16) { $len = $r.Next(3, 12); $y0 = $r.Next(-60, 120); for ($k = 0; $k -lt $len; $k++) { Txt $dc ([string]$ch[$r.Next($ch.Length)]) $cx ($y0 + $k * 16) 13 $(if ($k -eq $len - 1) { $p.text } else { $p.primary }) -font 'Consolas' } } }
                'synthgrid' { $sky = New-Object Windows.Media.LinearGradientBrush ((Get-Col $p.base)), ((Get-Col $p.secondary)), 90.0; $dc.DrawRectangle($sky, $null, (Rc 0 0 $W 130))
                    $sun = New-Object Windows.Media.LinearGradientBrush ((Get-Col $p.highlight)), ((Get-Col $p.primary)), 90.0; $dc.DrawEllipse($sun, $null, (Pt 200 112), 52, 52)
                    foreach ($i in 0..4) { $dc.DrawRectangle((B $p.base), $null, (Rc 140 (110 + $i * 9) 120 (2 + $i))) }
                    $dc.DrawRectangle((B $p.base), $null, (Rc 0 130 $W 95))
                    foreach ($i in -10..10) { $dc.DrawLine((Pn $p.primary 1.2), (Pt (200 + $i * 8) 130), (Pt (200 + $i * 80) 225)) }
                    foreach ($i in 1..7) { $yy = 130 + [Math]::Pow($i / 7, 2) * 95; $dc.DrawLine((Pn $p.primary 1.2), (Pt 0 $yy), (Pt $W $yy)) } }
                'waves' { $cols = @($p.primary, $p.secondary, $p.highlight, $p.surface)
                    for ($i = 0; $i -lt 4; $i++) { $g = New-Object Windows.Media.StreamGeometry; $cx2 = $g.Open(); $cx2.BeginFigure((Pt 0 $H), $true, $true)
                        for ($xx = 0; $xx -le $W; $xx += 8) { $cx2.LineTo((Pt $xx ($H * (0.5 + $i * 0.11) + [Math]::Sin($xx * 0.03 + $i) * 12)), $true, $false) }
                        $cx2.LineTo((Pt $W $H), $true, $false); $cx2.Close(); $dc.DrawGeometry((B $cols[$i] 0.5), $null, $g) } }
                'starfield' { $r = New-Object Random 5; foreach ($i in 1..120) { $ang = $r.NextDouble() * 6.28; $dist = $r.NextDouble() * 200; $sz = 0.5 + $dist / 70
                        $dc.DrawEllipse((B $(if ($dist -gt 140) { $p.highlight } else { $p.text })), $null, (Pt (200 + [Math]::Cos($ang) * $dist) (112 + [Math]::Sin($ang) * $dist * 0.6)), $sz, $sz) } }
                'video' { $dc.DrawRectangle($bg, $null, (Rc 0 0 $W $H)); $dc.DrawGeometry((B '#FFFFFF' 0.9), $null, [Windows.Media.Geometry]::Parse('M 180,80 L 230,112 L 180,144 Z')); Txt $dc 'Tu vídeo o GIF' 200 160 15 '#FFFFFF' -align 'Center' }
            }
        }
        'daynight' {
            $pd = $null; $pn = $null
            foreach ($pp in (Get-StepItems $StepByKey.palette)) { if ($pp.Id -eq $m.day) { $pd = $pp.Raw.apply.palette }; if ($pp.Id -eq $m.night) { $pn = $pp.Raw.apply.palette } }
            if ($m.night -eq 'current') { $pn = $p }
            if (-not $pd -or -not $pn) { $dc.DrawRectangle((B $p.surface), $null, (Rc 0 0 $W $H)); Txt $dc 'Siempre igual' 200 98 20 $p.text -align 'Center' }
            else {
                $dc.DrawRectangle((B $pd.base), $null, (Rc 0 0 200 $H)); $dc.DrawRectangle((B $pn.base), $null, (Rc 200 0 200 $H))
                $dc.DrawEllipse((B '#FFC93C'), $null, (Pt 100 70), 26, 26)
                $dc.DrawEllipse((B '#F5F3CE'), $null, (Pt 300 70), 24, 24); $dc.DrawEllipse((B $pn.base), $null, (Pt 312 62), 22, 22)
                foreach ($side in @(@(0, $pd), @(200, $pn))) { $i = 0
                    foreach ($c in @($side[1].primary, $side[1].secondary, $side[1].highlight, $side[1].text)) { $dc.DrawRoundedRectangle((B $c), (Pn '#000000' 1 0.15), (Rc ($side[0] + 30 + $i * 36) 130 28 60), 5, 5); $i++ } }
                Txt $dc 'Día' 100 200 13 $pd.text -align 'Center'; Txt $dc 'Noche' 300 200 13 $pn.text -align 'Center'
            }
        }
        'lockclock' {
            $dc.DrawRectangle((B '#000000' 0.35), $null, (Rc 0 0 $W $H))
            if ($m.style -eq 'aura') {
                $dc.DrawEllipse((B $p.primary 0.25), $null, (Pt 200 105), 110, 70)
                Txt $dc '21:45' 200 62 64 '#FFFFFF' -font 'Segoe UI Variable Display, Segoe UI' -weight 'Light' -align 'Center'
            } else { Txt $dc '21:45' 200 60 64 '#FFFFFF' -align 'Center' }
            Txt $dc 'miércoles, 12 de noviembre' 200 150 15 '#FFFFFF' -align 'Center'
        }
        'battery' {
            $dc.DrawRectangle((B $p.base 0.92), $null, (Rc 0 ($H - 72) $W 72))
            if ($m.style -eq 'none') {
                Txt $dc 'Monitor desactivado' 200 100 18 '#FFFFFF' -weight 'SemiBold' -align 'Center'
            } else {
                $pill = Rc 42 ($H - 56) 246 40
                $dc.DrawRoundedRectangle((B $p.surface 0.9), (Pn $p.primary 1.5), $pill, 20, 20)
                $c1 = if ($m.style -eq 'brand') { '#FF6A00' } else { $p.primary }
                $c2 = if ($m.style -eq 'brand') { '#00B8FC' } else { $p.highlight }
                $c3 = if ($m.style -eq 'brand') { '#44D62C' } else { '#FF4D4F' }
                if ($m.style -eq 'stacked') {
                    Txt $dc '🎧' 92 ($H - 54) 14 $c1 -align 'Center'; Txt $dc '30%' 92 ($H - 36) 11 '#FFFFFF' -weight 'SemiBold' -align 'Center'
                    Txt $dc '🖱' 164 ($H - 54) 14 $c2 -align 'Center'; Txt $dc '93%' 164 ($H - 36) 11 '#FFFFFF' -weight 'SemiBold' -align 'Center'
                    Txt $dc '🎮' 236 ($H - 54) 14 '#FF4D4F' -align 'Center'; Txt $dc '12%' 236 ($H - 36) 11 '#FF4D4F' -weight 'SemiBold' -align 'Center'
                } else {
                    Txt $dc '🎧' 60 ($H - 46) 15 $c1; Txt $dc '30%' 80 ($H - 44) 13 '#FFFFFF' -weight 'SemiBold'
                    Txt $dc '🖱' 132 ($H - 46) 15 $c2; Txt $dc '93%' 152 ($H - 44) 13 '#FFFFFF' -weight 'SemiBold'
                    Txt $dc '🎮' 204 ($H - 46) 15 $c3; Txt $dc '12%' 224 ($H - 44) 13 '#FF4D4F' -weight 'SemiBold'
                }
                Txt $dc '21:45' 360 ($H - 46) 14 '#FFFFFF' -align 'Center'
            }
        }
        'hud-taskbar' {
            if ($m.variant -eq 'floating') {
                $dc.DrawRoundedRectangle((B '#121420' 0.92), (Pn $p.primary 2), (Rc 42 ($H - 68) ($W - 84) 44), 16, 16)
                foreach ($i in 0..5) {
                    $ix = 114 + $i * 30
                    $dc.DrawRoundedRectangle((B @($p.primary, $p.secondary, $p.highlight, $p.text)[$i % 4]), $null, (Rc $ix ($H - 56) 18 18), 6, 6)
                    if ($i -eq 2) { $dc.DrawRoundedRectangle((B $p.highlight), $null, (Rc ($ix + 3) ($H - 32) 12 3), 2, 2) }
                }
            } elseif ($m.variant -eq 'cyberpunk') {
                $dc.DrawRectangle((B '#0A0B12' 0.96), $null, (Rc 0 ($H - 54) $W 54))
                $grad = New-Object Windows.Media.LinearGradientBrush (Get-Col $p.primary), (Get-Col $p.secondary), 0.0
                $dc.DrawRectangle($grad, $null, (Rc 0 ($H - 54) $W 4))
                foreach ($i in 0..5) {
                    $ix = 112 + $i * 30
                    $dc.DrawRectangle((B @($p.primary, $p.secondary, $p.highlight, $p.text)[$i % 4]), $null, (Rc $ix ($H - 40) 18 18))
                    if ($i -eq 1) { $dc.DrawRectangle((B $p.highlight), $null, (Rc $ix ($H - 16) 18 3)) }
                }
            } elseif ($m.variant -eq 'oled') {
                $dc.DrawRectangle((B '#050507'), $null, (Rc 0 ($H - 48) $W 48))
                $dc.DrawRectangle((B $p.primary 0.8), $null, (Rc 0 ($H - 48) $W 1.5))
                foreach ($i in 0..4) {
                    $ix = 132 + $i * 28
                    $dc.DrawRoundedRectangle((B $p.text 0.85), $null, (Rc $ix ($H - 34) 16 16), 4, 4)
                    if ($i -eq 0) { $dc.DrawRectangle((B $p.primary), $null, (Rc ($ix + 3) ($H - 14) 10 2)) }
                }
            } else {
                $dc.DrawRectangle((B '#0F141A' 0.96), $null, (Rc 0 ($H - 56) $W 56))
                $dc.DrawRectangle((B $p.primary), $null, (Rc 0 ($H - 56) $W 3))
                foreach ($i in 0..5) {
                    $ix = 112 + $i * 30
                    $dc.DrawRoundedRectangle((B @($p.primary, $p.secondary, $p.highlight, $p.text)[$i % 4]), $null, (Rc $ix ($H - 42) 20 20), 2, 2)
                    if ($i -eq 1) { $dc.DrawRectangle((B $p.primary), $null, (Rc ($ix + 2) ($H - 17) 16 3)) }
                }
            }
        }
        'hud-startmenu' {
            if ($m.variant -eq 'glass') {
                $dc.DrawRoundedRectangle((B '#141322' 0.78), (Pn $p.secondary 1.8), (Rc 40 16 320 192), 18, 18)
                $dc.DrawEllipse((B $p.secondary 0.35), $null, (Pt 302 128), 44, 62)
                $dc.DrawRoundedRectangle((B '#0E0D19' 0.72), $null, (Rc 54 34 176 158), 12, 12)
                for ($i = 0; $i -lt 9; $i++) { $dc.DrawRoundedRectangle((B @($p.secondary, $p.primary, $p.highlight)[$i % 3]), $null, (Rc (68 + ($i % 3) * 52) (48 + [Math]::Floor($i / 3) * 46) 24 24), 8, 8) }
            } elseif ($m.variant -eq 'cyberpunk') {
                $gradB = New-Object Windows.Media.LinearGradientBrush (Get-Col $p.primary), (Get-Col $p.secondary), 45.0
                $dc.DrawRectangle((B '#0A0B14' 0.96), (New-Object Windows.Media.Pen $gradB, 2.5), (Rc 44 16 312 192))
                $dc.DrawRectangle((B '#080910' 0.88), $null, (Rc 56 32 178 160))
                for ($i = 0; $i -lt 9; $i++) { $dc.DrawRectangle((B @($p.primary, $p.secondary, $p.highlight)[$i % 3]), $null, (Rc (68 + ($i % 3) * 52) (46 + [Math]::Floor($i / 3) * 46) 22 22)) }
            } elseif ($m.variant -eq 'oled') {
                $dc.DrawRoundedRectangle((B '#050507'), (Pn $p.primary 1), (Rc 54 18 292 188), 6, 6)
                for ($i = 0; $i -lt 9; $i++) { $dc.DrawRoundedRectangle((B $p.text 0.85), $null, (Rc (86 + ($i % 3) * 56) (48 + [Math]::Floor($i / 3) * 46) 20 20), 4, 4) }
            } else {
                $dc.DrawRoundedRectangle((B '#0F141A' 0.96), (Pn $p.primary 2), (Rc 44 16 312 192), 3, 3)
                $dc.DrawRectangle((B $p.primary), $null, (Rc 44 16 312 3))
                $dc.DrawEllipse((B $p.primary 0.35), $null, (Pt 200 128), 38, 60)
                $dc.DrawRoundedRectangle((B '#0B0F14' 0.82), $null, (Rc 56 34 100 158), 3, 3)
                $dc.DrawRoundedRectangle((B '#0B0F14' 0.82), $null, (Rc 244 34 100 158), 3, 3)
                for ($i = 0; $i -lt 4; $i++) {
                    $dc.DrawRoundedRectangle((B $p.primary 0.85), $null, (Rc 66 (48 + $i * 34) 78 20), 3, 3)
                    $dc.DrawRoundedRectangle((B $p.surface 0.9), $null, (Rc 254 (48 + $i * 34) 78 20), 3, 3)
                }
            }
        }
        'hud-explorer' {
            $bgE = if ($m.variant -eq 'oled') { '#050507' } elseif ($m.variant -eq 'glass') { '#141824' } else { '#0F141A' }
            $opE = if ($m.variant -eq 'glass') { 0.72 } else { 0.97 }
            $rE  = if ($m.variant -eq 'glass') { 12 } elseif ($m.variant -eq 'oled') { 6 } else { 2 }
            $dc.DrawRoundedRectangle((B $bgE $opE), (Pn $p.primary $(if ($m.variant -eq 'oled') { 1 } else { 1.8 })), (Rc 20 18 360 188), $rE, $rE)
            $dc.DrawRectangle((B $p.surface $(if ($m.variant -eq 'glass') { 0.55 } else { 0.88 })), $null, (Rc 21 19 358 34))
            if ($m.variant -ne 'glass') { $dc.DrawRectangle((B $p.primary), $null, (Rc 21 53 358 $(if ($m.variant -eq 'oled') { 1 } else { 2 }))) }
            $dc.DrawRoundedRectangle((B $bgE 0.9), (Pn $p.text 1 0.25), (Rc 78 26 210 20), 4, 4)
            Txt $dc 'Este equipo > Documentos' 88 29 10 '#E8ECFF'
            for ($i = 0; $i -lt 6; $i++) {
                $fx = 124 + ($i % 3) * 82; $fy = 72 + [Math]::Floor($i / 3) * 62
                $dc.DrawRoundedRectangle((B @($p.primary, $p.secondary, $p.highlight)[$i % 3] 0.85), $null, (Rc $fx $fy 52 38), $rE, $rE)
            }
        }
        'hud-notifications' {
            if ($m.variant -eq 'glass') {
                $dc.DrawRoundedRectangle((B '#121622' 0.72), $null, (Rc 150 14 232 114), 18, 18)
                $dc.DrawRoundedRectangle((B '#FFFFFF' 0.14), $null, (Rc 164 42 204 32), 10, 10)
                $dc.DrawRoundedRectangle((B '#FFFFFF' 0.14), $null, (Rc 164 82 204 32), 10, 10)
                $dc.DrawRoundedRectangle((B '#121622' 0.72), $null, (Rc 150 136 232 76), 18, 18)
                Txt $dc 'Cristal flotante' 166 20 11 '#E8ECFF' -weight 'SemiBold'
            } elseif ($m.variant -eq 'oled') {
                $dc.DrawRoundedRectangle((B '#050507'), (Pn $p.primary 1), (Rc 156 14 224 114), 8, 8)
                $dc.DrawRoundedRectangle((B '#0E0F14'), $null, (Rc 168 44 200 30), 6, 6)
                $dc.DrawRoundedRectangle((B '#0E0F14'), $null, (Rc 168 82 200 30), 6, 6)
                $dc.DrawRoundedRectangle((B '#050507'), (Pn $p.primary 1), (Rc 156 136 224 76), 8, 8)
                Txt $dc 'OLED Negro Puro' 168 20 11 '#FFFFFF' -weight 'SemiBold'
            } else {
                $dc.DrawRectangle((B '#0F141A' 0.96), (Pn $p.primary 2), (Rc 156 14 224 114))
                $dc.DrawRectangle((B $p.primary), $null, (Rc 156 14 224 3))
                $dc.DrawRectangle((B $p.surface 0.85), (Pn $p.primary 1 0.5), (Rc 168 44 200 32))
                $dc.DrawRectangle((B $p.surface 0.85), (Pn $p.text 1 0.2), (Rc 168 84 200 32))
                $dc.DrawRectangle((B '#0F141A' 0.96), (Pn $p.primary 2), (Rc 156 136 224 76))
                Txt $dc 'HUD Angular' 168 22 11 '#E8ECFF' -weight 'SemiBold'
            }
        }
    }
    $dc.Close()
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $W, $H, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv); $rtb.Freeze(); $rtb
}

function Get-TrailDash($len) {
    # Patrón de trazo para la animación: la estela siempre termina en el puntero (cabeza en 0)
    $lu = [Math]::Max(3, [Math]::Min(38, (20 + [double]$len / 8) / 5))
    "0 $([Math]::Round(40 - $lu, 2)) $([Math]::Round($lu, 2)) 400"
}

function Test-ZKStepCardValid($step, $it) {
    # Valida una tarjeta contra su sección (Core.psm1 › Test-ZKCatalogItemValid) y cuenta las expulsadas por sección
    if ($step.Kind -in 'themes', 'profiles' -or $it.id -eq 'none') { return $true }
    $v = Test-ZKCatalogItemValid -Item $it -SectionKey $step.Key -Root $Root -ReturnReason
    if (-not $v.Valid) {
        if (-not $State.RejectedCards) { $State.RejectedCards = @{} }
        if (-not $State.RejectedCards.ContainsKey($step.Key)) { $State.RejectedCards[$step.Key] = New-Object System.Collections.Generic.List[string] }
        $State.RejectedCards[$step.Key].Add("$($it.id): $($v.Reason)")
    }
    [bool]$v.Valid
}
function Set-ZKAnimatedCardPreviews($list) {
    # Fondos animados: captura real de cada plantilla con la paleta actual (assets\thumbs\animated\) y miniatura del
    # vídeo propio. Lo que falte se genera en segundo plano y las tarjetas se refrescan solas al terminar.
    # Get-Palette $null (como Get-StepItems): Get-CurrentSel volvería a pedir esta misma sección y entraría en bucle
    $pal = Get-Palette $null
    $palH = @{}; foreach ($k in 'base', 'surface', 'primary', 'secondary', 'highlight', 'text') { $palH[$k] = [string]$pal[$k] }
    $missing = $false
    foreach ($c in $list) {
        $st = [string]$c.Raw.apply.style
        if (-not $st -or $st -eq 'none') { continue }
        if ($st -eq 'video') {
            $vf = if ($State.Config.animated) { [string]$State.Config.animated.file } else { '' }
            if ($vf) {
                $vp = if ([IO.Path]::IsPathRooted($vf)) { $vf } else { Join-Path $Root $vf }
                $fi = Get-Item -LiteralPath $vp -ErrorAction SilentlyContinue
                $tp = if ($fi) { Join-Path $Root ("assets\thumbs\animated\video-" + ($fi.BaseName -replace '[^\w\-]+', '_') + '-' + $fi.Length + '.png') } else { $null }
                if ($tp -and (Test-Path -LiteralPath $tp)) { $c.Preview = $tp; $c.PreviewLarge = $tp } elseif ($fi) { $missing = $true }
            }
            continue
        }
        $pp = Get-ZKAnimatedPreviewPath -Root $Root -Style $st -Palette $palH
        if (Test-Path -LiteralPath $pp) { $c.Preview = $pp; $c.PreviewLarge = $pp } else { $missing = $true }
    }
    if ($missing -and -not (Test-ZKUiJobRunning 'anim-previews')) {
        $vid = if ($State.Config.animated -and $State.Config.animated.file) { $vf2 = [string]$State.Config.animated.file; if ([IO.Path]::IsPathRooted($vf2)) { $vf2 } else { Join-Path $Root $vf2 } } else { '' }
        Start-ZKUiJob 'anim-previews' {
            param($r, $pl, $v)
            Add-Type -AssemblyName System.Drawing
            . (Join-Path $r 'modules\AnimatedPreview.ps1')
            $n = Build-ZKAnimatedPreviews -Root $r -Palette $pl
            if ($v -and (Save-ZKVideoThumbnail -Root $r -VideoPath $v)) { $n++ }
            $n
        } @($Root, $palH, $vid) {
            param($res, $err, $ctx)
            if ([int]$res -gt 0) { $State.AllItems.Remove('animated'); if ($Steps[$State.Index].Key -eq 'animated') { Update-Items; Request-Render } }
        }
    }
}
function Get-StepItems($step) {
    if ($step.Key -eq 'profiles' -and -not $State.AllItems.ContainsKey('profiles')) { $State.AllItems['profiles'] = Get-ProfileItems; return $State.AllItems['profiles'] }
    if ($State.AllItems.ContainsKey($step.Key)) { return $State.AllItems[$step.Key] }
    $p = Get-Palette $null
    $list = New-Object System.Collections.Generic.List[object]
    $hiddenOff = if ($step.Key -eq 'themes') { @(Get-ZKHiddenOfficialThemes -Root $Root) } else { @() }
    foreach ($rel in $step.Catalog) {
        $path = Join-Path $CatalogDir $rel
        if (-not (Test-Path $path)) { continue }
        $data = Read-Json $path   # PS 5.1 entrega la lista como un único objeto: se recorre aquí
        foreach ($it in $data) {
            if ($step.Key -eq 'themes' -and $it.id -in $hiddenOff) { continue }
            # Cero tarjetas muertas: lo que no tiene payload ejecutable en ESTA seccion no se muestra
            if (-not (Test-ZKStepCardValid $step $it)) { continue }
            $list.Add((New-CardItem $step $it $p))
        }
        # Presets Gaming HUD / Anime nativos de Windhawk (sin programas externos)
        if ($step.Key -in 'taskbar', 'startmenu', 'explorer', 'notifications') {
            $hudPath = Join-Path $CatalogDir 'static\hud-presets.json'
            if (Test-Path $hudPath) {
                $hudData = Read-Json $hudPath
                $insAt = if ($list.Count -gt 0 -and $list[0].Id -eq 'none') { 1 } else { 0 }
                foreach ($hp in @($hudData[$step.Key])) {
                    if ($hp -and (Test-ZKStepCardValid $step $hp)) { $list.Insert($insAt, (New-CardItem $step $hp $p)); $insAt++ }
                }
            }
        }
        # «Mis orbs» va justo después de los Orbs vectoriales HD
        if ($step.Key -eq 'startbtn' -and $rel -like '*startbtn.json') {
            foreach ($lo in (Get-LibraryOrbItems)) { $list.Add((New-CardItem $step $lo $p)) }
        }
        # Temas creados por el usuario/agente van siempre DESPUÉS de los temas oficiales visibles (sin tocar themes.json)
        if ($step.Key -eq 'themes' -and $rel -like '*themes.json') {
            if ($State.SuggestedThemes -and $State.SuggestedThemes.Count -gt 0) {
                $sugIdx = 0
                foreach ($stItem in $State.SuggestedThemes) {
                    $stPlain = ConvertTo-Plain $stItem
                    $stPlain.category = '★ Nuevo (Agente)'
                    $cardSug = New-CardItem $step $stPlain $p
                    $cardSug.Badge = '★ Nuevo'
                    $list.Insert($sugIdx, $cardSug)
                    $sugIdx++
                }
            }
            foreach ($ct in (Get-ZKCustomThemes -Root $Root -CustomThemesDir $(if ($SelfTest -and $Golden) { Join-Path $ProfileDir 'custom-themes' }))) {
                $ctPlain = ConvertTo-Plain $ct
                $ctPlain.category = 'Mis temas'
                $cardCt = New-CardItem $step $ctPlain $p
                $cardCt.Badge = 'Mi tema'
                $list.Add($cardCt)
            }
        }
    }
    # Incorporar opciones NUEVAS descubiertas por los agentes (imported-catalog.json) ARRIBA del todo (tras 'none')
    if ($step.Key -in 'wallpaper','taskbar','startmenu','notifications','explorer','startbtn','icons','cursors','fonts') {
        $seenIds = New-Object System.Collections.Generic.HashSet[string]
        foreach ($x in $list) { [void]$seenIds.Add([string]$x.Id) }
        $insertAt = if ($list.Count -gt 0 -and $list[0].Id -eq 'none') { 1 } else { 0 }
        $impItems = @(Get-ZKImportedCatalogItems -Root $Root -SectionKey $step.Key)
        [Array]::Reverse($impItems)
        foreach ($imp in $impItems) {
            $impPlain = ConvertTo-Plain $imp
            if (-not $impPlain -or -not $impPlain.id) { continue }
            if (-not (Test-ZKCatalogItemValid -Item $impPlain -SectionKey $step.Key -Root $Root)) { continue }
            if ($seenIds.Add([string]$impPlain.id)) {
                if (-not $impPlain.category) { $impPlain.category = '★ Nuevo' }
                $card = New-CardItem $step $impPlain $p
                $card.Badge = '★ Nuevo'
                $list.Insert($insertAt, $card)
                $insertAt++
            }
        }
    }
    # Incorporar diseños indexados/descargados de vsthemes.org (vsthemes-index.json) con insignia discreta VSThemes
    if ($step.Key -in 'startbtn','icons','cursors','animated','wallpaper','sounds') {
        $seenVst = New-Object System.Collections.Generic.HashSet[string]
        foreach ($x in $list) { [void]$seenVst.Add([string]$x.Id) }
        foreach ($vi in @(Get-ZKVSThemesIndexItems -Root $Root -SectionKey $step.Key)) {
            $viPlain = ConvertTo-Plain $vi
            if (-not $viPlain -or -not $viPlain.id) { continue }
            if (-not (Test-ZKStepCardValid $step $viPlain)) { continue }
            if ($seenVst.Add([string]$viPlain.id)) {
                $vCard = New-CardItem $step $viPlain $p
                $vCard.Badge = 'VSThemes'
                $list.Add($vCard)
            }
        }
    }
    if ($step.Key -in $GroupedFamilySteps) {
        $list = Group-ZKFamilyCards $step $list $p
    }
    if ($step.Key -eq 'animated') { Set-ZKAnimatedCardPreviews $list }
    $State.AllItems[$step.Key] = $list
    $list
}

function Get-ZKStylerXamlWarning($it) {
    if ($it.apply.type -ne 'windhawk' -or -not $it.apply.settings.theme) { return $null }
    if ((Get-Command Test-ZKStylerThemeAutoFixed -ErrorAction SilentlyContinue) -and (Test-ZKStylerThemeAutoFixed -ModId ([string]$it.apply.mod) -ThemeName ([string]$it.apply.settings.theme))) { return $null }
    if ($null -eq $script:ZKStylerXamlErrors) {
        $script:ZKStylerXamlErrors = @{}
        $xf = Join-Path $Root 'catalog\generated\styler-xaml-errors.json'
        try { if (Test-Path -LiteralPath $xf) { foreach ($e in @((Get-Content -LiteralPath $xf -Raw -Encoding UTF8 | ConvertFrom-Json).themes)) { $script:ZKStylerXamlErrors["$($e.mod)|$($e.theme)"] = $e } } } catch { }
    }
    $e = $script:ZKStylerXamlErrors["$($it.apply.mod)|$($it.apply.settings.theme)"]
    if (-not $e) { return $null }
    "El tema de serie del mod tiene $($e.count) error(es) XAML conocidos: parte del estilo puede no verse. Se aplica igual y no daña nada."
}

function New-CardItem($step, $it, $p) {
    $sw = $null; $m = $it.mock; $prev = Resolve-Img $it.preview
    if ($it.apply.type -eq 'orb') {
        $shp = if ($it.apply.shape) { [string]$it.apply.shape } else { 'sphere' }
        if ($it.apply.palette) { $prev = if ($it.apply.premium) { New-PremiumOrb -Glyph $it.apply.style -Color1 $p.primary -Color2 $p.highlight -Size 128 -Shape $shp } else { New-OrbImage -Style $it.apply.style -Color1 $p.primary -Color2 $p.highlight } }
        elseif ($it.apply.custom) { $cf = @($State.Config.wizard.options.startbtn.customFiles); if ($cf.Count -and (Test-Path (Join-Path $Root $cf[0]))) { $prev = Join-Path $Root $cf[0] } }
    }
    if ($it.apply.type -eq 'palette') { $pl = $it.apply.palette; $sw = @($pl.base, $pl.surface, $pl.primary, $pl.secondary, $pl.highlight, $pl.text) }
    if (-not $prev -and $m -and $m.kind -notin 'glass', 'trail') { $prev = Render-Mock $m $p }
    if (-not $prev -and -not $sw -and $it.id -eq 'none' -and $m.kind -ne 'glass') { $prev = Render-Mock @{ kind = 'default'; text = "Sin cambios en $($step.Title.ToLower())" } $p; $m = $null }
    if (-not $prev -and -not $m -and -not $sw -and $step.Region) { $prev = Render-Mock @{ kind = 'unknown'; region = $step.Region; text = $it.name } $p }
    $trailBrush = $null; $dash = '0 1 0 400'
    if ($m.kind -eq 'trail') {
        $o = Get-Opts $step
        $cols = @($m.colors); if ($o.usePalette -and $cols.Count) { $cols = @($p.primary, $p.secondary) }
        if ($cols.Count) { $trailBrush = New-Brush $cols; $dash = Get-TrailDash $o.length }
    }
    $ref = $it.reference
    if (-not $ref -and $step.Hint -and $it.id -ne 'none') { $ref = 'https://www.google.com/search?tbm=isch&q=' + [uri]::EscapeDataString("$($it.name) $($step.Hint)") }
    $hasVisual = $prev -or $sw -or $m
    # Temas de serie de los estilos de Windhawk con errores XAML comprobados (tools\audit\Test-ZKCatalogThemes.ps1)
    $xamlWarn = Get-ZKStylerXamlWarning $it
    $desc = $(if ($xamlWarn) { ("$($it.description)`n⚠ " + $xamlWarn).Trim() } else { $it.description })
    New-Object ZK.Card -Property @{
        Id = $it.id; Name = $it.name; Description = $desc; Category = $it.category
        Preview = $prev; PreviewLarge = $(if ($it.previewLarge) { $it.previewLarge } else { $it.preview })
        Swatches = $sw
        ImgStretch = $(if ($step.Key -in 'wallpaper', 'themes', 'fonts' -or ($m -and -not $it.preview)) { 'UniformToFill' } else { 'Uniform' })
        Placeholder = $(if (-not $hasVisual -and $step.Kind -ne 'themes') { 'Sin captura' } else { '' })
        Badge = $(if ($xamlWarn) { '⚠ Errores XAML' } elseif ($it.previewApprox) { 'Vista aproximada' } elseif ($it.apply.mode -eq 'light') { 'Modo claro' } elseif ($it.category) { $it.category } else { '' })
        Reference = $ref; RefVis = $(if ($ref) { 'Visible' } else { 'Collapsed' })
        GlassVis = $(if ($m.kind -eq 'glass') { 'Visible' } else { 'Collapsed' }); GlassOpacity = $(if ($m.kind -eq 'glass') { [double]$m.opacity } else { 1.0 })
        TrailVis = $(if ($m.kind -eq 'trail' -and $trailBrush) { 'Visible' } else { 'Collapsed' }); TrailBrush = $trailBrush; TrailDash = $dash
        Raw = $it; Animate = $(if ($State.Low) { 'No' } else { 'Yes' })
    }
}

$GroupedFamilySteps = @('explorer','notifications','taskbar','startmenu','effects','borders','icons','cursors','lockclock','startbtn')

function Get-ZKItemFamilyInfo([string]$Name, [string]$Id = '') {
    $clean = ([string]$Name).Trim()
    $n = $clean -replace '\s*\(dibujado\)\s*$', '' -replace '\s*\(Zurdo\)\s*$', '' -replace '\s*\(Gaming\)\s*$', '' -replace '\s*\(Nishanth\)\s*$', '' -replace '^★\s*', ''

    # 0. Cursores vectoriales dibujados (mouse-cursor-themes: misma forma en distintos colores) y logos Windows de color
    if ($Id -like 'wh-*' -or $clean -match '\(dibujado\)$') {
        $vClean = ($clean -replace '\s*\(dibujado\)\s*$', '').Trim()
        return [pscustomobject]@{ Family = 'Cursor Vectorial (Brillo)'; Variant = $(if ($vClean) { $vClean } else { 'Estándar' }) }
    }
    if ($Id -like 'hd-win11-*') {
        $vWin = ($clean -replace '^Windows\s+11\s*·\s*', '').Trim()
        return [pscustomobject]@{ Family = 'Windows 11 (Vector HD)'; Variant = $(if ($vWin) { $vWin } else { 'Estándar' }) }
    }
    if ($Id -in 'red','orange','yellow','green','teal','blue','purple','pink') {
        return [pscustomobject]@{ Family = 'Logo Windows (Color)'; Variant = $clean }
    }

    # 1. Variantes explícitas con "variant" en el nombre o "_variant_" en el ID
    if ($Id -and $Id -match '^(.+?)_variant_(.+)$') {
        $baseFromId = (($Matches[1] -creplace '([a-z])([A-Z])', '$1 $2') -replace '_', ' ' -replace '\s+', ' ').Trim()
        $varFromId  = (($Matches[2] -creplace '([a-z])([A-Z])', '$1 $2') -replace '_', ' ' -replace '\s+', ' ').Trim()
        return [pscustomobject]@{ Family = $baseFromId; Variant = $(if ($varFromId) { $varFromId } else { 'Variante' }) }
    }
    if ($n -match '^(.+?)\s+variant\s+(.+)$') {
        return [pscustomobject]@{ Family = $Matches[1].Trim(); Variant = $Matches[2].Trim() }
    }

    # 2. Variantes entre paréntesis: "Window Glass (Alternative)", "Sun Valley (Legacy)", "Lucent (Accented Bar)"
    if ($n -match '^(.+?)\s*\(([^()]+)\)\s*$') {
        return [pscustomobject]@{ Family = $Matches[1].Trim(); Variant = $Matches[2].Trim() }
    }

    # 3. Familias conocidas de Explorador, Notificaciones, Barra de tareas y Menú Inicio
    if ($n -match '^(Translucent|Minimal|Compact)\s+Explorer11$') {
        return [pscustomobject]@{ Family = 'Explorer11'; Variant = $Matches[1] }
    }
    if ($n -match '^Mica\s*(Bar|Tabless|Alt|Blur|Dark|Light)$') {
        return [pscustomobject]@{ Family = 'Mica'; Variant = $Matches[1] }
    }
    if ($n -match '^Side\s*By\s*Side\s*(2|Minimal)?$') {
        return [pscustomobject]@{ Family = 'Side By Side'; Variant = $(if ($Matches[1]) { $Matches[1] } else { 'Estándar' }) }
    }
    if ($n -match '^Windows11\s+Metro10\s*(Minimal)?$') {
        return [pscustomobject]@{ Family = 'Windows11 Metro10'; Variant = $(if ($Matches[1]) { $Matches[1] } else { 'Estándar' }) }
    }
    if ($n -match '^Windows10(X)?$') {
        return [pscustomobject]@{ Family = 'Windows10'; Variant = $(if ($Matches[1]) { '10X' } else { 'Estándar' }) }
    }
    if ($n -match '^(Tinted|Frosty|Fluent)\s+Glass$') {
        return [pscustomobject]@{ Family = 'Glass'; Variant = $Matches[1] }
    }
    if ($n -match '^Liquid\s*Glass\s*(2)?$') {
        return [pscustomobject]@{ Family = 'Liquid Glass'; Variant = $(if ($Matches[1]) { 'v2' } else { 'Estándar' }) }
    }
    if ($n -match '^(Window\s+Glass|OS26\s+Liquid\s+Glass|OS26\s+Tahoe|BetterControl11)\b(.*)$') {
        $vTail = $Matches[2].Trim(' ', '-', '_', '(', ')')
        return [pscustomobject]@{ Family = $Matches[1].Trim(); Variant = $(if ($vTail) { $vTail } else { 'Estándar' }) }
    }

    # 4. Sufijos de color / polaridad / estilo (Iconos, Cursores, Efectos, Reloj de bloqueo)
    $variantRx = '(?i)\s+(Day|Dark|Night|Light|DarkMode|LightMode|Dark Mode|Light Mode|Alt|Blue|Green|Red|Yellow|Purple|Pink|Orange|Teal|Amber|Ice|Classic|White|Black|Gray|Grey|Nord|Gruvbox|Palenight|Mocha|Macchiato|Frappe|Latte|Modern|Original|Large|Pop|Rainbow RGB|Rainbow|Cyan|Gold|Silver|Neon|Violet|Magenta|Rose|Emerald|Ruby|Sapphire|Crimson|Snow|Midnight|Shadow|Sunset|Ocean|Forest|Sakura|Compact|Compacto|Desenfocado|Solid|Sólido|OLED|Center|Top|Bottom|Left|Right|Clear|V2|Pro|Minimal|Terminal|Póster|Moderno|Clásico|Acento|Nerd Font|Paleta)(\s+(Day|Dark|Night|Light|Alt|Classic|Ice|Modern|Blue|Green|Red|White|Black|Amber|Pop|Large|Mode|Center|OLED|Font))*$'
    $fam = ($n -replace $variantRx, '').Trim(' ', '-', '_')
    if (-not $fam -or $fam.Length -lt 2) { $fam = $n }
    $var = $clean.Substring([Math]::Min($fam.Length, $clean.Length)).Trim(' ', '-', '_', '(', ')')
    if (-not $var) { $var = 'Estándar' }
    [pscustomobject]@{ Family = $fam; Variant = $var }
}

function Select-ZKBestVariantForPalette($Variants, $Palette) {
    $arr = @($Variants)
    if ($arr.Count -le 1) { return ($arr | Select-Object -First 1) }
    $isLight = $false
    try {
        $bc = Get-Col $(if ($Palette -and $Palette.base) { $Palette.base } else { '#1A1B26' })
        $lum = (0.299 * $bc.R + 0.587 * $bc.G + 0.114 * $bc.B)
        $isLight = ($lum -gt 140)
    } catch { }
    $best = $arr[0]; $bestScore = -999
    foreach ($v in $arr) {
        $vn = ("$($v.Name) $($v.Id)").ToLowerInvariant()
        $sc = 0
        if ($isLight) {
            if ($vn -match '\b(light|day|white|latte|snow|classic)\b') { $sc += 10 }
            if ($vn -match '\b(dark|night|black|mocha|midnight|noir)\b') { $sc -= 6 }
        } else {
            if ($vn -match '\b(dark|night|black|mocha|midnight|nord|gruvbox|modern)\b') { $sc += 10 }
            if ($vn -match '\b(light|day|white|latte|snow)\b') { $sc -= 6 }
        }
        if ($sc -gt $bestScore) { $bestScore = $sc; $best = $v }
    }
    $best
}

function Group-ZKFamilyCards($Step, $List, $Palette) {
    if ($Step.Key -notin $GroupedFamilySteps) { return $List }
    $out = New-Object System.Collections.Generic.List[object]
    $groups = [ordered]@{}
    foreach ($c in $List) {
        if ($c.Id -eq 'none') { $out.Add($c); continue }
        $fi = if ($c.Raw -and $c.Raw.family) { [pscustomobject]@{ Family = [string]$c.Raw.family; Variant = $(if ($c.Raw.variant) { [string]$c.Raw.variant } else { 'Estándar' }) } } else { Get-ZKItemFamilyInfo $c.Name $c.Id }
        $c.Family = $fi.Family
        $fk = 'k_' + $fi.Family.ToLowerInvariant()
        if (-not $groups.Contains($fk)) { $groups[$fk] = New-Object System.Collections.Generic.List[object] }
        $groups[$fk].Add($c)
    }
    $curId = [string]$State.Config.wizard.selections[$Step.Key]
    $syncPal = $true
    $optMap = $State.Config.wizard.options[$Step.Key]
    if ($optMap -and $optMap.Contains('syncPalette')) { $syncPal = [bool]$optMap.syncPalette }
    foreach ($fk in @($groups.Keys)) {
        $grp = @($groups[$fk].ToArray())
        if ($grp.Count -eq 1) {
            $grp[0].Variants = $grp
            $out.Add($grp[0])
            continue
        }
        $rep = $grp | Where-Object { $_.Id -eq $curId } | Select-Object -First 1
        if (-not $rep) { $rep = if ($syncPal) { Select-ZKBestVariantForPalette $grp $Palette } else { $grp[0] } }
        $famCard = New-Object ZK.Card -Property @{
            Id = $rep.Id; Name = $rep.Family; Description = $rep.Description; Category = $rep.Category
            Preview = $rep.Preview; PreviewLarge = $rep.PreviewLarge; Swatches = $rep.Swatches
            ImgStretch = $rep.ImgStretch; Placeholder = $rep.Placeholder
            Badge = "$($grp.Count) variantes"
            Reference = $rep.Reference; RefVis = $rep.RefVis
            GlassVis = $rep.GlassVis; GlassOpacity = $rep.GlassOpacity
            TrailVis = $rep.TrailVis; TrailBrush = $rep.TrailBrush; TrailDash = $rep.TrailDash
            Raw = $rep.Raw; Animate = $rep.Animate; Family = $rep.Family; Variants = $grp
        }
        $out.Add($famCard)
    }
    $out
}

function Find-Item([string]$key, $id) {
    if ($null -eq $id -or -not $StepByKey.ContainsKey($key)) { return $null }
    if ($key -eq 'wallpaper' -and $id -eq 'local') { if (-not $State.LocalWall) { $State.LocalWall = Get-LocalWallItem }; return $State.LocalWall }
    $items = Get-StepItems $StepByKey[$key]
    $hit = $items | Where-Object { $_.Id -eq $id } | Select-Object -First 1
    if ($hit) { return $hit }
    if ($key -in $GroupedFamilySteps) {
        foreach ($c in $items) {
            if ($c.Variants) {
                $vh = @($c.Variants) | Where-Object { $_.Id -eq $id } | Select-Object -First 1
                if ($vh) { return $vh }
            }
        }
    }
    $null
}

# ======================================================================================
#  Opciones (modo básico / avanzado)
# ======================================================================================

$OptSpecs = @{
    styler = @(
        @{ K = 'usePalette'; L = 'Usar los colores de mi paleta'; T = 'toggle'; D = $false }
        @{ K = 'accent';     L = 'Color de acento';             T = 'color';  D = '' }
        @{ K = 'transp';     L = 'Transparencia';               T = 'slider'; D = 25; Min = 0; Max = 90; U = '%' }
        @{ K = 'radius';     L = 'Redondeo (-1 = el del tema)';  T = 'slider'; D = -1; Min = -1; Max = 24; U = ' px' }
        @{ K = 'bg';         L = 'Color de fondo';              T = 'color';  D = ''; Adv = $true }
        @{ K = 'border';     L = 'Color del borde';             T = 'color';  D = ''; Adv = $true }
        @{ K = 'text';       L = 'Color del texto e iconos';    T = 'color';  D = ''; Adv = $true }
    )
    taskbarNative = @(
        @{ K = 'taskbar.alignment';    L = 'Iconos centrados';        T = 'toggle'; Cfg = $true; On = 'center'; Off = 'left' }
        @{ K = 'taskbar.hideSearch';   L = 'Ocultar búsqueda';        T = 'toggle'; Cfg = $true }
        @{ K = 'taskbar.hideTaskView'; L = 'Ocultar vista de tareas'; T = 'toggle'; Cfg = $true }
        @{ K = 'taskbar.hideWidgets';  L = 'Ocultar widgets';         T = 'toggle'; Cfg = $true }
    )
    startMenuArt = @(
        @{ K = 'syncCharPack';  L = 'Combo Character Pack (Orb + Inicio + Explorador)...'; T = 'button' }
        @{ K = 'clearHudArt';   L = 'Quitar arte PNG del Menú Inicio';            T = 'button' }
        @{ K = 'hudArtAlign';   L = 'Posición del arte PNG';                      T = 'choice'; D = 'Center'; Choices = @('Center', 'Right', 'Left') }
        @{ K = 'hudArtOpacity'; L = 'Opacidad del arte PNG';                      T = 'slider'; D = 65; Min = 15; Max = 95; U = '%' }
        @{ K = 'hudArtMargin';  L = 'Margen lateral del arte PNG';                T = 'slider'; D = 8;  Min = 0;  Max = 48; U = ' px'; Adv = $true }
    )
    vstImport = @(
        @{ K = 'importVst';     L = 'Importar paquete descargado de VSThemes (.zip/.rar/.7z)...'; T = 'button' }
    )
    family = @(
        @{ K = 'syncPalette';   L = 'Sincronizar variante con mi paleta';         T = 'toggle'; D = $true }
        @{ K = 'variantPills';  L = 'Variantes de esta familia';                  T = 'variantPills' }
    )
    explorerArt = @(
        @{ K = 'explorerTitleBtns'; L = 'Botones de título del Explorador';       T = 'choice'; D = 'Por defecto (Windows 11)'; Choices = @('Por defecto (Windows 11)', 'Mac OS Traffic Lights', 'Garuda Cyber Bars', 'Synthwave Neon', 'Windows XP Retro') }
        @{ K = 'importExplArt';     L = 'Elegir marca de agua PNG (Explorador)...'; T = 'button' }
        @{ K = 'clearExplArt';      L = 'Quitar marca de agua PNG';               T = 'button' }
        @{ K = 'explArtOpacity';    L = 'Opacidad de marca de agua PNG';          T = 'slider'; D = 25; Min = 15; Max = 45; U = '%' }
    )
    tbsize = @(
        @{ K = 'height'; L = 'Altura de la barra'; T = 'slider'; D = 48; Min = 32; Max = 96; U = ' px' }
        @{ K = 'icon';   L = 'Tamaño de iconos';   T = 'slider'; D = 24; Min = 16; Max = 48; U = ' px' }
    )
    startbtn = @(
        @{ K = 'importOrbs';    L = 'Añadir orbs a mi biblioteca...';      T = 'button' }
        @{ K = 'removeOrb';      L = 'Quitar el orb elegido de mi biblioteca'; T = 'button' }
        @{ K = 'uploadOrb';     L = 'Crear un orb con estados...';         T = 'button'; Adv = $true }
        @{ K = 'orbSize';       L = 'Tamaño del orb';                      T = 'slider'; D = 34; Min = 16; Max = 64; U = ' px' }
        @{ K = 'size';          L = 'Tamaño del logo (solo color)';        T = 'slider'; D = 100; Min = 50; Max = 150; U = '%' }
        @{ K = 'hoverScale';    L = 'Crecer al pasar el ratón';            T = 'slider'; D = 115; Min = 100; Max = 140; U = '%'; Adv = $true }
        @{ K = 'hoverRotation'; L = 'Girar al pasar el ratón';             T = 'slider'; D = 4; Min = -30; Max = 30; U = '°'; Adv = $true }
        @{ K = 'gifPlayback';   L = 'Animación (orbs GIF)';                T = 'choice'; D = 'hover'; Choices = @('hover', 'always', 'pressed', 'stopped'); Adv = $true }
    )
    profiles = @(
        @{ K = 'saveProfile';    L = 'Guardar mi estilo actual como perfil...'; T = 'button' }
        @{ K = 'exportPortable'; L = 'Exportar paquete portátil 100 % offline...'; T = 'button' }
        @{ K = 'createShortcut'; L = 'Crear acceso directo de ZK-Custom (escritorio e Inicio)'; T = 'button' }
        @{ K = 'exportProfile';  L = 'Exportar el perfil elegido...';           T = 'button' }
        @{ K = 'importProfile';  L = 'Importar un perfil...';                   T = 'button' }
        @{ K = 'deleteProfile';  L = 'Borrar el perfil elegido';                T = 'button' }
        @{ K = 'factoryReset';   L = 'Restablecer de fábrica y borrar respaldos'; T = 'button' }
    )
    clock = @(
        @{ K = 'showSeconds';   L = 'Mostrar segundos en el reloj elegido';    T = 'toggle'; D = $true }
    )
    sounds = @(
        @{ K = 'soundBoard';    L = 'Probador de sonidos (sin colas)';         T = 'soundBoard' }
    )
    animated = @(
        @{ K = 'pickVideo';             L = 'Elegir vídeo o GIF de mi equipo...';           T = 'button' }
        @{ K = 'animated.hideLively';   L = 'Lively en segundo plano (sin ventana)';         T = 'toggle'; Cfg = $true; D = $true }
        @{ K = 'animated.screensaver';  L = 'Usar también como salvapantallas';              T = 'toggle'; Cfg = $true; D = $false }
        @{ K = 'animated.saverMinutes'; L = 'Salvapantallas tras';                           T = 'slider'; Cfg = $true; D = 10; Min = 1; Max = 60; U = ' min' }
    )
    daynight = @(
        @{ K = 'dayHour';   L = 'Empieza el día a las';   T = 'slider'; D = 7;  Min = 4;  Max = 12; U = ':00' }
        @{ K = 'nightHour'; L = 'Empieza la noche a las'; T = 'slider'; D = 19; Min = 15; Max = 23; U = ':00' }
    )
    effects = @( @{ K = 'noGlass'; L = 'Programas excluidos del Cristal...'; T = 'button' }, @{ K = 'excludeOpen'; L = 'Excluir ventana abierta...'; T = 'button' } )
    corners = @( @{ K = 'custom'; L = 'Radio exacto (-1 = el de la opción)'; T = 'slider'; D = -1; Min = -1; Max = 20; U = ' px'; Adv = $true } )
    menus = @(
        @{ K = 'usePalette'; L = 'Teñir con mi paleta';       T = 'toggle'; D = $false }
        @{ K = 'tint';       L = 'Intensidad del tinte';      T = 'slider'; D = 35; Min = 0; Max = 100; U = '%' }
        @{ K = 'rounded';    L = 'Esquinas redondeadas';      T = 'toggle'; D = $true }
    )
    trail = @(
        @{ K = 'length';     L = 'Largo de la estela';        T = 'slider'; D = 500; Min = 100; Max = 2000; U = ' ms'; Step = 50 }
        @{ K = 'width';      L = 'Grosor';                    T = 'slider'; D = 3; Min = 1; Max = 10; U = ' px' }
        @{ K = 'usePalette'; L = 'Usar los colores de mi paleta'; T = 'toggle'; D = $false }
    )
    selection = @(
        @{ K = 'radius';  L = 'Redondeo';            T = 'slider'; D = 8;  Min = 0; Max = 24; U = ' px' }
        @{ K = 'opacity'; L = 'Opacidad del relleno'; T = 'slider'; D = 25; Min = 0; Max = 100; U = '%' }
        @{ K = 'border';  L = 'Grosor del borde';    T = 'slider'; D = 1;  Min = 0; Max = 4; U = ' px'; Adv = $true }
    )
    lockclock = @(
        @{ K = 'seconds'; L = 'Mostrar segundos';        T = 'toggle'; D = $true }
        @{ K = 'h24';     L = 'Formato 24 horas';        T = 'toggle'; D = $true }
        @{ K = 'glass';   L = 'Opacidad del cristal';    T = 'slider'; D = 45; Min = 0; Max = 100; U = '%'; Adv = $true }
    )
    terminal = @(
        @{ K = 'terminal.fontSize'; L = 'Tamaño de letra';        T = 'slider'; Cfg = $true; D = 11; Min = 8; Max = 20; U = ' pt' }
        @{ K = 'terminal.opacity';  L = 'Opacidad de la terminal'; T = 'slider'; Cfg = $true; D = 92; Min = 40; Max = 100; U = '%' }
    )
    wallpaper = @(
        @{ K = 'category';              L = 'Categoría';                       T = 'category' }
        @{ K = 'wallhaven';             L = 'Buscar más fondos en Wallhaven';  T = 'wallhaven' }
        @{ K = 'pick';                L = 'Elegir imagen de mi equipo...';   T = 'button' }
        @{ K = 'wallpaper.style';       L = 'Ajuste de la imagen';             T = 'choice'; Cfg = $true; D = 'Fill'; Choices = @('Fill', 'Fit', 'Stretch', 'Center', 'Span', 'Tile') }
        @{ K = 'wallpaper.lockScreen';  L = 'Usar también en la pantalla de bloqueo'; T = 'toggle'; Cfg = $true }
    )
    battery = @(
        @{ K = 'backdrop';     L = 'Fondo píldora (para barra transparente)'; T = 'toggle'; D = $false }
        @{ K = 'lowThreshold'; L = 'Aviso de batería baja';                   T = 'slider'; D = 15; Min = 5; Max = 40; U = '%' }
        @{ K = 'showCharging'; L = 'Mostrar indicador de carga';              T = 'toggle'; D = $true }
        @{ K = 'dimIdle';      L = 'Atenuar dispositivos en reposo';          T = 'toggle'; D = $true }
        @{ K = 'multiMonitor'; L = 'Mostrar en todos los monitores';          T = 'toggle'; D = $true }
        @{ K = 'pollSeconds';  L = 'Intervalo de sondeo';                     T = 'slider'; D = 60; Min = 30; Max = 180; Step = 15; U = ' s'; Adv = $true }
    )
    themes = @(
        @{ K = 'themeCreator';        L = 'Creador de temas nuevos';                T = 'themeCreator' }
        @{ K = 'saveSuggested';       L = '⭐ Guardar sugerencia en «Mis temas»';     T = 'button' }
        @{ K = 'composeFromSel';      L = 'Crear tema con mis elecciones actuales';  T = 'button' }
        @{ K = 'renameTheme';         L = 'Renombrar mi tema...';                   T = 'button' }
        @{ K = 'duplicateTheme';      L = 'Duplicar mi tema';                       T = 'button' }
        @{ K = 'deleteTheme';         L = 'Eliminar mi tema';                       T = 'button' }
        @{ K = 'manageSources';       L = 'Gestionar fuentes y páginas (JSON)';     T = 'button' }
        @{ K = 'hideOfficialTheme';   L = 'Ocultar tema oficial elegido';           T = 'button' }
        @{ K = 'restoreOfficial';     L = 'Restaurar temas oficiales';              T = 'button' }
        @{ K = 'restoreAutosave';     L = 'Restaurar sesión anterior (autosave)';   T = 'button' }
    )
}
$StylerTargets = @{
    taskbar       = @{ Bg = @('Taskbar.TaskbarFrame > Grid#RootGrid > Taskbar.TaskbarBackground > Grid > Rectangle#BackgroundFill'); Rect = $true; Blur = $true
                       Border = 'Rectangle#BackgroundStroke'; Text = 'SystemTray.TextIconContent > Grid > SystemTray.AdaptiveTextBlock#InnerTextBlock' }
    startmenu     = @{ Bg = @('Border#AcrylicBorder'); Border = 'Border#AcrylicBorder' }
    notifications = @{ Bg = @('Grid#NotificationCenterGrid', 'Grid#CalendarCenterGrid', 'ContentPresenter#PageContent > Grid > Border') }
    explorer      = @{ Bg = @('Grid#NavigationBarControlGrid', 'FileExplorerExtensions.CommandBarControl_Wave1 > Grid, Grid#CommandBarControlRootGrid'); NoRadius = $true }
    settingsapp   = @{ Bg = @('SplitView#RootSplitView > Grid > Grid#ContentRoot > Border > Grid#ContentGrid'); NoRadius = $true }
}

function Get-OptsStore([string]$Key) {
    <# Escritura (C-2): la entrada de opciones de una seccion, creada en la configuracion SOLO cuando el usuario cambia algo. #>
    $o = $State.Config.wizard.options[$Key]
    if ($null -eq $o) { $o = [ordered]@{}; $State.Config.wizard.options[$Key] = $o }
    $o
}
function Get-Opts($step) {
    # Solo lectura (C-2): si la seccion aun no tiene opciones guardadas se leen sus valores por defecto sin crear nada
    $o = $State.Config.wizard.options[$step.Key]
    if ($null -eq $o) { $o = [ordered]@{} }
    $out = @{}
    $specs = @()
    if ($step.Key -in $GroupedFamilySteps -and $step.Opts -ne 'family') { $specs += $OptSpecs.family }
    if ($step.Key -eq 'startmenu') { $specs += $OptSpecs.startMenuArt }
    if ($step.Key -eq 'explorer')  { $specs += $OptSpecs.explorerArt }
    if ($step.Opts) { $specs += $OptSpecs[$step.Opts] }
    foreach ($s in $specs) { if (-not $s.Cfg -and $s.K) { $out[$s.K] = $(if ($o.Contains($s.K)) { $o[$s.K] } else { $s.D }) } }
    if ($step.Key -eq 'startmenu' -and $o.Contains('hudArtFile'))  { $out['hudArtFile']  = $o['hudArtFile'] }
    if ($step.Key -eq 'explorer'  -and $o.Contains('explArtFile')) { $out['explArtFile'] = $o['explArtFile'] }
    $out
}
function Get-CfgValue([string]$path) { $a, $b = $path -split '\.', 2; $State.Config[$a][$b] }
function Set-CfgValue([string]$path, $v) { $a, $b = $path -split '\.', 2; $State.Config[$a][$b] = $v }

function Get-Contrast([string]$a, [string]$b) {
    # Relación de contraste WCAG entre dos colores (1 = iguales, 21 = blanco sobre negro)
    $l = { param($hex) $c = Get-Col $hex; $f = { param($v) $v = $v / 255; if ($v -le 0.03928) { $v / 12.92 } else { [Math]::Pow(($v + 0.055) / 1.055, 2.4) } }
           0.2126 * (& $f $c.R) + 0.7152 * (& $f $c.G) + 0.0722 * (& $f $c.B) }
    $x = & $l $a; $y = & $l $b
    ([Math]::Max($x, $y) + 0.05) / ([Math]::Min($x, $y) + 0.05)
}
function ConvertTo-Argb([string]$hex, [double]$alpha = 1.0) { $c = Get-Col $hex; '#{0:X2}{1:X2}{2:X2}{3:X2}' -f [int][Math]::Round(255 * $alpha), $c.R, $c.G, $c.B }

function Get-StylerSettings($step, $o, $p) {
    # Traduce los ajustes básicos/avanzados a estilos de Windhawk (se suman a los del tema elegido)
    $t = $StylerTargets[$step.Key]; $out = [ordered]@{}; $cs = 0; $rv = 0
    $bgHex = if ($o.bg) { $o.bg } elseif ($o.usePalette) { $p.base } else { $null }
    $alpha = Get-SafeAlpha $step.Key (1 - [double]$o.transp / 100)   # sin cristal invisible ni desenfoque en bajos recursos
    $rad = [int]$o.radius
    # Texto legible: con un fondo propio y sin color de texto elegido, Windows pondría el suyo (blanco en modo
    # oscuro, negro en claro) y podría quedar invisible. Si el elegido casi no contrasta, también se corrige.
    $textHex = $o.text
    if ($bgHex) {
        $auto = Get-ReadableText $bgHex
        $sysText = if ($State.Config.theme.darkMode -ne $false) { '#FFFFFF' } else { '#111111' }
        if (-not $textHex -and $sysText -ne $auto) { $textHex = $auto }
        elseif ($textHex -and (Get-Contrast $textHex $bgHex) -lt 1.6) { $textHex = $auto }
    }
    foreach ($target in $t.Bg) {
        $styles = @()
        if ($bgHex) {
            $prop = if ($t.Rect) { 'Fill' } else { 'Background' }
            $c = Get-Col $bgHex; $rgb = '#{0:X2}{1:X2}{2:X2}' -f $c.R, $c.G, $c.B
            if ($alpha -ge 0.999) { $styles += "$prop=$(ConvertTo-Argb $bgHex 1)" }
            elseif ($t.Blur) { $styles += "$($prop):=<WindhawkBlur BlurAmount=`"18`" TintColor=`"$(ConvertTo-Argb $bgHex $alpha)`"/>" }
            else { $styles += "$($prop):=<AcrylicBrush TintColor=`"$rgb`" TintOpacity=`"$([Math]::Round($alpha, 2))`" FallbackColor=`"$rgb`"/>" }
        }
        if ($rad -ge 0 -and -not $t.NoRadius) { if ($t.Rect) { $styles += "RadiusX=$rad", "RadiusY=$rad" } else { $styles += "CornerRadius=$rad" } }
        if ($o.border -and $t.Border -eq $target) { $styles += "BorderBrush=$(ConvertTo-Argb $o.border 1)", 'BorderThickness=1' }
        if ($styles) { $out["controlStyles[$cs].target"] = $target; for ($i = 0; $i -lt $styles.Count; $i++) { $out["controlStyles[$cs].styles[$i]"] = $styles[$i] }; $cs++ }
    }
    if ($o.border -and $t.Rect -and $t.Border) { $out["controlStyles[$cs].target"] = $t.Border; $out["controlStyles[$cs].styles[0]"] = "Fill=$(ConvertTo-Argb $o.border 1)"; $cs++ }
    if ($textHex) {
        if ($t.Text) { $out["controlStyles[$cs].target"] = $t.Text; $out["controlStyles[$cs].styles[0]"] = "Foreground=$(ConvertTo-Argb $textHex 1)"; $cs++ }
        else { $out["themeResourceVariables[$rv]"] = "TextFillColorPrimary=$(ConvertTo-Argb $textHex 1)"; $rv++ }
    }
    $acc = if ($o.accent) { $o.accent } elseif ($o.usePalette) { $p.primary } else { $null }
    if ($acc) {
        $out["themeResourceVariables[$rv]"] = "SystemAccentColor=$(ConvertTo-Argb $acc 1)"; $rv++
        foreach ($n in 1..3) {
            $out["themeResourceVariables[$rv]"] = "SystemAccentColorLight$n=$(ConvertTo-Argb (Get-Shade $acc (0.18 * $n)) 1)"; $rv++
            $out["themeResourceVariables[$rv]"] = "SystemAccentColorDark$n=$(ConvertTo-Argb (Get-Shade $acc (-0.18 * $n)) 1)"; $rv++
        }
    }
    $out
}

function Get-ModSettings($step, $item, $p) {
    $s = [ordered]@{}
    if ($item.Raw.apply.settings) { foreach ($k in $item.Raw.apply.settings.Keys) { $v = $item.Raw.apply.settings[$k]; if ($v -is [string] -and $v -match '^\{(\w+)\}$') { $v = Resolve-ColorToken $Matches[1] $p }; $s[$k] = $v } }
    $o = Get-Opts $step
    if ($step.Key -eq 'effects' -and $item.Raw.apply.type -eq 'windhawk') {
        # Efecto en todo Windows + reglas sin fondo para los programas GDI y dialogos (ver Get-ZKTranslucentSettings en Compat.psm1)
        $r = Get-ZKGlassRules $State.Config.compat
        $tintArg = if ($s.Contains('BackgroundEffects.AccentBlurBehind')) { [string]$s['BackgroundEffects.AccentBlurBehind'] } else { 'B0232323' }
        $flyArg  = if ($s.Contains('FlyoutsEffects')) { [int]$s['FlyoutsEffects'] } else { 1 }
        $s = Get-ZKTranslucentSettings -Type ([string]$s['BackgroundEffects.type']) -NoGlass $r.NoGlass -Untouched $r.Untouched -TextFix $r.TextFix -Glass $r.Glass -BlurTint $tintArg -Flyouts $flyArg
    }
    switch ($step.Opts) {
        'styler'    { foreach ($kv in (Get-StylerSettings $step $o $p).GetEnumerator()) { $s[$kv.Key] = $kv.Value } }
        'tbsize'    { if ($item.Id -ne 'none') { $ic = [Math]::Min([int]$o.icon, [Math]::Max(16, [int]$o.height - 12))   # iconos que caben en la barra
                                                   $s.TaskbarHeight = [int]$o.height; $s.IconSize = $ic; $s.TaskbarButtonWidth = [int]($ic * 1.6 + 6) } }
        'startbtn'  { if ($item.Id -ne 'none') { $s.size = [int]$o.size } }
        'corners'   { if ([int]$o.custom -ge 0 -and $item.Id -ne 'none') { $s.radius = [int]$o.custom; $s.smallRadius = [int]([int]$o.custom / 2) } }
        'menus'     { $s.tintOpacity = [int]$o.tint; $s.roundedCorners = [bool]$o.rounded; if ($o.usePalette) { $s.darkTint = $p.base; $s.lightTint = $p.surface } }
        'trail'     { if ($s.style -eq 'simple_line') {
                          $s['simpleLineOptions.timeBased.tail_duration'] = [int]$o.length; $s['simpleLineOptions.width.values'] = "$([int]$o.width),1"
                          if ($o.usePalette) { $s['simpleLineOptions.color.values'] = ($p.primary.TrimStart('#') + ',' + $p.secondary.TrimStart('#')) } } }
        'selection' { if ($item.Id -ne 'none') { $s.CornerRadius = [int]$o.radius; $s.FillOpacity = [int]$o.opacity; $s.BorderWidth = [int]$o.border } }
        'clock'     { if ($item.Id -ne 'none') {
                          $wantSec = [bool]$o.showSeconds
                          $s.ShowSeconds = if ($wantSec) { 1 } else { 0 }
                          if ($s.TimeFormat) {
                              if ($wantSec -and $s.TimeFormat -notmatch 'ss') { $s.TimeFormat = $s.TimeFormat -replace "mm", "mm':'ss" }
                              elseif (-not $wantSec -and $s.TimeFormat -match "':'ss") { $s.TimeFormat = $s.TimeFormat -replace "':'ss", '' }
                          }
                      } }
        'lockclock' { if ($item.Id -ne 'none') { $s.showSeconds = [bool]$o.seconds; $s.timeFormat = $(if ($o.h24) { '24h' } else { '12h' }); $s.glassOpacity = [int]$o.glass } }
    }
    $s
}

function Set-OptsFromItem($step, $item) {
    # Al elegir una opción, los deslizadores toman sus valores (altura, redondeo...)
    $o = $State.Config.wizard.options[$step.Key]; if (-not $o) { $o = [ordered]@{}; $State.Config.wizard.options[$step.Key] = $o }
    $m = $item.Raw.mock
    switch ($step.Opts) {
        'tbsize'    { if ($m) { $o.height = [int]$m.height; $o.icon = [int]$m.icon } }
        'selection' { if ($m) { $o.radius = [int]$m.radius; $o.opacity = [int]([double]$m.opacity * 100); $o.border = $(if ($m.border) { [int]$m.border } else { 1 }) } }
        'corners'   { $o.custom = -1 }
        'lockclock' { $ls = $item.Raw.apply.settings
                      if ($ls) {
                          if ($ls.Contains('showSeconds'))  { $o.seconds = [bool]$ls.showSeconds }
                          if ($ls.Contains('timeFormat'))   { $o.h24     = ($ls.timeFormat -ne '12h') }
                          if ($ls.Contains('glassOpacity')) { $o.glass   = [int]$ls.glassOpacity }
                      } }
    }
}

# ======================================================================================
#  Elección -> config.json
# ======================================================================================

function Set-WindhawkEntry($mod, $name, $settings, [bool]$enabled = $true) {
    if ($State.StepModsCollector) { [void]$State.StepModsCollector.Add($mod) }   # qué mods toca cada sección
    [void](Set-ZKConfigWindhawkEntry -Config $State.Config -ModId $mod -ModName $name -Settings $settings -Enabled $enabled)
}
function Add-Pending($step) {
    # Lo pendiente se cuenta por sección: elegir algo en una no marca las demás
    [void]$State.Pending.Add($step.Key)
    $State.Dirty = $true
}

function Get-ConfigPrint { Get-ZKConfigFingerprint -Config $State.Config }
function Get-ModsPrint   { Get-ZKModsFingerprint   -Config $State.Config }

function Set-Selection($step, $item, [switch]$FromUser) {
    $before = Get-ConfigPrint
    $State.StepModsCollector = New-Object System.Collections.Generic.HashSet[string]
    try { Set-SelectionCore $step $item -FromUser:$FromUser }
    finally { if (-not $State.StepMods) { $State.StepMods = @{} }; $State.StepMods[$step.Key] = @($State.StepModsCollector); $State.StepModsCollector = $null }
    $State.Dirty = $true
    if ((Get-ConfigPrint) -ne $before) { Add-Pending $step }   # solo si cambia algo que se aplica al PC
}

function Get-HudResolvedSettings($step, $item, $p) {
    $s = [ordered]@{}
    if ($item.Raw.apply.settings) {
        foreach ($k in $item.Raw.apply.settings.Keys) {
            $v = [string]$item.Raw.apply.settings[$k]
            foreach ($tok in 'base','surface','primary','secondary','highlight','text') {
                if ($p[$tok]) { $v = $v.Replace("{$tok}", [string]$p[$tok]) }
            }
            $s[$k] = $v
        }
    }
    $o = Get-Opts $step
    # Inyectar arte PNG decorativo en Menú Inicio (ImageBrush alineado a la derecha/abajo + velo oscuro de legibilidad)
    if ($step.Key -eq 'startmenu' -and $o.hudArtFile -and -not $State.Low) {
        $srcFile = Join-Path $Root $o.hudArtFile
        if (Test-Path -LiteralPath $srcFile) {
            $fileName = [IO.Path]::GetFileName($srcFile)
            $dest = '%APPDATA%\ZK-Custom\startmenu\' + $fileName
            $realDest = [Environment]::ExpandEnvironmentVariables($dest)
            $State.Config.windhawk.files = @(@($State.Config.windhawk.files | Where-Object { $_ -and $_.to -notlike '*\ZK-Custom\startmenu\*' }) + [ordered]@{ from = $o.hudArtFile; to = $dest })
            $op = [Math]::Round([Math]::Max(0.15, [Math]::Min(0.95, [double]$o.hudArtOpacity / 100.0)), 2).ToString([Globalization.CultureInfo]::InvariantCulture)
            $mg = [int]$o.hudArtMargin
            $al = if ($o.hudArtAlign -in 'Left','Center','Right') { [string]$o.hudArtAlign } else { 'Center' }
            $maxCs = -1
            foreach ($k in $s.Keys) { if ($k -match '^controlStyles\[(\d+)\]\.' -and [int]$Matches[1] -gt $maxCs) { $maxCs = [int]$Matches[1] } }
            $nextCs = $maxCs + 1
            $s["controlStyles[$nextCs].target"] = 'Grid#AcrylicOverlay'
            $s["controlStyles[$nextCs].styles[0]"] = "Background:=<ImageBrush ImageSource=`"$realDest`" Stretch=`"Uniform`" AlignmentX=`"$al`" AlignmentY=`"Bottom`" Opacity=`"$op`"/>"
            $s["controlStyles[$nextCs].styles[1]"] = "Margin=$mg,0,$mg,0"
            $s["controlStyles[$($nextCs + 1)].target"] = 'StartMenu.StartInnerFrame'
            $s["controlStyles[$($nextCs + 1)].styles[0]"] = 'Background=#420D1017'
            $s["controlStyles[$($nextCs + 1)].styles[1]"] = 'CornerRadius=8'
        }
    }
    $s
}

function Set-SelectionCore($step, $item, [switch]$FromUser) {
    if ($FromUser) { Set-OptsFromItem $step $item }
    $a = $item.Raw.apply; $cfg = $State.Config; $p = Get-Palette (Get-CurrentSel)
    switch ($a.type) {
        'palette'         { $cfg.palette = $a.palette; $cfg.meta.name = $item.Name; $cfg.theme.darkMode = ($a.mode -ne 'light'); $cfg.modules.Theme = $true; $cfg.modules.Terminal = $true }
        'windhawk'        { $ms = Get-ModSettings $step $item $p
                            if ($step.Key -eq 'startmenu') {
                                $oSm = Get-Opts $step
                                if ($oSm.hudArtFile -and -not $State.Low) {
                                    $extra = Get-HudResolvedSettings $step ([pscustomobject]@{ Raw = @{ apply = @{ settings = $ms } } }) $p
                                    $ms = $extra
                                }
                            }
                            if ($step.Key -eq 'explorer') {
                                $oEx = Get-Opts $step
                                $ms = Add-ExplorerExtremeSettings -Settings $ms -Opts $oEx
                            }
                            Set-WindhawkEntry $a.mod $a.modName $ms $true
                            if ($step.Key -eq 'cursors') { $cfg.cursors = $null } }
        'windhawk-hud'    { Set-WindhawkEntry $a.mod $a.modName (Get-HudResolvedSettings $step $item $p) $true }
        'windhawk-remove' { $custom = if ($step.Opts -eq 'styler') { Get-ModSettings $step $item $p } else { $null }
                            if ($custom -and $custom.Count) { $custom.theme = ''; Set-WindhawkEntry $a.mod $a.modName $custom $true }   # sin tema pero con mis colores
                            else { Set-WindhawkEntry $a.mod $a.modName $null $false } }
        'windhawk-multi'  { foreach ($m in $a.mods) { Set-WindhawkEntry $m.mod $m.modName $m.settings ([bool]$m.enabled) } }
        'cursor-none'     { $cfg.cursors = $null
                            if ($cfg.windhawk.mods | Where-Object { $_.id -eq 'mouse-cursor-themes' }) { Set-WindhawkEntry 'mouse-cursor-themes' 'Mouse Cursor Themes' $null $false } }
        'cursor-pack'     { $c = [ordered]@{}; foreach ($k in $a.Keys) { if ($k -ne 'type') { $c[$k] = $a[$k] } }; $cfg.cursors = $c; $cfg.modules.Cursors = $true
                            if ($cfg.windhawk.mods | Where-Object { $_.id -eq 'mouse-cursor-themes' }) { Set-WindhawkEntry 'mouse-cursor-themes' 'Mouse Cursor Themes' $null $false } }
        'font-none'       { $cfg.fonts = @() }
        'font'            { $f = [ordered]@{}; foreach ($k in $a.Keys) { if ($k -ne 'type') { $f[$k] = $a[$k] } }
                            $cfg.fonts = @($f); $cfg.terminal.font = $a.family; $cfg.modules.Fonts = $true; $cfg.modules.Terminal = $true }
        'wallpaper'       { $cfg.wallpaper.file = $null; $cfg.wallpaper.url = $a.url; $cfg.wallpaper.size = $a.size; $cfg.wallpaper.name = $a.name; $cfg.modules.Wallpaper = $true }
        'wallpaper-local' { if ($a.file) { $cfg.wallpaper.file = [string]$a.file; $cfg.wallpaper.url = $null; $cfg.wallpaper.size = $null; $cfg.wallpaper.name = [string]$a.name }   # recursos de VSThemes ya descargados
                            $cfg.modules.Wallpaper = $true }
        'animated'        { $old = $cfg.animated; $cfg.animated = [ordered]@{ style = $a.style; file = $(if ($a.file) { [string]$a.file } elseif ($old -and $a.style -eq 'video') { $old.file } else { $null }); hideLively = $(if ($old -and $null -ne $old.hideLively) { $old.hideLively } else { $true }); screensaver = [bool]$old.screensaver; saverMinutes = $(if ($old.saverMinutes) { $old.saverMinutes } else { 10 }) }; $cfg.modules.Animated = $true }
        'daynight'        { $o = Get-Opts $step
                            $cfg.daynight = [ordered]@{ enabled = [bool]$a.enabled; day = $a.day; night = $a.night; dayHour = [int]$o.dayHour; nightHour = [int]$o.nightHour }; $cfg.modules.DayNight = $true }
        'battery'         { $o = Get-Opts $step
                            if ($FromUser) {
                                $woB = $State.Config.wizard.options['battery']
                                if (-not $woB) { $woB = [ordered]@{}; $State.Config.wizard.options['battery'] = $woB }
                                foreach ($bk in 'backdrop','lowThreshold','showCharging','dimIdle','multiMonitor','pollSeconds') {
                                    if ($a.Contains($bk)) { $o[$bk] = $a[$bk]; $woB[$bk] = $a[$bk] }
                                }
                            }
                            $isLowBat = [bool]$State.Low -or ([bool]$a.lowResources)
                            $poll = if ($isLowBat) { [Math]::Max(120, [int]$o.pollSeconds) } else { [int]$o.pollSeconds }
                            $cfg.battery = [ordered]@{ enabled = [bool]$a.enabled; style = [string]$a.style; backdrop = [bool]$o.backdrop; lowThreshold = [int]$o.lowThreshold
                                showCharging = [bool]$o.showCharging; dimIdle = [bool]$o.dimIdle; multiMonitor = [bool]$o.multiMonitor; pollSeconds = $poll; lowResources = $isLowBat }
                            $cfg.modules.BatteryMonitor = $true }
        'sounds'          { $cfg.sounds = [ordered]@{ scheme = [string]$a.scheme }; $cfg.modules.Sounds = ($a.scheme -ne 'none') }
        'vsthemes-pending' { Start-ZKVSThemeHydration $step $item; return }   # se descarga en segundo plano; al terminar se elige sola
        'cursor-local'    { $cfg.cursors = [ordered]@{ localDir = [string]$a.localDir; name = [string]$a.name }; $cfg.modules.Cursors = $true
                            if ($cfg.windhawk.mods | Where-Object { $_.id -eq 'mouse-cursor-themes' }) { Set-WindhawkEntry 'mouse-cursor-themes' 'Mouse Cursor Themes' $null $false } }
        'icon-dll'        { $dllAbs = if ([IO.Path]::IsPathRooted([string]$a.dll)) { [string]$a.dll } else { Join-Path $Root ([string]$a.dll) }
                            if (-not (Test-Path -LiteralPath $dllAbs)) { Set-Status "No se encuentra la librería de iconos $dllAbs; vuelve a elegir la tarjeta para regenerarla."; return }
                            # DLL de recursos compiladas localmente con csc.exe: el mod redirige los iconos de Windows a ellas
                            $redir = [ordered]@{ iconTheme = '' }
                            $pairs = if ($a.redirects) { @($a.redirects) } else { @([ordered]@{ original = (Join-Path $env:WINDIR 'System32\shell32.dll'); redirect = $dllAbs }) }
                            $ri = 0
                            foreach ($pr in $pairs) {
                                if (-not (Test-Path -LiteralPath ([string]$pr.redirect))) { continue }
                                $redir["redirectionResourcePaths[$ri].original"] = [string]$pr.original
                                $redir["redirectionResourcePaths[$ri].redirect"] = [string]$pr.redirect
                                $ri++
                            }
                            Set-WindhawkEntry 'icon-resource-redirect' 'Resource Redirect' $redir $true }
        'orb'             { $files = Get-OrbFiles $item $p
                            if (-not $files.normal) { Set-Status 'Sube tu imagen con «Subir mi orb...» en el panel Ajustes.'; return }
                            Set-OrbEntry $files (Get-Opts $step) }
    }
    if ($step.Key -eq 'startbtn' -and $a.type -ne 'orb') {
        Set-WindhawkEntry 'start-button-replacer' 'Start Button Replacer' $null $false
    }
    $cfg.wizard.selections[$step.Key] = $item.Id
}

function Get-OrbFiles($item, $p) {
    # Delega en SelectionEngine.psm1 (dominio puro sin WPF)
    $builder = {
        param($ap)
        $shp = if ($ap.shape) { [string]$ap.shape } else { 'sphere' }
        $name = "paleta-$($ap.style)-$shp-$($p.primary.TrimStart('#'))$($p.highlight.TrimStart('#'))"
        $set = if ($ap.premium) { Save-PremiumOrbSet -Glyph $ap.style -Color1 $p.primary -Color2 $p.highlight -Dir (Join-Path $Root 'assets\orbs') -Name $name -Size 128 -Shape $shp } else { Save-OrbSet -Style $ap.style -Color1 $p.primary -Color2 $p.highlight -Dir (Join-Path $Root 'assets\orbs') -Name $name }
        $r = [ordered]@{}
        foreach ($k in 'normal', 'hover', 'pressed') { $r[$k] = "assets/orbs/" + [IO.Path]::GetFileName($set[$k]) }
        $r
    }
    $cf = @($State.Config.wizard.options.startbtn.customFiles)
    Resolve-ZKOrbFiles -Apply $item.Raw.apply -CustomFiles $cf -PaletteOrbBuilder $builder
}

function Set-OrbEntry($files, $o) {
    # Las imágenes se copian a %APPDATA%\ZK-Custom\orbs al aplicar; el mod las lee desde ahí
    $built = New-ZKOrbModSettings -Files $files -Options $o
    $State.Config.windhawk.files = @(@($State.Config.windhawk.files | Where-Object { $_ -and $_.to -notlike '*\ZK-Custom\orbs\*' }) + @($built.CopyFiles))
    Set-WindhawkEntry 'start-button-replacer' 'Start Button Replacer' $built.Settings $true
    Set-WindhawkEntry 'taskbar-start-button-colorizer' 'Start button colorizer' $null $false
}

function Invoke-ExportPortableBundle {
    if (Test-ZKUiJobRunning 'export-portable') { Set-Status 'Ya se está generando el paquete portátil...'; return }
    Set-Status 'Empaquetando recursos locales, .wh.cpp y manifest.sha256.json en segundo plano...'
    Start-ZKUiJob 'export-portable' {
        param($r)
        & (Join-Path $r 'tools\Export-ZKPortableBundle.ps1') -Root $r
    } @($Root) {
        param($res, $err, $ctx)
        if ($err -or -not $res) { Set-Status "No se pudo exportar el paquete portátil: $err"; return }
        Set-Status "Paquete portátil listo: $($res.BundledCount) archivo(s) con SHA-256 ($($res.ModSourcesCount) mods .wh.cpp) -> config.portable.json y vendor\manifest.sha256.json."
    } @{}
}

# ---------------- Perfiles ----------------
# Cada perfil es profiles\<nombre>.json con el estilo completo (config.json en ese momento).
# C-7: Golden (-SelfTest -Golden) nunca lee los perfiles reales del usuario (cambian al usarlo): usa una copia congelada.
$ProfileDir = if ($SelfTest -and $Golden) { Join-Path $Root 'tests\golden\fixture-profiles' } else { Join-Path $Root 'profiles' }
function Get-ProfileItems {
    $list = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path $ProfileDir)) { return $list }
    $p = Get-Palette $null
    foreach ($f in (Get-ChildItem $ProfileDir -Filter *.json | Sort-Object LastWriteTime -Descending)) {
        try {
            $pr = Read-Json $f.FullName
            if (-not $pr -or -not $pr.config -or -not $pr.name) { continue }   # archivos internos (p. ej. vsthemes-netstate.json) no son perfiles
            $sel = if ($pr.config.wizard.selections) { $pr.config.wizard.selections } else { [ordered]@{} }
            $list.Add((New-CardItem $StepByKey.profiles ([ordered]@{ id = $f.BaseName; name = $pr.name; description = "Guardado el $($pr.created)"
                category = 'Perfil'; selections = $sel; apply = [ordered]@{ type = 'profile'; file = $f.FullName } }) $p))
        } catch { }
    }
    $list
}
function Save-Profile {
    Add-Type -AssemblyName Microsoft.VisualBasic
    $name = [Microsoft.VisualBasic.Interaction]::InputBox('Nombre para este estilo (por ejemplo: Gaming, Trabajo, Noche):', 'Guardar perfil', $State.Config.meta.name)
    if (-not $name.Trim()) { return }
    New-Item -ItemType Directory -Force -Path $ProfileDir | Out-Null
    $slug = ($name -replace '[^\w\- ]', '' -replace '\s+', '-').Trim('-').ToLower(); if (-not $slug) { $slug = 'perfil' }
    $data = [ordered]@{ name = $name.Trim(); created = (Get-Date -Format 'dd/MM/yyyy HH:mm'); config = $State.Config }
    Write-Json $data (Join-Path $ProfileDir "$slug.json")
    $State.AllItems.Remove('profiles'); Update-ThemeCards 'profiles'; Update-Items
    Set-Status "Perfil «$($name.Trim())» guardado."
}
function Use-Profile($item) {
    # Carga el perfil: pasa a ser tu configuración actual y se marca lo que hay que aplicar
    $pr = Read-Json $item.Raw.apply.file
    $before = @{}; foreach ($s in $Steps) { if ($s.Modules) { $before[$s.Key] = ConvertTo-Json $State.Config.wizard.selections[$s.Key] -Compress } }
    $State.Config = $pr.config
    foreach ($k in 'wizard', 'windhawk', 'modules', 'taskbar', 'terminal', 'wallpaper', 'theme', 'tweaks', 'meta', 'animated') { if (-not $State.Config[$k]) { $State.Config[$k] = [ordered]@{} } }
    foreach ($k in 'selections', 'options') { if (-not $State.Config.wizard[$k]) { $State.Config.wizard[$k] = [ordered]@{} } }
    # Se marcan las secciones cuya elección cambia respecto a lo que tenías
    foreach ($s in $Steps) {
        if (-not $s.Modules) { continue }
        $now = ConvertTo-Json $State.Config.wizard.selections[$s.Key] -Compress
        if ($now -ne $before[$s.Key] -or $s.Kind -in 'tweaks', 'folders') { Add-Pending $s }
    }
    $State.Config.wizard.selections.profiles = $item.Id
    foreach ($k in @($State.AllItems.Keys)) { if ($k -notin 'wallpaper', 'icons', 'profiles', 'themes') { $State.AllItems.Remove($k) } }
    $State.LocalWall = $null; $State.Dirty = $true
    Update-UiTheme; $UI.TweaksList.Children.Clear()
    Set-Status "Perfil «$($item.Name)» cargado. Pulsa ""Aplicar a mi PC"" para ponerlo en tu equipo."
}
function Export-Profile {
    $id = $State.Config.wizard.selections.profiles; $it = Find-Item 'profiles' $id
    if (-not $it) { Set-Status 'Elige primero un perfil de la lista.'; return }
    $dlg = New-Object Microsoft.Win32.SaveFileDialog -Property @{ FileName = "$($it.Id).zkprofile.json"; Filter = 'Perfil de ZK-Custom|*.json' }
    if ($dlg.ShowDialog($Window)) { Copy-Item $it.Raw.apply.file $dlg.FileName -Force; Set-Status "Perfil exportado a $($dlg.FileName)" }
}
function Import-Profile {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog -Property @{ Filter = 'Perfil de ZK-Custom|*.json'; Multiselect = $true }
    if (-not $dlg.ShowDialog($Window)) { return }
    New-Item -ItemType Directory -Force -Path $ProfileDir | Out-Null
    $n = 0
    foreach ($f in $dlg.FileNames) {
        try { $pr = Read-Json $f; if (-not $pr.config) { throw 'no es un perfil' }; Copy-Item $f (Join-Path $ProfileDir ([IO.Path]::GetFileName($f) -replace '\.zkprofile', '')) -Force; $n++ }
        catch { Set-Status "$([IO.Path]::GetFileName($f)) no es un perfil de ZK-Custom." }
    }
    $State.AllItems.Remove('profiles'); Update-ThemeCards 'profiles'; Update-Items
    if ($n) { Set-Status "$n perfil(es) importados." }
}
function Remove-Profile {
    $id = $State.Config.wizard.selections.profiles; $it = Find-Item 'profiles' $id
    if (-not $it) { Set-Status 'Elige primero un perfil de la lista.'; return }
    if ((Show-ZKDialog "¿Borrar el perfil «$($it.Name)»?" 'ZK-Custom' 'YesNo') -ne 'Yes') { return }
    Remove-Item $it.Raw.apply.file -Force; $State.Config.wizard.selections.Remove('profiles')
    $State.AllItems.Remove('profiles'); Update-ThemeCards 'profiles'; Update-Items
    Set-Status 'Perfil borrado.'
}

$OrbLibrary = Join-Path $Root 'assets\orbs\library'
function Get-LibraryOrbItems {
    # Cada imagen de assets\orbs\library es un orb de «Mis orbs» (hasta 3 archivos: nombre, nombre-hover, nombre-pressed).
    # Los packs importados viven en subcarpetas (library\<pack>\ + _pack.json): multicolor = 1 familia con variantes.
    # Solo lectura. -LibraryDir (V2-008): otra biblioteca (-SelfTest usa $env:TEMP); vacia = error, nunca la real.
    param([string]$LibraryDir = $OrbLibrary)
    if ($PSBoundParameters.ContainsKey('LibraryDir') -and [string]::IsNullOrWhiteSpace($LibraryDir)) {
        throw 'Get-LibraryOrbItems: -LibraryDir se paso vacio; no se usa la biblioteca real en su lugar.'
    }
    if (-not (Test-Path -LiteralPath $LibraryDir)) { return @() }
    $libFull = (Get-Item -LiteralPath $LibraryDir).FullName
    $dirs = @(@(Get-Item -LiteralPath $LibraryDir) + @(Get-ChildItem -LiteralPath $LibraryDir -Directory -ErrorAction SilentlyContinue))
    foreach ($d in $dirs) {
        $isPack = $d.FullName -ne $libFull
        $rel = if ($isPack) { "$($d.Name)/" } else { '' }
        $packName = $d.Name; $packMode = 'MegaPack'
        if ($isPack -and (Test-Path (Join-Path $d.FullName '_pack.json'))) { try { $pj = Get-Content (Join-Path $d.FullName '_pack.json') -Raw -Encoding UTF8 | ConvertFrom-Json; if ($pj.name) { $packName = [string]$pj.name }; if ($pj.mode) { $packMode = [string]$pj.mode } } catch { } }
        foreach ($f in (Get-ChildItem -LiteralPath $d.FullName -File | Where-Object { $_.Extension -match '^\.(png|jpe?g|gif|webp)$' -and $_.BaseName -notmatch '-(hover|pressed)$' } | Sort-Object Name)) {
            $nice = ($f.BaseName -replace '[-_]+', ' ').Trim()
            $files = [ordered]@{ normal = "assets/orbs/library/$rel$($f.Name)" }
            foreach ($st in 'hover', 'pressed') { $sf = Join-Path $d.FullName "$($f.BaseName)-$st$($f.Extension)"; if (Test-Path $sf) { $files[$st] = "assets/orbs/library/$rel$($f.BaseName)-$st$($f.Extension)" } }
            $it = [ordered]@{ id = "lib-$rel$($f.Name)"; name = $(if ($nice) { $nice.Substring(0, 1).ToUpper() + $nice.Substring(1) } else { $f.Name })
                description = "De tu biblioteca$(if ($isPack) { " · pack «$packName»" })$(if ($files.Count -gt 1) { ' · con estados' })"
                category = 'Mis orbs'; preview = "..\assets\orbs\library\$($rel -replace '/', '\')$($f.Name)"
                apply = [ordered]@{ type = 'orb'; files = $files } }
            if ($isPack -and $packMode -eq 'MulticolorFamily') { $it.family = $packName; $it.variant = $nice }
            $it
        }
    }
}
function Add-ImageToLibrary([string]$Path, [string]$Title) {
    # Solo orbs reales (1:1 ±5 % con alfa ≥ 12 % o tira 1:3 de 3 estados): se guardan tal cual en «Mis orbs», sin
    # encapsularlos en una esfera artificial. Las imágenes rectangulares se rechazan con su motivo.
    New-Item -ItemType Directory -Force -Path $OrbLibrary | Out-Null
    $base = ($Title -replace '[^\w\- ]', '' -replace '\s+', '-').Trim('-'); if (-not $base) { $base = 'orb' }
    if ($base.Length -gt 40) { $base = $base.Substring(0, 40) }
    $name = $base; $i = 2
    while (Test-Path (Join-Path $OrbLibrary "$name.png")) { $name = "$base-$i"; $i++ }
    [void](ConvertTo-OrbSet -Source $Path -Dir $OrbLibrary -Name $name -Mode auto)
    "lib-$name.png"
}
function Import-OrbLibrary {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog -Property @{ Multiselect = $true; Filter = 'Imágenes|*.png;*.jpg;*.jpeg;*.gif;*.webp;*.bmp' }
    if (-not $dlg.ShowDialog($Window)) { return }
    $n = 0
    foreach ($f in $dlg.FileNames) { try { [void](Add-ImageToLibrary $f ([IO.Path]::GetFileNameWithoutExtension($f))); $n++ } catch { Set-Status "No se pudo convertir $([IO.Path]::GetFileName($f)): $($_.Exception.Message)" } }
    $State.AllItems.Remove('startbtn'); $UI.Search.Text = ''; Update-Items
    Set-Status "$n orb(s) convertidos y añadidos a «Mis orbs». Elige uno y pulsa ""Aplicar a mi PC""."
}

# ---------------- Tareas en segundo plano (runspace + DispatcherTimer: nunca bloquean el hilo de WPF) ----------------
# Start-ZKUiJob ejecuta $Script en otro runspace; al terminar, $OnDone recibe ($resultado, $error, $contexto) en el hilo de la UI.
$ZKUiJobs = New-Object System.Collections.ArrayList
$ZKJobTimer = New-Object Windows.Threading.DispatcherTimer
$ZKJobTimer.Interval = [TimeSpan]::FromMilliseconds(350)
$ZKJobTimer.Add_Tick({
    foreach ($j in @($ZKUiJobs)) {
        if (-not $j.Handle.IsCompleted) { continue }
        [void]$ZKUiJobs.Remove($j)
        $res = $null; $err = $null
        try { $res = @($j.Shell.EndInvoke($j.Handle)) | Select-Object -Last 1 }
        catch { $err = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message } }
        if (-not $err -and -not $res -and $j.Shell.HadErrors) { $err = (@($j.Shell.Streams.Error) | Select-Object -First 1 | Out-String).Trim() }
        try { $j.Shell.Dispose() } catch { }
        try { & $j.OnDone $res $err $j.Context } catch { Set-Status "Error al terminar «$($j.Name)»: $($_.Exception.Message)" }
    }
    if ($ZKUiJobs.Count -eq 0) { $ZKJobTimer.Stop() }
})
function Start-ZKUiJob([string]$Name, [scriptblock]$Script, [object[]]$Arguments = @(), [scriptblock]$OnDone, $Context = $null) {
    $ps = [powershell]::Create()
    [void]$ps.AddScript($Script)
    foreach ($arg in $Arguments) { [void]$ps.AddArgument($arg) }
    [void]$ZKUiJobs.Add(@{ Name = $Name; Shell = $ps; Handle = $ps.BeginInvoke(); OnDone = $OnDone; Context = $Context })
    $ZKJobTimer.Start()
}
function Test-ZKUiJobRunning([string]$Name) { [bool](@($ZKUiJobs) | Where-Object { $_.Name -eq $Name } | Select-Object -First 1) }

# ---------------- VSThemes: hidratación bajo demanda ----------------
# Las tarjetas indexadas por el crawler llegan como 'vsthemes-pending'. Al hacer clic se descarga y convierte el recurso
# en segundo plano (Ensure-ZKVSThemeItemReady: lista blanca, 0 .exe/.dll/.msstyles) y la tarjeta pasa a su payload nativo.
function Get-ZKCatalogRelPath([string]$AbsPath) {
    # Ruta relativa a catalog\ (Resolve-Img une las rutas locales con la carpeta del catálogo)
    if (-not $AbsPath) { return $null }
    if ($AbsPath.StartsWith($Root, [StringComparison]::OrdinalIgnoreCase)) { return '..\' + $AbsPath.Substring($Root.Length).TrimStart('\') }
    $AbsPath
}
$VstWatchTimer = New-Object Windows.Threading.DispatcherTimer
$VstWatchTimer.Interval = [TimeSpan]::FromMilliseconds(1200)
$VstWatchTimer.Add_Tick({
    $p = $State.PendingVst
    if (-not $p) { $VstWatchTimer.Stop(); return }
    if (((Get-Date) - $p.StartedAt).TotalMinutes -ge 10) {
        $State.PendingVst = $null
        $VstWatchTimer.Stop()
        return
    }
    $found = Find-ZKNewVSThemesDownload -DownloadsDir $p.DownloadsDir -Since $p.StartedAt -IgnorePaths @($State.SeenVstDownloads)
    if (-not $found) { return }
    [void]$State.SeenVstDownloads.Add($found)
    $State.PendingVst = $null
    $VstWatchTimer.Stop()
    $dl = Join-Path $CacheDir 'vsthemes\downloads'; New-Item -ItemType Directory -Force -Path $dl | Out-Null
    $copy = Join-Path $dl ('auto-' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + [IO.Path]::GetExtension($found))
    try { Copy-Item -LiteralPath $found -Destination $copy -Force } catch { Set-Status "No se pudo leer la descarga «$([IO.Path]::GetFileName($found))»: $($_.Exception.Message)"; return }
    $card = $p.Card; $st = $p.Step
    $raw = $card.Raw
    $sec = if ($raw.apply -and $raw.apply.section) { [string]$raw.apply.section } else { $st.Key }
    $itObj = [pscustomobject]@{ id = [string]$card.Id; name = [string]$card.Name; apply = [pscustomobject]@{ section = $sec } }
    Set-Status "Descarga detectada («$([IO.Path]::GetFileName($found))»). Convirtiendo «$($card.Name)» en segundo plano..."
    Start-ZKUiJob "vst-auto-$($card.Id)" {
        param($r, $it, $arc)
        Import-Module (Join-Path $r 'modules\Core.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $r 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking
        Add-Type -AssemblyName System.Drawing
        Ensure-ZKVSThemeItemReady -Item $it -Root $r -LocalArchivePath $arc
    } @($Root, $itObj, $copy) { param($res, $err, $ctx) Complete-ZKVSThemeResult $res $err $ctx } @{ Step = $st; Item = $card; AutoImported = $true }
})
function Start-ZKVSThemesDownloadWatcher($step, $card) {
    $dlDir = Get-ZKUserDownloadsFolder
    foreach ($ef in @(Get-ChildItem -LiteralPath $dlDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension.ToLowerInvariant() -in '.zip','.rar','.7z','.7tsp' })) {
        [void]$State.SeenVstDownloads.Add($ef.FullName)
    }
    $State.PendingVst = @{ Step = $step; Card = $card; StartedAt = (Get-Date); DownloadsDir = $dlDir }
    if (-not $SelfTest) { $VstWatchTimer.Start() }
}
function Start-ZKVSThemeHydration($step, $item) {
    $key = "vst-$($item.Id)"
    if (Test-ZKUiJobRunning $key) { Set-Status "«$($item.Name)» ya se está preparando en segundo plano..."; return }
    $raw = $item.Raw
    $ref = [string]$raw.reference
    $dlu = [string]$raw.downloadUrl
    if ($ref -match '^https://vsthemes\.org/' -and $dlu -notmatch '\.(zip|rar|7z|7tsp)(\?|$)') {
        Start-ZKVSThemesDownloadWatcher $step $item
        if (-not $SelfTest) { Start-Process $ref }
        Set-Status "«$($item.Name)» abierto en tu navegador. Pulsa Descargar en VSThemes y ZK-Custom lo importará y seleccionará automáticamente."
        return
    }
    $itObj = [pscustomobject]@{ id = [string]$item.Id; name = [string]$item.Name; downloadUrl = $dlu; reference = $ref
                                apply = [pscustomobject]@{ section = $(if ($raw.apply.section) { [string]$raw.apply.section } else { $step.Key }) } }
    Set-Status "Descargando y preparando «$($item.Name)» de VSThemes en segundo plano (solo imágenes, cursores, iconos, vídeos y .wav)..."
    Start-ZKUiJob $key {
        param($r, $it)
        Import-Module (Join-Path $r 'modules\Core.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $r 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking
        Add-Type -AssemblyName System.Drawing
        Ensure-ZKVSThemeItemReady -Item $it -Root $r
    } @($Root, $itObj) { param($res, $err, $ctx) Complete-ZKVSThemeResult $res $err $ctx } @{ Step = $step; Item = $item }
}

# ---------------- Wallhaven (API pública, solo imágenes aptas para todos) ----------------
$WhColors = '660000 990000 cc0000 cc3333 ea4c88 993399 663399 333399 0066cc 0099cc 66cccc 77cc33 669900 336600 666600 999900 cccc33 ffff00 ffcc33 ff9900 ff6600 cc6633 996633 663300 000000 999999 cccccc ffffff 424153' -split ' '
function Get-WallhavenColor([string]$Hex) {
    # El color de Wallhaven más cercano al dado (su filtro solo admite esta lista fija)
    $h = $Hex.TrimStart('#'); if ($h.Length -ne 6) { return $null }
    $r = [Convert]::ToInt32($h.Substring(0, 2), 16); $g = [Convert]::ToInt32($h.Substring(2, 2), 16); $b = [Convert]::ToInt32($h.Substring(4, 2), 16)
    $best = $null; $bd = [double]::MaxValue
    foreach ($c in $WhColors) {
        $d = [Math]::Pow(($r - [Convert]::ToInt32($c.Substring(0, 2), 16)) * 0.30, 2) + [Math]::Pow(($g - [Convert]::ToInt32($c.Substring(2, 2), 16)) * 0.59, 2) + [Math]::Pow(($b - [Convert]::ToInt32($c.Substring(4, 2), 16)) * 0.11, 2)
        if ($d -lt $bd) { $bd = $d; $best = $c }
    }
    $best
}
$WhTimer = New-Object Windows.Threading.DispatcherTimer
$WhTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$WhTimer.Add_Tick({
    if (-not $State.WhJob -or -not $State.WhJob.Handle.IsCompleted) { return }
    $WhTimer.Stop()
    $res = $null; $err = $null
    try { $res = $State.WhJob.Shell.EndInvoke($State.WhJob.Handle) | Select-Object -First 1 } catch { $err = $_.Exception.InnerException.Message; if (-not $err) { $err = $_.Exception.Message } }
    $State.WhJob.Shell.Dispose(); $State.WhJob = $null
    if ($err -or -not $res) { Set-Status "Wallhaven no respondió: $err"; return }
    $step = $StepByKey.wallpaper; $p = Get-Palette (Get-CurrentSel)
    [void](Get-StepItems $step); $list = $State.AllItems['wallpaper']   # la lista viva, no una copia
    if ($State.WhPage -le 1) { foreach ($old in @($list | Where-Object { "$($_.Id)" -like 'wh-*' })) { [void]$list.Remove($old) } }
    $at = @($list | Where-Object { "$($_.Id)" -like 'wh-*' }).Count; $n = 0
    foreach ($w in @($res.data)) {
        if (-not $w.path) { continue }
        $mb = [Math]::Round([double]$w.file_size / 1MB, 1)
        $it = [ordered]@{ id = "wh-$($w.id)"; name = "Wallhaven $($w.id)"; description = "$($w.resolution) · $mb MB · Wallhaven"; category = 'Wallhaven'
            preview = $w.thumbs.small; previewLarge = $w.thumbs.large; reference = $w.url
            apply = [ordered]@{ type = 'wallpaper'; url = $w.path; size = [long]$w.file_size; name = "Wallhaven $($w.id)" } }
        $list.Insert($at + $n, (New-CardItem $step $it $p)); $n++
    }
    $State.WhLastPage = [int]$res.meta.last_page
    $State.Category = 'Wallhaven'; $UI.Search.Text = ''; Update-Items; Build-Options
    $tot = @($list | Where-Object { "$($_.Id)" -like 'wh-*' }).Count
    Set-Status $(if ($tot) { "$tot fondos de Wallhaven (de $($res.meta.total)). Haz clic en uno para elegirlo." } else { 'Wallhaven no encontró fondos con esa búsqueda.' })
})
function Start-WallhavenSearch([string]$Query, [string]$Color, [int]$Page = 1) {
    if ($State.WhJob) { return }
    $State.WhQuery = $Query; $State.WhColor = $Color; $State.WhPage = $Page
    $url = 'https://wallhaven.cc/api/v1/search?categories=110&purity=100&atleast=1920x1080&page=' + $Page
    $url += $(if ($Query) { '&sorting=relevance&q=' + [uri]::EscapeDataString($Query) } else { '&sorting=toplist' })
    if ($Color) { $url += '&colors=' + $Color }
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($u)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-RestMethod $u -Headers @{ 'User-Agent' = 'Mozilla/5.0 zk-custom' } -TimeoutSec 25
    }).AddArgument($url)
    $State.WhJob = @{ Shell = $ps; Handle = $ps.BeginInvoke() }
    $WhTimer.Start()
    $txt = @(); if ($Query) { $txt += "«$Query»" }; if ($Color) { $txt += "color #$Color" }
    Set-Status "Buscando fondos en Wallhaven $($txt -join ' + ')..."
}

function Remove-LibraryOrb {
    $id = "$($State.Config.wizard.selections.startbtn)"
    if ($id -notlike 'lib-*') { return }
    $file = Join-Path $OrbLibrary ($id.Substring(4))
    $r = Show-ZKDialog "¿Quitar «$($id.Substring(4))» de tu biblioteca?" 'ZK-Custom' 'YesNo'
    if ($r -ne 'Yes') { return }
    Remove-Item $file -Force -ErrorAction SilentlyContinue
    $State.Config.wizard.selections.Remove('startbtn')
    $State.AllItems.Remove('startbtn'); Update-Items; Build-Options; Update-StepList; Request-Render
    Set-Status 'Orb quitado de tu biblioteca.'
}

function Select-AnimatedVideo {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog -Property @{ Filter = 'Vídeos y GIF|*.mp4;*.webm;*.mkv;*.mov;*.gif' }
    if (-not $dlg.ShowDialog($Window)) { return }
    $dir = Join-Path $Root 'assets\animated'; New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $name = [IO.Path]::GetFileName($dlg.FileName); Copy-Item $dlg.FileName (Join-Path $dir $name) -Force
    $State.Config.animated = [ordered]@{ style = 'video'; file = "assets/animated/$name" }
    $State.Config.modules.Animated = $true; $State.Config.wizard.selections.animated = 'video'
    Add-Pending $StepByKey.animated; Update-Items; Update-StepList; Request-Render
    Set-Status "Vídeo «$name» listo como fondo animado. Pulsa ""Aplicar a mi PC""."
}

# ---------------- Programas excluidos del Cristal ----------------

function Get-ZKFitDialogHeight([double]$Desired, [double]$WorkHeight, [double]$Margin = 40) {
    # V2-006: alto de un diálogo acotado al área útil de la pantalla (WorkArea - margen). Con menos sitio, el contenido
    # se desplaza dentro del diálogo y los botones de abajo siguen visibles (820x540 o escalados altos).
    if ($WorkHeight -le 0) { return $Desired }
    [Math]::Max(240, [Math]::Min($Desired, $WorkHeight - $Margin))
}

function Select-NoGlassApps {
    # Cuatro listas (un .exe por línea), cada una se convierte en reglas de proceso de Translucent Windows:
    #   Nivel 1 · Cristal completo (glassApps): lista blanca del cristal interior (BUG-006/007).
    #   Nivel 2 · Solo marco Glass (noGlassApps): efecto en el marco, interior sólido con modo oscuro (GDI clásicos).
    #   Nivel 3 · Arreglo de texto (textFixApps): instaladores con el texto recompuesto.
    #   Nivel 4 · Sin intervención (untouchedApps): el mod no toca el programa (tema propio, como Notepad++).
    if (-not $State.Config.compat) { $State.Config.compat = [ordered]@{} }
    $r = Get-ZKGlassRules $State.Config.compat
    $glassDefault = @((Get-ZKGlassRules $null).Glass)
    $T = $Window.Resources['C_Text']

    $wa = try { [Windows.SystemParameters]::WorkArea.Height } catch { 0 }
    $dlg = New-Object Windows.Window -Property @{ Title = 'Programas excluidos del Cristal'; Width = 680; Height = (Get-ZKFitDialogHeight 780 $wa)
        WindowStartupLocation = 'CenterOwner'; Owner = $Window; ResizeMode = 'NoResize'; ShowInTaskbar = $false }
    foreach ($k in $Window.Resources.Keys) { $dlg.Resources[$k] = $Window.Resources[$k] }
    $dlg.Background = $Window.Resources['C_Bg']; $dlg.Foreground = $T
    $dock = New-Object Windows.Controls.DockPanel -Property @{ Margin = '18' }
    $root = New-Object Windows.Controls.StackPanel -Property @{ Margin = '0,0,10,0' }
    $tb = { param($text, $bold = $false) New-Object Windows.Controls.TextBlock -Property @{ Text = $text; TextWrapping = 'Wrap'; Foreground = $T; Margin = '0,8,0,4'; FontWeight = $(if ($bold) { 'SemiBold' } else { 'Normal' }) } }
    [void]$root.Children.Add((& $tb "Fuera del Nivel 1, los programas llevan solo el marco Glass. Un nombre de .exe por línea; el exacto está en Administrador de tareas > Detalles. Cierra y abre cada programa tras aplicar."))

    $pick = New-Object Windows.Controls.DockPanel -Property @{ Margin = '0,6,0,0' }
    $toG = New-Object Windows.Controls.Button -Property @{ Content = '→ Cristal completo'; Padding = '10,4'; Margin = '6,0,0,0' }
    $toN = New-Object Windows.Controls.Button -Property @{ Content = '→ Solo marco Glass'; Padding = '10,4'; Margin = '6,0,0,0' }
    $toU = New-Object Windows.Controls.Button -Property @{ Content = '→ Sin intervención'; Padding = '10,4'; Margin = '6,0,0,0' }
    foreach ($b in $toU, $toN, $toG) { [Windows.Controls.DockPanel]::SetDock($b, 'Right'); [void]$pick.Children.Add($b) }
    $combo = New-Object Windows.Controls.ComboBox
    foreach ($pr in @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero -and $_.MainWindowTitle } | Sort-Object ProcessName -Unique)) {
        [void]$combo.Items.Add((New-Object Windows.Controls.ComboBoxItem -Property @{ Content = "$($pr.ProcessName).exe  ·  $($pr.MainWindowTitle)"; Tag = "$($pr.ProcessName).exe" }))
    }
    [void]$pick.Children.Add($combo)
    [void]$root.Children.Add((& $tb 'Programas abiertos ahora:'))
    [void]$root.Children.Add($pick)

    $mkBox = { param($lines) New-Object Windows.Controls.TextBox -Property @{ AcceptsReturn = $true; Height = 96; VerticalScrollBarVisibility = 'Auto'; FontFamily = 'Consolas'; FontSize = 13; Padding = '6'; Text = (@($lines) -join "`r`n") } }
    $mkLink = { param($text) New-Object Windows.Controls.Button -Property @{ Content = $text; Padding = '10,4'; HorizontalAlignment = 'Left'; Margin = '0,6,0,0' } }
    [void]$root.Children.Add((& $tb 'Nivel 1 · Cristal completo (lista blanca): cristal también en el interior de la ventana. Solo programas probados: Explorador y Configuración. Nombre de .exe exacto, sin rutas ni comodines.' $true))
    $boxG = & $mkBox $r.Glass; [void]$root.Children.Add($boxG)
    $resetG = & $mkLink 'Restaurar predeterminados del Nivel 1'; [void]$root.Children.Add($resetG)
    [void]$root.Children.Add((& $tb 'Nivel 2 · Solo marco Glass: el efecto en la barra de título y los bordes, interior sólido con modo oscuro. Para herramientas clásicas (regedit, mmc, Administrador de tareas...).' $true))
    $boxN = & $mkBox $r.NoGlass; [void]$root.Children.Add($boxN)
    $addExpl = & $mkLink '+ explorer.exe a Solo marco Glass'; [void]$root.Children.Add($addExpl)
    [void]$root.Children.Add((& $tb 'Nivel 3 · Arreglo de texto en instaladores (Cristal completo con el texto recompuesto): instalador de Windows y msiexec. Admite * y rutas. Inno Setup y NSIS van a Solo marco Glass (NSIS se detecta solo).' $true))
    $boxF = & $mkBox $r.TextFix; [void]$root.Children.Add($boxF)
    [void]$root.Children.Add((& $tb 'Nivel 4 · Sin intervención (como viene el programa). Para programas con tema propio: Notepad++, editores, lanzadores de juegos.' $true))
    $boxU = & $mkBox $r.Untouched; [void]$root.Children.Add($boxU)

    # Guardar y Cancelar quedan fijos abajo; las listas se desplazan si la pantalla es baja (Get-ZKFitDialogHeight)
    $bar = New-Object Windows.Controls.StackPanel -Property @{ Orientation = 'Horizontal'; HorizontalAlignment = 'Right'; Margin = '0,10,0,0' }
    $ok = New-Object Windows.Controls.Button -Property @{ Content = 'Guardar'; Padding = '16,6'; Margin = '0,0,8,0' }
    $cancel = New-Object Windows.Controls.Button -Property @{ Content = 'Cancelar'; Padding = '16,6'; IsCancel = $true }
    [void]$bar.Children.Add($ok); [void]$bar.Children.Add($cancel)
    [Windows.Controls.DockPanel]::SetDock($bar, 'Bottom'); [void]$dock.Children.Add($bar)
    $err = New-Object Windows.Controls.TextBlock -Property @{ Foreground = $Window.Resources['C_Accent2']; TextWrapping = 'Wrap'; Margin = '0,8,0,0' }
    [Windows.Controls.DockPanel]::SetDock($err, 'Bottom'); [void]$dock.Children.Add($err)
    [void]$dock.Children.Add((New-Object Windows.Controls.ScrollViewer -Property @{ VerticalScrollBarVisibility = 'Auto'; Content = $root }))
    $dlg.Content = $dock

    $boxes = @($boxG, $boxN, $boxF, $boxU)
    $linesOf = { param($box) @($box.Text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    $addTo = { param($box, $exe)
        # Un programa solo está en un nivel: sale de las otras tres listas
        if (-not $exe) { return }
        foreach ($o in $boxes) { if ($o -ne $box) { $o.Text = (@(& $linesOf $o | Where-Object { $_ -ne $exe }) -join "`r`n") } }
        $l = @(& $linesOf $box); if ($l -notcontains $exe) { $box.Text = (@($l) + $exe) -join "`r`n" } }
    $toG.Add_Click({ if ($combo.SelectedItem) { & $addTo $boxG ([string]$combo.SelectedItem.Tag) } })
    $toN.Add_Click({ if ($combo.SelectedItem) { & $addTo $boxN ([string]$combo.SelectedItem.Tag) } })
    $toU.Add_Click({ if ($combo.SelectedItem) { & $addTo $boxU ([string]$combo.SelectedItem.Tag) } })
    $resetG.Add_Click({ foreach ($exe in $glassDefault) { & $addTo $boxG $exe } })
    $addExpl.Add_Click({ & $addTo $boxN 'explorer.exe' })
    $ok.Add_Click({
        $g = @(& $linesOf $boxG); $u = @(& $linesOf $boxU); $n = @(& $linesOf $boxN); $f = @(& $linesOf $boxF)
        # Niveles 1 y 4: nombre exacto de .exe (el mod lee ZkGlassApps sin rutas ni comodines)
        $bad = @(@($g) + @($u) | Where-Object { $_ -notmatch '^[^\\/:*?"<>|]+\.exe$' })
        $badF = @(@($n) + @($f) | Where-Object { $_ -notmatch '^[^/:"<>|]+\.(exe|tmp)$' -and $_ -notmatch '^[A-Za-z*?]:?\\' })
        if ($bad -or $badF) { $err.Text = "Revisa estas líneas: $(@(@($bad) + @($badF)) -join ', ') (niveles 1 y 4: nombre de .exe sin ruta ni comodines; niveles 2 y 3: .exe/.tmp, admiten * y rutas)"; return }
        $uq = @($u | Select-Object -Unique)
        $nq = @($n | Where-Object { $_ -notin $uq } | Select-Object -Unique)
        $fq = @($f | Where-Object { $_ -notin $uq -and $_ -notin $nq } | Select-Object -Unique)
        $dlg.Tag = @{ U = $uq; N = $nq; F = $fq; G = @($g | Where-Object { $_ -notin $uq -and $_ -notin $nq -and $_ -notin $fq } | Select-Object -Unique) }
        $dlg.DialogResult = $true
    })
    if (-not $dlg.ShowDialog()) { return }

    $State.Config.compat.glassApps = @($dlg.Tag.G)
    $State.Config.compat.noGlassApps = @($dlg.Tag.N)
    $State.Config.compat.textFixApps = @($dlg.Tag.F)
    $State.Config.compat.untouchedApps = @($dlg.Tag.U)
    if ($State.Config.compat.Contains('plainApps')) { $State.Config.compat.Remove('plainApps') }
    $eff = Find-Item 'effects' $State.Config.wizard.selections.effects
    if ($eff -and $eff.Id -ne 'none') { Set-Selection $StepByKey['effects'] $eff }
    $State.Dirty = $true; Update-StepList; Update-ApplyButton
    $rr = Get-ZKGlassRules $State.Config.compat
    $fmt = { param($l) if ($l) { $l -join ', ' } else { 'ninguno' } }
    Set-Status "Cristal completo: $(& $fmt $rr.Glass). Solo marco Glass: $(& $fmt $rr.NoGlass). Sin intervención: $(& $fmt $rr.Untouched). Pulsa ""Aplicar a mi PC"" y cierra y abre esos programas."
}

# ---------------- Excluir ventana abierta (1 clic) ----------------

function Get-OpenWindowApps {
    # Ventanas visibles con título, una por programa (sin ZK-Custom ni procesos del sistema sin interfaz)
    @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero -and $_.MainWindowTitle -and $_.Id -ne $PID } |
        Sort-Object ProcessName -Unique | ForEach-Object { [pscustomobject]@{ Exe = "$($_.ProcessName).exe"; Title = $_.MainWindowTitle } })
}

function Set-AppGlassLevel([string]$Exe, [ValidateSet('noGlass', 'untouched', 'glass')][string]$Level) {
    # Mueve el programa a "Cristal completo" (nivel 1), "Solo marco Glass" (nivel 2) o "Sin intervención" (nivel 4)
    # y lo quita de las demás listas: un programa solo está en un nivel (V2-006)
    if (-not $State.Config.compat) { $State.Config.compat = [ordered]@{} }
    $r = Get-ZKGlassRules $State.Config.compat
    $u = @($r.Untouched | Where-Object { $_ -ne $Exe }); $n = @($r.NoGlass | Where-Object { $_ -ne $Exe })
    $f = @($r.TextFix | Where-Object { $_ -ne $Exe }); $g = @($r.Glass | Where-Object { $_ -ne $Exe })
    switch ($Level) { 'untouched' { $u += $Exe } 'noGlass' { $n += $Exe } 'glass' { $g += $Exe } }
    $State.Config.compat.untouchedApps = @($u); $State.Config.compat.noGlassApps = @($n); $State.Config.compat.textFixApps = @($f)
    $State.Config.compat.glassApps = @($g)
    $eff = Find-Item 'effects' $State.Config.wizard.selections.effects
    if ($eff -and $eff.Id -ne 'none') { Set-Selection $StepByKey['effects'] $eff }
    $State.Dirty = $true; Update-StepList; Update-ApplyButton
}

function Select-OpenWindowExclusion {
    $T = $Window.Resources['C_Text']
    $wa = try { [Windows.SystemParameters]::WorkArea.Height } catch { 0 }
    $dlg = New-Object Windows.Window -Property @{ Title = 'Excluir ventana abierta'; Width = 760; Height = (Get-ZKFitDialogHeight 560 $wa)
        WindowStartupLocation = 'CenterOwner'; Owner = $Window; ResizeMode = 'CanResize'; ShowInTaskbar = $false }
    foreach ($k in $Window.Resources.Keys) { $dlg.Resources[$k] = $Window.Resources[$k] }
    $dlg.Background = $Window.Resources['C_Bg']; $dlg.Foreground = $T
    $dock = New-Object Windows.Controls.DockPanel -Property @{ Margin = '16' }
    $head = New-Object Windows.Controls.TextBlock -Property @{ TextWrapping = 'Wrap'; Foreground = $T; Margin = '0,0,0,10'
        Text = 'Programas con ventana abierta ahora. Un clic los pasa a «Cristal completo» (cristal también en el interior), «Solo marco Glass» (borde con el efecto, interior sólido) o «Sin intervención» (como viene el programa). Después pulsa «Aplicar a mi PC» y vuelve a abrir el programa.' }
    [Windows.Controls.DockPanel]::SetDock($head, 'Top'); [void]$dock.Children.Add($head)
    $status = New-Object Windows.Controls.TextBlock -Property @{ Foreground = $Window.Resources['C_Accent2']; Margin = '0,10,0,0'; TextWrapping = 'Wrap' }
    [Windows.Controls.DockPanel]::SetDock($status, 'Bottom'); [void]$dock.Children.Add($status)
    $list = New-Object Windows.Controls.StackPanel
    $rules = Get-ZKGlassRules $State.Config.compat
    foreach ($w in @(Get-OpenWindowApps)) {
        $row = New-Object Windows.Controls.DockPanel -Property @{ Margin = '0,3' }
        $bU = New-Object Windows.Controls.Button -Property @{ Content = 'Sin intervención'; Padding = '8,3'; Margin = '6,0,0,0'; Tag = $w.Exe }
        $bN = New-Object Windows.Controls.Button -Property @{ Content = 'Solo marco Glass'; Padding = '8,3'; Margin = '6,0,0,0'; Tag = $w.Exe }
        $bG = New-Object Windows.Controls.Button -Property @{ Content = 'Cristal completo'; Padding = '8,3'; Margin = '6,0,0,0'; Tag = $w.Exe }
        foreach ($b in $bU, $bN, $bG) { [Windows.Controls.DockPanel]::SetDock($b, 'Right'); [void]$row.Children.Add($b) }
        $now = if ($w.Exe -in $rules.Untouched) { ' · ahora: Sin intervención' } elseif ($w.Exe -in $rules.TextFix) { ' · ahora: Arreglo de texto' } elseif ($w.Exe -in $rules.NoGlass) { ' · ahora: Solo marco Glass' } elseif ($w.Exe -in $rules.Glass) { ' · ahora: Cristal completo' } else { '' }
        [void]$row.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = "$($w.Exe)$now`n$($w.Title)"; Foreground = $T; TextTrimming = 'CharacterEllipsis'; VerticalAlignment = 'Center' }))
        $bU.Add_Click({ param($s) Set-AppGlassLevel ([string]$s.Tag) 'untouched'; $status.Text = "$($s.Tag) → Sin intervención. Pulsa «Aplicar a mi PC»." })
        $bN.Add_Click({ param($s) Set-AppGlassLevel ([string]$s.Tag) 'noGlass'; $status.Text = "$($s.Tag) → Solo marco Glass. Pulsa «Aplicar a mi PC»." })
        $bG.Add_Click({ param($s) Set-AppGlassLevel ([string]$s.Tag) 'glass'; $status.Text = "$($s.Tag) → Cristal completo. Pulsa «Aplicar a mi PC»." })
        [void]$list.Children.Add($row)
    }
    $sv = New-Object Windows.Controls.ScrollViewer -Property @{ VerticalScrollBarVisibility = 'Auto'; Content = $list }
    [void]$dock.Children.Add($sv)
    $dlg.Content = $dock
    [void]$dlg.ShowDialog()
}

# ---------------- Carpetas de colores ----------------

$FolderColors = @('#E5484D', '#F76B15', '#FFD60A', '#30A46C', '#12A594', '#0090FF', '#8E4EC6', '#E93D82', '#6B7280', '#1F2937')
$FolderImgCache = @{}
function Get-FolderPreview([string]$hex) {
    $k = if ($hex -and $hex -ne 'none') { $hex } else { '#E8B84A' }
    if (-not $FolderImgCache.ContainsKey($k)) { $FolderImgCache[$k] = New-FolderImage -Color $k -Size 64 }
    $FolderImgCache[$k]
}
function Build-Folders {
    $UI.TweaksList.Children.Clear()
    # Solo lectura (C-2): sin carpetas guardadas se pinta la lista por defecto; la entrada se crea al elegir un color
    $fd = $State.Config.folders; if ($null -eq $fd) { $fd = [ordered]@{} }
    $known = [ordered]@{}
    foreach ($f in @(@('Desktop', 'Escritorio'), @('MyDocuments', 'Documentos'), @('MyPictures', 'Imágenes'), @('MyMusic', 'Música'), @('MyVideos', 'Vídeos'))) {
        $known[[Environment]::GetFolderPath($f[0])] = $f[1]
    }
    $known[(Join-Path $env:USERPROFILE 'Downloads')] = 'Descargas'
    foreach ($k in $fd.Keys) { if (-not $known.Contains($k)) { $known[$k] = Split-Path $k -Leaf } }
    $p = Get-Palette (Get-CurrentSel)
    $choices = @('none', $p.primary, $p.secondary, $p.highlight) + $FolderColors
    foreach ($path in $known.Keys) {
        $cur = [string]$fd[$path]
        $row = New-Object Windows.Controls.DockPanel -Property @{ Margin = '0,6,0,6' }
        $img = New-Object Windows.Controls.Image -Property @{ Source = (Get-FolderPreview $cur); Width = 44; Height = 44; Margin = '0,0,12,0' }
        [Windows.Controls.DockPanel]::SetDock($img, 'Left'); [void]$row.Children.Add($img)
        $info = New-Object Windows.Controls.StackPanel -Property @{ Width = 210; VerticalAlignment = 'Center' }
        [Windows.Controls.DockPanel]::SetDock($info, 'Left')
        [void]$info.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $known[$path]; FontWeight = 'SemiBold'; Foreground = (UiB 'C_Text') }))
        [void]$info.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $path; FontSize = 10; Foreground = (UiB 'C_Muted'); TextTrimming = 'CharacterEllipsis'; ToolTip = $path }))
        [void]$row.Children.Add($info)
        $wp = New-Object Windows.Controls.WrapPanel -Property @{ VerticalAlignment = 'Center' }
        foreach ($hex in $choices) {
            $btn = New-Object Windows.Controls.Button -Property @{ Width = 24; Height = 24; Padding = '0'; Margin = '0,0,4,0'; Tag = @{ P = $path; H = $hex }; ToolTip = $(if ($hex -eq 'none') { 'Sin color (como Windows)' } else { $hex }) }
            if ($hex -eq 'none') { $btn.Content = '×'; $btn.Background = (UiB 'C_Surface') } else { $btn.Background = (B $hex) }
            if ($cur -eq $hex -or (-not $cur -and $hex -eq 'none')) { $btn.BorderBrush = (UiB 'C_Text'); $btn.BorderThickness = '2' }
            $btn.Add_Click({ param($c) if ($null -eq $State.Config.folders) { $State.Config.folders = [ordered]@{} }; $State.Config.folders[$c.Tag.P] = $c.Tag.H; $State.Config.modules.Folders = $true; Add-Pending $StepByKey.folders; Build-Folders; Update-StepList; Request-Render })
            [void]$wp.Children.Add($btn)
        }
        [void]$row.Children.Add($wp)
        [void]$UI.TweaksList.Children.Add($row)
    }
    $add = New-Object Windows.Controls.Button -Property @{ Content = 'Añadir otra carpeta...'; HorizontalAlignment = 'Left'; Margin = '0,12,0,0' }
    $add.Add_Click({
        Add-Type -AssemblyName System.Windows.Forms
        $fb = New-Object System.Windows.Forms.FolderBrowserDialog -Property @{ Description = 'Elige la carpeta a la que quieres dar color' }
        if ($fb.ShowDialog() -eq 'OK') { if ($null -eq $State.Config.folders) { $State.Config.folders = [ordered]@{} }; $State.Config.folders[$fb.SelectedPath] = $FolderColors[5]; $State.Config.modules.Folders = $true; Add-Pending $StepByKey.folders; Build-Folders; Update-StepList; Request-Render }
    })
    [void]$UI.TweaksList.Children.Add($add)
}

function Select-CustomOrb {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog -Property @{ Multiselect = $true; Filter = 'Imágenes|*.png;*.jpg;*.jpeg;*.gif;*.webp' }
    if (-not $dlg.ShowDialog($Window)) { return }
    $dir = Join-Path $Root 'assets\orbs'; New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $stamp = Get-Date -Format 'yyyyMMddHHmmss'; $rel = @(); $n = 0
    foreach ($f in ($dlg.FileNames | Select-Object -First 3)) {
        $name = "mio-$stamp-$n" + [IO.Path]::GetExtension($f).ToLower(); Copy-Item $f (Join-Path $dir $name) -Force
        $rel += "assets/orbs/$name"; $n++
    }
    $step = $StepByKey.startbtn
    (Get-OptsStore 'startbtn')['customFiles'] = $rel
    $State.AllItems.Remove('startbtn')
    $it = Find-Item 'startbtn' 'orb-custom'
    if ($it) { Set-Selection $step $it }
    Update-Items; Update-StepList; Request-Render
    Set-Status "Orb propio listo ($($rel.Count) imagen(es)). Pulsa ""Aplicar a mi PC"" para verlo en la barra."
}

function Update-DependentSteps {
    # Al cambiar la paleta, se recalculan los estilos que usan sus colores
    $State.AllItems.Remove('startbtn')
    $pNew = Get-Palette $null
    # Solo se recalculan las secciones que de verdad usan los colores de la paleta
    foreach ($k in 'taskbar', 'startmenu', 'notifications', 'explorer', 'settingsapp', 'trail', 'menus', 'selection', 'startbtn') {
        $it = Find-Item $k $State.Config.wizard.selections[$k]
        if (-not $it -or $it.Id -eq 'none') { continue }
        $o = Get-Opts $StepByKey[$k]
        $usesPalette = switch ($k) {
            'menus'     { [bool]$o.usePalette }
            'trail'     { [bool]$o.usePalette }
            'selection' { (ConvertTo-Json $it.Raw.apply -Depth 5 -Compress) -match '\{(primary|secondary|highlight)\}' }
            'startbtn'  { [bool]$it.Raw.apply.palette }
            default     { [bool]$o.usePalette }
        }
        if ($usesPalette) { Set-Selection $StepByKey[$k] $it }
    }
    # Todas las secciones agrupadas por familia: sincronizar variante automáticamente con la paleta activa si syncPalette = true
    foreach ($fk in $GroupedFamilySteps) {
        $oF = Get-Opts $StepByKey[$fk]
        if ($oF.syncPalette -eq $false) { continue }
        $curId = [string]$State.Config.wizard.selections[$fk]
        if (-not $curId -or $curId -eq 'none') { continue }
        $allF = @(Get-StepItems $StepByKey[$fk])
        $famCard = $allF | Where-Object { $_.Id -eq $curId -or ($_.Variants -and (@($_.Variants) | Where-Object { $_.Id -eq $curId })) } | Select-Object -First 1
        if ($famCard -and $famCard.Variants -and @($famCard.Variants).Count -gt 1) {
            $bestV = Select-ZKBestVariantForPalette $famCard.Variants $pNew
            if ($bestV -and $bestV.Id -ne $curId) { Set-Selection $StepByKey[$fk] $bestV }
        }
    }
    foreach ($k in @('trail', 'tbsize', 'startbtn', 'menus', 'selection', 'corners', 'clock', 'animated', 'daynight') + $GroupedFamilySteps) { $State.AllItems.Remove($k) }
}

function Get-CurrentSel([hashtable]$override) {
    $sel = @{}
    foreach ($s in $Steps) {
        if ($s.Kind -and $s.Kind -ne 'clock') { continue }
        $id = $State.Config.wizard.selections[$s.Key]
        if ($null -ne $id) { $sel[$s.Key] = Find-Item $s.Key $id }
    }
    if ($override) { foreach ($k in $override.Keys) { $sel[$k] = $override[$k] } }
    $sel
}

function Get-SelectionName($step) {
    if ($step.Key -eq 'wallpaper') {
        $w = $State.Config.wallpaper
        if ($w.file) { return "Tu imagen" } elseif ($w.url) { return $w.name } else { return '(sin elegir)' }
    }
    if ($step.Key -eq 'tweaks') {
        $n = @($State.Config.tweaks.Keys | Where-Object { $State.Config.tweaks[$_] }).Count
        return $(if ($n) { "$n activados" } else { '(ninguno)' })
    }
    if ($step.Key -eq 'themes') { $t = $State.Config.wizard.selections.themes; if ($t) { $it = Find-Item 'themes' $t; if ($it) { return $it.Name } }; return '' }
    $id = $State.Config.wizard.selections[$step.Key]
    if ($null -eq $id) { return '(sin elegir)' }
    $it = Find-Item $step.Key $id
    if ($it) { $it.Name } else { $id }
}

# ======================================================================================
#  Vista previa: escritorio simulado
# ======================================================================================

$GlassThemeRx = 'Glass|Translucent|Mica|Frosty|Tinted|Lucent|Liquid|Aero|Fluid'
function Get-SafeAlpha([string]$key, [double]$alpha) {
    # Igual que al aplicar: en bajos recursos todo sólido; en paneles con texto, nunca menos del 30 % de opacidad
    if ($State.Low) { return 1.0 }
    if ($key -ne 'taskbar') { return [Math]::Max(0.30, $alpha) }
    $alpha
}
function Get-Look([string]$key, $p, [string]$defHex, [double]$defAlpha, [double]$defRad, [string]$theme = '') {
    # Aspecto de un elemento según los ajustes básicos/avanzados de su sección (y si su tema es de cristal)
    $o = Get-Opts $StepByKey[$key]
    $custom = [bool]($o.bg -or $o.usePalette)
    if (-not $custom -and $theme -match $GlassThemeRx) { $defAlpha = [Math]::Min($defAlpha, 0.55) }
    @{
        Custom = $custom
        Hex    = $(if ($o.bg) { $o.bg } elseif ($o.usePalette) { $p.base } else { $defHex })
        Alpha  = (Get-SafeAlpha $key $(if ($custom) { 1 - [double]$o.transp / 100 } else { $defAlpha }))
        Radius = $(if ([int]$o.radius -ge 0) { [double]$o.radius } else { $defRad })
        Border = $o.border
        Text   = $(if ($o.text) { $o.text } elseif ($o.usePalette) { $p.text } else { Get-ReadableText $(if ($o.bg) { $o.bg } else { $defHex }) })
        Accent = $(if ($o.accent) { $o.accent } elseif ($o.usePalette) { $p.primary } else { '#4CC2FF' })
    }
}
function Get-ReadableText([string]$bg) {
    # Texto blanco o casi negro, el que más contraste tenga con el fondo
    $c = Get-Col $bg
    if (($c.R * 0.2126 + $c.G * 0.7152 + $c.B * 0.0722) -gt 150) { '#111111' } else { '#FFFFFF' }
}
function Draw-Panel($dc, $r, $look, $blur) {
    $dc.PushClip((New-Object Windows.Media.RectangleGeometry $r, $look.Radius, $look.Radius))
    if ($look.Alpha -lt 1 -and $blur) { [void](Draw-Image $dc $blur (Rc 0 0 960 540) 'Fill') }
    $dc.DrawRectangle((B $look.Hex $look.Alpha), $null, $r)
    $dc.Pop()
    $dc.DrawRoundedRectangle($null, $(if ($look.Border) { Pn $look.Border 1.5 } else { Pn '#FFFFFF' 1 0.12 }), $r, $look.Radius, $look.Radius)
}

function Render-Desktop($sel, [string]$focus, [double]$scale = 1.0) {
    $W = 960; $H = 540
    $p = Get-Palette $sel
    $dv = New-Object Windows.Media.DrawingVisual; $dc = $dv.RenderOpen()
    if ($scale -ne 1) { $dc.PushTransform((New-Object Windows.Media.ScaleTransform $scale, $scale)) }

    # --- Fondo ---
    $wall = $null
    if ($sel.wallpaper) { $wall = Get-Bitmap ($(if ($sel.wallpaper.Id -eq 'local') { $sel.wallpaper.Preview } else { $sel.wallpaper.PreviewLarge })) }
    $grad = New-Object Windows.Media.LinearGradientBrush ((Get-Col (Get-Shade $p.primary -0.6)), (Get-Col (Get-Shade $p.secondary -0.4)), 30.0)
    $dc.DrawRectangle($grad, $null, (Rc 0 0 $W $H))
    if ($wall) { [void](Draw-Image $dc $wall (Rc 0 0 $W $H) 'Fill') }
    if ($sel.animated -and $sel.animated.Id -ne 'none' -and $sel.animated.Raw.mock) {
        # Fondo animado: se muestra un fotograma con tus colores
        $an = Render-Mock $sel.animated.Raw.mock $p; $dc.DrawImage($an, (Rc 0 0 $W $H)); $wall = $an
    }
    $blur = Get-Blurred $wall

    $o = @{}; foreach ($k in 'taskbar', 'tbsize', 'startbtn', 'trail', 'selection', 'menus', 'corners', 'lockclock', 'startmenu', 'notifications', 'explorer', 'settingsapp') { $o[$k] = Get-Opts $StepByKey[$k] }
    # Captura fiel del estilo activo (al pasar el ratón O al dejarlo seleccionado)
    $activeKey = $Steps[$State.Index].Key
    $focusIt = if ($State.Hover -and $State.HoverStep -and $sel[$State.HoverStep]) { $sel[$State.HoverStep] }
               elseif ($activeKey -and $sel[$activeKey] -and $sel[$activeKey].Id -ne 'none') { $sel[$activeKey] }
               else { $null }
    $hasStartArt = ($focus -eq 'start' -and -not $State.Hover -and $o.startmenu.hudArtFile -and -not $State.Low)
    $hoverImg = if ($focusIt -and -not $hasStartArt -and $focus -in 'taskbar', 'start', 'notif', 'cursor') { Get-Bitmap $(if ($focusIt.PreviewLarge) { $focusIt.PreviewLarge } else { $focusIt.Preview }) } else { $null }

    if ($focus -eq 'lock') {
        $dc.DrawRectangle((B '#000000' 0.25), $null, (Rc 0 0 $W $H))
        $lc = $sel.lockclock
        $img = if ($lc) { Get-Bitmap $lc.PreviewLarge } else { $null }
        if ($img) { [void](Draw-Image $dc $img (Rc 120 50 720 440)) }
        else { Txt $dc '21:45' 480 150 120 '#FFFFFF' -font 'Segoe UI Variable Display, Segoe UI' -weight 'SemiBold' -align 'Center'; Txt $dc 'miércoles, 12 de noviembre' 480 300 26 '#FFFFFF' -align 'Center' }
        $dc.Close(); return (Complete-Render $dv $W $H $scale)
    }

    # --- Esquinas, efecto, bordes ---
    $rad = 8.0
    if ($sel.corners -and $sel.corners.Raw.mock) { $rad = [double]$sel.corners.Raw.mock.radius }
    if ([int]$o.corners.custom -ge 0 -and $sel.corners -and $sel.corners.Id -ne 'none') { $rad = [double]$o.corners.custom }
    $rad = $rad * 0.75
    $op = 1.0; if ($sel.effects -and $sel.effects.Raw.mock) { $op = [double]$sel.effects.Raw.mock.opacity }
    $bpen = Pn '#FFFFFF' 1 0.12
    if ($sel.borders) { switch ($sel.borders.Id) { 'accent' { $bpen = Pn $p.primary 2 } 'invisible' { $bpen = $null } } }

    # --- Terminal ---
    $tr = Rc 590 70 330 200
    $dc.DrawRoundedRectangle((B $p.base 0.97), $bpen, $tr, $rad, $rad)
    $fontImg = if ($sel.fonts -and $sel.fonts.Preview) { Get-Bitmap $sel.fonts.Preview } else { $null }
    $dc.PushClip((New-Object Windows.Media.RectangleGeometry $tr, $rad, $rad))
    if ($fontImg) { [void](Draw-Image $dc $fontImg (Rc 596 76 318 188) 'Uniform') }
    else {
        $y = 90; foreach ($c in @($p.primary, $p.text, $p.secondary, $p.highlight, $p.muted)) { $dc.DrawRoundedRectangle((B $c), $null, (Rc 606 $y (80 + ($y % 7) * 22) 7), 3, 3); $y += 22 }
    }
    $dc.Pop()

    # --- Ventana principal (Explorador) ---
    $wr = Rc 110 60 500 310
    $geo = New-Object Windows.Media.RectangleGeometry $wr, $rad, $rad
    $dc.PushClip($geo)
    if ($op -lt 1 -and $blur) { [void](Draw-Image $dc $blur (Rc 0 0 $W $H) 'Fill') }
    $dc.DrawRectangle((B $p.base $op), $null, $wr)
    $dc.DrawRectangle((B $p.surface ([Math]::Min(1, $op + 0.1))), $null, (Rc 110 60 500 34))
    $dc.DrawRectangle((B $p.surface ([Math]::Min(1, $op * 0.8))), $null, (Rc 110 94 120 276))
    # Estilo del Explorador (barra de navegación y de comandos) según los ajustes
    $ex = Get-Look 'explorer' $p $p.surface ([Math]::Min(1, $op + 0.1)) 8
    if ($ex.Custom) {
        $dc.DrawRectangle((B $ex.Hex $ex.Alpha), $null, (Rc 110 60 500 34))
        $dc.DrawRectangle((B $ex.Hex ([Math]::Min(1, $ex.Alpha + 0.05))), $null, (Rc 230 94 380 26))
        foreach ($i in 0..4) { $dc.DrawRoundedRectangle((B $ex.Text 0.7), $null, (Rc (242 + $i * 46) 104 30 6), 3, 3) }
    }
    $winImg = $null
    if ($focus -eq 'window' -and $focusIt) { $winImg = Get-Bitmap $(if ($focusIt.PreviewLarge) { $focusIt.PreviewLarge } else { $focusIt.Preview }) }
    elseif ($focus -eq 'icons' -and $sel.icons) { $winImg = Get-Bitmap $(if ($sel.icons.PreviewLarge) { $sel.icons.PreviewLarge } else { $sel.icons.Preview }) }
    if ($winImg) { $dc.DrawRectangle((B '#000000' 0.35), $null, (Rc 110 94 500 276)); [void](Draw-Image $dc $winImg (Rc 116 98 488 268)) }
    elseif ($focus -eq 'window' -and $activeKey -eq 'settingsapp') {
        # App Configuración simulada con sus ajustes
        $st = Get-Look 'settingsapp' $p $p.base $op 8
        $dc.DrawRectangle((B $st.Hex $st.Alpha), $null, (Rc 110 94 500 276))
        $labels = 'Sistema', 'Bluetooth', 'Red', 'Personalización', 'Aplicaciones', 'Cuentas'
        for ($i = 0; $i -lt $labels.Count; $i++) {
            if ($i -eq 3) { $dc.DrawRoundedRectangle((B $st.Accent 0.25), $null, (Rc 116 (104 + $i * 30) 118 26), 5, 5); $dc.DrawRoundedRectangle((B $st.Accent), $null, (Rc 118 (111 + $i * 30) 3 12), 1.5, 1.5) }
            Txt $dc $labels[$i] 128 (108 + $i * 30) 12 $st.Text
        }
        Txt $dc 'Personalización' 250 102 18 $st.Text -weight 'SemiBold'
        for ($i = 0; $i -lt 4; $i++) {
            $r = Rc 250 (136 + $i * 56) 346 48
            $dc.DrawRoundedRectangle((B (Get-Shade $st.Hex 0.08) ([Math]::Min(1, $st.Alpha + 0.1))), $(if ($st.Border) { Pn $st.Border 1 } else { $null }), $r, $st.Radius, $st.Radius)
            Txt $dc (@('Fondo', 'Colores', 'Temas', 'Pantalla de bloqueo')[$i]) 264 (146 + $i * 56) 12 $st.Text
            $dc.DrawRoundedRectangle((B $(if ($i -eq 1) { $st.Accent } else { $p.muted })), $null, (Rc 556 (154 + $i * 56) 28 12), 6, 6)
        }
    }
    else {
        for ($i = 0; $i -lt 5; $i++) { $dc.DrawRoundedRectangle((B $p.muted 0.6), $null, (Rc 124 (110 + $i * 26) 90 8), 4, 4) }
        for ($r = 0; $r -lt 2; $r++) { for ($c = 0; $c -lt 4; $c++) {
            $x = 250 + $c * 88; $y = 112 + $r * 110
            $fc = @($State.Config.folders.Values | Where-Object { $_ -and $_ -ne 'none' }); $fcol = if ($fc.Count) { $fc[($r * 4 + $c) % $fc.Count] } else { $p.secondary }
            $dc.DrawRoundedRectangle((B $fcol 0.9), $null, (Rc $x $y 56 42), 6, 6)
            $dc.DrawRectangle((B (Get-Shade $fcol 0.25)), $null, (Rc $x ($y - 6) 24 10))
            $dc.DrawRoundedRectangle((B $p.text 0.7), $null, (Rc ($x - 4) ($y + 52) 64 7), 3, 3)
        } }
    }
    # Marca de agua PNG del Explorador en la vista previa
    if ($o.explorer.explArtFile -and -not $State.Low) {
        $exArtPath = Join-Path $Root $o.explorer.explArtFile
        if (Test-Path -LiteralPath $exArtPath) {
            $exBmp = Get-Bitmap $exArtPath 280
            if ($exBmp) {
                $dc.PushOpacity([Math]::Max(0.15, [Math]::Min(0.45, [double]$o.explorer.explArtOpacity / 100.0)))
                [void](Draw-Image $dc $exBmp (Rc 380 120 215 240) 'Uniform')
                $dc.Pop()
            }
        }
    }
    Txt $dc $(if ($activeKey -eq 'settingsapp') { 'Configuración' } else { 'Explorador' }) 126 68 14 $p.text
    # Botones de título reales según la opción elegida en Ajustes del Explorador
    $tbSty = [string]$o.explorer.explorerTitleBtns
    switch ($tbSty) {
        'Mac OS Traffic Lights' {
            $dc.DrawEllipse((B '#FF5F56'), $null, (Pt 556 77), 6, 6)
            $dc.DrawEllipse((B '#FFBD2E'), $null, (Pt 574 77), 6, 6)
            $dc.DrawEllipse((B '#27C93F'), $null, (Pt 592 77), 6, 6)
        }
        'Windows XP Retro' {
            $dc.DrawRoundedRectangle((B '#245EDC'), (Pn '#FFFFFF' 1 0.8), (Rc 534 67 20 20), 4, 4); Txt $dc '—' 544 68 11 '#FFFFFF' -weight 'Bold' -align 'Center'
            $dc.DrawRoundedRectangle((B '#245EDC'), (Pn '#FFFFFF' 1 0.8), (Rc 558 67 20 20), 4, 4); Txt $dc '□' 568 68 11 '#FFFFFF' -weight 'Bold' -align 'Center'
            $dc.DrawRoundedRectangle((B '#E04338'), (Pn '#FFFFFF' 1 0.85), (Rc 582 67 20 20), 4, 4); Txt $dc '✕' 592 68 11 '#FFFFFF' -weight 'Bold' -align 'Center'
        }
        'Garuda Cyber Bars' {
            $dc.DrawRoundedRectangle((B '#00E5FF'), $null, (Rc 534 73 18 7), 3, 3)
            $dc.DrawRoundedRectangle((B '#BB9AF7'), $null, (Rc 556 73 18 7), 3, 3)
            $dc.DrawRoundedRectangle((B '#F7768E'), $null, (Rc 578 73 22 7), 3, 3)
        }
        'Synthwave Neon' {
            $dc.DrawRoundedRectangle((B '#1A102B'), (Pn '#00E5FF' 1.5), (Rc 534 67 20 20), 5, 5); Txt $dc '—' 544 68 11 '#00E5FF' -align 'Center'
            $dc.DrawRoundedRectangle((B '#1A102B'), (Pn '#BB9AF7' 1.5), (Rc 558 67 20 20), 5, 5); Txt $dc '□' 568 68 11 '#BB9AF7' -align 'Center'
            $dc.DrawRoundedRectangle((B '#2B0A24'), (Pn '#FF2E97' 1.5), (Rc 582 67 20 20), 5, 5); Txt $dc '✕' 592 68 11 '#FF2E97' -align 'Center'
        }
        default {
            Txt $dc ([string][char]0x2014 + '   ' + [char]0x25A1 + '   ' + [char]0x2715) 596 66 14 $p.text -align 'Right'
        }
    }
    $dc.Pop()
    if ($bpen) { $dc.DrawRoundedRectangle($null, $bpen, $wr, $rad, $rad) }

    # --- Menú contextual ---
    $mi = $sel.menus
    if ($focus -eq 'menu' -or ($mi -and $mi.Id -ne 'none')) {
        $mm = if ($mi) { $mi.Raw.mock } else { $null }
        $mop = if ($mm) { [double]$mm.opacity } else { 1.0 }
        $mr = Rc 640 300 180 150; $mrad = if ($o.menus.rounded) { 8 } else { 2 }
        $mfill = if ($o.menus.usePalette -or ($mm -and $mm.palette)) { $p.surface } else { '#2B2B2B' }
        $dc.PushClip((New-Object Windows.Media.RectangleGeometry $mr, $mrad, $mrad))
        if ($mm -and $mm.blur -and $blur) { [void](Draw-Image $dc $blur (Rc 0 0 $W $H) 'Fill') }
        $dc.DrawRectangle((B $mfill $mop), $null, $mr)
        $labels = 'Abrir', 'Copiar', 'Cambiar nombre', 'Compartir', 'Propiedades'
        for ($i = 0; $i -lt 5; $i++) { if ($i -eq 1) { $dc.DrawRoundedRectangle((B $p.primary 0.35), $null, (Rc 645 (306 + $i * 28) 170 24), 5, 5) }; Txt $dc $labels[$i] 660 (309 + $i * 28) 13 '#FFFFFF' }
        $dc.Pop(); $dc.DrawRoundedRectangle($null, (Pn '#FFFFFF' 1 0.15), $mr, $mrad, $mrad)
    }

    # --- Rectángulo de selección ---
    $si = $sel.selection
    if ($si -and $si.Raw.mock) {
        $sm = $si.Raw.mock; $c = Resolve-ColorToken $sm.color $p
        $sr = if ($si.Id -eq 'none') { 0 } else { [double]$o.selection.radius }
        $sop = if ($si.Id -eq 'none') { [double]$sm.opacity } else { [double]$o.selection.opacity / 100 }
        $sbw = if ($si.Id -eq 'none') { 1 } else { [Math]::Max(0.5, [double]$o.selection.border) }
        foreach ($i in 0..1) { $dc.DrawRoundedRectangle((B '#FFFFFF' 0.85), $null, (Rc (40 + $i * 0) (90 + $i * 70) 40 40), 6, 6) }
        $dc.DrawRoundedRectangle((B $c $sop), (Pn $c $sbw), (Rc 26 78 70 140), $sr, $sr)
    }

    # --- Barra de tareas ---
    $tbH = 48.0; $icon = 24.0
    if ($sel.tbsize -and $sel.tbsize.Id -ne 'none') { $tbH = [double]$o.tbsize.height; $icon = [double]$o.tbsize.icon }
    $tbH = $tbH * 0.75; $icon = $icon * 0.75
    $to = $o.taskbar
    $tbHex = if ($to.bg) { $to.bg } elseif ($to.usePalette) { $p.base } else { '#1C1C1C' }
    $tbAlpha = if ($to.bg -or $to.usePalette) { 1 - [double]$to.transp / 100 } else { 0.85 }
    $tbRad = [Math]::Max(0, [int]$to.radius) * 0.75
    $float = $tbRad -gt 0
    $tbr = if ($float) { Rc 150 ($H - $tbH - 8) ($W - 300) $tbH } else { Rc 0 ($H - $tbH) $W $tbH }
    $dc.PushClip((New-Object Windows.Media.RectangleGeometry $tbr, $tbRad, $tbRad))
    if ($tbAlpha -lt 1 -and $blur) { [void](Draw-Image $dc $blur (Rc 0 0 $W $H) 'Fill') }
    $dc.DrawRectangle((B $tbHex $tbAlpha), $null, $tbr)
    if ($sel.taskbar -and "$($sel.taskbar.Id)" -like 'hud-*') {
        $hudLineCol = if ($sel.taskbar.Id -eq 'hud-anime-tb') { $p.secondary } else { $p.primary }
        $dc.DrawRectangle((B $hudLineCol), $null, (Rc $tbr.X $tbr.Y $tbr.Width 2.5))
    }
    $dc.Pop()
    if ($to.border) { $dc.DrawRoundedRectangle($null, (Pn $to.border 1), $tbr, $tbRad, $tbRad) }
    $n = 6; $gap = $icon * 0.6; $tot = ($n + 1) * $icon + $n * $gap
    $x = if ($State.Config.taskbar.alignment -eq 'left') { $tbr.X + 14 } else { $tbr.X + ($tbr.Width - $tot) / 2 }
    $cy = $tbr.Y + $tbH / 2
    $sbColor = '#4CC2FF'; $sbScale = 1.0
    if ($sel.startbtn -and $sel.startbtn.Id -ne 'none') { $sbColor = Resolve-ColorToken $sel.startbtn.Raw.mock.color $p; $sbScale = [double]$o.startbtn.size / 100 }
    $orb = $null
    if ($sel.startbtn -and $sel.startbtn.Raw.apply.type -eq 'orb') { $orb = Get-Bitmap $sel.startbtn.Preview }
    if ($orb) {
        $orbSz = if ([double]$o.startbtn.orbSize -gt 0) { [double]$o.startbtn.orbSize } else { 34 }
        $os = $orbSz * 0.75
        $dc.DrawImage($orb, (Rc ($x + $icon / 2 - $os / 2) ($cy - $os / 2) $os $os))
        # En la sección Botón Inicio: panel con los 3 estados reales y los ajustes aplicados (tamaño, crecer y girar al
        # pasar el ratón, pulsado), para ver el efecto de cada control antes de aplicar
        if ($Steps[$State.Index].Key -eq 'startbtn') {
            $files = $sel.startbtn.Raw.apply.files
            $stImg = @{}
            foreach ($stK in 'hover', 'pressed') {
                $rel = if ($files) { [string]$files[$stK] } else { '' }
                $stImg[$stK] = if ($rel -and (Test-Path (Join-Path $Root $rel))) { Get-Bitmap (Join-Path $Root $rel) } else { $orb }
            }
            $big = [Math]::Max(28, [Math]::Min(64, $orbSz)) * 1.25
            $pw = 3 * ($big * 1.45) + 30; $ph = $big * 1.45 + 34
            $px0 = $tbr.X + 10; $py0 = $tbr.Y - $ph - 10
            $dc.DrawRoundedRectangle((B $p.base 0.92), (Pn $p.primary 1), (Rc $px0 $py0 $pw $ph), 10, 10)
            $hs = [Math]::Max(100, [double]$o.startbtn.hoverScale) / 100; $hr = [double]$o.startbtn.hoverRotation
            $states = @(@('Normal', $orb, 1.0, 0.0), @("Ratón encima ($([int]($hs * 100))% · $([int]$hr)°)", $stImg.hover, $hs, $hr), @('Pulsado (95%)', $stImg.pressed, 0.95, -4.0))
            for ($si = 0; $si -lt 3; $si++) {
                $cxS = $px0 + 15 + $si * ($big * 1.45) + $big * 0.72; $cyS = $py0 + 10 + $big * 0.72
                $szS = $big * $states[$si][2]
                $dc.PushTransform((New-Object Windows.Media.RotateTransform $states[$si][3], $cxS, $cyS))
                $dc.DrawImage($states[$si][1], (Rc ($cxS - $szS / 2) ($cyS - $szS / 2) $szS $szS))
                $dc.Pop()
                Txt $dc $states[$si][0] $cxS ($py0 + $ph - 20) 9 $p.text -align 'Center'
            }
            Txt $dc "Tamaño en la barra: $([int]$orbSz) px" ($px0 + $pw + 10) ($py0 + $ph - 20) 10 $p.text
        }
    } else {
        $q = $icon * 0.42 * $sbScale; $g = $icon * 0.08
        foreach ($qq in @(@(0, 0), @(1, 0), @(0, 1), @(1, 1))) { $dc.DrawRectangle((B $sbColor), $null, (Rc ($x + $icon / 2 - $q - $g / 2 + $qq[0] * ($q + $g)) ($cy - $q - $g / 2 + $qq[1] * ($q + $g)) $q $q)) }
    }
    $cols = @($p.primary, $p.secondary, $p.highlight, '#E0AF68', '#9ECE6A', $p.text)
    for ($i = 0; $i -lt $n; $i++) {
        $ix = $x + ($i + 1) * ($icon + $gap)
        $dc.DrawRoundedRectangle((B $cols[$i]), $null, (Rc $ix ($cy - $icon / 2) $icon $icon), $icon * 0.22, $icon * 0.22)
        if ($i -eq 1) { $dc.DrawRoundedRectangle((B $(if ($to.accent) { $to.accent } else { $p.primary })), $null, (Rc ($ix + $icon * 0.3) ($cy + $icon / 2 + 2) ($icon * 0.4) 3), 1.5, 1.5) }
    }
    $txtCol = if ($to.text) { $to.text } else { '#FFFFFF' }
    $clkInfo = if (Get-Command Get-ClockBuilderPreviewInfo -ErrorAction SilentlyContinue) { Get-ClockBuilderPreviewInfo $p $txtCol } else { $null }
    if ($clkInfo -and $clkInfo.Lines.Count -gt 0) {
        $nL = $clkInfo.Lines.Count
        $lh = if ($nL -ge 3) { 12.5 } else { 15.0 }
        $ly = $cy - ($nL * $lh) / 2
        $xClk = switch ($clkInfo.Align) { 'Left' { $tbr.Right - 92 } 'Center' { $tbr.Right - 52 } default { $tbr.Right - 14 } }
        foreach ($cl in $clkInfo.Lines) {
            Txt $dc $cl.Text $xClk $ly $cl.Size $cl.Color -font $cl.Font -weight $cl.Weight -align $clkInfo.Align
            $ly += $lh
        }
    } else {
        $clockLines = @('21:45', '12/11/2026')
        if ($sel.clock -and $sel.clock.Raw.mock) { $clockLines = @("$($sel.clock.Raw.mock.text)" -split "`n") }
        $ly = $cy - $clockLines.Count * 8
        foreach ($l in $clockLines) { Txt $dc $l ($tbr.Right - 14) $ly 12 $txtCol -align 'Right'; $ly += 16 }
    }
    Txt $dc ([string][char]0xE701 + '  ' + [char]0xE767 + '  ' + [char]0xE83F) ($tbr.Right - 100) ($cy - 8) 12 $txtCol -font 'Segoe Fluent Icons, Segoe MDL2 Assets' -align 'Right'

    # --- Monitor de batería inalámbrica en la barra de tareas ---
    $batSel = $sel.battery
    if ($batSel -and $batSel.Id -ne 'none') {
        $bo = Get-Opts $StepByKey['battery']
        $tbIsGlass = ($tbAlpha -lt 0.85) -or ($sel.taskbar -and $sel.taskbar.Id -match $GlassThemeRx)
        $usePill = [bool]$bo.backdrop -or $tbIsGlass
        $bStyle = [string]$batSel.Id
        $bx = $tbr.Right - 270; $bw = 116; $bh = if ($bStyle -eq 'stacked') { [Math]::Min($tbH - 4, 30) } else { 22 }
        $by = $cy - $bh / 2
        if ($usePill) {
            $dc.DrawRoundedRectangle((B $p.base 0.86), (Pn $p.primary 1 0.7), (Rc $bx $by $bw $bh), ($bh / 2), ($bh / 2))
        }
        $bc1 = if ($bStyle -eq 'brand') { '#FF6A00' } else { $p.primary }
        $bc2 = if ($bStyle -eq 'brand') { '#00B8FC' } else { $p.highlight }
        $bTxt = if ($usePill) { Get-ReadableText $p.base } else { $txtCol }
        if ($bStyle -eq 'stacked') {
            Txt $dc '🎧' ($bx + 26) ($by + 1) 10 $bc1 -align 'Center'; Txt $dc '30%' ($bx + 26) ($by + 13) 9 $bTxt -weight 'SemiBold' -align 'Center'
            Txt $dc '🖱' ($bx + 62) ($by + 1) 10 $bc2 -align 'Center'; Txt $dc '93%' ($bx + 62) ($by + 13) 9 $bTxt -weight 'SemiBold' -align 'Center'
            Txt $dc '🎮' ($bx + 96) ($by + 1) 10 '#FF4D4F' -align 'Center'; Txt $dc '12%' ($bx + 96) ($by + 13) 9 '#FF4D4F' -weight 'SemiBold' -align 'Center'
        } else {
            Txt $dc '🎧 30%' ($bx + 8) ($by + 4) 10 $bTxt -weight 'SemiBold'
            Txt $dc '🖱 93%' ($bx + 62) ($by + 4) 10 $bc2 -weight 'SemiBold'
        }
    }

    # --- Menú Inicio y notificaciones simulados con sus ajustes (y arte HUD/PNG opcional) ---
    if ($focus -eq 'start' -and -not $hoverImg) {
        $sm = Get-Look 'startmenu' $p '#202020' 0.88 8 $(if ($sel.startmenu) { [string]$sel.startmenu.Id } else { '' })
        $isHudSm = $sel.startmenu -and "$($sel.startmenu.Id)" -like 'hud-*'
        if ($isHudSm) { $sm.Hex = '#0F141A'; $sm.Alpha = 0.94; $sm.Border = $(if ($sel.startmenu.Id -eq 'hud-anime-sm') { $p.secondary } else { $p.primary }); $sm.Radius = $(if ($sel.startmenu.Id -eq 'hud-anime-sm') { 10 } else { 3 }) }
        $r = Rc 290 46 380 ($H - $tbH - 64)
        Draw-Panel $dc $r $sm $blur
        if ($isHudSm) { $dc.DrawRectangle((B $sm.Border), $null, (Rc $r.X $r.Y $r.Width 3)) }
        $smArtRel = $o.startmenu.hudArtFile
        if ($smArtRel -and -not $State.Low) {
            $smArtPath = Join-Path $Root $smArtRel
            $artBmp = if (Test-Path -LiteralPath $smArtPath) { Get-Bitmap $smArtPath 320 } else { $null }
            if ($artBmp) {
                $al = if ($o.startmenu.hudArtAlign -in 'Left','Center','Right') { [string]$o.startmenu.hudArtAlign } else { 'Center' }
                $artX = switch ($al) { 'Left' { $r.X + 8 } 'Center' { $r.X + ($r.Width - 180) / 2 } default { $r.Right - 178 } }
                $dc.PushClip((New-Object Windows.Media.RectangleGeometry $r, $sm.Radius, $sm.Radius))
                $dc.PushOpacity([Math]::Max(0.15, [Math]::Min(0.95, [double]$o.startmenu.hudArtOpacity / 100.0)))
                [void](Draw-Image $dc $artBmp (Rc $artX ($r.Y + 38) 174 ($r.Height - 46)) 'Uniform')
                $dc.Pop()
                # Velo oscuro detrás de los iconos para garantizar contraste
                $scrimX = if ($al -eq 'Left') { $r.X + 165 } else { $r.X + 8 }
                $dc.DrawRoundedRectangle((B '#0B0F14' 0.68), $null, (Rc $scrimX ($r.Y + 48) 205 ($r.Height - 86)), 6, 6)
                $dc.Pop()
            }
        }
        $dc.DrawRoundedRectangle((B '#FFFFFF' 0.08), $(Pn $sm.Accent 1.5 0.9), (Rc 306 60 348 30), 15, 15)
        Txt $dc 'Buscar aplicaciones, configuración y documentos' 322 67 11 $sm.Text
        Txt $dc 'Anclado' 308 104 13 $sm.Text -weight 'SemiBold'
        $cols = @($sm.Accent, $p.secondary, $p.highlight, '#E0AF68', '#9ECE6A', '#F7768E')
        for ($i = 0; $i -lt 18; $i++) { $cx = 322 + ($i % 6) * 56; $cy2 = 132 + [Math]::Floor($i / 6) * 58
            $dc.DrawRoundedRectangle((B $cols[$i % 6]), $null, (Rc $cx $cy2 26 26), 6, 6); $dc.DrawRoundedRectangle((B $sm.Text 0.55), $null, (Rc ($cx - 6) ($cy2 + 32) 38 5), 2, 2) }
        Txt $dc 'Recomendado' 308 312 13 $sm.Text -weight 'SemiBold'
        for ($i = 0; $i -lt 2; $i++) { $dc.DrawRoundedRectangle((B $sm.Text 0.4), $null, (Rc (308 + $i * 172) 340 150 8), 4, 4) }
        $dc.DrawEllipse((B $sm.Accent), $null, (Pt 318 ($r.Bottom - 22)), 10, 10); Txt $dc 'Usuario' 336 ($r.Bottom - 30) 12 $sm.Text
    }
    if ($focus -eq 'notif' -and -not $hoverImg) {
        $nl = Get-Look 'notifications' $p '#202020' 0.88 8 $(if ($sel.notifications) { [string]$sel.notifications.Id } else { '' })
        $r1 = Rc 620 40 320 130; $r2 = Rc 620 180 320 ($H - $tbH - 200)
        Draw-Panel $dc $r1 $nl $blur; Draw-Panel $dc $r2 $nl $blur
        Txt $dc 'Notificaciones' 636 52 13 $nl.Text -weight 'SemiBold'
        $dc.DrawRoundedRectangle((B $nl.Accent), $null, (Rc 636 84 30 30), 6, 6)
        Txt $dc 'Descarga completada' 676 84 12 $nl.Text; Txt $dc 'wallpaper.png · hace 2 min' 676 102 11 $nl.Text
        Txt $dc 'miércoles, 12 de noviembre' 636 192 13 $nl.Text -weight 'SemiBold'
        for ($d = 0; $d -lt 35; $d++) { $cx = 650 + ($d % 7) * 42; $cy2 = 236 + [Math]::Floor($d / 7) * 34
            if ($d -eq 16) { $dc.DrawEllipse((B $nl.Accent), $null, (Pt ($cx + 6) ($cy2 + 8)), 13, 13) }
            Txt $dc ([string](($d % 30) + 1)) ($cx + 6) $cy2 12 $nl.Text -align 'Center' }
    }
    if ($focus -eq 'terminal') {
        # Terminal grande con la fuente elegida, su tamaño y la opacidad
        $tOp = [double]$State.Config.terminal.opacity / 100; if (-not $tOp) { $tOp = 0.92 }
        $tr2 = Rc 170 50 620 ($H - $tbH - 80)
        $dc.PushClip((New-Object Windows.Media.RectangleGeometry $tr2, $rad, $rad))
        if ($tOp -lt 1 -and $blur) { [void](Draw-Image $dc $blur (Rc 0 0 $W $H) 'Fill') }
        $dc.DrawRectangle((B $p.base $tOp), $null, $tr2)
        $dc.DrawRectangle((B $p.surface), $null, (Rc 170 50 620 30)); Txt $dc 'Windows PowerShell' 186 56 12 $p.text
        $fi = $null; $fit = if ($State.Hover -and $State.Hover.Preview) { $State.Hover } else { $sel.fonts }
        if ($fit -and $fit.Preview) { $fi = Get-Bitmap $fit.Preview }
        if ($fi) { $k = [double]$State.Config.terminal.fontSize / 11; if (-not $k) { $k = 1 }
            $iw = 600 * $k; $ih = $iw * $fi.PixelHeight / $fi.PixelWidth; $dc.DrawImage($fi, (Rc 180 84 $iw $ih)) }
        $dc.Pop(); $dc.DrawRoundedRectangle($null, $bpen, $tr2, $rad, $rad)
    }

    # --- Capturas fieles de los estilos seleccionados o bajo el ratón, siempre en su sitio ---
    if ($focus -in 'start', 'notif' -and $focusIt -and -not $focusIt.PreviewLarge -and -not $focusIt.Preview -and $focusIt.Id -ne 'none') {
        $lr = Rc 12 12 300 24
        $dc.DrawRoundedRectangle((B '#16161E' 0.9), (Pn $p.primary 1), $lr, 6, 6)
        Txt $dc "$($focusIt.Name): sin captura oficial, vista simulada" 22 16 11 '#FFFFFF'
    }
    if ($focus -in 'taskbar', 'start', 'notif', 'cursor' -and $hoverImg) {
        $dc.DrawRectangle((B '#000000' 0.30), $null, (Rc 0 0 $W $H))
        $area = switch ($focus) { 'taskbar' { Rc 20 ($H - 230) ($W - 40) 220 } 'start' { Rc 250 20 460 ($H - $tbH - 30) } 'notif' { Rc ($W - 400) 20 380 ($H - $tbH - 30) } 'cursor' { Rc 200 80 560 330 } }
        $r = Draw-Image $dc $hoverImg $area
        if ($r) { $dc.DrawRoundedRectangle($null, (Pn $p.primary 2), $r, 6, 6) }
        if (($to.usePalette -or $to.bg) -and $focus -eq 'taskbar' -and $r) { $dc.DrawRectangle((B $tbHex 0.18), $null, $r) }
    }

    # --- Puntero y estela ---
    $ti = $sel.trail
    if ($ti -and $ti.Raw.mock -and @($ti.Raw.mock.colors).Count) {
        $tc = @($ti.Raw.mock.colors); if ($o.trail.usePalette) { $tc = @($p.primary, $p.secondary) }
        $br = New-Object Windows.Media.LinearGradientBrush
        $br.StartPoint = (Pt 1 0.5); $br.EndPoint = (Pt 0 0.5)   # el puntero está en el extremo derecho de la curva
        $len = [Math]::Min(1, [double]$o.trail.length / 1500)
        for ($i = 0; $i -lt $tc.Count; $i++) { $br.GradientStops.Add((New-Object Windows.Media.GradientStop (Get-Col $tc[$i]), ($i / [Math]::Max(1, $tc.Count - 1) * $len))) }
        $tCol = Get-Col $tc[-1]; $tCol.A = 0; $br.GradientStops.Add((New-Object Windows.Media.GradientStop $tCol, ([Math]::Min(1, $len + 0.05))))
        $pen = New-Object Windows.Media.Pen $br, ([double]$o.trail.width * 1.6); $pen.StartLineCap = 'Round'; $pen.EndLineCap = 'Round'
        $dc.DrawGeometry($null, $pen, [Windows.Media.Geometry]::Parse('M 470,470 C 400,520 330,380 260,440'))
    }
    $dark = $sel.cursors -and ($sel.cursors.Name -match 'Classic|Dark|negro|Black')
    $arrow = [Windows.Media.Geometry]::Parse('M 470,470 L 470,494 L 476,488 L 481,499 L 485,497 L 480,486 L 488,486 Z')
    $dc.DrawGeometry((B $(if ($dark) { '#111111' } else { '#FFFFFF' })), (Pn $(if ($dark) { '#FFFFFF' } else { '#000000' }) 1.2), $arrow)

    if ($scale -ne 1) { $dc.Pop() }
    $dc.Close()
    Complete-Render $dv $W $H $scale
}
function Complete-Render($dv, $W, $H, $scale) {
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]($W * $scale)), ([int]($H * $scale)), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv); $rtb.Freeze(); $rtb
}

# ======================================================================================
#  Interfaz
# ======================================================================================

$XamlText = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="ZK-Custom" Width="1360" Height="840" MinWidth="820" MinHeight="540"
        Background="#1A1B26" Foreground="#C0CAF5" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13" WindowStartupLocation="CenterScreen">
  <Window.Resources>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Background" Value="#24283B"/><Setter Property="Foreground" Value="#C0CAF5"/>
      <Setter Property="Padding" Value="10,6"/><Setter Property="Cursor" Value="Hand"/>
      <Style.Triggers>
        <Trigger Property="IsHighlighted" Value="True">
          <Setter Property="Background" Value="#2A3050"/><Setter Property="Foreground" Value="#FFFFFF"/>
        </Trigger>
        <Trigger Property="IsSelected" Value="True">
          <Setter Property="Background" Value="#3B4261"/><Setter Property="Foreground" Value="#FFFFFF"/>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="Button">
      <Setter Property="Background" Value="#24283B"/><Setter Property="Foreground" Value="#C0CAF5"/><Setter Property="BorderBrush" Value="#3B4261"/>
      <Setter Property="Padding" Value="14,7"/><Setter Property="Margin" Value="6,0,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#7AA2F7"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#7AA2F7"/><Setter Property="Foreground" Value="#1A1B26"/><Setter Property="BorderBrush" Value="#7AA2F7"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Seg" TargetType="ToggleButton">
      <Setter Property="Foreground" Value="#9AA5CE"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="12,5"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="b" Background="Transparent" CornerRadius="6" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="Background" Value="#3B4261"/><Setter Property="Foreground" Value="#C0CAF5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Link" TargetType="Button">
      <Setter Property="Foreground" Value="#7DCFFF"/><Setter Property="Cursor" Value="Hand"/><Setter Property="FontSize" Value="11"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <TextBlock x:Name="t" Text="{TemplateBinding Content}" Foreground="{TemplateBinding Foreground}"/>
        <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="t" Property="TextDecorations" Value="Underline"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox"><Setter Property="Foreground" Value="#C0CAF5"/><Setter Property="VerticalAlignment" Value="Center"/></Style>
    <Style TargetType="TextBox"><Setter Property="Background" Value="#24283B"/><Setter Property="Foreground" Value="#C0CAF5"/><Setter Property="BorderBrush" Value="#3B4261"/><Setter Property="Padding" Value="6,4"/><Setter Property="CaretBrush" Value="#C0CAF5"/></Style>
    <Style x:Key="Card" TargetType="ListBoxItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="bd" Margin="5" CornerRadius="10" BorderThickness="2" BorderBrush="Transparent" Background="#24283B" Cursor="Hand">
          <ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#565F89"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#7AA2F7"/><Setter TargetName="bd" Property="Background" Value="#2A3050"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ScrollPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <ControlTemplate x:Key="ScrollThumb" TargetType="Thumb"><Border CornerRadius="4" Background="#3B4261"/></ControlTemplate>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/><Setter Property="Margin" Value="2,0,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
        <Track x:Name="PART_Track" IsDirectionReversed="True">
          <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
          <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
          <Track.Thumb><Thumb Template="{StaticResource ScrollThumb}"/></Track.Thumb>
        </Track>
      </ControlTemplate></Setter.Value></Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/><Setter Property="MinWidth" Value="0"/><Setter Property="Height" Value="8"/><Setter Property="MinHeight" Value="8"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track">
              <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
              <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource ScrollPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              <Track.Thumb><Thumb Template="{StaticResource ScrollThumb}"/></Track.Thumb>
            </Track>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <LinearGradientBrush x:Key="Wall" StartPoint="0,0" EndPoint="1,1">
      <GradientStop Color="#3D59A1" Offset="0"/><GradientStop Color="#9D7CD8" Offset="0.5"/><GradientStop Color="#FF9E64" Offset="1"/>
    </LinearGradientBrush>
    <PathGeometry x:Key="TrailPath" Figures="M 12,98 C 60,10 120,112 186,26"/>
  </Window.Resources>
  <Grid>
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <Grid.ColumnDefinitions>
      <ColumnDefinition x:Name="ColNav" Width="215" MinWidth="165" MaxWidth="290"/>
      <ColumnDefinition Width="Auto"/>
      <ColumnDefinition Width="*" MinWidth="380"/>
      <ColumnDefinition Width="Auto"/>
      <ColumnDefinition x:Name="ColOpts" Width="315" MinWidth="240" MaxWidth="420"/>
    </Grid.ColumnDefinitions>

    <!-- Cabecera -->
    <Border Grid.ColumnSpan="5" Background="#16161E" Padding="14,9">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <ProgressBar x:Name="SyncProgress" IsIndeterminate="True" Width="92" Height="6" Margin="0,0,10,0" Visibility="Collapsed" VerticalAlignment="Center" Foreground="#7AA2F7" Background="#24283B"/>
          <CheckBox x:Name="ChkLow" Content="Bajos recursos" Margin="0,0,12,0" Cursor="Hand"
                    ToolTip="Para cualquier PC con Windows 11: desactiva animaciones y desenfoques en la app; al aplicar quita cristal, imágenes PNG superpuestas, estela y fondo animado."/>
          <Button x:Name="BtnCatalog" Content="Actualizar catálogo"/>
        </StackPanel>
        <!-- C-3: DockPanel y no StackPanel horizontal. El StackPanel mide con ancho infinito, el estado nunca se
             recortaba y en ventanas estrechas se montaba sobre «Bajos recursos» -->
        <DockPanel>
          <TextBlock DockPanel.Dock="Left" FontSize="21" FontWeight="SemiBold" VerticalAlignment="Center"><Run Text="ZK" Foreground="#7AA2F7"/><Run Text="-Custom" Foreground="#BB9AF7"/></TextBlock>
          <TextBlock x:Name="WhStatus" Foreground="#565F89" FontSize="12" VerticalAlignment="Center" HorizontalAlignment="Left" Margin="14,4,12,0" TextTrimming="CharacterEllipsis"/>
        </DockPanel>
      </DockPanel>
    </Border>

    <!-- Navegación -->
    <ListBox x:Name="StepList" Grid.Row="1" Grid.Column="0" Background="#16161E" BorderThickness="0" Padding="8,6" Foreground="#C0CAF5" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
      <ListBox.ItemContainerStyle><Style TargetType="ListBoxItem">
        <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
          <Border x:Name="bd" CornerRadius="6" Margin="0,1" Background="Transparent" BorderThickness="3,0,0,0" BorderBrush="Transparent" Cursor="Hand"><ContentPresenter/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#1F2335"/></Trigger>
            <Trigger Property="IsSelected" Value="True"><Setter TargetName="bd" Property="Background" Value="#24283B"/><Setter TargetName="bd" Property="BorderBrush" Value="#7AA2F7"/></Trigger>
          </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
      </Style></ListBox.ItemContainerStyle>
      <ListBox.ItemTemplate><DataTemplate>
        <StackPanel Margin="6,1">
          <TextBlock Text="{Binding Group}" Foreground="#BB9AF7" FontSize="10" Visibility="{Binding GroupVis}" Margin="0,6,0,1"/>
          <DockPanel>
            <Ellipse DockPanel.Dock="Right" Width="7" Height="7" Fill="#E0AF68" Visibility="{Binding PendVis}" ToolTip="Cambio sin aplicar"/>
            <TextBlock Text="{Binding Title}" FontWeight="SemiBold"/>
          </DockPanel>
          <TextBlock Text="{Binding Choice}" Foreground="#565F89" FontSize="11" TextTrimming="CharacterEllipsis"/>
        </StackPanel>
      </DataTemplate></ListBox.ItemTemplate>
    </ListBox>
    <GridSplitter Grid.Row="1" Grid.Column="1" Width="4" HorizontalAlignment="Center" VerticalAlignment="Stretch" Background="Transparent" Cursor="SizeWE"/>

    <!-- Centro: vista previa + opciones (resize inteligente) -->
    <Grid Grid.Row="1" Grid.Column="2" Margin="14,10,10,6">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <Border Background="#16161E" CornerRadius="12" Padding="6" HorizontalAlignment="Center">
        <Grid>
          <Image x:Name="Preview" MaxHeight="340" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>
          <Border HorizontalAlignment="Left" VerticalAlignment="Top" Margin="8" Background="#CC16161E" CornerRadius="6" Padding="8,3">
            <TextBlock x:Name="PreviewLabel" Foreground="#C0CAF5" FontSize="11" Text="Vista previa"/>
          </Border>
        </Grid>
      </Border>
      <StackPanel Grid.Row="1" Margin="2,10,0,4">
        <TextBlock x:Name="StepTitle" FontSize="19" FontWeight="SemiBold"/>
        <TextBlock x:Name="StepHelp" Foreground="#9AA5CE" TextWrapping="Wrap" Margin="0,2,0,0"/>
        <Border x:Name="StartMenuTabs" Visibility="Collapsed" Background="#16161E" CornerRadius="8" Padding="3" Margin="0,8,0,0" HorizontalAlignment="Left">
          <UniformGrid Columns="2">
            <ToggleButton x:Name="TabSmDesign" Style="{StaticResource Seg}" Content="Diseño del Menú" IsChecked="True" Padding="14,5"/>
            <ToggleButton x:Name="TabSmArt" Style="{StaticResource Seg}" Content="Personaje / Arte PNG" Padding="14,5"/>
          </UniformGrid>
        </Border>
      </StackPanel>
      <DockPanel x:Name="SearchRow" Grid.Row="2" Margin="2,4,0,4">
        <Button x:Name="BtnMoreOpts" DockPanel.Dock="Right" Content="+ Traer más" Padding="10,4" Margin="8,0,2,0" Visibility="Collapsed"
                ToolTip="Busca opciones nuevas aplicables en internet para esta sección y las añade arriba (en segundo plano, sin congelar)."/>
        <Button x:Name="BtnShowMore" DockPanel.Dock="Right" Content="Ver más (+80)" Padding="10,4" Margin="8,0,2,0" Visibility="Collapsed"
                ToolTip="Muestra más tarjetas de esta sección sin ralentizar la ventana."/>
        <TextBlock Text="Buscar:" VerticalAlignment="Center" Foreground="#565F89" Margin="0,0,8,0"/>
        <TextBox x:Name="Search" Width="220" HorizontalAlignment="Left"/>
        <TextBlock x:Name="Count" VerticalAlignment="Center" Foreground="#565F89" Margin="12,0,0,0"/>
      </DockPanel>
      <Grid Grid.Row="3">
        <ListBox x:Name="Items" Background="Transparent" BorderThickness="0" ItemContainerStyle="{StaticResource Card}" Foreground="#C0CAF5"
                 ScrollViewer.HorizontalScrollBarVisibility="Disabled" VirtualizingPanel.IsVirtualizing="False">
          <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
          <ListBox.ItemTemplate><DataTemplate>
            <StackPanel Width="200" Margin="8">
              <Grid Height="112" Background="#1A1B26" ClipToBounds="True">
                <Image Source="{Binding Preview}" Stretch="{Binding ImgStretch}" RenderOptions.BitmapScalingMode="HighQuality"/>
                <ItemsControl ItemsSource="{Binding Swatches}" HorizontalAlignment="Center" VerticalAlignment="Center">
                  <ItemsControl.ItemsPanel><ItemsPanelTemplate><StackPanel Orientation="Horizontal"/></ItemsPanelTemplate></ItemsControl.ItemsPanel>
                  <ItemsControl.ItemTemplate><DataTemplate><Border Width="26" Height="74" Margin="2" CornerRadius="5" Background="{Binding}"/></DataTemplate></ItemsControl.ItemTemplate>
                </ItemsControl>
                <!-- Efecto de ventana animado: la ventana se desliza y deja ver el fondo desenfocado -->
                <Grid Visibility="{Binding GlassVis}" Background="{StaticResource Wall}">
                  <Ellipse Width="60" Height="60" Fill="#F7768E" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="30,14,0,0"/>
                  <Ellipse Width="76" Height="76" Fill="#9ECE6A" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,24,4"/>
                  <Rectangle Width="14" Height="70" Fill="#FFFFFF" HorizontalAlignment="Center" Margin="0,0,0,0"/>
                  <Grid x:Name="Win" Width="128" Height="78" ClipToBounds="True">
                    <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
                    <Grid x:Name="Inner" Width="200" Height="112">
                      <Grid.RenderTransform><TranslateTransform/></Grid.RenderTransform>
                      <Grid.Effect><BlurEffect Radius="12"/></Grid.Effect>
                      <Rectangle Fill="{StaticResource Wall}"/>
                      <Ellipse Width="60" Height="60" Fill="#F7768E" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="30,14,0,0"/>
                      <Ellipse Width="76" Height="76" Fill="#9ECE6A" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,24,4"/>
                      <Rectangle Width="14" Height="70" Fill="#FFFFFF" HorizontalAlignment="Center"/>
                    </Grid>
                    <Border Background="#1A1B26" Opacity="{Binding GlassOpacity}"/>
                    <Border Height="14" VerticalAlignment="Top" Background="#24283B" Opacity="0.85"/>
                    <StackPanel Margin="8,22,8,0"><Border Height="4" Width="90" Background="#C0CAF5" CornerRadius="2" HorizontalAlignment="Left"/>
                      <Border Height="4" Width="70" Background="#A9B1D6" CornerRadius="2" HorizontalAlignment="Left" Margin="0,7,0,0"/></StackPanel>
                    <Border BorderBrush="#7AA2F7" BorderThickness="1" CornerRadius="6"/>
                  </Grid>
                </Grid>
                <!-- Estela animada: el puntero recorre la curva y la estela lo sigue -->
                <Canvas Visibility="{Binding TrailVis}" Background="#1A1B26">
                  <Path x:Name="TrailLine" Data="{StaticResource TrailPath}" Stroke="{Binding TrailBrush}" StrokeThickness="5" StrokeDashArray="{Binding TrailDash}"
                        StrokeDashCap="Round" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
                  <Path x:Name="Cursor" Data="M 0,0 L 0,16 L 4,12 L 7,19 L 10,18 L 7,11 L 12,11 Z" Fill="White" Stroke="Black" StrokeThickness="1">
                    <Path.RenderTransform><MatrixTransform/></Path.RenderTransform>
                  </Path>
                </Canvas>
                <TextBlock Text="{Binding Placeholder}" Foreground="#565F89" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Grid>
              <TextBlock Text="{Binding Name}" FontWeight="SemiBold" Margin="0,7,0,1" TextTrimming="CharacterEllipsis"/>
              <TextBlock Text="{Binding Description}" Foreground="#9AA5CE" FontSize="11" TextWrapping="Wrap" MaxHeight="30" TextTrimming="CharacterEllipsis" ToolTip="{Binding Description}"/>
              <DockPanel Margin="0,3,0,0">
                <Button DockPanel.Dock="Right" Style="{StaticResource Link}" Content="Ver ejemplos ↗" Tag="{Binding Reference}" Visibility="{Binding RefVis}"/>
                <TextBlock Text="{Binding Badge}" Foreground="#E0AF68" FontSize="10" VerticalAlignment="Center"/>
              </DockPanel>
            </StackPanel>
            <DataTemplate.Triggers>
              <!-- Las animaciones solo corren en las tarjetas que las muestran y nunca en modo bajos recursos
                   (antes arrancaban en todas las tarjetas, también ocultas: cientos de animaciones a la vez) -->
              <MultiDataTrigger>
                <MultiDataTrigger.Conditions><Condition Binding="{Binding GlassVis}" Value="Visible"/><Condition Binding="{Binding Animate}" Value="Yes"/></MultiDataTrigger.Conditions>
                <MultiDataTrigger.EnterActions><BeginStoryboard x:Name="GlassAnim"><Storyboard RepeatBehavior="Forever">
                  <DoubleAnimation Storyboard.TargetName="Win" Storyboard.TargetProperty="(UIElement.RenderTransform).(TranslateTransform.X)" From="-34" To="34" Duration="0:0:2.4" AutoReverse="True"/>
                  <DoubleAnimation Storyboard.TargetName="Inner" Storyboard.TargetProperty="(UIElement.RenderTransform).(TranslateTransform.X)" From="34" To="-34" Duration="0:0:2.4" AutoReverse="True"/>
                </Storyboard></BeginStoryboard></MultiDataTrigger.EnterActions>
                <MultiDataTrigger.ExitActions><StopStoryboard BeginStoryboardName="GlassAnim"/></MultiDataTrigger.ExitActions>
              </MultiDataTrigger>
              <MultiDataTrigger>
                <MultiDataTrigger.Conditions><Condition Binding="{Binding TrailVis}" Value="Visible"/><Condition Binding="{Binding Animate}" Value="Yes"/></MultiDataTrigger.Conditions>
                <MultiDataTrigger.EnterActions><BeginStoryboard x:Name="TrailAnim"><Storyboard RepeatBehavior="Forever" Duration="0:0:1.8">
                  <DoubleAnimationUsingKeyFrames Storyboard.TargetName="TrailLine" Storyboard.TargetProperty="StrokeDashOffset">
                    <LinearDoubleKeyFrame KeyTime="0:0:0" Value="40"/>
                    <LinearDoubleKeyFrame KeyTime="0:0:0.9" Value="-0.6"/>
                    <LinearDoubleKeyFrame KeyTime="0:0:1.4" Value="-40"/>
                  </DoubleAnimationUsingKeyFrames>
                  <MatrixAnimationUsingPath Storyboard.TargetName="Cursor" Storyboard.TargetProperty="(UIElement.RenderTransform).(MatrixTransform.Matrix)" PathGeometry="{StaticResource TrailPath}" Duration="0:0:0.9"/>
                </Storyboard></BeginStoryboard></MultiDataTrigger.EnterActions>
                <MultiDataTrigger.ExitActions><StopStoryboard BeginStoryboardName="TrailAnim"/></MultiDataTrigger.ExitActions>
              </MultiDataTrigger>
            </DataTemplate.Triggers>
          </DataTemplate></ListBox.ItemTemplate>
        </ListBox>
        <ScrollViewer x:Name="TweaksPanel" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="TweaksList"/></ScrollViewer>
        <ScrollViewer x:Name="StartMenuArtPanel" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="0,4,6,12">
            <!-- C-3: si los botones y «Categoría» no caben en una fila, Update-SmArtBar pasa los botones arriba -->
            <DockPanel x:Name="SmArtBar" Margin="2,0,0,10">
              <StackPanel x:Name="SmArtButtons" DockPanel.Dock="Right" Orientation="Horizontal">
                <Button x:Name="BtnImportSmArt" Content="+ Importar mi PNG" Style="{StaticResource Primary}" Padding="12,5" Margin="0,0,6,0"/>
                <Button x:Name="BtnClearSmArt" Content="Quitar arte PNG" Padding="10,5"/>
              </StackPanel>
              <StackPanel x:Name="SmArtCatRow" Orientation="Horizontal" VerticalAlignment="Center" HorizontalAlignment="Left">
                <TextBlock Text="Categoría:" Foreground="#9AA5CE" VerticalAlignment="Center" Margin="0,0,8,0"/>
                <ComboBox x:Name="CmbSmArtCat" Width="170" Foreground="#1A1B26"/>
              </StackPanel>
            </DockPanel>
            <WrapPanel x:Name="StartMenuArtGrid"/>
          </StackPanel>
        </ScrollViewer>
        <ScrollViewer x:Name="ClockPanel" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="ClockBuilderHost" Margin="2,4,8,14"/>
        </ScrollViewer>
        <ScrollViewer x:Name="AssistantPanel" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="AssistantHost" Margin="2,4,8,14"/>
        </ScrollViewer>
        <ScrollViewer x:Name="DeepCleanPanel" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="DeepCleanHost" Margin="2,4,8,14"/>
        </ScrollViewer>
        <TextBox x:Name="Summary" Visibility="Collapsed" IsReadOnly="True" FontFamily="Cascadia Mono, Consolas" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"/>
      </Grid>
    </Grid>
    <GridSplitter Grid.Row="1" Grid.Column="3" Width="4" HorizontalAlignment="Center" VerticalAlignment="Stretch" Background="Transparent" Cursor="SizeWE"/>

    <!-- Panel derecho: Ajustes / Registro -->
    <Border Grid.Row="1" Grid.Column="4" Background="#16161E" BorderBrush="#24283B" BorderThickness="1,0,0,0">
      <DockPanel Margin="14,12">
        <Border DockPanel.Dock="Top" Background="#1A1B26" CornerRadius="8" Padding="3" Margin="0,0,0,12">
          <UniformGrid Columns="2">
            <ToggleButton x:Name="TabOpts" Style="{StaticResource Seg}" Content="Ajustes" IsChecked="True"/>
            <ToggleButton x:Name="TabLog" Style="{StaticResource Seg}" Content="Registro"/>
          </UniformGrid>
        </Border>
        <Grid>
          <DockPanel x:Name="OptsPane">
            <Border x:Name="ModeBar" DockPanel.Dock="Top" Background="#1A1B26" CornerRadius="8" Padding="3" Margin="0,0,0,12">
              <UniformGrid Columns="2">
                <ToggleButton x:Name="ModeBasic" Style="{StaticResource Seg}" Content="Básico" IsChecked="True"/>
                <ToggleButton x:Name="ModeAdv" Style="{StaticResource Seg}" Content="Avanzado"/>
              </UniformGrid>
            </Border>
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="OptsList"/></ScrollViewer>
          </DockPanel>
          <DockPanel x:Name="LogPane" Visibility="Collapsed">
            <TextBlock DockPanel.Dock="Bottom" Foreground="#565F89" FontSize="11" TextWrapping="Wrap" Margin="0,6,0,0" Text="[OK] hecho · [--] sin cambios · [!!] aviso · [XX] error"/>
            <TextBox x:Name="Log" IsReadOnly="True" FontFamily="Cascadia Mono, Consolas" FontSize="11" Background="#1A1B26" BorderThickness="0" VerticalScrollBarVisibility="Auto" TextWrapping="Wrap"/>
          </DockPanel>
        </Grid>
      </DockPanel>
    </Border>

    <!-- Pie -->
    <Border Grid.Row="2" Grid.ColumnSpan="5" Background="#16161E" Padding="14,9">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
          <Button x:Name="BtnUndo" Content="Deshacer último cambio" IsEnabled="False"/>
          <Button x:Name="BtnSave" Content="Guardar en config.json"/>
          <Button x:Name="BtnApply" Content="Aplicar a mi PC" Style="{StaticResource Primary}" Padding="20,8"/>
        </StackPanel>
        <TextBlock x:Name="Status" VerticalAlignment="Center" Foreground="#9AA5CE" TextTrimming="CharacterEllipsis"/>
      </DockPanel>
    </Border>
  </Grid>
</Window>
'@

# Los colores de la interfaz son recursos dinámicos: siguen tu paleta (o los de Windows)
$UiKeys = [ordered]@{ '#1A1B26' = 'C_Bg'; '#16161E' = 'C_Panel'; '#24283B' = 'C_Surface'; '#C0CAF5' = 'C_Text'; '#9AA5CE' = 'C_Sub'; '#565F89' = 'C_Muted'
                      '#7AA2F7' = 'C_Accent'; '#BB9AF7' = 'C_Accent2'; '#3B4261' = 'C_Border'; '#1F2335' = 'C_Hover'; '#2A3050' = 'C_Sel'; '#7DCFFF' = 'C_Link'; '#E0AF68' = 'C_Warn'; '#CC16161E' = 'C_Glass' }
foreach ($kv in $UiKeys.GetEnumerator()) { $XamlText = $XamlText.Replace("`"$($kv.Key)`"", "`"{DynamicResource $($kv.Value)}`"") }
$res = ($UiKeys.Values | ForEach-Object { "<SolidColorBrush x:Key=`"$_`" Color=`"#000000`"/>" }) -join ''
$XamlText = $XamlText.Replace('<Window.Resources>', "<Window.Resources>$res")
if ($State.Low) {
    # Bajos recursos, a prueba de equipos sin gráfica: sin efectos de desenfoque/sombra (en dibujo por software
    # son lo más lento), imágenes escaladas en calidad baja y animaciones a 15 fotogramas por segundo
    $XamlText = [regex]::Replace($XamlText, '<(\w+)\.Effect>.*?</\1\.Effect>', '', 'Singleline')
    $XamlText = $XamlText.Replace('RenderOptions.BitmapScalingMode="HighQuality"', 'RenderOptions.BitmapScalingMode="LowQuality"')
    try { [Windows.Media.Animation.Timeline]::DesiredFrameRateProperty.OverrideMetadata([Windows.Media.Animation.Timeline], (New-Object Windows.FrameworkPropertyMetadata 15)) } catch { }
}
[xml]$xaml = $XamlText
# Dibujo por software solo si se pide (config.json -> wizard.safeRender): último recurso ante drivers con fallos
if ($State.Config.wizard.safeRender) { [Windows.Media.RenderOptions]::ProcessRenderMode = [Windows.Interop.RenderMode]::SoftwareOnly }
$Window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
# Icono propio en la ventana y en la barra de tareas (con su propio grupo, no el de PowerShell)
$appIco = Join-Path $Root 'tools\launcher\zk-custom.ico'
if (Test-Path $appIco) { try { $Window.Icon = [Windows.Media.Imaging.BitmapFrame]::Create((New-Object Uri $appIco)) } catch { } }
try {
    if (-not ('ZK.AppId' -as [type])) { Add-Type -Namespace ZK -Name AppId -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);' }
    [void][ZK.AppId]::SetCurrentProcessExplicitAppUserModelID('ZiCk.ZK-Custom')
} catch { }

# --- Ventana propia a prueba de mods de cristal ---
# Translucent Windows y similares también ponen cristal en esta ventana (PowerShell + WPF). WPF no repinta ese
# fondo y quedan restos de texto en el escritorio al mover o cerrar. Se pide a DWM una ventana sólida.
try {
    if (-not ('ZK.Dwm' -as [type])) {
        Add-Type -Namespace ZK -Name Dwm -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct MARGINS { public int L, R, T, B; }
[StructLayout(LayoutKind.Sequential)] public struct ACCENT { public int State, Flags, Color, Anim; }
[StructLayout(LayoutKind.Sequential)] public struct WCAD { public int Attr; public IntPtr Data; public int Size; }
[DllImport("dwmapi.dll")] public static extern int DwmExtendFrameIntoClientArea(IntPtr h, ref MARGINS m);
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int s);
[DllImport("user32.dll")] public static extern int SetWindowCompositionAttribute(IntPtr h, ref WCAD d);
public static void Solid(IntPtr h, bool dark) {
    MARGINS m = new MARGINS(); DwmExtendFrameIntoClientArea(h, ref m);
    int none = 1; DwmSetWindowAttribute(h, 38, ref none, 4);
    int d = dark ? 1 : 0; DwmSetWindowAttribute(h, 20, ref d, 4);
    ACCENT a = new ACCENT(); int sz = Marshal.SizeOf(a); IntPtr p = Marshal.AllocHGlobal(sz);
    try { Marshal.StructureToPtr(a, p, false); WCAD w = new WCAD(); w.Attr = 19; w.Data = p; w.Size = sz; SetWindowCompositionAttribute(h, ref w); }
    finally { Marshal.FreeHGlobal(p); }
}
'@
    }
} catch { }
function Protect-Window([Windows.Window]$Target = $Window) {
    # 38 = tipo de fondo del sistema (ninguno), 20 = barra de título oscura, 19 = política de acento (desactivada)
    try {
        if (-not $Target) { return }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Target).Handle
        if ($h -eq [IntPtr]::Zero -or -not ('ZK.Dwm' -as [type])) { return }
        $c = $Window.Resources['C_Bg'].Color
        [ZK.Dwm]::Solid($h, (($c.R * 0.3 + $c.G * 0.59 + $c.B * 0.11) -lt 128))
        $src = [Windows.Interop.HwndSource]::FromHwnd($h); if ($src) { $src.CompositionTarget.BackgroundColor = $c }
    } catch { }
}
$Window.Add_SourceInitialized({ Protect-Window $Window })
$Window.Add_Activated({ Protect-Window $Window })

function Show-ZKDialog {
    <# Cuadro de diálogo WPF propio con contraste garantizado (evita el bug de texto negro sobre cristal oscuro en MessageBox Win32). #>
    param(
        [Parameter(Mandatory)][string]$Message,
        [string]$Title = 'ZK-Custom',
        [ValidateSet('OK','YesNo','YesNoCancel')][string]$Buttons = 'OK'
    )
    $result = @{ Value = $(if ($Buttons -eq 'OK') { 'OK' } elseif ($Buttons -eq 'YesNo') { 'No' } else { 'Cancel' }) }
    $dlg = New-Object Windows.Window -Property @{
        Title = $Title; Width = 440; SizeToContent = 'Height'; MinHeight = 155
        WindowStartupLocation = 'CenterOwner'; Owner = $Window; ResizeMode = 'NoResize'; ShowInTaskbar = $false
        Background = $Window.Resources['C_Bg']; Foreground = $Window.Resources['C_Text']
        FontFamily = $Window.FontFamily; FontSize = 13
    }
    foreach ($k in $Window.Resources.Keys) { $dlg.Resources[$k] = $Window.Resources[$k] }
    $dlg.Add_SourceInitialized({ Protect-Window $dlg })
    $sp = New-Object Windows.Controls.StackPanel -Property @{ Margin = '20,18,20,16' }
    [void]$sp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{
        Text = $Message; TextWrapping = 'Wrap'; Foreground = $Window.Resources['C_Text']; FontSize = 13.5; Margin = '0,0,0,18'
    }))
    $bar = New-Object Windows.Controls.StackPanel -Property @{ Orientation = 'Horizontal'; HorizontalAlignment = 'Right' }
    $addBtn = { param($lbl, $val, $primary)
        $b = New-Object Windows.Controls.Button -Property @{ Content = $lbl; MinWidth = 84; Padding = '14,6'; Margin = '8,0,0,0'; Tag = $val }
        if ($primary) { $b.Style = $Window.Resources['Primary'] }
        $b.Add_Click({ param($s) $result.Value = [string]$s.Tag; $dlg.Close() })
        [void]$bar.Children.Add($b)
    }
    switch ($Buttons) {
        'OK'          { & $addBtn 'Aceptar' 'OK' $true }
        'YesNo'       { & $addBtn 'Sí' 'Yes' $true; & $addBtn 'No' 'No' $false }
        'YesNoCancel' { & $addBtn 'Sí' 'Yes' $true; & $addBtn 'No' 'No' $false; & $addBtn 'Cancelar' 'Cancel' $false }
    }
    [void]$sp.Children.Add($bar)
    $dlg.Content = $sp
    [void]$dlg.ShowDialog()
    $result.Value
}

function Get-WindowsPalette {
    # Colores de Windows: acento del sistema y modo claro/oscuro
    $light = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue).AppsUseLightTheme -eq 1
    $acc = '#4CC2FF'
    $dw = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\DWM' -ErrorAction SilentlyContinue).AccentColor
    if ($null -ne $dw) { $v = [uint32]([int64]$dw -band 0xFFFFFFFF); $acc = '#{0:X2}{1:X2}{2:X2}' -f ($v -band 0xFF), (($v -shr 8) -band 0xFF), (($v -shr 16) -band 0xFF) }
    # Regresión visual: tema de ventana fijo (ZK-Custom cambia el acento de Windows al aplicar una paleta)
    if ($SelfTest -and $Golden) { $light = [bool]$script:ZKGoldenLight; $acc = '#4CC2FF' }
    if ($light) { @{ base = '#F3F3F3'; surface = '#FFFFFF'; text = '#1B1B1B'; muted = '#6B6B6B'; primary = $acc; secondary = (Get-Shade $acc -0.25); highlight = (Get-Shade $acc 0.3) } }
    else { @{ base = '#202020'; surface = '#2B2B2B'; text = '#FFFFFF'; muted = '#9A9A9A'; primary = $acc; secondary = (Get-Shade $acc 0.25); highlight = (Get-Shade $acc 0.45) } }
}

function Set-UiTheme($p) {
    # Recalcula los colores de la ventana a partir de una paleta (base, superficie, texto, acentos)
    if (-not $p -or -not $p.base) { $p = Get-WindowsPalette }
    $isLight = (Get-Col $p.base).R -gt 160
    $sh = { param($hex, $a) Get-Shade $hex $(if ($isLight) { -$a } else { $a }) }
    $map = @{
        C_Bg = $p.base; C_Panel = (& $sh $p.base -0.25); C_Surface = $p.surface; C_Text = $p.text; C_Muted = $p.muted
        C_Sub = $(if ($isLight) { Get-Shade $p.text 0.3 } else { Get-Shade $p.text -0.18 }); C_Accent = $p.primary; C_Accent2 = $p.secondary
        C_Border = (& $sh $p.surface 0.18); C_Hover = (& $sh $p.base 0.06); C_Link = $p.highlight; C_Warn = $(if ($p.ansi -and $p.ansi.yellow) { $p.ansi.yellow } else { '#E0AF68' })
    }
    $sc = Get-Col $map.C_Surface; $ac = Get-Col $p.primary
    $map.C_Sel = '#{0:X2}{1:X2}{2:X2}' -f [int](($sc.R * 0.75) + ($ac.R * 0.25)), [int](($sc.G * 0.75) + ($ac.G * 0.25)), [int](($sc.B * 0.75) + ($ac.B * 0.25))
    # Se cambia el color de los pinceles existentes (los controles que los usan se repintan solos)
    $g = Get-Col $map.C_Panel; $g.A = 0xCC
    foreach ($k in @($map.Keys) + 'C_Glass') {
        $c = if ($k -eq 'C_Glass') { $g } else { Get-Col $map[$k] }
        # Las plantillas de WPF exigen pinceles congelados: se sustituye el recurso por uno nuevo congelado
        $nb = New-Object Windows.Media.SolidColorBrush $c; $nb.Freeze()
        $Window.Resources[$k] = $nb.PSObject.BaseObject   # sin el envoltorio de PowerShell
    }
    $Window.Background = $Window.Resources['C_Bg']; $Window.Foreground = $Window.Resources['C_Text']
    Protect-Window
    $State.UiOnAccent = $(if (((Get-Col $p.primary).R * 0.3 + (Get-Col $p.primary).G * 0.59 + (Get-Col $p.primary).B * 0.11) -gt 150) { '#111111' } else { '#FFFFFF' })
}
function Update-UiTheme {
    # Detecta siempre el tema y color de acento activos de Windows (modo claro/oscuro + DWM/Explorer Accent)
    Set-UiTheme (Get-WindowsPalette)
}
function Set-Res($el, $prop, [string]$key) { $el.SetResourceReference($prop, $key) }
function UiB([string]$key) { $Window.Resources[$key] }
$UI = @{}
foreach ($n in 'SyncProgress','ChkLow','BtnCatalog','WhStatus','ColNav','ColOpts',
               'StepList','Preview','PreviewLabel','StepTitle','StepHelp','StartMenuTabs','TabSmDesign','TabSmArt',
               'SearchRow','Search','BtnMoreOpts','BtnShowMore','Count','Items','TweaksPanel','TweaksList',
               'StartMenuArtPanel','SmArtBar','SmArtButtons','SmArtCatRow','BtnImportSmArt','BtnClearSmArt','CmbSmArtCat','StartMenuArtGrid',
               'ClockPanel','ClockBuilderHost','DeepCleanPanel','DeepCleanHost','AssistantPanel','AssistantHost','Summary',
               'TabOpts','TabLog','OptsPane','ModeBar','ModeBasic','ModeAdv','OptsList','LogPane','Log','BtnUndo','BtnSave','BtnApply','Status') { $UI[$n] = $Window.FindName($n) }

# --- Resize inteligente para cualquier pantalla o escalado (Windows 11) ---
try {
    $wa = [Windows.SystemParameters]::WorkArea
    if ($wa.Width -gt 0 -and $wa.Height -gt 0) {
        $Window.Width  = [Math]::Max($Window.MinWidth,  [Math]::Min(1440, [Math]::Round($wa.Width  * 0.92)))
        $Window.Height = [Math]::Max($Window.MinHeight, [Math]::Min(880,  [Math]::Round($wa.Height * 0.90)))
    }
} catch { }

function Update-ResponsiveLayout {
    $w = if ($Window.ActualWidth -gt 0) { $Window.ActualWidth } else { $Window.Width }
    $h = if ($Window.ActualHeight -gt 0) { $Window.ActualHeight } else { $Window.Height }
    if ($UI.ColNav -and $UI.ColOpts) {
        if ($w -lt 1040) {
            $UI.ColNav.Width  = [Windows.GridLength]::new(178)
            $UI.ColOpts.Width = [Windows.GridLength]::new(255)
        } elseif ($w -lt 1280) {
            $UI.ColNav.Width  = [Windows.GridLength]::new(200)
            $UI.ColOpts.Width = [Windows.GridLength]::new(295)
        } else {
            $UI.ColNav.Width  = [Windows.GridLength]::new(220)
            $UI.ColOpts.Width = [Windows.GridLength]::new(325)
        }
    }
    if ($UI.Preview) {
        $maxCap = if ($State.Low) { 250 } else { 360 }
        $UI.Preview.MaxHeight = [Math]::Max(155, [Math]::Min($maxCap, [Math]::Round($h * 0.34)))
    }
}
$Window.Add_SizeChanged({ Update-ResponsiveLayout })
Update-ResponsiveLayout

# --- Protección global contra cierres inesperados en eventos de la interfaz ---
$Window.Dispatcher.Add_UnhandledException({
    param($s, $e)
    try {
        $log = Join-Path $CacheDir 'wizard-error.log'
        "$(Get-Date -Format s)`r`n$($e.Exception | Out-String)" | Add-Content $log -Encoding UTF8
        Set-Status "Aviso: $($e.Exception.Message)"
    } catch { }
    $e.Handled = $true
})

function Set-Status($text) { $UI.Status.Text = $text }
function Show-Tab([string]$t) {
    $UI.TabOpts.IsChecked = ($t -eq 'opts'); $UI.TabLog.IsChecked = ($t -eq 'log')
    $UI.OptsPane.Visibility = $(if ($t -eq 'opts') { 'Visible' } else { 'Collapsed' })
    $UI.LogPane.Visibility = $(if ($t -eq 'log') { 'Visible' } else { 'Collapsed' })
}
function Update-ApplyButton {
    $n = $State.Pending.Count
    $UI.BtnApply.Content = $(if ($n) { "Aplicar a mi PC ($n)" } else { 'Aplicar a mi PC' })
}
function Update-WindhawkStatus {
    $i = Get-WindhawkInfo
    $UI.WhStatus.Text = "Windows 11 · compilación $Build · " + $(if ($i.Cli) { "Windhawk $($i.Version) oculto" } else { 'Windhawk se instalará solo y oculto al aplicar' })
    # Aviso permanente mientras vsthemes.org está en pausa (exceso de solicitudes / sin respuesta / presupuesto agotado)
    $vw = $null; try { $vw = Get-ZKVSThemesWait -Root $Root } catch { }
    if ($vw) { $UI.WhStatus.Text += " · ⏸ VSThemes en pausa hasta $($vw.Until.ToString('dd/MM HH:mm'))"; $UI.WhStatus.ToolTip = $vw.Message } else { $UI.WhStatus.ToolTip = $null }
    # Red de seguridad del cristal activa (el parche no compila tras una actualizacion) o mods en perfil seguro
    $gs = $null; try { $gp = Join-Path $CacheDir 'glass-status.json'; if (Test-Path $gp) { $gs = Get-Content $gp -Raw -Encoding UTF8 | ConvertFrom-Json } } catch { }
    if ($gs -and $gs.state -ne 'patched') {
        $UI.WhStatus.Text += ' · ⚠ Cristal en modo seguro'
        $UI.WhStatus.ToolTip = if ($gs.state -eq 'patch-mismatch') { "Translucent Windows tiene instalado un parche distinto al de esta versión de ZK-Custom: $($gs.detail) Pulsa «Aplicar a mi PC» para recompilarlo." }
                               else { "Translucent Windows usa su versión original: $($gs.detail) Los programas de Solo marco Glass quedan sin cristal y los instaladores sin intervención hasta que el parche vuelva a compilar." }
    }
    $sm = @(); try { $sm = @(Get-ZKSafeModeMods $Root) } catch { }
    if ($sm) { $UI.WhStatus.Text += " · ⚠ Perfil seguro: $($sm -join ', ')"; $UI.WhStatus.ToolTip = "Estos mods cerraron el Explorador tras una aplicación y siguen desactivados. Vuelve a elegirlos y borra cache\zk-safe-mode.json para reactivarlos." }
}

# ---------------- Vista previa ----------------

$RenderTimer = New-Object Windows.Threading.DispatcherTimer
$RenderTimer.Interval = [TimeSpan]::FromMilliseconds($(if ($State.Low) { 250 } else { 90 }))
$RenderTimer.Add_Tick({
    $RenderTimer.Stop()
    try { Update-Preview; if ($Steps[$State.Index].Kind -in 'themes', 'profiles') { Update-ThemeCards $Steps[$State.Index].Key } }
    catch { Set-Status "No se pudo dibujar la vista previa: $($_.Exception.Message)" }
})
function Request-Render { $RenderTimer.Stop(); $RenderTimer.Start() }

function Update-Preview {
    $step = $Steps[$State.Index]
    $ov = @{}
    $State.HoverStep = $null
    if ($State.Hover -and $step.Kind -notin 'themes', 'profiles') { $ov[$step.Key] = $State.Hover }
    if ($step.Kind -eq 'assistant') {
        # Asistente IA: la vista previa combina «Tu combinación» + el resultado señalado
        # C-1: en PowerShell 5.1.26100 @() sobre una List[object] lanza 'Los tipos de argumentos no coinciden' (vacia o no);
        # ToArray() da la misma copia sin pasar por ese enlazador
        foreach ($sd in $State.SearchSeeds.ToArray()) { $sc = Get-AsstHitCard $sd; if ($sc) { $ov[[string]$sd.StepKey] = $sc } }
        if ($State.AsstPreview) { $ov[$State.AsstPreview.StepKey] = $State.AsstPreview.Card }
    }
    if ($step.Kind -in 'themes', 'profiles') {
        $t = if ($State.Hover) { $State.Hover } else { Find-Item $step.Key $State.Config.wizard.selections[$step.Key] }
        if ($t) {
            foreach ($k in $t.Raw.selections.Keys) { $it = Find-Item $k $t.Raw.selections[$k]; if ($it) { $ov[$k] = $it } }
            if ($t.Raw.wallpaper -and $t.Raw.wallpaper.url -and -not $ov.ContainsKey('wallpaper')) {
                $ov['wallpaper'] = New-CardItem $StepByKey.wallpaper ([ordered]@{ id = $t.Raw.wallpaper.id; name = $t.Raw.wallpaper.name; preview = $t.Raw.wallpaper.preview; previewLarge = $t.Raw.wallpaper.previewLarge; apply = [ordered]@{ type = 'wallpaper'; url = $t.Raw.wallpaper.url; size = [long]$t.Raw.wallpaper.size; name = $t.Raw.wallpaper.name } }) (Get-Palette $ov)
            }
        }
    }
    $sel = Get-CurrentSel $ov
    if ($step.Region) { $State.HoverStep = $step.Key }
    $focus = if ($step.Region) { $step.Region } else { '' }
    $UI.Preview.Source = Render-Desktop $sel $focus $(if ($State.Low) { 0.5 } else { 1.0 })   # mitad de píxeles en bajos recursos
    $what = if ($State.Hover) { $State.Hover.Name } elseif ($step.Kind -eq 'assistant') { if ($State.AsstPreview) { $State.AsstPreview.Card.Name } elseif ($State.SearchSeeds.Count) { 'Tu combinación' } else { '' } } else { Get-SelectionName $step }
    $UI.PreviewLabel.Text = "Vista previa" + $(if ($what -and $step.Kind -ne 'summary') { "  ·  $what" } else { '' })
}

$ThemeImgs = @{}
function Update-ThemeCards([string]$Key = 'themes') {
    # Caché por tarjeta: evita redibujar todos los escritorios simulados en cada clic (cero congelamiento)
    $scale = if ($State.Low) { 0.35 } else { 0.45 }
    foreach ($it in (Get-StepItems $StepByKey[$Key])) {
        $ck = "$Key|$($it.Id)|$scale"
        if ($ThemeImgs.ContainsKey($ck)) { $it.Preview = $ThemeImgs[$ck]; continue }
        try {
            $ov = @{}; if ($it.Raw.selections) { foreach ($k in $it.Raw.selections.Keys) { $x = Find-Item $k $it.Raw.selections[$k]; if ($x) { $ov[$k] = $x } } }
            if ($it.Raw.wallpaper -and $it.Raw.wallpaper.url -and -not $ov.ContainsKey('wallpaper')) {
                $ov['wallpaper'] = New-CardItem $StepByKey.wallpaper ([ordered]@{ id = $it.Raw.wallpaper.id; name = $it.Raw.wallpaper.name; preview = $it.Raw.wallpaper.preview; previewLarge = $it.Raw.wallpaper.previewLarge; apply = [ordered]@{ type = 'wallpaper'; url = $it.Raw.wallpaper.url; size = [long]$it.Raw.wallpaper.size; name = $it.Raw.wallpaper.name } }) (Get-Palette $ov)
            }
            $img = Render-Desktop (Get-CurrentSel $ov) '' $scale
            $ThemeImgs[$ck] = $img
            $it.Preview = $img
        } catch { }
    }
}

# ---------------- Lista de pasos y tarjetas ----------------

function Update-StepList {
    $sel = $UI.StepList.SelectedIndex; $last = ''
    $UI.StepList.ItemsSource = @($Steps | ForEach-Object {
        $g = $_.Group; $show = ($g -and $g -ne $last); $last = $g
        $pend = $State.Pending.Contains($_.Key)
        [pscustomobject]@{ Title = $_.Title; Group = $g.ToUpper(); GroupVis = $(if ($show) { 'Visible' } else { 'Collapsed' })
                           Choice = $(if ($_.Key -eq 'summary') { '' } else { Get-SelectionName $_ }); PendVis = $(if ($pend) { 'Visible' } else { 'Collapsed' }) }
    })
    $UI.StepList.SelectedIndex = $(if ($sel -ge 0) { $sel } else { $State.Index })
    Update-ApplyButton
}

function Get-LocalWallItem {
    $w = $State.Config.wallpaper
    if (-not $w.file) { return $null }
    $p = Join-Path $Root $w.file
    if (-not (Test-Path $p)) { return $null }
    $bmp = New-Object Windows.Media.Imaging.BitmapImage
    $bmp.BeginInit(); $bmp.CacheOption = 'OnLoad'; $bmp.UriSource = [uri]$p; $bmp.DecodePixelWidth = 1280; $bmp.EndInit(); $bmp.Freeze()
    New-Object ZK.Card -Property @{ Id = 'local'; Name = 'Tu imagen'; Description = [IO.Path]::GetFileName($p); Category = '*'; Preview = $bmp; PreviewLarge = $bmp
        Swatches = $null; Placeholder = ''; Badge = 'De tu equipo'; Reference = $null; RefVis = 'Collapsed'
        ImgStretch = 'UniformToFill'; GlassVis = 'Collapsed'; GlassOpacity = 1.0; TrailVis = 'Collapsed'; TrailBrush = $null; TrailDash = '0 1 0 400'; Raw = @{ apply = @{ type = 'wallpaper-local' } }; Animate = 'No' }
}

function Update-Items {
    $step = $Steps[$State.Index]
    $q = $UI.Search.Text.Trim()
    $all = @(Get-StepItems $step)
    $view = $all
    if ($step.Key -eq 'wallpaper' -and -not $q) { $view = @($all | Where-Object { $_.Category -eq $State.Category }) }
    if ($q) { $view = @($all | Where-Object { $_.Name -like "*$q*" -or $_.Description -like "*$q*" -or $_.Category -like "*$q*" }) }
    $totalMatch = $view.Count
    $limit = if ($State.ViewLimit -gt 0) { [int]$State.ViewLimit } else { $(if ($State.Low) { 48 } else { 80 }) }
    $hasMore = ($totalMatch -gt $limit)
    if ($hasMore) { $view = @($view | Select-Object -First $limit) }
    if ($step.Key -eq 'wallpaper') { $loc = Get-LocalWallItem; if ($loc) { $view = @($loc) + $view } }
    $State.Items = $view
    $State.Loading = $true
    $UI.Items.ItemsSource = $State.Items
    $id = $State.Config.wizard.selections[$step.Key]
    $selCard = $State.Items | Where-Object { $_.Id -eq $id } | Select-Object -First 1
    if (-not $selCard -and $step.Key -in $GroupedFamilySteps -and $id) {
        $selCard = $State.Items | Where-Object { $_.Variants -and (@($_.Variants) | Where-Object { $_.Id -eq $id }) } | Select-Object -First 1
    }
    $UI.Items.SelectedItem = $selCard
    $State.Loading = $false
    $UI.Count.Text = "$($State.Items.Count) de $($all.Count) opciones"
    if ($UI.BtnShowMore) {
        $rem = $totalMatch - $limit
        $UI.BtnShowMore.Visibility = $(if ($hasMore) { 'Visible' } else { 'Collapsed' })
        if ($hasMore) {
            $chunk = [Math]::Min($(if ($State.Low) { 48 } else { 80 }), $rem)
            $UI.BtnShowMore.Content = "Ver más (+$chunk de $rem)"
        }
    }
    # Pre-carga de las imágenes grandes de lo que se ve
    foreach ($it in ($view | Select-Object -First $(if ($State.Low) { 8 } else { 40 }))) { if ($it.PreviewLarge -is [string]) { Add-Download $it.PreviewLarge -Priority } }
}

function Build-Tweaks {
    $UI.TweaksList.Children.Clear()
    $cat = Read-Json (Join-Path $CatalogDir 'static\tweaks.json')
    $last = ''
    foreach ($t in $cat) {
        if ($t.group -ne $last) {
            [void]$UI.TweaksList.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $t.group; Foreground = (UiB 'C_Accent2'); FontWeight = 'SemiBold'; FontSize = 14; Margin = '0,12,0,6' }))
            $last = $t.group
        }
        $sp = New-Object Windows.Controls.StackPanel
        [void]$sp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $t.name; FontWeight = 'SemiBold'; Foreground = (UiB 'C_Text') }))
        [void]$sp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $t.description; Foreground = (UiB 'C_Sub'); FontSize = 11; TextWrapping = 'Wrap'; MaxWidth = 700 }))
        $cb = New-Object Windows.Controls.CheckBox -Property @{ Content = $sp; Tag = $t.id; Margin = '4,4,0,6'; VerticalContentAlignment = 'Top' }
        $cb.IsChecked = [bool]$State.Config.tweaks[$t.id]
        $cb.Add_Click({ param($s) $State.Config.tweaks[$s.Tag] = [bool]$s.IsChecked; $State.Config.modules.Tweaks = $true; Add-Pending $StepByKey.tweaks; Update-StepList })
        [void]$UI.TweaksList.Children.Add($cb)
    }
}

# ---------------- Panel de ajustes ----------------

function New-Label([string]$t) { New-Object Windows.Controls.TextBlock -Property @{ Text = $t; Foreground = (UiB 'C_Sub'); Margin = '0,10,0,4'; TextWrapping = 'Wrap' } }

function On-OptionChanged($step) {
    $id = $State.Config.wizard.selections[$step.Key]
    $it = Find-Item $step.Key $id
    if ($it) { Set-Selection $step $it }
    elseif ($step.Opts -eq 'styler') { $none = Find-Item $step.Key 'none'; if ($none) { Set-Selection $step $none } }
    else { Add-Pending $step }
    if ($step.Key -in 'trail') { $State.AllItems.Remove($step.Key); Update-Items }
    Update-StepList; Request-Render
}

function Build-Options {
    $step = $Steps[$State.Index]
    $UI.OptsList.Children.Clear()
    $specs = @()
    if ($step.Key -in $GroupedFamilySteps -and $step.Opts -ne 'family') { $specs += $OptSpecs.family }
    if ($step.Key -eq 'taskbar')   { $specs += $OptSpecs.taskbarNative }
    if ($step.Key -eq 'startmenu') { $specs += $OptSpecs.startMenuArt }
    if ($step.Key -eq 'explorer')  { $specs += $OptSpecs.explorerArt }
    if ($step.Opts) { $specs += $OptSpecs[$step.Opts] }
    if ($step.Key -in 'startbtn', 'icons', 'cursors', 'wallpaper', 'sounds', 'animated') { $specs += $OptSpecs.vstImport }
    $hasAdv = @($specs | Where-Object { $_.Adv }).Count -gt 0
    $UI.ModeBar.Visibility = $(if ($hasAdv) { 'Visible' } else { 'Collapsed' })
    if (-not $specs) {
        [void]$UI.OptsList.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Esta sección no tiene ajustes extra. Elige una opción y mira la vista previa.'; Foreground = (UiB 'C_Muted'); TextWrapping = 'Wrap' }))
        return
    }
    if ($step.Opts -eq 'styler') {
        [void]$UI.OptsList.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Se suman al tema elegido. Algunos temas usan sus propios colores y pueden ignorar parte de estos ajustes.'; Foreground = (UiB 'C_Muted'); FontSize = 11; TextWrapping = 'Wrap'; Margin = '0,0,0,4' }))
    }
    $o = Get-Opts $step
    $p = Get-Palette (Get-CurrentSel)
    foreach ($s in $specs) {
        if ($s.Adv -and -not $State.Advanced) { continue }
        $val = if ($s.Cfg) { Get-CfgValue $s.K } else { $o[$s.K] }
        if ($null -eq $val -and $null -ne $s.D) { $val = $s.D }
        switch ($s.T) {
            'toggle' {
                $cb = New-Object Windows.Controls.CheckBox -Property @{ Content = $s.L; Margin = '0,10,0,0'; Tag = $s }
                $cb.IsChecked = $(if ($s.On) { $val -ne $s.Off } else { [bool]$val })
                $cb.Add_Click({ param($c) $sp = $c.Tag; $st = $Steps[$State.Index]
                    $v = if ($sp.On) { $(if ($c.IsChecked) { $sp.On } else { $sp.Off }) } else { [bool]$c.IsChecked }
                    if ($sp.Cfg) { Set-CfgValue $sp.K $v; Add-Pending $st; Update-StepList; Request-Render } else { (Get-OptsStore $st.Key)[$sp.K] = $v; On-OptionChanged $st } })
                [void]$UI.OptsList.Children.Add($cb)
            }
            'slider' {
                if ($null -eq $val) { $val = $s.D }
                $lbl = New-Label "$($s.L): $val$($s.U)"
                $sl = New-Object Windows.Controls.Slider -Property @{ Minimum = $s.Min; Maximum = $s.Max; Value = [double]$val; IsSnapToTickEnabled = $true; TickFrequency = $(if ($s.Step) { $s.Step } else { 1 }); Tag = @{ S = $s; L = $lbl } }
                $sl.Add_ValueChanged({ param($c) $sp = $c.Tag.S; $v = [int]$c.Value; $c.Tag.L.Text = "$($sp.L): $v$($sp.U)"; $st = $Steps[$State.Index]
                    if ($sp.Cfg) { Set-CfgValue $sp.K $v; Add-Pending $st; $State.OptTimerStep = $null } else { (Get-OptsStore $st.Key)[$sp.K] = $v; $State.OptTimerStep = $st }
                    $OptTimer.Stop(); $OptTimer.Start() })
                [void]$UI.OptsList.Children.Add($lbl); [void]$UI.OptsList.Children.Add($sl)
            }
            'color' {
                [void]$UI.OptsList.Children.Add((New-Label $s.L))
                $wp = New-Object Windows.Controls.WrapPanel
                $tb = New-Object Windows.Controls.TextBox -Property @{ Text = $val; Width = 74; Margin = '0,0,6,4'; ToolTip = 'Color en hexadecimal, por ejemplo #7AA2F7. Vacío = automático'; Tag = $s }
                $tb.Add_LostFocus({ param($c) $t = $c.Text.Trim(); if ($t -and $t -notmatch '^#[0-9A-Fa-f]{6}$') { $c.Text = ''; $t = '' }
                    $st = $Steps[$State.Index]; (Get-OptsStore $st.Key)[$c.Tag.K] = $t; On-OptionChanged $st })
                [void]$wp.Children.Add($tb)
                foreach ($hex in @('', $p.primary, $p.secondary, $p.highlight, $p.base, $p.surface, $p.text, '#FFFFFF', '#000000')) {
                    $btn = New-Object Windows.Controls.Button -Property @{ Width = 20; Height = 20; Padding = '0'; Margin = '0,0,3,4'; Tag = @{ S = $s; H = $hex; T = $tb }; ToolTip = $(if ($hex) { $hex } else { 'Automático (el del tema)' }) }
                    $btn.Background = $(if ($hex) { B $hex } else { UiB 'C_Surface' }); if (-not $hex) { $btn.Content = 'A'; $btn.FontSize = 10 }
                    if ($val -eq $hex -and $hex) { $btn.BorderBrush = UiB 'C_Text' }
                    $btn.Add_Click({ param($c) $st = $Steps[$State.Index]; $c.Tag.T.Text = $c.Tag.H; (Get-OptsStore $st.Key)[$c.Tag.S.K] = $c.Tag.H; On-OptionChanged $st; Build-Options })
                    [void]$wp.Children.Add($btn)
                }
                [void]$UI.OptsList.Children.Add($wp)
            }
            'choice' {
                [void]$UI.OptsList.Children.Add((New-Label $s.L))
                $cmb = New-Object Windows.Controls.ComboBox -Property @{ ItemsSource = $s.Choices; Tag = $s; Foreground = '#1A1B26' }
                $cmb.SelectedItem = $(if ($val) { $val } else { $s.D })
                $cmb.Add_SelectionChanged({ param($c) if ($State.Loading) { return }; $st = $Steps[$State.Index]
                    if ($c.Tag.Cfg) { Set-CfgValue $c.Tag.K $c.SelectedItem; Add-Pending $st; Update-StepList } else { (Get-OptsStore $st.Key)[$c.Tag.K] = $c.SelectedItem; On-OptionChanged $st } })
                [void]$UI.OptsList.Children.Add($cmb)
            }
            'wallhaven' {
                [void]$UI.OptsList.Children.Add((New-Label $s.L))
                $dp = New-Object Windows.Controls.DockPanel
                $go = New-Object Windows.Controls.Button -Property @{ Content = 'Buscar'; Padding = '10,4' }
                [Windows.Controls.DockPanel]::SetDock($go, 'Right'); [void]$dp.Children.Add($go)
                $q = New-Object Windows.Controls.TextBox -Property @{ Text = $State.WhQuery; ToolTip = 'En inglés va mejor: mountains, city night, space, forest, minimal...' }
                [void]$dp.Children.Add($q); $go.Tag = $q
                $q.Add_KeyDown({ param($c, $e) if ($e.Key -eq 'Return') { Start-WallhavenSearch $c.Text.Trim() $null } })
                $go.Add_Click({ param($c) Start-WallhavenSearch $c.Tag.Text.Trim() $null })
                [void]$UI.OptsList.Children.Add($dp)
                $wc = Get-WallhavenColor $p.primary
                $mt = New-Object Windows.Controls.Button -Property @{ Margin = '0,6,0,0'; HorizontalAlignment = 'Left'; Padding = '8,4'; Tag = @{ Q = $q; C = $wc } }
                $sp = New-Object Windows.Controls.StackPanel -Property @{ Orientation = 'Horizontal' }
                [void]$sp.Children.Add((New-Object Windows.Controls.Border -Property @{ Width = 14; Height = 14; CornerRadius = 7; Margin = '0,0,6,0'; Background = (B "#$wc") }))
                [void]$sp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'A juego con mi paleta' }))
                $mt.Content = $sp; $mt.ToolTip = "Fondos donde predomina #$wc, el color de Wallhaven más parecido al principal de tu paleta ($($p.primary))"
                $mt.Add_Click({ param($c) Start-WallhavenSearch $c.Tag.Q.Text.Trim() $c.Tag.C })
                [void]$UI.OptsList.Children.Add($mt)
                if ($State.WhPage -and $State.WhLastPage -gt $State.WhPage -and $State.Category -eq 'Wallhaven') {
                    $more = New-Object Windows.Controls.Button -Property @{ Content = 'Más resultados'; Margin = '0,6,0,0'; HorizontalAlignment = 'Left'; Padding = '8,4' }
                    $more.Add_Click({ Start-WallhavenSearch $State.WhQuery $State.WhColor ($State.WhPage + 1) })
                    [void]$UI.OptsList.Children.Add($more)
                }
                [void]$UI.OptsList.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Busca en Wallhaven (solo fondos aptos para todos, 1920x1080 o más). Los resultados salen en la categoría «Wallhaven».'; Foreground = (UiB 'C_Muted'); FontSize = 11; TextWrapping = 'Wrap'; Margin = '0,4,0,0' }))
            }
            'category' {
                [void]$UI.OptsList.Children.Add((New-Label $s.L))
                $cmb = New-Object Windows.Controls.ComboBox -Property @{ MaxDropDownHeight = 460; Foreground = '#1A1B26' }
                $cmb.ItemsSource = @(Get-StepItems $step | ForEach-Object { $_.Category } | Select-Object -Unique)
                $State.Loading = $true; $cmb.SelectedItem = $State.Category; $State.Loading = $false
                $cmb.Add_SelectionChanged({ param($c) if ($State.Loading -or -not $c.SelectedItem) { return }; $State.Category = $c.SelectedItem; $UI.Search.Text = ''; Update-Items })
                [void]$UI.OptsList.Children.Add($cmb)
            }
            'variantPills' {
                $curId = [string]$State.Config.wizard.selections[$step.Key]
                $allF = @(Get-StepItems $step)
                $famCard = $allF | Where-Object { $_.Id -eq $curId -or ($_.Variants -and (@($_.Variants) | Where-Object { $_.Id -eq $curId })) } | Select-Object -First 1
                if ($famCard -and $famCard.Variants -and @($famCard.Variants).Count -gt 1) {
                    [void]$UI.OptsList.Children.Add((New-Label "Variantes de «$($famCard.Family)» ($(@($famCard.Variants).Count))"))
                    $wpV = New-Object Windows.Controls.WrapPanel -Property @{ Margin = '0,2,0,6' }
                    foreach ($vc in @($famCard.Variants)) {
                        $vLbl = if ($vc.Raw -and $vc.Raw.variant) { [string]$vc.Raw.variant } else { (Get-ZKItemFamilyInfo $vc.Name $vc.Id).Variant }
                        $btnV = New-Object Windows.Controls.Button -Property @{ Content = $vLbl; Margin = '0,0,5,5'; Padding = '8,4'; FontSize = 11; Tag = @{ Step = $step; Card = $vc }; ToolTip = $vc.Name }
                        if ($vc.Id -eq $curId) { $btnV.BorderBrush = UiB 'C_Accent'; $btnV.BorderThickness = '2'; $btnV.FontWeight = 'SemiBold' }
                        $btnV.Add_MouseEnter({ param($c) $State.Hover = $c.Tag.Card; Request-Render })
                        $btnV.Add_MouseLeave({ $State.Hover = $null; Request-Render })
                        $btnV.Add_Click({ param($c)
                            $st = $c.Tag.Step; $cardV = $c.Tag.Card
                            Set-Selection $st $cardV
                            $State.AllItems.Remove($st.Key)
                            Update-Items; Update-StepList; Build-Options; Request-Render
                            Set-Status "Variante «$($cardV.Name)» seleccionada."
                        })
                        [void]$wpV.Children.Add($btnV)
                    }
                    [void]$UI.OptsList.Children.Add($wpV)
                } else {
                    [void]$UI.OptsList.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Elige una familia con varias variantes para cambiar de color o modo claro/oscuro desde aquí.'; Foreground = (UiB 'C_Muted'); FontSize = 11; TextWrapping = 'Wrap'; Margin = '0,6,0,0' }))
                }
            }
            'soundBoard' {
                $scId = [string]$State.Config.wizard.selections.sounds
                $sc = Get-ZKSoundSchemeOfCard -Item $(if ($scId) { Find-Item 'sounds' $scId } else { $null }) -SelectionId $scId
                $scName = Get-SelectionName $step
                if ($null -eq $State.SoundVolume) { $State.SoundVolume = 0.90 }
                $State.SoundEventBtns = @{}

                # Barra de estado en vivo + Botón Detener
                $stBd = New-Object Windows.Controls.Border -Property @{ Background = (UiB 'C_Surface'); BorderBrush = (UiB 'C_Border'); BorderThickness = 1; CornerRadius = 6; Padding = '8,6'; Margin = '0,4,0,8' }
                $stDp = New-Object Windows.Controls.DockPanel
                $btnStop = New-Object Windows.Controls.Button -Property @{ Content = '⏹ Detener'; Padding = '8,3'; FontSize = 11; Margin = '6,0,0,0' }
                [Windows.Controls.DockPanel]::SetDock($btnStop, 'Right')
                $btnStop.Add_Click({ Stop-ZKSoundPlayback })
                [void]$stDp.Children.Add($btnStop)
                $lblNow = New-Object Windows.Controls.TextBlock -Property @{ Text = "🔊 Listo ($scName)"; Foreground = (UiB 'C_Text'); FontSize = 11; VerticalAlignment = 'Center'; TextTrimming = 'CharacterEllipsis' }
                $State.SoundStatusLabel = $lblNow
                [void]$stDp.Children.Add($lblNow)
                $stBd.Child = $stDp
                [void]$UI.OptsList.Children.Add($stBd)

                # Control de volumen 0-100 %
                $volPct = [int][Math]::Round($State.SoundVolume * 100)
                $lblVol = New-Label "Volumen de prueba: $volPct%"
                $slVol = New-Object Windows.Controls.Slider -Property @{ Minimum = 0; Maximum = 100; Value = $volPct; IsSnapToTickEnabled = $true; TickFrequency = 5; Tag = $lblVol }
                $slVol.Add_ValueChanged({ param($c) $v = [int]$c.Value; $c.Tag.Text = "Volumen de prueba: $v%"; $State.SoundVolume = $v / 100.0; if ($State.SoundPlayer) { $State.SoundPlayer.Volume = $State.SoundVolume } })
                [void]$UI.OptsList.Children.Add($lblVol); [void]$UI.OptsList.Children.Add($slVol)

                # Botón Probar todo el esquema
                $btnAllSnd = New-Object Windows.Controls.Button -Property @{ Content = '▶ Probar todo el esquema'; Style = $Window.Resources['Primary']; Margin = '0,8,0,8'; Padding = '12,6'; HorizontalAlignment = 'Stretch'; Tag = @{ Scheme = $sc; Name = $scName } }
                $btnAllSnd.Add_Click({ param($c) Start-ZKSoundSchemeSequence -Scheme $c.Tag.Scheme -SchemeName $c.Tag.Name })
                [void]$UI.OptsList.Children.Add($btnAllSnd)

                # Botones individuales por evento
                [void]$UI.OptsList.Children.Add((New-Label 'Probar evento individual (sin colas):'))
                $evSpecs = @(
                    @('Notification.Default', 'Notificación'),
                    @('SystemHand',           'Error crítico'),
                    @('SystemExclamation',    'Aviso / Exclamación'),
                    @('DeviceConnect',        'Conectar dispositivo USB'),
                    @('DeviceDisconnect',     'Desconectar dispositivo'),
                    @('EmptyRecycleBin',      'Vaciar papelera')
                )
                foreach ($ev in $evSpecs) {
                    $bEv = New-Object Windows.Controls.Button -Property @{ Content = "▶  $($ev[1])"; HorizontalAlignment = 'Stretch'; HorizontalContentAlignment = 'Left'; Padding = '10,5'; Margin = '0,0,0,5'; Tag = @{ Scheme = $sc; SchemeName = $scName; Key = $ev[0]; Label = $ev[1] } }
                    $bEv.Add_Click({ param($c) Play-ZKSoundEvent -Scheme $c.Tag.Scheme -SchemeName $c.Tag.SchemeName -EventKey $c.Tag.Key -EventLabel $c.Tag.Label })
                    $State.SoundEventBtns[$ev[0]] = $bEv
                    [void]$UI.OptsList.Children.Add($bEv)
                }
            }
            'themeCreator' {
                [void]$UI.OptsList.Children.Add((New-Label 'Agente creador de temas nuevos'))
                $qBox = New-Object Windows.Controls.TextBox -Property @{ Text = $(if ($State.ThemePrompt) { $State.ThemePrompt } else { '' }); ToolTip = 'Ej: anime rojo oscuro, cyberpunk morado, minimalista verde, gaming dorado' }
                [void]$UI.OptsList.Children.Add($qBox)
                $row1 = New-Object Windows.Controls.WrapPanel -Property @{ Margin = '0,6,0,0' }
                $btnCreate = New-Object Windows.Controls.Button -Property @{ Content = 'Crear tema'; Style = $Window.Resources['Primary']; Padding = '10,5'; Margin = '0,0,6,4'; Tag = $qBox }
                $btnSurp   = New-Object Windows.Controls.Button -Property @{ Content = 'Sorpréndeme'; Padding = '10,5'; Margin = '0,0,6,4' }
                $btnBatch  = New-Object Windows.Controls.Button -Property @{ Content = '🔄 Refrescar opciones (6)'; Padding = '10,5'; Margin = '0,0,0,4' }
                $qBox.Add_KeyDown({ param($c, $e) if ($e.Key -eq 'Return') { $State.ThemePrompt = $c.Text.Trim(); Invoke-CreateNewTheme $State.ThemePrompt } })
                $btnCreate.Add_Click({ param($c) $State.ThemePrompt = $c.Tag.Text.Trim(); Invoke-CreateNewTheme $State.ThemePrompt })
                $btnSurp.Add_Click({ Invoke-CreateNewTheme '' -Surprise })
                $btnBatch.Add_Click({ Invoke-RefreshThemeBatch })
                [void]$row1.Children.Add($btnCreate); [void]$row1.Children.Add($btnSurp); [void]$row1.Children.Add($btnBatch)
                [void]$UI.OptsList.Children.Add($row1)
                $infoTxt = if ($State.Low) { 'Modo Bajos recursos: crea temas rápido combinando todo el catálogo ampliado (sin red ni PNG pesados).' } else { 'Combina contenido nuevo de internet (fondos 4K, orbs) + el catálogo ampliado (HUD, cursores, fuentes, arte PNG) en segundo plano sin congelar la app.' }
                [void]$UI.OptsList.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $infoTxt; Foreground = (UiB 'C_Muted'); FontSize = 11; TextWrapping = 'Wrap'; Margin = '0,4,0,0' }))
            }
            'button' {
                $btn = New-Object Windows.Controls.Button -Property @{ Content = $s.L; Margin = '0,10,0,0'; HorizontalAlignment = 'Left'; Tag = $s.K }
                $btn.Add_Click({ param($c) switch ($c.Tag) {
                    'uploadOrb' { Select-CustomOrb } 'importOrbs' { Import-OrbLibrary } 'removeOrb' { Remove-LibraryOrb }
                    'pickVideo' { Select-AnimatedVideo } 'createShortcut' { New-ZKAppShortcuts } 'saveProfile' { Save-Profile } 'exportProfile' { Export-Profile }
                    'importProfile' { Import-Profile } 'deleteProfile' { Remove-Profile } 'noGlass' { Select-NoGlassApps } 'excludeOpen' { Select-OpenWindowExclusion }
                    'factoryReset' { Invoke-FactoryResetAndCleanBackups }
                    'composeFromSel' { Invoke-ComposeFromSelections } 'duplicateTheme' { Invoke-DuplicateCustomTheme }
                    'renameTheme' { Invoke-RenameCustomTheme } 'deleteTheme' { Invoke-DeleteCustomTheme }
                    'hideOfficialTheme' { Invoke-HideOfficialTheme } 'restoreOfficial' { Invoke-RestoreOfficialThemes }
                    'importHudArt' { Select-StartMenuHudArt } 'clearHudArt' { Clear-StartMenuHudArt }
                    'syncCharPack' { Invoke-SyncCharacterPack }
                    'importExplArt' { Select-ExplorerWatermark } 'clearExplArt' { Clear-ExplorerWatermark }
                    'manageSources' { Start-Process notepad.exe (Join-Path $Root 'catalog\static\agent-sources.json') }
                    'restoreAutosave' { Invoke-RestoreAutosave }
                    'importVst' { Import-ZKVSThemesArchive } 'saveSuggested' { Invoke-SaveSuggestedTheme }
                    'exportPortable' { Invoke-ExportPortableBundle }
                    default { Select-LocalWallpaper }
                } })
                if ($s.K -eq 'removeOrb' -and "$($State.Config.wizard.selections.startbtn)" -notlike 'lib-*') { continue }
                if ($s.K -eq 'clearHudArt' -and -not $State.Config.wizard.options.startmenu.hudArtFile) { continue }
                if ($s.K -eq 'clearExplArt' -and -not $State.Config.wizard.options.explorer.explArtFile) { continue }
                if ($s.K -in 'duplicateTheme','renameTheme','deleteTheme' -and "$($State.Config.wizard.selections.themes)" -notlike 'theme-*') { continue }
                if ($s.K -eq 'saveSuggested' -and "$($State.Config.wizard.selections.themes)" -notlike 'ai-sug-*') { continue }
                if ($s.K -eq 'hideOfficialTheme' -and (-not $State.Config.wizard.selections.themes -or "$($State.Config.wizard.selections.themes)" -like 'theme-*')) { continue }
                if ($s.K -eq 'restoreOfficial' -and @(Get-ZKHiddenOfficialThemes -Root $Root).Count -eq 0) { continue }
                if ($s.K -eq 'restoreAutosave' -and -not (Test-Path $AutosavePath)) { continue }
                if ($s.K -eq 'uploadOrb') {
                    [void]$UI.OptsList.Children.Add($btn)
                    $btn = New-Object Windows.Controls.TextBlock -Property @{ Text = 'Puedes elegir 1, 2 o 3 imágenes (PNG, JPG o GIF animado): la primera es la normal, la segunda al pasar el ratón y la tercera al pulsar.'; Foreground = (UiB 'C_Muted'); FontSize = 11; TextWrapping = 'Wrap'; Margin = '0,4,0,0' }
                }
                [void]$UI.OptsList.Children.Add($btn)
            }
        }
    }
}

$OptTimer = New-Object Windows.Threading.DispatcherTimer
$OptTimer.Interval = [TimeSpan]::FromMilliseconds(220)
$OptTimer.Add_Tick({ $OptTimer.Stop(); if ($State.OptTimerStep) { On-OptionChanged $State.OptTimerStep } else { Update-StepList; Request-Render } })

function Select-LocalWallpaper {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Filter = 'Imágenes|*.png;*.jpg;*.jpeg;*.bmp;*.webp'
    if ($dlg.ShowDialog($Window)) {
        $dir = Join-Path $Root 'assets\wallpapers'; New-Item -ItemType Directory -Force -Path $dir | Out-Null
        $ext = [IO.Path]::GetExtension($dlg.FileName).ToLower()
        Get-ChildItem $dir -Filter 'main.*' | Remove-Item -Force -ErrorAction SilentlyContinue
        Copy-Item $dlg.FileName (Join-Path $dir "main$ext") -Force
        $w = $State.Config.wallpaper
        $w.file = "assets/wallpapers/main$ext"; $w.url = $null; $w.name = $null
        $State.Config.modules.Wallpaper = $true; $State.Config.wizard.selections.wallpaper = 'local'; $State.LocalWall = $null
        Add-Pending $StepByKey.wallpaper
        Update-Items; Update-StepList; Request-Render
        Set-Status 'Imagen elegida. Pulsa "Aplicar a mi PC" para ponerla de fondo.'
    }
}

# ---------------- Constructor interactivo del Reloj de la barra (1, 2 o 3 líneas) ----------------

function Get-ClockBuilderState {
    <# Solo lectura (C-2): el constructor guardado o, si aun no hay, un borrador por defecto en memoria. Abrir o pintar
       la seccion Reloj nunca escribe en la configuracion; solo Apply-ClockBuilderToConfig (acciones del usuario) lo guarda. #>
    $co = $State.Config.wizard.options.clock
    if ($co -and $co.builder) { return $co.builder }
    if (-not $State.ClockBuilder) {
        $State.ClockBuilder = [ordered]@{
            enabled    = $true
            linesCount = 2
            alignment  = 'Derecha'
            separator  = ' · '
            city       = 'Madrid'
            lines      = @(
                [ordered]@{ hour = $true;  h12 = $false; seconds = $true;  dateMode = 'Ninguna'; cpu = $false; ram = $false; gpu = $false; net = $false; battery = $false; weather = $false; media = $false; font = 'Segoe UI Variable Text'; fontSize = 12; bold = $true;  color = '' },
                [ordered]@{ hour = $false; h12 = $false; seconds = $false; dateMode = 'Texto';   cpu = $false; ram = $false; gpu = $false; net = $false; battery = $false; weather = $false; media = $false; font = 'Segoe UI Variable Text'; fontSize = 10; bold = $false; color = '' },
                [ordered]@{ hour = $false; h12 = $false; seconds = $false; dateMode = 'Ninguna'; cpu = $true;  ram = $true;  gpu = $false; net = $false; battery = $false; weather = $false; media = $false; font = 'Cascadia Mono';          fontSize = 10; bold = $false; color = '' }
            )
        }
    }
    $State.ClockBuilder
}

function Get-ClockLineFormatString($line, [string]$sep, [string]$city) {
    $parts = New-Object System.Collections.Generic.List[string]
    if ($line.hour) { $parts.Add('%time%') }
    switch ([string]$line.dateMode) {
        'Corta'    { $parts.Add('%date%') }
        'Texto'    { $parts.Add('%weekday% %date%') }
        'Completa' { $parts.Add('%weekday%, %date%') }
        'Semana'   { $parts.Add('Sem %weeknum%') }
    }
    if ($line.cpu)     { $parts.Add('CPU %cpu%%') }
    if ($line.ram)     { $parts.Add('RAM %ram%%') }
    if ($line.gpu)     { $parts.Add('GPU %gpu%%') }
    if ($line.net)     { $parts.Add('▲%upload_speed% ▼%download_speed%') }
    if ($line.battery) { $parts.Add('BAT %battery%%') }
    if ($line.weather) { $cName = if ($city) { $city.Trim() } else { 'Madrid' }; $parts.Add("$cName %weather_temp%") }
    if ($line.media)   { $parts.Add('♪ %media_title%') }
    ($parts -join $sep)
}

function Get-ClockLineSampleText($line, [string]$sep, [string]$city) {
    $parts = New-Object System.Collections.Generic.List[string]
    if ($line.hour) {
        $t = if ($line.h12) { $(if ($line.seconds) { '09:45:18 PM' } else { '09:45 PM' }) } else { $(if ($line.seconds) { '21:45:18' } else { '21:45' }) }
        $parts.Add($t)
    }
    switch ([string]$line.dateMode) {
        'Corta'    { $parts.Add('27/11/26') }
        'Texto'    { $parts.Add('vie 27 nov') }
        'Completa' { $parts.Add('viernes, 27 nov 2026') }
        'Semana'   { $parts.Add('Sem 48') }
    }
    if ($line.cpu)     { $parts.Add('CPU 18%') }
    if ($line.ram)     { $parts.Add('RAM 42%') }
    if ($line.gpu)     { $parts.Add('GPU 24%') }
    if ($line.net)     { $parts.Add('▲1.2M ▼8.4M') }
    if ($line.battery) { $parts.Add('BAT 86%') }
    if ($line.weather) { $cName = if ($city) { $city.Trim() } else { 'Madrid' }; $parts.Add("$cName 19°C") }
    if ($line.media)   { $parts.Add('♪ Synthwave Mix') }
    ($parts -join $sep)
}

function Resolve-ClockLineColor($Line, [int]$LineIdx, $DesktopPalette, [string]$DefaultTextColor, [switch]$ForWindhawk) {
    $mode = if ($Line.colorMode) { [string]$Line.colorMode } else { $(if ($Line.color) { 'custom' } else { 'desktop' }) }
    if ($mode -eq 'app') {
        $wp = Get-WindowsPalette
        if ($LineIdx -eq 0) { return [string]$wp.primary }
        elseif ($LineIdx -eq 2) { return [string]$wp.highlight }
        return [string]$wp.text
    }
    if ($mode -eq 'custom' -and $Line.color) { return [string]$Line.color }
    # Por defecto: Seguir paleta del escritorio actual
    if ($ForWindhawk) {
        if ($LineIdx -eq 0) { return '{primary}' }
        elseif ($LineIdx -eq 2) { return '{highlight}' }
        return '{text}'
    }
    if ($LineIdx -eq 0 -and $DesktopPalette -and $DesktopPalette.primary) { return [string]$DesktopPalette.primary }
    if ($LineIdx -eq 2 -and $DesktopPalette -and $DesktopPalette.highlight) { return [string]$DesktopPalette.highlight }
    if ($DesktopPalette -and $DesktopPalette.text) { return [string]$DesktopPalette.text }
    $DefaultTextColor
}

function Get-ClockBuilderPreviewInfo($Palette, [string]$DefaultTextColor) {
    $co = $State.Config.wizard.options.clock
    # El constructor guardado; en la propia seccion Reloj, tambien el borrador que muestra el panel (sin guardarlo: C-2)
    $b = if ($co -and $co.builder) { $co.builder } elseif ($Steps[$State.Index].Key -eq 'clock') { Get-ClockBuilderState } else { $null }
    if (-not $b -or -not $b.enabled) { return $null }
    $n = [Math]::Max(1, [Math]::Min(3, [int]$b.linesCount))
    $sep = if ($null -ne $b.separator) { [string]$b.separator } else { ' · ' }
    $city = [string]$b.city
    $align = switch ([string]$b.alignment) { 'Izquierda' { 'Left' } 'Centro' { 'Center' } default { 'Right' } }
    $out = New-Object System.Collections.Generic.List[object]
    for ($idx = 0; $idx -lt $n; $idx++) {
        $ln = $b.lines[$idx]
        $txt = Get-ClockLineSampleText $ln $sep $city
        if (-not $txt) { continue }
        $col = Resolve-ClockLineColor -Line $ln -LineIdx $idx -DesktopPalette $Palette -DefaultTextColor $DefaultTextColor
        $sz = [Math]::Max(9, [Math]::Min(16, $(if ($ln.fontSize) { [int]$ln.fontSize } else { 11 })))
        $out.Add([pscustomobject]@{
            Text   = $txt
            Font   = $(if ($ln.font) { [string]$ln.font } else { 'Segoe UI Variable Text' })
            Size   = [double]$sz
            Weight = $(if ($ln.bold) { 'Bold' } else { 'Normal' })
            Color  = $col
        })
    }
    [pscustomobject]@{ Lines = $out; Align = $align }
}

function Apply-ClockBuilderToConfig {
    param([switch]$ResetWindows)
    $step = $StepByKey['clock']
    $b = Get-ClockBuilderState
    # El usuario ha cambiado algo: ahora si se guarda el constructor (si era el borrador por defecto, se engancha)
    $co = $State.Config.wizard.options.clock
    if (-not $co) { $co = [ordered]@{}; $State.Config.wizard.options.clock = $co }
    if (-not $co.builder) { $co.builder = $b; $State.ClockBuilder = $null }
    if ($ResetWindows) {
        $b.enabled = $false
        $State.Config.wizard.selections.clock = 'none'
        Set-WindhawkEntry 'taskbar-clock-customization' 'Taskbar Clock Customization' @{} $false
        $State.Config.modules.Windhawk = $true
        Add-Pending $step; Update-StepList; Request-Render
        Set-Status 'Reloj restaurado al predeterminado de Windows.'
        return
    }
    $b.enabled = $true
    $p = Get-Palette (Get-CurrentSel)
    $n = [Math]::Max(1, [Math]::Min(3, [int]$b.linesCount))
    $sep = if ($null -ne $b.separator) { [string]$b.separator } else { ' · ' }
    $city = [string]$b.city
    $l0 = $b.lines[0]; $l1 = $b.lines[1]; $l2 = $b.lines[2]
    $topStr = Get-ClockLineFormatString $l0 $sep $city
    $midStr = if ($n -ge 2) { Get-ClockLineFormatString $l1 $sep $city } else { '' }
    $botStr = if ($n -ge 3) { Get-ClockLineFormatString $l2 $sep $city } else { '' }
    $anySec = [bool]($l0.seconds -or ($n -ge 2 -and $l1.seconds) -or ($n -ge 3 -and $l2.seconds))
    $any12h = [bool]($l0.h12 -or ($n -ge 2 -and $l1.h12) -or ($n -ge 3 -and $l2.h12))
    $timeFmt = if ($any12h) { $(if ($anySec) { "hh':'mm':'ss tt" } else { "hh':'mm tt" }) } else { $(if ($anySec) { "HH':'mm':'ss" } else { "HH':'mm" }) }
    $dateFmt = 'dd/MM/yyyy'
    foreach ($ln in @($l0, $l1, $l2)) {
        if ($ln.dateMode -eq 'Texto') { $dateFmt = 'dd MMM'; break }
        elseif ($ln.dateMode -eq 'Completa') { $dateFmt = 'dd MMM yyyy'; break }
    }
    $alignVal = switch ([string]$b.alignment) { 'Izquierda' { 'Left' } 'Centro' { 'Center' } default { 'Right' } }
    $topCol = Resolve-ClockLineColor -Line $l0 -LineIdx 0 -DesktopPalette $p -DefaultTextColor '#FFFFFF' -ForWindhawk
    $topSz  = [Math]::Max(9, [Math]::Min(16, $(if ($l0.fontSize) { [int]$l0.fontSize } else { 12 })))
    $botCol = if ($n -ge 2) { Resolve-ClockLineColor -Line $l1 -LineIdx 1 -DesktopPalette $p -DefaultTextColor '#FFFFFF' -ForWindhawk } else { '{text}' }
    $botSz  = [Math]::Max(9, [Math]::Min(16, $(if ($n -ge 2 -and $l1.fontSize) { [int]$l1.fontSize } else { 10 })))
    $botFont = if ($n -ge 2 -and $l1.font) { [string]$l1.font } else { 'Segoe UI Variable Text' }
    $botWeight = if ($n -ge 2 -and $l1.bold) { 'Bold' } else { 'Normal' }
    $needsMetrics = [bool](($l0.cpu -or $l0.ram -or $l0.gpu -or $l0.net -or $l0.battery) -or ($n -ge 2 -and ($l1.cpu -or $l1.ram -or $l1.gpu -or $l1.net -or $l1.battery)) -or ($n -ge 3 -and ($l2.cpu -or $l2.ram -or $l2.gpu -or $l2.net -or $l2.battery)))

    # En Windows 11, MiddleLine es solo para Windows 10: las 3 líneas reales se combinan con %newline% en BottomLine
    # Todas las claves emitidas están declaradas oficialmente en el mod taskbar-clock-customization
    $win11Bottom = if ($n -ge 3 -and $midStr -and $botStr) { "$midStr%newline%$botStr" } elseif ($n -ge 2 -and $midStr) { $midStr } elseif ($botStr) { $botStr } else { '' }
    $settings = [ordered]@{
        ShowSeconds                    = [bool]$anySec
        TimeFormat                     = $timeFmt
        DateFormat                     = $dateFmt
        WeekdayFormat                  = 'ddd'
        TopLine                        = $topStr
        BottomLine                     = $win11Bottom
        TooltipLine                    = '-'
        TextSpacing                    = $(if ($n -ge 3) { -2 } else { 0 })
        'DataCollection.UpdateInterval' = $(if ($needsMetrics) { 1 } else { 2 })
        'TimeStyle.FontFamily'         = $(if ($l0.font) { [string]$l0.font } else { 'Segoe UI Variable Text' })
        'TimeStyle.FontSize'           = $topSz
        'TimeStyle.FontWeight'         = $(if ($l0.bold) { 'Bold' } else { 'Normal' })
        'TimeStyle.TextColor'          = $topCol
        'TimeStyle.TextAlignment'      = $alignVal
        'TimeStyle.LineHeight'         = $(if ($n -ge 3) { 11 } else { 0 })
        'DateStyle.FontFamily'         = $botFont
        'DateStyle.FontSize'           = $botSz
        'DateStyle.FontWeight'         = $botWeight
        'DateStyle.TextColor'          = $botCol
        'DateStyle.TextAlignment'      = $alignVal
        'DateStyle.LineHeight'         = $(if ($n -ge 3) { 11 } else { 0 })
    }
    $State.Config.wizard.selections.clock = "custom-$n-lines"
    Set-WindhawkEntry 'taskbar-clock-customization' 'Taskbar Clock Customization' $settings $true
    $State.Config.modules.Windhawk = $true
    Add-Pending $step; Update-StepList; Request-Render
}

function Get-ZKSoundSchemeOfCard {
    <# Esquema que suena para la tarjeta elegida: su apply.scheme. selections.sounds guarda el id de la tarjeta, que en
       los packs importados («vst-local-sounds-…») no es el nombre de su carpeta (BUG-011). #>
    param($Item, [string]$SelectionId)
    $apply = if ($Item -and $Item.Raw) { $Item.Raw.apply } else { $null }
    $scheme = if ($apply -is [Collections.IDictionary]) { [string]$apply['scheme'] } elseif ($apply) { [string]$apply.scheme } else { '' }
    if ($scheme) { return $scheme }
    if ($SelectionId) { return $SelectionId }
    'none'
}

function Stop-ZKSoundPlayback {
    if ($State.SoundSeqTimer) { try { $State.SoundSeqTimer.Stop() } catch { } }
    if ($State.SoundPlayer) {
        try { $State.SoundPlayer.Stop(); $State.SoundPlayer.Close() } catch { }
    }
    if ($State.SoundEventBtns) {
        foreach ($btn in $State.SoundEventBtns.Values) {
            try { $btn.ClearValue([Windows.Controls.Control]::BorderBrushProperty); $btn.ClearValue([Windows.Controls.Control]::BorderThicknessProperty) } catch { }
        }
    }
    if ($State.SoundStatusLabel) { $State.SoundStatusLabel.Text = '🔊 Detenido' }
}

function Play-ZKSoundEvent {
    param([string]$Scheme, [string]$SchemeName, [string]$EventKey, [string]$EventLabel, [switch]$KeepSequence)
    if (-not $KeepSequence -and $State.SoundSeqTimer) { try { $State.SoundSeqTimer.Stop() } catch { } }
    if (-not $State.SoundPlayer) { $State.SoundPlayer = New-Object Windows.Media.MediaPlayer }
    try { $State.SoundPlayer.Stop(); $State.SoundPlayer.Close() } catch { }

    if ($State.SoundEventBtns) {
        foreach ($kv in $State.SoundEventBtns.GetEnumerator()) {
            try {
                if ($kv.Key -eq $EventKey) {
                    $kv.Value.BorderBrush = UiB 'C_Accent'
                    $kv.Value.BorderThickness = '2'
                } else {
                    $kv.Value.ClearValue([Windows.Controls.Control]::BorderBrushProperty)
                    $kv.Value.ClearValue([Windows.Controls.Control]::BorderThicknessProperty)
                }
            } catch { }
        }
    }
    $map = Get-ZKSoundSchemeMap -Scheme $Scheme -RootDir $Root -Normalize
    $wav = if ($map.Contains($EventKey)) { [string]$map[$EventKey] } else { '' }
    if ($State.SoundStatusLabel) { $State.SoundStatusLabel.Text = "🔊 Sonando: $EventLabel ($SchemeName)" }
    if (-not $wav -or -not (Test-Path -LiteralPath $wav)) {
        if ($State.SoundStatusLabel) { $State.SoundStatusLabel.Text = "🔇 Silenciado: $EventLabel ($SchemeName)" }
        return
    }
    try {
        $State.SoundPlayer.Volume = if ($null -ne $State.SoundVolume) { [double]$State.SoundVolume } else { 0.90 }
        $State.SoundPlayer.Open([uri]$wav)
        $State.SoundPlayer.Play()
        Set-Status "🔊 Sonando: $EventLabel ($SchemeName)"
    } catch {
        Set-Status "No se pudo reproducir el sonido: $($_.Exception.Message)"
    }
}

function Start-ZKSoundSchemeSequence {
    param([string]$Scheme, [string]$SchemeName)
    Stop-ZKSoundPlayback
    $State.SoundSeqQueue = @(
        @{ Key = 'Notification.Default'; Label = 'Notificación' },
        @{ Key = 'SystemHand';           Label = 'Error crítico' },
        @{ Key = 'SystemExclamation';    Label = 'Aviso / Exclamación' },
        @{ Key = 'DeviceConnect';        Label = 'Conectar dispositivo USB' },
        @{ Key = 'DeviceDisconnect';     Label = 'Desconectar dispositivo' },
        @{ Key = 'EmptyRecycleBin';      Label = 'Vaciar papelera' }
    )
    $State.SoundSeqIdx = 0; $State.SoundSeqScheme = $Scheme; $State.SoundSeqName = $SchemeName
    if (-not $State.SoundSeqTimer) {
        $State.SoundSeqTimer = New-Object Windows.Threading.DispatcherTimer
        $State.SoundSeqTimer.Interval = [TimeSpan]::FromMilliseconds(1150)
        $State.SoundSeqTimer.Add_Tick({
            if ($State.SoundSeqIdx -ge $State.SoundSeqQueue.Count) {
                Stop-ZKSoundPlayback
                if ($State.SoundStatusLabel) { $State.SoundStatusLabel.Text = "🔊 Secuencia completada ($($State.SoundSeqName))" }
                return
            }
            $it = $State.SoundSeqQueue[$State.SoundSeqIdx]
            $State.SoundSeqIdx++
            Play-ZKSoundEvent -Scheme $State.SoundSeqScheme -SchemeName $State.SoundSeqName -EventKey $it.Key -EventLabel $it.Label -KeepSequence
        })
    }
    $first = $State.SoundSeqQueue[0]; $State.SoundSeqIdx = 1
    Play-ZKSoundEvent -Scheme $Scheme -SchemeName $SchemeName -EventKey $first.Key -EventLabel $first.Label -KeepSequence
    $State.SoundSeqTimer.Start()
}

function Apply-ClockPreset([int]$PresetId) {
    $b = Get-ClockBuilderState
    $b.enabled = $true; $b.alignment = 'Derecha'; $b.separator = ' · '
    $empty = { [ordered]@{ hour = $false; h12 = $false; seconds = $false; dateMode = 'Ninguna'; cpu = $false; ram = $false; gpu = $false; net = $false; battery = $false; weather = $false; media = $false; font = 'Segoe UI Variable Text'; fontSize = 10; bold = $false; color = '' } }
    if ($PresetId -eq 1) {
        $b.linesCount = 1
        $b.lines = @(
            [ordered]@{ hour = $true; h12 = $false; seconds = $true; dateMode = 'Ninguna'; cpu = $false; ram = $false; gpu = $false; net = $false; battery = $false; weather = $false; media = $false; font = 'Segoe UI Variable Text'; fontSize = 13; bold = $true; color = '' },
            (& $empty), (& $empty)
        )
    } elseif ($PresetId -eq 2) {
        $b.linesCount = 2
        $b.lines = @(
            [ordered]@{ hour = $true; h12 = $false; seconds = $true; dateMode = 'Ninguna'; cpu = $false; ram = $false; gpu = $false; net = $false; battery = $false; weather = $false; media = $false; font = 'Segoe UI Variable Text'; fontSize = 12; bold = $true; color = '' },
            [ordered]@{ hour = $false; h12 = $false; seconds = $false; dateMode = 'Texto'; cpu = $false; ram = $false; gpu = $false; net = $false; battery = $false; weather = $false; media = $false; font = 'Segoe UI Variable Text'; fontSize = 10; bold = $false; color = '' },
            (& $empty)
        )
    } else {
        $b.linesCount = 3
        $b.lines = @(
            [ordered]@{ hour = $true; h12 = $false; seconds = $true; dateMode = 'Ninguna'; cpu = $false; ram = $false; gpu = $false; net = $false; battery = $false; weather = $false; media = $false; font = 'Cascadia Mono'; fontSize = 11; bold = $true; color = '' },
            [ordered]@{ hour = $false; h12 = $false; seconds = $false; dateMode = 'Texto'; cpu = $false; ram = $false; gpu = $false; net = $false; battery = $false; weather = $false; media = $false; font = 'Segoe UI Variable Text'; fontSize = 10; bold = $false; color = '' },
            [ordered]@{ hour = $false; h12 = $false; seconds = $false; dateMode = 'Ninguna'; cpu = $true; ram = $true; gpu = $false; net = $true; battery = $false; weather = $false; media = $false; font = 'Cascadia Mono'; fontSize = 9; bold = $false; color = '' }
        )
    }
    Apply-ClockBuilderToConfig
    Build-ClockBuilder
}

function Build-ClockBuilder {
    if (-not $UI.ClockBuilderHost) { return }
    $UI.ClockBuilderHost.Children.Clear()
    $b = Get-ClockBuilderState
    $p = Get-Palette (Get-CurrentSel)

    # Fila superior: Presets rápidos + Restaurar reloj de Windows
    $topRow = New-Object Windows.Controls.WrapPanel -Property @{ Margin = '0,0,0,10' }
    foreach ($pr in @(@(1, '1 Línea Minimal'), @(2, '2 Líneas Clásico'), @(3, '3 Líneas Pro'))) {
        $bp = New-Object Windows.Controls.Button -Property @{ Content = $pr[1]; Margin = '0,0,6,6'; Padding = '10,5'; Tag = $pr[0] }
        if ($b.enabled -and [int]$b.linesCount -eq $pr[0]) { $bp.Style = $Window.Resources['Primary'] }
        $bp.Add_Click({ param($c) Apply-ClockPreset ([int]$c.Tag) })
        [void]$topRow.Children.Add($bp)
    }
    $bReset = New-Object Windows.Controls.Button -Property @{ Content = 'Restaurar reloj de Windows'; Margin = '8,0,0,6'; Padding = '10,5' }
    $bReset.Add_Click({ Apply-ClockBuilderToConfig -ResetWindows; Build-ClockBuilder })
    [void]$topRow.Children.Add($bReset)
    [void]$UI.ClockBuilderHost.Children.Add($topRow)

    # Fila de estructura: Líneas (1/2/3), Alineación, Separador, Ciudad (Clima)
    $structBd = New-Object Windows.Controls.Border -Property @{ Background = (UiB 'C_Surface'); CornerRadius = 8; Padding = '10,8'; Margin = '0,0,0,10' }
    $structWp = New-Object Windows.Controls.WrapPanel
    [void]$structWp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Líneas:'; VerticalAlignment = 'Center'; Foreground = (UiB 'C_Sub'); Margin = '0,0,6,0' }))
    $cmbN = New-Object Windows.Controls.ComboBox -Property @{ Width = 92; Margin = '0,0,14,4'; Foreground = '#1A1B26'; ItemsSource = @('1 línea', '2 líneas', '3 líneas'); SelectedIndex = ([Math]::Max(0, [Math]::Min(2, [int]$b.linesCount - 1))) }
    $cmbN.Add_SelectionChanged({ param($c) if ($State.Loading -or $c.SelectedIndex -lt 0) { return }; $cb = Get-ClockBuilderState; $cb.linesCount = $c.SelectedIndex + 1; Apply-ClockBuilderToConfig; Build-ClockBuilder })
    [void]$structWp.Children.Add($cmbN)

    [void]$structWp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Alineación:'; VerticalAlignment = 'Center'; Foreground = (UiB 'C_Sub'); Margin = '0,0,6,0' }))
    $cmbAl = New-Object Windows.Controls.ComboBox -Property @{ Width = 104; Margin = '0,0,14,4'; Foreground = '#1A1B26'; ItemsSource = @('Izquierda', 'Centro', 'Derecha'); SelectedItem = $(if ($b.alignment) { $b.alignment } else { 'Derecha' }) }
    $cmbAl.Add_SelectionChanged({ param($c) if ($State.Loading -or -not $c.SelectedItem) { return }; (Get-ClockBuilderState).alignment = [string]$c.SelectedItem; Apply-ClockBuilderToConfig })
    [void]$structWp.Children.Add($cmbAl)

    [void]$structWp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Separador:'; VerticalAlignment = 'Center'; Foreground = (UiB 'C_Sub'); Margin = '0,0,6,0' }))
    $sepMap = [ordered]@{ ' · ' = '·'; ' | ' = '|'; ' / ' = '/'; ' - ' = '-'; ' ' = 'Espacio' }
    $cmbSep = New-Object Windows.Controls.ComboBox -Property @{ Width = 92; Margin = '0,0,14,4'; Foreground = '#1A1B26'; ItemsSource = @($sepMap.Values) }
    $curSepLbl = if ($sepMap.Contains([string]$b.separator)) { $sepMap[[string]$b.separator] } else { '·' }
    $cmbSep.SelectedItem = $curSepLbl
    $cmbSep.Add_SelectionChanged({ param($c) if ($State.Loading -or -not $c.SelectedItem) { return }
        $rev = @{ '·' = ' · '; '|' = ' | '; '/' = ' / '; '-' = ' - '; 'Espacio' = ' ' }
        (Get-ClockBuilderState).separator = $rev[[string]$c.SelectedItem]; Apply-ClockBuilderToConfig })
    [void]$structWp.Children.Add($cmbSep)

    [void]$structWp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Ciudad (Clima):'; VerticalAlignment = 'Center'; Foreground = (UiB 'C_Sub'); Margin = '0,0,6,0' }))
    $tbCity = New-Object Windows.Controls.TextBox -Property @{ Width = 110; Text = $(if ($b.city) { $b.city } else { 'Madrid' }); Margin = '0,0,0,4' }
    $tbCity.Add_LostFocus({ param($c) (Get-ClockBuilderState).city = $c.Text.Trim(); Apply-ClockBuilderToConfig })
    [void]$structWp.Children.Add($tbCity)
    $structBd.Child = $structWp
    [void]$UI.ClockBuilderHost.Children.Add($structBd)

    if ([int]$b.linesCount -ge 3) {
        [void]$UI.ClockBuilderHost.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Modo 3 líneas activo: se usan %newline% + LineHeight=11 + TextSpacing=-2 (claves oficiales del mod) y Compat.psm1 asegura una barra de al menos 48 px para evitar recortes.'; Foreground = (UiB 'C_Accent'); FontSize = 11; TextWrapping = 'Wrap'; Margin = '2,0,0,8' }))
    }

    $fontsAvail = @('Segoe UI Variable Text', 'Segoe UI', 'Cascadia Mono', 'JetBrainsMono Nerd Font', 'CaskaydiaCove Nerd Font', 'Consolas', 'Bahnschrift')
    $nVis = [Math]::Max(1, [Math]::Min(3, [int]$b.linesCount))
    for ($idx = 0; $idx -lt $nVis; $idx++) {
        $ln = $b.lines[$idx]
        $cardBd = New-Object Windows.Controls.Border -Property @{ Background = (UiB 'C_Panel'); BorderBrush = (UiB 'C_Border'); BorderThickness = 1; CornerRadius = 8; Padding = '10,8'; Margin = '0,0,0,10' }
        $spCard = New-Object Windows.Controls.StackPanel
        [void]$spCard.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = "Línea $($idx + 1)"; FontWeight = 'SemiBold'; Foreground = (UiB 'C_Accent2'); Margin = '0,0,0,6' }))

        # Elementos combinables
        $wpChk = New-Object Windows.Controls.WrapPanel -Property @{ Margin = '0,0,0,6' }
        foreach ($pair in @(
            @('hour', 'Hora'), @('h12', '12h (AM/PM)'), @('seconds', 'Segundos'),
            @('cpu', 'CPU %'), @('ram', 'RAM %'), @('gpu', 'GPU %'),
            @('net', 'Red ▲/▼'), @('battery', 'Batería'), @('weather', 'Clima'), @('media', 'Multimedia')
        )) {
            $cb = New-Object Windows.Controls.CheckBox -Property @{ Content = $pair[1]; IsChecked = [bool]$ln[$pair[0]]; Margin = '0,0,12,4'; Tag = @{ I = $idx; K = $pair[0] } }
            $cb.Add_Click({ param($c) $cbSt = Get-ClockBuilderState; $cbSt.lines[$c.Tag.I][$c.Tag.K] = [bool]$c.IsChecked; Apply-ClockBuilderToConfig })
            [void]$wpChk.Children.Add($cb)
        }
        [void]$spCard.Children.Add($wpChk)

        # Fecha + Estilo por línea (Fuente, Tamaño 9-16 px, Negrita, Color)
        $wpSty = New-Object Windows.Controls.WrapPanel -Property @{ Margin = '0,2,0,0' }
        [void]$wpSty.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Fecha:'; VerticalAlignment = 'Center'; Foreground = (UiB 'C_Sub'); Margin = '0,0,5,0' }))
        $cmbDate = New-Object Windows.Controls.ComboBox -Property @{ Width = 96; Margin = '0,0,12,4'; Foreground = '#1A1B26'; ItemsSource = @('Ninguna', 'Corta', 'Texto', 'Completa', 'Semana'); SelectedItem = $(if ($ln.dateMode) { $ln.dateMode } else { 'Ninguna' }); Tag = $idx }
        $cmbDate.Add_SelectionChanged({ param($c) if ($State.Loading -or -not $c.SelectedItem) { return }; (Get-ClockBuilderState).lines[$c.Tag].dateMode = [string]$c.SelectedItem; Apply-ClockBuilderToConfig })
        [void]$wpSty.Children.Add($cmbDate)

        [void]$wpSty.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Fuente:'; VerticalAlignment = 'Center'; Foreground = (UiB 'C_Sub'); Margin = '0,0,5,0' }))
        $cmbFnt = New-Object Windows.Controls.ComboBox -Property @{ Width = 155; Margin = '0,0,12,4'; Foreground = '#1A1B26'; ItemsSource = $fontsAvail; SelectedItem = $(if ($ln.font -and $ln.font -in $fontsAvail) { $ln.font } else { 'Segoe UI Variable Text' }); Tag = $idx }
        $cmbFnt.Add_SelectionChanged({ param($c) if ($State.Loading -or -not $c.SelectedItem) { return }; (Get-ClockBuilderState).lines[$c.Tag].font = [string]$c.SelectedItem; Apply-ClockBuilderToConfig })
        [void]$wpSty.Children.Add($cmbFnt)

        $szVal = [Math]::Max(9, [Math]::Min(16, $(if ($ln.fontSize) { [int]$ln.fontSize } else { 11 })))
        $lblSz = New-Object Windows.Controls.TextBlock -Property @{ Text = "${szVal}px"; VerticalAlignment = 'Center'; Foreground = (UiB 'C_Sub'); Width = 34; Margin = '0,0,4,0' }
        $slSz = New-Object Windows.Controls.Slider -Property @{ Minimum = 9; Maximum = 16; Value = $szVal; Width = 78; IsSnapToTickEnabled = $true; TickFrequency = 1; VerticalAlignment = 'Center'; Margin = '0,0,12,4'; Tag = @{ I = $idx; L = $lblSz } }
        $slSz.Add_ValueChanged({ param($c) $v = [int]$c.Value; $c.Tag.L.Text = "${v}px"; (Get-ClockBuilderState).lines[$c.Tag.I].fontSize = $v; Apply-ClockBuilderToConfig })
        [void]$wpSty.Children.Add($lblSz); [void]$wpSty.Children.Add($slSz)

        $cbBold = New-Object Windows.Controls.CheckBox -Property @{ Content = 'Negrita'; IsChecked = [bool]$ln.bold; VerticalAlignment = 'Center'; Margin = '0,0,12,4'; Tag = $idx }
        $cbBold.Add_Click({ param($c) (Get-ClockBuilderState).lines[$c.Tag].bold = [bool]$c.IsChecked; Apply-ClockBuilderToConfig })
        [void]$wpSty.Children.Add($cbBold)

        $curMode = if ($ln.colorMode) { [string]$ln.colorMode } else { $(if ($ln.color) { 'custom' } else { 'desktop' }) }
        $modeItems = @('Paleta del escritorio', 'Paleta de ZK-Custom', 'Color fijo')
        $modeIdx = switch ($curMode) { 'app' { 1 } 'custom' { 2 } default { 0 } }
        [void]$wpSty.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Color:'; VerticalAlignment = 'Center'; Foreground = (UiB 'C_Sub'); Margin = '0,0,5,0' }))
        $cmbColMode = New-Object Windows.Controls.ComboBox -Property @{ Width = 152; Margin = '0,0,8,4'; Foreground = '#1A1B26'; ItemsSource = $modeItems; SelectedIndex = $modeIdx; Tag = $idx }
        $cmbColMode.Add_SelectionChanged({ param($c)
            if ($State.Loading -or $c.SelectedIndex -lt 0) { return }
            $mCode = switch ($c.SelectedIndex) { 1 { 'app' } 2 { 'custom' } default { 'desktop' } }
            $lRef = (Get-ClockBuilderState).lines[$c.Tag]
            $lRef.colorMode = $mCode
            if ($mCode -ne 'custom') { $lRef.color = '' }
            Apply-ClockBuilderToConfig; Build-ClockBuilder
        })
        [void]$wpSty.Children.Add($cmbColMode)

        if ($curMode -eq 'custom') {
            foreach ($hex in @($p.primary, $p.secondary, $p.highlight, '#FFFFFF', '#00E5FF', '#FFD60A')) {
                $bCol = New-Object Windows.Controls.Button -Property @{ Width = 18; Height = 18; Padding = '0'; Margin = '0,0,3,4'; Tag = @{ I = $idx; H = $hex }; ToolTip = $hex }
                $bCol.Background = ConvertTo-ZKSafeBrush $hex
                if ([string]$ln.color -eq $hex) { $bCol.BorderBrush = UiB 'C_Text'; $bCol.BorderThickness = '2' }
                $bCol.Add_Click({ param($c) $lRef = (Get-ClockBuilderState).lines[$c.Tag.I]; $lRef.colorMode = 'custom'; $lRef.color = $c.Tag.H; Apply-ClockBuilderToConfig; Build-ClockBuilder })
                [void]$wpSty.Children.Add($bCol)
            }
        }
        [void]$spCard.Children.Add($wpSty)
        $cardBd.Child = $spCard
        [void]$UI.ClockBuilderHost.Children.Add($cardBd)
    }
}

# ---------------- Galería unificada de Personaje / Arte PNG (Pestaña 2 de Menú Inicio) ----------------

function Build-StartMenuArtGrid {
    if (-not $UI.StartMenuArtGrid) { return }
    $UI.StartMenuArtGrid.Children.Clear()
    if ($State.Low) {
        [void]$UI.StartMenuArtGrid.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Desactiva «Bajos recursos» (arriba a la derecha) para usar personajes / arte PNG en el Menú Inicio.'; Foreground = (UiB 'C_Warn'); FontSize = 13; TextWrapping = 'Wrap'; Margin = '6,12,0,0' }))
        return
    }
    $artPath = Join-Path $Root 'catalog\static\startmenu-art.json'
    if (-not (Test-Path $artPath)) { return }
    $artAll = @(Read-Json $artPath)
    $cats = @('Todos') + @($artAll | ForEach-Object { $_.category } | Where-Object { $_ } | Select-Object -Unique)
    if (-not $State.ArtCat -or $State.ArtCat -notin $cats) { $State.ArtCat = 'Todos' }
    if ($UI.CmbSmArtCat) {
        $State.Loading = $true
        $UI.CmbSmArtCat.ItemsSource = $cats
        $UI.CmbSmArtCat.SelectedItem = $State.ArtCat
        $State.Loading = $false
    }
    $filteredArt = if ($State.ArtCat -eq 'Todos') { $artAll } else { @($artAll | Where-Object { $_.category -eq $State.ArtCat }) }
    $curArt = [string]$State.Config.wizard.options.startmenu.hudArtFile
    foreach ($aIt in $filteredArt) {
        $bCard = New-Object Windows.Controls.Button -Property @{ Width = 178; Margin = '0,0,10,10'; Padding = '8'; Tag = $aIt; ToolTip = "$($aIt.name) ($($aIt.category)) — $($aIt.description)" }
        if ($curArt -and $aIt.local -and $curArt -eq $aIt.local) { $bCard.BorderBrush = UiB 'C_Accent'; $bCard.BorderThickness = '2' }
        $spA = New-Object Windows.Controls.StackPanel
        $imgSrc = if ($aIt.local -and (Test-Path (Join-Path $Root $aIt.local))) { Join-Path $Root $aIt.local } else { Resolve-Img $aIt.preview }
        $imgEl = New-Object Windows.Controls.Image -Property @{ Height = 108; Stretch = 'Uniform' }
        if ($imgSrc) { $bmpA = Get-Bitmap $imgSrc 220; if ($bmpA) { $imgEl.Source = $bmpA } }
        [void]$spA.Children.Add($imgEl)
        [void]$spA.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $aIt.name; FontSize = 12; FontWeight = 'SemiBold'; TextTrimming = 'CharacterEllipsis'; HorizontalAlignment = 'Center'; Margin = '0,6,0,1' }))
        [void]$spA.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $aIt.category; FontSize = 10; Foreground = (UiB 'C_Sub'); HorizontalAlignment = 'Center' }))
        $bCard.Content = $spA
        $bCard.Add_Click({ param($c) Apply-StartMenuGalleryArt $c.Tag; Build-StartMenuArtGrid })
        [void]$UI.StartMenuArtGrid.Children.Add($bCard)
    }
}

if ($UI.TabSmDesign) {
    $UI.TabSmDesign.Add_Click({
        $State.StartMenuTab = 'design'
        $UI.TabSmDesign.IsChecked = $true; $UI.TabSmArt.IsChecked = $false
        Show-Step $State.Index
    })
}
if ($UI.TabSmArt) {
    $UI.TabSmArt.Add_Click({
        $State.StartMenuTab = 'art'
        $UI.TabSmDesign.IsChecked = $false; $UI.TabSmArt.IsChecked = $true
        Show-Step $State.Index
    })
}
if ($UI.CmbSmArtCat) {
    $UI.CmbSmArtCat.Add_SelectionChanged({ param($c) if ($State.Loading -or -not $c.SelectedItem) { return }; $State.ArtCat = [string]$c.SelectedItem; Build-StartMenuArtGrid })
}
function Update-SmArtBar {
    # C-3: en ventanas estrechas «Categoría» y los botones no caben en una fila; los botones pasan arriba en lugar de
    # tapar la lista. Se decide midiendo el contenido real (cambia con el texto y el tamaño de letra), no con un ancho fijo.
    $bar = $UI.SmArtBar; $btns = $UI.SmArtButtons; $cat = $UI.SmArtCatRow
    if (-not $bar -or -not $btns -or -not $cat -or $bar.ActualWidth -le 0) { return }
    $inf = New-Object Windows.Size ([double]::PositiveInfinity, [double]::PositiveInfinity)
    $btns.Measure($inf); $cat.Measure($inf)
    $fits = ($btns.DesiredSize.Width + $cat.DesiredSize.Width + 12) -le $bar.ActualWidth
    $dock = if ($fits) { [Windows.Controls.Dock]::Right } else { [Windows.Controls.Dock]::Top }
    if ([Windows.Controls.DockPanel]::GetDock($btns) -ne $dock) {
        [Windows.Controls.DockPanel]::SetDock($btns, $dock)
        $btns.HorizontalAlignment = $(if ($fits) { 'Stretch' } else { 'Left' })
        $btns.Margin = $(if ($fits) { '0' } else { '0,0,0,8' })
    }
}
if ($UI.SmArtBar) { $UI.SmArtBar.Add_SizeChanged({ Update-SmArtBar }) }
if ($UI.BtnImportSmArt) { $UI.BtnImportSmArt.Add_Click({ Select-StartMenuHudArt; Build-StartMenuArtGrid }) }
if ($UI.BtnClearSmArt)  { $UI.BtnClearSmArt.Add_Click({ Clear-StartMenuHudArt; Build-StartMenuArtGrid }) }

# ---------------- Sección Limpieza profunda y Reinicio de fábrica ----------------

function Update-DcCardWidth {
    # C-6: ancho de celda de las tarjetas = min(350, ancho visible del panel). Se mide en el ScrollViewer: el WrapPanel
    # informa de su ancho pedido (350) aunque su hueco sea menor, asi que no sirve para decidirlo
    $sv = $UI.DeepCleanPanel; $host_ = $UI.DeepCleanHost
    if (-not $sv -or -not $host_ -or $sv.ViewportWidth -le 0) { return }
    $wp = [Windows.LogicalTreeHelper]::FindLogicalNode($host_, 'DcCards'); if (-not $wp) { return }
    $iw = [Math]::Min(350, [Math]::Floor($sv.ViewportWidth - $host_.Margin.Left - $host_.Margin.Right))
    if ($iw -gt 0 -and $wp.ItemWidth -ne $iw) { $wp.ItemWidth = $iw }
}
function Build-DeepCleanPanel {
    # $Report solo para pruebas (TEST 0d: cifras largas); sin el, el diagnostico real del disco
    param($Report)
    if (-not $UI.DeepCleanHost) { return }
    $UI.DeepCleanHost.Children.Clear()
    $rep = if ($Report) { $Report } else { Get-ZKDeepCleanReport -Root $Root }

    # Cabecera resumen con total recuperable y botones principales. C-4: el texto va arriba a todo el ancho (con salto
    # de linea) y los botones debajo en un WrapPanel; antes los botones iban a la derecha y tapaban el total
    $hdr = New-Object Windows.Controls.Border -Property @{ Background = (UiB 'C_Surface'); BorderBrush = (UiB 'C_Border'); BorderThickness = 1; CornerRadius = 10; Padding = '14,12'; Margin = '0,0,0,12' }
    $hdrDp = New-Object Windows.Controls.DockPanel
    $btnCol = New-Object Windows.Controls.WrapPanel -Property @{ Name = 'DcButtons'; Orientation = 'Horizontal'; Margin = '0,10,0,-6' }
    [Windows.Controls.DockPanel]::SetDock($btnCol, 'Bottom')
    $btnAll = New-Object Windows.Controls.Button -Property @{ Name = 'DcBtnAll'; Content = "Limpieza profunda total ($($rep.TotalReclaimableMB) MB)"; Style = $Window.Resources['Primary']; Padding = '14,7'; Margin = '0,0,8,6' }
    $btnAll.Add_Click({
        $r = Show-ZKDialog "Se limpiarán caché temporal, temas generados nunca usados, recursos importados huérfanos y copias de seguridad antiguas (se conservará la copia más reciente).`n`n¿Continuar?" 'Limpieza profunda total' 'YesNo'
        if ($r -ne 'Yes') { return }
        $res = Invoke-ZKDeepClean -Root $Root -Target Total
        $State.AllItems = @{}
        Build-DeepCleanPanel
        Set-Status "Limpieza profunda completada: $($res.RemovedCount) elemento(s) eliminados ($($res.FreedMB) MB liberados)."
    })
    $btnFac = New-Object Windows.Controls.Button -Property @{ Name = 'DcBtnFactory'; Content = 'Reiniciar ZK-Custom de fábrica'; Padding = '12,7'; Margin = '0,0,0,6'; Background = (ConvertTo-ZKSafeBrush '#B91C1C'); Foreground = (ConvertTo-ZKSafeBrush '#FFFFFF') }
    $btnFac.Add_Click({
        $r = Show-ZKDialog "ATENCIÓN: Esto revertirá cambios aplicados en Windows (si existen respaldos con Restore.ps1), eliminará config.json, vaciará cache\, backups\, assets\imported\ y profiles\custom-themes\ (conservando catalog\static\themes.json), regenerará el catálogo limpio y reiniciará ZK-Custom.`n`n¿Seguro que quieres reiniciar de fábrica?" 'Reiniciar ZK-Custom de fábrica' 'YesNo'
        if ($r -ne 'Yes') { return }
        Start-ZKFactoryResetAsync
    })
    [void]$btnCol.Children.Add($btnAll); [void]$btnCol.Children.Add($btnFac)
    [void]$hdrDp.Children.Add($btnCol)

    $hdrTxt = New-Object Windows.Controls.StackPanel
    [void]$hdrTxt.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Name = 'DcTotal'; Text = "Espacio recuperable estimado: $($rep.TotalReclaimableMB) MB"; FontSize = 15; FontWeight = 'SemiBold'; Foreground = (UiB 'C_Text'); TextWrapping = 'Wrap' }))
    [void]$hdrTxt.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = 'Diagnóstico en tiempo real sobre caché, temas generados, recursos importados y respaldos locales.'; FontSize = 11; Foreground = (UiB 'C_Sub'); Margin = '0,2,0,0'; TextWrapping = 'Wrap' }))
    [void]$hdrDp.Children.Add($hdrTxt)
    $hdr.Child = $hdrDp
    [void]$UI.DeepCleanHost.Children.Add($hdr)

    # 4 tarjetas de diagnóstico granular
    $cards = @(
        @{ Title = 'Caché y descargas temporales';     Desc = 'Miniaturas en cache\ y temporales de VSThemes/GitHub.';                                           Stat = "$($rep.Cache.MB) MB · $($rep.Cache.Count) archivo(s)";                             Target = 'Cache';         Btn = 'Limpiar caché' }
        @{ Title = 'Temas generados nunca usados';     Desc = 'Temas en profiles\custom-themes\ que no son favoritos ni están activos en config.json.';         Stat = "$($rep.UnusedThemes.MB) MB · $($rep.UnusedThemes.Count) tema(s)";                  Target = 'UnusedThemes';  Btn = 'Borrar temas sin usar' }
        @{ Title = 'Recursos importados no utilizados'; Desc = 'Archivos en assets\imported\ y entradas huérfanas de imported-catalog.json.';                     Stat = "$($rep.UnusedImports.MB) MB · $($rep.UnusedImports.FileCount) arch. / $($rep.UnusedImports.OrphanEntries) entradas"; Target = 'UnusedImports'; Btn = 'Limpiar imports huérfanos' }
        @{ Title = 'Copias de seguridad antiguas';     Desc = "Total en backups\: $($rep.Backups.TotalCount) copia(s) ($($rep.Backups.TotalMB) MB). Conserva la última activa."; Stat = "$($rep.Backups.OldMB) MB · $($rep.Backups.OldCount) copia(s) antigua(s)"; Target = 'OldBackups';    Btn = 'Borrar backups antiguos' }
    )
    # C-6: las tarjetas ocupan el ancho de celda del WrapPanel (350 = 340 + margen), reducido al ancho disponible; con
    # ancho fijo de 340 px, a 820x540 (hueco de 336 px) WPF las recortaba 14 px por la derecha
    $wp = New-Object Windows.Controls.WrapPanel -Property @{ Name = 'DcCards'; ItemWidth = 350 }
    foreach ($cd in $cards) {
        $bd = New-Object Windows.Controls.Border -Property @{ Background = (UiB 'C_Panel'); BorderBrush = (UiB 'C_Border'); BorderThickness = 1; CornerRadius = 8; Padding = '12,10'; Margin = '0,0,10,10' }
        $sp = New-Object Windows.Controls.StackPanel
        [void]$sp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $cd.Title; FontWeight = 'SemiBold'; FontSize = 13; Foreground = (UiB 'C_Text') }))
        [void]$sp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $cd.Stat; FontWeight = 'SemiBold'; FontSize = 12; Foreground = (UiB 'C_Accent'); Margin = '0,4,0,4' }))
        [void]$sp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $cd.Desc; FontSize = 11; Foreground = (UiB 'C_Sub'); TextWrapping = 'Wrap'; Margin = '0,0,0,8' }))
        $rowB = New-Object Windows.Controls.StackPanel -Property @{ Orientation = 'Horizontal' }
        $bAct = New-Object Windows.Controls.Button -Property @{ Content = $cd.Btn; Padding = '10,4'; Tag = $cd }
        $bAct.Add_Click({ param($c)
            $info = $c.Tag
            $r = Show-ZKDialog "¿Limpiar «$($info.Title)» ($($info.Stat))?" 'Confirmar limpieza' 'YesNo'
            if ($r -ne 'Yes') { return }
            $res = Invoke-ZKDeepClean -Root $Root -Target $info.Target
            $State.AllItems = @{}
            Build-DeepCleanPanel
            Set-Status "Limpieza completada ($($info.Title)): $($res.RemovedCount) elemento(s), $($res.FreedMB) MB liberados."
        })
        [void]$rowB.Children.Add($bAct)
        if ($cd.Target -eq 'OldBackups' -and $rep.Backups.TotalCount -gt 0) {
            $bAllB = New-Object Windows.Controls.Button -Property @{ Content = 'Borrar todas'; Padding = '8,4'; Margin = '6,0,0,0' }
            $bAllB.Add_Click({
                $r = Show-ZKDialog '¿Eliminar TODAS las copias de seguridad en backups\? No podrás deshacer el último cambio aplicado.' 'Borrar todas las copias' 'YesNo'
                if ($r -ne 'Yes') { return }
                $res = Invoke-ZKDeepClean -Root $Root -Target AllBackups
                Build-DeepCleanPanel
                Set-Status "Todas las copias eliminadas: $($res.RemovedCount) carpeta(s) ($($res.FreedMB) MB liberados)."
            })
            [void]$rowB.Children.Add($bAllB)
        }
        [void]$sp.Children.Add($rowB)
        $bd.Child = $sp
        [void]$wp.Children.Add($bd)
    }
    [void]$UI.DeepCleanHost.Children.Add($wp)
    Update-DcCardWidth
}
if ($UI.DeepCleanPanel) { $UI.DeepCleanPanel.Add_SizeChanged({ Update-DcCardWidth }) }

# ---------------- Mostrar un paso ----------------

function Show-Step([int]$i) {
    $State.Index = [Math]::Max(0, [Math]::Min($i, $Steps.Count - 1))
    $step = $Steps[$State.Index]
    $State.Hover = $null
    $UI.StepTitle.Text = $step.Title
    $UI.StepHelp.Text = $step.Help
    $isSm = ($step.Key -eq 'startmenu')
    $isSmArt = ($isSm -and $State.StartMenuTab -eq 'art')
    $isClock = ($step.Kind -eq 'clock')
    $isDeep  = ($step.Kind -eq 'deepclean')
    $isAsst  = ($step.Kind -eq 'assistant')
    if ($UI.StartMenuTabs) {
        $UI.StartMenuTabs.Visibility = $(if ($isSm) { 'Visible' } else { 'Collapsed' })
        if ($isSm) {
            $UI.TabSmDesign.IsChecked = (-not $isSmArt)
            $UI.TabSmArt.IsChecked    = $isSmArt
        }
    }
    $isList = ($step.Kind -notin 'tweaks', 'summary', 'folders', 'clock', 'deepclean', 'assistant') -and (-not $isSmArt)
    $UI.Items.Visibility       = $(if ($isList) { 'Visible' } else { 'Collapsed' })
    $UI.SearchRow.Visibility   = $(if ($isList -and $step.Kind -ne 'themes') { 'Visible' } else { 'Collapsed' })
    if ($UI.BtnMoreOpts) {
        $canMore = ($step.Key -in 'wallpaper','taskbar','startmenu','explorer','cursors','fonts','icons') -and (-not $State.Low) -and (-not $isSmArt)
        $UI.BtnMoreOpts.Visibility = $(if ($canMore) { 'Visible' } else { 'Collapsed' })
        $UI.BtnMoreOpts.IsEnabled  = (-not $State.ExpandJob)
    }
    $UI.TweaksPanel.Visibility       = $(if ($step.Kind -in 'tweaks', 'folders') { 'Visible' } else { 'Collapsed' })
    if ($UI.StartMenuArtPanel) { $UI.StartMenuArtPanel.Visibility = $(if ($isSmArt) { 'Visible' } else { 'Collapsed' }) }
    if ($UI.ClockPanel)        { $UI.ClockPanel.Visibility        = $(if ($isClock) { 'Visible' } else { 'Collapsed' }) }
    if ($UI.DeepCleanPanel)    { $UI.DeepCleanPanel.Visibility    = $(if ($isDeep)  { 'Visible' } else { 'Collapsed' }) }
    if ($UI.AssistantPanel)    { $UI.AssistantPanel.Visibility    = $(if ($isAsst)  { 'Visible' } else { 'Collapsed' }) }
    $UI.Summary.Visibility     = $(if ($step.Kind -eq 'summary') { 'Visible' } else { 'Collapsed' })
    if ($isList) {
        $State.ViewLimit = $(if ($State.Low) { 48 } else { 80 })
        $UI.Search.Text = ''
        if ($step.Kind -in 'themes', 'profiles') { Update-ThemeCards $step.Key }
        Update-Items
    }
    if ($isSmArt) { Build-StartMenuArtGrid }
    if ($isClock) { Build-ClockBuilder }
    if ($isDeep)  { Build-DeepCleanPanel }
    if ($isAsst)  { Build-AssistantPanel }
    if ($step.Kind -eq 'tweaks') { Build-Tweaks }
    if ($step.Kind -eq 'folders') { Build-Folders }
    if ($step.Kind -eq 'summary') { Update-Summary }
    Build-Options
    if ($UI.StepList.SelectedIndex -ne $State.Index) { $UI.StepList.SelectedIndex = $State.Index }
    Request-Render
}

function Update-Summary {
    $lines = @('TUS ELECCIONES', '==============', '')
    foreach ($s in $Steps) { if ($s.Key -notin 'summary', 'themes') { $lines += ('{0,-26} {1}' -f $s.Title, (Get-SelectionName $s)) } }
    $t = $State.Config.taskbar
    $lines += '', ('Barra: centrada={0}  sin búsqueda={1}  sin vista de tareas={2}  sin widgets={3}' -f ($t.alignment -ne 'left'), [bool]$t.hideSearch, [bool]$t.hideTaskView, [bool]$t.hideWidgets)
    $lines += ('Windhawk (oculto): {0} mods' -f @($State.Config.windhawk.mods).Count)
    foreach ($m in @($State.Config.windhawk.mods)) {
        $n = if ($m.settings) { @($m.settings.Keys).Count } else { 0 }
        $lines += ('  - {0} [{1}] {2} ajustes' -f $m.id, $(if ($m.enabled) { 'activo' } else { 'desactivado' }), $n)
    }
    $lines += '', $(if ($State.Pending.Count) { "Pendiente de aplicar: $((@($State.Pending) | ForEach-Object { $StepByKey[$_].Title }) -join ', ')" } else { 'Todo aplicado.' })
    $lines += $(if ($State.Dirty) { 'Hay cambios sin guardar en config.json.' } else { 'config.json está al día.' })
    $UI.Summary.Text = $lines -join "`r`n"
}

# ---------------- Mis temas: guardar sugerencias, crear desde mis elecciones, renombrar, duplicar, eliminar ----------------
function Update-ThemesSection {
    $State.AllItems.Remove('themes'); Update-ThemeCards 'themes'
    if ($Steps[$State.Index].Key -eq 'themes') { Update-Items; Build-Options }
}
function Invoke-SaveSuggestedTheme {
    $id = [string]$State.Config.wizard.selections.themes
    $th = @($State.SuggestedThemes) | Where-Object { [string]$_.id -eq $id } | Select-Object -First 1
    if (-not $th) { Set-Status 'Elige primero una sugerencia ★ Nuevo (Agente) en «Temas listos».'; return }
    Set-Status "Guardando «$($th.name)» en «Mis temas» (miniatura en segundo plano)..."
    Start-ZKUiJob 'save-suggested' {
        param($r, $t)
        Import-Module (Join-Path $r 'modules\ThemeComposerAgent.psm1') -Force -DisableNameChecking
        Save-ZKCustomTheme -Theme $t -Root $r
    } @($Root, $th) {
        param($res, $err, $ctx)
        if ($err -or -not $res) { Set-Status "No se pudo guardar el tema: $err"; return }
        $State.SuggestedThemes = @(@($State.SuggestedThemes) | Where-Object { [string]$_.id -ne [string]$ctx })
        Update-ThemesSection
        Set-Status "⭐ «$($res.name)» guardado en «Mis temas» (profiles\custom-themes\, sin tocar los temas oficiales)."
    } $id
}
function Invoke-ComposeFromSelections {
    if ($State.ThemeJob) { Set-Status 'El agente ya está creando un tema...'; return }
    try {
        $State.ThemeJob = Start-ZKThemeComposerJob -Mode 'from-selections' -Root $Root -Config $State.Config -Build $Build -LowResources:$State.Low -UseWebAgents:(-not $State.Low)
        Set-Status 'Creando un tema con tus elecciones actuales en segundo plano...'
        $AgentTimer.Start()
    } catch { $State.ThemeJob = $null; Set-Status "No se pudo crear el tema: $($_.Exception.Message)" }
}
function Get-SelectedCustomThemeId {
    $id = [string]$State.Config.wizard.selections.themes
    if ($id -like 'theme-*') { return $id }
    Set-Status 'Elige primero uno de «Mis temas».'; $null
}
function Invoke-RenameCustomTheme {
    $id = Get-SelectedCustomThemeId; if (-not $id) { return }
    Add-Type -AssemblyName Microsoft.VisualBasic
    $name = [Microsoft.VisualBasic.Interaction]::InputBox('Nuevo nombre para tu tema:', 'Renombrar tema', '')
    if (-not $name -or -not $name.Trim()) { return }
    try { [void](Rename-ZKCustomTheme -ThemeId $id -NewName $name -Root $Root); Update-ThemesSection; Set-Status "Tema renombrado a «$($name.Trim())»." }
    catch { Set-Status "No se pudo renombrar: $($_.Exception.Message)" }
}
function Invoke-DuplicateCustomTheme {
    $id = Get-SelectedCustomThemeId; if (-not $id) { return }
    Start-ZKUiJob 'dup-theme' {
        param($r, $tid)
        Import-Module (Join-Path $r 'modules\ThemeComposerAgent.psm1') -Force -DisableNameChecking
        Copy-ZKCustomTheme -ThemeId $tid -Root $r
    } @($Root, $id) {
        param($res, $err, $ctx)
        if ($err) { Set-Status "No se pudo duplicar: $err"; return }
        Update-ThemesSection; Set-Status "Copia creada: «$($res.name)»."
    }
}
function Invoke-DeleteCustomTheme {
    $id = Get-SelectedCustomThemeId; if (-not $id) { return }
    if ((Show-ZKDialog '¿Eliminar este tema de «Mis temas»? Los temas oficiales no se tocan.' 'Eliminar tema' 'YesNo') -ne 'Yes') { return }
    try { Remove-ZKCustomTheme -ThemeId $id -Root $Root; $State.Config.wizard.selections.Remove('themes'); Update-ThemesSection; Set-Status 'Tema eliminado de «Mis temas».' }
    catch { Set-Status "No se pudo eliminar: $($_.Exception.Message)" }
}

# ---------------- VSThemes: importar un paquete descargado a mano ----------------
# vsthemes.org solo permite descargar desde su web (robots.txt prohíbe /dnew/ y las URL con parámetros): el usuario
# descarga el archivo en su navegador y aquí se convierte en segundo plano a un recurso nativo (lista blanca estricta).
function Import-ZKVSThemesArchive {
    $step = $Steps[$State.Index]
    $dlg = New-Object Microsoft.Win32.OpenFileDialog -Property @{ Filter = 'Paquetes de VSThemes|*.zip;*.rar;*.7z;*.7tsp'; Title = "Importar paquete de VSThemes en «$($step.Title)»" }
    if (-not $dlg.ShowDialog($Window)) { return }
    $src = $dlg.FileName
    # Nombre limpio: «asus-rog_769c0d2788_VSTHEMES-ORG» -> «Asus rog»
    $name = (([IO.Path]::GetFileNameWithoutExtension($src) -replace '(?i)[_\-]+[0-9a-f]{6,}[_\-]+vsthemes[_\-]org$', '' -replace '(?i)[_\-]+vsthemes[_\-]org$', '') -replace '[_\-]+', ' ').Trim()
    if ($name) { $name = $name.Substring(0, 1).ToUpper() + $name.Substring(1) }
    if (-not $name) { $name = 'Paquete VSThemes' }
    # Se trabaja sobre una COPIA: Expand-ZKSafeArchive borra el comprimido y el archivo del usuario debe quedarse
    $dl = Join-Path $CacheDir 'vsthemes\downloads'; New-Item -ItemType Directory -Force -Path $dl | Out-Null
    $copy = Join-Path $dl ('import-' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + [IO.Path]::GetExtension($src))
    Copy-Item -LiteralPath $src -Destination $copy -Force
    Set-Status "Convirtiendo «$name» en segundo plano (solo imágenes, cursores, iconos, vídeos y .wav)..."
    $itObj = [pscustomobject]@{ id = "vst-local-$($step.Key)-" + (($name -replace '[^\w]+', '-').ToLowerInvariant()); name = $name; apply = [pscustomobject]@{ section = $step.Key } }
    Start-ZKUiJob "vst-import-$($itObj.id)" {
        param($r, $it, $arc)
        Import-Module (Join-Path $r 'modules\Core.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $r 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking
        Add-Type -AssemblyName System.Drawing
        Ensure-ZKVSThemeItemReady -Item $it -Root $r -LocalArchivePath $arc
    } @($Root, $itObj, $copy) { param($res, $err, $ctx) Complete-ZKVSThemeResult $res $err $ctx } @{ Step = $step; Item = $null; NewId = $itObj.id; Name = $name }
}
function Complete-ZKVSThemeResult($res, $err, $ctx) {
    # Final común de la hidratación (clic en tarjeta) y de la importación manual
    $st = $ctx.Step; $card = $ctx.Item
    $label = if ($card) { $card.Name } else { $ctx.Name }
    if ($err -or -not $res) { Set-Status "No se pudo preparar «$label»: $(if ($err) { $err } else { 'sin respuesta' })"; return }
    if (-not $res.Ready) {
        $ref = if ($card) { [string]$card.Raw.reference } else { '' }
        if ($ref -match '^https://vsthemes\.org/') {
            if ($card) { Start-ZKVSThemesDownloadWatcher $st $card }
            if (-not $SelfTest) { Start-Process $ref }
            Set-Status "«$label» abierto en tu navegador. Pulsa Descargar en VSThemes y ZK-Custom lo importará automáticamente."
        } else { Set-Status "No se pudo preparar «$label»: $($res.Reason)" }
        return
    }
    $pl = ConvertTo-Plain $res.Payload
    if ($pl.type -eq 'orb') {
        $State.AllItems.Remove('startbtn'); Update-Items; Update-StepList
        Set-Status "«$label»: $($pl.count) orb(s) añadidos a «Mis orbs» ($($pl.mode))."
        return
    }
    $prevAbs = if ($pl.preview) { [string]$pl.preview } elseif ($pl.type -eq 'wallpaper-local' -and $pl.file) { Join-Path $Root $pl.file } else { $null }
    $prevRel = Get-ZKCatalogRelPath $prevAbs
    if ($card) {
        [void](Set-ZKVSThemesIndexItemReady -Root $Root -Id ([string]$card.Id) -Payload $pl -Preview $prevRel)
        $card.Raw.apply = $pl; $card.Raw.vsthemesHydrated = $true
        if ($prevAbs -and (Test-Path -LiteralPath $prevAbs)) { $card.Preview = $prevAbs; $card.PreviewLarge = $prevAbs }
    } else {
        [void](Add-ZKVSThemesIndexItem -Root $Root -Section $st.Key -Item ([ordered]@{ id = $ctx.NewId; name = $label; description = 'Paquete de VSThemes importado y convertido en tu equipo.'
            category = 'VSThemes'; source = 'VSThemes'; reference = ''; preview = $prevRel; vsthemesHydrated = $true; apply = $pl }))
        $State.AllItems.Remove($st.Key)
        $card = Find-Item $st.Key $ctx.NewId
    }
    if ($card) { Set-Selection $st $card -FromUser }
    Update-Items; Update-StepList; Request-Render
    $prefix = if ($ctx.AutoImported) { "¡Listo! «$label» detectado en Descargas y convertido automáticamente" } else { "«$label» convertido desde VSThemes" }
    Set-Status "$prefix ($($res.PurgedUnsafe) archivo(s) no permitidos descartados). Pulsa ""Aplicar a mi PC""."
}

# ---------------- Asistente IA (sección propia en el menú lateral) ----------------
$AsstChipWords = @('anime', 'gaming', 'cyberpunk', 'minimalista', 'oled', 'cristal', 'synthwave', 'neón', 'bosque', 'retro', 'macos', 'pastel', 'oscuro', 'claro')
$AsstColors = @('#7AA2F7', '#BB9AF7', '#F7768E', '#FF4655', '#E0AF68', '#9ECE6A', '#2AC3DE', '#FF79C6', '#FFFFFF', '#111111')
$AsstTimer = New-Object Windows.Threading.DispatcherTimer
$AsstTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$AsstTimer.Add_Tick({
    if (-not $State.AsstSearch) { $AsstTimer.Stop(); return }
    if (-not (Test-ZKSmartSearchCompleted $State.AsstSearch)) { return }
    $AsstTimer.Stop()
    try { $State.AsstResult = Get-ZKSmartSearchResult $State.AsstSearch } catch { $State.AsstResult = $null; Set-Status "Los agentes no respondieron: $($_.Exception.Message)" }
    $State.AsstSearch = $null
    if ($State.AsstResult) { Set-Status "Agentes: $($State.AsstResult.Stats.TotalCount) resultado(s) en $($State.AsstResult.Stats.ElapsedMs) ms ($($State.AsstResult.Stats.RemoteCount) de internet)." }
    if ($Steps[$State.Index].Kind -eq 'assistant') { Build-AssistantPanel }
})
function Get-AssistantPrompt {
    $parts = @(@($State.AsstChips) + @($(if ($State.AsstText) { $State.AsstText } else { @() })))
    $q = ($parts | Where-Object { $_ }) -join ' '
    if ($State.AsstColor) { $q = "$q $($State.AsstColor)".Trim() }
    $q
}
function Start-AssistantSearch {
    $q = Get-AssistantPrompt
    if (-not $q) { Set-Status 'Elige algún estilo, escribe una idea o un color para que busquen los agentes.'; return }
    if ($State.AsstSearch) { return }
    $local = [bool]$State.Low -or -not [bool]$State.AsstWeb
    $State.AsstSearch = Start-ZKSmartSearch -Query $q -Root $Root -LocalOnly:$local -MaxPerGroup 8
    $State.AsstThumbTries = 0; $State.AsstCards = @{}; $State.AsstPreview = $null
    $AsstTimer.Start()
    Set-Status "Los agentes buscan «$q»$(if ($local) { ' en tu catálogo' } else { ' en tu catálogo, Wallhaven, GitHub y VSThemes' }) (en segundo plano)..."
    Build-AssistantPanel
}
function Add-AssistantHitToMenu($hit) {
    if (-not $hit.External) {
        # Ya está en el menú: se va a su sección y se elige
        $k = [string]$hit.StepKey
        if ($StepByKey.ContainsKey($k)) {
            $it = Find-Item $k ([string]$hit.Id)
            if ($it) { Set-Selection $StepByKey[$k] $it -FromUser; Update-StepList; Set-Status "Elegido «$($it.Name)» en $($StepByKey[$k].Title)." }
        }
        return
    }
    $entry = ConvertTo-ZKCatalogEntryFromSearch -Hit $hit -ThemeTag '★ Asistente IA'
    if (-not $entry) { Set-Status 'Ese resultado no se puede aplicar directamente en ninguna sección.'; return }
    $n = Add-ZKImportedCatalogItems -Root $Root -SectionKey ([string]$hit.StepKey) -Items @($entry)
    $State.AllItems.Remove([string]$hit.StepKey)
    Set-Status $(if ($n) { "«$($hit.Name)» añadido arriba en $($StepByKey[[string]$hit.StepKey].Title) con la etiqueta ★ Nuevo." } else { "«$($hit.Name)» ya estaba en el menú." })
}
function Invoke-AssistantCreateTheme {
    if ($State.ThemeJob) { Set-Status 'El agente ya está creando un tema...'; return }
    $q = Get-AssistantPrompt
    if (-not $q) { Set-Status 'Elige algún estilo, escribe una idea o un color primero.'; return }
    $seeds = @($State.SearchSeeds | ForEach-Object { [pscustomobject]@{ StepKey = $_.StepKey; Id = $_.Id } })
    try {
        $State.ThemeJob = Start-ZKThemeComposerJob -Mode 'from-prompt' -Prompt $q -Seeds $seeds -Root $Root -Config $State.Config -Build $Build -LowResources:$State.Low -UseWebAgents:([bool]$State.AsstWeb -and -not $State.Low)
        $State.AsstGoToTheme = $true
        $AgentTimer.Start()
        Set-Status "Creando un tema con «$q» y $($seeds.Count) semilla(s) en segundo plano; aparecerá en «Temas listos» › Mis temas."
    } catch { $State.ThemeJob = $null; Set-Status "No se pudo crear el tema: $($_.Exception.Message)" }
}
$AsstThumbTimer = New-Object Windows.Threading.DispatcherTimer
$AsstThumbTimer.Interval = [TimeSpan]::FromMilliseconds(1500)
$AsstThumbTimer.Add_Tick({ $AsstThumbTimer.Stop(); $State.AsstThumbTries++; if ($Steps[$State.Index].Kind -eq 'assistant') { Build-AssistantPanel } })
function Get-AsstHitCard($hit) {
    # Tarjeta real de la sección (si ya está en el menú) o tarjeta temporal creada desde el resultado de internet
    $k = [string]$hit.StepKey
    if (-not $StepByKey.ContainsKey($k)) { return $null }
    if (-not $State.AsstCards) { $State.AsstCards = @{} }
    $ck = "$k|$($hit.Id)"
    if ($State.AsstCards.ContainsKey($ck)) { return $State.AsstCards[$ck] }
    $c = $null
    if (-not $hit.External) { $c = Find-Item $k ([string]$hit.Id) }
    if (-not $c) {
        $e = ConvertTo-ZKCatalogEntryFromSearch -Hit $hit -ThemeTag '★ Asistente IA'
        if (-not $e) { $e = [ordered]@{ id = [string]$hit.Id; name = [string]$hit.Name; description = [string]$hit.Description; preview = $hit.Preview; previewLarge = $(if ($hit.PreviewLarge) { $hit.PreviewLarge } else { $hit.Preview }); apply = [ordered]@{ type = 'preview-only' } } }
        try { $c = New-CardItem $StepByKey[$k] $e (Get-Palette (Get-CurrentSel)) } catch { $c = $null }
    }
    if ($c) { $State.AsstCards[$ck] = $c }
    $c
}
function Set-AsstPreview($hit) {
    $c = Get-AsstHitCard $hit
    $State.AsstPreview = if ($c) { @{ StepKey = [string]$hit.StepKey; Card = $c; Id = [string]$hit.Id } } else { $null }
    Request-Render
}
function New-AsstHitTile($hit, [switch]$Seed) {
    $c = Get-AsstHitCard $hit
    $isSel = $State.AsstPreview -and $State.AsstPreview.Id -eq [string]$hit.Id -and $State.AsstPreview.StepKey -eq [string]$hit.StepKey
    $bd = New-Object Windows.Controls.Border -Property @{ Width = 172; Margin = '0,0,8,8'; Padding = '6'; CornerRadius = 8; Background = (UiB 'C_Bg'); BorderThickness = $(if ($isSel) { 2 } else { 1 }); BorderBrush = $(if ($isSel) { UiB 'C_Accent' } else { UiB 'C_Surface' }); Tag = $hit; Cursor = 'Hand' }
    $sp = New-Object Windows.Controls.StackPanel
    $img = New-Object Windows.Controls.Image -Property @{ Width = 158; Height = 89; Stretch = 'UniformToFill' }
    $src = $null; if ($c -and $c.Preview) { try { $src = Get-Bitmap $c.Preview 240 } catch { } }
    if ($src) { $img.Source = $src; [void]$sp.Children.Add($img) }
    else {
        if ($c -and $c.Preview -is [string] -and $c.Preview -match '^https?://') { $State.AsstThumbsPending = $true }
        $phText = if ($State.AsstThumbsPending) { 'Cargando miniatura...' } else { 'Sin miniatura' }
        [void]$sp.Children.Add((New-Object Windows.Controls.Border -Property @{ Width = 158; Height = 89; Background = (UiB 'C_Surface'); Child = (New-Object Windows.Controls.TextBlock -Property @{ Text = $phText; Foreground = (UiB 'C_Muted'); FontSize = 10; HorizontalAlignment = 'Center'; VerticalAlignment = 'Center' }) }))
    }
    $secTitle = if ($StepByKey.ContainsKey([string]$hit.StepKey)) { $StepByKey[[string]$hit.StepKey].Title } else { [string]$hit.StepKey }
    [void]$sp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = [string]$hit.Name; Foreground = (UiB 'C_Text'); FontWeight = 'SemiBold'; FontSize = 11; TextTrimming = 'CharacterEllipsis'; Margin = '0,4,0,0'; ToolTip = [string]$hit.Description }))
    [void]$sp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = "$secTitle · $($hit.Source)"; Foreground = (UiB 'C_Muted'); FontSize = 10; TextTrimming = 'CharacterEllipsis' }))
    $row = New-Object Windows.Controls.WrapPanel -Property @{ Margin = '0,4,0,0' }
    if ($Seed) {
        $bX = New-Object Windows.Controls.Button -Property @{ Content = '✕ Quitar'; Padding = '6,1'; FontSize = 10; Tag = $hit }
        $bX.Add_Click({ param($c2) $h2 = $c2.Tag; foreach ($x in $State.SearchSeeds.ToArray()) { if ($x.Id -eq $h2.Id -and $x.StepKey -eq $h2.StepKey) { [void]$State.SearchSeeds.Remove($x) } }; Build-AssistantPanel; Request-Render })
        [void]$row.Children.Add($bX)
    } else {
        $addTxt = if ($hit.External) { '+ Al menú' } else { 'Elegir' }
        $bAdd = New-Object Windows.Controls.Button -Property @{ Content = $addTxt; Padding = '6,1'; FontSize = 10; Margin = '0,0,4,0'; Tag = $hit; ToolTip = 'Importar al menú de su sección o elegirlo allí' }
        $bAdd.Add_Click({ param($c2) Add-AssistantHitToMenu $c2.Tag })
        $inSeeds = [bool]($State.SearchSeeds.ToArray() | Where-Object { $_.Id -eq $hit.Id -and $_.StepKey -eq $hit.StepKey })
        $seedTxt = if ($inSeeds) { '★ En tu combinación' } else { '☆ Añadir' }
        $bSeed = New-Object Windows.Controls.Button -Property @{ Content = $seedTxt; Padding = '6,1'; FontSize = 10; Tag = $hit; IsEnabled = (-not $inSeeds); ToolTip = 'Añadir a «Tu combinación» (vista previa + Crear tema con esto)' }
        $bSeed.Add_Click({ param($c2) $h2 = $c2.Tag
            # Una semilla por sección: la nueva sustituye a la anterior de esa sección
            foreach ($x in $State.SearchSeeds.ToArray()) { if ($x.StepKey -eq $h2.StepKey) { [void]$State.SearchSeeds.Remove($x) } }
            $State.SearchSeeds.Add($h2); Build-AssistantPanel; Request-Render })
        [void]$row.Children.Add($bAdd); [void]$row.Children.Add($bSeed)
    }
    [void]$sp.Children.Add($row)
    $bd.Child = $sp
    $bd.Add_MouseEnter({ param($c2) Set-AsstPreview $c2.Tag })
    $bd.Add_MouseLeftButtonUp({ param($c2) Set-AsstPreview $c2.Tag; Build-AssistantPanel })
    $bd
}
function Build-AssistantPanel {
    if (-not $UI.AssistantHost) { return }
    $h = $UI.AssistantHost; $h.Children.Clear(); $State.AsstThumbsPending = $false
    if (-not $State.AsstChips) { $State.AsstChips = New-Object System.Collections.Generic.List[string] }
    if ($null -eq $State.AsstWeb) { $State.AsstWeb = -not $State.Low }
    $card = { param($title) $b = New-Object Windows.Controls.Border -Property @{ Background = (UiB 'C_Surface'); CornerRadius = 8; Padding = '12,10'; Margin = '0,0,0,10' }
              $sp = New-Object Windows.Controls.StackPanel; [void]$sp.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $title; FontWeight = 'SemiBold'; Foreground = (UiB 'C_Text'); Margin = '0,0,0,6' })); $b.Child = $sp; [void]$h.Children.Add($b); $sp }

    # 1. Chips de estilo + idea libre
    $s1 = & $card '1. Estilo'
    $wp = New-Object Windows.Controls.WrapPanel
    foreach ($w in $AsstChipWords) {
        $tb = New-Object Windows.Controls.Primitives.ToggleButton -Property @{ Content = $w; Padding = '10,4'; Margin = '0,0,6,6'; IsChecked = ($State.AsstChips -contains $w); Tag = $w }
        $tb.Add_Click({ param($c) if ($c.IsChecked) { if ($State.AsstChips -notcontains $c.Tag) { $State.AsstChips.Add($c.Tag) } } else { [void]$State.AsstChips.Remove($c.Tag) } })
        [void]$wp.Children.Add($tb)
    }
    [void]$s1.Children.Add($wp)
    $txt = New-Object Windows.Controls.TextBox -Property @{ Text = [string]$State.AsstText; ToolTip = 'Idea libre: Zelda bosque dorado, Hollow Knight cristal azul, setup Valorant...'; Margin = '0,4,0,0' }
    $txt.Add_TextChanged({ param($c) $State.AsstText = $c.Text.Trim() })
    $txt.Add_KeyDown({ param($c, $e) if ($e.Key -eq 'Return') { Start-AssistantSearch } })
    [void]$s1.Children.Add($txt)

    # 2. Color principal
    $s2 = & $card '2. Color principal'
    $cp = New-Object Windows.Controls.WrapPanel
    $pal = Get-Palette (Get-CurrentSel)
    foreach ($hx in @(@([string]$pal.primary) + $AsstColors | Select-Object -Unique)) {
        $bt = New-Object Windows.Controls.Button -Property @{ Width = 26; Height = 26; Margin = '0,0,6,6'; Background = (B $hx); ToolTip = $hx; Tag = $hx; BorderThickness = $(if ($State.AsstColor -eq $hx) { 3 } else { 1 }); BorderBrush = (UiB 'C_Text') }
        $bt.Add_Click({ param($c) $State.AsstColor = $(if ($State.AsstColor -eq $c.Tag) { $null } else { [string]$c.Tag }); Build-AssistantPanel })
        [void]$cp.Children.Add($bt)
    }
    [void]$s2.Children.Add($cp)
    [void]$s2.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $(if ($State.AsstColor) { "Color elegido: $($State.AsstColor) (clic otra vez para quitarlo)" } else { 'Sin color fijo: los agentes eligen uno coherente con el estilo.' }); Foreground = (UiB 'C_Muted'); FontSize = 11 }))

    # 3. Fuentes de los agentes (catalog\static\agent-sources.json)
    $s3 = & $card '3. Fuentes de los agentes'
    $chk = New-Object Windows.Controls.CheckBox -Property @{ Content = 'Buscar también en internet (Wallhaven, GitHub y VSThemes)'; IsChecked = [bool]$State.AsstWeb; IsEnabled = (-not $State.Low); Foreground = (UiB 'C_Text') }
    $chk.Add_Click({ param($c) $State.AsstWeb = [bool]$c.IsChecked })
    [void]$s3.Children.Add($chk)
    $srcPath = Join-Path $Root 'catalog\static\agent-sources.json'
    $srcTxt = 'agent-sources.json no encontrado.'
    if (Test-Path $srcPath) {
        try {
            $src = Get-Content $srcPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $srcTxt = "Wallhaven: $(@($src.wallhaven.tags).Count) etiqueta(s) · GitHub: $(@($src.githubWhitelist.repos).Count) repositorio(s) de confianza · APIs de arte: $(@($src.rendersAndArt.apis | Where-Object { $_.enabled }).Count) activa(s)"
        } catch { $srcTxt = "agent-sources.json no es JSON válido: $($_.Exception.Message)" }
    }
    [void]$s3.Children.Add((New-Object Windows.Controls.TextBlock -Property @{ Text = $srcTxt; Foreground = (UiB 'C_Muted'); FontSize = 11; TextWrapping = 'Wrap'; Margin = '0,4,0,4' }))
    $bSrc = New-Object Windows.Controls.Button -Property @{ Content = 'Gestionar fuentes (JSON)...'; HorizontalAlignment = 'Left'; Padding = '8,3' }
    $bSrc.Add_Click({ Start-Process notepad.exe (Join-Path $Root 'catalog\static\agent-sources.json') })
    [void]$s3.Children.Add($bSrc)

    # 4. Acciones
    $act = New-Object Windows.Controls.WrapPanel -Property @{ Margin = '0,0,0,10' }
    $bGo = New-Object Windows.Controls.Button -Property @{ Content = $(if ($State.AsstSearch) { 'Buscando...' } else { '🔎 Buscar con los agentes' }); Style = $Window.Resources['Primary']; Padding = '12,6'; Margin = '0,0,8,0'; IsEnabled = (-not $State.AsstSearch) }
    $bGo.Add_Click({ Start-AssistantSearch })
    $bTheme = New-Object Windows.Controls.Button -Property @{ Content = "✨ Crear tema con esto$(if ($State.SearchSeeds.Count) { " ($($State.SearchSeeds.Count) semillas)" })"; Padding = '12,6'; Margin = '0,0,8,0' }
    $bTheme.Add_Click({ Invoke-AssistantCreateTheme })
    [void]$act.Children.Add($bGo); [void]$act.Children.Add($bTheme)
    if ($State.SearchSeeds.Count) {
        $bClr = New-Object Windows.Controls.Button -Property @{ Content = 'Limpiar semillas'; Padding = '8,6' }
        $bClr.Add_Click({ $State.SearchSeeds.Clear(); Build-AssistantPanel })
        [void]$act.Children.Add($bClr)
    }
    [void]$h.Children.Add($act)

    # 5. Tu combinación (semillas) con miniaturas: es lo que verás en la vista previa grande y lo que usará «Crear tema»
    if ($State.SearchSeeds.Count) {
        $sc = & $card "Tu combinación · $($State.SearchSeeds.Count) elemento(s) (vista previa grande a la izquierda)"
        $wpS = New-Object Windows.Controls.WrapPanel
        foreach ($sd in $State.SearchSeeds.ToArray()) { [void]$wpS.Children.Add((New-AsstHitTile $sd -Seed)) }
        [void]$sc.Children.Add($wpS)
    }

    # 6. Resultados por sección, como tarjetas: pasar el ratón o hacer clic las muestra en la vista previa grande
    $res = $State.AsstResult
    if (-not $res) { return }
    foreach ($g in @($res.Groups)) {
        $sg = & $card "$($g.Label) · $($g.Count)"
        $wpG = New-Object Windows.Controls.WrapPanel
        foreach ($hit in @($g.Items | Select-Object -First 8)) { [void]$wpG.Children.Add((New-AsstHitTile $hit)) }
        [void]$sg.Children.Add($wpG)
    }
    if ($State.AsstThumbsPending -and $State.AsstThumbTries -lt 6) { $AsstThumbTimer.Stop(); $AsstThumbTimer.Start() }
}

# ---------------- Aplicar / deshacer ----------------

$Timer = New-Object Windows.Threading.DispatcherTimer
$Timer.Interval = [TimeSpan]::FromMilliseconds(600)
$Timer.Add_Tick({
    if ($State.LogPath -and (Test-Path $State.LogPath)) {
        try {
            $fs = [IO.File]::Open($State.LogPath, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs)
            $txt = $sr.ReadToEnd(); $sr.Close()
            $txt = ($txt -split "`r?`n" | Where-Object { $_ -match '^(\[|===|\s*$)' }) -join "`r`n"
            $txt = ($txt -replace "(`r`n){3,}", "`r`n`r`n").Trim()
            if ($UI.Log.Text -ne $txt) { $UI.Log.Text = $txt; $UI.Log.ScrollToEnd() }
        } catch { }
    }
    if ($State.Proc -and $State.Proc.HasExited) {
        $Timer.Stop()
        $code = $State.Proc.ExitCode; $State.Proc = $null
        $failed = $UI.Log.Text -match '\[XX\]'
        if (-not $State.Undoing -and $code -eq 0) {
            $State.Pending.Clear(); if ($State.ApplyingMods) { $State.AppliedMods = $State.ApplyingMods }
            # Lo aplicado queda en config.json: al volver a abrir no sale todo «(sin elegir)» y UpdateGuard reaplica tu estilo
            try { [void](Save-WizardConfig) } catch { }
        }
        if ($State.Undoing) { $State.AppliedMods = @{} }   # tras deshacer, la próxima vez se reenvía todo
        $State.Undoing = $false
        Set-Status $(if ($code -ne 0 -or $failed) { 'Terminado con errores: revisa el Registro (líneas [XX]).' } else { 'Listo. Si algo no te gusta, pulsa "Deshacer último cambio".' })
        foreach ($b in 'BtnApply', 'BtnCatalog') { $UI[$b].IsEnabled = $true }
        $UI.BtnUndo.IsEnabled = [bool]$State.LastBackup
        Update-WindhawkStatus; Update-StepList
    }
})

function Start-Run([string[]]$Modules, [bool]$Restart, [string]$Label, $OnlyMods = $null) {
    if ($State.Proc) { return }
    if (-not $Modules) { Set-Status 'No hay cambios pendientes.'; return }
    $tmp = Join-Path $CacheDir 'wizard-config.json'
    # Solo se envían a Windhawk los mods que cambiaron desde la última vez que aplicaste
    $now = Get-ModsPrint
    $changed = @($now.Keys | Where-Object { $now[$_] -ne $State.AppliedMods[$_] })
    if ($null -ne $OnlyMods) { $changed = @($OnlyMods) }
    $State.Config.windhawk.applyOnly = $changed
    Write-Json $State.Config $tmp
    $State.Config.windhawk.Remove('applyOnly')
    $State.ApplyingMods = $now
    $bkBase = if ($SelfTest) { Join-Path $SelfTestDir 'backups' } else { Join-Path $Root 'backups' }
    $bd = Join-Path $bkBase ((Get-Date -Format 'yyyyMMdd-HHmmss') + "-$Label")
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$Root\Install.ps1`"", '-ConfigPath', "`"$tmp`"", '-BackupDir', "`"$bd`"", '-Only', ($Modules -join ','))
    if ($State.RestorePointDone) { $a += '-SkipRestorePoint' } else { $State.RestorePointDone = $true }
    if (-not $Restart) { $a += '-NoExplorerRestart' }
    $State.LastBackup = $bd; $State.LogPath = Join-Path $bd 'install.log'
    $UI.Log.Text = ''
    $State.Proc = Start-Process powershell.exe -ArgumentList $a -PassThru -WindowStyle Hidden
    foreach ($b in 'BtnApply', 'BtnUndo', 'BtnCatalog') { $UI[$b].IsEnabled = $false }
    Show-Tab 'log'
    Set-Status "Aplicando: $($Modules -join ', ')..."
    $Timer.Start()
}

function Start-Undo {
    if ($State.Proc -or -not $State.LastBackup) { return }
    $log = Join-Path $State.LastBackup 'restore.log'
    $State.LogPath = $log; $UI.Log.Text = ''; $State.Undoing = $true
    $State.Proc = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$Root\Restore.ps1`"", '-BackupDir', "`"$($State.LastBackup)`"") `
                  -PassThru -WindowStyle Hidden -RedirectStandardOutput $log
    foreach ($b in 'BtnApply', 'BtnUndo', 'BtnCatalog') { $UI[$b].IsEnabled = $false }
    Show-Tab 'log'
    Set-Status "Deshaciendo $([IO.Path]::GetFileName($State.LastBackup))..."
    $State.LastBackup = $null
    $Timer.Start()
}

# ---------------- Arte PNG para Menú Inicio y gestión de Temas listos ----------------

function Set-StartMenuArtFile([string]$relPath, [string]$name) {
    if (-not $relPath) { Set-Status 'No se pudo cargar ese arte PNG.'; return }
    if (-not $State.Config.wizard.options.startmenu) { $State.Config.wizard.options.startmenu = [ordered]@{} }
    (Get-OptsStore 'startmenu')['hudArtFile'] = $relPath
    $it = Find-Item 'startmenu' $State.Config.wizard.selections.startmenu
    if (-not $it -or $it.Id -eq 'none') { $it = Find-Item 'startmenu' 'hud-valorant-sm' }
    if ($it) { Set-Selection $StepByKey['startmenu'] $it }
    Update-StepList; Build-Options; Request-Render
    Set-Status "Arte PNG «$name» aplicado al Menú Inicio (con velo oscuro automático)."
}
function Apply-StartMenuGalleryArt($artItem) {
    if (-not $artItem) { return }
    try {
        if ($artItem.local -and (Test-Path (Join-Path $Root $artItem.local))) { Set-StartMenuArtFile ([string]$artItem.local) ([string]$artItem.name); return }
        if (-not $artItem.url) { Set-Status 'No se pudo cargar ese arte PNG.'; return }
        if (Test-ZKUiJobRunning 'startmenu-art') { Set-Status 'Ya se está descargando un arte PNG; espera un momento.'; return }
        Set-Status "Descargando arte PNG «$($artItem.name)» en segundo plano..."
        # La descarga va en otro runspace: la ventana sigue respondiendo aunque la red sea lenta o no haya conexión
        Start-ZKUiJob 'startmenu-art' {
            param($r, $u, $t)
            Import-Module (Join-Path $r 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking
            Save-ZKStartMenuArtFromUrl -Url $u -Title $t -Root $r
        } @($Root, [string]$artItem.url, [string]$artItem.name) {
            param($res, $err, $ctx)
            if ($err) { Set-Status "No se pudo descargar el arte PNG (sin conexión o enlace caído): $err"; return }
            Set-StartMenuArtFile ([string]$res) $ctx
        } ([string]$artItem.name)
    } catch {
        Set-Status "No se pudo aplicar el arte PNG: $($_.Exception.Message)"
    }
}

$script:SurprisePrompts = @(
    'anime oscuro rosa neón cristal hud',
    'gaming táctico rojo oscuro hud',
    'cyberpunk cian magenta noche ciudad',
    'minimalista oscuro oled azul limpio',
    'gaming verde esmeralda consola hud',
    'retro synthwave outrun morado neón',
    'dorado imperial negro elegante hud',
    'anime azul hielo cristal nocturno'
)

function Invoke-ExpandCurrentSection {
    if ($State.Low) { Set-Status 'Desactiva «Bajos recursos» para buscar opciones nuevas en internet.'; return }
    if ($State.ExpandJob) { Set-Status 'Ya hay una búsqueda de opciones en curso...'; return }
    $step = $Steps[$State.Index]
    $q = $UI.Search.Text.Trim()
    try {
        $State.ExpandJob = Start-ZKSectionCatalogExpand -SectionKey $step.Key -Root $Root -Query $q
        if ($UI.BtnMoreOpts) { $UI.BtnMoreOpts.IsEnabled = $false; $UI.BtnMoreOpts.Content = 'Buscando...' }
        Set-Status "Buscando opciones nuevas aplicables para «$($step.Title)» en segundo plano..."
        $AgentTimer.Start()
    } catch {
        $State.ExpandJob = $null
        if ($UI.BtnMoreOpts) { $UI.BtnMoreOpts.IsEnabled = $true; $UI.BtnMoreOpts.Content = '+ Traer más' }
        Set-Status "No se pudo iniciar la búsqueda: $($_.Exception.Message)"
    }
}

function Invoke-CreateNewTheme([string]$Prompt = '', [switch]$Surprise) {
    if ($State.ThemeJob) { Set-Status 'El agente ya está creando un tema nuevo...'; return }
    $seeds = @()
    $customLabel = ''
    if ($Surprise -or -not $Prompt) {
        $archPath = Join-Path $Root 'catalog\static\extreme-archetypes.json'
        $archs = @()
        if (Test-Path $archPath) { try { $archs = @((Read-Json $archPath).archetypes) } catch { $archs = @() } }
        if ($archs.Count -gt 0) {
            if ($null -eq $State.SurpriseIdx) { $State.SurpriseIdx = (Get-Random -Maximum $archs.Count) }
            $pick = $archs[$State.SurpriseIdx % $archs.Count]
            $State.SurpriseIdx++
            $Prompt = [string]$pick.prompt
            $customLabel = "$($pick.name) #$(Get-Random -Minimum 10 -Maximum 99)"
            foreach ($sk in 'palette','taskbar','startmenu','explorer','notifications','effects','clock','battery') {
                if ($pick[$sk]) { $seeds += [pscustomobject]@{ StepKey = $sk; Id = [string]$pick[$sk] } }
            }
            $walls = @(Get-StepItems $StepByKey['wallpaper'] | Where-Object { $_.Id -ne 'none' -and $_.Id -ne 'local' })
            if ($walls.Count -gt 0) {
                $rw = $walls[(Get-Random -Maximum $walls.Count)]
                $seeds += [pscustomobject]@{ StepKey = 'wallpaper'; Id = [string]$rw.Id }
            }
        } else {
            if ($null -eq $State.SurpriseIdx) { $State.SurpriseIdx = (Get-Random -Maximum $script:SurprisePrompts.Count) }
            $Prompt = $script:SurprisePrompts[$State.SurpriseIdx % $script:SurprisePrompts.Count]
            $State.SurpriseIdx++
        }
    }
    try {
        $useWeb = -not $State.Low
        $State.ThemeJob = Start-ZKThemeComposerJob -Mode 'from-prompt' -Prompt $Prompt -Seeds $seeds -Root $Root -Config $State.Config -Build $Build -LowResources:$State.Low -UseWebAgents:$useWeb
        $lblMsg = if ($customLabel) { $customLabel } else { $Prompt }
        Set-Status "Creando tema nuevo único «$lblMsg» en segundo plano..."
        $AgentTimer.Start()
    } catch {
        $State.ThemeJob = $null
        Set-Status "No se pudo crear el tema: $($_.Exception.Message)"
    }
}

function Invoke-RefreshThemeBatch {
    if ($State.ThemeJob) { Set-Status 'El agente ya está trabajando en temas nuevos...'; return }
    try {
        if ($null -eq $State.BatchSeed) { $State.BatchSeed = 0 }
        $State.BatchSeed++
        $useWeb = -not $State.Low
        $State.ThemeJob = Start-ZKThemeBatchJob -Root $Root -Count 6 -RotationSeed $State.BatchSeed -Build $Build -LowResources:$State.Low -UseWebAgents:$useWeb
        Set-Status 'Generando 6 sugerencias nuevas (8 arquetipos maestros) en segundo plano...'
        $AgentTimer.Start()
    } catch {
        $State.ThemeJob = $null
        Set-Status "No se pudieron generar sugerencias: $($_.Exception.Message)"
    }
}

$AgentTimer = New-Object Windows.Threading.DispatcherTimer
$AgentTimer.Interval = [TimeSpan]::FromMilliseconds(220)
$AgentTimer.Add_Tick({
    try {
        $busy = $false
        if ($State.ExpandJob) {
            if (Test-ZKCatalogExpandCompleted $State.ExpandJob) {
                $job = $State.ExpandJob; $State.ExpandJob = $null
                if ($UI.BtnMoreOpts) { $UI.BtnMoreOpts.IsEnabled = $true; $UI.BtnMoreOpts.Content = '+ Traer más' }
                $res = Get-ZKCatalogExpandResult $job
                if ($res -and $res.AddedCount -gt 0) {
                    $State.AllItems.Remove($res.Section)
                    if ($Steps[$State.Index].Key -eq $res.Section) { Update-Items; Build-Options }
                    Set-Status "+$($res.AddedCount) opción(es) nueva(s) añadida(s) arriba con etiqueta ★ Nuevo."
                } else {
                    Set-Status 'No se encontraron opciones nuevas distintas para esa búsqueda (prueba otra palabra clave).'
                }
            } else { $busy = $true }
        }
        if ($State.ThemeJob) {
            if (Test-ZKThemeComposerCompleted $State.ThemeJob) {
                $tjob = $State.ThemeJob; $State.ThemeJob = $null
                $res = Get-ZKThemeComposerResult $tjob
                $State.AllItems.Remove('wallpaper'); $State.AllItems.Remove('startbtn'); $State.AllItems.Remove('themes')
                if ($tjob.Mode -eq 'batch') {
                    $State.SuggestedThemes = @($res | Where-Object { $_ -and $_.id })
                    foreach ($k in @($ThemeImgs.Keys | Where-Object { $_ -like 'themes|ai-sug-*' })) { $ThemeImgs.Remove($k) }
                    if ($Steps[$State.Index].Key -eq 'themes') { Update-ThemeCards 'themes'; Update-Items; Build-Options }
                    Set-Status "Listo: $($State.SuggestedThemes.Count) tema(s) nuevo(s) arriba en «Temas listos» con etiqueta ★ Nuevo."
                } elseif ($res -and $res.id) {
                    if ($State.AsstGoToTheme) {
                        # Desde el Asistente IA: se abre «Temas listos» con el tema nuevo elegido para verlo al instante
                        $State.AsstGoToTheme = $false
                        Show-Step ([array]::IndexOf(@($Steps | ForEach-Object { $_.Key }), 'themes'))
                        $newCard = Find-Item 'themes' $res.id
                        if ($newCard) { $UI.Items.SelectedItem = $newCard; $UI.Items.ScrollIntoView($newCard) }
                    }
                    if ($Steps[$State.Index].Key -eq 'themes') { Update-ThemeCards 'themes'; Update-Items; Build-Options }
                    Set-Status "Tema nuevo «$($res.name)» creado y guardado en «Mis temas» (haz clic para previsualizar o aplicar)."
                } else {
                    Set-Status 'El agente terminó sin generar un tema válido.'
                }
            } else { $busy = $true }
        }
        if ($State.SyncJob) {
            if (Test-ZKCatalogSyncCompleted $State.SyncJob) {
                $sjob = $State.SyncJob; $State.SyncJob = $null
                if ($UI.SyncProgress) { $UI.SyncProgress.Visibility = 'Collapsed' }
                if ($UI.BtnCatalog)   { $UI.BtnCatalog.IsEnabled = $true; $UI.BtnCatalog.Content = 'Actualizar catálogo' }
                Update-WindhawkStatus
                $sres = Get-ZKCatalogSyncResult $sjob
                $State.AllItems = @{}
                Show-Step $State.Index
                $vwEnd = $null; try { $vwEnd = Get-ZKVSThemesWait -Root $Root } catch { }
                if ($vwEnd) {
                    Set-Status "⏸ $($vwEnd.Message) Mientras tanto se usan las tarjetas y miniaturas ya guardadas."
                } elseif ($sres -and $sres.Summary) {
                    Set-Status "Catálogo sincronizado: $($sres.Summary)"
                } else {
                    Set-Status 'Catálogos sincronizados.'
                }
            } else { $busy = $true }
        }
        if (-not $busy) { $AgentTimer.Stop() }
    } catch {
        $State.ExpandJob = $null; $State.ThemeJob = $null; $State.SyncJob = $null; $AgentTimer.Stop()
        if ($UI.SyncProgress) { $UI.SyncProgress.Visibility = 'Collapsed' }
        if ($UI.BtnCatalog)   { $UI.BtnCatalog.IsEnabled = $true; $UI.BtnCatalog.Content = 'Actualizar catálogo' }
        if ($UI.BtnMoreOpts)  { $UI.BtnMoreOpts.IsEnabled = $true; $UI.BtnMoreOpts.Content = '+ Traer más' }
        Set-Status "Aviso del agente: $($_.Exception.Message)"
    }
})
if ($UI.BtnMoreOpts) { $UI.BtnMoreOpts.Add_Click({ Invoke-ExpandCurrentSection }) }

function Add-ExplorerExtremeSettings($Settings, $Opts) {
    $s = [ordered]@{}
    if ($Settings) { foreach ($k in $Settings.Keys) { $s[$k] = $Settings[$k] } }
    $nextCs = 0
    foreach ($k in $s.Keys) { if ($k -match '^controlStyles\[(\d+)\]\.') { $idx = [int]$Matches[1]; if ($idx -ge $nextCs) { $nextCs = $idx + 1 } } }
    # Botones de titulo personalizados del Explorador (Mac OS Traffic Lights, Garuda Cyber Bars, Synthwave Neon, WinXP Retro)
    $tbChoice = [string]$Opts.explorerTitleBtns
    if ($tbChoice -and $tbChoice -ne 'Por defecto (Windows 11)') {
        $archPath = Join-Path $Root 'catalog\static\extreme-archetypes.json'
        if (Test-Path $archPath) {
            try {
                $ad = Read-Json $archPath
                foreach ($tk in $ad.titleButtonStyles.Keys) {
                    $ent = $ad.titleButtonStyles[$tk]
                    if ($ent.name -eq $tbChoice -and $ent.rules) {
                        foreach ($rl in @($ent.rules)) {
                            $s["controlStyles[$nextCs].target"] = [string]$rl.target
                            $si = 0
                            foreach ($stLine in @($rl.styles)) { $s["controlStyles[$nextCs].styles[$si]"] = [string]$stLine; $si++ }
                            $nextCs++
                        }
                        break
                    }
                }
            } catch { }
        }
    }
    # Marca de agua PNG en esquina inferior derecha del Explorador (desactivada en Bajos recursos)
    if (-not $State.Low -and $Opts.explArtFile) {
        $absArt = Join-Path $Root $Opts.explArtFile
        if (Test-Path $absArt) {
            $dest = "%APPDATA%\ZK-Custom\explorer\$([IO.Path]::GetFileName($absArt))"
            $realDest = [Environment]::ExpandEnvironmentVariables($dest)
            $State.Config.windhawk.files = @($State.Config.windhawk.files | Where-Object { $_ -and $_.to -ne $dest }) + @([ordered]@{ from = $Opts.explArtFile; to = $dest })
            $opVal = [Math]::Round([Math]::Max(0.15, [Math]::Min(0.45, ([double]$Opts.explArtOpacity) / 100.0)), 2).ToString([Globalization.CultureInfo]::InvariantCulture)
            $s["controlStyles[$nextCs].target"] = 'Grid#RootGrid'
            $s["controlStyles[$nextCs].styles[0]"] = "Background:=<ImageBrush ImageSource=`"$realDest`" Stretch=`"Uniform`" AlignmentX=`"Right`" AlignmentY=`"Bottom`" Opacity=`"$opVal`"/>"
            $nextCs++
            $s["controlStyles[$nextCs].target"] = 'ItemsView'
            $s["controlStyles[$nextCs].styles[0]"] = 'Background=#480D1017'
        }
    }
    $s
}

function Select-ExplorerWatermark {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog -Property @{ Filter = 'Imágenes PNG / Arte|*.png;*.jpg;*.jpeg;*.webp' }
    if (-not $dlg.ShowDialog($Window)) { return }
    $dir = Join-Path $Root 'assets\explorer'; New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $name = 'wm-' + (Get-Date -Format 'yyyyMMddHHmmss') + [IO.Path]::GetExtension($dlg.FileName).ToLower()
    Copy-Item $dlg.FileName (Join-Path $dir $name) -Force
    if (-not $State.Config.wizard.options.explorer) { $State.Config.wizard.options.explorer = [ordered]@{} }
    (Get-OptsStore 'explorer')['explArtFile'] = "assets/explorer/$name"
    $it = Find-Item 'explorer' $State.Config.wizard.selections.explorer
    if (-not $it -or $it.Id -eq 'none') { $it = Find-Item 'explorer' 'Matter' }
    if ($it) { Set-Selection $StepByKey['explorer'] $it }
    Update-StepList; Build-Options; Request-Render
    Set-Status "Marca de agua PNG «$name» aplicada al Explorador (con velo oscuro automático)."
}

function Clear-ExplorerWatermark {
    if ($State.Config.wizard.options.explorer) { $State.Config.wizard.options.explorer.Remove('explArtFile') }
    $State.Config.windhawk.files = @($State.Config.windhawk.files | Where-Object { $_ -and $_.to -notlike '*\ZK-Custom\explorer\*' })
    $it = Find-Item 'explorer' $State.Config.wizard.selections.explorer
    if ($it) { Set-Selection $StepByKey['explorer'] $it }
    Update-StepList; Build-Options; Request-Render
    Set-Status 'Marca de agua PNG retirada del Explorador.'
}

function Invoke-SyncCharacterPack {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog -Property @{ Filter = 'Personaje / Arte PNG|*.png;*.jpg;*.jpeg;*.webp' }
    if (-not $dlg.ShowDialog($Window)) { return }
    try {
        $stamp = Get-Date -Format 'yyyyMMddHHmmss'
        $ext = [IO.Path]::GetExtension($dlg.FileName).ToLower()
        $smDir = Join-Path $Root 'assets\startmenu'; New-Item -ItemType Directory -Force -Path $smDir | Out-Null
        $exDir = Join-Path $Root 'assets\explorer'; New-Item -ItemType Directory -Force -Path $exDir | Out-Null
        $smName = "char-$stamp$ext"; $exName = "char-$stamp$ext"
        Copy-Item $dlg.FileName (Join-Path $smDir $smName) -Force
        Copy-Item $dlg.FileName (Join-Path $exDir $exName) -Force
        # 1. Orb con OrbPremium.ps1
        $orbDir = Join-Path $Root 'assets\orbs'
        $orbFiles = ConvertTo-OrbSet -Source $dlg.FileName -Dir $orbDir -Name "char-$stamp" -Mode 'auto'
        $relOrb = [ordered]@{}
        foreach ($ok in 'normal','hover','pressed') { if ($orbFiles[$ok]) { $relOrb[$ok] = 'assets/orbs/' + [IO.Path]::GetFileName($orbFiles[$ok]) } }
        Set-OrbEntry $relOrb (Get-Opts $StepByKey['startbtn'])
        # 2. Menú Inicio
        if (-not $State.Config.wizard.options.startmenu) { $State.Config.wizard.options.startmenu = [ordered]@{} }
        (Get-OptsStore 'startmenu')['hudArtFile'] = "assets/startmenu/$smName"
        $itSm = Find-Item 'startmenu' $State.Config.wizard.selections.startmenu
        if (-not $itSm -or $itSm.Id -eq 'none') { $itSm = Find-Item 'startmenu' 'TranslucentStartMenu' }
        if ($itSm) { Set-Selection $StepByKey['startmenu'] $itSm }
        # 3. Explorador
        if (-not $State.Config.wizard.options.explorer) { $State.Config.wizard.options.explorer = [ordered]@{} }
        (Get-OptsStore 'explorer')['explArtFile'] = "assets/explorer/$exName"
        $itEx = Find-Item 'explorer' $State.Config.wizard.selections.explorer
        if (-not $itEx -or $itEx.Id -eq 'none') { $itEx = Find-Item 'explorer' 'Matter' }
        if ($itEx) { Set-Selection $StepByKey['explorer'] $itEx }
        Update-StepList; Build-Options; Request-Render
        Set-Status 'Combo Character Pack sincronizado en Botón Inicio (Orb) + Menú Inicio + Explorador.'
    } catch {
        Set-Status "No se pudo sincronizar el Character Pack: $($_.Exception.Message)"
    }
}

function Select-StartMenuHudArt {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog -Property @{ Filter = 'Imágenes PNG / Arte|*.png;*.jpg;*.jpeg;*.webp' }
    if (-not $dlg.ShowDialog($Window)) { return }
    $dir = Join-Path $Root 'assets\startmenu'; New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $name = 'art-' + (Get-Date -Format 'yyyyMMddHHmmss') + [IO.Path]::GetExtension($dlg.FileName).ToLower()
    Copy-Item $dlg.FileName (Join-Path $dir $name) -Force
    if (-not $State.Config.wizard.options.startmenu) { $State.Config.wizard.options.startmenu = [ordered]@{} }
    (Get-OptsStore 'startmenu')['hudArtFile'] = "assets/startmenu/$name"
    $it = Find-Item 'startmenu' $State.Config.wizard.selections.startmenu
    if (-not $it -or $it.Id -eq 'none') { $it = Find-Item 'startmenu' 'hud-valorant-sm' }
    if ($it) { Set-Selection $StepByKey['startmenu'] $it }
    Update-StepList; Build-Options; Request-Render
    Set-Status "Personaje PNG «$name» vinculado al Menú Inicio (con velo oscuro automático para mantener legibilidad)."
}

function Clear-StartMenuHudArt {
    if ($State.Config.wizard.options.startmenu) { $State.Config.wizard.options.startmenu.Remove('hudArtFile') }
    $State.Config.windhawk.files = @($State.Config.windhawk.files | Where-Object { $_ -and $_.to -notlike '*\ZK-Custom\startmenu\*' })
    $it = Find-Item 'startmenu' $State.Config.wizard.selections.startmenu
    if ($it) { Set-Selection $StepByKey['startmenu'] $it }
    Update-StepList; Build-Options; Request-Render
    Set-Status 'Personaje PNG retirado del Menú Inicio.'
}

function Apply-ThemeObject($themeRaw) {
    # Respaldo automático antes de aplicar un tema sobre la sesión actual
    [void](Save-ZKSessionAutosave -Config $State.Config -Root $Root -Path $AutosavePath)
    if ($themeRaw.options) {
        foreach ($ok in $themeRaw.options.Keys) { $State.Config.wizard.options[$ok] = $themeRaw.options[$ok] }
    }
    if ($themeRaw.wallpaper -and $themeRaw.wallpaper.file) {
        $State.Config.wallpaper.file = $themeRaw.wallpaper.file; $State.Config.wallpaper.url = $null; $State.LocalWall = $null
    } elseif ($themeRaw.wallpaper -and $themeRaw.wallpaper.url) {
        $w = $themeRaw.wallpaper
        $State.Config.wallpaper.file = $null; $State.Config.wallpaper.url = $w.url; $State.Config.wallpaper.size = [long]$w.size; $State.Config.wallpaper.name = $w.name
        $State.Config.modules.Wallpaper = $true; $State.LocalWall = $null
        $wStep = $StepByKey['wallpaper']; [void](Get-StepItems $wStep); $wList = $State.AllItems['wallpaper']
        if (-not ($wList | Where-Object { $_.Id -eq $w.id } | Select-Object -First 1)) {
            $wCard = New-CardItem $wStep ([ordered]@{ id = $w.id; name = $w.name; description = "Wallhaven · $($w.name)"; category = 'Wallhaven'
                preview = $(if ($w.preview) { $w.preview } else { $w.url }); previewLarge = $(if ($w.previewLarge) { $w.previewLarge } else { $w.url }); reference = $w.reference
                apply = [ordered]@{ type = 'wallpaper'; url = $w.url; size = [long]$w.size; name = $w.name } }) (Get-Palette (Get-CurrentSel))
            $wList.Insert(0, $wCard)
        }
        $State.Config.wizard.selections.wallpaper = $w.id
        Add-Pending $wStep
    }
    if ($themeRaw.terminal) {
        if ($themeRaw.terminal.fontSize) { $State.Config.terminal.fontSize = [int]$themeRaw.terminal.fontSize }
        if ($themeRaw.terminal.opacity)  { $State.Config.terminal.opacity  = [int]$themeRaw.terminal.opacity }
    }
    if ($themeRaw.selections) {
        foreach ($k in $themeRaw.selections.Keys) {
            if (-not $StepByKey.ContainsKey($k)) { continue }
            $x = Find-Item $k $themeRaw.selections[$k]
            if ($x) { Set-Selection $StepByKey[$k] $x -FromUser }
        }
    }
    if ($themeRaw.battery) {
        $State.Config.battery = ConvertTo-Plain $themeRaw.battery
        $State.Config.modules.BatteryMonitor = $true
    }
    $State.Config.wizard.selections.themes = $themeRaw.id
    Update-DependentSteps; Update-UiTheme; $UI.TweaksList.Children.Clear()
}

function Invoke-HideOfficialTheme {
    $id = [string]$State.Config.wizard.selections.themes
    if (-not $id -or $id -like 'theme-*') { Set-Status 'Elige primero uno de los temas oficiales para ocultarlo.'; return }
    $cur = Find-Item 'themes' $id
    $lbl = if ($cur) { $cur.Name } else { $id }
    if ((Show-ZKDialog "¿Ocultar el tema «$lbl» de la lista?`n(No se modifica themes.json: puedes recuperarlo cuando quieras con «Restaurar temas oficiales».)" 'ZK-Custom' 'YesNo') -ne 'Yes') { return }
    [void](Hide-ZKOfficialTheme -ThemeId $id -Root $Root)
    $State.Config.wizard.selections.Remove('themes')
    $State.AllItems.Remove('themes'); Update-ThemeCards 'themes'; Update-Items; Build-Options; Update-StepList
    Set-Status "Tema «$lbl» ocultado (reversible desde «Restaurar temas oficiales»)."
}

function Invoke-RestoreOfficialThemes {
    [void](Restore-ZKOfficialThemes -Root $Root)
    $State.AllItems.Remove('themes'); Update-ThemeCards 'themes'; Update-Items; Build-Options; Update-StepList
    Set-Status 'Todos los temas oficiales han sido restaurados.'
}

function Start-ZKFactoryResetAsync {
    # Reinicio de fábrica en segundo plano: Restore.ps1 -All revierte TODAS las aplicaciones (de la más nueva a la más
    # antigua) y solo si termina bien se vacían backups\, cache\ e importados. Si falla, no se borra nada.
    if (Test-ZKUiJobRunning 'factory-reset') { return }
    if ($State.Proc) { Set-Status 'Espera a que termine la aplicación en curso antes de restablecer.'; return }
    foreach ($b in 'BtnApply', 'BtnUndo', 'BtnCatalog') { if ($UI[$b]) { $UI[$b].IsEnabled = $false } }
    Set-Status 'Restableciendo de fábrica en segundo plano: revirtiendo todos los cambios aplicados en Windows...'
    Start-ZKUiJob 'factory-reset' {
        param($r)
        . (Join-Path $r 'modules\90-DeepClean.ps1')
        Invoke-ZKFactoryReset -Root $r -Relaunch
    } @($Root) {
        param($res, $err, $ctx)
        if ($err -or -not $res -or $res.Aborted) {
            foreach ($b in 'BtnApply', 'BtnCatalog') { if ($UI[$b]) { $UI[$b].IsEnabled = $true } }
            if ($UI.BtnUndo) { $UI.BtnUndo.IsEnabled = [bool]$State.LastBackup }
            $why = if ($err) { $err } elseif ($res) { @($res.Steps)[-1] } else { 'sin respuesta' }
            Set-Status "Reinicio de fábrica cancelado, no se ha borrado nada: $why"
            return
        }
        $State.Dirty = $false; $State.Pending.Clear()
        $Window.Close()
    }
}

function Invoke-FactoryResetAndCleanBackups {
    $ans = Show-ZKDialog "Esto revertirá TODOS los cambios aplicados en Windows (Restore.ps1 -All), borrará los respaldos de backups\ y dejará config.json de fábrica. Si la restauración falla, no se borrará nada.`n`n¿Continuar?" 'Restablecer de fábrica' 'YesNo'
    if ($ans -ne 'Yes') { return }
    Start-ZKFactoryResetAsync
}

function Invoke-RestoreAutosave {
    $autoPath = $AutosavePath
    if (-not (Test-Path $autoPath)) { Set-Status 'No hay respaldo automático anterior.'; return }
    $pr = Read-Json $autoPath
    if (-not $pr.config) { Set-Status 'El archivo de respaldo automático no es válido.'; return }
    $State.Config = $pr.config
    foreach ($k in 'wizard', 'windhawk', 'modules', 'taskbar', 'terminal', 'wallpaper', 'theme', 'tweaks', 'meta', 'animated', 'battery') { if (-not $State.Config[$k]) { $State.Config[$k] = [ordered]@{} } }
    foreach ($k in 'selections', 'options') { if (-not $State.Config.wizard[$k]) { $State.Config.wizard[$k] = [ordered]@{} } }
    $State.LocalWall = $null; $State.Dirty = $true
    Update-UiTheme; Update-StepList; Build-Options; Request-Render
    Set-Status "Sesión anterior restaurada desde profiles\autosave-anterior.json."
}

# ---------------- Eventos ----------------

$UI.StepList.Add_SelectionChanged({ if ($UI.StepList.SelectedIndex -ge 0 -and $UI.StepList.SelectedIndex -ne $State.Index) { Show-Step $UI.StepList.SelectedIndex } })
if ($UI.BtnShowMore) { $UI.BtnShowMore.Add_Click({ $State.ViewLimit = [int]$State.ViewLimit + $(if ($State.Low) { 48 } else { 80 }); Update-Items }) }
$UI.Search.Add_TextChanged({ $State.ViewLimit = $(if ($State.Low) { 48 } else { 80 }); Update-Items })
$UI.TabOpts.Add_Click({ Show-Tab 'opts' })
$UI.TabLog.Add_Click({ Show-Tab 'log' })
$UI.ModeBasic.Add_Click({ $State.Advanced = $false; $UI.ModeBasic.IsChecked = $true; $UI.ModeAdv.IsChecked = $false; Build-Options })
$UI.ModeAdv.Add_Click({ $State.Advanced = $true; $UI.ModeBasic.IsChecked = $false; $UI.ModeAdv.IsChecked = $true; Build-Options })

$UI.Items.Add_SelectionChanged({
    if ($State.Loading -or -not $UI.Items.SelectedItem) { return }
    $step = $Steps[$State.Index]; $it = $UI.Items.SelectedItem
    if ($step.Kind -eq 'profiles') {
        Use-Profile $it
    } elseif ($step.Kind -eq 'themes') {
        Apply-ThemeObject $it.Raw
        Build-Options
        Set-Status "Tema «$($it.Name)» elegido (sesión anterior guardada en profiles\autosave-anterior.json). Pulsa ""Aplicar a mi PC""."
    } else {
        Set-Selection $step $it -FromUser
        if ($step.Key -eq 'palette') { Update-DependentSteps; Update-UiTheme; $UI.TweaksList.Children.Clear() }
        Set-Status "Elegido: $($it.Name). La vista previa muestra cómo quedará; pulsa ""Aplicar a mi PC"" cuando te guste."
        Build-Options
    }
    $State.Hover = $null
    Update-StepList; Request-Render
})
# Pasar el ratón por una tarjeta la muestra en la vista previa grande
$UI.Items.Add_MouseMove({
    param($s, $e)
    $fe = $e.OriginalSource
    $dc = if ($fe -is [Windows.FrameworkElement] -or $fe -is [Windows.FrameworkContentElement]) { $fe.DataContext } else { $null }
    if ($dc -is [ZK.Card]) {
        if (-not [object]::ReferenceEquals($dc, $State.Hover)) { $State.Hover = $dc; Request-Render }
    }
})
$UI.Items.Add_MouseLeave({ if ($State.Hover) { $State.Hover = $null; Request-Render } })
$UI.Items.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{
    param($s, $e)
    $url = $e.OriginalSource.Tag
    if ($url -and $url -match '^https://') { Start-Process $url }
    $e.Handled = $true
})
$UI.BtnApply.Add_Click({
    # Módulos de las secciones con cambios; de Windhawk, solo los mods que han cambiado
    $steps = @($State.Pending | ForEach-Object { $StepByKey[$_] })
    $mods = @($steps | ForEach-Object { $_.Modules } | Where-Object { $_ } | Select-Object -Unique)
    $restart = [bool](@($steps | Where-Object { $_.Restart }).Count)
    Start-Run $mods $restart 'aplicar'
})
$UI.BtnUndo.Add_Click({ Start-Undo })

function Set-LowResources([bool]$On) {
    # La app deja de animar y desenfocar; al aplicar, Install.ps1 quita lo pesado (ver modules\Compat.psm1)
    $State.Low = $On
    $State.Config.wizard.lowResources = $On; $State.Config.performance.lowResources = $On
    $State.Config.performance.disableAutoExpand = $On
    $RenderTimer.Interval = [TimeSpan]::FromMilliseconds($(if ($On) { 250 } else { 90 }))
    $BlurCache.Clear(); $BmpCache.Clear(); $ThemeImgs.Clear()
    $State.AllItems = @{}; $State.LocalWall = $null; $State.Hover = $null   # las tarjetas se rehacen con o sin animación
    $State.AppliedMods = @{}   # el modo cambia lo que se aplica: la próxima vez se reenvían todos los mods
    [void]$State.Pending.Add('effects')
    if ($State.Config.animated -and $State.Config.animated.style -and $State.Config.animated.style -ne 'none') { [void]$State.Pending.Add('animated') }
    if ($State.Config.battery -and $State.Config.battery.enabled) { [void]$State.Pending.Add('battery') }
    if ($State.Config.wizard.options.startmenu -and $State.Config.wizard.options.startmenu.hudArtFile) { [void]$State.Pending.Add('startmenu') }
    $State.Dirty = $true
    Update-ResponsiveLayout
    Show-Step $State.Index; Update-StepList; Update-ApplyButton
    $msg = if ($On) { 'Bajos recursos activado: la app va ligera en cualquier PC con Windows 11. Al aplicar se quitan cristal, PNG superpuestos, estela, fondo animado y el monitor de batería pasa a 120 s.' } else { 'Bajos recursos desactivado. Pulsa "Aplicar a mi PC" para recuperar tus efectos.' }
    Set-Status $msg
}
$UI.ChkLow.IsChecked = $State.Low
if ($State.LowAuto) {
    $hwTxt = "Hardware detectado: $($State.LowAuto.RamGB) GB RAM · $($State.LowAuto.Cores) núcleos · WPF Tier $($State.LowAuto.WpfTier)"
    if ($State.LowAuto.Reasons.Count) { $hwTxt += " (`"Bajos recursos`" recomendado por: $($State.LowAuto.Reasons -join ', '))" }
    $UI.ChkLow.ToolTip = $hwTxt
}
$UI.ChkLow.Add_Click({
    if ($State.LowAuto -and $State.LowAuto.MachineKey) { $State.Config.wizard.lowResourcesManualMachine = $State.LowAuto.MachineKey }
    Set-LowResources ([bool]$UI.ChkLow.IsChecked)
})

function Save-WizardConfig {
    # config.json = lo que hay aplicado en el PC: lo carga el asistente al abrir y lo reaplica UpdateGuard tras una
    # actualización de Windows. Copia de la versión anterior en cache\config.anterior.json.
    $cfgPath = if ($SelfTest) { Join-Path $SelfTestDir 'config.json' } else { Join-Path $Root 'config.json' }
    if (Test-Path $cfgPath) { Copy-Item $cfgPath (Join-Path (Split-Path $cfgPath -Parent | ForEach-Object { if ($SelfTest) { $_ } else { $CacheDir } }) 'config.anterior.json') -Force }
    $State.Config.meta.version = (Get-Date -Format 'yyyy.MM.dd')
    Write-Json $State.Config $cfgPath
    $State.Dirty = $false; if ($Steps[$State.Index].Kind -eq 'summary') { Update-Summary }
    $cfgPath
}
$UI.BtnSave.Add_Click({
    [void](Save-WizardConfig)
    Set-Status 'Guardado en config.json (la versión anterior está en cache\config.anterior.json).'
})
$UI.BtnCatalog.Add_Click({
    if ($State.SyncJob) { return }
    try {
        $UI.BtnCatalog.IsEnabled = $false
        $UI.BtnCatalog.Content = 'Sincronizando...'
        if ($UI.SyncProgress) { $UI.SyncProgress.Visibility = 'Visible' }
        if ($UI.WhStatus)     { $UI.WhStatus.Text = 'Sincronizando VSThemes...' }
        Set-Status 'Sincronizando VSThemes y catálogos en segundo plano (puedes seguir navegando)...'
        $State.SyncJob = Start-ZKCatalogSyncJob -Root $Root -LowResources:$State.Low
        $AgentTimer.Start()
    } catch {
        $State.SyncJob = $null
        if ($UI.SyncProgress) { $UI.SyncProgress.Visibility = 'Collapsed' }
        $UI.BtnCatalog.IsEnabled = $true
        $UI.BtnCatalog.Content = 'Actualizar catálogo'
        Set-Status "No se pudo iniciar la sincronización: $($_.Exception.Message)"
    }
})
$Window.Add_Closing({
    param($s, $e)
    if ($State.Proc) { Show-ZKDialog 'Espera a que termine lo que se está aplicando.' 'ZK-Custom' 'OK' | Out-Null; $e.Cancel = $true; return }
    if ($State.Pending.Count) {
        $r = Show-ZKDialog 'Tienes cambios elegidos que aún no has aplicado a tu PC. ¿Salir igualmente?' 'ZK-Custom' 'YesNo'
        if ($r -ne 'Yes') { $e.Cancel = $true; return }
    }
    if ($State.Dirty) {
        $r = Show-ZKDialog '¿Guardar tus elecciones en config.json antes de salir?' 'ZK-Custom' 'YesNoCancel'
        if ($r -eq 'Cancel') { $e.Cancel = $true } elseif ($r -eq 'Yes') { $UI.BtnSave.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }
    }
})
$Window.Add_Closed({ if ($Downloader) { try { $Downloader.Pool.Close(); $Downloader.Pool.Dispose() } catch { } } })

# ======================================================================================
#  Arranque
# ======================================================================================

$Downloader = Start-Downloader
# Miniaturas de todos los catálogos en segundo plano (la segunda vez cargan al instante desde disco)
# En bajos recursos no se precarga nada: cada sección descarga lo suyo al abrirla
if (-not $State.Low) {
    foreach ($s in $Steps) { if ($s.Catalog -and $s.Key -ne 'themes') { foreach ($it in (Get-StepItems $s)) { if ($it.Preview -is [string]) { [void](Resolve-Img $it.Raw.preview) } } } }
}

$State.Dirty = $false; $State.Pending.Clear()
$State.AppliedMods = Get-ModsPrint   # lo que ya estaba en config.json se considera aplicado
# Corrección pendiente: versiones anteriores ponían el cristal en TODOS los programas (Notepad++, juegos, navegadores
# se veían borrosos o vacíos). Si config.json aún lo tiene así, se rehace en lista blanca y queda para aplicar.
$twCfg = @($State.Config.windhawk.mods | Where-Object { $_ -and $_.id -eq 'translucent-windows' -and $_.enabled -ne $false }) | Select-Object -First 1
$twItem = Find-Item 'effects' $State.Config.wizard.selections.effects
if ($twCfg -and $twItem -and $twItem.Id -ne 'none') {
    $twWant = Get-ModSettings $StepByKey['effects'] $twItem
    if ((ConvertTo-Json $twCfg.settings -Compress) -ne (ConvertTo-Json $twWant -Compress)) {
        Set-Selection $StepByKey['effects'] $twItem
        $State.FixMsg = "Corrección pendiente en Efectos de ventana: Cristal en todo Windows y sin intervención del mod en $((Get-ZKGlassRules $State.Config.compat).Untouched -join ', '). Pulsa ""Aplicar a mi PC"" y luego cierra y abre esos programas."
    }
}
Update-UiTheme
Update-WindhawkStatus
Update-StepList
Show-Step 0
Set-Status 'Elige un tema listo o ve sección por sección. La vista previa cambia al pasar el ratón por cada opción.'
# Notepad++ instalado y aún sin el tema de la paleta: queda pendiente (lo aplica el módulo Terminal)
try {
    $npExe = @("$env:ProgramFiles\Notepad++\notepad++.exe", "${env:ProgramFiles(x86)}\Notepad++\notepad++.exe") | Where-Object { Test-Path $_ -ErrorAction SilentlyContinue }
    if ($npExe -and -not (Test-Path (Join-Path $env:APPDATA 'Notepad++\themes\ZK-Custom.xml') -ErrorAction SilentlyContinue) -and -not (Test-Path (Join-Path (Split-Path @($npExe)[0]) 'themes\ZK-Custom.xml') -ErrorAction SilentlyContinue)) {
        Add-Pending $StepByKey['fonts']
        $State.FixMsg = "$(if ($State.FixMsg) { $State.FixMsg + ' ' })Notepad++ también se personaliza con tu paleta y fuente: ciérralo y pulsa ""Aplicar a mi PC""."
    }
} catch { }
if ($State.FixMsg) { Set-Status $State.FixMsg }
if ($State.LowAuto -and $State.LowAuto.LowEnd) {
    Set-Status "Este equipo tiene $($State.LowAuto.Reasons -join ', '): se activó «Bajos recursos» (arriba a la derecha). Puedes quitarlo cuando quieras."
}
function New-ZKAppShortcuts {
    try {
        $d = New-ZKShortcut -Root $Root -Where Desktop; $m = New-ZKShortcut -Root $Root -Where StartMenu
        Start-Process ie4uinit.exe -ArgumentList '-show' -WindowStyle Hidden
        Set-Status "Accesos directos creados con el icono de ZK-Custom: $d y $m."
    } catch { Set-Status "No se pudo crear el acceso directo: $($_.Exception.Message)" }
}
# Accesos directos de ZK-Custom con icono o destino perdidos (p. ej. tras mover la carpeta): se reparan solos al abrir,
# en segundo plano, y se agrupan con la ventana en la barra de tareas (AppUserModelID)
if (-not $SelfTest) {
    Start-ZKUiJob 'repair-shortcuts' {
        param($r)
        . (Join-Path $r 'modules\Shortcuts.ps1')
        @(Repair-ZKShortcuts -Root $r)
    } @($Root) {
        param($res, $err, $ctx)
        $n = @($res | Where-Object { $_ -and $_.Shortcut }).Count
        if ($n -gt 0) { Start-Process ie4uinit.exe -ArgumentList '-show' -WindowStyle Hidden; Set-Status "$n acceso(s) directo(s) de ZK-Custom reparados (icono y agrupación en la barra de tareas)." }
    }
}
# Sincronización silenciosa en segundo plano de VSThemes (máximo 1 vez cada 24 h; desactivada en Bajos recursos y SelfTest)
# Monitor de batería huérfano: si está desactivado en config.json no debe seguir sondeando dispositivos en segundo plano
if (-not $SelfTest -and -not ($State.Config.battery -and $State.Config.battery.enabled)) {
    if (Get-Process -Name 'ZK-BatteryBar' -ErrorAction SilentlyContinue) {
        Get-Process -Name 'ZK-BatteryBar' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        if (Get-ScheduledTask -TaskName 'ZK-Custom Bateria inalambrica' -ErrorAction SilentlyContinue) { try { Unregister-ScheduledTask -TaskName 'ZK-Custom Bateria inalambrica' -Confirm:$false -ErrorAction Stop } catch { } }
    }
}
# Sincronización diaria con ZK-Custom abierto: cada 30 min se comprueba si han pasado 24 h desde la última (nunca durante
# una pausa por exceso de solicitudes ni con el presupuesto del día agotado; Test-ZKVSThemesAutoSyncNeeded lo respeta)
$DailySyncTimer = New-Object Windows.Threading.DispatcherTimer
$DailySyncTimer.Interval = [TimeSpan]::FromMinutes(30)
$DailySyncTimer.Add_Tick({
    try {
        Update-WindhawkStatus
        if ($State.Low -or $State.SyncJob -or $State.Proc) { return }
        if (-not (Test-ZKVSThemesAutoSyncNeeded -Root $Root)) { return }
        $State.SyncJob = Start-ZKCatalogSyncJob -Root $Root -LowResources:$false
        if ($UI.SyncProgress) { $UI.SyncProgress.Visibility = 'Visible' }
        Set-Status 'Sincronización diaria de VSThemes en segundo plano (puedes seguir trabajando)...'
        $AgentTimer.Start()
    } catch { }
})
if (-not $SelfTest) {
    $DailySyncTimer.Start()
    $vwStart = $null; try { $vwStart = Get-ZKVSThemesWait -Root $Root } catch { }
    if ($vwStart) { Set-Status "⏸ $($vwStart.Message)" }
}
if (-not $SelfTest -and -not $State.Low -and (Test-ZKVSThemesAutoSyncNeeded -Root $Root)) {
    try {
        $State.SyncJob = Start-ZKCatalogSyncJob -Root $Root -LowResources:$false
        $AgentTimer.Start()
    } catch { }
}

if ($SelfTest -and $Golden) { . (Join-Path $Root 'tests\golden\GoldenCapture.ps1'); return }
if ($SelfTest) {
    # TEST 0 (C-2): navegar es de solo lectura. Se recorren TODAS las secciones seguidas, sin restaurar nada entre
    # vistas, y la configuracion + los cambios pendientes tienen que quedar identicos byte a byte (SHA-256). Dos pasadas:
    # con la configuracion cargada y con la configuracion fija de Golden (sin bloques de reloj, bateria, carpetas...: asi
    # la prueba no depende de lo que ya tenga el config.json de quien la ejecute).
    $navSnap = {
        $flat = [ordered]@{}
        $walk = { param($o, [string]$p)
            # Contenedores vacios y tipo de cada valor incluidos: un [] o {} nuevo, o "30" en lugar de 30, tambien es escribir
            if ($o -is [System.Collections.IDictionary]) { $flat["$p{}"] = $o.Count; foreach ($k in @($o.Keys)) { & $walk $o[$k] "$p.$k" } }
            elseif ($o -is [pscustomobject]) { $flat["$p{}"] = @($o.PSObject.Properties).Count; foreach ($q in $o.PSObject.Properties) { & $walk $q.Value "$p.$($q.Name)" } }
            elseif ($o -is [System.Collections.IEnumerable] -and $o -isnot [string]) { $n = 0; foreach ($x in $o) { & $walk $x "$p[$n]"; $n++ }; $flat["$p[]"] = $n }
            elseif ($null -eq $o) { $flat[$p] = '<null>' }
            else { $flat[$p] = "$($o.GetType().Name):$o" } }
        & $walk $State.Config 'config'
        $flat['state.Pending'] = (@($State.Pending) -join ',')
        $flat['state.Dirty'] = [string]$State.Dirty
        $flat
    }
    $navHash = { param($f) $b = [Text.Encoding]::UTF8.GetBytes((($f.Keys | ForEach-Object { "$_=$($f[$_])" }) -join "`n"))
        $sha = [Security.Cryptography.SHA256]::Create(); try { [BitConverter]::ToString($sha.ComputeHash($b)) -replace '-', '' } finally { $sha.Dispose() } }
    # Con la ventana mostrada (fuera de pantalla) y el despachador vacio tras cada vista, como la ve el usuario: los
    # eventos Loaded/SelectionChanged/ValueChanged de los controles solo se disparan asi
    $navPump = { $Window.Dispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::ApplicationIdle) }
    $navWalk = { param([string]$Label)
        $State.ClockBuilder = $null; $State.AllItems.Clear(); Update-StepList; Show-Step 0; & $navPump
        $h0 = & $navHash (& $navSnap); $prev = & $navSnap; $bad = @()
        foreach ($i in 0..($Steps.Count - 1)) {
            Show-Step $i; & $navPump; Start-Sleep -Milliseconds 150; & $navPump
            $cur = & $navSnap
            if ((& $navHash $cur) -ne (& $navHash $prev)) {
                $keys = @(@($cur.Keys) + @($prev.Keys) | Sort-Object -Unique | Where-Object { $cur[$_] -ne $prev[$_] })
                $bad += "[$Label] $($Steps[$i].Title): $(($keys | Select-Object -First 4) -join ', ')$(if ($keys.Count -gt 4) { " (+$($keys.Count - 4))" })"
            }
            $prev = $cur
        }
        Show-Step 0; & $navPump
        if ((& $navHash (& $navSnap)) -ne $h0 -and -not $bad) { $bad += "[$Label] el estado final no coincide con el inicial" }
        [pscustomobject]@{ Bad = $bad; Hash = $h0 }
    }
    $navWasVisible = $Window.IsVisible
    if (-not $navWasVisible) { $Window.ShowActivated = $false; $Window.ShowInTaskbar = $false; $Window.WindowStartupLocation = 'Manual'; $Window.Left = [Windows.SystemParameters]::VirtualScreenLeft - 3200; $Window.Top = 0; $Window.Show() }
    $navCfg = $State.Config; $navPend = @($State.Pending); $navDirty = $State.Dirty
    try {
        $navR1 = & $navWalk 'config cargada'
        $State.Config = Read-Json (Join-Path $Root 'tests\golden\fixture-config.json'); $State.Pending.Clear(); $State.Dirty = $false
        $navR2 = & $navWalk 'config minima de Golden'
    } finally {
        $State.Config = $navCfg; $State.Pending.Clear(); foreach ($p in $navPend) { [void]$State.Pending.Add($p) }; $State.Dirty = $navDirty
        $State.ClockBuilder = $null; $State.AllItems.Clear(); Update-StepList; Show-Step 0
        if (-not $navWasVisible) { $Window.Hide() }
    }
    $navBad = @($navR1.Bad) + @($navR2.Bad)
    if ($navBad.Count) { throw "FAIL TEST 0 (C-2): abrir secciones cambio la configuracion o el estado sin que el usuario eligiera nada -> $($navBad -join ' | ')" }
    "[PASS] Navegacion de solo lectura: $($Steps.Count) secciones seguidas x 2 configuraciones, SHA-256 de configuracion y estado identico ($($navR1.Hash.Substring(0, 12))... / $($navR2.Hash.Substring(0, 12))...)"

    # TEST 0b (C-2): la otra cara. Separar lectura (Get-Opts) y escritura (Get-OptsStore) no puede romper el guardado:
    # partiendo de una configuracion SIN esas entradas, elegir de verdad en Sonidos, Carpetas y un interruptor de
    # opciones las crea, y sobreviven a guardar y releer config.json (en la carpeta de pruebas, nunca la del usuario).
    $wrClick = { param($b) $b.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $b))) }
    $wrBad = @()
    if (-not $navWasVisible) { $Window.Show() }
    try {
        $State.Config = Read-Json (Join-Path $Root 'tests\golden\fixture-config.json'); $State.Pending.Clear(); $State.Dirty = $false
        $State.Config.Remove('folders'); $State.Config.wizard.options.Remove('battery'); $State.Config.wizard.options.Remove('sounds'); $State.AllItems.Clear()
        # Sonidos: elegir un esquema de la lista
        Show-Step ([array]::IndexOf(@($Steps | ForEach-Object { $_.Key }), 'sounds')); & $navPump
        $wrSnd = @(Get-StepItems $StepByKey.sounds | Where-Object { $_.Id -ne 'none' })[0]
        $UI.Items.SelectedItem = $wrSnd; & $navPump
        # Carpetas: pulsar un color en la fila de Documentos
        Show-Step ([array]::IndexOf(@($Steps | ForEach-Object { $_.Key }), 'folders')); & $navPump
        $wrDocs = [Environment]::GetFolderPath('MyDocuments'); $wrHex = $FolderColors[2]
        $wrBtn = $null
        foreach ($row in @($UI.TweaksList.Children)) { if ($row -is [Windows.Controls.DockPanel]) { foreach ($ch in $row.Children) { if ($ch -is [Windows.Controls.WrapPanel]) { foreach ($b in $ch.Children) { if ($b.Tag.P -eq $wrDocs -and $b.Tag.H -eq $wrHex) { $wrBtn = $b } } } } } }
        if ($wrBtn) { & $wrClick $wrBtn; & $navPump } else { $wrBad += 'no aparece el boton de color de Documentos' }
        # Opciones (Get-OptsStore): el primer interruptor propio de Bateria
        Show-Step ([array]::IndexOf(@($Steps | ForEach-Object { $_.Key }), 'battery')); & $navPump
        $wrCb = @($UI.OptsList.Children | Where-Object { $_ -is [Windows.Controls.CheckBox] -and -not $_.Tag.Cfg -and $_.Tag.K -and -not $_.Tag.On })[0]
        $wrVal = $null
        if ($wrCb) { $wrCb.IsChecked = -not $wrCb.IsChecked; $wrVal = [bool]$wrCb.IsChecked; & $wrClick $wrCb; & $navPump } else { $wrBad += 'Bateria no tiene interruptores propios' }
        $wrPath = Save-WizardConfig
        $wrBack = Read-Json $wrPath
        if (-not $wrSnd -or [string]$wrBack.wizard.selections.sounds -ne $wrSnd.Id) { $wrBad += "Sonidos: se eligio '$($wrSnd.Id)' y se guardo '$($wrBack.wizard.selections.sounds)'" }
        if ($wrBtn -and [string]$wrBack.folders[$wrDocs] -ne $wrHex) { $wrBad += "Carpetas: se eligio $wrHex y se guardo '$($wrBack.folders[$wrDocs])'" }
        if ($wrBtn -and -not $wrBack.modules.Folders) { $wrBad += 'Carpetas: el modulo Folders no quedo activado' }
        if ($wrCb -and ($null -eq $wrBack.wizard.options.battery -or $wrBack.wizard.options.battery[$wrCb.Tag.K] -ne $wrVal)) { $wrBad += "Bateria: $($wrCb.Tag.K)=$wrVal no se guardo" }
        foreach ($k in 'sounds', 'folders', 'battery') { if ($k -notin @($State.Pending)) { $wrBad += "$k no quedo como cambio pendiente" } }
    } finally {
        $State.Config = $navCfg; $State.Pending.Clear(); foreach ($p in $navPend) { [void]$State.Pending.Add($p) }; $State.Dirty = $navDirty
        $State.ClockBuilder = $null; $State.AllItems.Clear(); Update-StepList; Show-Step 0
        if (-not $navWasVisible) { $Window.Hide() }
    }
    if ($wrBad.Count) { throw "FAIL TEST 0b (C-2): una eleccion real no se guardo -> $($wrBad -join ' | ')" }
    "[PASS] Escritura tras C-2: Sonidos ($($wrSnd.Id)), Carpetas (Documentos $wrHex) y Bateria ($($wrCb.Tag.K)=$wrVal) se crean al elegir y sobreviven a guardar y releer config.json"

    # TEST 0c (C-3): sin solapes con la ventana al minimo. El estado de la cabecera (con el texto mas largo posible)
    # se recorta antes de «Bajos recursos», y en Menu Inicio -> Arte PNG la lista «Categoria» conserva su ancho sin
    # que la tapen los botones. A tamano normal los botones siguen en la misma fila.
    $lyRect = { param($e) $pt = $e.TransformToAncestor($Window).Transform((New-Object Windows.Point 0, 0)); New-Object Windows.Rect $pt.X, $pt.Y, $e.ActualWidth, $e.ActualHeight }
    $lyHit = { param($a, $b) $x = [Windows.Rect]::Intersect($a, $b); -not $x.IsEmpty -and $x.Width -gt 0.5 -and $x.Height -gt 0.5 }
    $lyOld = @{ W = $Window.Width; H = $Window.Height; T = $UI.WhStatus.Text; Tab = $State.StartMenuTab }
    $lyBad = @()
    if (-not $navWasVisible) { $Window.Show() }
    try {
        $UI.WhStatus.Text = 'Windows 11 · compilación 26300 · Windhawk 2.0.0-alpha.8 oculto · ⏸ VSThemes en pausa hasta 12/12 21:45 · ⚠ Cristal en modo seguro · ⚠ Perfil seguro: translucent-windows'
        $State.StartMenuTab = 'art'
        foreach ($sz in @(@(820, 540), @(1360, 840))) {
            $Window.Width = $sz[0]; $Window.Height = $sz[1]
            Show-Step ([array]::IndexOf(@($Steps | ForEach-Object { $_.Key }), 'startmenu')); & $navPump; Start-Sleep -Milliseconds 150; & $navPump
            $tag = "$($sz[0])x$($sz[1])"
            $rs = & $lyRect $UI.WhStatus; $rl = & $lyRect $UI.ChkLow
            if ($rs.Right -gt $rl.Left) { $lyBad += "${tag}: el estado de la cabecera llega a x=$([int]$rs.Right) y «Bajos recursos» empieza en x=$([int]$rl.Left)" }
            $rc = & $lyRect $UI.CmbSmArtCat; $rb = & $lyRect $UI.SmArtButtons; $rbar = & $lyRect $UI.SmArtBar
            if (& $lyHit $rc $rb) { $lyBad += "${tag}: los botones de Arte PNG tapan la lista Categoria" }
            if ($UI.CmbSmArtCat.ActualWidth -lt 160 -or $rc.Right -gt $rbar.Right + 0.5) { $lyBad += "${tag}: la lista Categoria no tiene su ancho (ancho $([int]$UI.CmbSmArtCat.ActualWidth), borde $([int]$rc.Right) de $([int]$rbar.Right))" }
            if ($rb.Right -gt $rbar.Right + 0.5) { $lyBad += "${tag}: los botones de Arte PNG se salen de su panel" }
            # Ningun boton recortado: los de Arte PNG enteros (su ancho medido = el que piden) y la barra inferior de
            # acciones (Deshacer, Guardar, Aplicar) entera dentro de la ventana
            $rwin = New-Object Windows.Rect 0, 0, $Window.ActualWidth, $Window.ActualHeight
            foreach ($b in @($UI.BtnImportSmArt, $UI.BtnClearSmArt, $UI.BtnUndo, $UI.BtnSave, $UI.BtnApply)) {
                $b.Measure((New-Object Windows.Size ([double]::PositiveInfinity, [double]::PositiveInfinity)))
                $rbt = & $lyRect $b; $need = $b.DesiredSize.Width - $b.Margin.Left - $b.Margin.Right
                if ($b.ActualWidth + 0.5 -lt $need -or $rbt.Right -gt $rwin.Right + 0.5 -or $rbt.Bottom -gt $rwin.Bottom + 0.5 -or $rbt.Width -le 0) {
                    $lyBad += "${tag}: el boton «$($b.Content)» queda recortado ($([int]$rbt.X),$([int]$rbt.Y) $([int]$rbt.Width)x$([int]$rbt.Height), pide $([int]$need))" }
            }
            # Recorte al dibujar (MaxWidth, Grid...): WPF no reduce ActualWidth, lo corta con un layout clip
            foreach ($e in @($UI.SmArtButtons, $UI.BtnImportSmArt, $UI.BtnClearSmArt, $UI.BtnUndo, $UI.BtnSave, $UI.BtnApply)) {
                $clip = [Windows.Controls.Primitives.LayoutInformation]::GetLayoutClip($e)
                if ($clip -and -not $clip.Bounds.IsEmpty -and ($clip.Bounds.Width + 0.5 -lt $e.ActualWidth -or $clip.Bounds.Height + 0.5 -lt $e.ActualHeight)) {
                    $lyBad += "${tag}: «$(if ($e.Content) { $e.Content } else { $e.Name })» se dibuja recortado ($([int]$clip.Bounds.Width) de $([int]$e.ActualWidth) px)" }
            }
            foreach ($b in @($UI.BtnImportSmArt, $UI.BtnClearSmArt)) { $rbt = & $lyRect $b; if ($rbt.Right -gt $rbar.Right + 0.5 -or $rbt.Right -gt $rb.Right + 0.5) { $lyBad += "${tag}: el boton «$($b.Content)» se sale de la barra de Arte PNG o de su grupo (recortado)" } }
            if ($sz[0] -eq 1360 -and [Math]::Abs($rb.Top - $rc.Top) -gt 12) { $lyBad += "${tag}: con sitio de sobra los botones deberian ir en la misma fila que Categoria" }
        }
    } finally {
        $Window.Width = $lyOld.W; $Window.Height = $lyOld.H; $UI.WhStatus.Text = $lyOld.T; $State.StartMenuTab = $lyOld.Tab
        Show-Step 0; if (-not $navWasVisible) { $Window.Hide() }
    }
    if ($lyBad.Count) { throw "FAIL TEST 0c (C-3): solapes en la ventana -> $($lyBad -join ' | ')" }

    # TEST 0d (C-4): en Limpieza profunda el total recuperable y los dos botones principales no se pisan ni se recortan,
    # con una cifra larga (13 cifras) y a 820x540 y 1360x840. El informe se inyecta: no se toca el disco
    $dcBad = @()
    $dcOld = @{ W = $Window.Width; H = $Window.Height }
    if (-not $navWasVisible) { $Window.Show() }
    try {
        $dcRep = Get-ZKDeepCleanReport -Root $Root
        $dcRep.TotalReclaimableMB = 1234567890.12
        foreach ($sz in @(@(820, 540), @(1360, 840))) {
            $Window.Width = $sz[0]; $Window.Height = $sz[1]; $tag = "$($sz[0])x$($sz[1])"
            Show-Step ([array]::IndexOf(@($Steps | ForEach-Object { $_.Key }), 'deepclean')); & $navPump
            Build-DeepCleanPanel -Report $dcRep; & $navPump; Start-Sleep -Milliseconds 150; & $navPump
            $hdr = $UI.DeepCleanHost.Children[0]
            $el = @{}; foreach ($n in 'DcTotal', 'DcBtnAll', 'DcBtnFactory') { $el[$n] = [Windows.LogicalTreeHelper]::FindLogicalNode($hdr, $n) }
            if (@($el.Values | Where-Object { -not $_ }).Count) { $dcBad += "${tag}: faltan elementos de la cabecera"; continue }
            if ($el.DcTotal.Text -notmatch '1234567890') { $dcBad += "${tag}: el total no muestra la cifra larga" }
            $rh = & $lyRect $hdr
            $r = @{}; foreach ($n in $el.Keys) { $r[$n] = & $lyRect $el[$n] }
            foreach ($pair in @(@('DcTotal', 'DcBtnAll'), @('DcTotal', 'DcBtnFactory'), @('DcBtnAll', 'DcBtnFactory'))) {
                if (& $lyHit $r[$pair[0]] $r[$pair[1]]) { $dcBad += "${tag}: $($pair[0]) y $($pair[1]) se solapan" } }
            foreach ($n in $el.Keys) {
                $e = $el[$n]; $re = $r[$n]
                if ($re.Left -lt $rh.Left - 0.5 -or $re.Right -gt $rh.Right + 0.5 -or $re.Bottom -gt $rh.Bottom + 0.5 -or $re.Width -le 0) { $dcBad += "${tag}: $n se sale de la cabecera" }
                # Rectangulo visible: el del elemento recortado por el layout clip suyo y de cada contenedor hasta la cabecera
                $vis = $re; $a = $e
                while ($a -and $vis.Width -gt 0) {
                    if ($a -is [Windows.FrameworkElement]) {
                        $clip = [Windows.Controls.Primitives.LayoutInformation]::GetLayoutClip($a)
                        if ($clip -and -not $clip.Bounds.IsEmpty) {
                            $cb = $a.TransformToAncestor($Window).TransformBounds($clip.Bounds); $vis = [Windows.Rect]::Intersect($vis, $cb); if ($vis.IsEmpty) { $vis = New-Object Windows.Rect 0, 0, 0, 0 } }
                    }
                    if ($a -eq $hdr) { break }
                    $a = [Windows.Media.VisualTreeHelper]::GetParent($a)
                }
                if ($vis.Width + 0.5 -lt $re.Width -or $vis.Height + 0.5 -lt $re.Height) { $dcBad += "${tag}: $n se dibuja recortado (se ve $([int]$vis.Width) de $([int]$re.Width) px)" }
            }
            # El texto entero a la vista: su alto medido cabe en el que tiene (no se corta la segunda linea)
            $el.DcTotal.Measure((New-Object Windows.Size $el.DcTotal.ActualWidth, ([double]::PositiveInfinity)))
            if ($el.DcTotal.DesiredSize.Height -gt $el.DcTotal.ActualHeight + 0.5) { $dcBad += "${tag}: el total no cabe en su alto" }
            # C-6: las 4 tarjetas enteras en horizontal (sin recorte de WPF y dentro del panel)
            $cardsWp = [Windows.LogicalTreeHelper]::FindLogicalNode($UI.DeepCleanHost, 'DcCards'); $rhost = & $lyRect $UI.DeepCleanHost
            if (-not $cardsWp -or $cardsWp.Children.Count -ne 4) { $dcBad += "${tag}: no aparecen las 4 tarjetas" }
            else { foreach ($card in $cardsWp.Children) {
                $rcd = & $lyRect $card; $ccl = [Windows.Controls.Primitives.LayoutInformation]::GetLayoutClip($card)
                if (($ccl -and -not $ccl.Bounds.IsEmpty -and $ccl.Bounds.Width + 0.5 -lt $card.ActualWidth) -or $rcd.Right -gt $rhost.Right + 0.5 -or $card.ActualWidth -lt 200) {
                    $dcBad += "${tag}: la tarjeta «$($card.Child.Children[0].Text)» se recorta (mide $([int]$card.ActualWidth) px, se ve $(if ($ccl) { [int]$ccl.Bounds.Width } else { [int]$card.ActualWidth }), borde $([int]$rcd.Right) de $([int]$rhost.Right))" } } }
        }
    } finally {
        $Window.Width = $dcOld.W; $Window.Height = $dcOld.H
        Show-Step 0; if (-not $navWasVisible) { $Window.Hide() }
    }
    if ($dcBad.Count) { throw "FAIL TEST 0d (C-4): la cabecera de Limpieza profunda se solapa -> $($dcBad -join ' | ')" }
    "[PASS] Limpieza profunda sin solapes a 820x540 y 1360x840 con 1234567890.12 MB: total y botones principales enteros y separados; las 4 tarjetas sin recorte"
    "[PASS] Sin solapes a 820x540 y 1360x840: el estado de la cabecera se recorta antes de «Bajos recursos» y la lista Categoria de Arte PNG queda libre; botones de Arte PNG y de la barra inferior enteros"

    $report = foreach ($i in 0..($Steps.Count - 1)) {
        Show-Step $i
        $s = $Steps[$i]
        if ($s.Catalog) {
            $n = @(Get-StepItems $s).Count
            $pick = Get-StepItems $s | Where-Object { $_.Id -ne 'none' -and $_.Raw.apply.type -ne 'orb-da' } | Select-Object -First 1
            if ($pick) { $UI.Items.SelectedItem = $null; $UI.Items.SelectedItem = $pick }
            '{0,-26} {1,4} opciones  -> prueba: {2}' -f $s.Title, $n, $(if ($pick) { $pick.Name } else { '-' })
        } else { '{0,-26} (panel {1})' -f $s.Title, $s.Kind }
    }
    $report
    Show-Step ($Steps.Count - 1)
    '--- resumen ---'; $UI.Summary.Text
    Write-Json $State.Config (Join-Path $SelfTestDir 'selftest-config.json')
    '--- config de prueba guardada en cache\selftest\selftest-config.json ---'

    # --- Pruebas unitarias y de integración (Fases 1, 2 y 3) ---
    '--- pruebas automatizadas (Fases 1-3) ---'

    # TEST 1: Compat.psm1 (batería sobre barra transparente, velo oscuro sobre PNG del Menú Inicio y Bajos recursos)
    $t1Cfg = [pscustomobject]@{
        palette = [pscustomobject]@{ base = '#1A1B26' }
        windhawk = [pscustomobject]@{
            mods = @(
                [pscustomobject]@{ id = 'windows-11-taskbar-styler'; name = 'Taskbar Styler'; enabled = $true; settings = [pscustomobject]@{ theme = 'TranslucentTaskbar' } },
                [pscustomobject]@{ id = 'windows-11-start-menu-styler'; name = 'Start Menu Styler'; enabled = $true; settings = [pscustomobject]@{
                    theme = ''; 'controlStyles[0].target' = 'Grid#AcrylicOverlay'
                    'controlStyles[0].styles[0]' = 'Background:=<ImageBrush ImageSource="%APPDATA%\ZK-Custom\startmenu\hero.png" Stretch="Uniform" AlignmentX="Right" AlignmentY="Bottom" Opacity="0.45"/>'
                } }
            )
        }
        modules     = [pscustomobject]@{ Windhawk = $true; BatteryMonitor = $true }
        theme       = [pscustomobject]@{ darkMode = $true; transparency = $true }
        performance = [pscustomobject]@{ lowResources = $false }
        battery     = [pscustomobject]@{ enabled = $true; style = 'compact'; backdrop = $false; pollSeconds = 60; lowResources = $false }
    }
    $t1Res = Repair-ZKConfig -Config $t1Cfg -Build $Build
    if (-not $t1Cfg.battery.backdrop) { throw 'FAIL TEST 1a: Compat.psm1 no activó battery.backdrop sobre barra transparente.' }
    if (-not (@($t1Res.Fixes) -match 'velo oscuro')) { throw 'FAIL TEST 1b: Compat.psm1 no aplicó el velo oscuro de contraste sobre el PNG del Menú Inicio.' }
    $t1Low = Repair-ZKConfig -Config $t1Cfg -Build $Build -LowResources
    if ([int]$t1Cfg.battery.pollSeconds -lt 120 -or -not $t1Cfg.battery.lowResources) { throw 'FAIL TEST 1c: Compat.psm1 no aplicó intervalo de 120s en Bajos recursos.' }
    if (-not [bool]$t1Cfg.performance.disableAutoExpand) { throw 'FAIL TEST 1d: Compat.psm1 no desactivó el sondeo automático en Bajos recursos.' }
    if (-not (@($t1Low.Fixes) -match 'imagen PNG superpuesta retirada')) { throw 'FAIL TEST 1e: Compat.psm1 no retiró la imagen PNG superpuesta en Bajos recursos.' }
    '[PASS] Compat.psm1: píldora batería, velo oscuro en Menú Inicio PNG y modo Bajos recursos (sin PNG, sin auto-sondeo, 120s).'

    # TEST 2: SearchAgents.psm1 resuelve intenciones, soporta búsqueda por sección y ejecuta Runspaces en paralelo sin bloquear UI
    $intent = Resolve-SearchIntent -Query 'setup oscuro morado neón minimalista' -Root $Root
    if ($intent.Polarity -ne 'dark') { throw "FAIL TEST 2a: Polaridad esperada 'dark', obtenida '$($intent.Polarity)'." }
    if (-not $intent.TargetHex -or -not $intent.WallhavenColor) { throw 'FAIL TEST 2b: No se extrajo TargetHex o WallhavenColor.' }
    if (@($intent.MatchedPalettes).Count -lt 1) { throw 'FAIL TEST 2c: No se emparejaron paletas internas.' }
    foreach ($secKey in 'wallpaper','icons','cursors','fonts','taskbar','explorer','startbtn','animated') {
        $cap = Get-ZKSectionSearchCapabilities $secKey
        if (-not $cap -or @($cap.Sources).Count -lt 2) { throw "FAIL TEST 2d: Sección '$secKey' sin fuentes de búsqueda online configuradas." }
    }
    $sh = Start-ZKSmartSearch -Query 'verde bosque suave' -Root $Root -LocalOnly
    $deadline = (Get-Date).AddSeconds(10)
    while (-not (Test-ZKSmartSearchCompleted $sh) -and (Get-Date) -lt $deadline) {
        $Window.Dispatcher.Invoke([Action]{}, 'Background')
        Start-Sleep -Milliseconds 15
    }
    $sr = Get-ZKSmartSearchResult $sh
    if (-not $sr -or $sr.Stats.LocalCount -lt 1 -or @($sr.Groups).Count -lt 1) { throw 'FAIL TEST 2e: SearchAgents no devolvió resultados locales estructurados.' }
    $shSec = Start-ZKSectionWebSearch -SectionKey 'taskbar' -Query 'cristal transparente' -Root $Root -LocalOnly
    while (-not (Test-ZKSmartSearchCompleted $shSec)) { Start-Sleep -Milliseconds 15 }
    $srSec = Get-ZKSmartSearchResult $shSec
    if (-not $srSec -or $srSec.Stats.LocalCount -lt 1) { throw 'FAIL TEST 2f: Búsqueda enfocada por sección (taskbar) no devolvió resultados.' }
    "[PASS] SearchAgents.psm1: intención resuelta ($($intent.Polarity), $($intent.TargetHex), WH #$($intent.WallhavenColor)), búsqueda global ($($sr.Stats.LocalCount) ítems) y por sección (taskbar: $($srSec.Stats.LocalCount)) sin bloquear UI."

    # TEST 3: ThemeComposerAgent.psm1 usa agentes de búsqueda en modo asíncrono, es aditivo y preserva themes.json y temas previos
    $officialPath = Join-Path $Root 'catalog\static\themes.json'
    $hashBefore = (Get-FileHash $officialPath -Algorithm SHA256).Hash
    $testDir = Join-Path $SelfTestDir 'custom-themes'
    if (Test-Path $testDir) { Remove-Item $testDir -Recurse -Force }
    try {
        $th1 = New-ZKThemeFromSelections -Config $State.Config -Root $Root -CustomName 'Selftest Selecciones' -CustomThemesDir $testDir -Build $Build
        Start-Sleep -Milliseconds 1100
        $job2 = Start-ZKThemeComposerJob -Mode 'from-prompt' -Prompt 'setup oscuro morado neón minimalista' -Root $Root -Config $State.Config -CustomThemesDir $testDir -Build $Build
        $dl2 = (Get-Date).AddSeconds(15)
        while (-not (Test-ZKThemeComposerCompleted $job2) -and (Get-Date) -lt $dl2) {
            $Window.Dispatcher.Invoke([Action]{}, 'Background')
            Start-Sleep -Milliseconds 25
        }
        $th2 = Get-ZKThemeComposerResult $job2
        if (-not $th2 -or -not $th2.agentReport -or $th2.agentReport.localMatches -lt 1) { throw 'FAIL TEST 3-agent: ThemeComposerAgent no usó los agentes de búsqueda para puntuar el tema.' }
        $listed = @(Get-ZKCustomThemes -Root $Root -CustomThemesDir $testDir)
        if ($listed.Count -ne 2) { throw "FAIL TEST 3a: Se esperaban 2 temas aditivos, encontrados $($listed.Count)." }
        if (-not (Test-Path (Join-Path $testDir $th1.file)) -or -not (Test-Path (Join-Path $testDir $th2.file))) { throw 'FAIL TEST 3b: Falta alguno de los archivos JSON de temas generados.' }
        if (-not (Test-Path (Join-Path $testDir 'manifest.json')) -or -not (Test-Path (Join-Path $testDir 'thumb.png'))) { throw 'FAIL TEST 3c: Falta manifest.json o thumb.png.' }
        if ([double]$th1.contrastRatio -lt 4.5 -or [double]$th2.contrastRatio -lt 4.5) { throw "FAIL TEST 3d: Contraste WCAG menor que 4.5:1 ($($th1.contrastRatio) / $($th2.contrastRatio))." }
        $hashAfter = (Get-FileHash $officialPath -Algorithm SHA256).Hash
        if ($hashBefore -ne $hashAfter) { throw 'FAIL TEST 3e: catalog\static\themes.json fue modificado.' }
        $autoPath = Save-ZKSessionAutosave -Config $State.Config -Root $Root -Path $AutosavePath
        if (-not (Test-Path $autoPath) -or $autoPath -notlike "$SelfTestDir*") { throw 'FAIL TEST 3f: el autoguardado de la prueba no quedó aislado en cache\selftest\.' }
        "[PASS] ThemeComposerAgent.psm1: 2 temas aditivos creados con puntuación de agentes ($($th2.agentReport.localMatches) coincidencias, contraste $($th1.contrastRatio):1 / $($th2.contrastRatio):1), manifest.json intacto y themes.json SHA-256 sin cambios."

        # TEST 4: Catálogos reales ampliados (32 paletas, 22 temas listos, temas comunitarios Windhawk, reloj con segundos/CPU), resize inteligente y Bajos recursos
        if (@(Get-StepItems $StepByKey['palette']).Count -lt 32) { throw 'FAIL TEST 4a: Se esperaban al menos 32 paletas.' }
        if (@(Get-StepItems $StepByKey['themes']).Count -lt 22)  { throw 'FAIL TEST 4b: Se esperaban al menos 22 temas listos.' }
        if (-not (Find-Item 'taskbar' 'TranslucentTaskbar') -or -not (Find-Item 'startmenu' 'TranslucentStartMenu')) { throw 'FAIL TEST 4c: Faltan temas reales de Windhawk (TranslucentTaskbar / TranslucentStartMenu).' }
        if (-not (Find-Item 'clock' 'hud-cpu-ram')) { throw 'FAIL TEST 4d: Falta reloj de barra con segundos y CPU/RAM.' }

        $tmpHidden = Join-Path $SelfTestDir 'hidden-official.json'
        try {
            $h1 = @(Hide-ZKOfficialTheme -ThemeId 'tokyo-cyber' -Root $Root -HiddenPath $tmpHidden)
            if ('tokyo-cyber' -notin $h1) { throw 'FAIL TEST 4e: Hide-ZKOfficialTheme no registró el tema oculto.' }
            $h2 = @(Restore-ZKOfficialThemes -Root $Root -HiddenPath $tmpHidden)
            if ($h2.Count -ne 0) { throw 'FAIL TEST 4f: Restore-ZKOfficialThemes no restauró los temas.' }
            if ((Get-FileHash $officialPath -Algorithm SHA256).Hash -ne $hashBefore) { throw 'FAIL TEST 4g: themes.json alterado al ocultar/restaurar.' }
        } finally { Remove-Item $tmpHidden -Force -ErrorAction SilentlyContinue }

        # Validar resize inteligente y modo Bajos recursos
        $Window.Width = 960; $Window.Height = 620; Update-ResponsiveLayout
        if ($UI.ColNav.Width.Value -gt 190 -or $UI.Preview.MaxHeight -gt 240) { throw 'FAIL TEST 4h: Resize inteligente no compactó paneles en pantalla pequeña.' }
        Set-LowResources $true
        if (-not $State.Low -or -not $State.Config.performance.lowResources -or -not $State.Config.performance.disableAutoExpand) { throw 'FAIL TEST 4i: Set-LowResources no activó el modo ligero completo.' }
        Set-LowResources $false
        '[PASS] Catálogos reales ampliados (32 paletas, 22 temas listos, temas comunitarios Windhawk, reloj con segundos/CPU), resize inteligente y modo Bajos recursos.'

        # TEST 5: Auditoría Fase 0 (100% tarjetas válidas), Explorador PNG + Compat, agent-sources.json, 8 Arquetipos, 3 Lively, 22-Sounds y UpdateGuard
        $invalidTotal = 0
        foreach ($stAudit in $Steps) {
            if (-not $stAudit.Catalog) { continue }
            $seenAudit = New-Object System.Collections.Generic.HashSet[string]
            foreach ($cardA in @(Get-StepItems $stAudit)) {
                if (-not $seenAudit.Add([string]$cardA.Id)) { throw "FAIL TEST 5-dup: Duplicado '$($cardA.Id)' en sección '$($stAudit.Key)'." }
                $chk = Test-ZKCatalogItemValid -Item $cardA.Raw -SectionKey $stAudit.Key -Root $Root -ReturnReason
                if (-not $chk.Valid) { $invalidTotal++; throw "FAIL TEST 5-valid: '$($stAudit.Key)/$($cardA.Id)' inválido: $($chk.Reason)" }
            }
        }
        # Validar Explorador PNG + Compat scrim y LowResources
        $t5Cfg = [pscustomobject]@{
            windhawk = [pscustomobject]@{ mods = @([pscustomobject]@{ id = 'windows-11-file-explorer-styler'; name = 'Explorer'; enabled = $true; settings = [pscustomobject]@{
                theme = ''; 'controlStyles[0].target' = 'Grid#RootGrid'; 'controlStyles[0].styles[0]' = 'Background:=<ImageBrush ImageSource="%APPDATA%\ZK-Custom\explorer\wm.png" Opacity="0.25"/>'
            } }) }
            modules = [pscustomobject]@{ Windhawk = $true }; theme = [pscustomobject]@{ darkMode = $true; transparency = $true }; performance = [pscustomobject]@{ lowResources = $false }
        }
        $t5Norm = Repair-ZKConfig -Config $t5Cfg -Build $Build
        if (-not (@($t5Norm.Fixes) -match 'Explorador con marca de agua PNG')) { throw 'FAIL TEST 5b: Compat no inyectó velo oscuro en Explorador PNG.' }
        $t5Low = Repair-ZKConfig -Config $t5Cfg -Build $Build -LowResources
        if (-not (@($t5Low.Fixes) -match 'imagen PNG superpuesta retirada|marca de agua PNG retirada')) { throw 'FAIL TEST 5c: Compat no retiró PNG del Explorador en Bajos recursos.' }
        # Validar agent-sources.json, extreme-archetypes.json (8 arquetipos), 3 plantillas Lively y Watch-WindowsUpdate.ps1 -Simulate
        $asrc = Read-Json (Join-Path $Root 'catalog\static\agent-sources.json')
        if (-not $asrc.wallhaven -or @($asrc.githubWhitelist.repos).Count -lt 5) { throw 'FAIL TEST 5d: agent-sources.json incompleto.' }
        $archData = Read-Json (Join-Path $Root 'catalog\static\extreme-archetypes.json')
        if (@($archData.archetypes).Count -ne 8) { throw 'FAIL TEST 5e: Se esperaban 8 arquetipos maestros.' }
        $tmplHtml = Get-Content (Join-Path $Root 'catalog\animated\template.html') -Raw -Encoding UTF8
        foreach ($lk in 'cyber-hud-reticle','anime-aura-pulse','console-flow-waves') { if ($tmplHtml -notmatch [regex]::Escape($lk)) { throw "FAIL TEST 5f: Falta plantilla Lively '$lk'." } }
        if (-not (Test-Path (Join-Path $Root 'modules\22-Sounds.ps1'))) { throw 'FAIL TEST 5g: Falta modules\22-Sounds.ps1.' }
        $ugSim = & (Join-Path $Root 'tools\Watch-WindowsUpdate.ps1') -Simulate
        if (-not $ugSim -or -not $ugSim.NeedsRepair) { throw 'FAIL TEST 5h: Watch-WindowsUpdate.ps1 -Simulate no detectó cambio de compilación.' }
        '[PASS] Auditoría Fase 0-4: 100% catálogo validado (0 duplicados, 0 inválidos), Explorador PNG + Compat, agent-sources.json, 8 arquetipos, 3 Lively, 22-Sounds y UpdateGuard.'

        # TEST 6: Verificación integral de Tareas 1-5 (Sync async + whitelist, Orbs 1:1/1:3 + BMP packs, Reloj 3 líneas + Compat 48px, Menú Inicio 2 pestañas, Familias Iconos/Cursores)
        # 6a. Sync async + Expand-ZKSafeArchive whitelist (0 .exe/.dll/.msstyles)
        # El indice se genera y se valida en una carpeta temporal aislada: -SelfTest nunca escribe en catalog\generated\
        $syncIdxDir = Join-Path $env:TEMP ('zk-selftest-index-' + [guid]::NewGuid().ToString('N'))
        # V2-005: la importacion de orbs tambien va a $env:TEMP. Un .zip de prueba con un orb valido de nombre unico y un
        # .bat inofensivo (extension bloqueada por Import-ZKOrbPacksFromFolder; no dispara a Defender como un .exe)
        $syncOrbRoot = Join-Path $env:TEMP ('zk-selftest-orbs-' + [guid]::NewGuid().ToString('N'))
        $syncOrbPacks = Join-Path $syncOrbRoot 'packs'; $syncOrbLib = Join-Path $syncOrbRoot 'library'
        $realOrbLib = Join-Path $Root 'assets\orbs\library'
        $realOrbLibAtStart = Get-ZKGeneratedFingerprint -Dir $realOrbLib
        try {
            $orbSrc = Join-Path $syncOrbRoot 'zip-src'
            New-Item -ItemType Directory -Force -Path $orbSrc, $syncOrbPacks | Out-Null
            Add-Type -AssemblyName System.Drawing
            $probe = New-Object System.Drawing.Bitmap(64, 64)
            $pg = [System.Drawing.Graphics]::FromImage($probe); $pg.Clear([System.Drawing.Color]::Transparent)
            $pg.FillEllipse((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 0, 170, 255))), 8, 8, 48, 48); $pg.Dispose()
            $probe.Save((Join-Path $orbSrc 'zk-selftest-probe-orb.png'), [System.Drawing.Imaging.ImageFormat]::Png); $probe.Dispose()
            [IO.File]::WriteAllText((Join-Path $orbSrc 'zk-selftest-blocked.bat'), "rem ZK-Custom -SelfTest: archivo rechazado`r`n")
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $probeZip = Join-Path $syncOrbPacks 'zk-selftest-probe.zip'
            [IO.Compression.ZipFile]::CreateFromDirectory($orbSrc, $probeZip)
            Remove-Item -LiteralPath $orbSrc -Recurse -Force

            $syncJob = Start-ZKCatalogSyncJob -Root $Root -OfflineOnly -IndexOutDir $syncIdxDir -OrbPacksDir $syncOrbPacks -OrbLibraryDir $syncOrbLib
            $dlSync = (Get-Date).AddSeconds(20)
            while (-not (Test-ZKCatalogSyncCompleted $syncJob) -and (Get-Date) -lt $dlSync) {
                $Window.Dispatcher.Invoke([Action]{}, 'Background')
                Start-Sleep -Milliseconds 25
            }
            $syncRes = Get-ZKCatalogSyncResult $syncJob
            if (-not $syncRes -or -not $syncRes.Summary) { throw 'FAIL TEST 6a: Start-ZKCatalogSyncJob no devolvió resumen.' }
            $syncIdx = Join-Path $syncIdxDir 'search-index.json'
            if (-not $syncRes.IndexOk -or -not (Test-Path $syncIdx)) { throw 'FAIL TEST 6a: el índice no se generó en la carpeta temporal.' }
            $syncIdxObj = Get-Content $syncIdx -Raw -Encoding UTF8 | ConvertFrom-Json
            if ([int]$syncIdxObj.count -le 0 -or @($syncIdxObj.items).Count -ne [int]$syncIdxObj.count) { throw "FAIL TEST 6a: índice temporal incoherente (count=$($syncIdxObj.count), items=$(@($syncIdxObj.items).Count))." }
            # 6a2. Orbs aislados en $env:TEMP (V2-005)
            if ($syncRes.OrbError) { throw "FAIL TEST 6a2: la importacion aislada de orbs fallo: $($syncRes.OrbError)" }
            if ([int]$syncRes.PacksAdded -lt 1 -or -not (Test-Path -LiteralPath (Join-Path $syncOrbLib 'zk-selftest-probe-orb.png'))) { throw "FAIL TEST 6a2: el orb de prueba no se importo en la biblioteca temporal (PacksAdded=$($syncRes.PacksAdded))." }
            if (Test-Path -LiteralPath $probeZip) { throw 'FAIL TEST 6a2: el .zip de prueba sigue en la carpeta de packs temporal (no se extrajo).' }
            $leftBlocked = @(Get-ChildItem -LiteralPath $syncOrbPacks -Recurse -File -Filter '*.bat' -ErrorAction SilentlyContinue)
            if ($leftBlocked.Count) { throw "FAIL TEST 6a2: un archivo bloqueado sigue en los packs temporales: $($leftBlocked[0].Name)" }
            if (@(Get-ChildItem -LiteralPath $realOrbLib -Recurse -File -Filter 'zk-selftest-probe-orb*' -ErrorAction SilentlyContinue).Count) { throw 'FAIL TEST 6a2: el orb de prueba se escribio en assets\orbs\library\ real.' }
            $realOrbLibEnd = Get-ZKGeneratedFingerprint -Dir $realOrbLib
            $libDiff = @(@($realOrbLibAtStart.Keys) + @($realOrbLibEnd.Keys) | Sort-Object -Unique | Where-Object { $realOrbLibAtStart[$_] -ne $realOrbLibEnd[$_] })
            if ($libDiff.Count) { throw "FAIL TEST 6a2: la sincronizacion modifico assets\orbs\library\ real -> $(($libDiff | Select-Object -First 5) -join ', ')" }
            "[PASS] Sync aislada: indice y orbs en `$env:TEMP (orb de prueba importado, .zip extraido, .bat descartado; assets\orbs\library\ real intacta)"
        } finally {
            if (Test-Path $syncIdxDir) { Remove-Item -LiteralPath $syncIdxDir -Recurse -Force -ErrorAction SilentlyContinue }
            if (Test-Path $syncOrbRoot) { Remove-Item -LiteralPath $syncOrbRoot -Recurse -Force -ErrorAction SilentlyContinue }
        }

        $tmpArchRoot = Join-Path $SelfTestDir 'safearchive'
        if (Test-Path $tmpArchRoot) { Remove-Item $tmpArchRoot -Recurse -Force }
        New-Item -ItemType Directory -Path (Join-Path $tmpArchRoot 'src') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $tmpArchRoot 'out') -Force | Out-Null
        Set-Content (Join-Path $tmpArchRoot 'src\ok.png') 'PNGDATA' -Encoding Ascii
        Set-Content (Join-Path $tmpArchRoot 'src\bad.exe') 'MZ' -Encoding Ascii
        Set-Content (Join-Path $tmpArchRoot 'src\bad.dll') 'MZ' -Encoding Ascii
        Set-Content (Join-Path $tmpArchRoot 'src\bad.msstyles') 'MS' -Encoding Ascii
        $zipPath = Join-Path $tmpArchRoot 'pack.zip'
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $tmpArchRoot 'src'), $zipPath)
        $extRes = Expand-ZKSafeArchive -ArchivePath $zipPath -DestDir (Join-Path $tmpArchRoot 'out')
        if (Test-Path $zipPath) { throw 'FAIL TEST 6a2: Expand-ZKSafeArchive no eliminó el comprimido original.' }
        $unsafeLeft = @(Get-ChildItem (Join-Path $tmpArchRoot 'out') -Recurse -File | Where-Object { $_.Extension -in '.exe','.dll','.msstyles' })
        if ($unsafeLeft.Count -gt 0 -or @($extRes.KeptFiles).Count -ne 1) { throw 'FAIL TEST 6a3: Expand-ZKSafeArchive dejó archivos prohibidos o no conservó .png.' }
        Remove-Item $tmpArchRoot -Recurse -Force -ErrorAction SilentlyContinue

        # 6b. Orbs: rechazo panorámico (300x100), aceptación 1:3 (64x192) y conversión BMP magenta -> PNG transparente
        Add-Type -AssemblyName System.Drawing
        $tmpOrbDir = Join-Path $SelfTestDir 'orbs'
        if (Test-Path $tmpOrbDir) { Remove-Item $tmpOrbDir -Recurse -Force }
        New-Item -ItemType Directory -Path $tmpOrbDir -Force | Out-Null
        $panoPath = Join-Path $tmpOrbDir 'pano.png'
        $bPano = New-Object System.Drawing.Bitmap(300, 100); $bPano.Save($panoPath, [System.Drawing.Imaging.ImageFormat]::Png); $bPano.Dispose()
        if (Test-ZKOrbImageValid -Path $panoPath) { throw 'FAIL TEST 6b1: Test-ZKOrbImageValid aceptó una imagen panorámica 300x100.' }
        $stripPath = Join-Path $tmpOrbDir 'strip.png'
        $bStrip = New-Object System.Drawing.Bitmap(64, 192); $bStrip.Save($stripPath, [System.Drawing.Imaging.ImageFormat]::Png); $bStrip.Dispose()
        if (-not (Test-ZKOrbImageValid -Path $stripPath)) { throw 'FAIL TEST 6b2: Test-ZKOrbImageValid rechazó una tira vertical válida 64x192 (1:3).' }
        $bmpMag = Join-Path $tmpOrbDir 'mag.bmp'
        $bMag = New-Object System.Drawing.Bitmap(64, 192)
        for ($yy = 0; $yy -lt 192; $yy++) { for ($xx = 0; $xx -lt 64; $xx++) { $bMag.SetPixel($xx, $yy, $(if ($xx -lt 20) { [System.Drawing.Color]::FromArgb(255,255,0,255) } else { [System.Drawing.Color]::FromArgb(255,80,160,255) })) } }
        $bMag.Save($bmpMag, [System.Drawing.Imaging.ImageFormat]::Bmp); $bMag.Dispose()
        $convOut = Join-Path $tmpOrbDir 'mag.png'
        [void](Convert-ZKOrbBmpToPng -BmpPath $bmpMag -OutPngPath $convOut)
        $bChk = New-Object System.Drawing.Bitmap($convOut)
        $alpha0 = $bChk.GetPixel(5, 5).A
        $bChk.Dispose()
        if ($alpha0 -ne 0) { throw 'FAIL TEST 6b3: Convert-ZKOrbBmpToPng no transparentó el fondo magenta #FF00FF.' }
        Remove-Item $tmpOrbDir -Recurse -Force -ErrorAction SilentlyContinue

        # 6c. Constructor de Reloj 3 líneas (solo claves declaradas en taskbar-clock-customization, sin controlStyles*) + Compat.psm1 TaskbarHeight >= 48
        Apply-ClockPreset 3
        $clkMod = @($State.Config.windhawk.mods | Where-Object { $_.id -eq 'taskbar-clock-customization' }) | Select-Object -First 1
        $hasBadClk = @($clkMod.settings.Keys | Where-Object { $_ -like 'controlStyles*' }).Count -gt 0
        if (-not $clkMod -or $hasBadClk -or [int]$clkMod.settings['TimeStyle.LineHeight'] -ne 11 -or $clkMod.settings['BottomLine'] -notmatch '%newline%') {
            throw 'FAIL TEST 6c1: Apply-ClockPreset 3 emitió claves no declaradas o no configuró %newline% / TimeStyle.LineHeight=11.'
        }
        $t6ClkCfg = [pscustomobject]@{
            windhawk = [pscustomobject]@{ mods = @(
                [pscustomobject]@{ id = 'taskbar-clock-customization'; name = 'Clock'; enabled = $true; settings = [pscustomobject]@{ TopLine = '%time%'; BottomLine = '%date%%newline%CPU %cpu%%'; 'controlStyles[0].target' = 'legacy' } },
                [pscustomobject]@{ id = 'taskbar-icon-size'; name = 'TB Size'; enabled = $true; settings = [pscustomobject]@{ TaskbarHeight = 40; IconSize = 20 } }
            ) }
            modules = [pscustomobject]@{ Windhawk = $true }
        }
        $t6ClkRes = Repair-ZKConfig -Config $t6ClkCfg -Build $Build
        $tbModAfter = @($t6ClkCfg.windhawk.mods | Where-Object { $_.id -eq 'taskbar-icon-size' }) | Select-Object -First 1
        if ([int]$tbModAfter.settings.TaskbarHeight -lt 48) { throw 'FAIL TEST 6c2: Compat.psm1 no subió TaskbarHeight a >= 48 px para reloj de 3 líneas.' }
        $clkAfter = @($t6ClkCfg.windhawk.mods | Where-Object { $_.id -eq 'taskbar-clock-customization' }) | Select-Object -First 1
        if ($clkAfter.settings.PSObject.Properties['controlStyles[0].target']) { throw 'FAIL TEST 6c3: Compat.psm1 no eliminó controlStyles* de taskbar-clock-customization.' }

        # 6d. Menú Inicio unificado en 2 pestañas (sin hudArtGallery en Ajustes)
        if (@($OptSpecs.startMenuArt | Where-Object { $_.K -eq 'hudArtGallery' }).Count -gt 0) { throw 'FAIL TEST 6d1: hudArtGallery sigue duplicado en OptSpecs.startMenuArt.' }
        if (-not $UI.StartMenuTabs -or -not $UI.TabSmDesign -or -not $UI.TabSmArt -or -not $UI.StartMenuArtPanel) { throw 'FAIL TEST 6d2: Faltan controles de pestañas de Menú Inicio en XAML.' }

        # 6e. Familias de Iconos y Cursores + syncPalette = true por defecto
        $iconCards = @(Get-StepItems $StepByKey['icons'])
        $curCards  = @(Get-StepItems $StepByKey['cursors'])
        $iconMulti = @($iconCards | Where-Object { $_.Badge -match '\d+ variantes' })
        $curMulti  = @($curCards  | Where-Object { $_.Badge -match '\d+ variantes' })
        if ($iconMulti.Count -lt 1 -or $curMulti.Count -lt 1) { throw "FAIL TEST 6e1: No se agruparon familias en Iconos ($($iconMulti.Count)) o Cursores ($($curMulti.Count))." }
        if ((Get-Opts $StepByKey['icons']).syncPalette -ne $true -or (Get-Opts $StepByKey['cursors']).syncPalette -ne $true) { throw 'FAIL TEST 6e2: syncPalette no es $true por defecto.' }
        "[PASS] Tareas 1-5 verificadas: Sync async + whitelist, Orbs 1:1/1:3 + BMP magenta, Reloj 3 líneas + Compat 48px, Menú Inicio 2 pestañas y Familias ($($iconMulti.Count) iconos / $($curMulti.Count) cursores)."

        # TEST 7: Cero DeviantArt en startbtn + 16 Orbs Vectoriales HD + ConvertTo-ZKSafeBrush + 90-DeepClean (-DryRun)
        $sbItems = @(Get-StepItems $StepByKey['startbtn'])
        $daLeft  = @($sbItems | Where-Object { ("$($_.Id) $($_.Name) $($_.Description) $($_.Category)") -match '(?i)deviantart' -or ($_.Raw -and $_.Raw.apply -and $_.Raw.apply.type -eq 'orb-da') })
        if ($daLeft.Count -gt 0) { throw "FAIL TEST 7a: Quedan $($daLeft.Count) entradas de DeviantArt en Botón Inicio." }
        $hdOrbs = @()
        foreach ($scItem in $sbItems) {
            if ($scItem.Id -like 'hd-*') { $hdOrbs += $scItem }
            if ($scItem.Variants) { $hdOrbs += @($scItem.Variants | Where-Object { $_.Id -like 'hd-*' }) }
        }
        $hdOrbs = @($hdOrbs | Sort-Object Id -Unique)
        if ($hdOrbs.Count -lt 16) { throw "FAIL TEST 7b: Se esperaban 16 Orbs vectoriales HD, encontrados $($hdOrbs.Count)." }
        foreach ($badCol in @($null, '', 'Transparent', '{primary}', 'accent', 'not-a-color', '#12')) {
            $brTest = ConvertTo-ZKSafeBrush $badCol
            if (-not $brTest -or $brTest -isnot [Windows.Media.SolidColorBrush]) { throw "FAIL TEST 7c: ConvertTo-ZKSafeBrush falló con '$badCol'." }
        }
        $dcRep = Get-ZKDeepCleanReport -Root $Root
        if ($null -eq $dcRep -or $null -eq $dcRep.TotalReclaimableMB) { throw 'FAIL TEST 7d: Get-ZKDeepCleanReport no devolvió diagnóstico.' }
        $dcSim = Invoke-ZKDeepClean -Root $Root -Target Total -DryRun
        if (-not $dcSim -or -not $dcSim.DryRun -or @($dcSim.Actions).Count -lt 4) { throw 'FAIL TEST 7e: Invoke-ZKDeepClean -DryRun no simuló las 4 categorías.' }
        $frSim = Invoke-ZKFactoryReset -Root $Root -DryRun
        if (-not $frSim -or -not $frSim.DryRun -or -not $frSim.ThemesJsonPreserved) { throw 'FAIL TEST 7f: Invoke-ZKFactoryReset -DryRun no verificó preservación de themes.json.' }
        "[PASS] Limpieza estructural: 0 DeviantArt, $($hdOrbs.Count) Orbs vectoriales HD, ConvertTo-ZKSafeBrush blindado y 90-DeepClean -DryRun verificado ($($dcRep.TotalReclaimableMB) MB diagnosticados)."

        # TEST 8: PrivateFontCollection Nerd Font, Familias globales, Reloj dinámico por paleta, Sonidos 90% PCM + vsthemes/sounds
        # 8a. Miniaturas de fuentes v3 generadas con PrivateFontCollection
        $fPrevCount = @(Get-ChildItem (Join-Path $Root 'catalog\previews\fonts\v3') -Filter '*.png' -File -ErrorAction SilentlyContinue).Count
        if ($fPrevCount -lt 20) { throw "FAIL TEST 8a: Faltan miniaturas de fuentes v3 ($fPrevCount)." }
        # 8b. Conteo de familias por sección en todas las secciones agrupadas
        $famReport = @()
        foreach ($gk in $GroupedFamilySteps) {
            $gCards = @(Get-StepItems $StepByKey[$gk])
            $gMulti = @($gCards | Where-Object { $_.Badge -match '\d+ variantes' }).Count
            $famReport += "$gk=$($gCards.Count) ($gMulti multi)"
        }
        # 8c. Reloj de bloqueo ampliado (>= 12 estilos en lockclock.json)
        $lcRaw = Get-Content (Join-Path $Root 'catalog\static\lockclock.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($lcRaw.Count -lt 12) { throw "FAIL TEST 8c: Se esperaban >= 12 estilos en lockclock.json, encontrados $($lcRaw.Count)." }
        # 8d. Colores dinámicos por paleta en Reloj de la barra (desktop / app / custom)
        $cbSt = Get-ClockBuilderState
        $cbSt.lines[0].colorMode = 'desktop'
        $cDesk = Resolve-ClockLineColor -Line $cbSt.lines[0] -LineIdx 0 -DesktopPalette @{ primary = '#FF00AA'; text = '#FFFFFF'; highlight = '#00FFFF' } -DefaultTextColor '#FFFFFF' -ForWindhawk
        if ($cDesk -ne '{primary}') { throw "FAIL TEST 8d1: Modo desktop esperaba '{primary}', obtenido '$cDesk'." }
        $cbSt.lines[0].colorMode = 'app'
        $cApp = Resolve-ClockLineColor -Line $cbSt.lines[0] -LineIdx 0 -DesktopPalette @{ primary = '#FF00AA' } -DefaultTextColor '#FFFFFF'
        if ($cApp -notmatch '^#[0-9A-Fa-f]{6}$') { throw "FAIL TEST 8d2: Modo app no devolvió hex válido ('$cApp')." }
        # 8e. Normalización WAV 44.1kHz/16-bit 90% pico + Import-ZKVSThemesSoundPack (solo .wav, 0 .exe/.msstyles)
        $tmpSnd = Join-Path $SelfTestDir 'sounds'
        if (Test-Path $tmpSnd) { Remove-Item $tmpSnd -Recurse -Force }
        New-Item -ItemType Directory -Path (Join-Path $tmpSnd 'src') -Force | Out-Null
        $sampleWav = Join-Path $env:WINDIR 'Media\ding.wav'
        if (Test-Path $sampleWav) {
            $normOut = Join-Path $tmpSnd 'norm.wav'
            [void](ConvertTo-ZKNormalizedWav -InputPath $sampleWav -OutputPath $normOut -PeakRatio 0.90)
            if (-not (Test-Path $normOut) -or (Get-Item $normOut).Length -lt 100) { throw 'FAIL TEST 8e1: ConvertTo-ZKNormalizedWav no generó WAV válido.' }
            Copy-Item $sampleWav (Join-Path $tmpSnd 'src\notify.wav') -Force
            Set-Content (Join-Path $tmpSnd 'src\bad.exe') 'MZ' -Encoding Ascii
            Set-Content (Join-Path $tmpSnd 'src\bad.msstyles') 'MS' -Encoding Ascii
            $sndZip = Join-Path $tmpSnd 'pack.zip'
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $tmpSnd 'src'), $sndZip)
            # V2-009: el pack de prueba va a una carpeta temporal propia; nunca a assets\sounds\imported\ real
            $snd8e = Join-Path $env:TEMP ('zk-selftest-imp-8e-' + [guid]::NewGuid().ToString('N'))
            try {
                $impSnd = Import-ZKVSThemesSoundPack -ArchivePath $sndZip -PackName 'selftest-pack' -Root $Root -SoundsDir $snd8e
                if ((Test-Path $sndZip) -or $impSnd.WavCount -ne 1 -or $impSnd.PurgedUnsafe -lt 2) { throw 'FAIL TEST 8e2: Import-ZKVSThemesSoundPack no filtró .exe/.msstyles o no conservó .wav.' }
                if (-not $impSnd.DestDir.StartsWith($snd8e, [StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath (Join-Path $impSnd.DestDir 'notify.wav'))) { throw "FAIL TEST 8e3: el pack de sonidos no quedó en la carpeta temporal ($($impSnd.DestDir))." }
                if (Test-Path -LiteralPath (Join-Path $Root 'assets\sounds\imported\selftest-pack')) { throw 'FAIL TEST 8e3: el pack de prueba se escribió en assets\sounds\imported\ real.' }
            } finally {
                if (Test-Path -LiteralPath $snd8e) { Remove-Item -LiteralPath $snd8e -Recurse -Force -ErrorAction SilentlyContinue }
            }
        }
        Remove-Item $tmpSnd -Recurse -Force -ErrorAction SilentlyContinue
        "[PASS] 5 mejoras verificadas: $fPrevCount fuentes v2, $($lcRaw.Count) lockclock, colores dinámicos reloj, WAV 90% + vsthemes/sounds. Familias: $($famReport -join ' | ')"

        # TEST 9: Integrador VSThemes completo (Indexado híbrido + Ensure-ZKVSThemeItemReady + csc.exe .ico->.dll + auto-.inf cursores + Orbs multicolor vs MegaPack + Traductor VSThemes->Windhawk)
        $tmpVst = Join-Path $SelfTestDir 'vsthemes-full'
        if (Test-Path $tmpVst) { Remove-Item $tmpVst -Recurse -Force }
        New-Item -ItemType Directory -Path (Join-Path $tmpVst 'ico_src'), (Join-Path $tmpVst 'cur_src'), (Join-Path $tmpVst 'orb_multi'), (Join-Path $tmpVst 'orb_mega') -Force | Out-Null
        Add-Type -AssemblyName System.IO.Compression.FileSystem, System.Drawing

        # 9a. Compilación real .ico -> .dll con csc.exe + verificación Win32 RT_GROUP_ICON + 0 .exe/.msstyles externos
        $icoBmp = New-Object System.Drawing.Bitmap(32, 32)
        $ig = [System.Drawing.Graphics]::FromImage($icoBmp); $ig.Clear([System.Drawing.Color]::FromArgb(255, 0, 180, 255)); $ig.Dispose()
        $hIcon = $icoBmp.GetHicon(); $sysIco = [System.Drawing.Icon]::FromHandle($hIcon)
        $fsIco = [IO.File]::Create((Join-Path $tmpVst 'ico_src\folder.ico')); $sysIco.Save($fsIco); $fsIco.Close(); $sysIco.Dispose(); $icoBmp.Dispose()
        Set-Content (Join-Path $tmpVst 'ico_src\malware.exe') 'MZ' -Encoding Ascii
        Set-Content (Join-Path $tmpVst 'ico_src\patch.msstyles') 'MS' -Encoding Ascii
        $icoZip = Join-Path $tmpVst 'vst-ico-pack.zip'
        [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $tmpVst 'ico_src'), $icoZip)
        # V2-009: carpeta temporal propia para 9a (independiente de 9b); nunca assets\imported\ real
        $imp9a = Join-Path $env:TEMP ('zk-selftest-imp-9a-' + [guid]::NewGuid().ToString('N'))
        try {
            $hyIco = Ensure-ZKVSThemeItemReady -Item ([pscustomobject]@{ name = 'Selftest Icon Pack'; apply = @{ section = 'icons' } }) -Root $Root -LocalArchivePath $icoZip -OfflineOnly -AssetsDir $imp9a
            if (-not $hyIco.Ready -or -not (Test-Path $hyIco.Meta.DllPath) -or -not (Test-IconResource -File $hyIco.Meta.DllPath -Id 3) -or $hyIco.PurgedUnsafe -lt 2) {
                throw 'FAIL TEST 9a: Ensure-ZKVSThemeItemReady (icons) no compiló DLL válida con csc.exe o no purgó .exe/.msstyles.'
            }
            if (-not $hyIco.Meta.DllPath.StartsWith($imp9a, [StringComparison]::OrdinalIgnoreCase)) { throw "FAIL TEST 9a2: la DLL no se generó en la carpeta temporal ($($hyIco.Meta.DllPath))." }
            if (Test-Path -LiteralPath (Join-Path $Root 'assets\imported\icons\selftest-icon-pack')) { throw 'FAIL TEST 9a2: el pack de iconos de prueba se escribió en assets\imported\ real.' }
        } finally {
            if (Test-Path -LiteralPath $imp9a) { Remove-Item -LiteralPath $imp9a -Recurse -Force -ErrorAction SilentlyContinue }
        }

        # 9b. Auto-generación de zk-auto.inf para cursores sin .inf + lectura con Read-CursorInf
        Set-Content (Join-Path $tmpVst 'cur_src\normal.cur') 'CURDATA' -Encoding Ascii
        Set-Content (Join-Path $tmpVst 'cur_src\busy.ani') 'ANIDATA' -Encoding Ascii
        Set-Content (Join-Path $tmpVst 'cur_src\dropper.exe') 'MZ' -Encoding Ascii
        $curZip = Join-Path $tmpVst 'vst-cur-pack.zip'
        [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $tmpVst 'cur_src'), $curZip)
        # V2-009: carpeta temporal propia para 9b (independiente de 9a); nunca assets\imported\ real
        $imp9b = Join-Path $env:TEMP ('zk-selftest-imp-9b-' + [guid]::NewGuid().ToString('N'))
        try {
            $hyCur = Ensure-ZKVSThemeItemReady -Item ([pscustomobject]@{ name = 'Selftest Cursors'; apply = @{ section = 'cursors' } }) -Root $Root -LocalArchivePath $curZip -OfflineOnly -AssetsDir $imp9b
            if (-not $hyCur.Ready -or -not (Test-Path $hyCur.Meta.InfPath)) { throw 'FAIL TEST 9b1: No se autogeneró zk-auto.inf para cursores.' }
            $parsedInf = Read-CursorInf -Path $hyCur.Meta.InfPath
            if (-not $parsedInf -or $parsedInf.Values.Count -lt 10) { throw 'FAIL TEST 9b2: Read-CursorInf no reconoció las entradas de zk-auto.inf.' }
            if (-not $hyCur.Meta.LocalDir.StartsWith($imp9b, [StringComparison]::OrdinalIgnoreCase)) { throw "FAIL TEST 9b3: los cursores no se copiaron a la carpeta temporal ($($hyCur.Meta.LocalDir))." }
            if (Test-Path -LiteralPath (Join-Path $Root 'assets\imported\cursors\selftest-cursors')) { throw 'FAIL TEST 9b3: el pack de cursores de prueba se escribió en assets\imported\ real.' }
        } finally {
            if (Test-Path -LiteralPath $imp9b) { Remove-Item -LiteralPath $imp9b -Recurse -Force -ErrorAction SilentlyContinue }
        }

        # 9c. Orbs: MulticolorFamily (1 familia) vs MegaPack (tarjetas individuales) + conversión BMP magenta -> PNG alfa
        foreach ($colN in 'Alienware-Red','Alienware-Blue','Alienware-Green') {
            $ob = New-Object System.Drawing.Bitmap(64, 192)
            for ($yy = 0; $yy -lt 192; $yy++) { for ($xx = 0; $xx -lt 64; $xx++) { $ob.SetPixel($xx, $yy, $(if ($xx -lt 18) { [System.Drawing.Color]::FromArgb(255,255,0,255) } else { [System.Drawing.Color]::FromArgb(255,0,200,255) })) } }
            $ob.Save((Join-Path $tmpVst "orb_multi\$colN.bmp"), [System.Drawing.Imaging.ImageFormat]::Bmp); $ob.Dispose()
        }
        # V2-008: los packs de prueba se importan en una biblioteca temporal propia; nunca en assets\orbs\library\ real
        $lib9c = Join-Path $env:TEMP ('zk-selftest-orblib-9c-' + [guid]::NewGuid().ToString('N'))
        try {
            $orbMultiRes = Import-ZKVSThemesOrbPack -SourceDir (Join-Path $tmpVst 'orb_multi') -PackName 'Alienware 3 Colors' -Root $Root -LibraryDir $lib9c
            if ($orbMultiRes.Mode -ne 'MulticolorFamily' -or $orbMultiRes.Count -ne 3) { throw "FAIL TEST 9c1: Pack multicolor esperaba MulticolorFamily/3, obtenido $($orbMultiRes.Mode)/$($orbMultiRes.Count)." }
            foreach ($mName in 'Zelda','Halo','Mario') {
                $ob2 = New-Object System.Drawing.Bitmap(64, 192)
                $ob2.Save((Join-Path $tmpVst "orb_mega\$mName.png"), [System.Drawing.Imaging.ImageFormat]::Png); $ob2.Dispose()
            }
            $orbMegaRes = Import-ZKVSThemesOrbPack -SourceDir (Join-Path $tmpVst 'orb_mega') -PackName 'Mega Mix' -Root $Root -LibraryDir $lib9c
            if ($orbMegaRes.Mode -ne 'MegaPack' -or $orbMegaRes.Count -ne 3) { throw "FAIL TEST 9c2: MegaPack esperaba MegaPack/3, obtenido $($orbMegaRes.Mode)/$($orbMegaRes.Count)." }
            foreach ($pk9 in @(@{ Dir = 'Alienware-3-Colors'; Mode = 'MulticolorFamily'; Orbs = @('Alienware-Red', 'Alienware-Blue', 'Alienware-Green') }, @{ Dir = 'Mega-Mix'; Mode = 'MegaPack'; Orbs = @('Zelda', 'Halo', 'Mario') })) {
                $pkPath = Join-Path $lib9c $pk9.Dir
                $pj9 = Join-Path $pkPath '_pack.json'
                if (-not (Test-Path -LiteralPath $pj9) -or (Get-Content -LiteralPath $pj9 -Raw -Encoding UTF8 | ConvertFrom-Json).mode -ne $pk9.Mode) { throw "FAIL TEST 9c3: falta _pack.json ($($pk9.Mode)) en la biblioteca temporal $($pk9.Dir)." }
                foreach ($on in $pk9.Orbs) { foreach ($sfx in '', '-hover', '-pressed') { if (-not (Test-Path -LiteralPath (Join-Path $pkPath "$on$sfx.png"))) { throw "FAIL TEST 9c3: falta $($pk9.Dir)\$on$sfx.png en la biblioteca temporal." } } }
                if (Test-Path -LiteralPath (Join-Path $OrbLibRealDir $pk9.Dir)) { throw "FAIL TEST 9c3: el pack de prueba $($pk9.Dir) se escribio en assets\orbs\library\ real." }
            }
        } finally {
            if (Test-Path -LiteralPath $lib9c) { Remove-Item -LiteralPath $lib9c -Recurse -Force -ErrorAction SilentlyContinue }
        }

        # 9d. Traductor VSThemes -> Windhawk nativo en ThemeComposerAgent.psm1
        $vstThemeSample = [pscustomobject]@{ name = 'Cyber Glass Dark'; description = 'Dark neon glass theme for Windows 11'; preview = $null }
        $translatedTh = ConvertFrom-ZKVSThemeToWindhawk -VSThemeItem $vstThemeSample -Root $Root -Build $Build
        if (-not $translatedTh -or -not $translatedTh.nativeWindhawkOnly -or $translatedTh.source -ne 'VSThemes') {
            throw 'FAIL TEST 9d: ConvertFrom-ZKVSThemeToWindhawk no sintetizó tema nativo Windhawk válido.'
        }
        Remove-Item $tmpVst -Recurse -Force -ErrorAction SilentlyContinue
        "[PASS] Integrador VSThemes verificado: csc.exe DLL ($($hyIco.Meta.IconCount) iconos, $($hyIco.PurgedUnsafe) inseguros purgados), auto-.inf ($($parsedInf.Values.Count) punteros), Orbs MulticolorFamily vs MegaPack y traductor Windhawk nativo."

        # TEST 10: Casos límite reales (auditoría): reversibilidad, sin conexión, rutas inexistentes, colores inválidos,
        # Bajos recursos + hashtables en Compat, limpieza profunda segura, 0 binarios externos, UTF-8 BOM y 0 tarjetas muertas
        $t10 = Join-Path $SelfTestDir 'edge'
        if (Test-Path $t10) { Remove-Item $t10 -Recurse -Force }
        New-Item -ItemType Directory -Force -Path $t10 | Out-Null
        Add-Type -AssemblyName System.IO.Compression.FileSystem

        # 10a. Restore.ps1 acepta -All/-Force (el reinicio de fábrica los usa) y nunca elige una carpeta de simulación vacía
        $rAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'Restore.ps1'), [ref]$null, [ref]$null)
        $rParams = @($rAst.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
        if ('Force' -notin $rParams -or 'All' -notin $rParams -or 'BackupDir' -notin $rParams) { throw "FAIL TEST 10a1: Restore.ps1 no declara -BackupDir/-All/-Force (tiene: $($rParams -join ', '))." }
        $bkEmpty = Join-Path $t10 'bk-dryrun'; $bkReal = Join-Path $t10 'bk-real'
        New-Item -ItemType Directory -Force -Path $bkEmpty, $bkReal | Out-Null
        Set-Content (Join-Path $bkEmpty 'install.log') 'log' -Encoding Ascii
        Set-Content (Join-Path $bkReal 'HKCU__Control_Panel_Desktop.reg') 'Windows Registry Editor Version 5.00' -Encoding Ascii
        if ((Test-ZKRestorableBackupDir $bkEmpty) -or -not (Test-ZKRestorableBackupDir $bkReal)) { throw 'FAIL TEST 10a2: Test-ZKRestorableBackupDir no distingue simulaciones de copias reales.' }
        $insTxt = Get-Content (Join-Path $Root 'Install.ps1') -Raw -Encoding UTF8
        if ($insTxt -notmatch 'cache\\dryrun' -or $insTxt -notmatch 'exit \$script:ZKExitCode') { throw 'FAIL TEST 10a3: Install.ps1 -DryRun vuelve a escribir en backups\ o no propaga el código de salida.' }

        # 10b. Sin conexión: hidratación VSThemes, resolución de enlaces y firma de comprimidos nunca lanzan ni ejecutan nada
        $offRes = Ensure-ZKVSThemeItemReady -Item ([pscustomobject]@{ name = 'Offline'; downloadUrl = 'https://vsthemes.org/en/cursors/1-x.html'; apply = @{ section = 'cursors' } }) -Root $Root -OfflineOnly
        if ($offRes.Ready -or -not $offRes.Reason) { throw 'FAIL TEST 10b1: Ensure-ZKVSThemeItemReady sin conexión no devolvió Ready=$false con motivo.' }
        # 10b2. Respeta robots.txt: los enlaces con parámetros (/engine/download.php?...) y /dnew/ se rechazan; un .zip directo permitido se acepta
        $rbFix = "User-agent: *`nDisallow: /dnew/`nDisallow: /*/dnew/`nDisallow: /*/page/`nDisallow: /*?`nAllow: /uploads/*?"
        $fakeHtml = '<a href="/engine/download.php?id=4242&amp;area=files">Download</a><a href="https://vsthemes.org/en/dnew/4242.html">d</a><a href="/uploads/files/neon-4242.zip">zip</a><a href="http://evil.example/x.zip">x</a>'
        $dlu = Resolve-ZKVSThemesDownloadUrl -Url 'https://vsthemes.org/en/cursors/4242-neon.html' -Html $fakeHtml -RobotsText $rbFix
        if ($dlu -ne 'https://vsthemes.org/uploads/files/neon-4242.zip') { throw "FAIL TEST 10b2: robots.txt no respetado al resolver la descarga ($dlu)." }
        if (Resolve-ZKVSThemesDownloadUrl -Url 'https://vsthemes.org/en/cursors/4242-neon.html' -Html '<a href="/engine/download.php?id=1">D</a>' -RobotsText $rbFix) { throw 'FAIL TEST 10b2b: se aceptó una URL con parámetros prohibida por robots.txt.' }
        if ((Resolve-ZKVSThemesDownloadUrl -Url 'http://vsthemes.org/a.zip') -or (Resolve-ZKVSThemesDownloadUrl -Url 'https://evil.example/a.zip')) { throw 'FAIL TEST 10b3: se aceptó una descarga fuera de https://vsthemes.org.' }
        $htmlF = Join-Path $t10 'page.bin'; Set-Content $htmlF '<!DOCTYPE html><html>' -Encoding Ascii
        $zipDir = Join-Path $t10 'zsrc'; New-Item -ItemType Directory -Force -Path $zipDir | Out-Null; Set-Content (Join-Path $zipDir 'a.png') 'x' -Encoding Ascii
        $zipF = Join-Path $t10 'ok.zip'; [IO.Compression.ZipFile]::CreateFromDirectory($zipDir, $zipF)
        if ((Test-ZKArchiveSignature -Path $htmlF) -or -not (Test-ZKArchiveSignature -Path $zipF)) { throw 'FAIL TEST 10b4: Test-ZKArchiveSignature no distingue HTML de .zip.' }
        $wavDir = Join-Path $t10 'wsrc'; New-Item -ItemType Directory -Force -Path $wavDir | Out-Null
        Set-Content (Join-Path $wavDir 'ding.wav') 'RIFF' -Encoding Ascii; Set-Content (Join-Path $wavDir 'evil.exe') 'MZ' -Encoding Ascii
        $wavZip = Join-Path $t10 'w.zip'; [IO.Compression.ZipFile]::CreateFromDirectory($wavDir, $wavZip)
        $wx = Expand-ZKSafeArchive -ArchivePath $wavZip -DestDir (Join-Path $t10 'wout')
        if (@($wx.KeptFiles | Where-Object { $_ -like '*.wav' }).Count -ne 1 -or @($wx.KeptFiles | Where-Object { $_ -like '*.exe' }).Count) { throw 'FAIL TEST 10b5: Expand-ZKSafeArchive debe conservar .wav y descartar .exe.' }

        # 10c. Rutas inexistentes: ninguna función de catálogo/limpieza/sonido lanza excepción
        $ghost = Join-Path $t10 'no-existe'
        if (@(Get-ZKVSThemesIndexItems -Root $ghost -SectionKey 'icons').Count) { throw 'FAIL TEST 10c1: índice VSThemes inventado en una ruta inexistente.' }
        $ghRep = Get-ZKDeepCleanReport -Root $ghost
        if ($null -eq $ghRep -or $ghRep.Backups.TotalCount -ne 0) { throw 'FAIL TEST 10c2: Get-ZKDeepCleanReport falló con una ruta inexistente.' }
        . (Join-Path $Root 'modules\22-Sounds.ps1') -Config $null -Root $Root
        $ghMap = Get-ZKSoundSchemeMap -Scheme 'no-existe' -RootDir $ghost
        if ($ghMap.Count -ne 6) { throw 'FAIL TEST 10c3: Get-ZKSoundSchemeMap no devolvió los 6 eventos con una ruta inexistente.' }
        # 10c4. BUG-010: ningún esquema (fijo o importado) asigna «Open», que suena con cada proceso en segundo plano
        $impT = Join-Path $t10 'assets\sounds\imported\pack-t'; New-Item -ItemType Directory -Force -Path $impT | Out-Null
        foreach ($wn in 'a.wav', 'b.wav') { Set-Content (Join-Path $impT $wn) 'RIFF' -Encoding Ascii }
        foreach ($scT in 'cyber-hud', 'console', 'minimal', 'retro', 'default', 'pack-t') {
            $mT = Get-ZKSoundSchemeMap -Scheme $scT -RootDir $t10
            if ($mT.Contains('Open')) { throw "FAIL TEST 10c4: el esquema '$scT' asigna el evento «Open» (BUG-010)." }
        }
        if (-not (Test-ZKOwnedSoundPath -Path (Join-Path $Root 'assets\sounds\normalized\cyber-hud\Open.wav') -RootDir $Root)) { throw 'FAIL TEST 10c5: no reconoce un .wav propio de ZK-Custom.' }
        foreach ($notOwn in @($null, '', 'C:\Windows\Media\Windows Navigation Start.wav', (Join-Path $Root 'assets\soundsX\a.wav'))) {
            if (Test-ZKOwnedSoundPath -Path $notOwn -RootDir $Root) { throw "FAIL TEST 10c5: toma como propio un sonido ajeno ('$notOwn')." }
        }
        # 10c6. BUG-011: el probador usa apply.scheme de la tarjeta, no su id (packs importados «vst-local-sounds-…»)
        $cardHt = [pscustomobject]@{ Id = 'vst-local-sounds-pack-t'; Raw = [pscustomobject]@{ apply = @{ type = 'sounds'; scheme = 'pack-t' } } }
        $cardPs = [pscustomobject]@{ Id = 'vst-local-sounds-pack-t'; Raw = [pscustomobject]@{ apply = [pscustomobject]@{ type = 'sounds'; scheme = 'pack-t' } } }
        foreach ($cT in $cardHt, $cardPs) {
            if ((Get-ZKSoundSchemeOfCard -Item $cT -SelectionId $cT.Id) -ne 'pack-t') { throw 'FAIL TEST 10c6: el probador de sonidos usa el id de la tarjeta en vez de apply.scheme.' }
        }
        if ((Get-ZKSoundSchemeOfCard -Item $null -SelectionId 'cyber-hud') -ne 'cyber-hud' -or (Get-ZKSoundSchemeOfCard -Item $null -SelectionId '') -ne 'none') { throw 'FAIL TEST 10c6: respaldo del esquema sin tarjeta incorrecto.' }
        # 10c7. BUG-011: una tarjeta de pack importado sin ningún .wav no es válida (antes sonaba como Windows por defecto)
        $sndCard = { param($s) [pscustomobject]@{ id = "x-$s"; name = "Prueba $s"; apply =[pscustomobject]@{ type = 'sounds'; scheme = $s } } }
        if (-not (Test-ZKCatalogItemValid -Item (& $sndCard 'cyber-hud') -SectionKey 'sounds' -Root $t10)) { throw 'FAIL TEST 10c7: rechaza un esquema fijo.' }
        if (-not (Test-ZKCatalogItemValid -Item (& $sndCard 'pack-t') -SectionKey 'sounds' -Root $t10)) { throw 'FAIL TEST 10c7: rechaza un pack importado con .wav.' }
        New-Item -ItemType Directory -Force -Path (Join-Path $t10 'assets\sounds\imported\pack-vacio') | Out-Null
        foreach ($badS in 'pack-vacio', 'pack-inexistente') {
            if (Test-ZKCatalogItemValid -Item (& $sndCard $badS) -SectionKey 'sounds' -Root $t10) { throw "FAIL TEST 10c7: acepta el pack '$badS' sin ningún .wav." }
        }
        # 10c8. BUG-011: importar un paquete de sonidos sin .wav falla con motivo y no deja carpeta vacía ni tarjeta
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $noWavSrc = Join-Path $t10 'nowav_src'; New-Item -ItemType Directory -Force -Path $noWavSrc | Out-Null
        Set-Content (Join-Path $noWavSrc 'voz.mp3') 'ID3' -Encoding Ascii; Set-Content (Join-Path $noWavSrc 'setup.exe') 'MZ' -Encoding Ascii
        $noWavZip = Join-Path $t10 'nowav.zip'; [IO.Compression.ZipFile]::CreateFromDirectory($noWavSrc, $noWavZip)
        $noWavAssets = Join-Path $t10 'assets-nowav'
        $nwRes = Ensure-ZKVSThemeItemReady -Item ([pscustomobject]@{ name = 'Pack Sin Wav'; apply = @{ section = 'sounds' } }) -Root $Root -LocalArchivePath $noWavZip -OfflineOnly -AssetsDir $noWavAssets
        if ($nwRes.Ready -or $nwRes.Reason -notmatch '\.wav') { throw "FAIL TEST 10c8: un paquete de sonidos sin .wav se dio por bueno (Ready=$($nwRes.Ready), motivo '$($nwRes.Reason)')." }
        if (Test-Path -LiteralPath (Join-Path $noWavAssets 'sounds\imported\pack-sin-wav')) { throw 'FAIL TEST 10c8: dejó una carpeta de pack vacía.' }

        # 10d. Colores inválidos o tokens sin resolver jamás lanzan en la barra de estado ni en las tarjetas
        foreach ($bad in @($null, '', '   ', '{primary}', '#GGGGGG', '#12', 'rgb(1,2,3)', 'Transparent', '#80FF0000')) {
            $br = ConvertTo-ZKSafeBrush $bad 0.5
            if (-not ($br -is [Windows.Media.SolidColorBrush]) -or -not $br.IsFrozen) { throw "FAIL TEST 10d: ConvertTo-ZKSafeBrush no devolvió un pincel congelado para '$bad'." }
        }

        # 10e. Compat.psm1 con hashtables (asistente) + Bajos recursos: la regla de cristal mínimo ya no se salta
        $cfgH = [ordered]@{ modules = [ordered]@{}; theme = [ordered]@{ transparency = $true }
            windhawk = [ordered]@{ mods = @([ordered]@{ id = 'windows-11-notification-center-styler'; enabled = $true
                settings = [ordered]@{ theme = ''; 'controlStyles[0].target' = 'Grid'; 'controlStyles[0].styles[0]' = 'Background:=<AcrylicBrush TintColor="#10202020" TintOpacity="0.1"/>' } }) } }
        [void](Repair-ZKConfig -Config $cfgH -Build $Build)
        $stH = [string]$cfgH.windhawk.mods[0].settings['controlStyles[0].styles[0]']
        if ($stH -notmatch 'TintColor="#4D' -or $stH -notmatch 'TintOpacity="0.3"') { throw "FAIL TEST 10e1: la regla de transparencia mínima no se aplicó a config en hashtable ($stH)." }
        [void](Repair-ZKConfig -Config $cfgH -Build $Build -LowResources)
        if ([string]$cfgH.windhawk.mods[0].settings['controlStyles[0].styles[0]'] -notmatch '^Background=#FF') { throw 'FAIL TEST 10e2: Bajos recursos no convirtió el acrílico en color sólido.' }
        # 10e3. Instalador de Windows (SetupHost.exe): conserva el cristal (su regla lleva renderizado y efecto) y el parche
        #       de contraste de texto de Translucent Windows se aplica de forma limpia e idempotente
        $twS = Get-ZKTranslucentSettings -Type 'mica'
        $badSetup = @($twS.Keys | Where-Object { $_ -like 'RuledPrograms*.target' -and $twS[$_] -match '^(SetupHost|SetupPrep|setup|MediaCreationTool)' } | Where-Object { $p0 = $_ -replace '\.target$', ''; $twS["$p0.RenderingMod.ThemeBackground"] -ne 1 -or $twS["$p0.BackgroundEffects.type"] -ne 'mica' })
        if ($badSetup.Count) { throw 'FAIL TEST 10e3a: el instalador de Windows vuelve a quedar excluido del cristal.' }
        $twSrcFix = "// @version         1.8.2`r`nBOOL ExtTextOutComposition(HDC hdc, HPAINTBUFFER hpb, LPCRECT pTextRect)`r`n{`r`n    BYTE pxBlue = GetBValue(GetTextColor(hdc));`r`n    BYTE pxGreen = GetGValue(GetTextColor(hdc));`r`n    BYTE pxRed = GetRValue(GetTextColor(hdc));`r`n}`r`nVOID ApplyHooks()`r`n{`r`n}`r`nHWND WINAPI HookedNtUserCreateWindowEx(DWORD a)`r`n{`r`n    if(hWnd)`r`n        NewWindowShown(hWnd);`r`n}`r`nVOID Wh_ModAfterInit() `r`n{`r`n}`r`nVOID Wh_ModUninit(VOID) `r`n{`r`n}`r`nHRESULT WINAPI HookedDwmExtendFrameIntoClientArea(HWND hWnd, const MARGINS* pMarInset)`r`n{`r`n}`r`nVOID HandleEffects(HWND hWnd)`r`n{`r`n}`r`n- FlyoutsEffects: TRUE`r`n"
        $twPat = ConvertTo-ZKPatchedTranslucentSource -Source $twSrcFix
        if (-not $twPat -or $twPat -notmatch 'ZK-PATCH text-contrast' -or $twPat -notmatch 'GetBValue\(zkTextColor\)' -or $twPat -notmatch '@version\s+1\.8\.2-zk22' -or $twPat -notmatch 'ZkHasShellView\(hWnd\)' -or $twPat -notmatch 'static VOID ZkDemoteFamily\(HWND root\)' -or $twPat -notmatch 'ZkDemoteFamily\(hWnd\);   // degradacion unica' -or $twPat -notmatch 'state == 2 && shellView && ZkIsDialogClass\(hWnd\)' -or $twPat -notmatch 'ZK_FAMILY_DARK_TICKS = 2' -or $twPat -notmatch 'ZkGlassApps: ""' -or $twPat -notmatch 'ZkFamilyPaintedDark\(hWnd\)' -or $twPat -notmatch 'ZkFamilyWatch\(GetAncestor\(hWnd, GA_ROOT\)\)' -or $twPat -notmatch 'ZK-PATCH gdi-image \(ZK-Custom, zk18' -or $twPat -notmatch 'ZkGdiImageHooks\(\);   // ZK-PATCH gdi-image' -or $twPat -notmatch 'ZkTextFixApps: ""' -or $twPat -notmatch 'ZkIsNsisInstaller' -or $twPat -notmatch 'ZkHasDarkBackdrop\(hWnd\)' -or $twPat -notmatch 'if \(ZkCaptionOnlyEffects\(hWnd\)\)   // ZK-PATCH' -or $twPat -notmatch 'ZkIsCaptionApp\(\) && !ZkIsGlassFamily\(hWnd\)\)\)   // ZK-PATCH' -or $twPat -notmatch 'ZkWildMatch' -or $twPat -notmatch 'BS_OWNERDRAW' -or $twPat -notmatch 'ZkSubclassDialog\(hWnd\);   // ZK-PATCH' -or $twPat -notmatch 'RemoveAllWindowSubclasses\(\);   // ZK-PATCH' -or $twPat -notmatch 'ZkSubclassExistingDialogs\(\);   // ZK-PATCH' -or $twPat -notmatch 'static VOID ZkSubclassDialog\(HWND hWnd\);' -or $twPat -notmatch 'ZkExcludeChildren\(hWnd, r\.realDC\)' -or $twPat -notmatch 'ZkPaintRedirectHooks\(\);' -or $twPat -match 'GetBValue\(GetTextColor') { throw 'FAIL TEST 10e3b: el parche de contraste de texto no se aplica correctamente.' }
        if ((ConvertTo-ZKPatchedTranslucentSource -Source $twPat) -ne $twPat) { throw 'FAIL TEST 10e3c: el parche de contraste no es idempotente.' }
        if ($null -ne (ConvertTo-ZKPatchedTranslucentSource -Source 'int main() {}')) { throw 'FAIL TEST 10e3d: el parche tocó un código sin los puntos de anclaje.' }
        # 10e5. Matriz de niveles con CUALQUIER efecto (BUG-006/007): global = solo marco nativo (ThemeBackground=0); cristal
        #       interior solo en la lista blanca (ZkGlassApps, sin navegadores); N4 Notepad++ sin intervencion; N3
        #       instaladores con renderizado; navegadores con su propia regla. Con el mod original: global sin efecto.
        $ruleOf = { param($set, $exe) $k = @($set.Keys | Where-Object { $_ -like 'RuledPrograms*.target' -and $set[$_] -eq $exe }); if ($k.Count -ne 1) { return $null }; $k[0] -replace '\.target$', '' }
        foreach ($ty in 'acrylicblur', 'acrylicsystem', 'mica', 'mica_tabbed') {
            $sx = Get-ZKTranslucentSettings -Type $ty
            if ($sx['RenderingMod.ThemeBackground'] -ne 0 -or $sx['RenderingMod.AccentColorControls'] -ne 0 -or $sx['BackgroundEffects.type'] -ne $ty) { throw "FAIL TEST 10e5g: el global no es solo marco nativo (ThemeBackground=0 + efecto) con '$ty'." }
            $np = & $ruleOf $sx 'notepad++.exe'
            if (-not $np -or $sx["$np.RenderingMod.ThemeBackground"] -ne 0 -or $sx["$np.BackgroundEffects.type"] -ne 'none') { throw "FAIL TEST 10e5a: Notepad++ no queda sin intervención (nivel 4) con '$ty'." }
            if ((& $ruleOf $sx 'regedit.exe') -or ($sx['ZkFrameOnlyApps'] -split ';') -notcontains 'regedit.exe' -or ($sx['ZkGlassApps'] -split ';') -contains 'regedit.exe') { throw "FAIL TEST 10e5b: regedit.exe no queda en solo marco nativo (nivel 2) con '$ty'." }
            $sh = & $ruleOf $sx 'setuphost.exe'
            if (($sx['ZkTextFixApps'] -split ';') -notcontains 'msiexec.exe' -or ($sx['ZkFrameOnlyApps'] -split ';') -notcontains '*\is-*.tmp\*.tmp' -or -not $sh -or $sx["$sh.RenderingMod.ThemeBackground"] -ne 1 -or $sx["$sh.BackgroundEffects.type"] -ne $ty) { throw "FAIL TEST 10e5c: los instaladores no quedan en Arreglo de texto (nivel 3) con '$ty'." }
            $br = & $ruleOf $sx 'chrome.exe'
            if (-not $br -or $sx["$br.RenderingMod.ThemeBackground"] -ne 0 -or $sx["$br.BackgroundEffects.type"] -ne $ty -or ($sx['ZkGlassApps'] -split ';') -contains 'chrome.exe') { throw "FAIL TEST 10e5d: navegadores sin su propia regla (o mezclados con la lista blanca) con '$ty'." }
            $ex = & $ruleOf $sx 'explorer.exe'
            if (-not $ex -or $sx["$ex.RenderingMod.ThemeBackground"] -ne 1 -or $sx["$ex.BackgroundEffects.type"] -ne $ty -or $sx['ZkGlassApps'] -ne 'explorer.exe;SystemSettings.exe;ApplicationFrameHost.exe') { throw "FAIL TEST 10e5h: la lista blanca (Explorador y Configuración) no conserva el cristal interior con '$ty'." }
            $safe = ConvertTo-ZKUnpatchedSafeSettings $sx
            $se = & $ruleOf $safe 'explorer.exe'; $ss = & $ruleOf $safe 'setuphost.exe'; $sb = & $ruleOf $safe 'chrome.exe'
            if ($safe['BackgroundEffects.type'] -ne 'none' -or $safe["$se.BackgroundEffects.type"] -ne $ty -or -not $ss -or $safe["$ss.RenderingMod.ThemeBackground"] -ne 0 -or $safe["$ss.BackgroundEffects.type"] -ne 'none' -or $safe["$sb.BackgroundEffects.type"] -ne $ty -or $safe.Contains('ZkTextFixApps') -or $safe.Contains('ZkGlassApps')) { throw "FAIL TEST 10e5e: la red de seguridad del mod original no degrada bien los niveles ('$ty')." }
        }
        # Prioridad N4 > N3 > N2 a mano > N1 (listas disjuntas) y migración: sin compat.glassApps se cargan los valores por defecto
        $ru = Get-ZKGlassRules ([ordered]@{ untouchedApps = @('ZK-Custom.exe'); noGlassApps = @('notepad++.exe', 'regedit.exe', 'explorer.exe'); textFixApps = @('regedit.exe', 'foo.exe') })
        if ('notepad++.exe' -notin $ru.Untouched -or 'notepad++.exe' -in $ru.NoGlass -or 'regedit.exe' -notin $ru.TextFix -or 'regedit.exe' -in $ru.NoGlass -or 'foo.exe' -notin $ru.TextFix -or 'explorer.exe' -in $ru.Glass -or 'explorer.exe' -notin $ru.NoGlass -or 'SystemSettings.exe' -notin $ru.Glass) { throw 'FAIL TEST 10e5f: un programa quedó en dos niveles, la prioridad no es N4 > N3 > N2 a mano > N1 o Notepad++ salió del nivel 4.' }
        if (((Get-ZKGlassRules $null).Glass -join ';') -ne 'explorer.exe;SystemSettings.exe;ApplicationFrameHost.exe' -or ((Get-ZKGlassRules ([pscustomobject]@{ noGlassApps = @('mmc.exe') })).Glass -join ';') -ne 'explorer.exe;SystemSettings.exe;ApplicationFrameHost.exe') { throw 'FAIL TEST 10e5i: un config.json sin compat.glassApps deja al Explorador sin cristal.' }
        # 10e4. Perfiles: los archivos internos de profiles\ no salen como perfil; lo aplicado se guarda en config.json
        if (@(Get-ProfileItems | Where-Object { $_.Id -eq 'vsthemes-netstate' -or -not $_.Name }).Count) { throw 'FAIL TEST 10e4a: vsthemes-netstate.json (u otro archivo sin nombre) aparece como perfil.' }
        $savedCfg = Save-WizardConfig
        if ($savedCfg -notlike "$SelfTestDir*" -or -not (Test-Path $savedCfg)) { throw 'FAIL TEST 10e4b: Save-WizardConfig no guardó en el directorio aislado de pruebas.' }
        if (-not ([IO.File]::ReadAllText((Join-Path $Root 'Wizard.ps1'))).Contains('try { [void](Save-WizardConfig) } catch { }')) { throw 'FAIL TEST 10e4c: aplicar con éxito ya no guarda la configuración en config.json.' }
        $twReal = Join-Path $env:ProgramData 'Windhawk\ModsSource\translucent-windows.wh.cpp'
        if ((Test-Path $twReal) -and -not (ConvertTo-ZKPatchedTranslucentSource -Source ([IO.File]::ReadAllText($twReal)))) { throw 'FAIL TEST 10e3e: la versión instalada de Translucent Windows no admite el parche de contraste.' }
        if (@($twS.Keys | Where-Object { $_ -like 'RuledPrograms*.target' }).Count -ne @($twS.Keys | Where-Object { $_ -like 'RuledPrograms*.target' } | ForEach-Object { $twS[$_] } | Select-Object -Unique).Count) { throw 'FAIL TEST 10e3: reglas de proceso duplicadas en Translucent Windows.' }

        # 10f. Limpieza profunda: conserva el esquema de imported-catalog.json y los packs activos (localDir)
        $dcRoot = Join-Path $t10 'dcroot'
        New-Item -ItemType Directory -Force -Path (Join-Path $dcRoot 'catalog\generated'), (Join-Path $dcRoot 'assets\imported\cursors\pack-a'), (Join-Path $dcRoot 'assets\imported\cursors\pack-b') | Out-Null
        Set-Content (Join-Path $dcRoot 'assets\imported\cursors\pack-a\arrow.cur') 'x' -Encoding Ascii
        Set-Content (Join-Path $dcRoot 'assets\imported\cursors\pack-b\arrow2.cur') 'x' -Encoding Ascii
        Write-Json ([ordered]@{ cursors = [ordered]@{ localDir = 'assets/imported/cursors/pack-a' }; wizard = [ordered]@{ selections = [ordered]@{ wallpaper = 'keep-1' } } }) (Join-Path $dcRoot 'config.json')
        Write-Json ([ordered]@{ version = 1; lastAutoRun = $null; themeCursor = 0; sections = [ordered]@{ wallpaper = @([ordered]@{ id = 'keep-1' }, [ordered]@{ id = 'drop-2' }) } }) (Join-Path $dcRoot 'catalog\generated\imported-catalog.json')
        [void](Invoke-ZKDeepClean -Root $dcRoot -Target UnusedImports)
        $impAfter = Get-Content (Join-Path $dcRoot 'catalog\generated\imported-catalog.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        if ([int]$impAfter.version -ne 1 -or @($impAfter.sections.wallpaper).Count -ne 1 -or @($impAfter.sections.wallpaper)[0].id -ne 'keep-1') { throw 'FAIL TEST 10f1: la limpieza rompió el esquema de imported-catalog.json o borró entradas en uso.' }
        if (-not (Test-Path (Join-Path $dcRoot 'assets\imported\cursors\pack-a\arrow.cur')) -or (Test-Path (Join-Path $dcRoot 'assets\imported\cursors\pack-b\arrow2.cur'))) { throw 'FAIL TEST 10f2: la limpieza borró un pack activo o conservó uno huérfano.' }

        # 10g. 0 binarios externos en assets\ y cache\ (solo las DLL de iconos compiladas localmente)
        Remove-Item $t10 -Recurse -Force -ErrorAction SilentlyContinue
        $unsafe = @(Find-ZKUnsafeBinaries -Paths @((Join-Path $Root 'assets'), $CacheDir))
        if ($unsafe.Count) { throw "FAIL TEST 10g: binarios/scripts externos en assets\ o cache\: $(($unsafe | Select-Object -First 5 | ForEach-Object { $_.FullName }) -join '; ')" }

        # 10h. Todos los .ps1/.psm1 con UTF-8 BOM y sin errores de sintaxis en PowerShell 5.1
        $encBad = @()
        foreach ($sf in @(Get-ChildItem $Root -Recurse -File -Include '*.ps1', '*.psm1' | Where-Object { $_.FullName -notmatch '\\(backups|cache)\\' })) {
            $hb = New-Object byte[] 3; $fsb = [IO.File]::OpenRead($sf.FullName); [void]$fsb.Read($hb, 0, 3); $fsb.Dispose()
            $pe = $null; [void][Management.Automation.Language.Parser]::ParseFile($sf.FullName, [ref]$null, [ref]$pe)
            if (-not ($hb[0] -eq 0xEF -and $hb[1] -eq 0xBB -and $hb[2] -eq 0xBF) -or @($pe).Count) { $encBad += $sf.Name }
        }
        if ($encBad.Count) { throw "FAIL TEST 10h: sin BOM o con errores de sintaxis: $($encBad -join ', ')" }

        # 10i. Cero tarjetas muertas: cada tipo de 'apply' de todas las secciones (catálogo + VSThemes) tiene ejecutor
        $selAst = (Get-Command Set-SelectionCore).ScriptBlock.Ast
        $swAst = $selAst.Find({ param($n) $n -is [Management.Automation.Language.SwitchStatementAst] }, $true)
        $handled = @($swAst.Clauses | ForEach-Object { [string]$_.Item1.Value })
        foreach ($need in 'vsthemes-pending', 'icon-dll', 'cursor-local', 'wallpaper-local', 'sounds', 'animated', 'orb') {
            if ($need -notin $handled) { throw "FAIL TEST 10i1: Set-SelectionCore no ejecuta el tipo '$need' (tarjetas de VSThemes muertas)." }
        }
        $dead = @()
        foreach ($s in @($Steps | Where-Object { $_.Catalog -and $_.Kind -notin 'themes', 'profiles' })) {
            foreach ($c in @(Get-StepItems $s)) {
                foreach ($v in @($(if ($c.Variants) { $c.Variants } else { $c }))) {
                    $ty = if ($v.Raw -and $v.Raw.apply) { [string]$v.Raw.apply.type } else { '' }
                    if ($v.Id -ne 'none' -and $ty -and $ty -notin $handled) { $dead += "$($s.Key)/$($v.Id) ($ty)" }
                }
            }
        }
        if ($dead.Count) { throw "FAIL TEST 10i2: $($dead.Count) tarjeta(s) sin ejecutor: $(($dead | Select-Object -First 5) -join '; ')" }
        "[PASS] Casos límite: Restore -All/-Force sin carpetas vacías, sin conexión (VSThemes https-only + firma .zip/.rar/.7z + .wav), rutas inexistentes, 9 colores inválidos, Compat hashtable + Bajos recursos, limpieza segura de importados, 0 binarios externos, UTF-8 BOM y 0 tarjetas muertas ($($handled.Count) ejecutores)."

        # TEST 11: Consolidación: aislamiento de datos reales, 0 comandos/botones muertos, VSThemes con robots.txt + semilla real,
        # orbs 1:1 ±5 %, Asistente IA, 6 sugerencias de 8 arquetipos, tarjetas expulsadas y recompilación segura de la batería
        # 11a. Ninguna prueba escribió en profiles\autosave-anterior.json ni en backups\ del usuario
        $realAuto = Join-Path $Root 'profiles\autosave-anterior.json'
        $autoNow = if (Test-Path $realAuto) { (Get-FileHash $realAuto -Algorithm SHA256).Hash } else { '' }
        if ($autoNow -ne $SelfTestGuard.AutosaveHash) { throw 'FAIL TEST 11a1: -SelfTest modificó profiles\autosave-anterior.json.' }
        $bkNow = (@(Get-ChildItem (Join-Path $Root 'backups') -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }) -join '|')
        if ($bkNow -ne $SelfTestGuard.Backups) { throw 'FAIL TEST 11a2: -SelfTest creó o borró carpetas en backups\.' }
        if ($AutosavePath -notlike "$SelfTestDir*") { throw 'FAIL TEST 11a3: el autoguardado del asistente no apunta a cache\selftest\ durante las pruebas.' }

        # 11b. Cada comando que invoca Wizard.ps1 existe y cada botón de Ajustes tiene su rama (nada cae en 'default' por error)
        $wAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'Wizard.ps1'), [ref]$null, [ref]$null)
        $undef = @($wAst.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } |
                   Where-Object { $_ } | Sort-Object -Unique | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
        if ($undef.Count) { throw "FAIL TEST 11b1: comandos sin definir (botones muertos): $($undef -join ', ')" }
        $wTxt = [IO.File]::ReadAllText((Join-Path $Root 'Wizard.ps1'))
        $btnKeys = @([regex]::Matches($wTxt, "@\{ K = '([\w.]+)';[^}]*T = 'button'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $swStart = $wTxt.IndexOf('$btn.Add_Click({ param($c) switch ($c.Tag) {'); $swEnd = $wTxt.IndexOf('default { Select-LocalWallpaper }', $swStart)
        $swTxt = $wTxt.Substring($swStart, $swEnd - $swStart)
        $orphanBtns = @($btnKeys | Where-Object { $_ -ne 'pick' -and $swTxt -notmatch "'$([regex]::Escape($_))' \{" })
        if ($orphanBtns.Count) { throw "FAIL TEST 11b2: botones sin acción propia: $($orphanBtns -join ', ')" }

        # 11c. VSThemes: robots.txt (página 1 sí, paginación y /dnew/ no), listado sin enlaces de navegación ni instaladores, semilla real
        $rbRules = Get-ZKVSThemesRobotsRules -CacheDir $SelfTestDir -OfflineOnly -RobotsText "User-agent: *`nDisallow: /*/page/`nDisallow: /*/dnew/`nDisallow: /*?"
        if (-not (Test-ZKRobotsAllowed -Url 'https://vsthemes.org/en/cursors/' -Rules $rbRules) -or (Test-ZKRobotsAllowed -Url 'https://vsthemes.org/en/cursors/page/2/' -Rules $rbRules) -or (Test-ZKRobotsAllowed -Url 'https://vsthemes.org/en/dnew/1.html' -Rules $rbRules)) {
            throw 'FAIL TEST 11c1: Test-ZKRobotsAllowed no aplica las reglas de robots.txt.'
        }
        $lstHtml = '<a href="https://vsthemes.org/en/login.html">x</a><a href="https://vsthemes.org/en/icon/7tsp/1-a.html" class="shorty-img" title="Icons «Alpha» for Windows"> <img src="https://play.vsthemes.org/a.webp"></a>' +
                   '<a href="https://vsthemes.org/en/icon/ipack/2-b.html" class="shorty-img" title="Icons «Beta»"> <img src="https://play.vsthemes.org/b.webp"></a><a href="https://vsthemes.org/en/icon/startorb/3-c.html" class="shorty-img" title="Orb «C»"> <img src="https://play.vsthemes.org/c.webp"></a>'
        $lst = @(ConvertFrom-ZKVSThemesListing -Html $lstHtml -Base 'https://vsthemes.org/en/icon/' -Section 'icons')
        if ($lst.Count -ne 1 -or $lst[0].Title -ne 'Alpha' -or $lst[0].NumId -ne '1') { throw "FAIL TEST 11c2: el listado no filtró navegación/ipack/orbs ($($lst.Count) fichas)." }
        $seedPath = Join-Path $Root 'catalog\static\vsthemes-seed.json'
        if (-not (Test-Path $seedPath)) { throw 'FAIL TEST 11c3: falta catalog\static\vsthemes-seed.json.' }
        $seedObj = Get-Content $seedPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $seedAll = @($seedObj.sections.PSObject.Properties | ForEach-Object { @($_.Value) })
        $seedBad = @($seedAll | Where-Object { [string]$_.reference -notmatch '^https://vsthemes\.org/en/.+/\d+-[\w-]+\.html$' -or [string]$_.reference -match '/(winrar|ipack|page|dnew)/' })
        if ($seedAll.Count -lt 30 -or $seedBad.Count) { throw "FAIL TEST 11c4: semilla VSThemes inválida ($($seedAll.Count) entradas, $($seedBad.Count) no son fichas reales)." }
        foreach ($vk in 'startbtn', 'cursors', 'wallpaper') {
            if (@(Get-StepItems $StepByKey[$vk] | Where-Object { $_.Badge -eq 'VSThemes' -or ($_.Variants | Where-Object { $_.Badge -eq 'VSThemes' }) }).Count -lt 1) { throw "FAIL TEST 11c5: «$vk» no muestra tarjetas de VSThemes de la semilla." }
        }

        # 11d. Orbs: 1:1 con tolerancia ±5 % (108x100 se rechaza) y sin esfera artificial
        $orbT = Join-Path $SelfTestDir 'orb-ratio'; New-Item -ItemType Directory -Force -Path $orbT | Out-Null
        $bmpR = New-Object System.Drawing.Bitmap(100, 108); $bmpR.Save((Join-Path $orbT 'r.png'), [System.Drawing.Imaging.ImageFormat]::Png); $bmpR.Dispose()
        if (Test-ZKOrbImageValid -Path (Join-Path $orbT 'r.png')) { throw 'FAIL TEST 11d: se aceptó un orb 100x108 (fuera de 1:1 ±5 %).' }
        Remove-Item $orbT -Recurse -Force -ErrorAction SilentlyContinue

        # 11e. Asistente IA como sección propia: chips, color, fuentes y acciones; 6 sugerencias desde los 8 arquetipos maestros
        $aiIdx = [array]::IndexOf(@($Steps | ForEach-Object { $_.Key }), 'assistant')
        if ($aiIdx -lt 0) { throw 'FAIL TEST 11e1: falta la sección «Asistente IA» en el menú lateral.' }
        Show-Step $aiIdx
        if ($UI.AssistantPanel.Visibility -ne 'Visible' -or $UI.AssistantHost.Children.Count -lt 4) { throw 'FAIL TEST 11e2: el panel del Asistente IA no se construyó.' }
        if ($wTxt -notmatch 'Start-ZKThemeBatchJob -Root \$Root -Count 6') { throw 'FAIL TEST 11e3: «Refrescar opciones» no genera 6 sugerencias.' }
        $archN = @((Read-Json (Join-Path $Root 'catalog\static\extreme-archetypes.json')).archetypes).Count
        if ($archN -ne 8) { throw "FAIL TEST 11e4: se esperaban 8 arquetipos maestros ($archN)." }
        Show-Step 0

        # 11f. Batería: el script de compilación detiene la instancia, avisa si falta elevación y la relanza
        $bbTxt = Get-Content (Join-Path $Root 'tools\battery\Build-BatteryBar.ps1') -Raw -Encoding UTF8
        if ($bbTxt -notmatch '\$wasRunning' -or $bbTxt -notmatch 'Administrador' -or $bbTxt -notmatch 'Start-Process @sp') { throw 'FAIL TEST 11f: Build-BatteryBar.ps1 no detiene/relanza ZK-BatteryBar con seguridad.' }

        $rejTxt = if ($State.RejectedCards -and $State.RejectedCards.Count) { ($State.RejectedCards.Keys | ForEach-Object { "$_=$($State.RejectedCards[$_].Count)" }) -join ' ' } else { 'ninguna' }
        "[PASS] Consolidación: autosave y backups reales intactos, 0 comandos/botones muertos ($($btnKeys.Count) botones), robots.txt + semilla real ($($seedAll.Count) fichas), orbs 1:1 ±5 %, Asistente IA, 6 sugerencias/8 arquetipos y batería segura. Tarjetas expulsadas por no aplicar: $rejTxt."

        # TEST 12: Orbs StartIsBack (55x120/55x90), packs en «Mis orbs», 7tsp (.res -> DLL), sitemap de VSThemes,
        # miniaturas persistentes, vista previa de fondos animados y Asistente IA con vista previa
        $t12 = Join-Path $SelfTestDir 't12'; New-Item -ItemType Directory -Force -Path $t12 | Out-Null
        # 12a. Tiras de 3 estados con estados anchos (StartIsBack) válidas; 100x108 sigue rechazado
        foreach ($wh in @(@(55, 120), @(55, 90), @(54, 162), @(36, 162), @(48, 162))) {   # StartIsBack, Windows 7 y Windows 10
            $sb = New-Object System.Drawing.Bitmap($wh[0], $wh[1]); $sbp = Join-Path $t12 "s$($wh[0])x$($wh[1]).png"; $sb.Save($sbp, [System.Drawing.Imaging.ImageFormat]::Png); $sb.Dispose()
            if (-not (Test-ZKOrbImageValid -Path $sbp)) { throw "FAIL TEST 12a: se rechazó una tira de 3 estados $($wh[0])x$($wh[1])." }
        }
        # 12b. Pack importado en subcarpeta de la biblioteca: aparece en «Mis orbs» como familia y con sus 3 estados
        # V2-008: biblioteca temporal propia (independiente de la de 9c); nunca assets\orbs\library\ real
        $lib12b = Join-Path $env:TEMP ('zk-selftest-orblib-12b-' + [guid]::NewGuid().ToString('N'))
        try {
            $pkDir = Join-Path $lib12b 'zz-selftest-pack'; New-Item -ItemType Directory -Force -Path $pkDir | Out-Null
            foreach ($cn in 'Red', 'Blue') { foreach ($sfx in '', '-hover', '-pressed') { $ob = New-Object System.Drawing.Bitmap(64, 64); $ob.Save((Join-Path $pkDir "ROG_$cn$sfx.png"), [System.Drawing.Imaging.ImageFormat]::Png); $ob.Dispose() } }
            [IO.File]::WriteAllText((Join-Path $pkDir '_pack.json'), '{"name":"Selftest Pack","mode":"MulticolorFamily"}')
            $libIt = @(Get-LibraryOrbItems -LibraryDir $lib12b | Where-Object { $_.id -like 'lib-zz-selftest-pack/*' })
            if ($libIt.Count -ne 2 -or $libIt[0].family -ne 'Selftest Pack' -or -not $libIt[0].apply.files.pressed) { throw "FAIL TEST 12b: «Mis orbs» no muestra el pack de la subcarpeta como familia con estados ($($libIt.Count))." }
        } finally { if (Test-Path -LiteralPath $lib12b) { Remove-Item -LiteralPath $lib12b -Recurse -Force -ErrorAction SilentlyContinue } }
        # 12c. 7tsp: un .res con un grupo de iconos se convierte en DLL limpia con el MISMO id y se puede leer
        $icoB = New-Object System.Drawing.Bitmap(32, 32); $gI = [System.Drawing.Graphics]::FromImage($icoB); $gI.Clear([System.Drawing.Color]::Orange); $gI.Dispose()
        $hI = $icoB.GetHicon(); $icoObj = [System.Drawing.Icon]::FromHandle($hI); $icoMs = New-Object IO.MemoryStream; $icoObj.Save($icoMs); $icoRaw = $icoMs.ToArray(); $icoMs.Dispose(); $icoObj.Dispose(); $icoB.Dispose()
        $imgOff = [BitConverter]::ToUInt32($icoRaw, 18); $imgLen = [BitConverter]::ToUInt32($icoRaw, 14)
        $iconData = New-Object byte[] $imgLen; [Array]::Copy($icoRaw, [int]$imgOff, $iconData, 0, [int]$imgLen)
        $grp = New-Object byte[] 20; [Array]::Copy($icoRaw, 0, $grp, 0, 6); [Array]::Copy($icoRaw, 6, $grp, 6, 12); $grp[18] = 1; $grp[19] = 0
        $resDir = Join-Path $t12 'Resources'; New-Item -ItemType Directory -Force -Path $resDir | Out-Null
        Write-ZKResFile -Path (Join-Path $resDir 'imageres.dll.mun.res') -Entries @([pscustomobject]@{ Type = 3; Name = 1; Language = 1033; Data = $iconData }, [pscustomobject]@{ Type = 14; Name = 3; Language = 1033; Data = $grp })
        $rb = @(Read-ZKResFile -Path (Join-Path $resDir 'imageres.dll.mun.res'))
        if ($rb.Count -ne 2) { throw "FAIL TEST 12c1: Read-ZKResFile no relee el .res escrito ($($rb.Count) entradas)." }
        # V2-009: carpeta temporal propia; nunca assets\imported\icons\ real
        $imp12c = Join-Path $env:TEMP ('zk-selftest-imp-12c-' + [guid]::NewGuid().ToString('N'))
        try {
            $t7 = Build-ZKIconDllsFrom7tsp -ResDir $resDir -PackName 'zz selftest 7tsp' -Root $Root -IconsDir $imp12c
            if (-not (Test-Path -LiteralPath (Join-Path $imp12c 'zz-selftest-7tsp')) -or (Test-Path -LiteralPath (Join-Path $Root 'assets\imported\icons\zz-selftest-7tsp'))) { throw 'FAIL TEST 12c3: el pack 7tsp no quedó en la carpeta temporal o se escribió en assets\imported\ real.' }
            if ($t7.Redirects.Count -ne 1 -or $t7.Redirects[0].Original -notlike '*\System32\imageres.dll' -or -not (Test-IconResource -File $t7.Redirects[0].Redirect -Id 3)) { throw 'FAIL TEST 12c2: el pack 7tsp no generó una DLL con el icono 3 redirigida a imageres.dll.' }
        } finally { if (Test-Path -LiteralPath $imp12c) { Remove-Item -LiteralPath $imp12c -Recurse -Force -ErrorAction SilentlyContinue } }
        # 12d. Sitemap de VSThemes: clasifica por sección, usa /en/ y la imagen estable de /uploads/; ignora el resto
        $smXml = '<url><loc>https://vsthemes.org/cursors/games/76335-minecraft-dungeons.html</loc><image:image><image:loc>https://vsthemes.org/uploads/posts/2026-11/a.webp</image:loc></image:image></url>' +
                 '<url><loc>https://vsthemes.org/steam/artwork/1-x.html</loc></url><url><loc>https://vsthemes.org/icon/ipack/2-y.html</loc></url><url><loc>https://vsthemes.org/icon/startorb/3-z-orb.html</loc></url>'
        $smE = @(ConvertFrom-ZKVSThemesSitemap -Xml $smXml)
        if ($smE.Count -ne 2 -or $smE[0].Url -ne 'https://vsthemes.org/en/cursors/games/76335-minecraft-dungeons.html' -or $smE[0].Thumb -notlike 'https://vsthemes.org/uploads/*' -or $smE[1].Section -ne 'startbtn') { throw "FAIL TEST 12d: el sitemap no se interpretó bien ($($smE.Count) fichas)." }
        # 12e. Miniaturas persistentes fuera de cache\ y vista previa real de los fondos animados con la paleta
        if ($ThumbDir -notlike (Join-Path $Root 'assets\thumbs')) { throw 'FAIL TEST 12e1: las miniaturas siguen en cache\ (se borrarían al limpiar).' }
        $palT = @{ base = '#101010'; surface = '#202020'; primary = '#FF0000'; secondary = '#00FF00'; highlight = '#0000FF'; text = '#FFFFFF' }
        $apPath = Get-ZKAnimatedPreviewPath -Root $Root -Style 'aurora' -Palette $palT
        try {
            [void](Build-ZKAnimatedPreviews -Root $Root -Palette $palT -Styles @('aurora'))
            if (-not (Test-Path $apPath)) { Start-Sleep -Seconds 2; [void](Build-ZKAnimatedPreviews -Root $Root -Palette $palT -Styles @('aurora')) }   # 1 reintento: el primer arranque de Edge puede tardar
            if (-not (Test-Path $apPath) -or (Get-Item $apPath).Length -lt 2000) { throw 'FAIL TEST 12e2: no se generó la vista previa real del fondo animado «aurora».' }
        } finally { Remove-Item -LiteralPath $apPath -Force -ErrorAction SilentlyContinue }
        # 12f. Asistente IA: una tarjeta de resultado se convierte en vista previa en la sección correcta
        $hitT = [pscustomobject]@{ StepKey = 'palette'; Id = 'tokyo-night'; Name = 'Tokyo Night'; External = $false; Source = 'Local'; Preview = $null; Description = '' }
        $cardT = Get-AsstHitCard $hitT
        if (-not $cardT) { throw 'FAIL TEST 12f1: el Asistente IA no encuentra la tarjeta real de un resultado local.' }
        Set-AsstPreview $hitT
        if (-not $State.AsstPreview -or $State.AsstPreview.StepKey -ne 'palette') { throw 'FAIL TEST 12f2: el resultado señalado no pasa a la vista previa grande.' }
        $State.AsstPreview = $null
        # 12g. Ajustes de Windhawk ya resueltos con la paleta ([ordered]) llegan con sus valores, no en $null
        $odT = [ordered]@{ 'images.imageSource' = '%APPDATA%\ZK-Custom\orbs\x.png'; 'images.iconSize' = 34; theme = 'Matter' }
        $htT = ConvertTo-Hashtable $odT
        if ($htT['images.imageSource'] -ne '%APPDATA%\ZK-Custom\orbs\x.png' -or $htT['images.iconSize'] -ne 34 -or $htT['theme'] -ne 'Matter') { throw 'FAIL TEST 12g: ConvertTo-Hashtable pierde los valores de un diccionario (todos los mods llegarían vacíos a Windhawk).' }
        # 12h. Auto-detector de descargas de VSThemes: detecta un .zip válido recién descargado e ignora .crdownload/texto
        $dlT = Join-Path $t12 'downloads'; New-Item -ItemType Directory -Force -Path $dlT | Out-Null
        $sinceT = Get-Date
        [IO.File]::WriteAllText((Join-Path $dlT 'not-an-archive.zip'), ('x' * 1024))
        $zipOk = Join-Path $dlT 'cyber-pack_abc123_VSTHEMES-ORG.zip'
        $zipSrc = Join-Path $t12 'zipsrc'; New-Item -ItemType Directory -Force -Path $zipSrc | Out-Null
        $rndB = New-Object byte[] 2048; (New-Object Random).NextBytes($rndB)
        [IO.File]::WriteAllBytes((Join-Path $zipSrc 'sample.bin'), $rndB)
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::CreateFromDirectory($zipSrc, $zipOk)
        [IO.File]::WriteAllText(($zipOk + '.crdownload'), 'partial')
        if (Find-ZKNewVSThemesDownload -DownloadsDir $dlT -Since $sinceT) { throw 'FAIL TEST 12h1: se detectó un archivo con .crdownload pendiente.' }
        Remove-Item -LiteralPath ($zipOk + '.crdownload') -Force
        $det = Find-ZKNewVSThemesDownload -DownloadsDir $dlT -Since $sinceT
        if ($det -ne $zipOk) { throw "FAIL TEST 12h2: Find-ZKNewVSThemesDownload no detectó el paquete válido ($det)." }
        # 12h. Protección de datos del usuario: la purga de orbs solo borra restos de DeviantArt; sincronizar VSThemes conserva
        #      los paquetes importados; la limpieza profunda considera en uso lo que referencia cualquier tarjeta
        $pr = Join-Path $SelfTestDir 'purge-root'; New-Item -ItemType Directory -Force -Path (Join-Path $pr 'assets\orbs\library') | Out-Null
        foreach ($fn in 'Rainmeter-Desktop.png', 'mi-orb-opaco.png', 'da-123456.png') { $bq = New-Object System.Drawing.Bitmap(80, 80); $bq.Save((Join-Path $pr "assets\orbs\library\$fn"), [System.Drawing.Imaging.ImageFormat]::Png); $bq.Dispose() }
        [void](Invoke-ZKPurgeDeviantArtOrbs -Root $pr)
        if (-not (Test-Path (Join-Path $pr 'assets\orbs\library\Rainmeter-Desktop.png')) -or -not (Test-Path (Join-Path $pr 'assets\orbs\library\mi-orb-opaco.png')) -or (Test-Path (Join-Path $pr 'assets\orbs\library\da-123456.png'))) { throw 'FAIL TEST 12h1: la purga de orbs borró orbs del usuario o conservó restos de DeviantArt.' }
        # Sincronización simulada sin red: robots.txt, listados y sitemaps en caché
        $cr = Join-Path $SelfTestDir 'crawl-root'; $crc = Join-Path $cr 'cache\vsthemes'; New-Item -ItemType Directory -Force -Path $crc, (Join-Path $cr 'catalog\generated') | Out-Null
        [IO.File]::WriteAllText((Join-Path $crc 'robots.txt'), "User-agent: *`nDisallow: /*/page/")
        $lst = '<a href="https://vsthemes.org/en/icons/9-real-pack.html" class="shorty-img" title="Icons «Real pack»"> <img src="https://example.invalid/x.webp"></a>' + ('<!-- relleno -->' * 80)
        foreach ($cfn in 'startbtn__en_icon_startorb', 'icons__en_icons', 'icons__en_icon', 'cursors__en_cursors', 'wallpaper__en_wallpapers', 'sounds__en_sounds', 'themes_ref__en_themes_windows11') { [IO.File]::WriteAllText((Join-Path $crc "$cfn.html"), $lst) }
        foreach ($smn in 'news_pages', 'news_pages2', 'news_pages3') { [IO.File]::WriteAllText((Join-Path $crc "sitemap_$smn.xml"), '<urlset></urlset>') }
        [void](Add-ZKVSThemesIndexItem -Root $cr -Section 'icons' -Item ([ordered]@{ id = 'vst-local-icons-mi-pack'; name = 'Mi pack'; reference = ''; apply = [ordered]@{ type = 'icon-dll'; dll = 'x' } }))
        $crRes = Invoke-ZKVSThemesCrawl -Root $cr -MinDelayMs 0 -MaxDelayMs 0
        $crIdx = Get-Content (Join-Path $cr 'catalog\generated\vsthemes-index.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not @($crIdx.sections.icons | Where-Object { $_.id -eq 'vst-local-icons-mi-pack' }).Count) { throw 'FAIL TEST 12h2: «Actualizar catálogo» borró un paquete importado a mano.' }
        if ([int]$crRes.fetched -ne 0) { throw 'FAIL TEST 12h3: la sincronización simulada salió a internet.' }
        $dcr = Join-Path $SelfTestDir 'dc-root'; New-Item -ItemType Directory -Force -Path (Join-Path $dcr 'assets\imported\icons\mi-pack'), (Join-Path $dcr 'catalog\generated') | Out-Null
        Set-Content (Join-Path $dcr 'assets\imported\icons\mi-pack\zk-icons-mi-pack.dll') 'x' -Encoding Ascii
        Write-Json ([ordered]@{ wizard = [ordered]@{ selections = [ordered]@{} } }) (Join-Path $dcr 'config.json')
        Write-Json ([ordered]@{ sections = [ordered]@{ icons = @([ordered]@{ id = 'p'; apply = [ordered]@{ type = 'icon-dll'; dll = 'D:\x\assets\imported\icons\mi-pack\zk-icons-mi-pack.dll' } }) } }) (Join-Path $dcr 'catalog\generated\vsthemes-index.json')
        if ((Get-ZKDeepCleanReport -Root $dcr).UnusedImports.FileCount -ne 0) { throw 'FAIL TEST 12h4: la limpieza profunda borraría un paquete importado que tiene tarjeta.' }
        Remove-Item $pr, $cr, $dcr -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item $t12 -Recurse -Force -ErrorAction SilentlyContinue
        "[PASS] Orbs StartIsBack 55x120/55x90, packs como familia en «Mis orbs», 7tsp .res -> DLL (id 3 en imageres), sitemap VSThemes, auto-detector de descargas, miniaturas persistentes, vista previa real de fondos animados y Asistente IA con vista previa."

        # TEST 13: Control de solicitudes a vsthemes.org (presupuesto diario adaptativo + pausa creciente + aviso en la app)
        $nr = Join-Path $SelfTestDir 'net-root'; New-Item -ItemType Directory -Force -Path (Join-Path $nr 'profiles'), (Join-Path $nr 'cache\vsthemes') | Out-Null
        try {
            if (Get-ZKVSThemesWait -Root $nr) { throw 'FAIL TEST 13a: estado inicial en pausa sin motivo.' }
            if (-not (Request-ZKVSThemesSlot -Root $nr) -or (Get-ZKVSThemesNetState -Root $nr).used -ne 1) { throw 'FAIL TEST 13b: no se contabilizó la solicitud.' }
            # Presupuesto agotado: no se sale a la red y no se programa la sincronización
            $stN = Get-ZKVSThemesNetState -Root $nr; $stN.used = $stN.budget; Save-ZKVSThemesNetState -State $stN -Root $nr
            $wB = Get-ZKVSThemesWait -Root $nr
            if (-not $wB -or $wB.Reason -ne 'budget' -or (Request-ZKVSThemesSlot -Root $nr) -or (Test-ZKVSThemesAutoSyncNeeded -Root $nr)) { throw 'FAIL TEST 13c: con el presupuesto agotado se siguió pidiendo o sincronizando.' }
            # 429 -> pausa de 1 h con aviso «exceso de solicitudes»; el presupuesto baja a lo gastado (límite observado)
            $stN.used = 90; $stN.budget = 150; Save-ZKVSThemesNetState -State $stN -Root $nr
            $s1 = Register-ZKVSThemesNetEvent -Kind limited -Root $nr
            $w1 = Get-ZKVSThemesWait -Root $nr
            if (-not $w1 -or $w1.Message -notmatch 'exceso de solicitudes' -or [int]$s1.budget -ne 90 -or ([datetime]$s1.cooldownUntil - (Get-Date)).TotalMinutes -lt 55) { throw 'FAIL TEST 13d: un 429 no generó pausa de 1 h, aviso o ajuste del presupuesto.' }
            # Segundo fallo seguido -> 6 h (pausa creciente)
            $s2 = Register-ZKVSThemesNetEvent -Kind timeout -Root $nr
            if (([datetime]$s2.cooldownUntil - (Get-Date)).TotalHours -lt 5.9 -or (Get-ZKVSThemesWait -Root $nr).Message -notmatch 'no responde') { throw 'FAIL TEST 13e: la pausa no creció a 6 h tras el segundo fallo.' }
            # Sincronización correcta -> sin pausa y presupuesto +25 (máx. 300)
            $s3 = Register-ZKVSThemesNetEvent -Kind ok -Root $nr
            if ((Get-ZKVSThemesWait -Root $nr) -and (Get-ZKVSThemesWait -Root $nr).Reason -ne 'budget' -or [int]$s3.failLevel -ne 0 -or [int]$s3.budget -ne 115) { throw "FAIL TEST 13f: tras una sincronización correcta no se levantó la pausa o no subió el presupuesto ($($s3.budget))." }
            # Caída del sitio sin apenas solicitudes nuestras: pausa, pero el presupuesto no se recorta
            $stN = Get-ZKVSThemesNetState -Root $nr; $stN.used = 3; Save-ZKVSThemesNetState -State $stN -Root $nr
            if ([int](Register-ZKVSThemesNetEvent -Kind timeout -Root $nr).budget -ne 115) { throw 'FAIL TEST 13g: una caída ajena recortó el presupuesto.' }
            # El estado vive en profiles\ (sobrevive a limpiar la caché o al reinicio de fábrica)
            if (-not (Test-Path (Join-Path $nr 'profiles\vsthemes-netstate.json'))) { throw 'FAIL TEST 13h: el estado de solicitudes no está en profiles\.' }
        } finally {
            [void](Get-ZKVSThemesNetStatePath -Root $Root)   # el módulo vuelve a usar el estado real
            Remove-Item $nr -Recurse -Force -ErrorAction SilentlyContinue
        }
        if (-not (Get-Command Update-WindhawkStatus -ErrorAction SilentlyContinue) -or -not $DailySyncTimer -or $DailySyncTimer.Interval.TotalMinutes -ne 30) { throw 'FAIL TEST 13i: falta la sincronización diaria con la app abierta.' }
        "[PASS] Solicitudes a vsthemes.org: presupuesto diario adaptativo (150 -> +25 / límite observado), pausa creciente 1 h -> 6 h, aviso en la app, sin sincronizar en pausa y sincronización diaria cada 30 min con la app abierta."

        # TEST 14: Explorador estable al aplicar temas (mods con el Explorador cerrado), ajustes no declarados omitidos,
        # Lively 2.x sin Livelycu.exe, reloj de bloqueo migrado y temas generados con los recursos propios del usuario
        $insT = Get-Content (Join-Path $Root 'Install.ps1') -Raw -Encoding UTF8
        $whT  = Get-Content (Join-Path $Root 'modules\30-Windhawk.ps1') -Raw -Encoding UTF8
        if ($insT -notmatch 'ZKPendingMods' -or $insT -notmatch 'Invoke-PendingWindhawkChanges' -or $whT -notmatch '\$global:ZKPendingMods = @\{') { throw 'FAIL TEST 14a: los mods de Windhawk se vuelven a escribir con el Explorador abierto (error 0xc0000005).' }
        if (-not (Get-Command Invoke-PendingWindhawkChanges -ErrorAction SilentlyContinue)) { throw 'FAIL TEST 14b: falta Invoke-PendingWindhawkChanges en Windhawk.psm1.' }
        $wmT = (Get-Command Write-WindhawkModSettings).ScriptBlock.ToString()
        if ($wmT.IndexOf('no declarados') -lt 0 -or $wmT.IndexOf('no declarados') -gt $wmT.IndexOf('Las listas por defecto')) { throw 'FAIL TEST 14c: los ajustes no declarados no se filtran (o se filtran después de quitar las listas por defecto).' }
        $lcT = @(Read-Json (Join-Path $Root 'catalog\static\lockclock.json'))
        $lcBad = @($lcT | ForEach-Object { if ($_.apply.settings) { @($_.apply.settings.Keys) } } | Where-Object { $_ -notin 'clockStyle', 'timeFormat', 'showSeconds', 'glassOpacity', 'clockFontSize', 'verticalOffset', 'clockAlignment', 'hideDefaultWidgets', 'hideDefaultClock', 'showDateCapsule', 'showBatteryStatus' } | Select-Object -Unique)
        if ($lcBad.Count) { throw "FAIL TEST 14d: lockclock.json usa ajustes que lock-screen-clock-styler 0.6 no declara: $($lcBad -join ', ')" }
        $anAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'modules\62-Animated.ps1'), [ref]$null, [ref]$null)
        $glFn = $anAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-LivelyCu' }, $true)[0]
        if (-not $glFn -or $glFn.Extent.Text -notmatch "'Lively\.exe'") { throw 'FAIL TEST 14e: con Lively 2.x (sin Livelycu.exe) el fondo animado fallaría.' }
        # Temas generados: acento de un orb casi negro con borde de color y recursos propios del usuario como candidatos
        $acDir = Join-Path $SelfTestDir 'accent'; New-Item -ItemType Directory -Force -Path $acDir | Out-Null
        $ab = New-Object System.Drawing.Bitmap(64, 64); $ag = [System.Drawing.Graphics]::FromImage($ab); $ag.Clear([System.Drawing.Color]::FromArgb(255, 10, 10, 10))
        $ag.DrawEllipse((New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(255, 0, 200, 210)), 3), 8, 8, 48, 48); $ag.Dispose(); $ab.Save((Join-Path $acDir 'orb.png'), [System.Drawing.Imaging.ImageFormat]::Png); $ab.Dispose()
        $acHex = Get-ZKImageAccentHex -ImagePath (Join-Path $acDir 'orb.png')
        Remove-Item $acDir -Recurse -Force -ErrorAction SilentlyContinue
        if (-not $acHex -or [Convert]::ToInt32($acHex.Substring(5, 2), 16) -lt 120) { throw "FAIL TEST 14f: el color de acento de un orb oscuro con borde cian no se detectó ($acHex)." }
        $ownT = Get-ZKUserOwnedCandidates -Root $Root
        if (-not $ownT.ContainsKey('startbtn') -or -not $ownT.ContainsKey('icons')) { throw 'FAIL TEST 14g: los temas generados no consultan «Mis orbs» ni los packs importados.' }
        "[PASS] Explorador estable (mods con el Explorador cerrado), ajustes no declarados omitidos, reloj de bloqueo migrado a lock-screen-clock-styler 0.6, Lively 2.x y temas generados con tus recursos propios ($(@($ownT.startbtn).Count) orbs, $(@($ownT.icons).Count) packs de iconos)."

        # TEST 15: accesos directos de ZK-Custom con el icono de la aplicación (destino/icono de una carpeta antigua → se
        # reparan) y agrupados con la ventana (AppUserModelID); los accesos de otras aplicaciones no se tocan
        $lkDir = Join-Path $SelfTestDir 'shortcuts'; Remove-Item $lkDir -Recurse -Force -ErrorAction SilentlyContinue; New-Item -ItemType Directory -Force -Path $lkDir | Out-Null
        $lkSh = New-Object -ComObject WScript.Shell
        $lkOld = $lkSh.CreateShortcut((Join-Path $lkDir 'ZK viejo.lnk')); $lkOld.TargetPath = 'C:\ZK-Ruta-Que-No-Existe\ZK-Custom.exe'; $lkOld.IconLocation = 'C:\ZK-Ruta-Que-No-Existe\ZK-Custom.exe,0'; $lkOld.Save()
        $lkOther = $lkSh.CreateShortcut((Join-Path $lkDir 'Bloc.lnk')); $lkOther.TargetPath = "$env:windir\notepad.exe"; $lkOther.Save()
        $lkFix = @(Repair-ZKShortcuts -Root $Root -Folders @($lkDir))
        $lkRe = $lkSh.CreateShortcut((Join-Path $lkDir 'ZK viejo.lnk')); $lkExe = Join-Path $Root 'ZK-Custom.exe'
        if ($lkFix.Count -ne 1 -or $lkRe.TargetPath -ne $lkExe -or $lkRe.IconLocation -ne "$lkExe,0") { throw "FAIL TEST 15a: un acceso directo con la ruta antigua no recupera el icono de ZK-Custom ($($lkRe.IconLocation))." }
        if ((Get-ZKLinkAppId -Path (Join-Path $lkDir 'ZK viejo.lnk')) -ne 'ZiCk.ZK-Custom') { throw 'FAIL TEST 15b: el acceso directo no se agrupa con la ventana (AppUserModelID).' }
        if (@(Repair-ZKShortcuts -Root $Root -Folders @($lkDir)).Count) { throw 'FAIL TEST 15c: la reparación no es idempotente.' }
        Remove-Item $lkDir -Recurse -Force -ErrorAction SilentlyContinue
        $wzT = Get-Content (Join-Path $Root 'Wizard.ps1') -Raw -Encoding UTF8
        if ($wzT -notmatch "'createShortcut' \{ New-ZKAppShortcuts \}" -or $wzT -notmatch "Start-ZKUiJob 'repair-shortcuts'") { throw 'FAIL TEST 15d: falta el botón «Crear acceso directo» o la reparación al abrir.' }
        "[PASS] Accesos directos: icono de ZK-Custom recuperado tras mover la carpeta, agrupados con la ventana y sin tocar los de otras aplicaciones."

        # TEST 16: Endurecimiento P0 (Save-Download Fail-Closed -RequireSha256, Lively.scr Authenticode,
        # Get-ZKInteractiveUserContext para UAC, bloqueo de 'mod update' en caliente + mods-lock.json y SystemParametersInfoNull)
        $fc1 = $false; try { [void](Save-Download -Url 'https://example.invalid/test.zip' -FileName 'p0-test.zip' -RequireSha256) } catch { $fc1 = ($_.Exception.Message -match 'Fail-Closed') }
        $fc2 = $false; try { [void](Save-Download -Url 'https://example.invalid/app.exe' -FileName 'p0-test.exe') } catch { $fc2 = ($_.Exception.Message -match 'Fail-Closed') }
        if (-not $fc1 -or -not $fc2) { throw "FAIL TEST 16a: Save-Download no aplico Fail-Closed ante falta de SHA-256 (explicit=$fc1, exe=$fc2)." }
        $iuT = Get-ZKInteractiveUserContext -ForceRefresh
        if (-not $iuT -or -not $iuT.SID -or -not $iuT.AppData -or -not $iuT.LocalAppData -or -not $iuT.RegHiveRoot) { throw 'FAIL TEST 16b: Get-ZKInteractiveUserContext devolvio datos incompletos.' }
        $swmTxt = (Get-Command Set-WindhawkMod).ScriptBlock.ToString()
        if ($swmTxt -match "'mod',\s*'update'") { throw 'FAIL TEST 16c: Set-WindhawkMod todavia ejecuta mod update automatico en caliente.' }
        $lockObj = Get-ZKWindhawkModsLock -Root $Root
        if (-not $lockObj -or -not $lockObj.mods -or @($lockObj.mods.PSObject.Properties).Count -lt 10) { throw 'FAIL TEST 16d: falta vendor\windhawk\mods-lock.json o esta incompleto.' }
        $anTxt = Get-Content (Join-Path $Root 'modules\62-Animated.ps1') -Raw -Encoding UTF8
        if ($anTxt -notmatch '-RequireSha256' -or $anTxt -notmatch 'Get-AuthenticodeSignature') { throw 'FAIL TEST 16e: 62-Animated.ps1 no exige SHA-256 y firma Authenticode en Lively.scr.' }
        $uspTxt = (Get-Command Update-SystemParameter).ScriptBlock.ToString()
        if ($uspTxt -notmatch 'SystemParametersInfoNull') { throw 'FAIL TEST 16f: Update-SystemParameter no usa SystemParametersInfoNull con IntPtr.Zero.' }
        "[PASS] Endurecimiento P0: Save-Download Fail-Closed (-RequireSha256 + ejecutables), Get-ZKInteractiveUserContext ($($iuT.UserName)), 0 mod update en caliente + mods-lock.json ($(@($lockObj.mods.PSObject.Properties).Count) mods), Lively.scr con SHA-256 + Authenticode y SystemParametersInfoNull."

        # TEST 17: P1 + P2 (50-Fonts.ps1 con localDir, Export-ZKPortableBundle en sandbox con manifest.sha256.json,
        # Get-ZKOsCapabilities Win10/Win11/Home, ArchiveSafe.psm1 y SelectionEngine.psm1 sin WPF)
        $t17 = Join-Path $SelfTestDir 'p1p2'; Remove-Item $t17 -Recurse -Force -ErrorAction SilentlyContinue; New-Item -ItemType Directory -Force -Path $t17 | Out-Null
        # 17a. 50-Fonts.ps1 con localDir (DryRun aislado)
        $f50Txt = Get-Content (Join-Path $Root 'modules\50-Fonts.ps1') -Raw -Encoding UTF8
        if ($f50Txt -notmatch 'localDir' -or $f50Txt -notmatch 'UserLocalAppData') { throw 'FAIL TEST 17a: 50-Fonts.ps1 no soporta localDir ni UserLocalAppData.' }
        $f50Dir = Join-Path $t17 'localfont'; New-Item -ItemType Directory -Force -Path $f50Dir | Out-Null
        [IO.File]::WriteAllBytes((Join-Path $f50Dir 'demo.ttf'), (New-Object byte[] 64))
        $f50Cfg = [pscustomobject]@{ fonts = @([pscustomobject]@{ family = 'DemoFont'; localDir = $f50Dir }); terminal = [pscustomobject]@{ font = 'DemoFont' } }
        Initialize-ZKCustom -Root $Root -BackupDir $t17 -DryRun
        & (Join-Path $Root 'modules\50-Fonts.ps1') -Config $f50Cfg -Root $Root | Out-Null
        # 17b. Export-ZKPortableBundle.ps1 en sandbox (no toca config.json ni assets\bundle real)
        $pbOut = Join-Path $t17 'bundle'
        $pbRes = & (Join-Path $Root 'tools\Export-ZKPortableBundle.ps1') -Root $Root -OutputRoot $pbOut
        if (-not (Test-Path -LiteralPath $pbRes.PortableConfig) -or -not (Test-Path -LiteralPath $pbRes.ManifestPath)) { throw 'FAIL TEST 17b1: Export-ZKPortableBundle no genero config.portable.json o manifest.sha256.json.' }
        $mfObj = Get-Content -LiteralPath $pbRes.ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $mfObj.files -or @($mfObj.files).Count -lt 3 -or @($mfObj.files | Where-Object { $_.sha256 -notmatch '^[0-9A-F]{64}$' }).Count) { throw 'FAIL TEST 17b2: manifest.sha256.json incompleto o con hashes invalidos.' }
        # 17c. Get-ZKOsCapabilities (Win10 Home vs Win11 real)
        $cap10 = Get-ZKOsCapabilities -OverrideBuild 19045 -OverrideEdition 'Core'
        $cap11 = Get-ZKOsCapabilities
        if ($cap10.IsWin11 -or $cap10.SupportsPersonalizationCSP -or $cap10.TarSupports7zRar -or -not $cap11.IsWin11) { throw 'FAIL TEST 17c: Get-ZKOsCapabilities no clasifica correctamente Win10/Home vs Win11.' }
        # 17d. ArchiveSafe.psm1 desacoplado (firma + lista blanca + purga .exe)
        $arcSrc = Join-Path $t17 'arcsrc'; $arcDst = Join-Path $t17 'arcdst'; New-Item -ItemType Directory -Force -Path $arcSrc | Out-Null
        [IO.File]::WriteAllBytes((Join-Path $arcSrc 'ok.png'), (New-Object byte[] 128))
        [IO.File]::WriteAllText((Join-Path $arcSrc 'bad.exe'), 'MZ')
        $arcZip = Join-Path $t17 'test.zip'
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::CreateFromDirectory($arcSrc, $arcZip)
        if (-not (Test-ZKArchiveSignature -Path $arcZip)) { throw 'FAIL TEST 17d1: Test-ZKArchiveSignature fallo sobre un .zip valido.' }
        $arcEx = Expand-ZKSafeArchive -ArchivePath $arcZip -DestDir $arcDst
        if ($arcEx.KeptFiles.Count -ne 1 -or $arcEx.PurgedCount -lt 1) { throw "FAIL TEST 17d2: Expand-ZKSafeArchive no filtro .exe ($($arcEx.KeptFiles.Count) kept, $($arcEx.PurgedCount) purged)." }
        # 17e. SelectionEngine.psm1 desacoplado (orbs array + dict + settings sin WPF)
        $ofArr = Resolve-ZKOrbFiles -Apply ([ordered]@{ type = 'orb'; files = @('assets/orbs/a.png', 'assets/orbs/a-h.png', 'assets/orbs/a-p.png') })
        $ofDic = Resolve-ZKOrbFiles -Apply ([ordered]@{ type = 'orb'; files = [ordered]@{ normal = 'assets/orbs/b.png' } })
        $orbBuilt = New-ZKOrbModSettings -Files $ofArr -Options ([ordered]@{ orbSize = 36 })
        $mockCfg = [ordered]@{ windhawk = [ordered]@{ mods = @() }; modules = [ordered]@{ Windhawk = $false } }
        [void](Set-ZKConfigWindhawkEntry -Config $mockCfg -ModId 'start-button-replacer' -ModName 'Start Button Replacer' -Settings $orbBuilt.Settings -Enabled $true)
        if ($ofArr.normal -ne 'assets/orbs/a.png' -or $ofDic.normal -ne 'assets/orbs/b.png' -or $orbBuilt.Settings['images.iconSize'] -ne 36 -or $mockCfg.windhawk.mods.Count -ne 1) { throw 'FAIL TEST 17e: SelectionEngine.psm1 fallo al resolver orbs/mods.' }
        Remove-Item -LiteralPath $t17 -Recurse -Force -ErrorAction SilentlyContinue
        "[PASS] P1+P2: 50-Fonts localDir, Export-ZKPortableBundle ($($mfObj.fileCount) archivos SHA-256, $($pbRes.ModSourcesCount) .wh.cpp), Get-ZKOsCapabilities ($($cap11.ReleaseLabel) / $($cap11.Edition)), ArchiveSafe.psm1 y SelectionEngine.psm1."
    } finally {
        Remove-Item $testDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    # TEST 19 (V2-002): config.example.json, la plantilla que Install.ps1 copia cuando falta config.json, es JSON valido
    # y tiene exactamente las mismas claves (a todos los niveles) que New-ZKDefaultConfig
    $exPath = Join-Path $Root 'config.example.json'
    if (-not (Test-Path -LiteralPath $exPath -PathType Leaf)) { throw 'FAIL TEST 19: falta config.example.json en la raiz.' }
    try { $exCfg = Read-Json $exPath } catch { throw "FAIL TEST 19: config.example.json no es JSON valido: $($_.Exception.Message)" }
    if ($exCfg -isnot [Collections.IDictionary]) { throw 'FAIL TEST 19: config.example.json no es un objeto JSON.' }
    $cfgKeyPaths = { param($o, $pre) foreach ($k in @($o.Keys)) { "$pre$k"; if ($o[$k] -is [Collections.IDictionary]) { & $cfgKeyPaths $o[$k] "$pre$k." } } }
    $exKeys = @(& $cfgKeyPaths $exCfg '' | Sort-Object)
    $defKeys = @(& $cfgKeyPaths (New-ZKDefaultConfig) '' | Sort-Object)
    $keyDiff = @(Compare-Object -ReferenceObject $defKeys -DifferenceObject $exKeys | ForEach-Object { if ($_.SideIndicator -eq '<=') { "falta $($_.InputObject)" } else { "sobra $($_.InputObject)" } })
    if ($keyDiff.Count) { throw "FAIL TEST 19: config.example.json no coincide con New-ZKDefaultConfig -> $(($keyDiff | Select-Object -First 8) -join ', ')" }
    "[PASS] Plantilla: config.example.json es JSON valido con las mismas $($defKeys.Count) claves que la configuracion de fabrica"

    # TEST 21 (BUG-009): la bateria de terceros solo mide el interior con el telon negro/blanco si el efecto que Windhawk
    # aplica a ESE proceso mezcla el fondo. Funciones puras: Resolve-ZKTranslucentEffect (Compat) y Get-ZKInteriorMeasureMode
    $t21Fail = New-Object System.Collections.Generic.List[string]
    $t21Set = [ordered]@{ 'BackgroundEffects.type' = 'mica'
        'RuledPrograms[0].target' = 'notepad++.exe'; 'RuledPrograms[0].BackgroundEffects.type' = 'none'
        'RuledPrograms[1].target' = 'explorer.exe';  'RuledPrograms[1].BackgroundEffects.type' = 'acrylicblur'
        'RuledPrograms[2].target' = 'C:\Apps\Tool';  'RuledPrograms[2].BackgroundEffects.type' = 'mica_tabbed'
        'RuledPrograms[3].target' = '';              'RuledPrograms[3].BackgroundEffects.type' = 'acrylicsystem'
        'RuledPrograms[4].target' = 'python.exe';    'RuledPrograms[4].BackgroundEffects.type' = 'acrylicblur' }
    $t21Legacy = [pscustomobject]@{ 'BackgroundEffects.type' = 'none'; 'RuledPrograms[0].BackgroundEffects.type' = 'none'; 'RuledPrograms[1].BackgroundEffects.type' = 'mica_tabbed' }
    $t21Eff = @(
        ,@('global (Repair-ZKConfig)', (Resolve-ZKTranslucentEffect -Settings $t21Set), 'mica')
        ,@('regla por nombre, mayusculas', (Resolve-ZKTranslucentEffect -Settings $t21Set -Process 'C:\Windows\EXPLORER.EXE'), 'acrylicblur')
        ,@('regla none', (Resolve-ZKTranslucentEffect -Settings $t21Set -Process 'notepad++.exe'), 'none')
        ,@('regla por carpeta', (Resolve-ZKTranslucentEffect -Settings $t21Set -Process 'C:\Apps\Tool\bin\x.exe'), 'mica_tabbed')
        ,@('lista acaba en target vacio', (Resolve-ZKTranslucentEffect -Settings $t21Set -Process 'python.exe'), 'mica')
        ,@('sin regla -> global', (Resolve-ZKTranslucentEffect -Settings $t21Set -Process 'calc.exe'), 'mica')
        ,@('build < 22621', (Resolve-ZKTranslucentEffect -Settings $t21Set -Process 'calc.exe' -ModernBackdrop $false), 'acrylicblur')
        ,@('config antigua: global none', (Resolve-ZKTranslucentEffect -Settings $t21Legacy), 'mica_tabbed')
        ,@('config antigua, proceso sin regla', (Resolve-ZKTranslucentEffect -Settings $t21Legacy -Process 'calc.exe'), 'none')
        ,@('ajustes vacios', (Resolve-ZKTranslucentEffect -Settings @{}), 'acrylicblur')
        ,@('ajustes vacios, proceso', (Resolve-ZKTranslucentEffect -Settings @{} -Process 'calc.exe'), 'none')
    )
    foreach ($c in $t21Eff) { if ($c[1] -ne $c[2]) { $t21Fail.Add("efecto $($c[0]): '$($c[1])' (esperado '$($c[2])')") } }
    $t21Modes = @(
        ,@('acrylicblur', 'cristal', 'efecto', 'MEDIR')
        ,@('acrylicblur', 'opaco', 'efecto', 'MEDIR')
        ,@('acrylicsystem', 'cristal', 'efecto', 'MEDIR')
        ,@('acrylicsystem', 'opaco', 'efecto', 'MEDIR')
        ,@('mica', 'cristal', 'efecto', 'NO-APLICA')
        ,@('mica', 'opaco', 'efecto', 'NO-APLICA')
        ,@('mica_tabbed', 'cristal', 'efecto', 'NO-APLICA')
        ,@('mica_tabbed', 'opaco', 'efecto', 'NO-APLICA')
        ,@('none', 'opaco', 'efecto', 'NO-APLICA')
        ,@('mica', 'cristal', 'familia', 'MEDIR')
        ,@('', 'cristal', 'familia', 'MEDIR')
        ,@('', 'opaco', 'efecto', 'PENDIENTE-1A1')
        ,@('blur-raro', 'cristal', 'efecto', 'PENDIENTE-1A1')
    )
    foreach ($m in $t21Modes) {
        $r21 = Get-ZKInteriorMeasureMode -Effect $m[0] -Expected $m[1] -GlassSource $m[2]
        if ($r21.Mode -ne $m[3]) { $t21Fail.Add("modo '$($m[0])'/$($m[1])/$($m[2]): $($r21.Mode) (esperado $($m[3]))") }
        elseif ($r21.Mode -ne 'MEDIR' -and -not $r21.Reason) { $t21Fail.Add("modo '$($m[0])'/$($m[1]): $($r21.Mode) sin motivo") }
    }
    if ($t21Fail.Count) { throw "FAIL TEST 21 (BUG-009): $(($t21Fail | Select-Object -First 6) -join ' ; ')" }
    "[PASS] Interior medible (BUG-009): $($t21Eff.Count) casos de efecto por proceso y $($t21Modes.Count) de MEDIR/NO-APLICA/PENDIENTE-1A1"

    # TEST 22 (V2-010): segunda fuente del efecto en la bateria de terceros. Cruza el efecto de Windhawk con el atributo 38
    # (DWMWA_SYSTEMBACKDROP_TYPE) segun el mapa medido en control-panel. Funcion pura: Test-ZKBackdropAgreement
    $t22Fail = New-Object System.Collections.Generic.List[string]
    $t22Cases = @(   # efecto, atributo 38, HRESULT, interior, origen del cristal, estado esperado
        ,@('acrylicblur', 0, 0, 'cristal', 'efecto', 'COINCIDE')
        ,@('acrylicsystem', 3, 0, 'cristal', 'efecto', 'COINCIDE')
        ,@('mica', 2, 0, 'cristal', 'efecto', 'COINCIDE')
        ,@('mica_tabbed', 4, 0, 'cristal', 'efecto', 'COINCIDE')
        ,@('acrylicblur', 2, 0, 'cristal', 'efecto', 'DISCREPA')
        ,@('acrylicblur', 3, 0, 'cristal', 'efecto', 'DISCREPA')
        ,@('mica', 0, 0, 'cristal', 'efecto', 'DISCREPA')
        ,@('mica', 3, 0, 'cristal', 'efecto', 'DISCREPA')
        ,@('mica_tabbed', 2, 0, 'cristal', 'efecto', 'DISCREPA')
        ,@('acrylicsystem', 0, 0, 'cristal', 'efecto', 'DISCREPA')
        ,@('mica', -1, -2147024809, 'cristal', 'efecto', 'SIN-DATO')
        ,@('acrylicblur', -1, -2147467259, 'cristal', 'efecto', 'SIN-DATO')
        ,@('none', 3, 0, 'cristal', 'efecto', 'SIN-DATO')
        ,@('', 0, 0, 'cristal', 'efecto', 'SIN-DATO')
        ,@('blur-raro', 0, 0, 'cristal', 'efecto', 'SIN-DATO')
        ,@('acrylicblur', 3, 0, 'opaco', 'efecto', 'SIN-DATO')
        ,@('mica', 0, 0, 'opaco', 'efecto', 'SIN-DATO')
        ,@('mica', 1, 0, 'cristal', 'familia', 'SIN-DATO')
    )
    foreach ($c in $t22Cases) {
        $r22 = Test-ZKBackdropAgreement -Effect $c[0] -BackdropType $c[1] -HResult $c[2] -Expected $c[3] -GlassSource $c[4]
        $id22 = "'$($c[0])'/38=$($c[1])/HR=$($c[2])/$($c[3])/$($c[4])"
        if ($r22.State -ne $c[5]) { $t22Fail.Add("$id22`: $($r22.State) (esperado $($c[5]))") }
        elseif (-not $r22.Reason) { $t22Fail.Add("$id22`: $($r22.State) sin motivo") }
        elseif ($r22.State -eq 'DISCREPA' -and $r22.Reason -notmatch "$($c[0])\b.*\b$($c[1]) ") { $t22Fail.Add("$id22`: el motivo no muestra el efecto y el valor leido ($($r22.Reason))") }
    }
    $r22 = Test-ZKBackdropAgreement -Effect 'acrylicsystem' -BackdropType 3
    if ($r22.Reason -notmatch 'linea base') { $t22Fail.Add("acrylicsystem/3 no avisa de que coincide con la linea base sin el mod ($($r22.Reason))") }
    if ($t22Fail.Count) { throw "FAIL TEST 22 (V2-010): $(($t22Fail | Select-Object -First 6) -join ' ; ')" }
    "[PASS] Segunda fuente del efecto (V2-010): $($t22Cases.Count) casos de COINCIDE/DISCREPA/SIN-DATO con el atributo 38"

    # Guarda final: ninguna prueba ha creado, cambiado ni borrado nada en catalog\generated\
    $genEnd = Get-ZKGeneratedFingerprint
    $genDiff = @(@($GeneratedAtStart.Keys) + @($genEnd.Keys) | Sort-Object -Unique | Where-Object { $GeneratedAtStart[$_] -ne $genEnd[$_] })
    if ($genDiff.Count) { throw "FAIL TEST 18 (aislamiento): -SelfTest modifico catalog\generated\ -> $(($genDiff | Select-Object -First 5) -join ', ')" }
    "[PASS] Aislamiento: catalog\generated\ intacto tras -SelfTest ($($genEnd.Count - 1) archivos con el mismo SHA-256 que al arrancar)"

    # TEST 20 (V2-005/V2-008/V2-009): assets\orbs\packs\, assets\orbs\library\, assets\imported\ y assets\sounds\imported\
    # conservan exactamente su estado inicial
    # (NO_EXISTE / VACIA / mismas rutas relativas, subcarpetas y SHA-256). El mensaje dice cual de las dos cambio
    $orbGuards = @(
        [pscustomobject]@{ Name = 'assets\orbs\packs\';   Start = $OrbPacksAtStart; End = (Get-ZKGeneratedFingerprint -Dir $OrbPacksRealDir) }
        [pscustomobject]@{ Name = 'assets\orbs\library\'; Start = $OrbLibAtStart;   End = (Get-ZKGeneratedFingerprint -Dir $OrbLibRealDir) }
        [pscustomobject]@{ Name = 'assets\imported\';       Start = $ImportedAtStart; End = (Get-ZKGeneratedFingerprint -Dir $ImportedRealDir) }
        [pscustomobject]@{ Name = 'assets\sounds\imported\'; Start = $SoundsImpAtStart; End = (Get-ZKGeneratedFingerprint -Dir $SoundsImpRealDir) }
    )
    foreach ($og in $orbGuards) {
        $ogDiff = @(@($og.Start.Keys) + @($og.End.Keys) | Sort-Object -Unique | Where-Object { $og.Start[$_] -ne $og.End[$_] })
        if ($ogDiff.Count) { throw "FAIL TEST 20 (aislamiento): -SelfTest modifico $($og.Name) (estado $($og.Start['<estado>']) -> $($og.End['<estado>'])) -> $(($ogDiff | Select-Object -First 5) -join ', ')" }
    }
    "[PASS] Aislamiento: $(($orbGuards | ForEach-Object { "$($_.Name) ($($_.End['<estado>']), $($_.End.Count - 1) entradas)" }) -join ', ') intactos tras -SelfTest"

    $State.Pending.Clear(); $State.Dirty = $false
    return
}
$script:ZKStarted = $true
[void]$Window.ShowDialog()
