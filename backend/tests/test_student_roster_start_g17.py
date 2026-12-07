"""⑰ (CM 12-01 11:00): a full student scan started on the moving lobby, and the KR list's missing yellow-dot toggle.

2. Gate 16 live started from the lobby 1 of 3: the lobby keeps moving, so the first stable capture timed out (1.34 s,
   twice). Two plain frames that both read as the lobby (its student-list button region) still allow the one press;
   any other screen keeps the timeout and gets no input.
3. The KR client has no yellow-dot-only toggle (XB 12-01 08:48). Where the JP prefab puts it, left of the tabs, the
   KR list shows plain top-bar paper: that positive sight reads as off and the roster proof can run; anything else
   stays unknown. Frames are colour bands and the tracked live list frame; no game image is produced.
"""
from types import MethodType
import unittest

from PIL import Image, ImageDraw

from core import student_list_gate
from core.scanner_matchers import StudentMatcherAdapter
from core.scanner_session import ScannerError
from core.student_list_gate import read_list_gate
from test_student_list_gate_r74 import LIVE_LIST, Entry, list_frame
from test_student_panel_f2 import FastEvent


def paper(frame, colour=student_list_gate.DOT_SLOT_PAPER):
    """KR top-bar paper over the place of the JP toggle."""
    x1, y1, x2, y2 = student_list_gate.DOT_SLOT
    sx, sy = frame.width / 1280, frame.height / 720
    ImageDraw.Draw(frame).rectangle((round(x1 * sx), round(y1 * sy), round(x2 * sx) - 1, round(y2 * sy) - 1),
                                    fill=colour)
    return frame


class DotSlotTests(unittest.TestCase):
    def test_the_live_kr_list_proves_its_roster(self):
        with Image.open(LIVE_LIST) as frame:
            reading = read_list_gate(frame)
        self.assertEqual('tab=all filter_marker=off search=closed dot_only=off', reading.describe())
        self.assertTrue(reading.shows_every_owned)

    def test_plain_paper_reads_off_at_any_16_9_size(self):
        for size in ((1280, 720), (2560, 1440)):
            with self.subTest(size=size), paper(list_frame(size=size)) as frame:
                reading = read_list_gate(frame)
                self.assertEqual('off', reading.dot_only)
                self.assertTrue(reading.shows_every_owned)

    def test_anything_on_the_paper_keeps_it_unknown(self):
        marks = {'a JP toggle': ((259, 90, 323, 136), (250, 250, 250)),
                 'a small dark mark': ((300, 100, 312, 116), (90, 120, 140)),
                 'other plain colour': (student_list_gate.DOT_SLOT, (200, 200, 200))}
        for name, (box, colour) in marks.items():
            with self.subTest(name), paper(list_frame()) as frame:
                ImageDraw.Draw(frame).rectangle((box[0], box[1], box[2] - 1, box[3] - 1), fill=colour)
                reading = read_list_gate(frame)
                self.assertEqual('unknown', reading.dot_only)
                self.assertFalse(reading.shows_every_owned)
        with list_frame() as frame:  # the neutral test frame is not KR paper
            self.assertEqual('unknown', read_list_gate(frame).dot_only)


class Moving:
    """A capture port whose stable capture times out while the lobby moves; plain frames always come."""

    def __init__(self, timeouts, plain, stable):
        self.timeouts, self.plain, self.stable = timeouts, list(plain), list(stable)
        self.inputs = []

    def wait_stable(self, _target, _cancel):
        if self.timeouts:
            self.timeouts -= 1
            raise ScannerError('capture_timeout', 'the lobby keeps moving')
        return self.stable.pop(0).copy()

    def capture(self, _target, *, cancel=None, timeout=2.0):
        return self.plain.pop(0).copy()

    def click(self, _target, x_ratio, y_ratio):
        self.inputs.append(('click', round(x_ratio, 4), round(y_ratio, 4)))


class LobbyStartTests(unittest.TestCase):
    def walk(self, capture, states):
        adapter = object.__new__(StudentMatcherAdapter)
        adapter._check_portrait_source = None
        adapter.capture = capture
        adapter.entry_recovery = Entry(states)
        names = iter(('mika', 'hina_dress', 'mika'))

        def scan_current(_self, _target, _cancel, _progress):
            return [{'payload': {'version': 1, 'student_id': next(names), 'values': {}, 'provenance': {}},
                     'evidence': [], 'review_required': False}]

        adapter._scan_current = MethodType(scan_current, adapter)
        batch = adapter({'target_id': 'fixture', 'student_scan_mode': 'full'}, FastEvent(), lambda *_a: None)
        return adapter, batch

    def test_a_moving_lobby_is_pressed_once_after_two_plain_lobby_frames(self):
        with list_frame() as frame:
            adapter, batch = self.walk(Moving(1, [frame, frame], [frame]), ['lobby', 'lobby', 'student_list'])
        self.assertEqual(1, adapter.entry_recovery.entered)
        self.assertEqual(('completed', True), (batch.outcome, batch.coverage_complete))
        self.assertEqual(['mika', 'hina_dress'], [c['payload']['student_id'] for c in batch.candidates])

    def test_other_screens_keep_the_timeout_and_get_no_input(self):
        for states in (['basic'], ['lobby', 'unknown'], ['student_list']):
            with self.subTest(states=states), list_frame() as frame:
                adapter, batch = self.walk(Moving(1, [frame, frame], []), states)
                self.assertEqual(('failed', 'capture_timeout'), (batch.outcome, batch.error.code))
                self.assertEqual((0, [], []), (adapter.entry_recovery.entered, adapter.capture.inputs,
                                               batch.candidates))

    def test_a_capture_port_without_plain_frames_keeps_the_timeout(self):
        class StableOnly(Moving):
            capture = None

        with list_frame() as frame:
            adapter, batch = self.walk(StableOnly(1, [], []), ['lobby'])
        self.assertEqual(('failed', 'capture_timeout', 0), (batch.outcome, batch.error.code,
                                                             adapter.entry_recovery.entered))


if __name__ == '__main__':
    unittest.main()
