#Requires -Version 5.1
<#
.SYNOPSIS
    UpdateGuard de ZK-Custom: en cada inicio de sesion detecta
      - actualizaciones de Windows 11 (cambio de CurrentBuild o UBR) y
      - cambios del codigo de Translucent Windows (Windhawk actualizo el mod sobre el que se aplico el parche),
    y entonces actualiza los mods, vuelve a aplicar el parche y config.json, y hace una comprobacion de salud de 5 s
    (0 cierres/avisos de explorer.exe y parche compilado). Si el parche ya no compila (el autor cambio HandleEffects u
    otro anclaje), queda activa la red de seguridad (mod original + niveles degradados en Compat.psm1) y la cabecera de
    ZK-Custom lo avisa (cache\glass-status.json).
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
$TwSource  = Join-Path $env:ProgramData 'Windhawk\ModsSource\translucent-windows.wh.cpp'

function Get-TwFingerprint {
    # Huella del codigo ORIGINAL del mod sobre el que se aplica el parche (version + SHA-256)
    if (-not (Test-Path $TwSource)) { return [ordered]@{ twVersion = $null; twHash = $null } }
    $code = [IO.File]::ReadAllText($TwSource)
    $ver = if ($code -match '(?m)^//\s*@version\s+(\S+)') { $Matches[1] } else { $null }
    [ordered]@{ twVersion = $ver; twHash = (Get-FileHash $TwSource -Algorithm SHA256).Hash }
}

function Get-CurrentWinBuildInfo {
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    $s = [ordered]@{
        build     = [int]$cv.CurrentBuild
        ubr       = [int]$cv.UBR
        updatedAt = (Get-Date -Format 'o')
    }
    $tw = Get-TwFingerprint
    $s.twVersion = $tw.twVersion; $s.twHash = $tw.twHash
    $s
}

function Write-GuardLog([string]$msg) { Add-Content -Path $LogPath -Value "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $msg" -Encoding UTF8 }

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
    Write-Output "[OK] UpdateGuard registrado (Build $($cur.build).$($cur.ubr), Translucent Windows $($cur.twVersion))."
    return
}

$prev = $null
if (Test-Path $StatePath) {
    try { $prev = Get-Content $StatePath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $prev = $null }
}

# Que cambio: Windows (build/UBR) o el codigo del mod de cristal (actualizado por Windhawk)
function Get-GuardChanges($p, $c) {
    $r = @()
    if (-not $p) { return $r }
    if ([int]$p.build -ne [int]$c.build -or [int]$p.ubr -ne [int]$c.ubr) { $r += "Windows $($p.build).$($p.ubr) -> $($c.build).$($c.ubr)" }
    $pHash = if ($p.PSObject.Properties['twHash']) { [string]$p.twHash } else { '' }
    if ($pHash -and $c.twHash -and $pHash -ne $c.twHash) { $r += "Translucent Windows $($p.twVersion) -> $($c.twVersion)" }
    $r
}

if ($Simulate) {
    $simPrev = [pscustomobject]@{ build = ($cur.build - 1); ubr = 0; twVersion = '0.0'; twHash = 'SIMULADO' }
    $changes = Get-GuardChanges $simPrev ([pscustomobject]$cur)
    return [pscustomobject]@{
        Simulated    = $true
        PrevBuild    = "$($simPrev.build).$($simPrev.ubr)"
        CurrentBuild = "$($cur.build).$($cur.ubr)"
        NeedsRepair  = [bool]$changes
        Changes      = $changes
        Action       = 'UpdateWindhawkReapplyPatchAndConfig+HealthCheck5s'
    }
}

if (-not $prev) {
    [IO.File]::WriteAllText($StatePath, (ConvertTo-Json $cur -Depth 4), (New-Object Text.UTF8Encoding($false)))
    return
}

$changes = @(Get-GuardChanges $prev ([pscustomobject]$cur))
if (-not $changes) { return }

