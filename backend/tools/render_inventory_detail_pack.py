"""Draw a reviewable F9 icon pack from the developer's source icons."""
import argparse
from contextlib import ExitStack
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile
import zlib

import numpy as np
from PIL import Image


RECIPE = Path(__file__).resolve().parent / "recognition_recipes/inventory-detail-v1"


def background(recipe, layout):
    left, top, right, bottom = layout["box"]
    width, height = right - left, bottom - top
    count = height * width * 3 * 4
    pin = layout["background"]
    inflater = zlib.decompressobj()
    data = inflater.decompress((recipe / (pin + ".zlib")).read_bytes(), count + 1)
    if len(data) != count or not inflater.eof or inflater.unused_data or sha256(data).hexdigest() != pin:
        raise ValueError("Damaged detail background")
    return np.frombuffer(data, dtype="<f4").reshape((height, width, 3))


def render(raw, layout, base):
    with Image.open(BytesIO(raw)) as image:
        if image.format != "PNG" or max(image.size) > 4096:
            raise ValueError("Invalid source icon")
        with image.convert("RGBA") as rgba:
            pixels = np.asarray(rgba, dtype=np.float32) / 255
    rgb = pixels[..., :3]
    pixels[..., :3] = np.where(rgb <= .04045, rgb / 12.92, ((rgb + .055) / 1.055) ** 2.4)
    h, w = pixels.shape[:2]
    width, height, pivot = layout["widget"]
    native = np.array([[width / w, 0, -(pivot % 3) * width / 2],
                       [0, -height / h, (pivot // 3) * height / 2], [0, 0, 1]])
    x, y, right, bottom = layout["box"]
    inverse = np.linalg.inv(np.array(layout["screen_matrix"]) @ native) @ np.array([[1, 0, x], [0, 1, y], [0, 0, 1]])
    affine = tuple(inverse[:2].reshape(-1))
    channels = []
    for channel in range(4):
        with Image.fromarray(pixels[..., channel]) as plane:
            with plane.transform((right-x, bottom-y), Image.Transform.AFFINE, affine, Image.Resampling.BILINEAR) as sampled:
                channels.append(np.array(sampled))
    foreground = np.stack(channels, axis=-1)
    alpha = foreground[..., 3:4]
    linear = np.clip(foreground[..., :3] * alpha + base * (1-alpha), 0, 1)
    encoded = np.where(linear <= .0031308, linear * 12.92, 1.055 * linear ** (1/2.4) - .055)
    return Image.fromarray(np.uint8(np.rint(np.clip(encoded, 0, 1)*255)))


def source_bytes(pack, archives, key, entry):
    member = entry["path"]
    if member not in {f"icons/items/{key}.png", f"icons/equipment/{key}.png"} or not key.replace("_","").isalnum():
        raise ValueError("Invalid source member for " + key)
    local = pack / member
    if local.is_file():
        if not local.resolve().is_relative_to(pack) or local.stat().st_size > 4_000_000:
            raise ValueError("Invalid local source icon")
        raw = local.read_bytes()
    else:
        matches = [(archive, info) for archive, index in archives for info in index.get(member, ())]
        if len(matches) != 1 or matches[0][1].file_size > 4_000_000:
            raise ValueError("Expected one source icon for " + key)
        archive, info = matches[0]
        raw = archive.read(info)
    if sha256(raw).hexdigest() != entry["sha256"]:
        raise ValueError("Source icon differs from its manifest: " + key)
    return raw


def reviewed_encoding(image, encoded, reference, relative, approved_hash):
    if reference is None or sha256(encoded).hexdigest() == approved_hash:
        return encoded
    path = (reference / relative).resolve()
    if not path.is_relative_to(reference) or not path.is_file() or path.stat().st_size > 1_048_576:
        return encoded
    raw = path.read_bytes()
    if sha256(raw).hexdigest() != approved_hash:
        return encoded
    with Image.open(BytesIO(raw)) as old:
        if old.format == "PNG" and old.mode == image.mode and old.size == image.size and old.tobytes() == image.tobytes():
            return raw
    return encoded


def build(pack, destination, reference=None):
    pack, destination = pack.resolve(), destination.absolute()
    if reference is not None:
        reference = reference.resolve(strict=True)
    if destination.exists() or destination.is_symlink():
        raise FileExistsError(destination)
    spec = json.loads((RECIPE/"recipe.json").read_bytes())
    icons = json.loads((pack/"manifest.json").read_bytes())["icons"]
    if spec["version"] != 1 or spec["model"] != "linear-alpha_over-order21":
        raise ValueError("Unsupported scene recipe")
    layouts = spec["profiles"]
    bases = {profile: background(RECIPE, layout) for profile, layout in layouts.items()}
    entries = []
    with TemporaryDirectory(dir=destination.parent) as temp, ExitStack() as stack:
        staged = Path(temp) / "pack"
        staged.mkdir()
        archives = []
        for file in sorted(pack.glob("icons-*.zip")):
            archive = stack.enter_context(ZipFile(file))
            index = {}
            for info in archive.infolist():
                index.setdefault(info.filename, []).append(info)
            archives.append((archive, index))
        for identity, key in spec["bindings"].items():
            profile, item = identity.split(":")
            if not all(part.replace("_","").isalnum() for part in (profile, item)):
                raise ValueError("Invalid item identity")
            path = f"templates/inventory_f9/inventory_detail/{profile}/{item}.png"
            target = staged / path
            target.parent.mkdir(parents=True, exist_ok=True)
            raw = source_bytes(pack, archives, key, icons[key])
            with render(raw, layouts[profile], bases[profile]) as result:
                with BytesIO() as encoded:
                    result.save(encoded, format="PNG")
                    content = reviewed_encoding(result, encoded.getvalue(), reference, path, spec["reviewed"][identity])
                target.write_bytes(content)
                size = list(result.size)
            entries.append(dict(identity=identity, path=path, bytes=len(content), sha256=sha256(content).hexdigest(), size=size))
        entries.sort(key=lambda row: row["path"])
        manifest = dict(model=spec["model"], template_window=spec["window"], entries=entries)
        content = json.dumps(manifest,sort_keys=True,separators=(",",":")).encode()
        (staged/"manifest.json").write_bytes(content)
        staged.rename(destination)
    return len(entries), sha256(content).hexdigest()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--asset-pack", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path, help="New review folder in an existing directory")
    parser.add_argument("--reference-v1", type=Path, help="Preserve approved PNG encoding only if every rendered RGB pixel matches")
    args = parser.parse_args()
    count, pin = build(args.asset_pack, args.output, args.reference_v1)
    print(f"{count} detail icons, manifest SHA-256 {pin}")
