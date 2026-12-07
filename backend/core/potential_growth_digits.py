"""Verify the digits inside a potential growth label independently of its artwork."""

from __future__ import annotations

from collections import defaultdict
from PIL import Image
import numpy as np

from core.potential_growth_layout import DIGIT_BOXES, TEMPLATE_SIZES


def _feature(frame, box):
    with (
        frame.crop(box) as cell,
        cell.resize((24, 32), Image.Resampling.BILINEAR) as scaled,
        scaled.convert("RGB") as rgb,
    ):
        values = np.array(rgb, dtype=np.float64)
    values -= values.mean(axis=(0, 1))
    norm = np.linalg.norm(values)
    return values.ravel() / norm if norm else None


class PotentialGrowthDigits:
    def __init__(self, kind):
        self.size = TEMPLATE_SIZES[kind]
        self.boxes = DIGIT_BOXES[kind]
        self.templates = defaultdict(list)

    def add(self, value, frame):
        if value not in range(len(self.boxes)):
            return
        with frame.resize(self.size, Image.Resampling.BILINEAR) as normalized:
            for digit, box in zip(str(value), self.boxes[value], strict=True):
                feature = _feature(normalized, box)
                if feature is not None:
                    self.templates[int(digit)].append(feature)

    def matches(self, frame, value):
        if value not in range(len(self.boxes)) or len(self.templates) != 10:
            return False
        with frame.resize(self.size, Image.Resampling.BILINEAR) as normalized:
            for digit, box in zip(str(value), self.boxes[value], strict=True):
                feature = _feature(normalized, box)
                if feature is None:
                    return False
                scores = {
                    n: max(float(t @ feature) for t in templates)
                    for n, templates in self.templates.items()
                }
                winner = int(digit)
                other = max(s for n, s in scores.items() if n != winner)
                # Compare the best digit to a background-only explanation of
                # the same cell. Each column of that background has one RGB
                # value over its full height. Its least-squares fit is the
                # column mean. Both models use the same unit-length feature,
                # so dimming an intact digit does not penalize its fit.
                pixels = feature.reshape(32, 24, 3)
                background_fit = np.sqrt(pixels.shape[0]) * np.linalg.norm(pixels.mean(axis=0))
                if scores[winner] <= max(background_fit, other):
                    return False
        return True
