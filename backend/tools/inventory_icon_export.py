"""Install reviewed inventory detail renders and their matching region configuration."""
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from PIL import Image

from core.inventory_detail_roster import BASE, EXPANDED, BLUEPRINTS, ELEPHS
from tools.recognition_asset_publication import publish


MODEL = "linear-alpha_over-order21"
MANIFEST_PIN = "e297d02cda514ed7a76cac4ed2d234c49de73e9a3b1320a019d7ebb564656ae0"
PACKS = {MANIFEST_PIN: BASE, "0a56efc97cacd48c9970b7e870f8a978c36c28219cccee87e7b435246c991a68": EXPANDED,
         "4a5b9762772a20d54ef51f6d87313ea4c2aedf0c6578cecb0318a4849be76569": BLUEPRINTS,
         "b0d608909d8b01a6a1957ee86f84bf0b8f3ec8de076814e90237b67f9ae2debd": ELEPHS}
LEGACY = "7b6c9f16305fcf504d583cdb272dbf5ff70c4e13e3b427ad4617b09fb7ff2a7d"
PURPOSE = "inventory-detail-icon"
SOURCE = "generated:inventory-detail/" + MODEL
MANIFEST = "inventory_detail_f9_manifest.json"
REGIONS = "regions/inventory_detail_f9_regions.json"
GEOMETRY = "dbf2975c08d48682ffbe05a2488313916f67fbde2d2cc0654ad1e4daca0fdca5"


def roster(rows):
    pairs = sorted((r["identity_value"],r["sha256"]) for r in rows)
    return sha256(json.dumps(pairs,separators=(",",":")).encode()).hexdigest()


def bounded_read(root, rel, limit):
    path = (root/rel).resolve()
    if not path.is_relative_to(root.resolve()) or not 0 < path.stat().st_size <= limit:
        raise ValueError(f"Invalid inventory asset: {rel}")
    with path.open("rb") as stream:
        raw = stream.read(limit + 1)
    if not 0 < len(raw) <= limit:
        raise ValueError(f"Invalid inventory asset length: {rel}")
    return raw


def relative(identity):
    profile, key = identity.split(":")
    return f"templates/inventory_f9/inventory_detail/{profile}/{key}.png"


def prepared_icons(folder):
    folder = Path(folder)
    raw = bounded_read(folder, "manifest.json", 2_000_000)
    expected = PACKS.get(sha256(raw).hexdigest())
    if expected is None:
        raise ValueError("Unreviewed detail icon export")
    pack = json.loads(raw)
    if pack["model"] != MODEL or pack["template_window"] != [2560,1440]:
        raise ValueError("Unexpected detail render recipe")
    rows, contents = [], {}
    for entry in pack["entries"]:
        identity = entry["identity"]
        path = relative(identity)
        raw = bounded_read(folder, entry["path"], 1_048_576)
        if len(raw) != entry["bytes"] or sha256(raw).hexdigest() != entry["sha256"]:
            raise ValueError(f"Damaged detail icon: {identity}")
        with Image.open(BytesIO(raw)) as image:
            if image.format != "PNG" or list(image.size) != entry["size"]:
                raise ValueError(f"Incorrect detail render geometry: {identity}")
            image.verify()
        rows.append(dict(path=path,scan_kind="inventory",purpose=PURPOSE,required=True,bytes=len(raw),
                         sha256=entry["sha256"],source_path=SOURCE,identity_value=identity))
        contents[path] = raw
    if roster(rows) != expected:
        raise ValueError("Detail roster does not match its reviewed manifest")
    return rows, contents


def installed_icons(root, manifest):
    rows = [r for r in manifest["assets"] if r["purpose"] == PURPOSE]
    pin = roster(rows)
    if pin not in (LEGACY, BASE, EXPANDED, BLUEPRINTS, ELEPHS):
        raise ValueError("Unreviewed installed detail roster")
    paths = [r["path"] for r in manifest["assets"]]
    if len(paths) != len(set(paths)):
        raise ValueError("Repeated inventory asset path")
    files = {}
    for row in rows:
        path = relative(row["identity_value"])
        if row["path"] != path or row["required"] is not True or row["scan_kind"] != "inventory":
            raise ValueError(f"Invalid installed detail entry: {path}")
        if pin != LEGACY and row["source_path"] != SOURCE:
            raise ValueError(f"Incorrect detail render source: {path}")
        raw = bounded_read(root,path,1_048_576)
        if len(raw) != row["bytes"] or sha256(raw).hexdigest() != row["sha256"]:
            raise ValueError(f"Damaged installed detail icon: {path}")
        files[path] = raw
    return rows, files


def preview_regions(regions, rows):
    validate_geometry(regions)
    regions["detail_icon_model"] = MODEL
    pin = roster(rows)
    if pin in (EXPANDED, BLUEPRINTS, ELEPHS):
        regions["detail_icon_roster"] = pin
    else:
        regions.pop("detail_icon_roster", None)


def validate_geometry(regions):
    fields = {p:[r["icon"],r["source"]] for p,r in regions["profiles"].items()}
    encoded = json.dumps(fields,sort_keys=True,separators=(",",":")).encode()
    if sha256(encoded).hexdigest() != GEOMETRY:
        raise ValueError("Installed icon regions differ from the reviewed render geometry")


