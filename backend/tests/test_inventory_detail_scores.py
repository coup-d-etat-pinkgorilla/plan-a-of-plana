from contextlib import ExitStack
import unittest

import numpy as np
from PIL import Image

from core.inventory_detail_recovery import icon_score
from core.inventory_detail_scores import DetailIconScores


class DetailIconScoreTests(unittest.TestCase):
    def test_exact_scores_and_ties_across_frames_and_template_sizes(self):
        rng = np.random.default_rng(31)
        scores = DetailIconScores()
        with ExitStack() as stack:
            new = stack.enter_context
            templates = [
                new(Image.fromarray(rng.integers(0, 256, (94, 68, 3), dtype=np.uint8))),
                new(Image.fromarray(rng.integers(0, 256, (17, 93, 4), dtype=np.uint8))),
                new(Image.new("L", (11, 19), 22)),
            ]
            templates.append(new(templates[0].copy()))
            for crop in (templates[0], new(templates[0].resize((156, 128))), templates[2]):
                query = {}
                expected = [icon_score(crop, t) for t in templates]
                result = [scores.score(i, t, crop, query) for i, t in enumerate(templates)]
                self.assertEqual(result, expected)
                self.assertEqual(result[0], result[-1])
                self.assertEqual(len(query), 3)

    def test_new_reference_with_the_same_path_invalidates_cached_score(self):
        scores = DetailIconScores()
        values = np.arange(64, dtype=np.uint8).reshape(8, 8)
        with Image.fromarray(values) as original, Image.fromarray(255-values) as replacement:
            query = {}
            self.assertEqual(1.0, scores.score("icon", original, original, query))
            self.assertEqual(0.0, scores.score("icon", replacement, original, query))
            self.assertEqual(1, len(scores.references))
