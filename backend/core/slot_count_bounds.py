"""Bound the original slot-count IoU after nearest-neighbour resizing."""
from functools import lru_cache
from hashlib import sha256

import numpy as np
from PIL import Image
from core.slot_font_geometry import CELL, regions


@lru_cache(maxsize=48)
def source_pixels(size):
    ids = np.arange(CELL[0] * CELL[1], dtype=np.int32).reshape(CELL[::-1])
    with Image.fromarray(ids) as cell, cell.resize(size, Image.Resampling.NEAREST) as resized:
        mapping = np.asarray(resized).ravel().copy()
    return mapping, np.bincount(mapping, minlength=ids.size)


class SlotBounds:
    def __init__(self, samples, exact):
        self.exact = exact
        self.groups = {}
        for label, mask, counts in samples:
            bins = regions(mask).ravel()
            groups = []
            for group, count in enumerate(counts):
                indices = np.flatnonzero(bins == group)
                if not 0 <= count <= len(indices):
                    raise ValueError('slot digit area exceeds its region')
                if count:
                    groups.append((indices, count))
            self.groups[label] = groups

    def rank(self, crop, threshold, margin):
        registry = self.exact.get(crop.size, {})
        raw = crop.tobytes()
        known = registry.get(sha256(raw).hexdigest())
        if known is not None:
            return known[:3]
        query = np.asarray(crop).ravel() >= 127
        total = int(query.sum())
        if registry:
            # A one-pixel discrepancy identifies its own offset by parity.
            # Verify the entire repaired glyph before applying the Jaccard bound.
            parity = int(np.bitwise_xor.reduce(np.flatnonzero(query), initial=0))
            for pin, (digit, score, gap, ink_count, ref_parity) in registry.items():
                if score != 1 or abs(total - ink_count) != 1:
                    continue
                offset = parity ^ ref_parity
                if offset >= len(raw) or bool(query[offset]) != (total > ink_count):
                    continue
                neighbor = bytearray(raw)
                neighbor[offset] ^= 255
                if sha256(neighbor).hexdigest() != pin:
                    continue
                # d = 1-IoU is a metric. No competitor can improve by more
                # than this distance between the two queries.
                distance = 1 / max(total, ink_count)
                similarity = min(total, ink_count) / max(total, ink_count)
                lower_gap = max(0., float(np.nextafter(gap - 2 * distance, -np.inf)))
                if similarity >= threshold and lower_gap > 0 and lower_gap >= margin:
                    return digit, similarity, lower_gap
        mapping, areas = source_pixels(crop.size)
        hits = np.bincount(mapping[query], minlength=areas.size)
        blanks = areas - hits
        scores = []
        for label, groups in self.groups.items():
            low_hit = high_hit = low_extra = high_extra = 0
            for indices, n in groups:
                a, b = np.sort(hits[indices]), np.sort(blanks[indices])
                low_hit += int(a[:n].sum())
                high_hit += int(a[-n:].sum())
                low_extra += int(b[:n].sum())
                high_extra += int(b[-n:].sum())
            scores.append((label, low_hit / max(1, total + high_extra), high_hit / max(1, total + low_extra)))
        label, lower, _ = max(scores, key=lambda item: item[1])
        separation = max(0., lower - max(hi for other, _, hi in scores if label != other))
        certain = lower >= threshold and separation >= margin and all(
            lower > hi for other, _, hi in scores if label != other)
        return (label if certain else None), lower, separation
