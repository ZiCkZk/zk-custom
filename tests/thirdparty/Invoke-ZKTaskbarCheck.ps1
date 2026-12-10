#Requires -Version 5.1
<#
.SYNOPSIS
    Comprueba la barra de tareas REAL (Shell_TrayWnd) tal como la deja ZK-Custom: boton Inicio, iconos de las apps y
    bandeja visibles y sin truncar (BUG-003: un tema de la barra dejo Windows sin Inicio ni iconos).
.DESCRIPTION
    Solo observa: no abre ventanas, no cambia ajustes y no toca config.json, profiles\ ni backups\.
      1. Geometria: Shell_TrayWnd ocupa el ancho del monitor y tiene altura util.
      2. UI Automation: existe el boton Inicio, hay botones de apps y de la bandeja dentro de la barra.
      3. Pixeles: cada boton tiene un icono PINTADO (contraste de tinta). Un tema puede dejar el boton en el arbol de UIA
         con el icono oculto (Visibility=Collapsed): solo la medida de la pantalla compuesta lo detecta.
      4. OCR: el indicador de idioma no aparece truncado ("ESP...").
.EXAMPLE
    powershell -STA -ExecutionPolicy Bypass -File tests\thirdparty\Invoke-ZKTaskbarCheck.ps1
#>
param(
    # Icono pintado: el contraste entre el icono y el fondo del boton. Un boton vacio da ~1,0:1.
    [ValidateRange(1.0, 21.0)][double]$MinIconContrast = 1.5,
    # Fraccion minima de botones de apps con icono pintado (tolera un boton a mitad de animacion)
    [ValidateRange(0.0, 1.0)][double]$MinAppsWithIcon = 0.8
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$OutDir = Join-Path $Root 'cache\thirdparty'
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Add-Type -AssemblyName System.Drawing, System.Windows.Forms, UIAutomationClient, UIAutomationTypes
if (-not ('ZKThird.Native' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'ThirdPartyNative.cs') -ReferencedAssemblies System.Drawing, System.Windows.Forms
}
Import-Module (Join-Path $Root 'tests\lib\WinOcr.psm1') -Force -DisableNameChecking
[void][ZKThird.Native]::EnablePerMonitorDpi()   # rectangulos de UIA y captura en pixeles fisicos

$results = New-Object System.Collections.ArrayList
function Add-TaskbarResult([string]$Check, [string]$Status, [string]$Detail) {
    [void]$results.Add([pscustomobject]@{ Check = $Check; Status = $Status; Detail = $Detail })
    $color = @{ PASS = 'Green'; FAIL = 'Red'; 'PENDIENTE-1A1' = 'Yellow' }[$Status]
    Write-Host ('  [{0,-13}] {1}: {2}' -f $Status, $Check, $Detail) -ForegroundColor $color
}

Write-Host '=== ZK-Custom :: Barra de tareas real (Shell_TrayWnd) ===' -ForegroundColor Magenta
$sw = [Diagnostics.Stopwatch]::StartNew()
$tray = [ZKThird.Native]::TopWindows(0, 'Shell_TrayWnd') | Select-Object -First 1
if (-not $tray) {
    Add-TaskbarResult 'barra presente' 'FAIL' 'no existe Shell_TrayWnd (Explorador cerrado o colgado)'
} else {
    $tb = $tray.WindowRect
    $screen = [Windows.Forms.Screen]::FromHandle($tray.Hwnd).Bounds
    $geoOk = ($tb.Width -ge [int]($screen.Width * 0.9)) -and ($tb.Height -ge 32)
    Add-TaskbarResult 'geometria' $(if ($geoOk) { 'PASS' } else { 'FAIL' }) "barra $($tb.Width)x$($tb.Height) en un monitor de $($screen.Width)x$($screen.Height)"

    $bmp = [ZKThird.Native]::CaptureScreen($tb)
    try {
        $bmp.Save((Join-Path $OutDir 'taskbar.png'), [Drawing.Imaging.ImageFormat]::Png)
        $local = { param($r) [Drawing.Rectangle]::new([int]$r.X - $tb.X, [int]$r.Y - $tb.Y, [int]$r.Width, [int]$r.Height) }
        $inside = { param($r) $r.Width -ge 8 -and $r.Height -ge 8 -and $r.X -ge $tb.X -and $r.Right -le $tb.Right + 1 -and $r.Y -ge $tb.Y - 1 -and $r.Bottom -le $tb.Bottom + 1 }
        $ink = { param($r) [ZKThird.Metrics]::InkContrast($bmp, (& $local $r), 0) }

        $uiRoot = [Windows.Automation.AutomationElement]::FromHandle($tray.Hwnd)
        $all = @($uiRoot.FindAll([Windows.Automation.TreeScope]::Descendants, [Windows.Automation.Condition]::TrueCondition))
        $els = @($all | ForEach-Object { $c = $_.Current; [pscustomobject]@{ Id = $c.AutomationId; Cls = $c.ClassName; Name = $c.Name; Rect = $c.BoundingRectangle } })

        # Boton Inicio
        $start = $els | Where-Object { $_.Id -eq 'StartButton' } | Select-Object -First 1
        if (-not $start) { Add-TaskbarResult 'boton Inicio' 'FAIL' 'UI Automation no encuentra el boton Inicio (StartButton)' }
        elseif (-not (& $inside $start.Rect)) { Add-TaskbarResult 'boton Inicio' 'FAIL' "fuera de la barra o sin tamano: $($start.Rect)" }
        else {
            $c = & $ink $start.Rect
            Add-TaskbarResult 'boton Inicio' $(if ($c -ge $MinIconContrast) { 'PASS' } else { 'FAIL' }) "icono pintado ${c}:1 (min ${MinIconContrast}:1) en $($start.Rect)"
        }

        # Iconos de las apps (ancladas y abiertas)
        $apps = @($els | Where-Object { $_.Cls -eq 'Taskbar.TaskListButtonAutomationPeer' -and (& $inside $_.Rect) })
        if (-not $apps.Count) { Add-TaskbarResult 'iconos de apps' 'FAIL' 'no hay ningun boton de app visible dentro de la barra' }
        else {
            $drawn = @($apps | Where-Object { (& $ink $_.Rect) -ge $MinIconContrast })
            $ratio = $drawn.Count / $apps.Count
            $empty = @($apps | Where-Object { $_ -notin $drawn } | Select-Object -First 3 | ForEach-Object { ($_.Name -split "`n")[0] })
            Add-TaskbarResult 'iconos de apps' $(if ($ratio -ge $MinAppsWithIcon) { 'PASS' } else { 'FAIL' }) ("{0}/{1} con icono pintado{2}" -f $drawn.Count, $apps.Count, $(if ($empty) { "; vacios: $($empty -join ', ')" }))
        }

        # Bandeja del sistema
        $trayBtns = @($els | Where-Object { $_.Id -eq 'SystemTrayIcon' -and $_.Cls -ne 'SystemTray.ShowDesktopButton' -and (& $inside $_.Rect) })
        if (-not $trayBtns.Count) { Add-TaskbarResult 'bandeja' 'FAIL' 'no hay iconos de la bandeja visibles dentro de la barra' }
        else {
            $drawnT = @($trayBtns | Where-Object { (& $ink $_.Rect) -ge $MinIconContrast })
            Add-TaskbarResult 'bandeja' $(if ($drawnT.Count -eq $trayBtns.Count) { 'PASS' } else { 'FAIL' }) "$($drawnT.Count)/$($trayBtns.Count) iconos de la bandeja pintados"
        }

        # Indicador de idioma sin truncar (OCR sobre la zona ampliada x3)
        $lang = $els | Where-Object { $_.Id -eq 'SystemTrayIcon' -and $_.Name -match '(?i)^Indicador de entrada|^Input Indicator' } | Select-Object -First 1
        if (-not $lang) { Add-TaskbarResult 'idioma sin truncar' 'PENDIENTE-1A1' 'no hay indicador de idioma en la bandeja (un solo idioma)' }
        elseif (-not (Test-ZKOcrAvailable)) { Add-TaskbarResult 'idioma sin truncar' 'PENDIENTE-1A1' 'OCR de Windows no disponible' }
        else {
            $crop = $bmp.Clone((& $local $lang.Rect), $bmp.PixelFormat)
            $big = [ZKThird.Native]::Upscale($crop, 3)
            $p = Join-Path $OutDir 'taskbar-idioma.png'; $big.Save($p, [Drawing.Imaging.ImageFormat]::Png); $big.Dispose(); $crop.Dispose()
            $txt = ((Read-ZKOcrText -Path $p) -replace '\s+', ' ').Trim()
            if (-not $txt) { Add-TaskbarResult 'idioma sin truncar' 'PENDIENTE-1A1' 'el OCR no leyo nada en el indicador de idioma' }
            else { Add-TaskbarResult 'idioma sin truncar' $(if ($txt -match '\.\.\.|…') { 'FAIL' } else { 'PASS' }) "OCR: '$txt'" }
        }
    } finally { $bmp.Dispose() }
}

$fail = @($results | Where-Object Status -eq 'FAIL').Count
$md = @('# Barra de tareas real (Shell_TrayWnd)', '', "Generado: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') · captura: ``cache\thirdparty\taskbar.png``", '',
        '| Comprobacion | Resultado | Detalle |', '|---|---|---|')
$md += $results | ForEach-Object { "| $($_.Check) | ``$($_.Status)`` | $($_.Detail -replace '\|', '/') |" }
[IO.File]::WriteAllText((Join-Path $OutDir 'taskbar-report.md'), ($md -join "`r`n"), (New-Object Text.UTF8Encoding($false)))
Write-Host ("RESUMEN: {0} comprobaciones | PASS {1} | FAIL {2} | PENDIENTE-1A1 {3} | {4:N1} s | informe: cache\thirdparty\taskbar-report.md" -f $results.Count,
    @($results | Where-Object Status -eq 'PASS').Count, $fail, @($results | Where-Object Status -eq 'PENDIENTE-1A1').Count, $sw.Elapsed.TotalSeconds)
exit $(if ($fail) { 1 } else { 0 })
