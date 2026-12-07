"""Exercise account lookup through the installed JSONL entry point during scanner discovery."""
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
            deadline = monotonic() + 20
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


class DiscoveryOrderTests(unittest.TestCase):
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
            self.child.wait(timeout=10)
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
        wire = dict(protocol=1, type='request', id=key, method=method, payload=payload)
        self.child.stdin.write(json.dumps(wire) + '\n')
        self.child.stdin.flush()

    def receive(self, timeout=8):
        try:
            return self.lines.get(timeout=timeout)
        except Empty:
            self.fail('no correlated response before timeout')

    def hold(self, method='scanner.recognition.status'):
        self.send('native', method)
        deadline = monotonic() + 10
        while not (self.root / 'entered').exists():
            if self.child.poll() is not None or monotonic() >= deadline:
                self.fail('scanner verification did not start')
            sleep(.01)

    def test_three_account_reads_complete_before_slow_verification_is_released(self):
        self.hold()
        self.send('target', 'scanner.target.list')
        self.send('assets', 'assets.prepare.status')
        self.send('list', 'repository.profile.list')
        self.send('current', 'repository.profile.current')
        self.send('state', 'repository.state.get', profile_id=self.profile['profile_id'])
        for key in ('list', 'current', 'state'):
            response = self.receive(3)
            self.assertEqual(response['id'], key)
            self.assertNotIn('error', response['payload'])
        (self.root / 'release').touch()
        verified = self.receive()
        self.assertEqual(verified['id'], 'native')
        self.assertEqual(verified['payload'], {'ready':False, 'missing':[], 'corrupt':['synthetic-template']})
        self.assertEqual(self.receive()['payload'], {'targets': []})
        unavailable = self.receive()
        self.assertEqual(unavailable['id'], 'assets')
        self.assertEqual(unavailable['payload']['error']['code'], 'asset_prepare_unavailable')

    def test_mutation_and_subsequent_profile_read_observe_request_order(self):
        self.hold('scanner.target.list')
        self.send('rename', 'repository.profile.rename', profile_id=self.profile['profile_id'],
                  display_name='Second', expected_revision=self.profile['revision'], idempotency_key='rename')
        self.send('current', 'repository.profile.current')
        with self.assertRaises(Empty):
            self.lines.get(timeout=.15)
        (self.root / 'release').touch()
        self.assertEqual(self.receive()['id'], 'native')
        self.assertNotIn('error', self.receive()['payload'])
        self.assertEqual(self.receive()['payload']['profile']['display_name'], 'Second')

    def test_duplicate_correlation_and_invalid_account_payload_stay_ordered(self):
        self.hold()
        self.send('native', 'repository.profile.list')
        self.send('invalid', 'repository.profile.current', extra='invalid')
        with self.assertRaises(Empty):
            self.lines.get(timeout=.15)
        (self.root / 'release').touch()
        self.assertEqual(self.receive()['method'], 'scanner.recognition.status')
        self.assertEqual(self.receive()['method'], 'repository.profile.list')
        self.assertEqual(self.receive()['payload']['error']['code'], 'invalid_payload')

    def test_selected_tutorial_uses_its_virtual_target_and_account(self):
        from core.tutorial_replay import TARGET
        self.send('create', 'repository.practice.create', origin_profile_id=self.profile['profile_id'],
                  expected_origin_revision=self.profile['revision'], idempotency_key='create')
        practice = self.receive()['payload']['practice']['profile_id']
        self.send('virtual', 'scanner.target.list')
        self.send('account', 'repository.profile.list')
        responses = {r['id']:r['payload'] for r in (self.receive(), self.receive())}
        self.assertEqual(responses['virtual']['targets'], [TARGET])
        self.assertEqual(responses['account']['selected_profile_id'], practice)
        self.assertFalse((self.root / 'entered').exists())

    def test_end_of_input_drains_discovery_before_close(self):
        self.hold('scanner.target.list')
        self.child.stdin.close()
        self.assertIsNone(self.child.poll())
        self.assertFalse((self.root / 'closed').exists())
        (self.root / 'release').touch()
        self.assertEqual(self.receive()['payload'], {'targets':[]})
        self.child.wait(timeout=8)
        self.assertTrue((self.root / 'closed').is_file())


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == '--fixture':
        fixture(Path(sys.argv[2]))
    else:
        unittest.main()
