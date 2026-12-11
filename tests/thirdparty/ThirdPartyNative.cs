// ThirdPartyNative.cs - Motor nativo de la bateria de apps de terceros con cristal (Add-Type, sin binarios).
// - Ventanas: enumeracion por proceso/clase, estilos, DWMWA_EXTENDED_FRAME_BOUNDS, orden Z y cierre.
// - Fondo controlado: ventana de color solido colocada justo debajo de la app evaluada.
// - Captura de la PANTALLA COMPUESTA (CopyFromScreen): es lo que ve el usuario, con el cristal de DWM.
//   Nunca PrintWindow: dibuja la ventana sin la composicion y oculta los fallos de cristal.
// - Metricas: desborde del marco (halo) y contraste de los bordes de los controles.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

namespace ZKThird
{
    public struct RECT { public int L, T, R, B; public Rectangle ToRect() { return Rectangle.FromLTRB(L, T, R, B); } }

    public sealed class WinInfo
    {
        public IntPtr Hwnd; public uint Pid; public string Class; public string Title;
        public Rectangle WindowRect; public Rectangle FrameBounds; public long Style; public long ExStyle;
        public bool IsPopup { get { return (Style & 0x80000000L) != 0; } }
        public bool HasCaption { get { return (Style & 0x00C00000L) == 0x00C00000L; } }
    }

    public static class Native
    {
        delegate bool EnumProc(IntPtr h, IntPtr l);
        [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
        [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, EnumProc p, IntPtr l);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
        [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] static extern IntPtr GetWindowLongPtr(IntPtr h, int i);
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint f);
        [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr c);
        [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attr, out RECT r, int size);
        [DllImport("dwmapi.dll", EntryPoint = "DwmGetWindowAttribute")] static extern int DwmGetWindowAttributeInt(IntPtr h, int attr, out int v, int size);

        static readonly IntPtr TOPMOST = new IntPtr(-1), NOTOPMOST = new IntPtr(-2);
        const uint NOSIZE = 0x1, NOMOVE = 0x2, NOACTIVATE = 0x10, SHOWWINDOW = 0x40;

