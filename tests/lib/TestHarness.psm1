# TestHarness.psm1 - Infraestructura comun del Banco de Pruebas Total de ZK-Custom (P3).
# Provee aislamiento en cache\testbench-sandbox\, guardia SHA-256 de datos reales, aserciones y stubs de windhawk-cli.

$script:THResults = New-Object System.Collections.Generic.List[object]

function Reset-ZKTestResults {
    $script:THResults.Clear()
}

function Get-ZKTestResults {
    $script:THResults.ToArray()
}

function Add-ZKTestResult {
    param(
        [Parameter(Mandatory)][string]$Suite,
        [Parameter(Mandatory)][string]$Name,
        [ValidateSet('PASS','FAIL','PENDIENTE-1A1')][string]$Status,
        [string]$Detail = ''
    )
    $entry = [pscustomobject]@{
        Suite     = $Suite
        Prueba    = $Name
        Resultado = $Status
        Detalle   = $Detail
    }
    $script:THResults.Add($entry)
    $tag = switch ($Status) { 'PASS' { '[PASS]' } 'FAIL' { '[FAIL]' } default { '[PENDIENTE-1A1]' } }
    $col = switch ($Status) { 'PASS' { 'Green' }  'FAIL' { 'Red' }    default { 'Yellow' } }
    Write-Host "$tag [$Suite] $Name :: $Detail" -ForegroundColor $col
    $entry
}

function Get-ZKIntegritySnapshot {
    <# Captura los hashes SHA-256 de config.json, profiles\autosave-anterior.json y el inventario de backups\*-aplicar. #>
    param([Parameter(Mandatory)][string]$Root)
    $cfgPath  = Join-Path $Root 'config.json'
    $autoPath = Join-Path $Root 'profiles\autosave-anterior.json'
    $bkRoot   = Join-Path $Root 'backups'
    $bks = @(Get-ChildItem -LiteralPath $bkRoot -Directory -Filter '*-aplicar' -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { $_.Name })
    [pscustomobject]@{
        ConfigHash   = if (Test-Path -LiteralPath $cfgPath)  { (Get-FileHash -LiteralPath $cfgPath  -Algorithm SHA256).Hash } else { '' }
        AutosaveHash = if (Test-Path -LiteralPath $autoPath) { (Get-FileHash -LiteralPath $autoPath -Algorithm SHA256).Hash } else { '' }
        BackupCount  = $bks.Count
        BackupNames  = ($bks -join '|')
    }
}

function Assert-ZKIntegrityUnchanged {
    param([Parameter(Mandatory)]$Before, [Parameter(Mandatory)]$After)
    $diffs = New-Object System.Collections.Generic.List[string]
    if ($Before.ConfigHash   -ne $After.ConfigHash)   { $diffs.Add("config.json modificado ($($Before.ConfigHash) -> $($After.ConfigHash))") }
    if ($Before.AutosaveHash -ne $After.AutosaveHash) { $diffs.Add("profiles\autosave-anterior.json modificado") }
    if ($Before.BackupNames  -ne $After.BackupNames)  { $diffs.Add("backups\*-aplicar alterados ($($Before.BackupCount) -> $($After.BackupCount))") }
    [pscustomobject]@{ Ok = ($diffs.Count -eq 0); Diffs = $diffs.ToArray() }
}

function New-ZKSandboxDir {
    param([Parameter(Mandatory)][string]$Root, [string]$SubName = '')
    $base = Join-Path $Root 'cache\testbench-sandbox'
    $dir  = if ($SubName) { Join-Path $base $SubName } else { $base }
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $dir
}

function Remove-ZKSandboxDir {
    param([Parameter(Mandatory)][string]$Root)
    $base = Join-Path $Root 'cache\testbench-sandbox'
    if (Test-Path -LiteralPath $base) {
        Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function New-ZKWindhawkCliStub {
    <# Crea un stub de windhawk-cli en el sandbox para pruebas sin elevacion (-Sandbox). #>
    param([Parameter(Mandatory)][string]$SandboxDir)
    $stubDir = Join-Path $SandboxDir 'wh-stub'
    New-Item -ItemType Directory -Force -Path $stubDir | Out-Null
    $stubCmd = Join-Path $stubDir 'windhawk-cli-stub.ps1'
    $code = @'
param([string[]]$ArgsIn)
$cmd = ($ArgsIn -join ' ')
if ($cmd -match '^mod list') { "translucent-windows`t1.8.2`tenabled`tTranslucent Windows" }
elseif ($cmd -match '^mod settings defaults') { '{"schemaVersion":1,"success":true,"data":{"settings":{"theme":"","controlStyles[0].target":"","controlStyles[0].styles[0]":""}}}' }
else { '{"schemaVersion":1,"success":true}' }
'@
    [IO.File]::WriteAllText($stubCmd, $code, (New-Object Text.UTF8Encoding($true)))
    $stubCmd
}

Export-ModuleMember -Function Reset-ZKTestResults, Get-ZKTestResults, Add-ZKTestResult, Get-ZKIntegritySnapshot, Assert-ZKIntegrityUnchanged, New-ZKSandboxDir, Remove-ZKSandboxDir, New-ZKWindhawkCliStub
