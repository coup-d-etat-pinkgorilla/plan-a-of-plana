"""Rank-only adapter candidate. Positions in 1280x720 come from the public prefab projection."""
from functools import lru_cache
from hashlib import sha256
from PIL import Image
import numpy as np

from core.scanner_matching import Match, TemplateMatcher, ratio_crop
from core.scanner_session import ScannerError
from core.tactical_rank_glyphs import inspect, normalize, shape, similarity


@lru_cache(maxsize=1)
def proposal_shapes(sheet_path):
    return {n: shape(f"{n}위",sheet_path) for n in (5, 6, 7, 8)}


class RankField:
    def __init__(self,catalog):
        self.catalog = catalog
        self.legacy = None
        self.sheet = None

    def load(self):
        entries = self.catalog.assets("tactical_lobby", "tactical-rank-glyph-sheet")
        if not entries:
            self.legacy = TemplateMatcher(self.catalog, "tactical_lobby", "tactical-rank-template")
            return
        if len(entries) != 1:
            raise ScannerError("template_missing", "ambiguous rank glyph sheet")
        try:
            data = self.catalog.resolve(entries[0].path).read_bytes()
        except OSError as exc:
            raise ScannerError("template_missing", "rank glyph sheet is unavailable") from exc
        if sha256(data).hexdigest() != entries[0].sha256:
            raise ScannerError("template_missing", "rank glyph sheet failed verification")
        self.sheet = data

    def match_field(self, frame, region, current=False):
        if self.sheet is None and self.legacy is None:
            self.load()
        if self.legacy is not None:
            return self.legacy.match(ratio_crop(frame, region))
        # Widen the existing rank ROI only as far as the prefab's rank label.
        projection = frame.height / 720
        left = round(frame.width * region["x1"])
        top = round(frame.height * region["y1"])
        bottom = round(frame.height * region["y2"])
        em = 82 * (16 / 37) * projection
        pen = frame.width / 2 + ((137.5135135135 if current else 559.5675939611) - 640) * projection
        width = 467 if current else 325
        right = min(frame.width, round(pen + width * em / 82))
        if right <= left or bottom <= top:
            raise ScannerError("region_missing", "rank crop is empty")
        with frame.crop((left,top,right,bottom)) as image:
            result = inspect(image, pen-left, em, self.sheet)
            if result["value"] is not None:
                score = min(result["line_score"], *(g["score"] for g in result["readings"]))
                margin = min(g["margin"] for g in result["readings"])
                return Match(str(result["value"]),score,margin,"synthesized_rank")
            # Protocol v1 requires a positive proposal even on an unreadable field.
            # Rank the same four catalog labels using font shapes, forcing review.
            mask = normalize(np.asarray(image.convert("L")) < 140)
            bank = proposal_shapes(self.sheet)
            guess = max(bank, key=lambda n: similarity(mask, bank[n]) if mask is not None else 0)
            return Match(str(guess),0,0,"unreadable_rank")
