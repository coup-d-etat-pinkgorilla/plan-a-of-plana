from pathlib import Path
import tempfile
import unittest

from core.repository_store import JsonRepository, RepositoryError
from core.tutorial_practice_store import CLEANUP_MESSAGE, fail
from core.tutorial_runtime import TutorialApplicationProtocol, TutorialCleanupBlockedProtocol


class TutorialCleanupShapeTests(unittest.TestCase):
    def test_all_practice_methods_return_the_same_safe_retryable_cleanup_error(self):
        temporary = tempfile.TemporaryDirectory(prefix='ba-cleanup-shape-')
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        original = JsonRepository(root).create_profile('original', 'original-create')['profile']['profile_id']
        app = TutorialApplicationProtocol(storage_root=root)
        self.addCleanup(app.close)
        app.store.call('repository.practice.create', {'origin_profile_id': original,
            'expected_origin_revision': 0, 'idempotency_key': 'create'})
        foreign = root / 'tutorial-practice/owned' / ('f' * 24)
        foreign.mkdir()
        for method in ['repository.practice.' + value for value in ('create', 'current', 'reset', 'end', 'recover')]:
            with self.subTest(method=method):
                request = {'protocol': 1, 'id': method, 'type': 'request', 'method': method, 'payload': {}}
                response = app.handle(request)
                self.assertEqual(response, TutorialCleanupBlockedProtocol().handle(request))
                self.assertEqual(response['payload']['error'], {'code': 'practice_cleanup_failed',
                    'retryable': True, 'message': CLEANUP_MESSAGE})
        self.assertTrue(foreign.is_dir())
        self.assertEqual(JsonRepository(root).list_profiles()['profiles'][0]['profile_id'], original)

    def test_direct_cleanup_failure_is_safe_and_retryable(self):
        with self.assertRaises(RepositoryError) as failure:
            fail('practice_cleanup_failed', 'private ownership/path diagnostic')
        self.assertTrue(failure.exception.retryable)
        self.assertEqual(str(failure.exception), CLEANUP_MESSAGE)


if __name__ == '__main__':
    unittest.main()
