"""Synthetic ports only: no user captures, native input, or saved user state."""
import base64
from copy import deepcopy
from io import BytesIO
import json
import hashlib
from pathlib import Path
from threading import Event, RLock, Thread
import unittest
from unittest.mock import patch
import zipfile

from jsonschema import Draft202012Validator
from core.inventory_detail_recovery import InventoryDetailRecovery
from core.inventory_selection_diagnostics import InventorySelectionTrace, validate, encoded, MAX_BYTES, MAX_EVENTS
from core.scan_context import ScanContext
from core.scan_report import export_session, replay_zip
from core.scanner_pause_control import ScannerPauseControl
from core.scanner_session import ScannerError, ScannerSessionService
from test_inventory_detail_f9 import GridUI, SLOTS3, ITEM
from test_student_panel_f2 import FastEvent
from test_scan_report_x5 import CONTEXT

ROOT=Path(__file__).resolve().parents[2]


class ISD1ContractTests(unittest.TestCase):
    def test_page_ordinals_belong_to_session_not_reused_recovery(self):
        ui=GridUI();recovery=InventoryDetailRecovery(ui,ui.reader())
        first=InventorySelectionTrace('ooparts');second=InventorySelectionTrace('tech_notes')
        for trace in (first,first,second):
            target=ScanContext.of({}).replace(inventory_selection=trace)
            with ui.wait_stable(target,FastEvent()) as frame:
                recovery.begin_page(target,FastEvent(),frame)
            recovery.end_page(target,keep_selection=True)
        self.assertEqual([1,2],[r['page'] for r in first.snapshot()['events'] if r['outcome']=='ready'])
        self.assertEqual([1],[r['page'] for r in second.snapshot()['events'] if r['outcome']=='ready'])

    def test_synthetic_fixture_schema_and_semantics(self):
        schema=json.loads((ROOT/'contracts/inventory-selection-diagnostic-v1.schema.json').read_bytes())
        fixture=json.loads((ROOT/'contracts/fixtures/inventory-selection-diagnostic-v1.json').read_bytes())
        Draft202012Validator.check_schema(schema)
        self.assertEqual('https://ba-planner.local/contracts/inventory-selection-diagnostic-v1.schema.json',schema['$id'])
        Draft202012Validator(schema).validate(fixture)
        self.assertEqual(fixture,validate(fixture))

    def test_bounded_ring_keeps_failure_and_restore_tail(self):
        trace=InventorySelectionTrace('ooparts')
        for i in range(1000):trace.record('read','started',page=1,slot=i%24)
        trace.record('failure','inventory_detail_unconfirmed',page=1,expected=1,observed=0)
        trace.record('restore','restored',page=1,expected=0,observed=0,cleanup=True)
        data=trace.snapshot()
        self.assertEqual(MAX_EVENTS,len(data['events']))
        self.assertEqual(1002-MAX_EVENTS,data['dropped_events'])
        self.assertTrue(data['truncated'])
        self.assertLessEqual(len(encoded(data)),MAX_BYTES)
        self.assertEqual(['failure','restore'],[e['phase'] for e in data['events'][-2:]])
        data['events'].clear()
        self.assertEqual(MAX_EVENTS,len(trace.snapshot()['events']))

    def test_closed_fields_enums_numbers_and_sequences(self):
        trace=InventorySelectionTrace('ooparts');trace.record('click','returned')
        baseline=trace.snapshot()
        mutations=[lambda v:v.update(path='SECRET'),lambda v:v.update(profile='SECRET'),
                   lambda v:v.update(version=True),lambda v:v.update(total_events=3),
                   lambda v:v.update(truncated=True),lambda v:v['events'][0].update(title='SECRET'),
                   lambda v:v['events'][0].update(outcome='SECRET'),lambda v:v['events'][0].update(page=True),
                   lambda v:v['events'][0].update(observed=256),lambda v:v['events'][0].update(click_attempt=4),
                   lambda v:v['events'][0].update(sequence=0),lambda v:v['events'][0].update(performed=1)]
        for mutate in mutations:
            value=deepcopy(baseline);mutate(value)
            with self.subTest(value=value),self.assertRaises(ValueError):validate(value)

    def test_invalid_observations_discarded_without_storing_free_text(self):
        trace=InventorySelectionTrace('SECRET_PROFILE')
        trace.record('click','SECRET_ERROR')
        trace.record('observe','mismatch',observed=True)
        value=trace.snapshot()
        self.assertEqual('unknown',value['profile']);self.assertEqual(2,value['dropped_events'])
        self.assertNotIn(b'SECRET',encoded(value))


