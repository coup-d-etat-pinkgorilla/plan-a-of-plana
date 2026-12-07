"""Reuse the grey reference and query pixels used to compare inventory detail icons."""
import numpy as np
from PIL import Image


def _grey_moments(image):
    pixels = np.asarray(image, dtype=np.uint8).ravel()
    values = pixels.tolist()
    mean = sum(values) / len(values)
    energy = sum((value - mean) ** 2 for value in values)
    return pixels, mean, energy


class DetailIconScores:
    def __init__(self):
        self.references = {}

    def score(self, path, template, crop, query_by_size):
        """query_by_size belongs to one immutable crop during one read."""
        reference = self.references.get(path)
        if reference is None or reference[0] is not template:
            with template.copy() as small:
                small.thumbnail((80, 80))
                with small.convert("L") as grey:
                    reference = template, small.size, _grey_moments(grey)
            self.references[path] = reference
        _, size, (pixels, mean, energy) = reference
        query = query_by_size.get(size)
        if query is None:
            with crop.convert("L") as grey, grey.resize(size, Image.Resampling.LANCZOS) as resized:
                values, average, spread = _grey_moments(resized)
            query = np.subtract(values, average, dtype=np.float64), spread
            query_by_size[size] = query
        centered, spread = query
        denominator = (spread * energy) ** 0.5
        if not denominator:
            return 0.0
        differences = np.subtract(pixels, mean, dtype=np.float64)
        # Keep the scalar reader's summation order, including around score ties.
        numerator = sum((centered * differences).tolist())
        return max(0.0, min(1.0, numerator / denominator))
