"""Synthetic corruptions must still fail after bounded parallel verification."""
import json,os,tempfile,unittest
from pathlib import Path
from unittest.mock import patch
import core.asset_preparation_cache as cache
from core.recognition_asset_extract import ATLAS_SPRITES,FONTS,EXTRACTOR_VERSION

class IntegrityTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(prefix='xb-cache-integrity-');self.addCleanup(self.tmp.cleanup)
        self.root=Path(self.tmp.name)/'cache';self.root.mkdir()
        self.rarity=Path(self.tmp.name)/'rarity.json';self.rarity.write_bytes(b'{}')
        (self.root/'item-rarity.json').write_bytes(b'{}')
        self.manifest={'extractor_version':EXTRACTOR_VERSION,'catalog_sha256':'synthetic',
            'bundle_revision':'123','rarity_sha256':cache.digest(self.rarity),'missing':[],
            'icons':{},'sprites':{},'fonts':{}}
        for section,names in [('icons',[str(i) for i in range(40)]),('sprites',[*ATLAS_SPRITES,'Card_Item_Bg_C']),('fonts',FONTS)]:
            (self.root/section).mkdir()
            for name in names:
                p=self.root/section/(name+'.fixture');p.write_bytes(b'fixture-content')
                self.manifest[section][name]={'path':p.relative_to(self.root).as_posix(),'sha256':cache.digest(p)}
        self.save()
    def save(self):
        (self.root/'manifest.json').write_text(json.dumps(self.manifest),encoding='utf-8')
    def validate(self):return cache.validated_cache(self.root,'synthetic',self.rarity,'123')
    def test_every_file_is_byte_verified_on_each_call(self):
        self.assertEqual(self.validate().manifest,self.manifest)
        p=self.root/self.manifest['icons']['39']['path'];before=p.stat()
        p.write_bytes(b'changed-content');os.utime(p,ns=(before.st_atime_ns,before.st_mtime_ns))
        self.assertEqual(p.stat().st_size,before.st_size)
        self.assertIsNone(self.validate())
    def test_late_missing_member_fails_closed(self):
        (self.root/self.manifest['icons']['39']['path']).unlink()
        self.assertIsNone(self.validate())
    def test_matching_hash_outside_root_is_rejected(self):
        outside=self.root.parent/'outside.fixture';outside.write_bytes(b'fixture-content')
        self.manifest['icons']['39']['path']='../outside.fixture';self.save()
        self.assertIsNone(self.validate())
    def test_worker_io_failure_fails_closed_and_joins(self):
        original=cache.digest
        def fail(p):
            if p.name=='39.fixture':raise OSError('synthetic')
            return original(p)
        with patch.object(cache,'digest',side_effect=fail):self.assertIsNone(self.validate())
        self.assertIsNotNone(self.validate())
    def test_bad_entry_shape_fails_closed(self):
        self.manifest['icons']['39']={'path':42,'sha256':'wrong'};self.save()
        self.assertIsNone(self.validate())

if __name__=='__main__':unittest.main()
