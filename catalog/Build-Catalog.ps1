#Requires -Version 5.1
<#
.SYNOPSIS
    Regenera los catalogos de opciones de ZK-Custom a partir de los repositorios oficiales de Windhawk
    y de colecciones publicas de fondos de pantalla.
    Lee las opciones de cada mod (su bloque de ajustes), busca la captura de cada tema en las guias de
    estilos y lista los fondos con miniatura.
.EXAMPLE
    .\catalog\Build-Catalog.ps1
#>
param(
    [string]$OutDir = (Join-Path $PSScriptRoot 'generated'),
    [switch]$IndexOnly
)

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$h = @{ 'User-Agent' = 'zk-custom' }
$cdn = 'https://cdn.jsdelivr.net/gh'
$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot '..')
$coreModPath = Join-Path $RepoRoot 'modules\Core.psm1'
if (Test-Path $coreModPath) { Import-Module $coreModPath -Force -DisableNameChecking -ErrorAction SilentlyContinue }
$orbArtPath  = Join-Path $RepoRoot 'modules\OrbArt.ps1'
$orbPremPath = Join-Path $RepoRoot 'modules\OrbPremium.ps1'
if (Test-Path $orbArtPath) {
    try {
        . $orbArtPath
        if (Get-Command Build-ZKVectorOrbsHD -ErrorAction SilentlyContinue) {
            $hdCount = Build-ZKVectorOrbsHD -Root $RepoRoot
            Write-Host "  Orbs Vectoriales HD generados: $hdCount (64x64 + 128x128)" -ForegroundColor Green
        }
    } catch { }
}
if (Test-Path $orbPremPath) {
    try {
        . $orbPremPath
        if (Get-Command Invoke-ZKPurgeDeviantArtOrbs -ErrorAction SilentlyContinue) {
            $daPurge = Invoke-ZKPurgeDeviantArtOrbs -Root $RepoRoot
            if ($daPurge -and ($daPurge.PurgedFiles -gt 0 -or $daPurge.PurgedEntries -gt 0)) {
                Write-Host "  Limpieza DeviantArt/orbs invalidos: $($daPurge.PurgedFiles) archivo(s), $($daPurge.PurgedEntries) entrada(s)" -ForegroundColor Yellow
            }
        }
        if (Get-Command Import-ZKOrbPacksFromFolder -ErrorAction SilentlyContinue) {
            $orbRes = Import-ZKOrbPacksFromFolder -Root $RepoRoot
            if ($orbRes -and $orbRes.Added -gt 0) {
                Write-Host "  Packs locales de orbs importados: $($orbRes.Added) (rechazados: $($orbRes.Rejected))" -ForegroundColor Green
            }
        }
    } catch { }
}

function Get-ZKFamilyInfo([string]$Name) {
    $clean = ([string]$Name).Trim()
    $n = $clean -replace '\s*\(dibujado\)\s*$', '' -replace '\s*\(Zurdo\)\s*$', '' -replace '\s*\(Gaming\)\s*$', ''
    $variantRx = '(?i)\s+(Day|Dark|Night|Light|DarkMode|LightMode|Dark Mode|Light Mode|Alt|Blue|Green|Red|Yellow|Purple|Pink|Orange|Teal|Amber|Ice|Classic|White|Black|Gray|Grey|Nord|Gruvbox|Palenight|Mocha|Macchiato|Frappe|Latte|Modern|Original|Large|Pop|Rainbow RGB|Rainbow|Cyan|Gold|Silver|Neon|Violet|Magenta|Rose|Emerald|Ruby|Sapphire|Crimson|Snow|Midnight|Shadow|Sunset|Ocean|Forest|Sakura)(\s+(Day|Dark|Night|Light|Alt|Classic|Ice|Modern|Blue|Green|Red|White|Black|Amber|Pop|Large|Mode))*$'
    $fam = ($n -replace $variantRx, '').Trim(' ', '-', '_')
    if (-not $fam -or $fam.Length -lt 2) { $fam = $n }
    $var = $clean.Substring([Math]::Min($fam.Length, $clean.Length)).Trim(' ', '-', '_', '(', ')')
    if (-not $var) { $var = 'Estándar' }
    [pscustomobject]@{ Family = $fam; Variant = $var }
}

