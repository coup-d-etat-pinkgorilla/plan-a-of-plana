"""Refresh tactical card portraits from the Korean client's public full-size artwork."""
import argparse
from collections import defaultdict
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path, PureWindowsPath

from PIL import Image

from core.recognition_asset_extract import AddressablesCatalog, _bundle_file, resource_dir
from tools.recognition_asset_publication import publish


RECIPE = Path(__file__).parent / "recognition_recipes/tactical-public-portraits-v1.json"
METADATA = Path(__file__).resolve().parents[1] / "data/metadata/v1/student_catalog.json"
REVIEWED_RECIPE = "aa617aceecd173a7bff7f94b2c5a532cea34dde14e3abb85651d984c78411405"
DIRECTORY = "templates/tactical_lobby/public_portraits/"
PURPOSE = "tactical-student-template"
SOURCE = "public:tactical-character-portrait-v1"


def load_recipe():
    recipe = json.loads(RECIPE.read_bytes())
    data = json.dumps(recipe, sort_keys=True, separators=(",", ":")).encode()
    if sha256(data).hexdigest() != REVIEWED_RECIPE:
        raise ValueError("Unreviewed tactical portrait recipe")
    return recipe


def render(game, rows, catalog_sha256):
    resources = resource_dir(game)
    catalog_path = resources / "Catalog/Windows/catalog_Windows.bytes"
    original = catalog_path.read_bytes()
    if sha256(original).hexdigest() != catalog_sha256:
        # Retained pixels at an old address do not verify a new costume-to-address mapping.
        raise ValueError("Client catalog changed; review the portrait address mapping")
    import UnityPy

    catalog = AddressablesCatalog(original)
    groups = defaultdict(dict)
    for stem, row in rows.items():
        address = row["address"]
        name = catalog.bundle_for(address)
        if not name or PureWindowsPath(name).name != name:
            raise ValueError(f"Missing public portrait bundle for {stem}")
        groups[name][address.rsplit("/", 1)[1]] = stem
    pictures = {}
    for name, stems in groups.items():
        file = _bundle_file(resources, name)
        if file is None:
            raise ValueError(f"Public portrait bundle is unavailable: {name}")
        env = UnityPy.load(str(file))
        for obj in env.objects:
            if obj.type.name != "Texture2D":
                continue
            stem = stems.get((obj.peek_name() or "").lower())
            if stem is None:
                continue
            if stem in pictures:
                raise ValueError(f"Ambiguous public texture for {stem}")
            with obj.read().image as source, source.convert("RGBA") as image:
                if image.size != (252, 204) or sha256(image.tobytes()).hexdigest() != rows[stem]["pixel_sha256"]:
                    raise ValueError(f"Public portrait needs review: {stem}")
                with BytesIO() as stream:
                    image.save(stream, format="PNG")
                    pictures[stem] = stream.getvalue()
    if pictures.keys() != rows.keys() or original != catalog_path.read_bytes():
        raise ValueError("Incomplete or changing public portrait catalog")
    return pictures


def checked_path(root, relative):
    path = root / relative
    if path.resolve() != path or (path.exists() and not path.is_file()):
        raise ValueError(f"Expected a regular recognition asset: {relative}")
    return path


def validate_roster(rows, metadata):
    roster = json.loads(Path(metadata).read_bytes())
    expected = {}
    for student_id, student in roster["students"].items():
        for form in roster["forms"].get(student_id) or [student]:
            filename = form.get("template_name") or f"{student_id}.png"
            stem = Path(filename).stem
            if filename != stem+".png" or stem in expected:
                raise ValueError("Ambiguous tactical portrait name in student metadata")
            expected[stem] = student_id
    if expected != {stem: row["student_id"] for stem, row in rows.items()}:
        raise ValueError("Student roster or combat forms have changed; review the portrait recipe")


