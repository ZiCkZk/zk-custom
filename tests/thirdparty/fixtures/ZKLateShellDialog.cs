// ZKLateShellDialog.cs - V2-007: dialogo #32770 que pinta su fondo OSCURO desde el primer mensaje (antes del primer
// muestreo del mod, 250 ms) y monta a los ~600 ms un hijo WS_VISIBLE de clase SHELLDLL_DefView, como un dialogo de
// archivo en modo oscuro que incrusta la vista del Explorador tarde. Proceso FUERA de la lista blanca del cristal.
// Con zk21 la familia se promueve a cristal en el primer tick y no vuelve atras al aparecer la vista: el interior
// queda translucido. Lo correcto es opaco (BUG-008: un #32770 con la vista del Explorador nunca lleva cristal).
// La "vista" pinta NEGRO PURO (0,0,0): opaca se ve negra sobre cualquier fondo; con el cristal del mod el negro es
// alfa 0 y deja ver lo de detras. Asi la medida negro/blanco de la bateria distingue el estado de la ventana.
// La bateria lo cierra con WM_CLOSE (= Cancelar).
// Uso: ZKLateShellDialog.exe [retardo de la vista en ms, 600 por defecto; 0 = vista desde WM_INITDIALOG (control)]
using System;
using System.Runtime.InteropServices;

