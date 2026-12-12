"""R-108 (next-version candidate; isolated tree only - the scanner stays frozen until 1.0.1 ships).

The '+' the game appends to the basic and enhanced skill kind labels of the student basic screen (card 2
'basic skill+', card 3 'enhanced skill+'), checked against R-83 (CM 2026-12-01 18:35; Lead scanner-rules R-83):
basic '+' exactly when the favorite gear is T2 or higher, enhanced '+' exactly when the exclusive weapon has two
stars or more. EX and sub names never get one.

How it is read. The game appends '+' and centres the whole label again, so BOTH ink edges of the label move (VC r108
front work: 467-514 other name pixels change together with the '+'). At 1280x720 the left edge moves about 4.8 px
and the right edge about 3.9 px. Each edge is classified on its own against its two expected positions; a card is
'+' or no '+' only when both edges land in the same class. A faint or covered '+' cannot pass as 'no +': the left
edge still says '+'. Covered, dimmed, locked or empty cards, a label of another length or language and stray marks
are unknown. No template and no new asset: the label is a fixed Korean text on the white card. The icon badge
(Bg_Skill_Plus) is not used; see the R-108 hand-off for why.

Nothing here changes a stored skill value. A read that contradicts the stored favorite tier or weapon star adds one
'uncertain' row (review only, no correction). The favorite part (student_favorite_tier_reader) may turn a dot-only
'empty' into a read 'empty'; a basic '+' read vetoes that.
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from PIL import Image

from core import recognition_thresholds as rt
from core import student_favorite_tier_reader as favorite_label
from core.student_scan_recognizer import ratio_crop

NATIVE = (1280, 720)
# Left, top, right, bottom in frame pixels at 1280x720 around the kind labels of card 2 (basic) and card 3
# (enhanced). The label ink spans about 814-879 / 922-987 across and 324-340 down in both states.
BANDS_1280 = {"skill1": (806, 320, 888, 344), "skill2": (914, 320, 996, 344)}
CROP_KEYS = {"skill1": "r108_skill1_label", "skill2": "r108_skill2_label"}
REGIONS = {CROP_KEYS[name]: {"x1": box[0] / NATIVE[0], "y1": box[1] / NATIVE[1],
                             "x2": box[2] / NATIVE[0], "y2": box[3] / NATIVE[1]}
           for name, box in BANDS_1280.items()}
# Expected sub-pixel ink edges (left, right) at 1280x720 as read_label measures them. Start values: VC glyph metrics
# (MainFont_Bold 36 italic, spacing -2, 0.43243 px per unit) and the tester's '+' box (basic right 878.92, enhanced
# right 986.85). Runbook step 3 replaces them with the medians measured on the drawn frames before anything is judged.
EDGES_1280 = {
    "skill1": {"plus": (814.4, 878.9), "none": (819.2, 875.0)},
    "skill2": {"plus": (921.9, 986.9), "none": (926.7, 983.0)},
}
TINT = (73, 111, 143)          # kind label tint #496F8F (Lead spec, skills)
BORDER = 2                     # label ink in the outer two pixels of a band: something crosses the band
PLUS_ROWS = (326, 337)         # '+' glyph rows at 1280x720 (tester box 326.22-336.18): diagnostics only
PLUS_COLUMNS = 11              # '+' glyph width in pixels (10.39): diagnostics only
# R-83: the favorite tier and the weapon star from which the '+' shows (CharacterGearExcel Tier 2 LearnSkillSlot
# PublicSkill01; CharacterWeaponExcel LearnSkillSlot index 1 below the weapon star).
PLUS_FROM_FAVORITE_TIER = 2
PLUS_FROM_WEAPON_STAR = 2
SHADOW_ROWS = False            # True: also a shadow row for every read (diagnostic runs only)


@dataclass(frozen=True, slots=True)
class PlusRead:
    card: str                      # 'skill1' (basic) or 'skill2' (enhanced)
    value: bool | None             # True '+', False no '+', None unknown
    reason: str                    # 'plus', 'none' or why it is unknown
    left: float | None = None      # ink edges in 1280x720 frame pixels
    right: float | None = None
    paper: float = 0               # share of white card pixels in the band
    lit: bool = False              # the band shows the white card (not dimmed, covered or locked)
    shape: dict | None = None      # diagnostics only: the last glyph box as a cross


def crop_bands(frame: Image.Image) -> dict[str, Image.Image]:
    """The two label bands, cut from the full frame before the inherited crop method closes it. Never raises."""
    bands: dict[str, Image.Image] = {}
    try:
        for key, region in REGIONS.items():
            bands[key] = ratio_crop(frame, region)
    except Exception:
        for image in bands.values():
            image.close()
        return {}
    return bands


def _pixels(crop: Image.Image, size: tuple[int, int]) -> np.ndarray:
    rgb = crop.convert("RGB")
    try:
        if rgb.size == size:
            return np.asarray(rgb, dtype=np.int32)
        sized = rgb.resize(size, Image.Resampling.BOX)
        try:
            return np.asarray(sized, dtype=np.int32)
        finally:
            sized.close()
    finally:
        rgb.close()


def _shape(cover: np.ndarray, last: int, top: int) -> dict | None:
    """Diagnostics only (never decides): how much the last glyph box looks like a centred cross."""
    box = cover[PLUS_ROWS[0] - top:PLUS_ROWS[1] - top, max(0, last - PLUS_COLUMNS + 1):last + 1]
    rows, width = box.shape
    if rows < 5 or width < 5:
        return None
    middle = rows // 2
    arm = float((box[middle - 1:middle + 2].max(axis=0) > 0).mean())
    ends = np.concatenate((box[:middle - 1], box[middle + 2:]))
    centre = width // 2
    total = float(ends.sum())
    stem = float(ends[:, max(0, centre - 2):centre + 3].sum()) / total if total else None
    return {"arm_span": round(arm, 3), "stem_share": None if stem is None else round(stem, 3)}


def read_label(name: str, crop: Image.Image | None) -> PlusRead:
    """Read one kind label band ('skill1' or 'skill2')."""
    if crop is None:
        return PlusRead(name, None, "crop_missing")
    left0, top0, right0, bottom0 = BANDS_1280[name]
    pixels = _pixels(crop, (right0 - left0, bottom0 - top0))
    high, low = pixels.max(axis=2), pixels.min(axis=2)
    card = ((low >= rt.value("student.skill_plus.paper_min"))
            & (high - low <= rt.value("student.skill_plus.paper_spread")))
    paper = round(float(card.mean()), 4)
    if paper < rt.value("student.skill_plus.paper_share"):
        return PlusRead(name, None, "no_card", paper=paper)
    level = float(np.median(high[card]))
    dark = level - high
    marked = dark >= rt.value("student.skill_plus.ink_min")
    ink = marked & (pixels[..., 2] - pixels[..., 0] >= rt.value("student.skill_plus.ink_blue"))
    if float((marked & ~ink).mean()) > rt.value("student.skill_plus.foreign_share"):
        return PlusRead(name, None, "stray_ink", paper=paper, lit=True)
    if not ink.any():
        return PlusRead(name, None, "no_label", paper=paper, lit=True)
    if ink[:BORDER].any() or ink[-BORDER:].any() or ink[:, :BORDER].any() or ink[:, -BORDER:].any():
        return PlusRead(name, None, "crosses_band", paper=paper, lit=True)
    cover = np.clip(dark / (level - max(TINT)), 0, 1) * ink
    columns = cover.max(axis=0)
    used = np.flatnonzero(columns)
    first, last = int(used[0]), int(used[-1])
    left = left0 + first + 1 - float(columns[first])
    right = left0 + last + float(columns[last])
    tolerance = rt.value("student.skill_plus.edge_tolerance")
    sides = []
    for side, edge in enumerate((left, right)):
        near = [state for state, edges in EDGES_1280[name].items() if abs(edge - edges[side]) <= tolerance]
        sides.append(near[0] if len(near) == 1 else None)
    state = sides[0] if sides[0] is not None and sides[0] == sides[1] else None
    return PlusRead(name, None if state is None else state == "plus", state or "edges_disagree",
                    round(left, 2), round(right, 2), paper, True, _shape(cover, last, top0))


def read_cards(images) -> dict[str, PlusRead]:
    """Both cards from a crop dictionary (missing bands read as 'crop_missing')."""
    return {name: read_label(name, images.get(key)) for name, key in CROP_KEYS.items()}


def expected_plus(name: str, observations) -> bool | None:
    """What R-83 says the card must show, from the stored reads; None when they do not settle it."""
    if name == "skill1":
        favorite = observations.get("equip4")
        if favorite is None:
            return None
        if favorite.status == "skipped" and favorite.source == "favorite_metadata":
            return False                          # no favorite gear for this student on KR
        if not favorite.confirmed:
            return None
        if favorite.value in ("empty", "love_locked"):
            return False                          # nothing equipped (the two favorite values, recognizer 1965 / 1980)
        value = favorite.value
        if isinstance(value, str) and value[:1] == "T" and value[1:].isdigit():
            return int(value[1:]) >= PLUS_FROM_FAVORITE_TIER
        return None
    if name == "skill2":
        state = observations.get("weapon_state")
        if state is None or not state.confirmed:
            return None
        if state.value in ("weapon_locked", "no_weapon_system"):
            return False
        star = observations.get("weapon_star")
        if state.value != "weapon_equipped" or star is None or not star.confirmed or type(star.value) is not int:
            return None
        return star.value >= PLUS_FROM_WEAPON_STAR
    return None


def _mismatch(name: str, read: PlusRead, expected: bool, observations) -> dict:
    if name == "skill1":
        favorite = observations.get("equip4")
        field, card = "equip4", "basic"
        stored = f"favorite={None if favorite is None else favorite.value}"
    else:
        state, star = observations.get("weapon_state"), observations.get("weapon_star")
        field = "weapon_star" if state is not None and state.value == "weapon_equipped" else "weapon_state"
        card = "enhanced"
        stored = (f"weapon_state={None if state is None else state.value};"
                  f"weapon_star={None if star is None else star.value}")
    shows = "shows" if read.value else "does not show"
    return {"field": field, "status": "uncertain", "source": "r83_skill_plus_mismatch", "confidence": None,
            "note": f"R-83: the {card} skill name {shows} '+' but {stored}",
            "details": {"card": name, "plus": read.value, "expected_plus": expected,
                        "left": read.left, "right": read.right}}


def _shadow(name: str, read: PlusRead, expected: bool | None) -> dict:
    return {"field": name, "status": "shadow", "source": "skill_plus_shadow", "confidence": None,
            "note": f"plus={read.value};reason={read.reason};expected={expected}",
            "details": {"left": read.left, "right": read.right, "paper": read.paper, "shape": read.shape}}


def apply_r108(crops, observations) -> list[dict]:
    """R-108 while the crops are open: both '+' reads, the favorite label place and the R-83 check.

    Returns evidence rows: 'uncertain' only on an R-83 mismatch (the caller marks the candidate for review), shadow
    rows only with SHADOW_ROWS. May replace a dot-only 'equip4' with a read 'empty' (decide_empty) unless the basic
    card reads '+'. Never raises: an optional read must not break a production scan (the name shadow's rule).
    """
    try:
        images = getattr(crops, "images", None) or {}
        reads = read_cards(images)
        place = favorite_label.read_place(images.get(favorite_label.PLACE_KEY))
        decided = favorite_label.decide_empty(observations.get("equip4"), observations.get("bond_rank"), place,
                                              reads["skill1"].lit)
        if decided is not None and reads["skill1"].value is True:
            decided = None                        # a basic '+' says T2: keep the dot-only review, report the clash
        view = dict(observations)
        if decided is not None:
            view["equip4"] = decided
        rows = []
        for name, read in reads.items():
            expected = expected_plus(name, view)
            if read.value is not None and expected is not None and read.value != expected:
                rows.append(_mismatch(name, read, expected, view))
            elif SHADOW_ROWS and read.reason != "crop_missing":
                rows.append(_shadow(name, read, expected))
        if SHADOW_ROWS and place is not None:
            rows.append(favorite_label.shadow_row(place, view.get("equip4")))
    except Exception:
        return []
    if decided is not None:
        observations["equip4"] = decided
    return rows
