#Requires -Version 5.1
<#
.SYNOPSIS
    Ejecuta los agentes inteligentes de catálogo para enriquecer catalog\generated\imported-catalog.json
    con opciones NUEVAS, reales y 100% instalables en TODOS los menús principales:
    - Fondos de pantalla 4K/HD (Wallhaven)
    - Orbs / Botón Inicio (DeviantArt)
    - Cursores Windows .zip + .inf verificados (GitHub)
    - Fuentes Nerd Fonts verificadas (ryanoasis/nerd-fonts)
    - Estilos comunitarios Windhawk (Barra, Menú Inicio, Notificaciones, Explorador)
#>
param(
    [string[]]$Queries = @(
        'valorant',
        'anime dark neon',
        'cyberpunk city',
        'minimal dark',
        'synthwave outrun',
        'sakura night',
        'gaming hud'
    ),
    [int]$MaxPerQuery = 6,
    [switch]$OfflineOnly
)

$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
Import-Module (Join-Path $root 'modules\SearchAgents.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $root 'modules\CatalogExpanderAgent.psm1') -Force -DisableNameChecking

$total = 0

# 1. Cursores Windows reales verificados en GitHub (todos con .zip + install.inf, jamás .exe)
$curatedCursors = @(
    [ordered]@{
        id = 'google-dot-red'; name = 'GoogleDot Red'; description = '★ Nuevo · Puntero rojo táctico estilo Material/Gaming (GitHub).'; category = '★ Nuevo'
        preview = 'previews/cursors/google-dot-black.png'; previewLarge = 'previews/cursors/google-dot-black.png'; reference = 'https://github.com/ful1e5/Google_Cursor'; source = 'GitHub'
        apply = [ordered]@{ type = 'cursor-pack'; source = 'github'; repo = 'ful1e5/Google_Cursor'; asset = '^GoogleDot-Red-Windows\.zip$'; variant = 'Regular' }
    },
    [ordered]@{
        id = 'google-dot-white'; name = 'GoogleDot White'; description = '★ Nuevo · Puntero blanco minimalista de alta visibilidad (GitHub).'; category = '★ Nuevo'
        preview = 'previews/cursors/google-dot-blue.png'; previewLarge = 'previews/cursors/google-dot-blue.png'; reference = 'https://github.com/ful1e5/Google_Cursor'; source = 'GitHub'
        apply = [ordered]@{ type = 'cursor-pack'; source = 'github'; repo = 'ful1e5/Google_Cursor'; asset = '^GoogleDot-White-Windows\.zip$'; variant = 'Regular' }
    },
    [ordered]@{
        id = 'fuchsia-amber'; name = 'Fuchsia Amber'; description = '★ Nuevo · Puntero neón ámbar/dorado ideal para temas Gaming y HUD (GitHub).'; category = '★ Nuevo'
        preview = 'previews/cursors/fuchsia-red.png'; previewLarge = 'previews/cursors/fuchsia-red.png'; reference = 'https://github.com/ful1e5/fuchsia-cursor'; source = 'GitHub'
        apply = [ordered]@{ type = 'cursor-pack'; source = 'github'; repo = 'ful1e5/fuchsia-cursor'; asset = '^Fuchsia-Amber-Windows\.zip$'; variant = 'Regular' }
    },
    [ordered]@{
        id = 'nordzy-dark'; name = 'Nordzy Dark'; description = '★ Nuevo · Cursores oscuros afilados inspirados en Nord (GitHub).'; category = '★ Nuevo'
        preview = 'previews/cursors/capitaine-nord.png'; previewLarge = 'previews/cursors/capitaine-nord.png'; reference = 'https://github.com/alvatip/Nordzy-cursors'; source = 'GitHub'
        apply = [ordered]@{ type = 'cursor-pack'; source = 'github'; repo = 'alvatip/Nordzy-cursors'; asset = '^Nordzy-cursors_windows\.zip$' }
    },
    [ordered]@{
        id = 'nordzy-white'; name = 'Nordzy White'; description = '★ Nuevo · Cursores blancos nítidos estilo Nord (GitHub).'; category = '★ Nuevo'
        preview = 'previews/cursors/capitaine-nord-white.png'; previewLarge = 'previews/cursors/capitaine-nord-white.png'; reference = 'https://github.com/alvatip/Nordzy-cursors'; source = 'GitHub'
        apply = [ordered]@{ type = 'cursor-pack'; source = 'github'; repo = 'alvatip/Nordzy-cursors'; asset = '^Nordzy-cursors-white_windows\.zip$' }
    },
    [ordered]@{
        id = 'bibata-modern-ice-right'; name = 'Bibata Modern Ice (Zurdo)'; description = '★ Nuevo · Bibata blanco orientado a la derecha para zurdos (GitHub).'; category = '★ Nuevo'
        preview = 'previews/cursors/bibata-modern-ice.png'; previewLarge = 'previews/cursors/bibata-modern-ice.png'; reference = 'https://github.com/ful1e5/Bibata_Cursor'; source = 'GitHub'
        apply = [ordered]@{ type = 'cursor-pack'; source = 'github'; repo = 'ful1e5/Bibata_Cursor'; asset = '^Bibata-Modern-Ice-Right-Windows\.zip$'; variant = 'Regular' }
    },
    [ordered]@{
        id = 'bibata-modern-classic-right'; name = 'Bibata Modern Classic (Zurdo)'; description = '★ Nuevo · Bibata negro orientado a la derecha para zurdos (GitHub).'; category = '★ Nuevo'
        preview = 'previews/cursors/bibata-modern-classic.png'; previewLarge = 'previews/cursors/bibata-modern-classic.png'; reference = 'https://github.com/ful1e5/Bibata_Cursor'; source = 'GitHub'
        apply = [ordered]@{ type = 'cursor-pack'; source = 'github'; repo = 'ful1e5/Bibata_Cursor'; asset = '^Bibata-Modern-Classic-Right-Windows\.zip$'; variant = 'Regular' }
    },
    [ordered]@{
        id = 'bibata-modern-amber-right'; name = 'Bibata Modern Amber (Zurdo)'; description = '★ Nuevo · Bibata ámbar orientado a la derecha para zurdos (GitHub).'; category = '★ Nuevo'
        preview = 'previews/cursors/bibata-modern-amber.png'; previewLarge = 'previews/cursors/bibata-modern-amber.png'; reference = 'https://github.com/ful1e5/Bibata_Cursor'; source = 'GitHub'
        apply = [ordered]@{ type = 'cursor-pack'; source = 'github'; repo = 'ful1e5/Bibata_Cursor'; asset = '^Bibata-Modern-Amber-Right-Windows\.zip$'; variant = 'Regular' }
    }
)
$nc = Add-ZKImportedCatalogItems -Root $root -SectionKey 'cursors' -Items $curatedCursors
$total += $nc
if ($nc -gt 0) { Write-Host "  +$nc cursores verificados en cursors" -ForegroundColor Green }

# 2. Fuentes Nerd Fonts reales verificadas en ryanoasis/nerd-fonts
$curatedFonts = @(
    @('sharetech-mono-nf', 'ShareTech Mono (HUD)', 'Tipografía geométrica estilo HUD / Gaming / Sci-Fi con iconos Nerd Font.', 'ShureTechMono Nerd Font', '^ShareTechMono\.zip$', '^ShureTechMonoNerdFont-.*\.(ttf|otf)$'),
    @('iosevka-nf', 'Iosevka', 'Estilizada, condensada y muy nítida para pantallas compactas y terminales.', 'Iosevka Nerd Font', '^Iosevka\.zip$', '^IosevkaNerdFont-.*\.(ttf|otf)$'),
    @('monaspace-nf', 'Monaspace Neon', 'Tipografía moderna de GitHub con ligaduras y textura equilibrada.', 'MonaspiceNe Nerd Font', '^Monaspace\.zip$', '^MonaspiceNeNerdFont-.*\.(ttf|otf)$'),
    @('zed-mono-nf', 'Zed Mono', 'Moderna, limpia y de alto contraste (del editor Zed).', 'ZedMono Nerd Font', '^ZedMono\.zip$', '^ZedMonoNerdFont-.*\.(ttf|otf)$'),
    @('intel-one-mono-nf', 'Intel One Mono', 'Diseñada para máxima legibilidad y menor fatiga visual.', 'IntoneMono Nerd Font', '^IntelOneMono\.zip$', '^IntoneMonoNerdFont-.*\.(ttf|otf)$'),
    @('bigblue-term-nf', 'BigBlue Terminal (Retro)', 'Estilo monitor CRT retro / Synthwave con iconos Nerd Font.', 'BigBlueTerm437 Nerd Font', '^BigBlueTerminal\.zip$', '^BigBlueTerm.*NerdFont-.*\.(ttf|otf)$'),
    @('terminus-nf', 'Terminus (Pixel)', 'Clásica pixelada ultra nítida estilo consola hacker.', 'Terminess Nerd Font', '^Terminus\.zip$', '^TerminessNerdFont-.*\.(ttf|otf)$'),
    @('fantasque-nf', 'Fantasque Sans Mono', 'Creativa y con curvas suaves, ideal para setups Anime/Pastel.', 'FantasqueSansM Nerd Font', '^FantasqueSansMono\.zip$', '^FantasqueSansMNerdFont-.*\.(ttf|otf)$'),
    @('hermit-nf', 'Hermit', 'Compacta, técnica y precisa para código y barras de estado.', 'Hurmit Nerd Font', '^Hermit\.zip$', '^HurmitNerdFont-.*\.(ttf|otf)$'),
    @('recursive-nf', 'Recursive Mono', 'Geométrica y expresiva con excelente lectura en modo oscuro.', 'RecMonoLinear Nerd Font', '^Recursive\.zip$', '^RecMonoLinearNerdFont-.*\.(ttf|otf)$'),
    @('proggy-clean-nf', 'ProggyClean', 'Ultra compacta estilo pixel para ver mucho texto en poco espacio.', 'ProggyClean Nerd Font', '^ProggyClean\.zip$', '^ProggyCleanNerdFont-.*\.(ttf|otf)$'),
    @('go-mono-nf', 'Go Mono', 'Limpia y directa, diseñada por el equipo de Go.', 'GoMono Nerd Font', '^Go-Mono\.zip$', '^GoMonoNerdFont-.*\.(ttf|otf)$')
) | ForEach-Object {
    [ordered]@{
        id = $_[0]; name = $_[1]; description = "★ Nuevo · $($_[2])"; category = '★ Nuevo'
        preview = $null; reference = 'https://github.com/ryanoasis/nerd-fonts'; source = 'GitHub'
        apply = [ordered]@{ type = 'font'; family = $_[3]; source = 'github'; repo = 'ryanoasis/nerd-fonts'; asset = $_[4]; filter = $_[5] }
    }
}
$nf = Add-ZKImportedCatalogItems -Root $root -SectionKey 'fonts' -Items $curatedFonts
$total += $nf
if ($nf -gt 0) { Write-Host "  +$nf fuentes Nerd Font verificadas en fonts" -ForegroundColor Green }

# 3. Agentes en línea: Wallhaven (fondos 4K/HD), DeviantArt (Orbs) y GitHub Windhawk
if (-not $OfflineOnly) {
    $applicableTypes = @('wallpaper', 'orb-da', 'windhawk', 'windhawk-hud', 'cursor-pack', 'font')
    foreach ($q in $Queries) {
        Write-Host "Agentes curando contenido online para: $q..." -ForegroundColor Cyan
        $sr = Invoke-ZKSmartSearch -Query $q -Root $root -TimeoutMs 18000
        if (-not $sr -or -not $sr.Groups) { continue }
        $tag = ($q -split '\s+' | Select-Object -First 2) -join ' '
        $tag = '★ ' + $tag.Substring(0, 1).ToUpper() + $tag.Substring(1)
        foreach ($grp in $sr.Groups) {
            $sk = [string]$grp.Category
            if ($sk -notin 'wallpaper','taskbar','startmenu','startbtn','icons','cursors','fonts') { continue }
            $batch = New-Object System.Collections.Generic.List[object]
            foreach ($hit in (@($grp.Items) | Where-Object { $_.External -or $_.Source -eq 'Windhawk-GitHub' } | Select-Object -First $MaxPerQuery)) {
                $e = ConvertTo-ZKCatalogEntryFromSearch -Hit $hit -ThemeTag $tag
                if ($e -and $e.apply -and ($e.apply.type -in $applicableTypes)) { $batch.Add($e) }
            }
            if ($batch.Count -gt 0) {
                $n = Add-ZKImportedCatalogItems -Root $root -SectionKey $sk -Items $batch.ToArray() -UpdateAutoStamp
                $total += $n
                if ($n -gt 0) { Write-Host "  +$n en $sk ($tag)" -ForegroundColor Green }
            }
        }
    }

    # Lote dedicado de Orbs temáticos en DeviantArt (Anime, Gaming, Cyberpunk, Minimal)
    foreach ($oq in @()) {  # DeviantArt desconectado de forma permanente para orbs (solo Vector HD, VSThemes startorb y assets\orbs\packs\)
        Write-Host "Agente DeviantArt curando orbs para: $oq..." -ForegroundColor Cyan
        $srO = Invoke-ZKSmartSearch -Query $oq -Root $root -SectionScope 'startbtn' -TimeoutMs 15000
        if (-not $srO -or -not $srO.Groups) { continue }
        foreach ($grp in $srO.Groups) {
            if ($grp.Category -ne 'startbtn') { continue }
            $batch = New-Object System.Collections.Generic.List[object]
            foreach ($hit in (@($grp.Items) | Where-Object { $_.External } | Select-Object -First 4)) {
                $e = ConvertTo-ZKCatalogEntryFromSearch -Hit $hit -ThemeTag '★ Orb Nuevo'
                if ($e -and $e.apply -and $e.apply.type -eq 'orb-da') { $batch.Add($e) }
            }
            if ($batch.Count -gt 0) {
                $n = Add-ZKImportedCatalogItems -Root $root -SectionKey 'startbtn' -Items $batch.ToArray() -UpdateAutoStamp
                $total += $n
                if ($n -gt 0) { Write-Host "  +$n orbs nuevos en startbtn ($oq)" -ForegroundColor Green }
            }
        }
    }
}

Write-Host "Catálogo enriquecido: +$total nuevas opciones aplicables guardadas en catalog\generated\imported-catalog.json" -ForegroundColor Magenta
