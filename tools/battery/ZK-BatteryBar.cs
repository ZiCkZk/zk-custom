// ZK-BatteryBar.cs - Monitor nativo ultracompacto de bateria inalambrica para la barra de tareas de Windows 11.
// Parte de ZK-Custom (compilado localmente con csc.exe de .NET Framework 4, cero dependencias externas).
// Detecta:
//  - Bluetooth / BLE via SetupAPI (DEVPKEY_Device_BatteryLevel)
//  - Receptores USB 2.4 GHz e HID de solo lectura (Logitech, Razer, SteelSeries, Corsair, Sony DualSense/DualShock)
//  - Mandos Xbox via XInput (xinput1_4.dll)
// Eventos en tiempo real: WM_DEVICECHANGE + WM_POWERBROADCAST + sondeo periodico (60s / 120s bajos recursos).

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Win32;

namespace ZKCustom.BatteryBar
{
    internal enum DeviceKind
    {
        Headset,
        Mouse,
        Keyboard,
        Gamepad,
        Other
    }

    internal enum DeviceBrand
    {
        Generic,
        Logitech,
        Razer,
        SteelSeries,
        Corsair,
        Sony,
        Xbox
    }

    internal sealed class WirelessDevice
    {
        public string Id;
        public string Name;
        public DeviceKind Kind;
        public DeviceBrand Brand;
        public int BatteryPercent;
        public bool IsCharging;
        public bool IsIdle;
        public string Source;
        public DateTime LastUpdated;
    }

    internal sealed class BarConfig
    {
        public bool Enabled = true;
        public string Style = "compact"; // compact | stacked | brand
        public bool Backdrop = false;
        public bool LowResources = false;
        public int PollSeconds = 60;
        public int LowThreshold = 15;
        public bool ShowCharging = true;
        public bool DimIdle = true;
        public bool MultiMonitor = true;
        public string FontFamily = "Segoe UI";

        // Paleta activa de ZK-Custom
        public Color BaseColor = Color.FromArgb(0x1A, 0x1B, 0x26);
        public Color SurfaceColor = Color.FromArgb(0x24, 0x28, 0x3B);
        public Color PrimaryColor = Color.FromArgb(0x7A, 0xA2, 0xF7);
        public Color HighlightColor = Color.FromArgb(0x7D, 0xCF, 0xFF);
        public Color TextColor = Color.FromArgb(0xE8, 0xEC, 0xFF);
        public Color MutedColor = Color.FromArgb(0x8B, 0x95, 0xB8);
        public Color AlertColor = Color.FromArgb(0xFF, 0x4D, 0x4F);
        public Color ChargingColor = Color.FromArgb(0x73, 0xD1, 0x3D);
    }

    internal static class Native
    {
        // Window styles
        public const int WS_EX_LAYERED = 0x00080000;
        public const int WS_EX_TOOLWINDOW = 0x00000080;
        public const int WS_EX_TOPMOST = 0x00000008;
        public const int WS_EX_NOACTIVATE = 0x08000000;

        public const int WM_MOUSEACTIVATE = 0x0021;
        public const int MA_NOACTIVATE = 3;
        public const int WM_DEVICECHANGE = 0x0219;
        public const int WM_POWERBROADCAST = 0x0218;

        public const uint SWP_NOACTIVATE = 0x0010;
        public const uint SWP_SHOWWINDOW = 0x0040;
        public static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);

        public const byte AC_SRC_OVER = 0x00;
        public const byte AC_SRC_ALPHA = 0x01;
        public const int ULW_ALPHA = 0x02;

        // SetupAPI
        public const uint DIGCF_PRESENT = 0x00000002;
        public const uint DIGCF_ALLCLASSES = 0x00000004;
        public const uint DIGCF_DEVICEINTERFACE = 0x00000010;

        // File I/O
        public const uint GENERIC_READ = 0x80000000;
        public const uint FILE_SHARE_READ = 0x00000001;
        public const uint FILE_SHARE_WRITE = 0x00000002;
        public const uint OPEN_EXISTING = 3;
        public const uint FILE_FLAG_OVERLAPPED = 0x40000000;
        public const uint WAIT_OBJECT_0 = 0x00000000;
        public const int ERROR_IO_PENDING = 997;

        public static readonly IntPtr INVALID_HANDLE_VALUE = new IntPtr(-1);

