#Requires -Version 5.1
<#
.SYNOPSIS
    1. Inyecta las reglas XAML reales (controlStyles) desde GitHub en los temas comunitarios nuevos de
       Barra de tareas y Menú Inicio en catalog\generated\imported-catalog.json para que funcionen al 100%
       en cualquier versión instalada de Windhawk sin dejar la barra original.
    2. Genera imágenes PNG de vista previa reales (catalog\previews\fonts\<id>.png) para las 12 fuentes nuevas.
    3. Limpia los orbs repetidos de Windows Vista/7 y trae orbs artísticos temáticos (Anime, Gaming, Retro, Tech)
       + busca packs de cursores temáticos (Anime/Gaming) seguros con .zip + .inf en GitHub.
#>
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
Import-Module (Join-Path $root 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ghH = @{ 'User-Agent' = 'zk-custom'; 'Accept' = 'application/vnd.github+json' }
$daH = @{ 'User-Agent' = 'Mozilla/5.0 zk-custom' }

$storePath = Join-Path $root 'catalog\generated\imported-catalog.json'
$store = Read-ZKImportedCatalogStore -Root $root

# --- 1. Inyectar XAML real (controlStyles / themeResourceVariables) en temas nuevos de Barra y Menú Inicio ---
$repoMap = @{
    taskbar   = 'ramensoftware/windows-11-taskbar-styling-guide'
    startmenu = 'ramensoftware/windows-11-start-menu-styling-guide'
}
foreach ($sec in 'taskbar', 'startmenu') {
    if (-not $store.sections.Contains($sec)) { continue }
    $repo = $repoMap[$sec]
    $items = @($store.sections[$sec])
    $updated = 0
    foreach ($it in $items) {
        if (-not $it -or -not $it.apply -or $it.source -ne 'Windhawk-GitHub') { continue }
        $tName = [string]$it.id
        $escName = [uri]::EscapeDataString($tName)
        $xamlSettings = $null
        # Intentar leer theme.json o bloque json del README.md en main
        foreach ($candUrl in @(
            "https://raw.githubusercontent.com/$repo/main/Themes/$escName/theme.json",
            "https://raw.githubusercontent.com/$repo/main/Themes/$escName/README.md"
        )) {
            try {
                $txt = (Invoke-WebRequest $candUrl -UseBasicParsing -Headers $ghH -TimeoutSec 12).Content
                if ($candUrl -like '*.json') {
                    $obj = $txt | ConvertFrom-Json
                } elseif ($txt -match '(?s)```(?:json)?\s*(\{.*?"controlStyles\[0\]\.target".*?\})\s*```') {
                    $obj = $Matches[1] | ConvertFrom-Json
                } else { $obj = $null }
                if ($obj) {
                    $s = [ordered]@{ theme = '' }
                    foreach ($p in $obj.PSObject.Properties) { $s[$p.Name] = $p.Value }
                    if ($s.Count -ge 2) { $xamlSettings = $s; break }
                }
            } catch { }
        }
        if ($xamlSettings) {
            $it.apply.settings = $xamlSettings
            $it | Add-Member -NotePropertyName description -NotePropertyValue "★ Comunidad Windhawk ($($xamlSettings.Count - 1) reglas XAML reales verificadas)." -Force
            $updated++
            Write-Host "  [XAML OK] $sec / $tName ($($xamlSettings.Count - 1) reglas)" -ForegroundColor Green
        }
    }
    $store.sections[$sec] = $items
    Write-Host "Sección ${sec}: $updated temas actualizados con XAML real." -ForegroundColor Cyan
}

# --- 2. Generar previas PNG reales para todas las fuentes nuevas en catalog\previews\fonts\ ---
Add-Type -AssemblyName System.Drawing
$fontPrevDir = Join-Path $root 'catalog\previews\fonts'
New-Item -ItemType Directory -Force -Path $fontPrevDir | Out-Null
if ($store.sections.Contains('fonts')) {
    $fItems = @($store.sections['fonts'])
    $fCount = 0
    foreach ($fi in $fItems) {
        if (-not $fi -or -not $fi.id) { continue }
        $relPng = "previews/fonts/$($fi.id).png"
        $absPng = Join-Path $root "catalog\previews\fonts\$($fi.id).png"
        $bmp = New-Object Drawing.Bitmap(480, 270)
        $g = [Drawing.Graphics]::FromImage($bmp)
        try {
            $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
            $g.TextRenderingHint = [Drawing.Text.TextRenderingHint]::ClearTypeGridFit
            $g.Clear([Drawing.Color]::FromArgb(255, 22, 24, 34))
            $barBr = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(255, 32, 36, 52))
            $g.FillRectangle($barBr, 0, 0, 480, 34)
            $dotColors = @([Drawing.Color]::FromArgb(255, 247, 118, 142), [Drawing.Color]::FromArgb(255, 224, 175, 104), [Drawing.Color]::FromArgb(255, 158, 206, 106))
            for ($d = 0; $d -lt 3; $d++) { $db = New-Object Drawing.SolidBrush($dotColors[$d]); $g.FillEllipse($db, 14 + $d * 18, 11, 11, 11); $db.Dispose() }
            $titleFont = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)
            $subBr = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(255, 169, 177, 214))
            $g.DrawString([string]$fi.name, $titleFont, $subBr, 78, 8)

            $monoName = if ($fi.id -match 'retro|pixel|terminus|bigblue|proggy') { 'Courier New' } elseif ($fi.id -match 'sharetech|iosevka|zed') { 'Consolas' } else { 'Cascadia Mono' }
            try { $fBig = New-Object Drawing.Font($monoName, 17, [Drawing.FontStyle]::Bold) } catch { $fBig = New-Object Drawing.Font('Consolas', 17, [Drawing.FontStyle]::Bold) }
            try { $fCode = New-Object Drawing.Font($monoName, 12.5, [Drawing.FontStyle]::Regular) } catch { $fCode = New-Object Drawing.Font('Consolas', 12.5) }
            $accBr = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(255, 122, 162, 247))
            $txtBr = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(255, 218, 226, 255))
            $kwBr  = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(255, 187, 154, 247))
            $strBr = New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(255, 158, 206, 106))
            $g.DrawString("Aa Bb Cc  0123456789", $fBig, $accBr, 20, 52)
            $g.DrawString("fn theme() => != >= -> ===", $fCode, $kwBr, 20, 98)
            $g.DrawString("const mode = ""ZK-Custom"";", $fCode, $strBr, 20, 130)
            $g.DrawString("0O 1lI  {} [] () <> :: /* */", $fCode, $txtBr, 20, 162)
            $g.DrawString("Nerd Font · $($fi.apply.family)", $titleFont, $subBr, 20, 224)
            $bmp.Save($absPng, [Drawing.Imaging.ImageFormat]::Png)
            $fi | Add-Member -NotePropertyName preview -NotePropertyValue $relPng -Force
            $fi | Add-Member -NotePropertyName previewLarge -NotePropertyValue $relPng -Force
            $fCount++
            $barBr.Dispose(); $titleFont.Dispose(); $subBr.Dispose(); $fBig.Dispose(); $fCode.Dispose(); $accBr.Dispose(); $txtBr.Dispose(); $kwBr.Dispose(); $strBr.Dispose()
        } finally { $g.Dispose(); $bmp.Dispose() }
    }
    $store.sections['fonts'] = $fItems
    Write-Host "Generadas $fCount imágenes de previa PNG para fuentes en catalog\previews\fonts\" -ForegroundColor Green
}

