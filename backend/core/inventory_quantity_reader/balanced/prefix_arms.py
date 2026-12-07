"""Pure observed four-arm contrast. No files, labels or source identifiers."""
import numpy as np
from core.inventory_quantity_reader import rtl_layout as base

def arms(s,p):
    t=base.PREP['x']['t'];a=base.BANK['x_a'];yy,xx=np.mgrid[:t.shape[0],:t.shape[1]];ib=base.ROWS['x']['ink_box'];cx=(ib[0]+ib[2])/2;cy=(ib[1]+ib[3])/2
    gx,gy=xx+p['x'],yy+p['y'];valid=(gx>=0)&(gy>=0)&(gx<s['density'].shape[1])&(gy<s['density'].shape[0]);obs=np.zeros_like(t);obs[valid]=s['density'][gy[valid],gx[valid]]
    result=[]
    for xm in (xx<cx,xx>=cx):
        for ym in (yy<cy,yy>=cy):
            pos=(t>.18)&xm&ym&valid;neg=(a>.02)&(t<=.06)&xm&ym&valid
            result.append(float(np.median(obs[pos])-np.median(obs[neg])) if pos.any() and neg.any() else -1)
    return result
