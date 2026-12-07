"""Continuous density geometry and independent prefix competition. No image normalization."""
import numpy as np
from core.inventory_quantity_reader.rtl_ops import components as connected_components, holes
from core.inventory_quantity_reader.rtl_templates import META, BANK

CHARS='x0123456789K';ROWS={r['char']:r for r in META['chars']}
INK_HEIGHT=max(r['ink_box'][3]-r['ink_box'][1] for r in META['chars'])
ADVANCE=float(np.median([r['advance_pixels'] for r in META['chars'] if r['char'].isdigit()]))

# Derive separator inclination from generated round digit geometry, never an
# observed quantity or candidate winner. Do not resample the observed image.
slopes=[]
for ch in '0689':
    t=BANK[ch+'_t'];ys,xs=np.where(t>.2);lo,hi=ys.min(),ys.max()
    centers=[]
    for a,b in ((lo+1,lo+4),(hi-3,hi)):
        y,x=np.where(t[a:b]>.2);centers.append((float((y+a).mean()),float(x.mean())))
    slopes.append((centers[0][1]-centers[1][1])/(centers[1][0]-centers[0][0]))
SLOPE=float(np.median(slopes))


def density(rgb):
    rgb=np.asarray(rgb,dtype=float);v=255-np.array([45,70,99])
    a=np.clip(((255-rgb)*v).sum(2)/v.dot(v),0,1)
    residual=np.sqrt(((rgb-(255-a[:,:,None]*v))**2).mean(2))
    return a.astype('float32'),residual