        // Debe llamarse antes de crear cualquier ventana: coordenadas y capturas en pixeles fisicos reales
        public static bool EnablePerMonitorDpi() { try { return SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch { return false; } }

        public static WinInfo Describe(IntPtr h)
        {
            var w = new WinInfo { Hwnd = h };
            GetWindowThreadProcessId(h, out w.Pid);
            var s = new StringBuilder(256); GetClassName(h, s, 256); w.Class = s.ToString();
            s.Clear(); GetWindowText(h, s, 256); w.Title = s.ToString();
            RECT r; if (GetWindowRect(h, out r)) w.WindowRect = r.ToRect();
            RECT f; w.FrameBounds = DwmGetWindowAttribute(h, 9, out f, Marshal.SizeOf(typeof(RECT))) == 0 ? f.ToRect() : w.WindowRect;
            w.Style = GetWindowLongPtr(h, -16).ToInt64() & 0xFFFFFFFFL;
            w.ExStyle = GetWindowLongPtr(h, -20).ToInt64() & 0xFFFFFFFFL;
            return w;
        }

        // V2-010: DWMWA_SYSTEMBACKDROP_TYPE (38) de la ventana, solo lectura. Devuelve {HRESULT, valor}; valor -1 si fallo.
        public static int[] BackdropType(IntPtr h)
        {
            int v; int hr = DwmGetWindowAttributeInt(h, 38, out v, 4);
            return new int[] { hr, hr == 0 ? v : -1 };
        }

        public static List<WinInfo> TopWindows(uint pid, string cls)
        {
            var o = new List<WinInfo>();
            EnumWindows((h, l) => {
                if (!IsWindowVisible(h)) return true;
                var w = Describe(h);
                if ((pid == 0 || w.Pid == pid) && (string.IsNullOrEmpty(cls) || w.Class == cls)) o.Add(w);
                return true;
            }, IntPtr.Zero);
            return o;
        }

        public static List<WinInfo> Children(IntPtr parent)
        {
            var o = new List<WinInfo>();
            EnumChildWindows(parent, (h, l) => { if (IsWindowVisible(h)) o.Add(Describe(h)); return true; }, IntPtr.Zero);
            return o;
        }

        public static bool Alive(IntPtr h) { return IsWindow(h); }
        public static void Move(IntPtr h, int x, int y, int cx, int cy)
        {
            uint f = NOACTIVATE | SHOWWINDOW | (cx <= 0 ? NOSIZE : 0u);
            SetWindowPos(h, IntPtr.Zero, x, y, cx, cy, f | 0x4 /*NOZORDER*/);
        }
        public static void Close(IntPtr h) { PostMessage(h, 0x0010 /*WM_CLOSE*/, IntPtr.Zero, IntPtr.Zero); }

        // Coloca la app delante de todo y el fondo solido justo debajo de ella
        public static void Stack(IntPtr target, IntPtr backdrop)
        {
            SetWindowPos(target, TOPMOST, 0, 0, 0, 0, NOMOVE | NOSIZE | SHOWWINDOW);
            SetWindowPos(backdrop, target, 0, 0, 0, 0, NOMOVE | NOSIZE | NOACTIVATE | SHOWWINDOW);
        }
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
        [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr h);
        [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a, uint b, bool attach);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr pid);
        [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();

        // Acrilico y Mica solo se pintan en la ventana ACTIVA (inactiva = color solido de respaldo): sin activarla,
        // el resultado dependeria de donde tenga el foco el usuario. Devuelve si la ventana quedo realmente activa.
        public static bool Activate(IntPtr h)
        {
            if (GetForegroundWindow() == h) return true;
            uint me = GetCurrentThreadId(), fg = GetWindowThreadProcessId(GetForegroundWindow(), IntPtr.Zero);
            bool attached = fg != 0 && fg != me && AttachThreadInput(me, fg, true);
            try { BringWindowToTop(h); SetForegroundWindow(h); }
            finally { if (attached) AttachThreadInput(me, fg, false); }
            return GetForegroundWindow() == h;
        }
        public static bool IsActive(IntPtr h) { return GetForegroundWindow() == h; }

        public static void Unstack(IntPtr target) { SetWindowPos(target, NOTOPMOST, 0, 0, 0, 0, NOMOVE | NOSIZE | NOACTIVATE); }

        public static void Pump(int ms)
        {
            var until = DateTime.UtcNow.AddMilliseconds(ms);
            while (DateTime.UtcNow < until) { Application.DoEvents(); System.Threading.Thread.Sleep(15); }
        }

        public static Bitmap CaptureScreen(Rectangle r)
        {
            var bmp = new Bitmap(Math.Max(1, r.Width), Math.Max(1, r.Height));
            using (var g = Graphics.FromImage(bmp)) g.CopyFromScreen(r.Left, r.Top, 0, 0, bmp.Size);
            return bmp;
        }

        public static Bitmap Upscale(Bitmap src, int factor)
        {
            var bmp = new Bitmap(src.Width * factor, src.Height * factor);
            using (var g = Graphics.FromImage(bmp)) { g.InterpolationMode = InterpolationMode.HighQualityBicubic; g.DrawImage(src, 0, 0, bmp.Width, bmp.Height); }
            return bmp;
        }

        // Negativo de la captura (BUG-005): el OCR de Windows se salta a veces el texto claro dentro de botones
        // enmarcados sobre fondo oscuro; en negativo (texto oscuro sobre claro) lo reconoce.
        public static Bitmap Invert(Bitmap src)
        {
            var bmp = new Bitmap(src.Width, src.Height);
            var m = new System.Drawing.Imaging.ColorMatrix(new float[][] {
                new float[] { -1, 0, 0, 0, 0 }, new float[] { 0, -1, 0, 0, 0 }, new float[] { 0, 0, -1, 0, 0 },
                new float[] { 0, 0, 0, 1, 0 }, new float[] { 1, 1, 1, 0, 1 } });
            using (var ia = new System.Drawing.Imaging.ImageAttributes())
            using (var g = Graphics.FromImage(bmp))
            {
                ia.SetColorMatrix(m);
                g.DrawImage(src, new Rectangle(0, 0, src.Width, src.Height), 0, 0, src.Width, src.Height, GraphicsUnit.Pixel, ia);
            }
            return bmp;
        }
    }

