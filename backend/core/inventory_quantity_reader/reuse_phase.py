"""Exact nine half-pixel phases for the existing two-zero-pixel L canvas."""
import numpy as np
from .exact_primitives import padded_uint16
from PIL import Image

def half_phases(resized):
    if resized.mode!='L':
        phases=[]
        with Image.new('L',(resized.width+4,resized.height+4),0) as canvas:
            canvas.paste(resized,(2,2))
            for dx in (-.5,0,.5):
                for dy in (-.5,0,.5):
                    with canvas.transform(canvas.size,Image.Transform.AFFINE,(1,0,dx,0,1,dy),Image.Resampling.BILINEAR) as shifted:
                        phases.append(np.frombuffer(shifted.tobytes(),dtype=np.uint8).reshape(shifted.height,shifted.width).copy())
        return phases
    pixels=np.frombuffer(resized.tobytes(),dtype=np.uint8).reshape(resized.height,resized.width)
    # One extra zero border supplies all neighbor views without roll/copies.
    extended=padded_uint16(pixels);center=extended[:,1:-1];phases=[]
    for sx in (-1,0,1):
        horizontal=center+(extended[:,:-2] if sx<0 else extended[:,2:]) if sx else center*2
        for sy in (-1,0,1):
            # Do not round horizontal interpolation before combining both axes.
            value=(horizontal[1:-1]+(horizontal[:-2] if sy<0 else horizontal[2:]))//4 if sy else horizontal[1:-1]//2
            phases.append(value.astype(np.uint8))
    return phases
