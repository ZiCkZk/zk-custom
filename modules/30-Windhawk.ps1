# 30-Windhawk.ps1 - estilos visuales via mods de Windhawk (barra, Inicio, notificaciones, Explorador,
# Configuracion, iconos, efectos, esquinas, bordes, menus, seleccion, reloj, estela, cursores...).
# Todo automatico y en segundo plano (windhawk-cli), sin abrir Windhawk.
param($Config, $Root)

$ctx  = Get-ZKContext
$mods = @($Config.windhawk.mods) | Where-Object { $_ -and $_.id }
# El asistente indica que mods cambiaron; Install.cmd (sin applyOnly) los aplica todos
if ($null -ne $Config.windhawk.applyOnly) {
    $only = @($Config.windhawk.applyOnly)
    $mods = @($mods | Where-Object { $_.id -in $only })
    if (-not $mods) { Write-Step 'Ningun mod de Windhawk ha cambiado' -Level Skip; return }
}
if (-not $mods) { Write-Step 'No hay mods de Windhawk configurados' -Level Skip; return }
$wanted = @($mods | Where-Object { $null -eq $_.enabled -or $_.enabled })

$info = Get-WindhawkInfo
if (-not $wanted -and -not $info.Cli) { Write-Step 'Solo hay mods desactivados y Windhawk no esta instalado; nada que hacer' -Level Skip; return }
if ($wanted) { Install-Windhawk }
if ($ctx.DryRun -and -not (Get-WindhawkInfo).Cli) {
    foreach ($m in $mods) { Write-Step "Mod $($m.id)" -Level Skip }
    return
}

# Archivos que usan los mods (por ejemplo, imagenes de orbs): se copian donde el mod los busca
foreach ($f in @($Config.windhawk.files)) {
    if (-not $f -or -not $f.from -or -not $f.to) { continue }
    $src = Join-Path $Root $f.from
    $dst = [Environment]::ExpandEnvironmentVariables($f.to)
    if (-not (Test-Path $src)) { Write-Step "No existe $($f.from)" -Level Warn; continue }
    if ($ctx.DryRun) { Write-Step "Copiar $($f.from) -> $dst" -Level Skip; continue }
    New-Item -ItemType Directory -Force -Path (Split-Path $dst) | Out-Null
    Copy-Item $src $dst -Force
    Write-Step "Imagen lista: $([IO.Path]::GetFileName($dst))" -Level Ok
}

Backup-Windhawk -Path (Join-Path $ctx.BackupDir 'windhawk-before.zip')
$installed = if ($ctx.DryRun) { @() } else { Get-WindhawkModList }

# Translucent Windows cambia los colores de sistema: copia de antes de activarlo por primera vez
# (para deshacer y para quitar restos del cristal cuando se desactiva)
$tw = $mods | Where-Object { $_.id -eq 'translucent-windows' } | Select-Object -First 1
$colorsBaseline = Join-Path $ctx.CacheDir 'colors-before-translucent.reg'
if ($tw) {
    Backup-RegistryKey -Path 'HKCU:\Control Panel\Colors'
    $twOn = $null -eq $tw.enabled -or [bool]$tw.enabled
    if ($twOn -and 'translucent-windows' -notin $installed -and -not (Test-Path $colorsBaseline) -and -not $ctx.DryRun) {
        & reg.exe export 'HKEY_CURRENT_USER\Control Panel\Colors' $colorsBaseline /y | Out-Null
    }
}

function Resolve-ZKModPaletteTokens($Settings, $Palette) {
    if (-not $Settings) { return $Settings }
    $p = @{
        primary   = if ($Palette -and $Palette.primary)   { [string]$Palette.primary }   else { '#7AA2F7' }
        secondary = if ($Palette -and $Palette.secondary) { [string]$Palette.secondary } else { '#BB9AF7' }
        highlight = if ($Palette -and $Palette.highlight) { [string]$Palette.highlight } else { '#7DCFFF' }
        text      = if ($Palette -and $Palette.text)      { [string]$Palette.text }      else { '#C0CAF5' }
        base      = if ($Palette -and $Palette.base)      { [string]$Palette.base }      else { '#1A1B26' }
    }
    $out = [ordered]@{}
    $keys = if ($Settings -is [Collections.IDictionary]) { @($Settings.Keys) } else { @($Settings.PSObject.Properties | ForEach-Object { $_.Name }) }
    foreach ($k in $keys) {
        $v = if ($Settings -is [Collections.IDictionary]) { $Settings[$k] } else { $Settings.PSObject.Properties[$k].Value }
        if ($v -is [string] -and $v -match '\{(primary|secondary|highlight|text|base)\}') {
            $v = $v -replace '\{primary\}', $p.primary -replace '\{secondary\}', $p.secondary -replace '\{highlight\}', $p.highlight -replace '\{text\}', $p.text -replace '\{base\}', $p.base
        }
        $out[$k] = $v
    }
    $out
}

