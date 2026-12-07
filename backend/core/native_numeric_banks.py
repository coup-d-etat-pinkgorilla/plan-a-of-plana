"""Generate the registered numeric masks from local fonts and layout alone."""
from __future__ import annotations
from collections import deque
from dataclasses import replace
from hashlib import sha256
from io import BytesIO
from pathlib import Path
import json
from typing import Any
from PIL import Image, ImageDraw, ImageFont, ImageChops
from core.student_scan_recognizer import _normalize_mask
from core.studio_roi_suggestion import StudioRoiSuggestion, StudioTextLayer, extract_studio_roi, render_studio_text_layer

STUDIO = 'templates/student_numeric_studio/position_digit_bank.json'
WHOLE = 'templates/student_numeric_synthetic/whole_value_bank.json'
EQUIPMENT = 'templates/student_equipment/basic_position_digits.json'

def _render_planes(
    font_path: Path,
    digit: str,
    *,
    font_size: int,
    stroke_width: int,
    shear: float,
) -> tuple[Image.Image, Image.Image, Image.Image]:
    font = ImageFont.truetype(BytesIO(font_path), font_size)
    canvas_size = max(96, font_size * 3)
    fill = Image.new("L", (canvas_size, canvas_size))
    combined = Image.new("L", fill.size)
    fill_draw = ImageDraw.Draw(fill)
    combined_draw = ImageDraw.Draw(combined)
    box = combined_draw.textbbox(
        (0, 0), digit, font=font, stroke_width=stroke_width,
    )
    width = box[2] - box[0]
    height = box[3] - box[1]
    anchor = (
        round((canvas_size - width) / 2 - box[0]),
        round((canvas_size - height) / 2 - box[1]),
    )
    fill_draw.text(anchor, digit, font=font, fill=255)
    combined_draw.text(
        anchor,
        digit,
        font=font,
        fill=255,
        stroke_width=stroke_width,
        stroke_fill=255,
    )
    if shear:
        affine = (1, -shear, 0, 0, 1, 0)
        fill = fill.transform(
            fill.size, Image.Transform.AFFINE, affine,
            resample=Image.Resampling.BICUBIC,
        )
        combined = combined.transform(
            combined.size, Image.Transform.AFFINE, affine,
            resample=Image.Resampling.BICUBIC,
        )
    fill = fill.point(lambda value: 255 if value >= 96 else 0)
    combined = combined.point(lambda value: 255 if value >= 96 else 0)
    outline = ImageChops.subtract(combined, fill).point(
        lambda value: 255 if value >= 127 else 0,
    )
    return fill, outline, combined

def _mask_bits(mask: Image.Image) -> tuple[str, int, int]:
    values = list(mask.convert("L").getdata())
    bits = 0
    ink = 0
    for index, value in enumerate(values):
        if value >= 127:
            bits |= 1 << index
            ink += 1
    return format(bits, "x"), ink, len(values)

def _build_whole_value_bank(font_path: Path, fields: dict[str, Any]) -> dict[str, Any]:
    payload: dict[str, Any] = {
        "schema_version": 1,
        "purpose": "compact synthetic whole-value shadow bank",
        "match_size": [64, 32],
        "fields": {},
    }
    for field, rule in fields.items():
        records: list[dict[str, Any]] = []
        for value in range(int(rule["valid_range"][0]), int(rule["valid_range"][1]) + 1):
            fill, outline, combined = _render_planes(
                font_path,
                str(value),
                font_size=int(rule["font_size"]),
                stroke_width=int(rule["stroke_width"]),
                shear=float(rule["shear"]),
            )
            try:
                selected = {"fill": fill, "outline": outline, "combined": combined}[str(rule["mask_variant"])]
                normalized = _normalize_mask(selected, size=(64, 32), padding=2)
                if normalized is None:
                    raise ValueError(f"empty whole-value template: {field}:{value}")
                bits_hex, ink, pixels = _mask_bits(normalized)
                normalized.close()
            finally:
                fill.close()
                outline.close()
                combined.close()
            records.append({"value": value, "bits_hex": bits_hex, "ink": ink, "pixels": pixels})
        payload["fields"][field] = {
            "mask_variant": rule["mask_variant"],
            "valid_range": rule["valid_range"],
            "templates": records,
        }
    return payload
def _components(mask: Image.Image) -> list[list[tuple[int, int]]]:
    source = mask.convert("L")
    active = {
        (x, y)
        for y in range(source.height)
        for x in range(source.width)
        if source.getpixel((x, y)) >= 127
    }
    source.close()
    result: list[list[tuple[int, int]]] = []
    while active:
        start = active.pop()
        queue = deque([start])
        component = [start]
        while queue:
            x, y = queue.popleft()
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    if not dx and not dy:
                        continue
                    point = (x + dx, y + dy)
                    if point in active:
                        active.remove(point)
                        queue.append(point)
                        component.append(point)
        result.append(component)
    return result

