from pathlib import Path
from tempfile import TemporaryDirectory
import hashlib,json,os,unittest
from unittest.mock import Mock, patch
from PIL import Image
from core.quantity_font_lease import QuantityFontLease
from core.recognition_synth import SynthUnavailable
from core.recognition_asset_extract import AssetCache
from core.recognition_synth_provider import SynthProvider
from core.inventory_quantity_reader.provider import QuantityReaderProvider

class FontLeaseTests(unittest.TestCase):
    def setUp(self):
        self.tmp=TemporaryDirectory();self.addCleanup(self.tmp.cleanup);self.root=Path(self.tmp.name)
        self.font=self.root/'font.ttf';self.update(b'font-one')
        self.loader=Mock(side_effect=self.validated)

    def update(self,data):
        self.font.write_bytes(data)
        self.manifest={'fonts':{'GyeonggiTitle-Bold':{'path':'font.ttf','sha256':hashlib.sha256(data).hexdigest()}}}
        (self.root/'manifest.json').write_text(json.dumps(self.manifest))

    def validated(self):
        m=json.loads((self.root/'manifest.json').read_text())
        if hashlib.sha256(self.font.read_bytes()).hexdigest()!=m['fonts']['GyeonggiTitle-Bold']['sha256']:
            raise SynthUnavailable('corrupt fixture')
        return AssetCache(self.root,m)

    def test_repeated_cards_validate_all_assets_once(self):
        lease=QuantityFontLease(self.loader)
        for _ in range(115):self.assertEqual(lease(),self.font)
        self.assertEqual(self.loader.call_count,1)

    def test_same_length_and_timestamp_corruption_is_not_reused(self):
        lease=QuantityFontLease(self.loader);lease();st=self.font.stat()
        self.font.write_bytes(b'BAD-font');os.utime(self.font,ns=(st.st_atime_ns,st.st_mtime_ns))
        with self.assertRaises(SynthUnavailable):lease()
        self.assertIsNone(lease.font);self.assertEqual(self.loader.call_count,2)

    def test_valid_font_manifest_replacement_revalidates(self):
        lease=QuantityFontLease(self.loader);lease();self.update(b'font-two');lease()
        self.assertEqual(self.loader.call_count,2)

    def test_manifest_change_and_missing_font_fail_closed(self):
        lease=QuantityFontLease(self.loader);lease();self.font.unlink()
        with self.assertRaises(SynthUnavailable):lease()
        self.assertIsNone(lease.font)

    def test_wrong_manifest_from_loader_is_rejected(self):
        assets=self.validated();self.update(b'font-two')
        with self.assertRaises(SynthUnavailable):QuantityFontLease(lambda:assets)()

    def test_exception_clears_scope_and_next_scan_revalidates(self):
        synth=SynthProvider(self.root,self.root,self.root/'unused',assets_loader=self.loader)
        provider=QuantityReaderProvider(synth.quantity_font,session_factory=synth.quantity_font_session)
        with self.assertRaisesRegex(RuntimeError,'cancel'):
            with provider.scan_session():
                self.assertEqual(synth.quantity_font(),self.font)
                reader=Mock();provider.reader=reader
                raise RuntimeError('cancel')
        reader.close.assert_called_once();self.assertIsNone(synth._quantity_lease)
        with provider.scan_session():self.assertEqual(synth.quantity_font(),self.font)
        self.assertEqual(self.loader.call_count,2)

    def test_outside_scope_keeps_existing_validation(self):
        synth=SynthProvider(self.root,self.root,self.root/'unused',assets_loader=self.loader)
        synth.quantity_font();synth.quantity_font();self.assertEqual(self.loader.call_count,2)

    def test_valid_replacement_with_same_size_and_mtime_replaces_reader(self):
        synth=SynthProvider(self.root,self.root,self.root/'unused',assets_loader=self.loader)
        provider=QuantityReaderProvider(synth.quantity_font,session_factory=synth.quantity_font_session)
        first=Mock();second=Mock();pinned=hashlib.sha256(self.font.read_bytes()).hexdigest()
        with patch('core.inventory_quantity_reader.rtl_templates.FONT_SHA256',pinned), \
             patch('core.inventory_quantity_reader.rtl_reader.RtlQuantityReader',return_value=first), \
             patch('core.inventory_quantity_reader.prep_reader.PrepReader',return_value=second), \
             Image.new('RGB',(117,95)) as crop,provider.scan_session():
            provider(crop,(1280,720));stamp=self.font.stat()
            self.update(b'font-two');os.utime(self.font,ns=(stamp.st_atime_ns,stamp.st_mtime_ns))
            provider(crop,(1280,720))
            first.close.assert_called_once();second.read.assert_called_once()
        second.close.assert_called_once();self.assertEqual(2,self.loader.call_count)
