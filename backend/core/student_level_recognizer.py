"""Dedicated level-tab fallback; no basic screenshot or profile value is a template."""
from PIL import Image, ImageStat

from core import recognition_thresholds as rt
from core.growth_digit_guard import GrowthDigitGuard
from core.planning import MAX_TARGET_LEVEL
from core.recognition_image_ops import mask_from_predicate, normalize_mask
from core.student_growth_digits import LEVEL_CELLS, project_720_tiles
from core.student_panel_recovery import read_panel_fields
from core.student_scan_recognizer import Observation, rank_glyph, ratio_crop


def _ink(image):
    return mask_from_predicate(image, lambda p: max(p) < 170 and max(p)-min(p) < 80)


class StudentLevelRecognizer:
    def __init__(self, catalog):
        self.catalog = catalog
        self.regions = catalog.region_for_purpose("student", "student-level-regions")
        self.templates = {}
        self.guards = {}
        self.projected_720 = {}

    def _retry_720(self, crop, mask, position, guard):
        if position not in self.projected_720:
            region = self.regions[f"level_digit_{position}"]
            tiles = project_720_tiles(guard.tiles, position, region)
            masks = {}
            for digit, tile in tiles.items():
                with tile.convert("RGB") as rgb, _ink(rgb) as ink:
                    normalized = normalize_mask(ink)
                    if normalized is not None:
                        masks[digit] = (normalized,)
            self.projected_720[position] = masks, GrowthDigitGuard(tiles, region)
        masks, projected_guard = self.projected_720[position]
        if len(masks) != (9 if position == 1 else 10):
            return None
        glyph = normalize_mask(mask)
        if glyph is None:
            return None
        with glyph:
            label, score, margin = rank_glyph(glyph, masks)
        if (
            label is not None
            and score >= rt.value("student.level.tab.score")
            and margin >= rt.value("student.level.tab.margin")
            and projected_guard.supports(crop, label)
            and guard.supports(crop, label)
        ):
            return Observation(
                label,
                score,
                "ok",
                "level_tab_digit",
                f"reference_projection_720;label={label};margin={margin:.6f}",
            )
        return None

    def _bank(self, position):
        if position in self.templates:
            return self.templates[position]
        bank = {}
        cells = {}
        for asset in self.catalog.assets("student", "student-level-template"):
            pos, label = asset.identity.split(":")
            if int(pos) != position:
                continue
            with Image.open(self.catalog.resolve(asset.path)) as source:
                if LEVEL_CELLS.get(asset.path) == asset.identity:
                    cells[label] = source.convert("L")
                half = source.resize((max(1,round(source.width/2)),max(1,round(source.height/2))),Image.Resampling.LANCZOS)
                glyphs = []
                try:
                    for image in (source,half):
                        mask = _ink(image)
                        try: glyph = normalize_mask(mask)
                        finally: mask.close()
                        if glyph is not None: glyphs.append(glyph)
                finally:
                    half.close()
            bank[label] = tuple(glyphs)
        if cells:
            self.guards[position] = GrowthDigitGuard(cells, self.regions[f"level_digit_{position}"])
        self.templates[position] = bank
        return bank

    def read_digit(self, crop, position, *, source_size=None):
        mask = _ink(crop)
        gray = crop.convert("L")
        try:
            stats = ImageStat.Stat(gray)
            occupancy = sum(v >= 127 for v in mask.getdata())/max(1,mask.width*mask.height)
            # A failed second digit is never interpreted as a one-digit level.
            # Only the bright, uniform unused cell explicitly ends the number.
            if position == 2 and occupancy <= rt.value("student.level.blank_occupancy") and stats.mean[0] >= 210 and stats.stddev[0] <= 12:
                return Observation("blank",1,"ok","level_tab_blank",f"ink={occupancy:.6f}")
            if not rt.value("student.level.glyph_occupancy.min") <= occupancy <= rt.value("student.level.glyph_occupancy.max") or stats.stddev[0] < 12 or stats.mean[0] < 80:
                return Observation(None,0,"uncertain","level_tab_digit",f"invalid UI signal;ink={occupancy:.6f}")
            glyph = normalize_mask(mask)
            try: label,score,margin = rank_glyph(glyph,self._bank(position))
            finally:
                if glyph is not None: glyph.close()
            min_score = rt.value("student.level.tab.score")
            min_margin = rt.value("student.level.tab.margin")
            confirmed = label is not None and score >= min_score and margin >= min_margin
            guard = self.guards.get(position)
            if not confirmed and guard is not None and label is not None and score >= min_score:
                adjusted = guard.contrast_view(gray, label, source_size=source_size)
                if adjusted is not None:
                    with adjusted, adjusted.convert("RGB") as rgb, _ink(rgb) as ink:
                        other = normalize_mask(ink)
                        if other is not None:
                            with other:
                                alternative, strength, gap = rank_glyph(other, self._bank(position))
                            if alternative == label and strength >= min_score and gap >= min_margin:
                                confirmed, score, margin = True, strength, gap
            if confirmed and guard is not None:
                expected = 9 if position == 1 else 10
                if len(guard.tiles) != expected or not guard.supports(crop, label, source_size=source_size):
                    return Observation(None, score, "uncertain", "level_tab_digit",
                                       "fixed growth cell lacks independent support")
            if not confirmed and guard is not None and source_size == (1280, 720):
                alternative = self._retry_720(crop, mask, position, guard)
                if alternative is not None:
                    return alternative
            return Observation(label if confirmed else None,score,"ok" if confirmed else "uncertain",
                               "level_tab_digit",f"label={label};margin={margin:.6f};ink={occupancy:.6f}")
        finally:
            mask.close();gray.close()

    def recognize_menu(self, frame):
        digits = []
        for position in (1,2):
            crop = ratio_crop(frame,self.regions[f"level_digit_{position}"])
            try: digits.append(self.read_digit(crop,position,source_size=frame.size))
            finally: crop.close()
        value = None
        if all(d.confirmed for d in digits):
            text = str(digits[0].value)+(str(digits[1].value) if digits[1].value != "blank" else "")
            if text.isdigit() and 1 <= int(text) <= MAX_TARGET_LEVEL:
                value = int(text)
        return {"level":Observation(value,min(d.confidence for d in digits),"ok" if value is not None else "uncertain",
                                    "level_tab_template",";".join(f"d{i+1}:{d.note}" for i,d in enumerate(digits)))}

    def resolve(self, observations, menu, target, cancel):
        previous = observations.get("level")
        if previous is not None and (previous.confirmed or previous.source == "panel_value_conflict"):
            return {"level":previous}
        if menu is None:
            return {"level":previous} if previous is not None else {}
        return read_panel_fields(menu,"level",target,cancel,observations,("level",),self.recognize_menu,attempts=3)

    def close(self):
        for masks, guard in self.projected_720.values():
            guard.close()
            for variants in masks.values():
                for image in variants:
                    image.close()
        self.projected_720.clear()
        for guard in self.guards.values():
            guard.close()
        self.guards.clear()
        for bank in self.templates.values():
            for variants in bank.values():
                for image in variants: image.close()
        self.templates.clear()
