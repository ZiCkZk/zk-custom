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

# Detener la instancia en ejecución (bloquea el .exe) y recordar que estaba activa para relanzarla al terminar
$running = @(Get-Process -Name 'ZK-BatteryBar' -ErrorAction SilentlyContinue)
$wasRunning = $running.Count -gt 0
$relaunchArgs = $null
if ($wasRunning) {
    # Se conservan los argumentos con los que se lanzó (estilo, umbral, etc.) para relanzarlo igual
    try { $cl = (Get-CimInstance Win32_Process -Filter "ProcessId=$($running[0].Id)" -ErrorAction Stop).CommandLine; if ($cl -match '^\s*"[^"]+"\s+(.+)$' -or $cl -match '^\s*\S+\s+(.+)$') { $relaunchArgs = $Matches[1] } } catch { }
    Write-Host "ZK-BatteryBar está en ejecución (PID $($running[0].Id)): se detiene para poder recompilar..." -ForegroundColor Yellow
    foreach ($p in $running) { try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch { } }
    Start-Sleep -Milliseconds 400
    if (Get-Process -Name 'ZK-BatteryBar' -ErrorAction SilentlyContinue) {
        $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        $why = if ($isAdmin) { 'Windows no permitió cerrarlo.' } else { 'Se lanzó con permisos de administrador y esta consola no los tiene.' }
        Write-Host "[XX] No se pudo detener ZK-BatteryBar.exe: $why" -ForegroundColor Red
        Write-Host '     Abre PowerShell como Administrador y repite:  powershell -ExecutionPolicy Bypass -File tools\battery\Build-BatteryBar.ps1' -ForegroundColor Red
        exit 5
    }
}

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

if ($wasRunning) {
    $sp = @{ FilePath = $out; WindowStyle = 'Hidden' }
    if ($relaunchArgs) { $sp.ArgumentList = $relaunchArgs }
    Start-Process @sp
    Write-Host "ZK-BatteryBar relanzado en segundo plano$(if ($relaunchArgs) { " ($relaunchArgs)" })." -ForegroundColor Green
}
exit 0
