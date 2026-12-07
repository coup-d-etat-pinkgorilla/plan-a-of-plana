"""Bounded first-page equipment row geometry from observed gutter positions.

This changes coordinates only. It neither reads selection colours nor changes
recognition thresholds, item identities, quantities, or coverage decisions.
"""
from dataclasses import dataclass
from math import floor, isfinite


class GridGeometryError(ValueError):
    """The observed rows cannot safely identify the first-page grid."""


@dataclass(frozen=True)
class GridFit:
    origin: float
    pitch: float
    slots: tuple[dict[str, float], ...]
    exact_pixel_fit: bool = False


def fit_equipment_grid(base, tops, height, *, pixel_edges=False, sparse_item=False):
    """Return a small verified geometry correction, or None for sparse/legacy grids.

    Four consecutive gutters constrain both spacing and phase. Bounds are in
    native 720px coordinates: 1px fit residual, 3px origin shift and 5% pitch
    change. Missing/extra rows, large changes and non-first-page phases fail
    closed. Within 1px of the legacy pitch, retain the exact legacy regions.
    """
    if len(base) < 10 or (len(tops) < 4 and not sparse_item):
        return None
    if height <= 0 or len(base) % 5:
        raise GridGeometryError('invalid grid dimensions')
    scale = height / 720
    old_origin = base[0]['y1'] * height
    old_pitch = (base[5]['cy'] - base[0]['cy']) * height
    if not isfinite(old_pitch) or old_pitch <= 0:
        raise GridGeometryError('invalid reference pitch')
    if any(not isfinite(y) for y in tops) or any(b <= a for a, b in zip(tops, tops[1:])):
        raise GridGeometryError('unordered gutter positions')
    if len(tops) < 4:
        # Five KR item filters measured at 720p shared this first-page layout.
        # Retain the measured layout only if each available gutter agrees.
        origin, pitch = 158.50 * scale, 98.40 * scale
        if (abs(origin - old_origin) > 3 * scale or abs(pitch / old_pitch - 1) > .05
                or any(abs(y - origin - row * pitch) > scale for row, y in enumerate(tops, 1))):
            raise GridGeometryError('sparse item gutters disagree with first-page layout')
        return _project_grid(base, height, old_origin, old_pitch, origin, pitch)
    leading_edge = None
    if (pixel_edges and height > 720 and len(tops) == 6
            and all(type(y) is int for y in tops) and abs(tops[0] - old_origin) <= scale):
        # The expanded equipment viewport can expose the first tile's top as
        # well as the five normal gutters. Reserve it as an independent check.
        leading_edge, tops = tops[0], tops[1:]
    first_row = round((tops[0] - old_origin) / old_pitch)
    if first_row != 1:
        raise GridGeometryError('first complete gutter is not row one')
    n = len(tops)
    mean_i = (n - 1) / 2
    mean_y = sum(tops) / n
    pitch = sum((i - mean_i) * (y - mean_y) for i, y in enumerate(tops)) / sum(
        (i - mean_i) ** 2 for i in range(n)
    )
    origin = mean_y - (mean_i + first_row) * pitch
    residual = max(abs(y - origin - (i + first_row) * pitch) for i, y in enumerate(tops))
    origin_delta = abs(origin - old_origin)
    if (pixel_edges and n >= 5 and all(isinstance(y, int) for y in tops)
            and 3 * scale < origin_delta <= 3 * scale + .5
            and residual <= min(.5, scale) and abs(pitch / old_pitch - 1) <= .05):
        # Gutter rows are reported in whole pixels. At the existing origin bound,
        # intersect the pitches that would rasterize back to every observed row.
        boundary = old_origin + (3 * scale if origin > old_origin else -3 * scale)
        low = max(.95 * old_pitch, max((y - .5 - boundary) / i for i, y in enumerate(tops, 1)))
        high = min(1.05 * old_pitch, min((y + .5 - boundary) / i for i, y in enumerate(tops, 1)))
        if low < high:
            bounded_pitch = (low + high) / 2
            if (abs(bounded_pitch - old_pitch) > scale and
                    all(round(boundary + i * bounded_pitch) == y for i, y in enumerate(tops, 1))):
                pitch, origin = bounded_pitch, boundary
                origin_delta = 3 * scale
                residual = max(abs(y - origin - i * pitch) for i, y in enumerate(tops, 1))
    if leading_edge is not None and abs(leading_edge - origin) > scale:
        raise GridGeometryError('visible top edge disagrees with the grid fitted from later rows')
    if residual > scale or abs(pitch / old_pitch - 1) > .05 or origin_delta > 3 * scale:
        raise GridGeometryError('gutter geometry exceeds correction bounds')
    if abs(pitch - old_pitch) <= scale:
        return None
    exact_pixel_fit = (pixel_edges and n >= 5 and all(isinstance(y, int)
                       and round(origin + i * pitch) == y for i, y in enumerate(tops, 1)))
    return _project_grid(base, height, old_origin, old_pitch, origin, pitch, exact_pixel_fit)


