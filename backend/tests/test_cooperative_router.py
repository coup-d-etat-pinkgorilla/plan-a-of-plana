"""Real router/state/control, fake native calls only."""
from ctypes import sizeof
from threading import Event, RLock, Thread
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from core.cooperative_input import InputSections, SectionStopped
from core.cooperative_native import CooperativeNative
from core.scanner_pause_control import ScannerPauseControl
from core.scanner_session import ScannerError
from core.windows_scanner_adapter import _INPUT, _MOUSEINPUT
from test_cooperative_native import Raw, Guard

class RouterTests(unittest.TestCase):
    def setUp(self):
        self.raw=Raw();self.guard=Guard();self.guard.start=lambda:True
        self.cancel=Event();self.lock=RLock();self.events=[];self.required=Event();self.paused=Event()
        def emit(kind,payload):
            self.events.append((kind,payload))
            if kind=='input_section_required':self.required.set()
            if kind=='paused':self.paused.set()
        self.control=ScannerPauseControl(self.lock,self.cancel,emit,cooperative=True)
        self.sections=InputSections(emit,self.control.pause,lock=self.lock,cancel=self.cancel)
        self.adapter=SimpleNamespace(_libraries=lambda:(self.raw,None),_checked_hwnd=lambda _:1,
            _client=lambda *_:(100,100),_guard=self.guard,_modifiers_clear=lambda _:True)
        with patch('core.planner_identity.native_launcher_identity',return_value=None):self.router=CooperativeNative(self.adapter)
        self.target={'_scanner_input_sections':self.sections,'_scanner_cancel':self.cancel,'_scanner_control':self.control}
        self.results=[];self.thread=None
    def tearDown(self):
        self.cancel.set();self.sections.cancel();self.control.wake()
        if self.thread:self.thread.join(2);self.assertFalse(self.thread.is_alive())
    def start(self,method,physical=True):
        def run():
            try:self.results.append(self.router.execute(self.target,method,(),{},physical=physical))
            except Exception as exc:self.results.append(exc)
        self.thread=Thread(target=run);self.thread.start()
    def approve(self):
        self.assertTrue(self.required.wait(1));self.assertEqual(0,self.control._active)
        lease=self.sections.snapshot()['lease_id'];self.sections.answer(lease,'approve');self.sections.response_queued(lease)
    def down(self):
        proxy=self.router.libraries((self.raw,None))[0]
        proxy.SendInput(1,(_INPUT*1)(_INPUT(type=0,mi=_MOUSEINPUT(dwFlags=2))),sizeof(_INPUT))
    def test_release_precedes_pause_and_resume_never_replays_input(self):
        def drag_path(adapter,target):
            self.down();self.guard.counter+=1
            self.router.libraries((self.raw,None))[0].SetCursorPos(20,20)
        self.start(drag_path);self.approve();self.assertTrue(self.paused.wait(1))
        self.assertEqual([('send',[2]),('send',[4])],self.raw.calls)
        self.control.resume(True);self.thread.join(1)
        self.assertIsInstance(self.results[0],ScannerError)
        self.assertEqual(2,len(self.raw.calls))
    def test_native_failure_ends_lease_and_releases_owned_down(self):
        def click(adapter,target):self.down();raise ScannerError('input_failed','synthetic failure')
        self.start(click);self.approve();self.thread.join(1)
        self.assertEqual('failed',self.sections.snapshot()['outcome'])
        self.assertEqual([('send',[2]),('send',[4])],self.raw.calls)
        self.assertTrue(self.results[0].details['performed'])
    def test_nested_transaction_requires_one_approval(self):
        def click(adapter,target):self.down()
        def panel_transaction(adapter,target):
            self.router.execute(target,click,(),{},physical=True)
            return 7
        self.start(panel_transaction);self.approve();self.thread.join(1)
        self.assertEqual([7],self.results)
        self.assertEqual(1,sum(k=='input_section_required' for k,p in self.events))
        self.assertEqual('completed',self.sections.snapshot()['outcome'])
    def test_original_cancel_cannot_be_replaced_by_cleanup_event(self):
        self.cancel.set();self.target['_scanner_cancel']=Event();self.target['_scanner_cleanup']=True
        def click(adapter,target):self.down()
        self.start(click);self.thread.join(1)
        self.assertEqual([],self.raw.calls);self.assertIsInstance(self.results[0],(ScannerError,SectionStopped))
    def test_passive_capture_unwinds_before_approval_then_restores_once(self):
        runs=[]
        def capture(adapter,target):
            runs.append(1)
            if len(runs)==1:self.router.libraries((self.raw,None))[0].SetForegroundWindow(2)
            return 'frame'
        self.adapter._restore_foreground=lambda proxy,target,hwnd,previous:proxy.SetForegroundWindow(previous)
        with patch('core.scanner_target_metadata.window_identity',return_value=(10,20)):
            self.start(capture,physical=False);self.assertTrue(self.required.wait(1))
            self.assertEqual([],self.raw.calls);self.approve();self.thread.join(1)
        self.assertEqual(['frame'],self.results);self.assertEqual(2,len(runs))
        self.assertEqual([('foreground',(2,))],self.raw.calls)
        self.assertEqual('capture_foreground',self.sections.snapshot()['operation'])
    def test_posted_key_is_not_replayed_for_focus_recovery(self):
        runs=[]
        def press_key(adapter,target):
            runs.append(1);proxy=self.router.libraries((self.raw,None))[0]
            proxy.PostMessageW(1,0x100,39,1);proxy.PostMessageW(1,0x101,39,1)
            proxy.SetForegroundWindow(2)
        self.target['student_scan_mode']='full'
        with patch('core.scanner_target_metadata.window_identity',return_value=(10,20)):
            self.start(press_key);self.assertTrue(self.paused.wait(1));self.control.resume(True);self.thread.join(1)
        self.assertEqual(1,len(runs));self.assertFalse(self.required.is_set())
        self.assertEqual([('post',0x100),('post',0x101)],self.raw.calls)
    def test_game_input_while_requested_pauses_without_native_call(self):
        def click(adapter,target):self.down()
        self.start(click);self.assertTrue(self.required.wait(1));self.control.input_detected.set()
        self.assertTrue(self.paused.wait(1));self.assertEqual([],self.raw.calls)
        self.assertEqual('interrupted',self.sections.snapshot()['outcome'])

    def idle_guard_resume(self, *, expire=True, restart_available=True, cancel=False):
        restarted = Event()
        starts = []
        def start_guard():
            starts.append(1)
            self.guard.available = True if len(starts) == 1 else restart_available
            if len(starts) > 1: restarted.set()
            return self.guard.available
        self.guard.start = start_guard
        now = [0.0]
        self.sections._clock = lambda: now[0]
        def click(adapter, target):
            self.down()
            return 'completed'
        self.start(click)
        self.assertTrue(self.required.wait(1))
        old_lease = self.sections.snapshot()['lease_id']
        if expire:
            now[0] = 61.0
            self.sections.snapshot()
        else:
            self.sections.answer(old_lease, 'decline')
        self.assertTrue(self.paused.wait(1))
        self.assertEqual([], self.raw.calls)
        # Model the existing guard's 30-second idle shutdown during checkpoint.
        self.guard.available = False
        self.required.clear()
        self.paused.clear()
        if cancel:
            self.cancel.set()
            self.sections.cancel()
            self.control.wake()
            self.thread.join(1)
            self.assertEqual(1, len(starts))
            self.assertEqual([], self.raw.calls)
            return
        self.assertTrue(self.control.resume(True)['accepted'])
        self.assertTrue(restarted.wait(1), 'explicit resume must restart the idle guard')
        self.assertTrue(self.required.wait(1))
        new_lease = self.sections.snapshot()['lease_id']
        self.assertNotEqual(old_lease, new_lease)
        self.assertEqual([], self.raw.calls, 'resuming is not input approval')
        if not restart_available:
            self.assertTrue(self.paused.wait(1))
            self.assertEqual('input_section_unavailable', self.control.reason)
            self.assertEqual([], self.raw.calls)
            return
        self.assertEqual('requested', self.sections.snapshot()['state'])
        self.sections.answer(new_lease, 'approve')
        self.sections.response_queued(new_lease)
        self.thread.join(1)
        self.assertEqual(['completed'], self.results)
        self.assertEqual([('send', [2]), ('send', [4])], self.raw.calls)

    def test_expired_then_idle_guard_resume_requires_new_approval(self):
        self.idle_guard_resume()

    def test_declined_then_idle_guard_resume_requires_new_approval(self):
        self.idle_guard_resume(expire=False)

    def test_resume_guard_failure_still_blocks_input(self):
        self.idle_guard_resume(restart_available=False)

    def test_cancel_during_idle_pause_does_not_restart_guard(self):
        self.idle_guard_resume(cancel=True)

    def test_initial_checkpoint_resume_starts_guard_before_request(self):
        starts = []
        def start_guard():
            starts.append(1)
            self.guard.available = True
            return True
        self.guard.start = start_guard
        self.control.pause('user')
        def click(adapter, target): self.down()
        self.start(click)
        self.assertTrue(self.paused.wait(1))
        self.guard.available = False
        self.assertEqual([], starts)
        self.control.resume(True)
        self.approve()
        self.thread.join(1)
        self.assertEqual([None], self.results)
        self.assertEqual([1], starts)

if __name__=='__main__':unittest.main()
