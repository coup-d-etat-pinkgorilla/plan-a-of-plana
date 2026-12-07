"""Generate the reviewed 1280x720 inventory count masks from the local font."""
import numpy as np
from PIL import Image
from .rtl_private_font import private_font, raster

def outlined(mask):
    pad = 3
    coverage = np.pad(np.asarray(mask, dtype=np.float64) / 255, pad)
    rgb = np.zeros((*coverage.shape, 3), dtype=np.float64)
    alpha = np.zeros_like(coverage)
    d = 2.5
    offsets = ((d,-d), (-d,d), (d,d), (-d,-d), (-d,0), (d,0), (0,d), (0,-d))
    with Image.fromarray(coverage.astype(np.float32)) as base:
        for x, y in offsets:
            with base.transform(base.size, Image.Transform.AFFINE, (1,0,-x,0,1,y),
                                Image.Resampling.BILINEAR) as layer:
                shadow = np.asarray(layer, dtype=np.float64)
            rgb = shadow[...,None] + rgb * (1-shadow[...,None])
            alpha = shadow + alpha * (1-shadow)
    rgb = np.array([45,70,100])/255 * coverage[...,None] + rgb * (1-coverage[...,None])
    alpha = coverage + alpha * (1-coverage)
    straight = np.divide(rgb,alpha[...,None],out=np.zeros_like(rgb),where=alpha[...,None]>0)
    return np.rint(np.clip(np.dstack((straight,alpha)),0,1)*255)/255

def warp_numpy(pixels, matrix, width, height):
    # The reviewed OpenCV linear warp rounds source positions to its 32-phase interpolation table.
    # The diagonal transform makes x and y independent, including affine rounding.
    a,_,tx = map(float,matrix[0])
    _,b,ty = map(float,matrix[1])
    # OpenCV inverts the full affine matrix, then rounds the row offset and column delta separately.
    inverse_det=1/(a*b)
    ax=b*inverse_det
    by=a*inverse_det
    def phase(t):
        scaled=(t >> 5)
        return scaled >> 5, (scaled & 31).astype(np.float32)/32
    xs,fx=phase(np.rint(np.arange(width*4)*ax*1024).astype(int)+round(-ax*tx*1024)+16)
    ys,fy=phase(np.rint((np.arange(height*4)*by-by*ty)*1024).astype(int)+16)
    dx=fx[None,:];dy=fy[:,None]
    def sample(x,y):
        valid=(x>=0)&(x<pixels.shape[1])
        valid=valid[None,:]&((y>=0)&(y<pixels.shape[0]))[:,None]
        z=pixels[np.clip(y,0,pixels.shape[0]-1)[:,None],np.clip(x,0,pixels.shape[1]-1)[None,:]]
        return z*valid[:,:,None]
    high=(sample(xs,ys)*((1-dx)*(1-dy))[:,:,None] + sample(xs+1,ys)*(dx*(1-dy))[:,:,None]
          + sample(xs,ys+1)*((1-dx)*dy)[:,:,None] + sample(xs+1,ys+1)*(dx*dy)[:,:,None])
    # INTER_AREA integer 4x4 decimation sums its 16 taps in raster order.
    out = np.zeros((height,width,4),dtype=np.float32)
    for y in range(4):
        out += high[y::4,0::4] + high[y::4,1::4] + high[y::4,2::4] + high[y::4,3::4]
    return out/16



def generate(raw, meta):
    result = {}
    with private_font(raw, meta['font_sha256']) as (gdi, dc):
        for row in meta['chars']:
            char = row['char']
            metrics, mask = raster(gdi, dc, char, 44)
            if mask is None:
                raise ValueError('empty inventory glyph')
            with mask:
                if any(row['source_metrics'][key] != value for key,value in metrics.items()):
                    raise ValueError('unexpected inventory glyph geometry')
                box, = row['layout']['glyph_boxes_ui_y_up']
                x0,y0,x1,y1 = box['bounds']
                if (box['character'] != char or not all(float(n).is_integer() for n in box['bounds'])
                        or mask.size != (x1-x0,y1-y0)):
                    raise ValueError('unexpected glyph placement')
                rgba = outlined(mask)
            left,top,right,bottom = row['projected_bounds']
            scale = meta['scale']
            matrix = np.array([[scale*4,0,((x0-3)*scale-left)*4],
                               [0,scale*4,(-(y1+3)*scale-top)*4]],dtype=np.float32)
            premul = np.dstack((rgba[:,:,:3]*rgba[:,:,3,None],rgba[:,:,3])).astype(np.float32)
            projected = warp_numpy(premul,matrix,right-left,bottom-top)
            alpha = projected[:,:,3]
            rgb = projected[:,:,:3]+1-alpha[:,:,None]
            v = 255-np.array([45,70,99])
            result[char+'_t'] = np.clip(((255-rgb*255)*v).sum(2)/v.dot(v),0,1).astype(np.float32)
            result[char+'_a'] = alpha
    return result
