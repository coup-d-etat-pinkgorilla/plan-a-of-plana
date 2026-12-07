"""Protect the connection between registered tactical glyphs and the normal lobby adapter."""
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest

from PIL import Image
from core.scanner_session import ScannerError
from core.tactical_lobby_scanner import TacticalLobbyMatcherAdapter


class SmallCatalog:
    """Only a public portrait may be opened by the adapter constructor."""
    def __init__(self, root):
        self.root = root
        self.name_source = "generated:tactical-name-layout-v1"
        self.font = "templates/student_numeric_synthetic/GyeonggiTitle-Medium.ttf"

    def region(self, kind):
        return {"rows": [{"name": {"x1": 0.1, "x2": 0.3, "y1": 0.4, "y2": 0.5}}]}

    def assets(self, kind, purpose):
        paths = {"tactical-student-template": "portrait.png", "tactical-rank-glyph-sheet": "sheet.png"}
        if purpose not in paths:
            raise AssertionError("synthetic reader unexpectedly requested " + purpose)
        return [SimpleNamespace(path=paths[purpose], identity="fixture", sha256="0" * 64)]

    def load(self):
        return {"assets": [
            {"path": self.font, "sha256": "0" * 64, "scan_kind": "student", "purpose": "font"},
            {"path": "example.png", "scan_kind": "tactical_lobby", "purpose": "tactical-name-template",
             "opponent_name": "가상", "source_path": self.name_source}]}

    def resolve(self, path):
        return self.root / path


class TacticalReaderInstallationTests(unittest.TestCase):
    def test_tagged_materials_select_the_readers_and_corruption_forces_review_boundary(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            catalog = SmallCatalog(root)
            with Image.new("RGB", (12, 12), (32, 64, 96)) as portrait:
                portrait.save(root / "portrait.png")
            (root / "sheet.png").write_bytes(b"broken")
            font = root / catalog.font
            font.parent.mkdir(parents=True)
            font.write_bytes(b"wrong-font")
            adapter = TacticalLobbyMatcherAdapter(None, catalog)
            with Image.new("RGB", (1280, 720)) as frame:
                with self.assertRaises(ScannerError) as rank:
                    adapter.rank_matcher.match_field(frame, {}, current=True)
                with self.assertRaises(ScannerError) as name:
                    adapter.name_matcher.match(frame)
            self.assertEqual("template_missing", rank.exception.code)
            self.assertEqual("template_missing", name.exception.code)
