"""Bound grayscale correlations with registered equipment level digits.

The native-size certificate contains rounded error moments relative to a drawing
from the installed font. It stores no pixels or direction images. Each direction
is derived again from the font drawings when the recognizer runs.
"""
from functools import lru_cache
from math import ceil

import numpy as np
from PIL import Image

SCALE = 4096


def unit(image):
    vector = np.array(image, dtype=float)
    vector -= vector.mean()
    length = np.linalg.norm(vector)
    return vector / max(length, 1e-14)


def resized(image, size):
    with image.convert('L') as gray, gray.resize(size, Image.Resampling.BILINEAR) as scaled:
        return unit(scaled)


def directions(bank, label):
    local = bank[label]
    height, width = local.shape
    padded = np.pad(local, 1, mode='edge')
    nearby = sorted((key for key in bank if key != label),
                    key=lambda key: (-np.sum(local * bank[key]), key))[:2]
    columns = [local, np.ones_like(local)]
    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
        columns.append(padded[1+dy:1+dy+height, 1+dx:1+dx+width])
    columns.extend(bank[key] for key in nearby)
    for rows in (slice(0, height//2), slice(height//2, height)):
        for cols in (slice(0, width//2), slice(width//2, width)):
            region = rows, cols
            axes = []
            for column in columns:
                v = column[region].flatten()
                for _ in range(2):
                    for axis in axes:
                        v -= np.dot(axis, v) * axis
                length = np.linalg.norm(v)
                if length > 1e-8:
                    axes.append(v / length)
            yield region, np.column_stack(axes)


def envelope(local, reference, axes):
    error = reference - local
    parts = []
    for region, columns in axes:
        delta = error[region].flatten()
        coefficients = delta @ columns
        rest = np.linalg.norm(delta - columns @ coefficients)
        parts.append((np.rint(coefficients*SCALE).astype(int).tolist(), ceil(rest*SCALE)))
    return parts


def interval(query, local, axes, parts):
    center = float(np.sum(query * local))
    uncertainty = 1e-8
    for (region, columns), (rounded, residual) in zip(axes, parts, strict=True):
        q = query[region].flatten()
        proj = q @ columns
        center += (proj @ rounded)/SCALE
        uncertainty += np.abs(proj).sum()/(2*SCALE)
        uncertainty += np.linalg.norm(q-columns@proj)*residual/SCALE
    return max(0.,center-uncertainty), min(1.,max(0.,center+uncertainty))


class LevelBank:
    def __init__(self, images, certificates):
        self.images = images
        self.certificates = certificates
        self._geometry = lru_cache(maxsize=4)(self._build)

    def _build(self,size):
        bank, radii = {}, {}
        for label,image in self.images.items():
            with image.convert('L') as gray, gray.resize(size, Image.Resampling.BILINEAR) as scaled:
                bank[label] = unit(scaled)
                contrast = np.asarray(scaled,dtype=float).std()
            # Bilinear resampling uses nonnegative weights with two rounding steps.
            # Centering is a contraction; normalizing both images costs at most 2/E.
            radii[label] = min(2.,2*(self.certificates[label]['max_error']+2)/max(contrast,1e-14))
        axes = {k:list(directions(bank,k)) for k,c in self.certificates.items()
                if tuple(c['size'])==size}
        return bank, axes, radii

    def rank(self, crop):
        with crop.convert('L') as gray:
            q = unit(gray)
        if not np.any(q):
            return None,0.,0.
        bank, axes, radii = self._geometry(crop.size)
        ranges = {}
        for label,local in bank.items():
            cert = self.certificates[label]
            if label in axes:
                ranges[label] = interval(q,local,axes[label],cert['parts'])
            else:
                key = f'{crop.width}x{crop.height}'
                distance = cert['distances'].get(key)
                score = float(np.sum(q*local))
                radius = (radii[label] if distance is None else distance/SCALE)+1e-8
                ranges[label] = max(0.,score-radius), min(1.,max(0.,score+radius))
        winner = max(ranges,key=lambda k:ranges[k][0])
        floor = ranges[winner][0]
        gap = floor-max(high for k,(_,high) in ranges.items() if k!=winner)
        return (winner,floor,gap) if gap>0 else (None,0.,0.)
