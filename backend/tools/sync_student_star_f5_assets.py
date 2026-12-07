"""Prepare reviewed student-star strips from the installed game's two extracted sprites."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import sys

import numpy as np
from PIL import Image

BACKEND = Path(__file__).resolve().parents[1]
if not __package__:
    sys.path.insert(0, str(BACKEND))
from core.student_star_slots import DIRECTORY, RECIPE, SIZES, occupancy_images, sheet_size, tile_box
from tools.recognition_asset_publication import publish

ASSETS = BACKEND / "assets/recognition"
REGION = "regions/student_star_regions.json"
SPRITES = {
    "Common_Icon_Formation_Star": "3ad365f431b74fca56324830fccb73ac18cd255e3b9aff2c3eec100a82dc6ee1",
    "Common_Icon_Formation_Star_Disable": "ae398a750b8467dd3fdc99a6d42273ea84e12b5b8257db3d4977b21a169a94ed",
}


def load_sprite(directory, name):
    with Image.open(directory / (name + ".png")) as source, source.convert("RGBA") as rgba:
        if sha256(str(rgba.size).encode() + rgba.tobytes()).hexdigest() != SPRITES[name]:
            raise ValueError(f"Unreviewed star sprite: {name}")
        pixels = np.asarray(rgba, dtype=np.float32) / 255
    rgb = pixels[:, :, :3]
    rgb[:] = np.where(rgb <= .04045, rgb / 12.92, ((rgb + .055) / 1.055) ** 2.4)
    return pixels


def render_patterns(layout, sprites):
    layers = []
    for layer in layout["layers"]:
        planes = []
        for channel in sprites[layer["sprite"]].transpose(2, 0, 1):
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
                rgb = color[:, :, :3] * alpha + rgb * (1 - alpha)
        rgb = np.clip(rgb, 0, 1)
        encoded = np.where(rgb <= .0031308, rgb * 12.92, 1.055 * rgb ** (1 / 2.4) - .055)
        yield np.uint8(np.rint(np.clip(encoded, 0, 1) * 255))


def render_pack(sprites_dir, assets):
    recipe = json.loads((assets / "spec" / (RECIPE + ".json")).read_bytes())
    sprites = {name: load_sprite(sprites_dir, name) for name in SPRITES}
    region = (assets / "v1" / REGION).read_bytes()
    if sha256(region).hexdigest() != "7b58d4aa17cd4d84057668e59c7a90252f5bea19cb099988760402f4fd6d01f6":
        raise ValueError("Unreviewed star capture region")
    sheets = {g: Image.new("RGB", sheet_size(g), "white") for g in range(1, 6)}
    files = {REGION: region}
    try:
        if sorted(tuple(row["size"]) for row in recipe.values()) != list(SIZES):
            raise ValueError("Incomplete star geometry")
        for layout in recipe.values():
            size = tuple(layout["size"])
            patterns = list(render_patterns(layout, sprites))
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
    grades = [files[f"{DIRECTORY}grade_{grade}.png"] for grade in range(1, 6)]
    digest = sha256(b"".join(sha256(image).digest() for image in grades)).hexdigest()
    if digest != "14c340217c73b6b9ae1b97905456ff3789e86325b51d8328078e625607d8a60b":
        raise ValueError("Student star strips differ from the reviewed renders")
    return files


def sync(destination, sprites_dir, assets=ASSETS):
    destination = Path(destination).resolve()
    manifest = destination / "student_star_manifest.json"
    if manifest.resolve() != manifest:
        raise ValueError("Linked student star manifest")
    original = manifest.read_bytes() if manifest.exists() else None
    installed = json.loads(original) if original is not None else {"version": 1, "source_version": RECIPE, "assets": []}
    if installed.get("version") != 1 or not isinstance(installed.get("assets"), list):
        raise ValueError("Unsupported student star manifest")
    files = render_pack(sprites_dir, assets)
    roles = {REGION: ("student-star-regions", None)}
    replacements = {}
    for grade in range(1, 6):
        path = f"{DIRECTORY}grade_{grade}.png"
        roles[path] = ("student-star-template", str(grade))
        replacements[f"templates/student_star/star_{grade}.png"] = path
    reserved = {path.casefold() for path in roles.keys() | replacements.keys()}
    prior, seen = {}, set()
    for row in installed["assets"]:
        path = row["path"]
        key = path.casefold()
        local = Path(path)
        if not path or local.as_posix() != path or local.anchor or ".." in local.parts or ":" in path or key in seen:
            raise ValueError(f"Invalid or duplicate star registration: {path}")
        seen.add(key)
        target = replacements.get(path, path)
        if row["purpose"] not in ("student-star-regions", "student-star-template") and key not in reserved:
            continue
        if (target not in roles or roles[target] != (row["purpose"], row.get("star_value"))
                or row.get("scan_kind") != "student" or row.get("required") is not True or target in prior):
            raise ValueError(f"Conflicting student star registration: {path}")
        prior[target] = row

    generated, writes, expected = {}, {}, {}
    for relative, data in files.items():
        path = destination / relative
        if path.resolve() != path:
            raise ValueError(f"Linked student star asset: {relative}")
        previous = path.read_bytes() if path.exists() else None
        old = prior.get(relative)
        if previous is not None and previous != data:
            raise ValueError(f"Modified or unregistered student star asset: {relative}")
        purpose, grade = roles[relative]
        row = dict(path=relative, scan_kind="student", purpose=purpose, required=True, bytes=len(data),
                   sha256=sha256(data).hexdigest(), source_path="v7:" + REGION if grade is None else "generated:" + RECIPE,
                   star_value=grade)
        generated[relative] = {**(old or {}), **row}
        writes[path] = data
        expected[path] = previous
    rows = []
    for row in installed["assets"]:
        relative = replacements.get(row["path"], row["path"])
        rows.append(generated.pop(relative, row))
    rows.extend(generated.values())
    updated = {**installed, "source_version": RECIPE, "assets": rows}
    newline = os.linesep if original is None else ("\r\n" if b"\r\n" in original else "\n")
    encoded = original if updated == installed else (json.dumps(updated, indent=2) + "\n").replace("\n", newline).encode("utf8")
    publish(manifest, original, encoded, writes, expected_files=expected)
    return rows


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sprites", required=True, type=Path)
    parser.add_argument("--destination", type=Path, default=ASSETS / "v1")
    args = parser.parse_args()
    print(f"F5: {len(sync(args.destination, args.sprites))} recognition assets")
