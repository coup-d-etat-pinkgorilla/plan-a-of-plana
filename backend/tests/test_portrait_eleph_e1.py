"""Optional E1 art must not replace local KR artwork or weaken the pinned download."""
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch
from zipfile import ZipFile

from core import jp_portrait_supplement as jp, student_meta
from core.ui_art_generation import DisplayArt, PNG_SIGNATURE
from tools.package_release import channel_bytes


class PortraitElephTests(TestCase):
    def test_pack2_channel(self):
        base = 'https://example.invalid/'
        name = Path(jp.PACK2).name
        data = channel_bytes('app', base+'app', base+'data', base+name)
        self.assertEqual(json.loads(data)['portraitPack'], dict(
            url=base+name, file='jp-portrait-eleph.zip', bytes=1178008,
            sha256='ad2b5bf97c5bc28631d15d5f03e9259f9283e22fe02072aee3ef50247e5372fe'))
        self.assertRaises(ValueError, channel_bytes, 'app', base+'app', base+'data', base+name+'.other')

    def test_two_keys_per_student_and_kr_precedence(self):
        self.assertEqual(set(student_meta.JP_ONLY_STUDENT_IDS), set(jp.STUDENTS2.values()))
        self.assertEqual(9, len(jp.STUDENTS2))
        expected = {}
        source = BytesIO()
        with ZipFile(source, 'w') as z:
            for cid, sid in jp.STUDENTS2.items():
                for group, key in [('portraits', f'assets/student_portraits/{sid}.png'),
                                   ('elephs', f'assets/student_elephs/Item_Icon_SecretStone_{sid}.png')]:
                    expected[key] = PNG_SIGNATURE + f'{group}/{cid}'.encode()
                    z.writestr(f'{group}/{cid}.png', expected[key])
        raw = source.getvalue()
        local = 'assets/student_elephs/Item_Icon_SecretStone_anna.png'
        with TemporaryDirectory() as tmp, patch.object(jp,'SIZE2',len(raw)), patch.object(
                jp,'SHA256_2',sha256(raw).hexdigest()):
            root = Path(tmp)
            recipe = root/'recipe.json'
            recipe.write_text(json.dumps(dict(version=1, entries={local:'uis/local'})))
            art = DisplayArt(root, recipe)
            dest = root/jp.PACK2
            dest.parent.mkdir(parents=True)
            bare = art.rules()
            dest.write_bytes(raw)
            self.assertEqual(jp.read_pack(dest, with_elephs=True),expected)
            rules, fingerprint, extra = art._rules_and_portraits()
            self.assertNotEqual(bare[1],fingerprint)
            self.assertEqual('uis/local',rules[local])
            self.assertEqual(18,len(rules))
            self.assertNotIn(local,extra)
            self.assertEqual(17,len(extra))
            dest.write_bytes(raw[:-1]+bytes([raw[-1]^1]))
            self.assertEqual(bare,art.rules())
            dest.write_bytes(raw[:-1])
            self.assertEqual(bare,art.rules())
