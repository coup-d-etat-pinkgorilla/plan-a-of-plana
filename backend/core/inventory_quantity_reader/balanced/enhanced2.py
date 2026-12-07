"""Lower-stroke placement and outline-preserving independent x proposals."""
import numpy as np
from core.inventory_quantity_reader import rtl_reader as old,rtl_layout as base
from . import prefix_geometry2 as geometry
from .prefix_guard2 import prefix_guard
from .anchored_search import search
from .candidate import rerank
from .enhanced import local_units
from .bottom_geometry import segment

def expanded(s,u):
    # The generator's outline is 2.5 source pixels; include its whole target
    # pixel footprint on the leading side, without shifting observed pixels.
    pad=int(np.ceil(2.5*base.META['scale']))
    lo,hi=u['u'];lo-=pad
    yy,xx=np.mgrid[:s['density'].shape[0],:s['density'].shape[1]]
    v=xx+geometry.SLOPE*(yy-s['baseline'])
    mask=(yy>=u['box'][1])&(yy<u['box'][3])&(v>=lo)&(v<hi)
    my,mx=np.where(mask)
    return dict(u,u=[lo,hi],mask=mask,box=[int(mx.min()),int(my.min()),int(mx.max()+1),int(my.max()+1)])

def markers(s,units,first_priority=False):
    result=[]
    edge=max(r['x']+r['w'] for r in s['baseline_seeds'])
    for i,u in enumerate(units):
        u=expanded(s,u)
        rank=geometry.classify(s['density'],u,s['baseline'])['methods']['ink_outline']
        if not rank or rank[0]['char']!='x':continue
        p=rank[0]
        # A quantity prefix must have observed suffix support. The tolerance
        # is the existing horizontal placement tolerance, not a score cutoff.
        if edge-(p['x']+base.ROWS['x']['ink_box'][2])<geometry.ADVANCE-3:continue
        receipt=prefix_guard(dict(s,units=[u]),dict(candidates=[dict(steps=[dict(p,visible=p['input_ink_visible'])])]))
        if receipt['passed']:
            result.append((u,p))
            if first_priority and i==0:break
    unique=[]
    for u,p in sorted(result,key=lambda pair:pair[1]['loss']):
        if any(abs(p['x']-q['x'])<=2 and abs(p['y']-q['y'])<=2 for _,q in unique):continue
        unique.append((u,p))
    return unique

def read(rgb,mode='prefix2'):
    s=segment(rgb)
    if s['status']!='segmented':return dict(text='',raw_text='',prefix_guard=dict(passed=False,reasons=['no_line']),approved=False,review_required=True)
    marked=markers(s,s['units'],True);route='original_lower_center'
    if len(marked)!=1:marked=markers(s,local_units(s));route='local_lower_center'
    if len(marked)!=1:
        from .contrast_geometry import segment as alt_segment
        alt=alt_segment(rgb)
        if alt['status']=='segmented':
            recovered=markers(alt,alt['units'],True)
            if len(recovered)!=1:recovered=markers(alt,local_units(alt))
            if len(recovered)==1:s=alt;marked=recovered;route='contrast_lower_center'
    if len(marked)!=1:return dict(text='',raw_text='',prefix_guard=dict(passed=False,reasons=['independent_prefix_ambiguous_or_missing']),approved=False,review_required=True)
    unit,p=marked[0];s=dict(s,units=[unit],prefix_anchor=p)
    result=rerank(s,search(s,old.Scores(s['density']),12),True,True,False,True)
    result['raw_text']=result['text'];guard=prefix_guard(s,result);guard['route']=route
    result['prefix_guard']=guard
    if not guard['passed']:result['text']=''
    result['approved']=False;result['review_required']=True
    return result
