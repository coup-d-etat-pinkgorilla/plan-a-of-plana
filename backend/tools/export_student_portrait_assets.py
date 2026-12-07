"""Build a new release recognition catalog from a reviewed static student pack."""

import argparse
import json
import shutil
import sys
from hashlib import file_digest, sha256
from pathlib import Path, PurePosixPath, PureWindowsPath
from tempfile import TemporaryDirectory

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from core.recognition_assets import RecognitionAssetCatalog
from core.runtime_paths import resolve_metadata_catalog_path
from core.student_portrait_pack import (
    MAX_IMAGE_BYTES,
    SIZE,
    _plain,
    _read,
    allowed_identities,
    installed_catalog_pin,
    load_pack,
)

DIRECTORY = "templates/generated/student_static/v1"
INDEX = "student-static-pack-index"


def _member(path):
    if not isinstance(path, str) or not path:
        raise ValueError("Missing recognition asset path")
    posix = PurePosixPath(path)
    if (
        posix.is_absolute()
        or posix.as_posix() != path
        or any(
            part in ("", ".", "..")
            or part.endswith((" ", "."))
            or PureWindowsPath(part).is_reserved()
            for part in path.split("/")
        )
        or any(ch in '\\:<>"|?*' or ord(ch) < 32 for ch in path)
    ):
        raise ValueError("Invalid recognition asset path")
    return path


def _is_portrait(row):
    return row["scan_kind"] == "student" and row["purpose"] in (
        "student-template",
        INDEX,
    )


def _render_rows(source, dest, *, catalog_sha256, metadata_sha256, include_1600x900):
    images, receipt = load_pack(
        source, catalog_sha256=catalog_sha256, metadata_sha256=metadata_sha256
    )
    try:
        if images.keys() != allowed_identities().keys():
            raise ValueError("Incomplete student or costume coverage")
    finally:
        for image in images.values():
            image.close()
    original = _read(source / "manifest.json", 2 * 1024 * 1024)
    if sha256(original).hexdigest() != receipt["manifest_sha256"]:
        raise ValueError("Portrait pack changed during export")
    index = json.loads(original)
    sizes = [SIZE, (485, 397), (647, 530)]
    if include_1600x900:
        sizes.insert(1, (404, 331))
    index.update(version=3 if include_1600x900 else 2, accepted_sizes=sizes)
    rows = []

    def add(name, data, purpose, identity=None):
        path = f"{DIRECTORY}/{_member(name)}"
        output = dest / path
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_bytes(data)
        row = {
            "path": path,
            "scan_kind": "student",
            "purpose": purpose,
            "required": True,
            "bytes": len(data),
            "sha256": sha256(data).hexdigest(),
            "source_path": "generated:" + index["recipe"],
        }
        if identity is not None:
            row["student_id"] = identity
        rows.append(row)

    for entry in index["entries"]:
        data = _read(source / entry["path"], MAX_IMAGE_BYTES)
        if len(data) != entry["bytes"] or sha256(data).hexdigest() != entry["sha256"]:
            raise ValueError("Portrait pixels changed during export")
        add(entry["path"], data, "student-template", entry["identity"])
    raw = (
        json.dumps(index, ensure_ascii=False, sort_keys=True, indent=2) + "\n"
    ).encode()
    add("manifest.json", raw, INDEX)
    add("manifest.sha256", (sha256(raw).hexdigest() + "\n").encode("ascii"), INDEX)
    return rows


def replace_portrait_rows(manifest, rows):
    result = []
    inserted = False
    for row in manifest["assets"]:
        if _is_portrait(row):
            if not inserted:
                result.extend(rows)
                inserted = True
        else:
            result.append(row)
    if not inserted:
        result.extend(rows)
    return {**manifest, "assets": result}


def _snapshot(base):
    manifests = {}
    for name in ("manifest.json", *RecognitionAssetCatalog.AUXILIARY_MANIFESTS):
        path = _plain(base / name)
        if name == "manifest.json" or path.exists():
            manifests[name] = path.read_bytes()
    return manifests


