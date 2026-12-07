from copy import deepcopy
import json
import os
from datetime import datetime, timedelta, timezone
from pathlib import Path
import subprocess
import sys
from queue import Queue
import tempfile
from threading import Event, Thread
import time
import unittest

from jsonschema import Draft202012Validator
from referencing import Registry, Resource
from core.repository_store import JsonRepository, RepositoryError
from core.tutorial_dataset import tutorial_dataset
from core.tutorial_practice_store import TutorialPracticeStore
from core.tutorial_runtime import TutorialApplicationProtocol, build_tutorial_application
from core.application_protocol_v1 import ApplicationProtocolV1
from core.scanner_session import ScannerSessionService

MAIN = Path(__file__).resolve().parents[2]
CANDIDATE = Path(__file__).resolve().parents[2]


def snapshot(root):
    return {p.relative_to(root).as_posix(): p.read_bytes() for p in root.rglob('*')
            if p.is_file() and not p.name.endswith('.guard')}


class TutorialRuntimeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        schemas = {p.name: json.loads(p.read_bytes()) for p in (MAIN / 'contracts').glob('*.schema.json')}
        schemas.update({p.name: json.loads(p.read_bytes()) for p in (CANDIDATE / 'contracts').glob('*.schema.json')})
        registry = Registry().with_resources((s['$id'], Resource.from_contents(s)) for s in schemas.values())
        cls.validators = {k: Draft202012Validator(s, registry=registry) for k, s in schemas.items()}

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='ba-tutorial-owned-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.real = JsonRepository(self.root)
        self.origin = self.real.create_profile('실제 계정', 'real-origin')['profile']['profile_id']
        self.real.update_students(self.origin, tutorial_dataset()['previous_students'][:1], 0, 'private-current')
        self.original = {key: raw for key, raw in snapshot(self.root).items() if not key.endswith('.guard')}
        self.apps = []
        self.app = self.build()

    def build(self, **kwargs):
        app = TutorialApplicationProtocol(storage_root=self.root, **kwargs)
        self.apps.append(app)
        self.addCleanup(app.close)
        return app

    def call(self, method, payload=None, *, app=None):
        response = (app or self.app).handle({'protocol': 1, 'id': 'r1', 'type': 'request', 'method': method,
                                           'payload': payload if payload is not None else {}})
        if method.startswith('repository.practice.'):
            self.validators['tutorial-practice-v1.schema.json'].validate(response)
        elif method.startswith('scanner.'):
            self.validators['scanner-protocol-v1.schema.json'].validate(response)
        elif method in {'repository.profile.current', 'repository.profile.list'}:
            self.validators['repository-protocol-v1.schema.json'].validate(response)
        return response['payload']

    def create(self, key='create'):
        result = self.call('repository.practice.create', {'origin_profile_id': self.origin,
            'expected_origin_revision': self.real.get_state(self.origin)['revision'], 'idempotency_key': key})
        self.assertNotIn('error', result, result)
        return result['practice']

    def mutate(self, method, practice, key, **extra):
        return self.call('repository.practice.' + method, {'profile_id': practice['profile_id'],
            'expected_revision': practice['revision'], 'idempotency_key': key, **extra})

    def assert_real_unchanged(self):
        current = snapshot(self.root)
        self.assertEqual({key: current.get(key) for key in self.original}, self.original)
        self.assertEqual([p['profile_id'] for p in self.real.list_profiles()['profiles']], [self.origin])

    def test_create_fixed_seed_and_strict_contract_without_real_runtime(self):
        self.app.close()
        app = self.build(real_factory=lambda: self.fail('native application must remain lazy'))
        self.app = app
        practice = self.create()
        self.assertEqual(practice['revision'], 2)
        state = self.call('repository.state.get', {'profile_id': practice['profile_id']})
        self.assertEqual(state['students'], tutorial_dataset()['previous_students'])
        self.assertEqual(len(state['inventory']['entries']), 10)
        self.assertEqual(state['goals']['goals'], [])
        current = self.call('repository.profile.current')['profile']
        self.assertTrue(current['is_practice'])
        self.assertEqual(current['profile_id'], practice['profile_id'])
        listed = self.call('repository.profile.list')
        self.assertEqual([p['profile_id'] for p in listed['profiles']], [self.origin])
        self.assertFalse(listed['profiles'][0]['selected'])
        history = self.call('repository.history.summary', {'profile_ids': [practice['profile_id']]})['profiles'][0]
        self.assertEqual(history['total_event_count'], 2)
        self.assertEqual(history['total_scan_session_count'], 1)
        recorded = datetime.fromisoformat(history['last_scan_at'].replace('Z', '+00:00'))
        self.assertLess(recorded, datetime.now(timezone.utc) - timedelta(hours=23))
        self.assertGreater(recorded, datetime.now(timezone.utc) - timedelta(hours=25))
        scenarios = self.call('repository.scenario.list', {'profile_id': practice['profile_id']})
        self.assertEqual(len(scenarios['scenarios']), 1)
        validator = Draft202012Validator(json.loads((MAIN / 'contracts/tutorial-practice-v1.schema.json').read_text(encoding='utf-8')))
        wire = app.handle({'protocol': 1, 'id': 'r2', 'type': 'request', 'method': 'repository.practice.current', 'payload': {}})
        validator.validate(wire)
        self.assert_real_unchanged()

    def test_complete_request_idempotency_and_revision_validation(self):
        practice = self.create()
        payload = {'origin_profile_id': self.origin, 'expected_origin_revision': 1, 'idempotency_key': 'create'}
        first = self.call('repository.practice.create', payload)
        self.real.rename_profile(self.origin, '이름 변경', 1, 'rename')
        self.assertEqual(first, self.call('repository.practice.create', payload))
        self.assertEqual(self.call('repository.practice.create', {**payload, 'expected_origin_revision': 2})['error']['code'], 'idempotency_conflict')
        self.assertEqual(self.call('repository.practice.create', {**payload, 'idempotency_key': 'different'})['error']['code'], 'practice_session_active')
        for value in (True, -1, 1.0):
            with self.subTest(value=value):
                self.assertEqual(self.mutate('reset', {**practice, 'revision': value}, 'bad')['error']['code'], 'invalid_payload')
        self.assertEqual(self.mutate('end', practice, 'wrong-reason', reason='erase-all')['error']['code'], 'invalid_payload')

    def test_reset_replaces_only_owned_tree_and_invalidates_old_sessions(self):
        practice = self.create()
        session = self.start(practice)
        self.app._practice().scanner_service.wait(session['session_id'])
        path = self.app.store._path(self.app.store.state['active'])
        for relative in ('recognition_samples/user.json', 'replay/cache.bin', 'tactical-share/example.json'):
            item = path / relative
            item.parent.mkdir(parents=True, exist_ok=True)
            item.write_bytes(b'owned synthetic cache')
        changed = self.call('repository.students.update', {'profile_id': practice['profile_id'], 'expected_revision': practice['revision'],
            'idempotency_key': 'change', 'students': []})
        practice['revision'] = changed['revision']
        reset = self.mutate('reset', practice, 'reset')
        self.assertNotIn('error', reset, reset)
        self.assertEqual(reset['practice']['revision'], practice['revision'] + 2)
        self.assertEqual(reset, self.mutate('reset', practice, 'reset'))
        self.assertFalse(path.exists())
        stale = self.call('scanner.session.snapshot', session)
        self.assertEqual(stale['error']['code'], 'practice_profile_required')
        state = self.call('repository.state.get', {'profile_id': practice['profile_id']})
        self.assertEqual(state['students'], tutorial_dataset()['previous_students'])
        self.assert_real_unchanged()

    def test_end_and_restart_cleanup_every_owned_bucket(self):
        practice = self.create()
        path = self.app.store._path(self.app.store.state['active'])
        (path / 'private-synthetic-local-cache').write_bytes(b'owned')
        ended = self.mutate('end', practice, 'end', reason='completed')
        self.assertEqual(ended['selected_profile_id'], self.origin)
        self.assertFalse(path.exists())
        self.assertEqual(ended, self.mutate('end', practice, 'end', reason='completed'))
        self.assertIsNone(self.call('repository.practice.current')['practice'])
        practice = self.create('next')
        orphan = self.app.store._path(self.app.store.state['active'])
        self.app.close()
        app = self.build()
        self.assertIsNone(self.call('repository.practice.current', app=app)['practice'])
        self.assertFalse(orphan.exists())
        self.assert_real_unchanged()

    def test_recover_receipt_survives_restart_and_changed_key_conflicts(self):
        practice = self.create()
        result = self.call('repository.practice.recover', {'idempotency_key': 'recover'})
        self.assertEqual(result['removed_profile_ids'], [practice['profile_id']])
        self.app.close()
        app = self.build()
        self.assertEqual(result, self.call('repository.practice.recover', {'idempotency_key': 'recover'}, app=app))
        self.assert_real_unchanged()

    def test_foreign_marker_blocks_cleanup_without_deleting_any_owned_bytes(self):
        practice = self.create()
        path = self.app.store._path(self.app.store.state['active'])
        (path / 'owner.json').write_text('{"owner":"ordinary-account"}', encoding='utf-8')
        before = snapshot(path)
        error = self.mutate('end', practice, 'end', reason='dismissed')['error']
        self.assertEqual(error['code'], 'practice_cleanup_failed')
        self.assertEqual(snapshot(path), before)
        self.assert_real_unchanged()

    def test_cleanup_failure_is_durable_and_retry_finishes_original_response(self):
        practice = self.create()
        self.app.store.fault = lambda stage: (_ for _ in ()).throw(OSError('private path must not leak')) if stage == 'before_cleanup' else None
        result = self.mutate('end', practice, 'end', reason='dismissed')
        self.assertEqual(result['error']['code'], 'practice_cleanup_failed')
        self.assertNotIn('private path', json.dumps(result))
        self.assertIsNotNone(json.loads((self.app.store.home / 'registry.json').read_text())['intent'])
        self.app.store.fault = lambda stage: None
        done = self.mutate('end', practice, 'end', reason='dismissed')
        self.assertEqual(done['deleted_profile_id'], practice['profile_id'])
        self.assertIsNone(self.call('repository.practice.current')['practice'])
        self.assert_real_unchanged()

    def test_active_process_cannot_be_recovered_by_second_owner(self):
        self.create()
        with self.assertRaises((OSError, RepositoryError)):
            TutorialPracticeStore(self.root)
        self.assert_real_unchanged()

    def test_idle_normal_backends_do_not_reserve_a_practice_lease(self):
        second = self.build()
        for app in (self.app, second):
            self.assertIsNone(app.store._descriptor)
            self.assertEqual(self.call('repository.profile.current', app=app)['profile']['profile_id'], self.origin)
        self.create()
        result = self.call('repository.practice.create', {'origin_profile_id': self.origin,
            'expected_origin_revision': 1, 'idempotency_key': 'other-process'}, app=second)
        self.assertEqual(result['error']['code'], 'practice_session_active')
        self.assert_real_unchanged()

    def start(self, practice, kind='student', **extra):
        payload = {'scan_kind': kind, 'target_id': 'tutorial:1280x720', 'profile_id': practice['profile_id']}
        payload.update({'student_scan_mode': 'full'} if kind == 'student' else {'inventory_scan_profile': 'tech_notes'})
        payload.update(extra)
        result = self.call('scanner.session.start', payload)
        self.assertNotIn('error', result, result)
        return {key: result[key] for key in ('session_id', 'generation')}

    def test_virtual_targets_and_cross_profile_start_guards(self):
        normal = self.call('scanner.session.start', {'scan_kind': 'student', 'target_id': 'tutorial:1280x720', 'profile_id': self.origin})
        self.assertEqual(normal['error']['code'], 'practice_profile_required')
        practice = self.create()
        targets = self.call('scanner.target.list')['targets']
        self.assertEqual(len(targets), 1)
        self.assertEqual(targets[0]['game'], 'blue_archive')
        self.assertFalse(targets[0]['foreground'])
        for payload in ({'scan_kind': 'student', 'target_id': 'native-window', 'profile_id': practice['profile_id']},
                        {'scan_kind': 'student', 'target_id': 'tutorial:1280x720'},
                        {'scan_kind': 'student', 'target_id': 'tutorial:1280x720', 'profile_id': self.origin}):
            self.assertEqual(self.call('scanner.session.start', payload)['error']['code'], 'practice_profile_required')
        mixed = self.call('repository.history.summary', {'profile_ids': [practice['profile_id'], self.origin]})
        self.assertEqual(mixed['error']['code'], 'practice_profile_required')
        self.assert_real_unchanged()

    def test_student_replay_uses_existing_events_review_commit_and_history(self):
        practice = self.create()
        events = []
        self.app.bind_event_sink(events.append)
        session = self.start(practice)
        scanner = self.app._practice().scanner_service
        scanner.wait(session['session_id'])
        snapshot_result = self.call('scanner.session.snapshot', session)
        candidates = snapshot_result['candidates']
        self.assertEqual(len(candidates), 9)
        self.assertEqual(sum(c['review_required'] for c in candidates), 2)
        self.assertEqual([e['payload']['sequence'] for e in events], list(range(1, len(events) + 1)))
        self.assertEqual(sum(e['payload']['event_kind'] == 'terminal' for e in events), 1)
        for event in events:
            self.validators['scanner-protocol-v1.schema.json'].validate(event)
        yuuka = next(c for c in candidates if c['payload']['student_id'] == 'yuuka')
        self.assertTrue(any('crop_png_base64' in e.get('details', {}) for e in yuuka['evidence']))
        candidate = candidates[0]
        commit = {**session, 'candidate_id': candidate['candidate_id'], 'candidate_revision': candidate['revision'],
                  'profile_id': self.origin, 'expected_repository_revision': 1, 'idempotency_key': 'cross'}
        self.assertEqual(self.call('scanner.candidate.commit', commit)['error']['code'], 'practice_profile_required')
        commit.update(profile_id=practice['profile_id'], expected_repository_revision=practice['revision'], idempotency_key='own')
        result = self.call('scanner.candidate.commit', commit)
        self.assertNotIn('error', result, result)
        self.assertEqual(result, self.call('scanner.candidate.commit', commit))
        history = self.call('repository.history.summary', {'profile_ids': [practice['profile_id']]})['profiles'][0]
        self.assertEqual(history['total_event_count'], 3)
        self.assert_real_unchanged()

    def test_inventory_partial_approval_54_then_56_and_four_nulls(self):
        practice = self.create()
        sessions = {}
        candidates = {}
        revision = practice['revision']
        for kind in ('tech_notes', 'tactical_bd'):
            session = self.start(practice, 'inventory', inventory_scan_profile=kind)
            self.app._practice().scanner_service.wait(session['session_id'])
            candidate = self.call('scanner.session.snapshot', session)['candidates'][0]
            self.assertEqual(len(candidate['payload']['entries']), 30)
            self.assertEqual(sum(e['quantity'] is None for e in candidate['payload']['entries']), 2)
            approved = [e['entry'] for e in tutorial_dataset()['inventory_examples'][kind] if e['suggested_approval']]
            candidate = self.review(session, candidate, {'version': 1,
                'catalog_revision': candidate['payload']['catalog_revision'], 'entries': approved})
            result = self.commit(session, candidate, practice, revision, kind)
            self.assertNotIn('error', result, result)
            revision = result['revision']
            sessions[kind], candidates[kind] = session, candidate
        state = self.call('repository.state.get', {'profile_id': practice['profile_id']})
        self.assertEqual(len(state['inventory']['entries']), 54)
        review = self.call('repository.inventory.review.get', {'profile_id': practice['profile_id']})
        self.assertEqual(len(review['needs_review_keys']), 6)
        candidate = candidates['tech_notes']
        entries = [e['entry'] for e in tutorial_dataset()['inventory_examples']['tech_notes'] if e['entry']['quantity'] is not None]
        candidate = self.review(sessions['tech_notes'], candidate, {**candidate['payload'], 'entries': entries})
        result = self.commit(sessions['tech_notes'], candidate, practice, revision, 'approve-two')
        self.assertNotIn('error', result, result)
        state = self.call('repository.state.get', {'profile_id': practice['profile_id']})
        self.assertEqual(len(state['inventory']['entries']), 56)
        review = self.call('repository.inventory.review.get', {'profile_id': practice['profile_id']})
        self.assertEqual(len(review['needs_review_keys']), 4)
        self.assert_real_unchanged()

    def review(self, session, candidate, payload):
        result = self.call('scanner.candidate.review', {**session, 'candidate_id': candidate['candidate_id'],
            'expected_candidate_revision': candidate['revision'], 'candidate_payload': payload,
            'approve': True, 'reason': 'approved_in_inventory_page'})
        self.assertNotIn('error', result, result)
        return result['candidate']

    def commit(self, session, candidate, practice, revision, key):
        return self.call('scanner.candidate.commit', {**session, 'candidate_id': candidate['candidate_id'],
            'candidate_revision': candidate['revision'], 'profile_id': practice['profile_id'],
            'expected_repository_revision': revision, 'idempotency_key': key})

    def test_pause_resume_cancel_preserves_existing_control_wire(self):
        entered, release_step = Event(), Event()
        def step(kind, index, target):
            if index == 0:
                entered.set()
                self.assertTrue(release_step.wait(3))
        self.app.close()
        self.app = self.build(replay_step=step)
        practice = self.create()
        session = self.start(practice)
        self.assertTrue(entered.wait(3))
        self.assertTrue(self.call('scanner.session.pause', session)['accepted'])
        release_step.set()
        deadline = time.monotonic() + 3
        while self.call('scanner.session.snapshot', session)['control_state'] != 'paused':
            self.assertLess(time.monotonic(), deadline)
            time.sleep(0.01)
        self.assertTrue(self.call('scanner.session.resume', session)['accepted'])
        self.app._practice().scanner_service.wait(session['session_id'])
        ended = self.call('scanner.session.snapshot', session)
        self.assertEqual(ended['terminal'], 'completed')
        self.assertEqual(sum(e['payload']['event_kind'] == 'paused' for e in ended['events']), 1)
        self.assertEqual(sum(e['payload']['event_kind'] == 'resumed' for e in ended['events']), 1)
        entered.clear(); release_step.clear()
        session = self.start(practice)
        self.assertTrue(entered.wait(3))
        self.assertTrue(self.call('scanner.session.cancel', session)['accepted'])
        release_step.set()
        self.app._practice().scanner_service.wait(session['session_id'])
        ended = self.call('scanner.session.snapshot', session)
        self.assertEqual(ended['terminal'], 'cancelled')
        self.assertEqual(sum(e['payload']['event_kind'] == 'terminal' for e in ended['events']), 1)
        self.assert_real_unchanged()

    def test_real_session_review_cannot_be_used_while_practice_selected(self):
        self.app.close()
        scanner = ScannerSessionService(target_provider=lambda: [{'target_id': 'synthetic-real-port', 'status': 'ready'}],
            student_matcher=lambda *args: [{'payload': tutorial_dataset()['previous_students'][0]}],
            inventory_matcher=lambda *args: [], repository=self.real, asset_status=lambda: {'ready': True})
        self.app = self.build(real_factory=lambda: ApplicationProtocolV1(storage_root=self.root, scanner_service=scanner))
        start = self.call('scanner.session.start', {'scan_kind': 'student', 'target_id': 'synthetic-real-port', 'profile_id': self.origin})
        scanner.wait(start['session_id'])
        session = {key: start[key] for key in ('session_id', 'generation')}
        candidate = self.call('scanner.session.snapshot', session)['candidates'][0]
        practice = self.create()
        error = self.call('scanner.candidate.review', {**session, 'candidate_id': candidate['candidate_id'],
            'expected_candidate_revision': 1, 'candidate_payload': candidate['payload'], 'approve': True, 'reason': 'cross'})['error']
        self.assertEqual(error['code'], 'practice_profile_required')
        self.assert_real_unchanged()

    def test_real_profiles_cannot_set_practice_flag_or_use_normal_delete(self):
        practice = self.create()
        result = self.call('repository.profile.create', {'display_name': 'fake', 'idempotency_key': 'fake', 'is_practice': True})
        self.assertEqual(result['error']['code'], 'invalid_payload')
        result = self.call('repository.profile.delete', {'profile_id': practice['profile_id'], 'expected_revision': 1, 'idempotency_key': 'delete'})
        self.assertEqual(result['error']['code'], 'practice_profile_required')
        self.assert_real_unchanged()

    def test_origin_selection_and_missing_origin_never_recreate_it(self):
        other = self.real.create_profile('두 번째 실제 계정', 'second')['profile']['profile_id']
        before = self.real._profile_path(other).read_bytes()
        result = self.call('repository.practice.create', {'origin_profile_id': other, 'expected_origin_revision': 0, 'idempotency_key': 'create'})
        ended = self.mutate('end', result['practice'], 'end', reason='dismissed')
        self.assertEqual(ended['selected_profile_id'], other)
        self.assertEqual(before, self.real._profile_path(other).read_bytes())
        self.assertEqual(self.real.list_profiles()['selected_profile_id'], other)
        practice = self.create('missing-origin')
        self.real.delete_profile(self.origin, 1, 'explicit-test-delete')
        ended = self.mutate('end', practice, 'end-missing', reason='completed')
        self.assertEqual(ended['selected_profile_id'], other)
        self.assertFalse(self.real._profile_path(self.origin).exists())

    def test_crash_after_marker_or_seed_is_recovered_by_new_process(self):
        self.app.close()
        for stage in ('after_mkdir', 'after_owner', 'after_seed'):
            with self.subTest(stage=stage):
                program = '''
import os, sys
from pathlib import Path
from core.tutorial_practice_store import TutorialPracticeStore
root, origin, stage = sys.argv[1:]
store = TutorialPracticeStore(Path(root), fault=lambda point: os._exit(71) if point == stage else None)
store.call('repository.practice.create', {'origin_profile_id': origin, 'expected_origin_revision': 1, 'idempotency_key': stage})
'''
                result = subprocess.run([sys.executable, '-c', program, str(self.root), self.origin, stage],
                    env={**os.environ, 'PYTHONUTF8': '1'}, capture_output=True, timeout=10)
                self.assertEqual(result.returncode, 71, result.stderr.decode('utf-8', errors='replace'))
                app = self.build()
                self.assertIsNone(self.call('repository.practice.current', app=app)['practice'])
                self.assertEqual(list((app.store.home / 'owned').iterdir()), [])
                app.close()
        self.assert_real_unchanged()

    def test_crash_after_delete_before_receipt_publication_retains_original_end(self):
        self.app.close()
        program = '''
import os, sys
from pathlib import Path
from core.tutorial_practice_store import TutorialPracticeStore
root, origin = sys.argv[1:]
store = TutorialPracticeStore(Path(root))
practice = store.call('repository.practice.create', {'origin_profile_id': origin, 'expected_origin_revision': 1, 'idempotency_key': 'crash-create'})['practice']
store.fault = lambda point: os._exit(72) if point == 'after_cleanup' else None
store.call('repository.practice.end', {'profile_id': practice['profile_id'], 'expected_revision': practice['revision'], 'idempotency_key': 'crash-end', 'reason': 'dismissed'})
'''
        process = subprocess.run([sys.executable, '-c', program, str(self.root), self.origin],
            capture_output=True, timeout=10, env=os.environ.copy())
        self.assertEqual(process.returncode, 72, process.stderr.decode('utf-8', errors='replace'))
        registry = json.loads((self.root / 'tutorial-practice/registry.json').read_text())
        pending = registry['intent']
        app = self.build()
        response = self.call(pending['request']['method'], pending['request']['payload'], app=app)
        self.assertEqual(response, pending['response'])
        self.assertIsNone(self.call('repository.practice.current', app=app)['practice'])
        self.assertEqual(list((self.root / 'tutorial-practice/owned').iterdir()), [])
        self.assert_real_unchanged()

    def test_junction_escape_blocks_before_deleting_files_or_touching_target(self):
        practice = self.create()
        path = self.app.store._path(self.app.store.state['active'])
        outside = self.root / 'ordinary-cache'
        outside.mkdir()
        (outside / 'keep.bin').write_bytes(b'ordinary account bytes')
        link = path / 'unsafe-link'
        command = "$null = New-Item -ItemType Junction -Path $env:BA_X4_LINK -Target $env:BA_X4_TARGET"
        process = subprocess.run(['powershell', '-NoProfile', '-Command', command], capture_output=True,
            env={**os.environ, 'BA_X4_LINK': str(link), 'BA_X4_TARGET': str(outside)}, timeout=10)
        self.assertEqual(process.returncode, 0, process.stderr.decode('utf-8', errors='replace'))
        try:
            profile_bytes = JsonRepository(path)._profile_path(practice['profile_id']).read_bytes()
            result = self.mutate('end', practice, 'unsafe-end', reason='dismissed')
            self.assertEqual(result['error']['code'], 'practice_cleanup_failed')
            self.assertEqual((outside / 'keep.bin').read_bytes(), b'ordinary account bytes')
            self.assertEqual(JsonRepository(path)._profile_path(practice['profile_id']).read_bytes(), profile_bytes)
        finally:
            os.rmdir(link)  # Remove only the verified junction, never its target.
        self.assert_real_unchanged()

    def test_unregistered_owned_directory_is_preserved_and_blocks_exposure(self):
        self.app.close()
        unknown = self.root / 'tutorial-practice/owned/unknown-ordinary-state'
        unknown.mkdir(parents=True)
        (unknown / 'keep.bin').write_bytes(b'must not delete')
        app = build_tutorial_application(storage_root=self.root)
        self.assertTrue(app.startup_blocked)
        response = app.handle({'protocol': 1, 'id': 'blocked', 'type': 'request',
            'method': 'repository.profile.list', 'payload': {}})
        self.validators['startup-practice-v1.schema.json'].validate(response)
        self.assertEqual((unknown / 'keep.bin').read_bytes(), b'must not delete')
        self.assert_real_unchanged()

    def test_old_end_with_new_key_does_not_remove_a_new_practice(self):
        first = self.create()
        self.mutate('end', first, 'end-first', reason='completed')
        second = self.create('second')
        ended = self.mutate('end', first, 'new-end-key', reason='completed')
        self.assertTrue(ended['already_deleted'])
        self.assertEqual(ended['selected_profile_id'], second['profile_id'])
        self.assertEqual(self.call('repository.practice.current')['practice'], second)
        self.assert_real_unchanged()

    def test_invalid_session_values_receive_errors_instead_of_native_fallback(self):
        self.create()
        for value in ([], {}, None, 4):
            result = self.call('scanner.session.snapshot', {'session_id': value, 'generation': 1})
            self.assertEqual(result['error']['code'], 'invalid_payload')
        self.assertIsNone(self.app._real_app)

    def test_real_stdio_process_startup_recovers_orphan_and_preserves_origin(self):
        self.app.close()
        response = self.process([('repository.practice.create', {'origin_profile_id': self.origin,
            'expected_origin_revision': 1, 'idempotency_key': 'process-create'})])
        practice = response[0]['payload']['practice']
        response = self.process([('repository.practice.current', {}), ('repository.profile.current', {})])
        self.assertIsNone(response[0]['payload']['practice'])
        self.assertEqual(response[1]['payload']['profile']['profile_id'], self.origin)
        self.assertEqual(list((self.root / 'tutorial-practice/owned').iterdir()), [])
        self.assert_real_unchanged()

    def test_real_stdio_startup_cleanup_failure_exposes_only_safe_global_error(self):
        practice = self.create()
        path = self.app.store._path(self.app.store.state['active'])
        self.app.close()
        (path / 'owner.json').write_text('{"foreign":"ordinary-account"}', encoding='utf-8')
        before = snapshot(path)
        methods = ('repository.profile.list', 'planning.student.catalog', 'scanner.target.list', 'assets.prepare.status')
        responses = self.process([(method, {}) for method in methods])
        for response in responses:
            self.validators['startup-practice-v1.schema.json'].validate(response)
            self.validators['protocol-error-v1.schema.json'].validate(response)
            self.assertEqual(response['payload']['error']['code'], 'practice_cleanup_failed')
            self.assertNotIn(str(self.root), json.dumps(response))
        self.assertEqual(before, snapshot(path))
        self.assert_real_unchanged()

    def test_actual_jsonl_virtual_scan_commit_reset_and_end_without_native_factory(self):
        self.app.close()
        program = '''
import core.backend_process as process
def forbidden(*args, **kwargs):
    raise AssertionError('native scanner factory must not run for tutorial')
process.build_scanner_service = forbidden
process.main()
'''
        process = subprocess.Popen([sys.executable, '-c', program], stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding='utf-8',
            env={**os.environ, 'BA_PLANNER_STORAGE_ROOT': str(self.root), 'BA_PLANNER_DISABLE_GAME_DISCOVERY': '1'})
        self.addCleanup(lambda: process.kill() if process.poll() is None else None)
        queue, events = Queue(), []
        def read():
            for line in process.stdout:
                queue.put(json.loads(line))
        reader = Thread(target=read, daemon=True)
        reader.start()
        count = 0
        def request(method, payload):
            nonlocal count
            count += 1
            request_id = str(count)
            process.stdin.write(json.dumps({'protocol': 1, 'id': request_id, 'type': 'request',
                'method': method, 'payload': payload}) + '\n')
            process.stdin.flush()
            while True:
                message = queue.get(timeout=10)
                if message['type'] == 'event':
                    events.append(message)
                    continue
                self.assertEqual(message['id'], request_id)
                self.assertEqual(message['method'], method)
                self.assertNotIn('error', message['payload'], message)
                return message['payload']
        try:
            practice = request('repository.practice.create', {'origin_profile_id': self.origin,
                'expected_origin_revision': 1, 'idempotency_key': 'jsonl-create'})['practice']
            result = request('scanner.session.start', {'scan_kind': 'student', 'target_id': 'tutorial:1280x720',
                'profile_id': practice['profile_id'], 'student_scan_mode': 'full'})
            session = {key: result[key] for key in ('session_id', 'generation')}
            while not any(e['payload']['event_kind'] == 'terminal' for e in events):
                events.append(queue.get(timeout=10))
            snapshot_result = request('scanner.session.snapshot', session)
            candidate = snapshot_result['candidates'][0]
            committed = request('scanner.candidate.commit', {**session, 'candidate_id': candidate['candidate_id'],
                'candidate_revision': candidate['revision'], 'profile_id': practice['profile_id'],
                'expected_repository_revision': practice['revision'], 'idempotency_key': 'jsonl-commit'})
            reset = request('repository.practice.reset', {'profile_id': practice['profile_id'],
                'expected_revision': committed['revision'], 'idempotency_key': 'jsonl-reset'})['practice']
            self.assertEqual(reset['revision'], committed['revision'] + 2)
            ended = request('repository.practice.end', {'profile_id': practice['profile_id'],
                'expected_revision': reset['revision'], 'idempotency_key': 'jsonl-end', 'reason': 'completed'})
            self.assertEqual(ended['selected_profile_id'], self.origin)
            process.stdin.close()
            self.assertEqual(process.wait(timeout=10), 0)
            reader.join(1)
            self.assertEqual(process.stderr.read(), '')
        finally:
            if process.poll() is None:
                process.kill()
                process.wait(timeout=10)
            for stream in (process.stdin, process.stdout, process.stderr):
                if not stream.closed:
                    stream.close()
        for event in events:
            self.validators['scanner-protocol-v1.schema.json'].validate(event)
        self.assertEqual(sum(e['payload']['event_kind'] == 'terminal' for e in events), 1)
        self.assert_real_unchanged()

    def process(self, calls):
        rows = [{'protocol': 1, 'id': str(index), 'type': 'request', 'method': method, 'payload': payload}
                for index, (method, payload) in enumerate(calls)]
        result = subprocess.run([sys.executable, '-m', 'core.backend_process'],
            input=''.join(json.dumps(row) + '\n' for row in rows), text=True, encoding='utf-8',
            capture_output=True, timeout=10,
            env={**os.environ, 'BA_PLANNER_STORAGE_ROOT': str(self.root), 'BA_PLANNER_DISABLE_GAME_DISCOVERY': '1'})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn(str(self.root), result.stderr)
        responses = [json.loads(line) for line in result.stdout.splitlines() if line.strip()]
        self.assertEqual(len(responses), len(calls), result.stderr)
        for request, response in zip(rows, responses):
            self.assertEqual(response['id'], request['id'])
            self.assertEqual(response['method'], request['method'])
        return responses
