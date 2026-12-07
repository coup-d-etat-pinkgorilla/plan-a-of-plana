"""Reduced equipment-photo evidence without discarding between-channel colour.

These scores never replace the established identity confidence gate. Two fixed
photo regions must independently select the same item from the full synthetic
equipment bank; the existing matcher must still confirm that item. In particular
catalog order cannot manufacture a colour match by removing its competitors.
"""
from dataclasses import dataclass

import numpy as np
from PIL import Image


PHOTO_REGIONS = ((.20, .12, .80, .66), (.26, .18, .76, .62))
PHOTO_SIZE = (48, 48)
METHOD = 'equipment_photo_joint_rgb_v1'


def colour_vectors(image):
    """One mean for all RGB values preserves hue offsets erased by per-band NCC."""
    result = []
    with image.convert('RGB') as rgb:
        for roi in PHOTO_REGIONS:
            box = tuple(int(v * n) for v, n in zip(roi, rgb.size * 2))
            with rgb.crop(box) as crop, crop.resize(PHOTO_SIZE, Image.Resampling.BILINEAR) as small:
                pixels = np.asarray(small, dtype=np.float64)
                # Constant coloured rectangles are not an icon, even though their
                # channels differ. Require spatial texture before joint centering.
                textured = bool(np.any(np.ptp(pixels, axis=(0, 1)) > 0))
                vector = pixels.reshape(-1).copy()
            vector -= vector.mean()
            norm = np.linalg.norm(vector)
            result.append(vector / norm if textured and norm > 0 else np.zeros_like(vector))
    return np.stack(result)


@dataclass(frozen=True)
class ColourEvidence:
    identity: str | None
    winners: tuple[str | None, ...]
    margins: tuple[float, ...]


class EquipmentColourBank:
    def __init__(self, tiles):
        self.ids = tuple(sorted(tiles))
        self.matrix = (np.stack([colour_vectors(tiles[key]) for key in self.ids])
                       if self.ids else None)

    def match(self, window):
        # At least two distinct alternatives are required; an incomplete bank
        # cannot claim colour discrimination merely because one item remains.
        if len(self.ids) < 2:
            return ColourEvidence(None, (None, None), (0.0, 0.0))
        query = colour_vectors(window)
        scores = np.einsum('irp,rp->ri', self.matrix, query, optimize=False)
        winners, margins = [], []
        for region, values in enumerate(scores):
            order = np.argsort(-values, kind='stable')
            best, runner = int(order[0]), int(order[1])
            gap = float(values[best] - values[runner])
            valid = np.any(query[region]) and np.isfinite(values).all() and gap > 1e-12
            winners.append(self.ids[best] if valid else None)
            margins.append(gap)
        identity = winners[0] if winners[0] is not None and winners[0] == winners[1] else None
        return ColourEvidence(identity, tuple(winners), tuple(margins))
