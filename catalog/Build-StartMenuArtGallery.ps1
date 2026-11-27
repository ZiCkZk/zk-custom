#Requires -Version 5.1
<#
.SYNOPSIS
    Genera la galería 1-clic de arte PNG / personajes para el Menú Inicio (catalog\static\startmenu-art.json):
    - 6 overlays HUD / Anime / Synthwave PNG transparentes locales en assets\startmenu\ (siempre disponibles offline)
    - Renders PNG reales de DeviantArt (Anime, Gaming, Cyberpunk, Sci-Fi) listos para descargar con 1 clic.
#>
param(
    [switch]$OfflineOnly
)

$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
$artDir = Join-Path $root 'assets\startmenu'
New-Item -ItemType Directory -Force -Path $artDir | Out-Null

Add-Type -AssemblyName System.Drawing

function New-HudOverlayPng {
    param([string]$FileName, [scriptblock]$Draw)
    $dest = Join-Path $artDir $FileName
    $bmp = New-Object Drawing.Bitmap(512, 640, [Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([Drawing.Color]::Transparent)
    try {
        & $Draw $g 512 640
        $bmp.Save($dest, [Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $g.Dispose()
        $bmp.Dispose()
    }
    "assets/startmenu/$FileName"
}

$gallery = New-Object System.Collections.Generic.List[object]

# 1. Overlays locales transparentes de alta nitidez (funcionan offline y en 1 clic)
$p1 = New-HudOverlayPng 'hud-tactical-reticle.png' {
    param($g, $w, $h)
    $red = [Drawing.Color]::FromArgb(220, 255, 70, 85)
    $amber = [Drawing.Color]::FromArgb(190, 255, 168, 52)
    $penR = New-Object Drawing.Pen($red, 4)
    $penThin = New-Object Drawing.Pen([Drawing.Color]::FromArgb(110, 255, 70, 85), 1.5)
    $penA = New-Object Drawing.Pen($amber, 3)
    $g.DrawEllipse($penThin, 86, 120, 340, 340)
    $g.DrawArc($penR, 106, 140, 300, 300, -40, 110)
    $g.DrawArc($penA, 106, 140, 300, 300, 140, 95)
    $g.DrawLine($penR, 256, 80, 256, 150); $g.DrawLine($penR, 256, 430, 256, 500)
    $g.DrawLine($penR, 46, 290, 120, 290); $g.DrawLine($penR, 392, 290, 466, 290)
    $pts = [Drawing.Point[]]@((New-Object Drawing.Point(256, 210)), (New-Object Drawing.Point(320, 290)), (New-Object Drawing.Point(256, 370)), (New-Object Drawing.Point(192, 290)))
    $g.DrawPolygon($penA, $pts)
    $br = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(45, 255, 70, 85))
    $g.FillPolygon($br, $pts)
    $penR.Dispose(); $penThin.Dispose(); $penA.Dispose(); $br.Dispose()
}
$gallery.Add([ordered]@{ id = 'art-hud-reticle'; name = 'HUD Retícula Táctica'; category = 'Gaming'; description = 'Overlay táctico rojo/ámbar transparente para Menú Inicio HUD.'; local = $p1; preview = $p1; url = $null })

$p2 = New-HudOverlayPng 'hud-cyber-hex.png' {
    param($g, $w, $h)
    $cyan = [Drawing.Color]::FromArgb(200, 0, 240, 255)
    $mag = [Drawing.Color]::FromArgb(190, 255, 42, 133)
    $pC = New-Object Drawing.Pen($cyan, 2.5)
    $pM = New-Object Drawing.Pen($mag, 2.5)
    $centers = @(@(256, 200, 70), @(150, 305, 55), @(362, 305, 55), @(256, 410, 68), @(340, 140, 36))
    $i = 0
    foreach ($c in $centers) {
        $cx = $c[0]; $cy = $c[1]; $r = $c[2]
        $pts = for ($a = 0; $a -lt 6; $a++) {
            $ang = ($a * 60 - 30) * [Math]::PI / 180.0
            New-Object Drawing.Point([int]($cx + $r * [Math]::Cos($ang)), [int]($cy + $r * [Math]::Sin($ang)))
        }
        $g.DrawPolygon($(if ($i % 2 -eq 0) { $pC } else { $pM }), $pts)
        $i++
    }
    $pC.Dispose(); $pM.Dispose()
}
$gallery.Add([ordered]@{ id = 'art-cyber-hex'; name = 'Cyberpunk Hex Neón'; category = 'Cyberpunk'; description = 'Hexágonos neón cian y magenta transparentes.'; local = $p2; preview = $p2; url = $null })

$p3 = New-HudOverlayPng 'hud-sakura-petals.png' {
    param($g, $w, $h)
    $rng = New-Object Random(42)
    for ($i = 0; $i -lt 34; $i++) {
        $x = $rng.Next(40, 460); $y = $rng.Next(40, 580)
        $sz = $rng.Next(14, 34); $alpha = $rng.Next(95, 225)
        $col = if ($i % 3 -eq 0) { [Drawing.Color]::FromArgb($alpha, 255, 196, 220) } else { [Drawing.Color]::FromArgb($alpha, 255, 118, 178) }
        $br = New-Object Drawing.SolidBrush($col)
        $st = $g.Save()
        $g.TranslateTransform($x, $y)
        $g.RotateTransform($rng.Next(0, 360))
        $g.FillEllipse($br, -$sz/2, -$sz/4, $sz, $sz/2)
        $g.Restore($st)
        $br.Dispose()
    }
}
$gallery.Add([ordered]@{ id = 'art-sakura-petals'; name = 'Lluvia de Sakura'; category = 'Anime'; description = 'Pétalos de cerezo flotantes transparentes para estética Anime.'; local = $p3; preview = $p3; url = $null })

$p4 = New-HudOverlayPng 'hud-synthwave-sun.png' {
    param($g, $w, $h)
    $rect = New-Object Drawing.Rectangle(116, 130, 280, 280)
    $lg = New-Object Drawing.Drawing2D.LinearGradientBrush($rect, [Drawing.Color]::FromArgb(235, 255, 214, 70), [Drawing.Color]::FromArgb(235, 255, 36, 128), 90)
    $g.FillEllipse($lg, $rect)
    $clearBr = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(230, 12, 10, 24))
    for ($y = 265; $y -le 395; $y += 22) {
        $bh = [int](4 + ($y - 265) / 18)
        $g.FillRectangle($clearBr, 110, $y, 295, $bh)
    }
    $lg.Dispose(); $clearBr.Dispose()
}
$gallery.Add([ordered]@{ id = 'art-synthwave-sun'; name = 'Sol Synthwave Retro'; category = 'Retro'; description = 'Sol degradado ochentero estilo Outrun para Menú Inicio oscuro.'; local = $p4; preview = $p4; url = $null })

$p5 = New-HudOverlayPng 'hud-katana-slash.png' {
    param($g, $w, $h)
    $p1b = New-Object Drawing.Pen([Drawing.Color]::FromArgb(230, 255, 65, 105), 8)
    $p2b = New-Object Drawing.Pen([Drawing.Color]::FromArgb(160, 255, 220, 235), 2.5)
    $p3b = New-Object Drawing.Pen([Drawing.Color]::FromArgb(150, 90, 235, 255), 5)
    $g.DrawBezier($p1b, 60, 520, 180, 320, 320, 220, 460, 90)
    $g.DrawBezier($p2b, 64, 516, 184, 318, 322, 218, 458, 92)
    $g.DrawBezier($p3b, 90, 560, 240, 410, 340, 310, 470, 180)
    $p1b.Dispose(); $p2b.Dispose(); $p3b.Dispose()
}
$gallery.Add([ordered]@{ id = 'art-katana-slash'; name = 'Corte Neón Anime'; category = 'Anime'; description = 'Trazos luminosos diagonales estilo combate anime / gaming.'; local = $p5; preview = $p5; url = $null })

$p6 = New-HudOverlayPng 'hud-minimal-frame.png' {
    param($g, $w, $h)
    $p = New-Object Drawing.Pen([Drawing.Color]::FromArgb(180, 130, 200, 255), 3)
    $g.DrawLine($p, 40, 60, 140, 60); $g.DrawLine($p, 40, 60, 40, 160)
    $g.DrawLine($p, 472, 60, 372, 60); $g.DrawLine($p, 472, 60, 472, 160)
    $g.DrawLine($p, 40, 580, 140, 580); $g.DrawLine($p, 40, 580, 40, 480)
    $g.DrawLine($p, 472, 580, 372, 580); $g.DrawLine($p, 472, 580, 472, 480)
    $p.Dispose()
}
$gallery.Add([ordered]@{ id = 'art-minimal-frame'; name = 'Marco HUD Minimalista'; category = 'Minimal'; description = 'Esquinas limpias tipo visor minimalista para cualquier paleta.'; local = $p6; preview = $p6; url = $null })

# 2. Renders PNG transparentes reales desde DeviantArt (personajes Anime, Gaming, Cyberpunk)
if (-not $OfflineOnly) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $hdr = @{ 'User-Agent' = 'Mozilla/5.0 zk-custom' }
    $searches = @(
        @{ Cat = 'Anime';     Query = 'anime character render png transparent' },
        @{ Cat = 'Gaming';    Query = 'valorant agent render png' },
        @{ Cat = 'Gaming';    Query = 'gaming character render png transparent' },
        @{ Cat = 'Cyberpunk'; Query = 'cyberpunk anime render png' }
    )
    $seen = New-Object System.Collections.Generic.HashSet[string]
    foreach ($s in $searches) {
        try {
            $pg = (Invoke-WebRequest ('https://www.deviantart.com/search?q=' + [uri]::EscapeDataString($s.Query)) -UseBasicParsing -Headers $hdr -TimeoutSec 12).Content
            $links = [regex]::Matches($pg, 'https://www\.deviantart\.com/([\w-]+)/art/[\w-]+-(\d+)') | ForEach-Object { $_.Value } | Select-Object -Unique | Select-Object -First 6
            $added = 0
            foreach ($l in $links) {
                if ($added -ge 3) { break }
                $daId = 'da-art-' + ($l -replace '.*-(\d+)$', '$1')
                if (-not $seen.Add($daId)) { continue }
                try {
                    $o = Invoke-RestMethod ('https://backend.deviantart.com/oembed?url=' + [uri]::EscapeDataString($l)) -Headers $hdr -TimeoutSec 8
                    if ($o.type -eq 'photo' -and $o.url) {
                        $gallery.Add([ordered]@{
                            id          = $daId
                            name        = [string]$o.title
                            category    = $s.Cat
                            description = "Render PNG · DeviantArt ($($o.author_name))"
                            local       = $null
                            preview     = $(if ($o.thumbnail_url) { $o.thumbnail_url } else { $o.url })
                            url         = [string]$o.url
                            reference   = $l
                        })
                        $added++
                    }
                } catch { }
            }
        } catch { }
    }
}

$outPath = Join-Path $root 'catalog\static\startmenu-art.json'
$utf8NoBom = New-Object Text.UTF8Encoding($false)
[IO.File]::WriteAllText($outPath, (ConvertTo-Json $gallery.ToArray() -Depth 8), $utf8NoBom)
Write-Host "Galería PNG guardada: $($gallery.Count) opciones -> $outPath" -ForegroundColor Green
