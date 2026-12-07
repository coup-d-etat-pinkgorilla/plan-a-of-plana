import unittest
from copy import deepcopy
from threading import Event, Thread
from time import monotonic, sleep
from uuid import UUID
from core.cooperative_input import InputSections, SectionStopped, validate_section, POLICY
from core.scanner_session import ScannerSessionService, ScannerError
from core.scanner_protocol_v1 import ScannerProtocolV1
from core.planner_identity import LauncherIdentity

class Clock:
    value=0.0
    def __call__(self): return self.value

class AuthorityTests(unittest.TestCase):
    def setUp(self):
        self.clock=Clock();self.events=[];self.pauses=[];self.serial=0
        def ids():
            self.serial+=1
            return str(UUID(int=self.serial,version=4))
        self.state=InputSections(lambda k,p:self.events.append((k,p)),self.pauses.append,clock=self.clock,ids=ids)
    def request(self): return self.state.request('drag','navigation_required')['lease_id']
    def sample(self, **changes):
        values=dict(available=True,buttons_clear=True,idle_seconds=.5,counter=10);values.update(changes)
        self.state.observe(**values)
    def active(self):
        lease=self.request();self.state.answer(lease,'approve');self.state.response_queued(lease);self.sample();return lease
    def test_approval_requires_receipt_queue_idle_and_clear_buttons(self):
        lease=self.request();self.state.answer(lease,'approve');self.sample()
        with self.assertRaises(SectionStopped): self.state.authorize()
        self.state.response_queued(lease);self.sample(buttons_clear=False)
        self.assertEqual('arming',self.state.snapshot()['state'])
        self.sample(idle_seconds=.499);self.assertEqual('arming',self.state.snapshot()['state'])
        self.sample();self.assertEqual(lease,self.state.authorize())
        self.state.complete();self.assertEqual(['input_section_required','input_section_active','input_section_ended'],[k for k,_ in self.events])
    def test_decline_pauses_without_active(self):
        lease=self.request();result=self.state.answer(lease,'decline')
        self.assertEqual(dict(accepted=True,state='ended',reason='declined'),result)
        self.assertEqual(['input_section_declined'],self.pauses)
        self.assertNotIn('input_section_active',[k for k,_ in self.events])
    def test_request_and_active_expire_at_exact_limit(self):
        lease=self.request();self.clock.value=60
        self.assertEqual('expired',self.state.snapshot()['outcome'])
        self.assertFalse(self.state.answer(lease,'approve')['accepted'])
        self.clock.value=100;self.active();self.clock.value=129.999;self.state.authorize()
        self.clock.value=130
        with self.assertRaises(SectionStopped):self.state.authorize()
        self.assertEqual('expired',self.state.snapshot()['outcome'])
    def test_arming_timeout_unavailable_and_input_intervention(self):
        lease=self.request();self.state.answer(lease,'approve');self.clock.value=5
        self.assertEqual('failed',self.state.snapshot()['outcome'])
        self.assertEqual('input_section_unavailable',self.pauses[-1])
        self.active();self.sample(available=False)
        self.assertEqual('failed',self.state.snapshot()['outcome'])
        self.active();self.sample(counter=11)
        self.assertEqual('interrupted',self.state.snapshot()['outcome'])
        self.assertEqual('input_detected',self.pauses[-1])
    def test_duplicate_receipt_never_revives_or_extends_authority(self):
        lease=self.active();first=self.state.answer(lease,'approve');self.clock.value=20
        self.assertEqual(first,self.state.answer(lease,'approve'))
        self.clock.value=30
        self.assertEqual('expired',self.state.snapshot()['outcome'])
        self.assertEqual(first,self.state.answer(lease,'approve'))
        with self.assertRaises(SectionStopped):self.state.authorize()
        self.assertEqual('decision_conflict',self.state.answer(lease,'decline')['reason'])
        self.assertEqual(1,sum(k=='input_section_ended' for k,_ in self.events))
    def test_cancel_before_or_after_answer_has_priority(self):
        lease=self.request();self.state.cancel()
        self.assertFalse(self.state.answer(lease,'approve')['accepted'])
        self.state.response_queued(lease);self.sample()
        with self.assertRaises(SectionStopped):self.state.authorize()
    def test_resume_requires_fresh_lease(self):
        old=self.active();self.state.revoke('interrupted','user');new=self.request()
        self.assertNotEqual(old,new);self.state.answer(old,'approve');self.state.response_queued(old);self.sample()
        self.assertEqual('requested',self.state.snapshot()['state'])
    def test_snapshot_is_detached_and_shapes_are_strict(self):
        self.active();value=self.state.snapshot();validate_section(value);value['state']='ended'
        self.assertEqual('active',self.state.snapshot()['state'])
        for field,bad in [('version',True),('version',1.0),('lease_id','bad'),('operation',[]),('state',[]),('max_active_ms',30000.0)]:
            mutated=self.state.snapshot();mutated[field]=bad
            with self.subTest(field=field,bad=bad),self.assertRaises(ValueError):validate_section(mutated)
        mutated=self.state.snapshot();mutated['extra']=0
        with self.assertRaises(ValueError):validate_section(mutated)
    def test_wait_releases_lock_and_cancel_wakes_without_native_work(self):
        self.request();cancel=Event();stopped=Event()
        def worker():
            try:self.state.wait(cancel,lambda:dict(available=True,buttons_clear=True,idle_seconds=1,counter=0))
            except SectionStopped:stopped.set()
        thread=Thread(target=worker);thread.start()
        try:
            self.assertEqual('requested',self.state.snapshot()['state']);cancel.set();self.state.cancel()
            self.assertTrue(stopped.wait(1))
        finally:cancel.set();self.state.cancel();thread.join(1)
        self.assertFalse(thread.is_alive())

