# OrbPremium.ps1 - orbs "premium" (rediseno): esfera 3D con reflejo, borde luminoso,
# halo, sombra y un icono blanco. Dibujos originales en una caja de 256x256.
# Necesita OrbArt.ps1 cargado antes (Get-OrbColor, New-OrbBrush, Add-OrbLogo).

function Add-PremiumGlyph($dc, [string]$Glyph, $c1, $c2, [switch]$Shadow) {
    $wc = if ($Shadow) { [Windows.Media.Color]::FromArgb(110, 0, 0, 0) } else { [Windows.Media.Color]::FromArgb(245, 255, 255, 255) }
    $w = New-OrbBrush $wc
    $acc = if ($Shadow) { $w } else { New-OrbBrush ([Windows.Media.Color]::FromRgb([byte]($c1.R * 0.55), [byte]($c1.G * 0.55), [byte]($c1.B * 0.55))) }
    $dark = if ($Shadow) { $w } else { New-OrbBrush ([Windows.Media.Color]::FromRgb(24, 24, 30)) }
    $P = { param($d) [Windows.Media.Geometry]::Parse($d) }
    $wp = { param($t) New-Object Windows.Media.Pen $w, $t }
    $pt = { param($x, $y) New-Object Windows.Point $x, $y }
    $rc = { param($x, $y, $ww, $hh) New-Object Windows.Rect $x, $y, $ww, $hh }
    switch ($Glyph) {
        # ---------- musica ----------
        'vinyl' {
            $dc.DrawEllipse($dark, $null, (& $pt 128 128), 66, 66)
            if (-not $Shadow) { foreach ($r in 58, 50, 42) { $dc.DrawEllipse($null, (New-Object Windows.Media.Pen (New-OrbBrush ([Windows.Media.Color]::FromArgb(60, 255, 255, 255))), 1.5), (& $pt 128 128), $r, $r) } }
            $dc.DrawEllipse($(if ($Shadow) { $w } else { New-OrbBrush $c2 }), $null, (& $pt 128 128), 24, 24)
            $dc.DrawEllipse($dark, $null, (& $pt 128 128), 5, 5)
        }
        'headphones' {
            $dc.DrawGeometry($null, (& $wp 14), (& $P 'M 74,142 L 74,124 A 54,54 0 0 1 182,124 L 182,142'))
            $dc.DrawRoundedRectangle($w, $null, (& $rc 60 128 32 54), 12, 12)
            $dc.DrawRoundedRectangle($w, $null, (& $rc 164 128 32 54), 12, 12)
        }
        'equalizer' {
            $hs = 40, 80, 58, 98, 50
            for ($i = 0; $i -lt 5; $i++) { $dc.DrawRoundedRectangle($w, $null, (& $rc (70 + $i * 24) (174 - $hs[$i]) 16 $hs[$i]), 6, 6) }
        }
        'note' {
            $dc.DrawGeometry($w, $null, (& $P 'M 102,84 L 172,66 L 172,154 A 21,16 0 1 1 160,140 L 160,98 L 114,110 L 114,168 A 21,16 0 1 1 102,154 Z'))
        }
        'cassette' {
            $dc.DrawRoundedRectangle($w, $null, (& $rc 62 86 132 86), 12, 12)
            $dc.DrawRoundedRectangle($acc, $null, (& $rc 78 100 100 36), 8, 8)
            foreach ($x in 104, 152) { $dc.DrawEllipse($w, $null, (& $pt $x 118), 11, 11); $dc.DrawEllipse($acc, $null, (& $pt $x 118), 4, 4) }
            $dc.DrawGeometry($acc, $null, (& $P 'M 92,172 L 100,152 L 156,152 L 164,172 Z'))
        }
        'mic' {
            $dc.DrawRoundedRectangle($w, $null, (& $rc 106 60 44 82), 22, 22)
            $dc.DrawGeometry($null, (& $wp 10), (& $P 'M 88,116 A 40,40 0 0 0 168,116'))
            $dc.DrawRectangle($w, $null, (& $rc 123 154 10 22)); $dc.DrawRoundedRectangle($w, $null, (& $rc 100 174 56 10), 5, 5)
        }
        'speaker' {
            $dc.DrawGeometry($w, $null, (& $P 'M 66,108 L 94,108 L 126,82 L 126,174 L 94,148 L 66,148 Z'))
            $dc.DrawGeometry($null, (& $wp 9), (& $P 'M 146,104 A 30,30 0 0 1 146,152'))
            $dc.DrawGeometry($null, (& $wp 9), (& $P 'M 162,86 A 52,52 0 0 1 162,170'))
        }
        # ---------- gaming ----------
        'gamepad' {
            $dc.DrawGeometry($w, $null, (& $P 'M 84,96 C 60,96 50,124 52,150 C 54,172 70,178 82,166 L 98,150 L 158,150 L 174,166 C 186,178 202,172 204,150 C 206,124 196,96 172,96 Z'))
            $dc.DrawRectangle($acc, $null, (& $rc 78 120 32 9)); $dc.DrawRectangle($acc, $null, (& $rc 89.5 108.5 9 32))
            foreach ($b in @(@(168, 112), @(182, 126), @(154, 126), @(168, 140))) { $dc.DrawEllipse($acc, $null, (& $pt $b[0] $b[1]), 6, 6) }
        }
        'joystick' {
            $dc.DrawRoundedRectangle($w, $null, (& $rc 72 156 112 28), 10, 10)
            $dc.DrawRectangle($w, $null, (& $rc 122 104 12 56))
            $dc.DrawEllipse($w, $null, (& $pt 128 94), 26, 26)
            $dc.DrawEllipse($acc, $null, (& $pt 164 170), 6, 6)
        }
        'sword' {
            $dc.DrawGeometry($w, $null, (& $P 'M 178,62 L 194,62 L 194,78 L 122,150 L 106,134 Z'))
            $dc.DrawGeometry($w, $null, (& $P 'M 90,130 L 102,118 L 138,154 L 126,166 Z'))
            $dc.DrawGeometry($w, $null, (& $P 'M 108,148 L 118,158 L 84,192 L 74,182 Z'))
        }
        'heart' { $dc.DrawGeometry($w, $null, (& $P 'M 128,188 C 70,148 60,120 62,100 C 64,76 86,64 104,66 C 116,68 124,76 128,88 C 132,76 140,68 152,66 C 170,64 192,76 194,100 C 196,120 186,148 128,188 Z')) }
        'coin' {
            $dc.DrawEllipse($w, $null, (& $pt 128 128), 56, 56)
            $dc.DrawEllipse($null, (New-Object Windows.Media.Pen $acc, 6), (& $pt 128 128), 42, 42)
            $dc.DrawGeometry($acc, $null, (& $P 'M 128,98 L 136,120 L 160,121 L 141,135 L 148,158 L 128,144 L 108,158 L 115,135 L 96,121 L 120,120 Z'))
        }
        'star' { $dc.DrawGeometry($w, $null, (& $P 'M 128,60 L 147,108 L 198,110 L 158,141 L 172,192 L 128,162 L 84,192 L 98,141 L 58,110 L 109,108 Z')) }
        'd20' {
            $dc.DrawGeometry($w, $null, (& $P 'M 128,60 L 188,95 L 188,161 L 128,196 L 68,161 L 68,95 Z'))
            $dc.DrawGeometry($null, (New-Object Windows.Media.Pen $acc, 4), (& $P 'M 128,86 L 164,148 L 92,148 Z M 128,60 L 128,86 M 188,95 L 164,148 M 68,95 L 92,148 M 128,196 L 164,148 M 128,196 L 92,148'))
        }
        'potion' {
            $dc.DrawGeometry($w, $null, (& $P 'M 112,64 L 144,64 L 144,98 C 172,110 186,130 182,156 C 178,186 78,186 74,156 C 70,130 84,110 112,98 Z'))
            $dc.DrawGeometry($acc, $null, (& $P 'M 80,142 C 104,130 152,152 176,142 C 178,170 78,172 80,142 Z'))
        }
        # ---------- otros ----------
        'planet' {
            $dc.DrawEllipse($w, $null, (& $pt 128 128), 40, 40)
            $ring = New-Object Windows.Media.EllipseGeometry (& $pt 128 128), 74, 20
            $ring.Transform = New-Object Windows.Media.RotateTransform -20, 128, 128
            $dc.DrawGeometry($null, (& $wp 8), $ring)
            $dc.DrawEllipse($acc, $null, (& $pt 116 118), 8, 8)
        }
        'flame' { $dc.DrawGeometry($w, $null, (& $P 'M 128,58 C 152,92 178,112 174,152 C 170,184 148,196 128,196 C 108,196 82,184 82,152 C 82,124 102,112 108,90 C 116,112 124,116 128,118 C 130,100 124,82 128,58 Z')) }
        'bolt' { $dc.DrawGeometry($w, $null, (& $P 'M 144,56 L 84,140 L 122,140 L 106,200 L 174,112 L 136,112 Z')) }
        'moon' { $dc.DrawGeometry($w, $null, (& $P 'M 150,62 A 68,68 0 1 0 194,150 A 56,56 0 1 1 150,62 Z')) }
        'leaf' {
            $dc.DrawGeometry($w, $null, (& $P 'M 72,184 C 68,110 116,66 192,64 C 192,140 148,188 72,184 Z'))
            $dc.DrawGeometry($null, (New-Object Windows.Media.Pen $acc, 5), (& $P 'M 80,176 C 112,140 146,108 178,80'))
        }
        'crystal' {
            $dc.DrawGeometry($w, $null, (& $P 'M 128,54 L 178,104 L 128,202 L 78,104 Z'))
            $dc.DrawGeometry($null, (New-Object Windows.Media.Pen $acc, 3), (& $P 'M 78,104 L 178,104 M 128,54 L 112,104 L 128,202 M 128,54 L 144,104 L 128,202'))
        }
        default { Add-OrbLogo $dc 128 128 100 $w $null }
    }
}

