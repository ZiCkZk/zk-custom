// ZKSaveDialog.cs - Abre el dialogo estandar «Guardar como» (GetSaveFileName sin gancho = IFileSaveDialog, #32770 con
// la vista del Explorador DirectUIHWND incrustada) dentro de un proceso FUERA de la lista blanca del cristal.
// BUG-008 (comprobacion): con zk19 el listado salia transparente y la barra inferior lavada en blanco (visto en WhatsApp).
// La bateria lo cierra siempre con WM_CLOSE (= Cancelar): nunca se guarda nada.
// Uso: ZKSaveDialog.exe <carpeta inicial>
using System;
using System.Runtime.InteropServices;

static class ZKSaveDialog
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct OPENFILENAME
    {
        public int lStructSize; public IntPtr hwndOwner, hInstance;
        public string lpstrFilter; public IntPtr lpstrCustomFilter; public int nMaxCustFilter, nFilterIndex;
        public IntPtr lpstrFile; public int nMaxFile; public IntPtr lpstrFileTitle; public int nMaxFileTitle;
        public string lpstrInitialDir, lpstrTitle; public int Flags; public short nFileOffset, nFileExtension;
        public string lpstrDefExt; public IntPtr lCustData, lpfnHook; public string lpTemplateName;
        public IntPtr pvReserved; public int dwReserved, FlagsEx;
    }
    [DllImport("comdlg32.dll", CharSet = CharSet.Unicode)] static extern bool GetSaveFileName(ref OPENFILENAME ofn);
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr v);

    [STAThread]
    static void Main(string[] args)
    {
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
        IntPtr buf = Marshal.AllocHGlobal(520 * 2);
        try
        {
            byte[] init = System.Text.Encoding.Unicode.GetBytes("Documento ZK.txt\0");
            Marshal.Copy(init, 0, buf, init.Length);
            var o = new OPENFILENAME();
            o.lStructSize = Marshal.SizeOf(typeof(OPENFILENAME));
            o.lpstrFilter = "Texto (*.txt)\0*.txt\0\0";
            o.nFilterIndex = 1;
            o.lpstrFile = buf; o.nMaxFile = 520;
            o.lpstrInitialDir = args.Length > 0 ? args[0] : null;
            o.lpstrTitle = "Guardar ZK Prueba";
            o.Flags = 0x00080000 | 0x00000002 | 0x00000800;   // OFN_EXPLORER | OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST
            GetSaveFileName(ref o);
        }
        finally { Marshal.FreeHGlobal(buf); }
    }
}
