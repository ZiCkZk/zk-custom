// ZKImageFixture.cs - Ventana Win32 de clase propia (como PSDialogBox de Photoshop) que pinta IMAGENES con GDI (BUG-004).
// Compilada en local con csc.exe. Uso: ZKImageFixture.exe <geometria.json>
//  - Franjas de 5 colores (negro incluido) con StretchDIBits (DIB de 24 bits): asi pinta Photoshop su campo de color y la barra de tono.
//  - Las mismas franjas con BitBlt desde una DIB de 32 bits con alfa 0 (memoria tipica de una app GDI).
// Con el cristal extendido a toda la ventana, esos pixeles llegan a DWM con alfa 0 y se vuelven transparentes.
// Escribe en <geometria.json> el HWND y los rectangulos de pantalla de cada franja con su color esperado.
using System;
using System.IO;
using System.Text;
using System.Runtime.InteropServices;

static class ZKImageFixture
{
    delegate IntPtr WndProcFn(IntPtr h, uint m, IntPtr w, IntPtr l);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct WNDCLASSEX { public int cbSize; public uint style; public WndProcFn lpfnWndProc; public int cbClsExtra, cbWndExtra; public IntPtr hInstance, hIcon, hCursor, hbrBackground; public string lpszMenuName, lpszClassName; public IntPtr hIconSm; }
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int L, T, R, B; public RECT(int l, int t, int r, int b) { L = l; T = t; R = r; B = b; } }
    [StructLayout(LayoutKind.Sequential)] struct POINT { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] struct MSG { public IntPtr h; public uint m; public IntPtr w, l; public uint t; public POINT p; }
    [StructLayout(LayoutKind.Sequential)] struct PAINTSTRUCT { public IntPtr hdc; public int fErase; public RECT rc; public int fRestore, fIncUpdate; [MarshalAs(UnmanagedType.ByValArray, SizeConst = 32)] public byte[] r; }
    [StructLayout(LayoutKind.Sequential)] struct BITMAPINFOHEADER { public int biSize, biWidth, biHeight; public short biPlanes, biBitCount; public int biCompression, biSizeImage, biXPelsPerMeter, biYPelsPerMeter, biClrUsed, biClrImportant; }

    [DllImport("user32")] static extern bool SetProcessDpiAwarenessContext(IntPtr v);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern ushort RegisterClassEx(ref WNDCLASSEX c);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern IntPtr CreateWindowEx(int ex, string cls, string title, uint style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr p);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern IntPtr DefWindowProc(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32")] static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32")] static extern bool UpdateWindow(IntPtr h);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern int GetMessage(out MSG m, IntPtr h, uint a, uint b);
    [DllImport("user32")] static extern bool TranslateMessage(ref MSG m);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern IntPtr DispatchMessage(ref MSG m);
    [DllImport("user32")] static extern void PostQuitMessage(int c);
    [DllImport("user32")] static extern bool DestroyWindow(IntPtr h);
    [DllImport("user32")] static extern IntPtr BeginPaint(IntPtr h, out PAINTSTRUCT ps);
    [DllImport("user32")] static extern bool EndPaint(IntPtr h, ref PAINTSTRUCT ps);
    [DllImport("user32")] static extern bool ClientToScreen(IntPtr h, ref POINT p);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern int DrawText(IntPtr hdc, string s, int n, ref RECT r, uint f);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern IntPtr LoadCursor(IntPtr i, IntPtr id);
    [DllImport("user32")] static extern uint GetDpiForWindow(IntPtr h);
    [DllImport("gdi32")] static extern int StretchDIBits(IntPtr hdc, int xd, int yd, int wd, int hd, int xs, int ys, int ws, int hs, byte[] bits, ref BITMAPINFOHEADER bi, uint usage, uint rop);
    [DllImport("gdi32")] static extern IntPtr CreateDIBSection(IntPtr hdc, ref BITMAPINFOHEADER bi, uint usage, out IntPtr bits, IntPtr sec, uint off);
    [DllImport("gdi32")] static extern IntPtr CreateCompatibleDC(IntPtr hdc);
    [DllImport("gdi32")] static extern IntPtr SelectObject(IntPtr hdc, IntPtr o);
    [DllImport("gdi32")] static extern bool DeleteObject(IntPtr o);
    [DllImport("gdi32")] static extern bool DeleteDC(IntPtr hdc);
    [DllImport("gdi32")] static extern bool BitBlt(IntPtr d, int x, int y, int w, int h, IntPtr s, int xs, int ys, uint rop);
    [DllImport("gdi32")] static extern int SetBkMode(IntPtr hdc, int m);
    [StructLayout(LayoutKind.Sequential)] struct XFORM { public float eM11, eM12, eM21, eM22, eDx, eDy; }
    [DllImport("gdi32")] static extern int SetGraphicsMode(IntPtr hdc, int m);
    [DllImport("gdi32")] static extern bool SetWorldTransform(IntPtr hdc, ref XFORM x);
    [DllImport("gdi32")] static extern bool ModifyWorldTransform(IntPtr hdc, IntPtr x, uint mode);
    [DllImport("gdi32")] static extern bool StretchBlt(IntPtr d, int x, int y, int w, int h, IntPtr s, int xs, int ys, int ws, int hs, uint rop);
    [DllImport("gdi32", CharSet = CharSet.Unicode)] static extern IntPtr CreateFont(int h, int w, int esc, int ori, int weight, uint it, uint ul, uint so, uint cs, uint op, uint cp, uint q, uint pf, string face);
    [DllImport("kernel32")] static extern IntPtr GetModuleHandle(IntPtr n);

    const uint SRCCOPY = 0x00CC0020, WS_OVERLAPPEDWINDOW = 0x00CF0000;
    // Colores de las franjas. La negra (#000000) es contenido de la imagen: tiene que verse negra, no como cristal
    static readonly int[][] Bands = { new[] { 220, 40, 40 }, new[] { 40, 170, 70 }, new[] { 50, 90, 220 }, new[] { 235, 200, 40 }, new[] { 0, 0, 0 } };
    static readonly string[] BandNames = { "roja", "verde", "azul", "amarilla", "negra" };
    static WndProcFn proc = WndProc;   // referencia viva: el GC no puede recoger el delegado
    static IntPtr font = IntPtr.Zero;
    static int S(int v, IntPtr h) { return (int)(v * GetDpiForWindow(h) / 96); }

    // Zonas en coordenadas de cliente (escaladas por DPI)
    static RECT LabelA(IntPtr h) { return new RECT(S(20, h), S(12, h), S(520, h), S(40, h)); }
    static RECT ImageA(IntPtr h) { return new RECT(S(20, h), S(44, h), S(520, h), S(124, h)); }
    static RECT LabelB(IntPtr h) { return new RECT(S(20, h), S(140, h), S(520, h), S(168, h)); }
    static RECT ImageB(IntPtr h) { return new RECT(S(20, h), S(172, h), S(520, h), S(252, h)); }
    static RECT LabelC(IntPtr h) { return new RECT(S(20, h), S(268, h), S(520, h), S(296, h)); }
    static RECT ImageC(IntPtr h) { return new RECT(S(20, h), S(300, h), S(520, h), S(380, h)); }

    static byte[] Pixels(int w, int hgt, int bpp)
    {
        int stride = ((w * bpp / 8) + 3) & ~3;
        var px = new byte[stride * hgt];
        for (int y = 0; y < hgt; y++)
            for (int x = 0; x < w; x++)
            {
                int[] c = Bands[Math.Min(Bands.Length - 1, x * Bands.Length / w)];
                int i = y * stride + x * bpp / 8;
                px[i] = (byte)c[2]; px[i + 1] = (byte)c[1]; px[i + 2] = (byte)c[0];
                if (bpp == 32) px[i + 3] = 0;   // alfa 0, como cualquier DIB pintada con GDI
            }
        return px;
    }

    static BITMAPINFOHEADER Header(int w, int h, short bpp)
    {
        var bi = new BITMAPINFOHEADER();
        bi.biSize = Marshal.SizeOf(typeof(BITMAPINFOHEADER)); bi.biWidth = w; bi.biHeight = -h; bi.biPlanes = 1; bi.biBitCount = bpp;
        return bi;
    }

    static void Paint(IntPtr h, IntPtr hdc)
    {
        if (font == IntPtr.Zero) font = CreateFont(-S(18, h), 0, 0, 0, 600, 0, 0, 0, 1, 0, 0, 5, 0, "Segoe UI");
        IntPtr oldFont = SelectObject(hdc, font);
        SetBkMode(hdc, 1);
        RECT la = LabelA(h), lb = LabelB(h), a = ImageA(h), b = ImageB(h);
        DrawText(hdc, "Imagen StretchDIBits", -1, ref la, 0x24);
        DrawText(hdc, "Imagen BitBlt", -1, ref lb, 0x24);
        RECT lc = LabelC(h);
        DrawText(hdc, "Imagen Avanzada", -1, ref lc, 0x24);
        SelectObject(hdc, oldFont);

        // 1. StretchDIBits con una DIB de 24 bits (estirada: la fuente es mas pequena que el destino)
        int sw = 80, sh = 8;   // 80 = 5 franjas exactas de 16 px
        var bi = Header(sw, sh, 24);
        StretchDIBits(hdc, a.L, a.T, a.R - a.L, a.B - a.T, 0, 0, sw, sh, Pixels(sw, sh, 24), ref bi, 0, SRCCOPY);

        // 2. BitBlt desde una DIB de 32 bits con alfa 0 seleccionada en un DC de memoria
        int w = b.R - b.L, hh = b.B - b.T;
        var bi32 = Header(w, hh, 32);
        IntPtr bits;
        IntPtr dib = CreateDIBSection(hdc, ref bi32, 0, out bits, IntPtr.Zero, 0);
        if (dib != IntPtr.Zero)
        {
            var px = Pixels(w, hh, 32);
            Marshal.Copy(px, 0, bits, px.Length);
            IntPtr mem = CreateCompatibleDC(hdc);
            IntPtr old = SelectObject(mem, dib);
            BitBlt(hdc, b.L, b.T, w, hh, mem, 0, 0, SRCCOPY);
            SelectObject(mem, old); DeleteDC(mem); DeleteObject(dib);
        }

        // 3. Como Photoshop (PSViewC): GM_ADVANCED con traslacion y StretchBlt estirando desde un DC de memoria
        RECT cc = ImageC(h);
        int cw = 100, ch = 10;
        var bic = Header(cw, ch, 32);
        IntPtr bitsC;
        IntPtr dibC = CreateDIBSection(hdc, ref bic, 0, out bitsC, IntPtr.Zero, 0);
        if (dibC != IntPtr.Zero)
        {
            var pxc = Pixels(cw, ch, 32);
            Marshal.Copy(pxc, 0, bitsC, pxc.Length);
            IntPtr memC = CreateCompatibleDC(hdc);
            IntPtr oldC = SelectObject(memC, dibC);
            SetGraphicsMode(hdc, 2);   // GM_ADVANCED
            var xf = new XFORM { eM11 = 1, eM22 = 1, eDx = cc.L, eDy = cc.T };
            SetWorldTransform(hdc, ref xf);
            StretchBlt(hdc, 0, 0, cc.R - cc.L, cc.B - cc.T, memC, 0, 0, cw, ch, SRCCOPY);
            ModifyWorldTransform(hdc, IntPtr.Zero, 1);   // MWT_IDENTITY
            SetGraphicsMode(hdc, 1);
            SelectObject(memC, oldC); DeleteDC(memC); DeleteObject(dibC);
        }
    }

    static IntPtr WndProc(IntPtr h, uint m, IntPtr w, IntPtr l)
    {
        switch (m)
        {
            case 0x000F: { PAINTSTRUCT ps; IntPtr hdc = BeginPaint(h, out ps); Paint(h, hdc); EndPaint(h, ref ps); return IntPtr.Zero; }
            case 0x0010: DestroyWindow(h); return IntPtr.Zero;              // WM_CLOSE
            case 0x0002: PostQuitMessage(0); return IntPtr.Zero;            // WM_DESTROY
        }
        return DefWindowProc(h, m, w, l);
    }

    static string Rect(IntPtr h, RECT r, int band, string kind, string color)
    {
        int bw = (r.R - r.L) / Bands.Length;
        var p = new POINT { X = r.L + band * bw, Y = r.T };
        ClientToScreen(h, ref p);
        return string.Format("[{0},{1},{2},{3},\"{4}\",\"{5}\"]", p.X, p.Y, bw, r.B - r.T, kind, color);
    }

    static int Main(string[] args)
    {
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { }
        IntPtr inst = GetModuleHandle(IntPtr.Zero);
        var wc = new WNDCLASSEX();
        wc.cbSize = Marshal.SizeOf(typeof(WNDCLASSEX)); wc.lpfnWndProc = proc; wc.hInstance = inst;
        wc.hCursor = LoadCursor(IntPtr.Zero, new IntPtr(32512)); wc.hbrBackground = new IntPtr(5 + 1);   // COLOR_WINDOW + 1
        wc.lpszClassName = "ZKImageFixture";
        if (RegisterClassEx(ref wc) == 0) return 2;
        IntPtr hwnd = CreateWindowEx(0, "ZKImageFixture", "Prueba imagen ZK", WS_OVERLAPPEDWINDOW, 200, 200, 600, 470, IntPtr.Zero, IntPtr.Zero, inst, IntPtr.Zero);
        if (hwnd == IntPtr.Zero) return 3;
        // Tamano en pixeles fisicos segun el DPI real de la ventana
        ShowWindow(hwnd, 1); UpdateWindow(hwnd);
        if (args.Length > 0)
        {
            var sb = new StringBuilder();
            sb.Append("{\"hwnd\":").Append(hwnd.ToInt64()).Append(",\"controls\":{");
            bool first = true;
            for (int i = 0; i < Bands.Length; i++)
            {
                string hex = string.Format("#{0:X2}{1:X2}{2:X2}", Bands[i][0], Bands[i][1], Bands[i][2]);
                if (!first) sb.Append(','); first = false;
                sb.Append("\"StretchDIBits ").Append(BandNames[i]).Append("\":").Append(Rect(hwnd, ImageA(hwnd), i, "image", hex));
                sb.Append(",\"BitBlt ").Append(BandNames[i]).Append("\":").Append(Rect(hwnd, ImageB(hwnd), i, "image", hex));
                sb.Append(",\"Avanzada ").Append(BandNames[i]).Append("\":").Append(Rect(hwnd, ImageC(hwnd), i, "image", hex));
            }
            sb.Append("}}");
            File.WriteAllText(args[0], sb.ToString(), new UTF8Encoding(false));
        }
        MSG msg;
        while (GetMessage(out msg, IntPtr.Zero, 0, 0) > 0) { TranslateMessage(ref msg); DispatchMessage(ref msg); }
        return 0;
    }
}
