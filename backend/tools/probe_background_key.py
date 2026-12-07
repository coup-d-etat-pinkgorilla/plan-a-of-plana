"""Probe: does the Steam Blue Archive client consume a posted arrow key while NOT foreground,
and does it foreground itself when it does?  (student-scan background navigation, 2026-09-27)

Run on Windows with the student detail screen open and ANOTHER window focused:
    py -3.11 backend/tools/probe_background_key.py [--key right|left] [--repeat 1] [--wait 1.2]
The script never calls SetForegroundWindow. It captures the client via PrintWindow before/after,
posts WM_KEYDOWN/WM_KEYUP to the game HWND, and prints whether the frame changed and whether the
foreground window changed. Frames are saved next to this script as probe_bg_before.png / after.png.
"""
from __future__ import annotations
import argparse, ctypes, sys, time
from ctypes import wintypes

u = ctypes.WinDLL("user32", use_last_error=True); g = ctypes.WinDLL("gdi32", use_last_error=True)
H = ctypes.c_void_p  # 64-bit handles: never leave ctypes' 32-bit int default
u.GetForegroundWindow.restype = H; u.GetDC.restype = H; u.GetDC.argtypes = [H]
u.ReleaseDC.argtypes = [H, H]; u.GetClientRect.argtypes = [H, ctypes.POINTER(wintypes.RECT)]
u.PrintWindow.argtypes = [H, H, wintypes.UINT]; u.MapVirtualKeyW.argtypes = [wintypes.UINT, wintypes.UINT]
u.PostMessageW.argtypes = [H, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM]
u.IsWindowVisible.argtypes = [H]; u.GetWindowTextLengthW.argtypes = [H]; u.GetWindowTextW.argtypes = [H, wintypes.LPWSTR, ctypes.c_int]
g.CreateCompatibleDC.restype = H; g.CreateCompatibleDC.argtypes = [H]
g.CreateCompatibleBitmap.restype = H; g.CreateCompatibleBitmap.argtypes = [H, ctypes.c_int, ctypes.c_int]
g.SelectObject.restype = H; g.SelectObject.argtypes = [H, H]
g.GetDIBits.argtypes = [H, H, wintypes.UINT, wintypes.UINT, ctypes.c_void_p, ctypes.c_void_p, wintypes.UINT]
g.DeleteObject.argtypes = [H]; g.DeleteDC.argtypes = [H]
WNDENUMPROC = ctypes.WINFUNCTYPE(wintypes.BOOL, ctypes.c_void_p, wintypes.LPARAM)
WM_KEYDOWN, WM_KEYUP = 0x0100, 0x0101
VK = {"left": 0x25, "right": 0x27}

def find_window(title_contains="Blue Archive"):
    found = []
    def cb(hwnd, _):
        n = u.GetWindowTextLengthW(hwnd)
        if n and u.IsWindowVisible(hwnd):
            buf = ctypes.create_unicode_buffer(n + 1); u.GetWindowTextW(hwnd, buf, n + 1)
            if title_contains in buf.value: found.append((hwnd, buf.value))
        return True
    u.EnumWindows(WNDENUMPROC(cb), 0)
    return found

class BITMAPINFOHEADER(ctypes.Structure):
    _fields_ = [("biSize", wintypes.DWORD), ("biWidth", wintypes.LONG), ("biHeight", wintypes.LONG), ("biPlanes", wintypes.WORD),
                ("biBitCount", wintypes.WORD), ("biCompression", wintypes.DWORD), ("biSizeImage", wintypes.DWORD),
                ("biXPelsPerMeter", wintypes.LONG), ("biYPelsPerMeter", wintypes.LONG), ("biClrUsed", wintypes.DWORD), ("biClrImportant", wintypes.DWORD)]
class BITMAPINFO(ctypes.Structure):
    _fields_ = [("bmiHeader", BITMAPINFOHEADER), ("bmiColors", wintypes.DWORD * 3)]

def capture(hwnd):
    rc = wintypes.RECT(); u.GetClientRect(hwnd, ctypes.byref(rc)); w, h = rc.right, rc.bottom
    dc = u.GetDC(hwnd); mem = g.CreateCompatibleDC(dc); bmp = g.CreateCompatibleBitmap(dc, w, h); old = g.SelectObject(mem, bmp)
    ok = u.PrintWindow(hwnd, mem, 3)  # PW_CLIENTONLY | PW_RENDERFULLCONTENT
    g.SelectObject(mem, old)
    bi = BITMAPINFO(); bi.bmiHeader.biSize = ctypes.sizeof(BITMAPINFOHEADER); bi.bmiHeader.biWidth = w; bi.bmiHeader.biHeight = -h
    bi.bmiHeader.biPlanes = 1; bi.bmiHeader.biBitCount = 32
    buf = ctypes.create_string_buffer(w * h * 4); g.GetDIBits(mem, bmp, 0, h, buf, ctypes.byref(bi), 0)
    g.DeleteObject(bmp); g.DeleteDC(mem); u.ReleaseDC(hwnd, dc)
    return ok, w, h, bytes(buf)

def save(path, w, h, raw):
    try:
        from PIL import Image
        Image.frombuffer("RGBA", (w, h), raw, "raw", "BGRA", 0, 1).save(path)
    except Exception as exc:  # Pillow optional
        print("  (frame not saved:", exc, ")")

def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--key", default="right", choices=list(VK)); ap.add_argument("--repeat", type=int, default=1)
    ap.add_argument("--wait", type=float, default=1.2); a = ap.parse_args()
    wins = find_window()
    if not wins: sys.exit("Blue Archive window not found")
    hwnd, title = wins[0]; print("target:", hex(hwnd), title)
    fg0 = u.GetForegroundWindow()
    print("foreground before:", hex(fg0 or 0), "(is game)" if fg0 == hwnd else "(other window)")
    if fg0 == hwnd: print("!! focus another window first so the probe measures background delivery"); 
    ok, w, h, before = capture(hwnd); print("PrintWindow before:", bool(ok), f"{w}x{h}"); save("probe_bg_before.png", w, h, before)
    vk = VK[a.key]; scan = u.MapVirtualKeyW(vk, 0) & 0xFF; down = 1 | (scan << 16) | (1 << 24)
    for _ in range(a.repeat):
        r1 = u.PostMessageW(hwnd, WM_KEYDOWN, vk, down); time.sleep(0.03)
        r2 = u.PostMessageW(hwnd, WM_KEYUP, vk, down | (1 << 30) | (1 << 31)); print("posted:", bool(r1), bool(r2))
        time.sleep(a.wait)
    fg1 = u.GetForegroundWindow(); ok, w, h, after = capture(hwnd); save("probe_bg_after.png", w, h, after)
    diff = sum(1 for i in range(0, len(before), 16) if before[i:i+3] != after[i:i+3]) / (len(before) / 16)
    print("foreground after:", hex(fg1 or 0), "-> game took foreground" if fg1 == hwnd and fg0 != hwnd else "-> unchanged")
    print(f"frame changed pixels (sampled): {diff:.1%}  => {'KEY CONSUMED' if diff > 0.02 else 'no visible change'}")

if __name__ == "__main__":
    main()
