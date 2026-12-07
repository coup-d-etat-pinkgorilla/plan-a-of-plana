"""Sample the two tier letters in their original basic-screen registration frame."""
from io import BytesIO
import numpy as np
from PIL import Image,ImageDraw
from core.native_sampled_digits import _distance_to


def outline(font,char):
    l,t,r,b=font.getbbox(char)
    with Image.new('L',(r-l,b-t)) as tile:
        ImageDraw.Draw(tile).text((-l,-t),char,font=font,fill=255)
        with tile.crop(tile.getbbox()) as cut:
            a=np.pad(np.asarray(cut,dtype=float)/255.,12)
    binary=a>.5
    d=_distance_to(~binary)-_distance_to(binary)
    d-=.5*np.sign(d)
    fringe=(a>0)&(a<1)
    d[fringe]=a[fringe]-.5
    return d


def layer(src,box,p):
    x,y,w,h,slant=box
    yy,xx=np.indices((30,35))
    v=(yy+.5-y)/h-.5
    u=(xx+.5-x-slant*(yy-y-h/2))/w-.5
    # Smooth variations of the typographic placement, taper and antialiased edge.
    terms=np.stack(np.broadcast_arrays(np.ones_like(u),u,v,u*v,u*u,v*v),axis=-1)
    sx=11.5+(u+.5)*(src.shape[1]-24)+terms@p[:6]
    sy=11.5+(v+.5)*(src.shape[0]-24)+terms@p[6:12]
    sx=np.clip(sx,0,src.shape[1]-1.000001)
    sy=np.clip(sy,0,src.shape[0]-1.000001)
    i,j=sx.astype(int),sy.astype(int)
    fx,fy=sx-i,sy-j
    top=src[j,i]*(1-fx)+src[j,i+1]*fx
    bottom=src[j+1,i]*(1-fx)+src[j+1,i+1]*fx
    edge=((1-fy)*top+fy*bottom)+terms@p[12:18]
    return 1/(1+np.exp(-np.clip(edge/p[18],-50,50)))


def png(tier,font,layout):
    masks=[layer(outline(font,c),g['box'],g['warp']) for c,g in zip(tier,layout['letters'],strict=True)]
    rgb=np.rint(255-np.maximum(*masks)[:,:,None]*(255-np.asarray(layout['color']))).astype('uint8')
    with Image.fromarray(rgb) as im,BytesIO() as stream:
        im.save(stream,'PNG')
        return stream.getvalue()
