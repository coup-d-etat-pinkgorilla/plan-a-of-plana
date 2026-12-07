"""Enclose the competition scores without access to the registered template at read time."""
import numpy as np
from PIL import Image, ImageFilter


def normalized(image):
    a=np.asarray(image,dtype=float).reshape(-1)
    a-=a.mean()
    length=np.linalg.norm(a)
    return a/length if length else a


class RegionalBasis:
    """Six geometry-dependent projections per region, including the constant."""
    def __init__(self,local,shifts=None):
        h,w=local.shape
        y,x=np.indices((h,w))
        self.group=((y*3//h*8+x*8//w)*3+np.digitize(local,[105,210])).ravel()
        self.count=np.maximum(1,np.bincount(self.group,minlength=72))
        flat=local.astype(float).ravel()
        flat-=flat.mean()
        flat/=max(1.e-15,np.linalg.norm(flat))
        fields=[flat]
        if shifts is None:shifts=((0,1),(0,-1),(1,0),(-1,0))
        fields.extend(np.roll(flat.reshape(h,w),shift,(0,1)).ravel() for shift in shifts)
        self.axes=[]
        for field in fields:
            d=field-(self.sums(field)/self.count)[self.group]
            for _ in range(2):
                for axis in self.axes:
                    d-=axis*self.sums(d*axis)[self.group]
            magnitude=np.sqrt(self.sums(d*d))
            self.axes.append(d*np.divide(1.,magnitude,out=np.zeros_like(magnitude),where=magnitude>1e-9)[self.group])

    def sums(self,values):
        return np.bincount(self.group,weights=values,minlength=len(self.count))

    def coordinates(self,vec):
        mean=self.sums(vec)/self.count
        residual=vec-mean[self.group]
        coeffs=[mean*np.sqrt(self.count)]
        for axis in self.axes:
            projection=self.sums(residual*axis)
            residual-=axis*projection[self.group]
            coeffs.append(projection)
        return np.asarray(coeffs),np.sqrt(self.sums(residual*residual))


class Matcher:
    @classmethod
    def entry(cls,image,radius):
        shifts=[(y,x) for y in range(-2,3) for x in range(-2,3) if (x,y)!=(0,0)]
        with image.filter(ImageFilter.GaussianBlur(radius)) as smoothed:
            return cls(smoothed,shifts)

    def __init__(self,image,shifts=None):
        self.size=image.size
        self.rgb=np.asarray(image.convert('RGB'),dtype=float)
        self.basis=RegionalBasis(np.asarray(image.convert('L')),shifts)

    def enroll(self,original):
        coeffs,radii=self.basis.coordinates(normalized(original.convert('L')))
        error=np.abs(np.asarray(original.convert('RGB'),dtype=float)-self.rgb).mean()/255.
        return dict(terms=coeffs.round(12).tolist(),energy=radii.round(12).tolist(),color_error=float(error))

    def bounds(self,crop,record):
        with crop.convert('L') as g,g.resize(self.size,Image.Resampling.LANCZOS) as scaled:
            coeffs,norms=self.basis.coordinates(normalized(scaled))
        c=float(np.sum(coeffs*np.asarray(record['terms'])))
        r=float(norms@record['energy'])+1.e-8
        with crop.convert('RGB') as rgb,rgb.resize(self.size,Image.Resampling.LANCZOS) as q:
            color=1.-np.abs(np.asarray(q,dtype=float)-self.rgb).mean()/255.
        delta=record['color_error']+1.e-10
        return max(-1.,c-r),min(1.,c+r),max(0.,color-delta),min(1.,color+delta)
