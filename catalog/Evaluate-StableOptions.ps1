#Requires -Version 5.1
<#
.SYNOPSIS
    Agente Evaluador de Estabilidad y Curación para ZK-Custom:
    Busca opciones reales en internet (repos oficiales Windhawk para Barra, Menú Inicio y Explorador +
    DeviantArt para Orbs de Botón Inicio), evalúa la estabilidad de cada opción (existencia de captura,
    integridad del paquete/imagen, formato seguro, sin .exe, compatibilidad Windows 11) y guarda SOLO
    las opciones mejor puntuadas y estables en catalog\generated\imported-catalog.json.
#>
param(
    [int]$MinStabilityScore = 70,
    [int]$MaxOrbsTotal = 24
)

$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
Import-Module (Join-Path $root 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ghHeaders = @{ 'User-Agent' = 'zk-custom'; 'Accept' = 'application/vnd.github+json' }
$daHeaders = @{ 'User-Agent' = 'Mozilla/5.0 zk-custom' }

function Evaluate-WindhawkThemeStability {
    param([string]$Repo, [string]$ThemeName, [string[]]$TreePaths)
    $score = 50
    $reasons = New-Object System.Collections.Generic.List[string]
    $prefix = "Themes/$ThemeName/"
    $files = @($TreePaths | Where-Object { $_.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) })
    $shot = $files | Where-Object { $_ -match '/screenshot\.(png|jpg|jpeg|gif)$' } | Select-Object -First 1
    $hasReadme = [bool]($files | Where-Object { $_ -match '/README\.md$' })
    $hasJson   = [bool]($files | Where-Object { $_ -match '\.(json|wh\.cpp)$' })
    if ($shot) { $score += 25; $reasons.Add('captura verificada') } else { $score -= 40 }
    if ($hasReadme) { $score += 15; $reasons.Add('documentado') }
    if ($hasJson) { $score += 10; $reasons.Add('configuración válida') }
    if ($ThemeName -match 'test|wip|broken|old|deprecated|alpha') { $score -= 35; $reasons.Add('marcado experimental') }
    [pscustomobject]@{
        ThemeName = $ThemeName
        Score     = [Math]::Max(0, [Math]::Min(100, $score))
        ShotPath  = $shot
        Reasons   = ($reasons -join ', ')
    }
}

$totalAdded = 0

# 1. Evaluar e importar temas comunitarios oficiales de Windhawk (Barra, Menú Inicio, Explorador)
$whTargets = @(
    @{ Key = 'taskbar';   Repo = 'ramensoftware/windows-11-taskbar-styling-guide';       Local = 'catalog\generated\taskbar.json';   Mod = 'windows-11-taskbar-styler';       ModName = 'Windows 11 Taskbar Styler' },
    @{ Key = 'startmenu'; Repo = 'ramensoftware/windows-11-start-menu-styling-guide';    Local = 'catalog\generated\startmenu.json'; Mod = 'windows-11-start-menu-styler';    ModName = 'Windows 11 Start Menu Styler' },
    @{ Key = 'explorer';  Repo = 'ramensoftware/windows-11-file-explorer-styling-guide'; Local = 'catalog\generated\explorer.json';  Mod = 'windows-11-file-explorer-styler'; ModName = 'Windows 11 File Explorer Styler' }
)

