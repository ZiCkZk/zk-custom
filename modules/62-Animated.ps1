# 62-Animated.ps1 - fondos animados y salvapantallas con Lively Wallpaper (libre, GPL-3.0), en segundo plano.
# Los fondos "aurora", "constelacion"... son paginas HTML propias que toman los colores de tu paleta.
# config.json -> animated: { "style": "aurora" | "none" | "video", "file": "assets/animated/mi-video.mp4",
#                            "hideLively": true, "screensaver": true, "saverMinutes": 10 }
param($Config, $Root)

$a = $Config.animated
if (-not $a -or -not $a.style) { Write-Step 'No hay fondo animado elegido' -Level Skip; return }
$ctx = Get-ZKContext
$desk = 'HKCU:\Control Panel\Desktop'

function Get-LivelyCu {
    # Lively 1.x trae Livelycu.exe (utilidad de línea de comandos). En Lively 2.x ya no existe: el propio Lively.exe
    # acepta los mismos comandos (setwp, closewp...). Se busca primero Livelycu.exe y, si no, Lively.exe.
    $dirs = @("$env:LOCALAPPDATA\Programs\Lively Wallpaper", "$env:ProgramFiles\Lively Wallpaper", "${env:ProgramFiles(x86)}\Lively Wallpaper")
    foreach ($n in 'Livelycu.exe', 'Lively.exe') {
        $hit = $dirs | ForEach-Object { Join-Path $_ $n } | Where-Object { Test-Path $_ } | Select-Object -First 1
        if ($hit) { return $hit }
    }
    $null
}

function Set-LivelyScreensaver([bool]$On) {
    # Salvapantallas de Lively: archivo .scr oficial en C:\Windows + ajustes de salvapantallas de Windows
    $scr = Join-Path $env:WINDIR 'Lively.scr'
    $cur = (Get-ItemProperty $desk -ErrorAction SilentlyContinue).'SCRNSAVE.EXE'
    if (-not $On) {
        if ($cur -and $cur -like '*Lively*') { Remove-RegValue -Path $desk -Name 'SCRNSAVE.EXE'; Set-RegValue $desk 'ScreenSaveActive' '0' -Type String; Write-Step 'Salvapantallas de Lively desactivado' -Level Ok }
        return
    }
    if ($ctx.DryRun) { Write-Step "Salvapantallas animado tras $($a.saverMinutes) min" -Level Skip; return }
    if (-not (Test-Path -LiteralPath $scr)) {
        $a = Get-GitHubReleaseAsset -Repo 'rocksdanister/lively' -Pattern '^lively_utility_screensaver\.zip$'
        if (-not $a.Sha256) { throw 'Fail-Closed: GitHub no publica SHA-256 para lively_utility_screensaver.zip; no se instala Lively.scr sin verificacion.' }
        $zip = Save-Download -Url $a.Url -FileName $a.Name -Sha256 $a.Sha256 -Size $a.Size -RequireSha256
        $tmp = Join-Path $ctx.CacheDir 'lively-scr'
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force }
        try {
            Expand-Archive -LiteralPath $zip -DestinationPath $tmp -Force
            $file = Get-ChildItem -LiteralPath $tmp -Recurse -Filter '*.scr' -File | Select-Object -First 1
            if (-not $file) { throw 'El paquete del salvapantallas de Lively no trae ningun .scr' }
            $sig = Get-AuthenticodeSignature -LiteralPath $file.FullName
            if (-not $sig -or $sig.Status -ne 'Valid') {
                $st = if ($sig) { $sig.Status } else { 'Unknown' }
                throw "Fail-Closed: Lively.scr no tiene una firma Authenticode valida (estado: $st). Instalacion abortada."
            }
            Copy-Item -LiteralPath $file.FullName -Destination $scr -Force
            Register-CreatedFile $scr
        } finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    $min = if ($a.saverMinutes) { [int]$a.saverMinutes } else { 10 }
    Set-RegValue $desk 'SCRNSAVE.EXE' $scr -Type String
    Set-RegValue $desk 'ScreenSaveActive' '1' -Type String
    Set-RegValue $desk 'ScreenSaveTimeOut' ([string]($min * 60)) -Type String
    Update-SystemParameter -Action 0x0011   # SPI_SETSCREENSAVEACTIVE: Windows relee el ajuste
    Write-Step "Salvapantallas animado tras $min min de inactividad" -Level Ok
}

