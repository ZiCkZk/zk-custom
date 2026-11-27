# 38-BatteryMonitor.ps1 - monitor nativo de batería inalámbrica en la barra de tareas (ZK-BatteryBar.exe).
# Registra una tarea programada silenciosa al inicio de sesión y guarda respaldo en backups\<fecha>\battery-task.txt.
param($Config, $Root)

$b = Get-ZKProp $Config 'battery'
$ctx = Get-ZKContext
$task = 'ZK-Custom Bateria inalambrica'

if (-not $b) { Write-Step 'Monitor de batería inalámbrica no configurado' -Level Skip; return }

$enabled = [bool](Get-ZKProp $b 'enabled')
if (-not $enabled) {
    if ($ctx.DryRun) { Write-Step "Detener ZK-BatteryBar y quitar la tarea '$task'" -Level Skip; return }
    Get-Process -Name 'ZK-BatteryBar' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    if (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $task -Confirm:$false
        Write-Step 'Monitor de batería inalámbrica desactivado' -Level Ok
    } else {
        Write-Step 'Monitor de batería inalámbrica desactivado' -Level Skip
    }
    return
}

$exe = Join-Path $Root 'tools\battery\ZK-BatteryBar.exe'
$builder = Join-Path $Root 'tools\battery\Build-BatteryBar.ps1'
if (-not (Test-Path $exe)) {
    if ($ctx.DryRun) {
        Write-Step "Compilar $exe con Build-BatteryBar.ps1" -Level Skip
    } elseif (Test-Path $builder) {
        Write-Step 'Compilando ZK-BatteryBar.exe con csc.exe...'
        & $builder | Out-Null
    } else {
        throw "No se encuentra $exe ni $builder"
    }
}

$low = [bool](Get-ZKProp (Get-ZKProp $Config 'performance') 'lowResources')
if (Get-ZKProp $b 'lowResources') { $low = $true }
$poll = [int](Get-ZKProp $b 'pollSeconds'); if ($poll -lt 15) { $poll = if ($low) { 120 } else { 60 } }
if ($low -and $poll -lt 120) { $poll = 120 }
$style = [string](Get-ZKProp $b 'style'); if (-not $style) { $style = 'compact' }
$backdrop = [bool](Get-ZKProp $b 'backdrop')
$lowThreshold = [int](Get-ZKProp $b 'lowThreshold'); if ($lowThreshold -lt 5) { $lowThreshold = 15 }
$showCharging = if ($null -ne (Get-ZKProp $b 'showCharging')) { [bool](Get-ZKProp $b 'showCharging') } else { $true }
$dimIdle = if ($null -ne (Get-ZKProp $b 'dimIdle')) { [bool](Get-ZKProp $b 'dimIdle') } else { $true }
$multiMonitor = if ($null -ne (Get-ZKProp $b 'multiMonitor')) { [bool](Get-ZKProp $b 'multiMonitor') } else { $true }
$fontFamily = [string](Get-ZKProp $b 'fontFamily'); if (-not $fontFamily) { $fontFamily = 'Segoe UI' }

$state = [ordered]@{
    palette     = $Config.palette
    performance = [ordered]@{ lowResources = $low }
    battery     = [ordered]@{
        enabled      = $true
        style        = $style
        backdrop     = $backdrop
        lowResources = $low
        pollSeconds  = $poll
        lowThreshold = $lowThreshold
        showCharging = $showCharging
        dimIdle      = $dimIdle
        multiMonitor = $multiMonitor
        fontFamily   = $fontFamily
    }
}

$appDir = Join-Path $env:APPDATA 'ZK-Custom'
$statePath = Join-Path $appDir 'battery.json'

if ($ctx.DryRun) {
    Write-Step "Tarea '$task': $exe --config `"$statePath`" (estilo=$style, píldora=$backdrop, sondeo=${poll}s)" -Level Skip
    return
}

New-Item -ItemType Directory -Force -Path $appDir | Out-Null
$wasNew = -not (Test-Path $statePath)
[IO.File]::WriteAllText($statePath, (ConvertTo-Json $state -Depth 8), (New-Object Text.UTF8Encoding($false)))
if ($wasNew) { Register-CreatedFile -Path $statePath }

$action = New-ScheduledTaskAction -Execute $exe -Argument "--config `"$statePath`""
$trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Days 0) -MultipleInstances IgnoreNew

Register-ScheduledTask -TaskName $task -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description 'ZK-Custom: monitor de batería inalámbrica en la barra de tareas' -Force | Out-Null
Add-Content -Path (Join-Path $ctx.BackupDir 'battery-task.txt') -Value $task -Encoding UTF8

# Reiniciar proceso para aplicar cambios inmediatamente
Get-Process -Name 'ZK-BatteryBar' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 150
Start-Process -FilePath $exe -ArgumentList "--config `"$statePath`"" -WindowStyle Hidden

Write-Step "Monitor de batería inalámbrica activo (estilo $style, píldora=$backdrop, sondeo ${poll}s)" -Level Ok
