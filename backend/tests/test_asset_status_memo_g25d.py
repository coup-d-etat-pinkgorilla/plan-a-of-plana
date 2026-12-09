"""㉕-d B1 (MMC, CM 2026-12-08 23:15): status checks while a preparation job runs reuse the check taken before it.

12-08 21:03 (user record): during preparation one assets.prepare.status took over 10 s and the student list queued
behind it. While a job is running or cancelling, the status file parts (game_dir, cache, native, metadata, ui_images)
come from the last status taken before that job started, or from the job's first status when none was taken in
between; busy, scanner_busy, job and last_result stay live and the key order stays. Recognition status answers the
same way, including a refusal. The job's end checks again. Synthetic game folder, no installed assets.
"""
import json
from pathlib import Path
import tempfile
from threading import Event
import unittest

from core.asset_preparation import AssetPreparationService, OperationGate
from core.asset_preparation_cache import digest, game_identity
from core.recognition_asset_extract import AssetCache, ATLAS_SPRITES, FONTS, EXTRACTOR_VERSION
from core.runtime_paths import resolve_recognition_asset_dir
from core.scanner_session import ScannerError
import core.recognition_asset_extract as extractor


class CountingNative:
    """The NativeCatalogBuilder calls that status checks make; the bundle stands ready so a job skips native work."""
    def __init__(self):
        self.status_calls = 0
        self.inspect_calls = 0
        self.state = 'missing'
        self.bundle_readable = True
        self.bundled_root = resolve_recognition_asset_dir()
        self.game_finder = None

    def status(self, prepared):
        self.status_calls += 1
        return {'state': self.state, 'required': None, 'available': None, 'missing': None, 'generated': None}

    def inspect_bundled(self):
        self.inspect_calls += 1
        if not self.bundle_readable:
            return None
        return {'ready': True, 'missing': [], 'corrupt': [], 'check': self.inspect_calls}, 1

    def bundled_status(self):
        return {'state': 'ready', 'required': 1, 'available': 1, 'missing': 0, 'generated': 0}


class CountingArt:
    def __init__(self):
        self.calls = 0

    def status(self, game):
        self.calls += 1
        return {'state': 'ready', 'check': self.calls}

    def prepare(self, game, checked, progress, cancelled, current_game):
        return {'state': 'ready'}


class StatusMemoTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='ba-g25d-b1-')
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.game = self.root / 'game'
        resources = extractor.resource_dir(self.game)
        (resources / 'Catalog/Windows').mkdir(parents=True)
        (resources / 'Catalog/Windows/catalog_Windows.bytes').write_bytes(b'CCDB\x01synthetic')
        for section in ('Catalog', 'Preload', 'GameData'):
            path = resources / section / 'BundleRevision'
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('123')
        self.rarity = self.root / 'rarity.json'
        self.rarity.write_text('{}')
        self.entered, self.release = Event(), Event()
        self.native, self.art = CountingNative(), CountingArt()
        self.service = AssetPreparationService(
            storage_root=self.root / 'repository', cache_root=self.root / 'cache', rarity_path=self.rarity,
            gate=OperationGate(), game_finder=lambda: self.game, extractor=self.held_extract,
            native_builder=self.native, display_art=self.art)
        self.addCleanup(self.close)

    def close(self):
        self.release.set()
        self.service.close()

    def make_cache(self):
        game = game_identity(self.game, 'auto')
        root = self.service.cache_root / game['catalog_sha256'][:16]
        root.mkdir(parents=True, exist_ok=True)
        manifest = {'extractor_version': EXTRACTOR_VERSION, 'catalog_sha256': game['catalog_sha256'],
                    'bundle_revision': game['bundle_revision'], 'rarity_sha256': digest(self.rarity),
                    'missing': [], 'icons': {}, 'sprites': {}, 'fonts': {}, 'reused_files': 0}
        (root / 'item-rarity.json').write_bytes(self.rarity.read_bytes())
        for section, names in (('icons', ['synthetic']), ('sprites', [*ATLAS_SPRITES, 'Card_Item_Bg_C']),
                               ('fonts', FONTS)):
            for name in names:
                path = root / section / (name + '.synthetic')
                path.parent.mkdir(exist_ok=True)
                path.write_bytes(b'inert derived fixture')
                manifest[section][name] = {'path': path.relative_to(root).as_posix(), 'sha256': digest(path)}
        (root / 'manifest.json').write_text(json.dumps(manifest), encoding='utf-8')
        return AssetCache(root, manifest)

    def held_extract(self, game, root, rarity, progress, *, cancelled, force=False):
        progress('icons', 0, 2)
        self.entered.set()
        if not self.release.wait(10):
            raise extractor.AssetExtractFailed('test extraction was not released')
        return self.make_cache()

    def start(self):
        started = self.service.start()
        self.assertTrue(self.entered.wait(5))
        return started

    def finish(self):
        self.release.set()
        self.service.wait(10)

    def test_status_during_a_job_reuses_the_check_taken_before_it(self):
        before = self.service.status()
        self.assertEqual((self.native.status_calls, self.art.calls), (1, 1))
        self.assertFalse(before['busy'])
        started = self.start()
        self.native.state = 'ready'  # the files change under the job; a running job's status does not read them
        during = self.service.status()
        again = self.service.status()
        self.assertEqual((self.native.status_calls, self.art.calls), (1, 1))
        self.assertEqual(list(during), list(before))
        for key in ('game_dir', 'cache', 'native', 'metadata', 'ui_images'):
            self.assertEqual(during[key], before[key], key)
        self.assertTrue(during['busy'])
        self.assertEqual(during['job']['state'], 'running')
        self.assertEqual(during['job']['job_id'], started['job_id'])
        self.assertEqual(again['native'], before['native'])
        self.service.cancel(**started)
        cancelling = self.service.status()
        self.assertEqual(cancelling['job']['state'], 'cancelling')
        self.assertEqual(self.native.status_calls, 1)
        self.finish()
        after = self.service.status()
        self.assertEqual((self.native.status_calls, self.art.calls), (2, 2))
        self.assertEqual(after['native']['state'], 'ready')
        self.assertEqual(after['job']['state'], 'cancelled')
        self.assertFalse(after['busy'])
        self.assertEqual(list(after), list(before))

    def test_first_status_inside_a_job_is_checked_once_for_that_job(self):
        self.start()
        first = self.service.status()
        second = self.service.status()
        self.assertEqual(self.native.status_calls, 1)
        self.assertEqual(first['native'], second['native'])
        self.finish()
        done = self.service.status()
        self.assertEqual(done['job']['state'], 'succeeded')
        self.assertEqual(self.native.status_calls, 2)
        self.assertEqual(done['cache']['state'], 'ready')

    def test_a_check_inside_one_job_is_not_reused_by_the_next_job(self):
        self.start()
        self.service.status()
        self.finish()
        self.entered.clear()
        self.release.clear()
        self.service.extractor = self.held_extract
        (self.service.cache_root / game_identity(self.game, 'auto')['catalog_sha256'][:16]).rename(
            self.root / 'moved-cache')  # the next job extracts again and holds
        self.start()
        self.service.status()
        self.assertEqual(self.native.status_calls, 2)
        self.finish()

    def test_recognition_status_during_a_job_reuses_the_check_taken_before_it(self):
        before = self.service.recognition_status()
        self.assertEqual((before['check'], self.native.inspect_calls), (1, 1))
        self.start()
        during = self.service.recognition_status()
        again = self.service.recognition_status()
        self.assertEqual(self.native.inspect_calls, 1)
        self.assertEqual((during['check'], again['check']), (1, 1))
        during['check'] = 99  # a caller's change does not reach the next answer
        self.assertEqual(self.service.recognition_status()['check'], 1)
        self.finish()
        after = self.service.recognition_status()
        self.assertEqual(self.native.inspect_calls, 2)
        self.assertEqual(after['check'], 2)

    def test_recognition_refusal_during_a_job_is_raised_again_without_a_check(self):
        self.native.bundle_readable = False
        with self.assertRaises(ScannerError) as first:
            self.service.recognition_status()
        self.assertEqual(first.exception.code, 'asset_manifest_invalid')
        self.assertEqual(self.native.inspect_calls, 1)
        self.start()
        self.native.bundle_readable = True
        for _ in range(2):
            with self.assertRaises(ScannerError) as during:
                self.service.recognition_status()
            self.assertEqual(during.exception.code, 'asset_manifest_invalid')
            self.assertEqual(during.exception.details, first.exception.details)
        self.assertEqual(self.native.inspect_calls, 1)
        self.finish()
        self.assertTrue(self.service.recognition_status()['ready'])
        self.assertEqual(self.native.inspect_calls, 2)


if __name__ == '__main__':
    unittest.main()
