"""EV 12-08 (isolated candidates only): what a first-time user of the metadata manager MCP reads.

1. update_step_dry_run(6) names the regeneration tool that exists since gate 23 (regenerate_approved_roster.py) and its
   runbook. Today step 6 names only lock / export / stats tools and says the regeneration is blocked (GA-17).
2. A Validation answer from the backend's closed checks names the tool's arguments (kind, range, and where the
   required value comes from). Today a null snapshot, the step as a string or a malformed snapshot all come back as
   'Validation: 요청 형식이 올바르지 않습니다.' (EV walk 12-08 03:56, MMC first pass 03:14).
"""
from __future__ import annotations

import json
import unittest

from tools import metadata_manager_mcp as mcp
from tools import metadata_manager_update_plan as update_plan

BARE = '요청 형식이 올바르지 않습니다.'


def answer(error_type, message):
    def dispatch(request):
        return {'version': 1, 'ok': False, 'error': {'type': error_type, 'message': message}}
    return dispatch


def call(server, name, arguments):
    message = {'jsonrpc': '2.0', 'id': 1, 'method': 'tools/call', 'params': {'name': name, 'arguments': arguments}}
    return json.loads(server.handle_line(json.dumps(message, ensure_ascii=False)))['result']


class StepSixNamesTheRegenerationToolTest(unittest.TestCase):
    def test_step_six_starts_with_the_approved_roster_regeneration_and_its_runbook(self):
        tools, changes = update_plan.step_plan(6)
        self.assertEqual(tools[0]['tool'], 'repo:backend/tools/regenerate_approved_roster.py')
        self.assertIn('--expected-ids', tools[0]['arguments'])
        notes = ' '.join(change['note'] for change in changes)
        self.assertIn('docs/metadata-manager/regenerate-runbook.md', notes)
        self.assertNotIn('crosswalk 도구가 없어 막혀 있습니다', notes)

    def test_step_six_keeps_the_lock_row_and_its_tools(self):
        tools, changes = update_plan.step_plan(6)
        names = [tool['tool'] for tool in tools]
        for kept in ('store:make_lock.py', 'store:verify_lock.py',
                     'repo:backend/tools/export_canonical_metadata.py',
                     'repo:backend/tools/sync_student_stats_from_extracted.py'):
            self.assertIn(kept, names)
        self.assertIn('ba-data.lock', [change['target'] for change in changes])


class ValidationAnswerNamesTheArgumentsTest(unittest.TestCase):
    def test_bad_values_get_the_argument_line(self):
        server = mcp.Server(dispatch=answer('Validation', BARE), log=lambda text: None)
        for arguments in ({'step_number': 6, 'expected_snapshot_id': None},
                          {'step_number': '6', 'expected_snapshot_id': 'a' * 64},
                          {'step_number': 6, 'expected_snapshot_id': 'stale-snapshot'}):
            result = call(server, 'update_step_dry_run', arguments)
            text = result['content'][0]['text']
            self.assertTrue(result['isError'], arguments)
            self.assertTrue(text.startswith('Validation: ' + BARE), text)
            self.assertIn('step_number(정수 1~99 · 필수', text)
            self.assertIn('expected_snapshot_id(문자열 64자 16진수 · 필수', text)
            self.assertIn('update_plan_get', text)

    def test_other_errors_are_unchanged(self):
        server = mcp.Server(dispatch=answer('NotFound', '계획에 없는 단계입니다.'), log=lambda text: None)
        result = call(server, 'update_step_dry_run', {'step_number': 10, 'expected_snapshot_id': 'a' * 64})
        self.assertEqual(result['content'][0]['text'], 'NotFound: 계획에 없는 단계입니다.')


if __name__ == '__main__':
    unittest.main()
