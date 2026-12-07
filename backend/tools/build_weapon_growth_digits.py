"""Build the weapon growth reader's two digit positions from the pinned font."""
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ASSETS = Path(__file__).resolve().parents[1] / "assets/recognition"
SPEC = ASSETS / "spec/weapon-growth-digits-v1.json"


def generate_weapon_levels(destination):
    spec = json.loads(SPEC.read_bytes())
    recipe = spec["families"]["weapon_menu_level"]
    font_bytes = (ASSETS / "asset_pack/fonts/GyeonggiTitle-Bold.ttf").read_bytes()
    if sha256(font_bytes).hexdigest() != spec["font_sha256"]:
        raise ValueError("Weapon growth font differs from the approved recipe")
    font = ImageFont.truetype(BytesIO(font_bytes), recipe["font_size"])
    width, height = 2560, 1440
    bounds = recipe["model_bounds"]
    scale = (bounds[3] - bounds[1]) * height / recipe["height"]
    ascent, descent = font.getmetrics()
    baseline = (recipe["height"] - ascent - descent) / 2 + ascent
    assets = []
    for position, cell in enumerate(recipe["cells"], 1):
        left, top, right, bottom = (round(r * s) for r, s in zip(cell, (width, height, width, height)))
        labels = list("123456789") if position == 1 else [*list("0123456789"), "null"]
        for digit in labels:
            value = digit + "0" if position == 1 else ("1" if digit == "null" else "1" + digit)
            with Image.new("RGBA", (400, recipe["height"])) as native:
                draw = ImageDraw.Draw(native)
                x = 0
                for char in recipe["prefix"] + value:
                    draw.text((x, baseline), char, font=font, fill=tuple(recipe["color"]), anchor="ls")
                    x += font.getlength(char) + recipe["spacing"]
                size = (round(native.width * scale), round(native.height * scale))
                with native.resize(size, Image.Resampling.LANCZOS) as layer:
                    with Image.new("RGBA", (right-left, bottom-top), "white") as canvas:
                        canvas.alpha_composite(layer, (round(bounds[0]*width)-left, round(bounds[1]*height)-top))
                        with canvas.convert("RGB") as rgb, BytesIO() as output:
                            rgb.save(output, format="PNG")
                            data = output.getvalue()
            relative = f"templates/generated/weapon_growth/{position}_{digit}.png"
            path = destination / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
            assets.append(dict(path=relative, scan_kind="student", purpose="student-weapon-menu-level-template",
                               required=True, bytes=len(data), sha256=sha256(data).hexdigest(),
                               source_path="generated:weapon-growth-digits-v1", weapon_value=f"{position}:{digit}"))
    return assets
