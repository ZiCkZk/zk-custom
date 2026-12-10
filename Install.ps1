#Requires -Version 5.1
<#
.SYNOPSIS
    ZK-Custom - aplica la personalizacion descrita en config.json de forma modular y reversible.
.EXAMPLE
    .\Install.ps1                     # aplica todos los modulos activos en config.json
    .\Install.ps1 -DryRun             # muestra lo que haria, sin tocar nada
    .\Install.ps1 -Only Theme,Fonts   # solo esos modulos
#>
[CmdletBinding()]
param(
    [string]$ConfigPath,
    [string[]]$Only,
    [string]$BackupDir,
    [switch]$SkipRestorePoint,
    [switch]$NoExplorerRestart,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$script:ZKExitCode = 0
$Root = $PSScriptRoot
# --- Configuracion (V2-002) ---
# config.json es del usuario y no esta en Git: si falta, una instalacion nueva parte de la plantilla config.example.json
# (se copia; la plantilla nunca se modifica). Un -ConfigPath explicito que no existe es un error, no se sustituye.
if ($ConfigPath) {
    if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
        Write-Host "[XX] No existe el archivo indicado con -ConfigPath: $ConfigPath" -ForegroundColor Red
        exit 1
    }
} else {
    $ConfigPath = Join-Path $Root 'config.json'
    if (-not (Test-Path -LiteralPath $ConfigPath)) {
        $examplePath = Join-Path $Root 'config.example.json'
        if (-not (Test-Path -LiteralPath $examplePath -PathType Leaf)) {
            Write-Host "[XX] Falta config.json y tampoco existe la plantilla config.example.json en $Root" -ForegroundColor Red
            exit 1
        }
        if ($DryRun) {
            # La simulacion no escribe nada: usa la plantilla directamente
            Write-Host '[!!] No hay config.json: la simulacion usa la plantilla config.example.json (no se copia).' -ForegroundColor Yellow
            $ConfigPath = $examplePath
        } else {
            Copy-Item -LiteralPath $examplePath -Destination $ConfigPath
            Write-Host '[!!] No habia config.json: se ha creado a partir de config.example.json (configuracion de fabrica, todos los modulos desactivados). Elige tu personalizacion con Wizard.cmd.' -ForegroundColor Yellow
        }
    }
}
if ($Only) { $Only = $Only -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ } }

