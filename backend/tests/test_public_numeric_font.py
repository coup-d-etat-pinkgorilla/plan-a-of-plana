from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from core import native_recognition_catalog as native


class PublicNumericFontTests(unittest.TestCase):
    def test_unknown_installed_font_does_not_read_packaged_font(self):
        with patch.object(native, '_checked', side_effect=AssertionError('unrecognised font')):
            self.assertIsNone(native._public_medium('0' * 64))

    def test_missing_or_changed_public_font_fails_closed(self):
        with tempfile.TemporaryDirectory() as directory:
            font = Path(directory) / 'GyeonggiTitle-Medium.ttf'
            with patch.object(native, 'PUBLIC_FONT_PATH', font):
                self.assertIsNone(native._public_medium(native.KR_MEDIUM))
                font.write_bytes(bytes(2968964))
                self.assertIsNone(native._public_medium(native.KR_MEDIUM))

    def test_only_the_two_registered_font_targets_are_defined(self):
        self.assertEqual(native.PUBLIC_FONT_MEMBERS, {
            'templates/student_numeric_synthetic/GyeonggiTitle-Medium.ttf',
            'templates/student_equipment/equipment_level_medium.ttf',
        })
