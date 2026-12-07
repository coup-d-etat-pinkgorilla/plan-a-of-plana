"""Compare an intact growth digit to alternatives with a partly hidden stroke."""
import numpy as np
from PIL import Image


def _normalize(rows):
    rows -= rows.mean(axis=1, keepdims=True)
    rows /= np.maximum(np.linalg.norm(rows, axis=1, keepdims=True), 1e-9)
    return rows


def _variants(tile, size):
    with tile.resize(size, Image.Resampling.LANCZOS) as scaled:
        pattern = np.array(scaled, dtype=np.float32)
    yield pattern
    for axis in (0, 1):
        lines = np.flatnonzero((pattern < 160).any(axis=1-axis))
        if not len(lines):
            continue
        for depth in range(1, max(2, round(len(lines) / 3)) + 1):
            for start in (lines[0], lines[-1] - depth + 1):
                variant = pattern.copy()
                stripes = variant if axis == 0 else variant.T
                stripes[max(0, start):start + depth] = 255
                yield variant


class GrowthDigitGuard:
    def __init__(self, tiles, region):
        self.tiles = tiles
        def crop_size(width, height):
            return (round(region["x2"] * width) - round(region["x1"] * width),
                    round(region["y2"] * height) - round(region["y1"] * height))
        self.sizes = {
            crop_size(width, height)
            for width, height in ((1280, 720), (1920, 1080), (2560, 1440))
        }
        self.size_900 = crop_size(1600, 900)
        self.patterns = {}

    def _supports_size(self, size, source_size):
        return size in self.sizes or (source_size == (1600, 900) and size == self.size_900)

    def contrast_view(self, gray, digit, *, source_size=None):
        """Align the observed dark and light endpoints to the drawn cell."""
        if not self._supports_size(gray.size, source_size) or digit not in self.tiles:
            return None
        with self.tiles[digit].resize(gray.size, Image.Resampling.LANCZOS) as reference:
            dark, light = np.percentile(np.asarray(reference), (5, 95))
        low, high = np.percentile(np.asarray(gray), (5, 95))
        if not 0 < high - low < light - dark:
            return None
        scale = (light - dark) / (high - low)
        table = np.rint(dark + (np.arange(256)-low)*scale).clip(0, 255).astype("uint8")
        return gray.point(table.tolist())

    def _patterns(self, size):
        patterns, labels, intact = [], [], {}
        for digit, tile in self.tiles.items():
            intact[digit] = len(labels)
            for array in _variants(tile, size):
                patterns.append(array.ravel())
                labels.append(digit)
        return _normalize(np.stack(patterns)), np.array(labels), intact

    def supports(self, crop, digit, *, source_size=None):
        if not self._supports_size(crop.size, source_size) or digit not in self.tiles or len(self.tiles) < 2:
            return False
        if crop.size not in self.patterns:
            self.patterns[crop.size] = self._patterns(crop.size)
        matrix, labels, intact = self.patterns[crop.size]
        queries = []
        with crop.convert("L") as gray:
            for offset in ((0, 0), (-1, 0), (1, 0), (0, -1), (0, 1)):
                with Image.new("L", crop.size, 255) as shifted:
                    shifted.paste(gray, offset)
                    queries.append(np.array(shifted, dtype=np.float32).ravel())
        scores = np.einsum("qp,tp->qt", _normalize(np.stack(queries)), matrix, optimize=False).max(axis=0)
        return scores[intact[digit]] > scores[labels != digit].max()

    def close(self):
        for tile in self.tiles.values():
            tile.close()
        self.tiles.clear()
        self.patterns.clear()