function New-PremiumOrb {
    param([string]$Glyph, [string]$Color1, [string]$Color2, [double]$Light = 0, [int]$Size = 256, [string]$Shape = 'sphere')
    $c1 = Get-OrbColor $Color1 $Light; $c2 = Get-OrbColor $Color2 $Light
    $dark = Get-OrbColor $Color1 ($Light - 0.62)
    $dv = New-Object Windows.Media.DrawingVisual; $dc = $dv.RenderOpen()
    $dc.PushTransform((New-Object Windows.Media.ScaleTransform ($Size / 256), ($Size / 256)))
    $P = { param($d) [Windows.Media.Geometry]::Parse($d) }
    $halo = New-Object Windows.Media.RadialGradientBrush ([Windows.Media.Color]::FromArgb(115, $c1.R, $c1.G, $c1.B)), ([Windows.Media.Color]::FromArgb(0, $c1.R, $c1.G, $c1.B))
    $dc.DrawEllipse($halo, $null, (New-Object Windows.Point 128, 128), 126, 126)

    switch ($Shape) {
        'hex' {
            # Hexagono tactico oscuro con borde neon brillante (Valorant / Cyberpunk)
            $hexG = & $P 'M 128,22 L 220,75 L 220,181 L 128,234 L 36,181 L 36,75 Z'
            $bgH = New-Object Windows.Media.LinearGradientBrush ([Windows.Media.Color]::FromRgb(22, 24, 34)), ([Windows.Media.Color]::FromRgb(10, 12, 18)), 90.0
            $penH = New-Object Windows.Media.Pen (New-Object Windows.Media.LinearGradientBrush $c2, $c1, 45.0), 10
            $dc.DrawGeometry($bgH, $penH, $hexG)
            $innerH = & $P 'M 128,38 L 206,83 L 206,173 L 128,218 L 50,173 L 50,83 Z'
            $dc.DrawGeometry($null, (New-Object Windows.Media.Pen (New-OrbBrush ([Windows.Media.Color]::FromArgb(75, $c2.R, $c2.G, $c2.B))), 2), $innerH)
        }
        'diamond' {
            # Rombo angular HUD Gaming
            $diaG = & $P 'M 128,18 L 238,128 L 128,238 L 18,128 Z'
            $bgD = New-Object Windows.Media.LinearGradientBrush ([Windows.Media.Color]::FromRgb(18, 20, 28)), $dark, 135.0
            $penD = New-Object Windows.Media.Pen (New-Object Windows.Media.LinearGradientBrush $c1, $c2, 90.0), 9
            $dc.DrawGeometry($bgD, $penD, $diaG)
        }
        'ring' {
            # Aro neon minimalista OLED (centro oscuro limpio)
            $bgR = New-OrbBrush ([Windows.Media.Color]::FromArgb(220, 10, 11, 16))
            $penR = New-Object Windows.Media.Pen (New-Object Windows.Media.LinearGradientBrush $c1, $c2, 45.0), 14
            $dc.DrawEllipse($bgR, $penR, (New-Object Windows.Point 128, 128), 96, 96)
        }
        'squircle' {
            # Cuadrado redondeado de cristal moderno (Glass / Anime / macOS)
            $bgS = New-Object Windows.Media.LinearGradientBrush $c1, $dark, 135.0
            $penS = New-Object Windows.Media.Pen (New-OrbBrush ([Windows.Media.Color]::FromArgb(190, 255, 255, 255))), 4
            $dc.DrawRoundedRectangle($bgS, $penS, (New-Object Windows.Rect 28, 28, 200, 200), 54, 54)
            $glS = New-Object Windows.Media.LinearGradientBrush ([Windows.Media.Color]::FromArgb(120, 255, 255, 255)), ([Windows.Media.Color]::FromArgb(0, 255, 255, 255)), 90.0
            $dc.DrawRoundedRectangle($glS, $null, (New-Object Windows.Rect 38, 36, 180, 74), 38, 38)
        }
        'shield' {
            # Escudo emblema RPG / Gaming
            $shG = & $P 'M 128,22 L 216,56 L 204,154 C 194,196 164,222 128,236 C 92,222 62,196 52,154 L 40,56 Z'
            $bgSh = New-Object Windows.Media.LinearGradientBrush ([Windows.Media.Color]::FromRgb(26, 28, 38)), $dark, 90.0
            $penSh = New-Object Windows.Media.Pen (New-Object Windows.Media.LinearGradientBrush $c2, $c1, 90.0), 9
            $dc.DrawGeometry($bgSh, $penSh, $shG)
        }
        default {
            # Esfera 3D clasica con reflejo
            $dc.DrawEllipse((New-OrbBrush ([Windows.Media.Color]::FromArgb(90, 0, 0, 0))), $null, (New-Object Windows.Point 128, 138), 101, 101)
            $sp = New-Object Windows.Media.RadialGradientBrush
            $sp.GradientOrigin = New-Object Windows.Point 0.36, 0.28; $sp.Center = New-Object Windows.Point 0.45, 0.42; $sp.RadiusX = 0.7; $sp.RadiusY = 0.7
            $sp.GradientStops.Add((New-Object Windows.Media.GradientStop $c2, 0.0))
            $sp.GradientStops.Add((New-Object Windows.Media.GradientStop $c1, 0.5))
            $sp.GradientStops.Add((New-Object Windows.Media.GradientStop $dark, 1.0))
            $rim = New-Object Windows.Media.Pen (New-Object Windows.Media.LinearGradientBrush (Get-OrbColor $Color2 ($Light + 0.35)), $dark, 90.0), 4
            $dc.DrawEllipse($sp, $rim, (New-Object Windows.Point 128, 128), 100, 100)
            $bounce = New-Object Windows.Media.RadialGradientBrush ([Windows.Media.Color]::FromArgb(130, $c2.R, $c2.G, $c2.B)), ([Windows.Media.Color]::FromArgb(0, $c2.R, $c2.G, $c2.B))
            $dc.DrawEllipse($bounce, $null, (New-Object Windows.Point 128, 198), 70, 24)
        }
    }
    # Icono con sombra suave
    $dc.PushTransform((New-Object Windows.Media.TranslateTransform 0, 5))
    Add-PremiumGlyph $dc $Glyph $c1 $c2 -Shadow
    $dc.Pop()
    Add-PremiumGlyph $dc $Glyph $c1 $c2
    if ($Shape -eq 'sphere') {
        $gl = New-Object Windows.Media.LinearGradientBrush ([Windows.Media.Color]::FromArgb(185, 255, 255, 255)), ([Windows.Media.Color]::FromArgb(0, 255, 255, 255)), 90.0
        $dc.DrawEllipse($gl, $null, (New-Object Windows.Point 128, 80), 70, 40)
    }
    $dc.Pop(); $dc.Close()
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $Size, $Size, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv); $rtb.Freeze(); $rtb
}

