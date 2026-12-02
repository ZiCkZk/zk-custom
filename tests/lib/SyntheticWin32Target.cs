// SyntheticWin32Target.cs - Aplicacion sintetica determinista para el Banco de Pruebas Visual de ZK-Custom (P3).
// Compila al vuelo con csc.exe (.NET Framework 4) sin dependencias externas ni SendKeys.
// Niveles:
//   --level 1 : Ventana moderna con marco DWM / area translucida.
//   --level 2 : Ventana Win32 clasica con SysTreeView32 + ListView (simula regedit.exe / control.exe).
//   --level 3 : Dialogo estilo instalador (#32770 / RichEdit + texto estatico, simula msiexec / NSIS / Inno).
//   --level 4 : Lienzo owner-draw personalizado (simula notepad++.exe) + menu nativo #32768 via TrackPopupMenu (--menu).

using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace ZkSyntheticTarget
{
    internal static class Native
    {
        [DllImport("user32.dll")] public static extern IntPtr SetProcessDpiAwarenessContext(IntPtr value);
        [DllImport("user32.dll")] public static extern IntPtr CreatePopupMenu();
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool AppendMenu(IntPtr hMenu, uint uFlags, UIntPtr uIDNewItem, string lpNewItem);
        [DllImport("user32.dll")] public static extern uint TrackPopupMenu(IntPtr hMenu, uint uFlags, int x, int y, int nReserved, IntPtr hWnd, IntPtr prcRect);
        [DllImport("user32.dll")] public static extern bool DestroyMenu(IntPtr hMenu);
        [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

        public const uint MF_STRING = 0x0000;
        public const uint TPM_NONOTIFY = 0x0080;
        public const uint TPM_RETURNCMD = 0x0100;
        public const int DWMWA_SYSTEMBACKDROP_TYPE = 38;
        public const int DWMSBT_MAINWINDOW = 2;
    }

    internal sealed class OwnerDrawCanvas : Control
    {
        public OwnerDrawCanvas()
        {
            DoubleBuffered = true;
            BackColor = Color.FromArgb(26, 27, 38);
            ForeColor = Color.FromArgb(230, 235, 255);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            using (var bg = new SolidBrush(BackColor))
            using (var fg = new SolidBrush(ForeColor))
            using (var acc = new SolidBrush(Color.FromArgb(122, 162, 247)))
            using (var font = new Font("Consolas", 12f, FontStyle.Regular))
            {
                e.Graphics.FillRectangle(bg, ClientRectangle);
                e.Graphics.DrawString("01  // ZK-Custom Synthetic Owner-Draw Editor (Level 4)", font, acc, 16, 18);
                e.Graphics.DrawString("02  public static void Main() { Console.WriteLine(\"OK\"); }", font, fg, 16, 46);
                e.Graphics.DrawString("03  // Contrast verification without SendKeys or manual apps", font, fg, 16, 74);
            }
        }
    }

    internal sealed class SyntheticForm : Form
    {
        private readonly int _level;
        private readonly bool _openMenu;
        private readonly string _outPng;
        private readonly Timer _autoClose;
        private Timer _menuTimer;

        public SyntheticForm(int level, bool openMenu, int timeoutSec, string outPng)
        {
            _level = level;
            _openMenu = openMenu;
            _outPng = outPng;
            Text = "ZK-Synthetic-Level-" + level;
            StartPosition = FormStartPosition.Manual;
            Location = new Point(120, 120);
            Size = new Size(640, 420);
            FormBorderStyle = (level == 3) ? FormBorderStyle.FixedDialog : FormBorderStyle.Sizable;
            MaximizeBox = (level != 3);
            MinimizeBox = (level != 3);

            BuildLevelUi();

            _autoClose = new Timer { Interval = Math.Max(2000, timeoutSec * 1000) };
            _autoClose.Tick += (s, e) => { _autoClose.Stop(); Close(); };
            _autoClose.Start();

            Shown += (s, e) =>
            {
                if (_level == 1)
                {
                    try
                    {
                        int v = Native.DWMSBT_MAINWINDOW;
                        Native.DwmSetWindowAttribute(Handle, Native.DWMWA_SYSTEMBACKDROP_TYPE, ref v, Marshal.SizeOf(typeof(int)));
                    }
                    catch { }
                }
                Refresh();
                if (!string.IsNullOrEmpty(_outPng))
                {
                    try
                    {
                        using (var bmp = new Bitmap(Width, Height))
                        {
                            DrawToBitmap(bmp, new Rectangle(0, 0, Width, Height));
                            bmp.Save(_outPng, System.Drawing.Imaging.ImageFormat.Png);
                        }
                    }
                    catch { }
                }
                if (_level == 4 && _openMenu)
                {
                    Refresh();
                    _menuTimer = new Timer { Interval = 900 };
                    _menuTimer.Tick += (ms, me) =>
                    {
                        _menuTimer.Stop();
                        IntPtr hMenu = Native.CreatePopupMenu();
                        if (hMenu != IntPtr.Zero)
                        {
                            try
                            {
                                Native.AppendMenu(hMenu, Native.MF_STRING, (UIntPtr)1001, "Abrir archivo (ZK)");
                                Native.AppendMenu(hMenu, Native.MF_STRING, (UIntPtr)1002, "Guardar cambios");
                                Native.AppendMenu(hMenu, Native.MF_STRING, (UIntPtr)1003, "Salir");
                                Point pt = PointToScreen(new Point(40, 40));
                                Native.TrackPopupMenu(hMenu, Native.TPM_NONOTIFY | Native.TPM_RETURNCMD, pt.X, pt.Y, 0, Handle, IntPtr.Zero);
                            }
                            finally
                            {
                                Native.DestroyMenu(hMenu);
                            }
                        }
                    };
                    _menuTimer.Start();
                }
            };
        }

        private void BuildLevelUi()
        {
            if (_level == 1)
            {
                BackColor = Color.FromArgb(24, 26, 36);
                ForeColor = Color.FromArgb(240, 244, 255);
                var lbl = new Label
                {
                    Dock = DockStyle.Fill,
                    UseCompatibleTextRendering = true,
                    TextAlign = ContentAlignment.MiddleCenter,
                    Font = new Font("Segoe UI", 14f, FontStyle.Bold),
                    Text = "Nivel 1 · Ventana moderna DWM / Acrilico\r\nTexto legible con contraste WCAG >= 4.5:1"
                };
                Controls.Add(lbl);
            }
            else if (_level == 2)
            {
                BackColor = Color.White;
                ForeColor = Color.Black;
                var split = new SplitContainer { Dock = DockStyle.Fill, SplitterDistance = 220 };
                var tree = new TreeView { Dock = DockStyle.Fill, BackColor = Color.White, ForeColor = Color.Black, Font = new Font("Segoe UI", 10f) };
                var root = tree.Nodes.Add("HKEY_CURRENT_USER");
                root.Nodes.Add("Control Panel");
                root.Nodes.Add("Software");
                root.ExpandAll();
                var list = new ListView { Dock = DockStyle.Fill, View = View.Details, BackColor = Color.White, ForeColor = Color.Black, Font = new Font("Segoe UI", 10f) };
                list.Columns.Add("Nombre", 160);
                list.Columns.Add("Tipo", 100);
                list.Columns.Add("Datos", 140);
                list.Items.Add(new ListViewItem(new[] { "AppsUseLightTheme", "REG_DWORD", "0x00000000" }));
                list.Items.Add(new ListViewItem(new[] { "EnableTransparency", "REG_DWORD", "0x00000001" }));
                split.Panel1.Controls.Add(tree);
                split.Panel2.Controls.Add(list);
                Controls.Add(split);
            }
            else if (_level == 3)
            {
                BackColor = SystemColors.Control;
                ForeColor = Color.Black;
                var title = new Label
                {
                    Location = new Point(20, 16),
                    Size = new Size(580, 32),
                    Font = new Font("Segoe UI", 13f, FontStyle.Bold),
                    ForeColor = Color.Black,
                    Text = "Programa de instalacion sintetico (Nivel 3)"
                };
                var rtf = new RichTextBox
                {
                    Location = new Point(20, 60),
                    Size = new Size(580, 250),
                    ReadOnly = true,
                    BackColor = Color.White,
                    ForeColor = Color.Black,
                    Font = new Font("Segoe UI", 10.5f),
                    Text = "ACUERDO DE LICENCIA SINTETICO\r\n\r\nEste dialogo emula un instalador Win32 (MSI / NSIS / Inno Setup) con control RichEdit y texto estatico para medir legibilidad WCAG sin instalar nada."
                };
                var btn = new Button { Location = new Point(490, 330), Size = new Size(110, 32), Text = "Siguiente >" };
                Controls.Add(title);
                Controls.Add(rtf);
                Controls.Add(btn);
            }
            else
            {
                var canvas = new OwnerDrawCanvas { Dock = DockStyle.Fill };
                Controls.Add(canvas);
            }
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                if (_autoClose != null) _autoClose.Dispose();
                if (_menuTimer != null) _menuTimer.Dispose();
            }
            base.Dispose(disposing);
        }
    }

    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            try { Native.SetProcessDpiAwarenessContext((IntPtr)(-4)); } catch { }
            int level = 1;
            bool menu = false;
            int sec = 15;
            string outPng = null;
            for (int i = 0; i < args.Length; i++)
            {
                if (args[i] == "--level" && i + 1 < args.Length) int.TryParse(args[++i], out level);
                else if (args[i] == "--menu") menu = true;
                else if (args[i] == "--seconds" && i + 1 < args.Length) int.TryParse(args[++i], out sec);
                else if (args[i] == "--out" && i + 1 < args.Length) outPng = args[++i];
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            using (var f = new SyntheticForm(level, menu, sec, outPng))
            {
                Application.Run(f);
            }
            return 0;
        }
    }
}
