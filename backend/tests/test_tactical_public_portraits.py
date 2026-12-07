from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import Mock

from PIL import Image
from core.scanner_session import ScannerError
from core.tactical_lobby_scanner import TacticalLobbyMatcherAdapter
from core.tactical_portrait_field import SOURCE, PublicPortraitField, build_portrait_matcher


def entry(identity,source=SOURCE):
    return SimpleNamespace(identity=identity,path=identity+".png",sha256="0"*64,source_path=source)


class PublicPortraitTests(TestCase):
    def test_mixed_sources_do_not_silently_switch_matcher(self):
        catalog=Mock()
        catalog.assets.return_value=[entry("a"),entry("b","legacy")]
        with self.assertRaises(ScannerError) as caught:
            build_portrait_matcher(catalog)
        self.assertEqual("asset_manifest_invalid",caught.exception.code)
        catalog.resolve.assert_not_called()

    def test_forms_of_one_identity_do_not_suffice_as_competitors(self):
        with self.assertRaises(ScannerError) as caught:
            PublicPortraitField(Mock(),[entry("a"),entry("a")])
        self.assertEqual("asset_manifest_invalid",caught.exception.code)

    def test_unknown_geometry_and_blank_never_match_even_at_zero_threshold(self):
        catalog=Mock()
        field=PublicPortraitField(catalog,[entry("a"),entry("b")])
        region=dict(x1=.578125,y1=.2833333,x2=.6269531,y2=.3652778)
        for size in ((1276,718),(1280,720)):
            with Image.new("RGB",size,"white") as frame:
                result=field.match_region(frame,region)
            self.assertFalse(TacticalLobbyMatcherAdapter._accepted(result,(0.,0.)))
        catalog.resolve.assert_not_called()

    def test_missing_or_corrupt_file_does_not_leave_partial_bank(self):
        catalog=Mock()
        field=PublicPortraitField(catalog,[entry("a"),entry("b")])
        with TemporaryDirectory() as tmp:
            file=Path(tmp)/"a.png"
            catalog.resolve.return_value=file
            for data in (None,b"bad"):
                if data is not None:
                    file.write_bytes(data)
                with self.assertRaises(ScannerError) as caught:
                    field.bank(118)
                self.assertEqual("template_missing",caught.exception.code)
                self.assertIsNone(field.tiles)
