#Requires -Version 5.1
<#
.SYNOPSIS
    Deshace una ejecucion de Install.ps1: registro, archivos creados, mods de Windhawk, cursores y fondo.
.EXAMPLE
    .\Restore.ps1                       # usa la copia restaurable mas reciente
    .\Restore.ps1 -BackupDir .\backups\20261111-214700
    .\Restore.ps1 -All -Force           # revierte TODAS las aplicaciones (de la mas nueva a la mas antigua), sin preguntas
.NOTES
    Las carpetas de backups\ que no contienen nada restaurable (por ejemplo, simulaciones antiguas con solo install.log)
    se ignoran al elegir la copia automaticamente. Devuelve ExitCode 0 si todo se restauro, 1 si hubo errores.
#>
param(
    [string]$BackupDir,
    [switch]$All,
    [switch]$Force   # ejecucion desatendida (restablecer de fabrica / scripts): no cambia el comportamiento, se acepta por compatibilidad
)

$Root = $PSScriptRoot
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($BackupDir) { $a += '-BackupDir', "`"$BackupDir`"" }
    if ($All) { $a += '-All' }
    if ($Force) { $a += '-Force' }
    # Se espera al proceso elevado para que quien llama reciba su codigo de salida real
    $p = Start-Process powershell.exe -Verb RunAs -ArgumentList $a -PassThru -Wait
    exit $(if ($p) { $p.ExitCode } else { 1 })
}

# Archivos que indican que una carpeta de backups\ tiene algo que deshacer
$script:RestorableMarkers = @('*.reg', 'missing-keys.txt', 'windhawk-before.zip', 'windhawk-added-mods.txt', 'created-files.txt',
                              'notepadpp-config.xml', 'folders-before.json', 'animated-set.txt', 'daynight-task.txt', 'battery-task.txt')
function Test-ZKRestorableBackup([string]$Dir) {
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir)) { return $false }
    foreach ($m in $script:RestorableMarkers) { if (Get-ChildItem -LiteralPath $Dir -Filter $m -File -ErrorAction SilentlyContinue | Select-Object -First 1) { return $true } }
    $false
}

$bkRoot = Join-Path $Root 'backups'
$restorable = @(Get-ChildItem $bkRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Where-Object { Test-ZKRestorableBackup $_.FullName })
$targets = @()
if ($BackupDir) {
    if (-not (Test-Path -LiteralPath $BackupDir)) { Write-Host "No existe la copia $BackupDir" -ForegroundColor Red; exit 1 }
    $targets = @((Resolve-Path -LiteralPath $BackupDir).Path)
} elseif ($All) {
    $targets = @($restorable | ForEach-Object { $_.FullName })
    if (-not $targets) { Write-Host 'No hay copias de seguridad restaurables en .\backups (nada que deshacer).' -ForegroundColor Yellow; exit 0 }
} else {
    if (-not $restorable) { Write-Host 'No hay copias de seguridad restaurables en .\backups' -ForegroundColor Red; exit 1 }
    $targets = @($restorable[0].FullName)
}

Import-Module (Join-Path $Root 'modules\Core.psm1') -Force -DisableNameChecking -Global
Import-Module (Join-Path $Root 'modules\Windhawk.psm1') -Force -DisableNameChecking -Global
$script:Errors = 0

function Invoke-ZKRestoreFromDir([string]$Dir) {
    Initialize-ZKCustom -Root $Root -BackupDir $Dir
    Write-Host "Restaurando desde $Dir" -ForegroundColor Magenta

    # 1. Mods de Windhawk (detener explorer.exe limpiamente antes de descargar hooks para evitar 0xc0000005)
    if ((Test-Path (Join-Path $Dir 'windhawk-before.zip')) -or (Test-Path (Join-Path $Dir 'windhawk-added-mods.txt'))) {
        Get-Process -Name 'explorer' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 600
        try { Restore-Windhawk -BackupDir $Dir } catch { $script:Errors++; Write-Host "[!!] Windhawk: $($_.Exception.Message)" -ForegroundColor Yellow }
    }

    # 2. Claves que no existian antes: se borran (solo dentro de HKCU, por seguridad)
    $missing = Join-Path $Dir 'missing-keys.txt'
    if (Test-Path $missing) {
        $allowedHklm = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP'   # pantalla de bloqueo
        Get-Content $missing -Encoding UTF8 | Where-Object { $_ -like 'HKCU:\*' -or $_ -eq $allowedHklm } | Select-Object -Unique | ForEach-Object {
            if (Test-Path $_) {
                try { Remove-Item $_ -Recurse -Force -ErrorAction Stop; Write-Host "[OK] Borrada $_" -ForegroundColor Green }
                catch { $script:Errors++; Write-Host "[!!] No se pudo borrar $_" -ForegroundColor Yellow }
            }
        }
    }

    # 3. Claves modificadas: se reimporta la copia
    Get-ChildItem $Dir -Filter '*.reg' | ForEach-Object {
        & reg.exe import $_.FullName 2>$null
        if ($LASTEXITCODE -eq 0) { Write-Host "[OK] $($_.Name)" -ForegroundColor Green }
        else { $script:Errors++; Write-Host "[!!] No se pudo importar $($_.Name)" -ForegroundColor Yellow }
    }

    # 4. Archivos creados por ZK-Custom (fragmento de Terminal, fuentes de usuario)
    $created = Join-Path $Dir 'created-files.txt'
    if (Test-Path $created) {
        Get-Content $created -Encoding UTF8 | Where-Object { $_ -and (Test-Path $_) } | ForEach-Object {
            try { Remove-Item $_ -Force -ErrorAction Stop; Write-Host "[OK] Borrado $_" -ForegroundColor Green }
            catch { Write-Host "[!!] $_ esta en uso; se borrara al reiniciar o puedes borrarlo a mano" -ForegroundColor Yellow }
        }
    }

    # 4a. Notepad++: su config.xml como estaba (con Notepad++ cerrado, porque lo reescribe al salir)
    $npBak = Join-Path $Dir 'notepadpp-config.xml'; $npPath = Join-Path $Dir 'notepadpp-config.path'
    if ((Test-Path $npBak) -and (Test-Path $npPath)) {
        if (Get-Process notepad++ -ErrorAction SilentlyContinue) { Write-Host '[!!] Cierra Notepad++ y vuelve a deshacer para recuperar su configuracion' -ForegroundColor Yellow }
        else { Copy-Item $npBak ((Get-Content $npPath -Encoding UTF8 | Select-Object -First 1).Trim()) -Force; Write-Host '[OK] Notepad++ como estaba' -ForegroundColor Green }
    }

    # 4b. Carpetas de colores: se deja el desktop.ini como estaba
    $fb = Join-Path $Dir 'folders-before.json'
    if (Test-Path $fb) {
        foreach ($e in @(Get-Content $fb -Raw -Encoding UTF8 | ConvertFrom-Json)) {
            $ini = Join-Path $e.path 'desktop.ini'
            if (-not (Test-Path -LiteralPath $ini)) { continue }
            attrib -s -h -r "$ini" | Out-Null
            if (-not $e.hadIni) { Remove-Item -LiteralPath $ini -Force; Write-Host "[OK] Carpeta $($e.path) como antes" -ForegroundColor Green; continue }
            $lines = [IO.File]::ReadAllLines($ini, [Text.Encoding]::Default) | Where-Object { $_ -notmatch '^\s*IconResource\s*=' }
            $out = New-Object System.Collections.Generic.List[string]
            foreach ($l in $lines) { $out.Add($l); if ($e.iconLine -and $l -match '^\s*\[\.ShellClassInfo\]') { $out.Add($e.iconLine) } }
            [IO.File]::WriteAllLines($ini, $out.ToArray(), [Text.Encoding]::Unicode)
            attrib +s +h "$ini" | Out-Null
            Write-Host "[OK] Carpeta $($e.path) como antes" -ForegroundColor Green
        }
        Start-Process ie4uinit.exe -ArgumentList '-show' -WindowStyle Hidden -ErrorAction SilentlyContinue
    }

    # 4c. Fondo animado: se cierra si lo puso esta aplicacion
    if (Test-Path (Join-Path $Dir 'animated-set.txt')) {
        $cu = @("$env:LOCALAPPDATA\Programs\Lively Wallpaper\Livelycu.exe", "$env:ProgramFiles\Lively Wallpaper\Livelycu.exe", "$env:LOCALAPPDATA\Programs\Lively Wallpaper\Lively.exe", "$env:ProgramFiles\Lively Wallpaper\Lively.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1   # Lively 2.x: Lively.exe acepta los comandos
        if ($cu) { & $cu closewp --monitor -1 2>$null | Out-Null; Write-Host '[OK] Fondo animado quitado' -ForegroundColor Green }
    }

    # 4d. Dia y noche: se quita la tarea programada que creo esta aplicacion
    $dn = Join-Path $Dir 'daynight-task.txt'
    if (Test-Path $dn) {
        foreach ($tn in (Get-Content $dn -Encoding UTF8 | Where-Object { $_ } | Select-Object -Unique)) {
            if (Get-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue) { Unregister-ScheduledTask -TaskName $tn -Confirm:$false; Write-Host "[OK] Tarea '$tn' quitada" -ForegroundColor Green }
        }
    }

    # 4e. Monitor de bateria inalambrica: detener proceso y quitar tarea programada
    $bt = Join-Path $Dir 'battery-task.txt'
    if (Test-Path $bt) {
        Get-Process -Name 'ZK-BatteryBar' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        foreach ($tn in (Get-Content $bt -Encoding UTF8 | Where-Object { $_ } | Select-Object -Unique)) {
            if (Get-ScheduledTask -TaskName $tn -ErrorAction SilentlyContinue) { Unregister-ScheduledTask -TaskName $tn -Confirm:$false; Write-Host "[OK] Tarea '$tn' quitada y ZK-BatteryBar detenido" -ForegroundColor Green }
        }
    }
}

foreach ($t in $targets) { Invoke-ZKRestoreFromDir $t }

# UpdateGuard: eliminar tarea programada y cache\last-applied-build.json (una sola vez)
$ugScript = Join-Path $Root 'tools\Watch-WindowsUpdate.ps1'
if (Test-Path $ugScript) {
    try { & $ugScript -Unregister | Out-Null; Write-Host '[OK] UpdateGuard eliminado y cache\last-applied-build.json limpiado' -ForegroundColor Green } catch { }
}

# 5. Avisar a Windows para que recargue cursores, fondo y fuentes (una sola vez)
Update-SystemParameter -Action 0x57
$wall = (Get-ItemProperty 'HKCU:\Control Panel\Desktop' -ErrorAction SilentlyContinue).Wallpaper
Update-SystemParameter -Action 0x14 -Value $wall
Send-SettingChange -Message 0x001D

Restart-Explorer
Restart-ShellHosts
if ($script:Errors) {
    Write-Host "Restauracion terminada con $($script:Errors) aviso(s). Revisa las lineas [!!]." -ForegroundColor Yellow
    exit 1
}
Write-Host "Restauracion completada ($($targets.Count) copia(s)). Algunos cambios (fuentes, Terminal) se ven al reabrir las aplicaciones." -ForegroundColor Magenta
exit 0
