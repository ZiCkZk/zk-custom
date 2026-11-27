#Requires -Version 5.1
<#
.SYNOPSIS
    Compila tools\battery\ZK-BatteryBar.exe con el compilador csc.exe de .NET Framework 4 incluido en Windows.
    Sin dependencias externas ni ventana de consola.
#>
param(
    [switch]$WarningsAsErrors
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$src  = Join-Path $here 'ZK-BatteryBar.cs'
$out  = Join-Path $here 'ZK-BatteryBar.exe'

if (-not (Test-Path $src)) { throw "No se encontró el código fuente: $src" }

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
if (-not (Test-Path $csc)) { throw 'No se encontró csc.exe de .NET Framework 4 en Windows.' }

# Detener instancia previa si el ejecutable está bloqueado
Get-Process -Name 'ZK-BatteryBar' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 150

$args = @(
    '/nologo',
    '/optimize+',
    '/target:winexe',
    '/platform:anycpu',
    '/warn:4',
    "/out:$out",
    '/r:System.Windows.Forms.dll',
    '/r:System.Drawing.dll',
    '/r:System.Web.Extensions.dll'
)
if ($WarningsAsErrors) { $args += '/warnaserror+' }

$ico = Join-Path $here '..\launcher\zk-custom.ico'
if (Test-Path $ico) { $args += "/win32icon:$ico" }
$args += $src

$output = & $csc @args 2>&1
if ($output) { $output | ForEach-Object { Write-Host $_ } }
if ($LASTEXITCODE -ne 0) { throw "csc.exe devolvió código $LASTEXITCODE" }
if (-not (Test-Path $out)) { throw "No se generó $out" }

Write-Host "Compilado correctamente: $out" -ForegroundColor Green
