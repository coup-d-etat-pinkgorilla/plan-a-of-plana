"""Read the separate tier caption printed on the equipped card."""

from hashlib import sha256
from io import BytesIO

import numpy as np
from PIL import Image, ImageFilter

from core import recognition_thresholds as rt
from core.student_equipment_tier_sheet import registered


def unit(array):
    flat = array.astype(float).ravel()
    flat -= flat.mean()
    return flat / max(np.linalg.norm(flat), 1e-12)


ASSET = 'templates/generated/student_equipment/menu_card_glyphs.png'
LENGTH = 16884
DIGEST = '34a2f455a2836b01f073cb04274096ebfc7a743049e66a9fb8b284b71c42fa47'
SIZES = [
    (44, 33),
    (50, 34),
    (50, 35),
    (50, 33),
    (51, 34),
    (50, 35),
    (52, 33),
    (50, 35),
    (50, 35),
    (74, 35),
    (15, 23),
    (13, 22),
    (15, 22),
    (14, 23),
    (17, 22),
    (15, 23),
    (15, 23),
    (14, 22),
    (15, 23),
    (15, 23),
]


def teal(image):
    r, g, b = np.moveaxis(np.asarray(image.convert("RGB"), dtype=float), -1, 0)
    contrast = b - r
    return np.where(abs(g - r - 0.70 * contrast) < 20, np.clip(contrast / 173, 0, 1), 0)


def components(mask):
    pending = set(zip(*np.where(mask)))
    while pending:
        start = pending.pop()
        blob, todo = [start], [start]
        while todo:
            y, x = todo.pop()
            for point in ((y - 1, x), (y + 1, x), (y, x - 1), (y, x + 1)):
                if point in pending:
                    pending.remove(point)
                    blob.append(point)
                    todo.append(point)
        yield blob


def separate_digits(ink, long_label):
    h, w = ink.shape
    yy, xx = np.indices(ink.shape)
    # An italic stroke moves left toward the baseline. Compare column occupancy after deskewing.
    column = np.rint(xx + 0.2 * (yy - (h - 1) / 2)).astype(int)

    def boundary(lo, hi):
        boundaries = range(round(w * lo), round(w * hi) + 1)
        return min(
            boundaries,
            key=lambda k: (ink[column == k].sum(), abs(k - w * (lo + hi) / 2)),
        )

    cuts = (
        [boundary(0.24, 0.43), boundary(0.55, 0.76)]
        if long_label
        else [boundary(0.35, 0.61)]
    )
    glyphs = []
    for left, right in zip(cuts, [*cuts[1:], w + 4]):
        piece = np.where((column > left) & (column <= right), ink, 0)
        y, x = np.where(piece > 0.55)
        if not len(x) or not np.ptp(x) or not np.ptp(y):
            return ()
        with (
            Image.fromarray(
                piece[y.min() : y.max() + 1, x.min() : x.max() + 1].astype("float32")
            ) as digit,
            digit.resize((20, 24), Image.Resampling.BILINEAR) as fixed,
        ):
            glyphs.append(unit(np.array(fixed)))
    return tuple(glyphs)


def normalize(ink, mask):
    if not mask.any():
        return None
    y, x = np.where(mask)
    # Retain antialiased neighbors of the letter, suppress separate border and icon pixels.
    padded = np.pad(mask, 1)
    around = np.logical_or.reduce(
        [
            padded[j : j + mask.shape[0], i : i + mask.shape[1]]
            for j in range(3)
            for i in range(3)
        ]
    )
    ink = np.where(around, ink, 0)[y.min() : y.max() + 1, x.min() : x.max() + 1]
    h, w = ink.shape
    aspect = w / h
    if not 0.85 <= aspect <= 2.7:
        return None
    # Source glyph boxes at 1440p have aspect 1.30–1.55 for T1–T9 and 2.09 for T10.
    # One extra vertical sample on a 13 px glyph should not stretch its digit sideways.
    width = 51 if aspect > 1.8 else 36
    pieces = separate_digits(ink, width == 51)
    if not pieces:
        return None
    result = np.zeros((28, 76), dtype=float)
    with (
        Image.fromarray(ink.astype("float32")) as source,
        source.resize((width, 24), Image.Resampling.BILINEAR) as resized,
    ):
        result[2:26, 2 : 2 + width] = resized
    # The shared T is a presence check. Rank using the region where the digits differ.
    return width, unit(result[:, :16]), unit(result[:, 16 : width + 2]), pieces


def card_glyphs(frame, slot):
    # Measured on the 720p growth card only. Use a fixed strip; don't search the game screen.
    if frame.size != (1280, 720) or slot not in (1, 2, 3):
        return None
    y = (233, 354, 474)[slot - 1]
    with frame.crop((81, y - 1, 116, y + 14)) as crop:
        ink = teal(crop)
    mask = np.zeros(ink.shape, dtype=bool)
    for blob in components(ink > 0.55):
        ys, xs = np.asarray(blob).T
        if len(blob) >= 22 and xs.max() - xs.min() >= 4 and ys.max() - ys.min() >= 8:
            mask[ys, xs] = True
    return normalize(ink, mask)


