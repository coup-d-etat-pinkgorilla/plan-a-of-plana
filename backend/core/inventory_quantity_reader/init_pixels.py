"""Pixel-exact L/RGB helpers used for procedural reference initialization only."""
from functools import lru_cache
import numpy as np
from PIL import Image
from core.recognition_synth import GLYPH_INK,ink_map as old_ink_map
from core import recognition_thresholds as rt
from .bitmap_fast import tight as old_tight

_INK=np.array(GLYPH_INK,dtype=np.int16)
_DISTANCE_LUT=np.array([max(0,255-v*255//90) for v in range(766)],dtype=np.uint8)
@lru_cache(maxsize=8)
def threshold_table(cutoff):return np.array([255 if v>cutoff else 0 for v in range(256)],dtype=np.uint8)

def ink_map(image):
    if image.mode!='RGB':return old_ink_map(image)
    rgb=np.frombuffer(image.tobytes(),dtype=np.uint8).reshape(image.height,image.width,3)
    distance=np.abs(rgb.astype(np.int16)-_INK).sum(axis=2,dtype=np.int16)
    return Image.fromarray(_DISTANCE_LUT[distance])

def bbox(image,cutoff):
    if image.mode!='L':
        with image.point(lambda v:255 if v>cutoff else 0) as mask:return mask.getbbox()
    pixels=np.frombuffer(image.tobytes(),dtype=np.uint8).reshape(image.height,image.width)
    with Image.fromarray(threshold_table(cutoff)[pixels]) as mask:return mask.getbbox()

def bbox51(image):return bbox(image,51)
def tight(ink):
    if ink.mode!='L':return old_tight(ink)
    box=bbox(ink,rt.value('inventory.count_label.ink_soft'))
    return ink.crop(box) if box else None
