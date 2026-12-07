"""Vectorize the unchanged padded phase NCC, not a new scoring rule."""
from functools import lru_cache
import numpy as np
from PIL import Image
from .procedural_reader import ProceduralReader


class FastProceduralReader(ProceduralReader):
    @lru_cache(maxsize=64)
    def _matrices(self,size):
        matrices={}
        for char,refs in self.references.items():
            vectors=[]
            for ref in refs:
                if not (.8<=size[0]/ref.width<=1.25 and .8<=size[1]/ref.height<=1.25):continue
                with ref.resize(size,Image.Resampling.BILINEAR) as resized:
                    with Image.new('L',(size[0]+4,size[1]+4),0) as canvas:
                        canvas.paste(resized,(2,2))
                        for dx in (-.5,0,.5):
                            for dy in (-.5,0,.5):
                                with canvas.transform(canvas.size,Image.Transform.AFFINE,(1,0,dx,0,1,dy),Image.Resampling.BILINEAR) as shifted:
                                    vector=np.array(shifted,dtype=np.float64).ravel()
                                vector-=vector.mean();norm=np.linalg.norm(vector)
                                vectors.append(vector/norm if norm else np.zeros_like(vector))
            matrices[char]=np.array(vectors) if vectors else None
        return matrices

    @lru_cache(maxsize=4096)
    def _rank(self,size,pixels):
        with Image.frombytes('L',size,pixels) as part:
            with Image.new('L',(size[0]+4,size[1]+4),0) as canvas:
                canvas.paste(part,(2,2));vector=np.array(canvas,dtype=np.float64).ravel()
        vector-=vector.mean();norm=np.linalg.norm(vector)
        vector=vector/norm if norm else np.zeros_like(vector)
        result=[]
        for char,matrix in self._matrices(size).items():
            score=float(np.clip(np.einsum('ij,j->i',matrix,vector,optimize=False).max(),0,1)) if matrix is not None else 0.0
            result.append((score,char))
        return tuple(sorted(result,key=lambda pair:(-pair[0],pair[1])))