function Invoke-ModStep($m) {
    $enabled = if ($null -ne $m.enabled) { [bool]$m.enabled } else { $true }
    try {
        $resolvedSettings = Resolve-ZKModPaletteTokens -Settings $m.settings -Palette $Config.palette
        if (Set-WindhawkMod -Id $m.id -Settings $resolvedSettings -Enabled $enabled -Installed $installed) {
            Add-Content (Join-Path $ctx.BackupDir 'windhawk-added-mods.txt') $m.id -Encoding UTF8
        }
    } catch { Write-Step "Mod $($m.id): $($_.Exception.Message)" -Level Error }
}

# Todos los mods menos el de iconos. Se escriben CON EL EXPLORADOR CERRADO (en el único reinicio del final): cambiar
# en caliente varios mods que se inyectan en explorer.exe (estilos del Explorador, menús, cristal, barra, reloj...)
# con una ventana del Explorador abierta lo tumbaba con «Exception Processing Message 0xc0000005».
$restMods = @($mods | Where-Object { $_.id -ne 'icon-resource-redirect' })
$twOff = $tw -and $null -ne $tw.enabled -and -not [bool]$tw.enabled
if ($ctx.DryRun) {
    foreach ($m in $restMods) { Invoke-ModStep $m }
    if ($twOff) { Restore-SystemColors -Baseline $colorsBaseline }
} elseif ($restMods.Count) {
    $global:ZKPendingMods = @{
        Installed     = $installed
        AddedFile     = (Join-Path $ctx.BackupDir 'windhawk-added-mods.txt')
        RestoreColors = $(if ($twOff) { $colorsBaseline } else { $null })
        Mods          = @(foreach ($m in $restMods) {
            @{ Id = [string]$m.id; Enabled = $(if ($null -ne $m.enabled) { [bool]$m.enabled } else { $true })
               Settings = (Resolve-ZKModPaletteTokens -Settings $m.settings -Palette $Config.palette) } })
    }
    Write-Step "$($restMods.Count) mod(s) de Windhawk: se aplican con el Explorador cerrado, en el reinicio del final" -Level Ok
}

# Iconos: el mod pregunta si vaciar la cache cuando cambia el pack con el Explorador abierto.
# Para que no pregunte: se cierra el Explorador, se cambia el pack, se vacia la cache y se vuelve a abrir.
$icon = $mods | Where-Object { $_.id -eq 'icon-resource-redirect' } | Select-Object -First 1
if ($icon) {
    $iconSet  = ConvertTo-Hashtable $icon.settings
    $newTheme = $iconSet['iconTheme']
    # Packs de VSThemes compilados a DLL local: el cambio esta en la redireccion, no en iconTheme
    $newRedir = [string]$iconSet['redirectionResourcePaths[0].redirect']
    $enabled  = $null -eq $icon.enabled -or [bool]$icon.enabled
    $isInst   = -not $ctx.DryRun -and 'icon-resource-redirect' -in $installed
    $current  = if ($isInst) { Get-WindhawkModSetting -Id 'icon-resource-redirect' -Key 'iconTheme' } else { $null }
    $curRedir = if ($isInst) { [string](Get-WindhawkModSetting -Id 'icon-resource-redirect' -Key 'redirectionResourcePaths[0].redirect') } else { '' }
    $changes  = -not ('icon-resource-redirect' -in $installed) -or ($enabled -and ([string]$current -ne [string]$newTheme -or $curRedir -ne $newRedir)) -or -not $enabled
    if ($changes -and -not $ctx.DryRun) {
        # Se hace en el unico reinicio del Explorador, al final (ver Restart-Explorer / Invoke-PendingIconChange)
        Write-Step 'Pack de iconos: se cambia al reiniciar el Explorador, al final' -Level Ok
        $global:ZKPendingIcon = @{ Settings = $icon.settings; Enabled = $enabled; Installed = $installed
                                   AddedFile = (Join-Path $ctx.BackupDir 'windhawk-added-mods.txt') }
    } elseif ($changes) { Invoke-ModStep $icon; Clear-IconCache }
    else { Write-Step "Pack de iconos sin cambios ($(($newTheme -split '\|')[0]))" -Level Skip }
}

Hide-Windhawk
Restart-ShellHosts
