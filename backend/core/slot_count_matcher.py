"""Legacy inventory-grid count recognizer, isolated from adapter orchestration (C6)."""

from __future__ import annotations

from dataclasses import dataclass
from hashlib import sha256
from io import BytesIO

from PIL import Image

from core import recognition_thresholds as rt
from core import native_slot_digits
from core.recognition_assets import RecognitionAssetCatalog
from core.recognition_image_ops import pixels
from core.scanner_session import ScannerError


@dataclass(frozen=True, slots=True)
class CountMatch:
    value: str | None
    score: float
    margin: float


class SlotCountMatcher:
    """Read the v6 inventory count glyph row without an OCR dependency."""

    _INK = (45, 70, 99)
    _REFERENCE_SIZE = (234.0, 190.0)

    def __init__(
        self,
        catalog: RecognitionAssetCatalog,
        *,
        threshold: float = rt.value("inventory.slot_count.score"),
        margin: float = rt.value("inventory.slot_count.margin"),
    ) -> None:
        self.threshold = threshold
        self.margin = margin
        self.templates = {}
        samples = []
        for asset in catalog.assets("inventory", "inventory-count-template"):
            if asset.identity is None:
                continue
            raw = catalog.resolve(asset.path).read_bytes()
            with Image.open(BytesIO(raw)) as image:
                mask = image.convert("L")
            self.templates[asset.identity] = mask
            samples.append((asset, sha256(raw).hexdigest(), mask))
        self.bounds = native_slot_digits.checked(samples)
        if set(self.templates) != set("0123456789"):
            raise ScannerError(
                "template_missing", "inventory count digit templates are incomplete"
            )

    @staticmethod
    def _binary_iou(left: Image.Image, right: Image.Image) -> float:
        a = left.convert("L")
        right = right.resize(a.size, Image.Resampling.NEAREST)
        left_bits = [value >= 127 for value in pixels(a)]
        right_bits = [value >= 127 for value in pixels(right)]
        intersection = sum(x and y for x, y in zip(left_bits, right_bits))
        union = sum(x or y for x, y in zip(left_bits, right_bits))
        return intersection / union if union else 0.0

    @classmethod
    def _ink_mask(cls, image: Image.Image) -> Image.Image:
        rgb = image.convert("RGB")
        target = cls._INK
        values = [
            255
            if sum((pixel[index] - target[index]) ** 2 for index in range(3)) <= 12**2
            else 0
            for pixel in pixels(rgb)
        ]
        mask = Image.new("L", rgb.size)
        mask.putdata(values)
        return mask

    @classmethod
    def digit_box(cls, slot: Image.Image, position: int) -> tuple[int, int, int, int]:
        reference_width, reference_height = cls._REFERENCE_SIZE
        return (
            round(slot.width * (55 + 23 * position) / reference_width),
            round(slot.height * 144 / reference_height),
            round(slot.width * (77 + 23 * position) / reference_width),
            round(slot.height * 178 / reference_height),
        )

    def match(self, slot: Image.Image) -> CountMatch:
        digits: list[str] = []
        scores: list[float] = []
        margins: list[float] = []
        for position in range(6):
            crop = self._ink_mask(slot.crop(self.digit_box(slot, position)))
            ink_pixels = sum(value >= 127 for value in pixels(crop))
            if ink_pixels < max(2, round(crop.width * crop.height * 0.015)):
                break
            if self.bounds is not None:
                digit, score, separation = self.bounds.rank(crop, self.threshold, self.margin)
                if digit is None:
                    return CountMatch(None, min(scores + [score]), min(margins + [separation]))
                digits.append(digit)
                scores.append(score)
                margins.append(separation)
                continue
            ranked = sorted(
                (
                    (digit, self._binary_iou(crop, template))
                    for digit, template in self.templates.items()
                ),
                key=lambda item: item[1],
                reverse=True,
            )
            best_digit, best_score = ranked[0]
            digit_margin = best_score - ranked[1][1]
            digits.append(best_digit)
            scores.append(best_score)
            margins.append(digit_margin)
        if not digits:
            return CountMatch(None, 0.0, 0.0)
        score = min(scores)
        match_margin = min(margins)
        value = (
            "".join(digits)
            if score >= self.threshold and match_margin >= self.margin
            else None
        )
        return CountMatch(value, score, match_margin)
