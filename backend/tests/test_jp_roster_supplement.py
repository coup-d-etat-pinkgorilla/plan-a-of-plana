from hashlib import sha256
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch
from zipfile import ZipFile
import json

from core import jp_portrait_supplement as jp, student_meta
from core.client_character_refs import character_id
from core.student_portrait_pack import allowed_identities
from core.ui_art_generation import DisplayArt, PNG_SIGNATURE


class JpRosterSupplementTests(TestCase):
    def test_approved_roster_and_kr_scan_membership(self):
        placeholder_ids = {10153:'hifumi_racer', 10154:'manami', 20063:'azusa_racer', 20064:'urara', 26017:'rana'}
        kr_released = {10149, 10150}  # KR release 2026-12-08 (user's release sheet, 12-07)
        expected = {**jp.STUDENTS, **placeholder_ids}
        scan = set(allowed_identities().values())
        for cid, sid in expected.items():
            self.assertEqual(cid, character_id(sid))
            if cid in kr_released:
                self.assertNotIn(sid, student_meta.JP_ONLY_STUDENT_IDS)
            else:
                self.assertIn(sid, student_meta.JP_ONLY_STUDENT_IDS)
            self.assertEqual(cid in kr_released, sid in scan)  # B1 (1.0.1): the KR-released kokoro and kotone have scan portraits
        self.assertNotIn(10155, [character_id(sid) for sid in student_meta.all_ids()])

    def test_display_generation_tracks_install_corruption_and_removal(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            recipe = root/'recipe.json'
            recipe.write_text(json.dumps({'version':1,'entries':{'assets/student_portraits/test.png':'uis/test'}}))
            archive = BytesIO()
            with ZipFile(archive,'w') as z:
                for cid in jp.STUDENTS:
                    z.writestr(f'portraits/{cid}.png', PNG_SIGNATURE + str(cid).encode())
            data = archive.getvalue()
            def render(_game, _cache, addresses, _checkpoint):
                self.assertEqual(['uis/test'], list(addresses))
                yield 'uis/test', PNG_SIGNATURE + b'test', None
            art = DisplayArt(root, recipe, render)
            game = dict(path='sample', valid=True, catalog_sha256='a'*64, bundle_revision='1')
            def prepare():
                return art.prepare(game, None, lambda *_:None, lambda:False, lambda:game)
            path = root/jp.PACK
            path.parent.mkdir(parents=True)
            with patch.object(jp,'SIZE',len(data)), patch.object(jp,'SHA256',sha256(data).hexdigest()):
                first = prepare()
                self.assertEqual(1, first['available'])
                path.write_bytes(data)
                self.assertEqual('stale', art.status(game)['state'])
                second = prepare()
                self.assertEqual((12,0),(second['available'],second['failed']))
                for cid,sid in jp.STUDENTS.items():
                    file = root/'ui-assets/v1'/second['generation_sha256']/f'assets/student_portraits/{sid}.png'
                    self.assertEqual(PNG_SIGNATURE + str(cid).encode(), file.read_bytes())
                path.write_bytes(data[:-1] + bytes([data[-1]^1]))
                self.assertEqual('stale', art.status(game)['state'])
                self.assertEqual(first, prepare())
                path.unlink()
                self.assertEqual(first, prepare())