class SessionTests(unittest.TestCase):
    def setUp(self):
        self.started=Event();self.done=Event();self.events=[]
        def matcher(target,cancel,progress):
            sections=target.get('_scanner_input_sections')
            if sections is not None:
                sections.request('panel_transaction','detail_required');self.started.set()
                try: sections.wait(cancel,lambda:dict(available=True,buttons_clear=True,idle_seconds=1,counter=0))
                except SectionStopped as exc:raise ScannerError('cancelled','cancelled') from exc
                sections.complete()
            self.done.set();return []
        self.service=ScannerSessionService(target_provider=lambda:[{'target_id':'fake','status':'ready'}],student_matcher=matcher,inventory_matcher=matcher,repository=None,event_sink=self.events.append,asset_status=lambda:{'ready':True})
        self.protocol=ScannerProtocolV1(self.service)
    def tearDown(self):self.service.close()
    def call(self,method,payload):return self.protocol.handle({'protocol':1,'type':'request','id':'r','method':method,'payload':payload})
    def test_opt_in_and_response_handshake(self):
        result=self.call('scanner.session.start',{'scan_kind':'student','target_id':'fake','input_policy':POLICY})['payload'];self.assertTrue(self.started.wait(1))
        snapshot=self.service.snapshot(result['session_id'],result['generation']);lease=snapshot['input_section']['lease_id']
        self.assertEqual(POLICY,result['input_policy']);self.assertEqual(POLICY,snapshot['input_policy'])
        args=dict(session_id=result['session_id'],generation=result['generation'],lease_id=lease,decision='approve')
        stale={**args,'generation':args['generation']+1}
        self.assertEqual('stale_generation',self.call('scanner.session.input.answer',stale)['payload']['reason'])
        receipt=self.call('scanner.session.input.answer',args)['payload'];self.assertTrue(receipt['accepted']);self.assertFalse(self.done.wait(.03))
        self.service.input_response_queued(args);self.assertTrue(self.done.wait(1))
    def test_legacy_start_has_no_new_fields_or_events(self):
        result=self.call('scanner.session.start',{'scan_kind':'student','target_id':'fake'})['payload'];self.assertTrue(self.done.wait(1))
        self.assertNotIn('input_policy',result)
        self.assertNotIn('input_section',self.service.snapshot(result['session_id'],result['generation']))
        self.assertFalse(any(e['payload']['event_kind'].startswith('input_section_') for e in self.events))
    def test_user_pause_receipt_is_accepted_once_and_revokes_pending_lease(self):
        result=self.call('scanner.session.start',{'scan_kind':'student','target_id':'fake','input_policy':POLICY})['payload']
        self.assertTrue(self.started.wait(1))
        args=(result['session_id'],result['generation'])
        self.assertTrue(self.service.pause(*args)['accepted'])
        self.assertFalse(self.service.pause(*args)['accepted'])
        self.assertEqual('interrupted',self.service.snapshot(*args)['input_section']['outcome'])
    def test_malformed_answers_and_policies_are_correlated_errors(self):
        for policy in (None,[],True,'future'):
            response=self.call('scanner.session.start',{'scan_kind':'student','target_id':'fake','input_policy':policy})
            self.assertEqual('invalid_payload',response['payload']['error']['code'])
        args=dict(session_id='fake',generation=1,lease_id=str(UUID(int=1,version=4)),decision='approve')
        for field,bad in [('generation',True),('generation',1.0),('lease_id','bad'),('decision',[])]:
            response=self.call('scanner.session.input.answer',{**args,field:bad})
            self.assertEqual('invalid_payload',response['payload']['error']['code'])

class PlannerTests(unittest.TestCase):
    def test_only_verified_ancestors_and_creation_identity_match(self):
        times={1:10,2:20,3:30,4:40};parents={3:2,2:1,1:0}
        identity=LauncherIdentity(3,parents.get,times.get)
        self.assertTrue(identity.matches(2));self.assertTrue(identity.matches(1));self.assertFalse(identity.matches(4))
        times[2]=99;self.assertFalse(identity.matches(2))
        self.assertFalse(LauncherIdentity(3,lambda _:4,times.get).matches(4))

if __name__=='__main__':unittest.main()
