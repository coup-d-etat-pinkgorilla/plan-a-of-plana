"""Additional pixel evidence for the seven detail icons with only generated references."""
import numpy as np
from PIL import Image


NEW_ELEPH_KEYS = frozenset("Item_Icon_SecretStone_" + student for student in (
    "akane_school_uniform", "konoka", "koyuki_pajama", "kurumi", "niko", "otogi", "rena",
))


def consistent_eleph_panel(observed, reference):
    if reference is None:
        return False
    with reference.resize(observed.size, Image.Resampling.LANCZOS) as expected:
        base = np.asarray(expected, dtype=np.float64)
    with observed.convert("RGB") as color:
        actual = np.asarray(color, dtype=np.float64)
    if np.ptp(actual) <= 2:
        return False
    positive = base > 0
    if not np.any(positive) or np.any(actual[~positive] > 1):
        return False
    # Each channel admits an interval for the global brightness gain. A rendered
    # card must have one positive gain consistent with every pixel after rounding.
    light = actual[positive]
    template = base[positive]
    lower = ((light-1)/template).max()
    # White may be the result of saturation, so it supplies no upper bound.
    bounded = light < 255
    upper = ((light[bounded]+1)/template[bounded]).min() if np.any(bounded) else float("inf")
    return bool(upper > 0 and lower <= upper)
