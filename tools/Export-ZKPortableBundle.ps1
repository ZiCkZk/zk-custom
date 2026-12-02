#Requires -Version 5.1
<#
.SYNOPSIS
    Empaquetador portatil 100 % offline de ZK-Custom (P1).
    Copia los recursos activos de config.json hacia assets\bundle\, respalda los .wh.cpp activos + mods-lock.json
    en vendor\windhawk\, genera vendor\manifest.sha256.json y escribe config.portable.json sin URLs remotas ni rutas
    absolutas del usuario actual.
.EXAMPLE
    .\tools\Export-ZKPortableBundle.ps1
    .\tools\Export-ZKPortableBundle.ps1 -OutputRoot .\cache\selftest\portable-test
#>
param(
    [string]$Root = (Split-Path $PSScriptRoot -Parent),
    [string]$ConfigPath = '',
    [string]$OutputRoot = ''
)

$ErrorActionPreference = 'Stop'
if (-not $ConfigPath) { $ConfigPath = Join-Path $Root 'config.json' }
if (-not $OutputRoot) { $OutputRoot = $Root }
if (-not (Test-Path -LiteralPath $ConfigPath)) { throw "No existe la configuracion: $ConfigPath" }

Import-Module (Join-Path $Root 'modules\Core.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Windhawk.psm1') -Force -DisableNameChecking

$cfg = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
# Copia profunda via JSON para no mutar nunca config.json original
$port = ($cfg | ConvertTo-Json -Depth 14) | ConvertFrom-Json

$bundleRoot = Join-Path $OutputRoot 'assets\bundle'
$vendorWh   = Join-Path $OutputRoot 'vendor\windhawk'
$vendorSrc  = Join-Path $vendorWh 'ModsSource'
New-Item -ItemType Directory -Force -Path $bundleRoot, $vendorWh, $vendorSrc | Out-Null

$manifestFiles = New-Object System.Collections.Generic.List[object]
$seenManifest  = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)

function Add-BundleManifestFile([string]$AbsPath, [string]$BaseDir) {
    if (-not (Test-Path -LiteralPath $AbsPath -PathType Leaf)) { return }
    $rel = $AbsPath
    if ($AbsPath.StartsWith($BaseDir, [StringComparison]::OrdinalIgnoreCase)) {
        $rel = $AbsPath.Substring($BaseDir.Length).TrimStart('\') -replace '\\', '/'
    }
    if (-not $seenManifest.Add($rel)) { return }
    $h = (Get-FileHash -LiteralPath $AbsPath -Algorithm SHA256).Hash
    $len = (Get-Item -LiteralPath $AbsPath).Length
    $manifestFiles.Add([ordered]@{ path = $rel; sha256 = $h; bytes = [long]$len })
}

function ConvertTo-PortablePathToken([string]$Value) {
    if (-not $Value) { return $Value }
    $up = [regex]::Escape($env:USERPROFILE)
    $Value -replace "(?i)^$up", '%USERPROFILE%'
}

# 1. Fondo de pantalla
if ($port.wallpaper) {
    $wpSrc = $null
    if ($port.wallpaper.file) {
        $cand = if ([IO.Path]::IsPathRooted([string]$port.wallpaper.file)) { [string]$port.wallpaper.file } else { Join-Path $Root ([string]$port.wallpaper.file) }
        if (Test-Path -LiteralPath $cand) { $wpSrc = $cand }
    } elseif ($port.wallpaper.url) {
        $ext = [IO.Path]::GetExtension(([uri][string]$port.wallpaper.url).LocalPath); if (-not $ext) { $ext = '.jpg' }
        $hashName = 'wallpaper-' + ([BitConverter]::ToString([Security.Cryptography.SHA1]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes([string]$port.wallpaper.url))) -replace '-', '').Substring(0, 12) + $ext
        $cached = Join-Path $Root "cache\downloads\$hashName"
        if (Test-Path -LiteralPath $cached) { $wpSrc = $cached }
    }
    if (-not $wpSrc) {
        $appWp = Get-ChildItem -LiteralPath (Join-Path $env:APPDATA 'ZK-Custom') -Filter 'wallpaper.*' -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($appWp) { $wpSrc = $appWp.FullName }
    }
    if ($wpSrc) {
        $wpDir = Join-Path $bundleRoot 'wallpaper'; New-Item -ItemType Directory -Force -Path $wpDir | Out-Null
        $wpDst = Join-Path $wpDir ('wallpaper' + [IO.Path]::GetExtension($wpSrc))
        Copy-Item -LiteralPath $wpSrc -Destination $wpDst -Force
        Add-BundleManifestFile $wpDst $OutputRoot
        $port.wallpaper | Add-Member -NotePropertyName file -NotePropertyValue ('assets/bundle/wallpaper/' + [IO.Path]::GetFileName($wpDst)) -Force
        $port.wallpaper | Add-Member -NotePropertyName url -NotePropertyValue $null -Force
    }
}

