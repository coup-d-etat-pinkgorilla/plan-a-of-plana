from collections import OrderedDict
from hashlib import sha256
"""Batch the exact same window NCC queries; no new recognition thresholds."""
import numpy as np
from .window_bounds import WindowBounds
from .lattice_reader_v2 import LatticeReaderV2
from .separated_count import upright
from .bitmap_fast import tight
from core.inventory_count_bank import count_label
from core import recognition_thresholds as rt


from .batch_lattice import BatchLatticeReader
from .exact_clip import exact_max_scores

class WindowBatchReader(BatchLatticeReader):
    def _read_uncached(self,crop):
        preparation_key=(crop.mode,crop.size,sha256(crop.tobytes()).digest())
        if not hasattr(self,'_query_preparations'):
            self._query_preparations=OrderedDict()
            self.preparation_stats=dict(built=0,reused=0)
        if preparation_key in self._query_preparations:
            self.preparation_stats['reused']+=1
            self._query_preparations.move_to_end(preparation_key)
            self._prepared=self._query_preparations[preparation_key]
            try:return super(BatchLatticeReader,self)._read_uncached(crop)
            finally:self._prepared=None
        if not (110<=crop.width<=120 and 90<=crop.height<=100):return super(BatchLatticeReader,self)._read_uncached(crop)
        ink=count_label(crop,self.max_height)
        if ink is None:return super(BatchLatticeReader,self)._read_uncached(crop)
        with upright(ink) as normalized:label=tight(normalized)
        ink.close()
        if label is None:return super(BatchLatticeReader,self)._read_uncached(crop)
        pixels=np.array(label,dtype=np.uint8);w,h=label.size;label.close()
        soft=rt.value('inventory.count_label.ink_soft')
        min_width=max(2,int(min(im.width for refs in self.references.values() for im in refs)*.8)-1)
        max_width=round(max(im.width for refs in self.references.values() for im in refs)*1.25)+1
        grouped={};seen=set();bounds=WindowBounds(pixels,soft,max_width)
        for left in range(w):
            tops=sorted({0,*[h-v for v in self.x_heights if v<h]}) if left<=self.prefix_budget else (0,)
            for right in range(left+min_width,min(w,left+max_width)+1):
                for top in tops:
                    part=bounds.part(left,right,top)
                    if part is None:continue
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
                scores=exact_max_scores(vectors,matrix) if matrix is not None else np.zeros(len(queries))
                for rank,score in zip(rankings,scores):rank.append((float(score),char))
            for (key,_),rank in zip(queries,rankings):prepared[key]=tuple(sorted(rank,key=lambda p:(-p[0],p[1])))
        self._query_preparations[preparation_key]=prepared
        self._query_preparations.move_to_end(preparation_key)
        if len(self._query_preparations)>2:self._query_preparations.popitem(last=False)
        self.preparation_stats['built']+=1
        self._prepared=prepared
        try:return super(BatchLatticeReader,self)._read_uncached(crop)
        finally:self._prepared=None
