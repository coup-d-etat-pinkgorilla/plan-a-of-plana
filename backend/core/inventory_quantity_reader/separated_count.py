"""Research-only count grammar. No learning, repository writes or product emit.

Uses frozen existing segmentation/phase scoring, but normalizes seeds and query
components identically and does not assume an x-width before parsing digits.
Only native 117-ish by 95-ish 720-reference cards are supported by this slice.
"""
from functools import lru_cache
from PIL import Image
from core.inventory_count_bank import count_label, STRIP, ALIGNMENT_SCORE
from core.inventory_count_parser import phase_score
from core.recognition_synth import ink_map
from core import recognition_thresholds as rt


def upright(ink):
    pad=max(2,round(.1*ink.height)+1)
    with Image.new('L',(ink.width+2*pad,ink.height),0) as padded:
        padded.paste(ink,(pad,0))
        result=padded.transform(padded.size,Image.Transform.AFFINE,
            (1,-.10,.10*ink.height/2,0,1,0),Image.Resampling.BILINEAR)
    return result


def tight(ink):
    box=ink.point(lambda p:255 if p>rt.value('inventory.count_label.ink_soft') else 0).getbbox()
    return ink.crop(box) if box else None


def components(ink,max_width,nominal_width):
    # Preserve a native K. Only runs wider than every permitted glyph shape
    # get a bounded valley split; any such split is quarantined as evidence.
    with upright(ink) as image:
        data=image.tobytes();cutoff=rt.value('inventory.count_label.ink_soft')
        occupied=[any(data[y*image.width+x]>cutoff for y in range(image.height)) for x in range(image.width)]
        runs=[];start=None
        for x,yes in enumerate(occupied+[False]):
            if yes and start is None:start=x
            elif not yes and start is not None:runs.append((start,x));start=None
        result=[];split_runs=0
        for left,right in runs:
            with image.crop((left,0,right,image.height)) as part:
                cropped=tight(part)
                if cropped is None:continue
                if cropped.width<=max_width:
                    result.append(cropped);continue
                split_runs+=1
                count=max(2,round(cropped.width/nominal_width))
                column_ink=[sum(cropped.getpixel((x,y))>cutoff for y in range(cropped.height)) for x in range(cropped.width)]
                cuts=[0]
                for i in range(1,count):
                    center=round(cropped.width*i/count)
                    options=range(max(cuts[-1]+2,center-2),min(cropped.width-1,center+3))
                    cuts.append(min(options,key=lambda x:(column_ink[x],abs(x-center)),default=center))
                cuts.append(cropped.width)
                for left,right in zip(cuts,cuts[1:]):
                    with cropped.crop((left,0,right,cropped.height)) as piece:
                        sub=tight(piece)
                        if sub is not None:result.append(sub)
                cropped.close()
        return result,split_runs


