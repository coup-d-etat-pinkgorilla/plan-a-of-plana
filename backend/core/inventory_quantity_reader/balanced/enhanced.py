"""Independent connected-prefix proposals, retaining native observation pixels."""
import numpy as np
from core.inventory_quantity_reader import rtl_reader as old,rtl_geometry as geometry
from core.inventory_quantity_reader import rtl_layout as base
from core.inventory_quantity_reader.rtl_ops import components
from core.inventory_quantity_reader.prefix_strokes import glyph_colour
from .anchored_search import search
from .candidate import rerank

def markers(s,units,first_priority=False):
    result=[]
    for i,u in enumerate(units):
        rank=geometry.classify(s['density'],u,s['baseline'])['methods']['ink_outline']
        if not rank or rank[0]['char']!='x':continue
        p=rank[0]
        receipt=old.prefix_guard(dict(s,units=[u]),dict(candidates=[dict(steps=[dict(p,visible=p['input_ink_visible'])])]))
        if receipt['passed']:
            result.append((u,p))
            if first_priority and i==0:break
    # Repeated geometry proposals for the same observed x are not two prefixes.
    unique=[]
    for u,p in sorted(result,key=lambda pair:pair[1]['loss']):
        if any(abs(p['x']-q['x'])<=2 and abs(p['y']-q['y'])<=2 for _,q in unique):continue
        unique.append((u,p))
    return unique

def local_units(s):
    q=s['density'];h,w=q.shape;b=s['baseline'];height=min(r['ink_box'][3]-r['ink_box'][1] for r in base.META['chars'])
    top=max(0,b-height);end=min(h,b)
    _,labels,stats,_=components(s['structural'][top:end])
    yy,xx=np.mgrid[:h,:w];u=xx+geometry.SLOPE*(yy-b);units=[]
    for index,(x,y,cw,ch,area) in enumerate(stats[1:],1):
        if area<5 or ch<5 or abs(top+y+ch-b)>2:continue
        sy,sx=np.where(labels==index);su=sx+geometry.SLOPE*(sy+top-b)
        lo,hi=float(su.min())-1.5,float(su.max())+1.5
        if hi-lo>geometry.ADVANCE*2:continue
        mask=(yy>=max(0,b-geometry.INK_HEIGHT-2))&(yy<min(h,b+2))&(u>=lo)&(u<hi)
        my,mx=np.where(mask)
        units.append(dict(index=index,u=[lo,hi],box=[int(mx.min()),int(my.min()),int(mx.max()+1),int(my.max()+1)],mask=mask,forced_split=False))
    return units

def read(rgb,mode='components'):
    if mode in ('bottom','over','quarter'):
        from .bottom_geometry import segment
        s=segment(rgb)
    else:s=base.segment(rgb)
    if s['status']!='segmented':return dict(text='',raw_text='',prefix_guard=dict(passed=False,reasons=['no_line']),approved=False,review_required=True)
    # Every route checks the prefix against the strip's own glyph colour (R-72).
    s['glyph_colour']=colour=glyph_colour(rgb)
    marked=markers(s,s['units'],True);route='original'
    if len(marked)!=1:
        marked=markers(s,local_units(s));route='local_components'
    if len(marked)!=1 and mode in ('components','over','bottom','quarter'):
        from .contrast_geometry import segment
        alt=segment(rgb)
        alt['glyph_colour']=colour
        if alt['status']=='segmented':
            recovered=markers(alt,alt['units'],True)
            if len(recovered)!=1:recovered=markers(alt,local_units(alt))
            if len(recovered)==1:s=alt;marked=recovered;route='contrast_components'
            else:
                # A slanted partition can cut the leading x arm when artwork
                # joins the component above. Include the generator's existing
                # outline footprint, without changing observed pixels or scores.
                # All units compete independently; never use a numeric hypothesis
                # to choose geometry, and never rescue a losing x placement.
                from .enhanced2 import expanded
                from .prefix_arms import arms
                recovered=markers(alt,[expanded(alt,u) for u in alt['units']])
                if len(recovered)==1:
                    unit,p=recovered[0]
                    edge=max(r['x']+r['w'] for r in alt['baseline_seeds'])
                    if (min(arms(alt,p))>0 and
                            edge-(p['x']+base.ROWS['x']['ink_box'][2])>=geometry.ADVANCE-3):
                        s=alt;marked=recovered;route='contrast_outline_components'
    if len(marked)!=1:return dict(text='',raw_text='',prefix_guard=dict(passed=False,reasons=['independent_prefix_ambiguous_or_missing']),approved=False,review_required=True)
    unit,p=marked[0];s=dict(s,units=[unit],prefix_anchor=p)
    result=search(s,old.Scores(s['density']),12)
    result=rerank(s,result,True,True,mode=='over',mode=='quarter')
    result['raw_text']=result['text'];guard=old.prefix_guard(s,result);guard['route']=route
    result['prefix_guard']=guard
    if not guard['passed']:result['text']=''
    result['approved']=False;result['review_required']=True
    return result