class ISD1RecoveryTests(unittest.TestCase):
    def exercise(self,mode,enabled):
        ui=GridUI(slots=SLOTS3,ignored=mode=='ignored',changed=mode=='changed')
        trace=InventorySelectionTrace('ooparts') if enabled else None
        target=ScanContext.of({}).replace(inventory_selection=trace)
        reader=ui.reader();calls=[];click=ui.click;capture=ui.wait_stable;selected=reader.selected
        cancel=FastEvent()
        def observed(frame,source,slots=None):
            result=selected(frame,source,slots)
            if mode=='none' and ui.clicks and not target.cleanup:result=None
            calls.append(('selected',result));return result
        reader.selected=observed
        state={'capture_failures':0}
        def wait(t,c,*a,**kw):
            calls.append(('capture',bool(t.get('_scanner_cleanup'))))
            if mode=='capture_error' and ui.clicks and state['capture_failures']<2:
                state['capture_failures']+=1;raise ScannerError('capture_timeout','SECRET')
            return capture(t,c,*a,**kw)
        def perform(t,x,y):
            calls.append(('click',x,y,bool(t.get('_scanner_cleanup'))))
            click(t,x,y)
            if mode=='other' and not t.get('_scanner_cleanup'):ui.selected=2
            if mode=='busy' and not t.get('_scanner_cleanup'):
                raise ScannerError('input_busy','SECRET',details={'performed':True})
            if mode=='cancel':cancel.set()
            if mode=='input_failed':raise ScannerError('input_failed','SECRET')
        ui.wait_stable=wait;ui.click=perform
        recovery=InventoryDetailRecovery(ui,reader)
        with patch('core.inventory_detail_recovery.Event',FastEvent):
            outcome=None
            try:
                with ui.wait_stable(target,cancel) as frame:recovery.begin_page(target,cancel,frame)
                try:
                    result=recovery.read(target,cancel,1,ITEM,None,False)
                    outcome=(result.failure.code if result.failure else None,result.stop,result.restored)
                finally:recovery.end_page(target,keep_selection=mode=='keep')
            except ScannerError as exc:outcome=exc.code
            finally:recovery.close()
        return calls,outcome,trace.snapshot() if trace else None

    def test_instrumentation_preserves_port_calls_results_and_retry_budget(self):
        for mode in ('success','ignored','changed','other','none','capture_error','busy','cancel','input_failed','keep'):
            with self.subTest(mode=mode):
                baseline=self.exercise(mode,False);traced=self.exercise(mode,True)
                self.assertEqual(baseline[:2],traced[:2])
                self.assertTrue(traced[2]['events'])
                self.assertNotIn(b'SECRET',encoded(traced[2]))
        calls,result,data=self.exercise('ignored',True)
        self.assertEqual(3,sum(row[0]=='click' for row in calls))
        self.assertEqual('inventory_detail_unconfirmed',result[0])
        attempts=[e for e in data['events'] if e['phase']=='observe' and not e['cleanup']]
        self.assertEqual(9,len(attempts))
        self.assertEqual({1,2,3},{e['click_attempt'] for e in attempts})
        self.assertEqual({0},{e['observed'] for e in attempts})
        self.assertEqual('restored',data['events'][-1]['outcome'])

    def test_control_order_and_wire_unchanged(self):
        def run(enabled):
            trace=InventorySelectionTrace('ooparts') if enabled else None
            reached=Event();events=[];cancel=Event()
            def emit(kind,payload):
                events.append((kind,payload))
                if kind=='paused':reached.set()
            control=ScannerPauseControl(RLock(),cancel,emit,selection_trace=trace)
            receipt=control.pause();again=control.pause()
            thread=Thread(target=control.checkpoint)
            thread.start()
            try:
                self.assertTrue(reached.wait(2))
                resumed=control.resume(True)
            finally:cancel.set();control.wake();thread.join(2)
            self.assertFalse(thread.is_alive())
            return (receipt,again,resumed,events),trace.snapshot() if trace else None
        plain,_=run(False);traced,data=run(True)
        self.assertEqual(plain,traced)
        self.assertEqual(['pause_requested','paused','resumed'],[r['outcome'] for r in data['events']])


