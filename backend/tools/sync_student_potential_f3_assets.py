"""Synchronize the student potential catalog from reviewed recognition sources."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tools.recognition_asset_publication import publish

ROOT = Path(__file__).resolve().parents[2]
V6 = ROOT.parent / "v6"
DEST = ROOT / "backend/assets/recognition/v1"
MANIFEST = "student_potential_manifest.json"
REGIONS = "regions/student_potential_regions.json"
MODEL = "generated:jp-potential-growth-reflow-v2"
BASIC_MODEL = "generated:jp-potential-basic-v2"
BASIC_PIN = "f3aa3d9995ba54e6b9dc85e3675a3438b515c97bd1db6c42f0696639b061ff80"
GROWTH_PIN = "d50894af3ba5fa54d4933b088d097ef0deab22e9a15cbc8340c135ef0ed2b447"
REGION_PIN = "bc266efddaada83be9c33bb1acc044c007714aa0b69a8f86bb20b1fae94381d1"
FOLDERS = {
    "basic": "basic_additional_stat_values",
    "hp": "stat_hp",
    "atk": "stat_atk",
    "heal": "stat_heal",
}


def png_path(kind, value):
    return f"templates/student_potential/{FOLDERS[kind]}/{value}.png"


def values(kind):
    return range(1 if kind == "basic" else 0, 26)


def checked_path(root, relative):
    path = root / relative
    if path.resolve() != path or not path.is_relative_to(root):
        raise ValueError(f"Invalid potential asset path: {relative}")
    return path


def read_bounded(path):
    with path.open("rb") as stream:
        raw = stream.read(1_048_577)
    if not 0 < len(raw) <= 1_048_576:
        raise ValueError(f"Invalid potential file length: {path.name}")
    return raw


def generated_files(folder, *, packed):
    files, fingerprints = {}, []
    for kind in ("hp", "atk", "heal"):
        for value in values(kind):
            relative = png_path(kind, value)
            file = f"{kind}-{value}-2560.png" if packed else relative
            data = read_bounded(checked_path(folder, file))
            fingerprints.append(f"{kind}:{value} {sha256(data).hexdigest()}")
            files[relative] = data
    if sha256("\n".join(sorted(fingerprints)).encode()).hexdigest() != GROWTH_PIN:
        raise ValueError("Potential growth assets differ from the reviewed renders")
    return files


def generated_install(root):
    manifest = checked_path(root, MANIFEST)
    if not manifest.exists():
        return False
    rows = json.loads(read_bounded(manifest))["assets"]
    detail = [
        row
        for row in rows
        if str(row.get("potential_value")).split(":")[0] in ("hp", "atk", "heal")
    ]
    table = sorted(f"{r.get('potential_value')} {r.get('sha256')}" for r in detail)
    recognized = sha256("\n".join(table).encode()).hexdigest() == GROWTH_PIN
    if not recognized and not any(
        str(row.get("source_path", "")).startswith("generated:") for row in detail
    ):
        return False
    ids = {f"{kind}:{n}" for kind in ("hp", "atk", "heal") for n in values(kind)}
    expected = {
        png_path(kind, n) for kind in ("hp", "atk", "heal") for n in values(kind)
    }
    if (
        len(detail) != len(ids)
        or {r["potential_value"] for r in detail} != ids
        or {r["path"] for r in detail} != expected
    ):
        raise ValueError("Incomplete generated potential catalog")
    for row in detail:
        kind, value = row["potential_value"].split(":")
        p = png_path(kind, int(value))
        if (
            row["source_path"] != f"{MODEL}/{kind}-{value}-2560.png"
            or row["path"] != p
            or row["scan_kind"] != "student"
            or row["purpose"] != "student-potential-template"
            or row["required"] is not True
        ):
            raise ValueError("Invalid generated potential catalog")
        raw = read_bounded(checked_path(root, p))
        if sha256(raw).hexdigest() != row["sha256"] or len(raw) != row["bytes"]:
            raise ValueError("Damaged installed potential asset")
    return True


def badge_files(folder, *, packed):
    files = {}
    signatures = []
    for n in values("basic"):
        rel = png_path("basic", n)
        filename = f"hp-2560-{n}-{'max' if n == 25 else 'normal'}.png" if packed else rel
        data = read_bounded(checked_path(folder, filename))
        signatures.append(f"basic:{n} {sha256(data).hexdigest()}")
        files[rel] = data
    if sha256("\n".join(sorted(signatures)).encode()).hexdigest() != BASIC_PIN:
        raise ValueError("Basic potential badges differ from the reviewed renders")
    return files


def installed_badges(folder):
    manifest = checked_path(folder, MANIFEST)
    if not manifest.exists():
        return {}
    rows = [r for r in json.loads(read_bounded(manifest))["assets"]
            if str(r.get("potential_value")).startswith("basic:")]
    claimed = any(str(r.get("source_path", "")).startswith("generated:") for r in rows)
    signatures = sorted(f"{r.get('potential_value')} {r.get('sha256')}" for r in rows)
    if not claimed and sha256("\n".join(signatures).encode()).hexdigest() != BASIC_PIN:
        return {}
    by_id = {r["potential_value"]: r for r in rows}
    if len(rows) != 25 or set(by_id) != {f"basic:{n}" for n in values("basic")}:
        raise ValueError("Incomplete installed basic potential badges")
    files = badge_files(folder, packed=False)
    for n in values("basic"):
        row = by_id[f"basic:{n}"]
        rel = png_path("basic", n)
        data = files[rel]
        if (row.get("path") != rel or row.get("source_path") != f"{BASIC_MODEL}/hp-2560-{n}"
                or row.get("sha256") != sha256(data).hexdigest() or row.get("bytes") != len(data)
                or row.get("required") is not True or row.get("scan_kind") != "student"
                or row.get("purpose") != "student-potential-template"):
            raise ValueError("Invalid installed basic potential badge entry")
    return files


def main(destination=None, growth_pack=None, *, growth_only=False, basic_pack=None, bundled_geometry=False):
    target = Path(destination or DEST).resolve()
    bundled = DEST.resolve()
    manifest = checked_path(target, MANIFEST)
    original = read_bounded(manifest) if manifest.exists() else None
    current = json.loads(original)["assets"] if original is not None else []
    known = {png_path(k, n) for k in FOLDERS for n in values(k)} | {REGIONS}
    identities = {png_path(k, n): f"{k}:{n}" for k in FOLDERS for n in values(k)}
    expected = {}
    for row in current:
        p = checked_path(target, row["path"])
        if row["path"] not in known or p in expected:
            raise ValueError("Unexpected or duplicate installed potential asset")
        purpose = (
            "student-potential-regions"
            if row["path"] == REGIONS
            else "student-potential-template"
        )
        if (
            row.get("potential_value") != identities.get(row["path"])
            or row.get("purpose") != purpose
            or row.get("scan_kind") != "student"
            or row.get("required") is not True
        ):
            raise ValueError("Invalid installed potential entry")
        data = read_bounded(p)
        if sha256(data).hexdigest() != row["sha256"] or len(data) != row["bytes"]:
            raise ValueError(f"Changed installed potential asset: {row['path']}")
        expected[p] = data

    if growth_only and basic_pack is not None:
        raise ValueError("Growth-only refresh preserves the installed basic badges")
    badges = installed_badges(target)
    if basic_pack is not None:
        badges = badge_files(Path(basic_pack).resolve(), packed=True)
    elif not badges and bundled != target and not growth_only:
        badges = installed_badges(bundled)

    if growth_pack is not None:
        growth = generated_files(Path(growth_pack).resolve(), packed=True)
    elif generated_install(target):
        growth = generated_files(target, packed=False)
    elif bundled != target and generated_install(bundled):
        growth = generated_files(bundled, packed=False)
    else:
        growth = {}
    if growth_only and (not growth or len(expected) != len(known)):
        raise ValueError(
            "Growth-only refresh requires a complete installation and reviewed renders"
        )

    rows, writes = [], {}

    def record(rel, purpose, source, identity, raw):
        p = checked_path(target, rel)
        if p not in expected:
            if p.exists():
                raise ValueError(f"Occupied potential asset: {rel}")
            expected[p] = None
        if raw != expected[p]:
            writes[p] = raw
        rows.append(
            dict(
                path=rel,
                scan_kind="student",
                purpose=purpose,
                required=True,
                bytes=len(raw),
                sha256=sha256(raw).hexdigest(),
                source_path=source,
                potential_value=identity,
            )
        )

    def region(name):
        return json.loads((V6 / "regions" / name).read_text(encoding="utf-8-sig"))

    if growth_only:
        if sha256(expected[target / REGIONS]).hexdigest() != REGION_PIN:
            raise ValueError("Potential render geometry changed")
        rows.extend(
            row
            for row in current
            if row["path"] == REGIONS
            or str(row["potential_value"]).startswith("basic:")
        )
    elif bundled_geometry:
        geometry = read_bounded(checked_path(bundled, REGIONS))
        if sha256(geometry).hexdigest() != REGION_PIN or expected.get(target / REGIONS, geometry) != geometry:
            raise ValueError("Potential render geometry changed")
        record(REGIONS, "student-potential-regions",
               "adapted:../v6/regions/student_{normal_info,data,statmenu}_regions.json", None, geometry)
    else:
        basic = region("student_normal_info_regions.json")
        detail = region("student_statmenu_regions.json")
        button = region("student_data_regions.json")["student_data"]["stat_menu_button"]
        regions = dict(
            basic={
                k: basic["basic_additional_badge_" + k] for k in ("hp", "atk", "heal")
            },
            detail=detail,
            stat_menu_button=button,
        )
        # The original distributed ROI file uses CRLF. Its SHA is registered.
        geometry = (json.dumps(regions, indent=2) + "\n").replace("\n", "\r\n").encode()
        if growth and sha256(geometry).hexdigest() != REGION_PIN:
            raise ValueError("Potential render geometry changed")
        record(
            REGIONS,
            "student-potential-regions",
            "adapted:../v6/regions/student_{normal_info,data,statmenu}_regions.json",
            None,
            geometry,
        )
    for kind, folder in FOLDERS.items():
        if growth_only and kind == "basic":
            continue
        for value in sorted(values(kind), key=lambda n: f"{n}.png"):
            rel = png_path(kind, value)
            if rel in badges:
                source = f"{BASIC_MODEL}/hp-2560-{value}"
                raw = badges[rel]
            elif rel in growth:
                source = f"{MODEL}/{kind}-{value}-2560.png"
                raw = growth[rel]
            else:
                legacy = f"templates/{folder}/{value}.png"
                source = "../v6/" + legacy
                raw = read_bounded(checked_path(V6.resolve(), legacy))
            record(rel, "student-potential-template", source, f"{kind}:{value}", raw)
    payload = dict(
        version=1, source_version="student-potential-f3-v6-2026-08-31", assets=rows
    )
    serialized = json.dumps(payload, indent=2) + "\n"
    updated = (serialized if growth else serialized.replace("\n", "\r\n")).encode()
    publish(manifest, original, updated, writes, expected_files=expected)
    return len(rows)


def render_and_install(destination):
    from tools.render_student_potential_pack import build

    with TemporaryDirectory() as temporary:
        basic = Path(temporary) / "basic"
        growth = Path(temporary) / "growth"
        build(basic, "basic")
        build(growth, "growth")
        return main(destination, growth, basic_pack=basic, bundled_geometry=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--destination", type=Path, default=DEST)
    parser.add_argument(
        "--growth-pack",
        type=Path,
        help="Directory of reviewed 2560-wide growth renders",
    )
    parser.add_argument(
        "--growth-only",
        action="store_true",
        help="Keep installed basic badges and region configuration",
    )
    parser.add_argument("--basic-pack", type=Path, help="Directory of reviewed 2560-wide basic badge renders")
    parser.add_argument("--render-potential", action="store_true",
                        help="Draw and install all 25 basic badges and 78 growth-panel templates")
    args = parser.parse_args()
    if args.render_potential:
        if args.basic_pack or args.growth_pack or args.growth_only:
            parser.error("--render-potential cannot be combined with a prepared pack or --growth-only")
        count = render_and_install(args.destination)
    else:
        count = main(args.destination, args.growth_pack, growth_only=args.growth_only, basic_pack=args.basic_pack)
    print("F3 recognition assets:", count)
