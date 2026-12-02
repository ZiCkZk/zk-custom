#Requires -Version 5.1
<#
.SYNOPSIS
    Wrapper de compatibilidad hacia atras: delega en tests\Invoke-ZKTestBench.ps1 (P3).
#>
param(
    [switch]$Fast,
    [switch]$Visual,
    [switch]$Sandbox,
    [switch]$Offline,
    [switch]$RealApps
)
$Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$runner = Join-Path $Root 'tests\Invoke-ZKTestBench.ps1'
& $runner -Fast:$Fast -Visual:$Visual -Sandbox:$Sandbox -Offline:$Offline -RealApps:$RealApps
exit $LASTEXITCODE
