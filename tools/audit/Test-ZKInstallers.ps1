<#
  Test-ZKInstallers.ps1 - prueba REAL del nivel 3 (arreglo de texto) con instaladores oficiales NSIS e Inno Setup
  (pendiente P5). Descarga cada instalador a cache\selftest\installers\, exige firma Authenticode VALIDA, lo abre hasta
  sus primeras paginas SIN instalar, mide el contraste WCAG del texto de cada pagina sobre el cristal, lo cierra y borra
  el instalador. Requiere administrador (los instaladores piden elevacion). ExitCode 0 si todas las paginas >= 4,5:1.
#>
param([string]$Root = (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent))
$ErrorActionPreference = 'Continue'
$dir = Join-Path $Root ('cache\selftest\installers\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $dir | Out-Null
Start-Transcript -Path (Join-Path $dir 'installers.log') -Force | Out-Null
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @'
using System; using System.Text; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class ZkI {
  public struct RECT { public int L, T, R, B; } public struct POINT { public int X, Y; }
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(POINT p);
  [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, uint f);
  [DllImport("user32.dll")] public static extern bool RedrawWindow(IntPtr h, IntPtr r, IntPtr g, uint f);
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  public static string Cls(IntPtr h) { var s = new StringBuilder(128); GetClassName(h, s, 128); return s.ToString(); }
  public static string Txt(IntPtr h) { var s = new StringBuilder(256); GetWindowText(h, s, 256); return s.ToString(); }
  public static List<IntPtr> Visible(uint pid) { var o = new List<IntPtr>(); EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p); RECT c;
      if (p == pid && IsWindowVisible(h) && GetClientRect(h, out c) && c.R > 150 && c.B > 100) o.Add(h); return true; }, IntPtr.Zero); return o; }
  public static void Front(IntPtr h) { ShowWindow(h, 9); keybd_event(0x12, 0, 0, UIntPtr.Zero); SetForegroundWindow(h); keybd_event(0x12, 0, 2, UIntPtr.Zero); BringWindowToTop(h); }
  public static bool Unobscured(IntPtr h) { RECT c; if (!GetClientRect(h, out c)) return false; int w = c.R, hh = c.B;
      var pts = new int[,] { { w / 2, hh / 2 }, { w / 5, hh / 5 }, { w * 4 / 5, hh / 5 }, { w / 5, hh * 4 / 5 }, { w * 4 / 5, hh * 4 / 5 } };
      for (int i = 0; i < 5; i++) { POINT p; p.X = pts[i, 0]; p.Y = pts[i, 1]; ClientToScreen(h, ref p); IntPtr at = WindowFromPoint(p); if (at == IntPtr.Zero || GetAncestor(at, 2) != h) return false; }
      return true; }
}
'@
[void][ZkI]::SetThreadDpiAwarenessContext([IntPtr]-4)
function Get-Lum($c) { $f = { param($v) $v = $v / 255.0; if ($v -le 0.03928) { $v / 12.92 } else { [Math]::Pow(($v + 0.055) / 1.055, 2.4) } }; 0.2126 * (& $f $c.R) + 0.7152 * (& $f $c.G) + 0.0722 * (& $f $c.B) }
function Measure-Text([Drawing.Bitmap]$bmp) {
    $l = New-Object System.Collections.Generic.List[double]
    for ($y = 0; $y -lt $bmp.Height; $y += 2) { for ($x = 0; $x -lt $bmp.Width; $x += 2) { $l.Add((Get-Lum $bmp.GetPixel($x, $y))) } }
    $s = $l.ToArray(); [Array]::Sort($s); $bg = $s[[int]($s.Count / 2)]
    $inkSet = @($s | Where-Object { [Math]::Abs($_ - $bg) -gt 0.15 })
    $far = if ($inkSet.Count -ge 30) { $inkSet } else { @($s | Sort-Object { [Math]::Abs($_ - $bg) } -Descending | Select-Object -First ([Math]::Max(1, [int]($s.Count * 0.03)))) }
    $ink = ($far | Measure-Object -Average).Average; $hi = [Math]::Max($bg, $ink); $lo = [Math]::Min($bg, $ink)
    [pscustomobject]@{ Contrast = [Math]::Round(($hi + 0.05) / ($lo + 0.05), 2); Ink = [Math]::Round($inkSet.Count / $s.Count, 3) }
}
function Measure-Page($h, [string]$name) {
    $ok = $false; for ($t = 0; $t -lt 3 -and -not $ok; $t++) { [ZkI]::Front($h); Start-Sleep -Milliseconds 700; [void][ZkI]::RedrawWindow($h, [IntPtr]::Zero, [IntPtr]::Zero, 0x0485); Start-Sleep -Milliseconds 900; $ok = [ZkI]::Unobscured($h) }
    if (-not $ok) {
        # Diagnostico: que ventana esta encima (centro del area cliente) y captura de lo que se ve
        $c0 = New-Object ZkI+RECT; [void][ZkI]::GetClientRect($h, [ref]$c0); $pc = New-Object ZkI+POINT; $pc.X = [int]($c0.R / 2); $pc.Y = [int]($c0.B / 2); [void][ZkI]::ClientToScreen($h, [ref]$pc)
        $top = [ZkI]::GetAncestor([ZkI]::WindowFromPoint($pc), 2); $tp = 0; [void][ZkI]::GetWindowThreadProcessId($top, [ref]$tp)
        $who = "clase $([ZkI]::Cls($top)), titulo '$([ZkI]::Txt($top))', proceso $((Get-Process -Id $tp -ErrorAction SilentlyContinue).ProcessName)"
        $po = New-Object ZkI+POINT; [void][ZkI]::ClientToScreen($h, [ref]$po); $b0 = New-Object Drawing.Bitmap ([Math]::Max(1, $c0.R)), ([Math]::Max(1, $c0.B)); $g0 = [Drawing.Graphics]::FromImage($b0)
        try { $g0.CopyFromScreen($po.X, $po.Y, 0, 0, $b0.Size); $b0.Save((Join-Path $dir "$name-tapada.png")) } finally { $g0.Dispose(); $b0.Dispose() }
        return [pscustomobject]@{ Pagina = $name; Resultado = 'FALLO'; Detalle = "no medible: tapada por $who (ventana objetivo: clase $([ZkI]::Cls($h)), '$([ZkI]::Txt($h))')" }
    }
    $c = New-Object ZkI+RECT; [void][ZkI]::GetClientRect($h, [ref]$c); $p = New-Object ZkI+POINT; [void][ZkI]::ClientToScreen($h, [ref]$p)
    $b = New-Object Drawing.Bitmap $c.R, $c.B; $g = [Drawing.Graphics]::FromImage($b)
    try { $g.CopyFromScreen($p.X, $p.Y, 0, 0, $b.Size); $b.Save((Join-Path $dir "$name.png")); $m = Measure-Text $b } finally { $g.Dispose(); $b.Dispose() }
    [pscustomobject]@{ Pagina = $name; Resultado = $(if ($m.Contrast -ge 4.5 -and $m.Ink -ge 0.002) { 'APROBADO' } else { 'FALLO' }); Detalle = "contraste $($m.Contrast):1, tinta $($m.Ink), clase $([ZkI]::Cls($h)), titulo '$([ZkI]::Txt($h))'" }
}
function Get-Tree([int]$rootPid) {
    $all = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue); $ids = New-Object System.Collections.Generic.HashSet[int]; [void]$ids.Add($rootPid)
    do { $n = $ids.Count; foreach ($pr in $all) { if ($ids.Contains([int]$pr.ParentProcessId)) { [void]$ids.Add([int]$pr.ProcessId) } } } while ($ids.Count -ne $n)
    @($ids)
}

