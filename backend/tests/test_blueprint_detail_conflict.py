"""Exercise the installed detail reader with matching and contradictory public artwork."""
from pathlib import Path
import unittest

from PIL import Image
from core.inventory_detail_recovery import InventoryDetailRecognizer
from core.recognition_assets import RecognitionAssetCatalog


class BlueprintPanelTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        root = Path(__file__).resolve().parents[1] / "assets/recognition/v1"
        cls.reader = InventoryDetailRecognizer(RecognitionAssetCatalog(root, game_finder=lambda: None))
        cls.addClassCleanup(cls.reader.close)
        cls.rects = {}
        cls.paths = {}
        for part in ("icon", "name"):
            region = cls.reader.regions["profiles"]["equipment"][part]
            cls.rects[part] = tuple(round(region[k]*n) for k,n in
                                    zip(("x1", "y1", "x2", "y2"), (1280, 720)*2))
            cls.paths[part] = {a.identity: root/a.path for a in
                               cls.reader.catalog.assets("inventory", "inventory-detail-"+part)}

    def identify(self, picture, title):
        with Image.new("RGB", (1280,720), (65,86,106)) as frame:
            for part, item in (("icon", picture), ("name", title)):
                key = "equipment:Equipment_Icon_"+item+"_Useall_Piece"
                box = self.rects[part]
                with Image.open(self.paths[part][key]) as source, source.convert("RGB") as rgb:
                    with rgb.resize((box[2]-box[0],box[3]-box[1]), Image.Resampling.LANCZOS) as crop:
                        frame.paste(crop, box[:2])
            return self.reader.read(frame, "equipment").identity

    def test_consistent_blueprint_title_and_icon(self):
        for item in ("Necklace", "Watch", "Charm"):
            with self.subTest(item=item):
                self.assertEqual("Equipment_Icon_"+item+"_Useall_Piece", self.identify(item, item))

    def test_title_from_another_blueprint_does_not_confirm(self):
        for picture, title in (("Necklace","Watch"), ("Watch","Charm"), ("Charm","Necklace")):
            with self.subTest(picture=picture, title=title):
                self.assertIsNone(self.identify(picture, title))
