# SelectionEngine.psm1 - Logica pura de dominio para selecciones, Orbs, huellas de config y perfiles.
# Sin dependencia de WPF (Window/Dispatcher): 100 % reutilizable desde Wizard.ps1 y pruebas unitarias.

function Get-ZKConfigFingerprint {
    <# Huella JSON determinista de la parte aplicable de config.json (excluyendo wizard/meta). #>
    param([Parameter(Mandatory)]$Config)
    $c = [ordered]@{}
    if ($Config -is [Collections.IDictionary]) {
        foreach ($k in $Config.Keys) { if ($k -notin 'wizard', 'meta') { $c[$k] = $Config[$k] } }
    } else {
        foreach ($p in $Config.PSObject.Properties) { if ($p.Name -notin 'wizard', 'meta') { $c[$p.Name] = $p.Value } }
    }
    ConvertTo-Json $c -Depth 12 -Compress
}

function Get-ZKModsFingerprint {
    <# Mapa id -> JSON de cada mod configurado en windhawk.mods para detectar cambios por mod. #>
    param([Parameter(Mandatory)]$Config)
    $h = @{}
    if ($Config.windhawk -and $Config.windhawk.mods) {
        foreach ($m in @($Config.windhawk.mods)) {
            if ($m -and $m.id) { $h[[string]$m.id] = ConvertTo-Json $m -Depth 8 -Compress }
        }
    }
    $h
}

function Set-ZKConfigWindhawkEntry {
    <# Actualiza o inserta una entrada de mod en $Config.windhawk.mods sin dependencias de UI. #>
    param(
        [Parameter(Mandatory)]$Config,
        [Parameter(Mandatory)][string]$ModId,
        [Parameter(Mandatory)][string]$ModName,
        $Settings = $null,
        [bool]$Enabled = $true
    )
    $mods = @($Config.windhawk.mods | Where-Object { $_ -and $_.id -ne $ModId })
    $e = [ordered]@{ id = $ModId; name = $ModName; enabled = $Enabled }
    if ($Settings -and ($Settings -is [Collections.IDictionary] -and $Settings.Count -gt 0)) { $e.settings = $Settings }
    $Config.windhawk.mods = @($mods + $e)
    $Config.modules.Windhawk = $true
    $e
}

function Resolve-ZKOrbFiles {
    <# Resuelve las rutas relativas normal/hover/pressed de un orb aceptando tanto diccionarios (Mis orbs)
       como arrays [normal, hover, pressed] (startbtn.json) y archivos personalizados. #>
    param(
        [Parameter(Mandatory)]$Apply,
        [string[]]$CustomFiles = @(),
        [scriptblock]$PaletteOrbBuilder = $null
    )
    $out = [ordered]@{ normal = $null; hover = $null; pressed = $null }
    if ($Apply.files) {
        if ($Apply.files -is [Collections.IDictionary]) {
            foreach ($k in 'normal', 'hover', 'pressed') { $out[$k] = $Apply.files[$k] }
        } else {
            $arr = @($Apply.files)
            for ($i = 0; $i -lt [Math]::Min(3, $arr.Count); $i++) { $out[@('normal', 'hover', 'pressed')[$i]] = [string]$arr[$i] }
        }
    } elseif ($Apply.palette -and $PaletteOrbBuilder) {
        $set = & $PaletteOrbBuilder $Apply
        if ($set) {
            foreach ($k in 'normal', 'hover', 'pressed') { $out[$k] = $set[$k] }
        }
    } elseif ($Apply.custom) {
        $cf = @($CustomFiles)
        for ($i = 0; $i -lt [Math]::Min(3, $cf.Count); $i++) { $out[@('normal', 'hover', 'pressed')[$i]] = [string]$cf[$i] }
    }
    $out
}

function New-ZKOrbModSettings {
    <# Construye la lista de archivos a copiar a %APPDATA%\ZK-Custom\orbs\ y los ajustes seguros de start-button-replacer. #>
    param(
        [Parameter(Mandatory)]$Files,
        $Options = $null
    )
    $copy = New-Object System.Collections.Generic.List[object]
    $to = @{}
    foreach ($k in 'normal', 'hover', 'pressed') {
        if ($Files[$k]) {
            $dest = '%APPDATA%\ZK-Custom\orbs\' + [IO.Path]::GetFileName([string]$Files[$k])
            $copy.Add([ordered]@{ from = [string]$Files[$k]; to = $dest })
            $to[$k] = $dest
        } else {
            $to[$k] = ''
        }
    }
    $orbSz   = if ($Options -and [int]$Options.orbSize -ge 8) { [int]$Options.orbSize } else { 34 }
    $gifPlay = if ($Options -and $Options.gifPlayback) { [string]$Options.gifPlayback } else { 'hover' }
    $hScale  = if ($Options -and [int]$Options.hoverScale -ge 10) { [int]$Options.hoverScale } else { 115 }
    $hRot    = if ($Options -and $null -ne $Options.hoverRotation) { [int]$Options.hoverRotation } else { 4 }
    $settings = [ordered]@{
        'images.imageSource'          = $to.normal
        'images.hoverImageSource'     = $to.hover
        'images.pressedImageSource'   = $to.pressed
        'images.activatedImageSource' = $(if ($to.pressed) { $to.pressed } else { $to.hover })
        'images.iconSize'             = $orbSz
        'imageAnimation.gifPlayback'  = $gifPlay
        'hoverEffects.hoverScale'     = $hScale
        'hoverEffects.hoverRotation'  = $hRot
    }
    [pscustomobject]@{ CopyFiles = $copy.ToArray(); Settings = $settings }
}

function New-ZKProfilePayload {
    <# Construye el objeto serializable de un perfil guardado (profiles\<nombre>.json) sin tocar la UI. #>
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)]$Config)
    [ordered]@{
        name    = $Name.Trim()
        created = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        config  = $Config
    }
}

Export-ModuleMember -Function Get-ZKConfigFingerprint, Get-ZKModsFingerprint, Set-ZKConfigWindhawkEntry, Resolve-ZKOrbFiles, New-ZKOrbModSettings, New-ZKProfilePayload
