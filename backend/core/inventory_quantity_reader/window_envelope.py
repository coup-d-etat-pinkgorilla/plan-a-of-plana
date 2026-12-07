"""Full-consumption glyph-boundary search, with no learned values or priors."""
from functools import lru_cache
from hashlib import sha256
from collections import OrderedDict
from copy import deepcopy
from PIL import Image
import numpy as np
from .window_bounds import WindowBounds,array_rank
from .fast_family import FastProceduralReader
from .separated_count import upright
from .bitmap_fast import tight,GeometryMemo
from core.inventory_count_bank import count_label,STRIP,ALIGNMENT_SCORE
from core.recognition_synth import ink_map
from core import recognition_thresholds as rt


from .lattice_reader_v2 import LatticeReaderV2

from .envelope_search import EnvelopeLatticeReader

class WindowEnvelopeReader(GeometryMemo,EnvelopeLatticeReader):
    safe_boundaries=False
    def _read_uncached(self,crop):
        if not (110<=crop.width<=120 and 90<=crop.height<=100):return self.empty('unsupported_geometry')
        ink=count_label(crop,self.max_height)
        if ink is None:return self.empty('no_ink')
        with upright(ink) as normalized:label=tight(normalized)
        ink.close()
        if label is None:return self.empty('no_ink')
        w,h=label.size;soft=rt.value('inventory.count_label.ink_soft')
        a=label.tobytes();occupied=[any(a[y*w+x]>soft for y in range(h)) for x in range(w)]
        def skip(x):
            while x<w and not occupied[x]:x+=1
            return x
        min_width=max(2,int(min(im.width for refs in self.references.values() for im in refs)*.8)-1)
        max_width=round(max(im.width for refs in self.references.values() for im in refs)*1.25)+1
        pixels=np.frombuffer(a,dtype=np.uint8).reshape(h,w);bounds=WindowBounds(pixels,soft,max_width)
        boundary=False
        with crop.crop((round(STRIP[0]*crop.width),round(STRIP[1]*crop.height),crop.width,crop.height)) as strip:
            with ink_map(strip) as raw:
                strong=rt.value('inventory.count_label.ink_strong')
                boundary=any(raw.getpixel((raw.width-1,y))>strong for y in range(raw.height)) or any(raw.getpixel((x,raw.height-1))>strong for x in range(raw.width))

        @lru_cache(None)
        def segment(left,right):
            part=bounds.part(left,right)
            if part is None:return None
            rank=array_rank(self,part);size=(part.shape[1],part.shape[0])
            return rank,size

        def best_distinct(paths,limit=2):
            unique={}
            for path in paths:
                if path['text'] not in unique or path['sum']>unique[path['text']]['sum']:
                    unique[path['text']]=path
            return sorted(unique.values(),key=lambda p:(-p['sum'],p['text']))[:limit]

        @lru_cache(None)
        def suffix(left,pattern,first):
            left=skip(left)
            if not pattern:
                return (dict(text='',sum=0.,scores=(),margins=(),segments=(),joined=False),) if left==w else ()
            if left>=w:return ()
            paths=[]
            remaining=len(pattern)-1
            for right in range(left+min_width,min(w,left+max_width)+1):
                if self.safe_boundaries and right<w and occupied[right-1] and occupied[right]:continue
                following=skip(right)
                if remaining==0 and following!=w:continue
                if remaining and w-following<remaining*min_width:continue
                info=segment(left,right)
                if info is None:continue
                rank,size=info
                allowed=[(s,c) for s,c in rank if (c=='K' if pattern[0]=='K' else c.isdigit()) and not (first and c=='0' and (pattern!='D'))]
                for score,char in allowed[:2]:
                    competitor=max(s for s,c in rank if c!=char and c!='x')
                    for tail in suffix(following,pattern[1:],False):
                        paths.append(dict(text=char+tail['text'],sum=score+tail['sum'],scores=(score,)+tail['scores'],
                            margins=(score-competitor,)+tail['margins'],segments=((left,right,char),)+tail['segments'],
                            joined=(right<w and occupied[right-1] and occupied[right]) or tail['joined']))
            return tuple(best_distinct(paths))

        prefixes=[];paths=[]
        try:
            for left in range(min(w,self.prefix_budget)+1):
                if left>=w or not occupied[left]:continue
                if self.safe_boundaries and any(occupied[:left]):continue
                for right in range(left+min_width,min(w,left+max_width)+1):
                    if self.safe_boundaries and right<w and occupied[right-1] and occupied[right]:continue
                    # x has its own vertical box; cropped digit competitors
                    # are compared against their complete versions as well.
                    for height in sorted({h,*[v for v in self.x_heights if v<h]}):
                        part=bounds.part(left,right,h-height)
                        if part is None:continue
                        if not self.x_fits((part.shape[1],part.shape[0])):continue
                        rank=array_rank(self,part)
                        score=next(s for s,c in rank if c=='x')
                        if score<ALIGNMENT_SCORE:continue
                        full=segment(left,right)
                        if full is None:continue
                        fullrank,size=full
                        margin=score-max(s for s,c in (*rank,*fullrank) if c!='x')
                        if score<ALIGNMENT_SCORE or margin<rt.value('inventory.count_bank.margin'):continue
                        prefix=dict(left=left,right=right,height=height,score=score,margin=margin,
                            excluded_left=any(occupied[:left]),excluded_upper=any(a[y*w+x]>soft for y in range(h-height) for x in range(left,right)))
                        if self.safe_boundaries and (prefix['excluded_left'] or prefix['excluded_upper']):continue
                        prefixes.append(prefix)
                        start=skip(right)
                        for digits in range(1,5):
                            for abbreviated in (False,True):
                                pattern='D'*digits+('K' if abbreviated else '')
                                for tail in suffix(start,pattern,True):
                                    if not tail['text']:continue
                                    flags=[]
                                    if prefix['excluded_left']:flags.append('ignored_leading_ink')
                                    if prefix['excluded_upper']:flags.append('prefix_upper_ink_excluded')
                                    if tail['joined'] or (right<w and occupied[right-1] and occupied[right]):flags.append('joined_components_split')
                                    if boundary:flags.append('strip_boundary_ink')
                                    if abbreviated:flags.append('abbreviated_requires_detail')
                                    paths.append(dict(text='x'+tail['text'],value=None if abbreviated else tail['text'],
                                        score=min(tail['scores']),margin=min(tail['margins']),digit_mean=tail['sum']/len(tail['scores']),mean=(tail['sum']+prefix['score'])/(len(tail['scores'])+1),
                                        prefix=prefix,segments=tail['segments'],flags=flags))
            distinct={}
            for path in paths:
                key=path['text']
                if key not in distinct or (path['mean'],-len(path['flags']),path['prefix']['score'])>(distinct[key]['mean'],-len(distinct[key]['flags']),distinct[key]['prefix']['score']):distinct[key]=path
            ordered=sorted(distinct.values(),key=lambda p:(-p['mean'],p['text']))
            if not ordered:result=self.empty('no_full_consumption_path')
            else:
                result=dict(ordered[0]);result['flags']=list(result['flags'])
                # Same-length strings differ in at least one glyph: compare sum differences,
                # matching the component parser's minimum glyph margin. Different lengths
                # retain mean-score comparison, as in the original sequence parser.
                result['anchor_sequence_margin']=min((result['mean']-p['mean'])*(len(result['segments'])+1 if len(result['segments'])==len(p['segments']) else 1) for p in ordered[1:]) if len(ordered)>1 else 1.0
                # Preserve the strongest digit-only rival BEFORE anchor-based deduplication.
                # Otherwise a rival's weaker digit path could artificially widen this margin.
                result['digit_sequence_margin']=min(((result['digit_mean']-p['digit_mean'])*(len(result['segments']) if len(result['segments'])==len(p['segments']) else 1) for p in paths if p['text']!=result['text']),default=1.0)
                result['sequence_margin']=min(result['anchor_sequence_margin'],result['digit_sequence_margin'])
                rivals=[p for p in paths if p['text']!=result['text']]
                count=len(result['segments'])
                result['competitor_envelope']=dict(target=result['text'],glyphs=count,
                    same_anchor=max((p['mean'] for p in rivals if len(p['segments'])==count),default=None),
                    other_anchor=max((p['mean'] for p in rivals if len(p['segments'])!=count),default=None),
                    same_digit=max((p['digit_mean'] for p in rivals if len(p['segments'])==count),default=None),
                    other_digit=max((p['digit_mean'] for p in rivals if len(p['segments'])!=count),default=None))
                if result['score']<rt.value('inventory.count_bank.score'):result['flags'].append('low_digit_score')
                if result['margin']<rt.value('inventory.count_bank.margin'):result['flags'].append('low_digit_margin')
                if result['sequence_margin']<rt.value('inventory.count_bank.margin'):result['flags'].append('low_sequence_margin')
                result['hypothetical_guard_pass']=not result['flags'] and result['value'] is not None
            result.update(paths=ordered[:4],prefixes_found=len(prefixes),label_size=[w,h],
                source='isolated_anchored_search_full_digit_competitors',review_required=True,approved=False,product_eligible=False)
            return result
        finally:label.close()
