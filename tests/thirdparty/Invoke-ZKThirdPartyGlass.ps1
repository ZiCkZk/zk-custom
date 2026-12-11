#Requires -Version 5.1
<#
.SYNOPSIS
    Bateria de apps de terceros con cristal: comprueba que lo que ZK-Custom aplica a Windows (cristal de Windhawk)
    no deja ilegibles ni rotos los programas de otros. Mide el sistema TAL COMO ESTA (mods activos incluidos).
.DESCRIPTION
    Por cada fixture (una familia de ventana Win32) y por cada fondo solido controlado (negro y blanco):
      1. OCR de Windows sobre la PANTALLA COMPUESTA: los textos esperados tienen que poder leerse.
      2. Geometria DWM: el marco extendido (DWMWA_EXTENDED_FRAME_BOUNDS) queda dentro de GetWindowRect y,
         sobre fondo negro, no hay cristal pintado fuera del marco (halo).
      3. Bordes de controles: cada control tiene al menos un borde que se distingue del fondo de la ventana.
    Durante ~1 minuto se abren y cierran ventanas en pantalla: no uses el raton mientras tanto.
    Nunca acepta el dialogo de seguridad (lo cierra = Cancelar) y no toca config.json, profiles\ ni backups\.
.EXAMPLE
    powershell -STA -ExecutionPolicy Bypass -File tests\thirdparty\Invoke-ZKThirdPartyGlass.ps1
.EXAMPLE
    powershell -STA -ExecutionPolicy Bypass -File tests\thirdparty\Invoke-ZKThirdPartyGlass.ps1 -Only security-dialog
.EXAMPLE
    powershell -STA -ExecutionPolicy Bypass -File tests\thirdparty\Invoke-ZKThirdPartyGlass.ps1 -IncludeHeavyApps
