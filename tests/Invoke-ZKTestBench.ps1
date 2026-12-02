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
#>
param(
    [switch]$Fast,
    [switch]$Visual,
    [switch]$Sandbox,
    [switch]$Offline,
    [switch]$RealApps,
    [switch]$Rollback
)

$ErrorActionPreference = 'Continue'
$Root = Split-Path $PSScriptRoot -Parent
$sw = [Diagnostics.Stopwatch]::StartNew()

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
    Write-Host "=== ZK-Custom :: Banco de Pruebas Total (Fast=$Fast Visual=$Visual Sandbox=$Sandbox Offline=$Offline RealApps=$RealApps) ===" -ForegroundColor Magenta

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

$csvPath = Join-Path $PSScriptRoot 'last-run.csv'
$all | Export-Csv -LiteralPath $csvPath -NoTypeInformation -Encoding UTF8

# Generar tests\REPORT-PENDIENTES-1A1.md
$caps = Get-ZKOsCapabilities
$md = New-Object System.Collections.Generic.List[string]
$md.Add('# ZK-Custom · Banco de Pruebas Total (P3) · Informe y Pendientes 1 a 1')
$md.Add('')
$md.Add("Fecha: $(Get-Date -Format 'dd/MM/yyyy HH:mm:ss') · Equipo: $($caps.ReleaseLabel) (build $($caps.Build).$($caps.UBR), $($caps.Edition)) · Modo: Fast=$Fast, Visual=$Visual, Sandbox=$Sandbox, Offline=$Offline, RealApps=$RealApps · Duracion: $([Math]::Round($sw.Elapsed.TotalSeconds, 1)) s")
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
$md.Add('## 4. Pendientes 1 a 1')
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
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'REPORT-PENDIENTES-1A1.md'), ($md -join "`r`n"), (New-Object Text.UTF8Encoding($false)))

Write-Host "RESUMEN: $($all.Count) pruebas | PASS $nPass | FAIL $nFail | PENDIENTE-1A1 $nPend | $([Math]::Round($sw.Elapsed.TotalSeconds, 1)) s" -ForegroundColor Cyan
if ($nFail -gt 0) { exit 1 } else { exit 0 }
