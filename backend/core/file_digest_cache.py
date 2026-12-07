"""R-100: reuse a file's digest while nothing shows that its bytes changed.

`assets.prepare.status`, `scanner.recognition.status` and the empty target list each checked every
bundled recognition template (about 3,700 files), every prepared icon, sprite and font, and hashed the
game catalog, on every call. One discovery worker runs them in turn, so one settings-page burst read
every byte three times (CM 2026-12-04 00:50; measured with the CPU capped to 40 % of one core, the three
answers came at 5.2, 9.9 and 14.1 s).

Two ways to see that a file is unchanged without reading it:
- `sha256_file(path)` for a few single files (the game catalog, the metadata catalog, rarity tables):
  the file's own stat - volume, file id, size, modification time.
- `Listing` for the many files of one check: one directory listing per folder gives each file's size,
  modification and creation times and attributes without opening it, and each folder's own id and
  attributes are read once. Opening is what thousands of small files cost, so a stat per file costs
  about as much as reading it (measured: the first status call took twice as long).

A digest is only remembered for a file last written (and created) more than a few seconds before it was
looked at, so a write inside one timestamp tick is still read. Every first check in a process reads every
byte, and any change the stat or the listing shows reads the file again.
"""
from __future__ import annotations

import hashlib
import os
import stat as stat_module
from threading import Lock
import time

RECENT_NS = 3_000_000_000  # FAT keeps 2 s modification times; NTFS ticks can be ~16 ms.
LIMIT = 65_536
_REPARSE = getattr(stat_module, 'FILE_ATTRIBUTE_REPARSE_POINT', 0x400)

_lock = Lock()
_known: dict[str, tuple[tuple[int, int, int, int], int, str]] = {}
_listed: dict[tuple[str, str], tuple[tuple, object]] = {}


def _signature(stat) -> tuple[int, int, int, int]:
    return stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns


def sha256_file(path) -> tuple[int, str]:
    """(bytes read, hex SHA-256) of one file; raises OSError as opening it would."""
    raw = os.fspath(path)
    key = os.path.normcase(os.path.abspath(raw))
    before = os.stat(raw)
    signature = _signature(before)
    with _lock:
        known = _known.get(key)
    if known is not None and known[0] == signature:
        return known[1], known[2]
    started = time.time_ns()
    value, size = hashlib.sha256(), 0
    with open(raw, 'rb') as handle:
        for block in iter(lambda: handle.read(1 << 20), b''):
            value.update(block)
            size += len(block)
    digest = value.hexdigest()
    if (size == before.st_size and before.st_mtime_ns < started - RECENT_NS
            and _signature(os.stat(raw)) == signature):
        with _lock:
            if len(_known) >= LIMIT:
                _known.clear()
            _known[key] = (signature, size, digest)
    return size, digest


def _parts(relative):
    """Plain manifest path parts, or None for anything a listing must not vouch for."""
    if not isinstance(relative, str) or not relative or '\\' in relative or ':' in relative or '\0' in relative:
        return None
    parts = relative.split('/')
    if relative.startswith('/') or any(part in ('', '.', '..') for part in parts):
        return None
    return tuple(parts)


class Listing:
    """The listed state of the files of one check under `root`; never opens a file.

    `known(relative)` is the value remembered for a file whose listing is unchanged since then, or None.
    `remember(relative, value)` keeps `value` for the listing taken here - call it only with what was
    computed from the file's bytes after this listing was taken. Folders that cannot be listed, links,
    junctions and unusual paths are never vouched for.
    """

    def __init__(self, root, relatives):
        self.started = time.time_ns()
        self._root = os.path.abspath(os.fspath(root))
        self._space = os.path.normcase(self._root)
        self._folders = {}
        self._files = {}
        wanted = {}
        for relative in relatives:
            parts = _parts(relative)
            if parts is not None:
                wanted.setdefault(parts[:-1], set()).add(os.path.normcase(parts[-1]))
        for folder, names in wanted.items():
            identity = self._folder(folder)
            if identity is None:
                continue
            try:
                with os.scandir(os.path.join(self._root, *folder)) as entries:
                    for entry in entries:
                        name = os.path.normcase(entry.name)
                        if name not in names:
                            continue
                        info = entry.stat(follow_symlinks=False)
                        attributes = getattr(info, 'st_file_attributes', 0)
                        if attributes & _REPARSE or entry.is_symlink() or not stat_module.S_ISREG(info.st_mode):
                            continue
                        self._files[folder + (name,)] = (identity, info.st_size, info.st_mtime_ns,
                                                         info.st_ctime_ns, attributes)
            except OSError:
                continue

    def _folder(self, folder):
        if folder in self._folders:
            return self._folders[folder]
        parent = () if not folder else self._folder(folder[:-1])
        identity = None
        if parent is not None:
            try:
                info = os.lstat(os.path.join(self._root, *folder))
            except OSError:
                info = None
            if (info is not None and stat_module.S_ISDIR(info.st_mode)
                    and not getattr(info, 'st_file_attributes', 0) & _REPARSE):
                identity = (parent, info.st_dev, info.st_ino, getattr(info, 'st_file_attributes', 0))
        self._folders[folder] = identity
        return identity

    def _signature(self, relative):
        parts = _parts(relative)
        if parts is None:
            return None, None
        listed = self._files.get(parts[:-1] + (os.path.normcase(parts[-1]),))
        return (self._space, os.path.normcase('/'.join(parts))), listed

    def known(self, relative):
        key, signature = self._signature(relative)
        if signature is None:
            return None
        with _lock:
            remembered = _listed.get(key)
        return remembered[1] if remembered is not None and remembered[0] == signature else None

    def remember(self, relative, value):
        key, signature = self._signature(relative)
        if signature is None or max(signature[2], signature[3]) >= self.started - RECENT_NS:
            return
        with _lock:
            if len(_listed) >= LIMIT:
                _listed.clear()
            _listed[key] = (signature, value)


def clear() -> None:
    with _lock:
        _known.clear()
        _listed.clear()
