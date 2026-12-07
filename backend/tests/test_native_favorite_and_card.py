import unittest
from types import SimpleNamespace
from PIL import Image

from core import native_favorite_tiers as favorite
from core import native_equipment_art as cards
from core.scanner_session import ScannerError


class FavoriteAndCardTests(unittest.TestCase):
    def test_all_member_pins_preserve_identity_and_requirement(self):
        for path,(tier,old,size,new,length) in favorite.data.MEMBERS.items():
            row=dict(path=path,scan_kind='student',purpose=favorite.PURPOSE,equipment_value=tier,
                     sha256=old,bytes=size,required=True)
            actual=dict(row,sha256=new,bytes=length)
            self.assertTrue(favorite.accepts(row,actual))
            for change in (dict(required=False),dict(equipment_value='T9'),dict(bytes=length+1),dict(sha256=old)):
                self.assertFalse(favorite.accepts(row,dict(actual,**change)))
            self.assertEqual({},favorite.render([row],lambda _:b'wrong font'))
            with self.assertRaises(ScannerError):
                favorite.checked_templates([SimpleNamespace(path=path,sha256=new)],lambda _:None)

    def test_gray_background_pin_preserves_full_original_record(self):
        row=dict(path=cards.BACKGROUND,scan_kind='student',purpose='student-equipment-card-background',
                 sha256=cards.STOCK_GRAY,bytes=33517,required=True)
        actual=dict(row,sha256=cards.PUBLIC_GRAY,bytes=24357)
        self.assertTrue(cards.accepts_background(row,actual))
        self.assertFalse(cards.accepts_background(row,dict(actual,required=False)))
        self.assertFalse(cards.accepts_background(dict(row,sha256='x'),actual))

    def test_unsupported_crop_and_absent_family_remain_inconclusive(self):
        with Image.new('L',(12,8)) as image:
            self.assertEqual({},favorite.FavoriteBounds({}).ranges(image))
        catalog=SimpleNamespace(assets=lambda *args:[])
        self.assertIsNone(cards.restore_family(catalog,'Hat'))
