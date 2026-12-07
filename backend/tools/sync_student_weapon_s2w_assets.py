from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tools.build_weapon_growth_digits import SPEC as DIGIT_SPEC
from tools.build_weapon_growth_digits import generate_weapon_levels
from tools.build_weapon_growth_stars import SPEC_DIR as STAR_SPEC_DIR
from tools.build_weapon_growth_stars import generate_basic_weapon_star, generate_weapon_stars
from tools.recognition_asset_publication import publish

REPOSITORY_ROOT = Path(__file__).resolve().parents[2]
V6_ROOT = REPOSITORY_ROOT.parent / "v6"
RECOGNITION_ROOT = REPOSITORY_ROOT / "backend" / "assets" / "recognition" / "v1"
GROWTH_PIN = "faaaf25bc4d198197e50aa717d69afa814f13b887fe1411fde6b99cd036f769d"
REGION_PATH = "regions/student_weapon_regions.json"
CONTROLS = {
    REGION_PATH: ("student-weapon-regions", None),
    "templates/student_weapon/lock/WEAPON_LOCKED_SYNTHETIC.png": (
        "student-weapon-lock-template",
        "weapon_locked",
    ),
    **{
        f"templates/student_weapon/state/{state.upper()}.png": (
            "student-weapon-state-template",
            state,
        )
        for state in (
            "no_weapon_system",
            "weapon_equipped",
            "weapon_unlocked_not_equipped",
        )
    },
}


def _digest(path: Path) -> tuple[int, str]:
    content = path.read_bytes()
    return len(content), hashlib.sha256(content).hexdigest()


def _verify_growth_regions(regions: dict) -> None:
    digits = json.loads(DIGIT_SPEC.read_bytes())["families"]["weapon_menu_level"][
        "cells"
    ]
    stars = json.loads((STAR_SPEC_DIR / "weapon-growth-stars-v1.json").read_bytes())[
        "roi"
    ]
    names = ("weapon_level_digit1", "weapon_level_digit2", "weapon_star_region")
    for name, expected in zip(names, [*digits, stars], strict=True):
        region = regions.get(name)
        if (
            not isinstance(region, dict)
            or [region.get(k) for k in ("x1", "y1", "x2", "y2")] != expected
        ):
            raise ValueError(
                f"Weapon layout differs from the generated template: {name}"
            )


def _copy(
    root: Path, source: Path, relative: Path, purpose: str, identity: str
) -> dict[str, object]:
    destination = root / relative
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, destination)
    size, digest = _digest(destination)
    return {
        "path": relative.as_posix(),
        "scan_kind": "student",
        "purpose": purpose,
        "required": True,
        "bytes": size,
        "sha256": digest,
        "source_path": f"../v6/{source.relative_to(V6_ROOT).as_posix()}",
        "weapon_value": identity,
    }


