"""An independent safe segmentation of the SAME word, against all original rivals."""
from copy import deepcopy
from hashlib import sha256
from collections import OrderedDict
from .grid_phase_reader import GridPhaseReader
from .envelope_search import EnvelopeLatticeReader
from .band_recovery import BandRecoveryReader
from core import recognition_thresholds as rt

class ProbeReader(GridPhaseReader,EnvelopeLatticeReader):
    def _read_uncached(self,crop):
        result=super()._read_uncached(crop)
        result['source']='isolated_grid_phase_anchor_full_digit_competitors'
        return result

def envelope_margins(candidate,envelope):
    assert candidate['text']==envelope['target']
    n=len(candidate['segments']);assert n==envelope['glyphs']
    anchor=[];digit=[]
    for name,mult in (('same',n+1),('other',1)):
        competitor=envelope[name+'_anchor']
        if competitor is not None:anchor.append((candidate['mean']-competitor)*mult)
    for name,mult in (('same',n),('other',1)):
        competitor=envelope[name+'_digit']
        if competitor is not None:digit.append((candidate['digit_mean']-competitor)*mult)
    return min(anchor,default=1.0),min(digit,default=1.0)

class BoundaryWitnessReader:
    def __init__(self,font_path):
        self.probe=ProbeReader(font_path)
        self.band=BandRecoveryReader.__new__(BandRecoveryReader)
        self.band.base=self.probe
        self.band.min_height=min(im.height for refs in self.probe.references.values() for im in refs)*.8
        self._results=OrderedDict()
    def read(self,crop):
        key=(crop.size,crop.mode,sha256(crop.tobytes()).digest())
        if key not in self._results:
            self._results[key]=self._read(crop)
            if len(self._results)>256:self._results.popitem(last=False)
        self._results.move_to_end(key)
        return deepcopy(self._results[key])
    def _read(self,crop):
        broad=self.band.read(crop)
        if broad['hypothetical_guard_pass'] or broad['value'] is None or broad.get('band_recovery') or 'strip_boundary_ink' in broad['flags']:
            return broad
        envelope=broad.get('competitor_envelope')
        if envelope is None:return broad
        self.probe.safe_boundaries=True
        try:safe=self.probe._read_uncached(crop)
        finally:self.probe.safe_boundaries=False
        if not safe['hypothetical_guard_pass'] or safe['text']!=broad['text']:return broad
        anchor,digit=envelope_margins(safe,envelope)
        if min(anchor,digit)<rt.value('inventory.count_bank.margin'):return broad
        safe.update(anchor_sequence_margin=anchor,digit_sequence_margin=digit,sequence_margin=min(anchor,digit),
            competitor_envelope=envelope,source='isolated_safe_boundary_witness',
            boundary_witness=dict(unrestricted_flags=broad['flags'],unrestricted_score=broad['score'],
                unrestricted_digit_margin=broad['digit_sequence_margin'],unrestricted_anchor_margin=broad['anchor_sequence_margin'],
                same_text=True,all_unrestricted_competitors_preserved=True))
        return safe
