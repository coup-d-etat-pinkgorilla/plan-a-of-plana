"""BLAS only shortlists; the retained winner uses the original einsum reduction.

For binary64 bounded factors |x|<=1, a P-term dot has conservative absolute
error O(P^2 eps). 16*P^2*eps covers both summation implementations, product
rounding and accumulation (P*eps<1/16). Retain every row within twice that
budget of the BLAS maximum. Unsupported numerical inputs use the full old
operation. This is not a recognition score or acceptance tolerance.
"""
import numpy as np
from .reference_certificate import bounded_finite_reference

STATS=dict(calls=0,queries=0,reference_products=0,exact_products=0,fallback_calls=0)

def old_scores(queries,references):
    return np.clip(np.einsum('qp,tp->qt',queries,references,optimize=False).max(axis=1),0,1)

def exact_max_scores(queries,references):
    if queries.ndim!=2 or references.ndim!=2 or queries.shape[1]!=references.shape[1] or not references.shape[0] or not queries.shape[1]:
        raise ValueError('Invalid dot-product shapes')
    STATS['calls']+=1;STATS['queries']+=len(queries)
    STATS['reference_products']+=len(queries)*len(references)
    p=queries.shape[1];eps=np.finfo(np.float64).eps
    safe=(queries.dtype==np.float64 and references.dtype==np.float64 and p*eps<1/16 and
          np.isfinite(queries).all() and bounded_finite_reference(references) and
          (not queries.size or np.max(np.abs(queries))<=1.))
    if not safe:
        STATS['fallback_calls']+=1;STATS['exact_products']+=len(queries)*len(references)
        return old_scores(queries,references)
    if not len(queries):return np.zeros(0,dtype=np.float64)
    estimate=queries @ references.T
    budget=16.*p*p*eps
    peaks=estimate.max(axis=1);result=np.empty(len(queries),dtype=np.float64)
    for i,peak in enumerate(peaks):
        candidates=np.flatnonzero(estimate[i]>=peak-2*budget)
        # Keep original row views and the exact old equation/reduction.
        exact=max(float(np.einsum('qp,tp->qt',queries[i:i+1],references[j:j+1],optimize=False)[0,0]) for j in candidates)
        STATS['exact_products']+=len(candidates)
        result[i]=exact
    return np.clip(result,0,1)
