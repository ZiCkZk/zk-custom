# Test-ConcurrencySuite.ps1 - Bateria 3: bloqueos FileShare.None, reentrancia UI, GDI+ Dispose y Build-BatteryBar.
param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$SandboxDir)

$cDir = Join-Path $SandboxDir 'conc'; New-Item -ItemType Directory -Force -Path $cDir | Out-Null

# 1. Bloqueo FileShare.None sobre config simulado y vsthemes-index simulado
$lockCfg = Join-Path $cDir 'locked-config.json'
[IO.File]::WriteAllText($lockCfg, '{"meta":{"name":"lock-test"}}', (New-Object Text.UTF8Encoding($false)))
$fs = [IO.File]::Open($lockCfg, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
$caughtLock = $false
try {
    try { [IO.File]::WriteAllText($lockCfg, '{}') } catch [IO.IOException] { $caughtLock = $true }
} finally { $fs.Dispose() }
$intact = ([IO.File]::ReadAllText($lockCfg) -eq '{"meta":{"name":"lock-test"}}')
Add-ZKTestResult 'Concurrency' 'Bloqueo FileShare.None preserva config intacto' $(if ($caughtLock -and $intact) { 'PASS' } else { 'FAIL' }) "caughtIO=$caughtLock, intact=$intact"

# 2. Reentrancia en Wizard.ps1 (Start-Run, Start-Undo, Start-CatalogSync)
$wTxt = [IO.File]::ReadAllText((Join-Path $Root 'Wizard.ps1'))
$reentOk = ($wTxt -match 'function Start-Run[\s\S]{0,120}if \(\$State\.Proc\) \{ return \}') -and
           ($wTxt -match 'function Start-Undo[\s\S]{0,120}if \(\$State\.Proc -or -not \$State\.LastBackup\) \{ return \}')
Add-ZKTestResult 'Concurrency' 'Guardas anti-reentrancia en Start-Run y Start-Undo' $(if ($reentOk) { 'PASS' } else { 'FAIL' }) "reentrancyGuard=$reentOk"

# 3. Auditoria estatica de Dispose() en VisualMetrics.psm1 y pruebas visuales (sin fugas $nppRef/$menuRef)
$vmTxt = [IO.File]::ReadAllText((Join-Path $Root 'tests\lib\VisualMetrics.psm1'))
$vmDisposeOk = ($vmTxt -match 'finally\s*\{[\s\S]*?\.Dispose\(\)')
Add-ZKTestResult 'Concurrency' 'VisualMetrics.psm1 libera Graphics/Bitmap en finally' $(if ($vmDisposeOk) { 'PASS' } else { 'FAIL' }) "tryFinallyDispose=$vmDisposeOk"

# 4. Compilacion limpia de ZK-BatteryBar.cs en el sandbox (sin tocar el .exe real ni detenerlo)
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$batCs = Join-Path $Root 'tools\battery\ZK-BatteryBar.cs'
if ((Test-Path -LiteralPath $csc) -and (Test-Path -LiteralPath $batCs)) {
    $tmpExe = Join-Path $cDir 'ZK-BatteryBar-sandbox.exe'
    $outCsc = & $csc /nologo /optimize+ /target:winexe /warn:4 "/out:$tmpExe" /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Web.Extensions.dll $batCs 2>&1
    $okBat = ($LASTEXITCODE -eq 0) -and (Test-Path -LiteralPath $tmpExe)
    Add-ZKTestResult 'Concurrency' 'Compilacion aislada de ZK-BatteryBar.cs (/warn:4)' $(if ($okBat) { 'PASS' } else { 'FAIL' }) "ExitCode=$LASTEXITCODE"
} else {
    Add-ZKTestResult 'Concurrency' 'Compilacion aislada de ZK-BatteryBar.cs' 'PENDIENTE-1A1' 'csc.exe o ZK-BatteryBar.cs no disponible'
}
