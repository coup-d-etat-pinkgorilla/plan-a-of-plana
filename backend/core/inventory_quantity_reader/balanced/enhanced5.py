"""Fail-closed independent prefix grid for joined artwork; no legacy reader."""
import numpy as np
from core.inventory_quantity_reader import rtl_reader as old,rtl_layout as base
from . import prefix_geometry3 as geometry
from .prefix_guard3 import prefix_guard
from .anchored_search import search
from .candidate import rerank
from .prefix_arms import arms
from .enhanced import read as stable_read,local_units
from .enhanced2 import expanded
from .bottom_geometry import segment
from core.inventory_quantity_reader.prefix_strokes import glyph_colour

def markers(s,units,first_priority=False):
    result=[];arm_cache={};edge=max(r['x']+r['w'] for r in s['baseline_seeds'])
    for i,u in enumerate(units):
        u=expanded(s,u) if 'placement_center' not in u else u
        if 'placement_center' in u:
            ib=base.ROWS['x']['ink_box'];bx=round(u['placement_center']-(ib[0]+ib[2])/2);by=s['baseline']-ib[3]
            possible=False
            for y in range(by-2,by+3):
                for x in range(bx-3,bx+4):
                    key=(x,y)
                    if key not in arm_cache:arm_cache[key]=min(arms(s,dict(x=x,y=y)))>0
                    possible|=arm_cache[key]
            if not possible:continue
        rank=geometry.classify(s['density'],u,s['baseline'])['methods']['ink_outline']
        if not rank or rank[0]['char']!='x':continue
        p=rank[0]
        if min(arms(s,p))<=0:continue
        if edge-(p['x']+base.ROWS['x']['ink_box'][2])<geometry.ADVANCE-3:continue
        receipt=prefix_guard(dict(s,units=[u]),dict(candidates=[dict(steps=[dict(p,visible=p['input_ink_visible'])])]))
        if receipt['passed']:
            result.append((u,p))
            if first_priority and i==0:break
    unique=[]
    for u,p in sorted(result,key=lambda pair:pair[1]['loss']):
        if any(abs(p['x']-q['x'])<=3 and abs(p['y']-q['y'])<=2 for _,q in unique):continue
        unique.append((u,p))
    return unique

def grid_units(s):
    q=s['density'];b=s['baseline'];yy,xx=np.mgrid[:q.shape[0],:q.shape[1]]
    v=xx+geometry.SLOPE*(yy-b);t=base.PREP['x']['t'];ty,tx=np.where(t>.06)
    uv=tx+geometry.SLOPE*(ty-base.ROWS['x']['ink_box'][3])
    width=float(uv.max()-uv.min()+1)+2*np.ceil(2.5*base.META['scale'])
    units=[]
    for lo in range(q.shape[1]):
        hi=lo+width;mask=(yy>=max(0,b-geometry.INK_HEIGHT-2))&(yy<min(q.shape[0],b+2))&(v>=lo)&(v<hi)
        my,mx=np.where(mask)
        if not len(mx):continue
        units.append(dict(index=lo,u=[lo,hi],box=[int(mx.min()),int(my.min()),int(mx.max()+1),int(my.max()+1)],mask=mask,forced_split=False,placement_center=(lo+hi)/2+geometry.SLOPE*5))
    return units

def read(rgb,mode='prefix3'):
    previous=stable_read(rgb,'quarter')
    if previous['text']:return previous
    s=segment(rgb)
    if s['status']!='segmented':return previous
    s['glyph_colour']=glyph_colour(rgb)
    marked=markers(s,s['units'],True);route='expanded'
    if len(marked)!=1:marked=markers(s,local_units(s));route='local'
    if len(marked)!=1:marked=markers(s,grid_units(s));route='grid'
    if len(marked)!=1:return dict(text='',raw_text='',prefix_guard=dict(passed=False,reasons=['independent_prefix_ambiguous_or_missing'],marker_count=len(marked)),approved=False,review_required=True)
    unit,p=marked[0];s=dict(s,units=[unit],prefix_anchor=p)
    if mode=='chroma3':s['color_valid']=geometry.density(rgb)[1]<24
    result=search(s,old.Scores(s['density']),12)
    if mode=='balanced5':
        from .balanced_rank import rerank as rank_interval
        result=rank_interval(s,result)
    else:result=rerank(s,result,True,True,False,True)
    result['raw_text']=result['text'];guard=prefix_guard(s,result);guard['route']=route
    result['prefix_guard']=guard
    if not guard['passed']:result['text']=''
    result['approved']=False;result['review_required']=True
    return result
