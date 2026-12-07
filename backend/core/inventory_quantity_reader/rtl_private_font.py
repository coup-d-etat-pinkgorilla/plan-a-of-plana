"""Draw the pinned Korean quantity font into private, offscreen Windows bitmaps."""
from contextlib import contextmanager
from hashlib import sha256
import ctypes as C
from ctypes import wintypes as W
from PIL import Image, ImageChops


class Header(C.Structure):
    _fields_=[('size',W.DWORD),('width',W.LONG),('height',W.LONG),
              ('planes',W.WORD),('bits',W.WORD),('compression',W.DWORD),
              ('image_size',W.DWORD),('xppm',W.LONG),('yppm',W.LONG),
              ('used',W.DWORD),('important',W.DWORD)]


class Info(C.Structure):
    _fields_=[('header',Header),('color',W.DWORD)]


def raster(gdi, dc, char, em):
    declarations={
        'CreateDIBSection':([W.HDC,C.POINTER(Info),W.UINT,C.POINTER(W.LPVOID),W.HANDLE,W.DWORD],W.HANDLE),
        'SetTextAlign':([W.HDC,W.UINT],W.UINT),
        'SetTextColor':([W.HDC,W.DWORD],W.DWORD),
        'SetBkMode':([W.HDC,C.c_int],C.c_int),
        'TextOutW':([W.HDC,C.c_int,C.c_int,W.LPCWSTR,C.c_int],W.BOOL),
        'GetTextExtentPoint32W':([W.HDC,W.LPCWSTR,C.c_int,C.POINTER(W.SIZE)],W.BOOL),
        'GdiFlush':([],W.BOOL),
    }
    for name,(args,result) in declarations.items():
        fn=getattr(gdi,name);fn.argtypes=args;fn.restype=result
    extent=W.SIZE()
    if not gdi.GetTextExtentPoint32W(dc,char,1,C.byref(extent)) or extent.cx<=0:
        raise OSError('text extent unavailable')
    side=em*8;origin=em*4
    info=Info(Header(C.sizeof(Header),side,-side,1,32,0,side*side*4,0,0,0,0),0)
    pixels=W.LPVOID();bitmap=gdi.CreateDIBSection(dc,C.byref(info),0,C.byref(pixels),None,0)
    if not bitmap or not pixels:
        if bitmap:gdi.DeleteObject(bitmap)
        raise OSError('private DIB creation failed')
    previous=None
    try:
        previous=gdi.SelectObject(dc,bitmap)
        if not previous or previous==C.c_void_p(-1).value:
            previous=None;raise OSError('private bitmap selection failed')
        C.memset(pixels,0,side*side*4)
        if gdi.SetTextAlign(dc,24)==0xffffffff or gdi.SetTextColor(dc,0xffffff)==0xffffffff or not gdi.SetBkMode(dc,1):
            raise OSError('offscreen text mode failed')
        if not gdi.TextOutW(dc,origin,origin,char,1) or not gdi.GdiFlush():
            raise OSError('offscreen glyph draw failed')
        with Image.frombytes('RGB',(side,side),C.string_at(pixels,side*side*4),'raw','BGRX') as image:
            red,green,blue=image.split()
            try:
                with ImageChops.difference(red,green) as rg,ImageChops.difference(red,blue) as rb:
                    if rg.getbbox() or rb.getbbox():raise ValueError('unexpected subpixel color raster')
                box=red.getbbox()
                if box is None:
                    return dict(char=char,minX=0,maxX=0,minY=0,maxY=0,advance=extent.cx),None
                if box[0]<=0 or box[1]<=0 or box[2]>=side or box[3]>=side:
                    raise ValueError('glyph clipped by private canvas')
                mask=red.crop(box)
            finally:
                red.close();green.close();blue.close()
        return dict(char=char,minX=box[0]-origin,maxX=box[2]-origin,
                    minY=origin-box[3],maxY=origin-box[1],advance=extent.cx),mask
    finally:
        if previous:gdi.SelectObject(dc,previous)
        gdi.DeleteObject(bitmap)


@contextmanager
def private_font(raw, expected_sha256, *, em=44, italic=True):
    if sha256(raw).hexdigest() != expected_sha256:
        raise ValueError('font pin mismatch')
    if (em, italic) not in ((44, True), (54, True), (58, True), (34, False), (40, False), (48, False)):
        raise ValueError('unreviewed font size')
    family = 'GyeonggiTitle Bold'
    gdi = C.WinDLL('gdi32', use_last_error=True)
    declarations = {
        'AddFontMemResourceEx': ([W.LPVOID, W.DWORD, W.LPVOID, C.POINTER(W.DWORD)], W.HANDLE),
        'RemoveFontMemResourceEx': ([W.HANDLE], W.BOOL),
        'CreateCompatibleDC': ([W.HDC], W.HDC),
        'DeleteDC': ([W.HDC], W.BOOL),
        'CreateFontW': ([C.c_int] * 5 + [W.DWORD] * 8 + [W.LPCWSTR], W.HANDLE),
        'SelectObject': ([W.HDC, W.HANDLE], W.HANDLE),
        'DeleteObject': ([W.HANDLE], W.BOOL),
        'GetFontData': ([W.HDC, W.DWORD, W.DWORD, W.LPVOID, W.DWORD], W.DWORD),
        'GetGlyphIndicesW': ([W.HDC, W.LPCWSTR, C.c_int, C.POINTER(W.WORD), W.DWORD], W.DWORD),
    }
    for name, (args, result) in declarations.items():
        function = getattr(gdi, name)
        function.argtypes, function.restype = args, result
    font_bytes = C.create_string_buffer(raw)
    added = W.DWORD()
    registration = gdi.AddFontMemResourceEx(font_bytes, len(raw), None, C.byref(added))
    if not registration:
        raise OSError('private font registration failed')
    dc = font = previous = None
    try:
        if added.value < 1:
            raise OSError('font registration returned no faces')
        dc = gdi.CreateCompatibleDC(None)
        if not dc:
            raise OSError('offscreen DC creation failed')
        # Negative height requests character/em height, not cell height.
        # Weight selects the physical Bold face; italic is an explicit variant.
        font = gdi.CreateFontW(-em, 0, 0, 0, 700, int(italic), 0, 0,
                               1, 7, 0, 4, 0, family)
        if not font:
            raise OSError('font creation failed')
        previous = gdi.SelectObject(dc, font)
        if not previous or previous == C.c_void_p(-1).value:
            previous = None
            raise OSError('font selection failed')
        size = gdi.GetFontData(dc, 0, 0, None, 0)
        if size != len(raw):
            raise ValueError(f'selected font byte count differs from pin: {size} != {len(raw)}; requested {family!r}')
        selected = C.create_string_buffer(size)
        if gdi.GetFontData(dc, 0, 0, selected, size) != size or sha256(selected.raw).hexdigest() != expected_sha256:
            raise ValueError('selected font differs from pin')
        yield gdi, dc
    finally:
        if previous:
            gdi.SelectObject(dc, previous)
        if font:
            gdi.DeleteObject(font)
        if dc:
            gdi.DeleteDC(dc)
        gdi.RemoveFontMemResourceEx(registration)
