"""Compile reviewed inventory name renders and export the legacy-compatible PNG bank."""
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path

from PIL import Image
from core.inventory_detail_recovery import binary_bits
from core.inventory_name_bank import ASSET_PATH, BASE_MASK_PIN, BASE_NAME_COUNT, MASK_PIN, NAME_COUNT, PURPOSE, WINDOWS
from tools.inventory_icon_export import MANIFEST, REGIONS, bounded_read, roster
from tools.recognition_asset_publication import publish


SOURCE_PIN = "add8a18c70bc22d296926913ae8e908044803042feffa242587c00340871114f"
PACK_SIZES = {"af624667cc29a8bd7b83677b3a4af86d51e0f506580ea8ddb913a53a27630aad": BASE_NAME_COUNT,
              SOURCE_PIN: NAME_COUNT}
LEGACY_ROSTER = "dc28e7030791c633140b780fbecd8a510611a20cde9dc776dac2c6324159b217"
NAME = "inventory-detail-name"
SOURCE = "generated:inventory-name-background-v2"


def primary_path(identity):
    profile, name = identity.split(":")
    if not all(s and s.replace("_", "").isalnum() for s in (profile, name)):
        raise ValueError("invalid item identity")
    return f"templates/inventory_f9/inventory_detail_names/{profile}/{name}.png"


def asset(path, raw, purpose, identity=None):
    return dict(path=path, scan_kind="inventory", purpose=purpose, identity_value=identity,
                bytes=len(raw), sha256=sha256(raw).hexdigest(), required=True,
                source_path=SOURCE)


def compile_pack(directory):
    manifest = bounded_read(directory, "manifest.json", 2_000_000)
    source_pin = sha256(manifest).hexdigest()
    if source_pin not in PACK_SIZES:
        raise ValueError("unreviewed name render manifest")
    spec = json.loads(manifest)
    primary = {}
    banks = {f"{w}x{h}": {} for w, h in sorted(WINDOWS)}
    for row in spec["entries"]:
        width, height = row["window"]
        bank = banks[f"{width}x{height}"]
        identity = row["identity"]
        raw = bounded_read(directory, row["path"], 1_048_576)
        if len(raw) != row["bytes"] or sha256(raw).hexdigest() != row["sha256"] or identity in bank:
            raise ValueError("invalid name rendering")
        with Image.open(BytesIO(raw)) as image:
            if image.mode != "RGB" or image.format != "PNG":
                raise ValueError("unexpected name rendering format")
            x1, y1, x2, y2 = row["roi_box"]
            if image.size != (x2-x1, y2-y1):
                raise ValueError("incorrect render geometry")
            image.thumbnail((160, 64))
            w, h = image.size
            bits = binary_bits(image, image.size)
            if not 0 < bits.bit_count() < w*h:
                raise ValueError("empty template")
            bank[identity] = [w, h, format(bits, f"0{(w*h+3)//4}x")]
        if (width, height) == (1280, 720):
            primary[identity] = raw
    if len(primary) != PACK_SIZES[source_pin] or any(b.keys() != primary.keys() for b in banks.values()):
        raise ValueError("incomplete native name bank")
    data = dict(version=1, source=source_pin, profiles=spec["profiles"], banks=banks,
                primary={identity: sha256(raw).hexdigest() for identity, raw in primary.items()})
    return primary, json.dumps(data, sort_keys=True, separators=(",", ":")).encode("ascii")


def has_generated_names(rows):
    return any(r["purpose"] == PURPOSE or (r["purpose"] == NAME and r["source_path"] == SOURCE)
               for r in rows)


def installed_names(root, manifest):
    rows = manifest["assets"]
    if manifest.get("version") != 1 or len({r["path"] for r in rows}) != len(rows):
        raise ValueError("Invalid inventory manifest or duplicate path")
    names = [r for r in rows if r["purpose"] == NAME]
    masks = [r for r in rows if r["purpose"] == PURPOSE]
    primary = {}
    for row in names:
        identity = row["identity_value"]
        relative = primary_path(identity)
        if (row["path"] != relative or identity in primary or row["required"] is not True
                or row["scan_kind"] != "inventory"):
            raise ValueError("Invalid registered inventory name")
        raw = bounded_read(root, relative, 1_048_576)
        if row["bytes"] != len(raw) or row["sha256"] != sha256(raw).hexdigest():
            raise ValueError("Damaged installed name PNG")
        primary[identity] = raw
    if not has_generated_names(rows) and roster(names) == LEGACY_ROSTER:
        return primary, None
    compiled = bounded_read(root, ASSET_PATH, 4_000_000)
    if sha256(compiled).hexdigest() not in (BASE_MASK_PIN, MASK_PIN) or masks != [asset(ASSET_PATH, compiled, PURPOSE)]:
        raise ValueError("Damaged or missing registered name masks")
    if (any(r["source_path"] != SOURCE for r in names) or
            json.loads(compiled)["primary"] != {r["identity_value"]: r["sha256"] for r in names}):
        raise ValueError("Unreviewed installed inventory names")
    return primary, compiled


