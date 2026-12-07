"""Synthetic baked-data packaging and data-only update identity."""
from pathlib import Path
import json,unittest
from tests.plana_fixture import fixture
from tests import test_release_package_m6 as m6_tests
from tools.plana_bake.stage import stage_bundle


class PlanaReleaseTests(unittest.TestCase):
    setUp=m6_tests.ReleasePackageM6Tests.setUp
    put=m6_tests.ReleasePackageM6Tests.put
    run_package=m6_tests.ReleasePackageM6Tests.run_package
    def test_public_package_refuses_even_a_verified_plana_bundle(self):
        # 1.0 ships no Plana baked bundle (user decision 11-17; CM 11-25 10:50): content rule 9 blocks it in
        # both modes before anything is published. Data-only update identity (same app version, new data
        # snapshot) is covered with a non-Plana data file by test_release_package_m6
        # test_same_game_pin_new_data_gets_new_snapshot_and_zip_identity.
        source=self.root/'synthetic-plana';fixture(source)
        self.assertFalse(stage_bundle(source,self.bundle)['reused'])
        self.assertTrue(stage_bundle(source,self.bundle)['reused'])
        for mode in ('data','app'):
            with self.subTest(mode=mode),self.assertRaisesRegex(ValueError,r'rule 9, [^,]*plana/v1/'):
                self.run_package(mode)
        self.assertFalse((self.output/'latest-data.json').exists())
        self.assertFalse((self.output/'latest-app.json').exists())
        target=self.bundle/'backend/data/plana/v1'
        manifest=json.loads((target/'manifest.json').read_bytes())
        manifest['source_clips'].append('synthetic_revision')
        from core.plana_baked import canonical
        (target/'manifest.json').write_bytes(canonical(manifest))
        with self.assertRaises(ValueError):stage_bundle(source,self.bundle)

    def test_unverified_binary_and_original_or_texture_members_are_refused_in_both_modes(self):
        source=self.root/'synthetic-plana';fixture(source);stage_bundle(source,self.bundle)
        target=self.bundle/'backend/data/plana/v1'
        for name in ('texture.png','NP0035_spr.atlas.txt','original.skel.bytes','converter.py'):
            extra=target/name;extra.write_bytes(b'prohibited synthetic sentinel')
            for mode in ('data','app'):
                with self.subTest(name=name,mode=mode),self.assertRaises(ValueError):self.run_package(mode)
            extra.unlink()
        (target/'clips.bin').write_bytes(b'truncated')
        for mode in ('data','app'):
            with self.subTest(mode=mode),self.assertRaises(ValueError):self.run_package(mode)
        (target/'clips.bin').write_bytes((source/'clips.bin').read_bytes())
        self.put('backend/data/unverified.bin',b'unverified binary')
        with self.assertRaises(ValueError):self.run_package()

if __name__=='__main__':unittest.main()
