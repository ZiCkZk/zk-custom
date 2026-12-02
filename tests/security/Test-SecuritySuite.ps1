# Test-SecuritySuite.ps1 - Bateria 2: Zip Slip, Zip Bomb, binarios, Save-Download Fail-Closed, XAML peligroso y UNC.
param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$SandboxDir)

$sDir = Join-Path $SandboxDir 'sec'; New-Item -ItemType Directory -Force -Path $sDir | Out-Null

# 1. Zip Slip (..\..\ fuera de carpeta destino)
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$slipZip = Join-Path $sDir 'zipslip.zip'
$slipDst = Join-Path $sDir 'slip-out'; New-Item -ItemType Directory -Force -Path $slipDst | Out-Null
$fs = [IO.File]::Create($slipZip)
try {
    $za = New-Object IO.Compression.ZipArchive($fs, [IO.Compression.ZipArchiveMode]::Create)
    try {
        $e1 = $za.CreateEntry('..\..\escaped-zk.png'); $sw1 = New-Object IO.StreamWriter($e1.Open()); $sw1.Write('PNG'); $sw1.Dispose()
        $e2 = $za.CreateEntry('ok.png'); $sw2 = New-Object IO.StreamWriter($e2.Open()); $sw2.Write('PNG'); $sw2.Dispose()
    } finally { $za.Dispose() }
} finally { $fs.Dispose() }
$slipRes = Expand-ZKSafeArchive -ArchivePath $slipZip -DestDir $slipDst
$escaped = (Test-Path -LiteralPath (Join-Path $SandboxDir 'escaped-zk.png')) -or (Test-Path -LiteralPath (Join-Path $sDir 'escaped-zk.png'))
Add-ZKTestResult 'Security' 'Zip Slip (..\..\ fuera de destino)' $(if (-not $escaped) { 'PASS' } else { 'FAIL' }) "escaped=$escaped, kept=$($slipRes.KeptFiles.Count)"

# 2. Zip Bomb (limite de tamano descomprimido)
$bombZip = Join-Path $sDir 'bomb.zip'
$bombSrc = Join-Path $sDir 'bomb-src'; New-Item -ItemType Directory -Force -Path $bombSrc | Out-Null
$big = New-Object byte[] (3MB)
[IO.File]::WriteAllBytes((Join-Path $bombSrc 'huge.png'), $big)
[IO.Compression.ZipFile]::CreateFromDirectory($bombSrc, $bombZip)
$bombRes = Expand-ZKSafeArchive -ArchivePath $bombZip -DestDir (Join-Path $sDir 'bomb-out') -MaxExpandedMB 1
Add-ZKTestResult 'Security' 'Zip Bomb (rechazo antes de extraer)' $(if ($bombRes.Rejected) { 'PASS' } else { 'FAIL' }) "rejected=$($bombRes.Rejected); $($bombRes.Reason)"

# 3. Bloqueo de ejecutables (.exe/.dll/.scr/.ps1) en paquetes
$binSrc = Join-Path $sDir 'bin-src'; New-Item -ItemType Directory -Force -Path $binSrc | Out-Null
foreach ($n in 'a.exe', 'b.dll', 'c.scr', 'd.ps1', 'safe.png') { [IO.File]::WriteAllText((Join-Path $binSrc $n), 'data') }
$binZip = Join-Path $sDir 'bins.zip'
[IO.Compression.ZipFile]::CreateFromDirectory($binSrc, $binZip)
$binRes = Expand-ZKSafeArchive -ArchivePath $binZip -DestDir (Join-Path $sDir 'bin-out')
Add-ZKTestResult 'Security' 'Bloqueo de ejecutables (.exe/.dll/.scr/.ps1)' $(if ($binRes.KeptFiles.Count -eq 1 -and $binRes.PurgedCount -eq 4) { 'PASS' } else { 'FAIL' }) "kept=$($binRes.KeptFiles.Count), purged=$($binRes.PurgedCount)"

# 4. Save-Download -RequireSha256 (Fail-Closed) + bloqueo automatico en .exe/.scr
Initialize-ZKCustom -Root $Root -BackupDir $sDir -DryRun
$fcExplicit = $false; try { [void](Save-Download -Url 'https://example.invalid/x.zip' -FileName 'sec.zip' -RequireSha256) } catch { $fcExplicit = ($_.Exception.Message -match 'Fail-Closed') }
$fcExe      = $false; try { [void](Save-Download -Url 'https://example.invalid/x.scr' -FileName 'Lively.scr') } catch { $fcExe = ($_.Exception.Message -match 'Fail-Closed') }
Add-ZKTestResult 'Security' 'Save-Download Fail-Closed (-RequireSha256 y .exe/.scr)' $(if ($fcExplicit -and $fcExe) { 'PASS' } else { 'FAIL' }) "explicit=$fcExplicit, autoExeScr=$fcExe"

# 5. Filtro XAML peligroso (Test-ZKSafeStylerValue)
$badPayloads = @(
    '<ObjectDataProvider MethodName="Start"/>',
    '<Grid x:Class="Evil.Run"/>',
    '<x:Code>System.Diagnostics.Process.Start("calc")</x:Code>',
    '<ResourceDictionary Source="\\127.0.0.1\share\x.xaml"/>'
)
$rejCount = @($badPayloads | Where-Object { -not (Test-ZKSafeStylerValue -Value $_) }).Count
$okLegit  = Test-ZKSafeStylerValue -Value '<AcrylicBrush BackgroundSource="HostBackdrop" TintColor="#101010" TintOpacity="0.4"/>'
Add-ZKTestResult 'Security' 'Test-ZKSafeStylerValue (XAML peligroso vs AcrylicBrush)' $(if ($rejCount -eq 4 -and $okLegit) { 'PASS' } else { 'FAIL' }) "rechazados=$rejCount/4, legitimo=$okLegit"

# 6. Bloqueo de rutas UNC en Resolve-ZKVSThemesDownloadUrl
$uncUrl = Resolve-ZKVSThemesDownloadUrl -Url '\\127.0.0.1\share\evil.zip' -Html '<a href="\\127.0.0.1\a.zip">x</a>'
Add-ZKTestResult 'Security' 'Bloqueo de rutas UNC en descargas' $(if (-not $uncUrl) { 'PASS' } else { 'FAIL' }) "resultado='$uncUrl'"

# 7. Regla 3: cero binarios/scripts sueltos en assets\ y cache\ (excepto DLLs compiladas de iconos)
$unsafe = @(Find-ZKUnsafeBinaries -Paths @((Join-Path $Root 'assets'), (Join-Path $Root 'cache')) | Where-Object { $_.FullName -notlike "$SandboxDir*" })
Add-ZKTestResult 'Security' 'Regla 3: cero binarios/scripts en assets\ y cache\' $(if ($unsafe.Count -eq 0) { 'PASS' } else { 'FAIL' }) "$($unsafe.Count) archivo(s)"
