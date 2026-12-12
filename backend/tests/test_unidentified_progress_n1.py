import json
from pathlib import Path
from types import SimpleNamespace
from unittest import TestCase
from unittest.mock import Mock, patch

from jsonschema import Draft202012Validator
from core.scanner_session import _SessionProgress
from core.scanner_diagnostics import StudentVisitProgress
from core.student_matcher_adapter import StudentMatcherAdapter


class VisitEvents(TestCase):
    def setUp(self):
        self.events = []
        self.stop = Mock()
        self.stop.is_set.return_value = False
        self.stop.wait.return_value = False
        session = SimpleNamespace(scan_kind='student', cancel=self.stop)
        service = SimpleNamespace(_emit=lambda _, kind, data: self.events.append(dict(
            event_kind=kind, session_id='s', generation=1, sequence=1, scan_kind='student', **data)))
        self.sink = StudentVisitProgress(_SessionProgress(service, session))

    def walk(self, ids):
        reader = Mock()
        reader._scan_full_student.side_effect = [(sid or str(i), [{'payload': {'student_id': sid}}])
                                                 for i, sid in enumerate(ids)] + [None]
        with patch('core.student_matcher_adapter._StudentWalker'):
            StudentMatcherAdapter._scan_full(reader, {}, self.stop, self.sink, [])
        return [e for e in self.events if e['message_key'].endswith('.collected')]

    def test_exactly_one_per_unknown(self):
        rows = self.walk([None, 'mika', None])
        self.assertEqual([1, 3], [r['current'] for r in rows if r.get('outcome') == 'unidentified'])
        self.assertNotIn('student_id', rows[1])
        self.assertEqual(2, sum('outcome' in e for e in self.events))

    def test_cancel(self):
        self.stop.is_set.return_value = True
        self.assertEqual([], self.walk([None]))

    def test_schema(self):
        root = Path(__file__).resolve().parents[2]
        schema = json.loads((root/'contracts/scanner-protocol-v1.schema.json').read_bytes())
        check = Draft202012Validator({'$defs': schema['$defs'], '$ref': '#/$defs/event'})
        row, regular = self.walk([None, 'mika'])
        def ok(payload):
            return check.is_valid(dict(protocol=1, type='event', method='scanner.session.event', payload=payload))
        self.assertTrue(ok(row))
        self.assertTrue(ok(regular))
        for key in ('outcome', 'student_id'):
            self.assertFalse(ok({k: v for k, v in row.items() if k != key}))
        for change in ({'scan_kind': 'inventory'}, {'event_kind': 'terminal'}, {'student_id': 'mika'}):
            self.assertFalse(ok(dict(row, **change)))
