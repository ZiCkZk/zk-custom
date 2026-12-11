#Requires -Version 5.1
<#
.SYNOPSIS
    Regresion visual de ZK-Custom (Golden Images): fotografia cada vista del asistente y la compara pixel a pixel
    con las imagenes base aprobadas en tests\golden\baseline\.
.DESCRIPTION
    1. Lanza Wizard.ps1 -SelfTest -Golden en un proceso aparte, con config fija (fixture-config.json).
       No toca config.json, profiles\ ni backups\ del usuario: ni siquiera los lee (C-7). Los perfiles y "Mis temas"
       salen de la copia congelada tests\golden\fixture-profiles\.
    2. Compara cada captura con su golden. Ignora los pixeles volatiles (animaciones) y los elementos
       con datos del equipo en vivo (ver Scenarios.ps1).
    3. Si una vista cambio, deja en cache\golden\diff\ una imagen GOLDEN | ACTUAL | DIFF (cambios en magenta)
       y termina con ExitCode 1.
.PARAMETER Update
    Aprueba las capturas actuales como nuevas golden. Sin -Only reemplaza toda la linea base.
.PARAMETER Only
    Limita la captura (y la aprobacion) a ciertas vistas. Acepta comodines y el prefijo de tamaño:
    '10-startbtn', '1360x840/10-*', '*clock*'.
.PARAMETER Tolerance
    Diferencia maxima por canal (0-255) que se considera igual. Por defecto 8 (ruido de antialiasing).
.PARAMETER ResultJson
    Ruta opcional donde escribir los resultados en JSON ({ summary, results[] }) para otro script. La usa
    tests\Invoke-ZKTestBench.ps1 -Golden (V2-001). Solo se escribe si la comparacion llega al final.
.PARAMETER MaxDiffRatio
    Proporcion maxima de pixeles distintos antes de dar la vista por cambiada. Por defecto 0,0001 (~114 px a 1360x840).
.EXAMPLE
    powershell -STA -ExecutionPolicy Bypass -File tests\golden\Invoke-ZKGolden.ps1
.EXAMPLE
    powershell -STA -ExecutionPolicy Bypass -File tests\golden\Invoke-ZKGolden.ps1 -Update -Only 11-clock
#>
param(
    [switch]$Update,
    [string[]]$Only,
    [ValidateRange(0, 255)][int]$Tolerance = 8,
    [ValidateRange(0.0, 1.0)][double]$MaxDiffRatio = 0.0001,
    [ValidateRange(1, 120)][int]$TimeoutMinutes = 20,
    [string]$ResultJson
)

$ErrorActionPreference = 'Stop'
$GoldenDir = $PSScriptRoot
$Root = Split-Path (Split-Path $GoldenDir -Parent) -Parent
$Fixture = Join-Path $GoldenDir 'fixture-config.json'
$Baseline = Join-Path $GoldenDir 'baseline'
$Work = Join-Path $Root 'cache\golden'
$Actual = Join-Path $Work 'actual'
$DiffDir = Join-Path $Work 'diff'

Add-Type -AssemblyName System.Drawing
Add-Type -Path (Join-Path $GoldenDir 'GoldenPixels.cs') -ReferencedAssemblies System.Drawing

if (-not (Test-Path -LiteralPath $Fixture)) { throw "Falta la configuracion fija de prueba: $Fixture" }
try { [void](Get-Content -LiteralPath $Fixture -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { throw "fixture-config.json no es JSON valido: $($_.Exception.Message)" }

# --- 1. Captura en proceso aislado ---
foreach ($d in $Actual, $DiffDir) { if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force } }
New-Item -ItemType Directory -Force -Path $Actual, $DiffDir | Out-Null

$onlyList = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$env:ZK_GOLDEN_ONLY = ($onlyList -join ',')
$sw = [Diagnostics.Stopwatch]::StartNew()
Write-Host "=== ZK-Custom :: Regresion visual (Golden Images) $(if ($Update) { '[APROBAR]' } else { '[COMPARAR]' }) ===" -ForegroundColor Magenta
$wizArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $Root 'Wizard.ps1')`"",
             '-SelfTest', '-Golden', "`"$Actual`"", '-ConfigPath', "`"$Fixture`"")
$proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $wizArgs -NoNewWindow -PassThru
try {
    if (-not $proc.WaitForExit($TimeoutMinutes * 60000)) {
        try { $proc.Kill() } catch { }
        throw "La captura supero $TimeoutMinutes min y se detuvo."
    }
} finally { Remove-Item Env:\ZK_GOLDEN_ONLY -ErrorAction SilentlyContinue }

$capturePath = Join-Path $Actual 'capture.json'
if (-not (Test-Path -LiteralPath $capturePath)) { throw "El asistente no genero capture.json (ExitCode $($proc.ExitCode)). Revisa cache\wizard-error.log." }
# PS 5.1 emite el array JSON como un solo objeto: ForEach-Object lo desenrolla
$captured = @(Get-Content -LiteralPath $capturePath -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ })
if ($captured.Count -eq 0) { throw 'No se capturo ninguna vista (¿el filtro -Only no coincide con ningun escenario?).' }

function Test-OnlyMatch([string]$fullId, [string]$id) {
    if (-not $onlyList.Count) { return $true }
    foreach ($p in $onlyList) { if ($fullId -like $p -or $id -like $p) { return $true } }
    $false
}

# --- 2a. Aprobar (-Update) ---
if ($Update) {
    $bad = @($captured | Where-Object { $_.error })
    if ($bad.Count) {
        $bad | ForEach-Object { Write-Host "  [ERROR] $($_.size)/$($_.id): $($_.error)" -ForegroundColor Red }
        throw 'Hay vistas que no se pudieron capturar: no se aprueba nada.'
    }
    if (-not $onlyList.Count -and (Test-Path -LiteralPath $Baseline)) { Remove-Item -LiteralPath $Baseline -Recurse -Force }
    foreach ($c in $captured) {
        $dst = Join-Path $Baseline $c.size
        New-Item -ItemType Directory -Force -Path $dst | Out-Null
        foreach ($suffix in '.png', '.volatile.png') {
            Copy-Item -LiteralPath (Join-Path (Join-Path $Actual $c.size) "$($c.id)$suffix") -Destination (Join-Path $dst "$($c.id)$suffix") -Force
        }
        $note = if ($c.stable) { '' } else { " (volatil: $($c.volatilePixels) px ignorados)" }
        Write-Host "  [APROBADA] $($c.size)/$($c.id)$note" -ForegroundColor Green
    }
    Write-Host "Golden actualizadas: $($captured.Count) vista(s) en tests\golden\baseline\ · $([Math]::Round($sw.Elapsed.TotalSeconds, 1)) s" -ForegroundColor Cyan
    exit 0
}

# --- 2b. Comparar ---
function Save-GoldenTriptych([string]$goldPath, [string]$actPath, [System.Drawing.Bitmap]$diffBmp, $bounds, [string]$outPath) {
    $g = $null; $a = $null; $canvas = $null; $gr = $null; $font = $null; $pen = $null
    try {
        $g = New-Object System.Drawing.Bitmap($goldPath); $a = New-Object System.Drawing.Bitmap($actPath)
        $scale = if ($a.Width -gt 1000) { 0.5 } else { 0.75 }
        $pw = [int]($a.Width * $scale); $ph = [int]($a.Height * $scale); $gap = 8; $head = 22
        $canvas = New-Object System.Drawing.Bitmap(($pw * 3 + $gap * 2), ($ph + $head))
        $gr = [System.Drawing.Graphics]::FromImage($canvas)
        $gr.Clear([System.Drawing.Color]::FromArgb(255, 16, 16, 22))
        $gr.InterpolationMode = 'HighQualityBicubic'
        $font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
        $labels = @('GOLDEN (aprobada)', 'ACTUAL', 'DIFF (magenta = cambio)')
        $imgs = @($g, $a, $diffBmp)
        for ($k = 0; $k -lt 3; $k++) {
            $x = $k * ($pw + $gap)
            $gr.DrawString($labels[$k], $font, [System.Drawing.Brushes]::White, $x + 4, 3)
            $gr.DrawImage($imgs[$k], $x, $head, $pw, $ph)
        }
        if (-not $bounds.IsEmpty) {
            $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::Red, 2)
            foreach ($k in 1, 2) {
                $x = $k * ($pw + $gap)
                $gr.DrawRectangle($pen, [int]($x + $bounds.X * $scale) - 3, [int]($head + $bounds.Y * $scale) - 3, [int]($bounds.Width * $scale) + 6, [int]($bounds.Height * $scale) + 6)
            }
        }
        $canvas.Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        foreach ($o in $pen, $font, $gr, $canvas, $a, $g) { if ($o) { $o.Dispose() } }
    }
}

