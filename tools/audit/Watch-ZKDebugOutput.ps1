<#
  Watch-ZKDebugOutput.ps1 - escucha OutputDebugString de los procesos de la sesion (el mismo bufer DBWIN que usa
  DebugView) durante -Seconds y lo guarda en -OutFile ("pid<TAB>texto" por linea). Sin descargas ni administrador:
  se ejecuta con el usuario normal para que explorer.exe (integridad media) pueda escribir en el bufer.
  Lo usa la prueba de registros XAML de los estilos de Windhawk (pendiente P4).
#>
param([int]$Seconds = 60, [Parameter(Mandatory)][string]$OutFile, [string]$StopOn = '', [string]$KeepOnly = '')
Add-Type -TypeDefinition @'
using System; using System.IO; using System.Text; using System.Threading; using System.Runtime.InteropServices;
public static class ZkDbwin {
  [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr CreateEvent(IntPtr sa, bool manual, bool initial, string name);
  [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr CreateFileMapping(IntPtr h, IntPtr sa, uint prot, uint hi, uint lo, string name);
  [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr MapViewOfFile(IntPtr h, uint access, uint hi, uint lo, UIntPtr n);
  [DllImport("kernel32.dll")] static extern bool UnmapViewOfFile(IntPtr p);
  [DllImport("kernel32.dll")] static extern bool SetEvent(IntPtr h);
  [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  public static string Run(int seconds, string path, string stopOn, string keepOnly) {
    IntPtr ready = CreateEvent(IntPtr.Zero, false, false, "DBWIN_BUFFER_READY");
    if (Marshal.GetLastWin32Error() == 183) { CloseHandle(ready); return "ocupado: otro depurador (DebugView, Visual Studio) ya escucha DBWIN"; }
    IntPtr data = CreateEvent(IntPtr.Zero, false, false, "DBWIN_DATA_READY");
    IntPtr map = CreateFileMapping(new IntPtr(-1), IntPtr.Zero, 4, 0, 4096, "DBWIN_BUFFER");
    IntPtr view = MapViewOfFile(map, 4, 0, 0, new UIntPtr(4096));
    int n = 0; var end = DateTime.UtcNow.AddSeconds(seconds);
    using (var w = new StreamWriter(path, false, new UTF8Encoding(false))) {
      while (DateTime.UtcNow < end) {
        SetEvent(ready);
        if (WaitForSingleObject(data, 500) != 0) continue;
        int pid = Marshal.ReadInt32(view);
        string s = Marshal.PtrToStringAnsi(new IntPtr(view.ToInt64() + 4));
        if (!string.IsNullOrEmpty(keepOnly) && (s == null || (s.IndexOf(keepOnly) < 0 && s.IndexOf("ZKROUND") < 0))) continue;
        w.WriteLine(pid + "\t" + (s ?? "").TrimEnd('\r', '\n')); n++;
        if (!string.IsNullOrEmpty(stopOn) && s != null && s.Contains(stopOn)) break;
      }
    }
    UnmapViewOfFile(view); CloseHandle(map); CloseHandle(data); CloseHandle(ready);
    return "ok: " + n + " mensajes";
  }
}
'@
[ZkDbwin]::Run($Seconds, $OutFile, $StopOn, $KeepOnly)