function Test-ZKOrbStripShape {
    <# $true si la imagen es una tira vertical de 3 estados (normal / hover / pulsado). Cada estado puede ser cuadrado
       (Windows 7: 54x162, 64x192), ancho como en StartIsBack / StartAllBack (55x120 -> 55x40, 55x90 -> 55x30) o alto
       como en los packs de Windows 10 (36x162 -> 36x54, 48x162 -> 48x54): relacion ancho/alto de cada estado 0.55-2.2. #>
    param([double]$W, [double]$H)
    if ($W -le 0 -or $H -le 0 -or $H -lt $W * 1.4) { return $false }
    $frameRatio = $W / ($H / 3.0)
    ($frameRatio -ge 0.55 -and $frameRatio -le 2.2)
}

function Test-ZKOrbImageValid {
    <# Validacion estricta de Orbs: SOLO acepta imagenes cuadradas (1:1, tolerancia +-5%) con >=12% de pixeles
       transparentes reales, o tiras verticales de 3 estados (54x162, 64x192 o StartIsBack 55x120 / 55x90).
       Rechaza capturas panoramicas/rectangulares (width > height * 1.15). #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [switch]$ReturnReason
    )
    $fail = { param([string]$m) if ($ReturnReason) { return [pscustomobject]@{ Valid = $false; Reason = $m } } else { return $false } }
    $ok   = { param([string]$k) if ($ReturnReason) { return [pscustomobject]@{ Valid = $true; Kind = $k; Reason = '' } } else { return $true } }
    if (-not (Test-Path -LiteralPath $Path)) { return (& $fail 'Archivo no existe') }
    Add-Type -AssemblyName System.Drawing
    $bmp = $null
    try {
        $bmp = New-Object System.Drawing.Bitmap($Path)
        $w = [double]$bmp.Width; $h = [double]$bmp.Height
        if ($w -lt 16 -or $h -lt 16) { return (& $fail "Resolucion demasiado pequena (${w}x${h})") }
        if ($w -gt ($h * 1.15)) { return (& $fail "Imagen panoramica/rectangular (${w}x${h}) rechazada como orb") }
        $ratioHW = $h / $w
        if (Test-ZKOrbStripShape -W $w -H $h) {
            return (& $ok 'strip-3state')
        }
        if ($ratioHW -lt 0.95 -or $ratioHW -gt 1.05) {
            return (& $fail "Relacion de aspecto invalida (${w}x${h}): debe ser 1:1 (+-5%) o tira 1:3")
        }
        # Verificar >= 12% de canal alfa transparente real (muestreo uniforme rapido)
        $stepX = [Math]::Max(1, [int]($bmp.Width / 24))
        $stepY = [Math]::Max(1, [int]($bmp.Height / 24))
        $total = 0; $transp = 0
        for ($y = 0; $y -lt $bmp.Height; $y += $stepY) {
            for ($x = 0; $x -lt $bmp.Width; $x += $stepX) {
                $total++
                if ($bmp.GetPixel($x, $y).A -lt 40) { $transp++ }
            }
        }
        $pct = if ($total -gt 0) { [Math]::Round(($transp / [double]$total) * 100.0, 1) } else { 0.0 }
        if ($pct -lt 12.0) { return (& $fail "Sin transparencia real suficiente ($pct% < 12%)") }
        return (& $ok 'square-alpha')
    } catch {
        return (& $fail "No se pudo leer la imagen: $($_.Exception.Message)")
    } finally {
        if ($bmp) { $bmp.Dispose() }
    }
}