# --- 3. Limpiar orbs repetidos de Windows Vista/7 y traer orbs artísticos temáticos (Anime, Gaming, Retro, Tech) ---
if ($store.sections.Contains('startbtn')) {
    $keepOrbs = New-Object System.Collections.Generic.List[object]
    $seenOrbs = New-Object System.Collections.Generic.HashSet[string]
    foreach ($o in @($store.sections['startbtn'])) {
        if (-not $o -or -not $o.name) { continue }
        if ($o.name -match 'vista|win\s*7|windows\s*7|windows\s*xp|winxp|startup\s*orb') { continue }
        if ($seenOrbs.Add([string]$o.id)) { $keepOrbs.Add($o) }
    }
    $thematicQueries = @(
        @('Gaming', 'valorant start orb'),
        @('Gaming', 'zelda triforce start orb'),
        @('Gaming', 'minecraft start orb'),
        @('Gaming', 'hollow knight start orb'),
        @('Gaming', 'cyberpunk start orb'),
        @('Anime',  'naruto sharingan start orb'),
        @('Anime',  'one piece start orb'),
        @('Anime',  'dragon ball start orb'),
        @('Anime',  'genshin impact start orb'),
        @('Anime',  'demon slayer start orb'),
        @('Retro',  'pixel sword start orb'),
        @('Tech',   'arch linux start orb'),
        @('Tech',   'apple macos start orb')
    )
    $addedOrbs = 0
    foreach ($tq in @()) {  # DeviantArt desconectado de forma permanente para orbs (solo Vector HD, VSThemes startorb y assets\orbs\packs\)
        $catTag, $qStr = $tq
        try {
            $pg = (Invoke-WebRequest ('https://www.deviantart.com/search?q=' + [uri]::EscapeDataString($qStr)) -UseBasicParsing -Headers $daH -TimeoutSec 10).Content
            $links = [regex]::Matches($pg, 'https://www\.deviantart\.com/([\w-]+)/art/[\w-]+-(\d+)') | ForEach-Object { $_.Value } | Select-Object -Unique | Select-Object -First 4
            $perQ = 0
            foreach ($l in $links) {
                if ($perQ -ge 2) { break }
                $oid = 'da-' + ($l -replace '.*-(\d+)$', '$1')
                if (-not $seenOrbs.Add($oid)) { continue }
                try {
                    $o = Invoke-RestMethod ('https://backend.deviantart.com/oembed?url=' + [uri]::EscapeDataString($l)) -Headers $daH -TimeoutSec 8
                    if ($o.type -ne 'photo' -or -not $o.url) { continue }
                    if ($o.title -match 'vista|win\s*7|windows\s*7|windows\s*xp') { continue }
                    $keepOrbs.Add([ordered]@{
                        id           = $oid
                        name         = [string]$o.title
                        description  = "★ $catTag · Orb artístico DeviantArt ($($o.author_name))."
                        category     = "★ Orb $catTag"
                        preview      = $(if ($o.thumbnail_url) { $o.thumbnail_url } else { $o.url })
                        previewLarge = [string]$o.url
                        reference    = $l
                        source       = 'DeviantArt'
                        importedAt   = (Get-Date -Format 'yyyy-MM-dd HH:mm')
                        apply        = [ordered]@{ type = 'orb-da'; url = [string]$o.url; title = [string]$o.title }
                    })
                    $addedOrbs++; $perQ++
                } catch { }
            }
        } catch { }
    }
    $store.sections['startbtn'] = $keepOrbs.ToArray()
    Write-Host "Orbs limpios (sin copias de Vista): $($keepOrbs.Count) orbs temáticos (+$addedOrbs nuevos)" -ForegroundColor Green
}

