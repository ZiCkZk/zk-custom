# ThemeComposerAgent.psm1 - Agente compositor de temas completos (aditivo y no destructivo) para ZK-Custom.
# Reglas estrictas:
#  - JAMÁS modifica ni sobrescribe catalog\static\themes.json ni temas previos en profiles\custom-themes\.
#  - Cada tema nuevo se guarda en profiles\custom-themes\theme-YYYYMMDD-HHMMSS-<slug>.json junto con su vista previa thumb.png
#    y se indexa aditivamente en profiles\custom-themes\manifest.json.
#  - Antes de cargar un tema sobre la sesión actual, guarda respaldo en profiles\autosave-anterior.json.
#  - Siempre pasa el tema resultante por Compat.psm1 (Repair-ZKConfig) y garantiza contraste WCAG >= 4.5:1.

function Get-ZKRelativeLuminance([string]$Hex) {
    if (-not $Hex) { return 0.0 }
    $h = $Hex.Trim().TrimStart('#')
    if ($h.Length -ne 6) { return 0.0 }
    $lin = {
        param([int]$v)
        $c = $v / 255.0
        if ($c -le 0.03928) { $c / 12.92 } else { [Math]::Pow(($c + 0.055) / 1.055, 2.4) }
    }
    $r = & $lin ([Convert]::ToInt32($h.Substring(0, 2), 16))
    $g = & $lin ([Convert]::ToInt32($h.Substring(2, 2), 16))
    $b = & $lin ([Convert]::ToInt32($h.Substring(4, 2), 16))
    (0.2126 * $r) + (0.7152 * $g) + (0.0722 * $b)
}

function Get-ZKContrastRatio([string]$HexA, [string]$HexB) {
    $la = Get-ZKRelativeLuminance $HexA
    $lb = Get-ZKRelativeLuminance $HexB
    $hi = [Math]::Max($la, $lb)
    $lo = [Math]::Min($la, $lb)
    [Math]::Round(($hi + 0.05) / ($lo + 0.05), 2)
}

function Get-ZKAccessibleTextColor([string]$BgHex, [string]$PreferredHex = '', [double]$MinRatio = 4.5) {
    if ($PreferredHex -and $PreferredHex -match '^#[0-9A-Fa-f]{6}$') {
        if ((Get-ZKContrastRatio $PreferredHex $BgHex) -ge $MinRatio) { return $PreferredHex }
    }
    $whiteRatio = Get-ZKContrastRatio '#F5F7FF' $BgHex
    $darkRatio  = Get-ZKContrastRatio '#14161D' $BgHex
    if ($whiteRatio -ge $darkRatio) { '#F5F7FF' } else { '#14161D' }
}

function Get-ZKImageDominantColors {
    <# Extrae los colores dominantes y luminancia media de una imagen local usando System.Drawing.Bitmap. #>
    param([Parameter(Mandatory)][string]$ImagePath, [int]$Count = 4)
    if (-not (Test-Path -LiteralPath $ImagePath)) { return $null }
    Add-Type -AssemblyName System.Drawing
    $bmp = $null; $small = $null; $g = $null
    try {
        $bmp = New-Object System.Drawing.Bitmap($ImagePath)
        $w = [Math]::Min(48, [Math]::Max(8, $bmp.Width))
        $h = [Math]::Min(48, [Math]::Max(8, $bmp.Height))
        $small = New-Object System.Drawing.Bitmap($w, $h)
        $g = [System.Drawing.Graphics]::FromImage($small)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::Low
        $g.DrawImage($bmp, 0, 0, $w, $h)

        $buckets = @{}
        $lumSum = 0.0; $pxCount = 0
        for ($y = 0; $y -lt $h; $y++) {
            for ($x = 0; $x -lt $w; $x++) {
                $px = $small.GetPixel($x, $y)
                if ($px.A -lt 80) { continue }
                $pxCount++
                $lumSum += (0.2126 * $px.R + 0.7152 * $px.G + 0.0722 * $px.B) / 255.0
                $qr = [Math]::Min(255, [int]([Math]::Floor($px.R / 24.0) * 24 + 12))
                $qg = [Math]::Min(255, [int]([Math]::Floor($px.G / 24.0) * 24 + 12))
                $qb = [Math]::Min(255, [int]([Math]::Floor($px.B / 24.0) * 24 + 12))
                $key = ($qr -shl 16) -bor ($qg -shl 8) -bor $qb
                if (-not $buckets.ContainsKey($key)) { $buckets[$key] = @{ C = 0; R = 0L; G = 0L; B = 0L } }
                $b = $buckets[$key]; $b.C++; $b.R += $px.R; $b.G += $px.G; $b.B += $px.B
            }
        }
        if ($pxCount -eq 0) { return $null }

        $scored = foreach ($b in $buckets.Values) {
            $ar = [int][Math]::Round($b.R / [double]$b.C)
            $ag = [int][Math]::Round($b.G / [double]$b.C)
            $ab = [int][Math]::Round($b.B / [double]$b.C)
            $maxC = [Math]::Max($ar, [Math]::Max($ag, $ab))
            $minC = [Math]::Min($ar, [Math]::Min($ag, $ab))
            $sat = if ($maxC -gt 0) { ($maxC - $minC) / [double]$maxC } else { 0.0 }
            [pscustomobject]@{
                Hex   = ('#{0:X2}{1:X2}{2:X2}' -f $ar, $ag, $ab)
                Count = $b.C
                Sat   = $sat
                Score = $b.C * (1.0 + $sat * 1.8)
            }
        }
        $top = @($scored | Sort-Object Score -Descending | Select-Object -First ($Count * 3))
        $hexes = New-Object System.Collections.Generic.List[string]
        foreach ($c in $top) {
            if ($hexes.Count -ge $Count) { break }
            $hexes.Add($c.Hex)
        }
        $avgLum = $lumSum / [double]$pxCount
        [pscustomobject]@{
            Colors    = $hexes.ToArray()
            AccentHex = $(if ($hexes.Count -gt 0) { $hexes[0] } else { '#7AA2F7' })
            AvgLum    = [Math]::Round($avgLum, 3)
            Polarity  = $(if ($avgLum -gt 0.58) { 'light' } else { 'dark' })
        }
    } catch {
        return $null
    } finally {
        if ($g) { $g.Dispose() }
        if ($small) { $small.Dispose() }
        if ($bmp) { $bmp.Dispose() }
    }
}

function Get-ZKCustomThemesDir {
    param([Parameter(Mandatory)][string]$Root, [string]$CustomThemesDir)
    if ($CustomThemesDir) { return $CustomThemesDir }
    Join-Path $Root 'profiles\custom-themes'
}

function Save-ZKSessionAutosave {
    <# Guarda respaldo automático de la sesión actual antes de cargar cualquier tema sobre ella. #>
    param([Parameter(Mandatory)]$Config, [Parameter(Mandatory)][string]$Root, [string]$Path)
    # -Path permite aislar las pruebas (-SelfTest usa cache\selftest\) sin tocar profiles\autosave-anterior.json
    $path = if ($Path) { $Path } else { Join-Path (Join-Path $Root 'profiles') 'autosave-anterior.json' }
    New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
    $payload = [ordered]@{
        name    = 'Respaldo automático anterior'
        created = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        config  = $Config
    }
    [IO.File]::WriteAllText($path, (ConvertTo-Json $payload -Depth 12), (New-Object Text.UTF8Encoding($false)))
    $path
}

function Get-ZKCustomThemes {
    <# Lista todos los temas creados en profiles\custom-themes\ sin tocar jamás catalog\static\themes.json. #>
    param([Parameter(Mandatory)][string]$Root, [string]$CustomThemesDir)
    $dir = Get-ZKCustomThemesDir -Root $Root -CustomThemesDir $CustomThemesDir
    $manifestPath = Join-Path $dir 'manifest.json'
    $list = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path $dir)) { return @() }

    $indexed = New-Object System.Collections.Generic.HashSet[string]
    if (Test-Path $manifestPath) {
        try {
            $rawM = Get-Content $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $m = if ($rawM -is [Array]) { $rawM } elseif ($rawM) { @($rawM) } else { @() }
            foreach ($entry in $m) {
                if (-not $entry -or -not $entry.file) { continue }
                $fp = if ([IO.Path]::IsPathRooted($entry.file)) { $entry.file } else { Join-Path $dir $entry.file }
                if (-not (Test-Path $fp)) { continue }
                try {
                    $t = Get-Content $fp -Raw -Encoding UTF8 | ConvertFrom-Json
                    if ($t -and $t.id) {
                        [void]$indexed.Add([IO.Path]::GetFileName($fp).ToLowerInvariant())
                        $list.Add($t)
                    }
                } catch { }
            }
        } catch { }
    }

    # Descubrir archivos theme-*.json presentes aunque no estuvieran en el manifiesto
    foreach ($f in (Get-ChildItem $dir -Filter 'theme-*.json' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime)) {
        if ($indexed.Contains($f.Name.ToLowerInvariant())) { continue }
        try {
            $t = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($t -and $t.id) { $list.Add($t) }
        } catch { }
    }
    $list.ToArray()
}

function Get-ZKHiddenOfficialThemesPath {
    param([Parameter(Mandatory)][string]$Root)
    Join-Path $Root 'profiles\hidden-official-themes.json'
}

function Get-ZKHiddenOfficialThemes {
    <# Lista los IDs de temas oficiales ocultados por el usuario (reversible; themes.json permanece intacto). #>
    param([Parameter(Mandatory)][string]$Root, [string]$HiddenPath = '')
    $p = if ($HiddenPath) { $HiddenPath } else { Get-ZKHiddenOfficialThemesPath -Root $Root }
    if (-not (Test-Path $p)) { return @() }
    try {
        $raw = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($raw -is [Array]) { return @($raw | Where-Object { $_ } | ForEach-Object { [string]$_ } | Select-Object -Unique) }
        if ($raw) { return @([string]$raw) }
    } catch { }
    @()
}

function Hide-ZKOfficialTheme {
    <# Oculta un tema oficial en profiles\hidden-official-themes.json SIN modificar catalog\static\themes.json. #>
    param([Parameter(Mandatory)][string]$ThemeId, [Parameter(Mandatory)][string]$Root, [string]$HiddenPath = '')
    $p = if ($HiddenPath) { $HiddenPath } else { Get-ZKHiddenOfficialThemesPath -Root $Root }
    New-Item -ItemType Directory -Force -Path (Split-Path $p -Parent) | Out-Null
    $cur = @(Get-ZKHiddenOfficialThemes -Root $Root -HiddenPath $p)
    if ($ThemeId -notin $cur) { $cur = @($cur + $ThemeId) }
    [IO.File]::WriteAllText($p, (ConvertTo-Json @($cur) -Depth 4), (New-Object Text.UTF8Encoding($false)))
    $cur
}

function Restore-ZKOfficialThemes {
    <# Limpia profiles\hidden-official-themes.json para volver a mostrar al instante los 17 temas oficiales. #>
    param([Parameter(Mandatory)][string]$Root, [string]$HiddenPath = '')
    $p = if ($HiddenPath) { $HiddenPath } else { Get-ZKHiddenOfficialThemesPath -Root $Root }
    if (Test-Path $p) {
        [IO.File]::WriteAllText($p, '[]', (New-Object Text.UTF8Encoding($false)))
    }
    @()
}