function Convert-ZKOrbBmpToPng {
    <# Convierte un orb .bmp clasico con fondo solido magenta (#FF00FF) o negro puro (#000000) a .png transparente
       respetando sus 3 estados verticales. #>
    param([Parameter(Mandatory)][string]$BmpPath, [Parameter(Mandatory)][string]$OutPngPath)
    Add-Type -AssemblyName System.Drawing
    $src = New-Object System.Drawing.Bitmap($BmpPath)
    $dst = New-Object System.Drawing.Bitmap($src.Width, $src.Height, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try {
        $c0 = $src.GetPixel(0, 0)
        $isMagenta = ($c0.R -ge 245 -and $c0.G -le 15 -and $c0.B -ge 245)
        $isBlack   = ($c0.R -le 10 -and $c0.G -le 10 -and $c0.B -le 10)
        for ($y = 0; $y -lt $src.Height; $y++) {
            for ($x = 0; $x -lt $src.Width; $x++) {
                $px = $src.GetPixel($x, $y)
                if ($isMagenta -and $px.R -ge 240 -and $px.G -le 20 -and $px.B -ge 240) {
                    $dst.SetPixel($x, $y, [Drawing.Color]::FromArgb(0, 0, 0, 0))
                } elseif ($isBlack -and $px.R -le 10 -and $px.G -le 10 -and $px.B -le 10) {
                    $dst.SetPixel($x, $y, [Drawing.Color]::FromArgb(0, 0, 0, 0))
                } else {
                    $dst.SetPixel($x, $y, [Drawing.Color]::FromArgb(255, $px.R, $px.G, $px.B))
                }
            }
        }
        New-Item -ItemType Directory -Force -Path (Split-Path $OutPngPath -Parent) | Out-Null
        $dst.Save($OutPngPath, [Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $src.Dispose(); $dst.Dispose()
    }
    $OutPngPath
}

function ConvertTo-OrbSet {
    <# Convierte UNICAMENTE un orb real valido (cuadrado 1:1 transparente o tira vertical 1:3 de 3 estados)
       a 3 archivos PNG (normal / hover / pressed) de 256 px. Sin encapsulado artificial en esfera. #>
    param([string]$Source, [string]$Dir, [string]$Name, [string]$Mode = 'plain')
    $v = Test-ZKOrbImageValid -Path $Source -ReturnReason
    if (-not $v.Valid) { throw "Orb rechazado: $($v.Reason)" }
    $bi = New-Object Windows.Media.Imaging.BitmapImage
    $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.UriSource = [uri]$Source; $bi.EndInit(); $bi.Freeze()
    $src = New-Object Windows.Media.Imaging.FormatConvertedBitmap $bi, ([Windows.Media.PixelFormats]::Pbgra32), $null, 0
    $W = $src.PixelWidth; $H = $src.PixelHeight
    $frames = @()
    $n = if (Test-ZKOrbStripShape -W $W -H $H) { 3 } else { 1 }
    for ($i = 0; $i -lt $n; $i++) { $fh = [int]($H / $n); $frames += , (New-Object Windows.Media.Imaging.CroppedBitmap $src, (New-Object Windows.Int32Rect 0, ($i * $fh), $W, $fh)) }
    function Draw-Frame($img, [double]$tint) {
        $dv = New-Object Windows.Media.DrawingVisual; $dc = $dv.RenderOpen()
        $s = [Math]::Min(236 / $img.PixelWidth, 236 / $img.PixelHeight); $w2 = $img.PixelWidth * $s; $h2 = $img.PixelHeight * $s
        $r = New-Object Windows.Rect (128 - $w2 / 2), (128 - $h2 / 2), $w2, $h2
        $dc.DrawImage($img, $r)
        if ($tint -ne 0) {
            $dc.PushOpacityMask((New-Object Windows.Media.ImageBrush $img -Property @{ Viewport = (New-Object Windows.Rect ($r.X / 256), ($r.Y / 256), ($r.Width / 256), ($r.Height / 256)); ViewportUnits = 'RelativeToBoundingBox'; Stretch = 'Fill' }))
            $dc.DrawRectangle((New-OrbBrush $(if ($tint -gt 0) { [Windows.Media.Color]::FromArgb([byte](255 * $tint), 255, 255, 255) } else { [Windows.Media.Color]::FromArgb([byte](-255 * $tint), 0, 0, 0) })), $null, (New-Object Windows.Rect 0, 0, 256, 256))
            $dc.Pop()
        }
        $dc.Close()
        $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap 256, 256, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32); $rtb.Render($dv); $rtb
    }
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    $out = [ordered]@{}
    $states = if ($n -ge 3) { @(@('normal', $frames[0], 0), @('hover', $frames[1], 0), @('pressed', $frames[2], 0)) } else { @(@('normal', $frames[0], 0), @('hover', $frames[0], 0.16), @('pressed', $frames[0], -0.22)) }
    foreach ($st in $states) {
        $file = Join-Path $Dir ("$Name" + $(if ($st[0] -ne 'normal') { "-$($st[0])" } else { '' }) + '.png')
        Save-OrbPng (Draw-Frame $st[1] $st[2]) $file
        $out[$st[0]] = $file
    }
    $out
}

function Import-ZKOrbPacksFromFolder {
    <# Escanea assets\orbs\packs\ (.zip, .7z o subcarpetas), extrae .png/.bmp seguros, convierte .bmp magenta/negro
       a .png transparente y agrega los orbs validos a assets\orbs\library\ («Mis orbs»).
       -PacksDir / -LibraryDir (V2-005): carpetas de origen y destino; -SelfTest las apunta a $env:TEMP. Si se pasan
       vacias se lanza un error: nunca se cae en silencio a las carpetas reales del repositorio. #>
    param(
        [Parameter(Mandatory)][string]$Root,
        [string]$PacksDir,
        [string]$LibraryDir
    )
    foreach ($pn in 'PacksDir', 'LibraryDir') {
        if ($PSBoundParameters.ContainsKey($pn) -and [string]::IsNullOrWhiteSpace($PSBoundParameters[$pn])) {
            throw "Import-ZKOrbPacksFromFolder: -$pn se paso vacio; no se usan las carpetas reales del repositorio en su lugar."
        }
    }
    $packsDir = if ($PSBoundParameters.ContainsKey('PacksDir')) { $PacksDir } else { Join-Path $Root 'assets\orbs\packs' }
    $libDir   = if ($PSBoundParameters.ContainsKey('LibraryDir')) { $LibraryDir } else { Join-Path $Root 'assets\orbs\library' }
    New-Item -ItemType Directory -Force -Path $packsDir | Out-Null
    New-Item -ItemType Directory -Force -Path $libDir | Out-Null
    $added = 0; $rejected = 0

    # 1. Extraer archivos comprimidos .zip/.7z encontrados en packs\
    $archives = @(Get-ChildItem -LiteralPath $packsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension.ToLowerInvariant() -in '.zip','.7z' })
    foreach ($arc in $archives) {
        $exDir = Join-Path $packsDir ($arc.BaseName -replace '[^\w\-]+', '-')
        if (Get-Command Expand-ZKSafeArchive -ErrorAction SilentlyContinue) {
            [void](Expand-ZKSafeArchive -ArchivePath $arc.FullName -DestDir $exDir)
        } else {
            New-Item -ItemType Directory -Force -Path $exDir | Out-Null
            try { & tar.exe -xf $arc.FullName -C $exDir 2>$null } catch { }
            Remove-Item -LiteralPath $arc.FullName -Force -ErrorAction SilentlyContinue
        }
    }
    # Sin excepciones: nada ejecutable se queda en packs\ (extraido sin la lista blanca o dejado ahi a mano)
    Get-ChildItem -LiteralPath $packsDir -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension.ToLowerInvariant() -in '.exe', '.dll', '.msstyles', '.msi', '.bat', '.cmd', '.vbs', '.js', '.ps1', '.scr', '.com', '.hta', '.lnk' } |
        Remove-Item -Force -ErrorAction SilentlyContinue
    # 2. Procesar todos los .png y .bmp en packs\ (y subcarpetas)
    $imgs = @(Get-ChildItem -LiteralPath $packsDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension.ToLowerInvariant() -in '.png','.bmp' })
    foreach ($img in $imgs) {
        $slug = (($img.BaseName -replace '[^\w\-]+', '-').Trim('-'))
        if (-not $slug) { $slug = 'orb-' + [Guid]::NewGuid().ToString('N').Substring(0, 6) }
        if (Test-Path (Join-Path $libDir "$slug.png")) { continue }
        $workPath = $img.FullName
        $tmpPng = $null
        try {
            if ($img.Extension.ToLowerInvariant() -eq '.bmp') {
                $tmpPng = Join-Path $env:TEMP ("zk-orb-bmp-$slug.png")
                [void](Convert-ZKOrbBmpToPng -BmpPath $img.FullName -OutPngPath $tmpPng)
                $workPath = $tmpPng
            }
            if (Test-ZKOrbImageValid -Path $workPath) {
                [void](ConvertTo-OrbSet -Source $workPath -Dir $libDir -Name $slug)
                $added++
            } else {
                $rejected++
            }
        } catch { $rejected++ }
        finally { if ($tmpPng) { Remove-Item $tmpPng -Force -ErrorAction SilentlyContinue } }
    }
    [pscustomobject]@{ Added = $added; Rejected = $rejected; PacksDir = $packsDir }
}

