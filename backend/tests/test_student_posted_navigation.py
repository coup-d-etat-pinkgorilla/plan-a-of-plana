"""Posted-key ambiguity must reach semantic rereading without duplicate input."""
from threading import Event
from types import MethodType
import unittest
from unittest.mock import patch
from PIL import Image
from core.cooperative_input import InputSections
from core.scanner_session import ScannerError
from core.windows_scanner_adapter import WindowsCaptureInputAdapter
from core.student_weapon_unlock_adapter import WeaponUnlockStudentMatcher
from test_scanner_fallback_f1 import NativeUser, NativeGdi, TARGET
from test_cooperative_native import Guard
from test_student_navigation_x2r import FastEvent

class PostedNavigationTests(unittest.TestCase):
    def setUp(self):
        self.raw=NativeUser();self.raw.foreground=9
        self.adapter=WindowsCaptureInputAdapter(isolate_capture=False)
        self.guard=Guard();self.guard.start=lambda:True;self.guard.stop=lambda:None
        self.adapter._guard=self.guard
        self.events=[];self.cancel=Event()
        self.sections=InputSections(lambda k,p:self.events.append(k),lambda _:None)
        self.target={**TARGET,'student_scan_mode':'full','_scanner_input_sections':self.sections,'_scanner_cancel':self.cancel}
        self.native=patch.object(self.adapter,'_libraries',return_value=(self.raw,NativeGdi()))
        self.native.start();self.addCleanup(self.native.stop)
        self.launcher=patch('core.planner_identity.native_launcher_identity',return_value=None)
        self.launcher.start();self.addCleanup(self.launcher.stop)

    def key(self):
        frames=[Image.new('RGB',(100,100),'white') for _ in range(4)]
        with patch.object(self.adapter,'capture',side_effect=frames):
            return self.adapter.press_key(self.target,'right')

    def assert_passive_only(self):
        self.assertEqual(2,len(self.raw.posts));self.assertEqual([],self.raw.sent)
        self.assertIsNone(self.raw.cursor);self.assertEqual([],self.raw.foreground_calls)
        self.assertEqual([],self.events)

    def test_unchanged_post_is_pending_observation_not_failure_or_physical_retry(self):
        self.assertTrue(self.key());self.assert_passive_only()
        self.assertEqual('post_message_pending_observation',self.adapter.last_input_trace['method'])

    def test_capture_failure_after_post_stays_failure_without_retry(self):
        with patch.object(self.adapter,'capture',side_effect=[Image.new('RGB',(100,100),'white'),ScannerError('capture_failed','synthetic')]):
            with self.assertRaises(ScannerError) as caught:self.adapter.press_key(self.target,'right')
        self.assertEqual('capture_failed',caught.exception.code);self.assert_passive_only()

    def test_cancel_after_post_does_not_send_again(self):
        def after(*args):
            self.raw.posts.append(args);self.cancel.set();return True
        self.raw.PostMessageW=after
        with patch.object(self.adapter,'capture',return_value=Image.new('RGB',(100,100),'white')):
            with self.assertRaises(ScannerError):self.adapter.press_key(self.target,'right')
        self.assertEqual([],self.raw.sent);self.assertIsNone(self.raw.cursor)
        self.assertEqual(1,sum(args[1]==0x100 for args in self.raw.posts))

    def walk(self, sequence):
        matcher=object.__new__(WeaponUnlockStudentMatcher);order=[];iterator=iter(sequence)
        matcher._check_portrait_source = None
        adapter=self.adapter
        def posted(target,direction):
            order.append('post');return self.key()
        def button(*args):
            order.append('button');raise ScannerError('input_section_declined','synthetic approval refusal')
        matcher.capture=type('Inputs',(),{'press_key':staticmethod(posted),'click':staticmethod(button)})()
        def scan(_self,*args):
            value=next(iterator);order.append(value)
            if isinstance(value,Exception):raise value
            return [{'payload':{'version':1,'student_id':value,'values':{},'provenance':{}},'evidence':[],'review_required':False}]
        matcher._scan_current=MethodType(scan,matcher)
        result=matcher({'student_scan_mode':'full'},FastEvent(),lambda *args:None)
        return result,order

    def test_same_student_is_reread_before_button_fallback(self):
        result,order=self.walk(['mika','mika'])
        self.assertEqual(['mika','post','mika','button'],order)
        self.assertEqual('input_section_declined',result.error.code)
        self.assertEqual(1,len(result.candidates))

    def test_changed_student_is_collected_without_duplicate_button(self):
        failure=ScannerError('capture_failed','stop fixture')
        result,order=self.walk(['mika','aris',failure])
        self.assertEqual(['mika','aris'],[r['payload']['student_id'] for r in result.candidates])
        self.assertNotIn('button',order);self.assertEqual(2,order.count('post'))
        self.assertEqual('capture_failed',result.error.code)

if __name__=='__main__':unittest.main()
