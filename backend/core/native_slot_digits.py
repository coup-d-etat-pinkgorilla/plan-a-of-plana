"""Pinned first-run references for the legacy inventory count reader."""
from hashlib import sha256

import numpy as np
from core.native_sampled_digits import FONT_PINS
from core.native_slot_data import EXACT, RECIPES
from core.scanner_session import ScannerError
from core.slot_count_bounds import SlotBounds
from core.slot_font_geometry import CELL, png, regions


PURPOSE = 'inventory-count-template'
FONT = 'GyeonggiTitle-Medium'
ALTERNATES = frozenset(row['local'] for row in RECIPES.values())


def registered(row):
    digit = row.get('digit')
    return (digit in RECIPES and row.get('purpose') == PURPOSE and row.get('scan_kind') == 'inventory'
            and row.get('path') == f'templates/inventory_count/{digit}.png'
            and row.get('sha256') == RECIPES[digit]['original'])


def accepts(original, actual):
    if not registered(original):
        return False
    rec = RECIPES[original['digit']]
    return actual == dict(original, sha256=rec['local'], bytes=rec['size'])


def render(rows, read_font, checkpoint):
    targets = [r for r in rows if registered(r)]
    if not targets:
        return {}
    raw = read_font(FONT)
    if not raw or sha256(raw).hexdigest() != FONT_PINS[FONT]:
        return {}
    files = {}
    for row in targets:
        checkpoint()
        digit = row['digit']
        rec = RECIPES[digit]
        data = png(raw, digit, rec['layout'])
        if len(data) != rec['size'] or sha256(data).hexdigest() != rec['local']:
            return {}
        files[row['path']] = data
    return files


def checked(samples):
    if not any(asset.sha256 in ALTERNATES or digest in ALTERNATES for asset, digest, _ in samples):
        return None
    if len(samples) != 10 or {a.identity for a, _, _ in samples} != set(RECIPES):
        raise ScannerError('asset_manifest_invalid', 'incomplete slot numeral competition')
    bank = []
    for asset, digest, im in samples:
        rec = RECIPES[asset.identity]
        if (asset.path != f'templates/inventory_count/{asset.identity}.png' or asset.sha256 != digest
                or digest not in (rec['local'], rec['original']) or im.size != CELL
                or (digest == rec['local'] and asset.bytes != rec['size'])):
            raise ScannerError('asset_manifest_invalid', 'incorrect slot numeral pin')
        counts = rec['counts'] if digest == rec['local'] else np.bincount(
            regions(im)[np.asarray(im) >= 127], minlength=48)
        bank.append((asset.identity, im, counts))
    return SlotBounds(bank, EXACT)
