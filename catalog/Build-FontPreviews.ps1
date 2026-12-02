#Requires -Version 5.1
<#
.SYNOPSIS
    Genera miniaturas reales de cada fuente en catalog\static\fonts.json cargando el archivo .ttf/.otf
    directamente en memoria con System.Drawing.Text.PrivateFontCollection.AddFontFile() y renderizando
    texto + glifos Nerd Font reales (\uF121, \uF303, \uF07C, \uF418, \uF013).
#>
param(
    [switch]$Force,
    [switch]$Offline
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Drawing

$h = @{ 'User-Agent' = 'zk-custom' }
$root = $PSScriptRoot
$outV3 = Join-Path $root 'previews\fonts\v3'
$outLegacy = Join-Path $root 'previews\fonts'
$tmp = Join-Path $root '..\cache\fontsrc'
New-Item -ItemType Directory -Force -Path $outV3, $outLegacy, $tmp | Out-Null

$fontsPath = Join-Path $root 'static\fonts.json'
$rawFonts = Get-Content $fontsPath -Raw -Encoding UTF8 | ConvertFrom-Json
$fontsAll = if ($rawFonts -is [Array]) { $rawFonts } else { @($rawFonts) }
$fonts = @($fontsAll | Where-Object { $_.apply -and $_.apply.type -eq 'font' })

# Buscar fuentes .ttf/.otf ya presentes en caché o instaladas localmente
$localFontDirs = @(
    $tmp,
    (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'),
    (Join-Path $env:WINDIR 'Fonts')
) | Where-Object { Test-Path $_ }

$localFontFiles = @()
foreach ($ld in $localFontDirs) {
    $localFontFiles += @(Get-ChildItem -LiteralPath $ld -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.ttf', '.otf' })
}

$folders = $null
if (-not $Offline) {
    try {
        $top = (Invoke-RestMethod 'https://api.github.com/repos/ryanoasis/nerd-fonts/git/trees/master' -Headers $h -TimeoutSec 8).tree | Where-Object { $_.path -eq 'patched-fonts' }
        if ($top) { $folders = (Invoke-RestMethod "https://api.github.com/repos/ryanoasis/nerd-fonts/git/trees/$($top.sha)" -Headers $h -TimeoutSec 8).tree }
    } catch { $folders = $null }
}

function Find-LocalFontFile($fontEntry) {
    $flt = if ($fontEntry.apply.filter) { [string]$fontEntry.apply.filter } else { '' }
    $hit = $null
    if ($flt) {
        $hit = $localFontFiles | Where-Object { $_.Name -match $flt } | Sort-Object @{ e = { if ($_.Name -match 'NerdFont-Regular\.') { 0 } elseif ($_.Name -match 'Regular') { 1 } else { 2 } } }, @{ e = { $_.Name.Length } } | Select-Object -First 1
    }
    if (-not $hit -and $fontEntry.apply.family) {
        $baseKey = ($fontEntry.apply.family -replace 'Nerd Font.*$', '' -replace '\s+', '')
        if ($baseKey.Length -ge 3) {
            $hit = $localFontFiles | Where-Object { $_.Name -like "*$baseKey*" } | Sort-Object @{ e = { if ($_.Name -match 'Regular') { 0 } else { 1 } } } | Select-Object -First 1
        }
    }
    if ($hit) { $hit.FullName } else { $null }
}

# Fuente Nerd Font de respaldo local para garantizar glifos reales si una fuente específica no está descargada aún
$fallbackNerdFile = ($localFontFiles | Where-Object { $_.Name -match 'NerdFont.*Regular\.(ttf|otf)$' } | Select-Object -First 1)
$fallbackNerdPath = if ($fallbackNerdFile) { $fallbackNerdFile.FullName } else { $null }

$glyphLine = ([string][char]0xF121 + '   ' + [string][char]0xF303 + '   ' + [string][char]0xF07C + '   ' + [string][char]0xF418 + '   ' + [string][char]0xF013)
$rendered = 0
$loadedReal = 0

foreach ($f in $fonts) {
    $pngV3 = Join-Path $outV3 "$($f.id).png"
    $localPath = Find-LocalFontFile $f

    if (-not $localPath -and $folders -and -not $Offline) {
        try {
            $folderName = $f.apply.asset -replace '^\^', '' -replace '\\\.zip\$$', '' -replace '\\', ''
            $folder = $folders | Where-Object { $_.path -eq $folderName } | Select-Object -First 1
            if ($folder) {
                $files = (Invoke-RestMethod "https://api.github.com/repos/ryanoasis/nerd-fonts/git/trees/$($folder.sha)?recursive=1" -Headers $h -TimeoutSec 8).tree |
                         Where-Object { $_.path -match '\.(ttf|otf)$' -and ([IO.Path]::GetFileName($_.path)) -match $f.apply.filter }
                $pick = $files | Sort-Object @{ e = { if ($_.path -match 'NerdFont-Regular\.') { 0 } elseif ($_.path -match 'Regular') { 1 } else { 2 } } }, @{ e = { $_.path.Length } } | Select-Object -First 1
                if ($pick) {
                    $dst = Join-Path $tmp ([IO.Path]::GetFileName($pick.path))
                    if (-not (Test-Path $dst)) {
                        $url = "https://raw.githubusercontent.com/ryanoasis/nerd-fonts/master/patched-fonts/$folderName/" + (($pick.path -split '/' | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/')
                        Invoke-WebRequest $url -OutFile $dst -UseBasicParsing -Headers $h -TimeoutSec 10
                    }
                    if (Test-Path $dst) { $localPath = $dst }
                }
            }
        } catch { }
    }

    $pfc = New-Object System.Drawing.Text.PrivateFontCollection
    $fontFamily = $null
    $usedRealFile = $false
    try {
        $toLoad = if ($localPath -and (Test-Path -LiteralPath $localPath)) { $localPath } elseif ($fallbackNerdPath -and (Test-Path -LiteralPath $fallbackNerdPath)) { $fallbackNerdPath } else { $null }
        if ($toLoad) {
            $pfc.AddFontFile($toLoad)
            if ($pfc.Families.Count -gt 0) {
                $fontFamily = $pfc.Families[0]
                if ($localPath -and $toLoad -eq $localPath) { $usedRealFile = $true; $loadedReal++ }
            }
        }

        $bmp = New-Object System.Drawing.Bitmap(440, 248)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit

        # Fondo terminal oscuro
        $g.Clear([System.Drawing.Color]::FromArgb(255, 22, 24, 34))
        $bTop = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 30, 33, 46))
        $g.FillRectangle($bTop, 0, 0, 440, 34); $bTop.Dispose()
        foreach ($dot in @(@(14, '#F7768E'), @(30, '#E0AF68'), @(46, '#9ECE6A'))) {
            $bd = New-Object System.Drawing.SolidBrush([System.Drawing.ColorTranslator]::FromHtml($dot[1]))
            $g.FillEllipse($bd, $dot[0], 12, 10, 10); $bd.Dispose()
        }

        $mkFont = { param([float]$sz, [System.Drawing.FontStyle]$sty)
            if ($fontFamily) {
                try {
                    if ($fontFamily.IsStyleAvailable($sty)) { return (New-Object System.Drawing.Font($fontFamily, $sz, $sty, [System.Drawing.GraphicsUnit]::Pixel)) }
                    return (New-Object System.Drawing.Font($fontFamily, $sz, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel))
                } catch { }
            }
            New-Object System.Drawing.Font('Consolas', $sz, $sty, [System.Drawing.GraphicsUnit]::Pixel)
        }

        $fTitle = & $mkFont 15 ([System.Drawing.FontStyle]::Bold)
        $fMain  = & $mkFont 21 ([System.Drawing.FontStyle]::Bold)
        $fCode  = & $mkFont 16 ([System.Drawing.FontStyle]::Regular)
        $fGlyph = & $mkFont 24 ([System.Drawing.FontStyle]::Regular)
        $fFoot  = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)

        $bTitle = New-Object System.Drawing.SolidBrush([System.Drawing.ColorTranslator]::FromHtml('#E0E6F8'))
        $bBlue  = New-Object System.Drawing.SolidBrush([System.Drawing.ColorTranslator]::FromHtml('#7AA2F7'))
        $bPurp  = New-Object System.Drawing.SolidBrush([System.Drawing.ColorTranslator]::FromHtml('#BB9AF7'))
        $bGreen = New-Object System.Drawing.SolidBrush([System.Drawing.ColorTranslator]::FromHtml('#9ECE6A'))
        $bCyan  = New-Object System.Drawing.SolidBrush([System.Drawing.ColorTranslator]::FromHtml('#7DCFFF'))
        $bSub   = New-Object System.Drawing.SolidBrush([System.Drawing.ColorTranslator]::FromHtml('#9AA5CE'))

        # Línea superior: nombre de la fuente en su propio estilo
        $g.DrawString([string]$f.name, $fTitle, $bTitle, 68, 8)
        # Línea central: muestra de código/texto
        $g.DrawString('AaBbCc 0123 {} [] => !=', $fMain, $bBlue, 18, 52)
        $g.DrawString('const zk = "Windows 11" -> 0O 1lI', $fCode, $bPurp, 18, 92)
        # Iconos Nerd Font reales (\uF121 código, \uF303 sistema, \uF07C carpeta, \uF418 git, \uF013 ajuste)
        $g.DrawString($glyphLine, $fGlyph, $bGreen, 18, 134)
        $famLabel = if ($f.apply.family) { [string]$f.apply.family } else { [string]$f.name }
        $badgeTxt = if ($usedRealFile) { "Nerd Font · $famLabel (real)" } else { "Nerd Font · $famLabel" }
        $g.DrawString($badgeTxt, $fFoot, $bSub, 18, 206)

        $ms = New-Object System.IO.MemoryStream
        $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
        $bytes = $ms.ToArray(); $ms.Dispose()
        [IO.File]::WriteAllBytes($pngV3, $bytes)
        try { [IO.File]::WriteAllBytes((Join-Path $outLegacy "$($f.id).png"), $bytes) } catch { }

        foreach ($d in $fTitle,$fMain,$fCode,$fGlyph,$fFoot,$bTitle,$bBlue,$bPurp,$bGreen,$bCyan,$bSub,$g,$bmp) { $d.Dispose() }
        $f.preview = "previews/fonts/v3/$($f.id).png"
        $rendered++
    } finally {
        # Liberacion garantizada aunque una fuente rompa el dibujo a mitad (Dispose de GDI+ es idempotente)
        foreach ($d in @($fTitle, $fMain, $fCode, $fGlyph, $fFoot, $bTitle, $bBlue, $bPurp, $bGreen, $bCyan, $bSub, $bTop, $bd, $g, $bmp)) { if ($d) { $d.Dispose() } }
        $fTitle = $fMain = $fCode = $fGlyph = $fFoot = $bTitle = $bBlue = $bPurp = $bGreen = $bCyan = $bSub = $bTop = $bd = $g = $bmp = $null
        $pfc.Dispose()
    }
}

[IO.File]::WriteAllText($fontsPath, (ConvertTo-Json -InputObject $fontsAll -Depth 8), (New-Object Text.UTF8Encoding($false)))
Write-Host "[OK] Build-FontPreviews: $rendered miniaturas generadas con PrivateFontCollection ($loadedReal con .ttf/.otf exacto + glifos Nerd Font)" -ForegroundColor Green
