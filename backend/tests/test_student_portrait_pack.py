from pathlib import Path
from tempfile import TemporaryDirectory
from hashlib import sha256
import json
from types import SimpleNamespace
import unittest

from PIL import Image

from core.runtime_paths import resolve_metadata_catalog_path
from core.student_portrait_pack import load_pack,PackUnavailable,StudentPortraitMatcher,SIZE
from tools.prepare_student_portrait_pack import prepare_pack

PIN='a'*64
class Catalog:
    def __init__(self,root):self.root=root
    def resolve(self,p):return self.root/p
    def assets(self,*args):return [SimpleNamespace(identity=i,path=i+'.png') for i in ('airi','akari')]

class PortraitPackTests(unittest.TestCase):
    def setUp(self):
        self.tmp=TemporaryDirectory();self.addCleanup(self.tmp.cleanup);self.root=Path(self.tmp.name)
        self.source=self.root/'source';self.source.mkdir()
        Image.new('RGB',SIZE,(255,0,0)).save(self.source/'airi.png')
        Image.new('RGB',SIZE,(0,0,255)).save(self.source/'akari.png')
        self.descriptor={'catalog_sha256':PIN,'entries':[dict(identity='airi',student_ref='airi',file='airi.png',sha256=sha256((self.source/'airi.png').read_bytes()).hexdigest(),source_receipt_sha256='b'*64)]}
        self.out=self.root/'pack';self.metadata=sha256(resolve_metadata_catalog_path().read_bytes()).hexdigest()
    def prepare(self):return prepare_pack(self.source,self.descriptor,self.out)
    def rewrite(self,edit):
        p=self.out/'manifest.json';m=json.loads(p.read_bytes());edit(m);raw=json.dumps(m).encode();p.write_bytes(raw);(self.out/'manifest.sha256').write_text(sha256(raw).hexdigest())
    def load(self):return load_pack(self.out,catalog_sha256=PIN,metadata_sha256=self.metadata)
    def test_load_roundtrip(self):
        receipt=self.prepare();images,loaded=self.load();self.assertEqual(receipt,loaded)
        self.assertEqual((255,0,0),images['airi'].getpixel((1,1)));images['airi'].close()
    def test_source_changed_and_existing_output_rejected(self):
        self.descriptor['entries'][0]['sha256']='0'*64
        with self.assertRaisesRegex(ValueError,'source_image_changed'):self.prepare()
        self.assertFalse(self.out.exists())
    def test_duplicate_or_wrong_form_rejected(self):
        self.descriptor['entries'].append(dict(self.descriptor['entries'][0]))
        with self.assertRaisesRegex(ValueError,'invalid_preparation_form'):self.prepare()
    def test_path_escape_rejected(self):
        self.prepare();self.rewrite(lambda m:m['entries'][0].update(path='../airi.png'))
        with self.assertRaisesRegex(PackUnavailable,'invalid_entry_path'):self.load()
    def test_client_and_metadata_change_disable(self):
        self.prepare()
        with self.assertRaisesRegex(PackUnavailable,'client_catalog_changed'):load_pack(self.out,catalog_sha256='c'*64,metadata_sha256=self.metadata)
        with self.assertRaisesRegex(PackUnavailable,'metadata_changed'):load_pack(self.out,catalog_sha256=PIN,metadata_sha256='c'*64)
    def test_hash_change_disables_complete_bank(self):
        self.prepare();(self.out/'images/airi.png').write_bytes(b'damaged')
        with self.assertRaisesRegex(PackUnavailable,'image_hash_mismatch'):self.load()
        matcher=StudentPortraitMatcher(Catalog(self.source),pack_root=self.out,catalog_sha256=PIN)
        self.assertEqual('image_hash_mismatch',matcher.pack_failure)
        with Image.open(self.source/'airi.png') as im:self.assertEqual('bundled',matcher.match(im).source)
    def test_match_and_rank_use_same_replacement_and_resolution_gate(self):
        self.prepare();Image.new('RGB',SIZE,(0,255,0)).save(self.source/'airi.png')
        matcher=StudentPortraitMatcher(Catalog(self.source),pack_root=self.out,catalog_sha256=PIN)
        with Image.new('RGB',SIZE,(255,0,0)) as im:
            m=matcher.match(im);self.assertEqual(('airi','synth_bank',1), (m.identity,m.source,m.score))
            self.assertEqual(('airi',1),matcher.rank(im)[0])
        with Image.new('RGB',(646,530),(0,255,0)) as im:
            self.assertEqual('bundled',matcher.match(im).source)
        self.assertEqual(2,len(matcher.templates))
    def test_user_sample_precedence_is_preserved(self):
        self.prepare();matcher=StudentPortraitMatcher(Catalog(self.source),pack_root=self.out,catalog_sha256=PIN)
        with Image.new('RGB',SIZE,(0,255,0)) as im:
            matcher.add_user_template('sample','akari',im)
            m=matcher.match(im,prefer_user=True,threshold=.82,margin=.04)
            self.assertEqual(('akari','user_confirmed'),(m.identity,m.source))
    def test_absent_pack_does_not_discover_client(self):
        from unittest.mock import patch
        with patch('core.student_portrait_pack.installed_catalog_pin',side_effect=AssertionError('discovery')):
            matcher=StudentPortraitMatcher(Catalog(self.source),pack_root=self.out)
        self.assertIsNone(matcher.pack_receipt)
    def test_wrong_size_is_not_activated(self):
        self.prepare();self.rewrite(lambda m:m.update(accepted_sizes=[[646,530]]))
        with self.assertRaisesRegex(PackUnavailable,'unverified_roi_size'):self.load()
    def test_evidence_note_names_selected_tier_and_failed_pack(self):
        self.prepare();matcher=StudentPortraitMatcher(Catalog(self.source),pack_root=self.out,catalog_sha256=PIN)
        with Image.open(self.source/'airi.png') as im:matcher.match(im)
        self.assertIn('template_bank=synth_bank;',matcher.evidence_note('airi'))
        matcher.close()
        (self.out/'images/airi.png').write_bytes(b'broken')
        matcher=StudentPortraitMatcher(Catalog(self.source),pack_root=self.out,catalog_sha256=PIN)
        self.assertIn('image_hash_mismatch',matcher.evidence_note('airi'))
        matcher.close()

    def test_default_pack_is_scoped_to_catalog_sibling(self):
        from unittest.mock import patch
        from core.student_portrait_pack import default_pack_root
        with patch.dict('os.environ', {}, clear=True):
            self.assertEqual(self.root/'student-static/v1', default_pack_root(self.source))
            with patch('core.student_portrait_pack.resolve_recognition_asset_dir', return_value=self.root/'unrelated/v1'):
                self.assertEqual(self.root/'student-static/v1', default_pack_root(self.source))

    def test_default_loader_reads_its_catalog_sibling(self):
        from unittest.mock import patch
        self.out=self.root/'student-static/v1';self.prepare()
        with patch.dict('os.environ', {}, clear=True):
            matcher=StudentPortraitMatcher(Catalog(self.source),catalog_sha256=PIN)
        self.assertEqual(1, matcher.pack_receipt['count']);matcher.close()

    def test_explicit_override_is_preserved(self):
        from unittest.mock import patch
        from core.student_portrait_pack import default_pack_root
        with patch.dict('os.environ', {'BA_PLANNER_STUDENT_PORTRAIT_PACK':str(self.out)}):
            self.assertEqual(self.out, default_pack_root(self.source))

    def test_user_evidence_is_not_mislabeled_as_synthesis(self):
        self.prepare();matcher=StudentPortraitMatcher(Catalog(self.source),pack_root=self.out,catalog_sha256=PIN)
        with Image.new('RGB',SIZE,(0,255,0)) as im:
            matcher.add_user_template('sample','airi',im)
            self.assertEqual('user_confirmed',matcher.match(im,prefer_user=True,threshold=.82,margin=.04).source)
            self.assertEqual('template_bank=user_confirmed',matcher.evidence_note('airi'))
            matcher.rank(im)
            self.assertIn('template_bank=synth_bank;',matcher.evidence_note('airi'))
        matcher.close()

    def test_reviewed_legacy_alias_does_not_compete_with_canonical_synthesis(self):
        self.descriptor['entries'][0].update(identity='akane_school_uniform',student_ref='akane_school_uniform')
        self.prepare()
        catalog=Catalog(self.source)
        catalog.assets=lambda *args:[SimpleNamespace(identity='akane_student_uniform',path='airi.png'),SimpleNamespace(identity='akari',path='akari.png')]
        matcher=StudentPortraitMatcher(catalog,pack_root=self.out,catalog_sha256=PIN)
        with Image.open(self.source/'airi.png') as im:
            result=matcher.match(im)
            self.assertEqual('akane_school_uniform',result.identity)
            self.assertGreater(result.margin,.04)
        self.assertNotIn('akane_student_uniform',matcher.identities)
        self.assertIn('akane_student_uniform',dict(matcher._bundled))
        matcher.close()

if __name__=='__main__':unittest.main()