function Invoke-ZKPurgeGenericOrbs {
    <# Compatibilidad: ya no borra nada por nombre o formato (eliminaba orbs válidos del usuario). Delega en la purga
       segura de restos de DeviantArt. #>
    param([Parameter(Mandatory)][string]$Root)
    (Invoke-ZKPurgeDeviantArtOrbs -Root $Root).PurgedFiles
}

function Invoke-ZKPurgeDeviantArtOrbs {
    <# Limpieza estricta de cualquier resto de DeviantArt u orbs con proporciones invalidas
       en imported-catalog.json, assets\orbs\ y cache\. #>
    param([Parameter(Mandatory)][string]$Root)
    $purgedFiles = 0; $purgedEntries = 0

    # 1. Purgar entradas de DeviantArt / orb-da de catalog\generated\imported-catalog.json (tanto en sections.startbtn como en raiz)
    $impPath = Join-Path $Root 'catalog\generated\imported-catalog.json'
    if (Test-Path -LiteralPath $impPath) {
        try {
            $raw = Get-Content -LiteralPath $impPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $changedImp = $false
            $filterDa = {
                param($arr)
                @($arr | Where-Object {
                    $txt = ("$($_.id) $($_.name) $($_.description) $($_.category) $($_.reference)").ToLowerInvariant()
                    $atype = if ($_.apply -and $_.apply.type) { [string]$_.apply.type } else { '' }
                    ($atype -ne 'orb-da') -and ($txt -notmatch 'deviantart|orb artístico deviantart|orb artistico deviantart')
                })
            }
            if ($raw -and $raw.PSObject.Properties['startbtn']) {
                $before = @($raw.startbtn); $kept = & $filterDa $before
                if ($kept.Count -ne $before.Count) { $purgedEntries += ($before.Count - $kept.Count); $raw.startbtn = @($kept); $changedImp = $true }
            }
            if ($raw -and $raw.PSObject.Properties['sections'] -and $raw.sections -and $raw.sections.PSObject.Properties['startbtn']) {
                $beforeS = @($raw.sections.startbtn); $keptS = & $filterDa $beforeS
                if ($keptS.Count -ne $beforeS.Count) { $purgedEntries += ($beforeS.Count - $keptS.Count); $raw.sections.startbtn = @($keptS); $changedImp = $true }
            }
            if ($changedImp) {
                [IO.File]::WriteAllText($impPath, (ConvertTo-Json $raw -Depth 10), (New-Object Text.UTF8Encoding($false)))
            }
        } catch { }
    }

    # 2. Purgar en assets\orbs\ (respetando hd\ y packs\) SOLO los restos de DeviantArt
    $orbsRoot = Join-Path $Root 'assets\orbs'
    $hdDir    = Join-Path $orbsRoot 'hd'
    $packsDir = Join-Path $orbsRoot 'packs'
    if (Test-Path -LiteralPath $orbsRoot) {
        # Solo se borran restos de DeviantArt (da-* / deviant*). NUNCA se borran orbs del usuario por su nombre o formato:
        # esta función corre en cada arranque y antes eliminaba orbs válidos llamados «...Desktop...» o imágenes propias
        # sin transparencia. Lo que no sea un orb válido simplemente no se puede convertir al importarlo.
        foreach ($f in @(Get-ChildItem -LiteralPath $orbsRoot -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.png','.jpg','.jpeg','.bmp','.webp' })) {
            if ($f.FullName -like "$hdDir*" -or $f.FullName -like "$packsDir*") { continue }
            if ($f.BaseName -match '(?i)^da-|deviant') {
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
                $purgedFiles++
            }
        }
    }

    # 3. Purgar restos de DeviantArt en cache\
    $cacheDir = Join-Path $Root 'cache'
    if (Test-Path -LiteralPath $cacheDir) {
        foreach ($cf in @(Get-ChildItem -LiteralPath $cacheDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '(?i)deviant|orb-da' })) {
            Remove-Item -LiteralPath $cf.FullName -Force -ErrorAction SilentlyContinue
            $purgedFiles++
        }
    }
    [pscustomobject]@{ PurgedFiles = $purgedFiles; PurgedEntries = $purgedEntries }
}

