"""A non-start revisit must not silently finish the student scan."""
from types import MethodType
import unittest
from core.student_weapon_unlock_adapter import WeaponUnlockStudentMatcher
from core.scanner_session import ScannerError


class FastEvent:
    def __init__(self):self.cancelled=False
    def is_set(self):return self.cancelled
    def wait(self,_seconds):return self.cancelled
    def set(self):self.cancelled=True


class StudentNavigationX2RTests(unittest.TestCase):
    def run_scan(self,sequence,stop_on_revisit=False):
        matcher=object.__new__(WeaponUnlockStudentMatcher)
        matcher._check_portrait_source = None
        moves=[]
        class Inputs:
            def press_key(self,_target,direction):moves.append(direction);return True
            def click(self,_target,_x,_y):moves.append('button')
        matcher.capture=Inputs();iterator=iter(sequence);cancel=FastEvent();messages=[]
        def scan(_self,*_args):
            try:student_id=next(iterator)
            except StopIteration:raise ScannerError('capture_failed','fixture ended')
            if isinstance(student_id,Exception):raise student_id
            return [{'payload':{'version':1,'student_id':student_id,'values':{},'provenance':{}},
                     'evidence':[],'review_required':False}]
        matcher._scan_current=MethodType(scan,matcher)
        def progress(_current,_total,message,*_feedback):
            messages.append(message)
            if stop_on_revisit and message.endswith('.navigation_revisit'):cancel.set()
        result=matcher({'student_scan_mode':'full'},cancel,progress)
        return result,moves,messages

    def test_non_start_revisit_continues_until_start_and_retains_later_students(self):
        result,moves,messages=self.run_scan(['mika','aris','nagisa','aris','ako_dress','mika'])
        self.assertEqual(['mika','aris','nagisa','ako_dress'],[r['payload']['student_id'] for r in result.candidates])
        self.assertEqual('completed',result.outcome);self.assertTrue(result.coverage_complete)
        self.assertIn('scanner.student.full.navigation_revisit',messages)
        self.assertEqual(5,len(moves))

    def test_return_to_first_student_still_completes(self):
        result,_,_=self.run_scan(['mika','aris','mika'])
        self.assertEqual('completed',result.outcome);self.assertTrue(result.coverage_complete)
        self.assertEqual(2,len(result.candidates))

    def test_same_student_key_and_button_failure_does_not_claim_end(self):
        result,moves,_=self.run_scan(['aris']*5)
        self.assertEqual('failed',result.outcome)
        self.assertEqual('navigation_unconfirmed',result.error.code)
        self.assertFalse(result.coverage_complete);self.assertIn('left',moves)

    def test_cancel_during_revisit_does_not_send_another_input(self):
        result,moves,_=self.run_scan(['mika','aris','nagisa','aris'],stop_on_revisit=True)
        self.assertEqual('cancelled',result.outcome)
        self.assertFalse(result.coverage_complete);self.assertEqual(3,len(moves))

    def test_failure_after_revisit_keeps_candidates_and_error(self):
        result,_,_=self.run_scan(['mika','aris','nagisa','aris',ScannerError('capture_failed','lost')])
        self.assertEqual('failed',result.outcome);self.assertEqual('capture_failed',result.error.code)
        self.assertEqual(['mika','aris','nagisa'],[r['payload']['student_id'] for r in result.candidates])


if __name__=='__main__':unittest.main()
