"""Observed glyph-colour strokes under an adopted leading x (R-72).

Template scores only rank glyphs against each other. On a blank stretch every
template fits badly, and the thin x can still rank first; the prefix guards then
pass it because they check where the template lies, not what the pixels show.
This module counts the strip pixels that actually have the quantity glyph colour
under the x template's strong strokes. It reads no score, no other glyph and no
quantity, and it never changes a pixel.
"""
import numpy as np

from core.inventory_quantity_reader import rtl_layout as base
from core.inventory_quantity_reader.rtl_geometry import density

# A strong stroke pixel of the bundled x template (67 pixels at 1280x720).
STRONG = .25
# Share of those pixels that must show the glyph colour. Real leading x in 16,376
# recorded cards: 38-62/67. Unsupported x: 0/67 in both live misreads (T6 gloves
# 724, T6 hairpin 722), 19-21/67 in two recorded ones (x226 for 26, x246 for 46).
MIN_SHARE = .5


def glyph_colour(rgb):
    """The quantity glyph colour test the segmenters use: dense and on the ink line."""
    q, residual = density(rgb)
    return (q > .18) & (residual < 24)


def x_support(mask, placement):
    """(supported, total) strong x pixels at a template placement; outside pixels count as unseen."""
    t = base.PREP['x']['t']
    yy, xx = np.where(t > STRONG)
    gx, gy = xx + int(placement['x']), yy + int(placement['y'])
    inside = (gx >= 0) & (gy >= 0) & (gx < mask.shape[1]) & (gy < mask.shape[0])
    return int(mask[gy[inside], gx[inside]].sum()), int(len(xx))


def observed(s, placement):
    """True when enough of the x's strong strokes show the glyph colour in the strip."""
    # Product reads attach the strip's own glyph-colour mask. The bottom and
    # prefix segmenters' structural mask is the same test, so diagnostic callers
    # that pass one of those segments see the same answer.
    mask = s.get('glyph_colour')
    if mask is None:
        mask = s['structural'].astype(bool)
    count, total = x_support(mask, placement)
    return count >= MIN_SHARE * total, count, total