function New-ZKThemeThumbnail {
    <# Genera una miniatura PNG estilizada (480x270) del tema usando System.Drawing si no se proporciona captura WPF. #>
    param($Palette, [string]$Title, [string]$OutPath)
    Add-Type -AssemblyName System.Drawing
    $bmp = New-Object System.Drawing.Bitmap(480, 270)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $col = {
            param([string]$hex, [int]$a = 255)
            $h = if ($hex) { $hex.TrimStart('#') } else { '1A1B26' }
            if ($h.Length -ne 6) { $h = '1A1B26' }
            [System.Drawing.Color]::FromArgb($a, [Convert]::ToInt32($h.Substring(0,2),16), [Convert]::ToInt32($h.Substring(2,2),16), [Convert]::ToInt32($h.Substring(4,2),16))
        }
        $cBase = & $col $Palette.base 255
        $cSurf = & $col $Palette.surface 235
        $cPri  = & $col $Palette.primary 255
        $cSec  = & $col $Palette.secondary 255
        $cHi   = & $col $Palette.highlight 255
        $cTxt  = & $col (Get-ZKAccessibleTextColor $Palette.base $Palette.text) 255

        $bgBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Rectangle(0,0,480,270)), $cBase, $cSec, 35.0)
        $g.FillRectangle($bgBrush, 0, 0, 480, 270)
        $bgBrush.Dispose()

        $winBr = New-Object System.Drawing.SolidBrush($cSurf)
        $priPen = New-Object System.Drawing.Pen($cPri, 2)
        $g.FillRectangle($winBr, 56, 36, 260, 154)
        $g.DrawRectangle($priPen, 56, 36, 260, 154)

        $termBr = New-Object System.Drawing.SolidBrush((& $col $Palette.base 245))
        $g.FillRectangle($termBr, 270, 56, 165, 118)
        $g.DrawRectangle($priPen, 270, 56, 165, 118)

        # Barra de tareas + píldora de batería
        $tbBr = New-Object System.Drawing.SolidBrush((& $col $Palette.base 230))
        $g.FillRectangle($tbBr, 0, 236, 480, 34)
        $dotColors = @($cPri, $cSec, $cHi, $cTxt)
        for ($i = 0; $i -lt 4; $i++) {
            $db = New-Object System.Drawing.SolidBrush($dotColors[$i])
            $g.FillRectangle($db, 175 + $i * 28, 245, 16, 16)
            $db.Dispose()
        }
        $batBr = New-Object System.Drawing.SolidBrush((& $col $Palette.surface 220))
        $g.FillRectangle($batBr, 345, 244, 62, 18)
        $g.DrawRectangle($priPen, 345, 244, 62, 18)
        $batBr.Dispose()

        $font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
        $txtBr = New-Object System.Drawing.SolidBrush($cTxt)
        $g.DrawString($Title, $font, $txtBr, 68, 46)
        $font.Dispose(); $txtBr.Dispose(); $winBr.Dispose(); $termBr.Dispose(); $tbBr.Dispose(); $priPen.Dispose()

        $bmp.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        # Liberacion garantizada aunque falle a mitad (Dispose de GDI+ es idempotente)
        foreach ($o in @($bgBrush, $winBr, $priPen, $termBr, $tbBr, $db, $batBr, $font, $txtBr)) { if ($o) { $o.Dispose() } }
        $g.Dispose(); $bmp.Dispose()
    }
}

function Save-ZKCustomTheme {
    <# Guarda de forma ESTRICTAMENTE ADITIVA un tema en profiles\custom-themes\theme-YYYYMMDD-HHMMSS-<slug>.json,
       crea su miniatura PNG (propia y thumb.png) y actualiza manifest.json sin borrar ni alterar temas previos. #>
    param(
        [Parameter(Mandatory)]$Theme,
        [Parameter(Mandatory)][string]$Root,
        [string]$CustomThemesDir,
        [string]$ThumbSourcePath
    )
    $dir = Get-ZKCustomThemesDir -Root $Root -CustomThemesDir $CustomThemesDir
    New-Item -ItemType Directory -Force -Path $dir | Out-Null

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'   # antes 'HHMMSS': ponía el MES en lugar de los minutos y una 'SS' literal
    $rawName = if ($Theme.name) { [string]$Theme.name } else { 'tema-custom' }
    $slug = (($rawName -replace '[^\w\- ]', '') -replace '\s+', '-').Trim('-').ToLowerInvariant()
    if (-not $slug) { $slug = 'custom' }
    if ($slug.Length -gt 32) { $slug = $slug.Substring(0, 32).Trim('-') }

    $baseId = "theme-$stamp-$slug"
    $id = $baseId
    $seq = 2
    while (Test-Path (Join-Path $dir "$id.json")) {
        $id = "$baseId-$seq"
        $seq++
    }

    $fileName = "$id.json"
    $filePath = Join-Path $dir $fileName
    $thumbName = "$id-thumb.png"
    $thumbPath = Join-Path $dir $thumbName
    $latestThumb = Join-Path $dir 'thumb.png'

    if ($ThumbSourcePath -and (Test-Path -LiteralPath $ThumbSourcePath)) {
        Copy-Item -LiteralPath $ThumbSourcePath -Destination $thumbPath -Force
    } else {
        $pal = if ($Theme.palette) { $Theme.palette } else { @{ base = '#1A1B26'; surface = '#24283B'; primary = '#7AA2F7'; secondary = '#BB9AF7'; highlight = '#7DCFFF'; text = '#C0CAF5' } }
        New-ZKThemeThumbnail -Palette $pal -Title $rawName -OutPath $thumbPath
    }
    Copy-Item -LiteralPath $thumbPath -Destination $latestThumb -Force

    # Objeto final completo
    $record = [ordered]@{
        id           = $id
        name         = $rawName
        description  = [string]$Theme.description
        custom       = $true
        created      = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        mode         = [string]$Theme.mode
        sourcePrompt = [string]$Theme.sourcePrompt
        file         = $fileName
        thumb        = $thumbPath
        preview      = $thumbPath
        selections   = $Theme.selections
        options      = $Theme.options
        palette      = $Theme.palette
        wallpaper    = $Theme.wallpaper
        externalOrb  = $Theme.externalOrb
        webAssets    = @($Theme.webAssets)
        agentReport  = $Theme.agentReport
        battery      = $Theme.battery
        terminal     = $Theme.terminal
        compatFixes  = @($Theme.compatFixes)
        contrastRatio = $Theme.contrastRatio
    }
    $utf8NoBom = New-Object Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($filePath, (ConvertTo-Json $record -Depth 12), $utf8NoBom)

    # Actualizar manifest.json de forma estrictamente aditiva
    $manifestPath = Join-Path $dir 'manifest.json'
    $manifest = New-Object System.Collections.Generic.List[object]
    if (Test-Path $manifestPath) {
        try {
            $rawM = Get-Content $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $arrM = if ($rawM -is [Array]) { $rawM } elseif ($rawM) { @($rawM) } else { @() }
            foreach ($ex in $arrM) {
                if ($ex -and $ex.id) { $manifest.Add($ex) }
            }
        } catch { }
    }
    $manifest.Add([ordered]@{
        id           = $id
        name         = $rawName
        description  = [string]$Theme.description
        created      = $record.created
        mode         = $record.mode
        file         = $fileName
        thumb        = $thumbName
        sourcePrompt = $record.sourcePrompt
    })
    [IO.File]::WriteAllText($manifestPath, (ConvertTo-Json @($manifest.ToArray()) -Depth 8), $utf8NoBom)

    [pscustomobject]$record
}

function Rename-ZKCustomTheme {
    param([Parameter(Mandatory)][string]$ThemeId, [Parameter(Mandatory)][string]$NewName, [Parameter(Mandatory)][string]$Root, [string]$CustomThemesDir)
    $dir = Get-ZKCustomThemesDir -Root $Root -CustomThemesDir $CustomThemesDir
    $manifestPath = Join-Path $dir 'manifest.json'
    $filePath = Join-Path $dir "$ThemeId.json"
    if (-not (Test-Path $filePath)) { throw "Tema personalizado no encontrado: $ThemeId" }
    $utf8NoBom = New-Object Text.UTF8Encoding($false)
    $t = Get-Content $filePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $t.name = $NewName.Trim()
    [IO.File]::WriteAllText($filePath, (ConvertTo-Json $t -Depth 12), $utf8NoBom)
    if (Test-Path $manifestPath) {
        $rawM = Get-Content $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $m = if ($rawM -is [Array]) { $rawM } elseif ($rawM) { @($rawM) } else { @() }
        foreach ($e in $m) { if ($e.id -eq $ThemeId) { $e.name = $NewName.Trim() } }
        [IO.File]::WriteAllText($manifestPath, (ConvertTo-Json @($m) -Depth 8), $utf8NoBom)
    }
    $t
}

function Copy-ZKCustomTheme {
    param([Parameter(Mandatory)][string]$ThemeId, [Parameter(Mandatory)][string]$Root, [string]$CustomThemesDir)
    $dir = Get-ZKCustomThemesDir -Root $Root -CustomThemesDir $CustomThemesDir
    $filePath = Join-Path $dir "$ThemeId.json"
    if (-not (Test-Path $filePath)) { throw "Tema personalizado no encontrado: $ThemeId" }
    $src = Get-Content $filePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $clone = [ordered]@{
        name          = "$($src.name) (copia)"
        description   = $src.description
        mode          = 'duplicate'
        sourcePrompt  = $src.sourcePrompt
        selections    = $src.selections
        options       = $src.options
        palette       = $src.palette
        wallpaper     = $src.wallpaper
        battery       = $src.battery
        terminal      = $src.terminal
        compatFixes   = @($src.compatFixes)
        contrastRatio = $src.contrastRatio
    }
    Save-ZKCustomTheme -Theme $clone -Root $Root -CustomThemesDir $CustomThemesDir -ThumbSourcePath $src.thumb
}

function Remove-ZKCustomTheme {
    param([Parameter(Mandatory)][string]$ThemeId, [Parameter(Mandatory)][string]$Root, [string]$CustomThemesDir)
    if ($ThemeId -notlike 'theme-*') { throw 'Por seguridad, solo se pueden eliminar temas personalizados (theme-*).' }
    $dir = Get-ZKCustomThemesDir -Root $Root -CustomThemesDir $CustomThemesDir
    $filePath = Join-Path $dir "$ThemeId.json"
    if (Test-Path $filePath) { Remove-Item -LiteralPath $filePath -Force }
    $thumbPath = Join-Path $dir "$ThemeId-thumb.png"
    if (Test-Path $thumbPath) { Remove-Item -LiteralPath $thumbPath -Force }
    $manifestPath = Join-Path $dir 'manifest.json'
    if (Test-Path $manifestPath) {
        $rawM = Get-Content $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $arrM = if ($rawM -is [Array]) { $rawM } elseif ($rawM) { @($rawM) } else { @() }
        $m = @($arrM | Where-Object { $_.id -ne $ThemeId })
        [IO.File]::WriteAllText($manifestPath, (ConvertTo-Json @($m) -Depth 8), (New-Object Text.UTF8Encoding($false)))
    }
}