def synchronize(game, destination, metadata=None):
    recipe = load_recipe()
    validate_roster(recipe["rows"], metadata or METADATA)
    dest = Path(destination).resolve(strict=True)
    manifest = checked_path(dest, "manifest.json")
    original = manifest.read_bytes()
    document = json.loads(original)
    entries = document["assets"]
    if document.get("version") != 1 or len({PureWindowsPath(e["path"]) for e in entries}) != len(entries):
        raise ValueError("Unsupported or duplicate recognition registrations")
    rows = recipe["rows"]
    reserved = {PureWindowsPath(DIRECTORY+stem+".png") for stem in rows}
    prior = {}
    layout = []
    insertion = None
    for entry in entries:
        rel = entry["path"]
        if entry.get("purpose") != PURPOSE:
            if PureWindowsPath(rel) in reserved:
                raise ValueError(f"Portrait path belongs to another recognition purpose: {rel}")
            layout.append(entry)
            continue
        insertion = len(layout)
        if entry.get("scan_kind") != "tactical_lobby" or entry.get("required") is not True:
            raise ValueError(f"Unrecognized tactical registration: {rel}")
        legacy = recipe["legacy"].get(rel)
        if legacy and entry.get("source_path") == "local:v7-p8-tactical-lobby-fixture":
            if any(entry.get(k) != v for k, v in legacy.items()):
                raise ValueError(f"Changed legacy portrait registration: {rel}")
            continue
        stem = Path(rel).stem
        if (stem not in rows or rel != DIRECTORY+stem+".png" or entry.get("source_path") != SOURCE
                or entry.get("student_id") != rows[stem]["student_id"]):
            raise ValueError(f"Unrecognized public portrait registration: {rel}")
        prior[stem] = entry
        layout.append(stem)
        insertion = len(layout)

    generated = render(game, rows, recipe["source_catalog"])
    registered, writes, expected = {}, {}, {}
    for stem, row in sorted(rows.items()):
        rel = DIRECTORY+stem+".png"
        file = checked_path(dest, rel)
        current = file.read_bytes() if file.exists() else None
        expected[file] = current
        incoming = generated[stem]
        old = prior.get(stem)
        if old:
            if current is None or len(current) != old["bytes"] or sha256(current).hexdigest() != old["sha256"]:
                raise ValueError(f"Installed portrait differs from registration: {stem}")
            if old["sha256"] != row["previous_png_sha256"] and current != incoming:
                # Encoders can produce different PNG bytes for the same approved pixels.
                with Image.open(BytesIO(current)) as existing, existing.convert("RGBA") as image:
                    if existing.format != "PNG" or image.size != (252, 204) or sha256(image.tobytes()).hexdigest() != row["pixel_sha256"]:
                        raise ValueError(f"Installed portrait needs review: {stem}")
        elif current is not None and current != incoming:
            raise ValueError(f"Unregistered portrait file already exists: {stem}")
        if current != incoming:
            writes[file] = incoming
        entry = dict(old or {})
        entry.update(path=rel, purpose=PURPOSE, scan_kind="tactical_lobby", student_id=row["student_id"],
                     required=True, bytes=len(incoming), sha256=sha256(incoming).hexdigest(), source_path=SOURCE)
        registered[stem] = entry
    # Preserve installed order, including unrelated rows interleaved with portraits.
    # New art follows the reviewed distribution order rather than filesystem order.
    updated_entries = [registered[item] if isinstance(item, str) else item for item in layout]
    at = len(layout) if insertion is None else insertion
    updated_entries[at:at] = [registered[stem] for stem in recipe["registration_order"] if stem not in prior]
    updated = original
    if entries != updated_entries:
        document["assets"] = updated_entries
        updated = (json.dumps(document, ensure_ascii=False, indent=2)+"\n").encode()
    publish(manifest, original, updated, writes, expected_files=expected)
    return {"portraits": len(registered), "written": len(writes), "manifest_changed": updated != original}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game-dir", type=Path, required=True)
    parser.add_argument("--destination", type=Path, required=True, help="Recognition v1 directory for the public-portrait reader")
    parser.add_argument("--student-catalog", type=Path, help="Student metadata for the target distribution (defaults to the bundled roster)")
    args = parser.parse_args()
    print(json.dumps(synchronize(args.game_dir, args.destination, args.student_catalog)))
