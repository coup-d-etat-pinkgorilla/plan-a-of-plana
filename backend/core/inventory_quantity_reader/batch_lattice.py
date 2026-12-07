"""Batch the exact same window NCC queries; no new recognition thresholds."""
import numpy as np
from .lattice_reader_v2 import LatticeReaderV2
from .separated_count import upright,tight
from core.inventory_count_bank import count_label
from core import recognition_thresholds as rt


class BatchLatticeReader(LatticeReaderV2):
    def rank(self,part):
        key=(part.size,part.tobytes())
        prepared=getattr(self,'_prepared',None)
        if prepared is not None and key in prepared:return prepared[key]
        return super().rank(part)

    def _read_uncached(self,crop):
        if not (110<=crop.width<=120 and 90<=crop.height<=100):return super()._read_uncached(crop)
        ink=count_label(crop,self.max_height)
        if ink is None:return super()._read_uncached(crop)
        with upright(ink) as normalized:label=tight(normalized)
        ink.close()
        if label is None:return super()._read_uncached(crop)
        pixels=np.array(label,dtype=np.uint8);w,h=label.size;label.close()
        soft=rt.value('inventory.count_label.ink_soft')
        min_width=max(2,int(min(im.width for refs in self.references.values() for im in refs)*.8)-1)
        max_width=round(max(im.width for refs in self.references.values() for im in refs)*1.25)+1
        grouped={};seen=set()
        for left in range(w):
            tops=sorted({0,*[h-v for v in self.x_heights if v<h]}) if left<=self.prefix_budget else (0,)
            for right in range(left+min_width,min(w,left+max_width)+1):
                for top in tops:
                    window=pixels[top:h,left:right]
                    ys,xs=np.nonzero(window>soft)
                    if not len(xs):continue
                    part=window[ys.min():ys.max()+1,xs.min():xs.max()+1]
                    size=(part.shape[1],part.shape[0]);key=(size,part.tobytes())
                    if key in seen:continue
                    seen.add(key)
                    vector=np.pad(part,2).astype(np.float64).ravel();vector-=vector.mean();norm=np.linalg.norm(vector)
                    vector=vector/norm if norm else np.zeros_like(vector)
                    grouped.setdefault(size,[]).append((key,vector))
        prepared={}
        for size,queries in grouped.items():
            vectors=np.array([v for _,v in queries]);rankings=[[] for _ in queries]
            for char,matrix in self._matrices(size).items():
                scores=np.clip(np.einsum('qp,tp->qt',vectors,matrix,optimize=False).max(axis=1),0,1) if matrix is not None else np.zeros(len(queries))
                for rank,score in zip(rankings,scores):rank.append((float(score),char))
            for (key,_),rank in zip(queries,rankings):prepared[key]=tuple(sorted(rank,key=lambda p:(-p[0],p[1])))
        self._prepared=prepared
        try:return super()._read_uncached(crop)
        finally:self._prepared=None
