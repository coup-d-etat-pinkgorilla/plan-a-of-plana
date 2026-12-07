"""Unknown background interval, using only glyph ink and white-outline alpha.

No background texture is generated, fitted, read, or subtracted.  At each
pixel any underlying density in [0,1] is allowed through transparent alpha.
"""
import numpy as np
from core.inventory_quantity_reader import rtl_layout as base
from .candidate import shifted

def rerank(s,result):
    q=s['density'];rendered=[];union=np.zeros_like(q,dtype=bool)
    for c in result.get('candidates',[]):
        ink=np.zeros_like(q);alpha=np.zeros_like(q)
        for step in c['steps']:
            p=base.PREP[step['char']];t=p['t'];a=base.BANK[step['char']+'_a'];x,y=step['x'],step['y'];h,w=t.shape
            l,r=max(0,x),min(q.shape[1],x+w);top,bottom=max(0,y),min(q.shape[0],y+h)
            if l>=r or top>=bottom:continue
            ti=np.zeros_like(q);ai=np.zeros_like(q);ti[top:bottom,l:r]=t[top-y:bottom-y,l-x:r-x];ai[top:bottom,l:r]=a[top-y:bottom-y,l-x:r-x]
            fx=step['anchor']+p['left']-x
            ink=np.maximum(ink,shifted(ti,fx,0));alpha=np.maximum(alpha,shifted(ai,fx,0))
        variants=[]
        for dx in (-.5,-.25,0,.25,.5):
            for dy in (-.5,-.25,0,.25,.5):
                ti=shifted(ink,dx,dy);ai=np.maximum(ti,shifted(alpha,dx,dy))
                variants.append((dx,dy,ti,ai));union|=ai>.02
        rendered.append(variants)
    for c,variants in zip(result.get('candidates',[]),rendered):
        scores=[]
        for dx,dy,ink,alpha in variants:
            gain=np.clip((q*ink*union).sum()/max(1e-6,(ink*ink*union).sum()),.2,1.2)
            low=gain*ink;high=low+1-alpha
            error=((q-low)**2+np.maximum(low-q,0)**2+np.maximum(q-high,0)**2)/2
            scores.append((float(error[union].mean()/gain**2),dx,dy))
        c['local_score']=c['score'];c['score'],dx,dy=min(scores);c['phase']=[dx,dy]
    result.get('candidates',[]).sort(key=lambda c:c['score'])
    result['text']=result['candidates'][0]['text'] if result.get('candidates') else ''
    return result