    // Ventana de fondo de color solido, sin borde ni sombra, que no aparece en la barra de tareas
    public sealed class Backdrop : Form
    {
        public Backdrop(Color c, Rectangle r)
        {
            FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual;
            BackColor = c; Bounds = r; TopMost = true; Text = "ZK Backdrop";
        }
        protected override bool ShowWithoutActivation { get { return true; } }
    }

    public static class Metrics
    {
        public static double Lum(Color c)
        {
            Func<int, double> f = v => { double x = v / 255.0; return x <= 0.03928 ? x / 12.92 : Math.Pow((x + 0.055) / 1.055, 2.4); };
            return 0.2126 * f(c.R) + 0.7152 * f(c.G) + 0.0722 * f(c.B);
        }
        static double Ratio(double a, double b) { return (Math.Max(a, b) + 0.05) / (Math.Min(a, b) + 0.05); }

        static double Median(List<double> v) { if (v.Count == 0) return 0; v.Sort(); return v[v.Count / 2]; }

        // Fraccion de pixeles del anillo exterior al marco DWM (de gap a gap+band px) que NO son el color del fondo.
        // Sobre fondo negro la sombra de DWM es invisible: lo que aparezca ahi es cristal que se desborda.
        public static double HaloOverflow(Bitmap bmp, Rectangle frameLocal, int gap, int band, double lumLimit)
        {
            int n = 0, bad = 0;
            var outer = Rectangle.Inflate(frameLocal, gap + band, gap + band);
            var inner = Rectangle.Inflate(frameLocal, gap, gap);
            for (int y = Math.Max(0, outer.Top); y < Math.Min(bmp.Height, outer.Bottom); y++)
                for (int x = Math.Max(0, outer.Left); x < Math.Min(bmp.Width, outer.Right); x++)
                {
                    if (inner.Contains(x, y)) continue;
                    n++; if (Lum(bmp.GetPixel(x, y)) > lumLimit) bad++;
                }
            return n == 0 ? 0 : (double)bad / n;
        }

