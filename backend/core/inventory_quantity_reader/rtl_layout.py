"""Right-pivot geometry: source advances, bearings and shared alignment."""
from .rtl_geometry import segment, ROWS, META, BANK, holes

S=META['scale']; CHARS='x0123456789K'
PREP={}
for ch in CHARS:
    r=ROWS[ch];g=r['source_metrics'];t=BANK[ch+'_t'];a=BANK[ch+'_a']
    # Ideal right-pivot single-glyph minX = minX - advance. The source's
    # even-widget/printed-width correction is GLOBAL, absorbed in anchor.
    bx=r['layout']['glyph_boxes_ui_y_up'][0]['bounds'][0]
    correction=(bx-(g['minX']-g['advance']))*S
    pos=t>.06;neg=((a>.02)&~pos)|holes(pos)
    PREP[ch]=dict(t=t,pos=pos,neg=neg,left=r['projected_bounds'][0]-correction,
                  top=r['projected_bounds'][1],advance=r['advance_pixels'])