# --- Auto-elevacion (no hace falta en simulacion) ---
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin -and -not $DryRun) {
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    foreach ($kv in $PSBoundParameters.GetEnumerator()) {
        if ($kv.Value -is [System.Management.Automation.SwitchParameter]) { if ($kv.Value.IsPresent) { $argList += "-$($kv.Key)" } }
        elseif ($kv.Value -is [array]) { $argList += "-$($kv.Key)", ($kv.Value -join ',') }
        else { $safeVal = ([string]$kv.Value) -replace '"', '\"'; $argList += "-$($kv.Key)", "`"$safeVal`"" }
    }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit
}

# --- Preparacion ---
# En simulacion no se crea nada en backups\ (asi Restore.ps1 y la limpieza nunca eligen una carpeta vacia como "ultima copia")
if (-not $BackupDir) {
    $BackupDir = if ($DryRun) { Join-Path $Root ("cache\dryrun\" + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
                 else { Join-Path $Root ("backups\" + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
}
New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
Start-Transcript -Path (Join-Path $BackupDir 'install.log') | Out-Null

try {
    Import-Module (Join-Path $Root 'modules\Core.psm1') -Force -DisableNameChecking -Global
    Import-Module (Join-Path $Root 'modules\Windhawk.psm1') -Force -DisableNameChecking -Global
    $global:ZKPendingIcon = $null; $global:ZKPendingMods = $null
    $Config = Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    Initialize-ZKCustom -Root $Root -BackupDir $BackupDir -DryRun:$DryRun
    $iu = Get-ZKInteractiveUserContext
    if ($iu -and $iu.IsDifferentAccount -and -not $DryRun) {
        if ($iu.AppData)      { $env:APPDATA      = $iu.AppData }
        if ($iu.LocalAppData) { $env:LOCALAPPDATA = $iu.LocalAppData }
        Write-Step "Elevacion UAC bajo otra cuenta: redirigiendo perfil y registro al usuario interactivo $($iu.UserName) ($($iu.SID))" -Level Ok
    }

    Write-Section "ZK-Custom :: $($Config.meta.name) v$($Config.meta.version)"
    $build = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').CurrentBuild
    if ($build -lt [int]$Config.meta.minBuild) { throw "Se necesita Windows 11 build $($Config.meta.minBuild) o superior (este equipo: $build)." }
    Write-Step "Windows build $build | copia de seguridad en $BackupDir" -Level Ok

    # --- Compatibilidad: corrige combinaciones que dan fallos graficos (y aplica el modo de bajos recursos) ---
    Import-Module (Join-Path $Root 'modules\Compat.psm1') -Force -DisableNameChecking -Global
    $low = [bool](Get-ZKProp (Get-ZKProp $Config 'performance') 'lowResources')
    Write-Section $(if ($low) { 'Compatibilidad (modo bajos recursos)' } else { 'Compatibilidad' })
    $compat = Repair-ZKConfig -Config $Config -Build $build -LowResources:$low -SafeModeMods (Get-ZKSafeModeMods $Root)
    if ($compat.Fixes.Count) { foreach ($f in $compat.Fixes) { Write-Step $f -Level Warn } }
    else { Write-Step 'Ninguna combinacion problematica' -Level Ok }
    # Lo corregido se aplica aunque no estuviera entre los cambios pendientes
    if ($Only -and $compat.Modules.Count) { $Only = @(@($Only) + @($compat.Modules) | Select-Object -Unique) }
    if ($compat.Mods.Count -and $null -ne (Get-ZKProp $Config.windhawk 'applyOnly')) {
        $Config.windhawk.applyOnly = @(@($Config.windhawk.applyOnly) + @($compat.Mods) | Select-Object -Unique)
    }

    if (-not $SkipRestorePoint) { New-SafeRestorePoint -Description "ZK-Custom $($Config.meta.name)" }

    $modules = Get-ChildItem (Join-Path $Root 'modules') -Filter '*.ps1' |
               Where-Object { $_.Name -match '^\d\d-' } | Sort-Object Name
    $failed = 0
    # El aviso 0xc0000005 en ventanas de carpeta tenia causa raiz en Send-SettingChange (lParam no nulo, corregido el
    # 30/11/2026); ya no se cierran las carpetas al aplicar. Close-ZKFolderWindows sigue en Core.psm1 por si hiciera falta.
    $global:ZKReopenFolders = @()
    foreach ($m in $modules) {
        $name = $m.BaseName -replace '^\d\d-', ''
        if ($Only) { if ($name -notin $Only) { continue } }
        elseif (-not $Config.modules.$name) { Write-Step "$name desactivado en config.json" -Level Skip; continue }

        Write-Section $name
        try { & $m.FullName -Config $Config -Root $Root }
        catch { $failed++; Write-Step "Fallo en el modulo $($name): $($_.Exception.Message)" -Level Error }
    }

    # Un solo reinicio del Explorador (el cambio de iconos va dentro, con el Explorador cerrado).
    # Se detiene Lively antes de reiniciar Explorer y se relanza despues para evitar su error de "Explorer reiniciado dos veces en 30s".
    # Hay mods de Windhawk pendientes: el reinicio es obligatorio (se aplican con el Explorador cerrado)
    if (-not $NoExplorerRestart -or $global:ZKPendingIcon -or $global:ZKPendingMods) {
        $livelyExe = $null
        $livelyWasRunning = $false
        if (-not $DryRun) {
            $lp = Get-Process -Name 'Lively' -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($lp) {
                $livelyWasRunning = $true
                try { $livelyExe = $lp.Path } catch { }
                Get-Process -Name 'Lively' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 600
            }
        }
        $restartAt = Get-Date
        Restart-Explorer -WhileStopped { Invoke-PendingWindhawkChanges }
        # Vigilancia: 10 s tras el reinicio sin cierres (ID 1000) ni avisos 0xc0000005 (ID 26) de explorer.exe
        if (-not $DryRun) {
            $health = Test-ZKExplorerHealth -Since $restartAt -WaitSec 10
            if ($health.Healthy) { Write-Step 'Explorador estable: 0 cierres y 0 avisos 0xc0000005 en los 10 s posteriores' -Level Ok }
            else {
                foreach ($c in $health.Crashes) { Write-Step "explorer.exe se cerro: modulo $($c.Module) codigo $($c.Code) desplazamiento $($c.Offset)" -Level Error }
                foreach ($pp in $health.Popups) { Write-Step "Aviso del sistema en explorer.exe: $($pp.Text)" -Level Warn }
                if ($health.SuspectMods) {
                    Set-ZKSafeMode -Root $Root -ModIds $health.SuspectMods -Reason 'cierre de explorer.exe tras aplicar'
                    Write-Step "Perfil seguro: desactivado(s) $($health.SuspectMods -join ', ') para evitar bucles de reinicio" -Level Warn
                }
            }
        }
        if ($livelyWasRunning -and -not $DryRun) {
            if (-not $livelyExe) {
                $livelyExe = @("$env:LOCALAPPDATA\Programs\Lively Wallpaper\Lively.exe", "$env:ProgramFiles\Lively Wallpaper\Lively.exe", "${env:ProgramFiles(x86)}\Lively Wallpaper\Lively.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
            }
            if ($livelyExe -and (Test-Path -LiteralPath $livelyExe)) {
                Start-Sleep -Seconds 2
                $safeLively = $livelyExe -replace '"', ''
                Start-Process explorer.exe -ArgumentList "`"$safeLively`""
                Write-Step 'Lively Wallpaper relanzado limpiamente tras reiniciar Explorer' -Level Ok
            }
        }
    }
    # Sin reinicio del Explorador: las carpetas cerradas al empezar se reabren aqui
    if (-not $DryRun -and @($global:ZKReopenFolders).Count) {
        foreach ($f in @($global:ZKReopenFolders)) { $sf = ([string]$f) -replace '"', ''; Start-Process explorer.exe -ArgumentList "`"$sf`"" -ErrorAction SilentlyContinue }
        Write-Step "Carpetas abiertas restauradas: $(@($global:ZKReopenFolders).Count)" -Level Ok
        $global:ZKReopenFolders = @()
    }
    # Registrar UpdateGuard (blindaje automatico post-actualizacion de Windows)
    $ug = Join-Path $Root 'tools\Watch-WindowsUpdate.ps1'
    if ((Test-Path $ug) -and -not $DryRun) {
        try { & $ug -Register | Out-Null; Write-Step 'UpdateGuard activo (reparacion automatica tras actualizaciones de Windows)' -Level Ok } catch { }
    } elseif ($DryRun) {
        Write-Step 'Registrar UpdateGuard (cache\last-applied-build.json + tarea silenciosa)' -Level Skip
    }

    Write-Section 'Listo'
    if ($failed) { Write-Step "$failed modulo(s) con errores; revisa el log." -Level Warn; $script:ZKExitCode = 1 }
    if ($DryRun) { Write-Step 'Simulacion terminada: no se ha cambiado nada en Windows ni en backups' -Level Ok }
    else { Write-Step "Para deshacer: .\Restore.ps1 -BackupDir `"$BackupDir`"" -Level Ok }
}
catch {
    $msg = "Instalacion detenida: $($_.Exception.Message)"
    if (Get-Command Write-Step -ErrorAction SilentlyContinue) { Write-Step $msg -Level Error } else { Write-Host "[XX] $msg" -ForegroundColor Red }
    $script:ZKExitCode = 1
}
finally {
    Stop-Transcript | Out-Null
}
exit $script:ZKExitCode
