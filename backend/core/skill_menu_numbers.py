"""Match the reviewed skill growth labels against both the whole slot and the changing letters."""
from __future__ import annotations

from hashlib import sha256
from io import BytesIO

import numpy as np
from PIL import Image, ImageFilter

from core import recognition_thresholds as rt
from core.student_scan_recognizer import Observation, skill_text_feature, skill_ui_feature

DIRECTORY = "templates/generated/student_skill_menu"
WINDOWS = ((1280, 720), (1920, 1080), (2560, 1440))
REGION_PIN = "be8836412e74fdc72fe05a2632c78b2688151a812762141c6b8644c6adec4b42"
# Each column is one capture size. Each row is one positive level, in ascending order.
SHEETS = {
    "ex_skill": (((96, 31), (144, 47), (192, 61)), 5, "81a766c4b4e7cdf3756481db09cfc40ae57fb6efad308b24f083821c425bcb5b"),
    "skill1": (((101, 27), (151, 41), (201, 54)), 10, "96146ca9926850c0430a76c1ba7bdccd6f96053b00deaa84cdb65ce26c09ee02"),
    "skill2": (((100, 29), (151, 42), (202, 57)), 10, "d6fcf6e86af96fdfb996dbc7600ad44dcf276269d498fcc102c814b85bec3e4e"),
    "skill3": (((96, 24), (144, 36), (192, 47)), 10, "9597c20e270e82ca0a7aedaca6815d3e37be83b090c258a57a73a6740ceba922"),
}


def _normalized(rows):
    centered = rows.astype(np.float64) - rows.mean(axis=-1, keepdims=True)
    return centered / np.maximum(np.linalg.norm(centered, axis=-1, keepdims=True), 1e-12)


def _feature(image, transform):
    with transform(image, image.size) as converted:
        return np.array(converted, dtype=np.float64).reshape(-1)


class _FeatureBank:
    """Vectorized equivalent of recognition_image_ops.ncc_difference_score for equal-size features."""
    def __init__(self, rows):
        self.pixels = np.stack(rows)
        self.normalized = _normalized(self.pixels)

    def compare(self, query):
        correlation = np.einsum("ij,j->i", self.normalized, _normalized(query), optimize=False)
        difference = np.abs(self.pixels - query).mean(axis=1) / 255
        return .70 * correlation + .30 * (1 - difference)


class _NativeSlot:
    def __init__(self, numbers, locked):
        all_images = numbers if locked is None else [*numbers, locked]
        self.ui = _FeatureBank([_feature(image, skill_ui_feature) for image in all_images])
        self.text = _FeatureBank([_feature(image, skill_text_feature) for image in all_images])
        gray_numbers = []
        for image in numbers:
            with image.convert("L") as gray:
                gray_numbers.append(np.array(gray))
        pixels = np.stack(gray_numbers)
        changes = np.uint8(np.ptp(pixels, axis=0) > 0) * 255
        with Image.fromarray(changes) as mask, mask.filter(ImageFilter.MaxFilter(3)) as expanded:
            self.letter_area = np.array(expanded) > 0
        self.lettering = _normalized(pixels[:, self.letter_area])

    def whole_scores(self, image):
        return .15 * self.ui.compare(_feature(image, skill_ui_feature)) + .85 * self.text.compare(_feature(image, skill_text_feature))

    def letter_scores(self, gray):
        # Apply the same displacement envelope to each digit and keep the strongest rival.
        aligned = []
        for dy in range(-2, 3):
            for dx in range(-2, 3):
                with gray.copy() as moved:
                    moved.paste(gray, (dx, dy))
                    aligned.append(np.asarray(moved)[self.letter_area])
        return np.einsum("ij,kj->ik", _normalized(np.stack(aligned)), self.lettering, optimize=False).max(axis=0)


