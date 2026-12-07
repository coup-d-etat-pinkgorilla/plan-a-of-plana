import unittest
from unittest.mock import patch
from types import SimpleNamespace

import numpy as np
from PIL import Image

from core.inventory_colour_roi import EquipmentColourBank, ColourEvidence, colour_vectors
from core.inventory_tile_bank import TileBank
from core.recognition_image_ops import ncc_per_channel_icon
from core.recognition_synth import normalize_tile


def texture(colour):
    y, x = np.indices((96, 96))
    shade = (x * 7 + y * 11) % 60
    return Image.fromarray(np.stack([shade + c for c in colour], axis=2).astype('uint8'))


class ReducedColourTests(unittest.TestCase):
    def test_adapter_installs_colour_bank_only_for_enabled_equipment(self):
        from core.inventory_matcher_adapter import InventoryMatcherAdapter
        from core.recognition_synth import SynthTemplateSet
        with texture((30, 80, 130)) as blue, texture((130, 80, 30)) as red:
            for profile in ('equipment', 'tech_notes'):
                adapter = object.__new__(InventoryMatcherAdapter)
                adapter.synth_provider = lambda *_: SynthTemplateSet(profile, tiles={'a': blue, 'b': red})
                scan = SimpleNamespace(prepared=SimpleNamespace(profile_id=profile),
                    source_size=(1280, 720), bank=TileBank(), evidence=[])
                adapter._load_synth(scan)
                self.assertEqual(profile == 'equipment', scan.bank.equipment_colour is not None)
                self.assertTrue(scan.allow_synth)
                if profile == 'equipment':
                    self.assertIn('equipment_photo_joint_rgb_v1', scan.evidence[0]['note'])

    def test_same_shape_channel_offsets_survive_joint_mean(self):
        with texture((30, 80, 130)) as blue, texture((130, 80, 30)) as red:
            self.assertAlmostEqual(1, ncc_per_channel_icon(blue, red))
            bank = EquipmentColourBank({'blue': blue, 'red': red})
            self.assertEqual('blue', bank.match(blue).identity)
            self.assertEqual('red', bank.match(red).identity)
            for gain in (.95, 1.05):
                with Image.fromarray((np.asarray(blue) * gain).astype('uint8')) as query:
                    self.assertEqual('blue', bank.match(query).identity)

    def test_outside_photo_cannot_vote_and_conflicting_photos_reject(self):
        with texture((30, 80, 130)) as blue, texture((130, 80, 30)) as red:
            bank = EquipmentColourBank({'blue': blue, 'red': red})
            with blue.copy() as query:
                query.paste((250, 0, 0), (0, 80, 96, 96))
                self.assertEqual('blue', bank.match(query).identity)
            # Independently enforce the two-region consensus; no voting or
            # averaging away an opposite result from one photo rectangle.
            a, b = colour_vectors(blue), colour_vectors(red)
            with patch('core.inventory_colour_roi.colour_vectors', return_value=np.stack([a[0], b[1]])):
                self.assertIsNone(bank.match(blue).identity)

    def test_flat_empty_duplicate_and_singleton_banks_do_not_confirm(self):
        with texture((30, 80, 130)) as blue, Image.new('RGB', (96, 96), (20, 50, 100)) as flat:
            self.assertIsNone(EquipmentColourBank({}).match(blue).identity)
            self.assertIsNone(EquipmentColourBank({'a': blue}).match(blue).identity)
            self.assertIsNone(EquipmentColourBank({'a': blue, 'b': blue}).match(blue).identity)
            self.assertIsNone(EquipmentColourBank({'a': blue, 'b': flat}).match(flat).identity)

    def test_runtime_gate_order_and_real_tier_priority(self):
        with texture((30, 80, 130)) as image, texture((130, 80, 30)) as other:
            with Image.new('RGB', (117, 95)) as slot:
                slot.paste(image.resize((98, 91)), (1, 1))
                with slot.crop((1, 1, 99, 92)) as raw, normalize_tile(raw) as tile:
                    bank = TileBank()
                    bank.add_synth('a', tile)
                    bank.add_synth('b', other)
                    baseline = bank.match(slot)
                    bank.set_equipment_colour({'a': tile, 'b': other})
                    with patch.object(bank.equipment_colour, 'match', return_value=ColourEvidence(None, ('a', 'b'), (.1, .1))):
                        blocked = bank.match(slot)
                        self.assertEqual((baseline.identity, baseline.score, baseline.margin),
                                         (blocked.identity, blocked.score, blocked.margin))
                        self.assertFalse(blocked.confident)
                        self.assertFalse(bank.match(slot, {'a'}).confident)
                        _, between = bank.match_between(slot, {'a', 'b'}, {'a': 1, 'b': 2}, 0, 2)
                        self.assertFalse(between.confident)
                        bank.add('a', slot, 'user_confirmed')
                        real = bank.match(slot, {'a'})
                        self.assertEqual('user_confirmed', real.tier)
                        self.assertTrue(real.colour_confirmed)
                    self.assertIsNone(TileBank().match(slot, allow_synth=False).identity)


if __name__ == '__main__':
    unittest.main()