def segment(rgb):
    """No candidate ranking calls here. Returns immutable geometry and pixels."""
    q,residual=density(rgb);h,w=q.shape
    structural=((q>.18)&(residual<24)).astype('uint8')
    n,labels,stats,_=connected_components(structural)
    components=[]
    for i,(x,y,cw,ch,area) in enumerate(stats[1:],1):
        if area>=5 and 5<=ch<=INK_HEIGHT+5:
            components.append(dict(id=i,x=int(x),y=int(y),w=int(cw),h=int(ch),area=int(area),bottom=int(y+ch)))
    if not components:return dict(status='no_line',units=[],density=q,structural=structural,components=[])
    # Baseline grouping is geometry-only. No desired x/digit count or spelling.
    groups=[]
    for c in components:
        group=[r for r in components if abs(r['bottom']-c['bottom'])<=2]
        groups.append((sum(min(r['area'],200) for r in group),len(group),c['bottom'],group))
    _,_,_,group=max(groups,key=lambda r:r[:3])
    bottom=int(round(np.median([r['bottom'] for r in group])))
    top=max(0,bottom-INK_HEIGHT-2);end=min(h,bottom+2)
    old_span=[max(0,min(r['x'] for r in group)-2),min(w,max(r['x']+r['w'] for r in group)+2)]
    selected_ids=[r['id'] for r in group]
    # Segment the LOWER part of the selected baseline independently. A stroke
    # connected to artwork above is not discarded with its tall parent blob.
    # Character identity and candidate scores are unavailable at this stage.
    seed_height=min(r['ink_box'][3]-r['ink_box'][1] for r in META['chars'])
    seed_top=max(0,bottom-seed_height)
    seed_bottom=min(h,bottom+2)
    _,seed_labels,seed_stats,_=connected_components(structural[seed_top:seed_bottom])
    seeds=[]
    for i,(sx,sy,sw,sh,area) in enumerate(seed_stats[1:],1):
        by=int(seed_top+sy+sh)
        if area>=5 and sh>=5 and abs(by-bottom)<=2 and sy+sh<seed_bottom-seed_top:
            seeds.append(dict(id=i,x=int(sx),y=int(seed_top+sy),w=int(sw),h=int(sh),area=int(area),bottom=by))
    # Start with components overlapping the original baseline anchors, then
    # extend to adjacent lower-baseline components, on either side symmetrically.
    anchored=[r for r in seeds if any(max(r['x'],g['x'])<min(r['x']+r['w'],g['x']+g['w']) for g in group)]
    grown=list(anchored)
    while grown:
        lo=min(r['x'] for r in grown);hi=max(r['x']+r['w'] for r in grown)
        extra=[r for r in seeds if r not in grown and r['x']<=hi+ADVANCE and r['x']+r['w']>=lo-ADVANCE]
        if not extra:break
        grown.extend(extra)
    if not grown:
        return dict(status='no_lower_baseline_support',units=[],density=q,structural=structural,components=components)
    # Recovery may extend the original crop, never shrink its upper-stroke
    # extent just because the lower seed has a narrower serif or diagonal.
    left=min(old_span[0],max(0,min(r['x'] for r in grown)-2))
    right=max(old_span[1],min(w,max(r['x']+r['w'] for r in grown)+2))
    seed_structure=np.zeros_like(structural,dtype=bool)
    seed_structure[seed_top:seed_bottom]=np.isin(seed_labels,[r['id'] for r in grown])
    y,x=np.mgrid[top:end,left:right]
    structure=seed_structure[top:end,left:right]
    u=x+SLOPE*(y-bottom)
    ui=np.rint(u).astype(int);umin=int(ui.min());umax=int(ui.max())
    energy=np.bincount((ui-umin).ravel(),weights=(q[top:end,left:right]*structure).ravel(),minlength=umax-umin+1)
    occupied=energy>.15;runs=[];start=None
    for i,on in enumerate(np.r_[occupied,False]):
        if on and start is None:start=i
        elif not on and start is not None:
            if i-start>=2:runs.append((start,i))
            start=None
    boundaries=[];forced=0
    for a,b in runs:
        if b-a<=ADVANCE*1.55:
            boundaries.append([a+umin-.5,b+umin-.5,False]);continue
        count=max(2,round((b-a)/ADVANCE));cuts=[a]
        for k in range(1,count):
            middle=a+(b-a)*k/count
            options=range(max(cuts[-1]+3,round(middle)-3),min(b-2,round(middle)+4))
            cut=min(options,key=lambda j:(energy[j-1:j+1].mean(),abs(j-middle)),default=round(middle))
            cuts.append(cut)
        cuts.append(b);forced+=1
        boundaries.extend([aa+umin-.5,bb+umin-.5,True] for aa,bb in zip(cuts,cuts[1:]))
    # Mid-gap cuts partition the whole line, preserving faint strokes between
    # structural runs. No raw density is thresholded, expanded or normalized.
    if boundaries:
        for i in range(len(boundaries)-1):
            cut=(boundaries[i][1]+boundaries[i+1][0])/2
            boundaries[i][1]=cut;boundaries[i+1][0]=cut
        boundaries[0][0]=float(u.min())-.5;boundaries[-1][1]=float(u.max())+.5
    units=[];coverage=np.zeros_like(q,dtype=np.int16)
    yy,xx=np.mgrid[:h,:w];all_u=xx+SLOPE*(yy-bottom)
    for index,(a,b,split) in enumerate(boundaries):
        mask=(yy>=top)&(yy<end)&(xx>=left)&(xx<right)&(all_u>=a)&(all_u<b)
        if not mask.any():continue
        ry,rx=np.where(mask);box=[int(rx.min()),int(ry.min()),int(rx.max()+1),int(ry.max()+1)]
        coverage+=mask
        units.append(dict(index=index,u=[float(a),float(b)],box=box,mask=mask,forced_split=split))
    line_mask=np.zeros_like(q,dtype=bool);line_mask[top:end,left:right]=True
    partition_exact=bool(np.array_equal(coverage,line_mask.astype('int16'))) if units else False
    flags=[]
    if forced:flags.append('joined_run_split_without_candidate_feedback')
    if left==0 or right==w:flags.append('line_touches_horizontal_input_boundary')
    if len(units)<2:flags.append('too_few_units')
    if not partition_exact:flags.append('partition_gap_or_overlap')
    if left<old_span[0] or right>old_span[1]:flags.append('line_extended_by_lower_baseline_components')
    return dict(status='segmented',line_box=[left,top,right,end],baseline=bottom,slope=SLOPE,
        units=units,density=q,structural=structural,components=components,selected_components=selected_ids,
        partition_exact=partition_exact,flags=flags,energy=energy.tolist(),u_origin=umin,
        baseline_seed_box=[0,seed_top,w,seed_bottom],baseline_seeds=grown,previous_line_x=old_span)


from functools import lru_cache

@lru_cache(maxsize=12)
def _glyph_masks(ch):
    # Only immutable, bundled glyph arrays are cached; never observed pixels.
    t=BANK[ch+'_t'];a=BANK[ch+'_a']
    pos=(t>.06).astype('float32');neg=(((a>.02)&(t<=.06))|holes(t>.06)).astype('float32')
    pos.setflags(write=False);neg.setflags(write=False)
    return pos,neg,pos.sum()

