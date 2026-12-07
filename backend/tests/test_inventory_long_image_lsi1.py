from copy import deepcopy
from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import patch, Mock
import random

from PIL import Image, ImageDraw

from core.inventory_long_image import InventoryLongImage, LongImageError, ExactQuantityCache
from core.inventory_navigation import PreparedInventory
from core.inventory_long_image_adapter import LongImageInventoryMatcherAdapter
from core.scanner_matchers import InventoryMatcherAdapter, _InventoryScan, ratio_crop, Match, CountMatch
from core.inventory_tile_bank import TileBank
from core.inventory_catalog import CATALOG
from core.scanner_session import ScannerError
from core.scan_context import ScanContext


def slots(start=0, rows=2):
    return {start+r*5+c: dict(x1=c/5, x2=(c+1)/5, y1=r/rows, y2=(r+1)/rows)
            for r in range(rows) for c in range(5)}


class LongImageTests(unittest.TestCase):
    def test_stitch_preserves_every_first_crop_including_overlap(self):
        with Image.new('RGB', (100, 40), 'red') as a, Image.new('RGB', (100, 40), 'blue') as b:
            long = InventoryLongImage()
            self.addCleanup(long.close)
            long.add(a, slots(), page=0)
            long.add(b, slots(5), page=1)
            self.assertEqual(long.seal().size, (100, 60))
            for index in range(15):
                frame = a if index < 10 else b
                region = slots()[index] if index < 10 else slots(5)[index]
                with long.crop(index) as actual, ratio_crop(frame, region) as expected:
                    self.assertEqual((actual.size, actual.tobytes()), (expected.size, expected.tobytes()))
            self.assertEqual(long.origins[5][0], 0)
            self.assertEqual(long.origins[10][0], 1)

    def test_gap_partial_outside_and_limit_are_rejected(self):
        with Image.new('RGB', (100, 40)) as frame:
            for mapping, limit in [(slots(5), 10000), ({0:slots()[0]}, 10000),
                                   (slots(), 3999), ({**slots(), 0:{**slots()[0], 'x1':-1}}, 10000)]:
                with self.subTest(mapping=mapping, limit=limit):
                    long = InventoryLongImage(max_pixels=limit)
                    try:
                        with self.assertRaises(LongImageError):long.add(frame, mapping, page=0)
                    finally:long.close()

    def test_empty_and_sealed_append_are_rejected(self):
        long = InventoryLongImage(); self.addCleanup(long.close)
        with self.assertRaises(LongImageError):long.seal()
        with Image.new('RGB', (100, 40)) as frame:
            long.add(frame, slots(), page=0);long.seal()
            with self.assertRaises(LongImageError):long.add(frame, slots(10), page=1)

    def test_exact_cache_preserves_k_and_does_not_share_mutable_result(self):
        calls=[]; metrics=dict(long_reads=0, exact_reuse=0, fresh_reads=0)
        result=dict(text='x27K', flags=['review'], hypothetical_guard_pass=False)
        def reader(crop, size):calls.append(crop.tobytes());return deepcopy(result)
        cache=ExactQuantityCache(reader, metrics)
        with Image.new('RGB', (117,95), 'red') as crop:
            cache.prime(crop,(1280,720))
            got=cache(crop,(1280,720));self.assertEqual(got,result)
            got['flags'].append('mutated')
            self.assertEqual(cache(crop,(1280,720)),result)
            crop.putpixel((2,2),(1,2,3));cache(crop,(1280,720))
            cache(crop,(1920,1080))
        self.assertEqual(len(calls),3)
        self.assertEqual(metrics,dict(long_reads=1,exact_reuse=2,fresh_reads=2))
        cache.clear();self.assertEqual(cache.values,{})

    def test_none_is_not_replaced_with_a_number(self):
        cache=ExactQuantityCache(lambda *_:None, dict(long_reads=0,exact_reuse=0,fresh_reads=0))
        with Image.new('RGB',(117,95)) as crop:
            cache.prime(crop,(1280,720));self.assertIsNone(cache(crop,(1280,720)))


