"""Bounded development-only recipe renderer; never installs recognition assets.

All external inputs have caller-supplied SHA-256 pins. Recipes are data, not code.
Draft text geometry is deliberately separate from the production numeric renderer.
"""
from __future__ import annotations

from hashlib import sha256
from io import BytesIO
import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

from tools.metadata_manager_preview import safe_path

MAX_BYTES = 16 * 1024 * 1024


def checked_bytes(root, relative, pin):
    path = safe_path(Path(root), relative)
    if path.stat().st_size > MAX_BYTES:
        raise ValueError('input too large')
    raw = path.read_bytes()
    if len(raw) > MAX_BYTES or sha256(raw).hexdigest() != pin:
        raise ValueError('input SHA-256 mismatch')
    return raw


def integer(value, low, high):
    if type(value) is not int or not low <= value <= high:
        raise ValueError('integer outside recipe bounds')
    return value


def size(value):
    if not isinstance(value, (list, tuple)) or len(value) != 2:
        raise ValueError('invalid size')
    result = tuple(integer(n, 1, 2048) for n in value)
    if math.prod(result) > 1048576:
        raise ValueError('canvas too large')
    return result


def colour(value):
    if not isinstance(value, (list, tuple)) or len(value) != 4:
        raise ValueError('RGBA required')
    return tuple(integer(n, 0, 255) for n in value)


def mask_from_record(record, dimensions):
    dimensions = size(dimensions)
    pixels = math.prod(dimensions)
    encoded = record['bits_hex']
    if not isinstance(encoded, str) or not encoded or len(encoded) > (pixels + 3) // 4:
        raise ValueError('invalid bitset length')
    if any(c not in '0123456789abcdefABCDEF' for c in encoded):
        raise ValueError('invalid bitset')
    bits = int(encoded, 16)
    if record['pixels'] != pixels or bits.bit_length() > pixels or record['ink'] != bits.bit_count():
        raise ValueError('invalid bitset dimensions or ink')
    image = Image.new('L', dimensions)
    image.putdata([255 if bits & (1 << i) else 0 for i in range(pixels)])
    return image


def render(recipe, roots, *, depth=0):
    """Render text, pinned sprites, repeated/layered composites or bank masks.

    Fonts are loaded from verified bytes, preventing a path change between the
    pin check and rasterization. Source images are bounded before decoding.
    """
    if type(recipe) is not dict or depth > 4:
        raise ValueError('invalid recipe nesting')
    kind = recipe['kind']
    if kind == 'mask':
        return mask_from_record(recipe['record'], recipe['size'])
    canvas_size = size(recipe['size'])
    if kind == 'text':
        text = recipe['text']
        if not isinstance(text, str) or not 1 <= len(text) <= 128 or any(ord(c) < 32 for c in text):
            raise ValueError('invalid text')
        font_ref = recipe['font']
        font = ImageFont.truetype(BytesIO(checked_bytes(roots[font_ref['root']],
            font_ref['path'], font_ref['sha256'])), integer(recipe['font_size'], 1, 256))
        stroke = integer(recipe.get('stroke', 0), 0, 12)
        shear = recipe.get('shear', 0)
        if type(shear) not in (int, float) or not math.isfinite(shear) or abs(shear) > 1:
            raise ValueError('invalid shear')
        image = Image.new('RGBA', canvas_size, colour(recipe.get('background', [0, 0, 0, 0])))
        draw = ImageDraw.Draw(image)
        box = draw.textbbox((0, 0), text, font=font, stroke_width=stroke)
        # Draft composition uses a bounded, centered label. No automatic fit or
        # recognition calibration is inferred from this preview geometry.
        if box[2] - box[0] > image.width or box[3] - box[1] > image.height:
            image.close()
            raise ValueError('text exceeds canvas')
        xy = ((image.width - box[2] - box[0]) / 2, (image.height - box[3] - box[1]) / 2)
        draw.text(xy, text, font=font, fill=colour(recipe['fill']), stroke_width=stroke,
                  stroke_fill=colour(recipe.get('outline', recipe['fill'])))
        if shear:
            original = image
            image = original.transform(canvas_size, Image.Transform.AFFINE,
                (1, -shear, shear * image.height / 2, 0, 1, 0), Image.Resampling.BICUBIC)
            original.close()
        return image
    if kind == 'sprite':
        ref = recipe['source']
        raw = checked_bytes(roots[ref['root']], ref['path'], ref['sha256'])
        with Image.open(BytesIO(raw)) as source:
            if source.format != 'PNG' or source.width * source.height > 16 * 1048576:
                raise ValueError('invalid sprite')
            image = source.convert('RGBA')
        try:
            crop = recipe.get('crop')
            if crop is not None:
                if not isinstance(crop, list) or len(crop) != 4 or any(type(v) is not int for v in crop):
                    raise ValueError('invalid crop')
                x0, y0, x1, y1 = crop
                if not (0 <= x0 < x1 <= image.width and 0 <= y0 < y1 <= image.height):
                    raise ValueError('crop outside source')
                cropped = image.crop(crop)
                image.close()
                image = cropped
            return image.resize(canvas_size, Image.Resampling.LANCZOS)
        finally:
            image.close()
    if kind == 'compose':
        layers = recipe['layers']
        if not isinstance(layers, list) or not 1 <= len(layers) <= 32:
            raise ValueError('invalid layers')
        image = Image.new('RGBA', canvas_size, colour(recipe.get('background', [0, 0, 0, 0])))
        try:
            for layer in layers:
                x, y = layer['at']
                integer(x, 0, image.width - 1)
                integer(y, 0, image.height - 1)
                with render(layer['recipe'], roots, depth=depth+1) as component:
                    if x + component.width > image.width or y + component.height > image.height:
                        raise ValueError('layer outside canvas')
                    with component.convert('RGBA') as rgba:
                        image.alpha_composite(rgba, (x, y))
            return image
        except Exception:
            image.close()
            raise
    raise ValueError('unknown recipe kind')


def png_bytes(image):
    stream = BytesIO()
    image.save(stream, 'PNG')
    return stream.getvalue()
