#Requires -Version 5.1
<#
.SYNOPSIS
    Wrapper de compatibilidad hacia atras: delega en tests\Invoke-ZKTestBench.ps1 -Visual (P3).
#>
param(
    [string]$Root = (Split-Path $PSScriptRoot -Parent),
    [switch]$RealApps
)
$runner = Join-Path $Root 'tests\Invoke-ZKTestBench.ps1'
& $runner -Visual -RealApps:$RealApps
exit $LASTEXITCODE
