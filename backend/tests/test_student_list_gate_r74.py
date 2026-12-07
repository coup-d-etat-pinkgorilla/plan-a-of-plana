"""R-74: a full student scan starts from the student list and reads it before its first input.

CM 11-30 19:25 took plan 1 of the MMC 16:16 design: the walk's visits are the owned roster when the
list was read, before the first input, as hiding nothing (tab All, no filter, search closed, yellow-dot
only off), the walk came back to its first student, nothing paused, every visit was identified and no
student the profile already holds went unvisited. A tab other than All or a lit filter refuses the
scan, so does an unread tab or filter, and any start screen other than the list or the lobby. The KR
client has no yellow-dot-only toggle; the live KR list reads it as off (⑰). Frames here are colour bands
at XB's measured boxes (decision 6) and the tracked live list frame; no game image is produced.
"""
from copy import deepcopy
from pathlib import Path
from types import MethodType
import unittest
from unittest.mock import Mock, patch

from PIL import Image, ImageDraw

import test_reconciliation_session as sessions
from core import student_list_gate
from core.recognition_assets import RecognitionAssetCatalog
from core.scan_context import ScanContext
from core.scanner_matchers import StudentMatcherAdapter
from core.scanner_session import ScannerSessionService, ScanBatchResult
from core.student_candidate_validation import StudentCandidateValidator
from core.student_identity_recovery import StudentEntryRecovery
from core.student_list_gate import ListGateReading, read_list_gate
from core.student_reconciliation_review import context as stored_context
from test_student_panel_f2 import FastEvent

LIVE_LIST = Path(__file__).parent / 'fixtures/student_identity_f8_live/student-list.png'
AKANE, BUNNY, UNIFORM = 13000, 20019, 20057
PROVEN = ListGateReading('all', 'off', 'closed', 'off')


def list_frame(tab='all', marker='off', search='closed', size=(1280, 720), paint=None):
    """A neutral frame with XB's measured colours in the gate boxes."""
    frame = Image.new('RGB', size, (128, 128, 128))
    draw = ImageDraw.Draw(frame)
    sx, sy = size[0] / 1280, size[1] / 720
    colours = {name: student_list_gate.TAB_SELECTED[name] if name == tab else student_list_gate.TAB_UNSELECTED
               for name in student_list_gate.TAB_SELECTED}
    colours.update(filter_marker=student_list_gate.FILTER_MARKER[marker], search=student_list_gate.SEARCH[search])
    colours.update(paint or {})
    for name, (x1, y1, x2, y2) in student_list_gate.BOXES.items():
        draw.rectangle((round(x1 * sx), round(y1 * sy), round(x2 * sx) - 1, round(y2 * sy) - 1), fill=colours[name])
    return frame


class Screens:
    """Capture port that shows the given frames in turn and records every input."""

    def __init__(self, frames):
        self.frames = list(frames)
        self.inputs = []

    def wait_stable(self, _target, _cancel):
        return self.frames.pop(0).copy()

    def click(self, _target, x_ratio, y_ratio):
        self.inputs.append(('click', round(x_ratio, 4), round(y_ratio, 4)))


class Entry:
    def __init__(self, states):
        self.states = list(states)
        self.entered = 0

    def classify(self, _frame):
        return self.states.pop(0)

    def enter_list(self, _target, _cancel):
        self.entered += 1


class ListGateReaderTests(unittest.TestCase):
    def test_every_measured_state_reads_back(self):
        cases = {
            ('all', 'off', 'closed'): (False, False),
            ('striker', 'off', 'closed'): (False, True),
            ('special', 'off', 'closed'): (False, True),
            ('all', 'on', 'closed'): (False, True),
            ('all', 'off', 'open'): (False, False),
        }
        for (tab, marker, search), (unread, filtered) in cases.items():
            for size in ((1280, 720), (2560, 1440)):
                with self.subTest(tab=tab, marker=marker, search=search, size=size), \
                        list_frame(tab, marker, search, size) as frame:
                    reading = read_list_gate(frame)
                    self.assertEqual((reading.tab, reading.filter_marker, reading.search), (tab, marker, search))
                    self.assertEqual((reading.unread, reading.filtered), (unread, filtered))
                    self.assertEqual(reading.dot_only, 'unknown')
                    self.assertFalse(reading.shows_every_owned)

    def test_anything_unexpected_reads_unknown(self):
        grey = (128, 128, 128)
        for paint, field in (({'all': grey}, 'tab'), ({'striker': student_list_gate.TAB_SELECTED['striker']}, 'tab'),
                             ({'filter_marker': grey}, 'filter_marker'), ({'search': grey}, 'search')):
            with self.subTest(paint=paint), list_frame(paint=paint) as frame:
                self.assertEqual(getattr(read_list_gate(frame), field), 'unknown')
        with list_frame(size=(1280, 800)) as frame:
            self.assertTrue(read_list_gate(frame).unread)

    def test_live_list_frame_reads_as_xb_measured(self):
        with Image.open(LIVE_LIST) as frame:
            reading = read_list_gate(frame)
        # ⑰ (CM 12-01 11:00): the KR list shows plain paper where the JP yellow-dot toggle sits.
        self.assertEqual(reading.describe(), 'tab=all filter_marker=off search=closed dot_only=off')
        self.assertFalse(reading.unread or reading.filtered)
        self.assertTrue(reading.shows_every_owned)

    def test_only_every_reducer_off_proves_the_list(self):
        self.assertTrue(PROVEN.shows_every_owned)
        for field, value in (('search', 'open'), ('search', 'unknown'), ('dot_only', 'unknown'), ('dot_only', 'on')):
            with self.subTest(**{field: value}):
                reading = ListGateReading(**{**PROVEN.__dict__, field: value})
                self.assertFalse(reading.shows_every_owned)
                self.assertFalse(reading.unread or reading.filtered)


