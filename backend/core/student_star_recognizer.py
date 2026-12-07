"""Student stars from independent weapon flags or the verified star tab."""
from hashlib import sha256
from io import BytesIO
from PIL import Image, ImageStat

from core.student_scan_recognizer import Observation, ratio_crop
from core.student_panel_recovery import merge_observation, read_panel_fields
from core.student_weapon_recognizer import StudentWeaponRecognizer
from core import recognition_thresholds as rt

# Older installations can supply a captured bank for other aspect ratios or scales.
LEGACY_PINS = (
    "e18a9b8086703ea5227cdb8fd68ff357d612ec97cd926085d198ade041030e9e",
    "0bcf1388491ee4192328bdecce08b93a04f18b2101ec220f7377a72f8a7f1daf",
    "baf9a2dac98ee5694f4906e3d7e4e2beaea1a18e516c95798696f5b76fc62c63",
    "23bcf9a19a6abdfc66032087fc3a47f6d60d3a6422b12241f8c06408ecd337d6",
    "f930c98959c10daed9691c69630ef78fa934df2e3551a55c8ed26fea96517d53",
)


class StudentStarRecognizer:
    UNLOCKED_STATES = {"weapon_equipped", "weapon_unlocked_not_equipped"}

    def __init__(self, catalog):
        self.catalog = catalog
        self.regions = catalog.region_for_purpose("student", "student-star-regions")
        self.templates = None
        self.generated = False
        self.slot_banks = {}
        self.legacy = None

    def _bank(self):
        if self.templates is None:
            from core.student_star_slots import DIRECTORY
            self.templates = {}
            assets = self.catalog.assets("student", "student-star-template")
            self.generated = any(asset.path.startswith(DIRECTORY) for asset in assets)
            if self.generated and (len(assets) != 5 or any(
                    asset.path != f"{DIRECTORY}grade_{asset.identity}.png" for asset in assets)):
                return self.templates
            for asset in assets:
                with Image.open(self.catalog.resolve(asset.path)) as source:
                    self.templates[asset.identity] = source.convert("RGB")
        return self.templates

    def _legacy_bank(self):
        if self.legacy is None:
            self.legacy = {}
            for grade, pin in enumerate(LEGACY_PINS, 1):
                path = self.catalog.resolve(f"templates/student_star/star_{grade}.png")
                try:
                    data = path.read_bytes()
                except OSError:
                    break
                if sha256(data).hexdigest() != pin:
                    break
                with Image.open(BytesIO(data)) as image:
                    self.legacy[str(grade)] = image.convert("RGB")
        return self.legacy if len(self.legacy) == 5 else {}

    def _read_generated(self, crop, templates):
        from core.student_star_slots import SIZES, StarSlotBank
        if set(templates) != {"1", "2", "3", "4", "5"}:
            return None, 0.0, "incomplete_star_bank"
        size = crop.size
        reference = min(SIZES, key=lambda pair: abs(pair[0] - size[0]))
        if reference not in self.slot_banks:
            self.slot_banks[reference] = StarSlotBank(templates, reference)
        bank = self.slot_banks[reference]
        if size == reference:
            return bank.read(crop)
        # Only the crop is resampled. Never interpolate class scores or slot votes.
        with crop.resize(reference, Image.Resampling.LANCZOS) as scaled:
            return bank.read(scaled)

    def recognize_menu(self, frame):
        crop = ratio_crop(frame, self.regions["student_star_region"])
        try:
            templates = self._bank()
            within_sheet_range = (1280 <= frame.width <= 2560 and
                                  abs(frame.height - frame.width * 9 / 16) <= 1)
            if self.generated and within_sheet_range:
                value, score, note = self._read_generated(crop, templates)
                # Float32 normalized correlation can exceed unity on an exact match.
                confidence = min(1.0, max(0.0, score))
                return {"student_star": Observation(value, confidence, "ok" if value else "uncertain",
                                                    "star_tab_template", note)}
            if self.generated:
                templates = self._legacy_bank()
            with crop.convert("L") as gray:
                signal = ImageStat.Stat(gray)
            label, score, margin = StudentWeaponRecognizer._rank(crop, templates)
            confirmed = (label in {"1", "2", "3", "4", "5"} and score >= rt.value("student.star.tab.score") and margin >= rt.value("student.star.tab.margin")
                         and signal.mean[0] >= 80 and signal.stddev[0] >= 12)
            return {"student_star": Observation(int(label) if confirmed else None, score,
                    "ok" if confirmed else "uncertain", "star_tab_template",
                    f"label={label};margin={margin:.6f}")}
        finally:
            crop.close()

    def resolve(self, observations, independent_weapon, menu, target, cancel):
        previous = observations.get("student_star")
        if previous is not None and previous.source == "panel_value_conflict":
            return {"student_star": previous}
        # Only a direct flag observation qualifies. Never consume a star-derived gate
        # or inferred weapon level/star values, even if their values look plausible.
        if (independent_weapon is not None and independent_weapon.status == "ok"
                and independent_weapon.source == "basic_weapon_state_template"
                and independent_weapon.value in self.UNLOCKED_STATES):
            inferred = Observation(5, independent_weapon.confidence, "inferred",
                                   "independent_weapon_flag", f"weapon_state={independent_weapon.value}")
            return {"student_star": merge_observation(previous, inferred)}
        if previous is not None and previous.confirmed:
            return {"student_star": previous}
        if menu is None:
            return {"student_star": previous} if previous is not None else {}
        return read_panel_fields(menu, "star", target, cancel, observations, ("student_star",),
                                 self.recognize_menu, attempts=1)

    def close(self):
        for image in (self.templates or {}).values():
            image.close()
        self.templates = None
        self.slot_banks.clear()
        for image in (self.legacy or {}).values():
            image.close()
        self.legacy = None
        self.generated = False
