# IconTools.ps1 - extrae iconos de DLL/ICO y dibuja cursores (.cur/.ani) en imagenes.
# Lo usan catalog\Build-IconPreviews.ps1 y catalog\Build-CursorPreviews.ps1.
Add-Type -AssemblyName System.Drawing
if (-not ('ZKCustom.IconNative' -as [type])) {
    Add-Type -Namespace ZKCustom -Name IconNative -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)]
public static extern uint PrivateExtractIcons(string file, int index, int cx, int cy, System.IntPtr[] icons, uint[] ids, uint n, uint flags);
[DllImport("user32.dll")] public static extern bool DestroyIcon(System.IntPtr h);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern System.IntPtr LoadImage(System.IntPtr hinst, string name, uint type, int cx, int cy, uint load);
[DllImport("user32.dll")] public static extern bool DrawIconEx(System.IntPtr hdc, int x, int y, System.IntPtr h, int cx, int cy, uint step, System.IntPtr brush, uint flags);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern System.IntPtr LoadLibraryEx(string file, System.IntPtr h, uint flags);
[DllImport("kernel32.dll")] public static extern bool FreeLibrary(System.IntPtr h);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern System.IntPtr FindResource(System.IntPtr h, System.IntPtr name, System.IntPtr type);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern System.IntPtr BeginUpdateResource(string pFileName, bool bDeleteExistingResources);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool UpdateResource(System.IntPtr hUpdate, System.IntPtr lpType, System.IntPtr lpName, ushort wLanguage, byte[] lpData, uint cbData);
[DllImport("kernel32.dll", SetLastError = true)] public static extern bool EndUpdateResource(System.IntPtr hUpdate, bool fDiscard);
'@
}

function Get-IconBitmap {
    <# Icono de un archivo (dll/exe/ico) como Bitmap con transparencia. $Id > 0 = id de recurso; $Index = posicion. #>
    param([string]$File, [int]$Id = 0, [int]$Index = 0, [int]$Size = 96)
    $h = New-Object IntPtr[] 1; $ids = New-Object uint32[] 1
    $idx = if ($Id -gt 0) { -$Id } else { $Index }
    $n = [ZKCustom.IconNative]::PrivateExtractIcons($File, $idx, $Size, $Size, $h, $ids, 1, 0)
    if ($n -eq 0 -or $n -eq [uint32]::MaxValue -or $h[0] -eq [IntPtr]::Zero) { return $null }
    try { $ico = [Drawing.Icon]::FromHandle($h[0]); $bmp = $ico.ToBitmap(); $ico.Dispose(); $bmp } finally { [void][ZKCustom.IconNative]::DestroyIcon($h[0]) }
}

function Test-IconResource {
    # Comprueba si una DLL de recursos trae el grupo de iconos con ese id (RT_GROUP_ICON = 14)
    param([string]$File, [int]$Id)
    $lib = [ZKCustom.IconNative]::LoadLibraryEx($File, [IntPtr]::Zero, 0x22)   # DATAFILE | IMAGE_RESOURCE
    if ($lib -eq [IntPtr]::Zero) { return $false }
    try { [ZKCustom.IconNative]::FindResource($lib, [IntPtr]$Id, [IntPtr]14) -ne [IntPtr]::Zero } finally { [void][ZKCustom.IconNative]::FreeLibrary($lib) }
}

function Get-CursorBitmap {
    <# Dibuja un .cur o .ani (primer fotograma) sobre un fondo, a un tamano dado #>
    param([string]$File, [int]$Size = 64, [Drawing.Color]$Back)
    $h = [ZKCustom.IconNative]::LoadImage([IntPtr]::Zero, $File, 2, $Size, $Size, 0x10)   # IMAGE_CURSOR, LR_LOADFROMFILE
    if ($h -eq [IntPtr]::Zero) { return $null }
    $bmp = New-Object Drawing.Bitmap $Size, $Size
    $g = [Drawing.Graphics]::FromImage($bmp); $g.Clear($Back)
    $hdc = $g.GetHdc()
    try { [void][ZKCustom.IconNative]::DrawIconEx($hdc, 0, 0, $h, $Size, $Size, 0, [IntPtr]::Zero, 3) } finally { $g.ReleaseHdc($hdc); $g.Dispose(); [void][ZKCustom.IconNative]::DestroyIcon($h) }
    $bmp
}

