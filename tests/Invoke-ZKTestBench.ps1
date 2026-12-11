#Requires -Version 5.1
<#
.SYNOPSIS
    Banco de Pruebas Total Unificado y Autonomo de ZK-Custom (P3).
    Ejecuta en sandbox aislado (cache\testbench-sandbox\) las 5 dimensiones:
      Unit (AST/BOM/OS/SelectionEngine/ArchiveSafe/XAML), Security, Concurrency, Rollback y Visual.
.EXAMPLE
    powershell -STA -ExecutionPolicy Bypass -File tests\Invoke-ZKTestBench.ps1 -Fast -Sandbox
    powershell -STA -ExecutionPolicy Bypass -File tests\Invoke-ZKTestBench.ps1 -Visual
    powershell -STA -ExecutionPolicy Bypass -File tests\Invoke-ZKTestBench.ps1 -Visual -RealApps
    powershell -STA -ExecutionPolicy Bypass -File tests\Invoke-ZKTestBench.ps1 -Fast -Golden
    powershell -STA -ExecutionPolicy Bypass -File tests\Invoke-ZKTestBench.ps1 -Fast -Golden -GoldenOnly 11-clock
.NOTES
    Informes (last-run.csv y REPORT-PENDIENTES-1A1.md) en -ReportDir, por defecto cache\testbench\: fuera de Git,
    asi el banco no ensucia git status (V2-001). -Golden ejecuta tests\golden\Invoke-ZKGolden.ps1 en otro proceso
    (solo compara; aprobar imagenes base sigue siendo manual con -Update).
#>
param(
    [switch]$Fast,
    [switch]$Visual,
    [switch]$Sandbox,
    [switch]$Offline,
    [switch]$RealApps,
    [switch]$Rollback,
    [switch]$Golden,
    [string[]]$GoldenOnly,
    [string]$ReportDir
)

$ErrorActionPreference = 'Continue'
$Root = Split-Path $PSScriptRoot -Parent
$sw = [Diagnostics.Stopwatch]::StartNew()
if ($PSBoundParameters.ContainsKey('ReportDir') -and [string]::IsNullOrWhiteSpace($ReportDir)) {
    Write-Host '[XX] -ReportDir se paso vacio.' -ForegroundColor Red
    exit 1
}
if (-not $ReportDir) { $ReportDir = Join-Path $Root 'cache\testbench' }
New-Item -ItemType Directory -Force -Path $ReportDir | Out-Null
$GoldenJson = Join-Path $ReportDir 'golden-results.json'

