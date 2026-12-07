"""Render the two student growth level cells at their reference resolution."""
from hashlib import sha256
from io import BytesIO

from PIL import Image, ImageDraw, ImageFont

RECIPE = "student-growth-digits-v1"
LEVEL_CELLS = {
    f"templates/generated/student_growth/{position}_{digit}.png": f"{position}:{digit}"
    for position in (1, 2)
    for digit in range(1 if position == 1 else 0, 10)
}

# The label origin independently rounds to (1535, 467) and (768, 233).
# Both 720p digit cells therefore begin one reference pixel to the left.
LEVEL_720_BOXES = {
    1: ((1592, 469, 1615, 502), (796, 234, 807, 251)),
    2: ((1616, 469, 1640, 502), (808, 234, 820, 251)),
}


def project_720_tiles(tiles, position, region):
    boxes = tuple(
        tuple(
            round(region[key] * extent)
            for key, extent in zip(("x1", "y1", "x2", "y2"), (w, h, w, h))
        )
        for w, h in ((2560, 1440), (1280, 720))
    )
    if boxes != LEVEL_720_BOXES[position]:
        return {}
    large, small = boxes
    native_size = large[2] - large[0], large[3] - large[1]
    if any(tile.size != native_size for tile in tiles.values()):
        return {}
    width, height = small[2] - small[0], small[3] - small[1]
    projected = {}
    for digit, tile in tiles.items():
        # Padding supplies the unused print area and the Lanczos filter footprint.
        with Image.new("L", (tile.width + 8, tile.height + 8), 255) as padded:
            padded.paste(tile, (4, 4))
            projected[digit] = padded.resize(
                (width, height),
                Image.Resampling.LANCZOS,
                box=(3, 4, 3 + 2 * width, 4 + 2 * height),
            )
    return projected


def render_cells(spec, font_bytes):
    if sha256(font_bytes).hexdigest() != spec["font_sha256"]:
        raise ValueError("Student growth font differs from the approved recipe")
    yield from render_layout(spec["families"]["level_menu"], font_bytes, LEVEL_CELLS)


def render_layout(recipe, font_bytes, cells):
    """Render both digit positions, including the blank units cell used by weapons."""
    font = ImageFont.truetype(BytesIO(font_bytes), recipe["font_size"])
    width, height = 2560, 1440
    bounds = recipe["model_bounds"]
    scale = (bounds[3] - bounds[1]) * height / recipe["height"]
    ascent, descent = font.getmetrics()
    baseline = (recipe["height"] - ascent - descent) / 2 + ascent
    for relative, identity in cells.items():
        position, digit = identity.split(":")
        value = digit + "0" if position == "1" else "1" + ("" if digit == "null" else digit)
        cell = recipe["cells"][int(position) - 1]
        left, top, right, bottom = (round(ratio * extent) for ratio, extent in zip(cell, (width, height, width, height)))
        with Image.new("RGBA", (400, recipe["height"])) as line:
            draw = ImageDraw.Draw(line)
            x = 0
            for char in recipe["prefix"] + value:
                draw.text((x, baseline), char, font=font, fill=tuple(recipe["color"]), anchor="ls")
                x += font.getlength(char) + recipe["spacing"]
            with (
                line.resize((round(line.width * scale), round(line.height * scale)), Image.Resampling.LANCZOS) as layer,
                Image.new("RGBA", (right - left, bottom - top), "white") as tile,
            ):
                tile.alpha_composite(layer, (round(bounds[0] * width) - left, round(bounds[1] * height) - top))
                with tile.convert("RGB") as rgb, BytesIO() as stream:
                    rgb.save(stream, format="PNG")
                    pixels = sha256(bytes(rgb.size) + rgb.tobytes()).hexdigest()
                    yield relative, stream.getvalue(), pixels
