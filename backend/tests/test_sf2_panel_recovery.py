import json
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

from core.cooperative_input import SectionStopped
from core.recognition_diagnostics import FAILURE, RecognitionTrace, validate
from core.scan_report import replay_zip, session_summary
from core.scanner_session import ScannerError
from core.student_panel_recovery import StudentPanelRecovery, read_panel_fields
import test_cooperative_router as router_tests
import test_recognition_diagnostics as diagnostic_tests
from test_student_panel_f2 import FakeRecognizer, FastEvent, ScriptedUI, TARGET


class SF2Tests(unittest.TestCase):
    def test_public_fixture(self):
        path = Path(__file__).resolve().parents[2] / "contracts/fixtures/scanner_recovery_sf2_v1.json"
        fixture = json.loads(path.read_bytes())
        for row in fixture["valid"]:
            with self.subTest(row["name"]):
                self.assertEqual(row["failure"], validate(row["failure"], FAILURE))
        for row in fixture["invalid"]:
            with self.subTest(row["name"]), self.assertRaises(ValueError):
                validate(row["failure"], FAILURE)

    def test_summary_and_json_only_export(self):
        inner = ScannerError("panel_student_changed", "PRIVATE", details={"path": "PRIVATE"})
        outer = ScannerError("panel_restore_failed", "PRIVATE")
        outer.__cause__ = inner

        def matcher(target, *_):
            trace = target.recognition_trace
            trace.begin()
            trace.stage("weapon_detail")
            trace.fail(outer)
            raise outer

        helper = diagnostic_tests.RecognitionDiagnosticsTests()
        self.addCleanup(helper.doCleanups)
        service = helper.service(matcher)
        summary = session_summary(service, "s", 1, include_diagnostics=True)
        response, raw, exported = helper.export(service, images=False)
        failure = exported["scanner_diagnostics"]["recognition_failure"]
        self.assertEqual(summary["diagnostics"]["recognition_failure"], failure)
        self.assertEqual(failure["error_code"], "panel_restore_failed")
        self.assertEqual(failure["recovery"], {"version":1, "truncated":False,
            "causes":[{"kind":"scanner","code":"panel_student_changed"}]})
        self.assertNotIn("PRIVATE", json.dumps(failure))
        self.assertEqual(response["images_included"], 0)
        self.assertTrue(replay_zip(raw)["same"])

    def test_explicit_chain_only_and_bounded(self):
        outer = ScannerError("panel_open_failed", "PRIVATE")
        outer.__context__ = OSError("PRIVATE")
        def report():
            trace = RecognitionTrace(1)
            trace.begin()
            trace.fail(outer)
            return trace.snapshot()[1]
        self.assertNotIn("recovery", report())
        inner = SectionStopped("input_detected", "interrupted")
        outer.__cause__ = inner
        inner.__cause__ = outer
        self.assertEqual(report()["recovery"], {"version":1,"truncated":True,
            "causes":[{"kind":"control","code":"section_stopped"}]})
        for typ in (ValueError, KeyError, OSError, TypeError):
            new = typ("PRIVATE")
            new.__cause__ = outer.__cause__
            outer.__cause__ = new
        recovery = report()["recovery"]
        self.assertTrue(recovery["truncated"])
        self.assertEqual([c["kind"] for c in recovery["causes"]], ["type","io","key","value"])
        self.assertEqual({c["code"] for c in recovery["causes"]}, {"unknown"})

    def test_stop_at_open_or_restore_reaches_router_without_replay(self):
        for stop_at in ("open", "restore"):
            with self.subTest(stop_at=stop_at):
                router = router_tests.RouterTests()
                router.setUp()
                try:
                    stopped = SectionStopped("input_detected", "interrupted")
                    states = ["basic", stopped] if stop_at == "open" else ["basic", "weapon", stopped]
                    ui = ScriptedUI(states)
                    machine = StudentPanelRecovery(ui, None, recognizer=FakeRecognizer())
                    self.addCleanup(machine.close)
                    def panel_transaction(adapter, target):
                        menu = SimpleNamespace(recovery=machine, close=machine.restore,
                            capture=lambda t,c: machine.open(t,c,"weapon",dict(x1=.7,x2=.8,y1=.5,y2=.6)))
                        return read_panel_fields(menu,"weapon",TARGET,FastEvent(),{},
                            ("weapon_star",), lambda frame:{})
                    with patch("core.student_panel_recovery.Event", FastEvent):
                        router.start(panel_transaction)
                        router.approve()
                        self.assertTrue(router.paused.wait(2))
                        self.assertEqual(router.sections.snapshot()["outcome"], "interrupted")
                        router.control.resume(True)
                        router.thread.join(2)
                    self.assertEqual(router.results[0].code, "input_section_unavailable")
                    self.assertIs(router.results[0].__cause__, stopped)
                    self.assertIsNone(machine.baseline)
                    self.assertEqual(machine.state, "unknown")
                    self.assertEqual(len(ui.actions), 1)
                finally:
                    router.tearDown()
