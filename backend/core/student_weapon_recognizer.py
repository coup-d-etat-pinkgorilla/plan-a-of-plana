from __future__ import annotations

from PIL import Image, ImageChops, ImageStat

from core.recognition_assets import RecognitionAssetCatalog
from core.student_weapon_lock_masks import WeaponLockMasks
from core.student_scan_recognizer import Observation, ratio_crop
from core import recognition_thresholds as rt
from core.recognition_image_ops import ncc_signed_lanczos, color_similarity

# Private aliases kept until C6 for tools/tests that import the old names (C5c).
_normalized_correlation = ncc_signed_lanczos
_color_similarity = color_similarity


def _unit_rows(rows):
    import numpy as np

    matrix = np.stack(rows)
    matrix -= matrix.mean(axis=1, keepdims=True)
    norm = np.linalg.norm(matrix, axis=1, keepdims=True)
    return matrix / np.where(norm == 0, 1, norm)


class StudentWeaponRecognizer:
    """Independent basic-card state and opened weapon-panel field recognition."""

    def __init__(self, catalog: RecognitionAssetCatalog) -> None:
        self.catalog = catalog
        self.regions = catalog.region_for_purpose("student", "student-weapon-regions")
        self._state_errors = {}
        self.state_templates = self._load("student-weapon-state-template")
        if self._state_errors and len(self._state_errors) != 3:
            raise ValueError("incomplete locally rendered weapon state bank")
        self.lock_templates = self._load("student-weapon-lock-template")
        self.lock_masks = WeaponLockMasks(
            self.lock_templates.values(), rt.value("student.weapon.unlock.white_min"),
            int(rt.value("student.weapon.unlock.registration_pixels")),
        )
        self.level_templates = self._load("student-weapon-menu-level-template")
        self.star_templates = self._load("student-weapon-menu-star-template")
        self.star_rejections = self._load("student-weapon-menu-star-rejection")
        self._missing_star_rejection = not self.star_rejections and any(
            asset.path.startswith("templates/generated/weapon_growth/stars/")
            for asset in catalog.assets("student", "student-weapon-menu-star-template")
        )
        self._menu_star_bank = None
        from core.basic_weapon_star_pattern import BasicWeaponStarPattern
        self.basic_star_pattern = BasicWeaponStarPattern.load(catalog)

    def _load(self, purpose: str) -> dict[str, Image.Image]:
        result: dict[str, Image.Image] = {}
        for asset in self.catalog.assets("student", purpose):
            if asset.identity is None:
                continue
            path = self.catalog.resolve(asset.path)
            if purpose == "student-weapon-state-template":
                from core.native_weapon_state_art import state_error
                error = state_error(asset, path.read_bytes())
                if error is not None:
                    self._state_errors[asset.identity] = error
            with Image.open(path) as source:
                result[asset.identity] = source.convert("RGB")
        return result

    @staticmethod
    def _rank(
        crop: Image.Image,
        templates: dict[str, Image.Image],
        *,
        color: bool = False,
    ) -> tuple[str | None, float, float]:
        scorer = _color_similarity if color else _normalized_correlation
        ranked = sorted(
            ((label, scorer(crop, template)) for label, template in templates.items()),
            key=lambda item: item[1],
            reverse=True,
        )
        if not ranked:
            return None, 0.0, 0.0
        runner_up = ranked[1][1] if len(ranked) > 1 else 0.0
        return ranked[0][0], ranked[0][1], ranked[0][1] - runner_up

    def read_state(
        self,
        crop: Image.Image | None,
        *,
        student_star: int | None,
        lock_crop: Image.Image | None = None,
    ) -> Observation:
        if isinstance(student_star, int) and student_star < 5:
            return Observation(
                "no_weapon_system", 1.0, "inferred", "student_star_gate",
                f"student_star={student_star}",
            )
        if crop is None:
            return Observation(
                None, 0.0, "region_missing", "basic_weapon_state_template", "crop missing"
            )
        if lock_crop is not None and self.lock_templates:
            cutoff = rt.value('student.weapon.unlock.lock_score')
            score = self.lock_masks.score(lock_crop, cutoff)
            # A high-specificity synthetic lock mask is a recovery signal, never
            # a reason to store an absent weapon. Native acceptance is separate.
            if score >= cutoff:
                return Observation('weapon_locked', score, 'ok', 'basic_weapon_lock_template',
                                   'unlock animation pending; bounded recapture required')
        gray = crop.convert("L")
        try:
            luminance = ImageStat.Stat(gray)
        finally:
            gray.close()
        if luminance.mean[0] < rt.value("student.weapon.signal.min_mean") or luminance.stddev[0] < rt.value("student.weapon.signal.min_stddev"):
            return Observation(
                None, 0.0, "uncertain", "basic_weapon_state_template",
                "state ROI has insufficient UI signal",
            )
        if getattr(self, "_state_errors", None):
            # RGB mean absolute error obeys the triangle inequality. The winner
            # must beat every original rival, even at its highest possible score.
            bounds = {}
            for state, template in self.state_templates.items():
                observed = _color_similarity(crop, template)
                error = self._state_errors[state]
                bounds[state] = (max(0., observed-error), min(1., observed+error))
            label = max(bounds, key=lambda state: bounds[state][0])
            score = bounds[label][0]
            margin = score - max(high for state, (_, high) in bounds.items() if state != label)
        else:
            label, score, margin = self._rank(crop, self.state_templates, color=True)
        confirmed = (
            label in {
                "weapon_equipped", "weapon_unlocked_not_equipped", "no_weapon_system",
            }
            and score >= rt.value("student.weapon.state.score")
            and margin >= rt.value("student.weapon.state.margin")
        )
        if confirmed and label == 'no_weapon_system' and type(student_star) is int and student_star >= 5:
            return Observation(None, score, 'uncertain', 'basic_weapon_state_template',
                               'five-star no-system icon can be a pending unlock animation')
        return Observation(
            label if confirmed else None,
            score,
            "ok" if confirmed else "uncertain",
            "basic_weapon_state_template",
            f"label={label};margin={margin:.6f}",
        )

    def _lock_score(self, crop):
        return self.lock_masks.score(crop)

    @staticmethod
    def _blank_level_cell(crop: Image.Image, template: Image.Image | None) -> bool:
        """Only a bright neutral, nearly ink-free second cell can terminate a level."""
        if template is None:
            return False
        dark_max = rt.value('student.weapon.blank.dark_max')
        ink_spread = rt.value('student.weapon.blank.ink_spread')
        with crop.convert('RGB') as rgb:
            stats = ImageStat.Stat(rgb)
            occupancy = sum(
                max(p) < dark_max and max(p) - min(p) < ink_spread
                for p in rgb.getdata()
            ) / max(1, rgb.width * rgb.height)
        return (occupancy <= rt.value('student.weapon.blank.max_ink_ratio')
                and min(stats.mean) >= rt.value('student.weapon.blank.min_mean')
                and max(stats.stddev) <= rt.value('student.weapon.blank.max_stddev')
                and max(stats.mean) - min(stats.mean) <= rt.value('student.weapon.blank.max_channel_spread')
                and _color_similarity(crop, template)
                    >= rt.value('student.weapon.menu_level.null_second_digit'))

    def _prepare_menu_stars(self, size):
        import numpy as np
        templates = self.star_templates | self.star_rejections
        refs = {}
        for label, template in templates.items():
            with template.resize(size, Image.Resampling.LANCZOS) as resized, resized.convert("L") as gray:
                refs[label] = np.asarray(gray, dtype=np.float64).ravel()

        # Each successive grade adds one star on the left of the previous row.
        # Compare the changed pixels against both appearances at the winning alignment.
        slots = []
        if set(refs) == {"1", "2", "3", "4", "5"}:
            empty = np.full(size[0] * size[1], 255.0)
            for grade in range(1, 6):
                filled = refs[str(grade)]
                changed = np.flatnonzero(empty != filled)
                difference = filled[changed] - empty[changed]
                midpoint = (filled[changed] + empty[changed]) * 0.5
                slots.append((changed, difference, midpoint))
                empty = filled
        brightness = {label: (values.mean(), values.std()) for label, values in refs.items()}
        return size, tuple(refs), _unit_rows(list(refs.values())), slots, brightness

    def _rank_menu_stars(self, crop: Image.Image) -> tuple[str | None, float, float]:
        if not self.star_rejections:
            if self._missing_star_rejection:
                return "incomplete_bank", 0.0, 0.0
            return self._rank(crop, self.star_templates)
        import numpy as np

        bank = self._menu_star_bank
        if bank is None or bank[0] != crop.size:
            bank = self._menu_star_bank = self._prepare_menu_stars(crop.size)
        _, labels, references, slots, brightness = bank
        queries = []
        with crop.convert("L") as original:
            for offset in ((0, 0), (-1, 0), (1, 0), (0, -1), (0, 1)):
                with Image.new("L", crop.size, 255) as shifted:
                    shifted.paste(original, offset)
                    queries.append(np.asarray(shifted, dtype=np.float64).ravel())

        # Rank grades, not offsets. The runner-up must represent a different count.
        correlations = np.einsum("qp,tp->qt", _unit_rows(queries), references, optimize=False)
        scores = np.clip(correlations.max(axis=0), -1, 1)
        ranked = sorted(zip(labels, scores), key=lambda pair: pair[1], reverse=True)
        label, score = ranked[0]
        margin = score - ranked[1][1] if len(ranked) > 1 else 0.0
        if (label in {"1", "2", "3", "4"}
                and score >= rt.value("student.weapon.menu_star.score")
                and margin >= rt.value("student.weapon.menu_star.margin")):
            aligned = queries[correlations[:, labels.index(label)].argmax()]
            mean, deviation = brightness[label]
            if not slots or not deviation:
                return "incomplete_bank", float(score), float(margin)
            # Fit the row's brightness and contrast before voting. A uniformly
            # dimmed white background must not count as five lit stars.
            gain = score * aligned.std() / deviation
            offset = aligned.mean() - gain * mean
            for index, (changed, difference, midpoint) in enumerate(slots):
                vote = ((aligned[changed] - (offset + gain * midpoint)) * difference).sum()
                if vote == 0 or (vote > 0) != (index < int(label)):
                    return "slot_disagreement", float(score), float(margin)
        return label, float(score), float(margin)

    def recognize_menu(self, frame: Image.Image) -> dict[str, Observation]:
        star_region = self.regions.get("weapon_star_region")
        if isinstance(star_region, dict):
            star_crop = ratio_crop(frame, star_region)
            try:
                star_label, star_score, star_margin = self._rank_menu_stars(star_crop)
            finally:
                star_crop.close()
        else:
            star_label, star_score, star_margin = None, 0.0, 0.0
        star = int(star_label) if star_label and star_label.isdigit() else None
        star_ok = star in {1, 2, 3, 4} and star_score >= rt.value("student.weapon.menu_star.score") and star_margin >= rt.value("student.weapon.menu_star.margin")

        digits: list[str] = []
        digit_scores: list[float] = []
        digit_margins: list[float] = []
        for position in (1, 2):
            region = self.regions.get(f"weapon_level_digit{position}")
            templates = {
                identity.split(":", 1)[1]: template
                for identity, template in self.level_templates.items()
                if identity.startswith(f"{position}:")
            }
            if not isinstance(region, dict):
                digits.clear()
                break
            crop = ratio_crop(frame, region)
            try:
                if position == 2 and self._blank_level_cell(crop, templates.get('null')):
                    # A constant null template has zero NCC variance; use its colour evidence.
                    label, score, margin = 'null', _color_similarity(crop, templates['null']), 0.0
                else:
                    label, score, margin = self._rank(crop, templates)
            finally:
                crop.close()
            if position == 2 and label == "null" and score >= rt.value("student.weapon.menu_level.null_second_digit"):
                break
            if label is None or not label.isdigit():
                digits.clear()
                break
            digits.append(label)
            digit_scores.append(score)
            digit_margins.append(margin)
        level = int("".join(digits)) if digits else None
        level_score = min(digit_scores, default=0.0)
        level_margin = min(digit_margins, default=0.0)
        level_ok = (
            level is not None and 1 <= level <= 60
            and level_score >= rt.value("student.weapon.menu_level.score") and level_margin >= rt.value("student.weapon.menu_level.margin")
        )
        return {
            "weapon_star": Observation(
                star if star_ok else None,
                star_score,
                "ok" if star_ok else "uncertain",
                "weapon_menu_star_template",
                f"value={star};margin={star_margin:.6f}" + (
                    f";{star_label}" if star_label in {"slot_disagreement", "incomplete_bank"} else ""
                ),
            ),
            "weapon_level": Observation(
                level if level_ok else None,
                level_score,
                "ok" if level_ok else "uncertain",
                "weapon_menu_level_template",
                f"value={level};margin={level_margin:.6f}",
            ),
        }

    def close(self) -> None:
        self.lock_masks.close()
        self._menu_star_bank = None
        for templates in (self.state_templates, self.lock_templates, self.level_templates,
                          self.star_templates, self.star_rejections):
            for image in templates.values():
                image.close()
            templates.clear()
