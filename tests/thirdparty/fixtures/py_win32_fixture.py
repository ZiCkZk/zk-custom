# py_win32_fixture.py - Ventana Win32 clasica (clase propia, sin Tk) dentro de python.exe (BUG-006/007).
# python.exe no esta en la lista blanca del cristal interior: esta ventana tiene que quedar con su interior nativo
# (opaco y legible), mientras que una ventana TkTopLevel del mismo python.exe conserva el cristal por familia.
# Uso: py -3 -I py_win32_fixture.py <json de salida>
import ctypes
import json
import sys
from ctypes import wintypes as W

user32 = ctypes.WinDLL('user32', use_last_error=True)
gdi32 = ctypes.WinDLL('gdi32')
kernel32 = ctypes.WinDLL('kernel32')
LRESULT = ctypes.c_ssize_t
WNDPROC = ctypes.WINFUNCTYPE(LRESULT, W.HWND, W.UINT, W.WPARAM, W.LPARAM)


class WNDCLASSW(ctypes.Structure):
    _fields_ = [('style', W.UINT), ('lpfnWndProc', WNDPROC), ('cbClsExtra', ctypes.c_int), ('cbWndExtra', ctypes.c_int),
                ('hInstance', W.HINSTANCE), ('hIcon', W.HICON), ('hCursor', W.HANDLE), ('hbrBackground', W.HBRUSH),
                ('lpszMenuName', W.LPCWSTR), ('lpszClassName', W.LPCWSTR)]


class PAINTSTRUCT(ctypes.Structure):
    _fields_ = [('hdc', W.HDC), ('fErase', W.BOOL), ('rcPaint', W.RECT), ('fRestore', W.BOOL), ('fIncUpdate', W.BOOL),
                ('rgbReserved', ctypes.c_byte * 32)]


user32.DefWindowProcW.argtypes = [W.HWND, W.UINT, W.WPARAM, W.LPARAM]
user32.DefWindowProcW.restype = LRESULT
user32.CreateWindowExW.argtypes = [W.DWORD, W.LPCWSTR, W.LPCWSTR, W.DWORD, ctypes.c_int, ctypes.c_int, ctypes.c_int,
                                   ctypes.c_int, W.HWND, W.HMENU, W.HINSTANCE, W.LPVOID]
user32.CreateWindowExW.restype = W.HWND
user32.BeginPaint.argtypes = [W.HWND, ctypes.POINTER(PAINTSTRUCT)]
user32.BeginPaint.restype = W.HDC
user32.EndPaint.argtypes = [W.HWND, ctypes.POINTER(PAINTSTRUCT)]
user32.DrawTextW.argtypes = [W.HDC, W.LPCWSTR, ctypes.c_int, ctypes.POINTER(W.RECT), W.UINT]
user32.GetSysColorBrush.restype = W.HBRUSH
user32.LoadCursorW.argtypes = [W.HINSTANCE, W.LPVOID]
user32.LoadCursorW.restype = W.HANDLE
gdi32.SetBkMode.argtypes = [W.HDC, ctypes.c_int]
kernel32.GetModuleHandleW.restype = W.HMODULE

WM_DESTROY, WM_PAINT = 0x0002, 0x000F
WS_OVERLAPPEDWINDOW, WS_VISIBLE = 0x00CF0000, 0x10000000


@WNDPROC
def wnd_proc(hwnd, msg, wp, lp):
    if msg == WM_PAINT:
        ps = PAINTSTRUCT()
        hdc = user32.BeginPaint(hwnd, ctypes.byref(ps))
        gdi32.SetBkMode(hdc, 1)   # TRANSPARENT
        rc = W.RECT(20, 20, 520, 60)
        user32.DrawTextW(hdc, 'Texto de prueba ZK', -1, ctypes.byref(rc), 0x24)   # DT_SINGLELINE | DT_VCENTER
        rc = W.RECT(20, 70, 520, 110)
        user32.DrawTextW(hdc, 'Ventana Win32 en Python', -1, ctypes.byref(rc), 0x24)
        user32.EndPaint(hwnd, ctypes.byref(ps))
        return 0
    if msg == WM_DESTROY:
        user32.PostQuitMessage(0)
        return 0
    return user32.DefWindowProcW(hwnd, msg, wp, lp)


def main():
    out = sys.argv[1]
    hinst = kernel32.GetModuleHandleW(None)
    wc = WNDCLASSW()
    wc.lpfnWndProc = wnd_proc
    wc.hInstance = hinst
    wc.hCursor = user32.LoadCursorW(None, ctypes.c_void_p(32512))   # IDC_ARROW
    wc.hbrBackground = user32.GetSysColorBrush(5)                   # COLOR_WINDOW: fondo claro nativo
    wc.lpszClassName = 'ZKPyWin32'
    if not user32.RegisterClassW(ctypes.byref(wc)):
        raise ctypes.WinError(ctypes.get_last_error())
    hwnd = user32.CreateWindowExW(0, 'ZKPyWin32', 'ZK Python Win32', WS_OVERLAPPEDWINDOW | WS_VISIBLE,
                                  200, 200, 560, 360, None, None, hinst, None)
    if not hwnd:
        raise ctypes.WinError(ctypes.get_last_error())
    with open(out, 'w', encoding='utf-8') as f:
        json.dump({'hwnd': int(hwnd)}, f)
    msg = W.MSG()
    while user32.GetMessageW(ctypes.byref(msg), None, 0, 0) > 0:
        user32.TranslateMessage(ctypes.byref(msg))
        user32.DispatchMessageW(ctypes.byref(msg))


if __name__ == '__main__':
    main()
