"""Register both student equipment card layouts and their basic-screen tier bank."""
import argparse
from hashlib import sha256
import json
from pathlib import Path, PureWindowsPath
from tempfile import TemporaryDirectory

from core.student_equipment_cards import PURPOSE
from tools.export_student_equipment_cards import export
from tools.export_student_equipment_inner_atlas import ATLAS, METADATA, SOURCE, build_inner_atlas
from tools.recognition_asset_publication import publish


MANIFEST = "student_equipment_manifest.json"
INNER = {
    METADATA: ("student-equipment-basic-tier-roi-metadata", "a2d685ea90716a25ededc92a632cf65bfdc116b38f2dbb75ec23a4011cacee69",
               "96702195081c19b241aba12d617b0010898bad4e79fcc819f44506521f253487"),
    ATLAS: ("student-equipment-basic-tier-roi-atlas", "bba5c473e80270435b2fa5582135e719597eebbb7641d5ca658c5d8657394b43",
            "d6f68361163235fa6e2811c1274c55147ac3789ab11651d30e54013cfd33ef6b"),
}
OLD_INNER = "generated:actual-exact-1280x720-basic-tier-roi-v1"


def generate(pack):
    with TemporaryDirectory() as temp:
        stage = Path(temp)
        exported = stage/"cards"
        export(pack, exported, scanner=True)
        sheets = json.loads((exported/"manifest.json").read_bytes())["entries"]
        (stage/"manifest.json").write_text('{"version":1,"assets":[]}', encoding="utf8")
        (stage/MANIFEST).write_text(json.dumps({"version":1,"assets":sheets}), encoding="utf8")
        rows, files = {}, {}
        for row in sheets:
            name = row["path"]
            target = stage/name
            target.parent.mkdir(exist_ok=True, parents=True)
            (exported/target.name).replace(target)
            rows[name], files[name] = row, target.read_bytes()
        # The installed loader checks the reviewed registry and the bytes of all nine sheets.
        banks, _ = build_inner_atlas(stage)
        if banks.keys() != INNER.keys():
            raise ValueError("Incomplete student equipment card sheets")
        for name, data in banks.items():
            purpose, expected, _ = INNER[name]
            if sha256(data).hexdigest() != expected:
                raise ValueError(f"Unreviewed equipment tier bank: {name}")
            rows[name] = dict(path=name, scan_kind="student", purpose=purpose, required=True,
                              bytes=len(data), sha256=expected, source_path=SOURCE)
            files[name] = data
        return rows, files


def synchronize(pack, destination):
    root = Path(destination).resolve(strict=True)
    manifest = root/MANIFEST
    if manifest.resolve(strict=True) != manifest:
        raise ValueError("Linked equipment manifest")
    original = manifest.read_bytes()
    document = json.loads(original)
    assets = document["assets"]
    if document.get("version") != 1 or not isinstance(assets, list):
        raise ValueError("Unsupported equipment manifest")
    registered = {PureWindowsPath(row["path"]): row for row in assets}
    if len(registered) != len(assets):
        raise ValueError("Duplicate equipment registration")
    rows, files = generate(Path(pack))
    managed_purposes = {PURPOSE, *(spec[0] for spec in INNER.values())}
    if any(row.get("purpose") in managed_purposes and row["path"] not in rows for row in assets):
        raise ValueError("Unknown equipment card registration")
    writes, expected, merged = {}, {}, {}
    for name, desired in rows.items():
        file = root/name
        if file.resolve() != file:
            raise ValueError(f"Linked equipment asset: {name}")
        existing = file.read_bytes() if file.exists() else None
        old = registered.get(PureWindowsPath(name))
        if old is not None:
            if (old["path"] != name or old.get("scan_kind") != "student" or old.get("purpose") != desired["purpose"]
                    or old.get("required") is not True or existing is None or len(existing) != old["bytes"]
                    or sha256(existing).hexdigest() != old["sha256"]):
                raise ValueError(f"Equipment asset conflicts with its registration: {name}")
            recognized = (desired["source_path"], desired["sha256"])
            earlier = (OLD_INNER, INNER[name][2]) if name in INNER else recognized
            if (old.get("source_path"), old["sha256"]) not in (recognized, earlier):
                raise ValueError(f"Unreviewed equipment asset: {name}")
        elif existing is not None and existing != files[name]:
            raise ValueError(f"Unregistered equipment file already exists: {name}")
        merged[name] = {**(old or {}), **desired}
        expected[file] = existing
        if existing != files[name]:
            writes[file] = files[name]
    updated = [merged.get(row["path"], row) for row in assets]
    updated.extend(row for name, row in merged.items() if PureWindowsPath(name) not in registered)
    manifest_data = original
    if updated != assets:
        document["assets"] = updated
        manifest_data = (json.dumps(document, ensure_ascii=False, indent=2)+"\n").encode()
    publish(manifest, original, manifest_data, writes, expected_files=expected)
    return dict(card_sheets=len(rows)-len(INNER), tiers=90, written=len(writes), manifest_changed=manifest_data!=original)


if __name__=="__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--asset-pack", required=True, type=Path)
    parser.add_argument("--destination", required=True, type=Path)
    args = parser.parse_args()
    print(json.dumps(synchronize(args.asset_pack, args.destination)))
