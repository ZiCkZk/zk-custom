# VisualMetrics.psm1 - Unificacion de P/Invoke (ZkT), DPI Per-Monitor v2, contraste WCAG >= 4.5:1 y comparacion de regiones.
# Todo objeto System.Drawing.Bitmap y Graphics se libera deterministamente en try/finally (0 fugas GDI+).

Add-Type -AssemblyName System.Drawing

if (-not ('ZkT' -as [type])) {
    Add-Type @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class ZkT {
    public struct RECT { public int L, T, R, B; }
    public delegate bool EnumProc(IntPtr h, IntPtr l);

    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool RedrawWindow(IntPtr h, IntPtr r, IntPtr g, uint f);
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc p, IntPtr l);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, IntPtr titleNull);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, string l, uint f, uint t, out IntPtr r);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr hdcBlt, uint nFlags);

    public static IntPtr FindClassWindow(string clsName) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            var s = new StringBuilder(64); GetClassName(h, s, 64);
            if (s.ToString() == clsName) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }

    public static List<IntPtr> FindPopupsForPid(uint pid) {
        var o = new List<IntPtr>();
        EnumWindows((h, l) => {
            uint p; GetWindowThreadProcessId(h, out p);
            var s = new StringBuilder(64); GetClassName(h, s, 64);
            if (p == pid && s.ToString() == "#32768" && IsWindowVisible(h)) o.Add(h);
            return true;
        }, IntPtr.Zero);
        return o;
    }

    public static IntPtr FindMainWindowForPid(uint pid, string preferredClass) {
        IntPtr byClass = IntPtr.Zero;
        IntPtr largest = IntPtr.Zero;
        long maxArea = 0;
        EnumWindows((h, l) => {
            uint p; GetWindowThreadProcessId(h, out p);
            if (p != pid || !IsWindowVisible(h)) return true;
            var s = new StringBuilder(64); GetClassName(h, s, 64);
            string cls = s.ToString();
            if (cls == "UAC_InputIndicatorOverlayWnd") return true;
            RECT r;
            if (!GetWindowRect(h, out r)) return true;
            long w = r.R - r.L, hh = r.B - r.T;
            if (w < 120 || hh < 100) return true;
            if (!string.IsNullOrEmpty(preferredClass) && cls == preferredClass) {
                byClass = h;
                return false;
            }
            long area = w * hh;
            if (area > maxArea) { maxArea = area; largest = h; }
            return true;
        }, IntPtr.Zero);
        return byClass != IntPtr.Zero ? byClass : largest;
    }
}
'@
}

try { [void][ZkT]::SetThreadDpiAwarenessContext([IntPtr]-4) } catch { }

function Get-ZKRelativeLuminance {
    param([Parameter(Mandatory)][System.Drawing.Color]$Color)
    $f = { param($v) $v = $v / 255.0; if ($v -le 0.03928) { $v / 12.92 } else { [Math]::Pow(($v + 0.055) / 1.055, 2.4) } }
    0.2126 * (& $f $Color.R) + 0.7152 * (& $f $Color.G) + 0.722 * 0.1 * (& $f $Color.B)
}

