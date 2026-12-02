# 50-Fonts.ps1 - instala fuentes solo para tu usuario (no toca C:\Windows\Fonts)
# Admite origenes remotos (source: github/url) y locales portables (localDir / file en assets\bundle\fonts o assets\imported\fonts).
param($Config, $Root)

$fonts = @($Config.fonts) | Where-Object { $_ -and ($_.source -or $_.localDir -or $_.file) }
if (-not $fonts) { Write-Step 'No hay fuentes configuradas' -Level Skip; return }
$ctx     = Get-ZKContext
$baseLocal = if ($ctx -and $ctx.UserLocalAppData) { $ctx.UserLocalAppData } else { $env:LOCALAPPDATA }
$destDir = Join-Path $baseLocal 'Microsoft\Windows\Fonts'
$regKey  = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'

foreach ($f in $fonts) {
    $files = @()
    if ($f.localDir -or $f.file) {
        $rel = if ($f.localDir) { [string]$f.localDir } else { [string]$f.file }
        $localPath = if ([IO.Path]::IsPathRooted($rel)) { $rel } else { Join-Path $Root $rel }
        if ($ctx.DryRun) { Write-Step "Instalar $($f.family) desde ruta local '$rel'" -Level Skip; continue }
        if (-not (Test-Path -LiteralPath $localPath)) { Write-Step "$($f.family): no existe la ruta local '$localPath'" -Level Warn; continue }
        if (Test-Path -LiteralPath $localPath -PathType Container) {
            $files = @(Get-ChildItem -LiteralPath $localPath -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension.ToLowerInvariant() -in '.ttf', '.otf' })
        } elseif ($localPath -match '\.zip$') {
            $files = @(Get-ChildItem -LiteralPath (Expand-ToCache -ZipPath $localPath -Name $f.family) -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension.ToLowerInvariant() -in '.ttf', '.otf' })
        } else {
            $files = @(Get-Item -LiteralPath $localPath)
        }
    } else {
        $zip = Get-Resource -Spec $f
        if ($ctx.DryRun) { Write-Step "Instalar $($f.family) desde $([IO.Path]::GetFileName($zip))" -Level Skip; continue }
        $files = if ($zip -match '\.zip$') { @(Get-ChildItem -LiteralPath (Expand-ToCache -ZipPath $zip -Name $f.family) -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension.ToLowerInvariant() -in '.ttf', '.otf' }) } else { @(Get-Item -LiteralPath $zip) }
    }
    $all = @($files)
    if ($f.filter) { $files = @($all | Where-Object { $_.Name -match $f.filter }) }
    # Si el pack cambio de nombres, se toman las variantes normales (no Mono/Propo) de Nerd Font
    if (-not $files) { $files = @($all | Where-Object { $_.Name -match 'NerdFont-' -and $_.Name -notmatch 'NerdFont(Mono|Propo)-' }) }
    if (-not $files -and ($f.localDir -or $f.file)) { $files = $all }
    if (-not $files) { Write-Step "$($f.family): ningun archivo coincide con el filtro '$($f.filter)'" -Level Warn; continue }
    # El nombre real de la familia se lee del archivo, para que la terminal la encuentre siempre
    $pfc = $null
    try {
        Add-Type -AssemblyName System.Drawing
        $pfc = New-Object Drawing.Text.PrivateFontCollection
        $pfc.AddFontFile(($files | Select-Object -First 1).FullName)
        $real = $pfc.Families[0].Name
        if ($real -and $real -ne $f.family) { Write-Step "Familia detectada: $real" -Level Ok; if ($Config.terminal -and $Config.terminal.font -eq $f.family) { $Config.terminal.font = $real } }
    } catch { } finally {
        if ($pfc) { try { $pfc.Dispose() } catch { } }
    }
    New-Item -ItemType Directory -Force -Path $destDir | Out-Null
    foreach ($file in $files) {
        $target = Join-Path $destDir $file.Name
        if (-not (Test-Path -LiteralPath $target)) { Copy-Item -LiteralPath $file.FullName -Destination $target -Force; Register-CreatedFile $target }
        $kind = if ($file.Extension.ToLowerInvariant() -eq '.otf') { 'OpenType' } else { 'TrueType' }
        Set-RegValue $regKey "$($file.BaseName) ($kind)" $target -Type String
        [void][ZKCustom.Native]::AddFontResource($target)
    }
    Write-Step "$($f.family): $(@($files).Count) archivos instalados" -Level Ok
}
Send-SettingChange -Message 0x001D   # WM_FONTCHANGE