def rank(frame, slot, bank):
    glyph = card_glyphs(frame, slot)
    if glyph is None:
        return None, 0.0, 0.0
    width, prefix, digits, pieces = glyph
    scores = sorted(
        (
            (min(float(ref[1] @ prefix), float(ref[2] @ digits)), name)
            if ref[0] == width
            else (0.0, name)
            for name, ref in bank.items()
        ),
        reverse=True,
    )
    if width == 51:
        # T10 is the only legal two-digit tier. Its length alone cannot establish either digit.
        score, gap = scores[0][0], scores[0][0] - scores[1][0]
        for piece, expected in zip(pieces, "10", strict=True):
            ranks = sorted(
                ((float(ref[3][-1] @ piece), name[-1]) for name, ref in bank.items()),
                reverse=True,
            )
            if ranks[0][1] != expected:
                return None, 0.0, 0.0
            score = min(score, ranks[0][0])
            gap = min(gap, ranks[0][0] - ranks[1][0])
        return scores[0][1], score, gap
    return scores[0][1], scores[0][0], scores[0][0] - scores[1][0]


def feature(ink):
    y, x = np.where(ink > 0.45)
    if not len(x) or np.ptp(y) < 6 or np.ptp(x) < 1:
        return None
    body = ink[y.min() : y.max() + 1, x.min() : x.max() + 1]
    with (
        Image.fromarray(np.uint8(np.rint(body * 255))) as original,
        original.resize((16, 24), Image.Resampling.BILINEAR) as out,
        out.filter(ImageFilter.GaussianBlur(1.0)) as averaged,
    ):
        return unit(np.array(averaged))


def read_card_level(frame, slot, bank):
    y = (166, 287, 407)[slot - 1]
    with frame.crop((109, y, 134, y + 14)) as crop:
        rgb = np.asarray(crop.convert("RGB"), float)
    ink = np.clip((rgb.min(axis=2) - 226) / 29, 0, 1)
    yy, xx = np.indices(ink.shape)
    pos = xx + 0.25 * (yy - 6)
    rows = []
    for left in (2, 12):
        piece = np.where((pos >= left) & (pos < left + 10), ink, 0)
        mask = np.zeros(piece.shape, bool)
        for blob in components(piece > 0.45):
            ys, xs = np.asarray(blob).T
            if len(xs) >= 8 and np.ptp(ys) >= 4:
                mask[ys, xs] = True
        if not mask.any():
            return None
        # Remove isolated reflections, then undo the label's italic shear before glyph matching.
        plane = np.zeros_like(ink)
        for j, line in enumerate(np.where(mask, piece, 0)):
            plane[j] = np.interp(xx[j] - 0.25 * (j - 6), xx[j], line, left=0, right=0)
        src = feature(plane)
        if src is None:
            return None
        scores = sorted(((float(v @ src), k) for k, v in bank.items()), reverse=True)
        rows.append((scores[0][1], scores[0][0], scores[0][0] - scores[1][0]))
    return rows


class EquipmentCardTiers:
    def __init__(self, cards, level_digits, tiers):
        self.cards = cards
        self.level_digits = level_digits
        blur = ImageFilter.GaussianBlur(0.7)
        self.smooth = {
            slot: {
                key.split(":")[1]: [values[0].filter(blur)]
                for key, values in tiers.items()
                if key.startswith(f"{slot}:")
            }
            for slot in (1, 2, 3)
        }

    @classmethod
    def load(cls, catalog, tiers):
        if not registered(
            catalog, "student-equipment-generated-card-glyphs", ASSET, LENGTH, DIGEST
        ):
            return None
        try:
            with catalog.resolve(ASSET).open("rb") as stream:
                raw = stream.read(LENGTH + 1)
        except OSError:
            return None
        if len(raw) != LENGTH or sha256(raw).hexdigest() != DIGEST:
            return None
        cards, level_digits = {}, {}
        with Image.open(BytesIO(raw)) as image:
            x = 0
            for index, (w, h) in enumerate(SIZES, 1):
                with image.crop((x, 0, x + w, h)) as glyph:
                    if index <= 10:
                        ink = teal(glyph)
                        cards[f"T{index}"] = normalize(ink, ink > 0.55)
                    else:
                        with glyph.convert("L") as gray:
                            level_digits[str(index - 11)] = feature(
                                np.asarray(gray, dtype=float) / 255
                            )
                x += w
        return cls(cards, level_digits, tiers)

    def confirm(self, frame, slot, crop, first, cells, rank_templates):
        from core.student_equipment_recognizer import equipment_level_matches_tier

        if frame.size != (1280, 720) or slot not in self.smooth or first[2] <= 0:
            return None
        if len(cells) != 2 or any(
            d not in tuple("0123456789")
            or score < rt.value("student.equipment.d2.independent_digit_floor")
            or gap < rt.value("student.equipment.d2.digit_margin")
            for d, score, gap in cells
        ):
            return None
        level = int("".join(c[0] for c in cells))
        if not equipment_level_matches_tier(level, first[0]) or (
            first[0] == "T10" and level != 70
        ):
            return None
        with (
            crop.convert("L") as gray,
            gray.filter(ImageFilter.GaussianBlur(0.7)) as smoothed,
        ):
            second = rank_templates(smoothed, self.smooth[slot])
        if (
            second[0] != first[0]
            or second[1] < rt.value("student.equipment.menu.tier.score")
            or second[2] <= 0
        ):
            return None
        card = rank(frame, slot, self.cards)
        if (
            card[0] != first[0]
            or card[1] < rt.value("student.equipment.direct_tier.score")
            or card[2] < rt.value("student.equipment.direct_tier.margin")
        ):
            return None
        left = read_card_level(frame, slot, self.level_digits)
        if not left or any(
            digit != other[0]
            or score < rt.value("student.equipment.d2.independent_digit_floor")
            or gap < rt.value("student.equipment.d2.digit_margin")
            for (digit, score, gap), other in zip(left, cells, strict=True)
        ):
            return None
        return (
            card[0],
            level,
            min(card[1], second[1]),
            min(c[1] for c in (*cells, *left)),
        )