function Invoke-ZKThemeCompatValidation {
    <# Construye un config candidato con las selecciones del tema y lo pasa por Compat.psm1 (Repair-ZKConfig)
       antes de guardar, aplicando correcciones de tinte, opacidad, píldora de batería y conflictos de mods. #>
    param(
        [Parameter(Mandatory)]$Selections,
        [Parameter(Mandatory)]$Options,
        [Parameter(Mandatory)]$PaletteObj,
        [bool]$IsLight,
        [Parameter(Mandatory)][string]$Root,
        [int]$Build = 26100,
        [switch]$LowResources
    )
    if (-not (Get-Command Repair-ZKConfig -ErrorAction SilentlyContinue)) {
        Import-Module (Join-Path $Root 'modules\Compat.psm1') -Force -DisableNameChecking
    }

    $mods = New-Object System.Collections.Generic.List[object]
    $addMod = {
        param([string]$id, [string]$name, [bool]$enabled, $settings)
        $mods.Add([pscustomobject]@{ id = $id; name = $name; enabled = $enabled; settings = [pscustomobject]$settings })
    }

    if ($Selections.taskbar -and $Selections.taskbar -ne 'none') {
        $tbSet = [ordered]@{ theme = [string]$Selections.taskbar }
        if ($Options.taskbar -and $Options.taskbar.usePalette) {
            $alpha = [int][Math]::Round(255 * (1 - [double]$Options.taskbar.transp / 100.0))
            $tbSet['controlStyles[0].target'] = 'Taskbar.TaskbarFrame > Grid#RootGrid > Taskbar.TaskbarBackground > Grid > Rectangle#BackgroundFill'
            $tbSet['controlStyles[0].styles[0]'] = "Fill:=<WindhawkBlur BlurAmount=`"18`" TintColor=`"#$('{0:X2}' -f $alpha)$($PaletteObj.base.TrimStart('#'))`"/>"
        }
        & $addMod 'windows-11-taskbar-styler' 'Windows 11 Taskbar Styler' $true $tbSet
    }
    if ($Selections.startmenu -and $Selections.startmenu -ne 'none') {
        & $addMod 'windows-11-start-menu-styler' 'Windows 11 Start Menu Styler' $true @{ theme = [string]$Selections.startmenu }
    }
    if ($Selections.notifications -and $Selections.notifications -ne 'none') {
        & $addMod 'windows-11-notification-center-styler' 'Windows 11 Notification Center Styler' $true @{ theme = [string]$Selections.notifications }
    }
    if ($Selections.explorer -and $Selections.explorer -ne 'none') {
        & $addMod 'windows-11-file-explorer-styler' 'Windows 11 File Explorer Styler' $true @{ theme = [string]$Selections.explorer }
    }
    if ($Selections.effects -and $Selections.effects -ne 'none') {
        $efMap = @{ 'acrylic' = 'acrylicsystem'; 'acrylic-blur' = 'acrylicblur'; 'mica' = 'mica'; 'mica-alt' = 'mica_tabbed' }
        $efType = if ($efMap.ContainsKey($Selections.effects)) { $efMap[$Selections.effects] } else { 'acrylicblur' }
        & $addMod 'translucent-windows' 'Translucent Windows' $true @{ 'BackgroundEffects.type' = $efType }
    }
    if ($Selections.menus -and $Selections.menus -ne 'none') {
        $tint = if ($Options.menus -and $null -ne $Options.menus.tint) { [int]$Options.menus.tint } else { 40 }
        & $addMod 'explorer-translucent-menus' 'Explorer Translucent Menus' $true @{ backgroundEffect = [string]$Selections.menus; tintOpacity = $tint }
    }
    if ($Selections.corners -and $Selections.corners -ne 'none') {
        $radMap = @{ 'square' = 0; 'subtle' = 4; 'soft' = 8; 'round' = 14; 'pill' = 20 }
        $rad = if ($Options.corners -and [int]$Options.corners.custom -ge 0) { [int]$Options.corners.custom } elseif ($radMap.ContainsKey($Selections.corners)) { $radMap[$Selections.corners] } else { 8 }
        & $addMod 'custom-corner-radius' 'Custom Corner Radius' $true @{ radius = $rad; smallRadius = [int]($rad / 2) }
    }
    if ($Selections.borders -eq 'accent') {
        & $addMod 'win11-accent-border' 'Windows 11 Accent Window Border' $true @{}
    } elseif ($Selections.borders -eq 'invisible') {
        & $addMod 'invisible-borders' 'Invisible Window Borders' $true @{}
    }

    $batOn = ($Selections.battery -and $Selections.battery -ne 'none')
    $batCfg = [pscustomobject]@{
        enabled      = [bool]$batOn
        style        = $(if ($batOn) { [string]$Selections.battery } else { 'compact' })
        backdrop     = $(if ($Options.battery -and $null -ne $Options.battery.backdrop) { [bool]$Options.battery.backdrop } else { $false })
        pollSeconds  = $(if ($Options.battery -and $Options.battery.pollSeconds) { [int]$Options.battery.pollSeconds } else { 60 })
        lowResources = [bool]$LowResources
    }

    $cand = [pscustomobject]@{
        palette     = $PaletteObj
        theme       = [pscustomobject]@{ darkMode = (-not $IsLight); transparency = $true }
        windhawk    = [pscustomobject]@{ mods = $mods.ToArray() }
        modules     = [pscustomobject]@{ Windhawk = $true; BatteryMonitor = $batOn }
        performance = [pscustomobject]@{ lowResources = [bool]$LowResources }
        battery     = $batCfg
        wizard      = [pscustomobject]@{ selections = $Selections; options = $Options }
    }

    $res = Repair-ZKConfig -Config $cand -Build $Build -LowResources:$LowResources

    # Propagar correcciones clave de Compat de vuelta a Options y Battery
    if (-not $Options.battery) { $Options.battery = [ordered]@{} }
    $Options.battery.backdrop    = [bool]$cand.battery.backdrop
    $Options.battery.pollSeconds = [int]$cand.battery.pollSeconds

    $mMenu = $cand.windhawk.mods | Where-Object { $_.id -eq 'explorer-translucent-menus' } | Select-Object -First 1
    if ($mMenu -and $mMenu.settings) {
        if (-not $Options.menus) { $Options.menus = [ordered]@{} }
        if ($mMenu.settings.tintOpacity) { $Options.menus.tint = [int]$mMenu.settings.tintOpacity }
    }
    $mCr = $cand.windhawk.mods | Where-Object { $_.id -eq 'custom-corner-radius' } | Select-Object -First 1
    if ($mCr -and $mCr.settings -and [int]$mCr.settings.radius -le 20 -and $Options.corners -and [int]$Options.corners.custom -gt 20) {
        $Options.corners.custom = [int]$mCr.settings.radius
    }

    [pscustomobject]@{
        Battery = [ordered]@{
            enabled      = [bool]$cand.battery.enabled
            style        = [string]$cand.battery.style
            backdrop     = [bool]$cand.battery.backdrop
            pollSeconds  = [int]$cand.battery.pollSeconds
            lowResources = [bool]$cand.battery.lowResources
        }
        Fixes = @($res.Fixes)
    }
}

function Invoke-ZKOptionalLlmComposer {
    <# Endpoint LLM opcional configurable en config.json -> agents: { llmEndpoint, llmApiKey, llmModel }.
       Si no está configurado o falla, devuelve $null para usar el motor offline 100 % determinista. #>
    param([string]$Prompt, $Config, [string[]]$ValidPaletteIds, [string[]]$ValidTaskbarIds)
    $agents = if ($Config -and $Config.agents) { $Config.agents } else { $null }
    if (-not $agents -or -not $agents.llmEndpoint) { return $null }
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $headers = @{ 'Content-Type' = 'application/json'; 'User-Agent' = 'zk-custom' }
        if ($agents.llmApiKey) { $headers['Authorization'] = "Bearer $($agents.llmApiKey)" }
        $sys = "Eres un diseñador de temas para Windows 11 (ZK-Custom). Devuelve SOLO JSON válido con las claves: name, description, palette (uno de: $($ValidPaletteIds -join ',')), taskbar (uno de: $($ValidTaskbarIds -join ',')), finish (glass|mica|solid)."
        $body = @{
            model    = $(if ($agents.llmModel) { $agents.llmModel } else { 'gpt-4o-mini' })
            messages = @(
                @{ role = 'system'; content = $sys },
                @{ role = 'user'; content = $Prompt }
            )
            temperature = 0.4
        } | ConvertTo-Json -Depth 6
        $resp = Invoke-RestMethod -Uri $agents.llmEndpoint -Method Post -Headers $headers -Body $body -TimeoutSec 12
        $txt = $resp.choices[0].message.content
        if ($txt -match '\{[\s\S]*\}') {
            return ($Matches[0] | ConvertFrom-Json)
        }
    } catch { }
    $null
}

function Get-ZKImageAccentHex {
    <# Color de ACENTO de una imagen (orbs, iconos): el tono saturado más presente, ignorando transparencia, negros,
       blancos y grises. $null si la imagen es neutra (por ejemplo, un orb negro y blanco). #>
    param([Parameter(Mandatory)][string]$ImagePath)
    if (-not (Test-Path -LiteralPath $ImagePath)) { return $null }
    Add-Type -AssemblyName System.Drawing
    $bmp = $null; $small = $null; $g = $null
    try {
        $bmp = New-Object System.Drawing.Bitmap($ImagePath)
        $small = New-Object System.Drawing.Bitmap(96, 96)
        $g = [System.Drawing.Graphics]::FromImage($small); $g.InterpolationMode = 'NearestNeighbor'; $g.DrawImage($bmp, 0, 0, 96, 96)
        $bins = @{}
        for ($y = 0; $y -lt 96; $y++) { for ($x = 0; $x -lt 96; $x++) {
            $px = $small.GetPixel($x, $y)
            if ($px.A -lt 120) { continue }
            $sat = $px.GetSaturation(); $bri = $px.GetBrightness()
            if ($sat -lt 0.35 -or $bri -lt 0.18 -or $bri -gt 0.92) { continue }
            $h = [int]($px.GetHue() / 15)
            if (-not $bins.ContainsKey($h)) { $bins[$h] = [pscustomobject]@{ N = 0; R = 0; G = 0; B = 0 } }
            $bn = $bins[$h]; $bn.N++; $bn.R += $px.R; $bn.G += $px.G; $bn.B += $px.B
        } }
        if (-not $bins.Count) { return $null }
        $top = $bins.Values | Sort-Object N -Descending | Select-Object -First 1
        if ($top.N -lt 6) { return $null }   # bordes finos (orbs ROG): basta con unos pocos píxeles de color
        '#{0:X2}{1:X2}{2:X2}' -f [int]($top.R / $top.N), [int]($top.G / $top.N), [int]($top.B / $top.N)
    } catch { $null } finally { if ($g) { $g.Dispose() }; if ($small) { $small.Dispose() }; if ($bmp) { $bmp.Dispose() } }
}