class SkillMenuNumbers:
    def __init__(self, catalog, sheets, lock_paths):
        self.catalog = catalog
        self.sheets = sheets
        self.lock_paths = lock_paths
        self.slots = {}

    @classmethod
    def load(cls, catalog):
        regions = catalog.assets("student", "student-skill-regions")
        if len(regions) != 1 or regions[0].sha256 != REGION_PIN:
            return None
        locks = {a.identity.split(":")[0]: a.path for a in catalog.assets("student", "student-skill-template")
                 if a.identity in ("skill2:locked", "skill3:locked")}
        if set(locks) != {"skill2", "skill3"}:
            return None
        sheets = {}
        try:
            for field, (sizes, maximum, pin) in SHEETS.items():
                path = catalog.resolve(f"{DIRECTORY}/{field}.png")
                with path.open("rb") as stream:
                    raw = stream.read(256 * 1024 + 1)
                if len(raw) > 256 * 1024:
                    raise ValueError("Oversized skill sheet")
                with Image.open(BytesIO(raw)) as sheet:
                    expected = sum(w for w, _ in sizes), maximum * max(h for _, h in sizes)
                    if sheet.format != "PNG" or sheet.mode != "RGB" or sheet.size != expected or sha256(sheet.tobytes()).hexdigest() != pin:
                        raise ValueError("Unreviewed skill sheet")
                    sheets[field] = sheet.copy()
        except (OSError, ValueError):
            for sheet in sheets.values():
                sheet.close()
            return None
        return cls(catalog, sheets, locks)

    def _slot(self, field, index):
        key = field, index
        if key not in self.slots:
            sizes, maximum, _ = SHEETS[field]
            width, height = sizes[index]
            left = sum(w for w, _ in sizes[:index])
            sheet = self.sheets[field]
            numbers = [sheet.crop((left, row * height, left + width, (row + 1) * height)) for row in range(maximum)]
            locked = None
            try:
                if field in self.lock_paths:
                    with Image.open(self.catalog.resolve(self.lock_paths[field])) as source:
                        locked = source.resize((width, height), Image.Resampling.LANCZOS)
                self.slots[key] = _NativeSlot(numbers, locked)
            finally:
                for image in numbers:
                    image.close()
                if locked is not None:
                    locked.close()
        return self.slots[key]

    def read(self, crop, field, *, include_lock=False):
        sizes, maximum, _ = SHEETS[field]
        native = min(range(len(sizes)), key=lambda i: abs(crop.width - sizes[i][0]) + abs(crop.height - sizes[i][1]))
        with crop.resize(sizes[native], Image.Resampling.LANCZOS) as image, image.convert("L") as gray:
            pixels = np.asarray(gray)
            if pixels.mean() < 70 or pixels.std() < 12:
                return Observation(None, 0, "uncertain", "skill_menu_template", "insufficient UI signal")
            ink = self._slot(field, native).letter_scores(gray)
        whole = []
        for index, size in enumerate(sizes):
            with crop.resize(size, Image.Resampling.LANCZOS) as image:
                whole.append(self._slot(field, index).whole_scores(image))
        ranks = np.maximum.reduce(whole)
        rival, first = np.argsort(ranks)[-2:]
        first = int(first)
        if include_lock and field in self.lock_paths and first == maximum:
            score = float(ranks[first])
            gap = score - float(ranks[rival])
            if score >= rt.value("student.skill.menu_digit.score") and gap >= rt.value("student.skill.menu_digit.margin"):
                return Observation("locked", score, "ok", "skill_menu_template",
                                   f"field={field};label=locked;margin={gap:.6f};bank=generated")
        second, top = np.argsort(ink)[-2:]
        label = first + 1 if first < maximum else None
        score = min(1., max(0., float(min(ranks[first], ink[top]))))
        margin = float(ink[top] - ink[second])
        agreed = (ranks[first] > ranks[rival] and label == top + 1 and score >= rt.value("student.skill.menu_digit.score")
                  and margin >= rt.value("student.skill.menu_digit.margin"))
        return Observation(label if agreed else None, score, "ok" if agreed else "uncertain", "skill_menu_template",
                           f"field={field};label={label};margin={margin:.6f};bank=generated")

    def close(self):
        for image in self.sheets.values():
            image.close()
        self.sheets.clear()
        self.slots.clear()
