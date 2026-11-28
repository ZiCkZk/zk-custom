#Requires -Version 5.1
<#
.SYNOPSIS
    UpdateGuard de ZK-Custom: detecta automáticamente actualizaciones de Windows 11 (cambios en CurrentBuild o UBR),
    actualiza los mods de Windhawk instalados y re-aplica config.json con respaldo nativo si algún mod aún no soporta
    la nueva compilación.
.EXAMPLE
    .\tools\Watch-WindowsUpdate.ps1 -Register
    .\tools\Watch-WindowsUpdate.ps1 -Simulate
#>
param(
    [switch]$Register,
    [switch]$Unregister,
    [switch]$Simulate
)

$ErrorActionPreference = 'Stop'
$Root = Resolve-Path (Join-Path $PSScriptRoot '..')
$CacheDir = Join-Path $Root 'cache'
New-Item -ItemType Directory -Force -Path $CacheDir | Out-Null
$StatePath = Join-Path $CacheDir 'last-applied-build.json'
$LogPath   = Join-Path $CacheDir 'updateguard.log'
$TaskName  = 'ZK-Custom-UpdateGuard'

function Get-CurrentWinBuildInfo {
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    [ordered]@{
        build     = [int]$cv.CurrentBuild
        ubr       = [int]$cv.UBR
        updatedAt = (Get-Date -Format 'o')
    }
}

if ($Unregister) {
    try {
        if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
            Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        }
    } catch { }
    Remove-Item $StatePath -Force -ErrorAction SilentlyContinue
    Write-Output '[OK] UpdateGuard eliminado y cache\last-applied-build.json limpiado.'
    return
}

$cur = Get-CurrentWinBuildInfo

if ($Register) {
    [IO.File]::WriteAllText($StatePath, (ConvertTo-Json $cur -Depth 4), (New-Object Text.UTF8Encoding($false)))
    try {
        $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PSCommandPath`""
        $trg = New-ScheduledTaskTrigger -AtLogOn
        $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
        # Con privilegios elevados: Install.ps1 necesita administrador y, sin esto, pediria UAC en cada inicio de sesion
        # (o fallaria en silencio porque la tarea es oculta). Solo para el usuario actual y en su sesion interactiva.
        $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $prn = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
        $trg.UserId = $user
        Register-ScheduledTask -TaskName $TaskName -Action $act -Trigger $trg -Settings $set -Principal $prn -Force | Out-Null
    } catch { }
    Write-Output "[OK] UpdateGuard registrado (Build $($cur.build).$($cur.ubr))."
    return
}

$prev = $null
if (Test-Path $StatePath) {
    try { $prev = Get-Content $StatePath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $prev = $null }
}

if ($Simulate) {
    $simPrev = [pscustomobject]@{ build = ($cur.build - 1); ubr = 0 }
    $changed = ($simPrev.build -ne $cur.build -or $simPrev.ubr -ne $cur.ubr)
    return [pscustomobject]@{
        Simulated    = $true
        PrevBuild    = "$($simPrev.build).$($simPrev.ubr)"
        CurrentBuild = "$($cur.build).$($cur.ubr)"
        NeedsRepair  = $changed
        Action       = 'UpdateWindhawkAndReapplyConfig'
    }
}

if (-not $prev) {
    [IO.File]::WriteAllText($StatePath, (ConvertTo-Json $cur -Depth 4), (New-Object Text.UTF8Encoding($false)))
    return
}

if ([int]$prev.build -eq [int]$cur.build -and [int]$prev.ubr -eq [int]$cur.ubr) {
    return
}

# Cambio de compilación / UBR detectado: auto-reparación silenciosa
$stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
Add-Content -Path $LogPath -Value "[$stamp] UpdateGuard detecto cambio de Windows: $($prev.build).$($prev.ubr) -> $($cur.build).$($cur.ubr)" -Encoding UTF8

Import-Module (Join-Path $Root 'modules\Core.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Windhawk.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Compat.psm1') -Force -DisableNameChecking

try {
    $wh = Get-WindhawkInfo
    if ($wh.Cli) {
        foreach ($mid in (Get-WindhawkModList)) {
            Invoke-WindhawkCli -Arguments @('mod', 'update', $mid, '--quiet') -AllowFailure | Out-Null
        }
        Add-Content -Path $LogPath -Value "[$stamp] Mods de Windhawk actualizados." -Encoding UTF8
    }
    $cfgFile = Join-Path $Root 'config.json'
    if (Test-Path $cfgFile) {
        # En un proceso aparte: Install.ps1 termina con 'exit <codigo>' y asi se lee su resultado real
        $ip = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $Root 'Install.ps1')`"", '-ConfigPath', "`"$cfgFile`"", '-SkipRestorePoint') -WindowStyle Hidden -Wait -PassThru
        if ($ip.ExitCode -ne 0) { throw "Install.ps1 devolvio $($ip.ExitCode)" }
        Add-Content -Path $LogPath -Value "[$stamp] config.json reaplicado correctamente." -Encoding UTF8
    }
} catch {
    # Respaldo de colores y transparencia nativos de Windows 11 si algún mod aún no soporta la nueva build
    Add-Content -Path $LogPath -Value "[$stamp] Aviso al reaplicar: $($_.Exception.Message). Activando respaldo nativo de color/transparencia." -Encoding UTF8
    try {
        Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name 'EnableTransparency' -Value 1 -Type DWord -ErrorAction SilentlyContinue
    } catch { }
} finally {
    [IO.File]::WriteAllText($StatePath, (ConvertTo-Json $cur -Depth 4), (New-Object Text.UTF8Encoding($false)))
}
