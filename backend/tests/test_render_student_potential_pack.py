from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools import render_student_potential_pack as renderer
from tools import sync_student_potential_f3_assets as install


class PotentialPackTests(unittest.TestCase):
    def test_both_families_build_the_registered_pack(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            for family, expected, count in (("growth", install.GROWTH_PIN, 78), ("basic", install.BASIC_PIN, 25)):
                with self.subTest(family=family):
                    dest = root / family
                    self.assertEqual(renderer.build(dest, family), expected)
                    self.assertEqual(len(list(dest.glob("*.png"))), count)

    def test_existing_output_is_preserved(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            (root/"sample").write_bytes(b"previous")
            with self.assertRaises(FileExistsError):
                renderer.build(root)
            self.assertEqual((root/"sample").read_bytes(), b"previous")

    def test_second_recipe_failure_never_starts_publication(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            (root/"potential-basic-v1.json").write_bytes((renderer.RECIPES/"potential-basic-v1.json").read_bytes())
            (root/"potential-growth-v1.json").write_bytes(b"{}")
            with patch.object(renderer, "RECIPES", root), patch.object(install, "publish") as publication:
                with self.assertRaisesRegex(ValueError, "growth recipe"):
                    install.render_and_install(root/"install")
                publication.assert_not_called()
            self.assertFalse((root/"install").exists())
