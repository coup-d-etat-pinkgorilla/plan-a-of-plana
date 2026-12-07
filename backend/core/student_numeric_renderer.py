"""Runtime form of the reviewed v7 numeric renderer, using a local font.

No template pixels, calibration captures or developer tools are runtime inputs.
The algorithm is the render_position_mask path of the existing v7 bank builder.
"""
from __future__ import annotations

import io
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFont


def render_numeric_template(font_path: Path | bytes, entry: dict, fields: dict) -> bytes:
    field = entry['numeric_field']
    rule = fields[field]
    width, position, digit = entry['layout_width'], entry['position'], entry['digit']
    size = entry['font_size']
    if (type(width) is not int or width not in rule['layouts']
            or type(position) is not int or not 0 <= position < width
            or not isinstance(digit, str) or digit not in '0123456789' or len(digit) != 1
            or type(size) is not int or not 1 <= size <= 128):
        raise ValueError('invalid numeric recipe')
    text = list('100')[:width]
    text[position] = digit
    text = ''.join(text)
    source = io.BytesIO(font_path) if isinstance(font_path, bytes) else str(font_path)
    font = ImageFont.truetype(source, size)
    output_size = tuple(rule['output_size'])
    if len(output_size) != 2 or any(type(n) is not int or not 1 <= n <= 256 for n in output_size):
        raise ValueError('invalid numeric raster size')
    fill = Image.new('L', output_size)
    combined = Image.new('L', output_size)
    outline = None
    cells = []
    try:
        stroke = rule['stroke_width']
        drawing = ImageDraw.Draw(combined)
        box = drawing.textbbox((0, 0), text, font=font, stroke_width=stroke)
        anchor = (round((fill.width - (box[2] - box[0])) / 2 - box[0]),
                  round((fill.height - (box[3] - box[1])) / 2 - box[1]))
        ImageDraw.Draw(fill).text(anchor, text, font=font, fill=255)
        drawing.text(anchor, text, font=font, fill=255, stroke_width=stroke, stroke_fill=255)
        shear = float(rule['shear'])
        if shear:
            matrix = (1, -shear, 0, 0, 1, 0)
            old = fill
            fill = old.transform(old.size, Image.Transform.AFFINE, matrix, resample=Image.Resampling.BICUBIC)
            old.close()
            old = combined
            combined = old.transform(old.size, Image.Transform.AFFINE, matrix, resample=Image.Resampling.BICUBIC)
            old.close()
        old = fill
        fill = old.point(lambda value: 255 if value >= 96 else 0)
        old.close()
        old = combined
        combined = old.point(lambda value: 255 if value >= 96 else 0)
        old.close()
        with ImageChops.subtract(combined, fill) as difference:
            outline = difference.point(lambda value: 255 if value >= 127 else 0)
        selected = {'fill': fill, 'combined': combined, 'outline': outline}[rule['mask_variant']]
        from core.student_scan_recognizer import split_relationship_rank_digits
        cells = split_relationship_rank_digits(selected, width)
        if len(cells) != width:
            raise ValueError('numeric recipe did not yield complete glyphs')
        output = io.BytesIO()
        cells[position].save(output, 'PNG')
        return output.getvalue()
    finally:
        for image in (fill, combined, outline, *cells):
            if image is not None:
                image.close()