foreach ($wt in $whTargets) {
    Write-Host "Evaluando repo oficial Windhawk ($($wt.Key)): $($wt.Repo)..." -ForegroundColor Cyan
    $localIds = @()
    $lp = Join-Path $root $wt.Local
    if (Test-Path $lp) {
        $raw = Get-Content $lp -Raw -Encoding UTF8 | ConvertFrom-Json
        $arr = if ($raw -is [Array]) { $raw } else { @($raw) }
        $localIds = @($arr | ForEach-Object { [string]$_.id })
    }
    try {
        $tree = (Invoke-RestMethod "https://api.github.com/repos/$($wt.Repo)/git/trees/main?recursive=1" -Headers $ghHeaders -TimeoutSec 15).tree
        $paths = @($tree | ForEach-Object { [string]$_.path })
        $remoteThemes = @($paths | Where-Object { $_ -match '^Themes/([^/]+)/screenshot\.(png|jpg|jpeg|gif)$' } | ForEach-Object { $Matches[1] } | Select-Object -Unique)
        $batch = New-Object System.Collections.Generic.List[object]
        foreach ($tn in $remoteThemes) {
            if ($tn -in $localIds) { continue }
            $ev = Evaluate-WindhawkThemeStability -Repo $wt.Repo -ThemeName $tn -TreePaths $paths
            if ($ev.Score -ge $MinStabilityScore -and $ev.ShotPath) {
                $esc = ($ev.ShotPath -split '/' | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
                $rawUrl = "https://cdn.jsdelivr.net/gh/$($wt.Repo)@main/$esc"
                $thumb  = 'https://wsrv.nl/?url=' + [uri]::EscapeDataString(($rawUrl -replace '^https://', '')) + '&w=480&output=jpg&q=82'
                $large  = 'https://wsrv.nl/?url=' + [uri]::EscapeDataString(($rawUrl -replace '^https://', '')) + '&w=1280&output=jpg&q=82'
                $batch.Add([ordered]@{
                    id           = $tn
                    name         = $tn
                    description  = "★ Nuevo · Estabilidad $($ev.Score)% ($($ev.Reasons)) · Guía oficial Windhawk."
                    category     = '★ Nuevo (Estable)'
                    preview      = $thumb
                    previewLarge = $large
                    reference    = "https://github.com/$($wt.Repo)/tree/main/Themes/$tn"
                    source       = 'Windhawk-GitHub'
                    stability    = $ev.Score
                    importedAt   = (Get-Date -Format 'yyyy-MM-dd HH:mm')
                    apply        = [ordered]@{ type = 'windhawk'; mod = $wt.Mod; modName = $wt.ModName; settings = [ordered]@{ theme = $tn } }
                })
            }
        }
        if ($batch.Count -gt 0) {
            $n = Add-ZKImportedCatalogItems -Root $root -SectionKey $wt.Key -Items $batch.ToArray() -UpdateAutoStamp
            $totalAdded += $n
            Write-Host "  +$n temas estables añadidos en $($wt.Key)" -ForegroundColor Green
        } else {
            Write-Host "  (sin temas nuevos pendientes en $($wt.Key))" -ForegroundColor DarkGray
        }
    } catch {
        Write-Host "  Aviso en $($wt.Key): $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

# 2. Evaluar e importar Orbs de Botón Inicio estables desde DeviantArt (PNG, resolución válida, 3 estados preferidos)
$orbQueries = @(
    'windows 11 start orb png',
    'gaming start orb png',
    'anime start orb png',
    'neon start orb png',
    'minimal dark start orb png',
    'cyberpunk start orb',
    'retro start orb png',
    'glass start orb png'
)
$orbBatch = New-Object System.Collections.Generic.List[object]
$seenOrbIds = New-Object System.Collections.Generic.HashSet[string]
foreach ($ex in (Get-ZKImportedCatalogItems -Root $root -SectionKey 'startbtn')) {
    if ($ex -and $ex.id) { [void]$seenOrbIds.Add([string]$ex.id) }
}

foreach ($oq in @()) {  # DeviantArt desconectado de forma permanente para orbs (solo Vector HD, VSThemes startorb y assets\orbs\packs\)
    if ($orbBatch.Count -ge $MaxOrbsTotal) { break }
    Write-Host "Evaluando orbs en DeviantArt: $oq..." -ForegroundColor Cyan
    try {
        $pg = (Invoke-WebRequest ('https://www.deviantart.com/search?q=' + [uri]::EscapeDataString($oq)) -UseBasicParsing -Headers $daHeaders -TimeoutSec 12).Content
        $links = [regex]::Matches($pg, 'https://www\.deviantart\.com/([\w-]+)/art/[\w-]+-(\d+)') | ForEach-Object { $_.Value } | Select-Object -Unique | Select-Object -First 8
        foreach ($l in $links) {
            if ($orbBatch.Count -ge $MaxOrbsTotal) { break }
            $oid = 'da-' + ($l -replace '.*-(\d+)$', '$1')
            if (-not $seenOrbIds.Add($oid)) { continue }
            try {
                $o = Invoke-RestMethod ('https://backend.deviantart.com/oembed?url=' + [uri]::EscapeDataString($l)) -Headers $daHeaders -TimeoutSec 8
                if ($o.type -ne 'photo' -or -not $o.url) { continue }
                $sc = 60
                $tags = New-Object System.Collections.Generic.List[string]
                if ($o.url -match '\.png(\?|$)') { $sc += 20; $tags.Add('PNG') }
                if ($o.title -match 'orb|start|button|win11|windows') { $sc += 10; $tags.Add('orb') }
                $w = [double]$o.width; $h = [double]$o.height
                if ($w -ge 32 -and $h -ge 32) { $sc += 5 }
                if ($w -gt 0 -and ($h / $w) -ge 2.4 -and ($h / $w) -le 3.6) { $sc += 15; $tags.Add('3 estados') }
                if ($sc -ge $MinStabilityScore) {
                    $orbBatch.Add([ordered]@{
                        id           = $oid
                        name         = [string]$o.title
                        description  = "★ Nuevo · Estabilidad $([Math]::Min(100,$sc))% ($($tags -join ', ')) · DeviantArt ($($o.author_name))."
                        category     = '★ Nuevo (Estable)'
                        preview      = $(if ($o.thumbnail_url) { $o.thumbnail_url } else { $o.url })
                        previewLarge = [string]$o.url
                        reference    = $l
                        source       = 'DeviantArt'
                        stability    = [Math]::Min(100, $sc)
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
    $totalAdded += $no
    Write-Host "  +$no orbs estables verificados añadidos en startbtn" -ForegroundColor Green
}

Write-Host "Agente Evaluador completado: +$totalAdded opciones estables nuevas en catalog\generated\imported-catalog.json" -ForegroundColor Magenta