class FullScanStartTests(unittest.TestCase):
    def adapter(self, frames, states, identities=('mika', 'hina_dress', 'mika'), *, entry=True, cancel_after=None):
        adapter = object.__new__(StudentMatcherAdapter)
        adapter._check_portrait_source = None
        adapter.capture = Screens(frames)
        if entry:
            adapter.entry_recovery = Entry(states)
        names = iter(identities)
        calls = []

        def scan_current(_self, _target, cancel, _progress):
            calls.append(1)
            if cancel_after is not None and len(calls) > cancel_after:
                cancel.set()
            return [{'payload': {'version': 1, 'student_id': next(names), 'values': {}, 'provenance': {}},
                     'evidence': [], 'review_required': False}]

        adapter._scan_current = MethodType(scan_current, adapter)
        return adapter

    @staticmethod
    def walk(adapter):
        return adapter({'target_id': 'fixture', 'student_scan_mode': 'full'}, FastEvent(), lambda *_a: None)

    def test_list_start_reads_the_list_then_walks(self):
        adapter = self.adapter([list_frame()], ['student_list'])
        batch = self.walk(adapter)
        self.assertEqual((batch.outcome, batch.coverage_complete, batch.roster_complete), ('completed', True, False))
        self.assertEqual(adapter.last_roster_gate.describe(), 'tab=all filter_marker=off search=closed dot_only=unknown')
        self.assertEqual(['mika', 'hina_dress'], [c['payload']['student_id'] for c in batch.candidates])

    def test_lobby_start_presses_the_list_button_once(self):
        adapter = self.adapter([list_frame(), list_frame()], ['lobby', 'student_list'])
        batch = self.walk(adapter)
        self.assertEqual(adapter.entry_recovery.entered, 1)
        self.assertEqual((batch.outcome, batch.coverage_complete), ('completed', True))

    def test_other_start_screens_are_refused_without_input(self):
        for state in ('basic', 'level', 'star', 'unknown'):
            with self.subTest(state=state):
                adapter = self.adapter([list_frame()], [state])
                batch = self.walk(adapter)
                self.assertEqual((batch.outcome, batch.error.code), ('failed', 'student_list_required'))
                self.assertEqual((adapter.capture.inputs, batch.candidates, adapter.entry_recovery.entered), ([], [], 0))

    def test_a_list_that_can_hide_owned_students_is_refused_before_any_input(self):
        for kwargs, code in ((dict(tab='striker'), 'student_list_filtered'), (dict(marker='on'), 'student_list_filtered'),
                             (dict(paint={'all': (128, 128, 128)}), 'student_list_unread'),
                             (dict(paint={'filter_marker': (128, 128, 128)}), 'student_list_unread')):
            with self.subTest(**kwargs):
                adapter = self.adapter([list_frame(**kwargs)], ['student_list'])
                batch = self.walk(adapter)
                self.assertEqual((batch.outcome, batch.error.code), ('failed', code))
                self.assertEqual((adapter.capture.inputs, batch.candidates), ([], []))

    def test_an_open_search_still_scans_without_a_roster(self):
        adapter = self.adapter([list_frame(search='open')], ['student_list'])
        batch = self.walk(adapter)
        self.assertEqual((batch.outcome, batch.coverage_complete, batch.roster_complete), ('completed', True, False))

    def test_roster_only_for_a_closed_walk_on_a_proven_list(self):
        with patch.object(student_list_gate, 'read_list_gate', return_value=PROVEN):
            batch = self.walk(self.adapter([list_frame()], ['student_list']))
            self.assertEqual((batch.coverage_complete, batch.roster_complete), (True, True))
            stopped = self.walk(self.adapter([list_frame()], ['student_list'], cancel_after=1))
            self.assertEqual((stopped.coverage_complete, stopped.roster_complete), (False, False))

    def test_fixtures_without_entry_recovery_keep_the_old_walk(self):
        batch = self.walk(self.adapter([], [], entry=False))
        self.assertEqual((batch.outcome, batch.coverage_complete, batch.roster_complete), ('completed', True, False))

    def test_lobby_press_is_one_confirmed_transition(self):
        catalog = RecognitionAssetCatalog()
        capture = Mock()
        capture.wait_stable.side_effect = lambda *_a: Image.new('RGB', (10, 10))
        entry = StudentEntryRecovery(capture, catalog, Mock())
        self.addCleanup(entry.close)
        with patch.object(entry, 'classify', return_value='student_list'):
            entry.enter_list({}, FastEvent())
        capture.click.assert_called_once()
        button = entry.regions['student_list_button']
        self.assertEqual(capture.click.call_args.args[1:],
                         ((button['x1'] + button['x2']) / 2, (button['y1'] + button['y2']) / 2))
        capture.reset_mock()
        with patch.object(entry, 'classify', return_value='lobby'), self.assertRaises(Exception) as raised:
            entry.enter_list({}, FastEvent())
        self.assertEqual(raised.exception.code, 'entry_unconfirmed')
        capture.click.assert_called_once()


