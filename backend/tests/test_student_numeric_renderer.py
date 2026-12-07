import io
import json
from pathlib import Path
import unittest

from PIL import Image

from core.student_numeric_renderer import render_numeric_template


class NumericRendererParityTests(unittest.TestCase):
    def test_all_600_reviewed_glyphs_match_existing_v7_pixels(self):
        root=Path(__file__).resolve().parents[1]/'assets/recognition/v1'
        spec=json.loads((root/'templates/student_numeric_synthetic/renderer_spec.json').read_bytes())
        font=root/spec['font']['path']
        rows=json.loads((root/'student_basic_manifest.json').read_bytes())['assets']
        rows=[row for row in rows if row['purpose']=='student-synthetic-digit-template' and row['path'].endswith('.png')]
        self.assertEqual(len(rows),600)
        for row in rows:
            with self.subTest(path=row['path']):
                raw=render_numeric_template(font,row,spec['fields'])
                with Image.open(io.BytesIO(raw)) as actual,Image.open(root/row['path']) as expected:
                    self.assertEqual(actual.size,expected.size)
                    self.assertEqual(actual.convert('L').tobytes(),expected.convert('L').tobytes())
