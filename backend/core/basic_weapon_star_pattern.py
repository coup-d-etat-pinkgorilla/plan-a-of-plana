"""Read four equipped weapon stars from their reviewed interior shading."""
from hashlib import sha256
from io import BytesIO

import numpy as np
from PIL import Image, ImageFilter
from core import recognition_thresholds as rt


class BasicWeaponStarPattern:
    DIGEST = "570b752c96c78244bcba3458a558ad919084a05681b95b93239e2213cdbdfeed"

    def __init__(self, sprite):
        with sprite.getchannel("A") as alpha, alpha.filter(ImageFilter.MinFilter(5)) as inner:
            self.y, self.x = np.nonzero(np.asarray(inner) > rt.value("student.weapon.pattern.inner_alpha"))
        self.target = np.asarray(sprite, dtype=np.float32)[self.y, self.x, :3]
        red = self.target[:, 0]
        self.red_pattern = red - red.mean()
        self.pattern_norm = float(np.linalg.norm(self.red_pattern))

    @classmethod
    def load(cls, catalog):
        assets = catalog.assets("student", "student-weapon-basic-star-template")
        if len(assets) != 1 or assets[0].identity != "reference":
            return None
        data = catalog.resolve(assets[0].path).read_bytes()
        if sha256(data).hexdigest() != cls.DIGEST:
            return None
        with Image.open(BytesIO(data)) as sprite:
            return cls(sprite)

    def _slot(self, pixels, centre):
        scores = []
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                observed = pixels[self.y + 8 + dy, self.x + centre - 20 + dx]
                error = float(np.abs(observed - self.target).mean(axis=1).mean())
                red = observed[:, 0] - observed[:, 0].mean()
                norm = max(float(np.linalg.norm(red)) * self.pattern_norm, 1)
                scores.append((error, float(np.dot(red, self.red_pattern) / norm)))
        return min(scores)

    def four_star_score(self, crop):
        if crop is None:
            return None
        with crop.convert("RGB") as rgb, rgb.resize((205, 54), Image.Resampling.BILINEAR) as reference_size:
            pixels = np.asarray(reference_size, dtype=np.float32)
        active = [self._slot(pixels, centre) for centre in (179, 146, 113, 80)]
        max_error = rt.value("student.weapon.pattern.active_max_error")
        min_correlation = rt.value("student.weapon.pattern.active_min_correlation")
        if any(error > max_error or correlation < min_correlation for error, correlation in active):
            return None
        if self._slot(pixels, 47)[0] < rt.value("student.weapon.pattern.empty_min_error"):
            return None
        return min(correlation for _, correlation in active)
