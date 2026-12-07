"""Frozen review-only quantity reader; no debug/runtime imports."""


def quantity_roi(size, right=None):
    """Expand only the left side; preserve the rightmost digit/K and native pixels.

    right (R-82) ends the strip before the crop's right edge: the list's column fit puts it at the slot's
    measured right edge, so the next card's tier label stays out as in the legacy client. None keeps the edge.
    """
    width, height = size
    left = round(width * 22 / 117)
    end = width if right is None else max(left + 1, min(width, int(right)))
    return (left, round(height * 62 / 95), end, height)