def has_generated_icons(rows):
    icons = [row for row in rows if row["purpose"] == PURPOSE]
    return any(row.get("source_path") == SOURCE for row in icons) or roster(icons) in (BASE, EXPANDED, BLUEPRINTS, ELEPHS)


def shipped_icons(source):
    manifest = json.loads(bounded_read(source, MANIFEST, 4_000_000))
    rows, contents = installed_icons(source, manifest)
    if roster(rows) == LEGACY:
        raise ValueError("Bundled detail icons must be generated")
    return rows, contents


def export_icons(target, prepared=None, *, installed_source=None):
    # Called by the full F9 rebuild, which writes the combined manifest itself.
    if installed_source is not None:
        if prepared is not None:
            raise ValueError("Choose one source for the detail icons")
        rows, contents = shipped_icons(installed_source)
    elif prepared is None:
        current, _ = installed_icons(target,json.loads((target/MANIFEST).read_bytes()))
        if roster(current) == LEGACY:
            raise ValueError("Supply a reviewed icon pack for the initial conversion")
        return current
    else:
        rows, contents = prepared_icons(prepared)
    existing = {}
    if (target/MANIFEST).exists():
        current, existing = installed_icons(target,json.loads((target/MANIFEST).read_bytes()))
        if not existing.keys() <= contents.keys():
            raise ValueError("This pack would remove installed detail icons")
    destinations = {}
    for relative_path, raw in contents.items():
        path = (target/relative_path).resolve()
        if not path.is_relative_to(target.resolve()) or (path.exists() and relative_path not in existing):
            raise ValueError("Occupied or invalid detail output path")
        if existing.get(relative_path) != raw:
            destinations[path] = raw
    for path, raw in destinations.items():
        path.parent.mkdir(parents=True,exist_ok=True)
        path.write_bytes(raw)
    return rows


def refresh_icons(target, prepared=None, *, bundled=None):
    """Upgrade just this recognition family. The manifest is the last write."""
    root = Path(target).resolve()
    path = root/MANIFEST
    original = bounded_read(root, MANIFEST, 4_000_000)
    manifest = json.loads(original)
    if manifest.get("version") != 1:
        raise ValueError("Unsupported inventory manifest version")
    before, previous_files = installed_icons(root,manifest)
    records = [r for r in manifest["assets"] if r["purpose"] == "inventory-detail-regions"]
    if len(records) != 1 or records[0]["path"] != REGIONS:
        raise ValueError("Unexpected inventory detail regions")
    region = records[0]
    region_bytes = bounded_read(root,REGIONS,1_048_576)
    if len(region_bytes) != region["bytes"] or sha256(region_bytes).hexdigest() != region["sha256"]:
        raise ValueError("Damaged inventory detail regions")
    regions = json.loads(region_bytes)
    validate_geometry(regions)
    old_pin = roster(before)
    if old_pin != LEGACY and (regions.get("detail_icon_model") != MODEL or
                               regions.get("detail_icon_roster",BASE) != old_pin):
        raise ValueError("Region configuration does not match the installed icons")
    if prepared is None:
        if old_pin == ELEPHS or (old_pin != LEGACY and
                (bundled is None or bundled.resolve() == root or not (bundled/MANIFEST).is_file())):
            return len(before)
        if bundled is None or bundled.resolve() == root or not (bundled/MANIFEST).is_file():
            raise ValueError("Supply a reviewed icon pack for the initial conversion")
        rows, contents = installed_icons(bundled, json.loads(bounded_read(bundled, MANIFEST, 4_000_000)))
        if roster(rows) == LEGACY:
            if old_pin != LEGACY:
                return len(before)
            raise ValueError("Bundled detail icons must be generated")
    else:
        rows, contents = prepared_icons(prepared)
    new_pin = roster(rows)
    if not previous_files.keys() <= contents.keys():
        if prepared is None:
            return len(before)
        raise ValueError("This pack would remove installed detail icons")
    if new_pin == old_pin:
        return len(rows)
    writes = {}
    expected = {root/k:v for k,v in previous_files.items()}
    originals = {r["path"]:r for r in manifest["assets"]}
    replacements = {r["path"]:r for r in rows}
    for key, raw in contents.items():
        target_path = (root/key).resolve()
        if not target_path.is_relative_to(root):
            raise ValueError("Invalid detail output path")
        if key not in previous_files:
            if key in originals or target_path.exists():
                raise ValueError(f"Inventory path already occupied: {key}")
            expected[target_path] = None
        if previous_files.get(key) != raw:
            writes[target_path] = raw
    preview_regions(regions,rows)
    new_regions = (json.dumps(regions,ensure_ascii=False,indent=2)+"\n").encode()
    writes[root/REGIONS] = new_regions
    expected[root/REGIONS] = region_bytes
    region.update(bytes=len(new_regions),sha256=sha256(new_regions).hexdigest())
    manifest["assets"] = [replacements.get(r["path"],r) for r in manifest["assets"]]
    manifest["assets"].extend(r for r in rows if r["path"] not in originals)
    updated = (json.dumps(manifest,ensure_ascii=False,indent=2)+"\n").encode()
    publish(path, original, updated, writes, expected_files=expected)
    return len(rows)