function Measure-ZKBitmapContrast {
    <# Mide el contraste WCAG 2.1 entre el fondo (luminancia mediana) y la tinta en la region indicada. #>
    param(
        [Parameter(Mandatory)][System.Drawing.Bitmap]$Bitmap,
        [System.Drawing.Rectangle]$Region = [System.Drawing.Rectangle]::Empty
    )
    $r = if ($Region.IsEmpty) { New-Object System.Drawing.Rectangle 0, 0, $Bitmap.Width, $Bitmap.Height } else { $Region }
    $x0 = [Math]::Max(0, $r.Left); $y0 = [Math]::Max(0, $r.Top)
    $x1 = [Math]::Min($Bitmap.Width, $r.Right); $y1 = [Math]::Min($Bitmap.Height, $r.Bottom)
    if ($x1 -le $x0 -or $y1 -le $y0) { return [pscustomobject]@{ Contrast = 1.0; InkShare = 0.0; BgLum = 0.0 } }

    $lums = New-Object System.Collections.Generic.List[double]
    for ($y = $y0; $y -lt $y1; $y += 2) {
        for ($x = $x0; $x -lt $x1; $x += 2) {
            $c = $Bitmap.GetPixel($x, $y)
            $rv = $c.R / 255.0; $gv = $c.G / 255.0; $bv = $c.B / 255.0
            $rl = if ($rv -le 0.03928) { $rv / 12.92 } else { [Math]::Pow(($rv + 0.055) / 1.055, 2.4) }
            $gl = if ($gv -le 0.03928) { $gv / 12.92 } else { [Math]::Pow(($gv + 0.055) / 1.055, 2.4) }
            $bl = if ($bv -le 0.03928) { $bv / 12.92 } else { [Math]::Pow(($bv + 0.055) / 1.055, 2.4) }
            $lums.Add((0.2126 * $rl + 0.7152 * $gl + 0.0722 * $bl))
        }
    }
    if (-not $lums.Count) { return [pscustomobject]@{ Contrast = 1.0; InkShare = 0.0; BgLum = 0.0 } }
    $sorted = $lums.ToArray(); [Array]::Sort($sorted)
    $bg = $sorted[[int]($sorted.Count / 2)]
    $inkSet = @($sorted | Where-Object { [Math]::Abs($_ - $bg) -gt 0.15 })
    $far = if ($inkSet.Count -ge 20) { $inkSet } else { @($sorted | Sort-Object { [Math]::Abs($_ - $bg) } -Descending | Select-Object -First ([Math]::Max(1, [int]($sorted.Count * 0.03)))) }
    $ink = ($far | Measure-Object -Average).Average
    $hi = [Math]::Max($bg, $ink); $lo = [Math]::Min($bg, $ink)
    $inkShare = $inkSet.Count / [double]$sorted.Count
    [pscustomobject]@{
        Contrast = [Math]::Round(($hi + 0.05) / ($lo + 0.05), 2)
        InkShare = [Math]::Round($inkShare, 3)
        BgLum    = [Math]::Round($bg, 3)
    }
}

function Compare-ZKBitmapRegion {
    param(
        [Parameter(Mandatory)][System.Drawing.Bitmap]$First,
        [Parameter(Mandatory)][System.Drawing.Bitmap]$Second,
        [System.Drawing.Rectangle]$Region = [System.Drawing.Rectangle]::Empty
    )
    if ($First.Width -ne $Second.Width -or $First.Height -ne $Second.Height) { return 1.0 }
    $r = if ($Region.IsEmpty) { New-Object System.Drawing.Rectangle 0, 0, $First.Width, $First.Height } else { $Region }
    $diff = 0; $n = 0
    for ($y = [Math]::Max(0, $r.Top); $y -lt [Math]::Min($First.Height, $r.Bottom); $y += 3) {
        for ($x = [Math]::Max(0, $r.Left); $x -lt [Math]::Min($First.Width, $r.Right); $x += 3) {
            $p = $First.GetPixel($x, $y); $q = $Second.GetPixel($x, $y)
            if ([Math]::Abs($p.R - $q.R) + [Math]::Abs($p.G - $q.G) + [Math]::Abs($p.B - $q.B) -gt 24) { $diff++ }
            $n++
        }
    }
    [Math]::Round($diff / [Math]::Max(1, $n), 4)
}

