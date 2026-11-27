#Requires -Version 5.1
# 40-Cursors.ps1 - instala un pack de cursores (.cur/.ani + install.inf) sin ejecutar el .inf.
# Si un pack de VSThemes o local no incluye .inf, genera automáticamente zk-auto.inf con los 15 roles estándar.
param($Config, $Root)

function New-ZKAutoCursorInf {
    <# Genera un archivo zk-auto.inf válido mapeando los roles estándar de Windows a partir de .cur/.ani sueltos. #>
    param(
        [Parameter(Mandatory)][string]$Dir,
        [Parameter(Mandatory)][string]$SchemeName
    )
    $files = @(Get-ChildItem -LiteralPath $Dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.cur', '.ani' } | Sort-Object Name)
    if ($files.Count -eq 0) { throw "No hay archivos .cur o .ani en $Dir" }

    $roleRx = [ordered]@{
        pointer   = 'normal|arrow|pointer|default|select(?!.*link|.*prec)'
        help      = 'help|question|ayuda'
        work      = 'work|appstart|background|bg'
        busy      = 'busy|wait|load|espera'
        cross     = 'cross|prec|precision'
        text      = 'text|beam|ibeam|caret'
        hand      = 'hand|pen|nwpen|pencil'
        unavailiable = 'unavail|no\b|ban|block|prohib'
        vert      = 'vert|ns|size_ns|resize_v|updown'
        horz      = 'horz|ew|we|size_we|resize_h|leftright'
        dgn1      = 'dgn1|nwse|diag1|size_nwse'
        dgn2      = 'dgn2|nesw|diag2|size_nesw'
        move      = 'move|all|size_all|sizeall'
        alternate = 'alt|up\b|uparrow'
        link      = 'link|finger|point_hand'
    }
    $fallback = $files[0].Name
    $picked = [ordered]@{}
    foreach ($rk in $roleRx.Keys) {
        $hit = $files | Where-Object { $_.BaseName -match "(?i)$($roleRx[$rk])" } | Select-Object -First 1
        $picked[$rk] = if ($hit) { $hit.Name } else { $fallback }
    }
    $safeScheme = ($SchemeName -replace '[^\w\-\s]+', '').Trim()
    if (-not $safeScheme) { $safeScheme = 'ZK-CursorPack' }
    $folderLeaf = ($safeScheme -replace '\s+', '-')
    $infPath = Join-Path $Dir 'zk-auto.inf'

    $lines = @(
        '[Version]',
        'signature="$CHICAGO$"',
        '',
        '[DefaultInstall]',
        'CopyFiles = Scheme.Cur',
        'AddReg    = Scheme.Reg',
        '',
        '[DestinationDirs]',
        "Scheme.Cur = 10,`"%CUR_DIR%`"",
        '',
        '[Scheme.Reg]',
        'HKCU,"Control Panel\Cursors\Schemes","%SCHEME_NAME%",,"%10%\%CUR_DIR%\%pointer%,%10%\%CUR_DIR%\%help%,%10%\%CUR_DIR%\%work%,%10%\%CUR_DIR%\%busy%,%10%\%CUR_DIR%\%cross%,%10%\%CUR_DIR%\%text%,%10%\%CUR_DIR%\%hand%,%10%\%CUR_DIR%\%unavailiable%,%10%\%CUR_DIR%\%vert%,%10%\%CUR_DIR%\%horz%,%10%\%CUR_DIR%\%dgn1%,%10%\%CUR_DIR%\%dgn2%,%10%\%CUR_DIR%\%move%,%10%\%CUR_DIR%\%alternate%,%10%\%CUR_DIR%\%link%"',
        '',
        '[Strings]',
        "CUR_DIR       = `"Cursors\$folderLeaf`"",
        "SCHEME_NAME   = `"$safeScheme`""
    )
    foreach ($rk in $picked.Keys) { $lines += ("{0,-13} = `"{1}`"" -f $rk, $picked[$rk]) }
    [IO.File]::WriteAllText($infPath, ($lines -join "`r`n"), (New-Object Text.UTF8Encoding($false)))
    $infPath
}

if (-not $Config -or -not $Root) { return }

$c = $Config.cursors
if (-not $c -or (-not $c.source -and -not $c.localDir)) { Write-Step 'No hay pack de cursores configurado' -Level Skip; return }
$ctx = Get-ZKContext

if ($c.localDir) {
    $dir = if ([IO.Path]::IsPathRooted($c.localDir)) { $c.localDir } else { Join-Path $Root $c.localDir }
    $name = if ($c.name) { [string]$c.name } else { Split-Path $dir -Leaf }
    if ($ctx.DryRun) { Write-Step "Aplicar pack local/VSThemes de cursores '$name'" -Level Skip; return }
    if (-not (Test-Path -LiteralPath $dir)) { throw "No existe la carpeta de cursores: $dir" }
} else {
    $zip  = Get-Resource -Spec $c
    $name = [IO.Path]::GetFileNameWithoutExtension($zip)
    if ($ctx.DryRun) { Write-Step "Extraer $name, leer su .inf$(if ($c.variant) { " (variante $($c.variant))" }) y aplicar el esquema" -Level Skip; return }
    $dir = Expand-ToCache -ZipPath $zip -Name $name
}

$infs = @(Get-ChildItem -LiteralPath $dir -Recurse -Filter '*.inf')
$variant = if ($c.variant) { $c.variant } elseif ($infs | Where-Object { $_.Directory.Name -like '*Regular*' }) { 'Regular' } else { $null }
if ($variant) { $infs = @($infs | Where-Object { $_.Directory.Name -like "*$variant*" }) }
$inf = $infs | Sort-Object { $_.Directory.Name.Length }, { if ($_.Name -ieq 'install.inf') { 0 } else { 1 } } | Select-Object -First 1
if (-not $inf) {
    # Autogenerar zk-auto.inf cuando el autor no incluyó archivo .inf
    $curDirWithFiles = Get-ChildItem -LiteralPath $dir -Recurse -File | Where-Object { $_.Extension -in '.cur', '.ani' } | Select-Object -First 1
    if (-not $curDirWithFiles) { throw "No se encontró ningún .inf ni archivos .cur/.ani en $name." }
    $autoInfPath = New-ZKAutoCursorInf -Dir $curDirWithFiles.Directory.FullName -SchemeName $name
    $inf = Get-Item -LiteralPath $autoInfPath
    Write-Step "Archivo zk-auto.inf autogenerado para '$name'" -Level Ok
}

$s = Read-CursorInf -Path $inf.FullName
if (-not $s.Values.Count) { throw "El .inf de $name no tiene entradas de cursores reconocibles." }
$destRel = if ($s.DestRel) { $s.DestRel -replace '^%SystemRoot%\\?', '' } else { "Cursors\$($inf.Directory.Name)" }
$dest = Join-Path $env:SystemRoot $destRel
New-Item -ItemType Directory -Force -Path $dest | Out-Null
Get-ChildItem -LiteralPath $inf.Directory.FullName -File | Where-Object { $_.Extension -in '.cur', '.ani' } | Copy-Item -Destination $dest -Force
Write-Step "Cursores copiados a $dest" -Level Ok

$key = 'HKCU:\Control Panel\Cursors'
if ($s.Scheme) {
    Set-RegValue $key '' $s.Scheme -Type String
    if ($s.SchemeList) { Set-RegValue "$key\Schemes" $s.Scheme $s.SchemeList -Type ExpandString }
}
foreach ($kv in $s.Values.GetEnumerator()) { Set-RegValue $key $kv.Key $kv.Value -Type ExpandString }
Set-RegValue $key 'Scheme Source' 1
Update-SystemParameter -Action 0x57   # SPI_SETCURSORS
Write-Step "Esquema '$($s.Scheme)' aplicado ($($s.Values.Count) punteros)" -Level Ok