$results = New-Object System.Collections.Generic.List[object]
foreach ($c in $captured) {
    $fullId = "$($c.size)/$($c.id)"
    $goldPng = Join-Path (Join-Path $Baseline $c.size) "$($c.id).png"
    $goldVol = Join-Path (Join-Path $Baseline $c.size) "$($c.id).volatile.png"
    $actPng = Join-Path (Join-Path $Actual $c.size) "$($c.id).png"
    $actVol = Join-Path (Join-Path $Actual $c.size) "$($c.id).volatile.png"
    $r = [ordered]@{ Vista = $fullId; Resultado = 'PASS'; Cambiados = 0; Ignorados = 0; Detalle = '' }
    if ($c.error) { $r.Resultado = 'FAIL'; $r.Detalle = "error al capturar: $($c.error)"; $results.Add([pscustomobject]$r); continue }
    if (-not (Test-Path -LiteralPath $goldPng)) { $r.Resultado = 'NUEVA'; $r.Detalle = "sin golden: revisala en $actPng y apruebala con -Update -Only $($c.id)"; $results.Add([pscustomobject]$r); continue }

    $gb = $null; $ab = $null; $db = $null
    try {
        $gb = New-Object System.Drawing.Bitmap($goldPng); $ab = New-Object System.Drawing.Bitmap($actPng)
        if ($gb.Width -ne $ab.Width -or $gb.Height -ne $ab.Height) {
            $r.Resultado = 'FAIL'; $r.Detalle = "tamaño distinto: golden $($gb.Width)x$($gb.Height), actual $($ab.Width)x$($ab.Height)"
            continue
        }
        $w = $ab.Width; $h = $ab.Height
        $ignore = New-Object bool[] ($w * $h)
        foreach ($mp in $goldVol, $actVol) { if (Test-Path -LiteralPath $mp) { [ZKGolden.Pixels]::Union($ignore, [ZKGolden.Pixels]::LoadMask($mp, $w, $h)) } }
        $diffPx = New-Object int[] ($w * $h)
        $cmp = [ZKGolden.Pixels]::Compare([ZKGolden.Pixels]::Read($gb), [ZKGolden.Pixels]::Read($ab), $w, $h, $ignore, $Tolerance, $diffPx)
        $r.Cambiados = $cmp.Changed; $r.Ignorados = $cmp.Ignored
        if ($cmp.Ratio -gt $MaxDiffRatio) {
            $r.Resultado = 'FAIL'
            $outDir = Join-Path $DiffDir $c.size; New-Item -ItemType Directory -Force -Path $outDir | Out-Null
            $db = [ZKGolden.Pixels]::Write($diffPx, $w, $h)
            $db.Save((Join-Path $outDir "$($c.id).diff-full.png"), [System.Drawing.Imaging.ImageFormat]::Png)
            $gb.Dispose(); $gb = $null; $ab.Dispose(); $ab = $null
            $trip = Join-Path $outDir "$($c.id).diff.png"
            Save-GoldenTriptych $goldPng $actPng $db $cmp.Bounds $trip
            $b = $cmp.Bounds
            $r.Detalle = "{0:P3} distinto en x={1} y={2} {3}x{4} -> {5}" -f $cmp.Ratio, $b.X, $b.Y, $b.Width, $b.Height, $trip.Replace($Root + '\', '')
        } elseif ($cmp.Changed -gt 0) {
            $r.Detalle = "ruido bajo el umbral ($($cmp.Changed) px)"
        }
    } finally {
        foreach ($o in $db, $ab, $gb) { if ($o) { $o.Dispose() } }
        # Errores silenciosos de la interfaz: la vista se ve igual pero la barra de estado avisa de un fallo
        if ($r.Resultado -eq 'PASS' -and [string]$c.status -match '^(No se pudo|Aviso:|Error)') {
            $r.Resultado = 'AVISO'; $r.Detalle = "estado de la vista: $($c.status)"
        }
        $results.Add([pscustomobject]$r)
    }
}

# Vistas con golden que no se capturaron (una vista que desaparece tambien es una regresion)
if (Test-Path -LiteralPath $Baseline) {
    $capturedIds = @{}; foreach ($c in $captured) { $capturedIds["$($c.size)/$($c.id)"] = $true }
    Get-ChildItem -LiteralPath $Baseline -Recurse -Filter '*.png' | Where-Object { $_.Name -notlike '*.volatile.png' } | ForEach-Object {
        $id = $_.BaseName; $fullId = "$($_.Directory.Name)/$id"
        if (-not $capturedIds.ContainsKey($fullId) -and (Test-OnlyMatch $fullId $id)) {
            $results.Add([pscustomobject][ordered]@{ Vista = $fullId; Resultado = 'FALTA'; Cambiados = 0; Ignorados = 0; Detalle = 'hay golden pero la vista ya no se captura (¿escenario borrado o renombrado?)' })
        }
    }
}

# --- 3. Informe ---
$sw.Stop()
$nPass = @($results | Where-Object { $_.Resultado -eq 'PASS' }).Count
$warn = @($results | Where-Object { $_.Resultado -eq 'AVISO' })
$bad = @($results | Where-Object { $_.Resultado -notin 'PASS', 'AVISO' })
$md = New-Object System.Collections.Generic.List[string]
$md.Add('# ZK-Custom · Regresion visual (Golden Images)')
$md.Add('')
$md.Add("Fecha: $(Get-Date -Format 'dd/MM/yyyy HH:mm:ss') · Vistas: $($results.Count) · PASS: $nPass · Avisos: $($warn.Count) · Con cambios/errores: $($bad.Count) · Tolerancia: $Tolerance · Umbral: $MaxDiffRatio · Duracion: $([Math]::Round($sw.Elapsed.TotalSeconds, 1)) s")
$md.Add('')
$md.Add('| Vista | Resultado | Px cambiados | Px ignorados | Detalle |')
$md.Add('|---|---|---|---|---|')
foreach ($r in ($results | Sort-Object @{ Expression = { $_.Resultado -eq 'PASS' } }, Vista)) { $md.Add("| $($r.Vista) | ``$($r.Resultado)`` | $($r.Cambiados) | $($r.Ignorados) | $($r.Detalle) |") }
$reportPath = Join-Path $Work 'report.md'
[IO.File]::WriteAllText($reportPath, ($md -join "`r`n"), (New-Object Text.UTF8Encoding($false)))
if ($ResultJson) {
    # Siempre un array, tambien con 1 sola vista. ToArray() y no @(): en PowerShell 5.1, @() sobre la List[object]
    # dentro de un [ordered]@{} lanza «Los tipos de argumentos no coinciden»
    $json = [ordered]@{
        summary = [ordered]@{ views = $results.Count; pass = $nPass; warnings = $warn.Count; bad = $bad.Count
                              seconds = [Math]::Round($sw.Elapsed.TotalSeconds, 1); report = $reportPath; diffDir = $DiffDir }
        results = [object[]]$results.ToArray()
    }
    $jsonDir = Split-Path -Parent $ResultJson
    if ($jsonDir) { New-Item -ItemType Directory -Force -Path $jsonDir | Out-Null }
    [IO.File]::WriteAllText($ResultJson, (ConvertTo-Json $json -Depth 5), (New-Object Text.UTF8Encoding($false)))
}

foreach ($r in @($bad) + @($warn)) {
    $color = if ($r.Resultado -in 'NUEVA', 'AVISO') { 'Yellow' } else { 'Red' }
    Write-Host ('  [{0,-5}] {1}  {2}' -f $r.Resultado, $r.Vista, $r.Detalle) -ForegroundColor $color
}
Write-Host "RESUMEN: $($results.Count) vistas | PASS $nPass | AVISOS $($warn.Count) | CAMBIOS/ERRORES $($bad.Count) | $([Math]::Round($sw.Elapsed.TotalSeconds, 1)) s | informe: cache\golden\report.md" -ForegroundColor Cyan
if ($bad.Count) { exit 1 } else { exit 0 }