# 2. Cursores
if ($port.cursors) {
    $curSrcDir = $null; $curZip = $null
    if ($port.cursors.localDir) {
        $cand = if ([IO.Path]::IsPathRooted([string]$port.cursors.localDir)) { [string]$port.cursors.localDir } else { Join-Path $Root ([string]$port.cursors.localDir) }
        if (Test-Path -LiteralPath $cand) { $curSrcDir = $cand }
    } elseif ($port.cursors.asset) {
        $rx = [string]$port.cursors.asset
        $hit = Get-ChildItem -LiteralPath (Join-Path $Root 'cache\downloads') -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $rx } | Select-Object -First 1
        if ($hit) { $curZip = $hit.FullName }
    }
    if ($curSrcDir -or $curZip) {
        $cSlug = if ($port.cursors.name) { ([string]$port.cursors.name -replace '[^\w\-]+', '-').Trim('-') } elseif ($curZip) { [IO.Path]::GetFileNameWithoutExtension($curZip) } else { Split-Path $curSrcDir -Leaf }
        $cDst = Join-Path $bundleRoot "cursors\$cSlug"
        New-Item -ItemType Directory -Force -Path $cDst | Out-Null
        if ($curSrcDir) {
            foreach ($f in @(Get-ChildItem -LiteralPath $curSrcDir -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension.ToLowerInvariant() -in '.cur', '.ani', '.inf' })) {
                $dstF = Join-Path $cDst $f.Name
                Copy-Item -LiteralPath $f.FullName -Destination $dstF -Force
                Add-BundleManifestFile $dstF $OutputRoot
            }
        } elseif ($curZip) {
            $tmpC = Join-Path $env:TEMP ('zk-pb-cur-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
            try {
                Expand-Archive -LiteralPath $curZip -DestinationPath $tmpC -Force
                foreach ($f in @(Get-ChildItem -LiteralPath $tmpC -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension.ToLowerInvariant() -in '.cur', '.ani', '.inf' })) {
                    $relSub = $f.FullName.Substring($tmpC.Length).TrimStart('\')
                    $dstF = Join-Path $cDst $relSub
                    New-Item -ItemType Directory -Force -Path (Split-Path $dstF -Parent) | Out-Null
                    Copy-Item -LiteralPath $f.FullName -Destination $dstF -Force
                    Add-BundleManifestFile $dstF $OutputRoot
                }
            } finally { Remove-Item -LiteralPath $tmpC -Recurse -Force -ErrorAction SilentlyContinue }
        }
        $port.cursors = [pscustomobject]@{ localDir = "assets/bundle/cursors/$cSlug"; name = $cSlug; variant = $port.cursors.variant }
    }
}

