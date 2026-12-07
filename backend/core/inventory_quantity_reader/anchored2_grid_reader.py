from .grid_phase_reader import GridPhaseReader
from .anchor2_search import Anchor2LatticeReader

class Anchored2GridReader(GridPhaseReader,Anchor2LatticeReader):
    def _read_uncached(self,crop):
        result=super()._read_uncached(crop)
        result['source']='isolated_grid_phase_anchor_full_digit_competitors'
        return result