def _project_grid(base, height, old_origin, old_pitch, origin, pitch, exact_pixel_fit=False):
    slots = []
    for index in range(len(base)):
        slot = dict(base[index % 5])
        for key in ('y1', 'y2', 'cy'):
            slot[key] = (origin + (index // 5) * pitch +
                         (slot[key] * height - old_origin) * pitch / old_pitch) / height
        slots.append(slot)
    return GridFit(origin / height, pitch / height, tuple(slots), exact_pixel_fit)


# R-82: the list's outer grey gutters in the legacy (September) client at 1280 px wide: the first pixel column
# after the left band and the first column of the right band, measured on the tracked F10 frames with the row
# gutters' grey (198-210), a pixel column counting when at least COLUMN_GREY_RATIO of the list viewport's rows are
# grey (debug/mmc_r82_20261130/tools/column_gutters.py; gate 16 live used the same rule). The legacy column regions
# belong to these edges; a band must be measured by the same rule to compare (near a card edge a stricter ratio
# moves the edge by up to 4 px).
LEGACY_LIST_EDGES = {'equipment': (692.0, 1236.0), 'item': (695.0, 1238.0)}
COLUMN_GREY_RATIO = .6
# ⑱ (CM 12-01 15:50): with a card to the right, a quantity strip ends STRIP_MARGIN px before that card's tier-plate
# outline, not its glyph. In the legacy scale the outline's left edge lies OUTLINE_LEGACY px left of the card's
# centre (TierBG -118 units and its outline), fitted to XB's gate-17 live outlines x 908 / 1014 / 1120 (the right
# neighbours of columns 2-4, debug/xb_g17_live_20261201): the fit predicts them within 0.3 px. Gate 17 live read
# 289 as 28971 with that outline 4 px inside the strip.
OUTLINE_LEGACY = 54.4
STRIP_MARGIN = 3


@dataclass(frozen=True)
class ColumnFit:
    """The list's measured edges against the legacy ones; x() maps a legacy x (px) into the measured columns."""
    left: float
    right: float
    legacy_left: float
    legacy_right: float
    columns: tuple[tuple[float, float], ...]

    @property
    def scale(self):
        return (self.right - self.left) / (self.legacy_right - self.legacy_left)

    def x(self, legacy_x):
        return self.left + (legacy_x - self.legacy_left) * self.scale

    def strip_right(self, column, crop_width):
        """End (crop px, exclusive) of a legacy crop's quantity strip in the measured columns.

        With a card to the right, the strip stops STRIP_MARGIN px before that card's tier-plate outline (its first
        pixel, rounded down): the outline, not only the glyph, must stay out (gate 17 live). The last column ends
        at its own slot's measured right edge. Never beyond the crop.
        """
        x1, x2 = self.columns[column]
        if column + 1 < len(self.columns):
            end = floor(self.x(sum(self.columns[column + 1]) / 2 - OUTLINE_LEGACY)) - STRIP_MARGIN
        else:
            end = round(self.x(x2))
        return max(1, min(int(crop_width), end - round(x1)))

    def agrees(self, other, tolerance=1.0):
        return (other is not None and abs(self.left - other.left) <= tolerance
                and abs(self.right - other.right) <= tolerance)

    def box(self, region, width, height):
        """R-90 (CM 12-03 16:45 ①): a slot region's pixel box with its x edges in the measured columns, y unchanged.

        The cut the tile bank reads an item from: compare90's `product_columns` box (debug/mmc_r90_20261203), on
        which XB's live tech notes / presents first pages ranked the truth first in 98 of 100 against 23 on the
        legacy cut, with no wrong identity over the bank gate.
        """
        return (round(self.x(width * float(region['x1']))), round(height * float(region['y1'])),
                round(self.x(width * float(region['x2']))), round(height * float(region['y2'])))

    def describe(self):
        return dict(left=self.left, right=self.right, legacy_left=self.legacy_left,
                    legacy_right=self.legacy_right, scale=round(self.scale, 6))


# R-90: what one frame says about the list's columns (measure_list_columns).
COLUMNS_FITTED, COLUMNS_LEGACY, COLUMNS_UNMEASURED = 'fitted', 'legacy', 'unmeasured'


def measure_list_columns(source, bands, width, columns):
    """R-90: fit_list_columns' rule with its two None outcomes told apart: (state, ColumnFit or None).

    COLUMNS_FITTED with the fit; COLUMNS_LEGACY when both measured edges lie within one pixel of the legacy ones
    (the legacy columns are right); COLUMNS_UNMEASURED for every other failure (no edge, a band between the edges,
    a width change over 5%, an unknown source) - e.g. a one-row list whose last card does not reach the fifth
    column, where the empty slots merge into the right band (activity reports, 4 cards).
    """
    if source not in LEGACY_LIST_EDGES or len(columns) != 5 or width <= 0:
        return COLUMNS_UNMEASURED, None
    scale = width / 1280
    legacy_left, legacy_right = (edge * scale for edge in LEGACY_LIST_EDGES[source])
    wide = [(first, last) for first, last in bands if last - first + 1 >= 3 * scale]
    lefts = [last + 1 for first, last in wide if abs(last + 1 - legacy_left) <= 8 * scale]
    if not lefts:
        return COLUMNS_UNMEASURED, None
    left = max(lefts)
    rights = [first for first, last in wide if abs(first - legacy_right) <= 16 * scale and first > left]
    if not rights:
        return COLUMNS_UNMEASURED, None
    right = min(rights)
    if any(first < right and last >= left for first, last in wide):
        return COLUMNS_UNMEASURED, None
    left, right = float(left), float(right)
    if abs(left - legacy_left) <= scale and abs(right - legacy_right) <= scale:
        return COLUMNS_LEGACY, None
    if not .95 <= (right - left) / (legacy_right - legacy_left) <= 1.05:
        return COLUMNS_UNMEASURED, None
    return COLUMNS_FITTED, ColumnFit(left, right, legacy_left, legacy_right,
                                     tuple((float(a), float(b)) for a, b in columns))


def fit_list_columns(source, bands, width, columns):
    """Column correction from the list's two outer grey bands, or None to keep the legacy columns.

    bands are (first, last) inclusive pixel columns of gutter grey around the grid; columns are the five legacy
    (x1, x2) slot edges in px. Bands at least 3 px wide count. The left edge is the end of the one nearest the
    cards among those ending within 8 px of the legacy left edge, the right edge the start of the one nearest the
    cards among those starting within 16 px (1280-px units) of the legacy right edge (gate 16 live: the right grey
    is split, 1225-1230 / 1232-1238 / 1248-1251). No other such band may lie between the two edges, and the list
    width may change by 5% at most. Within one pixel of both legacy edges the legacy columns stay exactly (None).
    Every other case keeps them too. measure_list_columns says which of the two a None was.
    """
    return measure_list_columns(source, bands, width, columns)[1]