function Get-ZKUserOwnedCandidates {
    <# Recursos PROPIOS del usuario para los temas generados: orbs de «Mis orbs» (incluidos los packs importados) y
       paquetes de VSThemes ya convertidos (iconos, cursores, fondos). Cada uno con su color dominante. #>
    param([Parameter(Mandatory)][string]$Root)
    $out = @{ startbtn = @(); icons = @(); cursors = @(); wallpaper = @() }
    # Orbs e iconos: color de acento (el dominante de un orb casi negro sería negro); fondos: color dominante
    $colorOf = {
        param([string]$path, [switch]$Accent)
        if (-not $path -or -not (Test-Path -LiteralPath $path)) { return $null }
        if ($Accent) { return (Get-ZKImageAccentHex -ImagePath $path) }
        try { (Get-ZKImageDominantColors -ImagePath $path -Count 1).AccentHex } catch { $null }
    }
    $lib = Join-Path $Root 'assets\orbs\library'
    if (Test-Path -LiteralPath $lib) {
        foreach ($f in @(Get-ChildItem -LiteralPath $lib -Recurse -File -Filter '*.png' -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -notmatch '-(hover|pressed)$' })) {
            $rel = $f.FullName.Substring($lib.Length).TrimStart('\') -replace '\\', '/'
            if (@($rel -split '/').Count -gt 2) { continue }
            # El color de algunos orbs (ROG) solo aparece al pasar el ratón o al pulsar: si el estado normal es neutro, se mira en esos
            $hx = & $colorOf $f.FullName -Accent
            foreach ($st in 'hover', 'pressed') { if (-not $hx) { $hx = & $colorOf (Join-Path $f.DirectoryName "$($f.BaseName)-$st$($f.Extension)") -Accent } }
            $out.startbtn += [pscustomobject]@{ Id = "lib-$rel"; Hex = $hx; Neutral = $true }
        }
    }
    if (-not (Get-Command Get-ZKVSThemesIndexItems -ErrorAction SilentlyContinue)) {
        try { Import-Module (Join-Path $Root 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking -ErrorAction Stop } catch { }
    }
    if (Get-Command Get-ZKVSThemesIndexItems -ErrorAction SilentlyContinue) {
        foreach ($sk in 'icons', 'cursors', 'wallpaper') {
            foreach ($it in @(Get-ZKVSThemesIndexItems -Root $Root -SectionKey $sk)) {
                if (-not $it.apply -or [string]$it.apply.type -eq 'vsthemes-pending') { continue }
                $pv = [string]$it.preview
                $abs = if ($pv -match '^https?://' -or -not $pv) { $null } elseif ([IO.Path]::IsPathRooted($pv)) { $pv } else { [IO.Path]::GetFullPath((Join-Path (Join-Path $Root 'catalog') $pv)) }
                if (-not $abs -and $it.apply.file) { $abs = Join-Path $Root ([string]$it.apply.file) }
                $out[$sk] += [pscustomobject]@{ Id = [string]$it.id; Hex = $(if ($sk -eq 'wallpaper') { & $colorOf $abs } else { & $colorOf $abs -Accent }); Neutral = ($sk -ne 'cursors') }
            }
        }
    }
    $out
}

function Invoke-ZKComposeThemeCore {
    <# Motor interno compartido por Modo 1 y Modo 2: rellena de forma armónica las 27 secciones respetando las bloqueadas. #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][hashtable]$LockedSelections,
        [hashtable]$ExistingOptions = @{},
        [string]$Prompt = '',
        [string]$TargetHex = $null,
        [string]$Polarity = 'any',
        [string]$Finish = 'any',
        [string[]]$Moods = @(),
        [string]$CustomName = '',
        $Config = $null,
        [string]$Mode = 'selections',
        [string]$CustomThemesDir,
        [int]$Build = 26100,
        [switch]$LowResources,
        [switch]$UseWebAgents,
        [switch]$DoNotSave
    )

    if (-not (Get-Command Resolve-SearchIntent -ErrorAction SilentlyContinue)) {
        Import-Module (Join-Path $Root 'modules\SearchAgents.psm1') -Force -DisableNameChecking
    }

    $rawPal = Get-Content (Join-Path $Root 'catalog\static\palettes.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $palettes = if ($rawPal -is [Array]) { $rawPal } else { @($rawPal) }
    $loadIds = {
        param([string]$rel)
        $p = Join-Path $Root "catalog\$rel"
        if (-not (Test-Path $p)) { return @() }
        $r = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($r -is [Array]) { return $r } else { return @($r) }
    }

    $wallCat  = & $loadIds 'generated\wallpapers.json'
    $tbCat    = & $loadIds 'generated\taskbar.json'
    $smCat    = & $loadIds 'generated\startmenu.json'
    $hudPath  = Join-Path $Root 'catalog\static\hud-presets.json'
    if (Test-Path $hudPath) {
        try {
            $hudData = Get-Content $hudPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($hudData.taskbar)   { $tbCat = @($hudData.taskbar) + @($tbCat) }
            if ($hudData.startmenu) { $smCat = @($hudData.startmenu) + @($smCat) }
        } catch { }
    }
    $notifCat = & $loadIds 'generated\notifications.json'
    $explCat  = & $loadIds 'generated\explorer.json'
    $setCat   = & $loadIds 'generated\settings.json'
    $iconCat  = & $loadIds 'generated\icons.json'
    $curCat   = & $loadIds 'static\cursors.json'
    $fontCat  = & $loadIds 'static\fonts.json'

    # Incorporar también los recursos NUEVOS de catalog\generated\imported-catalog.json
    $impWall = @(); $impCur = @(); $impFont = @(); $impOrb = @()
    if (Get-Command Get-ZKImportedCatalogItems -ErrorAction SilentlyContinue) {
        try {
            $impWall = @(Get-ZKImportedCatalogItems -Root $Root -SectionKey 'wallpaper')
            $impCur  = @(Get-ZKImportedCatalogItems -Root $Root -SectionKey 'cursors')
            $impFont = @(Get-ZKImportedCatalogItems -Root $Root -SectionKey 'fonts')
            $impOrb  = @(Get-ZKImportedCatalogItems -Root $Root -SectionKey 'startbtn')
            if ($impWall.Count) { $wallCat = @($impWall) + @($wallCat) }
            if ($impCur.Count)  { $curCat  = @($impCur) + @($curCat) }
            if ($impFont.Count) { $fontCat = @($impFont) + @($fontCat) }
        } catch { }
    }

    $hasId = { param($cat, [string]$id) [bool]($cat | Where-Object { $_.id -eq $id } | Select-Object -First 1) }
    $pickFirst = {
        param($cat, [string[]]$candidates, [string]$fallback = 'none')
        foreach ($c in $candidates) { if ($c -and (& $hasId $cat $c)) { return $c } }
        $first = $cat | Where-Object { $_.id -ne 'none' } | Select-Object -First 1
        if ($first) { return [string]$first.id }
        $fallback
    }

    # 0. Desplegar los Agentes de Búsqueda (Local cromático + Web opcional: Wallhaven, DeviantArt, GitHub Windhawk/Packs)
    $agentQuery = if ($Prompt) { $Prompt } else {
        $qParts = @()
        if ($Polarity -ne 'any') { $qParts += $Polarity }
        if ($Finish -ne 'any')   { $qParts += $Finish }
        if ($TargetHex)          { $qParts += $TargetHex }
        if ($Moods.Count)        { $qParts += ($Moods -join ' ') }
        if ($qParts.Count) { $qParts -join ' ' } else { 'modern dark minimal' }
    }
    $agentSearch = $null
    try {
        $agentSearch = Invoke-ZKSmartSearch -Query $agentQuery -Root $Root -LocalOnly:(-not $UseWebAgents) -TimeoutMs 12000
    } catch { $agentSearch = $null }

    $agentByCat = @{}
    if ($agentSearch -and $agentSearch.Groups) {
        foreach ($g in $agentSearch.Groups) { $agentByCat[[string]$g.Category] = @($g.Items) }
    }
    $pickAgentLocalId = {
        param([string]$catKey, $validCat, [string[]]$fallbacks, [string]$defaultVal = 'none')
        $cands = New-Object System.Collections.Generic.List[string]
        if ($agentByCat.ContainsKey($catKey)) {
            foreach ($hit in $agentByCat[$catKey]) {
                if ($hit -and -not $hit.External -and $hit.Id -and (& $hasId $validCat ([string]$hit.Id))) {
                    $cands.Add([string]$hit.Id)
                }
            }
        }
        foreach ($fb in $fallbacks) { if ($fb) { $cands.Add($fb) } }
        & $pickFirst $validCat $cands.ToArray() $defaultVal
    }

    $webAssets = New-Object System.Collections.Generic.List[object]
    $externalOrb = $null
    $discoveredWall = $null
    if ($UseWebAgents -and $agentByCat.ContainsKey('wallpaper')) {
        $whHit = $agentByCat['wallpaper'] | Where-Object { $_.External -and $_.Source -eq 'Wallhaven' -and $_.ApplyPayload } | Select-Object -First 1
        if ($whHit) {
            $discoveredWall = [ordered]@{
                id           = [string]$whHit.Id
                name         = [string]$whHit.Name
                url          = [string]$whHit.ApplyPayload.url
                size         = [long]$whHit.ApplyPayload.size
                preview      = [string]$whHit.Preview
                previewLarge = [string]$whHit.PreviewLarge
                reference    = [string]$whHit.Reference
                style        = 'Fill'
                source       = 'Wallhaven'
            }
            $webAssets.Add([ordered]@{ section = 'wallpaper'; source = 'Wallhaven'; name = $whHit.Name; url = $whHit.Reference })
            if ((Get-Command ConvertTo-ZKCatalogEntryFromSearch -ErrorAction SilentlyContinue) -and (Get-Command Add-ZKImportedCatalogItems -ErrorAction SilentlyContinue)) {
                try {
                    $we = ConvertTo-ZKCatalogEntryFromSearch -Hit $whHit -ThemeTag '★ Tema IA'
                    if ($we) { [void](Add-ZKImportedCatalogItems -Root $Root -SectionKey 'wallpaper' -Items @($we)) }
                } catch { }
            }
        }
    }
    # DeviantArt desconectado para Orbs: se usan únicamente Orbs Vectoriales HD, VSThemes startorb y packs locales
    foreach ($ghSec in 'icons','cursors','fonts') {
        if ($UseWebAgents -and $agentByCat.ContainsKey($ghSec)) {
            $ghHit = $agentByCat[$ghSec] | Where-Object { $_.External -and $_.Source -eq 'GitHub' } | Select-Object -First 1
            if ($ghHit) { $webAssets.Add([ordered]@{ section = $ghSec; source = 'GitHub'; name = $ghHit.Name; url = $ghHit.Reference }) }
        }
    }

    # Opcional: consulta LLM si existe endpoint en config.json
    $llm = if ($Prompt -and $Config) {
        Invoke-ZKOptionalLlmComposer -Prompt $Prompt -Config $Config -ValidPaletteIds @($palettes | ForEach-Object { $_.id }) -ValidTaskbarIds @($tbCat | Select-Object -First 25 | ForEach-Object { $_.id })
    } else { $null }
    if ($llm -and $llm.finish -in 'glass','mica','solid' -and $Finish -eq 'any') { $Finish = [string]$llm.finish }

    # 1. Resolver paleta (priorizando elección bloqueada, LLM, o mejor puntuación cromática)
    $palItem = $null
    if ($LockedSelections.ContainsKey('palette') -and $LockedSelections['palette']) {
        $palItem = $palettes | Where-Object { $_.id -eq $LockedSelections['palette'] } | Select-Object -First 1
    }
    if (-not $palItem -and $llm -and $llm.palette) {
        $palItem = $palettes | Where-Object { $_.id -eq $llm.palette } | Select-Object -First 1
    }
    if (-not $palItem -and $agentSearch -and $agentSearch.Intent -and @($agentSearch.Intent.MatchedPalettes).Count -gt 0) {
        $topPalId = [string]$agentSearch.Intent.MatchedPalettes[0].id
        $palItem = $palettes | Where-Object { $_.id -eq $topPalId } | Select-Object -First 1
    }
    if (-not $palItem) {
        $bestScore = -9999.0
        foreach ($pl in $palettes) {
            if (-not $pl.apply -or -not $pl.apply.palette) { continue }
            $sc = 0.0
            $pMode = if ($pl.apply.mode -eq 'light') { 'light' } else { 'dark' }
            if ($Polarity -ne 'any') { $sc += if ($pMode -eq $Polarity) { 45.0 } else { -55.0 } }
            if ($TargetHex) {
                $d1 = Get-ZKColorDeltaE $TargetHex ([string]$pl.apply.palette.primary)
                $d2 = Get-ZKColorDeltaE $TargetHex ([string]$pl.apply.palette.secondary)
                $sc += [Math]::Max(-20.0, 100.0 - [Math]::Min($d1, $d2 * 1.1) * 1.25)
            }
            $txt = "$($pl.id) $($pl.name) $($pl.description)".ToLowerInvariant()
            foreach ($m in $Moods) { if ($txt -match $m) { $sc += 20.0 } }
            if ($sc -gt $bestScore) { $bestScore = $sc; $palItem = $pl }
        }
    }
    if (-not $palItem) { $palItem = $palettes[0] }

    $isLight = ($palItem.apply.mode -eq 'light')
    if ($Polarity -eq 'any') { $Polarity = if ($isLight) { 'light' } else { 'dark' } }
    $pal = [ordered]@{}
    foreach ($p in $palItem.apply.palette.PSObject.Properties) { $pal[$p.Name] = $p.Value }
    $pal.text = Get-ZKAccessibleTextColor -BgHex $pal.base -PreferredHex ([string]$pal.text) -MinRatio 4.5
    $contrastRatio = Get-ZKContrastRatio $pal.text $pal.base

    if ($Finish -eq 'any') {
        if ($LowResources) { $Finish = 'solid' }
        elseif ($Moods -contains 'minimal' -or $isLight) { $Finish = 'mica' }
        elseif ($Moods -contains 'cyberpunk' -or $Moods -contains 'neon' -or $Moods -contains 'space') { $Finish = 'glass' }
        else { $Finish = 'glass' }
    }
    if ($LowResources -and $Finish -eq 'glass') { $Finish = 'solid' }

    # 2. Construir selecciones inteligentes para todas las secciones (puntuación dinámica de Agentes + fallbacks coherentes)
    $sel = [ordered]@{}
    foreach ($k in $LockedSelections.Keys) {
        if ($null -ne $LockedSelections[$k] -and "$($LockedSelections[$k])" -ne '') { $sel[$k] = $LockedSelections[$k] }
    }
    $setIfMissing = { param([string]$k, $val) if (-not $sel.Contains($k) -or -not $sel[$k]) { $sel[$k] = $val } }

    & $setIfMissing 'palette' ([string]$palItem.id)
    & $setIfMissing 'daynight' 'none'
    & $setIfMissing 'animated' 'none'

    # Recursos propios del usuario (orbs de «Mis orbs», packs de VSThemes importados): se eligen si su color encaja
    # con la paleta del tema (distancia RGB <= 170 al color principal o secundario); si nada encaja, manda el catálogo
    $owned = $null; try { $owned = Get-ZKUserOwnedCandidates -Root $Root } catch { $owned = $null }
    $ownedUsed = New-Object System.Collections.Generic.List[string]
    $pickOwned = {
        param([string]$k)
        if (-not $owned -or -not $owned[$k] -or -not @($owned[$k]).Count) { return $null }
        $refs = @([string]$pal.primary, [string]$pal.secondary) | Where-Object { $_ -match '^#[0-9A-Fa-f]{6}$' }
        $best = $null; $bd = [double]::MaxValue
        foreach ($c in @($owned[$k])) {
            # Sin color conocido: los cursores sin miniatura se aceptan (150); orbs/iconos neutros no se eligen por color
            $d = if ($c.Neutral) { 999.0 } else { 150.0 }
            if ($c.Hex -and $c.Hex -match '^#[0-9A-Fa-f]{6}$') {
                $d = [double]::MaxValue
                $a = ConvertFrom-ZKHexToRgb $c.Hex
                foreach ($r in $refs) { $b = ConvertFrom-ZKHexToRgb $r; $dd = [Math]::Sqrt([Math]::Pow($a.R - $b.R, 2) + [Math]::Pow($a.G - $b.G, 2) + [Math]::Pow($a.B - $b.B, 2)); if ($dd -lt $d) { $d = $dd } }
            }
            if ($d -lt $bd) { $bd = $d; $best = $c }
        }
        if ($best -and $bd -le 170) { $ownedUsed.Add("$k=$($best.Id)"); return [string]$best.Id }
        $null
    }

    # Fondo de pantalla: prioriza hallazgo real de Wallhaven (si UseWebAgents) o mejor fondo cromático del índice local
    if (-not $sel.Contains('wallpaper') -or -not $sel['wallpaper']) {
        $ownW = & $pickOwned 'wallpaper'
        if ($ownW) { & $setIfMissing 'wallpaper' $ownW }
    }
    if (-not $sel.Contains('wallpaper') -or -not $sel['wallpaper']) {
        if ($discoveredWall) {
            & $setIfMissing 'wallpaper' ([string]$discoveredWall.id)
        } else {
            $bestWall = & $pickAgentLocalId 'wallpaper' $wallCat @()
            if (-not $bestWall -and $wallCat.Count -gt 0) { $bestWall = [string]$wallCat[0].id }
            & $setIfMissing 'wallpaper' $bestWall
        }
    }

    # Estilos Windhawk puntuados por los Agentes (Local + Windhawk GitHub)
    $tbPrefs = switch ($Finish) {
        'glass' { @('TranslucentTaskbar', 'LiquidGlass', 'FluentGlass', 'Lucent', 'Bubbles') }
        'mica'  { @('CleanSlate', 'Fluid', 'DockLike', 'TranslucentTaskbar') }
        default { @('Matter', 'xdark', 'Borderless', 'CleanSlate') }
    }
    if ($llm -and $llm.taskbar -and (& $hasId $tbCat $llm.taskbar)) { $tbPrefs = @([string]$llm.taskbar) + $tbPrefs }
    & $setIfMissing 'taskbar' (& $pickAgentLocalId 'taskbar' $tbCat $tbPrefs)

    $smPrefs = switch ($Finish) {
        'glass' { @('TranslucentStartMenu', 'FrostyGlass', 'WindowGlass', 'LiquidGlass') }
        'mica'  { @('SideBySideMinimal', 'Fluent2Inspired', 'Fluid') }
        default { @('Borderless', 'Matter', 'RosePine', 'SideBySideMinimal') }
    }
    & $setIfMissing 'startmenu' (& $pickAgentLocalId 'startmenu' $smCat $smPrefs)

    $noPrefs = switch ($Finish) {
        'glass' { @('TranslucentShell', 'FrostyGlass', 'OS26 Tahoe Glass', 'WindowGlass') }
        'mica'  { @('Unified', 'Fluid', 'TranslucentShell') }
        default { @('Matter', 'Borderless', 'Unified') }
    }
    & $setIfMissing 'notifications' (& $pickAgentLocalId 'notifications' $notifCat $noPrefs)

    $exPrefs = switch ($Finish) {
        'glass' { @('Translucent Explorer11', 'TintedGlass', 'WindowGlass', 'LiquidGlass') }
        'mica'  { @('MicaBar', 'MicaTabless', 'Minimal Explorer11') }
        default { @('Matter', 'Minimal Explorer11') }
    }
    & $setIfMissing 'explorer' (& $pickAgentLocalId 'explorer' $explCat $exPrefs)

    $stPrefs = switch ($Finish) {
        'glass' { @('Translucent_Settings11', 'GlassSettings', 'Minimal') }
        default { @('none') }
    }
    & $setIfMissing 'settingsapp' $(if ($Finish -eq 'glass') { & $pickAgentLocalId 'settingsapp' $setCat $stPrefs 'none' } else { 'none' })

    & $setIfMissing 'effects' $(if ($LowResources -or $Finish -eq 'solid') { 'none' } elseif ($Finish -eq 'mica') { 'mica' } else { 'acrylic-blur' })
    & $setIfMissing 'corners' $(if ($Moods -contains 'cyberpunk' -or $Moods -contains 'retro') { 'subtle' } elseif ($Moods -contains 'macos') { 'round' } else { 'soft' })
    & $setIfMissing 'borders' $(if ($Moods -contains 'minimal' -or $isLight) { 'invisible' } else { 'accent' })
    & $setIfMissing 'menus'   $(if ($LowResources -or $Finish -eq 'solid') { 'solid' } elseif ($Finish -eq 'mica') { 'mica' } else { 'acrylic' })

    # Iconos, cursores y fuentes puntuados dinámicamente por los Agentes
    $iconPrefs = if ($isLight) { @('macOS LightMode', 'Fluent Keys Light', 'Nordic') }
                 elseif ($Moods -contains 'nature') { @('Everforest Blank', 'Fluent Keys Night', 'Arc Neutral Grey') }
                 elseif ($Moods -contains 'neon' -or $Moods -contains 'cyberpunk') { @('Catppuccin Mauve', 'Fluent Keys Night', 'Lumicons Symbols', 'Eyecandy') }
                 else { @('Fluent Keys Night', 'Catppuccin Mauve', 'Arc Neutral Grey') }
    $ownI = & $pickOwned 'icons'; if ($ownI) { & $setIfMissing 'icons' $ownI }
    & $setIfMissing 'icons' (& $pickAgentLocalId 'icons' $iconCat $iconPrefs)

    $curPrefs = if ($isLight) { @('google-dot-white', 'nordzy-white', 'macos', 'bibata-modern-classic') }
                elseif ($Moods -contains 'gaming' -or $Moods -contains 'warm') { @('google-dot-red', 'fuchsia-amber', 'bibata-modern-amber', 'fuchsia-red') }
                elseif ($Moods -contains 'neon' -or $Moods -contains 'cyberpunk' -or $Moods -contains 'anime') { @('fuchsia-amber', 'fuchsia-pop', 'nordzy-dark', 'bibata-modern-ice') }
                else { @('nordzy-dark', 'bibata-modern-ice', 'capitaine-nord', 'macos-white') }
    $ownC = & $pickOwned 'cursors'; if ($ownC) { & $setIfMissing 'cursors' $ownC }
    & $setIfMissing 'cursors' (& $pickAgentLocalId 'cursors' $curCat $curPrefs)

    & $setIfMissing 'trail'     $(if ($LowResources -or $Moods -contains 'minimal' -or $isLight) { 'none' } elseif ($Moods -contains 'gaming') { 'valorant-red' } elseif ($Moods -contains 'anime') { 'sakura-pink' } elseif ($Moods -contains 'cyberpunk' -or $Moods -contains 'neon') { 'cyber' } else { 'neon-blue' })
    & $setIfMissing 'selection' $(if ($Moods -contains 'gaming') { 'tactical-hud' } elseif ($Moods -contains 'anime') { 'anime-glow' } elseif ($Moods -contains 'neon' -or $Moods -contains 'cyberpunk') { 'neon' } else { 'palette' })
    & $setIfMissing 'tbsize'    $(if ($Moods -contains 'macos') { 'comfy' } else { 'none' })
    & $setIfMissing 'clock'     $(if ($Moods -contains 'minimal') { 'time-only' } elseif ($Moods -contains 'cyberpunk') { 'seconds' } else { 'weekday' })
    & $setIfMissing 'lockclock' $(if ($Moods -contains 'cyberpunk' -or $Moods -contains 'neon') { 'cyberpunk' } elseif ($Moods -contains 'macos' -or $isLight) { 'macos' } elseif ($Moods -contains 'nature') { 'aura' } else { 'flip' })

    $hslPri = ConvertFrom-ZKRgbToHsl (ConvertFrom-ZKHexToRgb $pal.primary).R (ConvertFrom-ZKHexToRgb $pal.primary).G (ConvertFrom-ZKHexToRgb $pal.primary).B
    $sbAuto = if ($Moods -contains 'gaming') { 'orb-flame' }
              elseif ($Moods -contains 'anime') { 'orb-star' }
              elseif ($Moods -contains 'cyberpunk') { 'orb-planet' }
              elseif ($hslPri.S -lt 15) { 'accent' }
              elseif ($hslPri.H -ge 330 -or $hslPri.H -lt 20) { 'orb-flame' }
              elseif ($hslPri.H -lt 65) { 'accent' }
              elseif ($hslPri.H -lt 165) { 'orb-gamepad' }
              elseif ($hslPri.H -lt 250) { 'blue' }
              else { 'orb-star' }
    $ownO = & $pickOwned 'startbtn'; if ($ownO) { & $setIfMissing 'startbtn' $ownO }
    & $setIfMissing 'startbtn' $sbAuto

    $fontPrefs = if ($Moods -contains 'gaming') { @('sharetech-mono-nf', 'zed-mono-nf', 'jetbrains-mono-nf') }
                 elseif ($Moods -contains 'anime') { @('fantasque-nf', 'monaspace-nf', 'fira-code-nf') }
                 elseif ($Moods -contains 'minimal' -or $isLight) { @('zed-mono-nf', 'intel-one-mono-nf', 'geist-mono-nf', 'commit-mono-nf') }
                 elseif ($Moods -contains 'cyberpunk' -or $Moods -contains 'retro') { @('bigblue-term-nf', 'terminus-nf', 'sharetech-mono-nf', 'martian-mono-nf') }
                 elseif ($Moods -contains 'nature') { @('iosevka-nf', 'hermit-nf', 'commit-mono-nf') }
                 else { @('monaspace-nf', 'iosevka-nf', 'jetbrains-mono-nf', 'caskaydia-cove-nf') }
    & $setIfMissing 'fonts' (& $pickAgentLocalId 'fonts' $fontCat $fontPrefs)

    & $setIfMissing 'battery' $(if ($Moods -contains 'gaming') { 'brand' } else { 'compact' })

    # 3. Opciones coherentes con la paleta, arte PNG de Menú Inicio (si no es Bajos recursos) y contraste garantizado
    $opts = [ordered]@{}
    foreach ($k in $ExistingOptions.Keys) { $opts[$k] = $ExistingOptions[$k] }
    if (-not $LowResources -and -not $opts.Contains('startmenu')) {
        $artPick = if ($Moods -contains 'gaming') { 'assets/startmenu/hud-tactical-reticle.png' }
                   elseif ($Moods -contains 'anime') { 'assets/startmenu/hud-sakura-petals.png' }
                   elseif ($Moods -contains 'cyberpunk' -or $Moods -contains 'neon') { 'assets/startmenu/hud-cyber-hex.png' }
                   elseif ($Moods -contains 'retro') { 'assets/startmenu/hud-synthwave-sun.png' }
                   elseif ($sel.startmenu -like 'hud-*') { 'assets/startmenu/hud-minimal-frame.png' }
                   else { $null }
        if ($artPick -and (Test-Path (Join-Path $Root $artPick))) {
            $opts['startmenu'] = [ordered]@{ hudArtFile = $artPick; hudArtPos = 'Right'; hudArtOpacity = 68; hudArtMargin = 8 }
        }
    }
    $transp = if ($LowResources -or $Finish -eq 'solid') { 0 } elseif ($Finish -eq 'mica') { 20 } else { 32 }
    $radOpt = if ($Moods -contains 'cyberpunk') { 6 } elseif ($Moods -contains 'macos') { 12 } else { 8 }
    $tbText = Get-ZKAccessibleTextColor -BgHex $pal.base -PreferredHex $pal.text -MinRatio 4.5

    if (-not $opts.Contains('taskbar')) {
        $opts['taskbar'] = [ordered]@{ usePalette = $true; accent = $pal.primary; transp = $transp; radius = $radOpt; text = $tbText }
    }
    if (-not $opts.Contains('menus')) {
        $opts['menus'] = [ordered]@{ usePalette = $true; tint = $(if ($Finish -eq 'glass') { 45 } else { 80 }); rounded = $true }
    }
    if (-not $opts.Contains('battery')) {
        $opts['battery'] = [ordered]@{
            backdrop     = ($Finish -eq 'glass' -or $transp -ge 15)
            lowThreshold = 15
            showCharging = $true
            dimIdle      = $true
            multiMonitor = $true
            pollSeconds  = $(if ($LowResources) { 120 } else { 60 })
        }
    }
    $termCfg = [ordered]@{
        font     = $(($fontCat | Where-Object { $_.id -eq $sel.fonts } | Select-Object -First 1).apply.family)
        fontSize = 11
        opacity  = $(if ($LowResources -or $Finish -eq 'solid') { 100 } else { 92 })
    }

    # 4. Validación obligatoria con Compat.psm1 antes de guardar
    $compatOut = Invoke-ZKThemeCompatValidation -Selections $sel -Options $opts -PaletteObj ([pscustomobject]$pal) `
                    -IsLight $isLight -Root $Root -Build $Build -LowResources:$LowResources

    $themeName = if ($CustomName) { $CustomName.Trim() }
                 elseif ($llm -and $llm.name) { [string]$llm.name }
                 elseif ($Prompt) {
                     $cleanP = (($Prompt -replace '#[0-9A-Fa-f]{6}\b', '').Trim() -replace '\s+', ' ')
                     if (-not $cleanP) { $cleanP = 'Tema IA' }
                     if ($cleanP.Length -gt 34) { $cleanP = $cleanP.Substring(0, 34).Trim() }
                     $cleanP.Substring(0, 1).ToUpper() + $cleanP.Substring(1)
                 }
                 else { "$($palItem.name) · Estudio" }

    $webTag = if ($webAssets.Count -gt 0) { " · $($webAssets.Count) asset(s) web" } else { '' }
    $desc = if ($llm -and $llm.description) { [string]$llm.description }
            else { "Tema IA ($($sel.Count) secciones · $Finish · contraste ${contrastRatio}:1$webTag) basado en $($palItem.name)." }

    $wallInfo = $null
    if ($sel.wallpaper -eq 'local' -and $Config -and $Config.wallpaper -and $Config.wallpaper.file) {
        $wallInfo = [ordered]@{ file = $Config.wallpaper.file; style = $(if ($Config.wallpaper.style) { $Config.wallpaper.style } else { 'Fill' }) }
    } elseif ($discoveredWall -and $sel.wallpaper -eq $discoveredWall.id) {
        $wallInfo = $discoveredWall
    }

    $agentReport = [ordered]@{
        usedWebAgents = [bool]$UseWebAgents
        localMatches  = $(if ($agentSearch) { [int]$agentSearch.Stats.LocalCount } else { 0 })
        remoteMatches = $(if ($agentSearch) { [int]$agentSearch.Stats.RemoteCount } else { 0 })
        elapsedMs     = $(if ($agentSearch) { [int]$agentSearch.Stats.ElapsedMs } else { 0 })
        usedLlm       = [bool]$llm
        ownedUsed     = @($ownedUsed)
    }

    $themeObj = [ordered]@{
        name          = $themeName
        description   = $desc
        mode          = $Mode
        sourcePrompt  = $Prompt
        selections    = $sel
        options       = $opts
        palette       = $pal
        wallpaper     = $wallInfo
        externalOrb   = $externalOrb
        webAssets     = $webAssets.ToArray()
        agentReport   = $agentReport
        battery       = $compatOut.Battery
        terminal      = $termCfg
        compatFixes   = $compatOut.Fixes
        contrastRatio = $contrastRatio
    }

    if ($DoNotSave) { return [pscustomobject]$themeObj }
    Save-ZKCustomTheme -Theme $themeObj -Root $Root -CustomThemesDir $CustomThemesDir
}

function New-ZKThemeFromSelections {
    <# Modo 1 — Completar desde mis elecciones: lee lo ya elegido por el usuario, extrae colores dominantes
       de su fondo local/orb con System.Drawing.Bitmap y completa armónicamente todas las secciones restantes
       usando los Agentes de Búsqueda (locales y, si -UseWebAgents, también online). #>
    param(
        [Parameter(Mandatory)]$Config,
        [Parameter(Mandatory)][string]$Root,
        [string]$CustomName = '',
        [string]$CustomThemesDir,
        [int]$Build = 26100,
        [switch]$LowResources,
        [switch]$UseWebAgents,
        [switch]$DoNotSave
    )

    $locked = @{}
    $wizSel = if ($Config.wizard -and $Config.wizard.selections) { $Config.wizard.selections } else { @{} }
    $keys = if ($wizSel -is [Collections.IDictionary]) { @($wizSel.Keys) } else { @($wizSel.PSObject.Properties | ForEach-Object { $_.Name }) }
    foreach ($k in $keys) {
        if ($k -in 'themes', 'profiles', 'summary') { continue }
        $v = if ($wizSel -is [Collections.IDictionary]) { $wizSel[$k] } else { $wizSel.$k }
        if ($v -and "$v" -ne 'none') { $locked[$k] = $v }
    }

    $targetHex = $null; $polarity = 'any'
    $candidateImgs = New-Object System.Collections.Generic.List[string]
    if ($Config.wallpaper -and $Config.wallpaper.file) {
        $wp = Join-Path $Root $Config.wallpaper.file
        if (Test-Path -LiteralPath $wp) { $candidateImgs.Add($wp) }
    }
    if ($locked['startbtn'] -and "$($locked['startbtn'])" -like 'lib-*') {
        $op = Join-Path $Root ('assets\orbs\library\' + "$($locked['startbtn'])".Substring(4))
        if (Test-Path -LiteralPath $op) { $candidateImgs.Add($op) }
    }
    foreach ($img in $candidateImgs) {
        $info = Get-ZKImageDominantColors -ImagePath $img -Count 4
        if ($info) {
            if (-not $targetHex) { $targetHex = $info.AccentHex }
            if ($polarity -eq 'any') { $polarity = $info.Polarity }
            break
        }
    }
    if (-not $targetHex -and $Config.palette -and $Config.palette.primary) {
        $targetHex = [string]$Config.palette.primary
    }

    $existingOpts = @{}
    if ($Config.wizard -and $Config.wizard.options) {
        $wo = $Config.wizard.options
        $okeys = if ($wo -is [Collections.IDictionary]) { @($wo.Keys) } else { @($wo.PSObject.Properties | ForEach-Object { $_.Name }) }
        foreach ($ok in $okeys) {
            $ov = if ($wo -is [Collections.IDictionary]) { $wo[$ok] } else { $wo.$ok }
            if ($ov) { $existingOpts[$ok] = $ov }
        }
    }

    Invoke-ZKComposeThemeCore -Root $Root -LockedSelections $locked -ExistingOptions $existingOpts `
        -TargetHex $targetHex -Polarity $polarity -CustomName $CustomName -Config $Config `
        -Mode 'from-selections' -CustomThemesDir $CustomThemesDir -Build $Build -LowResources:$LowResources -UseWebAgents:$UseWebAgents -DoNotSave:$DoNotSave
}

function New-ZKThemeFromPrompt {
    <# Modo 2 — Crear tema desde descripción / semillas: despliega los Agentes de Búsqueda (locales y opcionalmente
       online en Wallhaven, DeviantArt y GitHub) para generar un tema completo coherente en todas las secciones. #>
    param(
        [Parameter(Mandatory)][string]$Prompt,
        [Parameter(Mandatory)][string]$Root,
        [object[]]$Seeds = @(),
        [string]$CustomName = '',
        $Config = $null,
        [string]$CustomThemesDir,
        [int]$Build = 26100,
        [switch]$LowResources,
        [switch]$UseWebAgents,
        [switch]$DoNotSave
    )

    if (-not (Get-Command Resolve-SearchIntent -ErrorAction SilentlyContinue)) {
        Import-Module (Join-Path $Root 'modules\SearchAgents.psm1') -Force -DisableNameChecking
    }
    $intent = Resolve-SearchIntent -Query $Prompt -Root $Root

    $locked = @{}
    foreach ($s in @($Seeds)) {
        if (-not $s) { continue }
        $sk = if ($s.StepKey) { [string]$s.StepKey } elseif ($s.Category) { [string]$s.Category } else { $null }
        $id = if ($s.Id) { [string]$s.Id } else { $null }
        if ($sk -and $id) { $locked[$sk] = $id }
    }

    Invoke-ZKComposeThemeCore -Root $Root -LockedSelections $locked -Prompt $Prompt `
        -TargetHex $intent.TargetHex -Polarity $intent.Polarity -Finish $intent.Finish -Moods $intent.Moods `
        -CustomName $CustomName -Config $Config -Mode 'from-prompt' `
        -CustomThemesDir $CustomThemesDir -Build $Build -LowResources:$LowResources -UseWebAgents:$UseWebAgents -DoNotSave:$DoNotSave
}

function Start-ZKThemeComposerJob {
    <# Ejecuta la generación inteligente de tema (con agentes web + locales + Compat) en un Runspace en segundo plano
       para nunca congelar la interfaz WPF. #>
    param(
        [Parameter(Mandatory)][ValidateSet('from-prompt','from-selections')][string]$Mode,
        [Parameter(Mandatory)][string]$Root,
        [string]$Prompt = '',
        [object[]]$Seeds = @(),
        $Config = $null,
        [int]$Build = 26100,
        [switch]$LowResources,
        [switch]$UseWebAgents,
        [string]$CustomThemesDir = ''
    )
    $ps = [powershell]::Create()
    $cfgJson = if ($Config) { ConvertTo-Json $Config -Depth 10 -Compress } else { '{}' }
    $seedsJson = ConvertTo-Json @($Seeds) -Depth 6 -Compress
    [void]$ps.AddScript({
        param($ModeArg, $RootArg, $PromptArg, $SeedsJsonArg, $CfgJsonArg, $BuildArg, $LowArg, $WebArg, $DirArg)
        Import-Module (Join-Path $RootArg 'modules\Compat.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $RootArg 'modules\SearchAgents.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $RootArg 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $RootArg 'modules\ThemeComposerAgent.psm1') -Force -DisableNameChecking
        $cfgObj = try { $CfgJsonArg | ConvertFrom-Json } catch { [pscustomobject]@{} }
        $seedsArr = try { $p = $SeedsJsonArg | ConvertFrom-Json; if ($p -is [Array]) { $p } elseif ($p) { @($p) } else { @() } } catch { @() }
        if ($ModeArg -eq 'from-selections') {
            New-ZKThemeFromSelections -Config $cfgObj -Root $RootArg -CustomThemesDir $DirArg -Build $BuildArg -LowResources:$LowArg -UseWebAgents:$WebArg
        } else {
            New-ZKThemeFromPrompt -Prompt $PromptArg -Root $RootArg -Seeds $seedsArr -Config $cfgObj -CustomThemesDir $DirArg -Build $BuildArg -LowResources:$LowArg -UseWebAgents:$WebArg
        }
    }).AddArgument($Mode).AddArgument($Root).AddArgument($Prompt).AddArgument($seedsJson).AddArgument($cfgJson).AddArgument($Build).AddArgument([bool]$LowResources).AddArgument([bool]$UseWebAgents).AddArgument($CustomThemesDir)
    [pscustomobject]@{ Shell = $ps; Handle = $ps.BeginInvoke(); Mode = $Mode; Prompt = $Prompt }
}

function Test-ZKThemeComposerCompleted {
    param([Parameter(Mandatory)]$Job)
    [bool]$Job.Handle.IsCompleted
}

function Get-ZKThemeComposerResult {
    param([Parameter(Mandatory)]$Job)
    try {
        $r = $Job.Shell.EndInvoke($Job.Handle)
        if ($Job.Mode -eq 'batch') { return @($r) }
        return ($r | Select-Object -First 1)
    } finally {
        try { $Job.Shell.Dispose() } catch { }
    }
}

function Get-ZKSuggestedThemeBatch {
    <# Genera automáticamente 6 temas completos, diversos y coherentes (combinando opciones reales del catálogo,
       presets HUD/Anime, armonía cromática y contraste WCAG >= 4.5:1) para el bloque superior de Temas listos.
       No guarda en disco hasta que el usuario pulsa "Guardar" en alguna sugerencia. #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [int]$Count = 6,
        [int]$RotationSeed = 0,
        [int]$Build = 26100,
        [switch]$LowResources
    )
    if (-not (Get-Command Resolve-SearchIntent -ErrorAction SilentlyContinue)) {
        Import-Module (Join-Path $Root 'modules\SearchAgents.psm1') -Force -DisableNameChecking
    }

    $archetypes = @(
        @{ Name = 'HUD Táctico Valorant';   Prompt = 'gaming hud oscuro rojo neon tactico';          Locked = @{ taskbar = 'hud-valorant-tb'; startmenu = 'hud-valorant-sm'; battery = 'brand' } }
        @{ Name = 'Anime Nocturno Neón';    Prompt = 'anime oscuro morado neon cristal';            Locked = @{ taskbar = 'hud-anime-tb';    startmenu = 'hud-anime-sm';    battery = 'compact' } }
        @{ Name = 'Minimalista OLED';       Prompt = 'minimalista oscuro azul limpio solido';       Locked = @{ taskbar = 'CleanSlate';      startmenu = 'SideBySideMinimal'; battery = 'compact' } }
        @{ Name = 'Cristal Glacial Mica';   Prompt = 'cristal azul hielo frio translucido';         Locked = @{ taskbar = 'TranslucentTaskbar'; startmenu = 'FrostyGlass'; battery = 'compact' } }
        @{ Name = 'Retro Synthwave 84';     Prompt = 'retro synthwave rosa cian neon oscuro';       Locked = @{ taskbar = 'hud-cyberpunk-tb'; startmenu = 'hud-cyberpunk-sm'; battery = 'brand' } }
        @{ Name = 'Bosque Sereno';          Prompt = 'verde bosque suave naturaleza mica oscuro';   Locked = @{ taskbar = 'Fluid';           startmenu = 'Fluid';           battery = 'compact' } }
        @{ Name = 'Cyberpunk Night City';   Prompt = 'cyberpunk amarillo rojo oscuro hud neon';     Locked = @{ taskbar = 'hud-cyberpunk-tb'; startmenu = 'hud-cyberpunk-sm'; battery = 'brand' } }
        @{ Name = 'Estudio Claro Minimal';  Prompt = 'claro minimalista macos mica limpio';         Locked = @{ taskbar = 'DockLike';        startmenu = 'SideBySideMinimal'; battery = 'compact' } }
        @{ Name = 'Fuego Carmesí HUD';      Prompt = 'rojo sangre oscuro calido gaming hud';        Locked = @{ taskbar = 'hud-valorant-tb'; startmenu = 'hud-valorant-sm'; battery = 'brand' } }
        @{ Name = 'Galaxia Lavanda Glass';  Prompt = 'espacio galaxia lavanda morado cristal';      Locked = @{ taskbar = 'LiquidGlass';     startmenu = 'LiquidGlass';     battery = 'compact' } }
    )

    $rawWall = Get-Content (Join-Path $Root 'catalog\generated\wallpapers.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $wallList = if ($rawWall -is [Array]) { $rawWall } else { @($rawWall) }

    $out = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $Count; $i++) {
        $arch = $archetypes[($i + $RotationSeed) % $archetypes.Count]
        $intent = Resolve-SearchIntent -Query $arch.Prompt -Root $Root
        $locked = @{}
        foreach ($lk in $arch.Locked.Keys) { $locked[$lk] = $arch.Locked[$lk] }

        # Variar ligeramente el fondo entre refrescos para ofrecer combinaciones frescas
        if ($RotationSeed -gt 0 -and $wallList.Count -gt 20) {
            $wPick = $wallList[(($i * 37 + $RotationSeed * 19) % $wallList.Count)]
            if ($wPick -and $wPick.id) { $locked['wallpaper'] = [string]$wPick.id }
        }

        $th = Invoke-ZKComposeThemeCore -Root $Root -LockedSelections $locked -Prompt $arch.Prompt `
                -TargetHex $intent.TargetHex -Polarity $intent.Polarity -Finish $intent.Finish -Moods $intent.Moods `
                -CustomName $arch.Name -Mode 'ai-suggestion' -Build $Build -LowResources:$LowResources -DoNotSave
        $th | Add-Member -NotePropertyName id -NotePropertyValue ("ai-sug-$RotationSeed-$i") -Force
        $th | Add-Member -NotePropertyName suggested -NotePropertyValue $true -Force
        $out.Add($th)
    }
    $out.ToArray()
}

