"""Sample a tier badge and its separate glyph planes on the registered camera grid."""
import numpy as np
from PIL import Image


def transformed(arr, params, fill):
    dx, dy, sx, sy, shear = params
    h, w = arr.shape
    affine = (sx, shear, (1-sx)*w/2 - shear*h/2 + dx, 0, sy, (1-sy)*h/2 + dy)
    with Image.fromarray(arr) as image:
        with image.transform((w, h), Image.Transform.AFFINE, affine,
                             Image.Resampling.BILINEAR, fillcolor=fill) as out:
            return np.array(out)


def softsample(arr,x,y):
    h,w=arr.shape
    x=np.clip(x,0,w-1.001)
    y=np.clip(y,0,h-1.001)
    ix=np.floor(x).astype(int)
    iy=np.floor(y).astype(int)
    fx=x-ix
    fy=y-iy
    return ((1-fy)*((1-fx)*arr[iy,ix]+fx*arr[iy,ix+1])+
            fy*((1-fx)*arr[iy+1,ix]+fx*arr[iy+1,ix+1]))


class Badge:
    def __init__(self, bg, ink, masks, canvas, native, style):
        summed = np.sum(masks,axis=0)
        # Partition the source-rendered ink by its real character mask. Keep its antialias coverage.
        weights = np.divide(masks,np.maximum(summed,1))
        residual = (ink>0) & (summed==0)
        if residual.any():
            centers=[np.average(np.indices(m.shape)[1],weights=m) for m in masks]
            idx=np.abs(np.indices(ink.shape)[1][None,:,:]-np.array(centers)[:,None,None]).argmin(axis=0)
            for i in range(len(masks)):
                weights[i][residual & (idx==i)]=1
        back = transformed(bg,style[:5],250).astype(float)
        self.base = (255-back)*style[10]+np.clip((255-back)/5,0,1)*style[11]
        self.parts = [transformed(np.uint8(np.rint(ink*weight)),style[5:10],0).astype(float)
                      for weight in weights]
        self.centers=[]
        for part in self.parts:
            y,x=np.indices(part.shape)
            self.centers.append((np.average(x,weights=part),np.average(y,weights=part)))
        w,h=canvas
        nw,nh=native
        self.scale=(w/nw,h/nh)
        self.y,self.x=np.indices((nh,nw),dtype=float)
        self.x=(self.x+.5)*self.scale[0]-.5
        self.y=(self.y+.5)*self.scale[1]-.5

    def plane(self,arr,center,warp):
        dx,dy,sx,sy,slant=warp[:5]
        x=self.x+dx+(self.x-center[0])*sx+(self.y-center[1])*slant
        y=self.y+dy+(self.y-center[1])*sy
        # Two subpixel taps per axis with separate horizontal/vertical footprint.
        ax,ay=warp[5:7]
        return sum(softsample(arr,x+u*ax,y+v*ay) for u in (-1,1) for v in (-1,1))*.25

    def draw(self,p):
        h,w=self.base.shape
        background=self.plane(self.base,(w/2,h/2),p[:7])*p[7]
        layers=[]
        for i,(part,center) in enumerate(zip(self.parts,self.centers)):
            k=8*(i+1)
            layers.append(self.plane(part,center,p[k:k+7])*p[k+7])
        return 255-np.maximum(background,np.sum(layers,axis=0))


