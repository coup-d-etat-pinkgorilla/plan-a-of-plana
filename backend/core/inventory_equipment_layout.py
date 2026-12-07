"""Measure equipment card geometry on a collected first page, before reading its icons."""
from contextlib import ExitStack
from dataclasses import dataclass

import numpy as np
from PIL import Image


PATCHES = ((29, 22), (50, 24), (37, 42))
PITCH = 109


def reference_patches(tiles):
    """Keep three interior RGB patches per equipment template for this scan."""
    result = {}
    for identity, tile in tiles.items():
        with tile.convert("RGB") as rgb, rgb.resize((98, 92), Image.Resampling.BILINEAR) as icon:
            pixels = np.asarray(icon)
            result[identity] = tuple(pixels[y-2:y+18, x-2:x+22].copy() for x, y in PATCHES)
    return result


def border_geometry(cards):
    if len(cards) != 25 or any(c.width != 117 or not 90 <= c.height <= 97 for c in cards):
        return None
    ys = np.arange(24, 57)
    brightness = []
    for card in cards:
        with card.convert("RGB") as rgb:
            brightness.append(np.asarray(rgb)[ys].min(axis=2))
    traces = np.median(np.stack(brightness).reshape(5, 5, len(ys), 117), axis=0)
    light = np.clip((traces - 225) / 25, 0, 1)
    if light.max() - light.min() < .5:
        return None
    vertical = float(np.median([c.height for c in cards])) / 96
    col = np.arange(5)[None, :, None, None]
    row = np.arange(len(ys))[None, None, :, None]
    origins = np.arange(-6, 7.01, .25)
    sides = np.array([9.3, 109.4]) - (ys[:, None] / vertical - 40) * .1763
    best = (0., 0., 1., 0.)
    for scale in np.linspace(.95, 1.05, 41):
        x = sides * scale + origins[:, None, None, None] + col * (scale - 1) * PITCH
        inside = (x >= 0) & (x < 116)
        ix = np.clip(np.floor(x).astype(int), 0, 115)
        start = light[col, row, ix]
        values = start + (light[col, row, ix + 1] - start) * (x - ix)
        support = (values * inside).sum(axis=2) / np.maximum(1, inside.sum(axis=2))
        scores = support.mean(axis=(1, 2))
        i = int(np.argmax(scores))
        if scores[i] > best[0]:
            best = (scores[i], origins[i], scale, support[i].min())
    score, origin, scale, weakest = best
    # Restrict the correction to a measured compressed grid with two visible
    # borders per column. The normal pitch and out-of-range layouts fall through.
    if score < .55 or weakest < .30 or not .95 < scale < .99 or origin in (origins[0], origins[-1]):
        return None
    return float(origin), float(scale), vertical


def anchor_translation(card, patches, column, geometry):
    origin, scale, vertical = geometry
    shifts = []
    with card.convert("RGB") as rgb:
        pixels = np.asarray(rgb).astype(float)
    for (x, y), patch in zip(PATCHES, patches):
        base_x = (PITCH * column + x + 11.5) * (scale - 1)
        base_y = (y + 9.5) * (vertical - 1)
        reference = patch.astype(float)
        reference -= reference.mean(axis=(0, 1))
        norm = np.linalg.norm(reference)
        if norm < 1:
            continue
        best = (0., 0, 0)
        for dy in range(round(base_y)-4, round(base_y)+5):
            for dx in range(round(origin+base_x)-4, round(origin+base_x)+5):
                window = pixels[y+dy:y+dy+20, x+dx:x+dx+24]
                centered = window - window.mean(axis=(0, 1))
                score = np.sum(reference * centered) / max(1., norm * np.linalg.norm(centered))
                if score > best[0]:
                    best = (score, dx, dy)
        if best[0] >= .80:
            shifts.append((best[1] - base_x, best[2] - base_y))
    if len(shifts) >= 2 and np.ptp(shifts, axis=0).max() <= 2:
        return np.median(shifts, axis=0)
    return None


@dataclass(frozen=True)
class EquipmentLayout:
    x: float
    y: float
    horizontal: float
    vertical: float

    @classmethod
    def from_page(cls, scan, image, check_cancel):
        refs = scan.equipment_patches
        if (not refs or scan.source_kind != "equipment" or scan.source_size != (1280, 720)
                or not scan.allow_synth or scan.allowed_ids != refs.keys()
                or getattr(scan.prepared, "profile_id", None) != "equipment"
                or scan.bank.equipment_colour is None
                or set(scan.bank.equipment_colour.ids) != scan.allowed_ids
                or any(scan.bank.entries[k].tier != "synth" for k in refs)
                or any(image.origins.get(i, (None,))[0] != 0 for i in range(25))):
            return None
        with ExitStack() as stack:
            check_cancel()
            cards = [stack.enter_context(image.crop(i)) for i in range(25)]
            geometry = border_geometry(cards)
            if geometry is None:
                return None
            positions = {}
            columns = set()
            for i, card in enumerate(cards):
                check_cancel()
                raw = scan.bank.match(card, scan.allowed_ids)
                if not raw.confident or raw.identity in positions:
                    continue
                shift = anchor_translation(card, refs[raw.identity], i % 5, geometry)
                if shift is not None:
                    positions[raw.identity] = shift
                    columns.add(i % 5)
        if len(positions) < 3 or len(columns) < 2:
            return None
        shifts = list(positions.values())
        x, y = np.median(shifts, axis=0)
        if np.ptp(shifts, axis=0).max() > 2 or abs(x - geometry[0]) > 2 or abs(y) > 3:
            return None
        return cls(float(x), float(y), geometry[1], geometry[2])

    def qualify(self, crop, column, scan, candidates, raw):
        if raw.confident:
            return raw
        winners = []
        same = None
        for dx, dy in ((0, 0), (-1, 0), (1, 0), (0, -1), (0, 1)):
            left = self.x + PITCH * (self.horizontal - 1) * column + dx
            affine = (self.horizontal, 0, left, 0, self.vertical, self.y + dy)
            with crop.transform((117, 96), Image.Transform.AFFINE, affine,
                                Image.Resampling.BILINEAR) as moved:
                guess = scan.bank.match(moved, scan.allowed_ids)
            if (guess.identity not in candidates or not guess.colour_confirmed
                    or same is not None and same != guess.identity):
                return raw
            same = guess.identity
            if guess.confident:
                winners.append(guess)
        return min(winners, key=lambda m: m.score) if len(winners) >= 2 else raw