class SeparatedCount:
    def __init__(self,seed_candidates):
        self.references={}
        self.max_height=max(im.height for variant in seed_candidates.values() for im in variant.values())
        for variant in seed_candidates.values():
            for char,ink in variant.items():
                with upright(ink) as normalized:
                    reference=tight(normalized)
                if reference is None:raise ValueError('empty seed')
                self.references.setdefault(char,[]).append(reference)
        self.x_heights=sorted({im.height for im in self.references['x']})
        self.prefix_budget=round(2.25*max(im.width for im in self.references['x']))+2
        self.max_width=1.25*max(im.width for refs in self.references.values() for im in refs)
        widths=sorted(im.width for char,refs in self.references.items() if char!='K' for im in refs)
        self.nominal_width=widths[len(widths)//2]

    @lru_cache(maxsize=4096)
    def _rank(self,size,pixels):
        with Image.frombytes('L',size,pixels) as part:
            result=[]
            for char,refs in self.references.items():
                # Preserve shape: a half-glyph cannot be stretched into a full
                # one. Bounds reuse the existing sequence width-factor range.
                valid=[ref for ref in refs if .8<=part.width/ref.width<=1.25 and .8<=part.height/ref.height<=1.25]
                score=max((phase_score(part,ref) for ref in valid),default=0.0)
                result.append((score,char))
            return tuple(sorted(result,key=lambda pair:(-pair[0],pair[1])))

    def rank(self,part):return self._rank(part.size,part.tobytes())

    def read(self,crop):
        if not (110<=crop.width<=120 and 90<=crop.height<=100):
            return self.empty('unsupported_geometry')
        label=count_label(crop,self.max_height)
        if label is None:return self.empty('no_ink')
        parts,split_runs=components(label,self.max_width,self.nominal_width)
        paths=[];prefix_evidence=[];left_width=0
        # Detection of raw clipping is independent of the tight label crop.
        width,height=crop.size
        with crop.crop((round(STRIP[0]*width),round(STRIP[1]*height),width,height)) as strip:
            with ink_map(strip) as raw:
                threshold=rt.value('inventory.count_label.ink_strong')
                boundary=any(raw.getpixel((raw.width-1,y))>threshold for y in range(raw.height)) or any(raw.getpixel((x,raw.height-1))>threshold for x in range(raw.width))
        try:
            ranked=[self.rank(part) for part in parts]
            for index,part in enumerate(parts[:3]):
                if left_width>self.prefix_budget:break
                left_width+=part.width
                options=[]
                # Full component first; trimming above x is evidence only and
                # always blocks a hypothetical confident result.
                heights=sorted({part.height,*[h for h in self.x_heights if h<part.height]})
                for h in heights:
                    with part.crop((0,part.height-h,part.width,part.height)) as prefix:
                        rank=self.rank(prefix)
                    score=next(s for s,c in rank if c=='x')
                    # A bottom fragment of 9/5 must not outrank the complete
                    # digit merely because height normalization excludes it.
                    other=max(s for s,c in (*rank,*ranked[index]) if c!='x')
                    options.append(dict(score=score,margin=score-other,height=h,trimmed=h<part.height))
                evidence=max(options,key=lambda o:(o['score'],-o['trimmed']))
                evidence=dict(evidence,index=index,component_size=list(part.size))
                prefix_evidence.append(evidence)
                if evidence['score']<ALIGNMENT_SCORE or evidence['margin']<rt.value('inventory.count_bank.margin'):
                    continue
                suffix=ranked[index+1:]
                if not 1<=len(suffix)<=5:continue
                glyphs=[]
                for rank in suffix:
                    candidates=[(score,char) for score,char in rank if char!='x']
                    glyphs.append(dict(char=candidates[0][1],score=candidates[0][0],
                        margin=candidates[0][0]-candidates[1][0],runner_up=candidates[1][1]))
                text=''.join(g['char'] for g in glyphs)
                number=text.removesuffix('K')
                valid=number.isdigit() and 1<=len(number)<=4 and (number=='0' or not number.startswith('0'))
                flags=[]
                if not valid:flags.append('invalid_grammar')
                if index:flags.append('ignored_leading_ink')
                if evidence['trimmed']:flags.append('prefix_upper_ink_excluded')
                if boundary:flags.append('strip_boundary_ink')
                if split_runs:flags.append('joined_components_split')
                if text.endswith('K'):flags.append('abbreviated_requires_detail')
                score=min(g['score'] for g in glyphs);margin=min(g['margin'] for g in glyphs)
                if score<rt.value('inventory.count_bank.score'):flags.append('low_digit_score')
                if margin<rt.value('inventory.count_bank.margin'):flags.append('low_digit_margin')
                paths.append(dict(prefix=evidence,text='x'+text,
                    value=number if valid and not text.endswith('K') else None,
                    score=score,margin=margin,glyphs=glyphs,flags=flags))
            result=self.empty('prefix_missing_or_ambiguous') if not paths else dict(max(paths,key=lambda p:(min(p['score'],p['prefix']['score']),p['margin'])))
            if paths:
                result['flags']=list(result['flags'])
                if len(paths)>1:result['flags'].append('multiple_prefix_paths')
                result['hypothetical_guard_pass']=not result['flags'] and result['value'] is not None
            result.update(component_sizes=[list(p.size) for p in parts],label_size=list(label.size),split_runs=split_runs,
                prefix_evidence=prefix_evidence,paths=paths,review_required=True,approved=False,
                source='isolated_synthetic_component_evidence',product_eligible=False)
            return result
        finally:
            label.close()
            for part in parts:part.close()

    @staticmethod
    def empty(reason):
        return dict(value=None,text='',score=0.0,margin=0.0,flags=[reason],
                    hypothetical_guard_pass=False,review_required=True,approved=False,product_eligible=False)
