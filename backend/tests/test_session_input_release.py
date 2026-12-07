from pathlib import Path
from copy import deepcopy
from threading import Event, RLock, Thread
from types import SimpleNamespace
import json
import unittest
from unittest.mock import Mock

from jsonschema import Draft202012Validator
from PIL import Image
from core.scanner_pause_control import ScannerPauseControl
from core.scanner_session import ScannerError, ScannerSessionService
from core.scanner_session_input import AUTO, IDLE, SessionInput
from core.windows_scanner_adapter import WindowsCaptureInputAdapter

ROOT = Path(__file__).resolve().parents[2]


class ReleaseInputTests(unittest.TestCase):
    def test_schema_and_fixture(self):
        schema = json.loads((ROOT/'contracts/scanner-protocol-v1.schema.json').read_bytes())
        fixture = json.loads((ROOT/'contracts/fixtures/scanner_session_input_v1.json').read_bytes())
        validator = Draft202012Validator(schema)
        for message in fixture['valid']:
            with self.subTest(message=message):
                validator.validate(message)
        for message in fixture['invalid']:
            with self.subTest(message=message):
                self.assertFalse(validator.is_valid(message))
        snapshot = next(m for m in fixture['valid'] if m['method'] == 'scanner.session.snapshot')
        for reason, effect in [('input_detected','continue'), ('user','reapprove')]:
            with self.subTest(reason=reason,effect=effect):
                top = deepcopy(snapshot)
                top['payload'].update(control_state='paused',reason=reason,resume_effect=effect)
                self.assertFalse(validator.is_valid(top))
                history = deepcopy(snapshot)
                history['payload']['events'][0]['payload'].update(reason=reason,resume_effect=effect)
                self.assertFalse(validator.is_valid(history))

    def control(self):
        self.events = []
        self.paused = Event()
        def emit(kind, payload):
            self.events.append((kind, payload['reason']))
            if kind == 'paused':
                self.paused.set()
        c = ScannerPauseControl(RLock(), Event(), emit, resume_effect_version=1)
        c.session_input = SessionInput(c)
        return c

    def test_one_auto_pause_and_resume(self):
        c = self.control()
        c.session_input.ready_after_input = lambda: True
        c.input_detected.set()
        c.checkpoint()
        self.assertEqual([('paused',AUTO), ('resumed',IDLE)], self.events)
        self.assertEqual(({AUTO:1},{IDLE:1}), (c.session_input.pauses,c.session_input.resumes))

    def test_manual_overrides_automatic_and_cancel_never_resumes(self):
        for cancel in (False,True):
            c = self.control()
            c.session_input.ready_after_input = lambda: False
            c.input_detected.set()
            worker = Thread(target=c.checkpoint, daemon=True)
            worker.start()
            try:
                self.assertTrue(self.paused.wait(2))
                self.assertFalse(c.resume(True)['accepted'])
                self.assertTrue(c.pause()['accepted'])
                self.assertEqual('user',c.reason)
                self.assertFalse(c.resume(True,automatic=True)['accepted'])
                if cancel:
                    c._cancel.set()
                    c.wake()
                else:
                    self.assertTrue(c.resume(True)['accepted'])
                worker.join(2)
                self.assertFalse(worker.is_alive())
                self.assertEqual(1,sum(c.session_input.pauses.values()))
                self.assertNotIn(('resumed',IDLE),self.events)
            finally:
                c._cancel.set()
                c.wake()

    def test_idle_requires_guard_buttons_target_and_screen(self):
        c = self.control()
        authority = c.session_input
        call = Mock()
        call.cancel.is_set.return_value = False
        call.read_only = False
        call.raw.GetForegroundWindow.return_value = 7
        call.adapter.diagnose.return_value = {'status': 'ready'}
        call.blocked_point = None
        call.adapter._guard.desktop_idle_seconds.return_value = 3
        call.adapter._guard.start.return_value = True
        call.adapter._guard.observation.return_value = dict(available=True, idle_seconds=.51,counter=3)
        call.adapter._checked_hwnd.return_value = call.hwnd = 7
        call.placement.return_value = call.geometry = (20,20,0,0)
        authority.bind(call)
        with self.assertRaises(ScannerError) as error:
            authority.ready_after_input()
        self.assertEqual('input_transition_unverified', error.exception.code)
        call.adapter._capture_frame.assert_not_called()
        with Image.new('RGB',(20,20),'white') as image:
            authority.remember(image)
        try:
            call.adapter._capture_frame.side_effect = lambda *a,**kw: Image.new('RGB',(20,20),'white')
            self.assertTrue(authority.ready_after_input())
            call.placement.side_effect = [call.geometry, (20,20,1,0)]
            with self.assertRaises(ScannerError) as error:
                authority.ready_after_input()
            self.assertEqual('input_geometry_changed', error.exception.code)
            call.placement.side_effect = None
            call.adapter._modifiers_clear.return_value = False
            self.assertFalse(authority.ready_after_input())
            call.adapter._modifiers_clear.return_value = True
            call.adapter._capture_frame.side_effect = lambda *a,**kw: Image.new('RGB',(20,20),'black')
            with self.assertRaises(ScannerError) as error:
                authority.ready_after_input()
            self.assertEqual('input_transition_unverified',error.exception.code)
            call.adapter._guard.observation.return_value['available'] = False
            with self.assertRaises(ScannerError) as error:
                authority.ready_after_input()
            self.assertEqual('input_guard_unavailable',error.exception.code)
        finally:
            authority.finish()

    def test_physical_client_size_before_matcher_or_generation(self):
        provider=Mock(return_value=[{'target_id':'window'}])
        win=Mock()
        win._libraries.return_value=(Mock(),None)
        provider.check_scan_resolution.side_effect=lambda t: WindowsCaptureInputAdapter.check_scan_resolution(win,t)
        preflight, matcher=Mock(),Mock(return_value=[])
        service=ScannerSessionService(repository=Mock(),target_provider=provider,student_matcher=matcher,
            inventory_matcher=matcher,asset_status=lambda:{'ready':True},inventory_preflight=preflight)
        self.addCleanup(service.close)
        for kind,mode in [('student','single'),('student','full'),('inventory','single')]:
            for size in [(1600,900),(1276,718),(1280,720)]:
                with self.subTest(kind=kind,mode=mode,size=size):
                    win.client_size.return_value=size
                    win._fullscreen.return_value=False
                    previous=service._generation
                    if size==(1280,720):
                        result=service.start(kind,'window',student_scan_mode=mode)
                        service.wait(result['session_id'],2)
                    else:
                        with self.assertRaises(ScannerError) as failed:
                            service.start(kind,'window',student_scan_mode=mode)
                        self.assertEqual('unsupported_scan_resolution',failed.exception.code)
                        self.assertEqual(dict(width=size[0],height=size[1],fullscreen=False),failed.exception.details)
                        self.assertEqual(previous,service._generation)
        self.assertEqual(3,matcher.call_count)
        preflight.assert_called_once()
        win._fullscreen.return_value=True
        with self.assertRaises(ScannerError):
            service.start('student','window')
        win.client_size.side_effect=ScannerError('capture_failed','size unavailable')
        with self.assertRaises(ScannerError) as failed:
            service.start('student','window')
        self.assertEqual('capture_failed',failed.exception.code)

    def test_only_unique_equipment_suggestion_and_no_identification(self):
        with Image.new('RGB',(8,8)) as crop:
            for profile,choices,expected in [('equipment',['a'],True),('equipment',['a','b'],False),
                                            ('equipment',[],False),('ooparts',['a'],False)]:
                meta=dict(profile=profile,order_choices=choices)
                item=SimpleNamespace(answer_specimen={'unresolved_slots':{1:meta}, 'slot_crops':{1:crop},
                                                      'source_size':(1280,720)})
                row,=ScannerSessionService._unresolved_slots_wire(item)
                self.assertEqual(expected,'order_proposal' in row)
                self.assertNotIn('item_id',row)
                self.assertEqual(choices,row.get('order_choices', []))
                schema = json.loads((ROOT/'contracts/scanner-protocol-v1.schema.json').read_bytes())
                Draft202012Validator(schema['$defs']['unresolvedSlot']).validate(row)
                if expected:
                    self.assertEqual(dict(item_id='a',source='catalog_order'),row['order_proposal'])

    def test_start_snapshot_and_negotiation(self):
        provider = lambda: [{'target_id': 'window'}]
        service = ScannerSessionService(repository=Mock(), target_provider=provider,
            student_matcher=Mock(return_value=[]), inventory_matcher=Mock(return_value=[]),
            asset_status=lambda: {'ready': True})
        self.addCleanup(service.close)
        for kind in ('student', 'inventory'):
            with self.assertRaises(ScannerError):
                service.start(kind, 'window', input_policy='session_input_v1')
            result = service.start(kind, 'window', input_policy='session_input_v1', resume_effect_version=1)
            cursor = (result['session_id'], result['generation'])
            service.wait(cursor[0], 2)
            snapshot = service.snapshot(*cursor, include_diagnostics=True)
            self.assertEqual('session_input_v1', result['input_policy'])
            self.assertEqual(1, snapshot['resume_effect_version'])
            self.assertEqual('completed', snapshot['terminal'])
            self.assertIsNone(snapshot['input_section'])
            stats = snapshot['input_control_diagnostics']
            self.assertEqual((0, 0), (stats['approval_requests'], stats['approval_expirations']))
            self.assertNotIn('input_control_diagnostics', service.snapshot(*cursor))
        with self.assertRaises(ScannerError):
            service.start('tactical_lobby', 'window', input_policy='session_input_v1', resume_effect_version=1)

    def test_session_posts_only_verified_student_navigation(self):
        from core.cooperative_native import CooperativeNative
        from test_cooperative_native import Raw, Guard

        raw, guard = Raw(), Guard()
        raw.foreground = 2
        guard.desktop_idle_seconds = lambda: 4
        guard.start = lambda: True
        adapter = SimpleNamespace(_libraries=lambda: (raw, None), _checked_hwnd=lambda _: 1,
            _client=lambda *_: (100, 100), _guard=guard, _modifiers_clear=lambda _: True)
        router = CooperativeNative(adapter)
        c = self.control()
        self.addCleanup(c.session_input.finish)
        target = dict(_scanner_input_sections=c.session_input, _scanner_cancel=Event(),
                      _scanner_control=c, student_scan_mode='full')

        def move(adapter, target):
            port, _ = router.libraries(adapter._libraries())
            port.PostMessageW(1, 0x100, 0x27, 1)
            port.PostMessageW(1, 0x101, 0x27, 0)

        # This synthetic callback has no focus recovery or screen verification.
        with self.assertRaises(ScannerError) as blocked:
            router.execute(target, move, (), {}, physical=False)
        self.assertEqual('input_transition_unverified', blocked.exception.code)
        self.assertEqual([], raw.calls)
        raw.foreground = 1
        router.execute(target, move, (), {}, physical=False)
        self.assertEqual([('post', 0x100), ('post', 0x101)], raw.calls)
        self.assertEqual([], self.events)
        target['student_scan_mode'] = 'single'
        with self.assertRaises(ScannerError) as rejected:
            router.execute(target, move, (), {}, physical=False)
        self.assertEqual('input_transition_unverified', rejected.exception.code)
        self.assertEqual(2, len(raw.calls))

    def test_busy_precedes_size_check_and_unknown_fullscreen_preserves_size(self):
        provider = Mock(return_value=[{'target_id': 'window'}])
        release, entered = Event(), Event()

        def match(*_):
            entered.set()
            release.wait(2)
            return []

        preflight = Mock()
        service = ScannerSessionService(repository=Mock(), target_provider=provider,
            student_matcher=match, inventory_matcher=match, inventory_preflight=preflight,
            asset_status=lambda: {'ready': True})
        self.addCleanup(service.close)
        first = service.start('student', 'window')
        try:
            self.assertTrue(entered.wait(2))
            with self.assertRaises(ScannerError) as e:
                service.start('inventory', 'window')
            self.assertEqual('scanner_busy', e.exception.code)
            provider.check_scan_resolution.assert_called_once()
            preflight.assert_not_called()
        finally:
            release.set()
            service.wait(first['session_id'], 2)

        win = Mock()
        win._libraries.return_value = (Mock(), None)
        win.client_size.return_value = (1600, 900)
        win._fullscreen.return_value = None
        with self.assertRaises(ScannerError) as e:
            WindowsCaptureInputAdapter.check_scan_resolution(win, {})
        self.assertEqual(dict(width=1600, height=900, fullscreen=None), e.exception.details)

    def test_favorite_display_art_recipe(self):
        from core.ui_art_generation import DisplayArt

        rules, _ = DisplayArt(ROOT, ROOT/'backend/assets/ui/display-art-v1.json').rules()
        favorite = {k:v for k,v in rules.items() if k.startswith('assets/equipment_icons/favorite_')}
        self.assertEqual(69, len(favorite))
        self.assertEqual(69, len(set(favorite.values())))
        for address in favorite.values():
            self.assertRegex(address, r'^uis/01_common/40_gear/gear_icon_[0-9]+$')
        self.assertEqual('uis/01_common/40_gear/gear_icon_10000',
                         favorite['assets/equipment_icons/favorite_aru.png'])