def generated_files(prepared, source):
    if prepared is None:
        primary, compiled = installed_names(source, json.loads(bounded_read(source, MANIFEST, 4_000_000)))
    else:
        primary, compiled = compile_pack(Path(prepared))
    if compiled is None or sha256(compiled).hexdigest() not in (BASE_MASK_PIN, MASK_PIN):
        raise ValueError("Expected reviewed native inventory name masks")
    files = [(asset(primary_path(i), raw, NAME, i), raw) for i, raw in sorted(primary.items())]
    files.append((asset(ASSET_PATH, compiled, PURPOSE), compiled))
    return files, json.loads(compiled)["profiles"]


def export_names(target, prepared=None, *, installed_source=None):
    files, profiles = generated_files(prepared, installed_source or target)
    if prepared is not None or installed_source is not None:
        known = set()
        if (target / MANIFEST).exists():
            manifest = json.loads(bounded_read(target, MANIFEST, 4_000_000))
            primary, compiled = installed_names(target, manifest)
            known.update(primary_path(i) for i in primary)
            if compiled is not None:
                known.add(ASSET_PATH)
            if not primary.keys() <= {r["identity_value"] for r, raw in files if r["purpose"] == NAME}:
                raise ValueError("Inventory name roster changed")
        writes = {}
        for row, raw in files:
            dest = (target / row["path"]).resolve()
            if not dest.is_relative_to(target.resolve()) or (dest.exists() and row["path"] not in known):
                raise ValueError("Occupied or invalid name output path")
            writes[dest] = raw
        for dest, raw in writes.items():
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(raw)
    return [row for row, raw in files], profiles


def refresh_names(target, prepared=None, *, bundled):
    root = Path(target).resolve()
    original = bounded_read(root, MANIFEST, 4_000_000)
    manifest = json.loads(original)
    primary, compiled = installed_names(root, manifest)
    source = root if compiled is not None else bundled
    if (prepared is None and compiled is not None and len(primary) < NAME_COUNT and bundled
            and bundled.resolve() != root and (bundled/MANIFEST).is_file()):
        bundled_rows = json.loads(bounded_read(bundled, MANIFEST, 4_000_000))["assets"]
        if has_generated_names(bundled_rows):
            source = bundled
    files, profiles = generated_files(prepared, source)
    region, = [r for r in manifest["assets"] if r["purpose"] == "inventory-detail-regions"]
    geometry = bounded_read(root, REGIONS, 1_048_576)
    if (region["path"] != REGIONS or region["sha256"] != sha256(geometry).hexdigest()
            or region["bytes"] != len(geometry) or json.loads(geometry)["profiles"] != profiles):
        raise ValueError("Installed geometry differs from the reviewed name renders")
    previous = {primary_path(i): raw for i, raw in primary.items()}
    previous[ASSET_PATH] = compiled
    paths = {r["path"] for r in manifest["assets"]}
    if not (root / ASSET_PATH).resolve().is_relative_to(root):
        raise ValueError("Invalid name mask destination")
    if compiled is None and (ASSET_PATH in paths or (root / ASSET_PATH).exists()):
        raise ValueError("Inventory name mask path already occupied")
    replacements = {r["path"]: r for r, raw in files}
    if not previous.keys() <= replacements.keys():
        raise ValueError("Inventory name roster changed")
    for key in replacements.keys() - previous.keys():
        dest = (root/key).resolve()
        if not dest.is_relative_to(root) or key in paths or dest.exists():
            raise ValueError("Inventory name path already occupied")
        previous[key] = None
    expected = {root / path: raw for path, raw in previous.items()}
    expected[root / REGIONS] = geometry
    writes = {root / r["path"]: raw for r, raw in files if previous[r["path"]] != raw}
    manifest["assets"] = [replacements.get(r["path"], r) for r in manifest["assets"]]
    manifest["assets"].extend(r for r, raw in files if r["path"] not in paths)
    updated = original if json.loads(original) == manifest else (json.dumps(manifest, indent=2) + "\n").encode()
    publish(root / MANIFEST, original, updated, writes, expected_files=expected)
    return len(files) - 1
