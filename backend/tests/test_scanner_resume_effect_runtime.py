"""SF1R synthetic boundary tests; native calls remain fake."""
from copy import deepcopy
from threading import Event, RLock, Thread
import unittest
from core.scanner_pause_control import ScannerPauseControl
from core.scanner_session import ScannerSessionService
from core.scanner_protocol_v1 import ScannerProtocolV1
from test_scanner_session import FakeRepository
from test_scanner_pause_fb10a import DeferredExecutor
import test_scanner_direct_error_pause as direct
import test_cooperative_router as router

class ResumeEffectRuntimeTests(unittest.TestCase):
    def test_checkpoint_effect_is_stable_and_clears_after_resume(self):
        for effect in ('continue','reapprove','terminal','unknown'):
            with self.subTest(effect=effect):
                cancel=Event();paused=Event();events=[]
                def emit(k,p):
                    events.append((k,p))
                    if k=='paused':paused.set()
                control=ScannerPauseControl(RLock(),cancel,emit,cooperative=True,resume_effect_version=1)
                self.assertEqual('unknown',control.pause()['resume_effect'])
                t=Thread(target=lambda:control.checkpoint(resume_effect=effect));t.start()
                try:
                    self.assertTrue(paused.wait(2));self.assertEqual(effect,events[0][1]['resume_effect'])
                    self.assertEqual(effect,control.resume(False)['resume_effect'])
                    self.assertEqual(effect,control.pause()['resume_effect'])
                    self.assertNotIn('resume_effect',control.resume(True))
                    t.join(2);self.assertFalse(t.is_alive())
                    self.assertNotIn('resume_effect',events[-1][1])
                    self.assertEqual('unknown',control.pause()['resume_effect'])
                finally:cancel.set();control.wake();t.join(2)

    def test_direct_real_adapter_focus_geometry_terminal_no_replay(self):
        for kind in ('focus','geometry'):
            case=direct.DirectAdapterPauseTests();case.setUp()
            try:
                case.control.resume_effect_version=1
                case.control._terminal_error_codes=frozenset({'input_focus_changed','input_geometry_changed'})
                case.start(kind)
                self.assertTrue(case.paused.wait(2))
                self.assertEqual('terminal',case.control.wire()['resume_effect'])
                case.check_pause('input_'+kind+'_changed','input_'+kind+'_changed')
            finally:case.tearDown()

    def test_unproved_native_error_is_unknown(self):
        case=direct.DirectAdapterPauseTests();case.setUp()
        try:
            case.control.resume_effect_version=1;case.start('focus')
            self.assertTrue(case.paused.wait(2));self.assertEqual('unknown',case.control.wire()['resume_effect'])
            case.check_pause('input_focus_changed','input_focus_changed')
        finally:case.tearDown()

    def test_active_then_wait_expired_is_reapprove_with_no_native_call(self):
        case=router.RouterTests();case.setUp()
        try:
            case.control.resume_effect_version=1;now=[0.0];case.sections._clock=lambda:now[0]
            original=case.sections._emit
            def emit(k,p):
                original(k,p)
                if k=='input_section_active':now[0]+=30.001
            case.sections._emit=emit
            def click(adapter,target):case.down()
            case.start(click);case.approve();self.assertTrue(case.paused.wait(2))
            self.assertEqual('reapprove',case.control.wire()['resume_effect']);old=case.sections.snapshot()['lease_id']
            case.required.clear();case.control.resume(True);self.assertTrue(case.required.wait(2))
            self.assertNotEqual(old,case.sections.snapshot()['lease_id']);self.assertEqual([],case.raw.calls)
            self.assertEqual([],case.results)
        finally:case.tearDown()

    def service(self,version=True,kind='student',matcher=None):
        executor=DeferredExecutor();events=[];paused=Event()
        def sink(event):
            events.append(event)
            if event['payload']['event_kind']=='paused':paused.set()
        service=ScannerSessionService(target_provider=lambda:[{'target_id':'w1','status':'ready'}],
            student_matcher=matcher or (lambda *args:[]),inventory_matcher=matcher or (lambda *args:[]),
            repository=FakeRepository(),asset_status=lambda:{'ready':True,'manifest_version':1,'missing':[]},event_sink=sink,executor=executor)
        self.addCleanup(service.close)
        kwargs={'input_policy':'cooperative_sections_v1'}
        if version:kwargs['resume_effect_version']=1
        ack=service.start(kind,'w1',**kwargs)
        return service,executor,events,paused,ack

    def test_session_start_normal_pause_snapshot_and_legacy(self):
        for opt in (False,True):
            service,executor,events,paused,ack=self.service(opt)
            ref=ack['session_id'],ack['generation'];service.pause(*ref);executor.thread.start()
            try:
                self.assertTrue(paused.wait(2));snap=service.snapshot(*ref)
                if opt:
                    self.assertEqual(1,ack['resume_effect_version']);self.assertEqual(1,snap['resume_effect_version'])
                    self.assertEqual('continue',snap['resume_effect']);self.assertEqual('continue',service.pause(*ref)['resume_effect'])
                else:
                    self.assertNotIn('resume_effect_version',ack);self.assertNotIn('resume_effect',snap)
                    self.assertNotIn('resume_effect',events[-1]['payload'])
                self.assertNotIn('resume_effect',service.resume(*ref));executor.thread.join(2)
                self.assertFalse(executor.thread.is_alive());self.assertNotIn('resume_effect',service.snapshot(*ref))
            finally:service.cancel(*ref);executor.thread.join(2)

    def test_protocol_rejects_null_bool_version_missing_policy_and_tactical(self):
        class NeverStart:
            def start(self,*args,**kwargs):
                # Service still validates policy/kind. Primitive parser failures must not call here.
                raise AssertionError('unexpected service call')
        protocol=ScannerProtocolV1(NeverStart())
        for version in (None,True,False,'1',0,2):
            reply=protocol.handle(dict(protocol=1,id='bad',type='request',method='scanner.session.start',
                payload=dict(scan_kind='student',target_id='w1',input_policy='cooperative_sections_v1',resume_effect_version=version)))
            self.assertEqual('invalid_payload',reply['payload']['error']['code'])
        service,executor,events,paused,ack=self.service()
        for kind,policy in [('tactical_lobby','cooperative_sections_v1'),('student',None)]:
            with self.assertRaisesRegex(Exception,'unsupported resume effect negotiation'):
                service.start(kind,'w1',input_policy=policy,resume_effect_version=1)
        # Start the registered deferred worker so close never waits for an unstarted Future.
        executor.thread.start();executor.thread.join(2)

    def test_inventory_does_not_assume_student_fail_stop_codes(self):
        service,executor,events,paused,ack=self.service(kind='inventory')
        control=service._sessions[ack['session_id']].control
        self.assertEqual('unknown',control.error_resume_effect('input_focus_changed'))
        executor.thread.start();executor.thread.join(2)

    def test_real_adapter_student_session_reaches_announced_terminal(self):
        for kind in ('focus','geometry'):
            case=direct.DirectAdapterPauseTests();case.setUp()
            def mutate():
                if kind=='focus':case.raw.foreground=2
                else:case.raw.origin=(1,0)
            case.raw.after_cursor=mutate
            def matcher(target,cancel,progress):
                case.adapter.click(target,.2,.2)
                self.fail('failed input must not return a candidate')
            service,executor,events,paused,ack=self.service(matcher=matcher)
            ref=ack['session_id'],ack['generation'];session=service._sessions[ref[0]]
            session.target['target_id']='hwnd:1'
            service._target_provider=lambda:[{'target_id':'hwnd:1','status':'ready'}]
            requested=Event();original=session.input_sections._emit
            def emit(k,p):
                original(k,p)
                if k=='input_section_required':requested.set()
            session.input_sections._emit=emit
            executor.thread.start()
            try:
                self.assertTrue(requested.wait(2));lease=session.input_sections.snapshot()['lease_id']
                self.assertTrue(service.input_answer(*ref,lease,'approve')['accepted'])
                service.input_response_queued(dict(session_id=ref[0],generation=ref[1],lease_id=lease))
                self.assertTrue(paused.wait(2));snapshot=service.snapshot(*ref)
                self.assertEqual('terminal',snapshot['resume_effect']);self.assertIsNone(snapshot['terminal'])
                calls=list(case.raw.calls);self.assertTrue(service.resume(*ref)['accepted']);executor.thread.join(2)
                self.assertFalse(executor.thread.is_alive());self.assertEqual(calls,case.raw.calls)
                snapshot=service.snapshot(*ref);self.assertEqual('failed',snapshot['terminal'])
                self.assertNotIn('resume_effect',snapshot)
                terminal=next(e['payload'] for e in events if e['payload']['event_kind']=='terminal')
                self.assertEqual('input_'+kind+'_changed',terminal['error']['code'])
            finally:service.cancel(*ref);executor.thread.join(2);case.tearDown()

if __name__=='__main__':unittest.main()
