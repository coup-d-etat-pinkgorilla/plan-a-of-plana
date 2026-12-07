"""Suggest inventory identities for human review within verified catalog order."""

PROFILES = frozenset({'equipment', 'ooparts'})
# Mean absolute RGB error in each half of the retained, downsampled photo.
MAX_REVIEW_ART_ERROR = 4
MIN_REVIEW_ART_MARGIN = 2


def review_art(crop):
    """Keep the two halves of the icon in RGB, excluding count and selection border."""
    import numpy as np
    from PIL import Image
    w, h = crop.size
    with crop.crop((w//6, h//7, 5*w//6, 2*h//3)) as art, art.resize((40,28),Image.Resampling.BOX) as small:
        return np.asarray(small.convert('RGB'), dtype=np.int16)


def matches_review_art(current, saved, alternatives):
    """Check location only. The independent detail panel must still identify the item."""
    import numpy as np
    from core.scanner_matching import image_has_visible_content
    if (current.size != saved.size or current.mode != saved.mode or
            not image_has_visible_content(current) or not image_has_visible_content(saved)):
        return False
    target, actual = review_art(saved), review_art(current)
    errors = np.abs(target - actual)
    if not alternatives:
        return current.tobytes() == saved.tobytes()
    rivals = np.abs(np.stack(alternatives) - actual)
    for half in (slice(None,20), slice(20,None)):
        own = errors[:,half].mean()
        next_best = rivals[:,:,half].mean(axis=(1,2,3)).min()
        if own > MAX_REVIEW_ART_ERROR or next_best - own < MIN_REVIEW_ART_MARGIN:
            return False
    return True


def order_choices(order, entries, pending):
    """Bound consecutive occupied positions by real identifications and catalog endpoints."""
    catalog = sorted(order, key=order.get)
    ranks = {key: rank for rank, key in enumerate(catalog)}
    anchors = sorted((row['observed_slot'], ranks[row['item_id']]) for row in entries
                     if row.get('observed_slot') is not None and row['item_id'] in ranks)
    if any(left >= right or low >= high for (left, low), (right, high) in zip(anchors, anchors[1:])):
        return {}
    if not anchors or not pending:
        return {}
    choices = {}
    # Catalog endpoints are outer bounds even when a prefix/suffix is unowned.
    # Never use them without a real anchor or across a missing observation.
    anchors = [(-1, -1), *anchors, (max(max(pending), anchors[-1][0]) + 1, len(catalog))]
    for (left, low), (right, high) in zip(anchors, anchors[1:]):
        if any(slot not in pending for slot in range(left + 1, right)):
            continue
        if high - low < right - left:
            return {}
        for slot in range(left + 1, right):
            choices[slot] = catalog[low + slot - left:high - (right - slot) + 1]
    return choices
