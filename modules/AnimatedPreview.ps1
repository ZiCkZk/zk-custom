#Requires -Version 5.1
# AnimatedPreview.ps1 - vistas previas reales de los fondos animados.
#  - Plantillas HTML de Lively (catalog\animated\template.html): se rellenan con la paleta y Edge headless captura un
#    fotograma en local (file:///, sin red). Resultado en assets\thumbs\animated\<estilo>-<paleta>.png.
#  - Vídeos propios (.mp4/.webm/.mkv/.mov/.gif): miniatura del Explorador de Windows (IShellItemImageFactory).

function Get-ZKAnimatedPaletteKey {
    param([Parameter(Mandatory)]$Palette)
    $raw = (@('base', 'surface', 'primary', 'secondary', 'highlight', 'text') | ForEach-Object { [string]$Palette[$_] }) -join '|'
    $sha = [Security.Cryptography.SHA1]::Create()
    try { ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($raw))) -replace '-', '').Substring(0, 10).ToLowerInvariant() } finally { $sha.Dispose() }
}

function Get-ZKAnimatedPreviewPath {
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$Style, [Parameter(Mandatory)]$Palette)
    Join-Path $Root ("assets\thumbs\animated\$Style-" + (Get-ZKAnimatedPaletteKey -Palette $Palette) + '.png')
}

function Build-ZKAnimatedPreviews {
    <# Captura un fotograma de cada estilo HTML con la paleta dada. Solo genera los que falten. Devuelve cuántos creó. #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)]$Palette, [string[]]$Styles, [int]$Width = 640, [int]$Height = 360)
    $tpl = Join-Path $Root 'catalog\animated\template.html'
    if (-not (Test-Path $tpl)) { return 0 }
    $edge = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $edge) { return 0 }
    if (-not $Styles) {
        $Styles = @((Get-Content (Join-Path $Root 'catalog\static\animated.json') -Raw -Encoding UTF8 | ConvertFrom-Json) |
                    ForEach-Object { [string]$_.apply.style } | Where-Object { $_ -and $_ -notin 'none', 'video' })
    }
    $html0 = Get-Content $tpl -Raw -Encoding UTF8
    $work = Join-Path $env:TEMP ('zk-anim-prev-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    $prof = Join-Path $work 'edge'
    New-Item -ItemType Directory -Force -Path $prof | Out-Null
    $made = 0
    try {
        foreach ($st in $Styles) {
            $out = Get-ZKAnimatedPreviewPath -Root $Root -Style $st -Palette $Palette
            if (Test-Path -LiteralPath $out) { continue }
            $h = $html0.Replace('%STYLE%', $st).Replace('%BASE%', [string]$Palette.base).Replace('%SURFACE%', [string]$Palette.surface).Replace('%PRIMARY%', [string]$Palette.primary).Replace('%SECONDARY%', [string]$Palette.secondary).Replace('%HIGHLIGHT%', [string]$Palette.highlight).Replace('%TEXT%', [string]$Palette.text)
            $page = Join-Path $work "$st.html"
            [IO.File]::WriteAllText($page, $h, (New-Object Text.UTF8Encoding($false)))
            $shot = Join-Path $work "$st.png"
            $url = ([uri]$page).AbsoluteUri + '#preview'
            $psi = New-Object Diagnostics.ProcessStartInfo
            $psi.FileName = $edge
            $psi.Arguments = "--headless=new --disable-gpu --no-first-run --no-default-browser-check --hide-scrollbars --mute-audio --user-data-dir=`"$prof`" --window-size=$Width,$Height --virtual-time-budget=$(if ($st -in 'coderain', 'constellation', 'starfield') { 7000 } else { 3500 }) --screenshot=`"$shot`" `"$url`""
            $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardOutput = $true
            $p = [Diagnostics.Process]::Start($psi); [void]$p.StandardOutput.ReadToEndAsync(); [void]$p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(30000)) { try { $p.Kill() } catch { } }
            if ((Test-Path -LiteralPath $shot) -and (Get-Item -LiteralPath $shot).Length -gt 1000) {
                New-Item -ItemType Directory -Force -Path (Split-Path $out) | Out-Null
                Move-Item -LiteralPath $shot -Destination $out -Force
                $made++
            }
        }
    } finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    $made
}

if (-not ('ZKCustom.ShellThumb' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace ZKCustom {
    public static class ShellThumb {
        [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IShellItemImageFactory { void GetImage(SIZE size, int flags, out IntPtr phbm); }
        [StructLayout(LayoutKind.Sequential)] struct SIZE { public int cx; public int cy; public SIZE(int x, int y) { cx = x; cy = y; } }
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        static extern void SHCreateItemFromParsingName(string path, IntPtr pbc, [MarshalAs(UnmanagedType.LPStruct)] Guid riid, [MarshalAs(UnmanagedType.Interface)] out IShellItemImageFactory ppv);
        [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr h);
        public static IntPtr GetHBitmap(string path, int w, int h) {
            IShellItemImageFactory f;
            SHCreateItemFromParsingName(path, IntPtr.Zero, new Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), out f);
            IntPtr hbm; f.GetImage(new SIZE(w, h), 0x0, out hbm);   // SIIGBF_RESIZETOFIT
            return hbm;
        }
    }
}
'@
}

function Save-ZKVideoThumbnail {
    <# Miniatura de un vídeo o GIF propio con el mismo motor que el Explorador. Devuelve la ruta PNG o $null. #>
    param([Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][string]$VideoPath, [int]$Width = 640, [int]$Height = 360)
    if (-not (Test-Path -LiteralPath $VideoPath)) { return $null }
    $fi = Get-Item -LiteralPath $VideoPath
    $out = Join-Path $Root ("assets\thumbs\animated\video-" + ($fi.BaseName -replace '[^\w\-]+', '_') + '-' + $fi.Length + '.png')
    if (Test-Path -LiteralPath $out) { return $out }
    Add-Type -AssemblyName System.Drawing
    $hbm = [IntPtr]::Zero
    try {
        $hbm = [ZKCustom.ShellThumb]::GetHBitmap($fi.FullName, $Width, $Height)
        if ($hbm -eq [IntPtr]::Zero) { return $null }
        $bmp = [System.Drawing.Image]::FromHbitmap($hbm)
        New-Item -ItemType Directory -Force -Path (Split-Path $out) | Out-Null
        $ms = New-Object IO.MemoryStream; $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); [IO.File]::WriteAllBytes($out, $ms.ToArray()); $ms.Dispose(); $bmp.Dispose()
        $out
    } catch { $null } finally { if ($hbm -ne [IntPtr]::Zero) { [void][ZKCustom.ShellThumb]::DeleteObject($hbm) } }
}