static class ZKLateShellDialog
{
    delegate IntPtr DlgProc(IntPtr h, uint m, IntPtr w, IntPtr l);
    delegate IntPtr WndProc(IntPtr h, uint m, IntPtr w, IntPtr l);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct WNDCLASS { public uint style; public WndProc lpfnWndProc; public int cbClsExtra, cbWndExtra; public IntPtr hInstance, hIcon, hCursor, hbrBackground; public string lpszMenuName, lpszClassName; }
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] struct MSG { public IntPtr hwnd; public uint message; public IntPtr wParam, lParam; public uint time; public int x, y; }
    [StructLayout(LayoutKind.Sequential)] struct PAINTSTRUCT { public IntPtr hdc; public int fErase; public RECT rc; public int fRestore, fIncUpdate; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 32)] public byte[] rgb; }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateDialogIndirectParam(IntPtr hInst, IntPtr tmpl, IntPtr parent, DlgProc proc, IntPtr init);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateWindowEx(int ex, string cls, string name, int style, int x, int y, int w, int h, IntPtr parent, IntPtr id, IntPtr inst, IntPtr p);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern ushort RegisterClass(ref WNDCLASS wc);
    [DllImport("user32.dll")] static extern IntPtr DefWindowProc(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr h);
    [DllImport("user32.dll")] static extern void PostQuitMessage(int code);
    [DllImport("user32.dll")] static extern int GetMessage(out MSG m, IntPtr h, uint a, uint b);
    [DllImport("user32.dll")] static extern bool IsDialogMessage(IntPtr h, ref MSG m);
    [DllImport("user32.dll")] static extern bool TranslateMessage(ref MSG m);
    [DllImport("user32.dll")] static extern IntPtr DispatchMessage(ref MSG m);
    [DllImport("user32.dll")] static extern IntPtr SetTimer(IntPtr h, IntPtr id, uint ms, IntPtr f);
    [DllImport("user32.dll")] static extern bool KillTimer(IntPtr h, IntPtr id);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern bool MoveWindow(IntPtr h, int x, int y, int w, int hh, bool repaint);
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr BeginPaint(IntPtr h, out PAINTSTRUCT ps);
    [DllImport("user32.dll")] static extern bool EndPaint(IntPtr h, ref PAINTSTRUCT ps);
    [DllImport("user32.dll")] static extern int FillRect(IntPtr dc, ref RECT r, IntPtr br);
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr v);
    [DllImport("gdi32.dll")] static extern IntPtr CreateSolidBrush(int rgb);
    [DllImport("gdi32.dll")] static extern IntPtr GetStockObject(int i);
    [DllImport("gdi32.dll")] static extern int SetTextColor(IntPtr dc, int rgb);
    [DllImport("gdi32.dll")] static extern int SetBkColor(IntPtr dc, int rgb);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
    [DllImport("gdi32.dll", CharSet = CharSet.Unicode)] static extern bool TextOut(IntPtr dc, int x, int y, string s, int n);
    [DllImport("gdi32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateFont(int h, int w, int e, int o, int weight, uint i, uint u, uint s, uint cs, uint op, uint cp, uint q, uint pf, string face);

    const uint WM_INITDIALOG = 0x0110, WM_COMMAND = 0x0111, WM_TIMER = 0x0113, WM_CLOSE = 0x0010, WM_SIZE = 0x0005,
               WM_PAINT = 0x000F, WM_ERASEBKGND = 0x0014, WM_SETFONT = 0x0030, WM_DESTROY = 0x0002,
               WM_CTLCOLORDLG = 0x0136, WM_CTLCOLORSTATIC = 0x0138, WM_CTLCOLORBTN = 0x0135;
    const int WS_CHILD = 0x40000000, WS_VISIBLE = 0x10000000, WS_TABSTOP = 0x00010000, WS_CAPTION = 0x00C00000,
              WS_SYSMENU = 0x00080000, WS_POPUP = unchecked((int)0x80000000), DS_MODALFRAME = 0x80, DS_CENTER = 0x0800;
    const int DARK = 0x202020, LIGHT = 0xF0F0F0;   // COLORREF 0x00BBGGRR

    static readonly DlgProc Dlg = DialogProc;      // referencias vivas: el GC no puede recoger los delegados
    static readonly WndProc View = ViewProc;
    static IntPtr g_dark, g_black, g_font, g_label, g_cancel, g_view;
    static uint g_delay = 600;

    static IntPtr DialogProc(IntPtr h, uint m, IntPtr w, IntPtr l)
    {
        switch (m)
        {
            case WM_INITDIALOG:
                g_label = CreateWindowEx(0, "STATIC", "Dialogo tardio ZK", WS_CHILD | WS_VISIBLE, 20, 16, 420, 28, h, new IntPtr(100), IntPtr.Zero, IntPtr.Zero);
                g_cancel = CreateWindowEx(0, "BUTTON", "Cancelar", WS_CHILD | WS_VISIBLE | WS_TABSTOP, 0, 0, 120, 34, h, new IntPtr(2), IntPtr.Zero, IntPtr.Zero);
                SendMessage(g_label, WM_SETFONT, g_font, new IntPtr(1)); SendMessage(g_cancel, WM_SETFONT, g_font, new IntPtr(1));
                if (g_delay == 0) MountView(h);
                Layout(h);
                if (g_delay > 0) SetTimer(h, new IntPtr(1), g_delay, IntPtr.Zero);   // la vista del Explorador llega tarde
                return new IntPtr(1);
            case WM_TIMER:
                KillTimer(h, new IntPtr(1));
                MountView(h);
                Layout(h);
                return new IntPtr(1);
            case WM_SIZE: Layout(h); return IntPtr.Zero;
            case WM_CTLCOLORDLG: return g_dark;   // fondo oscuro desde el primer pintado
            case WM_CTLCOLORSTATIC:
            case WM_CTLCOLORBTN:
                SetTextColor(w, LIGHT); SetBkColor(w, DARK); return g_dark;
            case WM_COMMAND:
                if ((w.ToInt64() & 0xFFFF) == 2) DestroyWindow(h);
                return new IntPtr(1);
            case WM_CLOSE: DestroyWindow(h); return new IntPtr(1);
            case WM_DESTROY: PostQuitMessage(0); return IntPtr.Zero;
        }
        return IntPtr.Zero;
    }

    static void MountView(IntPtr h)
    {
        g_view = CreateWindowEx(0, "SHELLDLL_DefView", "", WS_CHILD | WS_VISIBLE, 0, 0, 10, 10, h, new IntPtr(200), IntPtr.Zero, IntPtr.Zero);
    }

    static void Layout(IntPtr h)
    {
        RECT rc; GetClientRect(h, out rc);
        if (g_cancel != IntPtr.Zero) MoveWindow(g_cancel, rc.Right - 140, rc.Bottom - 50, 120, 34, true);
        if (g_view != IntPtr.Zero) MoveWindow(g_view, 20, 56, Math.Max(10, rc.Right - 40), Math.Max(10, rc.Bottom - 56 - 64), true);
    }

    static IntPtr ViewProc(IntPtr h, uint m, IntPtr w, IntPtr l)
    {
        if (m == WM_ERASEBKGND) return new IntPtr(1);
        if (m == WM_PAINT)
        {
            PAINTSTRUCT ps; IntPtr dc = BeginPaint(h, out ps);
            RECT rc; GetClientRect(h, out rc);
            FillRect(dc, ref rc, g_black);
            SelectObject(dc, g_font); SetTextColor(dc, LIGHT); SetBkColor(dc, 0);
            TextOut(dc, 12, 10, "Vista ZK", 8);
            EndPaint(h, ref ps);
            return IntPtr.Zero;
        }
        return DefWindowProc(h, m, w, l);
    }

    // DLGTEMPLATE en memoria sin controles (se crean en WM_INITDIALOG): estilo, estilo ext., cdit, x, y, cx, cy,
    // menu 0, clase 0 (= #32770) y titulo
    static IntPtr BuildTemplate(string title)
    {
        var b = new System.Collections.Generic.List<byte>();
        Action<int> dw = v => b.AddRange(BitConverter.GetBytes(v));
        Action<short> wd = v => b.AddRange(BitConverter.GetBytes(v));
        dw(WS_POPUP | WS_CAPTION | WS_SYSMENU | DS_MODALFRAME | DS_CENTER); dw(0);
        wd(0); wd(0); wd(0); wd(380); wd(240);
        wd(0); wd(0);
        b.AddRange(System.Text.Encoding.Unicode.GetBytes(title + "\0"));
        IntPtr p = Marshal.AllocHGlobal(b.Count + 8);
        Marshal.Copy(b.ToArray(), 0, p, b.Count);
        return p;
    }

    [STAThread]
    static void Main(string[] args)
    {
        uint d; if (args.Length > 0 && uint.TryParse(args[0], out d)) g_delay = d;
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
        g_dark = CreateSolidBrush(DARK); g_black = GetStockObject(4);   // BLACK_BRUSH
        g_font = CreateFont(-18, 0, 0, 0, 400, 0, 0, 0, 1, 0, 0, 5, 0, "Segoe UI");
        var wc = new WNDCLASS { lpfnWndProc = View, lpszClassName = "SHELLDLL_DefView" };
        RegisterClass(ref wc);
        IntPtr tmpl = BuildTemplate("Tardio ZK Prueba");
        IntPtr dlg = CreateDialogIndirectParam(IntPtr.Zero, tmpl, IntPtr.Zero, Dlg, IntPtr.Zero);
        Marshal.FreeHGlobal(tmpl);
        if (dlg == IntPtr.Zero) return;
        ShowWindow(dlg, 5);
        MSG msg;
        while (GetMessage(out msg, IntPtr.Zero, 0, 0) > 0)
        {
            if (IsDialogMessage(dlg, ref msg)) continue;
            TranslateMessage(ref msg); DispatchMessage(ref msg);
        }
        GC.KeepAlive(Dlg); GC.KeepAlive(View);
    }
}