class AdapterTests(unittest.TestCase):
    def setup_adapter(self, *, profile='equipment', size=(1280,720)):
        frame=Image.new('RGB',size,'red');self.addCleanup(frame.close)
        draw=ImageDraw.Draw(frame)
        for y in range(0,size[1],8):draw.rectangle((0,y,size[0],y+3),fill='white')
        scan=_InventoryScan(frame=frame,source_size=size,target=ScanContext.of({}),slots=[],
            source_kind='equipment', prepared=PreparedInventory('equipment',profile,True,True),first_page=frame.copy())
        self.addCleanup(lambda:scan.frame.close());self.addCleanup(scan.first_page.close)
        adapter=object.__new__(LongImageInventoryMatcherAdapter)
        adapter.count_detail_shadow=False;adapter.max_pages=2
        self.events=[]
        adapter.quantity_reader=lambda *_:self.events.append('read') or dict(text='x27K')
        adapter.capture=SimpleNamespace(wait_stable=lambda *_:scan.first_page.copy())
        adapter.navigation=SimpleNamespace(restore_first_page=lambda *_a,**_k:self.events.append('restore'),
                                           measure_shift=lambda *_:(0,0))
        adapter._visible_slots=lambda *_:slots()
        adapter._gutter_phase=lambda *_:0
        adapter._long_progress=lambda *_:self.events.append('progress')
        adapter._long_offline_result=None;adapter._long_offline_visible=None
        adapter.last_long_image_metrics=dict(enabled=False,pages=0,slots=0,long_reads=0,exact_reuse=0,fresh_reads=0)
        adapter._long_cache=ExactQuantityCache(adapter.quantity_reader,adapter.last_long_image_metrics)
        return adapter,scan

    @staticmethod
    def finish(_adapter, scan, _cancel):
        scan.coverage_complete=True
        return False

    def test_collect_restore_read_then_legacy_identity_pass(self):
        adapter,scan=self.setup_adapter()
        with patch.object(InventoryMatcherAdapter,'_prepare_scan'), patch.object(InventoryMatcherAdapter,'_advance_page',self.finish):
            adapter._prepare_scan(scan,Event())
        self.assertLess(self.events.index('restore'),self.events.index('read'))
        self.assertEqual(scan.read_until,-1)
        self.assertFalse(scan.coverage_complete)
        self.assertEqual(scan.entries,[])
        self.assertTrue(adapter.last_long_image_metrics['collected'])
        self.assertTrue(adapter.last_long_image_metrics['restored'])
        self.assertIs(adapter.quantity_reader,adapter._long_cache)

    def test_cancel_does_not_restore_or_read(self):
        adapter,scan=self.setup_adapter();cancel=Event();cancel.set()
        with patch.object(InventoryMatcherAdapter,'_prepare_scan'):
            with self.assertRaises(ScannerError) as caught:adapter._prepare_scan(scan,cancel)
        self.assertEqual(caught.exception.code,'cancelled');self.assertEqual(self.events,[])

    def test_unverified_end_never_primes_reader(self):
        adapter,scan=self.setup_adapter()
        with patch.object(InventoryMatcherAdapter,'_prepare_scan'), patch.object(InventoryMatcherAdapter,'_advance_page',return_value=True):
            with self.assertRaises(ScannerError):adapter._prepare_scan(scan,Event())
        self.assertNotIn('read',self.events);self.assertNotIn('restore',self.events)

    def test_restore_failure_never_primes_reader(self):
        adapter,scan=self.setup_adapter()
        def fail(*a,**k):raise ScannerError('inventory_prepare_unconfirmed','restore failed')
        adapter.navigation.restore_first_page=fail
        with patch.object(InventoryMatcherAdapter,'_prepare_scan'), patch.object(InventoryMatcherAdapter,'_advance_page',self.finish):
            with self.assertRaises(ScannerError):adapter._prepare_scan(scan,Event())
        self.assertNotIn('read',self.events)

    def test_changed_screen_during_ocr_never_enters_detail_pass(self):
        adapter,scan=self.setup_adapter();original=adapter.quantity_reader
        adapter.navigation.measure_shift=lambda *_:(0.3,21)
        with patch.object(InventoryMatcherAdapter,'_prepare_scan'), patch.object(InventoryMatcherAdapter,'_advance_page',self.finish):
            with self.assertRaises(ScannerError):adapter._prepare_scan(scan,Event())
        self.assertEqual(scan.entries,[])

    def test_unsupported_profile_size_and_shadow_remain_legacy(self):
        for profile,size,shadow in [('tech_notes',(1280,720),False),('equipment',(2560,1440),False),('equipment',(1280,720),True)]:
            adapter,scan=self.setup_adapter(profile=profile,size=size);adapter.count_detail_shadow=shadow
            with patch.object(InventoryMatcherAdapter,'_prepare_scan'):
                adapter._prepare_scan(scan,Event())
            self.assertFalse(adapter.last_long_image_metrics['enabled']);self.assertEqual(self.events,[])

    def test_call_restores_original_reader_on_failure(self):
        adapter,scan=self.setup_adapter();original=adapter.quantity_reader
        def fail(instance,*_):
            instance.quantity_reader=instance._long_cache
            raise RuntimeError('synthetic failure')
        with patch.object(InventoryMatcherAdapter,'__call__',fail):
            with self.assertRaises(RuntimeError):adapter({},Event(),lambda *_:None)
        self.assertIs(adapter.quantity_reader,original);self.assertIsNone(adapter._long_cache)

    def banked_case(self):
        adapter,scan=self.setup_adapter()
        # Synthetic random pixels, never game captures or learned user labels.
        with Image.frombytes('RGB',scan.source_size,random.Random(913).randbytes(1280*720*3)) as noise:
            scan.frame.paste(noise)
        rows=sorted((r for r in CATALOG if r.profile_id=='equipment'),key=lambda r:r.order_index)[:10]
        scan.allowed_ids={r.item_id for r in rows};scan.order={r.item_id:r.order_index for r in rows}
        scan.bank=TileBank()
        for index,row in enumerate(rows):
            with ratio_crop(scan.frame,slots()[index]) as crop:scan.bank.add(row.item_id,crop)
        adapter.matcher=SimpleNamespace(match=lambda *_a,**_k:Match('untrusted',.1,0))
        adapter.count_matcher=SimpleNamespace(match=lambda *_:CountMatch(None,0,0))
        adapter.threshold=.8;adapter.margin=.05
        adapter.detail_recovery=Mock()
        for name in ('begin_page','read','end_page'):
            getattr(adapter.detail_recovery,name).side_effect=AssertionError('offline input forbidden')
        adapter.navigation.verify_profile_order=lambda _p,ids:all(scan.order[a]<scan.order[b] for a,b in zip(ids,ids[1:]))
        long=InventoryLongImage();long.add(scan.frame,slots(),page=0);long.seal();self.addCleanup(long.close)
        return adapter,scan,long,rows

    def close_candidates(self,candidates):
        for candidate in candidates:
            for crop in candidate['_answer_specimen']['slot_crops'].values():crop.close()

    def test_fully_banked_offline_matches_legacy_payload_without_detail_input(self):
        adapter,scan,long,rows=self.banked_case()
        result=adapter._try_offline(scan,long,[(0,slots())],Event())
        self.addCleanup(self.close_candidates,result)
        self.assertEqual(len(result[0]['payload']['entries']),10)
        self.assertTrue(all(e['quantity'] is None and e['quantity_kind']=='abbreviated' for e in result[0]['payload']['entries']))
        adapter.detail_recovery.assert_not_called()
        for name in ('begin_page','read','end_page'):getattr(adapter.detail_recovery,name).assert_not_called()
        scan.coverage_complete=True
        InventoryMatcherAdapter._read_page(adapter,scan,0,Event(),lambda *_:None)
        legacy=InventoryMatcherAdapter._finalize(adapter,scan);self.addCleanup(self.close_candidates,legacy)
        self.assertEqual(result[0]['payload'],legacy[0]['payload'])
        self.assertEqual(result[0]['evidence'],legacy[0]['evidence'])
        for crop in scan.seen_crops.values():crop.close()

    def test_missing_banked_identity_discards_tentative_results_without_input(self):
        adapter,scan,long,rows=self.banked_case()
        del scan.bank.entries[rows[-1].item_id]
        before=set(scan.bank.entries)
        result=adapter._try_offline(scan,long,[(0,slots())],Event())
        self.assertIsNone(result);self.assertEqual(scan.entries,[])
        self.assertEqual(set(scan.bank.entries),before)
        self.assertIsNone(adapter._long_offline_visible)
        for name in ('begin_page','read','end_page'):getattr(adapter.detail_recovery,name).assert_not_called()

    def test_collected_equipment_hole_reaches_review_with_k_and_no_zero_fill(self):
        from core.inventory_navigation import PreparedInventory
        adapter,scan,long,rows=self.banked_case()
        scan.prepared=PreparedInventory('equipment','equipment',True,True)
        del scan.bank.entries[rows[4].item_id]
        adapter._collected_quantity_text={i:'x27K' for i in range(10)}
        adapter.last_long_image_metrics['restored']=True
        result=adapter._try_offline(scan,long,[(0,slots())],Event())
        self.assertIsNotNone(result)
        self.addCleanup(self.close_candidates,result)
        candidate=result[0]
        unknown=candidate['_answer_specimen']['unresolved_slots'][4]
        self.assertEqual([rows[4].item_id],unknown['order_choices'])
        self.assertTrue(unknown['detail_available'])
        self.assertEqual('abbreviated',unknown['quantity_review']['quantity_kind'])
        self.assertEqual(9,len(candidate['payload']['entries']))
        self.assertTrue(candidate['review_required'])
        adapter.detail_recovery.read.assert_not_called()

    def test_completed_offline_pass_skips_live_read_and_scroll(self):
        adapter,scan=self.setup_adapter();adapter._long_offline_result=[]
        with patch.object(InventoryMatcherAdapter,'_read_page') as read, patch.object(InventoryMatcherAdapter,'_advance_page') as move:
            adapter._read_page(scan,0,Event(),lambda *_:None)
            self.assertFalse(adapter._advance_page(scan,Event()))
        read.assert_not_called();move.assert_not_called()

    def test_offline_cancel_releases_tentative_specimens(self):
        adapter,scan,long,rows=self.banked_case();cancel=Event();states=[]
        original=InventoryMatcherAdapter._read_page
        def observed(instance,state,*args):
            states.append(state)
            return original(instance,state,*args)
        adapter._long_progress=lambda *_:cancel.set()
        with patch.object(InventoryMatcherAdapter,'_read_page',observed):
            with self.assertRaises(ScannerError):
                adapter._try_offline(scan,long,[(0,slots()),(0,slots())],cancel)
        self.assertTrue(states[0].slot_crops)
        for crop in states[0].slot_crops.values():
            with self.assertRaises(ValueError):crop.tobytes()
        self.assertIsNone(adapter._long_offline_visible)
        self.assertEqual(scan.entries,[])


if __name__=='__main__':unittest.main()
