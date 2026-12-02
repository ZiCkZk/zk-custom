<#
  Test-ZKStylerLogs.ps1 - parte ELEVADA de la prueba de registros XAML (pendiente P4). Activa loggingEnabled en los mods
  de estilos con el Explorador cerrado, recarga barra/Inicio/notificaciones/Configuracion, abre una carpeta y
  Configuracion para que los estilos se apliquen, espera y vuelve a dejar loggingEnabled como estaba. El escuchador
  (Watch-ZKDebugOutput.ps1) se lanza aparte, SIN elevar, antes de esta parte.
#>
param([string]$Root = (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent), [int]$WaitSec = 35)
$ErrorActionPreference = 'Continue'
Import-Module (Join-Path $Root 'modules\Core.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Windhawk.psm1') -Force -DisableNameChecking
$bk = Join-Path $Root ('cache\selftest\p4\bk-' + (Get-Date -Format 'HHmmss')); New-Item -ItemType Directory -Force -Path $bk | Out-Null
Initialize-ZKCustom -Root $Root -BackupDir $bk
$cli = Join-Path $env:ProgramFiles 'Windhawk\windhawk-cli.exe'
$mods = @('windows-11-taskbar-styler', 'windows-11-start-menu-styler', 'windows-11-notification-center-styler', 'windows-11-file-explorer-styler', 'windows-11-settings-styler', 'lock-screen-clock-styler')
$installed = @(Get-WindhawkModList)
$mods = @($mods | Where-Object { $_ -in $installed })
$prev = @{}
foreach ($m in $mods) { try { $prev[$m] = [bool]((& $cli mod config get $m --json 2>$null | ConvertFrom-Json).data.config.loggingEnabled) } catch { $prev[$m] = $false } }
try {
    Restart-Explorer -WhileStopped { foreach ($m in $mods) { & $cli mod config set $m loggingEnabled true --quiet 2>$null | Out-Null } }
    Restart-ShellHosts
    Start-Sleep 4
    Start-Process explorer.exe "$env:USERPROFILE\Downloads"
    Start-Process 'ms-settings:personalization'
    Start-Sleep $WaitSec
} finally {
    Restart-Explorer -WhileStopped { foreach ($m in $mods) { & $cli mod config set $m loggingEnabled ([string]$prev[$m]).ToLower() --quiet 2>$null | Out-Null } }
    Get-Process SystemSettings -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    $after = foreach ($m in $mods) { "$m=" + [bool]((& $cli mod config get $m --json 2>$null | ConvertFrom-Json).data.config.loggingEnabled) }
    "loggingEnabled restaurado: $($after -join ', ')" | Set-Content (Join-Path $bk 'restaurado.txt')
    Get-ChildItem -LiteralPath $bk -Recurse -File | Where-Object { $_.Extension -notin '.txt', '.log' } | Remove-Item -Force -ErrorAction SilentlyContinue
}
