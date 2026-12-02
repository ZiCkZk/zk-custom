<#
  Test-ZKCatalogThemes.ps1 - parte ELEVADA de la verificacion de los temas de serie del catalogo (pendiente P4).
  En cada ronda aplica un tema distinto a cada estilo (barra, Inicio, Explorador, notificaciones, Configuracion) con el
  Explorador cerrado, abre Inicio, notificaciones, una carpeta y Configuracion para que se apliquen, y escribe marcas
  "ZKROUND <n> <mod>=<tema>" en OutputDebugString. El escuchador SIN elevar (Watch-ZKDebugOutput.ps1) recoge marcas y
  errores en orden, y Read-ZKCatalogThemeAudit atribuye cada error a su tema. Antes guarda los ajustes EXACTOS de los
  5 mods y el loggingEnabled, y al final los deja como estaban (siempre, en finally).
#>
param([string]$Root = (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent), [int]$MaxRounds = 0, [int]$SettleSec = 9)
$ErrorActionPreference = 'Continue'
$out = Join-Path $Root 'cache\selftest\p4'
New-Item -ItemType Directory -Force -Path $out | Out-Null
Import-Module (Join-Path $Root 'modules\Core.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Windhawk.psm1') -Force -DisableNameChecking
$bk = Join-Path $out ('bk-' + (Get-Date -Format 'HHmmss')); New-Item -ItemType Directory -Force -Path $bk | Out-Null
Initialize-ZKCustom -Root $Root -BackupDir $bk
Add-Type -Namespace ZkCat -Name K -MemberDefinition @'
[DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern void OutputDebugString(string s);
[DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
'@
function Mark([string]$s) { [ZkCat.K]::OutputDebugString("ZKROUND $s") }
function Press([byte[]]$keys) { foreach ($k in $keys) { [ZkCat.K]::keybd_event($k, 0, 0, [UIntPtr]::Zero) }; [array]::Reverse($keys); foreach ($k in $keys) { [ZkCat.K]::keybd_event($k, 0, 2, [UIntPtr]::Zero) } }
$cli = Join-Path $env:ProgramFiles 'Windhawk\windhawk-cli.exe'
$themes = @(Import-Csv (Join-Path $out 'temas.csv'))
$mods = @($themes | ForEach-Object Mod | Select-Object -Unique)
$byMod = @{}; foreach ($m in $mods) { $byMod[$m] = @($themes | Where-Object Mod -eq $m | ForEach-Object Tema) }
$rounds = ($byMod.Values | ForEach-Object { $_.Count } | Measure-Object -Maximum).Maximum
if ($MaxRounds -gt 0) { $rounds = [Math]::Min($rounds, $MaxRounds) }
# Copia exacta de los ajustes y del registro de cada mod (se restauran tal cual)
$saved = @{}; $savedLog = @{}
foreach ($m in $mods) {
    $f = Join-Path $bk "$m.settings.json"
    & $cli mod settings get $m --json 2>$null | Out-File -LiteralPath $f -Encoding utf8
    $saved[$m] = $f
    try { $savedLog[$m] = [bool]((& $cli mod config get $m --json 2>$null | ConvertFrom-Json).data.config.loggingEnabled) } catch { $savedLog[$m] = $false }
}
try {
    Restart-Explorer -WhileStopped { foreach ($m in $mods) { & $cli mod config set $m loggingEnabled true --quiet 2>$null | Out-Null } }
    for ($r = 0; $r -lt $rounds; $r++) {
        $plan = @{}; foreach ($m in $mods) { $list = $byMod[$m]; if ($r -lt $list.Count) { $plan[$m] = $list[$r] } }
        Mark "$r INICIO"
        Restart-Explorer -WhileStopped {
            foreach ($m in $plan.Keys) {
                $tmp = Join-Path $env:TEMP "zk-theme-$m.json"
                [IO.File]::WriteAllText($tmp, (ConvertTo-Json @{ theme = $plan[$m] }), (New-Object Text.UTF8Encoding($false)))
                & $cli mod settings write $m $tmp --quiet 2>$null | Out-Null
                Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            }
        }
        Restart-ShellHosts
        Start-Sleep 3
        foreach ($m in $plan.Keys) { Mark "$r $m=$($plan[$m])" }
        Press @(0x5B); Start-Sleep -Milliseconds 2500; Press @(0x1B); Start-Sleep -Milliseconds 600          # Inicio
        Press @(0x5B, 0x4E); Start-Sleep -Milliseconds 2500; Press @(0x1B); Start-Sleep -Milliseconds 600    # Win+N notificaciones
        Start-Process explorer.exe "$env:USERPROFILE\Downloads"; Start-Process 'ms-settings:personalization'
        Start-Sleep $SettleSec
        Mark "$r FIN"
        Get-Process SystemSettings -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Write-Host ("ronda {0}/{1}: {2}" -f ($r + 1), $rounds, (($plan.GetEnumerator() | ForEach-Object { "$($_.Key -replace 'windows-11-|-styler','')=$($_.Value)" }) -join ' | '))
    }
} finally {
    Mark 'RESTAURANDO'
    Restart-Explorer -WhileStopped {
        foreach ($m in $mods) {
            try {
                $j = Get-Content -LiteralPath $saved[$m] -Raw -Encoding UTF8 | ConvertFrom-Json
                $tmp = Join-Path $env:TEMP "zk-restore-$m.json"
                [IO.File]::WriteAllText($tmp, (ConvertTo-Json $j.data.settings -Depth 10), (New-Object Text.UTF8Encoding($false)))
                & $cli mod settings write $m $tmp --quiet 2>$null | Out-Null
                Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            } catch { Write-Host "[!!] no se pudieron restaurar los ajustes de $m (copia: $($saved[$m]))" }
            & $cli mod config set $m loggingEnabled ([string]$savedLog[$m]).ToLower() --quiet 2>$null | Out-Null
        }
    }
    Restart-ShellHosts
    # Comprobacion: ajustes identicos a la copia
    $diff = foreach ($m in $mods) { $a = (Get-Content -LiteralPath $saved[$m] -Raw | ConvertFrom-Json).data.settings | ConvertTo-Json -Depth 10 -Compress; $b = (& $cli mod settings get $m --json 2>$null | ConvertFrom-Json).data.settings | ConvertTo-Json -Depth 10 -Compress; if ($a -ne $b) { $m } }
    "ajustes restaurados identicos: $(-not $diff) $(if ($diff) { '(distintos: ' + ($diff -join ', ') + ')' })" | Set-Content (Join-Path $out 'restauracion.txt')
    Mark 'FINTOTAL'
}
