"""Exercise the lazy quantity-strip request through its public scanner envelope."""
import base64
from io import BytesIO
import json
from pathlib import Path
from threading import RLock
from types import SimpleNamespace
import unittest

from jsonschema import Draft202012Validator
from PIL import Image

from core.scanner_protocol_v1 import ScannerProtocolV1
from core.scanner_session import ScannerSessionService


class QuantityCropTests(unittest.TestCase):
    def setUp(self):
        self.crop = Image.new('RGB', (117, 95), 'red')
        self.crop.paste('green', (22, 62, 117, 95))
        self.addCleanup(self.crop.close)
        self.item = SimpleNamespace(revision=1, scan_kind='inventory', approved=False,
            payload={'entries': [{'observed_slot': 2, 'item_id': 'observed'}]},
            answer_specimen={'slot_crops': {2: self.crop}})
        service = object.__new__(ScannerSessionService)
        service._lock = RLock()
        service._generation = 3
        service._sessions = {'s': SimpleNamespace(generation=3, candidates={'c': self.item})}
        self.protocol = ScannerProtocolV1(service)
        path = Path(__file__).resolve().parents[2] / 'contracts/scanner-protocol-v1.schema.json'
        self.examples = json.loads((path.parent/"fixtures/scanner-review-quantity-crop-v1.json").read_bytes())
        self.validator = Draft202012Validator(json.loads(path.read_bytes()))

    def request(self, **changes):
        payload = dict(session_id='s', candidate_id='c', generation=3, candidate_revision=1, observed_slot=2)
        payload.update(changes)
        request = dict(protocol=1, id='q', type='request', method='scanner.review.quantity_crop', payload=payload)
        self.validator.validate(request)
        result = self.protocol.handle(request)
        self.validator.validate(result)
        return result['payload']

    def test_only_native_quantity_band_is_returned(self):
        self.validator.validate(self.examples['request'])
        self.validator.validate(self.examples['response'])
        result = self.request()
        self.assertEqual(result, self.examples['response']['payload'])
        self.assertEqual(result['resolution'], {'width': 95, 'height': 33})
        self.assertEqual(result['observed_slot'], 2)
        with Image.open(BytesIO(base64.b64decode(result['crop_png_base64'], validate=True))) as band:
            self.assertEqual(band.format, 'PNG')
            self.assertEqual(band.getcolors(), [(95 * 33, (0, 128, 0))])

    def test_preview_needs_no_initialized_ocr_bank(self):
        from unittest.mock import patch
        import sys
        with patch.dict(sys.modules, {'core.inventory_quantity_reader.rtl_reader': None}):
            result = self.request()
        self.assertEqual(result, self.examples['response']['payload'])

    def test_stale_expired_and_unobserved_requests(self):
        for args, error in [({'session_id':'gone'}, 'quantity_crop_unavailable'),
                ({'generation':2}, 'stale_generation'), ({'candidate_id':'other'}, 'candidate_not_found'),
                ({'candidate_revision':4}, 'candidate_revision_conflict'), ({'observed_slot':0}, 'slot_not_found')]:
            with self.subTest(args=args):
                self.assertEqual(self.request(**args)['error']['code'], error)
        self.item.revision = 2
        self.assertEqual(self.request(candidate_revision=2)['error']['code'], 'quantity_crop_unavailable')
        self.item.revision = 1
        self.item.approved = True
        self.assertEqual(self.request()['error']['code'], 'quantity_crop_unavailable')

    def test_dimensions_and_encoded_bytes_are_bounded(self):
        import random
        for size in ((700, 300), (500, 300)):
            rng = random.Random(42)
            with Image.frombytes('RGB', size, rng.randbytes(size[0]*size[1]*3)) as noisy:
                self.item.answer_specimen['slot_crops'][2] = noisy
                self.assertEqual(self.request()['error']['code'], 'quantity_crop_too_large')
        self.item.answer_specimen.clear()
        self.assertEqual(self.request()['error']['code'], 'quantity_crop_unavailable')
