import numpy as np
from core.inventory_quantity_reader import rtl_layout as base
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
    edge=int(sx.max()+1);leftedge=int(sx.min());completed=[];cache={};transitions={}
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
                    key=(at,origin_y,count<5,bool(count))
                    if key not in transitions:
                        digitrows=[r for c in '0123456789' if (r:=score(c,at)) is not None] if count<5 else []
                        xr=score('x',at) if count else None
                        if xr and (abs(xr['x']-s['prefix_anchor']['x'])>3 or abs(xr['y']-s['prefix_anchor']['y'])>2):xr=None
                        transitions[key]=(digitrows,xr)
                    digitrows,xr=transitions[key]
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
        if len(distinct)==24:break
    flags=list(s['flags'])
    if support[:,0].any() or support[:,-1].any() or support[0,:].any() or support[-1,:].any():flags.append('observed_ink_touches_input_boundary')
    if distinct and any(r['visible']<1 for r in distinct[0]['steps']):flags.append('partially_observed_glyph')
    if not distinct:flags.append('x_completion_not_observed')
    return dict(status='research_candidate' if distinct else 'incomplete',text=distinct[0]['text'] if distinct else '',candidates=distinct,
                flags=sorted(set(flags)),approved=False,review_required=True,line_box=s['line_box'],baseline=baseline,
                left_support=leftedge,right_support=edge,placements_evaluated=len(cache),beam_width=beam_width)

