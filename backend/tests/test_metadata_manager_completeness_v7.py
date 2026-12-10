"""V7 (MMC 12-10): the students list and the overview read tools.student_completeness when the read model has a loader
(load_model gives one for this repository only) and keep the slot rules without one (synthetic models and fixtures)."""
import json
from pathlib import Path
import tempfile
import unittest

from jsonschema import Draft202012Validator
from tools import metadata_manager_read as mm
from tools import metadata_manager_read_b as mb
from test_metadata_manager_read import list_params, request, sample_model
from test_metadata_manager_read_b import request as request_b, validator as validator_b

ROOT = Path(__file__).resolve().parents[2]
READ_SCHEMA = json.loads((ROOT/'contracts/developer-tools-metadata-read-v1.schema.json').read_text(encoding='utf-8'))
REPORT = {'test_a': {}, 'test_b': {}, 'test_c': {'skill_rows': 'x', 'portrait_recipe': 'y', 'name_kr': 'z'}}


def listing(model, **changes):
    return model.handle('students.list', list_params(server='all', **changes))['data']


def row(data, sid):
    return next(r for r in data['rows'] if r['student_id'] == sid)


def slots(r):
    return {c['slot']: (c['status']['kind'], c['status']['code']) for c in r['completeness']}


class CompletenessV7Tests(unittest.TestCase):
    def test_check_labels_cover_every_completeness_check(self):
        from tools import student_completeness as tool
        self.assertEqual(list(mm.CHECK_LABELS), list(tool.CHECKS))
        self.assertLessEqual(set(mm.CHECK_SLOT), set(tool.CHECKS))
        self.assertLessEqual(set(mm.CHECK_SLOT.values()), set(mm.SLOTS))
        self.assertLessEqual(set(mm.UI_CHECKS), set(mm.CHECK_SLOT))

    def test_students_list_counts_follow_failed_checks(self):
        data = listing(sample_model(check_all=lambda: REPORT))
        self.assertEqual({f['id']: f['count'] for f in data['filters']},
                         {'needs_review': 1, 'missing_ui': 1, 'has_alias': 2})
        c = row(data, 'test_c')
        self.assertEqual(c['flags'], ['skill_rows', 'name_kr', 'portrait_recipe'])
        self.assertEqual([p['status']['code'] for p in c['problems']],
                         ['completeness_failed', 'completeness_failed', 'ui_file_missing'])
        self.assertEqual((c['status']['kind'], c['status']['code']), ('warn', 'completeness_failed'))
        self.assertEqual((slots(c)['growth'], slots(c)['portrait']),
                         (('warn', 'completeness_failed'), ('warn', 'completeness_failed')))

    def test_gifts_and_recognition_stay_unknown_and_are_not_problems(self):
        a = row(listing(sample_model(check_all=lambda: REPORT)), 'test_a')
        self.assertEqual(slots(a), {'stats': ('ok', 'completeness_passed'), 'gifts': ('unknown', 'not_checked'),
            'growth': ('ok', 'completeness_passed'), 'portrait': ('ok', 'completeness_passed'),
            'eleph': ('ok', 'completeness_passed'), 'recognition': ('unknown', 'not_checked')})
        self.assertEqual((a['problems'], a['flags']), ([], []))
        self.assertEqual((a['status']['kind'], a['status']['code']), ('ok', 'completeness_passed'))

    def test_jp_only_art_is_outside_the_check(self):
        b = row(listing(sample_model(check_all=lambda: REPORT)), 'test_b')
        self.assertEqual((slots(b)['portrait'], slots(b)['eleph']),
                         (('unknown', 'jp_only_art_outside_check'), ('unknown', 'jp_only_art_outside_check')))
        self.assertEqual(b['problems'], [])
        self.assertIn('10개 통과', b['status']['text'])

    def test_name_and_tag_checks_are_problems_without_a_slot(self):
        a = row(listing(sample_model(check_all=lambda: {'test_a': {'search_tags_kr': 'x'}})), 'test_a')
        self.assertEqual(a['flags'], ['search_tags_kr'])
        self.assertNotIn('warn', {kind for kind, _code in slots(a).values()})
        self.assertEqual(a['status']['kind'], 'warn')

    def test_without_a_report_the_slot_rules_stay(self):
        def boom():
            raise RuntimeError('check failed')
        plain = sample_model().handle('students.list', list_params(server='all'))
        for loader in (boom, lambda: None, lambda: {}):
            with self.subTest(loader=loader):
                self.assertEqual(sample_model(check_all=loader).handle('students.list', list_params(server='all')), plain)
        partial = listing(sample_model(check_all=lambda: {'test_a': {}}))  # a student the report does not name
        self.assertEqual(row(partial, 'test_c'), row(plain['data'], 'test_c'))

    def test_checks_run_once_and_only_for_reads_that_show_them(self):
        calls = []
        model = sample_model(check_all=lambda: calls.append(1) or REPORT)
        for method, params in (('status', {}), ('capabilities', {}), ('students.basic.get', {'student_id': 'test_a'}),
                               ('items.list', list_params())):
            model.handle(method, params)
        self.assertEqual(calls, [])
        model.handle('students.list', list_params(server='all'))
        model.handle('students.list', list_params(server='kr'))
        self.assertEqual(calls, [1])

    def test_snapshot_does_not_change_with_the_loader(self):
        self.assertEqual(sample_model(check_all=lambda: REPORT).snapshot, sample_model().snapshot)

    def test_rows_validate_against_the_read_contract(self):
        reply = mm.dispatch(request('students.list', list_params(server='all')),
                            lambda: sample_model(check_all=lambda: REPORT))
        Draft202012Validator(dict(READ_SCHEMA, **{'$ref': '#/$defs/response_students_list'})).validate(reply)

    def test_overview_students_group_carries_completeness(self):
        reply = mb.dispatch(request_b('overview.get'), lambda: mb.ReadModel(sample_model(check_all=lambda: REPORT)))
        validator_b('overview.get').validate(reply)  # as test_metadata_manager_read_b.py:66-68
        page = reply['result']
        group = next(g for g in page['data']['groups'] if g['id'] == 'students')
        self.assertEqual(group['kpis'], [{'label': '완결성 통과', 'value': '2/3'}])
        self.assertEqual(group['coverage'][-1], {'label': '완결성 통과 비율', 'percent': 66.7})
        self.assertEqual((group['top_issue']['kind'], group['top_issue']['code']), ('warn', 'completeness_failed'))
        self.assertEqual([item['status']['kind'] for item in group['items']], ['unknown'])
        self.assertEqual(page['data']['runs'], [])

    def test_overview_without_checks_is_unchanged(self):
        plain = mb.ReadModel(sample_model()).handle('overview.get', {})
        self.assertEqual(mb.ReadModel(sample_model(check_all=lambda: None)).handle('overview.get', {}), plain)
        group = next(g for g in plain['data']['groups'] if g['id'] == 'students')
        self.assertEqual((group['kpis'], group['top_issue']['code']), ([], 'not_verified'))

    def test_load_model_pins_display_art_and_gives_a_loader_for_this_repository_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root/'catalog.json').write_text('{}', encoding='utf-8')
            model = mm.load_model(root, root/'catalog.json')
            self.assertIn('display_art', model.pins)
            self.assertIsNone(model.completeness())
        self.assertIsNone(mm.completeness_loader(ROOT, None))
        self.assertIsNone(mm.completeness_loader(ROOT/'backend', object()))
        self.assertIsNone(mm.completeness_loader(ROOT, object())())  # another catalog: no answer

    def test_real_catalog_matches_the_completeness_tool(self):
        """Heavier: check_all twice on the repository's own catalog."""
        from core.runtime_paths import resolve_metadata_catalog_path
        from tools import student_completeness as tool
        from test_student_completeness_u1 import PENDING
        model = mm.load_model(ROOT, resolve_metadata_catalog_path())
        report = model.completeness()
        self.assertIsNotNone(report, 'the loader must answer for this repository')
        self.assertEqual(report, tool.check_all())
        self.assertEqual({sid for sid, failed in report.items() if failed}, set(PENDING))
        counts = {f['id']: f['count'] for f in listing(model)['filters']}
        self.assertEqual(counts['needs_review'], len(PENDING))
        self.assertEqual(counts['missing_ui'], sum(1 for failed in report.values() if set(failed) & set(mm.UI_CHECKS)))
        group = next(g for g in mb.ReadModel(model).handle('overview.get', {})['data']['groups'] if g['id'] == 'students')
        self.assertEqual(group['kpis'][0]['value'], f'{len(report) - len(PENDING)}/{len(report)}')


if __name__ == '__main__':
    unittest.main()