def _keep_digit_component(
    mask: Image.Image,
    *,
    prefer_largest_tall: bool = False,
) -> tuple[Image.Image, dict[str, int]]:
    components = _components(mask)
    result = Image.new("L", mask.size)
    if not components:
        return result, {"components": 0, "removed_ink": 0, "kept_ink": 0}
    width, height = mask.size

    if prefer_largest_tall:
        minimum_height = max(3, round(height * 0.30))
        tall = [
            component
            for component in components
            if max(y for _x, y in component) - min(y for _x, y in component) + 1 >= minimum_height
        ]
        kept = max(tall or components, key=len)
    else:
        def score(component: list[tuple[int, int]]) -> tuple[int, int, float]:
            touches = sum(x in (0, width - 1) or y in (0, height - 1) for x, y in component)
            center = sum(abs(x - (width - 1) / 2.0) for x, _y in component) / len(component)
            return (-touches, len(component), -center)

        kept = max(components, key=score)
    pixels = result.load()
    for x, y in kept:
        pixels[x, y] = 255
    total = sum(len(component) for component in components)
    return result, {
        "components": len(components),
        "removed_ink": total - len(kept),
        "kept_ink": len(kept),
    }

def _synthetic_mask(image: Image.Image) -> Image.Image:
    alpha = image.convert("RGBA").getchannel("A").point(lambda value: 255 if value >= 32 else 0)
    cleaned, _stats = _keep_digit_component(alpha)
    alpha.close()
    return cleaned

def _render_roi(
    layer: StudioTextLayer,
    roi: StudioRoiSuggestion,
    reference_size: tuple[int, int],
    font_path: Path,
    *,
    include_stroke: bool,
) -> Image.Image:
    layer_image = render_studio_text_layer(
        layer,
        font_path=font_path,
        white_mask=True,
        include_stroke=include_stroke,
    )
    virtual = Image.new("RGBA", reference_size)
    virtual.alpha_composite(layer_image, dest=(layer.x, layer.y))
    layer_image.close()
    result = extract_studio_roi(
        virtual,
        roi,
        reference_size=reference_size,
        preserve_source_alpha=True,
    )
    virtual.close()
    return result

def render_whole(public_font, fields):
    payload=_build_whole_value_bank(public_font,fields)
    return (json.dumps(payload,ensure_ascii=False,separators=(',',':'))+'\n').encode()


def render_studio(bold_path, layout):
    rows=[]
    for record in layout['rows'].values():
        roi=StudioRoiSuggestion(**record['roi'])
        layer=StudioTextLayer(**record['layer'],font_path=bold_path)
        for digit in '0123456789':
            actual=replace(layer,text=layer.text+digit)
            with _render_roi(actual,roi,layout['size'],bold_path,include_stroke=record['use_stroke']) as image, _synthetic_mask(image) as mask:
                bits,ink,pixels=_mask_bits(mask)
                with BytesIO() as png:
                    mask.save(png,'PNG')
                    pin=sha256(png.getvalue()).hexdigest()
                rows.append(dict(roi=roi.name,field=record['field'],digit=digit,width=mask.width,height=mask.height,
                                 pixels=pixels,ink=ink,bits_hex=bits,source_sha256=pin))
    payload=dict(schema_version=1,purpose='production Studio-aligned numeric position bank',
                 template_count=len(rows),sources=layout['sources'],processing={
                    key:layout['processing'][key] for key in ('source_foreground','template_color','comparison','production')},
                 templates=sorted(rows,key=lambda r:(r['field'],r['roi'],r['digit'])))
    return (json.dumps(payload,ensure_ascii=False,indent=2)+'\n').encode()


def render_equipment(public_font, region):
    from core.student_equipment_recognizer import (
        PreparedBinaryGlyph, StudentEquipmentRecognizer, _text_mask_variants,
        render_equipment_level, sample_equipment_level, _normalize_mask as normalize_equipment,
    )
    font=ImageFont.truetype(BytesIO(public_font),30)
    rows=[]
    for pos,digit,value in [(1,n,n) for n in range(1,10)]+[(2,n,n+10) for n in range(10)]:
        crop=sample_equipment_level(lambda n:render_equipment_level(n,font),1,value,region)
        if crop is None:raise ValueError('invalid registered equipment geometry')
        with crop:
            cells=StudentEquipmentRecognizer._level_cells(crop,region)
            try:
                variants=_text_mask_variants(cells[pos-1])
                try:
                    normalized=normalize_equipment(variants['fill'])
                    if normalized is None:raise ValueError('empty position glyph')
                    with normalized:prepared=PreparedBinaryGlyph.from_mask(normalized)
                finally:
                    for v in variants.values():v.close()
            finally:
                for cell in cells:cell.close()
        if prepared is None:raise ValueError('empty equipment mask')
        rows.append(dict(position=pos,digit=str(digit),source_value=value,bits_hex=format(prepared.bits,'x'),ink=prepared.ink,pixels=prepared.pixels))
    result=dict(schema_version=1,purpose='student basic equipment position digit masks',
                font_rule='user-reviewed GyeonggiTitle Medium, white fill, 1px #505878 outline, shear -0.25',
                positions={'1':list('123456789'),'2':list('0123456789')},template_count=len(rows),templates=rows)
    return (json.dumps(result,ensure_ascii=False,indent=2)+'\n').encode()