def _has_900p_index(base, primary):
    indexes = [
        r
        for r in primary["assets"]
        if r.get("scan_kind") == "student"
        and r.get("purpose") == INDEX
        and r.get("path") == f"{DIRECTORY}/manifest.json"
    ]
    if not indexes:
        return False
    if len(indexes) != 1:
        raise ValueError("Duplicate student portrait index")
    row = indexes[0]
    raw = _read(base / row["path"], 2 * 1024 * 1024)
    if (len(raw), sha256(raw).hexdigest()) != (row["bytes"], row["sha256"]):
        raise ValueError(
            "Cannot determine supported sizes from a damaged portrait index"
        )
    version = json.loads(raw)["version"]
    if type(version) is not int or version not in (2, 3):
        raise ValueError("Unsupported embedded portrait version")
    return version == 3


def _check_metadata_pin(expected):
    with resolve_metadata_catalog_path().open("rb") as stream:
        if file_digest(stream, "sha256").hexdigest() != expected:
            raise ValueError("Selected student metadata differs from the portrait pack")


def build_catalog(
    source, base, output, *, catalog_sha256, metadata_sha256, include_1600x900=False
):
    """Publish a complete fresh v1 directory. The source catalogs are read-only."""
    source, base, output = map(_plain, (source, base, output))
    if output.exists() or any(
        output.is_relative_to(p) or p.is_relative_to(output) for p in (base, source)
    ):
        raise ValueError("Choose a fresh output directory outside both sources")
    _check_metadata_pin(metadata_sha256)
    original = _snapshot(base)
    include_1600x900 = (
        _has_900p_index(base, json.loads(original["manifest.json"])) or include_1600x900
    )
    output.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=output.parent) as temp:
        stage = Path(temp) / "v1"
        rows = _render_rows(
            source,
            stage,
            catalog_sha256=catalog_sha256,
            metadata_sha256=metadata_sha256,
            include_1600x900=include_1600x900,
        )
        reserved = {"manifest.json", *RecognitionAssetCatalog.AUXILIARY_MANIFESTS}
        seen = set(reserved)
        generated = {r["path"] for r in rows}
        copied = 0
        for name, raw in original.items():
            manifest = json.loads(raw)
            if manifest.get("version") != 1 or not isinstance(
                manifest.get("assets"), list
            ):
                raise ValueError("Unsupported recognition manifest")
            if name == "manifest.json":
                updated = replace_portrait_rows(manifest, rows)
                if manifest != updated:
                    raw = (
                        json.dumps(updated, ensure_ascii=False, indent=2) + "\n"
                    ).encode()
                manifest = updated
            elif any(_is_portrait(r) for r in manifest["assets"]):
                raise ValueError("Portrait registered in multiple manifests")
            for row in manifest["assets"]:
                path = _member(row["path"])
                if path.casefold() in seen:
                    raise ValueError("Duplicate recognition asset path")
                seen.add(path.casefold())
                if path in generated and _is_portrait(row):
                    continue
                if path.casefold().startswith(DIRECTORY.casefold() + "/"):
                    raise ValueError(
                        "Unexpected asset inside generated portrait directory"
                    )
                src = _plain(base / path)
                if not src.exists() and row.get("required") is False:
                    continue
                dest = stage / path
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(src, dest)
                with dest.open("rb") as stream:
                    if (
                        dest.stat().st_size != row["bytes"]
                        or file_digest(stream, "sha256").hexdigest() != row["sha256"]
                    ):
                        raise ValueError(
                            f"Recognition asset differs from registration: {path}"
                        )
                copied += 1
            (stage / name).write_bytes(raw)
        if _snapshot(base) != original:
            raise ValueError("Recognition manifests changed during export")
        _check_metadata_pin(metadata_sha256)
        stage.rename(output)
    return {
        "portraits": len(rows) - 2,
        "index_files": 2,
        "other_files": copied,
        "manifests": len(original),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--source", required=True, type=Path, help="Reviewed static pack directory"
    )
    parser.add_argument(
        "--base",
        required=True,
        type=Path,
        help="Input release recognition/v1 directory",
    )
    parser.add_argument(
        "--output",
        required=True,
        type=Path,
        help="New release recognition/v1 directory",
    )
    parser.add_argument("--include-1600x900", action="store_true")
    args = parser.parse_args()
    print(
        json.dumps(
            build_catalog(
                args.source,
                args.base,
                args.output,
                catalog_sha256=installed_catalog_pin(),
                metadata_sha256=sha256(
                    resolve_metadata_catalog_path().read_bytes()
                ).hexdigest(),
                include_1600x900=args.include_1600x900,
            )
        )
    )
