"""R-102: preparing images again keeps unsaved scan sessions (CM 2026-12-04 00:50).

Preparation replaces the recognition catalog and used to close the whole scanner runtime, so the
review board's fix and verify answered session_not_found. Now only the native runtime is released:
every session stays reviewable and committable, capture calls answer asset_manifest_invalid until a
runtime built on the new catalog is bound to the same owner, and the first call that needs capture
binds it (the same path a cold-start review already used).
"""
from __future__ import annotations

from copy import deepcopy
from threading import Event, Thread
import unittest
from unittest.mock import Mock

from core.backend_process import _LazyScannerService
from core.scanner_session import ScannerError, ScannerSessionService
from test_scanner_session import STUDENT, FakeRepository

TARGET = {'target_id': 'w1', 'title': 'Blue Archive', 'status': 'ready'}


def candidates():
    return [{'payload': deepcopy(STUDENT),
             'evidence': [{'field': 'level', 'status': 'uncertain', 'source': 'fixture', 'confidence': 0.6}],
             'review_required': True}]


class Runtime:
    """One native runtime's bindings. `closed` counts its resource close; `scans` its matcher calls."""

    def __init__(self, name):
        self.name, self.closed, self.scans = name, 0, 0

    def matcher(self, _target, _cancel, _progress):
        self.scans += 1
        return candidates()

    def close(self):
        self.closed += 1

    def bindings(self):
        return dict(target_provider=lambda: [dict(TARGET)], student_matcher=self.matcher,
                    inventory_matcher=self.matcher, asset_status=lambda: {'ready': True, 'runtime': self.name},
                    resource_close_hook=self.close)


def service(runtime):
    ids = iter(['s1', 'c1', 's2', 'c2', 's3', 'c3'])
    return ScannerSessionService(repository=FakeRepository(), id_factory=lambda: next(ids), **runtime.bindings())


def scanned(runtime):
    scanner = service(runtime)
    scanner.start('student', 'w1')
    scanner.wait('s1')
    return scanner


class ReleaseCaptureTests(unittest.TestCase):
    def test_sessions_survive_and_can_still_be_reviewed_and_saved(self):
        old = Runtime('old')
        scanner = scanned(old)
        try:
            scanner.release_capture()
            self.assertEqual(old.closed, 1)
            self.assertEqual(scanner.snapshot('s1', 1)['terminal'], 'completed')
            self.assertEqual(scanner.candidate('s1', 1, 'c1')['revision'], 1)
            reviewed = scanner.review('s1', 1, 'c1', 1, STUDENT, approve=True, reason='user checked')
            self.assertEqual((reviewed['revision'], reviewed['approved']), (2, True))
            saved = scanner.commit(session_id='s1', generation=1, candidate_id='c1', candidate_revision=2,
                                   profile_id='p1', expected_repository_revision=0, idempotency_key='k1')
            self.assertEqual(saved['revision'], 1)
        finally:
            scanner.close()
        self.assertEqual(old.closed, 1)  # a released runtime is never closed twice

    def test_capture_waits_for_a_runtime_built_on_the_new_catalog(self):
        old, new = Runtime('old'), Runtime('new')
        scanner = scanned(old)
        try:
            scanner.release_capture()
            for call in (scanner.targets, scanner.recognition_status, lambda: scanner.start('student', 'w1')):
                with self.assertRaises(ScannerError) as caught:
                    call()
                self.assertEqual(caught.exception.code, 'asset_manifest_invalid')
            scanner.bind_capture(**new.bindings())
            self.assertEqual(scanner.recognition_status()['runtime'], 'new')
            started = scanner.start('student', 'w1')
            scanner.wait(started['session_id'])
            self.assertEqual((old.scans, new.scans), (1, 1))
            self.assertEqual(scanner.snapshot('s1', 1)['terminal'], 'completed')
        finally:
            scanner.close()
        self.assertEqual((old.closed, new.closed), (1, 1))

    def test_a_running_scan_is_never_released(self):
        entered, leave = Event(), Event()
        runtime = Runtime('old')

        def slow(_target, _cancel, _progress):
            entered.set()
            leave.wait(5)
            return candidates()

        runtime.matcher = slow
        scanner = service(runtime)
        try:
            scanner.start('student', 'w1')
            self.assertTrue(entered.wait(5))
            with self.assertRaises(ScannerError) as caught:
                scanner.release_capture()
            self.assertEqual(caught.exception.code, 'scanner_busy')
            self.assertEqual(runtime.closed, 0)
        finally:
            leave.set()
            scanner.wait('s1')
            scanner.close()

    def test_a_detail_read_is_cancelled_and_finishes_before_the_runtime_closes(self):
        runtime = Runtime('old')
        scanner = scanned(runtime)
        busy, finish, order = Event(), Event(), []
        detail_cancel = Event()

        def detail_read():  # stands in for read_inventory_detail's job on the scanner worker
            busy.set()
            finish.wait(5)
            order.append('detail')

        scanner._executor.submit(detail_read)
        self.assertTrue(busy.wait(5))
        scanner._detail_cancel = detail_cancel
        runtime.close = lambda: order.append('close')
        scanner.bind_capture(**runtime.bindings())
        releasing = Thread(target=scanner.release_capture)
        releasing.start()
        try:
            self.assertTrue(detail_cancel.wait(5))
            self.assertEqual(order, [])
        finally:
            finish.set()
            releasing.join(5)
            scanner._detail_cancel = None
            scanner.close()
        self.assertEqual(order, ['detail', 'close'])