        // Contraste WCAG entre la franja interior del borde del control y la franja exterior pegada a el.
        // Devuelve el maximo de los 4 lados: un control visible tiene al menos un borde que se distingue del fondo.
        public static double EdgeContrast(Bitmap bmp, Rectangle c, int band)
        {
            double best = 1.0;
            for (int side = 0; side < 4; side++)
            {
                // Fondo exterior: franja de 'band' px separada 2 px del control
                var outside = new List<double>();
                var lines = new List<List<double>>();
                for (int k = 0; k < band; k++)
                {
                    var line = new List<double>();
                    if (side < 2)
                    {   // arriba / abajo
                        int yi = side == 0 ? c.Top + k : c.Bottom - 1 - k, yo = side == 0 ? c.Top - 2 - k : c.Bottom + 1 + k;
                        for (int x = c.Left + band; x < c.Right - band; x++) { Add(bmp, x, yi, line); Add(bmp, x, yo, outside); }
                    }
                    else
                    {   // izquierda / derecha
                        int xi = side == 2 ? c.Left + k : c.Right - 1 - k, xo = side == 2 ? c.Left - 2 - k : c.Right + 1 + k;
                        for (int y = c.Top + band; y < c.Bottom - band; y++) { Add(bmp, xi, y, line); Add(bmp, xo, y, outside); }
                    }
                    lines.Add(line);
                }
                if (outside.Count == 0) continue;
                double bg = Median(outside);
                // Cada linea de profundidad por separado: un borde de 1 px no se pierde en la mediana
                foreach (var line in lines) if (line.Count > 0) best = Math.Max(best, Ratio(Median(line), bg));
            }
            return Math.Round(best, 2);
        }
        // Contraste entre la "tinta" de una zona (texto, marca de una casilla) y su fondo.
        // ring > 0: fondo = mediana del anillo exterior (marcas pequeñas); ring = 0: fondo = mediana interior (texto).
        // Tinta = el pixel en el percentil 99 de distancia al fondo: con textos cortos en cajas anchas la tinta
        // ocupa solo un 2-5 % de la caja (el percentil 97 caia en el antialiasing y subestimaba el contraste).
        public static double InkContrast(Bitmap bmp, Rectangle r, int ring)
        {
            var inside = new List<double>(); var bgList = new List<double>();
            for (int y = r.Top; y < r.Bottom; y++) for (int x = r.Left; x < r.Right; x++) Add(bmp, x, y, inside);
            if (inside.Count == 0) return 1.0;
            if (ring > 0)
            {
                var outer = Rectangle.Inflate(r, 2 + ring, 2 + ring); var gap = Rectangle.Inflate(r, 2, 2);
                for (int y = outer.Top; y < outer.Bottom; y++) for (int x = outer.Left; x < outer.Right; x++) if (!gap.Contains(x, y)) Add(bmp, x, y, bgList);
            }
            double bg = Median(bgList.Count > 0 ? bgList : new List<double>(inside));
            var dist = new List<double>(inside.Count);
            foreach (var l in inside) dist.Add(Math.Abs(l - bg));
            var order = new List<int>(); for (int i = 0; i < inside.Count; i++) order.Add(i);
            order.Sort((a, b) => dist[a].CompareTo(dist[b]));
            double ink = inside[order[Math.Min(order.Count - 1, (int)(order.Count * 0.99))]];
            return Math.Round(Ratio(ink, bg), 2);
        }

        // Fraccion (0-1) de pixeles de la zona (sin 'inset' px de cada borde) cuyo color coincide con el esperado
        // (diferencia maxima por canal <= tol). Una imagen opaca se ve igual sobre cualquier fondo; si el cristal la
        // vuelve transparente (BUG-004), en su sitio aparece el fondo y la fraccion cae a ~0.
        public static double ColorMatch(Bitmap bmp, Rectangle r, Color want, int inset, int tol)
        {
            int n = 0, ok = 0;
            for (int y = r.Top + inset; y < r.Bottom - inset; y++)
                for (int x = r.Left + inset; x < r.Right - inset; x++)
                {
                    if (x < 0 || y < 0 || x >= bmp.Width || y >= bmp.Height) continue;
                    var c = bmp.GetPixel(x, y); n++;
                    if (Math.Abs(c.R - want.R) <= tol && Math.Abs(c.G - want.G) <= tol && Math.Abs(c.B - want.B) <= tol) ok++;
                }
            return n == 0 ? 0 : Math.Round((double)ok / n, 3);
        }

        // Color medio de una zona (BUG-006/007): comparando la MISMA zona sobre fondo negro y blanco se sabe si el interior
        // es opaco (no cambia) o cristal (deja pasar parte del fondo).
        public static Color MeanColor(Bitmap bmp, Rectangle r)
        {
            long n = 0, sr = 0, sg = 0, sb = 0;
            for (int y = r.Top; y < r.Bottom; y++)
                for (int x = r.Left; x < r.Right; x++)
                {
                    if (x < 0 || y < 0 || x >= bmp.Width || y >= bmp.Height) continue;
                    var c = bmp.GetPixel(x, y); n++; sr += c.R; sg += c.G; sb += c.B;
                }
            return n == 0 ? Color.Empty : Color.FromArgb((int)(sr / n), (int)(sg / n), (int)(sb / n));
        }

        static void Add(Bitmap b, int x, int y, List<double> l) { if (x >= 0 && y >= 0 && x < b.Width && y < b.Height) l.Add(Lum(b.GetPixel(x, y))); }
    }
}
