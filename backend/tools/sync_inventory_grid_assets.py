"""Refresh the 497 registered inventory list icons in an existing recognition directory.

From the backend directory, run python -m tools.sync_inventory_grid_assets --help.
"""
from argparse import ArgumentParser
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path, PureWindowsPath
from tempfile import TemporaryDirectory

from PIL import Image
from tools.recognition_asset_publication import publish


APPROVED_LIST = "1e2a81a335d1678b6a9fa30d3e00a37b2de01985d100d157efbc7a02360c8e94"


def checked_file(root, relative):
    path = root / relative
    if path.resolve(strict=True) != path or not path.is_file():
        raise ValueError(f"expected a regular file under the selected directory: {relative}")
    return path


def pixels(raw):
    with Image.open(BytesIO(raw)) as image:
        if image.format != "PNG" or image.size != (304, 240):
            raise ValueError("unexpected inventory icon format or size")
        with image.convert("RGBA") as rgba:
            return rgba.tobytes()


def synchronize(rendered, destination):
    rendered, destination = rendered.resolve(strict=True), destination.resolve(strict=True)
    listing = checked_file(rendered, "rows.json").read_bytes()
    if sha256(listing).hexdigest() != APPROVED_LIST:
        raise ValueError("unreviewed inventory icon listing")
    generated = json.loads(listing)
    approved = {row["item_id"]: row for row in generated}
    manifest = checked_file(destination, "manifest.json")
    original = manifest.read_bytes()
    document = json.loads(original)
    if document.get("version") != 1:
        raise ValueError("unsupported recognition manifest")
    entries = document["assets"]
    paths = {PureWindowsPath(row["path"]) for row in entries}
    if len(paths) != len(entries):
        raise ValueError("duplicate registration path")
    rows = [row for row in entries if row.get("purpose") == "inventory-template"
            and row.get("item_id") in approved]
    if [row["item_id"] for row in rows] != list(approved):
        raise ValueError("managed inventory rows missing, duplicated or reordered")

    expected, writes = {}, {}
    changed_rows = 0
    for row in rows:
        key = row["item_id"]
        new = approved[key]
        rel = row["path"]
        if (rel != new["path"] or row.get("scan_kind") != "inventory"
                or row.get("required") is not True or row.get("category") != rel.split("/")[2]):
            raise ValueError(f"unexpected inventory registration for {key}")
        sources = (new["source_path"], f"../v6/templates/icons/{row['category']}/{key}.png")
        if row.get("source_path") not in sources:
            raise ValueError(f"unreviewed source for {key}")
        incoming = checked_file(rendered, rel).read_bytes()
        if len(incoming) != new["bytes"] or sha256(incoming).hexdigest() != new["sha256"]:
            raise ValueError(f"generated icon changed: {key}")
        target = checked_file(destination, rel)
        current = target.read_bytes()
        if len(current) != row["bytes"] or sha256(current).hexdigest() != row["sha256"]:
            raise ValueError(f"installed icon differs from registration: {key}")
        expected[target] = current
        if current != incoming:
            if pixels(current) != pixels(incoming):
                raise ValueError(f"installed icon pixels differ: {key}")
            writes[target] = incoming
        fields = {field: new[field] for field in ("bytes", "sha256", "source_path")}
        if any(row[k] != value for k, value in fields.items()):
            row.update(fields)
            changed_rows += 1
    updated = original
    if changed_rows:
        updated = (json.dumps(document, indent=2, ensure_ascii=False) + "\n").encode()
    publish(manifest, original, updated, writes, expected_files=expected)
    return {"verified": len(rows), "updated_files": len(writes), "updated_rows": changed_rows}


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--destination", type=Path, required=True, help="existing recognition v1 directory")
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--rendered", type=Path, help="approved export containing rows.json")
    source.add_argument("--kr-pack", type=Path, help="Korean asset pack with item icons")
    parser.add_argument("--jp-assets", type=Path, help="Japanese StreamingAssets directory")
    args = parser.parse_args()
    if bool(args.kr_pack) != bool(args.jp_assets):
        parser.error("--kr-pack and --jp-assets must be supplied together")
    if args.rendered:
        result = synchronize(args.rendered, args.destination)
    else:
        from tools.inventory_grid_art.export import publish as render
        with TemporaryDirectory() as temp:
            rendered = Path(temp) / "generated"
            render(args.kr_pack, args.jp_assets, rendered)
            result = synchronize(rendered, args.destination)
    print(json.dumps(result))


if __name__ == "__main__":
    main()
