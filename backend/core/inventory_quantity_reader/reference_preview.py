"""Read-only view of PrepProbe's exact seed normalization, never session samples."""
from .procedural_reader import EMS, SHEARS
from .prep_render import render_ink, grid_ink
from .separated_count import upright
from .init_pixels import tight

CHARACTERS = 'x0123456789K'


def variants():
    for em in EMS:
        for shear in SHEARS:
            yield (em, shear, None)
            for x in range(4):
                for y in range(4):
                    yield (em, shear, (x, y))


def reference(font_path, variant, char):
    """Same render -> upright -> tight pixels stored in PrepProbe.references."""
    if char not in CHARACTERS or len(char) != 1 or variant not in tuple(variants()):
        raise ValueError('unknown reference')
    em, shear, phase = variant
    ink = (render_ink(font_path, em, char, shear) if phase is None else
           grid_ink(font_path, em, char, shear, phase))
    with ink, upright(ink) as normalized:
        result = tight(normalized)
    if result is None:
        raise ValueError('empty reference')
    return result