# 3. Fuentes
if ($port.fonts) {
    $newFonts = New-Object System.Collections.Generic.List[object]
    foreach ($f in @($port.fonts)) {
        if (-not $f) { continue }
        $fSlug = (([string]$f.family) -replace '[^\w\-]+', '-').Trim('-'); if (-not $fSlug) { $fSlug = 'font' }
        $fDst = Join-Path $bundleRoot "fonts\$fSlug"
        $copied = 0
        if ($f.localDir -or $f.file) {
            $lp = if ($f.localDir) { [string]$f.localDir } else { [string]$f.file }
            $abs = if ([IO.Path]::IsPathRooted($lp)) { $lp } else { Join-Path $Root $lp }
            if (Test-Path -LiteralPath $abs) {
                New-Item -ItemType Directory -Force -Path $fDst | Out-Null
                $srcList = if (Test-Path -LiteralPath $abs -PathType Container) { @(Get-ChildItem -LiteralPath $abs -Recurse -File | Where-Object { $_.Extension.ToLowerInvariant() -in '.ttf', '.otf' }) } else { @(Get-Item -LiteralPath $abs) }
                foreach ($sf in $srcList) {
                    $df = Join-Path $fDst $sf.Name; Copy-Item -LiteralPath $sf.FullName -Destination $df -Force; Add-BundleManifestFile $df $OutputRoot; $copied++
                }
            }
        } elseif ($f.asset) {
            $hit = Get-ChildItem -LiteralPath (Join-Path $Root 'cache\downloads') -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match [string]$f.asset } | Select-Object -First 1
            if ($hit) {
                New-Item -ItemType Directory -Force -Path $fDst | Out-Null
                $tmpF = Join-Path $env:TEMP ('zk-pb-fnt-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
                try {
                    Expand-Archive -LiteralPath $hit.FullName -DestinationPath $tmpF -Force
                    $allF = @(Get-ChildItem -LiteralPath $tmpF -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension.ToLowerInvariant() -in '.ttf', '.otf' })
                    $selF = if ($f.filter) { @($allF | Where-Object { $_.Name -match [string]$f.filter }) } else { $allF }
                    if (-not $selF) { $selF = $allF }
                    foreach ($sf in $selF) {
                        $df = Join-Path $fDst $sf.Name; Copy-Item -LiteralPath $sf.FullName -Destination $df -Force; Add-BundleManifestFile $df $OutputRoot; $copied++
                    }
                } finally { Remove-Item -LiteralPath $tmpF -Recurse -Force -ErrorAction SilentlyContinue }
            }
        }
        if ($copied -gt 0) {
            $newFonts.Add([pscustomobject]@{ family = [string]$f.family; localDir = "assets/bundle/fonts/$fSlug"; filter = $f.filter })
        } else {
            $newFonts.Add($f)
        }
    }
    $port.fonts = $newFonts.ToArray()
}

# 4. Orbs activos (windhawk.files)
if ($port.windhawk -and $port.windhawk.files) {
    $orbDstDir = Join-Path $bundleRoot 'orbs'
    foreach ($wf in @($port.windhawk.files)) {
        if (-not $wf -or -not $wf.from) { continue }
        $abs = if ([IO.Path]::IsPathRooted([string]$wf.from)) { [string]$wf.from } else { Join-Path $Root ([string]$wf.from) }
        if (Test-Path -LiteralPath $abs) {
            New-Item -ItemType Directory -Force -Path $orbDstDir | Out-Null
            $df = Join-Path $orbDstDir ([IO.Path]::GetFileName($abs))
            Copy-Item -LiteralPath $abs -Destination $df -Force
            Add-BundleManifestFile $df $OutputRoot
            $wf.from = 'assets/bundle/orbs/' + [IO.Path]::GetFileName($abs)
        }
    }
}

# 5. DLLs de iconos compiladas localmente (icon-resource-redirect)
if ($port.windhawk -and $port.windhawk.mods) {
    $icoMod = @($port.windhawk.mods) | Where-Object { $_.id -eq 'icon-resource-redirect' -and $_.settings } | Select-Object -First 1
    if ($icoMod) {
        $icoDstDir = Join-Path $bundleRoot 'icons'
        foreach ($p in @($icoMod.settings.PSObject.Properties | Where-Object { $_.Name -like 'redirectionResourcePaths*.redirect' })) {
            $rv = [string]$p.Value
            if ($rv -and (Test-Path -LiteralPath $rv)) {
                New-Item -ItemType Directory -Force -Path $icoDstDir | Out-Null
                $df = Join-Path $icoDstDir ([IO.Path]::GetFileName($rv))
                Copy-Item -LiteralPath $rv -Destination $df -Force
                Add-BundleManifestFile $df $OutputRoot
                $p.Value = 'assets/bundle/icons/' + [IO.Path]::GetFileName($rv)
            }
        }
    }
}

# 6. Esquema de sonidos (.wav)
if ($port.sounds -and $port.sounds.scheme -and $port.sounds.scheme -ne 'none') {
    $sc = [string]$port.sounds.scheme
    foreach ($candDir in @((Join-Path $Root "assets\sounds\$sc"), (Join-Path $Root "assets\sounds\imported\$sc"))) {
        if (Test-Path -LiteralPath $candDir -PathType Container) {
            $sDst = Join-Path $bundleRoot "sounds\$sc"; New-Item -ItemType Directory -Force -Path $sDst | Out-Null
            foreach ($wf in @(Get-ChildItem -LiteralPath $candDir -Filter '*.wav' -File -ErrorAction SilentlyContinue)) {
                $df = Join-Path $sDst $wf.Name; Copy-Item -LiteralPath $wf.FullName -Destination $df -Force; Add-BundleManifestFile $df $OutputRoot
            }
            break
        }
    }
}

