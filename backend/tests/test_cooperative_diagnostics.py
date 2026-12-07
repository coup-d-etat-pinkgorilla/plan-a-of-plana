from copy import deepcopy
from types import SimpleNamespace
import unittest
from core.scanner_session import ScannerError, ScannerSessionService, ScanBatchResult
from core.scanner_input_diagnostics import capture_input_failure
import test_scanner_input_diagnostics as legacy

class PlannerDiagnosticTests(unittest.TestCase):
    def test_flutter_class_requires_verified_launcher_and_v2(self):
        user=legacy.User();user.classes[3]='FLUTTER_RUNNER_WIN32_WINDOW'
        for version,verified,expected in [(1,True,'other'),(2,False,'other'),(2,True,'planner')]:
            with self.subTest(version=version,verified=verified):
                diagnostic=capture_input_failure(user,1,action='key',stage='focus',foreground=3,
                    version=version,planner=lambda hwnd:verified and hwnd==3)
                self.assertEqual(expected,diagnostic['foreground']['window_class'])
                self.assertNotIn('FLUTTER',str(diagnostic))

class CooperativeReportTests(legacy.InputDiagnosticsTransportTests):
    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls.d=deepcopy(cls.d);cls.d['version']=2;cls.d['foreground']['window_class']='planner'

    def service(self, *, opted=True, batch=True, details=None, kind='student'):
        error=ScannerError('input_focus_changed','input target lost focus',
            details={'input_failure':deepcopy(self.d)} if details is None else details)
        def matcher(*_):
            if batch:return ScanBatchResult([], 'failed', error)
            raise error
        service=ScannerSessionService(target_provider=lambda:[{'target_id':'fixture','status':'ready'}],
            student_matcher=matcher,inventory_matcher=matcher,repository=legacy.FakeRepository(),
            asset_status=lambda:{'ready':True})
        self.addCleanup(service.close)
        start=service.start(kind,'fixture',include_diagnostics=opted,input_policy='cooperative_sections_v1')
        service.wait(start['session_id'])
        return service,start

if __name__=='__main__':unittest.main()
