"""Build the student level-tab manifest from its reviewed v7 regions and font."""

import argparse
import json
import sys
from hashlib import sha256
from pathlib import Path

BACKEND = Path(__file__).resolve().parents[1]
if not __package__:
    sys.path.insert(0, str(BACKEND))
from core.student_growth_digits import LEVEL_CELLS, RECIPE, render_cells
from tools.recognition_asset_publication import publish

ASSETS = BACKEND / "assets/recognition"
DEST = ASSETS / "v1"
REGION = "regions/student_level_regions.json"
TILE_PIN = "34ee824df84574bb3fe15f8002408ad3941ee7ab4cc21b5b323cd708f6bb5a8e"
LEGACY_CELLS = {
    f"templates/student_level/{Path(path).name}": value
    for path, value in LEVEL_CELLS.items()
}


def _target(root: Path, relative: str) -> Path:
    path = root / relative
    if path.resolve() != path:
        raise ValueError(f"Unexpected linked level asset: {relative}")
    return path


def _installed_rows(installed):
    if installed.get("version") != 1 or not isinstance(installed.get("assets"), list):
        raise ValueError("Unsupported student level manifest")
    owned = {REGION: ("student-level-regions", None)}
    for path, value in (LEGACY_CELLS | LEVEL_CELLS).items():
        owned[path] = ("student-level-template", value)
    purposes = {purpose for purpose, _ in owned.values()}
    reserved = {path.casefold() for path in owned}
    rows, retained, keys, paths = {}, [], set(), set()
    for row in installed["assets"]:
        path = row["path"]
        local = Path(path)
        if (
            not path
            or local.drive
            or local.is_absolute()
            or ".." in local.parts
            or ":" in path
            or local.as_posix() != path
            or path.casefold() in paths
        ):
            raise ValueError(f"Invalid or duplicate level asset path: {path}")
        paths.add(path.casefold())
        key = (row["purpose"], row.get("level_value"))
        if key[0] not in purposes and path.casefold() not in reserved:
            retained.append(row)
            continue
        if (
            owned.get(path) != key
            or key in keys
            or row.get("scan_kind") != "student"
            or row.get("required") is not True
        ):
            raise ValueError(f"Conflicting level registration: {path}")
        keys.add(key)
        rows[path] = row
    return rows, retained


def sync(destination: Path):
    destination = Path(destination).resolve()
    manifest = _target(destination, "student_level_manifest.json")
    original = manifest.read_bytes() if manifest.exists() else None
    installed = (
        json.loads(original) if original is not None else {"version": 1, "assets": []}
    )
    registered, retained = _installed_rows(installed)
    spec = json.loads((ASSETS / "spec" / (RECIPE + ".json")).read_bytes())
    region_file = _target(destination, REGION)
    previous_region = region_file.read_bytes() if region_file.exists() else None
    region_row = registered.get(REGION)
    if region_row is not None and (
        previous_region is None
        or (len(previous_region), sha256(previous_region).hexdigest())
        != (region_row["bytes"], region_row["sha256"])
    ):
        raise ValueError("Installed student level regions differ from their manifest")
    region_bytes = (
        previous_region if previous_region is not None else (DEST / REGION).read_bytes()
    )
    regions = json.loads(region_bytes)
    cells = [
        [regions[f"level_digit_{position}"][key] for key in ("x1", "y1", "x2", "y2")]
        for position in (1, 2)
    ]
    if cells != spec["families"]["level_menu"]["cells"]:
        raise ValueError("Student level regions differ from the rendering recipe")
    font_bytes = (ASSETS / "asset_pack/fonts/GyeonggiTitle-Bold.ttf").read_bytes()
    rows = [
        region_row
        or {
            "path": REGION,
            "scan_kind": "student",
            "purpose": "student-level-regions",
            "required": True,
            "bytes": len(region_bytes),
            "sha256": sha256(region_bytes).hexdigest(),
            "source_path": "v7:regions/student_level_regions.json",
            "level_value": None,
        }
    ]
    writes = {region_file: region_bytes}
    expected = {region_file: previous_region}
    hashes = {}
    for relative, data, pixels in render_cells(spec, font_bytes):
        file = _target(destination, relative)
        previous = file.read_bytes() if file.exists() else None
        if relative not in registered and previous is not None and previous != data:
            raise ValueError(f"Unregistered file at generated level path: {relative}")
        writes[file] = data
        expected[file] = previous
        hashes[relative] = sha256(data).hexdigest()
        rows.append(
            {
                "path": relative,
                "scan_kind": "student",
                "purpose": "student-level-template",
                "required": True,
                "bytes": len(data),
                "sha256": hashes[relative],
                "pixel_sha256": pixels,
                "source_path": "generated:" + RECIPE,
                "level_value": LEVEL_CELLS[relative],
            }
        )
    pin = sha256(
        json.dumps(hashes, sort_keys=True, separators=(",", ":")).encode()
    ).hexdigest()
    if pin != TILE_PIN or len(rows) != len(LEVEL_CELLS) + 1:
        raise ValueError("Generated level digits differ from the reviewed images")
    rows.extend(retained)
    updated = {**installed, "source_version": RECIPE, "assets": rows}
    encoded = (
        original
        if original is not None and updated == installed
        else (json.dumps(updated, indent=2) + "\n").encode("utf8")
    )
    publish(manifest, original, encoded, writes, expected_files=expected)
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--destination", type=Path, default=DEST)
    print(f"F4: {len(sync(parser.parse_args().destination))} recognition assets")


if __name__ == "__main__":
    main()