class LazyRuntimeTests(unittest.TestCase):
    def lazy(self):
        self.old, self.new, self.owners = Runtime('old'), Runtime('new'), []

        def factory(session=None):
            if session is None:
                return service(self.old)
            self.owners.append(session)
            session.bind_capture(**self.new.bindings())
            return session

        lazy = _LazyScannerService(factory)
        self.addCleanup(lazy.close)
        lazy.start('student', 'w1')
        lazy.wait('s1')
        return lazy

    def test_preparation_keeps_the_review_and_the_next_scan_binds_the_new_runtime(self):
        lazy = self.lazy()
        owner = lazy._scanner
        lazy.invalidate()
        self.assertEqual(self.old.closed, 1)
        reviewed = lazy.review('s1', 1, 'c1', 1, STUDENT, approve=True, reason='user checked')
        self.assertEqual(reviewed['revision'], 2)
        self.assertEqual(self.owners, [])  # reviewing needs no runtime
        started = lazy.start('student', 'w1')
        lazy.wait(started['session_id'])
        self.assertEqual(self.owners, [owner])
        self.assertIs(lazy._scanner, owner)
        self.assertEqual((self.old.scans, self.new.scans), (1, 1))
        self.assertEqual(lazy.snapshot('s1', 1)['candidates'][0]['revision'], 2)
        lazy.invalidate()
        self.assertEqual(self.new.closed, 1)

    def test_target_list_live_detail_and_identity_calls_bind_the_new_runtime_first(self):
        calls = {'targets': lambda lazy: self.assertEqual(lazy.targets(), [TARGET]),
                 'read_inventory_detail': lambda lazy: lazy.read_inventory_detail,
                 'assign_inventory_identity': lambda lazy: lazy.assign_inventory_identity}
        for name, call in calls.items():
            with self.subTest(name=name):
                lazy = self.lazy()
                lazy.invalidate()
                call(lazy)
                self.assertEqual(len(self.owners), 1)
                self.assertEqual(lazy.recognition_status()['runtime'], 'new')

    def test_a_cold_start_review_answers_detail_calls_without_a_runtime(self):
        review = Mock()
        factory = Mock(side_effect=AssertionError('native runtime built for a cold-start review'))
        lazy = _LazyScannerService(factory, review_factory=lambda: review)
        self.addCleanup(lazy.close)
        lazy.pending_students('p1')
        self.assertIs(lazy.read_inventory_detail, review.read_inventory_detail)
        self.assertIs(lazy.assign_inventory_identity, review.assign_inventory_identity)
        lazy.invalidate()  # nothing live to release
        review.release_capture.assert_not_called()
        factory.assert_not_called()

    def test_a_second_preparation_before_any_scan_closes_nothing_more(self):
        lazy = self.lazy()
        lazy.invalidate()
        lazy.invalidate()
        self.assertEqual(self.old.closed, 1)
        self.assertEqual(self.owners, [])


if __name__ == '__main__':
    unittest.main()
