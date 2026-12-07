"""Publish S3 equipment artwork and controls without replacing another manifest's files."""

import argparse
import json
import sys
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from tools.export_student_menu_tiers import CARD_ASSET, TIER_ASSET, build_menu_assets
from tools.export_student_equipment_inner_atlas import SOURCE as INNER_SOURCE, build_inner_atlas
from tools.recognition_asset_publication import publish

REPOSITORY_ROOT = Path(__file__).resolve().parents[2]
V6_ROOT = REPOSITORY_ROOT.parent / "v6"
RECOGNITION_ROOT = REPOSITORY_ROOT / "backend/assets/recognition/v1"
MEDIUM_FONT_SOURCE = REPOSITORY_ROOT / "frontend/assets/fonts/GyeonggiTitle-Medium.ttf"
SHEETS = Path(__file__).parent / "recognition_recipes/student-equipment-menu-v1"
REGION = "regions/student_equipment_regions.json"
BASE = "templates/student_equipment"
TIER_HASH = "8080d5306da731d4888730bc2588425ebe639657fdb7a9bcf0266174b96a99f1"
AUXILIARY = {
    "basic_position_digits.json": (
        "student-equipment-position-digit-bank",
        "generated:v6-verified-font-outline-shear-position-mask-v1",
    ),
    "basic_tier_inner_rois.json": (
        "student-equipment-basic-tier-roi-metadata",
        "generated:actual-exact-1280x720-basic-tier-roi-v1",
    ),
    "basic_tier_inner_rois.png": (
        "student-equipment-basic-tier-roi-atlas",
        "generated:actual-exact-1280x720-basic-tier-roi-v1",
    ),
}


def _distributor_files(v6, font, root, prior_banks):
    """Yield (destination, bytes, purpose, identity, provenance) for the non-tier inputs."""
    regions = json.loads((v6 / REGION).read_text(encoding="utf-8-sig"))
    basic = json.loads(
        (v6 / "regions/student_data_regions.json").read_text(encoding="utf-8-sig")
    )["student_data"]
    for key in ("equipment_button", "equipmentmenu_quit_button"):
        regions[key] = basic[key]
    # Match the registered Windows coordinate file, including its line endings.
    data = (
        (json.dumps(regions, ensure_ascii=False, indent=2) + "\n")
        .replace("\n", "\r\n")
        .encode()
    )
    yield REGION, data, "student-equipment-menu-regions", None, "../v6/" + REGION
    square = "templates/icons/temp/square.png"
    yield (
        BASE + "/card_background.png",
        (v6 / square).read_bytes(),
        "student-equipment-card-background",
        None,
        "../v6/" + square,
    )
    yield (
        BASE + "/equipment_level_medium.ttf",
        font.read_bytes(),
        "student-equipment-font",
        None,
        "frontend/assets/fonts/GyeonggiTitle-Medium.ttf",
    )
    for name, (purpose, source) in AUXILIARY.items():
        path = f"{BASE}/{name}"
        if prior_banks[root / path] is not None:
            yield path, prior_banks[root / path], purpose, None, source

    def templates(folder, expected, path, purpose, get_value):
        sources = sorted((v6 / "templates" / folder).glob("*.png"))
        missing = set(expected).difference(src.name for src in sources)
        if missing:
            raise ValueError(
                f"Missing distributor input in {folder}: {sorted(missing)}"
            )
        for src in sources:
            yield (
                f"{BASE}/{path}/{src.name}",
                src.read_bytes(),
                purpose,
                get_value(src.stem),
                "../v6/" + src.relative_to(v6).as_posix(),
            )

    yield from templates(
        "equip4_basic",
        ("equip4_T1.png", "equip4_T2.png"),
        "favorite",
        "student-equipment-favorite-template",
        lambda stem: stem.rsplit("_", 1)[-1],
    )
    flags = (
        ("empty",),
        ("empty", "level_locked"),
        ("empty", "level_locked"),
        ("empty", "love_locked", "null"),
    )
    for slot in (1, 2, 3, 4):
        folder = f"equip{slot}_flag"
        yield from templates(
            folder,
            (f"equip{slot}_{flag}.png" for flag in flags[slot - 1]),
            f"menu/{folder}",
            "student-equipment-menu-flag-template",
            lambda stem, slot=slot: f"{slot}:" + stem.removeprefix(f"equip{slot}_"),
        )
        if slot == 4:
            continue
        for position in (1, 2):
            folder = f"equip{slot}level_digit{position}"
            digits = "1234567v" if position == 1 else "0123456789"
            yield from templates(
                folder,
                (f"{position}_{d}.png" for d in digits),
                f"menu/{folder}",
                "student-equipment-menu-digit-template",
                lambda stem, slot=slot, position=position: (
                    f"{slot}:{position}:" + stem.split("_", 1)[-1]
                ),
            )


