"""Isolated candidate: equal-area residual and right-side baseline anchoring."""
import numpy as np
from core.inventory_quantity_reader import rtl_reader as old
from core.inventory_quantity_reader import rtl_layout as base
from core.inventory_quantity_reader.rtl_ops import correlation_sums,correlate

class Scores(old.Scores):
    def __call__(self,q,ch,anchor,origin_y):
        p=base.PREP[ch];t=p['t'];h,w=t.shape
        if ch not in self.maps:
            pad=((h-1,h-1),(w-1,w-1));obs=np.pad(q,pad).astype('float32')
            valid=np.pad(np.ones(q.shape,dtype='float32'),pad)
            pos=p['pos'].astype('float32');neg=(~p['pos']).astype('float32')
            pn,nn,energy,cross,op,on=correlation_sums(obs,valid,t,pos,neg)
            pn=np.rint(pn);nn=np.rint(nn)
            gain=np.clip(cross/np.maximum(energy,1e-6),.2,1.2)
            # One whole observed template canvas, not separate candidate-size
            # foreground/background means. Unexplained strokes are penalized.
            loss=np.maximum(0,op+on-2*gain*cross+gain*gain*energy)/np.maximum(1,pn+nn)/gain**2
            visible=pn/pos.sum();allowed=(visible>=.8)&(pn>=1)&(nn>=1)
            self.maps[ch]=(loss,gain,visible,allowed)
        return super().__call__(q,ch,anchor,origin_y)

def shifted(field,dx,dy):
    out=np.zeros_like(field)
    for iy,wy in ((int(np.floor(dy)),1-(dy-np.floor(dy))),(int(np.floor(dy))+1,dy-np.floor(dy))):
        for ix,wx in ((int(np.floor(dx)),1-(dx-np.floor(dx))),(int(np.floor(dx))+1,dx-np.floor(dx))):
            if not wx*wy:continue
            h,w=field.shape;l=max(0,ix);r=min(w,w+ix);t=max(0,iy);b=min(h,h+iy)
            out[t:b,l:r]+=field[t-iy:b-iy,l-ix:r-ix]*wx*wy
    return out

def rerank(s,result,phases=False,physical=False,over=False,quarter=False):
    q=s['density'];rendered=[];union=np.zeros_like(q,dtype=bool)
    for candidate in result.get('candidates',[]):
        field=np.zeros_like(q);mask=np.zeros_like(q,dtype=bool)
        for step in candidate['steps']:
            t=base.PREP[step['char']]['t'];a=base.BANK[step['char']+'_a'];x=step['x'];y=step['y'];h,w=t.shape
            l=max(0,x);r=min(q.shape[1],x+w);top=max(0,y);bottom=min(q.shape[0],y+h)
            if l>=r or top>=bottom:continue
            tile=t[top-y:bottom-y,l-x:r-x]
            glyph=np.zeros_like(q);glyph[top:bottom,l:r]=tile
            if physical:
                fx=step['anchor']+base.PREP[step['char']]['left']-x
                glyph=shifted(glyph,fx,0)
            field=(field+glyph*(1-field)) if over else np.maximum(field,glyph)
            mask[top:bottom,l:r]|=(a[top-y:bottom-y,l-x:r-x]>.02)|(tile>.06)
        offsets=(-.5,-.25,0,.25,.5) if quarter else (-.5,0,.5)
        variants=[(dx,dy,shifted(field,dx,dy)) for dx in offsets for dy in offsets] if phases else [(0,0,field)]
        rendered.append(variants);union|=mask
        for _,_,variant in variants:union|=variant>.02
    for candidate,variants in zip(result.get('candidates',[]),rendered):
        candidate['local_score']=candidate['score']
        scores=[]
        for dx,dy,field in variants:
            gain=np.clip((q*field*union).sum()/max(1e-6,(field*field*union).sum()),.2,1.2)
            scores.append((float(((q-gain*field)**2)[union].mean()/gain**2),dx,dy))
        candidate['score'],dx,dy=min(scores);candidate['phase']=[dx,dy]
    result.get('candidates',[]).sort(key=lambda c:c['score'])
    result['text']=result['candidates'][0]['text'] if result.get('candidates') else ''
    return result

def read(rgb,mode='score'):
    if mode in ('lower','lowercontrast'):
        if mode=='lower':from lower_geometry import segment
        else:from lower_contrast_geometry import segment
        s=segment(rgb)
    elif mode=='contrast':
        from .contrast_geometry import segment
        s=segment(rgb)
    elif mode in ('score','stable','physical','wide'):s=base.segment(rgb)
    else:
        from right_geometry import segment
        s=segment(rgb)
    if mode in ('anchored','joint','phase','stable','physical','wide','contrast','lower','lowercontrast'):
        from core.inventory_quantity_reader.rtl_geometry import classify
        from .anchored_search import search
        markers=[]
        for index,unit in enumerate(s['units']):
            ranked=classify(s['density'],unit,s['baseline'])['methods']['ink_outline']
            if not ranked or ranked[0]['char']!='x':continue
            p=ranked[0]
            step=dict(p,visible=p['input_ink_visible'])
            mock=dict(candidates=[dict(steps=[step])])
            probe=dict(s,units=[unit])
            if old.prefix_guard(probe,mock)['passed']:
                markers.append((index,p))
                if mode in ('stable','physical','wide','contrast','lower','lowercontrast') and index==0:break
        if len(markers)!=1:
            return dict(text='',raw_text='',prefix_guard=dict(passed=False,reasons=['independent_prefix_ambiguous_or_missing']),review_required=True,approved=False)
        index,p=markers[0];s=dict(s,units=s['units'][index:],prefix_anchor=p)
        result=search(s,old.Scores(s['density']) if mode in ('stable','physical','wide','contrast','lower','lowercontrast') else Scores(s['density']),12 if mode in ('physical','wide','contrast','lower','lowercontrast') else 4)
        if mode in ('joint','phase','stable','physical','wide','contrast','lower','lowercontrast'):result=rerank(s,result,mode in ('phase','stable','physical','wide','contrast','lower','lowercontrast'),mode in ('physical','lower','lowercontrast'))
    else:result=old.search(s,Scores(s['density']) if mode!='geometry' else old.Scores(s['density']),4)
    result['raw_text']=result['text'];receipt=old.prefix_guard(s,result);result['prefix_guard']=receipt
    if not receipt['passed']:result['text']=''
    result['review_required']=True;result['approved']=False
    return result