def sync(
    destination: Path = RECOGNITION_ROOT, *, growth_only: bool = False, include_basic_star: bool = False
) -> dict[str, int]:
    manifest = destination / "student_weapon_manifest.json"
    original = manifest.read_bytes() if manifest.is_file() else None
    if growth_only and original is None:
        raise ValueError(
            "Initialize the weapon catalog before refreshing growth assets"
        )
    installed = (
        json.loads(original)
        if original is not None
        else {
            "version": 1,
            "source_version": "student-weapon-s2w-v6-parity-2026-08-30",
            "assets": [],
        }
    )
    if installed.get("version") != 1 or not isinstance(installed.get("assets"), list):
        raise ValueError("Expected an initialized weapon catalog")

    with TemporaryDirectory() as scratch:
        stage = Path(scratch)
        generated = generate_weapon_levels(stage) + generate_weapon_stars(stage)
        hashes = {r["path"]: _digest(stage / r["path"])[1] for r in generated}
        pin = hashlib.sha256(
            json.dumps(hashes, sort_keys=True, separators=(",", ":")).encode()
        ).hexdigest()
        if pin != GROWTH_PIN or len(hashes) != len(generated):
            raise ValueError(
                "Rendered weapon growth templates differ from the reviewed outputs"
            )
        if include_basic_star or not growth_only:
            basic = generate_basic_weapon_star(stage)
            generated.append(basic)
            hashes[basic["path"]] = basic["sha256"]
        writes = {destination / path: (stage / path).read_bytes() for path in hashes}
        distributor = [] if growth_only else _stage_controls(stage)
        for row in distributor:
            writes[destination / row["path"]] = (stage / row["path"]).read_bytes()

    allowed = {r["path"]: (r["purpose"], r["weapon_value"]) for r in generated}
    for row in generated:
        purpose, value = row["purpose"], row["weapon_value"]
        if purpose == "student-weapon-menu-level-template":
            position, digit = value.split(":")
            legacy = f"templates/student_weapon/menu/level_digit{position}/{position}_{digit}.png"
        elif purpose == "student-weapon-menu-star-template":
            legacy = f"templates/student_weapon/menu/star/star_{value}.png"
        else:
            continue
        allowed[legacy] = (purpose, value)

    preserved = []
    controls = set()
    paths = set()
    identities = set()
    reserved = {**allowed, **CONTROLS}
    reserved_names = {path.casefold() for path in reserved}
    purposes = {purpose for purpose, _ in reserved.values()}
    for row in installed["assets"]:
        path = row["path"]
        local = Path(path)
        if (
            local.is_absolute()
            or local.drive
            or ".." in local.parts
            or local.as_posix() != path
            or ":" in path
        ):
            raise ValueError(f"Invalid weapon asset path: {path}")
        if path.casefold() in paths:
            raise ValueError(f"Duplicate weapon asset path: {path}")
        paths.add(path.casefold())
        key = (row["purpose"], row.get("weapon_value"))
        if path not in reserved and row["purpose"] not in purposes:
            if path.casefold() in reserved_names:
                raise ValueError(f"Conflicting weapon asset path: {path}")
            preserved.append(row)
            continue
        if (
            row.get("scan_kind") != "student"
            or row.get("required") is not True
            or reserved.get(path) != key
            or key in identities
        ):
            raise ValueError(f"Ambiguous weapon registration: {path}")
        identities.add(key)
        target = destination / path
        if not target.resolve().is_relative_to(destination.resolve()):
            raise ValueError("Weapon asset resolves outside the destination")
        if path in CONTROLS:
            if not growth_only:
                continue
            if _digest(target) != (row["bytes"], row["sha256"]):
                raise ValueError(f"Invalid weapon control or layout: {path}")
            if path == REGION_PATH:
                _verify_growth_regions(json.loads(target.read_bytes()))
            controls.add(path)
            preserved.append(row)
        elif path not in hashes and target.exists():
            if _digest(target) != (row["bytes"], row["sha256"]):
                raise ValueError(f"Modified legacy weapon template: {path}")
            writes[target] = None
    if growth_only and controls != CONTROLS.keys():
        raise ValueError(
            "Initialize the weapon layout, lock and three state controls first"
        )
    for target, data in writes.items():
        if not target.resolve().is_relative_to(destination.resolve()):
            raise ValueError("Weapon asset resolves outside the destination")
        if (
            data is not None
            and target.relative_to(destination).as_posix().casefold() not in paths
            and target.exists()
            and target.read_bytes() != data
        ):
            raise ValueError(
                f"Unregistered file at generated weapon path: {target.name}"
            )
    rows = sorted(preserved + generated + distributor, key=lambda row: row["path"])
    updated = {**installed, "assets": rows}
    encoded = (json.dumps(updated, ensure_ascii=False, indent=2) + "\n").encode("utf8")
    publish(manifest, original, encoded, writes)
    return {"recognition_assets": len(rows)}


