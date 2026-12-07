"""Require coherent evidence in the parts of the two elephs that actually differ."""
import numpy as np
from PIL import Image
from core.inventory_detail_colour import _pixels, _local_agreement


class ElephLocalEvidence:
    def __init__(self, assets, image_for, size):
        self.size = size
        self.references = {}
        for asset in assets:
            profile, key = asset.identity.split(":", 1)
            if profile != "student_elephs":
                continue
            image = image_for(asset.path)
            if image is None or key in self.references:
                raise ValueError("missing or duplicate eleph template")
            with image.resize(size, Image.Resampling.LANCZOS) as rendered:
                self.references[key] = _pixels(rendered)

    def accepts(self, crop, key):
        if crop.size != self.size or key not in self.references or len(self.references)<2:
            return False
        observed = _pixels(crop)
        reference = self.references[key]
        for rival, alternative in self.references.items():
            if rival == key:
                continue
            # The centre of the icon carries the portrait. Its distance must be
            # strictly closer to the selected portrait than to this rival.
            if np.abs(observed[8:24,8:24]-reference[8:24,8:24]).sum() >= np.abs(
                    observed[8:24,8:24]-alternative[8:24,8:24]).sum():
                return False
            informative, agrees, _ = _local_agreement(observed,reference,alternative)
            if not informative or not agrees:
                return False
        return True