#>
param(
    [string[]]$Only,
    # Incluye las apps reales pesadas (Ultimate Vocal Remover): fuera de la corrida rapida por defecto
    [switch]$IncludeHeavyApps,
    # Borde/marca: los botones nativos de Windows 11 en modo oscuro rondan 1,3-1,5:1; por debajo de 1,25:1 el control
    # es practicamente invisible (sintoma del BUG-002). No es el 3:1 de WCAG 1.4.11, que Windows tampoco cumple.
    [ValidateRange(1.0, 21.0)][double]$MinEdgeContrast = 1.25,
    [ValidateRange(1.0, 21.0)][double]$MinTextContrast = 4.5,
    [ValidateRange(0.0, 1.0)][double]$MaxHaloRatio = 0.05,
    # Imagen GDI (BUG-004): fraccion minima de pixeles con su color y diferencia maxima por canal
    [ValidateRange(0.0, 1.0)][double]$MinImageMatch = 0.9,
    [ValidateRange(0, 255)][int]$MaxImageColorDelta = 24,
    # Interior (BUG-006/007): diferencia media por canal de la misma zona sobre fondo negro y blanco. Por debajo es opaco
    # (fuera de la lista blanca, solo marco); por encima, cristal (lista blanca, #32770, TkTopLevel).
    [ValidateRange(1, 255)][int]$GlassDelta = 8,
    [ValidateRange(0.0, 1.0)][double]$HaloLum = 0.02
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$Work = Join-Path $Root 'cache\thirdparty'

Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type -Path (Join-Path $PSScriptRoot 'ThirdPartyNative.cs') -ReferencedAssemblies System.Drawing, System.Windows.Forms
[void][ZKThird.Native]::EnablePerMonitorDpi()   # antes de crear cualquier ventana
Import-Module (Join-Path $Root 'tests\lib\WinOcr.psm1') -Force -DisableNameChecking
. (Join-Path $PSScriptRoot 'Targets.ps1')
Import-Module (Join-Path $Root 'modules\Compat.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Windhawk.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'InteriorRule.psm1') -Force -DisableNameChecking

# BUG-009: efecto que Windhawk aplica DE VERDAD (no config.json), leido una vez y en solo lectura. Sin el, el interior
# de los objetivos 'efecto' sale PENDIENTE-1A1 (nunca PASS por suposicion).
$twId = $null; $twSettings = $null; $twError = ''
try { $twId = Get-ZKActiveTranslucentModId; if ($twId) { $twSettings = Get-WindhawkModSettings -Id $twId } else { $twError = 'Translucent Windows no esta activo en Windhawk' } }
catch { $twError = $_.Exception.Message }
if ($twId -and -not $twSettings) { $twError = "no se pudieron leer los ajustes de $twId" }
$modernBackdrop = [Environment]::OSVersion.Version.Build -ge 22621
$twGlobal = if ($twSettings) { Resolve-ZKTranslucentEffect -Settings $twSettings -ModernBackdrop $modernBackdrop -Process 'zk-sin-regla.exe' } else { '?' }

if (Test-Path -LiteralPath $Work) { Remove-Item -LiteralPath $Work -Recurse -Force }
New-Item -ItemType Directory -Force -Path $Work, $ThirdTmp | Out-Null
$results = New-Object System.Collections.Generic.List[object]
$families = New-Object System.Collections.Generic.List[object]
function Add-Result($t, [string]$bg, [string]$test, [string]$res, [string]$detail) {
    $results.Add([pscustomobject][ordered]@{ Objetivo = $t.Id; Familia = $t.Family; Fondo = $bg; Prueba = $test; Resultado = $res; Detalle = $detail })
    $color = @{ PASS = 'Green'; FAIL = 'Red'; 'NO-APLICA' = 'DarkCyan' }[$res]; if (-not $color) { $color = 'Yellow' }
    Write-Host ('  [{0,-13}] {1,-16} {2,-6} {3}: {4}' -f $res, $t.Id, $bg, $test, $detail) -ForegroundColor $color
}

$ocrOk = Test-ZKOcrAvailable
$backdrops = @(@{ Name = 'negro'; Color = [System.Drawing.Color]::Black }, @{ Name = 'blanco'; Color = [System.Drawing.Color]::White })
$sw = [Diagnostics.Stopwatch]::StartNew()
Write-Host '=== ZK-Custom :: Bateria de apps de terceros con cristal (no uses el raton ~1 min) ===' -ForegroundColor Magenta
Write-Host $(if ($twSettings) { "Efecto activo: $twGlobal ($twId)" } else { "Efecto activo: desconocido ($twError)" }) -ForegroundColor Cyan

foreach ($t in $ThirdTargets) {
    if ($Only -and $t.Id -notin $Only) { continue }
    if ($t.Heavy -and -not $IncludeHeavyApps) { continue }
    $ctx = @{ Skip = $null; Hwnd = [IntPtr]::Zero }
    try {
        if ($t.Prepare) { . $t.Prepare }
        if ($ctx.Skip) { Add-Result $t '-' 'arranque' 'PENDIENTE-1A1' $ctx.Skip; continue }
        . $t.Start
        $until = [DateTime]::UtcNow.AddSeconds(15)
        while ($ctx.Hwnd -eq [IntPtr]::Zero -and [DateTime]::UtcNow -lt $until) { [ZKThird.Native]::Pump(250); $ctx.Hwnd = [IntPtr](. $t.Find) }
        if ($ctx.Hwnd -eq [IntPtr]::Zero) { Add-Result $t '-' 'arranque' 'PENDIENTE-1A1' 'la ventana no aparecio en 15 s'; continue }
        $ctx.InitialRect = ([ZKThird.Native]::Describe($ctx.Hwnd)).WindowRect
        $sz = if ($t.Size) { $t.Size } else { @(0, 0) }
        [ZKThird.Native]::Move($ctx.Hwnd, 160, 160, $sz[0], $sz[1])
        [ZKThird.Native]::Pump(1200)   # dejar que la app y el mod repinten tras mover

        $wi = [ZKThird.Native]::Describe($ctx.Hwnd)
        $childClasses = @([ZKThird.Native]::Children($ctx.Hwnd) | ForEach-Object { $_.Class } | Sort-Object -Unique) -join ', '
        $families.Add([pscustomobject][ordered]@{ Objetivo = $t.Id; Clase = $wi.Class; Popup = $wi.IsPopup; Titulo = $wi.HasCaption
            Estilo = ('0x{0:X8}' -f $wi.Style); EstiloEx = ('0x{0:X8}' -f $wi.ExStyle); Hijos = $childClasses; Bug = $t.Bug })

        # Geometria DWM (independiente del fondo)
        $inside = $wi.WindowRect.Contains($wi.FrameBounds)
        Add-Result $t '-' 'marco DWM dentro de la ventana' $(if ($inside) { 'PASS' } else { 'FAIL' }) "ventana=$($wi.WindowRect) marco=$($wi.FrameBounds)"

        $probe = @{}
        foreach ($bd in $backdrops) {
            $form = New-Object ZKThird.Backdrop($bd.Color, [System.Drawing.Rectangle]::Inflate($wi.WindowRect, 60, 60))
            $bmp = $null; $big = $null
            try {
                $form.Show(); [ZKThird.Native]::Stack($ctx.Hwnd, $form.Handle)
                # La ventana tiene que estar ACTIVA: acrilico/Mica no se pintan en ventanas inactivas
                $active = $false
                for ($a = 0; $a -lt 3 -and -not $active; $a++) { [void][ZKThird.Native]::Activate($ctx.Hwnd); [ZKThird.Native]::Pump(300); $active = [ZKThird.Native]::IsActive($ctx.Hwnd) }
                [ZKThird.Native]::Pump(700)
                $wi = [ZKThird.Native]::Describe($ctx.Hwnd)
                $cap = [System.Drawing.Rectangle]::Inflate($wi.WindowRect, 24, 24)
                $bmp = [ZKThird.Native]::CaptureScreen($cap)
                if (-not ($active -and [ZKThird.Native]::IsActive($ctx.Hwnd))) {
                    Add-Result $t $bd.Name 'ventana activa' 'PENDIENTE-1A1' 'Windows no dejo activar la ventana (foco en otra app): sin activar, el cristal no se pinta y la medida no vale'
                    continue
                }
                $png = Join-Path $Work "$($t.Id)-$($bd.Name).png"; $bmp.Save($png, [System.Drawing.Imaging.ImageFormat]::Png)
                if ($t.Probe) {   # zona vacia del interior, en fracciones de la ventana
                    $pr = $t.Probe; $wr = $wi.WindowRect
                    $probe[$bd.Name] = [ZKThird.Metrics]::MeanColor($bmp, (New-Object System.Drawing.Rectangle ([int]($wr.Left + $wr.Width * $pr[0]) - $cap.Left), ([int]($wr.Top + $wr.Height * $pr[1]) - $cap.Top), ([int]($wr.Width * ($pr[2] - $pr[0]))), ([int]($wr.Height * ($pr[3] - $pr[1])))))
                }
                $frameLocal = New-Object System.Drawing.Rectangle ($wi.FrameBounds.X - $cap.Left), ($wi.FrameBounds.Y - $cap.Top), $wi.FrameBounds.Width, $wi.FrameBounds.Height

                # 1. OCR: el texto tiene que poder leerse
                if ($ocrOk) {
                    $big = [ZKThird.Native]::Upscale($bmp, 2)
                    $ocrPng = Join-Path $Work "$($t.Id)-$($bd.Name).ocr.png"; $big.Save($ocrPng, [System.Drawing.Imaging.ImageFormat]::Png)
                    $text = Read-ZKOcrText -Path $ocrPng
                    if (@(Test-ZKOcrExpected -OcrText $text -Expected $t.Expected).Count) {
                        # BUG-005: segunda lectura en negativo (el OCR se salta texto claro en botones sobre fondo oscuro)
                        $neg = [ZKThird.Native]::Invert($big)
                        try { $negPng = Join-Path $Work "$($t.Id)-$($bd.Name).ocr-neg.png"; $neg.Save($negPng, [System.Drawing.Imaging.ImageFormat]::Png) } finally { $neg.Dispose() }
                        $text = $text + "`n" + (Read-ZKOcrText -Path $negPng)
                    }
                    if (@(Test-ZKOcrExpected -OcrText $text -Expected $t.Expected).Count -and $t.Controls) {
                        # Tercera lectura: control a control (el OCR descarta palabras sueltas dentro de un recuadro)
                        $cc = . $t.Controls; $k = 0
                        foreach ($cn in @($cc.Keys)) {
                            $c0 = $cc[$cn].Rect
                            $cr = [System.Drawing.Rectangle]::Intersect((New-Object System.Drawing.Rectangle ($c0.X - $cap.Left - 6), ($c0.Y - $cap.Top - 6), ($c0.Width + 12), ($c0.Height + 12)), (New-Object System.Drawing.Rectangle 0, 0, $bmp.Width, $bmp.Height))
                            if ($cr.Width -lt 8 -or $cr.Height -lt 8) { continue }
                            $crop = $bmp.Clone($cr, $bmp.PixelFormat); $up = [ZKThird.Native]::Upscale($crop, 3)
                            try { $cp = Join-Path $Work "$($t.Id)-$($bd.Name).ocr-c$k.png"; $up.Save($cp, [System.Drawing.Imaging.ImageFormat]::Png); $k++ } finally { $crop.Dispose(); $up.Dispose() }
                            $text = $text + "`n" + (Read-ZKOcrText -Path $cp)
                        }
                    }
                    [IO.File]::WriteAllText((Join-Path $Work "$($t.Id)-$($bd.Name).ocr.txt"), $text, (New-Object Text.UTF8Encoding($false)))
                    $missing = @(Test-ZKOcrExpected -OcrText $text -Expected $t.Expected)
                    Add-Result $t $bd.Name 'texto legible (OCR)' $(if ($missing.Count) { 'FAIL' } else { 'PASS' }) $(if ($missing.Count) { "no se lee: $($missing -join ' ; ')" } else { "$($t.Expected.Count)/$($t.Expected.Count) textos leidos" })
                } else {
                    Add-Result $t $bd.Name 'texto legible (OCR)' 'PENDIENTE-1A1' 'no hay idioma de OCR de Windows instalado'
                }

                # 2. Halo: cristal pintado fuera del marco (solo fiable sobre negro: ahi la sombra de DWM no se ve)
                if ($bd.Name -eq 'negro') {
                    $halo = [ZKThird.Metrics]::HaloOverflow($bmp, $frameLocal, 2, 10, $HaloLum)
                    Add-Result $t $bd.Name 'sin cristal fuera del marco' $(if ($halo -le $MaxHaloRatio) { 'PASS' } else { 'FAIL' }) ('{0:P1} del anillo exterior pintado (max {1:P0})' -f $halo, $MaxHaloRatio)
                }

                # 3. Bordes de controles
                if ($t.Controls) {
                    $ctrls = . $t.Controls
                    foreach ($name in @($ctrls.Keys)) {
                        $c0 = $ctrls[$name].Rect; $r = New-Object System.Drawing.Rectangle ($c0.X - $cap.Left), ($c0.Y - $cap.Top), $c0.Width, $c0.Height
                        if ($ctrls[$name].Kind -eq 'image') {
                            # BUG-004: una imagen pintada con GDI tiene que verse con su color, sea cual sea el fondo
                            $v = [ZKThird.Metrics]::ColorMatch($bmp, $r, [System.Drawing.ColorTranslator]::FromHtml($ctrls[$name].Color), 4, $MaxImageColorDelta)
                            Add-Result $t $bd.Name "imagen visible: $name" $(if ($v -ge $MinImageMatch) { 'PASS' } else { 'FAIL' }) ('{0:P0} de pixeles con el color {1} (min {2:P0})' -f $v, $ctrls[$name].Color, $MinImageMatch)
                            continue
                        }
                        switch ($ctrls[$name].Kind) {
                            'text' { $v = [ZKThird.Metrics]::InkContrast($bmp, $r, 0); $min = $MinTextContrast; $what = 'contraste del texto (WCAG AA)' }
                            'mark' { $v = [ZKThird.Metrics]::InkContrast($bmp, $r, 4); $min = $MinEdgeContrast; $what = 'marca visible' }
                            default { $v = [ZKThird.Metrics]::EdgeContrast($bmp, $r, 3); $min = $MinEdgeContrast; $what = 'borde visible' }
                        }
                        Add-Result $t $bd.Name "$($what): $name" $(if ($v -ge $min) { 'PASS' } else { 'FAIL' }) "$($v):1 (min $($min):1)"
                    }
                }
            } finally {
                [ZKThird.Native]::Unstack($ctx.Hwnd)
                foreach ($o in $big, $bmp) { if ($o) { $o.Dispose() } }
                $form.Close(); $form.Dispose()
            }
        }
        # 4. Interior: opaco fuera de la lista blanca (solo marco nativo) o cristal en la lista blanca y en las familias.
        #    BUG-009: solo se mide si el efecto que Windhawk aplica a ESE proceso mezcla el fondo (InteriorRule.psm1)
        if ($t.Interior -and $probe.Count -eq 2) {
            $gs = if ($t.GlassSource) { $t.GlassSource } else { 'efecto' }
            $exe = ''
            try { $wp = Get-Process -Id $wi.Pid -ErrorAction Stop; $exe = if ($wp.Path) { $wp.Path } else { "$($wp.ProcessName).exe" } } catch { }
            $eff = if ($twSettings -and $exe) { Resolve-ZKTranslucentEffect -Settings $twSettings -ModernBackdrop $modernBackdrop -Process $exe } else { '' }
            $effTxt = if ($eff) { "efecto $eff en $(Split-Path $exe -Leaf)" } elseif ($twError) { $twError } else { 'proceso de la ventana no identificado' }
            $mm = Get-ZKInteriorMeasureMode -Effect $eff -Expected $t.Interior -GlassSource $gs
            # V2-010: segunda fuente, el atributo 38 de la ventana. DISCREPA -> PENDIENTE-1A1 con los dos valores;
            # COINCIDE / SIN-DATO solo se anotan en el detalle
            if ($gs -eq 'efecto') {
                $bt = [ZKThird.Native]::BackdropType($ctx.Hwnd)
                $ag = Test-ZKBackdropAgreement -Effect $eff -BackdropType $bt[1] -HResult $bt[0] -Expected $t.Interior -GlassSource $gs
                if ($ag.State -eq 'DISCREPA') { $mm = [pscustomobject]@{ Mode = 'PENDIENTE-1A1'; Reason = "las dos fuentes del efecto no cuadran: $($ag.Reason)" } }
                $effTxt += "; atributo 38 $($ag.State): $($ag.Reason)"
            }
            if ($mm.Mode -ne 'MEDIR') {
                Add-Result $t '-' "interior $($t.Interior)" $mm.Mode "$($mm.Reason) [$effTxt]"
            } else {
                $a = $probe['negro']; $b = $probe['blanco']
                $d = [Math]::Round(([Math]::Abs($a.R - $b.R) + [Math]::Abs($a.G - $b.G) + [Math]::Abs($a.B - $b.B)) / 3.0, 1)
                $ok = if ($t.Interior -eq 'opaco') { $d -lt $GlassDelta } else { $d -ge $GlassDelta }
                Add-Result $t '-' "interior $($t.Interior)" $(if ($ok) { 'PASS' } else { 'FAIL' }) "diferencia negro/blanco $d por canal (umbral $GlassDelta; negro=$($a.R),$($a.G),$($a.B) blanco=$($b.R),$($b.G),$($b.B)) [$effTxt, cristal por $gs]"
            }
        }
    } catch {
        Add-Result $t '-' 'ejecucion' 'FAIL' "$($_.Exception.Message) [linea $($_.InvocationInfo.ScriptLineNumber)]"
    } finally {
        try { . $t.Stop } catch { }
        [ZKThird.Native]::Pump(500)
    }
}
Remove-Item -LiteralPath $ThirdTmp -Recurse -Force -ErrorAction SilentlyContinue
$sw.Stop()

# --- Informe ---
$nPass = @($results | Where-Object Resultado -eq 'PASS').Count
$nFail = @($results | Where-Object Resultado -eq 'FAIL').Count
$nPend = @($results | Where-Object Resultado -eq 'PENDIENTE-1A1').Count
$nNa = @($results | Where-Object Resultado -eq 'NO-APLICA').Count
$effSum = if ($twSettings) { $twGlobal } else { 'desconocido' }
$md = New-Object System.Collections.Generic.List[string]
$md.Add('# ZK-Custom · Bateria de apps de terceros con cristal')
$md.Add('')
$md.Add("Fecha: $(Get-Date -Format 'dd/MM/yyyy HH:mm:ss') · Pruebas: $($results.Count) · PASS: $nPass · FAIL: $nFail · PENDIENTE-1A1: $nPend · NO-APLICA: $nNa · Efecto: $effSum · Duracion: $([Math]::Round($sw.Elapsed.TotalSeconds, 1)) s")
$md.Add('')
$md.Add('## Familias de ventana evaluadas (para corregir por familia, no por ejecutable)')
$md.Add('')
$md.Add('| Objetivo | Clase | WS_POPUP | WS_CAPTION | Estilo | EstiloEx | Clases hijas | Bug |')
$md.Add('|---|---|---|---|---|---|---|---|')
foreach ($f in $families) { $md.Add("| $($f.Objetivo) | ``$($f.Clase)`` | $($f.Popup) | $($f.Titulo) | $($f.Estilo) | $($f.EstiloEx) | $($f.Hijos) | $($f.Bug) |") }
$md.Add('')
$md.Add('## Resultados')
$md.Add('')
$md.Add('| Objetivo | Familia | Fondo | Prueba | Resultado | Detalle |')
$md.Add('|---|---|---|---|---|---|')
foreach ($r in $results) { $md.Add("| $($r.Objetivo) | $($r.Familia) | $($r.Fondo) | $($r.Prueba) | ``$($r.Resultado)`` | $($r.Detalle) |") }
$md.Add('')
$md.Add('Capturas (pantalla compuesta), imagenes para OCR y texto reconocido en `cache\thirdparty\`.')
[IO.File]::WriteAllText((Join-Path $Work 'report.md'), ($md -join "`r`n"), (New-Object Text.UTF8Encoding($false)))

Write-Host "RESUMEN: $($results.Count) pruebas | PASS $nPass | FAIL $nFail | PENDIENTE-1A1 $nPend | NO-APLICA $nNa | efecto: $effSum | $([Math]::Round($sw.Elapsed.TotalSeconds, 1)) s | informe: cache\thirdparty\report.md" -ForegroundColor Cyan
if ($nFail) { exit 1 } else { exit 0 }