def classify(q,unit,baseline):
    """Native grid only. No width/height normalization, no word dictionary."""
    x0,y0,x1,y1=unit['box'];unitmask=unit['mask'].astype('float32')
    rows={m:[] for m in ('rectangle','ink_only','ink_outline')}
    center=(unit['u'][0]+unit['u'][1])/2
    # Don't let a large empty margin on the first/last cell set glyph placement:
    # measured structural support is separate from the preserved full cell.
    support=(q>.18)&unit['mask'];sy,sx=np.where(support)
    lower_support=support.copy();lower_support[:max(0,baseline-min(r['ink_box'][3]-r['ink_box'][1] for r in META['chars']))]=False;lower_support[baseline:]=False
    ly,lx=np.where(lower_support)
    if not len(sx):return dict(status='empty_unit',methods=rows)
    observed_boundary=bool(support[0,:].any() or support[-1,:].any() or support[:,0].any() or support[:,-1].any())
    center=float(unit.get('placement_center',np.median(lx if len(lx) else sx)));boundaries=[]
    for ch in CHARS:
        t=BANK[ch+'_t'];a=BANK[ch+'_a'];th,tw=t.shape
        pos,neg,pos_total=_glyph_masks(ch)
        ib=ROWS[ch]['ink_box'];base_x=round(center-(ib[0]+ib[2])/2);base_y=baseline-ib[3]
        best={m:None for m in rows}
        for dy in range(-2,3):
            for dx in range(-3,4):
                x,y=base_x+dx,base_y+dy
                # Intersect coordinates; missing pixels are NEVER synthesized.
                # A template's transparent padding may be outside the input
                # while its entire ink remains visible. Record ink separately.
                ix0,iy0=max(0,x),max(0,y)
                ix1,iy1=min(q.shape[1],x+tw),min(q.shape[0],y+th)
                if ix1<=ix0 or iy1<=iy0:continue
                tx0,ty0=ix0-x,iy0-y;tx1,ty1=ix1-x,iy1-y
                observed=q[iy0:iy1,ix0:ix1];valid=unitmask[iy0:iy1,ix0:ix1]
                template=t[ty0:ty1,tx0:tx1]
                observed_pos=pos[ty0:ty1,tx0:tx1];observed_neg=neg[ty0:ty1,tx0:tx1]
                p=observed_pos*valid;n=observed_neg*valid
                if p.sum()<1 or n.sum()<1:continue
                visible=float(p.sum()/pos_total)
                # Scores only use this unit. Track hidden template ink so a
                # partial match cannot silently masquerade as a complete glyph.
                if visible<.80:continue
                input_visible=float(observed_pos.sum()/pos_total)
                gain=float(np.clip((observed*template*p).sum()/max(1e-6,(template*template*p).sum()),.2,1.2))
                diff=(observed-gain*template)**2/(gain*gain)
                positive=float((diff*p).sum()/p.sum())
                losses=dict(ink_only=positive,
                    ink_outline=.5*positive+.5*float((observed**2*n).sum()/n.sum())/(gain*gain),
                    rectangle=float((diff*valid).sum()/max(1,valid.sum())))
                for method,loss in losses.items():
                    flags=[]
                    # Even a narrow wrong template may fit fully inside a
                    # clipped digit. Candidate coverage alone is insufficient.
                    if observed_boundary:flags.append('observed_ink_touches_input_boundary')
                    if input_visible<1-1e-6:flags.append('template_ink_outside_input')
                    if visible<input_visible-1e-6:flags.append('template_ink_outside_unit')
                    if x<0 or y<0 or x+tw>q.shape[1] or y+th>q.shape[0]:flags.append('template_canvas_intersects_input_boundary')
                    row=dict(char=ch,loss=loss,x=x,y=y,gain=gain,template_visible=visible,
                        input_ink_visible=input_visible,unit_ink_missing_fraction=input_visible-visible,
                        input_box=[ix0,iy0,ix1,iy1],template_box=[tx0,ty0,tx1,ty1],
                        review_required=bool(flags),flags=flags,approved=False)
                    if best[method] is None or loss<best[method]['loss']:best[method]=row
        for method in rows:
            if best[method] is not None:rows[method].append(best[method])
    for method in rows:rows[method].sort(key=lambda r:(r['loss'],r['char']))
    return dict(status='ranked' if rows['ink_outline'] else 'no_template_fits',methods=rows)