function Get-Text($url) { (Invoke-WebRequest $url -UseBasicParsing -Headers $h).Content }
function Get-TreeItems($repo, $branch = 'main') { (Invoke-RestMethod "https://api.github.com/repos/$repo/git/trees/$($branch)?recursive=1" -Headers $h).tree }
function Get-Tree($repo, $branch = 'main') { (Get-TreeItems $repo $branch).path }
function Get-EscapedPath($p) { ($p -split '/' | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/' }
# Texto con acentos escrito con escapes para que este script siga siendo ASCII (PowerShell 5.1 lee los .ps1 como ANSI)
function U([string]$s) { [regex]::Unescape($s) }

function Get-ModOptions {
    <# Devuelve nombre del mod y las opciones ($options) del ajuste indicado. #>
    param([string]$ModId, [string]$SettingKey)
    $src = Get-Text "https://raw.githubusercontent.com/ramensoftware/windhawk-mods/main/mods/$ModId.wh.cpp"
    $name = [regex]::Match($src, '//\s*@name\s+(.+)').Groups[1].Value.Trim()
    $a = $src.IndexOf('// ==WindhawkModSettings=='); $b = $src.IndexOf('// ==/WindhawkModSettings==')
    $lines = $src.Substring($a, $b - $a) -split "`r?`n"
    $opts = New-Object System.Collections.Generic.List[object]
    $inSetting = $false; $inOptions = $false
    foreach ($l in $lines) {
        if ($l -match '^- (\w+):') { $inSetting = ($Matches[1] -eq $SettingKey); $inOptions = $false; continue }
        if (-not $inSetting) { continue }
        if ($l -match '^\s+\$options:\s*$') { $inOptions = $true; continue }
        if ($inOptions -and $l -match '^\s+- (.+?): (.+)$') {
            $key = $Matches[1].Trim().Trim('"').Trim("'"); $label = $Matches[2].Trim().Trim("'").Trim('"'); if ($label -match '^[>|]-?$') { $label = $key }   # etiqueta multilinea de YAML
            $opts.Add([pscustomobject]@{ Key = $key; Label = $label }); continue
        }
        if ($inOptions -and $l -notmatch '^\s+- ') { $inOptions = $false }
    }
    [pscustomobject]@{ Name = $name; Options = $opts }
}

function Get-Thumb($url, [int]$w) {
    # Miniatura ligera via wsrv.nl (redimensiona la imagen publica al vuelo)
    if (-not $url) { return $null }
    if ($url -notmatch '^https?://') { return $url }   # vistas locales generadas (previews\...)
    'https://wsrv.nl/?url=' + [uri]::EscapeDataString(($url -replace '^https://', '')) + "&w=$w&output=jpg&q=82"
}

function New-Entry($id, $name, $desc, $preview, $approx, $apply, $reference = $null) {
    # La tarjeta usa una miniatura de 480 px; la vista grande, una de 1280 px
    [ordered]@{ id = $id; name = $name; description = $desc; preview = (Get-Thumb $preview 480); previewLarge = (Get-Thumb $preview 1280)
                previewApprox = [bool]$approx; reference = $reference; apply = $apply }
}

function ConvertTo-Title([string]$s) {
    # "TranslucentTaskbar" -> "Translucent Taskbar"; "bubbles_dark" -> "Bubbles dark"
    $s = ($s -creplace '([a-z])([A-Z])', '$1 $2') -replace '_', ' ' -replace '\s+', ' '
    if ($s) { $s.Substring(0, 1).ToUpper() + $s.Substring(1) } else { $s }
}

function Build-StylerCatalog {
    param([string]$ModId, [string]$GuideRepo, [string]$Label)
    Write-Host "Catalogo $ModId..." -ForegroundColor Cyan
    $mod  = Get-ModOptions -ModId $ModId -SettingKey 'theme'
    $shots = @{}; $folders = @{}
    foreach ($p in (Get-Tree "ramensoftware/$GuideRepo")) {
        if ($p -match '^Themes/([^/]+)/screenshot\.(png|jpg|gif)$') { $shots[$Matches[1]] = $p }
        if ($p -match '^Themes/([^/]+)/') { $folders[$Matches[1]] = $true }
    }
    $guide = "https://github.com/ramensoftware/$GuideRepo"
    $items = @(New-Entry 'none' 'Sin estilo' "Se deja $Label como viene en Windows." $null $false ([ordered]@{ type = 'windhawk-remove'; mod = $ModId; modName = $mod.Name }))
    foreach ($o in $mod.Options) {
        if (-not $o.Key) { continue }
        $base = $o.Key -replace '_variant_.*$', ''
        $prev = if ($shots.ContainsKey($base)) { "$cdn/ramensoftware/$GuideRepo@main/" + (Get-EscapedPath $shots[$base]) } else { $null }
        $ref  = if ($folders.ContainsKey($base)) { "$guide/tree/main/Themes/$base" } else { $guide }
        $isVariant = $o.Key -ne $base
        $desc = "Tema de la comunidad para $Label."
        if ($isVariant) { $desc += ' Es una variante: la captura es la del tema original.' }
        if (-not $prev) { $desc += (U ' Sin captura oficial: pulsa «Ver ejemplos» para buscar imágenes.') }
        $dispTitle = ConvertTo-Title $o.Label
        $fi = Get-ZKFamilyInfo $dispTitle
        $ent = New-Entry $o.Key $dispTitle $desc $prev $isVariant ([ordered]@{ type = 'windhawk'; mod = $ModId; modName = $mod.Name; settings = [ordered]@{ theme = $o.Key } }) $ref
        $ent['family'] = $fi.Family; $ent['variant'] = $fi.Variant
        $items += $ent
    }
    $secMap = @{ 'windows-11-taskbar-styler' = 'taskbar'; 'windows-11-start-menu-styler' = 'startmenu'; 'windows-11-notification-center-styler' = 'notifications'; 'windows-11-file-explorer-styler' = 'explorer'; 'windows-11-settings-styler' = 'settingsapp' }
    if ($secMap.ContainsKey($ModId) -and (Get-Command Test-ZKCatalogItemValid -ErrorAction SilentlyContinue)) {
        $items = @($items | Where-Object { Test-ZKCatalogItemValid -Item $_ -SectionKey $secMap[$ModId] })
    }
    Write-Host "  $($items.Count - 1) temas validados, $(@($items | Where-Object { $_.preview }).Count) con captura"
    $items
}

function Build-IconCatalog {
    Write-Host 'Catalogo de iconos (icon-resource-redirect)...' -ForegroundColor Cyan
    $mod = Get-ModOptions -ModId 'icon-resource-redirect' -SettingKey 'iconTheme'
    $previews = Get-Tree 'niivu/resource-redirect-icon-themes' | Where-Object { $_ -match '^Previews/.+\.(png|jpg)$' }
    $stop = 'by', 'niivu', 'for', 'the', 'and', 'new', 'dark', 'light', 'mode', 'alt'
    $items = @(New-Entry 'none' 'Iconos de Windows' 'Se mantienen los iconos originales.' $null $false ([ordered]@{ type = 'windhawk-remove'; mod = 'icon-resource-redirect'; modName = $mod.Name }))
    foreach ($o in $mod.Options) {
        if (-not $o.Key) { continue }
        $display = ($o.Key -split '\|')[0]
        $author = [regex]::Match($o.Label, '\(by ([^,)]+)').Groups[1].Value
        $prev = $null; $approx = $false; $exact = $false
        $words = ($display.ToLower() -replace '[^a-z0-9 ]', ' ') -split '\s+' | Where-Object { $_.Length -gt 2 -and $_ -notin $stop }
        foreach ($w in $words) {
            $hit = $previews | Where-Object { ([IO.Path]::GetFileNameWithoutExtension($_)).ToLower() -match "(^|[^a-z])$([regex]::Escape($w))" } | Select-Object -First 1
            if ($hit) { $prev = "$cdn/niivu/resource-redirect-icon-themes@main/" + (Get-EscapedPath $hit); $exact = ($w -eq $words[0]); break }
        }
        if ($prev -and -not ($exact -and $words.Count -eq 1)) { $approx = $true }
        # Vista exacta generada por Build-IconPreviews.ps1 (iconos reales del pack)
        $slug = ($display -replace '[^\w\-]+', '-').Trim('-').ToLower()
        if (Test-Path (Join-Path $PSScriptRoot "previews\icons\$slug.png")) { $prev = "previews/icons/$slug.png"; $approx = $false }
        $desc = "Pack de iconos para carpetas, unidades y programas$(if ($author) { " (autor: $author)" })."
        if (-not $prev) { $desc += (U ' Sin captura: pulsa «Ver ejemplos».') }
        $fi = Get-ZKFamilyInfo $display
        $ent = New-Entry $display $display $desc $prev $approx ([ordered]@{ type = 'windhawk'; mod = 'icon-resource-redirect'; modName = $mod.Name; settings = [ordered]@{ iconTheme = $o.Key } })
        $ent['family'] = $fi.Family; $ent['variant'] = $fi.Variant
        $items += $ent
    }
    Write-Host "  $($items.Count - 1) temas, $(@($items | Where-Object { $_.preview }).Count) con captura (algunas aproximadas)"
    $items
}

function Build-CursorModCatalog {
    Write-Host 'Catalogo de cursores (mouse-cursor-themes)...' -ForegroundColor Cyan
    $mod = Get-ModOptions -ModId 'mouse-cursor-themes' -SettingKey 'theme'
    foreach ($o in $mod.Options) {
        if (-not $o.Key -or $o.Key -eq 'custom') { continue }
        $lp = if (Test-Path (Join-Path $PSScriptRoot "previews\cursors\wh-$($o.Key).png")) { "previews/cursors/wh-$($o.Key).png" } else { $null }
        $fi = Get-ZKFamilyInfo $o.Label
        if ($lp) {
            $ent = New-Entry "wh-$($o.Key)" "$($o.Label) (dibujado)" 'Cursor vectorial dibujado por el mod Mouse Cursor Themes. Vista recreada con sus colores, contorno y brillo.' $lp $false ([ordered]@{ type = 'windhawk'; mod = 'mouse-cursor-themes'; modName = $mod.Name; settings = [ordered]@{ theme = $o.Key } }) 'https://windhawk.net/mods/mouse-cursor-themes'
            $ent['family'] = $fi.Family; $ent['variant'] = $fi.Variant
            $ent; continue
        }
        $ent = New-Entry "wh-$($o.Key)" "$($o.Label) (dibujado)" (U 'Cursor vectorial dibujado por el mod Mouse Cursor Themes, con brillo configurable. Sin captura: es una forma generada, nítida a cualquier tamaño.') $null $false ([ordered]@{ type = 'windhawk'; mod = 'mouse-cursor-themes'; modName = $mod.Name; settings = [ordered]@{ theme = $o.Key } }) 'https://windhawk.net/mods/mouse-cursor-themes'
        $ent['family'] = $fi.Family; $ent['variant'] = $fi.Variant
        $ent
    }
}

function Build-WallpaperCatalog {
    <# Fondos de colecciones publicas de GitHub. Miniatura via wsrv.nl (redimensiona al vuelo, sin cuenta). #>
    Write-Host 'Catalogo de fondos...' -ForegroundColor Cyan
    $thumb = { param($raw, $w) 'https://wsrv.nl/?url=' + [uri]::EscapeDataString(($raw -replace '^https://', '')) + "&w=$w&h=$([int]($w * 9 / 16))&fit=cover&output=jpg&q=80" }
    $add = {
        param($repo, $branch, $path, $size, $cat, $name)
        $raw = "https://raw.githubusercontent.com/$repo/$branch/" + (Get-EscapedPath $path)
        [ordered]@{ id = "$repo/$path"; name = $name; category = $cat; description = "$cat - github.com/$repo"
            preview = (& $thumb $raw 400); previewLarge = (& $thumb $raw 1280); reference = "https://github.com/$repo/blob/$branch/" + (Get-EscapedPath $path)
            apply = [ordered]@{ type = 'wallpaper'; url = $raw; size = $size; name = $name } }
    }
    $items = @()
    # Tokyo Night oficiales (ligeros, a 2560x1440)
    foreach ($t in (Get-TreeItems 'tokyo-night/wallpapers') | Where-Object { $_.path -match '^(night|storm)/(abstract|minimal|os/(windows|penguin|arch_00)).*2560x1440\.png$' }) {
        $parts = $t.path -split '/'
        $items += & $add 'tokyo-night/wallpapers' 'main' $t.path $t.size 'Tokyo Night' (ConvertTo-Title ("$($parts[0]) " + ($parts[-1] -replace '_2560x1440\.png$', '')))
    }
    # dharmx/walls, por categorias
    $cats = [ordered]@{ outrun = 'Synthwave / Outrun'; digital = 'Arte digital'; abstract = 'Abstracto'; minimal = 'Minimalista'; nature = 'Naturaleza'
        mountain = (U 'Montañas'); cold = (U 'Frío'); calm = 'Calma'; fogsmoke = 'Niebla'; aerial = (U 'Vistas aéreas'); architecture = 'Arquitectura'
        monochrome = 'Blanco y negro'; anime = 'Anime'; manga = 'Manga'; retro = 'Retro'; pixel = 'Pixel art'; apocalypse = (U 'Postapocalíptico')
        stalenhag = (U 'Simon Stålenhag'); painting = 'Pintura'; flowers = 'Flores'; cherry = 'Cerezos'; 'm-26.jp' = (U 'Japón'); chillop = 'Lo-fi'
        dreamcore = 'Dreamcore'; nord = (U 'Nórdico (Nord)'); gruvbox = (U 'Cálido (Gruvbox)'); solarized = 'Solarized'; poly = 'Low poly'; evangelion = 'Evangelion' }
    $walls = Get-TreeItems 'dharmx/walls' | Where-Object { $_.path -match '\.(png|jpe?g)$' -and $_.size -lt 15MB }
    foreach ($c in $cats.Keys) {
        $sel = @($walls | Where-Object { $_.path -like "$c/*" } | Sort-Object path | Select-Object -First 24)
        foreach ($t in $sel) {
            $n = ConvertTo-Title ([IO.Path]::GetFileNameWithoutExtension($t.path) -replace '^(a|an|the)_', '')
            $items += & $add 'dharmx/walls' 'main' $t.path $t.size $cats[$c] $n
        }
    }
    # Catppuccin Mocha
    foreach ($t in (Get-TreeItems 'orangci/walls-catppuccin-mocha' 'master') | Where-Object { $_.path -match '^[^/]+\.(png|jpe?g)$' -and $_.size -lt 15MB } | Select-Object -First 30) {
        $items += & $add 'orangci/walls-catppuccin-mocha' 'master' $t.path $t.size 'Catppuccin' (ConvertTo-Title ([IO.Path]::GetFileNameWithoutExtension($t.path) -replace '-', ' '))
    }
    Write-Host "  $($items.Count) fondos en $(@($items | ForEach-Object { $_.category } | Select-Object -Unique).Count) categorias"
    $items
}

function ConvertTo-HslFromRgb([int]$R, [int]$G, [int]$B) {
    $rf = $R / 255.0; $gf = $G / 255.0; $bf = $B / 255.0
    $max = [Math]::Max($rf, [Math]::Max($gf, $bf))
    $min = [Math]::Min($rf, [Math]::Min($gf, $bf))
    $d = $max - $min
    $l = ($max + $min) / 2.0
    $h = 0.0; $s = 0.0
    if ($d -gt 0.0001) {
        $s = if ($l -gt 0.5) { $d / (2.0 - $max - $min) } else { $d / ($max + $min) }
        if ($max -eq $rf)     { $h = (($gf - $bf) / $d) + $(if ($gf -lt $bf) { 6.0 } else { 0.0 }) }
        elseif ($max -eq $gf) { $h = (($bf - $rf) / $d) + 2.0 }
        else                  { $h = (($rf - $gf) / $d) + 4.0 }
        $h = $h * 60.0
    }
    [ordered]@{
        hex = ('#{0:X2}{1:X2}{2:X2}' -f $R, $G, $B)
        h   = [int][Math]::Round($h) % 360
        s   = [int][Math]::Round($s * 100)
        l   = [int][Math]::Round($l * 100)
    }
}

function Get-ImageTopColors([string]$Path, [int]$Count = 3) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return @() }
    $bmp = $null; $small = $null; $g = $null
    try {
        $bmp = New-Object System.Drawing.Bitmap($Path)
        $w = [Math]::Min(32, [Math]::Max(8, $bmp.Width))
        $h = [Math]::Min(32, [Math]::Max(8, $bmp.Height))
        $small = New-Object System.Drawing.Bitmap($w, $h)
        $g = [System.Drawing.Graphics]::FromImage($small)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::Low
        $g.DrawImage($bmp, 0, 0, $w, $h)

        # Cuantizacion en cubos de 24 niveles por canal para extraer colores dominantes reales
        $buckets = @{}
        for ($y = 0; $y -lt $h; $y++) {
            for ($x = 0; $x -lt $w; $x++) {
                $px = $small.GetPixel($x, $y)
                if ($px.A -lt 64) { continue }
                $qr = [int]([Math]::Floor($px.R / 24.0) * 24 + 12)
                $qg = [int]([Math]::Floor($px.G / 24.0) * 24 + 12)
                $qb = [int]([Math]::Floor($px.B / 24.0) * 24 + 12)
                if ($qr -gt 255) { $qr = 255 }; if ($qg -gt 255) { $qg = 255 }; if ($qb -gt 255) { $qb = 255 }
                $key = ($qr -shl 16) -bor ($qg -shl 8) -bor $qb
                if (-not $buckets.ContainsKey($key)) {
                    $buckets[$key] = @{ C = 0; R = 0L; G = 0L; B = 0L }
                }
                $b = $buckets[$key]
                $b.C++; $b.R += $px.R; $b.G += $px.G; $b.B += $px.B
            }
        }
        $top = $buckets.Values | Sort-Object { $_.C } -Descending | Select-Object -First ($Count * 3)
        $picked = New-Object System.Collections.Generic.List[object]
        foreach ($b in $top) {
            if ($picked.Count -ge $Count) { break }
            $ar = [int][Math]::Round($b.R / [double]$b.C)
            $ag = [int][Math]::Round($b.G / [double]$b.C)
            $ab = [int][Math]::Round($b.B / [double]$b.C)
            $tooClose = $false
            foreach ($ex in $picked) {
                $er = [Convert]::ToInt32($ex.hex.Substring(1, 2), 16)
                $eg = [Convert]::ToInt32($ex.hex.Substring(3, 2), 16)
                $eb = [Convert]::ToInt32($ex.hex.Substring(5, 2), 16)
                if (([Math]::Abs($ar - $er) + [Math]::Abs($ag - $eg) + [Math]::Abs($ab - $eb)) -lt 55) { $tooClose = $true; break }
            }
            if (-not $tooClose) { $picked.Add((ConvertTo-HslFromRgb $ar $ag $ab)) }
        }
        return ,$picked.ToArray()
    } catch {
        return @()
    } finally {
        if ($g) { $g.Dispose() }
        if ($small) { $small.Dispose() }
        if ($bmp) { $bmp.Dispose() }
    }
}

