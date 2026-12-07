"""Draw navigation captions from geometric layout, with the installed Korean title font."""
import numpy as np
from PIL import Image,ImageDraw,ImageFilter
from core.native_sampled_digits import _distance_to


def ink(font,char):
    l,t,r,b=font.getbbox(char)
    with Image.new('L',(r-l,b-t)) as im:
        ImageDraw.Draw(im).text((-l,-t),char,font=font,fill=255)
        return im.crop(im.getbbox())


def sample(array,u,v):
    u=np.clip(u,0,array.shape[1]-1.000001)
    v=np.clip(v,0,array.shape[0]-1.000001)
    i,j=u.astype(int),v.astype(int)
    fx,fy=u-i,v-j
    top=(1-fx)*array[j,i]+fx*array[j,i+1]
    bot=(1-fx)*array[j+1,i]+fx*array[j+1,i+1]
    return (1-fy)*top+fy*bot


def text(canvas,entry,font,fg):
    with ink(font,entry['char']) as glyph:
        if 'shape' not in entry:
            l,t,r,b=entry['box']
            with glyph.resize((r-l,b-t),Image.Resampling.LANCZOS) as mask:
                canvas.paste(tuple(fg),(l,t),mask)
            return
        left,right=entry['cut']
        x0,y0,x1,y1=entry['visible']
        yy,xx=np.indices((canvas.height,right-left))
        hx=(xx+.5-x0)/(x1-x0)-.5
        hy=(yy+.5-y0)/(y1-y0)-.5
        tx,ty,w,h,shear,angle,xcurve,ycurve,bend,weight,edge=entry['shape']
        u=11.5+(hx+.5)*w+tx+shear*hy+xcurve*hy*hy+bend*hx*hy
        v=11.5+(hy+.5)*h+ty+angle*hx+ycurve*hx*hx
        alpha=np.pad(np.asarray(glyph,dtype=float)/255.,12)
        binary=alpha>.5
        signed=_distance_to(~binary)-_distance_to(binary)
        signed-=.5*np.sign(signed)
        fringe=(alpha>0)&(alpha<1)
        signed[fringe]=alpha[fringe]-.5
        mask=1/(1+np.exp(-np.clip((sample(signed,u,v)+weight)/edge,-80,80)))
        with canvas.crop((left,0,right,canvas.height)) as bg:
            back=np.asarray(bg,dtype=float)
            rgb=np.rint(back+(np.asarray(fg)-back)*mask[:,:,None]).astype('uint8')
        with Image.fromarray(rgb) as part:canvas.paste(part,(left,0))


def draw(layout,font):
    size=tuple(layout['size'])
    im=Image.new('RGB',size)
    pen=ImageDraw.Draw(im)
    for start,end,color in layout['background']:
        pen.rectangle((0,start,size[0]-1,end-1),fill=tuple(color))
    if 'underline' in layout:
        box,color=layout['underline']
        pen.rectangle(tuple(box),fill=tuple(color))
    if 'help' in layout:
        (l,t,r,b),color,mark=layout['help']
        with Image.new('L',size) as shadow:
            ImageDraw.Draw(shadow).rounded_rectangle((l+2,t+6,r+2,b+6),radius=10,fill=65)
            with shadow.filter(ImageFilter.GaussianBlur(4)) as faded:im.paste((60,60,60),(0,0),faded)
        pen.rounded_rectangle((l,t,r-1,b-1),radius=10,fill=tuple(color))
        text(im,dict(char='?',box=mark),font,(255,255,255))
    for letter in layout['letters']:
        text(im,letter,font,layout['ink'])
    return im
