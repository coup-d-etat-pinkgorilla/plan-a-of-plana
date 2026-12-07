from collections import OrderedDict
from .quarter_reader import QuarterProbeReader
from .band_recovery import BandRecoveryReader
from .speed_reader import SpeedReader
from .window_batch import WindowBatchReader
from .window_envelope import WindowEnvelopeReader
from .batch_matrices import BatchMatrices
from PIL import ImageFont
from .procedural_reader import EMS,SHEARS
from .prep_render import render_ink,grid_ink,init_refs

class PrepProbe(BatchMatrices,QuarterProbeReader,WindowBatchReader,WindowEnvelopeReader):
    def __init__(self,font_path):
        fonts={em:ImageFont.truetype(str(font_path),em*4) for em in EMS};variants={}
        for em in EMS:
            for shear in SHEARS:
                variants[(em,shear,'legacy')]={c:render_ink(font_path,em,c,shear,font=fonts[em]) for c in 'x0123456789K'}
                for x in range(4):
                    for y in range(4):variants[(em,shear,x,y)]={c:grid_ink(font_path,em,c,shear,(x,y),font=fonts[em]) for c in 'x0123456789K'}
        init_refs(self,variants);self._results=OrderedDict()
        for glyphs in variants.values():
            for image in glyphs.values():image.close()
class PrepReader(SpeedReader):
    def __init__(self,font_path):
        self.probe=PrepProbe(font_path)
        self.band=BandRecoveryReader.__new__(BandRecoveryReader);self.band.base=self.probe
        self.band.min_height=min(im.height for refs in self.probe.references.values() for im in refs)*.8
        self._results=OrderedDict();self.prune_stats=dict(eligible=0,impossible=0)
