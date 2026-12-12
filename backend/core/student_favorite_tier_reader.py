"""R-108 (next-version candidate; isolated tree only - the scanner stays frozen until 1.0.1 ships).

Is a tier label drawn in the favorite gear slot of the student basic screen?

The existing tier reader (StudentEquipmentRecognizer.read_favorite) says which tier a label shows, but it has no
'no label' answer: an orange dot with an unread tier becomes a dot-only 'empty' that always goes to review (R-73,
R-88). This module answers the missing question from the label's own colours.

- With a label (Normal face) the tier area is the tier plate with #0F88BC letters (Lead spec, favorite Label_Tier).
  The stock and generated tier templates are white with #0F88BC letters (favorite_font.png), so every pixel there
  lies on the line from white to #0F88BC: anti-aliasing mixes only those two colours.
- Without a label the candidate face dims the card with #00000080 (Normal_NotEquip/Dim) and Empty_Gear / Lock_Gear
  are dark plates: no pixel is plate-white and none is #0F88BC.
- The tier area is the same on both card plates (VC r108 front work: gearPlate p0/p1 differ in 0 pixels of the label
  place, one picture per tier across all 69 KR icons), so the card plate needs no handling of its own.

Which tier a label says is still read by the existing template reader; this module never names a tier.

decide_empty() turns a dot-only 'empty' into a read 'empty' only when the place shows no label, the skill cards show
the white card (the frame is not dimmed) and the bond has opened the favorite. The dot is never the proof (Lead R-76
(1)); it only selects the case. DECIDES_EMPTY is the CM switch for that one behaviour change.
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from PIL import Image

from core import recognition_thresholds as rt
from core.planning_growth_rules import FAVORITE_ITEM_UNLOCK_BOND_RANK
from core.student_scan_recognizer import Observation

PLACE_KEY = "basic_favorite_tier_region"       # the existing crop: (966, 616, 984, 631) at 1280x720
NATIVE_SIZE = (18, 15)                         # its size at 1280x720 (native_favorite_data.SIZES key)
PLATE = (255, 255, 255)
LETTERS = (15, 136, 188)                       # Label_Tier #0F88BC
SOURCE = "favorite_label_absent"
DECIDES_EMPTY = False                           # CM decision point (R-108): False keeps every dot-only empty in review


@dataclass(frozen=True, slots=True)
class PlaceRead:
    value: str | None          # 'label', 'no_label' or None (unknown)
    family: float              # share of pixels on the white to #0F88BC line
    plate: float               # share of plate-white pixels on that line
    letters: float             # share of letter-ink pixels on that line


def _pixels(crop: Image.Image) -> np.ndarray:
    rgb = crop.convert("RGB")
    try:
        if rgb.size == NATIVE_SIZE:
            return np.asarray(rgb, dtype=np.float64).reshape(-1, 3)
        sized = rgb.resize(NATIVE_SIZE, Image.Resampling.BOX)
        try:
            return np.asarray(sized, dtype=np.float64).reshape(-1, 3)
        finally:
            sized.close()
    finally:
        rgb.close()


def read_place(crop: Image.Image | None) -> PlaceRead | None:
    """'label', 'no_label' or unknown for the favorite tier area; None without a crop."""
    if crop is None:
        return None
    pixels = _pixels(crop)
    plate = np.asarray(PLATE, dtype=np.float64)
    toward = np.asarray(LETTERS, dtype=np.float64) - plate
    along = np.clip((pixels - plate) @ toward / (toward @ toward), 0, 1)
    residual = np.linalg.norm(pixels - (plate + along[:, None] * toward), axis=1)
    on_line = residual <= rt.value("student.favorite_label.family_residual")
    family = float(on_line.mean())
    plate_share = float((on_line & (along <= rt.value("student.favorite_label.plate_along"))).mean())
    letter_share = float((on_line & (along >= rt.value("student.favorite_label.letter_along"))).mean())
    if (family >= rt.value("student.favorite_label.present_family")
            and plate_share >= rt.value("student.favorite_label.present_plate")
            and letter_share >= rt.value("student.favorite_label.present_letters")):
        value = "label"
    elif (plate_share <= rt.value("student.favorite_label.absent_plate")
            and letter_share <= rt.value("student.favorite_label.absent_letters")):
        value = "no_label"
    else:
        value = None
    return PlaceRead(value, round(family, 4), round(plate_share, 4), round(letter_share, 4))


def dot_only(favorite: Observation | None) -> bool:
    """The equipment reader's 'empty' guessed from the orange dot alone (student_equipment_recognizer, equip4)."""
    return (favorite is not None and favorite.source == "equipment_empty_dot" and favorite.value == "empty"
            and favorite.status == "inferred")


def decide_empty(favorite: Observation | None, bond: Observation | None, place: PlaceRead | None,
                 lit: bool | None) -> Observation | None:
    """A read 'empty' for a dot-only favorite, or None (the dot-only review stays).

    Needs all of: DECIDES_EMPTY, a dot-only 'empty', a 'no_label' place, a lit frame (the basic skill card showed the
    white card) and a confirmed bond at or above the first favorite unlock rank.
    """
    if not DECIDES_EMPTY or not dot_only(favorite) or place is None or place.value != "no_label" or lit is not True:
        return None
    opened = FAVORITE_ITEM_UNLOCK_BOND_RANK[1]
    if bond is None or not bond.confirmed or type(bond.value) is not int or bond.value < opened:
        return None
    return Observation("empty", 1 - place.plate, "ok", SOURCE,
                       f"no tier label under the orange dot;family={place.family:.4f};plate={place.plate:.4f};"
                       f"letters={place.letters:.4f};bond={bond.value}")


def shadow_row(place: PlaceRead, favorite: Observation | None) -> dict:
    """Diagnostics row (only when student_skill_plus.SHADOW_ROWS): never a review, never primary evidence."""
    return {"field": "equip4", "status": "shadow", "source": "favorite_label_shadow", "confidence": None,
            "note": f"place={place.value};equip4={None if favorite is None else favorite.value}",
            "details": {"family": place.family, "plate": place.plate, "letters": place.letters}}