        [StructLayout(LayoutKind.Sequential)]
        public struct RECT
        {
            public int Left, Top, Right, Bottom;
            public int Width { get { return Right - Left; } }
            public int Height { get { return Bottom - Top; } }
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct POINT
        {
            public int X, Y;
            public POINT(int x, int y) { X = x; Y = y; }
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct SIZE
        {
            public int Width, Height;
            public SIZE(int w, int h) { Width = w; Height = h; }
        }

        [StructLayout(LayoutKind.Sequential, Pack = 1)]
        public struct BLENDFUNCTION
        {
            public byte BlendOp;
            public byte BlendFlags;
            public byte SourceConstantAlpha;
            public byte AlphaFormat;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct DEVPROPKEY
        {
            public Guid fmtid;
            public uint pid;
            public DEVPROPKEY(Guid g, uint p) { fmtid = g; pid = p; }
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct SP_DEVINFO_DATA
        {
            public uint cbSize;
            public Guid ClassGuid;
            public uint DevInst;
            public IntPtr Reserved;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct SP_DEVICE_INTERFACE_DATA
        {
            public uint cbSize;
            public Guid InterfaceClassGuid;
            public uint Flags;
            public IntPtr Reserved;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct HIDD_ATTRIBUTES
        {
            public int Size;
            public ushort VendorID;
            public ushort ProductID;
            public ushort VersionNumber;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct HIDP_CAPS
        {
            public ushort Usage;
            public ushort UsagePage;
            public ushort InputReportByteLength;
            public ushort OutputReportByteLength;
            public ushort FeatureReportByteLength;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 17)]
            public ushort[] Reserved;
            public ushort NumberLinkCollectionNodes;
            public ushort NumberInputButtonCaps;
            public ushort NumberInputValueCaps;
            public ushort NumberInputDataIndices;
            public ushort NumberOutputButtonCaps;
            public ushort NumberOutputValueCaps;
            public ushort NumberOutputDataIndices;
            public ushort NumberFeatureButtonCaps;
            public ushort NumberFeatureValueCaps;
            public ushort NumberFeatureDataIndices;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct XINPUT_BATTERY_INFORMATION
        {
            public byte BatteryType;
            public byte BatteryLevel;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct XINPUT_GAMEPAD
        {
            public ushort wButtons;
            public byte bLeftTrigger;
            public byte bRightTrigger;
            public short sThumbLX;
            public short sThumbLY;
            public short sThumbRX;
            public short sThumbRY;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct XINPUT_STATE
        {
            public uint dwPacketNumber;
            public XINPUT_GAMEPAD Gamepad;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct OVERLAPPED
        {
            public IntPtr Internal;
            public IntPtr InternalHigh;
            public uint Offset;
            public uint OffsetHigh;
            public IntPtr hEvent;
        }

        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern IntPtr FindWindow(string lpClassName, string lpWindowName);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern IntPtr FindWindowEx(IntPtr hwndParent, IntPtr hwndChildAfter, string lpszClass, string lpszWindow);

        [DllImport("user32.dll")]
        public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

        [DllImport("user32.dll")]
        public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool UpdateLayeredWindow(IntPtr hwnd, IntPtr hdcDst, ref POINT pptDst, ref SIZE psize,
            IntPtr hdcSrc, ref POINT pptSrc, int crKey, ref BLENDFUNCTION pblend, int dwFlags);

        [DllImport("user32.dll")]
        public static extern IntPtr GetDC(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC);

        [DllImport("gdi32.dll")]
        public static extern IntPtr CreateCompatibleDC(IntPtr hDC);

        [DllImport("gdi32.dll")]
        public static extern bool DeleteDC(IntPtr hdc);

        [DllImport("gdi32.dll")]
        public static extern IntPtr SelectObject(IntPtr hDC, IntPtr hObject);

        [DllImport("gdi32.dll")]
        public static extern bool DeleteObject(IntPtr hObject);

        [DllImport("shell32.dll")]
        public static extern int SHQueryUserNotificationState(out int pquns);

        // SetupAPI
        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern IntPtr SetupDiGetClassDevs(ref Guid ClassGuid, string Enumerator, IntPtr hwndParent, uint Flags);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern IntPtr SetupDiGetClassDevs(IntPtr ClassGuid, string Enumerator, IntPtr hwndParent, uint Flags);

        [DllImport("setupapi.dll", SetLastError = true)]
        public static extern bool SetupDiEnumDeviceInfo(IntPtr DeviceInfoSet, uint MemberIndex, ref SP_DEVINFO_DATA DeviceInfoData);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern bool SetupDiGetDeviceProperty(IntPtr DeviceInfoSet, ref SP_DEVINFO_DATA DeviceInfoData,
            ref DEVPROPKEY PropertyKey, out uint PropertyType, byte[] PropertyBuffer, uint PropertyBufferSize,
            out uint RequiredSize, uint Flags);

        [DllImport("setupapi.dll", SetLastError = true)]
        public static extern bool SetupDiEnumDeviceInterfaces(IntPtr DeviceInfoSet, IntPtr DeviceInfoData,
            ref Guid InterfaceClassGuid, uint MemberIndex, ref SP_DEVICE_INTERFACE_DATA DeviceInterfaceData);

        [DllImport("setupapi.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern bool SetupDiGetDeviceInterfaceDetail(IntPtr DeviceInfoSet,
            ref SP_DEVICE_INTERFACE_DATA DeviceInterfaceData, IntPtr DeviceInterfaceDetailData,
            uint DeviceInterfaceDetailDataSize, out uint RequiredSize, IntPtr DeviceInfoData);

        [DllImport("setupapi.dll", SetLastError = true)]
        public static extern bool SetupDiDestroyDeviceInfoList(IntPtr DeviceInfoSet);

        // HID
        [DllImport("hid.dll")]
        public static extern void HidD_GetHidGuid(out Guid HidGuid);

        [DllImport("hid.dll", SetLastError = true)]
        public static extern bool HidD_GetAttributes(IntPtr HidDeviceObject, ref HIDD_ATTRIBUTES Attributes);

        [DllImport("hid.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern bool HidD_GetProductString(IntPtr HidDeviceObject, byte[] Buffer, uint BufferLength);

        [DllImport("hid.dll", SetLastError = true)]
        public static extern bool HidD_GetFeature(IntPtr HidDeviceObject, byte[] ReportBuffer, uint ReportBufferLength);

        [DllImport("hid.dll", SetLastError = true)]
        public static extern bool HidD_GetPreparsedData(IntPtr HidDeviceObject, out IntPtr PreparsedData);

        [DllImport("hid.dll", SetLastError = true)]
        public static extern bool HidD_FreePreparsedData(IntPtr PreparsedData);

        [DllImport("hid.dll")]
        public static extern int HidP_GetCaps(IntPtr PreparsedData, out HIDP_CAPS Capabilities);

        // Kernel32
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern IntPtr CreateFile(string lpFileName, uint dwDesiredAccess, uint dwShareMode,
            IntPtr lpSecurityAttributes, uint dwCreationDisposition, uint dwFlagsAndAttributes, IntPtr hTemplateFile);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool ReadFile(IntPtr hFile, byte[] lpBuffer, uint nNumberOfBytesToRead,
            out uint lpNumberOfBytesRead, ref OVERLAPPED lpOverlapped);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool GetOverlappedResult(IntPtr hFile, ref OVERLAPPED lpOverlapped,
            out uint lpNumberOfBytesTransferred, bool bWait);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool CancelIo(IntPtr hFile);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern IntPtr CreateEvent(IntPtr lpEventAttributes, bool bManualReset, bool bInitialState, string lpName);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern uint WaitForSingleObject(IntPtr hHandle, uint dwMilliseconds);

        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool CloseHandle(IntPtr hObject);

        // XInput
        [DllImport("xinput1_4.dll")]
        public static extern uint XInputGetBatteryInformation(uint dwUserIndex, byte devType, out XINPUT_BATTERY_INFORMATION pBatteryInformation);

        [DllImport("xinput1_4.dll")]
        public static extern uint XInputGetState(uint dwUserIndex, out XINPUT_STATE pState);
    }

    internal static class ColorUtil
    {
        public static Color ParseHex(string hex, Color fallback)
        {
            if (string.IsNullOrEmpty(hex)) return fallback;
            string s = hex.Trim().TrimStart('#');
            if (s.Length == 6)
            {
                int r, g, b;
                if (int.TryParse(s.Substring(0, 2), System.Globalization.NumberStyles.HexNumber, null, out r) &&
                    int.TryParse(s.Substring(2, 2), System.Globalization.NumberStyles.HexNumber, null, out g) &&
                    int.TryParse(s.Substring(4, 2), System.Globalization.NumberStyles.HexNumber, null, out b))
                {
                    return Color.FromArgb(255, r, g, b);
                }
            }
            return fallback;
        }

        private static double RelativeLuminance(Color c)
        {
            double r = Linearize(c.R / 255.0);
            double g = Linearize(c.G / 255.0);
            double b = Linearize(c.B / 255.0);
            return 0.2126 * r + 0.7152 * g + 0.0722 * b;
        }

        private static double Linearize(double v)
        {
            return v <= 0.03928 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);
        }

        public static double ContrastRatio(Color a, Color b)
        {
            double la = RelativeLuminance(a);
            double lb = RelativeLuminance(b);
            double hi = Math.Max(la, lb);
            double lo = Math.Min(la, lb);
            return (hi + 0.05) / (lo + 0.05);
        }

        public static Color EnsureReadableText(Color desired, Color bg)
        {
            if (ContrastRatio(desired, bg) >= 4.5) return desired;
            double lum = RelativeLuminance(bg);
            return lum > 0.35 ? Color.FromArgb(255, 20, 22, 28) : Color.FromArgb(255, 245, 247, 255);
        }

        public static Color GetBrandColor(DeviceBrand brand, Color fallback)
        {
            switch (brand)
            {
                case DeviceBrand.Logitech: return Color.FromArgb(0x00, 0xB8, 0xFC);
                case DeviceBrand.Razer: return Color.FromArgb(0x44, 0xD6, 0x2C);
                case DeviceBrand.SteelSeries: return Color.FromArgb(0xFF, 0x6A, 0x00);
                case DeviceBrand.Corsair: return Color.FromArgb(0xFF, 0xD2, 0x00);
                case DeviceBrand.Sony: return Color.FromArgb(0x3B, 0x9E, 0xFF);
                case DeviceBrand.Xbox: return Color.FromArgb(0x30, 0xC8, 0x4B);
                default: return fallback;
            }
        }
    }

    internal static class ConfigLoader
    {
        public static BarConfig Load(string configPath)
        {
            BarConfig cfg = new BarConfig();
            try
            {
                if (string.IsNullOrEmpty(configPath) || !File.Exists(configPath)) return cfg;
                string raw = File.ReadAllText(configPath, Encoding.UTF8);
                JavaScriptSerializer js = new JavaScriptSerializer();
                Dictionary<string, object> root = js.Deserialize<Dictionary<string, object>>(raw);
                if (root == null) return cfg;

                Dictionary<string, object> pal = GetDict(root, "palette");
                if (pal != null)
                {
                    cfg.BaseColor = ColorUtil.ParseHex(GetStr(pal, "base"), cfg.BaseColor);
                    cfg.SurfaceColor = ColorUtil.ParseHex(GetStr(pal, "surface"), cfg.SurfaceColor);
                    cfg.PrimaryColor = ColorUtil.ParseHex(GetStr(pal, "primary"), cfg.PrimaryColor);
                    cfg.HighlightColor = ColorUtil.ParseHex(GetStr(pal, "highlight"), cfg.HighlightColor);
                    cfg.TextColor = ColorUtil.ParseHex(GetStr(pal, "text"), cfg.TextColor);
                    cfg.MutedColor = ColorUtil.ParseHex(GetStr(pal, "muted"), cfg.MutedColor);
                    Dictionary<string, object> ansi = GetDict(pal, "ansi");
                    if (ansi != null)
                    {
                        cfg.AlertColor = ColorUtil.ParseHex(GetStr(ansi, "red"), cfg.AlertColor);
                        cfg.ChargingColor = ColorUtil.ParseHex(GetStr(ansi, "green"), cfg.ChargingColor);
                    }
                }

                Dictionary<string, object> perf = GetDict(root, "performance");
                if (perf != null && GetBool(perf, "lowResources", false)) cfg.LowResources = true;

                Dictionary<string, object> wiz = GetDict(root, "wizard");
                if (wiz != null && GetBool(wiz, "lowResources", false)) cfg.LowResources = true;

                Dictionary<string, object> bat = GetDict(root, "battery");
                if (bat != null)
                {
                    cfg.Enabled = GetBool(bat, "enabled", cfg.Enabled);
                    string st = GetStr(bat, "style");
                    if (!string.IsNullOrEmpty(st)) cfg.Style = st.ToLowerInvariant();
                    cfg.Backdrop = GetBool(bat, "backdrop", cfg.Backdrop);
                    if (bat.ContainsKey("lowResources")) cfg.LowResources = GetBool(bat, "lowResources", cfg.LowResources);
                    cfg.PollSeconds = Math.Max(15, Math.Min(600, GetInt(bat, "pollSeconds", cfg.PollSeconds)));
                    cfg.LowThreshold = Math.Max(5, Math.Min(50, GetInt(bat, "lowThreshold", cfg.LowThreshold)));
                    cfg.ShowCharging = GetBool(bat, "showCharging", cfg.ShowCharging);
                    cfg.DimIdle = GetBool(bat, "dimIdle", cfg.DimIdle);
                    cfg.MultiMonitor = GetBool(bat, "multiMonitor", cfg.MultiMonitor);
                    string ff = GetStr(bat, "fontFamily");
                    if (!string.IsNullOrEmpty(ff)) cfg.FontFamily = ff;
                }

                if (cfg.LowResources && cfg.PollSeconds < 120) cfg.PollSeconds = 120;
            }
            catch
            {
                // Fallback a configuracion por defecto
            }
            return cfg;
        }

        private static Dictionary<string, object> GetDict(Dictionary<string, object> d, string key)
        {
            object v;
            if (d != null && d.TryGetValue(key, out v)) return v as Dictionary<string, object>;
            return null;
        }

        private static string GetStr(Dictionary<string, object> d, string key)
        {
            object v;
            if (d != null && d.TryGetValue(key, out v) && v != null) return v.ToString();
            return null;
        }

        private static bool GetBool(Dictionary<string, object> d, string key, bool def)
        {
            object v;
            if (d != null && d.TryGetValue(key, out v) && v != null)
            {
                if (v is bool) return (bool)v;
                bool b;
                if (bool.TryParse(v.ToString(), out b)) return b;
            }
            return def;
        }

        private static int GetInt(Dictionary<string, object> d, string key, int def)
        {
            object v;
            if (d != null && d.TryGetValue(key, out v) && v != null)
            {
                int n;
                if (int.TryParse(v.ToString(), out n)) return n;
            }
            return def;
        }
    }

    internal sealed class DevicePoller
    {
        // DEVPKEY_Device_BatteryLevel: {104EA319-6EE2-4701-BD47-8DDBF425BBE5}, 2
        private static readonly Native.DEVPROPKEY DEVPKEY_Device_BatteryLevel =
            new Native.DEVPROPKEY(new Guid("104EA319-6EE2-4701-BD47-8DDBF425BBE5"), 2);

        // DEVPKEY_Device_FriendlyName: {A45C254E-DF1C-4EFD-8020-67D146A850E0}, 14
        private static readonly Native.DEVPROPKEY DEVPKEY_Device_FriendlyName =
            new Native.DEVPROPKEY(new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0"), 14);

        // DEVPKEY_Device_DeviceDesc: {A45C254E-DF1C-4EFD-8020-67D146A850E0}, 2
        private static readonly Native.DEVPROPKEY DEVPKEY_Device_DeviceDesc =
            new Native.DEVPROPKEY(new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0"), 2);

        // DEVPKEY_Device_InstanceId: {78C34FC8-104A-4ACA-9EA4-524D52996E57}, 256
        private static readonly Native.DEVPROPKEY DEVPKEY_Device_InstanceId =
            new Native.DEVPROPKEY(new Guid("78C34FC8-104A-4ACA-9EA4-524D52996E57"), 256);

        // DEVPKEY_Device_DevNodeStatus: {4340A6C5-93FA-4706-972C-7B648008A5A7}, 2
        private static readonly Native.DEVPROPKEY DEVPKEY_Device_DevNodeStatus =
            new Native.DEVPROPKEY(new Guid("4340A6C5-93FA-4706-972C-7B648008A5A7"), 2);

        // DEVPKEY_Bluetooth_Connected (AEP): {83DA6326-97A6-4088-9453-A1923F573B29}, 15 (or 0x000F)
        private static readonly Native.DEVPROPKEY DEVPKEY_Device_IsConnected =
            new Native.DEVPROPKEY(new Guid("83DA6326-97A6-4088-9453-A1923F573B29"), 15);

        private readonly Dictionary<uint, uint> _lastXInputPackets = new Dictionary<uint, uint>();
        private readonly Dictionary<uint, DateTime> _lastXInputActive = new Dictionary<uint, DateTime>();

        public List<WirelessDevice> PollAll()
        {
            Dictionary<string, WirelessDevice> map = new Dictionary<string, WirelessDevice>(StringComparer.OrdinalIgnoreCase);

            try { PollBluetoothAndPnp(map); } catch { }
            try { PollHidDevices(map); } catch { }
            try { PollXInputControllers(map); } catch { }

            List<WirelessDevice> result = new List<WirelessDevice>(map.Values);
            result.Sort(delegate(WirelessDevice a, WirelessDevice b)
            {
                int k = a.Kind.CompareTo(b.Kind);
                if (k != 0) return k;
                return string.Compare(a.Name, b.Name, StringComparison.OrdinalIgnoreCase);
            });
            return result;
        }

        private void PollBluetoothAndPnp(Dictionary<string, WirelessDevice> map)
        {
            IntPtr hInfo = Native.SetupDiGetClassDevs(IntPtr.Zero, null, IntPtr.Zero, Native.DIGCF_PRESENT | Native.DIGCF_ALLCLASSES);
            if (hInfo == IntPtr.Zero || hInfo == Native.INVALID_HANDLE_VALUE) return;

            try
            {
                Native.SP_DEVINFO_DATA devData = new Native.SP_DEVINFO_DATA();
                devData.cbSize = (uint)Marshal.SizeOf(typeof(Native.SP_DEVINFO_DATA));
                uint idx = 0;

                while (Native.SetupDiEnumDeviceInfo(hInfo, idx++, ref devData))
                {
                    int pct;
                    if (!TryGetBatteryByte(hInfo, ref devData, out pct)) continue;
                    if (pct < 0 || pct > 100) continue;

                    string name = GetStringProp(hInfo, ref devData, DEVPKEY_Device_FriendlyName);
                    if (string.IsNullOrEmpty(name)) name = GetStringProp(hInfo, ref devData, DEVPKEY_Device_DeviceDesc);
                    if (string.IsNullOrEmpty(name)) name = "Dispositivo BT";

                    string instanceId = GetStringProp(hInfo, ref devData, DEVPKEY_Device_InstanceId) ?? name;
                    if (instanceId.IndexOf("ACPI", StringComparison.OrdinalIgnoreCase) >= 0) continue; // ignorar bateria del portatil

                    bool isIdle = false;
                    bool connected;
                    if (TryGetBoolProp(hInfo, ref devData, DEVPKEY_Device_IsConnected, out connected))
                    {
                        isIdle = !connected;
                    }

                    string cleanName = NormalizeName(name);
                    string key = "bt:" + cleanName;
                    DeviceBrand brand = DetectBrand(cleanName, instanceId, 0);
                    DeviceKind kind = DetectKind(cleanName, instanceId);

                    map[key] = new WirelessDevice
                    {
                        Id = instanceId,
                        Name = cleanName,
                        Kind = kind,
                        Brand = brand,
                        BatteryPercent = pct,
                        IsCharging = false,
                        IsIdle = isIdle,
                        Source = "Bluetooth",
                        LastUpdated = DateTime.Now
                    };
                }
            }
            finally
            {
                Native.SetupDiDestroyDeviceInfoList(hInfo);
            }
        }

        private void PollHidDevices(Dictionary<string, WirelessDevice> map)
        {
            Guid hidGuid;
            Native.HidD_GetHidGuid(out hidGuid);

            IntPtr hInfo = Native.SetupDiGetClassDevs(ref hidGuid, null, IntPtr.Zero, Native.DIGCF_PRESENT | Native.DIGCF_DEVICEINTERFACE);
            if (hInfo == IntPtr.Zero || hInfo == Native.INVALID_HANDLE_VALUE) return;

            try
            {
                Native.SP_DEVICE_INTERFACE_DATA ifaceData = new Native.SP_DEVICE_INTERFACE_DATA();
                ifaceData.cbSize = (uint)Marshal.SizeOf(typeof(Native.SP_DEVICE_INTERFACE_DATA));
                uint idx = 0;

                while (Native.SetupDiEnumDeviceInterfaces(hInfo, IntPtr.Zero, ref hidGuid, idx++, ref ifaceData))
                {
                    string path = GetInterfacePath(hInfo, ref ifaceData);
                    if (string.IsNullOrEmpty(path)) continue;

                    // La marca viene en la ruta (vid_XXXX / vid&0002XXXX en Bluetooth LE): los dispositivos de marcas no
                    // soportadas (mandos 8BitDo/Xbox por Bluetooth, teclados, etc.) ni se abren, para no despertarlos
                    // ni tocarlos en cada sondeo
                    ushort pathVid;
                    if (TryGetVidFromPath(path, out pathVid) && !IsSupportedHidVendor(pathVid)) continue;

                    // Solo abrir con acceso de lectura compartido (nunca escritura)
                    IntPtr hDev = Native.CreateFile(path, Native.GENERIC_READ,
                        Native.FILE_SHARE_READ | Native.FILE_SHARE_WRITE,
                        IntPtr.Zero, Native.OPEN_EXISTING, Native.FILE_FLAG_OVERLAPPED, IntPtr.Zero);

                    if (hDev == Native.INVALID_HANDLE_VALUE)
                    {
                        // Intentar query sin GENERIC_READ para atributos/feature si el dispositivo es exclusivo
                        hDev = Native.CreateFile(path, 0,
                            Native.FILE_SHARE_READ | Native.FILE_SHARE_WRITE,
                            IntPtr.Zero, Native.OPEN_EXISTING, 0, IntPtr.Zero);
                    }
                    if (hDev == Native.INVALID_HANDLE_VALUE) continue;

                    try
                    {
                        Native.HIDD_ATTRIBUTES attrs = new Native.HIDD_ATTRIBUTES();
                        attrs.Size = Marshal.SizeOf(typeof(Native.HIDD_ATTRIBUTES));
                        if (!Native.HidD_GetAttributes(hDev, ref attrs)) continue;

                        if (!IsSupportedHidVendor(attrs.VendorID)) continue;

                        string prod = GetHidProductString(hDev);
                        if (string.IsNullOrEmpty(prod)) prod = string.Format("HID {0:X4}:{1:X4}", attrs.VendorID, attrs.ProductID);

                        int pct;
                        bool charging;
                        if (TryReadHidBattery(hDev, attrs.VendorID, attrs.ProductID, out pct, out charging))
                        {
                            string clean = NormalizeName(prod);
                            string key = string.Format("hid:{0:X4}:{1:X4}", attrs.VendorID, attrs.ProductID);
                            map[key] = new WirelessDevice
                            {
                                Id = key,
                                Name = clean,
                                Kind = DetectKind(clean, path, attrs.VendorID, attrs.ProductID),
                                Brand = DetectBrand(clean, path, attrs.VendorID),
                                BatteryPercent = Math.Max(0, Math.Min(100, pct)),
                                IsCharging = charging,
                                IsIdle = false,
                                Source = "HID",
                                LastUpdated = DateTime.Now
                            };
                        }
                    }
                    finally
                    {
                        Native.CloseHandle(hDev);
                    }
                }
            }
            finally
            {
                Native.SetupDiDestroyDeviceInfoList(hInfo);
            }
        }

        private static bool TryGetVidFromPath(string path, out ushort vid)
        {
            vid = 0;
            string p = path.ToLowerInvariant();
            int i = p.IndexOf("vid_");
            int len = 4;
            if (i < 0) { i = p.IndexOf("vid&0002"); len = 4; if (i >= 0) i += 4; }   // BLE: vid&0002xxxx
            if (i < 0 || i + 4 + len > p.Length) return false;
            string hex = p.Substring(i + 4, len);
            return ushort.TryParse(hex, System.Globalization.NumberStyles.HexNumber, null, out vid);
        }

        private static bool IsSupportedHidVendor(ushort vid)
        {
            return vid == 0x046D || // Logitech Lightspeed / Bolt / Unifying
                   vid == 0x1532 || // Razer
                   vid == 0x1038 || // SteelSeries
                   vid == 0x1B1C || // Corsair
                   vid == 0x054C;   // Sony DualSense / DualShock
        }

        private static bool TryReadHidBattery(IntPtr hDev, ushort vid, ushort pid, out int pct, out bool charging)
        {
            pct = -1;
            charging = false;

            IntPtr preparsed;
            Native.HIDP_CAPS caps = new Native.HIDP_CAPS();
            bool hasCaps = false;
            if (Native.HidD_GetPreparsedData(hDev, out preparsed))
            {
                try
                {
                    if (Native.HidP_GetCaps(preparsed, out caps) >= 0) hasCaps = true;
                }
                finally
                {
                    Native.HidD_FreePreparsedData(preparsed);
                }
            }

            // Sony DualSense (0x0CE6 / 0x0DF2) y DualShock 4 (0x05C4 / 0x09CC) via lectura asincrona no bloqueante
            if (vid == 0x054C && (pid == 0x0CE6 || pid == 0x0DF2 || pid == 0x05C4 || pid == 0x09CC))
            {
                int inLen = hasCaps && caps.InputReportByteLength > 0 ? caps.InputReportByteLength : 64;
                byte[] buf = new byte[Math.Max(64, inLen)];
                int read = ReadAsyncNonBlocking(hDev, buf, 45);
                if (read >= 54 && (pid == 0x0CE6 || pid == 0x0DF2))
                {
                    // DualSense USB (0x01) offset 53; BT (0x31) offset 54
                    int off = buf[0] == 0x31 ? 54 : 53;
                    if (off < read)
                    {
                        byte b = buf[off];
                        int level = b & 0x0F;
                        int state = (b >> 4) & 0x0F;
                        pct = Math.Min(100, level * 10 + 5);
                        charging = (state == 1);
                        if (state == 2) { pct = 100; charging = true; }
                        return true;
                    }
                }
                else if (read >= 32 && (pid == 0x05C4 || pid == 0x09CC))
                {
                    // DualShock 4 USB (0x01) offset 30; BT (0x11) offset 32
                    int off = buf[0] == 0x11 ? 32 : 30;
                    if (off < read)
                    {
                        byte b = buf[off];
                        int level = b & 0x0F;
                        bool cable = (b & 0x10) != 0;
                        pct = cable ? Math.Min(100, level * 10) : Math.Min(100, level * 10 + 5);
                        charging = cable && level < 11;
                        return true;
                    }
                }
            }

            // Generico HID Battery Feature Report (UsagePage 0x06 Generic Device Controls o FeatureReport expuesto)
            if (hasCaps && caps.FeatureReportByteLength >= 2 && caps.FeatureReportByteLength <= 64)
            {
                if (caps.UsagePage == 0x0006 || caps.UsagePage == 0x0084 || caps.UsagePage == 0x0085)
                {
                    byte[] feat = new byte[caps.FeatureReportByteLength];
                    feat[0] = 0x01;
                    if (Native.HidD_GetFeature(hDev, feat, (uint)feat.Length))
                    {
                        int candidate = feat[1];
                        if (candidate > 0 && candidate <= 100)
                        {
                            pct = candidate;
                            return true;
                        }
                    }
                }
            }

            // Logitech / Razer / SteelSeries / Corsair: lectura pasiva de reporte si el receptor publica evento de bateria
            if (hasCaps && caps.UsagePage >= 0xFF00 && caps.InputReportByteLength >= 7 && caps.InputReportByteLength <= 64)
            {
                byte[] buf = new byte[caps.InputReportByteLength];
                int read = ReadAsyncNonBlocking(hDev, buf, 25);
                if (read >= 7)
                {
                    // HID++ 2.0 (Logitech 0x10 / 0x11): si llega notificacion pasiva de bateria
                    if (vid == 0x046D && (buf[0] == 0x10 || buf[0] == 0x11) && buf[4] >= 1 && buf[4] <= 100)
                    {
                        // Solo aceptar si coincide con formato conocido de reporte de nivel
                        if (buf[2] == 0x06 || buf[2] == 0x07)
                        {
                            pct = buf[4];
                            charging = (buf[6] == 0x01 || buf[6] == 0x02);
                            return true;
                        }
                    }
                }
            }

            return false;
        }

        private static int ReadAsyncNonBlocking(IntPtr hDev, byte[] buffer, uint timeoutMs)
        {
            IntPtr hEvent = Native.CreateEvent(IntPtr.Zero, true, false, null);
            if (hEvent == IntPtr.Zero) return 0;
            try
            {
                Native.OVERLAPPED ov = new Native.OVERLAPPED();
                ov.hEvent = hEvent;
                uint read = 0;
                bool ok = Native.ReadFile(hDev, buffer, (uint)buffer.Length, out read, ref ov);
                if (ok) return (int)read;

                int err = Marshal.GetLastWin32Error();
                if (err == Native.ERROR_IO_PENDING)
                {
                    uint wait = Native.WaitForSingleObject(hEvent, timeoutMs);
                    if (wait == Native.WAIT_OBJECT_0)
                    {
                        if (Native.GetOverlappedResult(hDev, ref ov, out read, false))
                            return (int)read;
                    }
                    else
                    {
                        Native.CancelIo(hDev);
                    }
                }
            }
            finally
            {
                Native.CloseHandle(hEvent);
            }
            return 0;
        }

        private void PollXInputControllers(Dictionary<string, WirelessDevice> map)
        {
            const byte BATTERY_DEVTYPE_GAMEPAD = 0x00;
            const byte BATTERY_TYPE_DISCONNECTED = 0x00;
            const byte BATTERY_TYPE_WIRED = 0x01;

            for (uint i = 0; i < 4; i++)
            {
                Native.XINPUT_BATTERY_INFORMATION info;
                uint rc = Native.XInputGetBatteryInformation(i, BATTERY_DEVTYPE_GAMEPAD, out info);
                if (rc != 0 || info.BatteryType == BATTERY_TYPE_DISCONNECTED) continue;

                int pct;
                switch (info.BatteryLevel)
                {
                    case 0: pct = 10; break;  // EMPTY
                    case 1: pct = 25; break;  // LOW
                    case 2: pct = 65; break;  // MEDIUM
                    case 3: pct = 95; break;  // FULL
                    default: pct = 50; break;
                }

                bool wired = (info.BatteryType == BATTERY_TYPE_WIRED);
                if (wired) pct = 100;

                bool idle = false;
                Native.XINPUT_STATE st;
                if (Native.XInputGetState(i, out st) == 0)
                {
                    uint prev;
                    if (!_lastXInputPackets.TryGetValue(i, out prev) || prev != st.dwPacketNumber)
                    {
                        _lastXInputPackets[i] = st.dwPacketNumber;
                        _lastXInputActive[i] = DateTime.Now;
                    }
                    else
                    {
                        DateTime last;
                        if (_lastXInputActive.TryGetValue(i, out last) && (DateTime.Now - last).TotalMinutes >= 5)
                            idle = true;
                    }
                }

                string key = "xinput:" + i;
                map[key] = new WirelessDevice
                {
                    Id = key,
                    Name = i == 0 ? "Xbox Controller" : ("Xbox Controller #" + (i + 1)),
                    Kind = DeviceKind.Gamepad,
                    Brand = DeviceBrand.Xbox,
                    BatteryPercent = pct,
                    IsCharging = wired,
                    IsIdle = idle,
                    Source = "XInput",
                    LastUpdated = DateTime.Now
                };
            }
        }

        private static bool TryGetBatteryByte(IntPtr hInfo, ref Native.SP_DEVINFO_DATA devData, out int pct)
        {
            pct = -1;
            uint propType;
            uint req;
            byte[] buf = new byte[4];
            Native.DEVPROPKEY key = DEVPKEY_Device_BatteryLevel;
            if (Native.SetupDiGetDeviceProperty(hInfo, ref devData, ref key, out propType, buf, (uint)buf.Length, out req, 0) && req >= 1)
            {
                pct = buf[0];
                return true;
            }
            return false;
        }

        private static bool TryGetBoolProp(IntPtr hInfo, ref Native.SP_DEVINFO_DATA devData, Native.DEVPROPKEY key, out bool val)
        {
            val = true;
            uint propType;
            uint req;
            byte[] buf = new byte[4];
            if (Native.SetupDiGetDeviceProperty(hInfo, ref devData, ref key, out propType, buf, (uint)buf.Length, out req, 0) && req >= 1)
            {
                val = buf[0] != 0;
                return true;
            }
            return false;
        }

        private static string GetStringProp(IntPtr hInfo, ref Native.SP_DEVINFO_DATA devData, Native.DEVPROPKEY key)
        {
            uint propType;
            uint req = 0;
            Native.SetupDiGetDeviceProperty(hInfo, ref devData, ref key, out propType, null, 0, out req, 0);
            if (req == 0 || req > 4096) return null;
            byte[] buf = new byte[req];
            if (!Native.SetupDiGetDeviceProperty(hInfo, ref devData, ref key, out propType, buf, req, out req, 0)) return null;
            return Encoding.Unicode.GetString(buf).TrimEnd('\0');
        }

        private static string GetInterfacePath(IntPtr hInfo, ref Native.SP_DEVICE_INTERFACE_DATA ifaceData)
        {
            uint req = 0;
            Native.SetupDiGetDeviceInterfaceDetail(hInfo, ref ifaceData, IntPtr.Zero, 0, out req, IntPtr.Zero);
            if (req == 0 || req > 8192) return null;
            IntPtr ptr = Marshal.AllocHGlobal((int)req);
            try
            {
                int cbSize = IntPtr.Size == 8 ? 8 : 6;
                Marshal.WriteInt32(ptr, cbSize);
                if (!Native.SetupDiGetDeviceInterfaceDetail(hInfo, ref ifaceData, ptr, req, out req, IntPtr.Zero))
                    return null;
                return Marshal.PtrToStringUni(new IntPtr(ptr.ToInt64() + 4));
            }
            finally
            {
                Marshal.FreeHGlobal(ptr);
            }
        }

        private static string GetHidProductString(IntPtr hDev)
        {
            byte[] buf = new byte[256];
            if (!Native.HidD_GetProductString(hDev, buf, (uint)buf.Length)) return null;
            string s = Encoding.Unicode.GetString(buf);
            int nul = s.IndexOf('\0');
            return nul >= 0 ? s.Substring(0, nul).Trim() : s.Trim();
        }

        private static string NormalizeName(string name)
        {
            if (string.IsNullOrEmpty(name)) return "Dispositivo";
            string s = name.Replace("Hands-Free AG Audio", "").Replace("Stereo", "").Replace("AVRCP Transport", "").Trim();
            return string.IsNullOrEmpty(s) ? name.Trim() : s;
        }

        private static DeviceKind DetectKind(string name, string id, ushort vid = 0, ushort pid = 0)
        {
            string s = ((name ?? "") + " " + (id ?? "")).ToLowerInvariant();
            if (vid == 0x054C && (pid == 0x0CE6 || pid == 0x0DF2 || pid == 0x05C4 || pid == 0x09CC)) return DeviceKind.Gamepad;
            if (s.Contains("mouse") || s.Contains("raton") || s.Contains("superlight") || s.Contains("viper") || s.Contains("deathadder") || s.Contains("basilisk") || s.Contains("aerox") || s.Contains("mx master") || s.Contains("g pro"))
                return DeviceKind.Mouse;
            if (s.Contains("keyboard") || s.Contains("teclado") || s.Contains("keychron") || s.Contains("huntsman") || s.Contains("blackwidow") || s.Contains("apex") || s.Contains("k70") || s.Contains("k100"))
                return DeviceKind.Keyboard;
            if (s.Contains("controller") || s.Contains("gamepad") || s.Contains("xbox") || s.Contains("dualsense") || s.Contains("dualshock") || s.Contains("mando") || s.Contains("wireless controller"))
                return DeviceKind.Gamepad;
            if (s.Contains("headset") || s.Contains("headphone") || s.Contains("earbud") || s.Contains("airpod") || s.Contains("buds") || s.Contains("wh-1000") || s.Contains("arctis") || s.Contains("barracuda") || s.Contains("blackshark") || s.Contains("virtuoso") || s.Contains("hs80") || s.Contains("cloud") || s.Contains("audio") || s.Contains("auricular"))
                return DeviceKind.Headset;
            return DeviceKind.Other;
        }

        private static DeviceBrand DetectBrand(string name, string id, ushort vid)
        {
            if (vid == 0x046D) return DeviceBrand.Logitech;
            if (vid == 0x1532) return DeviceBrand.Razer;
            if (vid == 0x1038) return DeviceBrand.SteelSeries;
            if (vid == 0x1B1C) return DeviceBrand.Corsair;
            if (vid == 0x054C) return DeviceBrand.Sony;

            string s = ((name ?? "") + " " + (id ?? "")).ToLowerInvariant();
            if (s.Contains("logitech") || s.Contains("lightspeed") || s.Contains("mx master")) return DeviceBrand.Logitech;
            if (s.Contains("razer") || s.Contains("viper") || s.Contains("deathadder") || s.Contains("blackshark")) return DeviceBrand.Razer;
            if (s.Contains("steelseries") || s.Contains("arctis") || s.Contains("aerox")) return DeviceBrand.SteelSeries;
            if (s.Contains("corsair") || s.Contains("virtuoso") || s.Contains("slipstream")) return DeviceBrand.Corsair;
            if (s.Contains("sony") || s.Contains("dualsense") || s.Contains("dualshock") || s.Contains("wh-1000")) return DeviceBrand.Sony;
            if (s.Contains("xbox")) return DeviceBrand.Xbox;
            return DeviceBrand.Generic;
        }
    }

    internal sealed class TaskbarOverlayForm : Form
    {
        private readonly bool _isPrimary;
        private readonly IntPtr _taskbarHwnd;
        private readonly Action _onRefresh;
        private readonly Action _onExit;
        private readonly Action _onHardwareEvent;

        private BarConfig _config;
        private List<WirelessDevice> _devices = new List<WirelessDevice>();
        private readonly ContextMenuStrip _menu;

        public IntPtr TaskbarHwnd { get { return _taskbarHwnd; } }

        public TaskbarOverlayForm(IntPtr taskbarHwnd, bool isPrimary, BarConfig config, Action onRefresh, Action onExit, Action onHardwareEvent)
        {
            _taskbarHwnd = taskbarHwnd;
            _isPrimary = isPrimary;
            _config = config;
            _onRefresh = onRefresh;
            _onExit = onExit;
            _onHardwareEvent = onHardwareEvent;

            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            TopMost = true;
            Size = new Size(1, 1);

            _menu = new ContextMenuStrip();
            _menu.Items.Add("Actualizar ahora", null, delegate { if (_onRefresh != null) _onRefresh(); });
            _menu.Items.Add(new ToolStripSeparator());
            _menu.Items.Add("Cerrar monitor de bateria", null, delegate { if (_onExit != null) _onExit(); });
            ContextMenuStrip = _menu;
        }

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= Native.WS_EX_LAYERED | Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE | Native.WS_EX_TOPMOST;
                return cp;
            }
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == Native.WM_MOUSEACTIVATE)
            {
                m.Result = new IntPtr(Native.MA_NOACTIVATE);
                return;
            }
            if (_isPrimary && (m.Msg == Native.WM_DEVICECHANGE || m.Msg == Native.WM_POWERBROADCAST))
            {
                if (_onHardwareEvent != null) _onHardwareEvent();
            }
            base.WndProc(ref m);
        }

        public void UpdateData(BarConfig config, List<WirelessDevice> devices)
        {
            _config = config;
            _devices = devices ?? new List<WirelessDevice>();
            RepositionAndRender();
        }

        public void RepositionAndRender()
        {
            if (!_config.Enabled || _devices.Count == 0 || IsFullscreenActive() || !Native.IsWindowVisible(_taskbarHwnd))
            {
                if (Visible) Hide();
                return;
            }

            Native.RECT tbRect;
            if (!Native.GetWindowRect(_taskbarHwnd, out tbRect) || tbRect.Width <= 0 || tbRect.Height <= 0)
            {
                if (Visible) Hide();
                return;
            }

            int anchorRightX = tbRect.Right - 140;
            if (_isPrimary)
            {
                IntPtr tray = Native.FindWindowEx(_taskbarHwnd, IntPtr.Zero, "TrayNotifyWnd", null);
                Native.RECT trayRect;
                if (tray != IntPtr.Zero && Native.GetWindowRect(tray, out trayRect) && trayRect.Left > tbRect.Left + 80)
                {
                    anchorRightX = trayRect.Left - 8;
                }
            }
            else
            {
                IntPtr clock = Native.FindWindowEx(_taskbarHwnd, IntPtr.Zero, "ClockButton", null);
                Native.RECT clockRect;
                if (clock != IntPtr.Zero && Native.GetWindowRect(clock, out clockRect) && clockRect.Left > tbRect.Left + 80)
                {
                    anchorRightX = clockRect.Left - 8;
                }
            }

            using (Bitmap bmp = RenderSurface(tbRect.Height))
            {
                int x = Math.Max(tbRect.Left + 8, anchorRightX - bmp.Width);
                int y = tbRect.Top + Math.Max(0, (tbRect.Height - bmp.Height) / 2);

                if (!Visible) Show();
                ApplyLayeredBitmap(bmp, x, y);
            }
        }

        private static bool IsFullscreenActive()
        {
            try
            {
                int state;
                if (Native.SHQueryUserNotificationState(out state) == 0)
                {
                    // 2 = QUNS_BUSY, 3 = QUNS_RUNNING_D3D_FULL_SCREEN, 4 = QUNS_PRESENTATION_MODE
                    if (state == 3 || state == 4) return true;
                }
            }
            catch { }
            return false;
        }

        private Bitmap RenderSurface(int taskbarHeight)
        {
            bool stacked = string.Equals(_config.Style, "stacked", StringComparison.OrdinalIgnoreCase);
            bool brandStyle = string.Equals(_config.Style, "brand", StringComparison.OrdinalIgnoreCase);
            bool low = _config.LowResources;

            int maxH = Math.Max(26, Math.Min(taskbarHeight - 6, stacked ? 42 : 30));
            float fontSize = stacked ? 8.2f : 9.5f;
            int padX = _config.Backdrop ? 10 : 6;
            int itemGap = stacked ? 10 : 12;

            Color bgFill = Color.FromArgb(_config.Backdrop ? 214 : 0, _config.BaseColor);
            Color effectiveBg = _config.Backdrop ? _config.BaseColor : Color.FromArgb(24, 24, 30);
            Color baseText = ColorUtil.EnsureReadableText(_config.TextColor, effectiveBg);

            using (Font font = CreateFont(_config.FontFamily, fontSize, FontStyle.Bold))
            {
                List<int> itemWidths = new List<int>(_devices.Count);
                int totalW = padX * 2;
                using (Bitmap tmp = new Bitmap(1, 1))
                using (Graphics mg = Graphics.FromImage(tmp))
                {
                    for (int i = 0; i < _devices.Count; i++)
                    {
                        WirelessDevice d = _devices[i];
                        string txt = d.BatteryPercent + "%";
                        SizeF sz = mg.MeasureString(txt, font);
                        int w;
                        if (stacked)
                        {
                            w = Math.Max(28, (int)Math.Ceiling(sz.Width) + (d.IsCharging && _config.ShowCharging ? 8 : 2));
                        }
                        else
                        {
                            w = 16 + 4 + (int)Math.Ceiling(sz.Width) + (d.IsCharging && _config.ShowCharging ? 10 : 0);
                        }
                        itemWidths.Add(w);
                        totalW += w;
                        if (i > 0) totalW += itemGap;
                    }
                }

                totalW = Math.Max(48, Math.Min(460, totalW));
                Bitmap bmp = new Bitmap(totalW, maxH, PixelFormat.Format32bppPArgb);
                using (Graphics g = Graphics.FromImage(bmp))
                {
                    g.SmoothingMode = low ? SmoothingMode.HighSpeed : SmoothingMode.AntiAlias;
                    g.TextRenderingHint = low ? TextRenderingHint.SystemDefault : TextRenderingHint.AntiAliasGridFit;
                    g.Clear(Color.Transparent);

                    if (_config.Backdrop)
                    {
                        using (GraphicsPath pill = RoundedRect(new Rectangle(0, 0, totalW - 1, maxH - 1), maxH / 2))
                        using (SolidBrush br = new SolidBrush(bgFill))
                        using (Pen borderPen = new Pen(Color.FromArgb(110, _config.PrimaryColor), 1f))
                        {
                            g.FillPath(br, pill);
                            g.DrawPath(borderPen, pill);
                        }
                    }

                    int curX = padX;
                    for (int i = 0; i < _devices.Count; i++)
                    {
                        WirelessDevice d = _devices[i];
                        int itemW = itemWidths[i];
                        int alpha = (d.IsIdle && _config.DimIdle) ? 130 : 255;

                        bool isLow = d.BatteryPercent <= _config.LowThreshold;
                        Color accent = brandStyle ? ColorUtil.GetBrandColor(d.Brand, _config.PrimaryColor) : _config.PrimaryColor;
                        Color iconCol = Color.FromArgb(alpha, isLow ? _config.AlertColor : (d.IsCharging && _config.ShowCharging ? _config.ChargingColor : accent));
                        Color textCol = Color.FromArgb(alpha, isLow ? _config.AlertColor : baseText);
                        string label = d.BatteryPercent + "%";

                        if (stacked)
                        {
                            int ix = curX + (itemW - 14) / 2;
                            DrawDeviceIcon(g, d.Kind, new Rectangle(ix, 3, 14, 14), iconCol);
                            using (SolidBrush tb = new SolidBrush(textCol))
                            using (StringFormat sf = new StringFormat { Alignment = StringAlignment.Center })
                            {
                                g.DrawString(label, font, tb, new RectangleF(curX, 18, itemW, maxH - 18), sf);
                            }
                            if (d.IsCharging && _config.ShowCharging)
                            {
                                DrawBolt(g, ix + 13, 3, Color.FromArgb(alpha, _config.ChargingColor));
                            }
                        }
                        else
                        {
                            int iy = (maxH - 14) / 2;
                            DrawDeviceIcon(g, d.Kind, new Rectangle(curX, iy, 14, 14), iconCol);
                            int tx = curX + 18;
                            SizeF tsz = g.MeasureString(label, font);
                            float ty = (maxH - tsz.Height) / 2f + 0.5f;
                            if (!_config.Backdrop && !low)
                            {
                                using (SolidBrush sh = new SolidBrush(Color.FromArgb(alpha / 2, 0, 0, 0)))
                                    g.DrawString(label, font, sh, tx + 1, ty + 1);
                            }
                            using (SolidBrush tb = new SolidBrush(textCol))
                            {
                                g.DrawString(label, font, tb, tx, ty);
                            }
                            if (d.IsCharging && _config.ShowCharging)
                            {
                                DrawBolt(g, tx + (int)tsz.Width - 1, (maxH - 10) / 2, Color.FromArgb(alpha, _config.ChargingColor));
                            }
                        }

                        curX += itemW + itemGap;
                    }
                }
                return bmp;
            }
        }

        private static Font CreateFont(string family, float size, FontStyle style)
        {
            try { return new Font(family, size, style, GraphicsUnit.Point); }
            catch { return new Font("Segoe UI", size, style, GraphicsUnit.Point); }
        }

        private static void DrawDeviceIcon(Graphics g, DeviceKind kind, Rectangle r, Color col)
        {
            using (Pen pen = new Pen(col, 1.5f))
            using (SolidBrush br = new SolidBrush(col))
            {
                pen.StartCap = LineCap.Round;
                pen.EndCap = LineCap.Round;

                switch (kind)
                {
                    case DeviceKind.Headset:
                        g.DrawArc(pen, r.X + 1, r.Y + 1, r.Width - 2, r.Height - 2, 180, 180);
                        g.FillRectangle(br, r.X + 1, r.Y + 7, 3, 5);
                        g.FillRectangle(br, r.Right - 4, r.Y + 7, 3, 5);
                        break;

                    case DeviceKind.Mouse:
                        g.DrawEllipse(pen, r.X + 2, r.Y + 1, r.Width - 4, r.Height - 2);
                        g.DrawLine(pen, r.X + r.Width / 2, r.Y + 3, r.X + r.Width / 2, r.Y + 6);
                        break;

                    case DeviceKind.Keyboard:
                        g.DrawRectangle(pen, r.X + 1, r.Y + 3, r.Width - 2, r.Height - 6);
                        g.FillRectangle(br, r.X + 3, r.Y + 5, 2, 2);
                        g.FillRectangle(br, r.X + 6, r.Y + 5, 2, 2);
                        g.FillRectangle(br, r.X + 9, r.Y + 5, 2, 2);
                        g.FillRectangle(br, r.X + 4, r.Y + 8, 6, 2);
                        break;

                    case DeviceKind.Gamepad:
                        g.DrawArc(pen, r.X + 1, r.Y + 3, r.Width - 2, r.Height - 6, 0, 360);
                        g.DrawLine(pen, r.X + 4, r.Y + 7, r.X + 6, r.Y + 7);
                        g.DrawLine(pen, r.X + 5, r.Y + 6, r.X + 5, r.Y + 8);
                        g.FillEllipse(br, r.X + 9, r.Y + 6, 2, 2);
                        break;

                    default:
                        g.DrawRectangle(pen, r.X + 2, r.Y + 3, r.Width - 5, r.Height - 6);
                        g.FillRectangle(br, r.Right - 3, r.Y + 5, 2, r.Height - 10);
                        break;
                }
            }
        }

        private static void DrawBolt(Graphics g, int x, int y, Color col)
        {
            Point[] pts = new Point[]
            {
                new Point(x + 4, y),
                new Point(x + 1, y + 5),
                new Point(x + 4, y + 5),
                new Point(x + 2, y + 10),
                new Point(x + 7, y + 4),
                new Point(x + 4, y + 4)
            };
            using (SolidBrush br = new SolidBrush(col))
            {
                g.FillPolygon(br, pts);
            }
        }

        private static GraphicsPath RoundedRect(Rectangle bounds, int radius)
        {
            int d = Math.Min(radius * 2, Math.Min(bounds.Width, bounds.Height));
            GraphicsPath path = new GraphicsPath();
            if (d <= 0)
            {
                path.AddRectangle(bounds);
                return path;
            }
            path.AddArc(bounds.X, bounds.Y, d, d, 180, 90);
            path.AddArc(bounds.Right - d, bounds.Y, d, d, 270, 90);
            path.AddArc(bounds.Right - d, bounds.Bottom - d, d, d, 0, 90);
            path.AddArc(bounds.X, bounds.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }

        private void ApplyLayeredBitmap(Bitmap bmp, int x, int y)
        {
            IntPtr screenDc = Native.GetDC(IntPtr.Zero);
            IntPtr memDc = Native.CreateCompatibleDC(screenDc);
            IntPtr hBitmap = IntPtr.Zero;
            IntPtr oldBitmap = IntPtr.Zero;
            try
            {
                hBitmap = bmp.GetHbitmap(Color.FromArgb(0));
                oldBitmap = Native.SelectObject(memDc, hBitmap);

                Native.SIZE size = new Native.SIZE(bmp.Width, bmp.Height);
                Native.POINT src = new Native.POINT(0, 0);
                Native.POINT dst = new Native.POINT(x, y);
                Native.BLENDFUNCTION blend = new Native.BLENDFUNCTION
                {
                    BlendOp = Native.AC_SRC_OVER,
                    BlendFlags = 0,
                    SourceConstantAlpha = 255,
                    AlphaFormat = Native.AC_SRC_ALPHA
                };

                Native.UpdateLayeredWindow(Handle, screenDc, ref dst, ref size, memDc, ref src, 0, ref blend, Native.ULW_ALPHA);
                Native.SetWindowPos(Handle, Native.HWND_TOPMOST, x, y, bmp.Width, bmp.Height, Native.SWP_NOACTIVATE | Native.SWP_SHOWWINDOW);
            }
            finally
            {
                if (oldBitmap != IntPtr.Zero) Native.SelectObject(memDc, oldBitmap);
                if (hBitmap != IntPtr.Zero) Native.DeleteObject(hBitmap);
                Native.DeleteDC(memDc);
                Native.ReleaseDC(IntPtr.Zero, screenDc);
            }
        }
    }

    internal sealed class BatteryAppContext : ApplicationContext
    {
        private readonly string _configPath;
        private readonly DevicePoller _poller = new DevicePoller();
        private readonly List<TaskbarOverlayForm> _overlays = new List<TaskbarOverlayForm>();
        private readonly System.Windows.Forms.Timer _pollTimer;
        private readonly System.Windows.Forms.Timer _posTimer;
        private readonly System.Windows.Forms.Timer _debounceTimer;
        private FileSystemWatcher _watcher;
        private BarConfig _config;
        private List<WirelessDevice> _devices = new List<WirelessDevice>();
        private int _pollingFlag;

        public BatteryAppContext(string configPath)
        {
            _configPath = configPath;
            _config = ConfigLoader.Load(_configPath);

            _pollTimer = new System.Windows.Forms.Timer();
            _pollTimer.Interval = _config.PollSeconds * 1000;
            _pollTimer.Tick += delegate { TriggerPollAsync(); };

            _posTimer = new System.Windows.Forms.Timer();
            _posTimer.Interval = _config.LowResources ? 5000 : 2000;
            _posTimer.Tick += delegate { SyncOverlaysAndPositions(); };

            _debounceTimer = new System.Windows.Forms.Timer();
            _debounceTimer.Interval = 1200;
            _debounceTimer.Tick += delegate
            {
                _debounceTimer.Stop();
                ReloadConfig();
                TriggerPollAsync();
            };

            SetupConfigWatcher();
            SystemEvents.DisplaySettingsChanged += OnDisplayChanged;

            RebuildOverlays();
            TriggerPollAsync();

            _pollTimer.Start();
            _posTimer.Start();
        }

        private void SetupConfigWatcher()
        {
            try
            {
                if (string.IsNullOrEmpty(_configPath)) return;
                string dir = Path.GetDirectoryName(_configPath);
                string file = Path.GetFileName(_configPath);
                if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir)) return;

                _watcher = new FileSystemWatcher(dir, file);
                _watcher.NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.Size | NotifyFilters.FileName;
                _watcher.Changed += OnConfigFileChanged;
                _watcher.Created += OnConfigFileChanged;
                _watcher.Renamed += OnConfigFileChanged;
                _watcher.EnableRaisingEvents = true;
            }
            catch { }
        }

        private void OnConfigFileChanged(object sender, FileSystemEventArgs e)
        {
            ScheduleDebouncedUpdate();
        }

        private void OnDisplayChanged(object sender, EventArgs e)
        {
            ScheduleDebouncedUpdate();
        }

        private void ScheduleDebouncedUpdate()
        {
            if (_overlays.Count > 0 && _overlays[0].IsHandleCreated)
            {
                try
                {
                    _overlays[0].BeginInvoke(new MethodInvoker(delegate
                    {
                        _debounceTimer.Stop();
                        _debounceTimer.Start();
                    }));
                }
                catch { }
            }
        }

        private void ReloadConfig()
        {
            _config = ConfigLoader.Load(_configPath);
            _pollTimer.Interval = Math.Max(15000, _config.PollSeconds * 1000);
            _posTimer.Interval = _config.LowResources ? 5000 : 2000;
            if (!_config.Enabled)
            {
                ExitApp();
                return;
            }
            RebuildOverlays();
            UpdateAllOverlays();
        }

        private void TriggerPollAsync()
        {
            if (Interlocked.Exchange(ref _pollingFlag, 1) == 1) return;
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    List<WirelessDevice> found = _poller.PollAll();
                    if (_overlays.Count > 0 && _overlays[0].IsHandleCreated)
                    {
                        _overlays[0].BeginInvoke(new MethodInvoker(delegate
                        {
                            _devices = found;
                            UpdateAllOverlays();
                        }));
                    }
                    else
                    {
                        _devices = found;
                    }
                }
                catch { }
                finally
                {
                    Interlocked.Exchange(ref _pollingFlag, 0);
                }
            });
        }

        private void RebuildOverlays()
        {
            List<IntPtr> taskbars = FindTaskbars(_config.MultiMonitor);
            bool same = (taskbars.Count == _overlays.Count);
            if (same)
            {
                for (int i = 0; i < taskbars.Count; i++)
                {
                    if (_overlays[i].TaskbarHwnd != taskbars[i]) { same = false; break; }
                }
            }
            if (same && _overlays.Count > 0) return;

            foreach (TaskbarOverlayForm f in _overlays)
            {
                try { f.Close(); f.Dispose(); } catch { }
            }
            _overlays.Clear();

            for (int i = 0; i < taskbars.Count; i++)
            {
                TaskbarOverlayForm form = new TaskbarOverlayForm(
                    taskbars[i],
                    i == 0,
                    _config,
                    delegate { TriggerPollAsync(); },
                    ExitApp,
                    ScheduleDebouncedUpdate);
                // Force handle creation so BeginInvoke and WndProc work even while hidden
                IntPtr h = form.Handle;
                if (h != IntPtr.Zero) _overlays.Add(form);
            }
        }

        private void SyncOverlaysAndPositions()
        {
            RebuildOverlays();
            foreach (TaskbarOverlayForm f in _overlays)
            {
                f.RepositionAndRender();
            }
        }

        private void UpdateAllOverlays()
        {
            foreach (TaskbarOverlayForm f in _overlays)
            {
                f.UpdateData(_config, _devices);
            }
        }

        private static List<IntPtr> FindTaskbars(bool includeSecondary)
        {
            List<IntPtr> list = new List<IntPtr>();
            IntPtr primary = Native.FindWindow("Shell_TrayWnd", null);
            if (primary != IntPtr.Zero) list.Add(primary);

            if (includeSecondary)
            {
                Native.EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
                {
                    StringBuilder sb = new StringBuilder(64);
                    if (Native.GetClassName(hWnd, sb, sb.Capacity) > 0 && sb.ToString() == "Shell_SecondaryTrayWnd")
                    {
                        list.Add(hWnd);
                    }
                    return true;
                }, IntPtr.Zero);
            }
            return list;
        }

        private void ExitApp()
        {
            try { _pollTimer.Stop(); _posTimer.Stop(); _debounceTimer.Stop(); } catch { }
            try { if (_watcher != null) { _watcher.EnableRaisingEvents = false; _watcher.Dispose(); } } catch { }
            try { SystemEvents.DisplaySettingsChanged -= OnDisplayChanged; } catch { }
            foreach (TaskbarOverlayForm f in _overlays)
            {
                try { f.Close(); f.Dispose(); } catch { }
            }
            _overlays.Clear();
            ExitThread();
        }
    }

    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            string configPath = ResolveDefaultConfigPath();
            bool testPoll = false;

            for (int i = 0; i < args.Length; i++)
            {
                if (string.Equals(args[i], "--config", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                {
                    configPath = args[++i];
                }
                else if (string.Equals(args[i], "--test-poll", StringComparison.OrdinalIgnoreCase))
                {
                    testPoll = true;
                }
            }

            if (testPoll)
            {
                DevicePoller poller = new DevicePoller();
                List<WirelessDevice> devs = poller.PollAll();
                JavaScriptSerializer js = new JavaScriptSerializer();
                Console.WriteLine(js.Serialize(devs));
                return 0;
            }

            bool created;
            using (Mutex mutex = new Mutex(true, @"Local\ZK-Custom-BatteryBar", out created))
            {
                if (!created) return 0;
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new BatteryAppContext(configPath));
            }
            return 0;
        }

        private static string ResolveDefaultConfigPath()
        {
            string appData = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"ZK-Custom\battery.json");
            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            string repoCfg = Path.GetFullPath(Path.Combine(baseDir, @"..\..\config.json"));
            if (File.Exists(repoCfg)) return repoCfg;
            if (File.Exists(appData)) return appData;
            return repoCfg;
        }
    }
}
