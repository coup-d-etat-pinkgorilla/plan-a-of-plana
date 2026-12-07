"""Spatial checks for character portraits embedded in angled tactical cards."""
import numpy as np


def mean_rgb_error(bank, rows, cols, observed):
    """Return each portrait's mean absolute channel error on the same sampled pixels."""
    by_pixel = bank.transpose(1, 2, 3, 0)
    differences = np.subtract(by_pixel[rows, cols], observed[:, :, None], dtype=np.int16)
    np.abs(differences, out=differences)
    # Even a full 135x109 tile sums to less than 12 million per portrait.
    return differences.sum(axis=(0, 1), dtype=np.int32) / observed.size


def aligned_comparison(bank, work, origin):
    """Estimate one translation per drawing, then compare using disjoint pixels."""
    x,y = origin
    rows,cols = np.indices(work.shape[:2])
    u,v = cols-x,rows-y
    center = (cols>=31)&(cols<96)&(rows>=32)&(rows<81)
    interior = ((v>=9)&(v<=90)&(u+.1763*v>=27)&(u+.1763*v<=127)
                &~((v<29)&(u<77))&~((v>72)&((u<38)|(u>79))))
    fit_rows,fit_cols = np.where(interior & (rows%6==3) & (cols%6==3))
    target = work[fit_rows,fit_cols]
    count = len(bank)
    lowest_error = np.full(count,np.inf)
    offset_x = np.zeros(count,dtype=int)
    offset_y = np.zeros(count,dtype=int)
    for dx in range(-4,5):
        for dy in range(-3,4):
            error = mean_rgb_error(bank, fit_rows-y-dy, fit_cols-x-dx, target)
            better = error<lowest_error
            lowest_error[better] = error[better]
            offset_x[better],offset_y[better] = dx,dy

    variation = sum(np.abs(np.roll(work,2,axis=d)-np.roll(work,-2,axis=d)).mean(axis=2) for d in (0,1))
    texture = interior & (variation>=np.median(variation[interior]))
    scores = []
    for mask in (center,interior,texture):
        cy,cx = np.where(mask & (rows%2==0) & (cols%2==0))
        pixels = bank[np.arange(count)[:,None],cy-y-offset_y[:,None],cx-x-offset_x[:,None]]
        scores.append(1-np.abs(pixels-work[cy,cx]).mean(axis=(1,2))/255)
        if mask is interior:
            aligned_art = pixels
            observed = work[cy,cx]
    return scores, aligned_art, observed


def pairwise_evidence(aligned_art, observed, leader, groups):
    """Require the same leader to beat every competing form on an equally sized mask.

    The two source drawings choose the mask. The observed colours score the
    comparison only after the mask is fixed. Stable sorting resolves equal
    source differences in raster order.
    """
    competitors = np.flatnonzero(groups != groups[leader])
    reference = aligned_art[leader].astype(np.int16)
    own_error = np.abs(reference - observed).mean(axis=1)
    area = len(observed) // 2
    if area == 0 or not len(competitors):
        return 0.0, 0.0
    minimum_score = minimum_margin = 1.0
    for start in range(0, len(competitors), 32):
        others = aligned_art[competitors[start:start+32]].astype(np.int16)
        difference = np.abs(others - reference).sum(axis=2)
        mask = np.argsort(-difference, axis=1, kind="stable")[:, :area]
        other_error = np.abs(others - observed).mean(axis=2)
        own_cost = own_error[mask].mean(axis=1)
        other_cost = np.take_along_axis(other_error, mask, axis=1).mean(axis=1)
        minimum_score = min(minimum_score, float((1 - own_cost / 255).min()))
        minimum_margin = min(minimum_margin, float(((other_cost - own_cost) / 255).min()))
    return minimum_score, minimum_margin


def half_scores(bank, work, origin):
    """Allow equal shifts for each drawing on each side, away from the labels and centre seam."""
    x,y = origin
    width = work.shape[1]
    rows,cols = np.indices(work.shape[:2])
    middle = width//2
    safe = ((rows>=32)&(rows<=74)&(cols>=24)&(cols<=width-21)
            &(cols-x>=4)&(cols-x<bank.shape[2]-4)&(rows%4==0)&(cols%4==0))
    for side in (cols<middle-4,cols>middle+4):
        cy,cx = np.where(safe & side)
        target = work[cy,cx]
        scores = np.zeros(len(bank))
        for dx in range(-4,5):
            for dy in range(-3,4):
                value = 1-mean_rgb_error(bank, cy-y-dy, cx-x-dx, target)/255
                scores = np.maximum(scores,value)
        yield scores