function Capture-ZKWindowBitmap {
    <# Captura una ventana con PrintWindow (o CopyFromScreen como respaldo) liberando Graphics en finally.
       El llamador DEBE liberar el Bitmap devuelto en su propio try/finally. #>
    param([Parameter(Mandatory)][IntPtr]$Hwnd, [string]$SavePath = '')
    $r = New-Object ZkT+RECT
    if (-not [ZkT]::GetWindowRect($Hwnd, [ref]$r)) { return $null }
    $w = [Math]::Max(1, $r.R - $r.L); $h = [Math]::Max(1, $r.B - $r.T)
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    try {
        $okPw = $false
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $hdc = $g.GetHdc()
            try { $okPw = [ZkT]::PrintWindow($Hwnd, $hdc, 2) } finally { $g.ReleaseHdc($hdc) }
        } finally { $g.Dispose() }

        # Evaluar sobre el area cliente (sin barra de titulo) para decidir entre PrintWindow(2) y PrintWindow(0)
        $clientRect = if ($w -gt 40 -and $h -gt 70) { New-Object System.Drawing.Rectangle 16, 42, ($w - 32), ($h - 58) } else { [System.Drawing.Rectangle]::Empty }
        $mCheck = if ($okPw) { Measure-ZKBitmapContrast -Bitmap $bmp -Region $clientRect } else { $null }
        if (-not $okPw -or ($mCheck -and $mCheck.Contrast -lt 4.5)) {
            $alt = New-Object System.Drawing.Bitmap($w, $h)
            try {
                $g2 = [System.Drawing.Graphics]::FromImage($alt)
                try {
                    $hdc2 = $g2.GetHdc()
                    try { [void][ZkT]::PrintWindow($Hwnd, $hdc2, 0) } finally { $g2.ReleaseHdc($hdc2) }
                } finally { $g2.Dispose() }
                $mAlt = Measure-ZKBitmapContrast -Bitmap $alt -Region $clientRect
                if (-not $mCheck -or $mAlt.Contrast -gt $mCheck.Contrast) {
                    $bmp.Dispose()
                    $bmp = $alt
                    $mCheck = $mAlt
                    $alt = $null
                }
            } finally {
                if ($alt) { $alt.Dispose() }
            }
        }
        if (-not $mCheck -or $mCheck.Contrast -lt 4.5) {
            $scr = New-Object System.Drawing.Bitmap($w, $h)
            try {
                $g3 = [System.Drawing.Graphics]::FromImage($scr)
                try { $g3.CopyFromScreen($r.L, $r.T, 0, 0, $scr.Size) } catch { } finally { $g3.Dispose() }
                $mScr = Measure-ZKBitmapContrast -Bitmap $scr -Region $clientRect
                if (-not $mCheck -or $mScr.Contrast -gt $mCheck.Contrast) {
                    $bmp.Dispose()
                    $bmp = $scr
                    $scr = $null
                }
            } finally {
                if ($scr) { $scr.Dispose() }
            }
        }
        if ($SavePath) {
            New-Item -ItemType Directory -Force -Path (Split-Path $SavePath -Parent) | Out-Null
            $bmp.Save($SavePath, [System.Drawing.Imaging.ImageFormat]::Png)
        }
        return $bmp
    } catch {
        $bmp.Dispose()
        return $null
    }
}

function Get-ZKTaskbarRect {
    $h = [ZkT]::FindClassWindow('Shell_TrayWnd')
    if ($h -ne [IntPtr]::Zero) {
        $r = New-Object ZkT+RECT
        if ([ZkT]::GetWindowRect($h, [ref]$r)) {
            $dpi = try { [int][ZkT]::GetDpiForWindow($h) } catch { 96 }
            return [pscustomobject]@{
                Hwnd      = $h
                Width     = ($r.R - $r.L)
                Height    = ($r.B - $r.T)
                Dpi       = $dpi
                HeightDip = [Math]::Round(($r.B - $r.T) * 96.0 / [Math]::Max(96, $dpi), 1)
            }
        }
    }
    # Respaldo determinista via Screen.PrimaryScreen (Bounds - WorkingArea) cuando UIPI/sesion oculta Shell_TrayWnd
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        $sc = [System.Windows.Forms.Screen]::PrimaryScreen
        if ($sc) {
            $dh = $sc.Bounds.Height - $sc.WorkingArea.Height
            $dw = $sc.Bounds.Width - $sc.WorkingArea.Width
            if ($dh -gt 0 -or $dw -gt 0) {
                $dpi = 96
                try {
                    $g = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
                    try { $dpi = [int][Math]::Round($g.DpiY) } finally { $g.Dispose() }
                } catch { }
                $tbW = if ($dh -gt 0) { $sc.Bounds.Width } else { $dw }
                $tbH = if ($dh -gt 0) { $dh } else { $sc.Bounds.Height }
                return [pscustomobject]@{
                    Hwnd      = [IntPtr]::Zero
                    Width     = $tbW
                    Height    = $tbH
                    Dpi       = $dpi
                    HeightDip = [Math]::Round($tbH * 96.0 / [Math]::Max(96, $dpi), 1)
                }
            }
        }
    } catch { }
    $null
}

Export-ModuleMember -Function Get-ZKRelativeLuminance, Measure-ZKBitmapContrast, Compare-ZKBitmapRegion, Capture-ZKWindowBitmap, Get-ZKTaskbarRect
