# Mide (elevado) el contraste del texto blanco de un cuadro de mensaje con cristal sobre un fondo BLANCO (peor caso de un
# fondo animado claro) para varias opacidades del tinte. Restaura los ajustes exactos del mod al terminar.
param([string[]]$Alphas = @('3A', '70', '90', 'A0', 'B0'), [string]$OutDir = (Join-Path (Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent) 'cache\selftest\glass-tint'))
# Uso (elevado y SIN usar el PC durante ~1 min): Measure-TintWorstCase.ps1 -Alphas 3A,B0. Resultados en cache\selftest\glass-tint.
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$Out = Join-Path $OutDir 'tint-results.csv'
$testExe = Join-Path $env:TEMP 'zkdialogtest.exe'
if (-not (Test-Path -LiteralPath $testExe)) { & "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe "/out:$testExe" /r:System.Windows.Forms.dll /r:System.Drawing.dll (Join-Path $PSScriptRoot 'ZkDialogTest.cs') | Out-Null }
$ErrorActionPreference = 'Continue'
$Alphas = @($Alphas | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
$cli = Join-Path $env:ProgramFiles 'Windhawk\windhawk-cli.exe'
$mod = 'local@translucent-windows'
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class ZkT { [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
 [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string t);
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out RECT r, int s);
 [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); }
'@
[void][ZkT]::SetProcessDPIAware()
function Lum([Drawing.Color]$c) { $f = { param($v) $v = $v / 255.0; if ($v -le 0.04045) { $v / 12.92 } else { [Math]::Pow(($v + 0.055) / 1.055, 2.4) } }; 0.2126 * (& $f $c.R) + 0.7152 * (& $f $c.G) + 0.0722 * (& $f $c.B) }
$backup = Join-Path $OutDir 'tw-settings-before-tint.json'
$orig = (& $cli mod settings get $mod --json | ConvertFrom-Json).data.settings
$orig | ConvertTo-Json -Depth 5 | Set-Content $backup -Encoding UTF8
$keys = @($orig.PSObject.Properties.Name | Where-Object { $_ -like '*AccentBlurBehind' })
$rows = New-Object Collections.ArrayList
$white = $null
try {
    foreach ($a in $Alphas) {
        $pairs = @($keys | ForEach-Object { "$_=$a" + '232323' })
        & $cli mod settings set $mod @pairs 2>&1 | Out-Null
        Start-Sleep 4
        $p = Start-Process $testExe -ArgumentList 'white' -PassThru
        Start-Sleep 3
        $h = [IntPtr]::Zero; for ($k = 0; $k -lt 20 -and $h -eq [IntPtr]::Zero; $k++) { Start-Sleep -Milliseconds 500; $h = [ZkT]::FindWindow('#32770', 'Prueba ZK') }
        if ($h -eq [IntPtr]::Zero) { [void]$rows.Add([pscustomobject]@{ Alpha = $a; FondoLum = ''; TextoLum = ''; Contraste = 'sin ventana' }); Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; continue }
        [void][ZkT]::SetForegroundWindow($h); Start-Sleep 1
        $r = New-Object ZkT+RECT; [void][ZkT]::DwmGetWindowAttribute($h, 9, [ref]$r, 16)
        $w = $r.R - $r.L; $hh = $r.B - $r.T
        $bmp = New-Object Drawing.Bitmap $w, $hh; $g = [Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($r.L, $r.T, 0, 0, (New-Object Drawing.Size $w, $hh)); $g.Dispose()
        $bmp.Save((Join-Path $OutDir "tint-$a.png"), [Drawing.Imaging.ImageFormat]::Png)
        # Zona del texto del mensaje: franja central superior (sin botones ni barra de titulo)
        $ls = New-Object Collections.Generic.List[double]
        for ($y = [int]($hh * 0.30); $y -lt [int]($hh * 0.60); $y += 1) { for ($x = [int]($w * 0.20); $x -lt [int]($w * 0.90); $x += 2) { $ls.Add((Lum $bmp.GetPixel($x, $y))) } }
        $bmp.Dispose(); $arr = $ls.ToArray(); [Array]::Sort($arr)
        $bg = $arr[[int]($arr.Length * 0.5)]; $ink = $arr[[int]($arr.Length * 0.995)]
        $cr = [Math]::Round(((([Math]::Max($bg, $ink)) + 0.05) / (([Math]::Min($bg, $ink)) + 0.05)), 2)
        [void]$rows.Add([pscustomobject]@{ Alpha = $a; FondoLum = [Math]::Round($bg, 3); TextoLum = [Math]::Round($ink, 3); Contraste = $cr })
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    }
} finally {
    if ($white) { Stop-Process -Id $white.Id -Force -ErrorAction SilentlyContinue }
    $tmp = Join-Path $env:TEMP 'zk-tw-restore.json'
    [IO.File]::WriteAllText($tmp, ($orig | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false)))
    & $cli mod settings write $mod $tmp 2>&1 | Out-Null
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    $now = (& $cli mod settings get $mod --json | ConvertFrom-Json).data.settings | ConvertTo-Json -Compress
    "restaurado identico: $((($orig | ConvertTo-Json -Compress)) -eq $now)" | Set-Content (Join-Path $OutDir 'tint-restore.txt')
    $rows | Export-Csv $Out -NoTypeInformation -Encoding UTF8
}