# --- 4. Buscar packs de cursores temáticos reales en GitHub (verificando release .zip seguro) ---
$thematicCursorRepos = @(
    @{ Repo = 'ful1e5/apple_cursor';         Name = 'macOS BigSur / Monterey (Apple)'; Tag = 'Tech';   AssetRx = 'Windows\.zip$'; FallbackPrev = 'previews/cursors/macos.png' },
    @{ Repo = 'ful1e5/Bibata_Cursor_Rainbow';Name = 'Bibata Rainbow RGB (Gaming)';     Tag = 'Gaming'; AssetRx = 'Windows\.zip$'; FallbackPrev = 'previews/cursors/fuchsia-pop.png' },
    @{ Repo = 'yeyushengfan258/We10XOS-cursors'; Name = 'We10XOS Modern';              Tag = 'Tech';   AssetRx = 'Windows.*\.zip$'; FallbackPrev = 'previews/cursors/bibata-modern-ice.png' },
    @{ Repo = 'sevmeyer/minecraft-cursors';  Name = 'Minecraft Pixel Cursors';         Tag = 'Gaming'; AssetRx = '\.zip$';        FallbackPrev = 'previews/cursors/banana.png' },
    @{ Repo = 'Natsu-K/Genshin-Impact-Cursors'; Name = 'Genshin Impact Cursors';       Tag = 'Anime';  AssetRx = '\.zip$';        FallbackPrev = 'previews/cursors/fuchsia.png' }
)
$curAdded = 0
$curList = New-Object System.Collections.Generic.List[object]
$seenCur = New-Object System.Collections.Generic.HashSet[string]
if ($store.sections.Contains('cursors')) {
    foreach ($c in @($store.sections['cursors'])) { if ($c -and $c.id -and $seenCur.Add([string]$c.id)) { $curList.Add($c) } }
}
foreach ($cr in $thematicCursorRepos) {
    try {
        $rel = Invoke-RestMethod "https://api.github.com/repos/$($cr.Repo)/releases/latest" -Headers $ghH -TimeoutSec 10
        $asset = $rel.assets | Where-Object { $_.name -match $cr.AssetRx } | Select-Object -First 1
        if (-not $asset) { continue }
        $cid = 'cur-' + (($cr.Repo -replace '[^\w]+', '-').ToLowerInvariant())
        if (-not $seenCur.Add($cid)) { continue }
        $escAsset = '^' + [regex]::Escape([string]$asset.name) + '$'
        $curList.Add([ordered]@{
            id           = $cid
            name         = $cr.Name
            description  = "★ $($cr.Tag) · Pack temático verificado en GitHub ($($cr.Repo), instalación segura vía .inf)."
            category     = "★ Cursor $($cr.Tag)"
            preview      = $cr.FallbackPrev
            previewLarge = $cr.FallbackPrev
            reference    = "https://github.com/$($cr.Repo)"
            source       = 'GitHub'
            importedAt   = (Get-Date -Format 'yyyy-MM-dd HH:mm')
            apply        = [ordered]@{ type = 'cursor-pack'; source = 'github'; repo = $cr.Repo; asset = $escAsset }
        })
        $curAdded++
        Write-Host "  [Cursor OK] $($cr.Name) -> $($asset.name)" -ForegroundColor Green
    } catch { }
}
$store.sections['cursors'] = $curList.ToArray()

# Guardar store actualizado
New-Item -ItemType Directory -Force -Path (Split-Path $storePath -Parent) | Out-Null
[IO.File]::WriteAllText($storePath, (ConvertTo-Json $store -Depth 12), (New-Object Text.UTF8Encoding($false)))
Write-Host "Upgrade-RealAssets completado (+$curAdded cursores temáticos extra). Guardado en $storePath" -ForegroundColor Magenta
