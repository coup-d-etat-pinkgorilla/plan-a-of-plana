"""ISD2 synthetic native-port parity; no game, capture files, or user stores."""
from contextlib import nullcontext
from copy import deepcopy
from pathlib import Path
from threading import Barrier, Thread
import json
import unittest
from unittest.mock import patch

from jsonschema import Draft202012Validator, ValidationError
from core import inventory_selection_diagnostics as isd
from core.inventory_detail_recovery import InventoryDetailRecovery
from core.scan_context import ScanContext
from core.scanner_session import ScannerError
from core.windows_scanner_adapter import WindowsCaptureInputAdapter
from tests.test_scanner_input_diagnostics import User, Guard
from tests.test_inventory_preparation_ipd1 import FastCancel
from test_inventory_detail_f9 import GridUI, SLOTS3, ITEM
from test_student_panel_f2 import FastEvent
from test_inventory_selection_isd1 import ISD1ReportTests

ROOT=Path(__file__).resolve().parents[2]


class ISD2NativeTests(unittest.TestCase):
    def setUp(self):
        patcher=patch('core.windows_scanner_adapter.UserInputGuard',Guard)
        patcher.start();self.addCleanup(patcher.stop)

    def exercise(self, mode, enabled=True):
        user=User();adapter=WindowsCaptureInputAdapter(isolate_capture=False)
        self.addCleanup(adapter.close);adapter._libraries=lambda:(user,None)
        target=ScanContext.of({'target_id':'hwnd:1'}).replace(cancel=FastCancel())
        if mode in ('refused','posted_partial'):user.foreground=3
        if mode=='fallback':user.inserted=0
        if mode=='send_partial':user.inserted=1
        if mode=='no_cursor':user.SetCursorPos=lambda *_:False
        if mode=='busy':user.GetAsyncKeyState=lambda *_:0x8000
        if mode=='cancel':target.cancel.cancelled=True
        if mode=='geometry':user.hit=2
        if mode=='foreground_raises':
            def fail(*_):raise ScannerError('cancelled','PRIVATE')
            adapter._foreground=fail
        if mode=='posted_partial':
            original=user.PostMessageW
            user.PostMessageW=lambda h,m,w,l: original(h,m,w,l) and m!=adapter.WM_LBUTTONUP
        calls=[]
        # Record all synthetic API invocations, not only inserted inputs.
        for name in dir(user):
            method=getattr(user,name)
            if name[:1].isupper() and callable(method):
                def spy(*args,_name=name,_method=method):
                    calls.append(_name);return _method(*args)
                setattr(user,name,spy)
        error=None
        with isd.collecting_click(enabled) as native:
            try:adapter.click(target,.5,.5)
            except ScannerError as exc:error=exc.code
        return (calls,user.sent,user.posts,user.cursor,user.foreground_calls,error),native

    def test_native_calls_and_results_unchanged_for_all_paths(self):
        cases={
            'success':('acquired',['send_input']),
            'refused':('refused',['post_message']),
            'fallback':('acquired',['send_input','post_message']),
            'send_partial':('acquired',['send_input']),
            'posted_partial':('refused',['post_message']),
            'no_cursor':('acquired',['post_message']),
            'busy':('acquired',[]),
            'cancel':('not_attempted',[]),
            'geometry':('acquired',[]),
            'foreground_raises':(None,[]),
        }
        for mode,expected in cases.items():
            with self.subTest(mode=mode):
                plain,_=self.exercise(mode,False);traced,native=self.exercise(mode)
                self.assertEqual(plain,traced)
                self.assertEqual(expected,(native['foreground_result'],native['methods_attempted']))
                self.assertNotIn('PRIVATE',json.dumps(native))

    def test_recovery_click_and_cleanup_receipts_are_separate(self):
        for ignored in (False,True):
            with self.subTest(ignored=ignored):
                grid=GridUI(slots=SLOTS3,ignored=ignored)
                user=User();adapter=WindowsCaptureInputAdapter(isolate_capture=False)
                self.addCleanup(adapter.close);adapter._libraries=lambda:(user,None)
                original=grid.click
                def click(t,x,y):
                    adapter.click(t,x,y);original(t,x,y)
                grid.click=click
                trace=isd.InventorySelectionTrace('ooparts')
                target=ScanContext.of({'target_id':'hwnd:1'}).replace(inventory_selection=trace,cancel=FastEvent())
                recovery=InventoryDetailRecovery(grid,grid.reader())
                with patch('core.inventory_detail_recovery.Event',FastEvent):
                    with grid.wait_stable(target,target.cancel) as frame:recovery.begin_page(target,target.cancel,frame)
                    result=recovery.read(target,target.cancel,1,ITEM,None,False)
                    recovery.end_page(target)
                rows=[r for r in trace.snapshot()['events'] if r['phase']=='click' and r['outcome']=='returned']
                self.assertEqual(3 if ignored else 2,len(rows))
                self.assertTrue(all(r['native']==dict(foreground_result='acquired',methods_attempted=['send_input']) for r in rows))
                self.assertEqual(ignored,bool(result.failure))
                if not ignored:self.assertEqual([False,True],[r['cleanup'] for r in rows])

    def test_error_receipt_is_exported_without_changing_error(self):
        grid=GridUI(slots=SLOTS3);trace=isd.InventorySelectionTrace('ooparts')
        target=ScanContext.of({}).replace(inventory_selection=trace)
        def fail(*_):
            isd.native_foreground(False);isd.native_method('post_message')
            raise ScannerError('input_partial','PRIVATE',details={'performed':True})
        grid.click=fail;recovery=InventoryDetailRecovery(grid,grid.reader())
        with grid.wait_stable(target,FastEvent()) as frame:recovery.begin_page(target,FastEvent(),frame)
        with self.assertRaises(ScannerError) as caught:recovery.read(target,FastEvent(),1,ITEM,None,False)
        self.assertEqual('input_partial',caught.exception.code)
        row=next(r for r in trace.snapshot()['events'] if r['phase']=='click' and r['outcome']=='input_partial')
        self.assertTrue(row['performed']);self.assertEqual('refused',row['native']['foreground_result'])
        recovery.close()


