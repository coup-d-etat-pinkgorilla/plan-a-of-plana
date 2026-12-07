"""Precompute the existing lock placements, then score plausible matches with the original NCC."""
from PIL import Image

from core.recognition_image_ops import ncc_signed_lanczos


def binary_pixels(mask):
    with mask.convert("1", dither=Image.Dither.NONE) as binary:
        return int.from_bytes(binary.tobytes(), "little")


class WeaponLockMasks:
    def __init__(self, templates, white_min, radius):
        self.white_table = [255 if value >= white_min else 0 for value in range(256)]
        self.by_size = {}
        for template in templates:
            placements = self.by_size.setdefault(template.size, [])
            with template.convert("L") as gray, gray.point(self.white_table) as reference:
                for x in range(-radius, radius + 1):
                    for y in range(-radius, radius + 1):
                        shifted = Image.new("L", reference.size)
                        shifted.paste(reference, (x, y))
                        bits = binary_pixels(shifted)
                        placements.append((shifted, bits, bits.bit_count()))

    def score(self, crop, minimum=0.0):
        """Return the original best score if it reaches minimum, otherwise zero."""
        best = 0.0
        for size, placements in self.by_size.items():
            total = size[0] * size[1]
            with (crop.resize(size, Image.Resampling.LANCZOS) as resized,
                  resized.convert("L") as gray, gray.point(self.white_table) as mask):
                query = binary_pixels(mask)
                white = query.bit_count()
                variance = white * (total - white)
                if not variance:
                    continue
                for shifted, reference, count in placements:
                    denom_squared = variance * count * (total - count)
                    if not denom_squared:
                        continue
                    overlap = (query & reference).bit_count()
                    # Binary Pearson numerator is N*overlap - white*count.
                    # Give pruning one extra common pixel so a rounded boundary
                    # or a tie always goes to the original floating-point scorer.
                    upper = total * (overlap + 1) - white * count
                    cutoff = max(best, minimum)
                    if upper <= 0 or upper * upper < cutoff * cutoff * denom_squared:
                        continue
                    best = max(best, ncc_signed_lanczos(mask, shifted))
        return best if best >= minimum else 0.0

    def close(self):
        for placements in self.by_size.values():
            for shifted, _, _ in placements:
                shifted.close()
        self.by_size.clear()
