# ArchiveSafe.psm1 - Validacion de firmas y extraccion segura de archivos comprimidos (.zip/.rar/.7z/.7tsp)
# Protege contra Zip Slip, Zip Bombs (tambien anidados), rutas Unicode/corchetes y binarios ejecutables no permitidos.

$script:ZKSafeWhitelist = @('.png', '.bmp', '.cur', '.ani', '.inf', '.ico', '.jpg', '.jpeg', '.mp4', '.webm', '.wav', '.res')
$script:ZKSafeForbidden = @('.exe', '.dll', '.msstyles', '.msi', '.bat', '.cmd', '.vbs', '.js', '.ps1', '.scr', '.com', '.hta', '.lnk', '.jar', '.reg')

function Test-ZKArchiveSignature {
    <# $true si el archivo empieza por la firma magica de un .zip, .rar o .7z (nunca se extrae HTML o un ejecutable). #>
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $buf = New-Object byte[] 6
    $fs = [IO.File]::OpenRead($Path)
    try { $n = $fs.Read($buf, 0, 6) } finally { $fs.Dispose() }
    if ($n -lt 4) { return $false }
    if ($buf[0] -eq 0x50 -and $buf[1] -eq 0x4B -and $buf[2] -in 3, 5, 7) { return $true }                          # PK (zip)
    if ($buf[0] -eq 0x52 -and $buf[1] -eq 0x61 -and $buf[2] -eq 0x72 -and $buf[3] -eq 0x21) { return $true }      # Rar!
    if ($n -ge 6 -and $buf[0] -eq 0x37 -and $buf[1] -eq 0x7A -and $buf[2] -eq 0xBC -and $buf[3] -eq 0xAF -and $buf[4] -eq 0x27 -and $buf[5] -eq 0x1C) { return $true }  # 7z
    $false
}

