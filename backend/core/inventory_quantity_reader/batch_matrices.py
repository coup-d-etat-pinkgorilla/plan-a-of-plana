"""Same row order and arithmetic, batched allocation / elementwise operations."""
from functools import lru_cache
import numpy as np
from PIL import Image
from .reference_certificate import verify_and_freeze
from .reuse_phase import half_phases

def normalize_rows(matrix):
    matrix-= (matrix.sum(axis=1)/matrix.shape[1])[:,None]
    # Keep each row's original dot/sqrt; no einsum or reduction reassociation.
    norms=np.array([np.sqrt(row.dot(row)) for row in matrix])
    np.divide(matrix,norms[:,None],out=matrix,where=norms[:,None]!=0)
    matrix[norms==0]=0.
    return matrix

class BatchMatrices:
    @lru_cache(maxsize=256)
    def _matrices(self,size):
        if not hasattr(self,'matrix_stats'):self.matrix_stats=dict(shapes=0,resized=0,reused=0,transforms=0)
        self.matrix_stats['shapes']+=1;matrices={}
        for char,refs in self.references.items():
            vectors=[];prepared={}
            for ref in refs:
                if not (.8<=size[0]/ref.width<=1.25 and .8<=size[1]/ref.height<=1.25):continue
                with ref.resize(size,Image.Resampling.BILINEAR) as resized:
                    self.matrix_stats['resized']+=1;key=(resized.mode,resized.tobytes())
                    if key in prepared:
                        self.matrix_stats['reused']+=1;vectors.extend(prepared[key]);continue
                    phases=[pixels.ravel() for pixels in half_phases(resized)]
                    self.matrix_stats['transforms']+=len(phases)
                    prepared[key]=phases;vectors.extend(phases)
            matrices[char]=normalize_rows(np.array(vectors,dtype=np.float64)) if vectors else None
            if matrices[char] is not None:verify_and_freeze(matrices[char])
        return matrices
