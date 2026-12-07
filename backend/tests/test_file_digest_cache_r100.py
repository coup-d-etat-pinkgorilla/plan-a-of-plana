"""R-100: status checks reuse what they read until a file can have changed.

`assets.prepare.status`, `scanner.recognition.status` and the empty target list checked every bundled
template, prepared icon, sprite and font and hashed the game catalog on every call. Single large files
now keep their digest while their own stat is unchanged; the many files of one check keep their result
while one folder listing shows them unchanged. Every first check reads every byte, a file written or
created in the last few seconds is always read again, and links, junctions and unusual paths are never
vouched for.
"""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

from core import file_digest_cache
from core.file_digest_cache import Listing, sha256_file

OLD = 1_700_000_000  # seconds since the epoch: far outside the recent-write window


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def age(path: Path, modified: int = OLD, created: int | None = None) -> None:
    """Modification and (on Windows, where it is kept apart) creation times far in the past."""
    os.utime(path, ns=(modified * 1_000_000_000, modified * 1_000_000_000))
    if os.name != 'nt':
        return
    import ctypes
    from ctypes import wintypes
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.CreateFileW.restype = wintypes.HANDLE
    kernel.CreateFileW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, ctypes.c_void_p,
                                   wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
    kernel.SetFileTime.argtypes = [wintypes.HANDLE, ctypes.POINTER(wintypes.FILETIME), ctypes.c_void_p,
                                   ctypes.c_void_p]
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    # FILE_WRITE_ATTRIBUTES, share everything, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS
    handle = kernel.CreateFileW(str(path), 0x100, 0x7, None, 3, 0x02000000, None)
    if not handle or handle == ctypes.c_void_p(-1).value:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        ticks = ((modified if created is None else created) + 11_644_473_600) * 10_000_000
        stamp = wintypes.FILETIME(ticks & 0xFFFFFFFF, ticks >> 32)
        if not kernel.SetFileTime(handle, ctypes.byref(stamp), None, None):
            raise ctypes.WinError(ctypes.get_last_error())
    finally:
        kernel.CloseHandle(handle)


