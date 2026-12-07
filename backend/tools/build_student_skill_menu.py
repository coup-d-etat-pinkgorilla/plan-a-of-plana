"""Render the reviewed Batch ON level labels and MAX sprite into one sheet per slot."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

BACKEND = Path(__file__).resolve().parents[1]
ASSETS = BACKEND / "assets/recognition"
SLOT_LIMITS = {"ex_skill": 5, "skill1": 10, "skill2": 10, "skill3": 10}
WIDTHS = (1280, 1920, 2560)


def pinned(path, expected):
    data = path.read_bytes()
    if sha256(data).hexdigest() != expected:
        raise ValueError(f"Unreviewed skill menu input: {path.name}")
    return data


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


def build(spec, font_path, destination):
    layout = json.loads((spec / "layout.json").read_bytes())
    font = ImageFont.truetype(BytesIO(pinned(font_path, layout["font_sha256"])), layout["font_size"])
    background = pinned(spec / "backgrounds.png", layout["backdrop_sha256"])
    maximum = pinned(spec / "max.png", layout["max_sprite_sha256"])
    destination.mkdir(parents=True, exist_ok=True)
    with Image.open(BytesIO(background)) as backdrop, Image.open(BytesIO(maximum)) as original, original.convert("RGBA") as sprite:
        for field in SLOT_LIMITS:
            with render_field(field, layout, font, backdrop, sprite) as sheet:
                sheet.save(destination / (field + ".png"))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--spec", type=Path, default=ASSETS / "spec/student-skill-menu-v1")
    parser.add_argument("--font", type=Path, default=ASSETS / "asset_pack/fonts/GyeonggiTitle-Bold.ttf")
    parser.add_argument("--destination", type=Path, default=ASSETS / "v1/templates/generated/student_skill_menu")
    args = parser.parse_args()
    build(args.spec, args.font, args.destination)