$installers = @(
    @{ Name = 'NSIS (Notepad++ 8.9.9.1)'; Tag = 'nsis'; Url = 'https://github.com/notepad-plus-plus/notepad-plus-plus/releases/download/v8.9.9.1/npp.8.9.9.1.Installer.x64.exe'; File = 'npp.8.9.9.1.Installer.x64.exe' }
    @{ Name = 'Inno Setup 7.1.1'; Tag = 'inno'; Url = 'https://github.com/jrsoftware/issrc/releases/download/is-7_1_1/innosetup-7.1.1-x64.exe'; File = 'innosetup-7.1.1-x64.exe' }
)
$results = @()
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
foreach ($ins in $installers) {
    Write-Host "=== $($ins.Name) ==="
    $path = Join-Path $dir $ins.File
    try { Invoke-WebRequest -Uri $ins.Url -OutFile $path -UseBasicParsing -TimeoutSec 120 -Headers @{ 'User-Agent' = 'zk-custom-test' } } catch { $results += [pscustomobject]@{ Pagina = "$($ins.Tag)-descarga"; Resultado = 'FALLO'; Detalle = $_.Exception.Message }; continue }
    $sig = Get-AuthenticodeSignature -LiteralPath $path
    $signer = if ($sig.SignerCertificate) { $sig.SignerCertificate.Subject } else { '-' }
    Write-Host "  firma: $($sig.Status) | $signer | $([Math]::Round((Get-Item -LiteralPath $path).Length / 1MB, 2)) MB"
    if ($sig.Status -ne 'Valid') { $results += [pscustomobject]@{ Pagina = "$($ins.Tag)-firma"; Resultado = 'FALLO'; Detalle = "firma $($sig.Status): NO se abre" }; Remove-Item -LiteralPath $path -Force; continue }
    $results += [pscustomobject]@{ Pagina = "$($ins.Tag)-firma"; Resultado = 'APROBADO'; Detalle = "Authenticode valida: $signer" }
    $proc = Start-Process -FilePath $path -PassThru
    try {
        # SOLO la primera ventana. Incidente del 30/11/2026: pulsar Enter para avanzar paginas llego a INSTALAR Inno
        # Setup (y a empezar a reinstalar Notepad++). Nunca se envian teclas ni clics al instalador.
        for ($page = 1; $page -le 1; $page++) {
            $h = $null; $sw = [Diagnostics.Stopwatch]::StartNew()
            while (-not $h -and $sw.Elapsed.TotalSeconds -lt 30) {
                foreach ($id in (Get-Tree $proc.Id)) { $w = @([ZkI]::Visible([uint32]$id)) | Select-Object -First 1; if ($w) { $h = $w; break } }
                if (-not $h) { Start-Sleep -Milliseconds 500 }
            }
            if (-not $h) { $results += [pscustomobject]@{ Pagina = "$($ins.Tag)-pagina$page"; Resultado = 'FALLO'; Detalle = 'no aparecio ninguna ventana en 30 s' }; break }
            Start-Sleep -Milliseconds 1500
            $r = Measure-Page $h "$($ins.Tag)-pagina$page"; $results += $r; Write-Host "  pagina ${page}: $($r.Resultado) $($r.Detalle)"
        }
    } finally {
        foreach ($id in (Get-Tree $proc.Id)) { Stop-Process -Id $id -Force -ErrorAction SilentlyContinue }
        Start-Sleep 2
        Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    }
}
$results | Format-Table -AutoSize | Out-String -Width 250 | Write-Host
$results | Export-Csv (Join-Path $dir 'resultados.csv') -NoTypeInformation -Encoding UTF8
Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.Extension -notin '.png', '.csv', '.log' } | Remove-Item -Force -ErrorAction SilentlyContinue
Stop-Transcript | Out-Null
exit $(if (@($results | Where-Object Resultado -eq 'FALLO').Count) { 1 } else { 0 })
