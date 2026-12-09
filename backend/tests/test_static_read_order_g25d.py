"""㉕-d B2 (MMC, CM 2026-12-08 23:15): the start-loaded catalog reads answer beside a slow discovery read.

12-08 21:03 (user record): assets.prepare.status took over 10 s during preparation, and planning.student.catalog
and then repository.profile.list queued behind it. Through the installed JSONL entry point (the same synthetic
backend as test_profile_discovery_order), a held discovery read no longer holds planning.student.catalog or
planning.inventory.catalog with an empty payload. A non-empty payload or a reused id stays a FIFO barrier, and a
selected tutorial account reads the same student list.
"""
import json
import os
from pathlib import Path
from queue import Empty, Queue
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread
from time import monotonic, sleep
import unittest

from core.repository_store import JsonRepository


def fixture(root):
    from unittest.mock import patch
    from core import backend_process, user_state_migration
    from core.application_protocol_v1 import ApplicationProtocolV1
    from core.tutorial_runtime import TutorialApplicationProtocol

    class Scanner:
        def set_event_sink(self, sink):
            pass

        def recognition_status(self):
            (root / 'entered').touch()
            deadline = monotonic() + 30
            while not (root / 'release').exists():
                if monotonic() >= deadline:
                    raise RuntimeError('test verification was not released')
                sleep(.01)
            return {'ready': False, 'missing': [], 'corrupt': ['synthetic-template']}

        def targets(self):
            self.recognition_status()
            return []

        def close(self):
            (root / 'closed').touch()

    def build():
        return TutorialApplicationProtocol(storage_root=root / 'data', real_factory=lambda:
            ApplicationProtocolV1(storage_root=root / 'data', scanner_service=Scanner()))

    with patch.object(backend_process, '_build_application', build), patch.object(
            user_state_migration, 'ensure_default_user_root', lambda **kwargs: None):
        backend_process.main()


def wire(method, **payload):
    return dict(protocol=1, type='request', id='x', method=method, payload=payload)


class StaticReadRuleTests(unittest.TestCase):
    def test_only_the_two_empty_catalog_reads_are_static(self):
        from core.protocol_envelope_v1 import is_static_read  # here, so a tree without B2 still runs the order tests
        self.assertTrue(is_static_read(wire('planning.student.catalog')))
        self.assertTrue(is_static_read(wire('planning.inventory.catalog')))
        self.assertFalse(is_static_read(wire('planning.student.catalog', extra=1)))
        self.assertFalse(is_static_read(wire('planning.inventory.catalog', extra=1)))
        for method in ('repository.profile.list', 'assets.prepare.status', 'scanner.target.list',
                       'repository.profile.rename', 'repository.practice.create'):
            self.assertFalse(is_static_read(wire(method)), method)


class StaticReadOrderTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.profile = JsonRepository(self.root / 'data').create_profile('First', 'seed')['profile']
        script = Path(__file__).resolve()
        env = {**os.environ, 'PYTHONPATH': str(script.parents[1]), 'PYTHONIOENCODING': 'utf-8'}
        self.child = subprocess.Popen([sys.executable, '-B', '-X', 'utf8', str(script), '--fixture', temp.name],
            cwd=script.parents[1], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, text=True, encoding='utf-8')
        self.lines = Queue()
        self.reader = Thread(target=self.read_lines, daemon=True)
        self.reader.start()
        self.addCleanup(self.finish)

    def read_lines(self):
        for line in self.child.stdout:
            self.lines.put(json.loads(line))

    def finish(self):
        (self.root / 'release').touch()
        if not self.child.stdin.closed:
            self.child.stdin.close()
        try:
            self.child.wait(timeout=15)
        except subprocess.TimeoutExpired:
            self.child.kill()
            self.child.wait(timeout=5)
            self.fail('synthetic backend did not shut down')
        finally:
            self.reader.join(timeout=3)
            self.child.stdout.close()
            errors = self.child.stderr.read()
            self.child.stderr.close()
        self.assertEqual(self.child.returncode, 0, errors)

    def send(self, key, method, **payload):
        message = dict(protocol=1, type='request', id=key, method=method, payload=payload)
        self.child.stdin.write(json.dumps(message) + '\n')
        self.child.stdin.flush()

    def receive(self, timeout=10):
        try:
            return self.lines.get(timeout=timeout)
        except Empty:
            self.fail('no correlated response before timeout')

    def hold(self):
        self.send('native', 'scanner.recognition.status')
        deadline = monotonic() + 10
        while not (self.root / 'entered').exists():
            if self.child.poll() is not None or monotonic() >= deadline:
                self.fail('scanner verification did not start')
            sleep(.01)

    def test_catalog_reads_answer_before_the_slow_verification_is_released(self):
        self.hold()
        self.send('assets', 'assets.prepare.status')
        self.send('students', 'planning.student.catalog')
        self.send('items', 'planning.inventory.catalog')
        self.send('list', 'repository.profile.list')
        answers = {}
        for _ in range(3):
            response = self.receive()
            answers[response['id']] = response['payload']
        self.assertEqual(set(answers), {'students', 'items', 'list'})
        self.assertFalse((self.root / 'release').exists())
        for key, payload in answers.items():
            self.assertNotIn('error', payload, key)
        self.assertEqual(answers['students']['sort'], 'display_name_then_id')
        self.assertTrue(answers['students']['students'])
        self.assertEqual(answers['items']['sort'], 'profile_order')
        self.assertTrue(answers['items']['items'])
        (self.root / 'release').touch()
        self.assertEqual(self.receive()['id'], 'native')
        unavailable = self.receive()
        self.assertEqual(unavailable['id'], 'assets')
        self.assertEqual(unavailable['payload']['error']['code'], 'asset_prepare_unavailable')

    def test_non_empty_catalog_payload_stays_a_barrier(self):
        self.hold()
        self.send('students', 'planning.student.catalog', extra='invalid')
        with self.assertRaises(Empty):
            self.lines.get(timeout=.3)
        (self.root / 'release').touch()
        self.assertEqual(self.receive()['id'], 'native')
        refused = self.receive()
        self.assertEqual(refused['id'], 'students')
        self.assertEqual(refused['payload']['error']['code'], 'invalid_payload')

    def test_reused_id_stays_a_barrier(self):
        self.hold()
        self.send('native', 'planning.student.catalog')
        with self.assertRaises(Empty):
            self.lines.get(timeout=.3)
        (self.root / 'release').touch()
        self.assertEqual(self.receive()['method'], 'scanner.recognition.status')
        self.assertEqual(self.receive()['method'], 'planning.student.catalog')

    def test_selected_tutorial_account_reads_the_same_student_list(self):
        self.send('before', 'planning.student.catalog')
        before = self.receive()
        self.assertEqual(before['id'], 'before')
        self.send('create', 'repository.practice.create', origin_profile_id=self.profile['profile_id'],
                  expected_origin_revision=self.profile['revision'], idempotency_key='create')
        created = self.receive()['payload']
        self.assertNotIn('error', created)
        self.send('account', 'repository.profile.list')
        self.assertEqual(self.receive()['payload']['selected_profile_id'], created['practice']['profile_id'])
        self.send('after', 'planning.student.catalog')
        after = self.receive()
        self.assertEqual(after['id'], 'after')
        self.assertEqual(after['payload'], before['payload'])


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == '--fixture':
        fixture(Path(sys.argv[2]))
    else:
        unittest.main()
