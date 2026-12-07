"""Project local Korean UI artwork and text into the registered name rectangle."""
from math import ceil,isfinite
import numpy as np
from PIL import Image

def nine_slice(source, dimensions, borders, *, native_ui_extent=False):
    if native_ui_extent:
        if (not isinstance(dimensions,(list,tuple)) or len(dimensions)!=2
                or any(type(n)is not int or not 1<=n<=4096 for n in dimensions)
                or dimensions[0]*dimensions[1]>4*1048576):
            raise ValueError('native UI extent exceeds bounded canvas')
        dimensions=tuple(dimensions)
    else:raise ValueError("native sprite dimensions required")
    if not isinstance(borders,(list,tuple)) or len(borders)!=4 or any(type(n) is not int or n<0 for n in borders):
        raise ValueError('invalid borders')
    left,top,right,bottom=borders;w,h=dimensions
    if left+right>=min(w,source.width) or top+bottom>=min(h,source.height):
        raise ValueError('nonempty slice center required')
    sx=[0,left,source.width-right,source.width];sy=[0,top,source.height-bottom,source.height]
    dx=[0,left,w-right,w];dy=[0,top,h-bottom,h]
    result=Image.new('RGBA',dimensions)
    for j in range(3):
        for i in range(3):
            target=(dx[i+1]-dx[i],dy[j+1]-dy[j])
            if not all(target):continue
            with source.crop((sx[i],sy[j],sx[i+1],sy[j+1])) as section:
                with section.resize(target,Image.Resampling.BILINEAR) as scaled:result.paste(scaled,(dx[i],dy[j]))
    return result

def outline8(coverage,*,glyph_rgb,effect_rgba,final_alpha,distance):
    if coverage.mode!='L':raise ValueError('explicit L glyph coverage required')
    values=(*glyph_rgb,*effect_rgba,final_alpha,*distance)
    if not all(isfinite(x) for x in values):raise ValueError('non-finite renderer input')
    if len(glyph_rgb)!=3 or len(effect_rgba)!=4 or len(distance)!=2:raise ValueError('invalid input shape')
    if not all(0<=x<=1 for x in (*glyph_rgb,*effect_rgba,final_alpha)):raise ValueError('colour/alpha outside unit range')
    if any(abs(x)>32 for x in distance):raise ValueError('outline exceeds bounded static scope')
    dx,dy=distance;px,py=ceil(abs(dx)),ceil(abs(dy))
    # Source UI is y-up; Pillow coverage is y-down.
    offsets=((dx,-dy),(-dx,dy),(dx,dy),(-dx,-dy),(-dx,0),(dx,0),(0,dy),(0,-dy))
    size=(coverage.width+2*px,coverage.height+2*py)
    base=np.zeros((size[1],size[0]),dtype=np.float64)
    base[py:py+coverage.height,px:px+coverage.width]=np.asarray(coverage,dtype=np.float64)/255
    rgb=np.zeros((*base.shape,3),dtype=np.float64);alpha=np.zeros(base.shape,dtype=np.float64)
    def over(color,a):
        nonlocal rgb,alpha
        rgb=np.asarray(color)[None,None,:]*a[...,None]+rgb*(1-a[...,None])
        alpha=a+alpha*(1-a)
    with Image.fromarray(base.astype(np.float32)) as mask:
        for x,y in offsets:
            with mask.transform(size,Image.Transform.AFFINE,(1,0,-x,0,1,y),Image.Resampling.BILINEAR) as shifted:
                # ApplyShadow: effect.a*finalAlpha, then original vertex.a.
                shadow=np.asarray(shifted,dtype=np.float64)*effect_rgba[3]*final_alpha*final_alpha
                over(effect_rgba[:3],shadow)
    over(glyph_rgb,base*final_alpha)
    straight=np.divide(rgb,alpha[...,None],out=np.zeros_like(rgb),where=alpha[...,None]>0)
    out=np.concatenate((straight,alpha[...,None]),axis=2)
    image=Image.fromarray(np.uint8(np.rint(np.clip(out,0,1)*255)),'RGBA')
    return image,dict(padding=[px,py],offsets_ui_y_up=[list(x) for x in offsets],
        shadow_alpha_rule='coverage*effectAlpha*finalAlpha*originalVertexAlpha; originalVertexAlpha=finalAlpha',
        limits=['Straight-alpha CPU composition; no PMA material selection.','Coverage/raster/metrics supplied by caller, not learned from captures.'])

def render_name(native, origin, base, badge, world, box, window):
    width, height = window
    left, top = origin
    scale = height / 1665
    screen = np.array([[scale,0,width/2],[0,-scale,height/2],[0,0,1]])
    to_screen = screen @ world @ np.array([[1,0,left],[0,-1,top],[0,0,1]])
    x,y,right,bottom = box
    inverse = np.linalg.inv(to_screen) @ np.array([[1,0,x],[0,1,y],[0,0,1]])
    if base.size != (right-x,bottom-y) or (badge is not None and badge.size != base.size):
        raise ValueError("Inconsistent name scene dimensions")
    with native.transform(base.size, Image.Transform.AFFINE, tuple(inverse[:2].reshape(-1)), Image.Resampling.BICUBIC) as ink:
        with base.copy() as canvas, Image.new("RGBA",base.size,"white") as letters:
            letters.putalpha(ink)
            canvas.alpha_composite(letters)
            if badge is not None:
                canvas.alpha_composite(badge)
            return canvas.convert("RGB")
