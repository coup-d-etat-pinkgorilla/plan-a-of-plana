from functools import lru_cache
from core import recognition_thresholds as rt
from .separated_count import tight as original_tight

@lru_cache(maxsize=8)
def threshold_lut(cutoff):return tuple(255 if p>cutoff else 0 for p in range(256))

def tight(ink):
    if ink.mode!='L':return original_tight(ink)
    with ink.point(threshold_lut(rt.value('inventory.count_label.ink_soft'))) as mask:box=mask.getbbox()
    return ink.crop(box) if box else None

class GeometryMemo:
    def x_fits(self,size):
        if not hasattr(self,'_x_shapes'):
            self._x_shapes=tuple(dict.fromkeys(image.size for image in self.references['x']))
            self._x_fit={}
        if size not in self._x_fit:
            self._x_fit[size]=any(.8<=size[0]/w<=1.25 and .8<=size[1]/h<=1.25 for w,h in self._x_shapes)
        return self._x_fit[size]