class ISD1ReportTests(unittest.TestCase):
    def service(self):
        def matcher(target,*args):
            target.inventory_selection.record('page','ready',page=1,observed=0)
            return []
        service=ScannerSessionService(target_provider=lambda:[{'target_id':'fake','status':'ready','title':'SECRET'}],
            student_matcher=lambda *_:[],inventory_matcher=matcher,asset_status=lambda:{'ready':True},repository=None)
        self.addCleanup(service.close)
        return service

    def export(self,service,ref):
        response=export_session(service,*ref,[],False,'',CONTEXT)
        raw=base64.b64decode(response['zip_base64'])
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            self.assertEqual(4,len(archive.namelist()))
            self.assertTrue(all(n.endswith('.json') for n in archive.namelist()))
            data=json.loads(archive.read('diagnostic.json'))
        self.assertTrue(replay_zip(raw)['same'])
        return response,data,raw

    def test_zip_only_and_queue_session_isolation_and_old_zip(self):
        service=self.service();refs=[]
        for profile in ('ooparts','tech_notes'):
            started=service.start('inventory','fake',inventory_scan_profile=profile)
            ref=(started['session_id'],started['generation']);refs.append(ref);service.wait(ref[0])
        first=service._session(*refs[0]);second=service._session(*refs[1])
        self.assertIsNot(first.inventory_selection,second.inventory_selection)
        snapshot=service.snapshot(*refs[0],include_diagnostics=True)
        response,data,raw=self.export(service,refs[0])
        self.assertEqual('ooparts',data['inventory_selection']['profile'])
        self.assertEqual(1,data['inventory_selection']['total_events'])
        self.assertEqual('tech_notes',self.export(service,refs[1])[1]['inventory_selection']['profile'])
        first.inventory_selection=None
        old,old_data,_=self.export(service,refs[0])
        self.assertNotIn('inventory_selection',old_data)
        self.assertEqual({k:v for k,v in response.items() if k not in {'zip_base64','sha256','bytes'}},
                         {k:v for k,v in old.items() if k not in {'zip_base64','sha256','bytes'}})
        data.pop('inventory_selection');self.assertEqual(old_data,data)
        self.assertEqual(snapshot,service.snapshot(*refs[0],include_diagnostics=True))
        self.assertNotIn('inventory_selection',json.dumps(snapshot))

    def test_student_zip_has_no_inventory_key(self):
        service=self.service();started=service.start('student','fake')
        ref=(started['session_id'],started['generation']);service.wait(ref[0])
        self.assertNotIn('inventory_selection',self.export(service,ref)[1])

    def test_replay_rejects_unknown_key_even_with_valid_zip_hashes(self):
        service=self.service();started=service.start('inventory','fake',inventory_scan_profile='ooparts')
        ref=(started['session_id'],started['generation']);service.wait(ref[0])
        _,diagnostic,raw=self.export(service,ref)
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            files={name:archive.read(name) for name in archive.namelist()}
        diagnostic['inventory_selection']['nickname']='SECRET'
        files['diagnostic.json']=encoded(diagnostic)
        scenarios=json.loads(files['scenarios.json'])
        scenarios['scenarios'][0]['diagnostic_sha256']=hashlib.sha256(files['diagnostic.json']).hexdigest()
        files['scenarios.json']=encoded(scenarios)
        manifest=json.loads(files['manifest.json'])
        for name in ('diagnostic.json','scenarios.json'):
            manifest['files'][name]={'bytes':len(files[name]),'sha256':hashlib.sha256(files[name]).hexdigest()}
        files['manifest.json']=encoded(manifest)
        out=BytesIO()
        with zipfile.ZipFile(out,'w') as archive:
            for name,value in files.items():archive.writestr(name,value)
        with self.assertRaises(ScannerError) as caught:replay_zip(out.getvalue())
        self.assertEqual('invalid_report',caught.exception.code)
