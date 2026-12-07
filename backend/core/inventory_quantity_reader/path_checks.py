"""Checks on a quantity read's own glyph path, after the strip search (⑲ ①, CM 12-02 07:20).

The Unity tester sweep found real-form misreads the strip search accepts when item art lies under the quantity
(R-72's kind: art taken for glyphs, and its mirror: a glyph left out). Over every bag icon with the game's real
lengths (5,195 cards, VC linear drawings) they were:
  x76 -> x276, x40 -> x740, x7 -> x427   the art left of the quantity became the prefix and the real x was read as a
                                         digit that fits it badly, while the x template fits that very place
  x69 -> x1                              a path holding glyphs far off their templates
  x9233 -> x923                          the last glyph stayed out of the line support; the path stops a glyph short
                                         of the label's right end
The label is right-pivoted, so in a column-fitted list its right end sits a fixed few pixels before the strip end
whatever the length, as long as the strip ends inside the next card. The last column's strip ends at the card's
own edge, beyond which lies the list's dark margin in the quantity colour; there the gap is measured to where that
margin begins. Each check reads only the strip pixels and the path the search returned (no other candidate, no
quantity, no catalogue). A failed check turns the read into an unread one, which goes to the detail check like
every unread quantity.
"""
import numpy as np

from . import rtl_layout as base
from .prefix_strokes import MIN_SHARE, glyph_colour, x_support
from .rtl_geometry import density

# Right reads stayed at or below 0.415 (5,173 VC cards) and 0.48 (4,079 recorded live reads). The 61 live reads
# above 0.6 are misreads: a glyph read beyond the label's end, or a final 0 whose lower right meets the diagonal
# shading at the card's lower right, read as 1, 5 or 6.
MAX_GLYPH_LOSS = .6
# A digit step is the real prefix read as a digit when the x template, at that digit's own pen position, fits on its
# own (loss at most X_FITS, its strong strokes showing the glyph colour as R-72 asks) and better than the digit by at
# least X_MARGIN. Misreads: x 0.05 - 0.17 and 0.20 - 0.47 better; right reads: x 0.32 or more.
X_FITS = .25
X_MARGIN = .12
# Path right end to the strip's label end (px, label_end). Column-fitted strips: right reads 2 - 6 (VC drawings)
# and 2 - 10 (recorded live reads, 650), a glyph left out 14 or more (VC) and 16 - 17 (recorded: x789 read as x78,
# x334 as x33). A strip without a fit ends at the crop edge, where the label's end lies further in: recorded live
# reads (4,079) end 0 - 30 px before it, so only a path stopping more than GAP_LEGACY px short counts as cut there.
GAP_FITTED = 12
GAP_LEGACY = 34
# A strip that ends in a dark margin (at least EDGE_COLUMNS trailing columns whose glyph-colour share over the
# path's rows exceeds EDGE_SHARE: the list's margin beyond the last card) is measured to where the margin begins.
EDGE_COLUMNS = 3
EDGE_SHARE = .6


def path_of(result):
    """The candidate path behind the read text, or None."""
    text = result.get('text')
    if not text:
        return None
    return next((c for c in result.get('candidates') or () if c.get('text') == text), None)


def check(rgb, result, fitted=False):
    """The reason this read must not stand as a quantity, or None (also None when no path is kept).

    fitted: the strip ends where the list's column fit put it (RtlQuantityReader.read's right)."""
    path = path_of(result)
    steps = path.get('steps') if path else None
    if not steps:
        return None
    if max(float(step['loss']) for step in steps) > MAX_GLYPH_LOSS:
        return 'quantity_glyph_off_template'
    rgb = np.asarray(rgb)
    mask = glyph_colour(rgb)
    q = density(rgb)[0]
    from .rtl_reader import Scores  # the search's own placement scorer
    scores = Scores(q)
    for step in steps:
        if step['char'] not in '0123456789' or 'anchor' not in step:
            continue
        origin = step['y'] - base.PREP[step['char']]['top']
        for dy in (-1, 0, 1):
            placed = scores(q, 'x', step['anchor'], origin + dy)
            if placed is None or placed['loss'] > X_FITS or placed['loss'] + X_MARGIN > float(step['loss']):
                continue
            count, total = x_support(mask, placed)
            if count >= MIN_SHARE * total:
                return 'quantity_prefix_inside_read'
    boxes = [step['input_box'] for step in steps if step.get('input_box')]
    if boxes:
        right = max(int(box[2]) for box in boxes)
        top = max(0, min(int(box[1]) for box in boxes))
        bottom = min(mask.shape[0], max(int(box[3]) for box in boxes))
        if label_end(mask[top:bottom], right) - right > (GAP_FITTED if fitted else GAP_LEGACY):
            return 'quantity_glyph_after_read'
    return None


def label_end(rows, right):
    """Where the strip's label area ends (px): the strip end, or where a dark margin the strip ends in begins.

    rows: the glyph-colour mask over the path's rows. Never left of the path's own right end."""
    width = rows.shape[1]
    share = rows.mean(axis=0) if rows.shape[0] else np.zeros(width)
    end = width
    while end > max(0, right) and share[end - 1] > EDGE_SHARE:
        end -= 1
    return end if width - end >= EDGE_COLUMNS else width
