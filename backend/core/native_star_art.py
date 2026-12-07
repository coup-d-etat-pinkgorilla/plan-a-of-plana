"""Render approved star comparison strips from the user's local atlas."""
from core.native_art_identity import matches_rgba
from hashlib import sha256
from io import BytesIO
import numpy as np
from PIL import Image
from core.student_star_slots import DIRECTORY, SIZES, occupancy_images, sheet_size, tile_box
from core.native_equipment_art import encode

WEAPON_BASIC = 'templates/generated/weapon_basic/star.png'
WEAPON_MENU = 'templates/generated/weapon_growth/stars/'


# Fixed outputs of the alpha-correct renderer from the original reviewed source.
VISIBLE_STARS = {
    "4fd940c6010a1e1b83ac9cb978b586f896cdf7f77b09b29403ee31d8280ed13b":
        (43283, "82332322bf5a1fd75b53554f473576bf5bb3a87ca1d63897452276aab3052ea4"),
    "b1755bbb40aebfbedb0e9ff180d87c132ea6d775a8eb98524a46e9426ed7ebb1":
        (25292, "89b838f6418c2e88f2aaa56bc4182229ac286dd63c5519db1359bd56c0a83492"),
    "73505839b5b9e2bef817f2c6201ae23ab4654a041c17b44fc4be07609eeac5cc":
        (27413, "50e89c1891203a880c8b0ca86a42a919880d3fe7c3f74f3f31e4a4b4497efd05"),
    "c9c8a458a44c8293376855336278681bf61a26bd602dfa7899839bcdb7380582":
        (29112, "fc4fa852c940a2fde91ae08c3ee4182a446ca38dc4f0bcb9cba414826a15eaef"),
    "bd3bac33248f9838742b37a0026f61b56b6119f1fb57be5c3196069987b5327a":
        (30221, "7307522c8c0280f15d394c475a8fc80993264c5fc30d30c036cd65091fa98939"),
}


def accepts_student(row, size, digest):
    return (registered(row) and row["purpose"] == "student-star-template"
            and VISIBLE_STARS.get(row["sha256"]) == (size, digest))


def registered(row):
    if row.get('scan_kind') != 'student':
        return False
    if row['purpose'] == 'student-star-template':
        return row['path'] in {f'{DIRECTORY}grade_{g}.png' for g in range(1, 6)}
    if row['purpose'] == 'student-weapon-basic-star-template':
        return row['path'] == WEAPON_BASIC
    if row['purpose'] == 'student-weapon-menu-star-template':
        return row['path'] in {f'{WEAPON_MENU}{g}.png' for g in range(1, 5)}
    return row['purpose'] == 'student-weapon-menu-star-rejection' and row['path'] == WEAPON_MENU + '5.png'


def draw_weapon(recipe, raw):
    width, height = recipe['screen']
    left, top, right, bottom = (round(value * axis) for value, axis in zip(recipe['roi'], (width, height)*2))
    size = right-left, bottom-top
    scale = 4
    files = {}
    with Image.open(BytesIO(raw)) as source, source.convert('RGBA') as sprite:
        if sprite.size != (67, 64):
            return files
        with source.resize((40, 37), Image.Resampling.BILINEAR) as basic:
            files[WEAPON_BASIC] = encode(basic)
        slots = recipe['slots_left_to_right']
        for grade in range(1, len(slots)+1):
            with Image.new('RGBA', (size[0]*scale, size[1]*scale), 'white') as canvas:
                for x1,y1,x2,y2 in slots[-grade:]:
                    star_size = round((x2-x1)*width*scale), round((y2-y1)*height*scale)
                    origin = round((x1*width-left)*scale), round((y1*height-top)*scale)
                    with sprite.resize(star_size, Image.Resampling.LANCZOS) as star:
                        canvas.alpha_composite(star, origin)
                with canvas.resize(size, Image.Resampling.LANCZOS) as scaled, scaled.convert('RGB') as rgb:
                    files[f'{WEAPON_MENU}{grade}.png'] = encode(rgb)
    return files