class ISD2ContractTests(unittest.TestCase):
    def test_old_and_new_fixtures_validate(self):
        schema=json.loads((ROOT/'contracts/inventory-selection-diagnostic-v1.schema.json').read_bytes())
        validator=Draft202012Validator(schema)
        for name in ('inventory-selection-diagnostic-v1.json','inventory-selection-diagnostic-isd2.json'):
            fixture=json.loads((ROOT/'contracts/fixtures'/name).read_bytes())
            validator.validate(fixture);self.assertEqual(fixture,isd.validate(fixture))
        self.assertTrue(any('native' in r for r in fixture['events']))

    def test_closed_native_values_phase_and_old_absence(self):
        trace=isd.InventorySelectionTrace('ooparts')
        trace.record('click','returned',native=dict(foreground_result='acquired',methods_attempted=['send_input']))
        baseline=trace.snapshot()
        schema=Draft202012Validator(json.loads((ROOT/'contracts/inventory-selection-diagnostic-v1.schema.json').read_bytes()))
        changes=[lambda r:r['native'].update(path='PRIVATE'),lambda r:r['native'].update(foreground_result=True),
                 lambda r:r['native'].update(methods_attempted=['post_message','send_input']),
                 lambda r:r['native'].update(methods_attempted=['send_input','send_input']),
                 lambda r:r.update(phase='observe'),lambda r:r.update(outcome='started')]
        for change in changes:
            value=deepcopy(baseline);change(value['events'][0])
            with self.assertRaises(ValueError):isd.validate(value)
            with self.assertRaises(ValidationError):schema.validate(value)
        baseline['events'][0].pop('native');isd.validate(baseline);schema.validate(baseline)

    def test_context_is_reset_nested_disabled_and_thread_isolated(self):
        with isd.collecting_click() as outer:
            isd.native_foreground(True)
            with isd.collecting_click(False):isd.native_foreground(False);isd.native_method('post_message')
            with self.assertRaises(ValueError),isd.collecting_click() as inner:
                isd.native_foreground(False);raise ValueError('fixture')
            isd.native_method('send_input')
        isd.native_foreground(False);isd.native_method('post_message')
        self.assertEqual(dict(foreground_result='acquired',methods_attempted=['send_input']),outer)
        self.assertEqual('refused',inner['foreground_result'])
        barrier=Barrier(2);rows=[]
        def worker(value):
            with isd.collecting_click() as row:
                isd.native_foreground(value);barrier.wait(timeout=2);rows.append(deepcopy(row))
        threads=[Thread(target=worker,args=(value,)) for value in (True,False)]
        for t in threads:t.start()
        for t in threads:t.join(3);self.assertFalse(t.is_alive())
        self.assertEqual({'acquired','refused'},{r['foreground_result'] for r in rows})

    def test_max_native_rows_still_obey_size_and_snapshot_detachment(self):
        trace=isd.InventorySelectionTrace('ooparts');native=dict(foreground_result='acquired',methods_attempted=['send_input','post_message'])
        for _ in range(1000):trace.record('click','returned',native=native)
        native['methods_attempted'].clear();value=trace.snapshot()
        self.assertEqual(128,len(value['events']));self.assertLessEqual(len(isd.encoded(value)),isd.MAX_BYTES)
        self.assertEqual(872,value['dropped_events']);self.assertEqual(2,len(value['events'][0]['native']['methods_attempted']))

    def test_native_stays_inside_zip_and_replays(self):
        service=ISD1ReportTests.service(self)
        started=service.start('inventory','fake',inventory_scan_profile='ooparts')
        ref=(started['session_id'],started['generation']);service.wait(ref[0])
        trace=service._session(*ref).inventory_selection
        trace.record('click','returned',native=dict(foreground_result='refused',methods_attempted=['post_message']))
        outer,data,_=ISD1ReportTests.export(self,service,ref)
        self.assertEqual('refused',data['inventory_selection']['events'][-1]['native']['foreground_result'])
        self.assertNotIn('native',json.dumps(service.snapshot(*ref,include_diagnostics=True)))
        service._session(*ref).inventory_selection=None
        old,_,_=ISD1ReportTests.export(self,service,ref)
        self.assertEqual({k:v for k,v in outer.items() if k not in {'zip_base64','sha256','bytes'}},
                         {k:v for k,v in old.items() if k not in {'zip_base64','sha256','bytes'}})