function Build-ZKIconPackDll {
    <# Compila una librería de recursos Win32 limpia (assets\imported\icons\<pack>\zk-icons-<pack>.dll)
       mediante csc.exe e inyecta los archivos .ico extraídos como recursos RT_ICON / RT_GROUP_ICON
       mapeando los índices estándar de Windows 11 (carpetas, discos, Este Equipo, Papelera, Documentos, Descargas, Imágenes). #>
    param(
        [Parameter(Mandatory)][string]$IcoDir,
        [Parameter(Mandatory)][string]$PackName,
        [Parameter(Mandatory)][string]$Root
    )
    $safePack = ($PackName -replace '[^\w\-]+', '-').Trim('-').ToLowerInvariant()
    if (-not $safePack) { $safePack = 'vst-icons-' + (Get-Date -Format 'HHmmss') }
    $outDir = Join-Path $Root "assets\imported\icons\$safePack"
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
    $dllPath = Join-Path $outDir "zk-icons-$safePack.dll"

    $icoFiles = @(Get-ChildItem -LiteralPath $IcoDir -Recurse -Filter '*.ico' -File -ErrorAction SilentlyContinue | Sort-Object Name)
    if ($icoFiles.Count -eq 0) { throw "No se encontraron archivos .ico en $IcoDir" }

    # 1. Compilar DLL vacía limpia con csc.exe (nunca se ejecuta ningún .exe externo)
    $csc = @("$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe", "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $csc) { throw 'No se encontró csc.exe de .NET Framework 4.' }
    $csPath = Join-Path $outDir '_stub.cs'
    [IO.File]::WriteAllText($csPath, "namespace ZKIconPack { public static class Meta { public const string Pack = `"$safePack`"; } }", [Text.Encoding]::UTF8)
    & $csc /nologo /target:library /optimize+ /out:"$dllPath" "$csPath" 2>&1 | Out-Null
    Remove-Item -LiteralPath $csPath -Force -ErrorAction SilentlyContinue
    if (-not (Test-Path -LiteralPath $dllPath)) { throw "csc.exe no pudo compilar $dllPath" }

    # 2. Mapear índices estándar de shell32/imageres (claves string en OrderedDictionary para evitar colisión de índice entero)
    $rolePatterns = [ordered]@{
        '3'   = 'folder|carpeta|dir'
        '4'   = 'open|abierta'
        '8'   = 'drive|disk|hdd|ssd|disco'
        '15'  = 'computer|pc|equipo|thispc'
        '31'  = 'recycle.*empty|trash.*empty|papelera.*vacia'
        '32'  = 'recycle.*full|trash.*full|papelera.*llena|recycle|trash'
        '109' = 'doc|document'
        '184' = 'download|descarga'
        '113' = 'pic|image|photo|imagen'
    }
    $assigned = [ordered]@{}
    $usedFiles = New-Object System.Collections.Generic.HashSet[string]
    foreach ($resId in @($rolePatterns.Keys)) {
        $rx = $rolePatterns[$resId]
        $hit = $icoFiles | Where-Object { (-not $usedFiles.Contains($_.FullName)) -and ($_.BaseName -match "(?i)$rx") } | Select-Object -First 1
        if ($hit) { $assigned[$resId] = $hit.FullName; [void]$usedFiles.Add($hit.FullName) }
    }
    $nextId = 200
    foreach ($ic in $icoFiles) {
        if ($usedFiles.Contains($ic.FullName)) { continue }
        $assigned["$nextId"] = $ic.FullName
        $nextId++
        if ($assigned.Count -ge 48) { break }
    }
    if (-not $assigned.Contains('3') -and $icoFiles.Count -gt 0) { $assigned['3'] = $icoFiles[0].FullName }

    # 3. Inyectar cada .ico como RT_ICON (3) y RT_GROUP_ICON (14) en la DLL compilada
    $hUpd = [ZKCustom.IconNative]::BeginUpdateResource($dllPath, $false)
    if ($hUpd -eq [IntPtr]::Zero) { throw "BeginUpdateResource falló en $dllPath" }
    $iconOrdinal = [uint16]1
    $injected = 0
    try {
        foreach ($groupId in $assigned.Keys) {
            $raw = [IO.File]::ReadAllBytes($assigned[$groupId])
            if ($raw.Length -lt 22) { continue }
            $imgCount = [BitConverter]::ToUInt16($raw, 4)
            if ($imgCount -eq 0 -or $imgCount -gt 32) { continue }
            $grpMs = New-Object IO.MemoryStream
            $bw = New-Object IO.BinaryWriter $grpMs
            $bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$imgCount)
            $validImgs = 0
            for ($k = 0; $k -lt $imgCount; $k++) {
                $eOff = 6 + $k * 16
                if ($eOff + 16 -gt $raw.Length) { break }
                $bytesInRes = [BitConverter]::ToUInt32($raw, $eOff + 8)
                $imgOffset  = [BitConverter]::ToUInt32($raw, $eOff + 12)
                if ($bytesInRes -eq 0 -or ($imgOffset + $bytesInRes) -gt $raw.Length) { continue }
                $imgBytes = New-Object byte[] $bytesInRes
                [Array]::Copy($raw, [int]$imgOffset, $imgBytes, 0, [int]$bytesInRes)
                [void][ZKCustom.IconNative]::UpdateResource($hUpd, [IntPtr]3, [IntPtr][int]$iconOrdinal, 1033, $imgBytes, [uint32]$bytesInRes)
                # GRPICONDIRENTRY (14 bytes: primeros 12 bytes de ICONDIRENTRY + uint16 nID)
                $bw.Write($raw, $eOff, 12)
                $bw.Write([uint16]$iconOrdinal)
                $iconOrdinal++
                $validImgs++
            }
            $bw.Flush()
            if ($validImgs -gt 0) {
                $grpBytes = $grpMs.ToArray()
                [void][ZKCustom.IconNative]::UpdateResource($hUpd, [IntPtr]14, [IntPtr][int]$groupId, 1033, $grpBytes, [uint32]$grpBytes.Length)
                $injected++
            }
            $bw.Dispose(); $grpMs.Dispose()
        }
        [void][ZKCustom.IconNative]::EndUpdateResource($hUpd, $false)
    } catch {
        [void][ZKCustom.IconNative]::EndUpdateResource($hUpd, $true)
        throw
    }

    # 4. Generar vista previa real (400x225) con los iconos recién compilados
    $prevPath = Join-Path $outDir 'preview.png'
    try {
        $bmp = New-Object System.Drawing.Bitmap(400, 225)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.Clear([System.Drawing.Color]::FromArgb(255, 22, 24, 34))
        $idsShow = @($assigned.Keys | Select-Object -First 8)
        for ($idx = 0; $idx -lt $idsShow.Count; $idx++) {
            $ib = Get-IconBitmap -File $dllPath -Id ([int]$idsShow[$idx]) -Size 64
            if ($ib) {
                $col = $idx % 4; $row = [Math]::Floor($idx / 4)
                $g.DrawImage($ib, (32 + $col * 90), (28 + $row * 92), 64, 64)
                $ib.Dispose()
            }
        }
        $msP = New-Object IO.MemoryStream
        $bmp.Save($msP, [System.Drawing.Imaging.ImageFormat]::Png)
        [IO.File]::WriteAllBytes($prevPath, $msP.ToArray())
        $msP.Dispose(); $g.Dispose(); $bmp.Dispose()
    } catch { $prevPath = $null }

    [pscustomobject]@{
        PackName    = $safePack
        DllPath     = $dllPath
        PreviewPath = $prevPath
        IconCount   = $injected
        MappedRoles = @($assigned.Keys)
    }
}