function Import-ZKVSThemesOrbPack {
    <# Procesa un paquete de orbs extraido de vsthemes.org/en/icon/startorb/ (convierte .bmp con fondo solido a alfa .png,
       valida 1:1 o 1:3 y clasifica automaticamente entre Pack Tematico Multicolor -> 1 familia agrupada vs Mega Pack -> tarjetas individuales). #>
    param(
        [Parameter(Mandatory)][string]$SourceDir,
        [Parameter(Mandatory)][string]$PackName,
        [Parameter(Mandatory)][string]$Root,
        # V2-008: biblioteca destino («Mis orbs»). -SelfTest la apunta a $env:TEMP. Vacia = error: nunca cae en silencio
        # a assets\orbs\library\ real
        [string]$LibraryDir
    )
    if ($PSBoundParameters.ContainsKey('LibraryDir') -and [string]::IsNullOrWhiteSpace($LibraryDir)) {
        throw 'Import-ZKVSThemesOrbPack: -LibraryDir se paso vacio; no se usa la biblioteca real del repositorio en su lugar.'
    }
    $libRoot = if ($PSBoundParameters.ContainsKey('LibraryDir')) { $LibraryDir } else { Join-Path $Root 'assets\orbs\library' }
    $safePack = ($PackName -replace '[^\w\-]+', '-').Trim('-')
    if (-not $safePack) { $safePack = 'vst-orbs-' + (Get-Date -Format 'HHmmss') }
    $libDir = Join-Path $libRoot $safePack
    New-Item -ItemType Directory -Force -Path $libDir | Out-Null

    $imgs = @(Get-ChildItem -LiteralPath $SourceDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension.ToLowerInvariant() -in '.png', '.bmp' })
    # Los packs traen el mismo orb en varias medidas (LARGE / SMALL START BAR) y la extraccion plana les añade un sufijo
    # aleatorio (_ab12): se agrupan por nombre limpio y se conserva la version mas grande
    Add-Type -AssemblyName System.Drawing
    $best = [ordered]@{}
    foreach ($img in $imgs) {
        $clean = ($img.BaseName -replace '_[0-9a-f]{4}$', '')
        $area = 0
        $im = $null
        try { $im = [System.Drawing.Image]::FromFile($img.FullName); $area = $im.Width * $im.Height } catch { } finally { if ($im) { $im.Dispose() } }
        $key = 'k_' + $clean.ToLowerInvariant()
        if (-not $best.Contains($key) -or $area -gt $best[$key].Area) { $best[$key] = [pscustomobject]@{ File = $img; Clean = $clean; Area = $area } }
    }
    $validFiles = New-Object System.Collections.Generic.List[object]
    $rejected = 0; $firstReason = ''
    foreach ($entry in $best.Values) {
        $img = $entry.File
        $base = ($entry.Clean -replace '[^\w\-]+', '-').Trim('-')
        if (-not $base) { $base = 'orb-' + [Guid]::NewGuid().ToString('N').Substring(0, 6) }
        $tmpPng = $null
        try {
            $checkPath = $img.FullName
            if ($img.Extension.ToLowerInvariant() -eq '.bmp') {
                $tmpPng = Join-Path $env:TEMP ("zk-orb-$base-" + [Guid]::NewGuid().ToString('N').Substring(0, 6) + '.png')
                [void](Convert-ZKOrbBmpToPng -BmpPath $img.FullName -OutPngPath $tmpPng)
                $checkPath = $tmpPng
            }
            $vr = Test-ZKOrbImageValid -Path $checkPath -ReturnReason
            if (-not $vr.Valid) { $rejected++; if (-not $firstReason) { $firstReason = "$($img.Name): $($vr.Reason)" }; continue }
            # Estados reales normal / hover / pulsado (256 px, sin esfera artificial) que entiende Start Button Replacer
            $set = ConvertTo-OrbSet -Source $checkPath -Dir $libDir -Name $base
            $validFiles.Add([pscustomobject]@{ Name = ($entry.Clean -replace '[_\-]+', ' ').Trim(); File = $set['normal']
                Files = [ordered]@{ normal = "assets/orbs/library/$safePack/$base.png"; hover = "assets/orbs/library/$safePack/$base-hover.png"; pressed = "assets/orbs/library/$safePack/$base-pressed.png" } })
        } catch { $rejected++ }
        finally { if ($tmpPng) { Remove-Item -LiteralPath $tmpPng -Force -ErrorAction SilentlyContinue } }
    }
    if ($validFiles.Count -eq 0) { Remove-Item -LiteralPath $libDir -Recurse -Force -ErrorAction SilentlyContinue }

    # Regla de agrupacion inteligente:
    # - Multicolor Theme Pack: <= 24 orbs y (nombre menciona colores O comparten color/base) -> 1 familia con variantes
    # - Mega Pack (> 24 orbs o nombres heterogeneos de distintos temas) -> tarjetas individuales
    $colorRx = '(?i)\b(red|blue|green|yellow|purple|pink|orange|cyan|white|black|gold|silver|violet|teal|amber|crimson|dark|light|rojo|azul|verde|amarillo|morado|rosa|naranja|blanco|negro)\b'
    $colorHits = @($validFiles | Where-Object { $_.Name -match $colorRx }).Count
    $isMulticolor = ($validFiles.Count -ge 2 -and $validFiles.Count -le 24) -and (($PackName -match '(?i)color|colores|pack|edition') -or ($colorHits -ge [Math]::Ceiling($validFiles.Count * 0.5)))
    # Marca para «Mis orbs»: la carpeta del pack se muestra como 1 familia (multicolor) o como orbs sueltos (Mega Pack)
    if ($validFiles.Count) { [IO.File]::WriteAllText((Join-Path $libDir '_pack.json'), (ConvertTo-Json ([ordered]@{ name = $PackName; mode = $(if ($isMulticolor) { 'MulticolorFamily' } else { 'MegaPack' }) })), (New-Object Text.UTF8Encoding($false))) }
    $mode = if ($isMulticolor) { 'MulticolorFamily' } else { 'MegaPack' }

    $cards = New-Object System.Collections.Generic.List[object]
    foreach ($vf in $validFiles) {
        $varLabel = if ($vf.Name -match $colorRx) { $Matches[1] } else { $vf.Name }
        $cards.Add([ordered]@{
            id          = "vst-orb-$safePack-$(($vf.Name -replace '[^\w]+','-').Trim('-').ToLowerInvariant())"
            name        = if ($isMulticolor) { "$PackName $varLabel" } else { $vf.Name }
            description = "Orb importado de VSThemes ($PackName)."
            category    = 'VSThemes'
            family      = if ($isMulticolor) { $PackName } else { $vf.Name }
            variant     = if ($isMulticolor) { $varLabel } else { 'Estándar' }
            preview     = $vf.File
            apply       = [ordered]@{ type = 'orb'; files = $vf.Files }
        })
    }

    [pscustomobject]@{
        PackName = $PackName
        Mode     = $mode
        Count    = $cards.Count
        Rejected = $rejected
        Reason   = $firstReason
        Cards    = $cards.ToArray()
    }
}

function Save-PremiumOrbSet {
    <# Guarda normal, hover (mas claro) y pressed (mas oscuro) a 256 px. #>
    param([string]$Glyph, [string]$Color1, [string]$Color2, [string]$Dir, [string]$Name, [int]$Size = 256, [string]$Shape = 'sphere')
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    $out = [ordered]@{}
    foreach ($v in @(@('normal', 0), @('hover', 0.18), @('pressed', -0.22))) {
        $file = Join-Path $Dir ("$Name" + $(if ($v[0] -ne 'normal') { "-$($v[0])" } else { '' }) + '.png')
        Save-OrbPng (New-PremiumOrb -Glyph $Glyph -Color1 $Color1 -Color2 $Color2 -Light $v[1] -Size $Size -Shape $Shape) $file
        $out[$v[0]] = $file
    }
    $out
}