SPRITES = {
    "Common_Icon_Formation_Star": "3ad365f431b74fca56324830fccb73ac18cd255e3b9aff2c3eec100a82dc6ee1",
    "Common_Icon_Formation_Star_Disable": "ae398a750b8467dd3fdc99a6d42273ea84e12b5b8257db3d4977b21a169a94ed",
}


def load_sprite(raw, name):
    with Image.open(BytesIO(raw)) as source, source.convert("RGBA") as rgba:
        if not matches_rgba(rgba, SPRITES[name]):
            raise ValueError(f"Unreviewed star sprite: {name}")
        pixels = np.asarray(rgba, dtype=np.float32) / 255
    rgb = pixels[:, :, :3]
    rgb[:] = np.where(rgb <= .04045, rgb / 12.92, ((rgb + .055) / 1.055) ** 2.4)
    return pixels


def render_patterns(layout, sprites, *, premultiply=False):
    layers = []
    for layer in layout["layers"]:
        planes = []
        pixels = sprites[layer["sprite"]].copy()
        if premultiply:
            pixels[:, :, :3] *= pixels[:, :, 3:4]
        for channel in pixels.transpose(2, 0, 1):
            with Image.fromarray(channel) as plane, plane.transform(
                tuple(layout["size"]), Image.Transform.AFFINE, layer["transform"], Image.Resampling.BILINEAR
            ) as projected:
                planes.append(np.array(projected))
        layers.append((layer, np.stack(planes, axis=2)))
    width, height = layout["size"]
    for mask in range(32):
        rgb = np.ones((height, width, 3), dtype=np.float32)
        for layer, color in layers:
            if layer["disabled"] or mask & (1 << layer["slot"]):
                alpha = color[:, :, 3:4]
                ink = color[:, :, :3] if premultiply else color[:, :, :3] * alpha
                rgb = ink + rgb * (1 - alpha)
        rgb = np.clip(rgb, 0, 1)
        encoded = np.where(rgb <= .0031308, rgb * 12.92, 1.055 * rgb ** (1 / 2.4) - .055)
        yield np.uint8(np.rint(np.clip(encoded, 0, 1) * 255))


def student_sheets(recipe, sprites, region, *, premultiply=True):
    if sha256(region).hexdigest() != "7b58d4aa17cd4d84057668e59c7a90252f5bea19cb099988760402f4fd6d01f6":
        raise ValueError("Unreviewed star capture region")
    sheets = {g: Image.new("RGB", sheet_size(g), "white") for g in range(1, 6)}
    files = {}
    try:
        if sorted(tuple(row["size"]) for row in recipe.values()) != list(SIZES):
            raise ValueError("Incomplete star geometry")
        for layout in recipe.values():
            size = tuple(layout["size"])
            patterns = list(render_patterns(layout, sprites, premultiply=premultiply))
            grades = [patterns[(1 << g) - 1] for g in range(6)]
            if not np.array_equal(occupancy_images(grades), patterns):
                raise ValueError("Reconstructed star arrangement differs from the rendered layers")
            for grade, pixels in enumerate(grades):
                with Image.fromarray(pixels) as tile:
                    sheets[max(1, grade)].paste(tile, tile_box(size, empty=grade == 0)[:2])
        for grade, sheet in sheets.items():
            with BytesIO() as stream:
                sheet.save(stream, format="PNG")
                files[f"{DIRECTORY}grade_{grade}.png"] = stream.getvalue()
    finally:
        for sheet in sheets.values():
            sheet.close()
    return files


def draw_student(recipe, sprites, region, *, premultiply=False):
    files = student_sheets(recipe, sprites, region, premultiply=premultiply)
    grades = [files[f"{DIRECTORY}grade_{grade}.png"] for grade in range(1, 6)]
    digest = sha256(b"".join(sha256(image).digest() for image in grades)).hexdigest()
    expected = ("7e18cb9a09ef04f884723a6f67a491af6af20a744656c0a5af265c7a09df28dc" if premultiply
                else "14c340217c73b6b9ae1b97905456ff3789e86325b51d8328078e625607d8a60b")
    if digest != expected:
        raise ValueError("Student star strips differ from the reviewed renders")
    return files


