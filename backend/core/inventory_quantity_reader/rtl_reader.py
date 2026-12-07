"""Review-only RTL quantity search with independent fail-closed x termination."""
import numpy as np
from .rtl_ops import correlation_sums
from . import quantity_roi
from . import rtl_layout as base
from .rtl_geometry import classify
from .prefix_strokes import observed as strokes_observed
from . import path_checks


class Scores:
    """Correlate all placements once. Padding is excluded by valid support.

    Zero extension here is computational storage, never an observed pixel:
    pos/neg counts and template energy are multiplied by the real-input mask.
    """
    def __init__(self,q):
        self.q=q;self.maps={};self.calls=0
    def __call__(self,q,ch,anchor,origin_y):
        self.calls+=1;p=base.PREP[ch];t=p['t'];h,w=t.shape
        if ch not in self.maps:
            pad=((h-1,h-1),(w-1,w-1));obs=np.pad(q,pad).astype('float32')
            valid=np.pad(np.ones(q.shape,dtype='float32'),pad)
            pos=p['pos'].astype('float32');neg=p['neg'].astype('float32')
            pn,nn,energy,cross,op,on=correlation_sums(obs,valid,t,pos,neg)
            pn=np.rint(pn);nn=np.rint(nn)
            gain=np.clip(cross/np.maximum(energy,1e-6),.2,1.2)
            loss=.5*np.maximum(0,op-2*gain*cross+gain*gain*energy)/np.maximum(1,pn)/gain**2
            loss+=.5*np.maximum(0,on)/np.maximum(1,nn)/gain**2
            visible=pn/pos.sum();allowed=(visible>=.8)&(pn>=1)&(nn>=1)
            self.maps[ch]=(loss,gain,visible,allowed)
        x=round(anchor+p['left']);y=round(origin_y+p['top'])
        ix=x+w-1;iy=y+h-1;loss,gain,visible,allowed=self.maps[ch]
        if iy<0 or ix<0 or iy>=loss.shape[0] or ix>=loss.shape[1] or not allowed[iy,ix]:return None
        l=max(0,x);a=max(0,y);r=min(q.shape[1],x+w);b=min(q.shape[0],y+h)
        return dict(char=ch,x=x,y=y,loss=float(loss[iy,ix]),gain=float(gain[iy,ix]),visible=float(visible[iy,ix]),
                    anchor=anchor,next_anchor=anchor-p['advance'],input_box=[l,a,r,b],template_box=[l-x,a-y,r-x,b-y])


def prefix_guard(s,result):
    receipt=dict(passed=False,reasons=[],policy='complete observed prefix, independent 12-character competition, no alternate-path rescue')
    if not result.get('candidates'):
        receipt['reasons'].append('no_complete_path');return receipt
    steps=result['candidates'][0]['steps'];x=steps[-1]
    # A partial glyph may remain a diagnostic hypothesis but cannot end a read.
    if x['visible']<1-1e-6:receipt['reasons'].append('prefix_template_incomplete')
    q=s['density'];support=s['structural'].astype(bool)
    left,top,right,bottom=s['line_box']
    # Background ink elsewhere on the strip edge is not prefix truncation.
    # Test only the observed prefix placement, not the entire line rectangle.
    ix0,iy0,ix1,iy1=x['input_box']
    if ix0==0 and support[iy0:iy1,0].any():receipt['reasons'].append('prefix_observation_touches_left_input_edge')
    # R-72: the strip itself must show the glyph colour under the adopted x's strong strokes.
    ok,count,total=strokes_observed(s,x);receipt['prefix_x_stroke_support']=[count,total]
    if not ok:receipt['reasons'].append('prefix_x_strokes_not_observed')
    if not s['units']:
        receipt['reasons'].append('no_independent_prefix_geometry');return receipt
    # Independent geometry is created before RTL scores. Only the first unit
    # is recognized here; other unit identities/quantity are never consulted.
    unit=s['units'][0]
    ranked=classify(q,unit,s['baseline'])['methods']['ink_outline']
    receipt['competition']=ranked[:4]
    if not ranked or ranked[0]['char']!='x':receipt['reasons'].append('independent_prefix_not_x')
    elif ranked[0]['input_ink_visible']<1-1e-6:receipt['reasons'].append('independent_prefix_incomplete')
    receipt['prefix_geometry_used_joined_run_split']=unit['forced_split']
    if ranked and ranked[0]['char']=='x':
        # The leading side has no legitimate preceding glyph. If the
        # independently located prefix omits a predicted left arm, do not
        # accept a shorter quantity. Right-side overlap with the next digit
        # is different and is retained as review evidence, not an automatic
        # rejection (e.g. x8 has a small shared slanted cell edge).
        best=ranked[0];px,py=best['x'],best['y'];t=base.PREP['x']['t']
        yy,xx=np.mgrid[:t.shape[0],:t.shape[1]]
        ib=base.ROWS['x']['ink_box'];left_arm=(t>.06)&(xx<(ib[0]+ib[2])/2)
        gx=xx+px;gy=yy+py;inside=(gx>=0)&(gx<q.shape[1])&(gy>=0)&(gy<q.shape[0])
        present=np.zeros_like(inside)
        present[inside]=unit['mask'][gy[inside],gx[inside]]
        missing=int((left_arm&~present).sum())
        receipt['left_arm_outside_prefix_pixels']=missing
        if missing:receipt['reasons'].append('leading_x_arm_not_preserved_by_prefix_geometry')
        rival=next((r for r in ranked if r['char']!='x'),None)
        receipt['margin']=None if rival is None else rival['loss']-ranked[0]['loss']
        if rival is None or rival['loss']<=ranked[0]['loss']:receipt['reasons'].append('prefix_tied_or_no_competition')
        if abs(ranked[0]['x']-x['x'])>3 or abs(ranked[0]['y']-x['y'])>2:
            receipt['reasons'].append('prefix_position_disagreement')
    receipt['passed']=not receipt['reasons'];return receipt


