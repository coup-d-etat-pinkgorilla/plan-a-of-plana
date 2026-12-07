from collections import OrderedDict
from .quarter_reader import QuarterProbeReader,QuarterBoundaryReader
from .band_recovery import BandRecoveryReader
from .fast_batch import FastBatchLatticeReader
from core.inventory_count_bank import count_label
from core import recognition_thresholds as rt
from .separated_count import upright,tight

def ink_run_count(crop,height):
    ink=count_label(crop,height)
    if ink is None:return None
    with upright(ink) as normalized:label=tight(normalized)
    ink.close()
    if label is None:return None
    w,h=label.size;pixels=label.tobytes();label.close();soft=rt.value('inventory.count_label.ink_soft')
    occupied=[any(pixels[y*w+x]>soft for y in range(h)) for x in range(w)]
    return sum(value and (x==0 or not occupied[x-1]) for x,value in enumerate(occupied))

class FastQuarterProbeReader(QuarterProbeReader,FastBatchLatticeReader):pass

class SpeedReader(QuarterBoundaryReader):
    def __init__(self,font_path):
        self.probe=FastQuarterProbeReader(font_path)
        self.band=BandRecoveryReader.__new__(BandRecoveryReader);self.band.base=self.probe
        self.band.min_height=min(im.height for refs in self.probe.references.values() for im in refs)*.8
        self._results=OrderedDict();self.prune_stats=dict(eligible=0,impossible=0)
    def _read(self,crop):
        broad=self.band.read(crop)
        eligible=(not broad['hypothetical_guard_pass'] and broad['value'] is not None and not broad.get('band_recovery')
                  and 'strip_boundary_ink' not in broad['flags'] and broad.get('competitor_envelope') is not None)
        if eligible:
            self.prune_stats['eligible']+=1
            runs=ink_run_count(crop,self.probe.max_height)
            if runs is not None and runs<len(broad['text']):
                # Each non-empty glyph requires a distinct ink run if no cut joins
                # adjacent occupied columns. Merging runs is allowed; splitting is not.
                self.prune_stats['impossible']+=1
                broad['reference_family']='fixed_quarter_pixel_grid_255'
                return broad
        return super()._read(crop)
