// GoldenPixels.cs - Motor de comparacion pixel a pixel de la regresion visual (Golden Images) de ZK-Custom.
// Se compila en memoria con Add-Type (no deja binarios). Trabaja con arrays int BGRA (32 bpp, little-endian),
// que es el formato de RenderTargetBitmap (Pbgra32) y de System.Drawing (Format32bppArgb).
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace ZKGolden
{
    public sealed class CompareResult
    {
        public int Width;
        public int Height;
        public int Changed;          // pixeles distintos fuera de la mascara
        public int Ignored;          // pixeles excluidos por la mascara (volatiles o enmascarados por nombre)
        public Rectangle Bounds;     // caja que contiene todos los cambios (vacia si no hay)
        public double Ratio { get { int t = Width * Height - Ignored; return t > 0 ? (double)Changed / t : 0.0; } }
    }

    public static class Pixels
    {
        static bool Differs(int a, int b, int tol)
        {
            if (a == b) return false;
            for (int s = 0; s < 32; s += 8)
            {
                int d = ((a >> s) & 0xFF) - ((b >> s) & 0xFF);
                if (d > tol || d < -tol) return true;
            }
            return false;
        }

        public static int CountDiff(int[] a, int[] b, int tol)
        {
            if (a == null || b == null || a.Length != b.Length) return -1;
            int n = 0;
            for (int i = 0; i < a.Length; i++) if (Differs(a[i], b[i], tol)) n++;
            return n;
        }

        // Marca en la mascara los pixeles que difieren entre dos fotogramas (animaciones, cursores de texto...)
        public static int MarkDiff(int[] a, int[] b, int tol, bool[] mask)
        {
            int n = 0;
            for (int i = 0; i < a.Length; i++) if (Differs(a[i], b[i], tol)) { if (!mask[i]) n++; mask[i] = true; }
            return n;
        }

        public static void MarkRect(bool[] mask, int width, int height, int x, int y, int w, int h)
        {
            int x0 = Math.Max(0, x), y0 = Math.Max(0, y);
            int x1 = Math.Min(width, x + w), y1 = Math.Min(height, y + h);
            for (int yy = y0; yy < y1; yy++) for (int xx = x0; xx < x1; xx++) mask[yy * width + xx] = true;
        }

        public static int CountMask(bool[] mask)
        {
            int n = 0;
            if (mask == null) return 0;
            for (int i = 0; i < mask.Length; i++) if (mask[i]) n++;
            return n;
        }

        public static int[] Read(Bitmap bmp)
        {
            var rect = new Rectangle(0, 0, bmp.Width, bmp.Height);
            BitmapData data = bmp.LockBits(rect, ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            try
            {
                int[] px = new int[bmp.Width * bmp.Height];
                if (data.Stride == bmp.Width * 4) Marshal.Copy(data.Scan0, px, 0, px.Length);
                else for (int y = 0; y < bmp.Height; y++) Marshal.Copy(IntPtr.Add(data.Scan0, y * data.Stride), px, y * bmp.Width, bmp.Width);
                return px;
            }
            finally { bmp.UnlockBits(data); }
        }

        public static Bitmap Write(int[] px, int width, int height)
        {
            var bmp = new Bitmap(width, height, PixelFormat.Format32bppArgb);
            BitmapData data = bmp.LockBits(new Rectangle(0, 0, width, height), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
            try
            {
                if (data.Stride == width * 4) Marshal.Copy(px, 0, data.Scan0, px.Length);
                else for (int y = 0; y < height; y++) Marshal.Copy(px, y * width, IntPtr.Add(data.Scan0, y * data.Stride), width);
            }
            finally { bmp.UnlockBits(data); }
            return bmp;
        }

        // Mascara en PNG: blanco opaco = pixel ignorado; transparente = se compara
        public static void SaveMask(bool[] mask, int width, int height, string path)
        {
            int[] px = new int[mask.Length];
            for (int i = 0; i < mask.Length; i++) px[i] = mask[i] ? unchecked((int)0xFFFFFFFF) : 0;
            using (Bitmap bmp = Write(px, width, height)) bmp.Save(path, ImageFormat.Png);
        }

        public static bool[] LoadMask(string path, int width, int height)
        {
            bool[] mask = new bool[width * height];
            using (var bmp = new Bitmap(path))
            {
                if (bmp.Width != width || bmp.Height != height) return mask;
                int[] px = Read(bmp);
                for (int i = 0; i < px.Length; i++) mask[i] = ((px[i] >> 24) & 0xFF) > 127;
            }
            return mask;
        }

        public static void Union(bool[] into, bool[] other)
        {
            if (other == null) return;
            for (int i = 0; i < into.Length && i < other.Length; i++) if (other[i]) into[i] = true;
        }

        // Compara golden contra actual. diffOut (mismo tamano) queda con: cambios en magenta, zonas ignoradas
        // en ocre oscuro y el resto de la imagen actual en gris tenue para dar contexto.
        public static CompareResult Compare(int[] gold, int[] act, int width, int height, bool[] ignore, int tol, int[] diffOut)
        {
            var r = new CompareResult { Width = width, Height = height };
            int minX = int.MaxValue, minY = int.MaxValue, maxX = -1, maxY = -1;
            for (int y = 0; y < height; y++)
            {
                for (int x = 0; x < width; x++)
                {
                    int i = y * width + x;
                    int c = act[i];
                    if (ignore != null && ignore[i])
                    {
                        r.Ignored++;
                        if (diffOut != null) diffOut[i] = unchecked((int)0xFF504610);
                        continue;
                    }
                    if (Differs(gold[i], c, tol))
                    {
                        r.Changed++;
                        if (x < minX) minX = x; if (y < minY) minY = y; if (x > maxX) maxX = x; if (y > maxY) maxY = y;
                        if (diffOut != null) diffOut[i] = unchecked((int)0xFFFF00FF);
                    }
                    else if (diffOut != null)
                    {
                        int l = (((c >> 16) & 0xFF) * 30 + ((c >> 8) & 0xFF) * 59 + (c & 0xFF) * 11) / 100;
                        l = 20 + l * 35 / 100;
                        diffOut[i] = unchecked((int)0xFF000000) | (l << 16) | (l << 8) | l;
                    }
                }
            }
            r.Bounds = maxX >= 0 ? new Rectangle(minX, minY, maxX - minX + 1, maxY - minY + 1) : Rectangle.Empty;
            return r;
        }
    }
}
