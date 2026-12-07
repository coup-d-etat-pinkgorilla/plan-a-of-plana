"""Prepare student and weapon level numerals and bound their original reader decisions."""
from hashlib import sha256
from itertools import product
from typing import NamedTuple

from core.bond_mask_evidence import MaskBank, possible
from core.native_bond_drawing import single
from core.native_level_data import CATALOG, LAYOUTS, REGISTERED
from core.native_sampled_digits import FONT_PINS
from core.scanner_session import ScannerError

ALTERNATES = frozenset(r[3] for r in CATALOG.values() if r[3] != r[2])


def registered(row):
    rec = CATALOG.get(row.get('path'))
    return bool(rec and rec[2] in LAYOUTS and row.get('scan_kind') == 'student'
                and (row.get('purpose'), row.get('digit'), row.get('sha256')) == rec[:3])


def accepts(original, actual):
    if not registered(original):
        return False
    rec = CATALOG[original['path']]
    return actual == dict(original, sha256=rec[3], bytes=rec[4])


def render(rows, read_font, checkpoint):
    fonts = {}
    files = {}
    for row in rows:
        if not registered(row):
            continue
        checkpoint()
        rec = CATALOG[row['path']]
        layout = LAYOUTS[rec[2]]
        name = layout[0]
        if name not in fonts:
            raw = read_font(name)
            fonts[name] = raw if raw and sha256(raw).hexdigest() == FONT_PINS[name] else None
        if fonts[name] is not None:
            data = single(layout, fonts)
            if len(data) == rec[4] and sha256(data).hexdigest() == rec[3]:
                files[row['path']] = data
    return files


def checked(purpose, rows):
    if not any(a.sha256 in ALTERNATES or digest in ALTERNATES for a, digest, _ in rows):
        return None
    paths = {path for path, rec in CATALOG.items() if rec[0] == purpose}
    if len(rows) != len(paths) or {a.path for a, _, _ in rows} != paths:
        raise ScannerError('asset_manifest_invalid', 'incomplete level numeral competition')
    samples = []
    for asset, digest, glyph in rows:
        _, label, original, generated, length, counts = CATALOG[asset.path]
        if (asset.sha256 != digest or digest not in (original, generated) or glyph is None
                or label != asset.identity or (digest != original and asset.bytes != length)):
            raise ScannerError('asset_manifest_invalid', 'incorrect level numeral registration')
        samples.append((label, glyph, counts if digest != original else None))
    return MaskBank(samples, REGISTERED[purpose])


class Decision(NamedTuple):
    value: int | None
    score: float
    margin: float
    candidates: set[int]


def decide(bank, cells, maximum, score_floor, margin_floor):
    """Only confirm if all feasible original glyph rankings pass both original cutoffs."""
    if not cells or any(cell is None for cell in cells):
        return Decision(None, 0., 0., set())
    options = [possible(bank.ranges(cell)) for cell in cells]
    candidates = set()
    certain = True
    low, gap = 1., 1.
    for labels in product(*options):
        text = ''.join(choice.label for choice in labels)
        value = int(text)
        certain &= not text.startswith('0')
        valid = 1 <= value <= maximum
        if valid and all(c.high >= score_floor and c.gap_high >= margin_floor for c in labels):
            candidates.add(value)
        certain &= valid
        low = min(low, *(c.low for c in labels))
        gap = min(gap, *(c.gap_low for c in labels))
    value = next(iter(candidates)) if certain and len(candidates) == 1 and low >= score_floor and gap >= margin_floor else None
    return Decision(value, low, gap, candidates)
