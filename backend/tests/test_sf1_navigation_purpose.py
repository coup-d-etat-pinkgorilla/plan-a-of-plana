from threading import Event
from types import SimpleNamespace
import unittest
from core.cooperative_native import section_request
from core.cooperative_input import OPERATIONS, REASONS
from core.scan_context import ScanContext
from core.scanner_matchers import _StudentWalker

class NavigationPurposeTests(unittest.TestCase):
    def test_absent_key_and_unchanged_key_fallback_are_navigation_without_target_mutation(self):
        for key_worked in (False, True):
            calls=[]; target=ScanContext.of({'target_id':'synthetic'})
            capture=SimpleNamespace(press_key=lambda *_: key_worked)
            walker=_StudentWalker(capture,lambda ctx,*xy:calls.append((ctx,xy)),target,Event())
            walker.navigate()
            if key_worked:
                self.assertEqual(calls,[])
                walker.retry_button()
            self.assertEqual(len(calls),1)
            context,xy=calls[0]
            self.assertEqual(section_request('click',context),('panel_transaction','navigation_required'))
            self.assertEqual(xy,(walker.BUTTON_X['right'],walker.BUTTON_Y))
            self.assertNotIn('_scanner_input_purpose',target)
            self.assertEqual(section_request('click',target),('panel_transaction','detail_required'))

    def test_recovery_and_detail_keep_their_semantics(self):
        purpose=ScanContext.of({}).replace(input_purpose='student_navigation')
        self.assertEqual(section_request('click',purpose.replace(cleanup=True)),('recovery','recovery_required'))
        self.assertEqual(section_request('panel_transaction',purpose),('panel_transaction','detail_required'))
        self.assertEqual(section_request('click',purpose.replace(input_purpose='unrecognized')),('panel_transaction','detail_required'))

    def test_all_returned_values_belong_to_unchanged_public_enums(self):
        for method in ('click','press_key','panel_transaction','inventory_detail','scroll','drag_scroll','drag_path','capture'):
            for target in ({},{'_scanner_input_purpose':'student_navigation'},{'_scanner_cleanup':True}):
                operation,reason=section_request(method,target)
                self.assertIn(operation,OPERATIONS); self.assertIn(reason,REASONS)

if __name__=='__main__': unittest.main()