function Start-ZKThemeBatchJob {
    <# Genera un lote de temas nuevos en segundo plano (sin congelar la UI WPF) combinando los catálogos ampliados
       (imported-catalog.json, hud-presets.json, startmenu-art.json) y opcionalmente hallazgos web reales. #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [int]$Count = 3,
        [int]$RotationSeed = 0,
        [int]$Build = 26100,
        [switch]$LowResources,
        [switch]$UseWebAgents
    )
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        param($RootArg, $CountArg, $SeedArg, $BuildArg, $LowArg, $WebArg)
        Import-Module (Join-Path $RootArg 'modules\Compat.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $RootArg 'modules\SearchAgents.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $RootArg 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking
        Import-Module (Join-Path $RootArg 'modules\ThemeComposerAgent.psm1') -Force -DisableNameChecking

        $archPath = Join-Path $RootArg 'catalog\static\extreme-archetypes.json'
        $archetypes = @()
        if (Test-Path $archPath) {
            try {
                $ad = Get-Content $archPath -Raw -Encoding UTF8 | ConvertFrom-Json
                foreach ($a in @($ad.archetypes)) {
                    $lk = @{
                        palette = [string]$a.palette; taskbar = [string]$a.taskbar; startmenu = [string]$a.startmenu
                        explorer = [string]$a.explorer; notifications = [string]$a.notifications; effects = [string]$a.effects
                        clock = [string]$a.clock; animated = $(if ($LowArg) { 'none' } else { [string]$a.animated })
                        sounds = [string]$a.sounds; battery = [string]$a.battery
                    }
                    $archetypes += @{ Name = [string]$a.name; Prompt = [string]$a.prompt; Locked = $lk }
                }
            } catch { }
        }
        if ($archetypes.Count -eq 0) {
            $archetypes = @(
                @{ Name = 'Desk Anime Edition';     Prompt = 'anime oscuro rosa neon cristal';      Locked = @{ taskbar = 'TranslucentTaskbar'; startmenu = 'TranslucentStartMenu'; battery = 'compact' } }
                @{ Name = 'Garuda Cyber-Neon';      Prompt = 'cyberpunk negro purpura cian neon';   Locked = @{ taskbar = 'xdark';              startmenu = 'Borderless';           battery = 'brand' } }
                @{ Name = 'MacOS Spatial Glass';    Prompt = 'macos cristal dock flotante limpio';  Locked = @{ taskbar = 'DockLike';           startmenu = 'SideBySideMinimal';    battery = 'compact' } }
                @{ Name = 'Synthwave 84 Outrun';    Prompt = 'synthwave outrun magenta cian retro'; Locked = @{ taskbar = 'Bubbles';            startmenu = 'Fluid';                battery = 'brand' } }
                @{ Name = 'Valorant Tactical HUD';  Prompt = 'valorant rojo carmesi oscuro gaming'; Locked = @{ taskbar = 'xdark';              startmenu = 'Matter';               battery = 'brand' } }
                @{ Name = 'Nothing OS Dot-Matrix';  Prompt = 'oled negro puro minimalista rojo';    Locked = @{ taskbar = 'CleanSlate';         startmenu = 'SideBySideMinimal';    battery = 'compact' } }
                @{ Name = 'Everforest Dev';         Prompt = 'bosque verde oscuro limpio';          Locked = @{ taskbar = 'Fluid';              startmenu = 'Fluent2Inspired';      battery = 'compact' } }
                @{ Name = 'Windows XP Nostalgia';   Prompt = 'windows xp aero cristal azul';        Locked = @{ taskbar = 'WinXP';              startmenu = 'Windows10X';           battery = 'compact' } }
            )
        }

        $impWalls = @(Get-ZKImportedCatalogItems -Root $RootArg -SectionKey 'wallpaper')
        $out = New-Object System.Collections.Generic.List[object]
        for ($i = 0; $i -lt $CountArg; $i++) {
            $arch = $archetypes[($i + $SeedArg) % $archetypes.Count]
            $locked = @{}
            foreach ($lk in $arch.Locked.Keys) { $locked[$lk] = $arch.Locked[$lk] }
            if (-not $WebArg -and $impWalls.Count -gt 0) {
                $wp = $impWalls[(($i * 7 + $SeedArg * 5) % $impWalls.Count)]
                if ($wp -and $wp.id) { $locked['wallpaper'] = [string]$wp.id }
            }
            $intent = Resolve-SearchIntent -Query $arch.Prompt -Root $RootArg
            $th = Invoke-ZKComposeThemeCore -Root $RootArg -LockedSelections $locked -Prompt $arch.Prompt `
                    -TargetHex $intent.TargetHex -Polarity $intent.Polarity -Finish $intent.Finish -Moods $intent.Moods `
                    -CustomName $arch.Name -Mode 'ai-suggestion' -Build $BuildArg -LowResources:$LowArg -UseWebAgents:$WebArg -DoNotSave
            $th | Add-Member -NotePropertyName id -NotePropertyValue ("ai-sug-$SeedArg-$i") -Force
            $th | Add-Member -NotePropertyName suggested -NotePropertyValue $true -Force
            $out.Add($th)
        }
        $out.ToArray()
    }).AddArgument($Root).AddArgument($Count).AddArgument($RotationSeed).AddArgument($Build).AddArgument([bool]$LowResources).AddArgument([bool]$UseWebAgents)
    [pscustomobject]@{ Shell = $ps; Handle = $ps.BeginInvoke(); Mode = 'batch'; Seed = $RotationSeed }
}

