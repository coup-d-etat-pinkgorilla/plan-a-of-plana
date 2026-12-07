import unittest

import numpy as np
from PIL import Image

from core.equipment_digit_certificate import LevelBank, directions, envelope, interval, unit


class EquipmentLevelCertificateTests(unittest.TestCase):
    def test_quantized_interval_contains_original_score(self):
        rng = np.random.default_rng(519)
        bank = {str(i): unit(rng.normal(size=(16, 10))) for i in range(3)}
        for label, drawing in bank.items():
            reference = unit(drawing + rng.normal(0, .01, drawing.shape))
            axes = list(directions(bank, label))
            parts = envelope(drawing, reference, axes)
            for query in (reference, drawing, unit(rng.normal(size=drawing.shape)),
                          unit(np.zeros(drawing.shape))):
                low, high = interval(query, drawing, axes, parts)
                actual = np.clip(np.sum(query*reference), 0, 1)
                self.assertLessEqual(low, actual+1e-9)
                self.assertGreaterEqual(high, actual-1e-9)

    def test_blank_or_tied_digits_cannot_claim_a_winner(self):
        with Image.new('L', (10, 16)) as blank:
            tile = np.arange(160, dtype=np.uint8).reshape(16, 10)
            with Image.fromarray(tile) as ink:
                # Equal competitors model an unresolved cell at a non-native crop size.
                cert = dict(size=(20, 30), parts=[], distances={'10x16':0}, max_error=0)
                group = LevelBank({'1':ink,'7':ink}, {'1':cert,'7':cert})
                for query in (blank,ink):
                    self.assertEqual((None,0.,0.), group.rank(query))
