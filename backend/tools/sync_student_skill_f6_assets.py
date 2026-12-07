"""Synchronize F6 skill growth numbers and distributor-supplied controls."""

import argparse
import json
import sys
from hashlib import sha256
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory

from PIL import Image

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tools.build_student_skill_menu import SLOT_LIMITS, WIDTHS, build
from tools.recognition_asset_publication import publish

ROOT = Path(__file__).resolve().parents[2]
V6 = ROOT.parent / "v6"
DEST = ROOT / "backend/assets/recognition/v1"
DIRECTORY = "templates/student_skill"
GENERATED = "generated:student-skill-menu-v1"
# Digest of the sorted path -> PNG SHA-256 table for the 39 reviewed outputs.
OUTPUT_PIN = "0708d459826193945f7cbfce0066b460e6cef3354e07236dbf0cad28b0d75b4b"
REGIONS = "regions/student_skill_regions.json"
REGION_PIN = "be8836412e74fdc72fe05a2632c78b2688151a812762141c6b8644c6adec4b42"
CONTROLS = {
    f"{DIRECTORY}/skill2/locked.png": (
        "student-skill-template",
        "skill2:locked",
        "templates/Skill2/Skill_2_locked.png",
    ),
    f"{DIRECTORY}/skill3/locked.png": (
        "student-skill-template",
        "skill3:locked",
        "templates/Skill3/Skill_3_locked.png",
    ),
    f"{DIRECTORY}/check/true.png": (
        "student-skill-check-template",
        "true",
        "templates/skillcheck/true.png",
    ),
    f"{DIRECTORY}/check/false.png": (
        "student-skill-check-template",
        "false",
        "templates/skillcheck/false.png",
    ),
}


def _region_bytes():
    regions = json.loads(
        (V6 / "regions/student_skillmenu_regions.json").read_text(encoding="utf-8-sig")
    )
    basic = json.loads(
        (V6 / "regions/student_data_regions.json").read_text(encoding="utf-8-sig")
    )
    regions["skill_menu_button"] = basic["student_data"]["skill_menu_button"]
    # The qualified F6 reader pins the Windows-serialized region file on all platforms.
    raw = (json.dumps(regions, indent=2) + "\n").replace("\n", "\r\n").encode("utf-8")
    if sha256(raw).hexdigest() != REGION_PIN:
        raise ValueError("The layout differs from the reviewed skill growth regions")
    return raw


def sync(*, skills_only=False, spec=None, font=None):
    spec = spec or DEST.parent / "spec/student-skill-menu-v1"
    font = font or DEST.parent / "asset_pack/fonts/GyeonggiTitle-Bold.ttf"
    manifest = DEST / "student_skill_manifest.json"
    original = manifest.read_bytes() if manifest.is_file() else None
    previous = (
        json.loads(original) if original is not None else {"version": 1, "assets": []}
    )
    if previous.get("version") != 1 or not isinstance(previous.get("assets"), list):
        raise ValueError("Unsupported skill manifest")
    files, rows = {}, {}

    def add(path, data, purpose, value, source):
        files[path] = data
        rows[path] = {
            "path": path,
            "scan_kind": "student",
            "purpose": purpose,
            "required": True,
            "bytes": len(data),
            "sha256": sha256(data).hexdigest(),
            "source_path": source,
            "skill_value": value,
        }

    with TemporaryDirectory() as scratch:
        prepared = Path(scratch)
        build(spec, font, prepared)
        layout = json.loads((spec / "layout.json").read_bytes())
        for field, limit in SLOT_LIMITS.items():
            source = prepared / f"{field}.png"
            add(
                f"templates/generated/student_skill_menu/{field}.png",
                source.read_bytes(),
                "student-skill-menu-sheet",
                field,
                GENERATED,
            )
            sizes = [layout["fields"][field][str(width)]["size"] for width in WIDTHS]
            left = sum(w for w, _ in sizes[:-1])
            width, height = sizes[-1]
            with Image.open(source) as sheet:
                for level in range(1, limit + 1):
                    top = (level - 1) * height
                    with (
                        sheet.crop((left, top, left + width, top + height)) as tile,
                        BytesIO() as buf,
                    ):
                        tile.save(buf, format="PNG")
                        add(
                            f"{DIRECTORY}/{field}/{level}.png",
                            buf.getvalue(),
                            "student-skill-template",
                            f"{field}:{level}",
                            GENERATED,
                        )
    hashes = {path: row["sha256"] for path, row in rows.items()}
    if (
        sha256(
            json.dumps(hashes, sort_keys=True, separators=(",", ":")).encode()
        ).hexdigest()
        != OUTPUT_PIN
    ):
        raise ValueError(
            "Rendered skill growth images differ from the reviewed outputs"
        )

    if not skills_only:
        add(
            REGIONS,
            _region_bytes(),
            "student-skill-regions",
            None,
            "../v6/regions/student_skillmenu_regions.json + student_data_regions.json:skill_menu_button",
        )
        for path, (purpose, value, source) in CONTROLS.items():
            add(path, (V6 / source).read_bytes(), purpose, value, "../v6/" + source)
    existing = {}
    identities = {
        (row["purpose"], row["skill_value"]): path for path, row in rows.items()
    }
    identities.update(
        {(purpose, value): path for path, (purpose, value, _) in CONTROLS.items()}
    )
    identities[("student-skill-regions", None)] = REGIONS
    for row in previous["assets"]:
        path = row["path"]
        if path in existing:
            raise ValueError(f"Duplicate skill manifest path: {path}")
        existing[path] = row
        identity = (row["purpose"], row.get("skill_value"))
        if row.get("scan_kind") == "student" and identity in identities:
            if identities[identity] != path:
                raise ValueError(f"Ambiguous skill manifest entry: {path}")
        elif path in rows:
            raise ValueError(f"Conflicting skill manifest entry: {path}")
    if skills_only:
        # A numbers-only refresh must leave a functioning growth-screen catalog.
        for path in (REGIONS, *CONTROLS):
            row = existing.get(path)
            purpose, value = (
                CONTROLS[path][:2]
                if path in CONTROLS
                else ("student-skill-regions", None)
            )
            if not row or (
                row.get("scan_kind"),
                row.get("purpose"),
                row.get("skill_value"),
                row.get("required"),
            ) != ("student", purpose, value, True):
                raise ValueError(
                    f"Initialize distributor control or regions first: {path}"
                )
            data = (DEST / path).read_bytes()
            pin = sha256(data).hexdigest()
            if (
                len(data) != row["bytes"]
                or pin != row["sha256"]
                or (path == REGIONS and pin != REGION_PIN)
            ):
                raise ValueError(f"Invalid registered skill control or regions: {path}")
    # Keep the order of installed rows, including controls with the same purpose as numbers.
    entries = [rows.get(row["path"], row) for row in previous["assets"]]
    entries.extend(row for path, row in rows.items() if path not in existing)
    updated = {
        **previous,
        "source_version": "student-skill-f6-generated-sheets-v1",
        "assets": entries,
    }
    encoded = (json.dumps(updated, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    publish(
        manifest, original, encoded, {DEST / path: data for path, data in files.items()}
    )
    return len(entries)


def main(*, skills_only=False, spec=None, font=None):
    count = sync(skills_only=skills_only, spec=spec, font=font)
    print(f"F6: {count} recognition assets")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--skills-only",
        action="store_true",
        help="Refresh the 39 number images in an initialized catalog.",
    )
    main(skills_only=parser.parse_args().skills_only)
