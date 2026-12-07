"""Bounded, lossless row stitching for already registered inventory viewports.

Registration belongs to InventoryNavigation. This module never estimates a shift,
rescales a pixel, or chooses a later observation because its OCR score is higher.
Only grid rows are retained; the surrounding screen is not stored.
"""
from copy import deepcopy
from hashlib import sha256

from PIL import Image


class LongImageError(ValueError):
    pass


class InventoryLongImage:
    def __init__(self, *, max_pixels=24_000_000):
        self.max_pixels = max_pixels
        self.rows = []
        self.boxes = {}
        self.origins = {}
        self.width = self.height = 0
        self.image = None

    def add(self, frame, visible, *, page):
        if self.image is not None:
            raise LongImageError("already sealed")
        for row in sorted({index // 5 for index in visible}):
            indices = list(range(row * 5, row * 5 + 5))
            if indices[-1] in self.boxes:
                continue  # First observation wins, including selected/unclear tiles.
            if indices[0] != len(self.boxes) or any(i not in visible for i in indices):
                raise LongImageError("non-contiguous or incomplete row")
            boxes = {
                i: tuple(round(frame.size[axis % 2] * float(visible[i][key]))
                         for axis, key in enumerate(('x1', 'y1', 'x2', 'y2')))
                for i in indices
            }
            left = min(box[0] for box in boxes.values())
            top = min(box[1] for box in boxes.values())
            right = max(box[2] for box in boxes.values())
            bottom = max(box[3] for box in boxes.values())
            if not (0 <= left < right <= frame.width and 0 <= top < bottom <= frame.height):
                raise LongImageError("row outside frame")
            if any(x1 >= x2 or y1 >= y2 for x1, y1, x2, y2 in boxes.values()):
                raise LongImageError("empty slot")
            width, height = right - left, bottom - top
            if self.width and self.width != width:
                raise LongImageError("grid width changed")
            if width * (self.height + height) > self.max_pixels:
                raise LongImageError("long image memory limit")
            self.rows.append(frame.crop((left, top, right, bottom)))
            for index, (x1, y1, x2, y2) in boxes.items():
                self.boxes[index] = (x1-left, self.height+y1-top, x2-left, self.height+y2-top)
                self.origins[index] = (page, (x1, y1, x2, y2))
            self.width = width
            self.height += height

    def seal(self):
        if self.image is None and not self.rows:
            raise LongImageError("no complete rows")
        if self.image is None:
            self.image = Image.new(self.rows[0].mode, (self.width, self.height))
            offset = 0
            for row in self.rows:
                if row.mode != self.image.mode:
                    raise LongImageError("image mode changed")
                self.image.paste(row, (0, offset))
                offset += row.height
                row.close()
            self.rows.clear()
        return self.image

    def crop(self, index):
        return self.seal().crop(self.boxes[index])

    def close(self):
        for row in self.rows:
            row.close()
        self.rows.clear()
        if self.image is not None:
            self.image.close()
            self.image = None
        self.boxes.clear()
        self.origins.clear()


class ExactQuantityCache:
    """Reuse only byte-identical reader input, never just a slot index or item ID."""
    def __init__(self, reader, metrics):
        self.reader = reader
        self.metrics = metrics
        self.values = {}

    @staticmethod
    def key(crop, source_size, right=None):
        return tuple(source_size), crop.mode, crop.size, sha256(crop.tobytes()).digest(), right

    def _read(self, crop, source_size, right):
        # R-82: a column-fitted strip end is part of the reader input; without one the call is unchanged.
        return self.reader(crop, source_size) if right is None else self.reader(crop, source_size, right=right)

    def prime(self, crop, source_size, right=None):
        key = self.key(crop, source_size, right)
        if key not in self.values:
            self.values[key] = deepcopy(self._read(crop, source_size, right))
            self.metrics['long_reads'] += 1
        return deepcopy(self.values[key])

    def __call__(self, crop, source_size, right=None):
        key = self.key(crop, source_size, right)
        if key in self.values:
            self.metrics['exact_reuse'] += 1
            return deepcopy(self.values[key])
        self.metrics['fresh_reads'] += 1
        return self._read(crop, source_size, right)

    def clear(self):
        self.values.clear()
