from dataclasses import dataclass
from hashlib import sha256
from io import BytesIO

from PIL import Image

from core import recognition_thresholds as rt
from core.recognition_image_ops import ncc_unit_bilinear

ASSET = 'templates/generated/student_equipment/menu_tiers.png'
DIGEST = 'e133eddd4ba5d5aa7d9f073831f6086d029568a8dcff110c72ae4f08798d169f'
LENGTH = 71194


def registered(catalog, purpose, path, size, digest):
    rows = catalog.assets("student", purpose)
    return len(rows) == 1 and (
        rows[0].path,
        rows[0].required,
        rows[0].bytes,
        rows[0].sha256,
    ) == (path, True, size, digest)


LAYOUT = {
    (1280, 720): (
        (254, 198, 313, 225),
        (255, 318, 313, 347),
        (254, 439, 312, 468),
        (337, 573, 385, 598),
    ),
    (1920, 1080): (
        (382, 297, 469, 338),
        (382, 477, 469, 520),
        (382, 659, 468, 702),
        (505, 859, 577, 897),
    ),
    (2560, 1440): (
        (509, 395, 625, 450),
        (510, 637, 625, 694),
        (509, 879, 624, 936),
        (673, 1145, 769, 1197),
    ),
}


@dataclass
class EquipmentTierSheet:
    banks: dict
    camera_t10: dict

    @classmethod
    def load(cls, catalog, regions, *, require_registration=True):
        if require_registration and not registered(
            catalog, "student-equipment-generated-tier-sheet", ASSET, LENGTH, DIGEST
        ):
            return None
        for (width, height), boxes in LAYOUT.items():
            for slot, expected in enumerate(boxes, 1):
                try:
                    region = regions[f"equipment_{slot}"]
                    actual = tuple(
                        round(region[key] * extent)
                        for key, extent in zip(
                            ("x1", "y1", "x2", "y2"), (width, height, width, height)
                        )
                    )
                except (AttributeError, KeyError, TypeError, ValueError, OverflowError):
                    return None
                if actual != expected:
                    return None
        try:
            with catalog.resolve(ASSET).open("rb") as stream:
                raw = stream.read(LENGTH + 1)
        except OSError:
            return None
        if len(raw) != LENGTH or sha256(raw).hexdigest() != DIGEST:
            return None
        banks, camera = {}, {}
        with Image.open(BytesIO(raw)) as sheet:
            if sheet.size != (1160, 496) or sheet.mode != "L":
                return None
            y = 0
            for window, boxes in LAYOUT.items():
                bank = {}
                for slot, (left, top, right, bottom) in enumerate(boxes, 1):
                    w, h = right - left, bottom - top
                    tiers = 2 if slot == 4 else 10
                    for col in range(tiers + int(window == (1280, 720) and slot <= 3)):
                        tile = sheet.crop((col * w, y, (col + 1) * w, y + h))
                        if col == tiers:
                            camera[slot] = tile
                        else:
                            bank[f"{slot}:T{col + 1}"] = [tile]
                    y += h
                banks[window] = bank
        return cls(banks, camera)

    def camera_confirmation(self, crop, slot, rank):
        label, score, margin = rank
        floor = rt.value("student.equipment.d2.candidate_tier_floor")
        gap = rt.value("student.equipment.d2.candidate_margin")
        if (
            label != "T10"
            or slot not in self.camera_t10
            or score >= floor
            or margin < gap
        ):
            return None
        # T1–T9 are shared by both renders. Only the T10 sampling grid differs.
        with crop.convert("L") as gray:
            camera_score = ncc_unit_bilinear(gray, self.camera_t10[slot])
        camera_margin = camera_score - (score - margin)
        if camera_score < floor or camera_margin < gap:
            return None
        # The caller has already read 7 and 0 independently. A stronger camera
        # match still contributes only to an inferred observation.
        return camera_score, camera_margin
