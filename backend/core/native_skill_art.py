"""Reconstruct the reviewed basic and growth skill templates using local Korean UI artwork."""
from contextlib import ExitStack
from core.native_art_identity import matches_png
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFont

from core.native_inventory_name_scene import nine_slice

ASSET = "templates/generated/student_basic_skills/levels.png"
RECIPE_PIN = "85586918d2635de4342da7d5f520123cbd47d45375d9c1885b69f8db8f90877d"

def label(text, spec, font):
    canvas = Image.new("RGBA", spec["canvas"])
    width = sum(font.getlength(c) for c in text) + spec["spacing"] * (len(text) - 1)
    x = (canvas.width - width) * spec["alignment"]
    ascent, descent = font.getmetrics()
    baseline = (canvas.height - ascent - descent) / 2 + ascent
    draw = ImageDraw.Draw(canvas)
    for char in text:
        draw.text((x, baseline), char, font=font, fill=tuple(spec["rgba"]), anchor="ls")
        x += font.getlength(char) + spec["spacing"]
    return canvas


def basic_outputs(layout, font_bytes, art_bytes):
    rows = layout["positions"]
    width = sum(r["size"][0] for r in rows)
    height = max(r["size"][1] * (5 if r["layout"] == "circle" else 10) for r in rows)
    with (
        Image.open(BytesIO(art_bytes)) as art,
        Image.new("RGB", (width, height), "white") as sheet,
    ):
        x = 0
        outputs = {}
        for row in rows:
            is_ex = row["layout"] == "circle"
            limit = 5 if is_ex else 10
            font = ImageFont.truetype(BytesIO(font_bytes), row["font"]["em"])
            for value in range(1, limit + 1):
                with Image.new("RGBA", row["size"], "white") as cell:
                    if is_ex:
                        with art.crop(layout["art"][f"circle_{row['width']}"]) as arc:
                            cell.alpha_composite(arc)
                    if is_ex and value == limit:
                        with art.crop(layout["art"][f"max_{row['width']}"]) as glyph:
                            cell.alpha_composite(glyph)
                    elif is_ex:
                        with (
                            label(f"Lv.{value}", row["font"], font) as raw,
                            raw.transform(
                                cell.size,
                                Image.Transform.AFFINE,
                                row["inverse"],
                                Image.Resampling.BICUBIC,
                            ) as glyph,
                        ):
                            cell.alpha_composite(glyph)
                    else:
                        if value == limit:
                            raw = art.crop(layout["art"]["normal_max"])
                            box = row["max"]
                        else:
                            raw = label(f"Lv.{value}", row["font"], font)
                            box = row["number"]
                        with (
                            raw,
                            raw.resize(box["size"], Image.Resampling.LANCZOS) as glyph,
                        ):
                            cell.alpha_composite(glyph, box["position"])
                    with cell.convert("RGB") as rgb:
                        sheet.paste(rgb, (x, (value - 1) * rgb.height))
                        if row["width"] == 2560:
                            add_reference(outputs, row["layout"], value, limit, rgb)
            x += row["size"][0]
        with BytesIO() as stream:
            sheet.save(stream, format="PNG")
            blob = stream.getvalue()
        if (
            len(blob) != layout["sheet_bytes"]
            or sha256(blob).hexdigest() != layout["sheet_sha256"]
        ):
            raise ValueError(
                "Rendered basic skill sheet differs from the reviewed scanner input"
            )
        outputs[ASSET] = blob
    return outputs


def add_reference(outputs, layout, value, limit, image):
    if layout in ("normal2", "normal3") and value != limit:
        return
    label = "max" if value == limit else str(value)
    basename = {"normal2": "max_2", "normal3": "max_3"}.get(layout, label)
    group = "ex" if layout == "circle" else "normal"
    path = f"templates/student_basic/basic_skill/{group}/{basename}.png"
    with BytesIO() as stream:
        if layout == "normal2":
            # Preserve the 89-pixel reference width consumed by the older bank.
            with image.resize((89, 50), Image.Resampling.LANCZOS) as adapted:
                adapted.save(stream, format="PNG")
        else:
            image.save(stream, format="PNG")
        outputs[path] = stream.getvalue()


SLOT_LIMITS = {"ex_skill": 5, "skill1": 10, "skill2": 10, "skill3": 10}
WIDTHS = (1280, 1920, 2560)


def draw_label(text, font, layout):
    image = Image.new("RGBA", tuple(layout["canvas_size"]))
    spacing = layout["spacing"]
    advance = sum(font.getlength(char) for char in text) + (len(text) - 1) * spacing
    ascent, descent = font.getmetrics()
    x = (image.width - advance) / 2
    baseline = (image.height - ascent - descent) / 2 + ascent
    draw = ImageDraw.Draw(image)
    for char in text:
        draw.text((x, baseline), char, font=font, fill=tuple(layout["color"]), anchor="ls")
        x += font.getlength(char) + spacing
    return image


