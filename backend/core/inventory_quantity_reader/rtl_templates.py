"""Pinned generated count glyphs; no client code, captures, or debug dependency."""
from hashlib import sha256
from io import BytesIO
from threading import Lock
import json
from pathlib import Path

import numpy as np

FONT_SHA256 = 'f490194d9bf161f70076d01c9fb0a24d0019a324102de46c5fef579188ee96e6'
ASSETS = Path(__file__).resolve().parents[2] / 'assets/recognition/spec'
META = json.loads((ASSETS / 'inventory-quantity-rtl-v1.json').read_text(encoding='utf-8'))

BANK = {}
_LOCK = Lock()
_DIGEST = 'ad4f8b7d6c1566d72971877c37f3d2bb957dfa7693c3d37cafe37d096af81ef1'
_KEYS = {c + suffix for c in 'x0123456789K' for suffix in ('_t', '_a')}


def _verified(values):
    if set(values) != _KEYS:
        raise ValueError('incomplete RTL glyph bank')
    digest = sha256()
    for key in sorted(values):
        v = values[key]
        if v.dtype != np.dtype('<f4') or v.ndim != 2 or not 0 < v.size <= 4096:
            raise ValueError('invalid RTL glyph shape')
        digest.update(key.encode('ascii'))
        digest.update(np.asarray(v.shape,dtype='<u4').tobytes())
        digest.update(v.tobytes(order='C'))
    if digest.hexdigest() != _DIGEST:
        raise ValueError('unexpected RTL glyph pixels')
    for v in values.values():
        v.setflags(write=False)
    return values


if META['version'] != 1 or META['font_sha256'] != FONT_SHA256:
    raise ValueError('invalid RTL spec')
_development_bank = ASSETS / 'inventory-quantity-rtl-v1.npz'
if _development_bank.is_file():
    _raw = _development_bank.read_bytes()
    if sha256(_raw).hexdigest() != META['array_sha256']:
        raise ValueError('invalid RTL glyph archive')
    with np.load(BytesIO(_raw), allow_pickle=False) as archive:
        BANK.update(_verified({key:archive[key] for key in archive.files}))
    del _raw


def ensure_bank(font_path):
    """Populate once, before the layout module prepares its matcher views."""
    with _LOCK:
        if not BANK:
            from .rtl_generate import generate
            BANK.update(_verified(generate(Path(font_path).read_bytes(), META)))
