<#
  Set-ZKMonitorScale.ps1 - lee o cambia AL MOMENTO la escala (100/125/150 %...) de un monitor, sin cerrar sesion, con la
  API de configuracion de pantalla de Windows (DisplayConfigGetDeviceInfo / SetDeviceInfo, tipos -3/-4: los mismos que
  usa Configuracion > Pantalla). Sirve a las pruebas de DPI (pendiente P3) y para devolver la escala original.
  Uso:  .\Set-ZKMonitorScale.ps1                       -> lista monitores y escala actual
        .\Set-ZKMonitorScale.ps1 -Device '\\.\DISPLAY1' -Scale 150
#>
param([string]$Device, [int]$Scale = 0)
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class ZkScale {
  [StructLayout(LayoutKind.Sequential)] public struct LUID { public uint Low; public int High; }
  [StructLayout(LayoutKind.Sequential)] public struct SRC { public LUID adapterId; public uint id; public uint modeIdx; public uint flags; }
  [StructLayout(LayoutKind.Sequential)] public struct TGT { public LUID adapterId; public uint id; public uint modeIdx; public uint tech; public uint rot; public uint scaling; public uint rn; public uint rd; public uint scan; public int avail; public uint flags; }
  [StructLayout(LayoutKind.Sequential)] public struct PATH { public SRC source; public TGT target; public uint flags; }
  [StructLayout(LayoutKind.Sequential)] public struct MODE { public uint infoType; public uint id; public LUID adapterId; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 48)] public byte[] data; }
  [StructLayout(LayoutKind.Sequential)] public struct HDR { public int type; public int size; public LUID adapterId; public uint id; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct SRCNAME { public HDR header; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string gdiName; }
  [StructLayout(LayoutKind.Sequential)] public struct DPIGET { public HDR header; public int minRel; public int curRel; public int maxRel; }
  [StructLayout(LayoutKind.Sequential)] public struct DPISET { public HDR header; public int scaleRel; }
  [DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint flags, out uint np, out uint nm);
  [DllImport("user32.dll")] static extern int QueryDisplayConfig(uint flags, ref uint np, [Out] PATH[] p, ref uint nm, [Out] MODE[] m, IntPtr topo);
  [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref SRCNAME r);
  [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref DPIGET r);
  [DllImport("user32.dll")] static extern int DisplayConfigSetDeviceInfo(ref DPISET r);
  public static readonly int[] Vals = { 100, 125, 150, 175, 200, 225, 250, 300, 350, 400, 450, 500 };
  public static List<string> List() {
    var o = new List<string>(); uint np, nm; GetDisplayConfigBufferSizes(2, out np, out nm);
    var p = new PATH[np]; var m = new MODE[nm]; if (QueryDisplayConfig(2, ref np, p, ref nm, m, IntPtr.Zero) != 0) return o;
    for (int i = 0; i < np; i++) {
      var n = new SRCNAME(); n.header.type = 1; n.header.size = Marshal.SizeOf(typeof(SRCNAME)); n.header.adapterId = p[i].source.adapterId; n.header.id = p[i].source.id;
      DisplayConfigGetDeviceInfo(ref n);
      var g = new DPIGET(); g.header.type = -3; g.header.size = Marshal.SizeOf(typeof(DPIGET)); g.header.adapterId = p[i].source.adapterId; g.header.id = p[i].source.id;
      if (DisplayConfigGetDeviceInfo(ref g) != 0) continue;
      int rec = Math.Abs(g.minRel); int cur = rec + g.curRel; int max = rec + g.maxRel;
      o.Add(string.Format("{0};{1};{2};{3}", n.gdiName, Vals[Math.Min(cur, Vals.Length - 1)], Vals[rec], Vals[Math.Min(max, Vals.Length - 1)]));
    }
    return o;
  }
  public static int Set(string gdi, int percent) {
    uint np, nm; GetDisplayConfigBufferSizes(2, out np, out nm);
    var p = new PATH[np]; var m = new MODE[nm]; QueryDisplayConfig(2, ref np, p, ref nm, m, IntPtr.Zero);
    for (int i = 0; i < np; i++) {
      var n = new SRCNAME(); n.header.type = 1; n.header.size = Marshal.SizeOf(typeof(SRCNAME)); n.header.adapterId = p[i].source.adapterId; n.header.id = p[i].source.id;
      DisplayConfigGetDeviceInfo(ref n); if (!string.Equals(n.gdiName, gdi, StringComparison.OrdinalIgnoreCase)) continue;
      var g = new DPIGET(); g.header.type = -3; g.header.size = Marshal.SizeOf(typeof(DPIGET)); g.header.adapterId = p[i].source.adapterId; g.header.id = p[i].source.id;
      DisplayConfigGetDeviceInfo(ref g);
      int rec = Math.Abs(g.minRel); int idx = Array.IndexOf(Vals, percent); if (idx < 0) return -2;
      int rel = idx - rec; if (rel < g.minRel || rel > g.maxRel) return -3;
      var s = new DPISET(); s.header.type = -4; s.header.size = Marshal.SizeOf(typeof(DPISET)); s.header.adapterId = p[i].source.adapterId; s.header.id = p[i].source.id; s.scaleRel = rel;
      return DisplayConfigSetDeviceInfo(ref s);
    }
    return -1;
  }
}
'@ -ErrorAction SilentlyContinue
if ($Device -and $Scale) {
    $rc = [ZkScale]::Set($Device, $Scale)
    switch ($rc) { 0 { "[OK] $Device -> $Scale %" } -1 { "[XX] No existe el monitor $Device" } -2 { "[XX] Escala no valida: $Scale" } -3 { "[XX] $Device no admite $Scale %" } default { "[XX] Windows devolvio $rc" } }
    Start-Sleep -Milliseconds 1500
}
[ZkScale]::List() | ForEach-Object { $p = $_ -split ';'; [pscustomobject]@{ Monitor = $p[0]; EscalaActual = "$($p[1]) %"; Recomendada = "$($p[2]) %"; Maxima = "$($p[3]) %" } }
