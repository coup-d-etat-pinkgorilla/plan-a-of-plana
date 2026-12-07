import numpy as np
from core.inventory_quantity_reader import rtl_layout as base
from .prefix_geometry3 import classify
from core.inventory_quantity_reader.prefix_strokes import observed as strokes_observed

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