def _stage_controls(destination: Path) -> list[dict]:
    if not V6_ROOT.is_dir():
        raise FileNotFoundError(f"v6 reference tree not found: {V6_ROOT}")
    # X8 added a v7-only lock overlay and ROI after the S2W migration.
    # A template rebuild must carry both through, including into an empty target.
    bundled = json.loads(
        (RECOGNITION_ROOT / "student_weapon_manifest.json").read_bytes()
    )
    (lock,) = (
        row
        for row in bundled["assets"]
        if row["purpose"] == "student-weapon-lock-template"
    )
    lock_path = Path(lock["path"])
    if CONTROLS.get(lock_path.as_posix()) != (
        lock["purpose"],
        lock.get("weapon_value"),
    ):
        raise ValueError("Unexpected bundled X8 weapon lock path")
    lock_data = (RECOGNITION_ROOT / lock_path).read_bytes()
    if (
        len(lock_data) != lock["bytes"]
        or hashlib.sha256(lock_data).hexdigest() != lock["sha256"]
    ):
        raise ValueError(
            "Bundled X8 weapon lock template failed integrity verification"
        )
    assets: list[dict[str, object]] = [lock]

    regions = json.loads(
        (V6_ROOT / "regions" / "student_weaponmenu_regions.json").read_text(
            encoding="utf-8-sig"
        )
    )
    student_data = json.loads(
        (V6_ROOT / "regions" / "student_data_regions.json").read_text(
            encoding="utf-8-sig"
        )
    )["student_data"]
    regions["basic_weapon_state_region"] = student_data["weapon_detect_flag_region"]
    for key in ("weapon_info_menu_button", "weapon_menu_quit_button"):
        regions[key] = student_data[key]
    region_relative = Path("regions/student_weapon_regions.json")
    shipped_regions = json.loads((RECOGNITION_ROOT / region_relative).read_bytes())
    regions["basic_weapon_lock_region"] = shipped_regions["basic_weapon_lock_region"]
    (destination / lock_path).parent.mkdir(parents=True, exist_ok=True)
    (destination / lock_path).write_bytes(lock_data)
    region_path = destination / region_relative
    region_path.parent.mkdir(parents=True, exist_ok=True)
    region_path.write_bytes(
        (json.dumps(regions, ensure_ascii=False, indent=2) + "\n")
        .replace("\n", "\r\n")
        .encode("utf8")
    )
    size, digest = _digest(region_path)
    _verify_growth_regions(regions)
    assets.append(
        {
            "path": "regions/student_weapon_regions.json",
            "scan_kind": "student",
            "purpose": "student-weapon-regions",
            "required": True,
            "bytes": size,
            "sha256": digest,
            "source_path": "adapted:../v6/regions/student_weaponmenu_regions.json+student_data_regions.json",
        }
    )

    for source in sorted((V6_ROOT / "templates" / "weapon_state").glob("*.png")):
        assets.append(
            _copy(
                destination,
                source,
                Path("templates/student_weapon/state") / source.name,
                "student-weapon-state-template",
                source.stem.casefold(),
            )
        )
    if {
        row["path"]: (row["purpose"], row.get("weapon_value")) for row in assets
    } != CONTROLS:
        raise ValueError(
            "Expected lock, regions and three distributor weapon state controls"
        )
    return assets


if __name__ == "__main__":
    parser = argparse.ArgumentParser(
        description="Generate student weapon recognition assets."
    )
    parser.add_argument("--destination", type=Path, default=RECOGNITION_ROOT)
    parser.add_argument(
        "--growth-only",
        action="store_true",
        help="Refresh the 25 generated growth images in an initialized v1 catalog.",
    )
    parser.add_argument("--include-basic-star", action="store_true",
                        help="Also regenerate the basic-card star when refreshing growth assets.")
    args = parser.parse_args()
    print(
        json.dumps(sync(args.destination, growth_only=args.growth_only,
                        include_basic_star=args.include_basic_star), sort_keys=True)
    )
