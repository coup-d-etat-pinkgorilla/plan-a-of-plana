import unittest
from unittest.mock import Mock, patch

import numpy as np
from PIL import Image

from core import tactical_portrait_field as portrait
from core.scanner_matching import Match


class TacticalPortraitExteriorTests(unittest.TestCase):
    def test_requires_visible_continuous_outer_edge(self):
        pixels = np.full((118, 128, 3), 237, dtype=np.int16)
        empty = pixels.copy()
        for row in range(30, 75):
            edge = round(-13 + 137 - .1763 * (row - 3))
            pixels[row, :edge] = (74, 52, 101)
        x, y = portrait.exterior_origin(pixels, 3)
        self.assertLessEqual(abs(x + 13), 1)
        self.assertEqual(y, 3)
        self.assertIsNone(portrait.exterior_origin(empty, 3))
        pixels[30:45] = empty[30:45]
        self.assertIsNone(portrait.exterior_origin(pixels, 3))

    def test_retry_needs_the_original_identity_if_there_was_one(self):
        field = object.__new__(portrait.PublicPortraitField)
        field.gate = (.88, .08)
        held = Match("one", .95, .04)
        recovered = Match("one", .94, .09)
        conflict = Match("two", .95, .12)
        with patch.object(portrait, "card_positions", return_value=((0, 3), (1, 4))), \
             patch.object(portrait, "exterior_origin", return_value=(-13, 3)):
            for first, second, wanted in ((held, recovered, recovered), (held, conflict, held),
                                          (portrait.UNKNOWN, recovered, recovered)):
                field._match_positions = Mock(side_effect=[first, second])
                blank = np.full((118, 128, 3), 237, dtype=np.int16)
                self.assertEqual(field._match(blank, 59, check_exterior=True), wanted)
                self.assertEqual(field._match_positions.call_count, 2)
            field._match_positions = Mock(return_value=recovered)
            self.assertEqual(field._match(None, 59, check_exterior=True), recovered)
            field._match_positions.assert_called_once()

    def test_left_edge_requires_visible_exterior_and_two_separate_bands(self):
        image = np.full((118, 128, 3), 237, dtype=np.int16)
        for y in range(3, 110):
            x = max(0, round(-12 + 20 - .1763*(y-3)))
            image[y, x:] = (54, 92, 110)
        self.assertLessEqual(abs(portrait.left_exterior_x(image, 3) + 12), 2)
        image[21:34] = 237
        self.assertIsNone(portrait.left_exterior_x(image, 3))

    def test_conflicting_origin_requires_both_edges_and_all_faces_to_agree(self):
        field = object.__new__(portrait.PublicPortraitField)
        field.gate = (.88, .08)
        old = Match("one", .9, .01)
        right = Match("two", .94, .14)
        left = Match("two", .92, .11)
        middle = Match("two", .93, .10)
        with patch.object(portrait, "card_positions", return_value=((1,4),(1,5))), \
             patch.object(portrait, "exterior_origin", return_value=(-11,4)), \
             patch.object(portrait, "left_exterior_x") as left_x:
            for x, extra, wanted in (
                (None, [], old), (-3, [], old),
                (-14, [Match("one",.99,.2)], old), (-14, [Match("two",.95,.07)], old),
                (-14, [left, Match("three",.97,.18)], old),
                (-14, [left, middle], Match("two",.92,.10)),
            ):
                with self.subTest(x=x, extra=extra):
                    left_x.return_value = x
                    field._match_positions = Mock(side_effect=[old, right, *extra])
                    self.assertEqual(field._match(None, 59, check_exterior=True), wanted)

    def test_only_exact_720p_full_frame_enables_the_retry(self):
        field = object.__new__(portrait.PublicPortraitField)
        field._match = Mock(return_value=portrait.UNKNOWN)
        region = dict(x1=100/2560, y1=200/1440, x2=225/2560, y2=318/1440)
        for size in ((1280,720), (1276,718), (1920,1080), (2560,1440)):
            with self.subTest(size=size), Image.new("RGB", size) as frame:
                field.match_region(frame, region)
                self.assertEqual(field._match.call_args.kwargs["check_exterior"], size == (1280,720))
        with Image.new("RGB", (63,59)) as crop:
            field.match(crop)
            self.assertFalse(field._match.call_args.kwargs.get("check_exterior", False))
