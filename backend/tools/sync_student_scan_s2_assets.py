from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tools.build_student_basic_skills import ASSET, build
from tools.recognition_asset_publication import publish

REPOSITORY_ROOT = Path(__file__).resolve().parents[2]
V6_ROOT = REPOSITORY_ROOT.parent / "v6"
RECOGNITION_ROOT = REPOSITORY_ROOT / "backend/assets/recognition/v1"
FIXTURE_DESTINATION = (
    REPOSITORY_ROOT / "backend/tests/fixtures/student_scan_s2_serika_new_year.png"
)
FIXTURE_SOURCE = Path(
    "debug/student_level_roi_per_image_20260624_2152_otsu_center_safe/02_lv12_215255_overlay.png"
)

ASSET_GROUPS = (
    ("basic_student/level_digits", "student-basic-level-digit-template"),
    ("basic_combat_stat_digits", "student-basic-combat-digit-template"),
    ("weaponlevel_glyph", "student-basic-weapon-level-digit-template"),
)


def sync(
    skill_font: Path | None = None, *, skills_only: bool = False
) -> dict[str, int]:
    if not skills_only and not V6_ROOT.is_dir():
        raise FileNotFoundError(f"v6 reference tree not found: {V6_ROOT}")
    font = (
        skill_font
        or RECOGNITION_ROOT.parent / "asset_pack/fonts/GyeonggiTitle-Bold.ttf"
    )
    files = build(font)
    rows = []

    def register(path, purpose, field, value, source):
        data = files[path]
        rows.append(
            {
                "path": path,
                "scan_kind": "student",
                "purpose": purpose,
                field: value,
                "required": True,
                "bytes": len(data),
                "sha256": hashlib.sha256(data).hexdigest(),
                "source_path": source,
            }
        )

    for path in files:
        sheet = path == ASSET
        register(
            path,
            "student-basic-skill-sheet" if sheet else "student-basic-skill-template",
            "student_value",
            "sheet" if sheet else Path(path).stem.split("_", 1)[0],
            "generated:student-basic-skills-v1",
        )

    for group, purpose in () if skills_only else ASSET_GROUPS:
        sources = sorted((V6_ROOT / "templates" / group).rglob("*.png"))
        if not sources:
            raise FileNotFoundError(f"missing student template group: {group}")
        for source in sources:
            relative = source.relative_to(V6_ROOT / "templates").as_posix()
            path = f"templates/student_basic/{relative}"
            files[path] = source.read_bytes()
            digit = (
                source.parent.name
                if group == "basic_combat_stat_digits"
                else source.stem
            )
            if group == "basic_student/level_digits":
                digit = digit.split("_", 1)[0]
            register(path, purpose, "digit", digit, f"../v6/templates/{relative}")

    manifest = RECOGNITION_ROOT / "student_basic_manifest.json"
    original = manifest.read_bytes() if manifest.exists() else None
    previous = (
        json.loads(original) if original is not None else {"version": 1, "assets": []}
    )
    owned = {row["purpose"] for row in rows}
    retained = [row for row in previous["assets"] if row["purpose"] not in owned]
    if any(row["path"] in files for row in retained):
        raise ValueError(
            "A student basic template path is already registered by another generator"
        )
    updated = {
        **previous,
        "source_version": "student-basic-s2-generated-skills-v1",
        "assets": sorted(rows, key=lambda row: row["path"]) + retained,
    }
    manifest_bytes = (json.dumps(updated, ensure_ascii=False, indent=2) + "\n").encode(
        "utf-8"
    )

    # Prepare every input before publishing. Keep the old manifest authoritative until last.
    writes = {RECOGNITION_ROOT / path: data for path, data in files.items()}
    if not skills_only:
        writes[FIXTURE_DESTINATION] = (V6_ROOT / FIXTURE_SOURCE).read_bytes()
    # Only prune formerly registered images. Another generator may share the directory.
    retained_paths = {row["path"] for row in retained}
    old_templates = (RECOGNITION_ROOT / "templates/student_basic").resolve()
    for row in previous["assets"]:
        relative = row["path"]
        if (
            row["purpose"] in owned
            and relative not in files
            and relative not in retained_paths
        ):
            path = RECOGNITION_ROOT / relative
            if (
                not path.resolve().is_relative_to(old_templates)
                or path.suffix.lower() != ".png"
            ):
                raise ValueError("Unexpected stale student template path")
            if path.is_file():
                writes[path] = None
    publish(manifest, original, manifest_bytes, writes)
    return {"recognition_assets": len(rows), "fixtures": int(not skills_only)}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(
        description="Synchronize student basic-screen recognition assets."
    )
    parser.add_argument(
        "--skills-only",
        action="store_true",
        help="Regenerate the skill sheet and its reference images without a v6 tree.",
    )
    print(json.dumps(sync(skills_only=parser.parse_args().skills_only), sort_keys=True))
