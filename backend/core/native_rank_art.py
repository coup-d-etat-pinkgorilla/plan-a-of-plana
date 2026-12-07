"""Draw public rank glyphs and labels with the installed typeface."""
from hashlib import sha256
from io import BytesIO
from PIL import Image, ImageDraw, ImageFont

SOURCE = "generated:tactical-rank-gyeonggi-bold-v1"
FOLDER = "templates/tactical_lobby"
SHEET = f"{FOLDER}/rank-glyphs.png"


def images_from_font(data):
    native, large = (ImageFont.truetype(BytesIO(data), em) for em in (82, 96))
    chars = "0123456789,위"
    if [native.getlength(c) - 4 for c in chars] != [44] * 10 + [19, 67]:
        raise ValueError("rank font layout changed")
    sheet = Image.new("L", (len(chars) * 112, 228))
    draw = ImageDraw.Draw(sheet)
    for i, char in enumerate(chars):
        draw.text((i * 112, 0), char, font=large, anchor="lt", fill=255)
        draw.text((i * 112, 200), char, font=native, anchor="ls", fill=255)
    yield SHEET, sheet, {"purpose": "tactical-rank-glyph-sheet"}
    for rank in (5, 6, 7, 8):
        # Reviewer-facing complete label, at the native design scale.
        label = Image.new("RGB", (140, 100), (233, 236, 240))
        draw = ImageDraw.Draw(label)
        for x, char in ((12, str(rank)), (56, "위")):
            draw.text((x, 75), char, font=native, anchor="ls", fill=(49, 52, 54))
        yield f"{FOLDER}/ranks/{rank}.png", label, dict(purpose="tactical-rank-template", rank=str(rank))


FONT = "GyeonggiTitle-Bold"
FONT_SHA256 = "f490194d9bf161f70076d01c9fb0a24d0019a324102de46c5fef579188ee96e6"


def registered(row):
    if row.get("scan_kind") != "tactical_lobby" or row.get("source_path") != SOURCE:
        return False
    if row.get("purpose") == "tactical-rank-glyph-sheet":
        return row["path"] == SHEET
    rank = row.get("rank")
    return (row.get("purpose") == "tactical-rank-template" and rank in ("5","6","7","8")
            and row["path"] == f"{FOLDER}/ranks/{rank}.png")


def render(data):
    if data is None or sha256(data).hexdigest() != FONT_SHA256:
        return {}
    result = {}
    for path, image, _ in images_from_font(data):
        with image, BytesIO() as buf:
            image.save(buf,format="PNG")
            result[path] = buf.getvalue()
    return result



