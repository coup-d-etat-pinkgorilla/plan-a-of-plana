from collections import OrderedDict
from .grid_phase_reader import grid_ink
from .procedural_reader import render_ink,EMS,SHEARS
from .separated_count import SeparatedCount
from .band_recovery import BandRecoveryReader
from .witness_reader import ProbeReader,BoundaryWitnessReader

class QuarterProbeReader(ProbeReader):
    def __init__(self,font_path):
        variants={}
        for em in EMS:
            for shear in SHEARS:
                variants[(em,shear,'legacy')]={c:render_ink(font_path,em,c,shear) for c in 'x0123456789K'}
                for x in range(4):
                    for y in range(4):variants[(em,shear,x,y)]={c:grid_ink(font_path,em,c,shear,(x,y)) for c in 'x0123456789K'}
        SeparatedCount.__init__(self,variants);self._results=OrderedDict()
        for glyphs in variants.values():
            for image in glyphs.values():image.close()
    def _read_uncached(self,crop):
        result=super()._read_uncached(crop)
        result['source']='isolated_quarter_pixel_full_search'
        return result

class QuarterBoundaryReader(BoundaryWitnessReader):
    def __init__(self,font_path):
        self.probe=QuarterProbeReader(font_path)
        self.band=BandRecoveryReader.__new__(BandRecoveryReader);self.band.base=self.probe
        self.band.min_height=min(im.height for refs in self.probe.references.values() for im in refs)*.8
        self._results=OrderedDict()
    def _read(self,crop):
        result=super()._read(crop)
        result['reference_family']='fixed_quarter_pixel_grid_255'
        return result
