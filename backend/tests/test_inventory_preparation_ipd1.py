from concurrent.futures import ThreadPoolExecutor
from copy import deepcopy
from io import BytesIO
import base64
import json
from pathlib import Path
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zipfile

from PIL import Image
from core.inventory_preparation_diagnostics import InventoryPreparationTrace, inventory_preparation, diagnostic_call
from core.inventory_navigation import InventoryNavigation
from core.scan_context import ScanContext
from core.scanner_diagnostics import report_diagnostics
from core.scanner_session import ScannerSessionService, ScannerError
from core.scan_report import session_summary, export_session
from core.windows_scanner_adapter import WindowsCaptureInputAdapter
from tests.test_scanner_input_diagnostics import User, Guard
from tests.test_scanner_session import FakeRepository

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = json.loads((ROOT/'contracts/fixtures/scanner_inventory_preparation_ipd1.json').read_text(encoding='utf-8'))


class FastCancel:
    def __init__(self): self.cancelled = False
    def is_set(self): return self.cancelled
    def wait(self, _seconds): return self.cancelled


class TraceTests(unittest.TestCase):
    def setUp(self):
        guard = patch('core.windows_scanner_adapter.UserInputGuard', Guard)
        guard.start(); self.addCleanup(guard.stop)
        self.identity = SimpleNamespace(matches=lambda pid: pid == 222)
        identity = patch('core.inventory_preparation_diagnostics.native_launcher_identity', return_value=self.identity)
        self.factory = identity.start(); self.addCleanup(identity.stop)

    def native(self, *, traced=True, foreground=3, inserted=2, cursor=True, partial=False, prior=False):
        user = User(); user.foreground = foreground; user.inserted = inserted
        user.classes[3] = 'FLUTTER_RUNNER_WIN32_WINDOW'
        adapter = WindowsCaptureInputAdapter(isolate_capture=False)
        self.addCleanup(adapter.close)
        adapter._libraries = lambda: (user, None)
        if prior:
            # Simulate the exact already-created cooperative router state without native input.
            with patch('core.planner_identity.native_launcher_identity', return_value=self.identity):
                adapter._cooperative()
            adapter._planner_identity = SimpleNamespace(matches=lambda _: False)
        if not cursor: user.SetCursorPos = lambda *_: False
        if partial:
            original = user.PostMessageW
            user.PostMessageW = lambda h, m, w, l: original(h, m, w, l) and m != adapter.WM_LBUTTONUP
        trace = InventoryPreparationTrace(7) if traced else None
        target = ScanContext.of({'target_id': 'hwnd:1', 'inventory_scan_profile': 'tech_notes'}).replace(
            inventory_preparation=trace, cancel=FastCancel())
        return adapter, user, trace, target

    def click(self, adapter, trace, target):
        diagnostic_call(trace, 'begin', 'item', 'tech_notes')
        diagnostic_call(trace, 'attempt', 'filtermenu_button')
        try: adapter.click(target, .5, .5)
        except Exception as exc:
            diagnostic_call(trace, 'input_finished', exc)
            diagnostic_call(trace, 'finish', exc)
            return exc
        diagnostic_call(trace, 'input_finished', None)
        return None

    def navigation(self, adapter, *, title=.2, sort=.2, name=.2, source='item'):
        nav = object.__new__(InventoryNavigation)
        nav.capture = adapter; nav.trace = []; nav.images = {}; nav.templates = {}
        nav.regions = {'controls': {k: dict(x1=.2, y1=.2, x2=.4, y2=.4) for k in
            ('filtermenu_button', 'eq_filtermenu_button', 'filter_confirm_button', 'eq_filter_confirm_button')}}
        nav.detail_recognizer = SimpleNamespace(classify=lambda _: source)
        nav.calls = []
        def score(_frame, key):
            nav.calls.append(key)
            return {'filter_title': title, 'sort_rule_check': sort, 'eq_sort_rule_check': sort, 'sort_name_rule_check': name}[key]
        nav.score = score
        nav.switch_tab = lambda *_: None
        nav.ensure_category = lambda *_: None
        nav.ensure_sort = lambda *_: None
        nav.ensure_equipment_sort = lambda *_: None
        # This double isolates menu diagnostics, not post-confirmation geometry.
        nav.calibrate_grid = lambda *_: None
        adapter.wait_stable = lambda *_args, **_kwargs: Image.new('RGB', (2, 2))
        return nav

    def prepare(self, nav, target):
        with Image.new('RGB', (2, 2)) as baseline:
            return nav.prepare(target, target.cancel, baseline)

    def test_fresh_inventory_planner_and_no_cooperative_router(self):
        adapter, user, trace, target = self.native()
        self.assertFalse(hasattr(adapter, '_cooperative_router'))
        self.assertIsNone(self.click(adapter, trace, target))
        value = trace.snapshot(7)
        self.assertEqual('planner', value['attempts'][0]['foreground']['window_class'])
        self.assertFalse(value['attempts'][0]['foreground_acquired'])
        self.assertEqual(['post_message'], value['attempts'][0]['methods_attempted'])
        self.assertFalse(hasattr(adapter, '_cooperative_router'))
        self.assertIsNone(adapter._planner_identity)
        self.assertEqual((user, None), adapter._io_libraries())

    def test_missing_identity_and_unrelated_flutter_are_other(self):
        for identity in (None, SimpleNamespace(matches=lambda _: False)):
            with self.subTest(identity=identity):
                self.factory.return_value = identity
                adapter, _, trace, target = self.native()
                self.click(adapter, trace, target)
                self.assertEqual('other', trace.snapshot(7)['attempts'][0]['foreground']['window_class'])

    def test_prior_student_router_does_not_change_inventory_identity(self):
        results = []
        for prior in (False, True):
            adapter, _, trace, target = self.native(prior=prior)
            router = getattr(adapter, '_cooperative_router', None)
            old_identity = adapter._planner_identity
            self.click(adapter, trace, target)
            results.append(trace.snapshot(7))
            self.assertIs(router, getattr(adapter, '_cooperative_router', None))
            self.assertIs(old_identity, adapter._planner_identity)
        self.assertEqual(results[0], results[1])

    def test_identity_failure_is_best_effort_not_an_input_error(self):
        self.factory.side_effect = OSError('synthetic private failure')
        adapter, _, trace, target = self.native()
        self.assertIsNone(self.click(adapter, trace, target))
        self.assertEqual('other', trace.snapshot(7)['attempts'][0]['foreground']['window_class'])
        self.assertNotIn('private', json.dumps(trace.snapshot(7)))

    def test_native_input_sequences_equal_with_and_without_trace(self):
        cases = [(1, 2, True, False, ['send_input']),
                 (1, 0, True, False, ['send_input', 'post_message']),
                 (1, 2, False, False, ['post_message']),
                 (3, 2, True, False, ['post_message']),
                 (3, 2, True, True, ['post_message'])]
        for foreground, inserted, cursor, partial, methods in cases:
            with self.subTest(case=(foreground, inserted, cursor, partial)):
                evidence = []
                for enabled in (False, True):
                    adapter, user, trace, target = self.native(traced=enabled, foreground=foreground,
                        inserted=inserted, cursor=cursor, partial=partial)
                    exc = self.click(adapter, trace, target)
                    evidence.append((user.sent, user.posts, user.cursor, user.foreground_calls, getattr(exc, 'code', None)))
                    if enabled:
                        value = trace.snapshot(7)
                        self.assertEqual(methods, value['attempts'][0]['methods_attempted'])
                        self.assertEqual(not partial, value['attempts'][0]['input_completed'])
                        if partial: self.assertEqual(('interrupted', 'input_partial'), (value['status'], value['error_code']))
                self.assertEqual(evidence[0], evidence[1])

    def test_menu_failure_two_by_three_and_scores_no_extra_calls(self):
        results = []
        for enabled in (False, True):
            adapter, user, trace, target = self.native(traced=enabled)
            nav = self.navigation(adapter)
            with self.assertRaises(ScannerError) as caught: self.prepare(nav, target)
            self.assertEqual('inventory_filter_unconfirmed', caught.exception.code)
            results.append((user.posts, nav.calls))
            if enabled:
                value = trace.snapshot(7)
                self.assertEqual('unconfirmed', value['status'])
                self.assertEqual([3, 3], [len(r['observations']) for r in value['attempts']])
                self.assertEqual(['filter_title', 'sort_rule_check', 'sort_name_rule_check'] * 6, nav.calls)
        self.assertEqual(results[0], results[1])

    def test_short_circuit_title_item_sort_and_equipment_sort(self):
        for source, title, sort, name, expected in (
            ('item', .9, .2, .2, ['filter_title']),
            ('item', .2, .8, .2, ['filter_title', 'sort_rule_check']),
            ('item', .2, .2, .8, ['filter_title', 'sort_rule_check', 'sort_name_rule_check']),
            ('equipment', .2, .8, .2, ['filter_title', 'eq_sort_rule_check']),
        ):
            with self.subTest(source=source, expected=expected):
                adapter, _, trace, target = self.native()
                if source == 'equipment': target = target.replace(inventory_scan_profile='equipment')
                nav = self.navigation(adapter, source=source, title=title, sort=sort, name=name)
                self.prepare(nav, target)
                value = trace.snapshot(7)
                self.assertEqual('ready', value['status'])
                self.assertEqual(expected, nav.calls)
                scores = value['attempts'][0]['observations'][0]['scores']
                self.assertEqual(set(expected), {k for k, v in scores.items() if v is not None})

    def test_first_trace_survives_later_prepare_failure(self):
        adapter, _, trace, target = self.native()
        nav = self.navigation(adapter, title=.9)
        self.prepare(nav, target)
        first = trace.snapshot(7)
        nav.score = lambda *_: .1
        with self.assertRaises(ScannerError): self.prepare(nav, target)
        self.assertEqual(first, trace.snapshot(7))
        self.assertEqual(1, self.factory.call_count)

    def test_cancel_before_click_has_no_methods(self):
        adapter, _, trace, target = self.native()
        target.cancel.cancelled = True
        nav = self.navigation(adapter)
        with self.assertRaises(ScannerError): self.prepare(nav, target)
        value = trace.snapshot(7)
        self.assertEqual(('interrupted', 'cancelled'), (value['status'], value['error_code']))
        self.assertEqual([], value['attempts'][0]['methods_attempted'])
        self.assertIsNone(value['attempts'][0]['foreground_acquired'])

    def test_capture_error_keeps_input_and_original_error_without_private_text(self):
        adapter, _, trace, target = self.native()
        nav = self.navigation(adapter)
        error = ScannerError('capture_failed', 'synthetic_private_path')
        def fail(*_args, **_kwargs): raise error
        adapter.wait_stable = fail
        with self.assertRaises(ScannerError) as caught: self.prepare(nav, target)
        self.assertIs(error, caught.exception)
        value = trace.snapshot(7)
        self.assertEqual(('interrupted', 'other'), (value['status'], value['error_code']))
        self.assertTrue(value['attempts'][0]['input_completed'])
        self.assertEqual([], value['attempts'][0]['observations'])
        self.assertNotIn('synthetic_private', json.dumps(value))

    def test_predicate_exception_leaves_no_partial_observation(self):
        adapter, _, trace, target = self.native()
        nav = self.navigation(adapter)
        def bad_score(_frame, name):
            if name == 'sort_rule_check': raise RuntimeError('synthetic')
            return .1
        nav.score = bad_score
        with self.assertRaises(RuntimeError): self.prepare(nav, target)
        value = trace.snapshot(7)
        self.assertEqual('interrupted', value['status'])
        self.assertEqual([], value['attempts'][0]['observations'])

    def test_broken_observer_does_not_change_input(self):
        adapter, user, trace, target = self.native()
        trace.foreground = lambda *_: (_ for _ in ()).throw(RuntimeError('observer failed'))
        self.assertIsNone(self.click(adapter, trace, target))
        self.assertEqual(2, len(user.posts))
        self.assertIsNone(trace.snapshot(7))

    def test_menu_ready_survives_frame_copy_error_without_hiding_exception(self):
        adapter, _, trace, target = self.native()
        nav = self.navigation(adapter, title=.9)
        error = RuntimeError('synthetic frame copy error')
        class Frame:
            def __enter__(self): return self
            def __exit__(self, *_): return False
            def copy(self): raise error
        adapter.wait_stable = lambda *_args, **_kwargs: Frame()
        with self.assertRaises(RuntimeError) as caught: self.prepare(nav, target)
        self.assertIs(error, caught.exception)
        self.assertEqual('ready', trace.snapshot(7)['status'])
        self.assertIsNone(trace.snapshot(7)['error_code'])

    def test_snapshot_copy_generation_and_private_metadata(self):
        adapter, _, trace, target = self.native()
        self.click(adapter, trace, target)
        value = trace.snapshot(7)
        value['attempts'][0]['foreground']['window_class'] = 'other'
        self.assertEqual('planner', trace.snapshot(7)['attempts'][0]['foreground']['window_class'])
        self.assertIsNone(trace.snapshot(8))
        self.assertIsNone(trace.snapshot(True))
        text = json.dumps(trace.snapshot(7))
        for token in ('hwnd', 'pid', 'FLUTTER', 'screen', 'client', 'PRIVATE'):
            self.assertNotIn(token, text)

    def test_concurrent_snapshots_are_coherent(self):
        adapter, _, trace, target = self.native()
        nav = self.navigation(adapter, title=.9)
        with ThreadPoolExecutor(max_workers=2) as pool:
            snapshots = pool.submit(lambda: [trace.snapshot(7) for _ in range(200)])
            self.prepare(nav, target)
            for value in snapshots.result():
                if value is not None: self.assertEqual(value, inventory_preparation(value))

    def test_closed_fixture_validation_and_consumer_only_boundary(self):
        for row in FIXTURE['positive'] + FIXTURE['backend_only']:
            with self.subTest(id=row['id']): self.assertEqual(row['value'], inventory_preparation(row['value']))
        for row in FIXTURE['negative']:
            with self.subTest(id=row['id']), self.assertRaises((ValueError, TypeError)):
                inventory_preparation(row['value'])

    def test_oversize_or_unrepresentable_internal_trace_is_omitted(self):
        adapter, _, trace, target = self.native()
        self.click(adapter, trace, target)
        # A repeated native input branch cannot be fabricated into the bounded contract.
        diagnostic_call(trace, 'method', 'post_message')
        self.assertIsNone(trace.snapshot(7))

    def service(self, kind='inventory', collect=True):
        def matcher(context, cancel, _progress):
            trace = context.inventory_preparation
            if collect and trace is not None:
                adapter, _, _, target = self.native()
                nav = self.navigation(adapter)
                target = target.replace(inventory_preparation=trace)
                self.prepare(nav, target)
            return []
        service = ScannerSessionService(target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=matcher, inventory_matcher=matcher, repository=FakeRepository(), asset_status=lambda: {'ready': True})
        self.addCleanup(service.close)
        start = service.start(kind, 'fixture', include_diagnostics=False)
        service.wait(start['session_id'])
        return service, start

    def test_session_ownership_summary_opt_in_no_live_event_changes(self):
        service, start = self.service()
        sid, gen = start['session_id'], start['generation']
        summary = session_summary(service, sid, gen, include_diagnostics=True)
        value = summary['diagnostics']['inventory_preparation']
        self.assertEqual(gen, value['generation'])
        self.assertEqual('unconfirmed', value['status'])
        self.assertNotIn('diagnostics', session_summary(service, sid, gen))
        self.assertNotIn('inventory_preparation', json.dumps(service.snapshot(sid, gen, include_diagnostics=True)))
        # A later session cannot reuse this first session's collector.
        later = service.start('inventory', 'fixture'); service.wait(later['session_id'])
        newer = session_summary(service, later['session_id'], later['generation'], include_diagnostics=True)
        self.assertEqual(later['generation'], newer['diagnostics']['inventory_preparation']['generation'])
        self.assertEqual(gen, session_summary(service, sid, gen, include_diagnostics=True)['diagnostics']['inventory_preparation']['generation'])

    def test_export_has_same_trace_opt_out_and_rejects_client_injection(self):
        service, start = self.service()
        sid, gen = start['session_id'], start['generation']
        expected = session_summary(service, sid, gen, include_diagnostics=True)['diagnostics']['inventory_preparation']
        context = {k: None for k in ('app_version', 'data_version_id', 'asset_version', 'window_size', 'dpi', 'scan_profile')}
        for opted in (False, True):
            ctx = deepcopy(context)
            if opted: ctx['scanner_diagnostics'] = {'readiness': None}
            result = export_session(service, sid, gen, candidate_ids=[], include_images=False, note='', context=ctx)
            with zipfile.ZipFile(BytesIO(base64.b64decode(result['zip_base64']))) as archive:
                doc = json.loads(archive.read('diagnostic.json'))
                if opted:
                    self.assertEqual(expected, doc['scanner_diagnostics']['inventory_preparation'])
                    self.assertEqual(expected, doc['summary']['diagnostics']['inventory_preparation'])
                else: self.assertNotIn('inventory_preparation', json.dumps(doc))
        context['scanner_diagnostics'] = {'readiness': None, 'inventory_preparation': expected}
        with self.assertRaises(ScannerError):
            export_session(service, sid, gen, candidate_ids=[], include_images=False, note='', context=context)

    def test_student_unreached_stale_or_malformed_trace_is_omitted(self):
        for kind in ('student', 'inventory'):
            service, start = self.service(kind, collect=False)
            summary = session_summary(service, start['session_id'], start['generation'], include_diagnostics=True)
            self.assertNotIn('inventory_preparation', summary['diagnostics'])
        valid = deepcopy(FIXTURE['positive'][0]['value'])
        trace = InventoryPreparationTrace(7); trace._value = valid
        session = SimpleNamespace(target={}, scan_kind='inventory', termination=None, terminal=None,
                                  generation=8, inventory_preparation=trace)
        self.assertNotIn('inventory_preparation', report_diagnostics(session))
        session.generation = 7
        trace._value['private_path'] = 'synthetic'
        self.assertNotIn('inventory_preparation', report_diagnostics(session))

    def test_shared_report_context_cases_use_server_session_identity(self):
        for row in FIXTURE['report_context']:
            with self.subTest(id=row['id']):
                trace = InventoryPreparationTrace(row['value']['generation'])
                trace._value = deepcopy(row['value'])
                session = SimpleNamespace(target={}, termination=None, terminal=None,
                    inventory_preparation=trace, **row['context'])
                result = report_diagnostics(session)
                self.assertEqual(row['accepted'], 'inventory_preparation' in result)


if __name__ == '__main__': unittest.main()
