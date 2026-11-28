#Requires -Version 5.1
<#
.SYNOPSIS
    Importa temas REALES hechos por artistas/comunidad desde PRs abiertos de los repos oficiales de Windhawk
    (con su screenshot real y su configuración XAML/JSON real), además de Orbs artísticos reales de DeviantArt
    y renders PNG reales para el Menú Inicio. Cero contenido genérico o autogenerado.
#>
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
Import-Module (Join-Path $root 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ghH = @{ 'User-Agent' = 'zk-custom'; 'Accept' = 'application/vnd.github+json' }
$daH = @{ 'User-Agent' = 'Mozilla/5.0 zk-custom' }

$total = 0

# 1. Extraer temas REALES de PRs abiertos en los repos oficiales de Windhawk (con captura real + XAML real)
$prTargets = @(
    @{ Key = 'taskbar';       Repo = 'ramensoftware/windows-11-taskbar-styling-guide';             Mod = 'windows-11-taskbar-styler';             ModName = 'Windows 11 Taskbar Styler';             PRs = @(731, 730, 729, 581, 473, 275, 227) },
    @{ Key = 'startmenu';     Repo = 'ramensoftware/windows-11-start-menu-styling-guide';          Mod = 'windows-11-start-menu-styler';          ModName = 'Windows 11 Start Menu Styler';          PRs = @(484) },
    @{ Key = 'notifications'; Repo = 'ramensoftware/windows-11-notification-center-styling-guide'; Mod = 'windows-11-notification-center-styler'; ModName = 'Windows 11 Notification Center Styler'; PRs = @(150, 146, 111, 82) }
)

foreach ($pt in $prTargets) {
    $batch = New-Object System.Collections.Generic.List[object]
    foreach ($prNum in $pt.PRs) {
        try {
            $pr = Invoke-RestMethod "https://api.github.com/repos/$($pt.Repo)/pulls/$prNum" -Headers $ghH -TimeoutSec 12
            $files = Invoke-RestMethod "https://api.github.com/repos/$($pt.Repo)/pulls/$prNum/files?per_page=30" -Headers $ghH -TimeoutSec 12
            if ($files -and -not ($files -is [Array])) { $files = @($files) }
            $shot = $files | Where-Object { $_.filename -match '\.(png|jpg|jpeg|gif)$' } | Select-Object -First 1
            $readme = $files | Where-Object { $_.filename -match 'README\.md$' } | Select-Object -First 1
            $jsonFile = $files | Where-Object { $_.filename -match '\.json$' } | Select-Object -First 1
            if (-not $shot -or -not $shot.raw_url) { continue }
            $themeFolder = if ($shot.filename -match 'Themes/([^/]+)/') { $Matches[1] } else { ($pr.title -replace '^(Add|Added|Update)\s+(theme\s+)?', '').Trim(' "') }
            $settings = $null
            if ($jsonFile -and $jsonFile.raw_url) {
                try {
                    $jTxt = (Invoke-WebRequest $jsonFile.raw_url -UseBasicParsing -Headers $ghH -TimeoutSec 10).Content
                    $jObj = $jTxt | ConvertFrom-Json
                    if ($jObj) {
                        $settings = [ordered]@{ theme = '' }
                        foreach ($p in $jObj.PSObject.Properties) { $settings[$p.Name] = $p.Value }
                    }
                } catch { $settings = $null }
            }
            if (-not $settings -and $readme -and $readme.raw_url) {
                try {
                    $md = (Invoke-WebRequest $readme.raw_url -UseBasicParsing -Headers $ghH -TimeoutSec 10).Content
                    if ($md -and $md -match '(?s)```json\s*(\{.*?\})\s*```') {
                        $jObj = $Matches[1] | ConvertFrom-Json
                        if ($jObj) {
                            $settings = [ordered]@{ theme = '' }
                            foreach ($p in $jObj.PSObject.Properties) { $settings[$p.Name] = $p.Value }
                        }
                    }
                } catch { $settings = $null }
            }
            if (-not $settings -or $settings.Count -lt 2) { continue }
            $shotRaw = [string]$shot.raw_url
            $thumb = 'https://wsrv.nl/?url=' + [uri]::EscapeDataString(($shotRaw -replace '^https://', '')) + '&w=480&output=jpg&q=84'
            $large = 'https://wsrv.nl/?url=' + [uri]::EscapeDataString(($shotRaw -replace '^https://', '')) + '&w=1280&output=jpg&q=85'
            $author = if ($pr.user -and $pr.user.login) { $pr.user.login } else { 'comunidad' }
            $batch.Add([ordered]@{
                id           = "wh-pr-$($pt.Key)-$prNum"
                name         = "$themeFolder"
                description  = "★ Comunidad Windhawk (autor: $author · PR #$prNum)."
                category     = '★ Comunidad (PR)'
                preview      = $thumb
                previewLarge = $large
                reference    = [string]$pr.html_url
                source       = 'Windhawk-PR'
                importedAt   = (Get-Date -Format 'yyyy-MM-dd HH:mm')
                apply        = [ordered]@{ type = 'windhawk'; mod = $pt.Mod; modName = $pt.ModName; settings = $settings }
            })
            Write-Host "  [OK] $($pt.Key): $themeFolder (PR #$prNum por $author, $($settings.Count) reglas XAML reales)" -ForegroundColor Green
        } catch {
            Write-Host "  [skip] $($pt.Key) PR #$prNum : $($_.Exception.Message)" -ForegroundColor DarkGray
        }
    }
    if ($batch.Count -gt 0) {
        $n = Add-ZKImportedCatalogItems -Root $root -SectionKey $pt.Key -Items $batch.ToArray() -UpdateAutoStamp
        $total += $n
    }
}

# 2. Más Orbs artísticos REALES hechos por artistas en DeviantArt (100% diseños únicos)
$orbQueries = @('windows 7 start orb', 'windows vista start orb', 'anime start button orb', 'valorant start orb', 'rgb gaming start orb', 'macos apple start orb', 'linux arch start orb', 'retro pixel start orb')
$seenOrbs = New-Object System.Collections.Generic.HashSet[string]
foreach ($ex in (Get-ZKImportedCatalogItems -Root $root -SectionKey 'startbtn')) { if ($ex.id) { [void]$seenOrbs.Add([string]$ex.id) } }
$orbBatch = New-Object System.Collections.Generic.List[object]
foreach ($oq in @()) {  # DeviantArt desconectado de forma permanente para orbs (solo Vector HD, VSThemes startorb y assets\orbs\packs\)
    if ($orbBatch.Count -ge 18) { break }
    try {
        $pg = (Invoke-WebRequest ('https://www.deviantart.com/search?q=' + [uri]::EscapeDataString($oq)) -UseBasicParsing -Headers $daH -TimeoutSec 10).Content
        $links = [regex]::Matches($pg, 'https://www\.deviantart\.com/([\w-]+)/art/[\w-]+-(\d+)') | ForEach-Object { $_.Value } | Select-Object -Unique | Select-Object -First 6
        foreach ($l in $links) {
            if ($orbBatch.Count -ge 18) { break }
            $oid = 'da-' + ($l -replace '.*-(\d+)$', '$1')
            if (-not $seenOrbs.Add($oid)) { continue }
            try {
                $o = Invoke-RestMethod ('https://backend.deviantart.com/oembed?url=' + [uri]::EscapeDataString($l)) -Headers $daH -TimeoutSec 8
                if ($o.type -eq 'photo' -and $o.url) {
                    $orbBatch.Add([ordered]@{
                        id           = $oid
                        name         = [string]$o.title
                        description  = "★ Orb artístico · DeviantArt ($($o.author_name))."
                        category     = '★ Orbs Artísticos'
                        preview      = $(if ($o.thumbnail_url) { $o.thumbnail_url } else { $o.url })
                        previewLarge = [string]$o.url
                        reference    = $l
                        source       = 'DeviantArt'
                        importedAt   = (Get-Date -Format 'yyyy-MM-dd HH:mm')
                        apply        = [ordered]@{ type = 'orb-da'; url = [string]$o.url; title = [string]$o.title }
                    })
                }
            } catch { }
        }
    } catch { }
}
if ($orbBatch.Count -gt 0) {
    $no = Add-ZKImportedCatalogItems -Root $root -SectionKey 'startbtn' -Items $orbBatch.ToArray() -UpdateAutoStamp
    $total += $no
    Write-Host "  +$no orbs artísticos reales añadidos en startbtn" -ForegroundColor Green
}

Write-Host "Total real importado desde comunidad/artistas: +$total" -ForegroundColor Magenta
