"""㉕-d B3 (MMC, CM 2026-12-08 23:15): a recipe group reports progress while it renders.

12-08 21:03 (user record): the catalog count stood at 521 and then 800 while the student scan portrait and public
portrait groups drew 272 portraits each, because the count moved only when a group started. A group's renderer now
gets a progress callback: its reports stay inside the group's own span (below the next group's start), check
cancellation like the group's own report, and leave the result and reuse rules as they were. Both portrait renderers
take the callback.
"""
import inspect
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from core import native_public_portraits, native_student_portraits
from core.native_recognition_catalog import NativeCatalogBuilder
from core.scanner_session import ScannerError
from native_catalog_fixture import make_inputs


class GroupProgressTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='ba-g25d-b3-')
        self.addCleanup(self.tmp.cleanup)
        self.source, self.assets, self.builder = make_inputs(Path(self.tmp.name))
        self.original = NativeCatalogBuilder._render_group

    def test_reports_inside_a_group_stay_within_its_span(self):
        seen, spans = [], []

        def render_group(builder, rows, *args, progress=None, **kwargs):
            self.assertIsNotNone(progress)
            before = len(seen)
            for drawn in range(len(rows) + 2):  # more reports than rows: they stop below the group's end
                progress(drawn)
            spans.append((len(rows), [done for done, _ in seen[before:]]))
            return self.original(builder, rows, *args, **kwargs)

        with patch.object(NativeCatalogBuilder, '_render_group', render_group):
            result = self.builder.prepare(self.assets, lambda done, total: seen.append((done, total)))
        self.assertEqual(result.status['required'], 5)
        self.assertTrue(spans)
        for size, reported in spans:
            start = reported[0]
            self.assertEqual(reported, [start + min(drawn, size - 1) for drawn in range(size + 2)])
        dones = [done for done, _ in seen]
        self.assertEqual(dones, sorted(dones))
        self.assertEqual(seen[0], (0, 5))
        self.assertEqual(seen[-1], (5, 5))
        self.assertEqual({total for _, total in seen}, {5})

    def test_a_report_inside_a_group_stops_a_cancelled_preparation(self):
        cancelled = []

        def render_group(builder, rows, *args, progress=None, **kwargs):
            cancelled.append(True)
            progress(0)
            self.fail('a cancelled report must stop the group')

        with patch.object(NativeCatalogBuilder, '_render_group', render_group), \
                self.assertRaises(ScannerError) as raised:
            self.builder.prepare(self.assets, lambda done, total: None, cancelled=lambda: bool(cancelled))
        self.assertEqual(raised.exception.code, 'asset_prepare_cancelled')

    def test_a_reused_catalog_renders_nothing_and_reports_as_before(self):
        self.builder.prepare(self.assets)
        seen = []
        with patch.object(NativeCatalogBuilder, '_render_group', side_effect=AssertionError('must reuse')):
            self.builder.prepare(self.assets, lambda done, total: seen.append((done, total)))
        self.assertEqual(seen[0], (0, 5))
        self.assertEqual(seen[-1], (5, 5))

    def test_both_portrait_renderers_take_an_optional_progress_callback(self):
        for render in (native_student_portraits.render, native_public_portraits.render):
            parameter = inspect.signature(render).parameters.get('progress')
            self.assertIsNotNone(parameter, render.__module__)
            self.assertIsNone(parameter.default, render.__module__)


if __name__ == '__main__':
    unittest.main()