function Expand-ZKSafeArchive {
    <# Extrae un archivo (.zip/.7z/.rar/.tar) con tar.exe o .NET ZipFile conservando UNICAMENTE extensiones de la lista
       blanca (.png,.bmp,.cur,.ani,.inf,.ico,.jpg,.mp4,.webm,.wav,.res) y protegiendo contra Zip Slip y Zip Bombs. #>
    param(
        [Parameter(Mandatory)][string]$ArchivePath,
        [Parameter(Mandatory)][string]$DestDir,
        [switch]$KeepArchive,
        [int]$MaxExpandedMB = 2048,
        [int]$MaxEntries = 20000
    )
    $userArchive = $ArchivePath
    $extArc = [IO.Path]::GetExtension($userArchive).ToLowerInvariant()
    if ($extArc -in '.rar', '.7z', '.7tsp' -and (Get-Command Get-ZKOsCapabilities -ErrorAction SilentlyContinue)) {
        $caps = Get-ZKOsCapabilities
        if (-not $caps.TarSupports7zRar) {
            if (-not $KeepArchive -and (Test-Path -LiteralPath $userArchive)) { Remove-Item -LiteralPath $userArchive -Force -ErrorAction SilentlyContinue }
            return [pscustomobject]@{ KeptFiles = @(); PurgedCount = 0; Rejected = $true
                                      Reason = "tar.exe en $($caps.ReleaseLabel) (build $($caps.Build)) no soporta $extArc de forma nativa (requiere Windows 11 23H2+)" }
        }
    }
    $asciiTmp = Join-Path $env:TEMP ('zk-arc-' + [Guid]::NewGuid().ToString('N').Substring(0, 10))
    New-Item -ItemType Directory -Force -Path $asciiTmp | Out-Null
    if (Test-Path -LiteralPath $userArchive) {
        $ArchivePath = Join-Path $asciiTmp ('a' + $extArc)
        try { Copy-Item -LiteralPath $userArchive -Destination $ArchivePath -Force -ErrorAction Stop } catch { $ArchivePath = $userArchive }
    }
    $tarCmd = Get-Command 'tar.exe' -ErrorAction SilentlyContinue
    if ($tarCmd -and (Test-Path -LiteralPath $ArchivePath)) {
        $listing = @(& $tarCmd.Source -tvf $ArchivePath 2>$null)
        $sum = [double]0
        foreach ($ln in $listing) { if ($ln -match '^\S+\s+\d+\s+\S+\s+\S+\s+(\d+)\s') { $sum += [double]$Matches[1] } }
        if ($sum -gt $MaxExpandedMB * 1MB -or $listing.Count -gt $MaxEntries) {
            Remove-Item -LiteralPath $asciiTmp -Recurse -Force -ErrorAction SilentlyContinue
            if (-not $KeepArchive -and (Test-Path -LiteralPath $userArchive)) { Remove-Item -LiteralPath $userArchive -Force -ErrorAction SilentlyContinue }
            return [pscustomobject]@{ KeptFiles = @(); PurgedCount = $listing.Count; Rejected = $true
                                      Reason = "descomprimido $([int]($sum / 1MB)) MB en $($listing.Count) entradas (limite $MaxExpandedMB MB / $MaxEntries)" }
        }
    }
    New-Item -ItemType Directory -Force -Path $DestDir | Out-Null
    $stage = Join-Path $asciiTmp 'stage'
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    $kept = New-Object System.Collections.Generic.List[string]
    $purged = 0
    try {
        $tar = Get-Command 'tar.exe' -ErrorAction SilentlyContinue
        if ($tar) {
            & $tar.Source -xf $ArchivePath -C $stage 2>$null
        }
        # Extraccion .NET segura (anti Zip Slip: solo usa GetFileName) si tar no extrajo nada de un .zip
        if ($ArchivePath -like '*.zip' -and -not @(Get-ChildItem -LiteralPath $stage -Recurse -File -ErrorAction SilentlyContinue).Count) {
            try {
                Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
                $za = [IO.Compression.ZipFile]::OpenRead($ArchivePath)
                try {
                    foreach ($en in $za.Entries) {
                        $safeName = [IO.Path]::GetFileName(($en.FullName -replace '\\', '/'))
                        if (-not $safeName) { continue }
                        $out = Join-Path $stage ([Guid]::NewGuid().ToString('N').Substring(0, 6) + '_' + $safeName)
                        [IO.Compression.ZipFileExtensions]::ExtractToFile($en, $out, $true)
                    }
                } finally { $za.Dispose() }
            } catch { }
        }
        # Comprimidos anidados (packs 7tsp: .7z dentro de .rar): hasta 2 niveles con control de Zip Bomb
        for ($lvl = 0; $lvl -lt 2 -and $tar; $lvl++) {
            $inner = @(Get-ChildItem -LiteralPath $stage -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension.ToLowerInvariant() -in '.zip', '.7z', '.rar', '.7tsp' })
            if (-not $inner.Count) { break }
            foreach ($ia in $inner) {
                $sub = Join-Path $ia.DirectoryName ('_x' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
                New-Item -ItemType Directory -Force -Path $sub | Out-Null
                $innerSum = [double]0
                foreach ($ln in @(& $tar.Source -tvf $ia.FullName 2>$null)) { if ($ln -match '^\S+\s+\d+\s+\S+\s+\S+\s+(\d+)\s') { $innerSum += [double]$Matches[1] } }
                if ($innerSum -le $MaxExpandedMB * 1MB) { & $tar.Source -xf $ia.FullName -C $sub 2>$null } else { $purged++ }
                Remove-Item -LiteralPath $ia.FullName -Force -ErrorAction SilentlyContinue
            }
        }
        foreach ($f in @(Get-ChildItem -LiteralPath $stage -Recurse -File -ErrorAction SilentlyContinue)) {
            $ext = $f.Extension.ToLowerInvariant()
            if ($ext -in $script:ZKSafeForbidden -or $ext -notin $script:ZKSafeWhitelist) {
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
                $purged++
                continue
            }
            $target = Join-Path $DestDir $f.Name
            if (Test-Path -LiteralPath $target) {
                $target = Join-Path $DestDir ($f.BaseName + '_' + [Guid]::NewGuid().ToString('N').Substring(0, 4) + $f.Extension)
            }
            Move-Item -LiteralPath $f.FullName -Destination $target -Force
            $kept.Add($target)
        }
    } finally {
        Remove-Item -LiteralPath $asciiTmp -Recurse -Force -ErrorAction SilentlyContinue
        if (-not $KeepArchive -and (Test-Path -LiteralPath $userArchive)) {
            Remove-Item -LiteralPath $userArchive -Force -ErrorAction SilentlyContinue
        }
    }
    [pscustomobject]@{ KeptFiles = $kept.ToArray(); PurgedCount = $purged; Rejected = $false; Reason = '' }
}

Export-ModuleMember -Function Test-ZKArchiveSignature, Expand-ZKSafeArchive
