using System; using System.Windows.Forms; using System.Runtime.InteropServices;
static class P {
  [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr LoadLibrary(string n);
  [DllImport("kernel32.dll")] static extern IntPtr GetProcAddress(IntPtr m, IntPtr ord);
  delegate int SetMode(int m);
  [STAThread] static void Main(string[] a) {
    string mode = a.Length > 0 ? a[0] : "save";
    if (mode != "light" && mode != "msglight") try { var f = GetProcAddress(LoadLibrary("uxtheme.dll"), new IntPtr(135)); if (f != IntPtr.Zero) ((SetMode)Marshal.GetDelegateForFunctionPointer(f, typeof(SetMode)))(1); } catch { }
    if (mode == "white") { var w = new Form(); w.BackColor = System.Drawing.Color.White; w.FormBorderStyle = FormBorderStyle.None; w.StartPosition = FormStartPosition.Manual; w.Bounds = Screen.PrimaryScreen.Bounds; w.ShowInTaskbar = false; w.Shown += (s, e) => { MessageBox.Show(w, "Prueba de texto de ZK-Custom sobre cristal.\nSegunda linea legible.", "Prueba ZK", MessageBoxButtons.YesNo, MessageBoxIcon.Information); w.Close(); }; Application.Run(w); return; }
    if (mode == "msg" || mode == "msglight") { MessageBox.Show("Prueba de texto de ZK-Custom sobre cristal.\nSegunda linea legible.", "Prueba ZK", MessageBoxButtons.YesNo, MessageBoxIcon.Information); return; }
    var d = new SaveFileDialog(); d.Title = "Guardar como"; d.Filter = "Application (*.exe)|*.exe|Todos (*.*)|*.*";
    d.InitialDirectory = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile) + "\\Downloads"; d.ShowDialog();
  } }


