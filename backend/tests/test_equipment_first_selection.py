"""Exercise equipment first-selection restoration across a completed two-page scan."""
from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import Mock
from PIL import Image
from core.inventory_detail_recovery import DetailResult, DetailCount, DetailRecoveryResult
from core.inventory_matcher_adapter import InventoryMatcherAdapter
from core.inventory_navigation import PreparedInventory
from core.scanner_session import ScannerError


class EquipmentReturnTests(unittest.TestCase):
    def scan(self, *, fading=False, offscreen=False, stale_identity=False, rewind_error=False):
        adapter = object.__new__(InventoryMatcherAdapter)
        state = dict(page=0, selected=1, identity='B')
        slots = [dict(cx=.62,cy=.4),dict(cx=.72,cy=.4)]
        def capture(*_):
            frame = Image.new('RGB', (1600,900))
            frame.info.update(state)
            return frame
        def select(*args):
            self.assertEqual(0, state['page'])
            state.update(selected=1, identity='wrong' if stale_identity else 'B')
            return capture()
        def rewind(*args, **kwargs):
            self.assertEqual(1, state['page'])
            self.assertEqual(0, kwargs['first'].info['page'])
            if rewind_error:
                raise ScannerError('inventory_prepare_unconfirmed','fixture')
            state.update(page=0, selected=None if offscreen else 0, identity='C' if offscreen else 'A')
        def prepare(*_):
            if not fading:
                state.update(selected=0, identity='A')
            return PreparedInventory('equipment','equipment',True,True)
        adapter.capture = Mock(wait_stable=capture)
        reader = SimpleNamespace(regions={'sources':{'equipment':{'grid_slots':slots}}},
            classify=lambda _: 'equipment', read=lambda frame,_: DetailResult(frame.info['identity'],.99,.4,DetailCount('1',.99)))
        selected_reads = []
        def selected(frame, source, regions):
            selected_reads.append(source)
            if fading and len(selected_reads)==1: return None
            return frame.info['selected']
        reader.selected = selected
        adapter.detail_recovery = Mock(recognizer=reader, select=select,
            same_grid=lambda a,b,*args:a.info['page']==b.info['page'])
        def offscreen_select(target,cancel,first,source,index,regions,previous):
            self.assertEqual('C',previous)
            self.assertIsNone(first.info['selected'])
            return select()
        adapter.detail_recovery.click_from_offscreen.side_effect=offscreen_select
        adapter.detail_recovery.read.return_value=DetailRecoveryResult(
            DetailResult('B',.99,.4,DetailCount('1',.99)))
        adapter.navigation=Mock(prepare=prepare,restore_first_page=rewind)
        adapter.navigation.page_slots.return_value=dict(enumerate(slots))
        adapter.navigation.row_centering.return_value=0
        adapter._gutter_phase=lambda *_:0
        adapter._prepare_scan=adapter._prepare_inventory_page
        adapter.slots=slots
        adapter.max_pages=2
        def visit(scan,page,cancel,progress):
            if page==0:
                # Use the real detail-page entry to recover the original when its border faded.
                reading=SimpleNamespace(identity='B',index=0,note='',status='ok')
                adapter._apply_detail(scan,reading,0,slots,DetailCount('1',.99),True,cancel)
                self.assertEqual(1,scan.original_item_slot)
            scan.entries.append(dict(item_id='B' if page==0 else 'C'))
            scan.read_until=page*5
        def advance(scan,cancel):
            if state['page']==0:
                state.update(page=1,selected=0,identity='C');scan.offset=.3
                scan.frame.close();scan.frame=capture()
                return True
            scan.coverage_complete=True
            return False
        adapter._read_page=visit
        adapter._advance_page=advance
        adapter._finalize=lambda scan:[{'entries':scan.entries,'evidence':scan.evidence}]
        result=adapter({},Event(),lambda *_:None)
        self.assertIsInstance(result,list,result)
        row,=result
        self.assertEqual(['B','C'],[item['item_id'] for item in row['entries']])
        return state,[e for e in row['evidence'] if e['field']=='inventory_restore']

    def test_full_equipment_returns_to_verified_original_card(self):
        state,evidence=self.scan()
        self.assertEqual((0,1,'B'),(state['page'],state['selected'],state['identity']))
        self.assertFalse(evidence)

    def test_faded_first_observation_recovered_from_detail_and_offscreen_return(self):
        state,evidence=self.scan(fading=True,offscreen=True)
        self.assertEqual((0,1,'B'),(state['page'],state['selected'],state['identity']))
        self.assertFalse(evidence)

    def test_wrong_final_identity_emits_one_note_and_keeps_rows(self):
        _,evidence=self.scan(stale_identity=True)
        self.assertEqual(['skipped'],[row['status'] for row in evidence])
        self.assertIn('inventory_restore_failed',evidence[0]['note'])

    def test_unverified_first_page_keeps_rows_without_further_input(self):
        state,evidence=self.scan(rewind_error=True)
        self.assertEqual(1,state['page'])
        self.assertEqual(1,len(evidence))
        self.assertIn('inventory_prepare_unconfirmed',evidence[0]['note'])
