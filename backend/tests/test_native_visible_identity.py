from hashlib import sha256
import json
from unittest import TestCase

from PIL import Image

from core.native_art_identity import visible_sha256
from core.native_student_portraits import INDEX, INDEX_HASH, bound_indexes


class VisibleIdentityTests(TestCase):
    def test_only_fully_transparent_rgb_is_ignored(self):
        with Image.new("RGBA", (2, 1), (7, 8, 9, 0)) as image:
            image.putpixel((1, 0), (1, 2, 3, 1))
            expected = visible_sha256(image)
            self.assertEqual((7, 8, 9, 0), image.getpixel((0, 0)))
            image.putpixel((0, 0), (0, 4, 5, 0))
            self.assertEqual(expected, visible_sha256(image))
            for visible in ((1, 2, 4, 1), (1, 2, 3, 2)):
                image.putpixel((1, 0), visible)
                self.assertNotEqual(expected, visible_sha256(image))

    def test_geometry_and_order_are_part_of_identity(self):
        with Image.new("RGBA", (2, 1), (0, 0, 0, 0)) as row:
            row.putpixel((0, 0), (1, 1, 1, 255))
            with row.transpose(Image.Transpose.TRANSPOSE) as column:
                self.assertNotEqual(visible_sha256(row), visible_sha256(column))
            with row.transpose(Image.Transpose.FLIP_LEFT_RIGHT) as reversed_row:
                self.assertNotEqual(visible_sha256(row), visible_sha256(reversed_row))

    def test_portrait_index_rebinds_only_catalog_after_verifying_legacy_bytes(self):
        def pin(data):
            return [len(data), sha256(data).hexdigest()]

        def serialize(doc):
            return (json.dumps(doc, sort_keys=True, indent=2) + "\n").encode()

        row = {"identity": "test", "bytes": 1, "sha256": "0" * 64}
        doc = {"catalog_sha256": "1" * 64, "entries": [row]}
        original = serialize(doc)
        row.update(bytes=2, sha256="2" * 64)
        legacy = serialize(doc)
        receipt = (sha256(legacy).hexdigest() + "\n").encode()
        recipe = {"items": {"test": {"encoded": [2, "2" * 64]}},
                  "indexes": {"manifest.json": [pin(original), pin(legacy)],
                              "manifest.sha256": [None, pin(receipt)]}}
        bound = bound_indexes(recipe, original, "3" * 64)
        self.assertEqual(dict(doc, catalog_sha256="3" * 64), json.loads(bound[INDEX]))
        self.assertEqual((sha256(bound[INDEX]).hexdigest()+"\n").encode(), bound[INDEX_HASH])
        with self.assertRaises(ValueError):
            bound_indexes(recipe, original+b" ", "3" * 64)