class RosterSessionTests(unittest.TestCase):
    setUp = sessions.ReconciliationSessionTests.setUp
    candidate = sessions.ReconciliationSessionTests.candidate
    pair = sessions.ReconciliationSessionTests.pair
    persist = sessions.ReconciliationSessionTests.persist

    def scan(self, rows, *, roster=True, paused=False):
        def matcher(context, _cancel, _progress):
            if paused:
                ScanContext.of(context).control.paused_once = True
            return ScanBatchResult(deepcopy(rows), 'completed', coverage_complete=True, roster_complete=roster)

        service = ScannerSessionService(target_provider=lambda: [{'target_id': 'fixture', 'status': 'ready'}],
            student_matcher=matcher, inventory_matcher=lambda *_: [], repository=self.repo,
            asset_status=lambda: {'ready': True}, student_validator=StudentCandidateValidator(self.repo),
            candidate_review_hook=lambda *_: self.fail('the check must not train recognition'))
        self.addCleanup(service.close)
        start = service.start('student', 'fixture', self.pid, student_scan_mode='full')
        service.wait(start['session_id'])
        snapshot = service.snapshot(start['session_id'], start['generation'])
        self.assertEqual(snapshot['terminal'], 'completed')
        return service, snapshot['candidates']

    def akane(self):
        return self.candidate('akane', 22, {AKANE: 22, BUNNY: 0, UNIFORM: 0})

    @staticmethod
    def validation(item):
        return next(e for e in item['evidence'] if e['field'] == 'student_stat_validation')

    def assert_proven(self, item, proven):
        self.assertEqual(item['payload']['reconciliation']['status'], 'verified' if proven else 'review_required')
        self.assertEqual(self.validation(item)['status'], 'verified' if proven else 'dependency_missing')

    def test_a_proven_roster_makes_unvisited_outfits_unowned(self):
        _, (item,) = self.scan([self.akane()])
        self.assertFalse(item['review_required'])
        self.assert_proven(item, True)

    def test_a_pause_voids_the_roster(self):
        _, (item,) = self.scan([self.akane()], paused=True)
        self.assertTrue(item['review_required'])
        self.assert_proven(item, False)

    def test_an_unidentified_visit_voids_the_roster(self):
        unknown = {'payload': {'version': 1, 'student_id': None, 'values': {}, 'provenance': {}},
                   'evidence': [{'field': 'student_id', 'status': 'uncertain', 'source': 'student_identity_unconfirmed',
                                 'confidence': 0.0}], 'review_required': True}
        _, (item, _) = self.scan([self.akane(), unknown])
        self.assert_proven(item, False)

    def test_a_known_student_left_unvisited_voids_the_roster(self):
        service, (mika, _) = self.scan(self.pair(17), roster=False)
        self.persist(service, mika)
        _, (item,) = self.scan([self.akane()])
        self.assert_proven(item, False)
        _, (again, _) = self.scan([self.akane(), self.candidate('mika', 74, {10059: 74, 10122: 17})])
        self.assert_proven(again, True)

    def test_a_restart_keeps_a_proven_roster_and_only_that(self):
        for roster in (True, False):
            with self.subTest(roster=roster):
                self.setUp()
                service, (item,) = self.scan([self.akane()], roster=roster)
                self.persist(service, item)
                restored, = service.pending_students(self.pid)['snapshot']['candidates']
                self.assertTrue(restored['review_required'])
                self.assertEqual(restored['payload']['reconciliation']['status'],
                                 'verified' if roster else 'review_required')
                saved, = self.repo.get_student_scan_review(self.pid)['candidates']
                self.assertEqual(saved['reconciliation_context']['version'], 3 if roster else 1)
                self.assertEqual(stored_context(saved['reconciliation_context']), saved['reconciliation_context'])


if __name__ == '__main__':
    unittest.main()
