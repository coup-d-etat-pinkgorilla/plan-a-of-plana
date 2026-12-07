from threading import Event
from types import SimpleNamespace as NS
from unittest.mock import patch
import unittest
from PIL import Image
from test_inventory_clean_capture import Port,SLOTS
from core.inventory_long_image_adapter import LongImageInventoryMatcherAdapter
from core.inventory_matcher_adapter import InventoryMatcherAdapter
from core.inventory_clean_capture import CleanInventoryLongImage
from core.scanner_session import ScannerError

class CleanAdapterTests(unittest.TestCase):
    def test_single_item_returns_to_existing_path_without_collection_or_input(self):
        from test_inventory_long_image_lsi1 import AdapterTests
        helper=AdapterTests();self.addCleanup(helper.doCleanups)
        a,s=helper.setup_adapter();a.detail_recovery=object()
        def unavailable(*_):
            raise ScannerError('inventory_selection_unknown','two occupied slots required',
                               details={'clean_capture_unavailable':True})
        a._capture_clean=unavailable
        with patch.object(InventoryMatcherAdapter,'_prepare_scan'):
            a._prepare_scan(s,Event())
        self.assertFalse(a.last_long_image_metrics['enabled'])
        self.assertEqual('selection_clean_requires_two_items',a.last_long_image_metrics['fallback_reason'])
        self.assertEqual([],helper.events)
        self.assertEqual(-1,s.read_until)

    def test_live_fallback_reads_fresh_clean_crops_and_releases_on_failure(self):
        a=object.__new__(LongImageInventoryMatcherAdapter);port=Port()
        a.detail_recovery=port;a._long_offline_result=None
        a.last_long_image_metrics={'enabled':True};a._visible_slots=lambda *_:SLOTS
        s=NS(frame=port.frame(),target={},source_kind='equipment')
        def read(_a,scan,*_):
            for i in SLOTS:
                with a._slot_crop(scan,i,SLOTS[i]) as im:
                    self.assertEqual({(20+i*30,40,70)},set(im.getdata()))
            raise RuntimeError('stop after reading')
        with patch('core.inventory_clean_capture.image_has_visible_content',return_value=True):
            # Existing occupancy default is evaluated at definition; real synthetic
            # cards have sufficient contrast except solid interiors, so override at port wrapper.
            from core.inventory_clean_capture import capture_clean_page
            def capture(scan,cancel,visible):
                clean=capture_clean_page(port,{},cancel,scan.frame,'equipment',visible,occupied=lambda _:True)
                scan.frame.close();scan.frame=clean.frame.copy();return clean
            a._capture_clean=capture
            with patch.object(InventoryMatcherAdapter,'_read_page',read),self.assertRaises(RuntimeError):
                a._read_page(s,0,Event(),lambda *_:None)
        self.assertIsNone(a._clean_crops);self.assertEqual(0,port.current);s.frame.close()

    def test_offline_crops_do_not_overwrite_overlap_or_use_live_coordinates(self):
        a=object.__new__(LongImageInventoryMatcherAdapter)
        visible={i:dict(x1=i*.15,x2=i*.15+.3,y1=0,y2=1) for i in range(5)}
        with Image.new('RGB',(100,20)) as frame:
            crops={i:Image.new('RGB',(30,20),(i*40,20,30)) for i in range(5)}
            bank=CleanInventoryLongImage();bank.add(frame,visible,page=0,crops=crops)
            a._offline_image=bank
            for i in visible:
                with a._slot_crop(NS(frame=frame),i,visible[i]) as got:
                    self.assertEqual(crops[i].tobytes(),got.tobytes())
            bank.close()
            for im in crops.values():im.close()
