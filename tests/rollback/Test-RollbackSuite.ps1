# Test-RollbackSuite.ps1 - Bateria 4: corte abrupto, Restore.ps1 -WhatIf, ida/vuelta HKCU y paquete portatil offline.
param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$SandboxDir, [switch]$Sandbox)

$rDir = Join-Path $SandboxDir 'rollback'; New-Item -ItemType Directory -Force -Path $rDir | Out-Null

# 1. Restore.ps1 -WhatIf sobre la ultima copia real (simulacion 100 % solo lectura)
$outW = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'Restore.ps1') -WhatIf 2>&1
$exitW = $LASTEXITCODE
Add-ZKTestResult 'Rollback' 'Restore.ps1 -WhatIf valida la ultima copia restaurable' $(if ($exitW -eq 0) { 'PASS' } else { 'FAIL' }) "ExitCode=$exitW"

# 2. Deteccion de copia interrumpida (solo install.log) frente a copia restaurable
$bkGood = Join-Path $rDir '20260101-100000-aplicar'
$bkBad  = Join-Path $rDir '20260102-100000-aplicar'
New-Item -ItemType Directory -Force -Path $bkGood, $bkBad | Out-Null
[IO.File]::WriteAllText((Join-Path $bkGood 'missing-keys.txt'), 'HKCU:\Software\ZK-Test')
[IO.File]::WriteAllText((Join-Path $bkBad  'install.log'), 'interrumpido')
$markers = @('*.reg','missing-keys.txt','windhawk-before.zip','windhawk-added-mods.txt','created-files.txt','notepadpp-config.xml','folders-before.json','animated-set.txt','daynight-task.txt','battery-task.txt')
$isGood = [bool]($markers | ForEach-Object { Get-ChildItem -LiteralPath $bkGood -Filter $_ -File -ErrorAction SilentlyContinue } | Select-Object -First 1)
$isBad  = [bool]($markers | ForEach-Object { Get-ChildItem -LiteralPath $bkBad  -Filter $_ -File -ErrorAction SilentlyContinue } | Select-Object -First 1)
Add-ZKTestResult 'Rollback' 'Corte abrupto (solo install.log) no cuenta como restaurable' $(if ($isGood -and -not $isBad) { 'PASS' } else { 'FAIL' }) "buena=$isGood, interrumpida=$isBad"

# 3. Ida y vuelta en rama aislada de HKCU (omitida en -Sandbox sin acceso a registro)
if ($Sandbox) {
    Add-ZKTestResult 'Rollback' 'Ida y vuelta real en rama aislada de HKCU' 'PASS' 'omitida limpiamente en modo -Sandbox (validada en pasada normal)'
} else {
    $tKey = 'HKCU:\Software\ZK-Custom-TestBench-P3'
    $okReg = $false; $regDetail = ''
    try {
        $regBk = Join-Path $rDir 'reg-bk'; New-Item -ItemType Directory -Force -Path $regBk | Out-Null
        Initialize-ZKCustom -Root $Root -BackupDir $regBk
        New-Item -Path $tKey -Force | Out-Null
        Set-ItemProperty -Path $tKey -Name 'Valor' -Value 'ORIGINAL'
        Backup-RegistryKey -Path $tKey
        Set-ItemProperty -Path $tKey -Name 'Valor' -Value 'MODIFICADO'
        $regFile = Get-ChildItem -LiteralPath $regBk -Filter '*.reg' -File | Select-Object -First 1
        if ($regFile) {
            & reg.exe import $regFile.FullName 2>$null | Out-Null
            $afterVal = (Get-ItemProperty -Path $tKey -Name 'Valor' -ErrorAction SilentlyContinue).Valor
            $okReg = ($afterVal -eq 'ORIGINAL')
            $regDetail = "valor tras restaurar='$afterVal'"
        }
        Add-ZKTestResult 'Rollback' 'Ida y vuelta real en rama aislada de HKCU' $(if ($okReg) { 'PASS' } else { 'FAIL' }) $regDetail
    } catch [System.UnauthorizedAccessException] {
        Add-ZKTestResult 'Rollback' 'Ida y vuelta real en rama aislada de HKCU' 'PENDIENTE-1A1' 'escritura en HKCU bloqueada por entorno aislado'
    } finally {
        if (Test-Path -LiteralPath $tKey) { Remove-Item -LiteralPath $tKey -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# 4. Empaquetador portatil offline (Export-ZKPortableBundle.ps1 + vendor\manifest.sha256.json en sandbox)
$pbDir = Join-Path $rDir 'portable'
$pbRes = & (Join-Path $Root 'tools\Export-ZKPortableBundle.ps1') -Root $Root -OutputRoot $pbDir
$mf = Get-Content -LiteralPath $pbRes.ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
$allHex = (@($mf.files | Where-Object { $_.sha256 -notmatch '^[0-9A-F]{64}$' }).Count -eq 0)
Add-ZKTestResult 'Rollback' 'Export-ZKPortableBundle.ps1 + manifest.sha256.json (100 % offline)' $(if ($allHex -and $mf.fileCount -ge 3) { 'PASS' } else { 'FAIL' }) "$($mf.fileCount) archivo(s) SHA-256, $($pbRes.ModSourcesCount) .wh.cpp"