$cu = Get-LivelyCu
if ($a.style -eq 'none') {
    if ($cu -and -not $ctx.DryRun) { & $cu closewp --monitor -1 2>$null | Out-Null; Write-Step 'Fondo animado quitado' -Level Ok }
    else { Write-Step 'Sin fondo animado' -Level Skip }
    Set-LivelyScreensaver $false
    return
}

if (-not $cu) {
    $caps = if (Get-Command Get-ZKOsCapabilities -ErrorAction SilentlyContinue) { Get-ZKOsCapabilities } else { $null }
    if ($caps -and -not $caps.HasWinget) {
        Write-Step 'Lively Wallpaper no esta instalado y winget no esta disponible en este equipo; instala Lively manualmente o usa un paquete offline en vendor\.' -Level Warn
        return
    }
    Install-App -Id 'rocksdanister.LivelyWallpaper' -Name 'Lively Wallpaper'
    $cu = Get-LivelyCu
}
if ($ctx.DryRun) { Write-Step "Fondo animado '$($a.style)' con Lively (en segundo plano)" -Level Skip; Set-LivelyScreensaver ([bool]$a.screensaver); return }
if (-not $cu) { throw 'Lively Wallpaper no se ha podido instalar (no aparece Lively.exe ni Livelycu.exe).' }

# Lively se abre sin permisos de administrador (a traves del Explorador) y arranca con Windows
$exe = Join-Path (Split-Path $cu) 'Lively.exe'
if (-not (Get-Process Lively -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath $exe)) {
    $safeExe = $exe -replace '"', ''
    Start-Process explorer.exe -ArgumentList "`"$safeExe`""
    for ($i = 0; $i -lt 30 -and -not (Get-Process Lively -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 500 }
    Start-Sleep -Seconds 3
}
if (Test-Path -LiteralPath $exe) { Set-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' 'ZK-Custom Lively' "`"$exe`"" -Type String }

$dir = Join-Path $env:LOCALAPPDATA 'ZK-Custom\animated'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
if ($a.style -eq 'video') {
    if (-not $a.file) { Write-Step 'Elige un video o GIF en el asistente (Fondo animado > Ajustes)' -Level Warn; return }
    $src = Join-Path $Root $a.file
    if (-not (Test-Path -LiteralPath $src)) { Write-Step "No existe $($a.file)" -Level Warn; return }
    $target = Join-Path $dir ([IO.Path]::GetFileName($src))
    Copy-Item -LiteralPath $src -Destination $target -Force
} else {
    # Pagina HTML con los colores de la paleta
    $p = $Config.palette
    $html = Get-Content (Join-Path $Root 'catalog\animated\template.html') -Raw -Encoding UTF8
    foreach ($kv in @(@('%BASE%', $p.base), @('%SURFACE%', $p.surface), @('%PRIMARY%', $p.primary), @('%SECONDARY%', $p.secondary), @('%HIGHLIGHT%', $p.highlight), @('%TEXT%', $p.text), @('%STYLE%', $a.style))) {
        $html = $html.Replace($kv[0], [string]$kv[1])
    }
    $wdir = Join-Path $dir ("$($a.style)-" + ($p.primary.TrimStart('#')))
    New-Item -ItemType Directory -Force -Path $wdir | Out-Null
    [IO.File]::WriteAllText((Join-Path $wdir 'index.html'), $html, (New-Object Text.UTF8Encoding($false)))
    $info = [ordered]@{ AppVersion = '1.0.0.0'; Title = "ZK-Custom $($a.style)"; Desc = 'Fondo animado de ZK-Custom'; Author = 'ZK-Custom'; License = ''; Contact = ''; Type = 1; FileName = 'index.html'; Arguments = $null; IsAbsolutePath = $false }
    [IO.File]::WriteAllText((Join-Path $wdir 'LivelyInfo.json'), (ConvertTo-Json $info), (New-Object Text.UTF8Encoding($false)))
    $target = Join-Path $wdir 'index.html'
}
& $cu setwp --file "$target" 2>&1 | Out-Null
Set-Content -Path (Join-Path $ctx.BackupDir 'animated-set.txt') -Value $target -Encoding UTF8
# En segundo plano: se oculta la ventana de Lively (sigue en la bandeja como servicio del fondo)
if ($a.hideLively -ne $false) { Start-Sleep -Seconds 2; & $cu app --showApp false 2>&1 | Out-Null }
Write-Step "Fondo animado: $($a.style) (Lively en segundo plano)" -Level Ok
Set-LivelyScreensaver ([bool]$a.screensaver)