function ConvertFrom-ZKVSThemeToWindhawk {
    <# Traduce una entrada de vsthemes.org/en/themes/windows11/ a un tema completo 100% nativo en Windhawk
       (Barra de tareas, Menú Inicio, Explorador con transparencia/marca de agua, Bordes y Reloj), extrayendo
       paleta dominante y polaridad de su vista previa sin usar nunca archivos .msstyles ni parches del sistema. #>
    param(
        [Parameter(Mandatory)]$VSThemeItem,
        [Parameter(Mandatory)][string]$Root,
        [string]$PreviewPath = '',
        [int]$Build = 26100,
        [switch]$LowResources
    )
    $name = if ($VSThemeItem.name) { [string]$VSThemeItem.name } else { 'VSThemes Native' }
    $desc = if ($VSThemeItem.description) { [string]$VSThemeItem.description } else { '' }
    $blob = "$name $desc"

    $domHex = ''; $polarity = 'dark'
    $imgToAnalyze = if ($PreviewPath -and (Test-Path -LiteralPath $PreviewPath)) { $PreviewPath } elseif ($VSThemeItem.preview -and (Test-Path -LiteralPath ([string]$VSThemeItem.preview))) { [string]$VSThemeItem.preview } else { '' }
    if ($imgToAnalyze) {
        try {
            $cols = @(Get-ZKImageDominantColors -Path $imgToAnalyze -Count 3)
            if ($cols.Count -gt 0) {
                $domHex = [string]$cols[0].hex
                $avgL = ($cols | ForEach-Object { [double]$_.l } | Measure-Object -Average).Average
                $polarity = if ($avgL -ge 60) { 'light' } else { 'dark' }
            }
        } catch { }
    }
    if (-not $domHex) {
        $intent = Resolve-SearchIntent -Query $blob -Root $Root
        $domHex = if ($intent.TargetHex) { $intent.TargetHex } else { '#7AA2F7' }
        $polarity = if ($blob -match '(?i)\b(light|day|white|claro|latte|snow)\b') { 'light' } else { $intent.Polarity }
    }

    $finish = if ($blob -match '(?i)glass|aero|mica|acrylic|transparent|liquid|blur|cristal') { 'glass' }
              elseif ($blob -match '(?i)oled|minimal|clean|flat|matte') { 'solid' }
              else { 'glass' }
    $locked = @{
        taskbar   = if ($blob -match '(?i)mac|tahoe|dock') { 'OS26_Liquid_Glass_variant_ClearMacDock' } elseif ($blob -match '(?i)xp|retro') { 'WinXP' } elseif ($finish -eq 'glass') { 'TranslucentTaskbar' } else { 'xdark' }
        startmenu = if ($blob -match '(?i)mac|tahoe') { 'OS26 Tahoe App Launcher_variant_DarkCenter' } elseif ($finish -eq 'glass') { 'TranslucentStartMenu' } else { 'SideBySideMinimal' }
        explorer  = if ($finish -eq 'glass') { 'Translucent Explorer11' } else { 'Matter' }
        borders   = 'accent'
        clock     = 'hud-cpu-ram'
    }

    $th = Invoke-ZKComposeThemeCore -Root $Root -LockedSelections $locked -Prompt $blob `
            -TargetHex $domHex -Polarity $polarity -Finish $finish -Moods @('vsthemes') `
            -CustomName "$name (VSThemes)" -Mode 'vsthemes-translated' -Build $Build -LowResources:$LowResources -UseWebAgents:$false -DoNotSave
    $th | Add-Member -NotePropertyName id -NotePropertyValue ("vst-theme-" + ($name -replace '[^\w]+','-').Trim('-').ToLowerInvariant()) -Force
    $th | Add-Member -NotePropertyName source -NotePropertyValue 'VSThemes' -Force
    $th | Add-Member -NotePropertyName badge -NotePropertyValue 'VSThemes' -Force
    $th | Add-Member -NotePropertyName nativeWindhawkOnly -NotePropertyValue $true -Force
    $th
}

Export-ModuleMember -Function Get-ZKUserOwnedCandidates, Get-ZKImageAccentHex, Get-ZKContrastRatio, Get-ZKAccessibleTextColor, Get-ZKImageDominantColors, Save-ZKSessionAutosave, Get-ZKCustomThemes, Save-ZKCustomTheme, Rename-ZKCustomTheme, Copy-ZKCustomTheme, Remove-ZKCustomTheme, Get-ZKHiddenOfficialThemes, Hide-ZKOfficialTheme, Restore-ZKOfficialThemes, Get-ZKSuggestedThemeBatch, Invoke-ZKComposeThemeCore, New-ZKThemeFromSelections, New-ZKThemeFromPrompt, Invoke-ZKThemeCompatValidation, Start-ZKThemeComposerJob, Start-ZKThemeBatchJob, Test-ZKThemeComposerCompleted, Get-ZKThemeComposerResult, ConvertFrom-ZKVSThemeToWindhawk
