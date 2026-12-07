"""Publish developer-generated recognition files before committing their manifest."""

from pathlib import Path
from tempfile import TemporaryDirectory

from tools.metadata_manager_write_store import target_lock


def _read(path: Path) -> bytes | None:
    return path.read_bytes() if path.exists() else None


def _replace(path: Path, content: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=path.parent) as temporary:
        pending = Path(temporary) / "new"
        pending.write_bytes(content)
        pending.replace(path)


def _write(path: Path, data: bytes | None) -> None:
    if data is None:
        path.unlink()
    else:
        _replace(path, data)


def publish(
    manifest: Path,
    original: bytes | None,
    updated: bytes,
    writes: dict[Path, bytes | None],
    *,
    expected_files: dict[Path, bytes | None] | None = None,
) -> None:
    manifest.parent.mkdir(parents=True, exist_ok=True)
    with target_lock(manifest.resolve(), manifest.parent):
        if _read(manifest) != original:
            raise RuntimeError("Recognition manifest changed during synchronization")
        for path, expected in (expected_files or {}).items():
            if _read(path) != expected:
                raise RuntimeError(
                    f"Recognition asset changed during synchronization: {path.name}"
                )
        undo = {}
        try:
            for path, data in writes.items():
                before = _read(path)
                if before != data:
                    _write(path, data)
                    undo[path] = before
            if _read(manifest) != original:
                raise RuntimeError(
                    "Recognition manifest changed during synchronization"
                )
            if updated != original:
                _replace(manifest, updated)
        except BaseException:
            for path, before in reversed(undo.items()):
                if _read(path) == writes[path]:
                    _write(path, before)
            raise