def sync(*, tiers_only=False, root=None, v6=None, font=None, sheets=None):
    root = root or RECOGNITION_ROOT
    manifest = root / "student_equipment_manifest.json"
    original = manifest.read_bytes() if manifest.is_file() else None
    previous = (
        json.loads(original)
        if original is not None
        else {
            "version": 1,
            "source_version": "student-equipment-s3-2026-08-21",
            "assets": [],
        }
    )
    if previous.get("version") != 1 or not isinstance(previous.get("assets"), list):
        raise ValueError("Unsupported equipment manifest")
    rows, files = {}, {}
    prior_banks = {}
    sheet_inputs = {}
    if tiers_only:
        (region_row,) = [
            r
            for r in previous["assets"]
            if r["purpose"] == "student-equipment-menu-regions"
        ]
        raw = (root / REGION).read_bytes()
        if (region_row["path"], region_row["bytes"], region_row["sha256"]) != (
            REGION,
            len(raw),
            sha256(raw).hexdigest(),
        ):
            raise ValueError(
                "Equipment region registration differs from the installed coordinates"
            )
    else:
        for name in AUXILIARY:
            path = root / BASE / name
            prior_banks[path] = path.read_bytes() if path.is_file() else None
        inner_files, sheet_inputs = build_inner_atlas(root)
        if not inner_files and any(row.get("source_path") == INNER_SOURCE for row in previous["assets"]):
            raise ValueError("Registered synthesized equipment bank requires its generated card sheets")
        for path, data, purpose, value, source in _distributor_files(
            v6 or V6_ROOT, font or MEDIUM_FONT_SOURCE, root, prior_banks
        ):
            files[path] = data
            rows[path] = {
                "path": path,
                "scan_kind": "student",
                "purpose": purpose,
                "required": True,
                "bytes": len(data),
                "sha256": sha256(data).hexdigest(),
                "source_path": source,
            }
            if value is not None:
                rows[path]["equipment_value"] = value
        raw = files[REGION]
        for path, data in inner_files.items():
            purpose, _ = AUXILIARY[Path(path).name]
            files[path] = data
            rows[path] = dict(path=path, scan_kind="student", purpose=purpose, required=True,
                              bytes=len(data), sha256=sha256(data).hexdigest(), source_path=INNER_SOURCE)

    with TemporaryDirectory() as temp:
        work = Path(temp)
        for path in (TIER_ASSET, CARD_ASSET):
            out = work / path
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_bytes(((sheets or SHEETS) / out.name).read_bytes())
        generated = build_menu_assets(work, json.loads(raw))
        hashes = {r["path"]: r["sha256"] for r in generated}
        if (
            sha256(
                json.dumps(hashes, sort_keys=True, separators=(",", ":")).encode()
            ).hexdigest()
            != TIER_HASH
        ):
            raise ValueError("Equipment output differs from the reviewed 34 templates")
        for row in generated:
            path = row["path"]
            rows[path] = row
            files[path] = (work / path).read_bytes()

    # Only this invocation's owned paths are written. Retain registrations from other producers.
    def identity(row):
        return row["scan_kind"], row["purpose"], row.get("equipment_value")

    old = {}
    installed_banks = {f"{BASE}/{name}" for name in AUXILIARY}
    by_identity = {identity(r): p for p, r in rows.items()}
    if len(by_identity) != len(rows):
        raise ValueError("Duplicate equipment identity in inputs")
    for r in previous["assets"]:
        path = r["path"]
        if (
            not tiers_only
            and path in installed_banks
            and (
                prior_banks[root / path] is None
                or (len(prior_banks[root / path]), sha256(prior_banks[root / path]).hexdigest())
                != (r["bytes"], r["sha256"])
            )
        ):
            raise ValueError(
                f"Installed equipment bank differs from registration: {path}"
            )
        if path in old or (path in rows and identity(r) != identity(rows[path])):
            raise ValueError(f"Conflicting equipment registration: {path}")
        if identity(r) in by_identity and by_identity[identity(r)] != path:
            raise ValueError(f"Conflicting equipment identity: {path}")
        if (
            not tiers_only
            and path not in rows
            and r.get("source_path", "").startswith("../v6/")
            and r["purpose"]
            in {
                "student-equipment-favorite-template",
                "student-equipment-menu-digit-template",
                "student-equipment-menu-flag-template",
            }
        ):
            raise ValueError(f"Missing distributor input: {path}")
        old[path] = r
    old.update(rows)
    previous["assets"] = [old[k] for k in sorted(old)]
    updated = (json.dumps(previous, ensure_ascii=False, indent=2) + "\n").encode()
    # The tier-only generator reads coordinates from the destination. A full
    # refresh instead reuses any installed basic recognition banks there.
    expected_inputs = (
        {root / REGION: raw}
        if tiers_only
        else {**prior_banks, **sheet_inputs}
    )
    publish(
        manifest, original, updated,
        {root / p: data for p, data in files.items()},
        expected_files=expected_inputs,
    )
    return {"recognition_assets": len(old)}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--tiers-only",
        action="store_true",
        help="Refresh generated tiers in an initialized catalog",
    )
    parser.add_argument("--recognition-root", type=Path, default=RECOGNITION_ROOT)
    parser.add_argument("--v6-root", type=Path, default=V6_ROOT)
    args = parser.parse_args()
    print(
        json.dumps(
            sync(
                tiers_only=args.tiers_only, root=args.recognition_root, v6=args.v6_root
            ),
            sort_keys=True,
        )
    )
