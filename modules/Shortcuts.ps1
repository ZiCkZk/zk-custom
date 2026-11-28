#Requires -Version 5.1
# Shortcuts.ps1 - accesos directos de ZK-Custom siempre con su icono.
#  - Repair-ZKShortcuts: busca .lnk de ZK-Custom (escritorio, menú Inicio y barra de tareas anclada) cuyo destino o
#    icono apunten a una ruta que ya no existe (por ejemplo, tras mover la carpeta del proyecto) y los corrige.
#  - A todos les pone el AppUserModelID de la ventana ('ZiCk.ZK-Custom'): así el acceso anclado a la barra de tareas
#    y la ventana abierta se agrupan en un solo botón con el icono de ZK-Custom (no el de PowerShell).
#  - New-ZKShortcut: crea un acceso directo correcto (escritorio o menú Inicio).
# Solo toca accesos directos que ya apuntan a ZK-Custom (ZK-Custom.exe o Wizard.cmd); nunca otros.

$script:ZKAppId = 'ZiCk.ZK-Custom'

if (-not ('ZKCustom.LinkProps' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace ZKCustom {
    public static class LinkProps {
        [ComImport, Guid("00021401-0000-0000-C000-000000000046")] class CShellLink { }
        [ComImport, Guid("0000010b-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IPersistFile { void GetClassID(out Guid c); [PreserveSig] int IsDirty(); void Load([MarshalAs(UnmanagedType.LPWStr)] string f, uint m);
            void Save([MarshalAs(UnmanagedType.LPWStr)] string f, bool remember); void SaveCompleted([MarshalAs(UnmanagedType.LPWStr)] string f); void GetCurFile(out IntPtr f); }
        [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IPropertyStore { void GetCount(out uint c); void GetAt(uint i, out PROPERTYKEY k); void GetValue(ref PROPERTYKEY k, out PROPVARIANT v);
            void SetValue(ref PROPERTYKEY k, ref PROPVARIANT v); void Commit(); }
        [StructLayout(LayoutKind.Sequential, Pack = 4)] struct PROPERTYKEY { public Guid fmtid; public uint pid; }
        [StructLayout(LayoutKind.Explicit)] struct PROPVARIANT { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; }
        [DllImport("ole32.dll")] static extern int PropVariantClear(ref PROPVARIANT v);
        static PROPERTYKEY AppIdKey() { var k = new PROPERTYKEY(); k.fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"); k.pid = 5; return k; }

        public static string GetAppId(string lnk) {
            object o = new CShellLink(); ((IPersistFile)o).Load(lnk, 0);
            var ps = (IPropertyStore)o; var key = AppIdKey(); PROPVARIANT v; ps.GetValue(ref key, out v);
            string s = (v.vt == 31 && v.p != IntPtr.Zero) ? Marshal.PtrToStringUni(v.p) : null;   // VT_LPWSTR
            PropVariantClear(ref v); Marshal.ReleaseComObject(o); return s;
        }
        public static void SetAppId(string lnk, string id) {
            object o = new CShellLink(); var pf = (IPersistFile)o; pf.Load(lnk, 2);   // STGM_READWRITE
            var ps = (IPropertyStore)o; var key = AppIdKey();
            var v = new PROPVARIANT(); v.vt = 31; v.p = Marshal.StringToCoTaskMemUni(id);
            try { ps.SetValue(ref key, ref v); ps.Commit(); pf.Save(lnk, true); }
            finally { PropVariantClear(ref v); Marshal.ReleaseComObject(o); }
        }
    }
}
'@
}

function Get-ZKLinkAppId {
    <# AppUserModelID de un .lnk leído por el propio Shell de Windows (fiable en todas las versiones). #>
    param([Parameter(Mandatory)][string]$Path)
    try {
        $app = New-Object -ComObject Shell.Application
        $it = $app.NameSpace((Split-Path $Path)).ParseName((Split-Path $Path -Leaf))
        [string]$it.ExtendedProperty('System.AppUserModel.ID')
    } catch { '' }
}

function Get-ZKShortcutFolders {    @(
        [Environment]::GetFolderPath('Desktop'),
        [Environment]::GetFolderPath('CommonDesktopDirectory'),
        [Environment]::GetFolderPath('Programs'),
        [Environment]::GetFolderPath('CommonPrograms'),
        (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'),
        (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\StartMenu')
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique
}

function Repair-ZKShortcuts {
    <# Corrige los accesos directos de ZK-Custom con destino o icono inexistentes y les pone el AppUserModelID.
       Devuelve la lista de accesos tocados. Con -WhatIf solo informa. #>
    param([Parameter(Mandatory)][string]$Root, [string[]]$Folders, [switch]$WhatIf)
    $exe = Join-Path $Root 'ZK-Custom.exe'
    if (-not (Test-Path -LiteralPath $exe)) { return @() }
    if (-not $Folders) { $Folders = Get-ZKShortcutFolders }
    $sh = New-Object -ComObject WScript.Shell
    $fixed = New-Object System.Collections.Generic.List[object]
    foreach ($dir in $Folders) {
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter '*.lnk' -File -Recurse -Depth 1 -ErrorAction SilentlyContinue)) {
            try { $l = $sh.CreateShortcut($f.FullName) } catch { continue }
            $target = [string]$l.TargetPath
            # Solo accesos de ZK-Custom: al lanzador o al Wizard.cmd (en esta carpeta o en una ruta antigua)
            if ([IO.Path]::GetFileName($target) -notin 'ZK-Custom.exe', 'Wizard.cmd') { continue }
            $changes = @()
            if (-not (Test-Path -LiteralPath $target)) { $changes += "destino '$target' no existe"; $l.TargetPath = $exe; $l.WorkingDirectory = $Root }
            $iconFile = ([string]$l.IconLocation -replace ',-?\d+$', '')
            if (-not $iconFile -or -not (Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables($iconFile)))) {
                $changes += "icono '$($l.IconLocation)' no existe"; $l.IconLocation = "$exe,0"
            }
            $appId = Get-ZKLinkAppId -Path $f.FullName
            $needId = $appId -ne $script:ZKAppId
            if (-not $changes.Count -and -not $needId) { continue }
            if (-not $WhatIf) {
                if ($changes.Count) { $l.Save() }
                if ($needId) { try { [ZKCustom.LinkProps]::SetAppId($f.FullName, $script:ZKAppId) } catch { $changes += "AppUserModelID no se pudo escribir: $($_.Exception.Message)" } }
            }
            if ($needId) { $changes += 'agrupado con la ventana (AppUserModelID)' }
            $fixed.Add([pscustomobject]@{ Shortcut = $f.FullName; Changes = $changes })
        }
    }
    $fixed.ToArray()
}

function New-ZKShortcut {
    <# Crea (o rehace) un acceso directo a ZK-Custom.exe con su icono y el AppUserModelID de la ventana. #>
    param([Parameter(Mandatory)][string]$Root, [ValidateSet('Desktop', 'StartMenu')][string]$Where = 'Desktop')
    $exe = Join-Path $Root 'ZK-Custom.exe'
    if (-not (Test-Path -LiteralPath $exe)) { throw "No existe $exe" }
    $dir = if ($Where -eq 'Desktop') { [Environment]::GetFolderPath('Desktop') } else { [Environment]::GetFolderPath('Programs') }
    $lnk = Join-Path $dir 'ZK-Custom.lnk'
    $sh = New-Object -ComObject WScript.Shell
    $l = $sh.CreateShortcut($lnk)
    $l.TargetPath = $exe; $l.WorkingDirectory = $Root; $l.IconLocation = "$exe,0"; $l.Description = 'Personalizador visual de Windows 11'
    $l.Save()
    try { [ZKCustom.LinkProps]::SetAppId($lnk, $script:ZKAppId) } catch { }
    $lnk
}
