<#
  Invoke-ZKExplorerPopupRepro.ps1 - reproduce el aviso "Exception Processing Message 0xc0000005" (pendiente P1) en las
  condiciones reales en que aparecio: una ventana de carpeta abierta mientras Install.ps1 cambia de verdad tema,
  cursores, fuentes, fondo y barra (alterna entre config.json y cache\config.anterior.json en cada ronda).
  -DisableMods desactiva esos mods de Windhawk (con el Explorador cerrado) durante las rondas: sirve para bisecar.
  Al terminar SIEMPRE: vuelve a activar los mods desactivados y deja aplicado config.json.
  Todo lo de prueba va a cache\selftest\p1\<fecha>\ (las copias .reg se borran al final: regla 3).
  Uso (administrador): powershell -ExecutionPolicy Bypass -File tools\audit\Invoke-ZKExplorerPopupRepro.ps1 -Rounds 6 [-DisableMods a,b]
#>
param([string]$Root = (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent), [int]$Rounds = 6, [string[]]$DisableMods = @(), [string]$Tag = 'base', [string]$Only = 'Theme,Tweaks,Taskbar,Cursors,Fonts,Wallpaper')
$ErrorActionPreference = 'Continue'
# Con -File, "a,b,c" llega como UN texto: se separa aqui
$DisableMods = @($DisableMods | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$out = Join-Path $Root ("cache\selftest\p1\" + (Get-Date -Format 'yyyyMMdd-HHmmss') + "-$Tag")
New-Item -ItemType Directory -Force -Path $out | Out-Null
Start-Transcript -Path (Join-Path $out 'repro.log') -Force | Out-Null
Import-Module (Join-Path $Root 'modules\Core.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Windhawk.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Compat.psm1') -Force -DisableNameChecking
Initialize-ZKCustom -Root $Root -BackupDir (Join-Path $out 'bk')

$cfgA = Join-Path $out 'cfg-a.json'; $cfgB = Join-Path $out 'cfg-b.json'
Copy-Item -LiteralPath (Join-Path $Root 'config.json') -Destination $cfgA
Copy-Item -LiteralPath (Join-Path $Root 'cache\config.anterior.json') -Destination $cfgB
$only = $Only   # modulos de Install.ps1 que se aplican en cada ronda (para aislar el que desencadena el aviso)
$results = @()
try {
    if ($DisableMods) {
        Write-Host "Desactivando para la prueba: $($DisableMods -join ', ')"
        Restart-Explorer -WhileStopped { foreach ($m in $DisableMods) { Invoke-WindhawkCli -Arguments @('mod', 'disable', $m, '--quiet') -AllowFailure | Out-Null } }
    }
    for ($i = 1; $i -le $Rounds; $i++) {
        $cfg = if ($i % 2) { $cfgB } else { $cfgA }
        Start-Process explorer.exe "$env:USERPROFILE\Downloads"; Start-Sleep 4
        $t = Get-Date
        $env:ZK_TEST_KEEP_FOLDERS = '1'
        $p = Start-Process powershell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$Root\Install.ps1`"", '-ConfigPath', "`"$cfg`"", '-Only', $only, '-NoExplorerRestart', '-SkipRestorePoint', '-BackupDir', "`"$out\r$i`"" -PassThru -WindowStyle Hidden
        if (-not $p.WaitForExit(240000)) { try { $p.Kill() } catch { }; Write-Host "  ronda ${i}: Install colgado (>4 min) y detenido" }
        Remove-Item Env:ZK_TEST_KEEP_FOLDERS -ErrorAction SilentlyContinue
        Start-Sleep 4
        $pop = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 26 } -MaxEvents 30 -ErrorAction SilentlyContinue | Where-Object { $_.TimeCreated -ge $t -and $_.Message -match 'explorer' -and $_.Message -match '0xc0000005' })
        $crash = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Id = 1000 } -MaxEvents 30 -ErrorAction SilentlyContinue | Where-Object { $_.TimeCreated -ge $t -and [string]$_.Properties[0].Value -eq 'explorer.exe' })
        $hung = @(Get-Process explorer -ErrorAction SilentlyContinue | Where-Object { -not $_.Responding })
        $results += [pscustomobject]@{ Ronda = $i; Estilo = $(if ($cfg -eq $cfgA) { 'config.json' } else { 'config.anterior' }); Install = $p.ExitCode; Avisos = $pop.Count; Cierres = $crash.Count; Colgados = $hung.Count
                                       Hora = $(if ($pop) { $pop[0].TimeCreated.ToString('HH:mm:ss') } else { '' }) }
        Write-Host ("  ronda {0} ({1}): Install {2}, avisos {3}, cierres {4}, procesos colgados {5}" -f $i, $results[-1].Estilo, $p.ExitCode, $pop.Count, $crash.Count, $hung.Count)
        # Ventanas de carpeta de la ronda (y colgadas) fuera antes de la siguiente
        Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -match '/factory' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    }
} finally {
    Write-Host '=== Restaurando: mods y config.json ==='
    $env:ZK_TEST_KEEP_FOLDERS = $null
    if ($DisableMods) { Restart-Explorer -WhileStopped { foreach ($m in $DisableMods) { Invoke-WindhawkCli -Arguments @('mod', 'enable', $m, '--quiet') -AllowFailure | Out-Null } } }
    $p = Start-Process powershell -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$Root\Install.ps1`"", '-ConfigPath', "`"$Root\config.json`"", '-Only', $only, '-NoExplorerRestart', '-SkipRestorePoint', '-BackupDir', "`"$out\final`"" -PassThru -WindowStyle Hidden
    [void]$p.WaitForExit(240000)
    Get-ChildItem -LiteralPath $out -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -notin '.log', '.csv', '.json' } | Remove-Item -Force -ErrorAction SilentlyContinue
    $results | Export-Csv (Join-Path $out 'rondas.csv') -NoTypeInformation -Encoding UTF8
    Write-Host ("RESUMEN {0}: {1} rondas, {2} con aviso, {3} con cierre, {4} con proceso colgado. Desactivados: {5}" -f $Tag, $results.Count, @($results | Where-Object Avisos).Count, @($results | Where-Object Cierres).Count, @($results | Where-Object Colgados).Count, $(if ($DisableMods) { $DisableMods -join ', ' } else { 'ninguno' }))
    Stop-Transcript | Out-Null
}
