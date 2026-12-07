"""Validation reuse only for privately constructed, owned immutable reference arrays."""
import weakref
import numpy as np

_verified={}
STATS=dict(registered=0,hits=0,misses=0)

def verify_and_freeze(matrix):
    # Called immediately after local construction, before any view is exposed.
    if not (matrix.dtype==np.float64 and matrix.ndim==2 and matrix.flags.owndata and
            matrix.flags.c_contiguous and matrix.size and np.isfinite(matrix).all() and np.max(np.abs(matrix))<=1.):return False
    matrix.setflags(write=False);key=id(matrix)
    def expired(ref):
        if _verified.get(key) is ref:_verified.pop(key,None)
    _verified[key]=weakref.ref(matrix,expired);STATS['registered']+=1
    return True

def bounded_finite_reference(matrix):
    ref=_verified.get(id(matrix))
    if ref is not None and ref() is matrix and not matrix.flags.writeable:
        STATS['hits']+=1;return True
    if ref is not None:_verified.pop(id(matrix),None)
    STATS['misses']+=1
    return bool(np.isfinite(matrix).all() and np.max(np.abs(matrix))<=1.)
