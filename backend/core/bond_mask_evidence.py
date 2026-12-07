"""Bound overlap with registered bond masks using counts, without shipping those masks."""
from hashlib import sha256
from itertools import product
from typing import NamedTuple

from PIL import Image, ImageFilter

from core.native_combat_bounds import bits


def zones(mask):
    width,height=mask.size
    local=bits(mask)
    with mask.filter(ImageFilter.MinFilter(3)) as inner, mask.filter(ImageFilter.MaxFilter(3)) as outer:
        inside,outside=bits(inner),bits(outer)
    for column in range(4):
        x,right=column*width//4,(column+1)*width//4
        for row in range(4):
            y,bottom=row*height//4,(row+1)*height//4
            with Image.new('1',mask.size) as rectangle:
                rectangle.paste(255,(x,y,right,bottom))
                quadrant=bits(rectangle)
            for band in (inside,local & ~inside,outside & ~local,~outside):
                yield quadrant & band


def calibration(original, local):
    registered=bits(original)
    return [(registered & area).bit_count() for area in zones(local)]


class MaskBank:
    def __init__(self, records, known):
        self.known=known
        self.size=records[0][1].size
        self.samples={}
        for label,image,counts in records:
            parts=[]
            if counts is not None:
                for area,n in zip(zones(image),counts,strict=True):
                    if not 0<=n<=area.bit_count():
                        raise ValueError('rank counts exceed the local glyph area')
                    if area:
                        parts.append((area,n,area.bit_count()-n))
            self.samples.setdefault(label,[]).append((bits(image),parts))

    def ranges(self,glyph):
        if glyph.size!=self.size:
            raise ValueError('unexpected normalized bond glyph dimensions')
        pinned=self.known.get(sha256(glyph.tobytes()).hexdigest())
        if pinned is not None:
            return {label:(pinned[label],pinned[label]) for label in self.samples}
        query=bits(glyph)
        scores={}
        for label,samples in self.samples.items():
            bounds=[]
            for local,parts in samples:
                if not parts:
                    score=(query & local).bit_count()/max(1,(query | local).bit_count())
                    bounds.append((score,score))
                    continue
                total=query.bit_count()
                least=most=0
                for zone,ink,blank in parts:
                    covered=(query & zone).bit_count()
                    least+=max(0,covered-blank)
                    most+=min(covered,ink)
                    total+=ink
                bounds.append((least/max(1,total-least),most/max(1,total-most)))
            scores[label]=tuple(map(max,zip(*bounds)))
        return scores


class Choice(NamedTuple):
    label: str
    low: float
    high: float
    gap_low: float
    gap_high: float


def possible(ranges):
    result=[]
    for label,(low,high) in ranges.items():
        others=[r for k,r in ranges.items() if k!=label]
        best_low=max((r[0] for r in others),default=0.)
        if high<best_low:
            continue
        # Python's stable descending sort gives an earlier label an exact tie.
        if any(ranges[earlier][0]>=high for earlier in list(ranges)[:list(ranges).index(label)]):
            continue
        result.append(Choice(label,low,high,max(0.,low-max((r[1] for r in others),default=0.)),high-best_low))
    return result


def compare_layouts(layouts, score_gate, margin_gate):
    """Enclose all winners of the existing score-then-margin layout decision."""
    candidates=[]
    guaranteed=[]
    for cells in layouts:
        options=[possible(ranges) for ranges in cells]
        rows=[]
        mandatory=True
        for digits in product(*options):
            text=''.join(d.label for d in digits)
            if text.startswith('0') or not 1<=int(text)<=100:
                mandatory=False
                continue
            rows.append(Choice(text,min(d.low for d in digits),min(d.high for d in digits),
                               min(d.gap_low for d in digits),min(d.gap_high for d in digits)))
        if rows and mandatory:
            guaranteed.append(min((r.low,r.gap_low) for r in rows))
        candidates.extend(rows)
    floor=max(guaranteed,default=(0.,0.))
    winners=[r for r in candidates if (r.high,r.gap_high)>=floor]
    credible={int(r.label) for r in winners if r.high>=score_gate and r.gap_high>=margin_gate}
    if guaranteed and winners and len({r.label for r in winners})==1:
        lo=min(r.low for r in winners)
        gap=min(r.gap_low for r in winners)
        if lo>=score_gate and gap>=margin_gate:
            return int(winners[0].label),lo,gap,credible
    return None,0.,0.,credible