function Build-SearchIndex {
    <# Genera catalog\generated\search-index.json con 3 colores dominantes (Hex/HSL) de cache\thumbs y metadatos de estilos. #>
    param([string]$OutDir)
    Write-Host 'Construyendo indice cromatico local (search-index.json)...' -ForegroundColor Cyan
    Add-Type -AssemblyName System.Drawing

    $root = Split-Path $PSScriptRoot -Parent
    $thumbDir = Join-Path $root 'cache\thumbs'
    $sha1 = [Security.Cryptography.SHA1]::Create()
    $thumbOf = {
        param([string]$url)
        if (-not $url) { return $null }
        if ($url -match '^https?://') {
            $hash = ([BitConverter]::ToString($sha1.ComputeHash([Text.Encoding]::UTF8.GetBytes($url))) -replace '-', '').Substring(0, 20)
            $p = Join-Path $thumbDir "$hash.img"
            if (Test-Path -LiteralPath $p) { return $p }
            return $null
        }
        $lp = Join-Path $PSScriptRoot $url
        if (Test-Path -LiteralPath $lp) { return $lp }
        return $null
    }

    $inferMeta = {
        param([string]$text, $colors, [string]$explicitMode = '')
        $t = $text.ToLowerInvariant()
        $polarity = 'any'
        if ($explicitMode -eq 'light' -or $t -match '\b(light|claro|latte|dawn|white|blanco|snow|day)\b') { $polarity = 'light' }
        elseif ($explicitMode -eq 'dark' -or $t -match '\b(dark|oscuro|night|mocha|black|negro|midnight|noir|shadow|blood|matrix|cyber|neon|xdark|obsidian)\b') { $polarity = 'dark' }
        elseif ($colors -and @($colors).Count -gt 0) {
            $lVals = @($colors | ForEach-Object { $_['l'] } | Where-Object { $null -ne $_ })
            $avgL = if ($lVals.Count -gt 0) { ($lVals | Measure-Object -Average).Average } else { 40 }
            $polarity = if ($avgL -ge 62) { 'light' } else { 'dark' }
        }

        $finish = 'any'
        if ($t -match 'glass|translucent|transparent|acrylic|cristal|blur|frosty|lucent|liquid|aero|fluid') { $finish = 'glass' }
        elseif ($t -match 'mica') { $finish = 'mica' }
        elseif ($t -match 'solid|matter|xdark|minimal|borderless|clean|flat') { $finish = 'solid' }

        $tags = New-Object System.Collections.Generic.List[string]
        foreach ($pair in @(
            @('neon', 'neon|neón|cyber|synth|outrun|glow|laser|matrix'),
            @('minimal', 'minimal|clean|slate|simple|modern|fluent|nord|geist'),
            @('nature', 'forest|bosque|nature|fern|leaf|mountain|montaña|sky|flower|cherry|everforest'),
            @('retro', 'retro|vintage|gruvbox|pixel|80|win7|aero|xp|3270|departure'),
            @('macos', 'mac|apple|tahoe|sonoma|dock|os26|cupertino'),
            @('anime', 'anime|manga|evangelion|japan|japon|japón|kanagawa|tokyo'),
            @('warm', 'warm|calido|cálido|sunset|amber|gold|orange|fire|gruvbox|blood|red'),
            @('cold', 'cold|frio|frío|ice|frost|nord|snow|blue|cyan|ocean')
        )) {
            if ($t -match $pair[1]) { $tags.Add($pair[0]) }
        }
        [ordered]@{ polarity = $polarity; finish = $finish; tags = @($tags | Select-Object -Unique) }
    }

    $sources = @(
        @{ Cat = 'palette';       File = (Join-Path $PSScriptRoot 'static\palettes.json') }
        @{ Cat = 'wallpaper';     File = (Join-Path $OutDir 'wallpapers.json') }
        @{ Cat = 'taskbar';       File = (Join-Path $OutDir 'taskbar.json') }
        @{ Cat = 'startmenu';     File = (Join-Path $OutDir 'startmenu.json') }
        @{ Cat = 'notifications'; File = (Join-Path $OutDir 'notifications.json') }
        @{ Cat = 'explorer';      File = (Join-Path $OutDir 'explorer.json') }
        @{ Cat = 'settingsapp';   File = (Join-Path $OutDir 'settings.json') }
        @{ Cat = 'icons';         File = (Join-Path $OutDir 'icons.json') }
        @{ Cat = 'cursors';       File = (Join-Path $PSScriptRoot 'static\cursors.json') }
        @{ Cat = 'cursors';       File = (Join-Path $OutDir 'cursorsmod.json') }
        @{ Cat = 'fonts';         File = (Join-Path $PSScriptRoot 'static\fonts.json') }
        @{ Cat = 'effects';       File = (Join-Path $PSScriptRoot 'static\effects.json') }
        @{ Cat = 'lockclock';     File = (Join-Path $PSScriptRoot 'static\lockclock.json') }
        @{ Cat = 'battery';       File = (Join-Path $PSScriptRoot 'static\battery.json') }
        @{ Cat = 'themes';        File = (Join-Path $PSScriptRoot 'static\themes.json') }
    )

    $entries = New-Object System.Collections.Generic.List[object]
    $withColors = 0
    foreach ($src in $sources) {
        if (-not (Test-Path $src.File)) { continue }
        $rawItems = Get-Content $src.File -Raw -Encoding UTF8 | ConvertFrom-Json
        $items = if ($rawItems -is [Array]) { $rawItems } else { @($rawItems) }
        foreach ($it in $items) {
            if (-not $it -or -not $it.id) { continue }
            $colors = @()
            $explicitMode = ''
            if ($src.Cat -eq 'palette' -and $it.apply -and $it.apply.palette) {
                $pl = $it.apply.palette
                $explicitMode = [string]$it.apply.mode
                foreach ($hex in @($pl.primary, $pl.secondary, $pl.base)) {
                    $hx = ([string]$hex).Trim().TrimStart('#')
                    if ($hx -match '^[0-9A-Fa-f]{6}$') {
                        $rr = [Convert]::ToInt32($hx.Substring(0,2), 16)
                        $gg = [Convert]::ToInt32($hx.Substring(2,2), 16)
                        $bb = [Convert]::ToInt32($hx.Substring(4,2), 16)
                        $colors += ConvertTo-HslFromRgb $rr $gg $bb
                    }
                }
            } else {
                $tp = & $thumbOf ([string]$it.preview)
                if ($tp) { $colors = @(Get-ImageTopColors -Path $tp -Count 3) }
            }
            if (@($colors).Count -gt 0) { $withColors++ }

            $blob = @($it.id, $it.name, $it.description, $it.category) -join ' '
            $meta = & $inferMeta $blob $colors $explicitMode

            $entries.Add([ordered]@{
                cat         = $src.Cat
                id          = [string]$it.id
                name        = [string]$it.name
                description = [string]$it.description
                category    = [string]$it.category
                preview     = $it.preview
                previewLarge = $it.previewLarge
                polarity    = $meta.polarity
                finish      = $meta.finish
                tags        = $meta.tags
                colors      = $colors
            })
        }
    }

    $indexObj = [ordered]@{
        generated = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        count     = $entries.Count
        withColors = $withColors
        items     = $entries.ToArray()
    }
    $idxPath = Join-Path $OutDir 'search-index.json'
    [IO.File]::WriteAllText($idxPath, (ConvertTo-Json $indexObj -Depth 8 -Compress), (New-Object Text.UTF8Encoding($false)))
    Write-Host "  Indice guardado: $($entries.Count) elementos ($withColors con colores dominantes) -> $idxPath" -ForegroundColor Green
    $sha1.Dispose()
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$utf8 = New-Object Text.UTF8Encoding($false)
if (-not $IndexOnly) {
    $out = [ordered]@{
        taskbar       = Build-StylerCatalog 'windows-11-taskbar-styler'             'windows-11-taskbar-styling-guide'             'la barra de tareas'
        startmenu     = Build-StylerCatalog 'windows-11-start-menu-styler'          'windows-11-start-menu-styling-guide'          (U 'el menú Inicio')
        explorer      = Build-StylerCatalog 'windows-11-file-explorer-styler'       'windows-11-file-explorer-styling-guide'       'el Explorador'
        notifications = Build-StylerCatalog 'windows-11-notification-center-styler' 'windows-11-notification-center-styling-guide' 'el centro de notificaciones y el calendario'
        settings      = Build-StylerCatalog 'windows-11-settings-styler'            'windows-11-settings-styling-guide'            (U 'la app Configuración')
        icons         = Build-IconCatalog
        cursorsmod    = @(Build-CursorModCatalog)
        wallpapers    = Build-WallpaperCatalog
    }
    foreach ($k in $out.Keys) {
        [IO.File]::WriteAllText((Join-Path $OutDir "$k.json"), (ConvertTo-Json @($out[$k]) -Depth 8), $utf8)
    }
    [IO.File]::WriteAllText((Join-Path $OutDir '_built.txt'), (Get-Date -Format 'yyyy-MM-dd HH:mm'), $utf8)
    Write-Host "Catalogos guardados en $OutDir" -ForegroundColor Green
}
Build-SearchIndex -OutDir $OutDir
