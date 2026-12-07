"""Bound the existing center, user-preference, profile and full-image decisions."""
from dataclasses import dataclass
import numpy as np


@dataclass
class Scores:
    ids: np.ndarray
    low: np.ndarray
    high: np.ndarray

    def restrict(self, include):
        return Scores(self.ids[include],self.low[include],self.high[include])


def rivals(values):
    """Strongest other identity at each index. The product uses zero for a singleton."""
    strongest=int(np.argmax(values))
    result=np.full(len(values),values[strongest],dtype=float)
    result[strongest]=max(values[:strongest].max(initial=0.),values[strongest+1:].max(initial=0.))
    return result


def intervals(ids, cost, delta):
    # The triangle and reverse triangle inequalities on the same RGB sample grid.
    # Keep a small outward allowance for the product's separately averaged channels.
    scale=96*96*3*255
    return Scores(ids,np.maximum(0.,1-(cost+delta)/scale-1e-12),
                  np.minimum(1.,1-np.abs(cost-delta)/scale+1e-12))


def preferred(scores, user, threshold, margin):
    """All possible user returns, and whether the bundled ranking can still run."""
    if not user:
        return set(),True
    extra = sorted(user.keys()-set(scores.ids))
    if extra:
        scores=Scores(np.concatenate((scores.ids,extra)),np.r_[scores.low,np.zeros(len(extra))],
                      np.r_[scores.high,np.zeros(len(extra))])
    values=np.fromiter((user.get(k,-1.) for k in scores.ids),float)
    other_low=rivals(np.maximum(scores.low,values))
    other_high=rivals(np.maximum(scores.high,values))
    possible=(values>=scores.low)&(values>=threshold)&(values-other_low>=margin-1e-12)
    certain=(values>=scores.high)&(values>=threshold)&(values-other_high>margin+1e-12)
    return set(scores.ids[possible]),not np.any(certain)


def bundled(scores, cutoffs, margin):
    if not len(scores.ids):
        return np.zeros(0,dtype=bool),False
    other_low=rivals(scores.low)
    other_high=rivals(scores.high)
    possible=(scores.high>=cutoffs)&(scores.high-other_low>=margin-1e-12)
    certain=(scores.low>=cutoffs)&(scores.low-other_high>margin+1e-12)
    return possible,not np.any(certain)


def global_gate(center, user, inside, threshold, margin, outside_score):
    preferred_ids,fallback=preferred(center,user,threshold,margin)
    states=set()
    for k in preferred_ids:
        if k in inside:
            states.add('inside')
        elif outside_score<=threshold or user[k]>=outside_score:
            states.add('outside')
        else:
            states.add('unverified')
    if fallback:
        member=np.fromiter((k in inside for k in center.ids),bool)
        winners,weak=bundled(center,np.where(member,threshold,outside_score),margin)
        if np.any(winners&member):states.add('inside')
        if np.any(winners&~member):states.add('outside')
        if weak:states.add('unverified')
    return states


def slot(center, full, user, threshold, margin, *, detail_required, no_detail_port, floor):
    """Include every control-flow result. A non-singleton requires independent review."""
    preferred_ids,fallback=preferred(center,user,threshold,margin)
    states={('below_floor',None) if no_detail_port and user[k]<floor else ('user_confirmed_grid_sample',str(k))
            for k in preferred_ids}
    if not fallback:return states
    if not len(center.ids):
        states.add(('detail' if detail_required else 'no_profile_templates',None))
        return states
    def record_positive(stage,winners,source):
        if no_detail_port:
            if threshold<floor and np.any(winners&(stage.low<floor)):states.add(('below_floor',None))
            winners=winners&(stage.high>=floor)
        states.update((source,str(k)) for k in stage.ids[winners])
    winners,to_full=bundled(center,threshold,margin)
    record_positive(center,winners,'grid_icon_template')
    if not to_full:return states
    winners,weak=bundled(full,threshold,margin)
    record_positive(full,winners,'grid_same_crop_rematch')
    if weak:
        if detail_required:
            states.add(('detail',None))
        else:
            # Without required detail, a weak identity can be shown as a review item.
            # Only the same possible top-ranked identity may reach that row.
            perhaps_top=full.high>=rivals(full.low)
            if no_detail_port and full.low.max()<floor:
                states.add(('below_floor',None))
            if no_detail_port:perhaps_top &= full.high>=floor
            states.update(('review',str(k)) for k in full.ids[perhaps_top])
    return states