function Invoke-ZKBenchGolden {
    <# Ejecuta la regresion visual en otro proceso (su exit y sus errores no cortan el banco) y traslada el resultado a
       la suite 'Golden': 1 fila de resumen (PASS solo con ExitCode 0, JSON nuevo y valido, 0 cambios/errores y
       0 avisos) + 1 fila FAIL por cada vista que no sea PASS. Devuelve el JSON leido (o $null). #>
    param([string]$JsonPath, [string[]]$Only)
    $title = 'Regresion visual (Golden Images)'
    # Nunca se lee un resultado de otra ejecucion: se borra antes y, si no se puede, la suite falla
    Remove-Item -LiteralPath $JsonPath -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $JsonPath) { [void](Add-ZKTestResult 'Golden' $title 'FAIL' "no se pudo borrar el resultado anterior ($JsonPath)"); return $null }
    $gArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $PSScriptRoot 'golden\Invoke-ZKGolden.ps1')`"", '-ResultJson', "`"$JsonPath`"")
    $onlyList = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($onlyList.Count) { $gArgs += '-Only', "`"$($onlyList -join ',')`"" }
    Write-Host "--- Golden: $(if ($onlyList.Count) { $onlyList -join ', ' } else { 'todas las vistas' }) ---" -ForegroundColor Magenta
    $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $gArgs -NoNewWindow -PassThru -Wait
    $code = $proc.ExitCode
    $parsed = $null
    if (Test-Path -LiteralPath $JsonPath) { try { $parsed = Get-Content -LiteralPath $JsonPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $parsed = $null } }
    if (-not $parsed -or -not $parsed.summary -or $null -eq $parsed.results) {
        [void](Add-ZKTestResult 'Golden' $title 'FAIL' "Golden no genero resultados validos (ExitCode $code). Ver cache\golden\ y cache\wizard-error.log")
        return $null
    }
    $res = @($parsed.results)   # @(): 1 sola vista llega como objeto suelto en PowerShell 5.1
    $sm = $parsed.summary
    $ok = ($code -eq 0) -and ($res.Count -gt 0) -and ($res.Count -eq [int]$sm.views) -and ([int]$sm.bad -eq 0) -and ([int]$sm.warnings -eq 0)
    [void](Add-ZKTestResult 'Golden' $title $(if ($ok) { 'PASS' } else { 'FAIL' }) "$($sm.views) vistas · PASS $($sm.pass) · AVISOS $($sm.warnings) · CAMBIOS/ERRORES $($sm.bad) · ExitCode $code · $($sm.seconds) s")
    foreach ($r in @($res | Where-Object { $_.Resultado -ne 'PASS' })) { [void](Add-ZKTestResult 'Golden' ([string]$r.Vista) 'FAIL' "$($r.Resultado): $($r.Detalle)") }
    $parsed
}

Import-Module (Join-Path $Root 'modules\Core.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\ArchiveSafe.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\SelectionEngine.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Windhawk.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Compat.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'lib\TestHarness.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'lib\VisualMetrics.psm1') -Force -DisableNameChecking

Reset-ZKTestResults
$before = Get-ZKIntegritySnapshot -Root $Root
$sandboxDir = New-ZKSandboxDir -Root $Root

if ($Sandbox) { [void](New-ZKWindhawkCliStub -SandboxDir $sandboxDir) }

try {
    Write-Host "=== ZK-Custom :: Banco de Pruebas Total (Fast=$Fast Visual=$Visual Sandbox=$Sandbox Offline=$Offline RealApps=$RealApps Golden=$Golden) ===" -ForegroundColor Magenta

    # Siempre corren Unit, Security, Concurrency y Rollback (salvo que solo se pida -Rollback)
    if ($Rollback -and -not $Fast -and -not $Visual) {
        & (Join-Path $PSScriptRoot 'rollback\Test-RollbackSuite.ps1') -Root $Root -SandboxDir $sandboxDir -Sandbox:$Sandbox
    } else {
        & (Join-Path $PSScriptRoot 'unit\Test-UnitSuite.ps1') -Root $Root -SandboxDir $sandboxDir
        & (Join-Path $PSScriptRoot 'security\Test-SecuritySuite.ps1') -Root $Root -SandboxDir $sandboxDir
        & (Join-Path $PSScriptRoot 'concurrency\Test-ConcurrencySuite.ps1') -Root $Root -SandboxDir $sandboxDir
        & (Join-Path $PSScriptRoot 'rollback\Test-RollbackSuite.ps1') -Root $Root -SandboxDir $sandboxDir -Sandbox:$Sandbox
        if ($Visual) {
            & (Join-Path $PSScriptRoot 'visual\Test-VisualSuite.ps1') -Root $Root -SandboxDir $sandboxDir -RealApps:$RealApps
        }
    }
    $goldenRes = if ($Golden) { Invoke-ZKBenchGolden -JsonPath $GoldenJson -Only $GoldenOnly } else { $null }
} finally {
    Remove-ZKSandboxDir -Root $Root
    $after = Get-ZKIntegritySnapshot -Root $Root
    $chk = Assert-ZKIntegrityUnchanged -Before $before -After $after
    Add-ZKTestResult 'Integrity' 'config.json, autosave-anterior.json y backups\*-aplicar intactos' $(if ($chk.Ok) { 'PASS' } else { 'FAIL' }) $(if ($chk.Ok) { "config=$($after.ConfigHash.Substring(0,12))... · autosave=$($after.AutosaveHash.Substring(0,12))... · backups=$($after.BackupCount)" } else { $chk.Diffs -join '; ' })
    Add-ZKTestResult 'Integrity' 'cache\testbench-sandbox limpiado' $(if (-not (Test-Path -LiteralPath (Join-Path $Root 'cache\testbench-sandbox'))) { 'PASS' } else { 'FAIL' }) 'borrado en finally'
}

$sw.Stop()
$all = @(Get-ZKTestResults)
$nPass = @($all | Where-Object { $_.Resultado -eq 'PASS' }).Count
$nFail = @($all | Where-Object { $_.Resultado -eq 'FAIL' }).Count
$nPend = @($all | Where-Object { $_.Resultado -eq 'PENDIENTE-1A1' }).Count

$csvPath = Join-Path $ReportDir 'last-run.csv'
$all | Export-Csv -LiteralPath $csvPath -NoTypeInformation -Encoding UTF8

# Generar <ReportDir>\REPORT-PENDIENTES-1A1.md (por defecto cache\testbench\)
$caps = Get-ZKOsCapabilities
$md = New-Object System.Collections.Generic.List[string]
$md.Add('# ZK-Custom · Banco de Pruebas Total (P3) · Informe y Pendientes 1 a 1')
$md.Add('')
$md.Add("Fecha: $(Get-Date -Format 'dd/MM/yyyy HH:mm:ss') · Equipo: $($caps.ReleaseLabel) (build $($caps.Build).$($caps.UBR), $($caps.Edition)) · Modo: Fast=$Fast, Visual=$Visual, Sandbox=$Sandbox, Offline=$Offline, RealApps=$RealApps, Golden=$Golden · Duracion: $([Math]::Round($sw.Elapsed.TotalSeconds, 1)) s")
$md.Add('')
$md.Add('## 1. Resumen de metricas')
$md.Add('')
$md.Add('| Metrica | Valor |')
$md.Add('|---|---|')
$md.Add("| Total de pruebas | **$($all.Count)** |")
$md.Add("| ``[PASS]`` | **$nPass** |")
$md.Add("| ``[FAIL]`` | **$nFail** |")
$md.Add("| ``[PENDIENTE-1A1]`` | **$nPend** |")
$md.Add('')
$md.Add('## 2. Integridad de datos reales (SHA-256)')
$md.Add('')
$md.Add("- ``config.json``: ``$($after.ConfigHash)``")
$md.Add("- ``profiles\autosave-anterior.json``: ``$($after.AutosaveHash)``")
$md.Add("- ``backups\*-aplicar``: **$($after.BackupCount)** carpetas intactas")
$md.Add('')
$md.Add('## 3. Detalle por suite')
$md.Add('')
$md.Add('| Suite | Prueba | Resultado | Detalle |')
$md.Add('|---|---|---|---|')
foreach ($r in $all) { $md.Add("| $($r.Suite) | $($r.Prueba) | ``[$($r.Resultado)]`` | $($r.Detalle) |") }
$md.Add('')
$md.Add('## 4. Regresion visual (Golden)')
$md.Add('')
if (-not $Golden) {
    $md.Add('No ejecutada (usa `-Golden`; o por separado `tests\golden\Invoke-ZKGolden.ps1`).')
} elseif (-not $goldenRes) {
    $md.Add('**Sin resultados validos**: ver la fila `Golden` del detalle y `cache\golden\`.')
} else {
    $gs = $goldenRes.summary
    $md.Add("$(if ($GoldenOnly) { "Filtro: ``$(@($GoldenOnly) -join ', ')`` · " })Vistas: **$($gs.views)** · PASS: **$($gs.pass)** · Avisos: **$($gs.warnings)** · Con cambios/errores: **$($gs.bad)** · $($gs.seconds) s")
    $md.Add('')
    $gBad = @(@($goldenRes.results) | Where-Object { $_.Resultado -ne 'PASS' })
    if ($gBad.Count) {
        $md.Add('| Vista | Resultado | Px cambiados | Detalle |')
        $md.Add('|---|---|---|---|')
        foreach ($g in $gBad) { $md.Add("| $($g.Vista) | ``$($g.Resultado)`` | $($g.Cambiados) | $($g.Detalle) |") }
        $md.Add('')
    }
    $md.Add('Informe completo: `cache\golden\report.md` · Imagenes GOLDEN | ACTUAL | DIFF: `cache\golden\diff\`')
}
$md.Add('')
$md.Add('## 5. Pendientes 1 a 1')
$md.Add('')
$pends = @($all | Where-Object { $_.Resultado -eq 'PENDIENTE-1A1' })
if ($pends.Count -eq 0) {
    $md.Add('No hay pendientes bloqueantes en esta ejecucion (`0 [PENDIENTE-1A1]`).')
} else {
    $idx = 1
    foreach ($p in $pends) {
        $md.Add("- **P$idx · [$($p.Suite)] $($p.Prueba):** $($p.Detalle)")
        $idx++
    }
}
[IO.File]::WriteAllText((Join-Path $ReportDir 'REPORT-PENDIENTES-1A1.md'), ($md -join "`r`n"), (New-Object Text.UTF8Encoding($false)))

Write-Host "RESUMEN: $($all.Count) pruebas | PASS $nPass | FAIL $nFail | PENDIENTE-1A1 $nPend | $([Math]::Round($sw.Elapsed.TotalSeconds, 1)) s | informe: $((Join-Path $ReportDir 'REPORT-PENDIENTES-1A1.md').Replace($Root + '\', ''))" -ForegroundColor Cyan
if ($nFail -gt 0) { exit 1 } else { exit 0 }