# 7. Arte PNG de Menu Inicio y Explorador
if ($port.wizard -and $port.wizard.options) {
    $artDstDir = Join-Path $bundleRoot 'art'
    foreach ($pair in @(@('startmenu', 'hudArtFile'), @('explorer', 'explArtFile'))) {
        $secObj = $port.wizard.options.PSObject.Properties[$pair[0]]
        if (-not $secObj -or -not $secObj.Value) { continue }
        $fp = $secObj.Value.PSObject.Properties[$pair[1]]
        if (-not $fp -or -not $fp.Value) { continue }
        $abs = if ([IO.Path]::IsPathRooted([string]$fp.Value)) { [string]$fp.Value } else { Join-Path $Root ([string]$fp.Value) }
        if (Test-Path -LiteralPath $abs) {
            New-Item -ItemType Directory -Force -Path $artDstDir | Out-Null
            $df = Join-Path $artDstDir ([IO.Path]::GetFileName($abs))
            Copy-Item -LiteralPath $abs -Destination $df -Force
            Add-BundleManifestFile $df $OutputRoot
            $fp.Value = 'assets/bundle/art/' + [IO.Path]::GetFileName($abs)
        }
    }
}

# 8. Carpetas personalizadas: convertir C:\Users\<usuario> a %USERPROFILE%
if ($port.folders) {
    $newFolders = [ordered]@{}
    foreach ($fp in @($port.folders.PSObject.Properties)) {
        $newFolders[(ConvertTo-PortablePathToken $fp.Name)] = $fp.Value
    }
    $port.folders = [pscustomobject]$newFolders
}

# 9. Fuentes .wh.cpp activas de Windhawk + mods-lock.json
$whPaths = Resolve-ZKWindhawkPaths -Root $Root
$modSrcCount = 0
if ($port.windhawk -and $port.windhawk.mods) {
    foreach ($m in @($port.windhawk.mods)) {
        if (-not $m -or -not $m.id) { continue }
        $srcFile = Join-Path $whPaths.ModsSourceDir "$($m.id).wh.cpp"
        if (Test-Path -LiteralPath $srcFile) {
            $df = Join-Path $vendorSrc "$($m.id).wh.cpp"
            Copy-Item -LiteralPath $srcFile -Destination $df -Force
            Add-BundleManifestFile $df $OutputRoot
            $modSrcCount++
        }
    }
}
$srcLock = Join-Path $Root 'vendor\windhawk\mods-lock.json'
if (Test-Path -LiteralPath $srcLock) {
    $dstLock = Join-Path $vendorWh 'mods-lock.json'
    if ($srcLock -ne $dstLock) { Copy-Item -LiteralPath $srcLock -Destination $dstLock -Force }
    Add-BundleManifestFile $dstLock $OutputRoot
}

# 10. Binarios propios compilados (ZK-Custom.exe, ZK-BatteryBar.exe) en el manifiesto SHA-256
foreach ($binRel in 'ZK-Custom.exe', 'tools\battery\ZK-BatteryBar.exe') {
    $binAbs = Join-Path $Root $binRel
    if (Test-Path -LiteralPath $binAbs) { Add-BundleManifestFile $binAbs $Root }
}

# 11. Escribir config.portable.json y vendor\manifest.sha256.json
$portableCfgPath = Join-Path $OutputRoot 'config.portable.json'
[IO.File]::WriteAllText($portableCfgPath, ($port | ConvertTo-Json -Depth 14), (New-Object Text.UTF8Encoding($false)))
Add-BundleManifestFile $portableCfgPath $OutputRoot

$manifestPath = Join-Path $OutputRoot 'vendor\manifest.sha256.json'
$manifestObj = [ordered]@{
    generatedAt = (Get-Date -Format 's')
    schema      = 1
    fileCount   = $manifestFiles.Count
    files       = $manifestFiles.ToArray()
}
[IO.File]::WriteAllText($manifestPath, ($manifestObj | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))

[pscustomobject]@{
    PortableConfig  = $portableCfgPath
    ManifestPath    = $manifestPath
    BundledCount    = $manifestFiles.Count
    ModSourcesCount = $modSrcCount
    OutputRoot      = $OutputRoot
}
