// BrowserPromptHost.cs - Anfitrion minimo que abre una descarga como lo hace un navegador Chromium (Opera, Chrome...):
// ShellExecuteEx SIN SEE_MASK_NOZONECHECKS. Windows comprueba la marca de la web y muestra su dialogo real
// «Advertencia de seguridad de Abrir archivo» (#32770) DENTRO de este proceso, igual que dentro de opera.exe.
// La bateria lo compila en local con el nombre del navegador (opera.exe) en una carpeta temporal para que reciba
// las mismas reglas de cristal por nombre de proceso que el navegador real (Compat.psm1: $WebBrowserApps).
// La bateria siempre cierra el dialogo (= Cancelar). El archivo que abre es ZKDummy.exe, un ejecutable vacio.
// (IAttachmentExecute::Prompt NO sirve: muestra otra variante, «Descarga de archivos».)
// Uso: opera.exe <archivo>
using System;
using System.Runtime.InteropServices;

static class BrowserPromptHost
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct SHELLEXECUTEINFO
    {
        public int cbSize; public uint fMask; public IntPtr hwnd;
        public string lpVerb, lpFile, lpParameters, lpDirectory;
        public int nShow; public IntPtr hInstApp, lpIDList; public string lpClass;
        public IntPtr hkeyClass; public uint dwHotKey; public IntPtr hIcon, hProcess;
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool ShellExecuteEx(ref SHELLEXECUTEINFO i);

    // Como Chromium/Opera: el proceso entero admite el modo oscuro de Windows (uxtheme, ordinales 135/136).
    // Con Windows en oscuro, los dialogos comunes que se abren dentro del navegador salen oscuros.
    [DllImport("uxtheme.dll", EntryPoint = "#135")] static extern int SetPreferredAppMode(int mode);
    [DllImport("uxtheme.dll", EntryPoint = "#136")] static extern void FlushMenuThemes();
    const int AllowDark = 1;

    const uint SEE_MASK_NOASYNC = 0x100;

    [STAThread]
    static int Main(string[] args)
    {
        if (args.Length < 1) return 2;
        try { SetPreferredAppMode(AllowDark); FlushMenuThemes(); } catch (EntryPointNotFoundException) { }
        var i = new SHELLEXECUTEINFO { fMask = SEE_MASK_NOASYNC, lpFile = args[0], nShow = 1 };
        i.cbSize = Marshal.SizeOf(i);
        return ShellExecuteEx(ref i) ? 0 : 1;   // Cancelar en el dialogo -> false (ERROR_CANCELLED)
    }
}