def search(s,scores,beam_width):
    """Same beam search, sharing digit transitions across paths at each depth."""
    if s['status']!='segmented':return dict(status=s['status'],text='',candidates=[],flags=[],approved=False,review_required=True)
    assert len({base.PREP[c]['advance'] for c in '0123456789'})==1
    q=s['density'];baseline=s['baseline'];support=np.zeros_like(q,dtype=bool)
    for seed in s['baseline_seeds']:
        x,y,w,h=seed['x'],seed['y'],seed['w'],seed['h']
        support[y:y+h,x:x+w]=s['structural'][y:y+h,x:x+w]>0
    sy,sx=np.where(support)
    if not len(sx):return dict(status='no_support',text='',candidates=[],flags=[],approved=False,review_required=True)
    edge=int(sx.max()+1);leftedge=int(sx.min());completed=[];cache={}
    for last in '0123456789K':
        p=base.PREP[last];ib=base.ROWS[last]['ink_box']
        yy,xx=np.mgrid[:p['t'].shape[0],:p['t'].shape[1]]
        lower=(p['t']>.18)&(yy>=ib[3]-10)&(yy<ib[3]+2)
        ax=edge-(p['left']+int(xx[lower].max()+1));ay=baseline-(p['top']+ib[3])
        for dx in range(-3,4):
            for dy in range(-2,3):
                anchor=ax+dx;origin_y=ay+dy
                def score(ch,at):
                    p=base.PREP[ch];key=(ch,round(at+p['left']),round(origin_y+p['top']))
                    if key not in cache:cache[key]=scores(q,ch,at,origin_y)
                    val=cache[key]
                    return None if val is None else dict(val,anchor=at,next_anchor=at-p['advance'])
                first=score(last,anchor)
                if first is None:continue
                paths=[(last,[first],first['loss'])];at=first['next_anchor']
                for depth in range(6):
                    count=depth+(0 if last=='K' else 1)
                    digitrows=[r for c in '0123456789' if (r:=score(c,at)) is not None] if count<5 else []
                    xr=score('x',at) if count else None
                    if xr and abs(max(0,xr['x']+base.ROWS['x']['ink_box'][0])-leftedge)>3:xr=None
                    new=[]
                    for text,steps,total in paths:
                        digits=text.removesuffix('K')
                        if xr and not(len(digits)>1 and digits.startswith('0')):
                            completed.append(dict(text='x'+text,steps=steps+[xr],total=total+xr['loss'],at=xr['next_anchor'],score=(total+xr['loss'])/(len(steps)+1)))
                        for row in digitrows:new.append((row['char']+text,steps+[row],total+row['loss']))
                    new.sort(key=lambda r:r[2]/len(r[1]));paths=new[:beam_width]
                    if not paths:break
                    at=digitrows[0]['next_anchor']
    completed.sort(key=lambda r:r['score']);distinct=[];seen=set()
    for path in completed:
        if path['text'] in seen:continue
        distinct.append(path);seen.add(path['text'])
        if len(distinct)==5:break
    flags=list(s['flags'])
    if support[:,0].any() or support[:,-1].any() or support[0,:].any() or support[-1,:].any():flags.append('observed_ink_touches_input_boundary')
    if distinct and any(r['visible']<1 for r in distinct[0]['steps']):flags.append('partially_observed_glyph')
    if not distinct:flags.append('x_completion_not_observed')
    return dict(status='research_candidate' if distinct else 'incomplete',text=distinct[0]['text'] if distinct else '',candidates=distinct,
                flags=sorted(set(flags)),approved=False,review_required=True,line_box=s['line_box'],baseline=baseline,
                left_support=leftedge,right_support=edge,placements_evaluated=len(cache),beam_width=beam_width)


def read_strip(rgb):
    """Frozen balanced search, with an independent x guard; always review-only."""
    from .balanced.enhanced5 import read
    return read(rgb, 'balanced5')


class RtlQuantityReader:
    takes_right = True  # R-82: read() accepts the column-fitted end of the strip

    def read(self, crop, right=None):
        if not (110 <= crop.width <= 120 and 90 <= crop.height <= 100):
            return self.empty('unsupported_geometry')
        with crop.crop(quantity_roi(crop.size, right)) as strip, strip.convert('RGB') as rgb:
            pixels = np.array(rgb)
            result = read_strip(pixels)
        text, flags = result['text'], list(result.get('flags', []))
        # ⑲ ①: the read's own glyph path must hold (path_checks); otherwise it is unread and goes to review.
        reason = path_checks.check(pixels, result, fitted=right is not None) if text else None
        if reason:
            text, flags = '', flags + [reason]
        # Keep internal raw hypotheses out of the existing quantity DTO. An
        # incomplete x must not become a numeric candidate via project().
        return dict(text=text, score=0.0, margin=0.0,
                    flags=sorted(set(flags + ['rtl_review_only'])),
                    hypothetical_guard_pass=False, review_required=True, approved=False,
                    reader='rtl_source44_v1')

    @staticmethod
    def empty(flag):
        return dict(text='', score=0.0, margin=0.0, flags=[flag, 'rtl_review_only'],
                    hypothetical_guard_pass=False, review_required=True, approved=False,
                    reader='rtl_source44_v1')

    def close(self):
        pass  # Immutable numeric templates only; no image or observation cache.
