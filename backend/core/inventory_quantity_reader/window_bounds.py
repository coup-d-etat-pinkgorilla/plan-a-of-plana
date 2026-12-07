"""Exact tight bounding boxes on fixed L pixels; no recognition decisions."""
import numpy as np
from PIL import Image

class WindowBounds:
    def __init__(self,pixels,cutoff,max_width):
        self.pixels=pixels;self.h,self.w=pixels.shape
        self.cutoff=cutoff;self.max_width=min(max_width,self.w);self.tables={}
        self.mask=pixels>cutoff
    def _table(self,top):
        if top not in self.tables:
            mask=self.mask[top:];present=mask.any(axis=0)
            low=np.where(present,mask.argmax(axis=0)+top,self.h)
            high=np.where(present,self.h-1-mask[::-1].argmax(axis=0),-1)
            xs=np.arange(self.w);left=np.where(present,xs,self.w);right=np.where(present,xs,-1)
            indices=xs[:,None]+np.arange(self.max_width)[None,:]
            valid=indices<self.w;indices=np.minimum(indices,self.w-1)
            self.tables[top]=(
                np.minimum.accumulate(np.where(valid,low[indices],self.h),axis=1),
                np.maximum.accumulate(np.where(valid,high[indices],-1),axis=1),
                np.minimum.accumulate(np.where(valid,left[indices],self.w),axis=1),
                np.maximum.accumulate(np.where(valid,right[indices],-1),axis=1),
            )
        return self.tables[top]
    def part(self,left,right,top=0):
        if not (0<=left<right<=self.w and 0<=top<self.h and right-left<=self.max_width):
            raise ValueError('outside window geometry')
        low,high,xlow,xhigh=self._table(top);column=right-left-1
        if high[left,column]<0:return None
        return self.pixels[low[left,column]:high[left,column]+1,xlow[left,column]:xhigh[left,column]+1]

def array_rank(reader,part):
    key=((part.shape[1],part.shape[0]),part.tobytes());prepared=getattr(reader,'_prepared',None)
    if not hasattr(reader,'array_rank_stats'):reader.array_rank_stats=dict(hits=0,fallback=0)
    if prepared is not None and key in prepared:
        reader.array_rank_stats['hits']+=1;return prepared[key]
    reader.array_rank_stats['fallback']+=1
    with Image.fromarray(part) as image:return reader.rank(image)
