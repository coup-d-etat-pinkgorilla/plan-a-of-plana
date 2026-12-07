"""Recreate the ten legacy slot numerals from the installed font."""
from io import BytesIO

from PIL import Image, ImageDraw, ImageFilter, ImageFont


CELL = (22, 34)


def silhouette(font, digit, placement):
    x, y, width, height, slant, threshold = placement
    with Image.new('L', (128, 128)) as sheet:
        ImageDraw.Draw(sheet).text((0, 0), digit, font=font, fill=255, anchor='lt')
        with sheet.crop(sheet.getbbox()) as letter, letter.resize((width, height), Image.Resampling.LANCZOS) as scaled:
            with Image.new('L', CELL) as canvas:
                canvas.paste(scaled, (x, y))
                with canvas.transform(CELL, Image.Transform.AFFINE, (1, slant, -slant * 16, 0, 1, 0),
                                      Image.Resampling.BILINEAR) as italic:
                    return italic.point(lambda v: 255 if v >= threshold else 0)


def png(raw_font, digit, placement):
    font = ImageFont.truetype(BytesIO(raw_font), 96)
    with silhouette(font, digit, placement) as mask, BytesIO() as out:
        mask.save(out, format='PNG')
        return out.getvalue()


def regions(mask):
    """Use large spatial bins and distance from the locally drawn stroke."""
    import numpy as np
    with mask.filter(ImageFilter.MinFilter(3)) as inner, mask.filter(ImageFilter.MaxFilter(3)) as outer:
        ink = np.asarray(mask) >= 127
        band = np.where(np.asarray(inner) >= 127, 0, np.where(ink, 1, np.where(np.asarray(outer) >= 127, 2, 3)))
    y, x = np.indices(ink.shape)
    return ((y * 4 // CELL[1]) * 3 + x * 3 // CELL[0]) * 4 + band