def write(path: Path, data: bytes, *, seconds: int | None = OLD, created: int | None = None) -> Path:
    """`seconds=None` leaves a file written just now; otherwise it looks installed long ago."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    if seconds is not None:
        age(path, seconds, created)
    return path


def settle(seconds=10):
    """Pretend the listing is taken `seconds` later, so files created just now count as settled."""
    real = file_digest_cache.time.time_ns
    return patch.object(file_digest_cache.time, 'time_ns', lambda: real() + seconds * 1_000_000_000)


class Case(unittest.TestCase):
    def setUp(self):
        file_digest_cache.clear()
        self.addCleanup(file_digest_cache.clear)
        temp = tempfile.TemporaryDirectory(prefix='r100-digest-')
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.opened = []

        def counting_open(file, *args, **kwargs):
            self.opened.append(os.fspath(file))
            return open(file, *args, **kwargs)

        patcher = patch.object(file_digest_cache, 'open', counting_open, create=True)
        patcher.start()
        self.addCleanup(patcher.stop)


class SingleFileDigestTests(Case):
    def test_first_check_reads_every_byte(self):
        data = os.urandom(3 * (1 << 20) + 17)  # several read blocks
        path = write(self.root / 'a.bin', data)
        self.assertEqual(sha256_file(path), (len(data), sha(data)))
        self.assertEqual(len(self.opened), 1)

    def test_unchanged_file_reuses_its_digest(self):
        path = write(self.root / 'a.bin', b'alpha')
        first = sha256_file(path)
        self.assertEqual(sha256_file(path), first)
        self.assertEqual(sha256_file(str(path)), first)
        self.assertEqual(sha256_file(self.root / '.' / 'a.bin'), first)
        self.assertEqual(len(self.opened), 1)

    def test_same_size_rewrite_is_read_again(self):
        path = write(self.root / 'a.bin', b'alpha')
        sha256_file(path)
        write(path, b'bravo', seconds=OLD + 60)
        self.assertEqual(sha256_file(path), (5, sha(b'bravo')))
        self.assertEqual(len(self.opened), 2)

    def test_size_change_is_read_again_even_when_the_old_time_is_restored(self):
        path = write(self.root / 'a.bin', b'alpha')
        sha256_file(path)
        write(path, b'alphabet')
        self.assertEqual(sha256_file(path), (8, sha(b'alphabet')))
        self.assertEqual(len(self.opened), 2)

    def test_replaced_file_is_read_again_even_with_the_same_size_and_time(self):
        path = write(self.root / 'a.bin', b'alpha')
        if os.stat(path).st_ino == 0:
            self.skipTest('this file system reports no file id')
        sha256_file(path)
        os.replace(write(self.root / 'b.bin', b'bravo'), path)
        self.assertEqual(sha256_file(path), (5, sha(b'bravo')))
        self.assertEqual(len(self.opened), 2)

    def test_recently_written_file_is_never_trusted_from_memory(self):
        path = write(self.root / 'a.bin', b'alpha', seconds=None)
        sha256_file(path)
        self.assertEqual(sha256_file(path), (5, sha(b'alpha')))
        self.assertEqual(len(self.opened), 2)

    def test_file_that_changes_while_it_is_read_is_not_remembered(self):
        path = write(self.root / 'a.bin', b'alpha')

        def growing_open(file, *args, **kwargs):
            self.opened.append(os.fspath(file))
            with open(path, 'ab') as handle:
                handle.write(b'!')
            return open(file, *args, **kwargs)

        with patch.object(file_digest_cache, 'open', growing_open, create=True):
            self.assertEqual(sha256_file(path), (6, sha(b'alpha!')))
        write(path, b'alpha')  # the first signature again
        self.assertEqual(sha256_file(path), (5, sha(b'alpha')))
        self.assertEqual(len(self.opened), 2)

    def test_missing_file_raises_as_opening_it_would(self):
        with self.assertRaises(FileNotFoundError):
            sha256_file(self.root / 'missing.bin')

    def test_memory_is_bounded(self):
        paths = [write(self.root / f'{index}.bin', b'%d' % index) for index in range(3)]
        with patch.object(file_digest_cache, 'LIMIT', 2):
            for path in paths:
                sha256_file(path)
        self.assertEqual(len(file_digest_cache._known), 1)
        self.assertEqual(sha256_file(paths[2]), (1, sha(b'2')))
        self.assertEqual(len(self.opened), 3)

    def test_parallel_readers_agree_and_each_file_is_read_once(self):
        paths = [write(self.root / f'{index}.bin', os.urandom(1000 + index)) for index in range(64)]
        expected = [(path.stat().st_size, sha(path.read_bytes())) for path in paths]
        with ThreadPoolExecutor(max_workers=8) as pool:
            for _ in range(3):
                self.assertEqual(list(pool.map(sha256_file, paths)), expected)
        self.assertEqual(len(self.opened), 64)


class ListingTests(Case):
    def listing(self, *relatives):
        return Listing(self.root, relatives)

    def test_unchanged_listed_files_keep_their_value_and_changes_drop_it(self):
        write(self.root / 'a' / 'x.png', b'one')
        write(self.root / 'a' / 'y.png', b'two')
        first = self.listing('a/x.png', 'a/y.png')
        self.assertIsNone(first.known('a/x.png'))
        first.remember('a/x.png', 'X')
        first.remember('a/y.png', 'Y')
        other = 'A/Y.PNG' if os.name == 'nt' else 'a/y.png'  # Windows paths ignore case
        second = self.listing('a/x.png', other)
        self.assertEqual((second.known('a/x.png'), second.known(other)), ('X', 'Y'))
        write(self.root / 'a' / 'x.png', b'ONE', seconds=OLD + 60)  # same size, new time
        # Another file with the same size and modification time, created at another time, moved in.
        os.replace(write(self.root / 'z.png', b'TWO', created=OLD + 5), self.root / 'a' / 'y.png')
        third = self.listing('a/x.png', 'a/y.png')
        self.assertEqual((third.known('a/x.png'), third.known('a/y.png')), (None, None))

    def test_recent_files_are_never_vouched_for(self):
        write(self.root / 'x.png', b'one', seconds=None)
        listing = self.listing('x.png')
        listing.remember('x.png', 'X')
        self.assertIsNone(self.listing('x.png').known('x.png'))
        with settle():
            later = self.listing('x.png')
            later.remember('x.png', 'X')
            self.assertEqual(self.listing('x.png').known('x.png'), 'X')

    def test_unusual_paths_missing_files_and_folders_are_never_vouched_for(self):
        write(self.root / 'a' / 'x.png', b'one')
        odd = ('a/../a/x.png', 'a\\x.png', '/a/x.png', 'a//x.png', './a/x.png', 'C:/a/x.png', 'a/missing.png',
               'nope/x.png', 'a', '', None)
        listing = self.listing('a/x.png', *odd)
        for relative in odd:
            listing.remember(relative, 'bad')
        later = self.listing('a/x.png', *odd)
        for relative in odd:
            self.assertIsNone(later.known(relative), relative)
        self.assertEqual(file_digest_cache._listed, {})

    def test_a_folder_swapped_for_a_junction_is_never_vouched_for(self):
        try:
            from _winapi import CreateJunction
        except ImportError:
            self.skipTest('junctions are a Windows feature')
        write(self.root / 'a' / 'x.png', b'one')
        listing = self.listing('a/x.png')
        listing.remember('a/x.png', 'X')
        copy = self.root.parent / (self.root.name + '-copy')
        shutil.copytree(self.root / 'a', copy, copy_function=shutil.copy2)
        self.addCleanup(shutil.rmtree, copy, True)
        age(copy / 'x.png')  # the same size and times: only the folder differs
        shutil.rmtree(self.root / 'a')
        CreateJunction(str(copy), str(self.root / 'a'))
        self.addCleanup(os.rmdir, self.root / 'a')
        self.assertIsNone(self.listing('a/x.png').known('a/x.png'))
        self.assertIn(('x.png',), Listing(copy, ['x.png'])._files)  # the copy itself lists fine

    def test_memory_is_bounded(self):
        for index in range(3):
            write(self.root / f'{index}.png', b'%d' % index)
        with patch.object(file_digest_cache, 'LIMIT', 2):
            listing = self.listing('0.png', '1.png', '2.png')
            for index in range(3):
                listing.remember(f'{index}.png', index)
        self.assertEqual(len(file_digest_cache._listed), 1)


class StatusChecksTests(Case):
    def catalog(self, count=3):
        rows = []
        for index in range(count):
            data = b'template-%03d' % index
            write(self.root / 'templates' / f't{index}.png', data)
            rows.append({'path': f'templates/t{index}.png', 'scan_kind': 'student', 'purpose': 'synthetic',
                         'required': True, 'bytes': len(data), 'sha256': sha(data)})
        (self.root / 'manifest.json').write_text(json.dumps({'version': 1, 'assets': rows}), encoding='utf-8')
        from core.recognition_assets import RecognitionAssetCatalog
        return RecognitionAssetCatalog(self.root)

    def counted(self):
        from core.recognition_assets import RecognitionAssetCatalog
        resolved, real = [], RecognitionAssetCatalog._resolve_from_root

        def counting(root, relative):
            resolved.append(relative)
            return real(root, relative)

        patcher = patch.object(RecognitionAssetCatalog, '_resolve_from_root', staticmethod(counting))
        patcher.start()
        self.addCleanup(patcher.stop)
        return resolved

    def test_recognition_verify_checks_unchanged_templates_once_and_sees_a_change(self):
        for count in (3, 130):  # one thread, and the parallel readers
            with self.subTest(count=count):
                file_digest_cache.clear()
                shutil.rmtree(self.root / 'templates', ignore_errors=True)
                catalog = self.catalog(count)
                resolved = self.counted()
                self.assertTrue(catalog.verify()['ready'])
                self.assertEqual(len(resolved), count)
                self.assertTrue(catalog.verify()['ready'])
                self.assertEqual(len(resolved), count)
                write(self.root / 'templates' / 't1.png', b'templatX-001', seconds=OLD + 60)
                result = catalog.verify()
                self.assertEqual((result['ready'], result['corrupt']), (False, ['templates/t1.png']))
                self.assertEqual(len(resolved), count + 1)
                write(self.root / 'templates' / 't1.png', b'template-001', seconds=OLD + 120)
                self.assertTrue(catalog.verify()['ready'])
                (self.root / 'templates' / 't2.png').unlink()
                self.assertEqual(catalog.verify()['missing'], ['templates/t2.png'])

    def test_recently_written_templates_are_read_on_every_check(self):
        catalog = self.catalog()
        for index in range(3):
            os.utime(self.root / 'templates' / f't{index}.png')  # now
        resolved = self.counted()
        catalog.verify()
        catalog.verify()
        self.assertEqual(len(resolved), 6)

    def test_prepared_members_are_hashed_once_while_unchanged(self):
        import core.asset_preparation_cache as cache
        from core.recognition_asset_extract import ATLAS_SPRITES, EXTRACTOR_VERSION, FONTS
        root = self.root / 'cache'
        rarity = write(self.root / 'rarity.json', b'{}')
        write(root / 'item-rarity.json', b'{}')
        manifest = {'extractor_version': EXTRACTOR_VERSION, 'catalog_sha256': 'synthetic', 'bundle_revision': '123',
                    'rarity_sha256': sha(b'{}'), 'missing': [], 'icons': {}, 'sprites': {}, 'fonts': {}}
        for section, names in [('icons', [str(i) for i in range(40)]),
                               ('sprites', [*ATLAS_SPRITES, 'Card_Item_Bg_C']), ('fonts', FONTS)]:
            for name in names:
                relative = f'{section}/{name}.fixture'
                write(root / relative, b'fixture-content')
                manifest[section][name] = {'path': relative, 'sha256': sha(b'fixture-content')}
        (root / 'manifest.json').write_text(json.dumps(manifest), encoding='utf-8')
        members = sum(len(manifest[section]) for section in ('icons', 'sprites', 'fonts'))
        hashed, real = [], cache.digest

        def counting(path):
            hashed.append(path)
            return real(path)

        with patch.object(cache, 'digest', counting):
            self.assertIsNotNone(cache.validated_cache(root, 'synthetic', rarity, '123'))
            self.assertIsNotNone(cache.validated_cache(root, 'synthetic', rarity, '123'))
            self.assertEqual(len(hashed), members)
            write(root / 'icons' / '39.fixture', b'changed-content', seconds=OLD + 60)
            self.assertIsNone(cache.validated_cache(root, 'synthetic', rarity, '123'))
            self.assertEqual(len(hashed), members + 1)

    def test_game_catalog_is_hashed_once_while_unchanged(self):
        from core.asset_preparation_cache import game_identity
        from core.recognition_asset_extract import resource_dir
        game = self.root / 'game'
        resources = resource_dir(game)
        write(resources / 'Catalog/Windows/catalog_Windows.bytes', b'CCDB\x01' + b'x' * 4096)
        for section in ('Preload', 'Catalog', 'GameData'):
            write(resources / section / 'BundleRevision', b'123')
        first = game_identity(game, 'auto')
        self.assertEqual((first['valid'], first['bundle_revision']), (True, '123'))
        self.assertEqual(game_identity(game, 'auto'), first)
        self.assertEqual(len(self.opened), 1)

    def test_missing_game_client_catalog_is_still_reported_as_missing(self):
        from core.student_portrait_pack import ClientCatalogMissing, installed_catalog_pin
        game = self.root / 'game'
        game.mkdir()
        with self.assertRaises(ClientCatalogMissing):
            installed_catalog_pin(lambda: game)


if __name__ == '__main__':
    unittest.main()
