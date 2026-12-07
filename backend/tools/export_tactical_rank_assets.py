"""Export public Korean rank glyphs and whole-label examples from the authorized font pack."""
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import sys

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from core.native_rank_art import FOLDER, SHEET, SOURCE, images_from_font


def rank_images(pack):
    root = Path(pack)
    font = json.loads((root / "manifest.json").read_bytes())["fonts"]["GyeonggiTitle-Bold"]
    font_file = (root / font["path"]).resolve()
    if not font_file.is_relative_to(root.resolve()):
        raise ValueError("font is outside the extracted pack")
    data = font_file.read_bytes()
    if sha256(data).hexdigest() != font["sha256"]:
        raise ValueError("rank font does not match the font manifest")
    yield from images_from_font(data)


def build(pack):
    """Produce all images before the caller writes any part of the release."""
    result = []
    for path, image, fields in rank_images(pack):
        with image, BytesIO() as buf:
            image.save(buf, format="PNG")
            data = buf.getvalue()
        row = dict(path=path, scan_kind="tactical_lobby", required=True, bytes=len(data),
                   sha256=sha256(data).hexdigest(), source_path=SOURCE, **fields)
        result.append((row, data))
    return result


def replace_manifest_rows(manifest, outputs):
    """Preserve the order of existing public examples. Add the sheet once."""
    fresh = {row["path"]: row for row, _ in outputs}
    expected = set(fresh) - {SHEET}
    found = [r["path"] for r in manifest["assets"] if r.get("purpose") == "tactical-rank-template"]
    if len(found) != len(expected) or set(found) != expected:
        raise ValueError("review rank example identities before replacing the package")
    rows = []
    seen = set()
    for old in manifest["assets"]:
        key = old["path"]
        if key in fresh:
            if key in seen or old.get("purpose") != fresh[key]["purpose"]:
                raise ValueError("conflicting tactical rank entry")
            seen.add(key)
            rows.append(fresh[key])
        else:
            rows.append(old)
    if SHEET not in seen:
        rows.append(fresh[SHEET])
    return {**manifest, "assets": rows}


if __name__ == "__main__":
    # Write a self-contained package fragment outside a live catalog.
    import argparse
    from tempfile import TemporaryDirectory
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("font_pack", type=Path)
    args.add_argument("new_directory", type=Path)
    options = args.parse_args()
    generated = build(options.font_pack)
    dest = options.new_directory.resolve()
    if dest.exists():
        args.error("output directory already exists")
    with TemporaryDirectory(dir=dest.parent) as tmp:
        fragment = Path(tmp) / "fragment"
        for row, data in generated:
            path = fragment / row["path"]
            path.parent.mkdir(exist_ok=True, parents=True)
            path.write_bytes(data)
        (fragment / "rank-assets.json").write_text(json.dumps([r for r, _ in generated], indent=2), encoding="utf8")
        fragment.rename(dest)