def render_field(field, layout, font, background, max_sprite):
    variants = [layout["fields"][field][str(width)] for width in WIDTHS]
    limit = SLOT_LIMITS[field]
    width = sum(v["size"][0] for v in variants)
    height = max(v["size"][1] for v in variants) * limit
    sheet = Image.new("RGB", (width, height), "white")
    for grade in range(1, limit + 1):
        x = 0
        with draw_label(f"Lv.{grade}", font, layout) as text:
            for v in variants:
                with background.crop(v["backdrop"]) as tile:
                    with text.resize(v["text_size"], Image.Resampling.LANCZOS) as layer:
                        tile.alpha_composite(layer, v["max_text_xy"] if grade == limit else v["text_xy"])
                    if grade == limit:
                        with max_sprite.resize(v["max_size"], Image.Resampling.LANCZOS) as layer:
                            tile.alpha_composite(layer, v["max_xy"])
                    with tile.convert("RGB") as rgb:
                        sheet.paste(rgb, (x, (grade - 1) * tile.height))
                    x += tile.width
    return sheet



def project(image, geometry, resampling):
    return image.transform(tuple(geometry["size"]), Image.Transform.AFFINE, geometry["inverse"], resampling)


def tinted(image, color):
    with Image.new("RGBA", image.size, tuple(color)) as tint:
        return ImageChops.multiply(image, tint)


def png(image):
    with BytesIO() as output:
        image.save(output, "PNG")
        return output.getvalue()


def draw_basic_art(layout, scenes, sprites):
    bounds = layout["art"]
    size = max(b[2] for b in bounds.values()), max(b[3] for b in bounds.values())
    with Image.new("RGBA", size) as atlas:
        atlas.paste(sprites["ImageFont_Max"], tuple(bounds["normal_max"][:2]))
        for width, record in scenes.items():
            arc = record["arc"]
            with tinted(sprites["Image_Deco_Circle"], arc["tint"]) as ink:
                with project(ink, arc, Image.Resampling.BILINEAR) as layer:
                    atlas.paste(layer, tuple(bounds["circle_" + width][:2]))
            # The verified MAX sprite renderer projects straight-alpha channels independently.
            channels = np.asarray(sprites["ImageFont_Max"], dtype=np.float32) / 255
            result = []
            for ch in range(4):
                with Image.fromarray(channels[..., ch]) as plane:
                    with project(plane, record["maximum"], Image.Resampling.BILINEAR) as sampled:
                        result.append(np.asarray(sampled).copy())
            merged = np.uint8(np.rint(np.clip(np.stack(result, axis=-1), 0, 1) * 255))
            with Image.fromarray(merged) as maximum:
                atlas.paste(maximum, tuple(bounds["max_" + width][:2]))
        return png(atlas)


def menu_canvas(recipe, sprites):
    boxes = [row["backdrop"] for widths in recipe["menu"]["fields"].values() for row in widths.values()]
    with Image.new("RGBA", (max(b[2] for b in boxes), max(b[3] for b in boxes))) as atlas:
        for field, widths in recipe["background"].items():
            for width, layers in widths.items():
                box = recipe["menu"]["fields"][field][width]["backdrop"]
                with Image.new("RGBA", tuple(layers[0]["size"]), "white") as tile:
                    for layer in layers:
                        with nine_slice(sprites[layer["source"]], layer["widget"], layer["borders"], native_ui_extent=True) as sliced:
                            with tinted(sliced, layer["tint"]) as ink:
                                with project(ink, layer, Image.Resampling.BICUBIC) as transformed:
                                    tile.alpha_composite(transformed)
                    atlas.paste(tile, tuple(box[:2]))
        return atlas.copy()


def registered(row):
    return (row.get("scan_kind") == "student" and
            row.get("source_path") in ("generated:student-basic-skills-v1", "generated:student-skill-menu-v1") and
            row.get("purpose") in ("student-basic-skill-sheet", "student-basic-skill-template",
                                   "student-skill-menu-sheet", "student-skill-template"))


def draw(recipe_raw, font, read_sprite, checkpoint):
    if sha256(recipe_raw).hexdigest() != RECIPE_PIN:
        raise ValueError("skill layout pin mismatch")
    recipe = json.loads(recipe_raw)
    basic = recipe["basic"]
    layout = recipe["menu"]
    if font is None or sha256(font).hexdigest() != basic["font_sha256"] or layout["font_sha256"] != basic["font_sha256"]:
        return {}
    with ExitStack() as stack:
        sprites = {}
        for name, pin in recipe["sources"].items():
            raw = read_sprite(name)
            if not matches_png(raw, pin):
                return {}
            with Image.open(BytesIO(raw)) as image:
                sprites[name] = stack.enter_context(image.convert("RGBA"))
        checkpoint()
        art = draw_basic_art(basic, recipe["ex"], sprites)
        output = basic_outputs(basic, font, art)
        face = ImageFont.truetype(BytesIO(font), layout["font_size"])
        with menu_canvas(recipe, sprites) as canvas:
            for field, limit in SLOT_LIMITS.items():
                checkpoint()
                with render_field(field, layout, face, canvas, sprites["ImageFont_Max"]) as sheet:
                    output[f"templates/generated/student_skill_menu/{field}.png"] = png(sheet)
                    fields = layout["fields"][field]
                    x = sum(fields[str(w)]["size"][0] for w in WIDTHS[:-1])
                    width, height = fields[str(WIDTHS[-1])]["size"]
                    for level in range(1, limit + 1):
                        with sheet.crop((x, (level - 1) * height, x + width, level * height)) as tile:
                            output[f"templates/student_skill/{field}/{level}.png"] = png(tile)
        return output