# Cambio detectado: auto-reparacion silenciosa
Write-GuardLog "UpdateGuard detecto: $($changes -join '; ')"
Import-Module (Join-Path $Root 'modules\Core.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Windhawk.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Compat.psm1') -Force -DisableNameChecking

$started = Get-Date
$bk = Join-Path $Root ('backups\' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-updateguard')
try {
    $wh = Get-WindhawkInfo
    if ($wh.Cli) {
        # Respaldo previo de cada .wh.cpp antes de actualizar mods (politica P0: recuperacion determinista)
        $srcBkDir = Join-Path $bk 'mods-source-before'
        New-Item -ItemType Directory -Force -Path $srcBkDir | Out-Null
        $modsSrcRoot = Join-Path $env:ProgramData 'Windhawk\ModsSource'
        # translucent-windows queda FIJADO en la version probada con el parche (decision del 30/11/2026, pendiente P8):
        # se actualiza a mano cuando el parche este adaptado y tools\Test-ModPatchCompile.ps1 + Invoke-ZKThirdPartyGlass.ps1 pasen
        foreach ($mid in (Get-WindhawkModList | Where-Object { $_ -notlike 'local@*' -and $_ -ne 'translucent-windows' })) {
            $whCpp = Join-Path $modsSrcRoot "$mid.wh.cpp"
            if (Test-Path -LiteralPath $whCpp) { Copy-Item -LiteralPath $whCpp -Destination (Join-Path $srcBkDir "$mid.wh.cpp") -Force }
            Invoke-WindhawkCli -Arguments @('mod', 'update', $mid, '--quiet') -AllowFailure | Out-Null
        }
        Write-GuardLog "Mods de Windhawk actualizados (respaldo .wh.cpp en $srcBkDir)."
    }
    $cfgFile = Join-Path $Root 'config.json'
    if (Test-Path -LiteralPath $cfgFile) {
        # En un proceso aparte: Install.ps1 termina con 'exit <codigo>' y asi se lee su resultado real. Install vuelve a
        # aplicar el parche sobre el codigo nuevo (Install-ZKTranslucentTextPatch) o activa la red de seguridad.
        $ip = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $Root 'Install.ps1')`"", '-ConfigPath', "`"$cfgFile`"", '-BackupDir', "`"$bk`"", '-SkipRestorePoint') -WindowStyle Hidden -Wait -PassThru
        if ($ip.ExitCode -ne 0) { throw "Install.ps1 devolvio $($ip.ExitCode)" }
        Write-GuardLog 'config.json reaplicado correctamente.'
    }
    # Comprobacion de salud de 5 s: explorer.exe sin cierres/avisos y estado del parche
    $health = Test-ZKExplorerHealth -Since $started -WaitSec 5
    $gs = $null; try { $gs = Get-Content (Join-Path $CacheDir 'glass-status.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
    if ($health.Healthy) { Write-GuardLog 'Salud: explorer.exe estable (0 cierres, 0 avisos 0xc0000005).' }
    else { Write-GuardLog "Salud: $(@($health.Crashes).Count) cierres y $(@($health.Popups).Count) avisos de explorer.exe; mods en perfil seguro: $((@($health.SuspectMods)) -join ', ')" }
    if ($gs -and $gs.state -ne 'patched') { Write-GuardLog "Red de seguridad del cristal activa: $($gs.detail)" }
    elseif ($gs) { Write-GuardLog "Parche de Translucent Windows al dia ($($gs.version))." }
} catch {
    # Respaldo de colores y transparencia nativos de Windows 11 si algun mod aun no soporta la nueva build
    Write-GuardLog "Aviso al reaplicar: $($_.Exception.Message). Activando respaldo nativo de color/transparencia."
    try {
        Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name 'EnableTransparency' -Value 1 -Type DWord -ErrorAction SilentlyContinue
    } catch { }
} finally {
    $cur = Get-CurrentWinBuildInfo   # huella del mod tras la actualizacion
    [IO.File]::WriteAllText($StatePath, (ConvertTo-Json $cur -Depth 4), (New-Object Text.UTF8Encoding($false)))
}
