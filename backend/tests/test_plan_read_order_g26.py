"""Gate 26 I-T1 (MMC, CM 2026-12-10 01:30): the plan read answers beside a slow discovery read.

12-10 00:42 (user, 0.99.3): opening the inventory tab right after the app connected, repository.plan.get,
planning.inventory.catalog, repository.profile.list, assets.prepare.status and repository.profile.list all passed the
app's 10 s deadline and answered late in the order 27, 28, 29, 31, 30. The app's connect-time
scanner.recognition.status (60 s deadline, so never logged) was still checking the prepared files, and
repository.plan.get was a FIFO barrier: the backend read no further line until that check ended.

Through the installed JSONL entry point (the synthetic backend of the gate 25-d B2 order test), repository.plan.get
with only profile_id answers beside a held discovery read, like repository.state.get, and so do the reads sent after
it; assets.prepare.status still runs after the held read on the one worker. A plan read with any other payload and a
reused id stay barriers, and a plan read after a write still sees the write.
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


class PlanReadRuleTests(unittest.TestCase):
    def test_only_the_plan_read_with_one_profile_id_joins_the_account_reads(self):
        from core.protocol_envelope_v1 import is_account_read
        self.assertTrue(is_account_read(wire('repository.plan.get', profile_id='p')))
        self.assertTrue(is_account_read(wire('repository.state.get', profile_id='p')))
        self.assertFalse(is_account_read(wire('repository.plan.get')))
        self.assertFalse(is_account_read(wire('repository.plan.get', profile_id='')))
        self.assertFalse(is_account_read(wire('repository.plan.get', profile_id=7)))
        self.assertFalse(is_account_read(wire('repository.plan.get', profile_id='p', extra=1)))
        for method in ('repository.plan.save', 'repository.plan.replace', 'repository.presets.get',
                       'repository.inventory.review.get', 'repository.goals.save', 'planning.plan.calculate'):
            self.assertFalse(is_account_read(wire(method, profile_id='p')), method)


class PlanReadOrderTests(unittest.TestCase):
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

    def test_the_inventory_tab_reads_answer_before_the_held_verification_is_released(self):
        self.hold()
        self.send('1-27', 'repository.plan.get', profile_id=self.profile['profile_id'])
        self.send('1-28', 'planning.inventory.catalog')
        self.send('1-29', 'repository.profile.list')
        self.send('1-30', 'assets.prepare.status')
        self.send('1-31', 'repository.profile.list')
        answers = {}
        for _ in range(4):
            response = self.receive(5)
            answers[response['id']] = response['payload']
        self.assertEqual(set(answers), {'1-27', '1-28', '1-29', '1-31'})
        self.assertFalse((self.root / 'release').exists())
        for key, payload in answers.items():
            self.assertNotIn('error', payload, key)
        self.assertEqual(answers['1-27']['profile_id'], self.profile['profile_id'])
        self.assertIn('document', answers['1-27'])
        self.assertIn('calculation', answers['1-27'])
        self.assertEqual(answers['1-28']['sort'], 'profile_order')
        (self.root / 'release').touch()
        self.assertEqual(self.receive()['id'], 'native')
        unavailable = self.receive()
        self.assertEqual(unavailable['id'], '1-30')
        self.assertEqual(unavailable['payload']['error']['code'], 'asset_prepare_unavailable')

    def test_a_plan_read_with_another_payload_stays_a_barrier(self):
        self.hold()
        self.send('plan', 'repository.plan.get', profile_id=self.profile['profile_id'], extra='invalid')
        with self.assertRaises(Empty):
            self.lines.get(timeout=.3)
        (self.root / 'release').touch()
        self.assertEqual(self.receive()['id'], 'native')
        refused = self.receive()
        self.assertEqual(refused['id'], 'plan')
        self.assertEqual(refused['payload']['error']['code'], 'invalid_payload')

    def test_a_reused_id_stays_a_barrier(self):
        self.hold()
        self.send('native', 'repository.plan.get', profile_id=self.profile['profile_id'])
        with self.assertRaises(Empty):
            self.lines.get(timeout=.3)
        (self.root / 'release').touch()
        self.assertEqual(self.receive()['method'], 'scanner.recognition.status')
        self.assertEqual(self.receive()['method'], 'repository.plan.get')

    def test_a_plan_read_after_a_write_sees_the_write(self):
        self.hold()
        self.send('rename', 'repository.profile.rename', profile_id=self.profile['profile_id'],
                  display_name='Second', expected_revision=self.profile['revision'], idempotency_key='rename')
        self.send('plan', 'repository.plan.get', profile_id=self.profile['profile_id'])
        with self.assertRaises(Empty):
            self.lines.get(timeout=.3)
        (self.root / 'release').touch()
        self.assertEqual(self.receive()['id'], 'native')
        renamed = self.receive()
        self.assertEqual(renamed['id'], 'rename')
        self.assertNotIn('error', renamed['payload'])
        plan = self.receive()
        self.assertEqual(plan['id'], 'plan')
        self.assertEqual(plan['payload']['revision'], renamed['payload']['revision'])


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == '--fixture':
        fixture(Path(sys.argv[2]))
    else:
        unittest.main()
