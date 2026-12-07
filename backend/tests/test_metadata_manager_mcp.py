"""MMC C1 · C2 · D1b: read-only stdio MCP server for the metadata manager, and the single update step table."""
from __future__ import annotations

import base64
from copy import deepcopy
import hashlib
import io
import json
import os
from pathlib import Path
import queue
import re
import subprocess
import sys
import tempfile
import threading
import time
import unittest

from jsonschema import Draft202012Validator

from tools import metadata_manager_mcp as mcp
from tools import metadata_manager_read_b as read_b
from tools import metadata_manager_update_plan as update_plan

V7 = Path(__file__).resolve().parents[2]
CONTRACTS = V7 / 'contracts'
SERVER = V7 / 'backend/tools/metadata_manager_mcp.py'
EXPECTED_TOOLS = (
    'status', 'sources_get', 'capabilities', 'students_list', 'students_basic_get', 'students_forms_get',
    'students_aliases_get', 'students_aliases_index', 'items_list', 'overview_get', 'students_detail_get',
    'students_gifts_get', 'students_growth_get', 'installations_links_get', 'recognition_get', 'generation_get',
    'changes_get', 'update_plan_get', 'release_plan_get', 'write_capabilities', 'update_step_dry_run',
    'release_build_dry_run', 'update_detect', 'update_candidates_get', 'update_student_approvals_get')
RECORDING_WRITES = ('checks.acknowledge', 'changes.approve', 'changes.hold', 'release.bundle.set',
                    'students.aliases.set', 'items.name.set',
                    # MMC M3: a person approves new students on the screen only (form.get is screen-only as well)
                    'update.candidates.student.approve', 'update.candidates.student.hold',
                    'update.candidates.student.form.get')
SHA_A = 'a' * 64
REQUIRED_ARGS = {'student_id': 'synthetic_a', 'step_number': 1, 'expected_snapshot_id': SHA_A}
DEFAULT_BUDGET = 16 * 1024  # CM K2 / C2-5: default-argument response per tool
LIST_TOOLS = ('students_list', 'items_list', 'installations_links_get', 'recognition_get', 'update_candidates_get')
DEFAULT_LIMITS = {'students_list': 5, 'items_list': 10, 'installations_links_get': 20, 'recognition_get': 10,
                  'generation_get': 8, 'changes_get': 10, 'update_candidates_get': 10}
BIG_TOOLS = {'students_basic_get': 17, 'students_detail_get': 20, 'students_gifts_get': 32, 'students_growth_get': 45}
KNOWN_OVER_BUDGET = {'generation_get'}
PATH_LIKE = re.compile(r'[A-Za-z]:[\\/]|\\Users\\|/Users/')


def load(path):
    return json.loads(Path(path).read_text(encoding='utf-8'))


def contract_defs(key):
    return load(CONTRACTS / mcp.CONTRACT_FILES[key])['$defs']


def fixture_pages():
    """Contract fixture response for each full method name."""
    pages = {}
    for path in (CONTRACTS / 'fixtures/developer_tools_metadata_read_v1.json',
                 CONTRACTS / 'fixtures/developer_tools_metadata_read_b_v1.json',
                 CONTRACTS / 'developer-tools-metadata-write-v1.fixtures.json'):
        for case in load(path)['cases']:
            method = case['request']['method']
            if case['response'].get('ok'):
                pages.setdefault(method, case['response'])
    for case in load(CONTRACTS / 'developer-tools-metadata-generation-v1.fixtures.json')['valid']:
        if case['name'] == 'all_five_recipe_kinds':
            pages['metadata.manager.generation.get'] = case['instance']
    detect = load(CONTRACTS / 'developer-tools-metadata-detect-v1.fixtures.json')
    detect_cases = {case['id']: case for case in detect['cases']}
    for case_id in ('detect_quick_unconfirmed', 'candidates_new'):  # a candidates page with rows for the summary
        pages[detect_cases[case_id]['request']['method']] = detect_cases[case_id]['response']
    additions = {case['id']: case for case in load(CONTRACTS / 'developer-tools-metadata-additions-v1.fixtures.json')['cases']}
    pages[additions['approvals_get']['request']['method']] = additions['approvals_get']['response']  # MMC M3
    return pages


def request_validators():
    validators = {}
    for name, key, request_def, *_ in mcp.TOOLS:
        defs = contract_defs(key)
        method = defs[request_def]['properties']['method']['const']
        validators[method] = Draft202012Validator({'$defs': defs, '$ref': '#/$defs/' + request_def})
    return validators


class FixtureBackend:
    """Stands in for developer_tools.dispatch: checks each request against the contract, returns the fixture."""

    def __init__(self):
        self.pages, self.validators, self.requests = fixture_pages(), request_validators(), []

    def __call__(self, request):
        self.requests.append(deepcopy(request))
        if request['method'] in RECORDING_WRITES or request['method'] not in self.validators:
            raise AssertionError('recording write or unknown method reached the backend: ' + request['method'])
        if not self.validators[request['method']].is_valid(request):
            return {'version': 1, 'ok': False, 'error': {'type': 'Validation', 'message': '요청 형식이 올바르지 않습니다.'}}
        return deepcopy(self.pages[request['method']])


def rpc(server, method, params=None, request_id=1):
    message = {'jsonrpc': '2.0', 'id': request_id, 'method': method}
    if params is not None:
        message['params'] = params
    return json.loads(server.handle_line(json.dumps(message, ensure_ascii=False)))


def call(server, name, arguments=None):
    params = {'name': name} if arguments is None else {'name': name, 'arguments': arguments}
    return rpc(server, 'tools/call', params)


def default_arguments(server, name):
    return {arg: REQUIRED_ARGS[arg] for arg in server.table[name]['required']}


def full_arguments(server, name):
    """Default arguments, asking list tools for the contract Page as it is."""
    return {**default_arguments(server, name), **({'detail': 'full'} if name in LIST_TOOLS else {})}


class HandshakeAndProtocolTest(unittest.TestCase):
    def setUp(self):
        self.backend = FixtureBackend()
        self.server = mcp.Server(dispatch=self.backend, log=lambda text: None)

    def test_initialize_negotiates_supported_versions(self):
        for requested, answered in (('2025-06-18', '2025-06-18'), ('2025-11-25', '2025-11-25'),
                                    ('2024-11-05', '2024-11-05'), ('2099-01-01', mcp.LATEST_VERSION),
                                    (None, mcp.LATEST_VERSION)):
            params = {'capabilities': {}, 'clientInfo': {'name': 't', 'version': '0'}}
            if requested is not None:
                params['protocolVersion'] = requested
            result = rpc(self.server, 'initialize', params)['result']
            self.assertEqual(result['protocolVersion'], answered)
            self.assertEqual(result['capabilities'], {'tools': {'listChanged': False}})
            self.assertEqual(result['serverInfo'], {'name': 'ba-planner-metadata', 'version': '1'})
        self.assertEqual(mcp.LATEST_VERSION, '2025-11-25')

    def test_instructions_name_every_placeholder_tool(self):
        instructions = rpc(self.server, 'initialize', {'protocolVersion': '2025-06-18'})['result']['instructions']
        # G5H (CM 2026-11-24 17:30): the ⑧ plan and its dry run derive their states from facts, so they left the list.
        self.assertEqual([name for name, _why in mcp.PLACEHOLDER_TOOLS],
                         ['overview_get', 'changes_get', 'release_plan_get', 'release_build_dry_run',
                          'installations_links_get'])
        for name, why in mcp.PLACEHOLDER_TOOLS:
            self.assertIn(f'{name}({why})', instructions)
        self.assertNotIn('update_plan_get(', instructions)
        self.assertIn('문제 없음', instructions)
        self.assertNotIn('\n', instructions)

    def test_notifications_get_no_reply_and_ping_answers(self):
        for method in ('notifications/initialized', 'notifications/cancelled', 'notifications/unknown'):
            self.assertIsNone(self.server.handle_line(json.dumps({'jsonrpc': '2.0', 'method': method})))
        self.assertEqual(rpc(self.server, 'ping'), {'jsonrpc': '2.0', 'id': 1, 'result': {}})
        self.assertIsNone(self.server.handle_line(b'  \n'))

    def test_protocol_errors(self):
        def code(line):
            return json.loads(self.server.handle_line(line))['error']['code']
        self.assertEqual(code('{not json'), -32700)
        self.assertEqual(code(b'\xff\xfe'), -32700)
        self.assertEqual(code('[{"jsonrpc":"2.0","id":1,"method":"ping"}]'), -32600)
        self.assertEqual(code('"text"'), -32600)
        self.assertEqual(code('{"jsonrpc":"1.0","id":1,"method":"ping"}'), -32600)
        self.assertEqual(code('{"jsonrpc":"2.0","id":{"x":1},"method":"ping"}'), -32600)
        self.assertEqual(code('{"jsonrpc":"2.0","id":1,"method":"resources/list"}'), -32601)
        # A 2026-07-28 client probes with server/discover; -32601 lets a dual-era client fall back to initialize.
        self.assertEqual(code('{"jsonrpc":"2.0","id":1,"method":"server/discover"}'), -32601)
        self.assertEqual(code('{"jsonrpc":"2.0","id":1,"method":"tools/call","params":[1]}'), -32602)
        self.assertEqual(self.backend.requests, [])

    def test_serve_loop_over_fake_stdio(self):
        lines = [
            {'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': {'protocolVersion': '2025-06-18'}},
            {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
            {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
            {'jsonrpc': '2.0', 'id': 'three', 'method': 'tools/call', 'params': {'name': 'status'}},
        ]
        stdin = io.BytesIO(b''.join(json.dumps(line, ensure_ascii=False).encode() + b'\n' for line in lines))
        stdout = io.BytesIO()
        self.assertEqual(self.server.serve(stdin, stdout), 0)
        replies = stdout.getvalue().decode('utf-8').split('\n')
        self.assertEqual(replies[-1], '')
        replies = [json.loads(line) for line in replies[:-1]]
        self.assertEqual([reply['id'] for reply in replies], [1, 2, 'three'])
        self.assertEqual(len(replies[1]['result']['tools']), len(EXPECTED_TOOLS))
        self.assertFalse(replies[2]['result']['isError'])


class ToolListTest(unittest.TestCase):
    def setUp(self):
        self.server = mcp.Server(dispatch=FixtureBackend(), log=lambda text: None)
        self.tools = rpc(self.server, 'tools/list')['result']['tools']

    def test_exactly_the_24_tools(self):
        self.assertEqual([tool['name'] for tool in self.tools], list(EXPECTED_TOOLS))
        for tool in self.tools:
            self.assertEqual(set(tool), {'name', 'title', 'description', 'inputSchema', 'annotations'})
            self.assertEqual(tool['annotations'], mcp.ANNOTATIONS)
            self.assertLessEqual(len('mcp__ba-planner-metadata__' + tool['name']), 64)
            self.assertTrue(tool['title'] and tool['description'])
        names = {tool['name'] for tool in self.tools}
        for hidden in mcp.NOT_EXPOSED:
            self.assertNotIn(hidden, names)

    def test_input_schema_is_the_contract_params_without_fixed_arguments(self):
        for tool, (name, key, request_def, _, _, defaults, fixed) in zip(self.tools, mcp.TOOLS):
            params = contract_defs(key)[request_def]['properties']['params']
            schema = tool['inputSchema']
            extra = {'detail'} if name in LIST_TOOLS else set()
            # additions-v1 approvals.get writes "no arguments" as an empty object only (maxProperties 0)
            self.assertEqual(set(schema['properties']), set(params.get('properties', {})) - set(fixed) | extra, name)
            self.assertFalse(schema['additionalProperties'])
            self.assertEqual(set(schema['required']), set(params.get('required', [])) - set(defaults) - set(fixed))
            for arg, value in defaults.items():
                self.assertEqual(schema['properties'][arg]['default'], value)
            text = json.dumps(schema)
            self.assertNotIn('$ref', text)
            self.assertNotIn('preview_id', text)
        limits = {tool['name']: tool['inputSchema']['properties']['limit'] for tool in self.tools
                  if 'limit' in tool['inputSchema']['properties']}
        self.assertEqual({name: limit['default'] for name, limit in limits.items()}, DEFAULT_LIMITS)  # C2-1
        for name, limit in limits.items():
            self.assertEqual(limit['maximum'], 200)
            self.assertIn(f'기본 {DEFAULT_LIMITS[name]},', limit['description'])

    def test_detail_argument_only_on_the_five_list_tools(self):
        for tool in self.tools:
            detail = tool['inputSchema']['properties'].get('detail')
            if tool['name'] in LIST_TOOLS:
                self.assertEqual((detail['enum'], detail['default']), (['summary', 'full'], 'summary'))
                self.assertNotIn('detail', tool['inputSchema']['required'])
            else:
                self.assertIsNone(detail, tool['name'])

    def test_generation_targets_are_described_not_enumerated(self):
        targets = next(tool for tool in self.tools if tool['name'] == 'generation_get')['inputSchema']['properties']['target_ids']
        self.assertNotIn('enum', json.dumps(targets))
        self.assertIn('categories[].id', targets['description'])
        self.assertEqual((targets['maxItems'], targets['uniqueItems']), (32, True))

    def test_large_single_student_tools_say_their_size(self):
        by_name = {tool['name']: tool['description'] for tool in self.tools}
        for name, kb in BIG_TOOLS.items():
            self.assertIn(f'응답이 큽니다(학생 한 명에 약 {kb} KB) — 꼭 필요한 학생만', by_name[name])
        self.assertEqual(sum('응답이 큽니다' in text for text in by_name.values()), 4)

    def test_update_tools_start_quick_and_never_propose_a_student_id(self):
        by_name = {tool['name']: tool for tool in self.tools}
        detect_tool, candidates = by_name['update_detect'], by_name['update_candidates_get']
        self.assertEqual((detect_tool['inputSchema']['properties']['mode']['default'],
                          detect_tool['inputSchema']['required']), ('quick', []))
        # MMC T5 (rehearsal 11-25, CM 16:35): the guide's full condition — unconfirmed, or updated without registered
        self.assertIn('"확인 필요"일 때와 "업데이트됨"인데 installed.registered가 null일 때만 mode full', detect_tool['description'])
        self.assertIn('아무것도 쓰지 않는다', detect_tool['description'])
        self.assertEqual(candidates['inputSchema']['required'], [])
        self.assertIn('no_new_version', candidates['description'])
        # CM 2026-11-23 23:12: a person names each new student when approving; no tool proposes an id.
        self.assertIn('id를 제안하지 않는다', candidates['description'])
        instructions = rpc(self.server, 'initialize', {'protocolVersion': '2025-06-18'})['result']['instructions']
        self.assertIn('제안하지 않습니다', instructions)
        self.assertIn(f'나머지 {len(mcp.TOOLS) - len(mcp.PLACEHOLDER_TOOLS)}개 도구', instructions)
        self.assertIn(f'목록 {len(LIST_TOOLS)}개(' + ' · '.join(LIST_TOOLS) + ')', instructions)

    def test_dry_run_descriptions_say_static_jp_table(self):
        by_name = {tool['name']: tool['description'] for tool in self.tools}
        for name in ('update_step_dry_run', 'update_plan_get'):
            self.assertIn('JP M5 정적 표', by_name[name])
            self.assertIn('실행 결과 아님', by_name[name])
            self.assertIn('런북 A', by_name[name])


class ToolCallTest(unittest.TestCase):
    def setUp(self):
        self.backend = FixtureBackend()
        self.server = mcp.Server(dispatch=self.backend, log=lambda text: None)

    def test_every_tool_round_trips_its_fixture_page_in_text_only(self):
        pages = fixture_pages()
        for name in EXPECTED_TOOLS:
            reply = call(self.server, name, full_arguments(self.server, name))
            result = reply['result']
            self.assertEqual(set(result), {'content', 'isError'}, name)  # K1: no structuredContent
            self.assertFalse(result['isError'], name)
            self.assertEqual(len(result['content']), 1)
            self.assertEqual(result['content'][0]['type'], 'text')
            text = result['content'][0]['text']
            self.assertNotIn('\n', text)
            method = self.server.table[name]['method']
            self.assertEqual(json.loads(text), pages[method]['result'], name)
        self.assertEqual([request['method'] for request in self.backend.requests],
                         [self.server.table[name]['method'] for name in EXPECTED_TOOLS])

    def test_default_arguments_fill_a_valid_contract_request(self):
        for name in EXPECTED_TOOLS:
            call(self.server, name, default_arguments(self.server, name))
        validators = request_validators()
        for request in self.backend.requests:
            self.assertTrue(validators[request['method']].is_valid(request), request['method'])
        by_method = {request['method']: request['params'] for request in self.backend.requests}
        self.assertEqual(by_method['metadata.manager.recognition.get'],
                         {'query': '', 'filter_ids': [], 'category_ids': [], 'cursor': None, 'limit': 10,
                          'resolution_id': '1280x720', 'preview_id': None, 'snapshot_id': None})
        for request in self.backend.requests:
            self.assertNotIn('detail', request['params'])  # MCP-layer argument, never sent to the backend
            name = request['method'][len(mcp.PREFIX):].replace('.', '_')
            if name in DEFAULT_LIMITS:
                self.assertEqual(request['params']['limit'], DEFAULT_LIMITS[name])
        self.assertEqual(by_method['metadata.manager.generation.get']['preview_id'], None)
        self.assertEqual(by_method['metadata.manager.students.list']['server'], 'all')
        self.assertEqual(by_method['metadata.manager.changes.get']['base_id'], None)

    def test_default_responses_fit_the_16_kib_budget(self):
        sizes = {}
        for name in EXPECTED_TOOLS:
            text = call(self.server, name, default_arguments(self.server, name))['result']['content'][0]['text']
            sizes[name] = len(text.encode('utf-8'))
        self.assertEqual(len(sizes), len(EXPECTED_TOOLS))
        over = {name: size for name, size in sizes.items() if size > DEFAULT_BUDGET}
        # Known and reported (C1 output, K2 proposal): the generation fixture page holds 26 rows
        # (made with limit 200) plus about 9 KB of coverage and categories. A new tool over budget fails.
        self.assertEqual(set(over), KNOWN_OVER_BUDGET)
        self.assertTrue(all(size <= mcp.MAX_TEXT_BYTES for size in sizes.values()))

    def test_given_arguments_override_defaults_and_fixed_arguments_cannot_be_sent(self):
        call(self.server, 'students_list', {'query': '합성', 'limit': 12, 'server': 'kr', 'detail': 'full'})
        self.assertEqual(self.backend.requests[-1]['params'],
                         {'query': '합성', 'filter_ids': [], 'category_ids': [], 'cursor': None, 'limit': 12, 'server': 'kr'})
        for name, arguments in (('recognition_get', {'preview_id': 'x'}), ('recognition_get', {'snapshot_id': SHA_A}),
                                ('generation_get', {'preview_id': 'x'})):
            self.assertEqual(call(self.server, name, arguments)['error']['code'], -32602)

    def test_bad_arguments_are_refused(self):
        count = len(self.backend.requests)
        for name, arguments in (('status', {'extra': 1}), ('students_list', {'path': 'C:/x'}), ('status', [1]),
                                ('status', 'text'), ('students_basic_get', {}), ('update_step_dry_run', {'step_number': 1}),
                                ('students_list', {'detail': 'short'}), ('students_list', {'detail': None}),
                                ('status', {'detail': 'full'}), ('changes_get', {'detail': 'summary'}),
                                ('update_detect', {'path': 'C:/Games'}),
                                ('update_candidates_get', {'install_root': 'x'}),
                                ('update_detect', {'detail': 'full'})):
            self.assertEqual(call(self.server, name, arguments)['error']['code'], -32602, (name, arguments))
        self.assertEqual(len(self.backend.requests), count)
        # Type and range go to the backend's closed checks (here: the contract) and come back as Validation.
        for name, arguments in (('students_list', {'limit': 0}), ('students_list', {'limit': 201}),
                                ('students_list', {'limit': '20'}), ('students_list', {'server': 'cn'}),
                                ('students_basic_get', {'student_id': 'Bad-ID'}),
                                ('update_step_dry_run', {'step_number': 0, 'expected_snapshot_id': SHA_A}),
                                ('update_step_dry_run', {'step_number': 1, 'expected_snapshot_id': 'abc'}),
                                ('generation_get', {'filter_ids': ['nope']}),
                                ('generation_get', {'target_ids': ['target.nope']}),
                                ('update_detect', {'mode': 'deep'}), ('update_candidates_get', {'kind_ids': ['npc']}),
                                ('update_candidates_get', {'cursor': 'c3ludGhldGlj'}),
                                ('update_candidates_get', {'to_version_id': '..\\jp-1.74.0'})):
            result = call(self.server, name, arguments)['result']
            self.assertTrue(result['isError'], (name, arguments))
            self.assertEqual(set(result), {'content', 'isError'})
            self.assertTrue(result['content'][0]['text'].startswith('Validation: '))

    def test_unknown_and_unexposed_tools_are_refused(self):
        for name in ('nope', 'checks_acknowledge', 'changes_approve', 'changes_hold', 'release_bundle_set',
                     'students_aliases_set', 'items_name_set', 'metadata.manager.status', None, 3):
            reply = rpc(self.server, 'tools/call', {'name': name, 'arguments': {}})
            self.assertEqual(reply['error']['code'], -32602, name)
        self.assertEqual(self.backend.requests, [])

    def test_summary_only_removes_listed_row_fields_and_names_them_last(self):
        for name in LIST_TOOLS:
            full = json.loads(call(self.server, name, {'detail': 'full'})['result']['content'][0]['text'])
            summary = json.loads(call(self.server, name)['result']['content'][0]['text'])
            self.assertNotIn('omitted', full)
            self.assertEqual(list(summary)[-1], 'omitted', name)
            row_key, fields = mcp.SUMMARY_FIELDS[name]
            present = [field for field in fields if any(field in row for row in full['data'][row_key])]
            self.assertEqual(summary.pop('omitted'), [f'data.{row_key}[].{field}' for field in present])
            expected = deepcopy(full)
            for row in expected['data'][row_key]:
                for field in fields:
                    row.pop(field, None)
            self.assertEqual(summary, expected, name)  # removal only: nothing renamed, added or recomputed
            # The contract fixtures carry no link rows; the synthetic test below and the real process cover it.
            self.assertEqual(bool(present), name != 'installations_links_get', name)

    def test_summary_of_link_rows(self):
        row = {'id': 'link.' + 'b' * 64, 'label': 'synthetic.png', 'planner_path': 'backend/assets/synthetic.png',
               'status': {'kind': 'unknown', 'code': 'not_verified', 'text': '합성'}, 'address_key': 'synthetic/a',
               'address_note': None, 'bundle': 'synthetic.bundle', 'bundle_note': None, 'texture': 'synthetic',
               'detail_note': '합성 설명', 'facts': [{'label': '합성', 'value': '1'}], 'explanation': None}
        page = {'schema_version': 1, 'availability': 'partial', 'snapshot_id': SHA_A, 'state_revision': None,
                'data': {'rows': [row], 'total': 1, 'next_cursor': None}, 'unavailable_reasons': ['installation_not_probed']}
        server = mcp.Server(dispatch=lambda request: {'version': 1, 'ok': True, 'result': deepcopy(page)},
                            log=lambda text: None)
        summary = json.loads(call(server, 'installations_links_get')['result']['content'][0]['text'])
        self.assertEqual(summary['omitted'], ['data.rows[].detail_note', 'data.rows[].facts', 'data.rows[].explanation'])
        self.assertEqual(summary['data']['rows'], [{key: value for key, value in row.items()
                                                    if key not in ('detail_note', 'facts', 'explanation')}])
        self.assertEqual(summary['data']['total'], 1)

    def test_summary_of_an_unavailable_page_is_the_page_with_an_empty_omitted(self):
        page = {'schema_version': 1, 'availability': 'unavailable', 'snapshot_id': SHA_A, 'state_revision': None,
                'data': None, 'unavailable_reasons': ['catalog_unavailable']}
        server = mcp.Server(dispatch=lambda request: {'version': 1, 'ok': True, 'result': page}, log=lambda text: None)
        self.assertEqual(json.loads(call(server, 'students_list')['result']['content'][0]['text']), {**page, 'omitted': []})
        self.assertEqual(json.loads(call(server, 'students_list', {'detail': 'full'})['result']['content'][0]['text']), page)

    def test_contract_errors_are_tool_errors_with_type_and_message(self):
        errors = load(CONTRACTS / 'developer-tools-metadata-write-v1.fixtures.json')['errors']
        self.assertEqual(len(errors), 10)
        for error in errors:
            server = mcp.Server(dispatch=lambda request, error=error: deepcopy(error), log=lambda text: None)
            result = call(server, 'status')['result']
            self.assertEqual(result, {'content': [{'type': 'text', 'text':
                                      f"{error['error']['type']}: {error['error']['message']}"}], 'isError': True})

    def test_backend_exception_is_internal_error_without_details(self):
        logged = []

        def broken(request):
            raise OSError(r'C:\Users\someone\secret\path')
        server = mcp.Server(dispatch=broken, log=logged.append)
        reply = call(server, 'status')
        self.assertEqual(reply['error'], {'code': -32603, 'message': 'Internal error'})
        self.assertEqual(logged, ['ba-planner-metadata: internal error OSError'])
        server = mcp.Server(dispatch=lambda request: {'ok': True}, log=logged.append)
        self.assertEqual(call(server, 'status')['error']['code'], -32603)

    def test_oversized_response_is_refused(self):
        page = {'schema_version': 1, 'availability': 'available', 'snapshot_id': SHA_A, 'state_revision': None,
                'data': {'rows': ['가' * 1000] * 30}, 'unavailable_reasons': []}
        server = mcp.Server(dispatch=lambda request: {'version': 1, 'ok': True, 'result': page}, log=lambda text: None)
        result = call(server, 'status')['result']
        self.assertTrue(result['isError'])
        self.assertRegex(result['content'][0]['text'], r'^응답이 너무 큽니다\(\d+\.\d KiB\) — limit을 줄이거나')

    def test_png_payload_is_replaced_by_size_and_digest(self):
        raw = b'\x89PNG\r\n\x1a\n' + bytes(range(40))
        image = {'mime': 'image/png', 'encoding': 'base64', 'data': base64.b64encode(raw).decode(),
                 'sha256': SHA_A, 'pixel_sha256': SHA_A, 'dimensions': {'width': 1, 'height': 1}}
        page = {'schema_version': 1, 'availability': 'available', 'snapshot_id': SHA_A, 'state_revision': None,
                'data': {'preview': {'image': image}, 'list': [image]}, 'unavailable_reasons': []}
        server = mcp.Server(dispatch=lambda request: {'version': 1, 'ok': True, 'result': page}, log=lambda text: None)
        text = call(server, 'status')['result']['content'][0]['text']
        self.assertNotIn(image['data'], text)
        decoded = json.loads(text)
        self.assertEqual(decoded['data']['preview']['image']['data'],
                         f'(생략 · PNG {len(raw)} · sha256 {hashlib.sha256(raw).hexdigest()[:12]})')
        self.assertEqual(decoded['data']['list'][0]['sha256'], SHA_A)

    def test_recording_writes_never_reach_the_backend(self):
        for name in EXPECTED_TOOLS:
            call(self.server, name, default_arguments(self.server, name))
        self.assertEqual(len(self.backend.requests), len(EXPECTED_TOOLS))
        self.assertFalse(any(request['method'] in RECORDING_WRITES for request in self.backend.requests))
        # Even called directly, the dispatcher refuses anything outside the tool methods.
        for method in [mcp.PREFIX + write for write in RECORDING_WRITES] + ['metadata.list', 'metadata.save']:
            with self.assertRaises(RuntimeError):
                self.server._dispatch({'version': 1, 'method': method, 'params': {}})
        self.assertEqual(len(self.backend.requests), len(EXPECTED_TOOLS))

    def test_responses_carry_no_paths_or_user_values(self):
        texts = [json.dumps(rpc(self.server, 'tools/list'), ensure_ascii=False)]
        texts.append(json.dumps(rpc(self.server, 'initialize', {'protocolVersion': '2025-06-18'}), ensure_ascii=False))
        for name in EXPECTED_TOOLS:
            texts.append(json.dumps(call(self.server, name, default_arguments(self.server, name)), ensure_ascii=False))
        joined = '\n'.join(texts)
        self.assertIsNone(PATH_LIKE.search(joined))
        self.assertNotIn(tempfile.gettempdir(), joined)
        for key in ('USERNAME', 'USERPROFILE', 'BA_PLANNER_USER_DIR', 'LOCALAPPDATA'):
            value = os.environ.get(key)
            if value and len(value) >= 3:
                self.assertNotIn(value, joined, key)

    def test_missing_contracts_fail_closed(self):
        with tempfile.TemporaryDirectory() as folder:
            with self.assertRaises(mcp.ContractError):
                mcp.Server(dispatch=FixtureBackend(), contracts_dir=folder)
            for key, name in mcp.CONTRACT_FILES.items():
                if key != 'write':
                    Path(folder, name).write_bytes((CONTRACTS / name).read_bytes())
            with self.assertRaises(mcp.ContractError):
                mcp.Server(dispatch=FixtureBackend(), contracts_dir=folder)
            Path(folder, mcp.CONTRACT_FILES['write']).write_text('{"$defs": {}}', encoding='utf-8')
            with self.assertRaises(mcp.ContractError):
                mcp.Server(dispatch=FixtureBackend(), contracts_dir=folder)

    def test_external_refs_fail_closed(self):
        with self.assertRaises(mcp.ContractError):
            mcp._expand({'$ref': 'https://example.invalid/x.json#/$defs/a'}, {})


class UpdatePlanTableTest(unittest.TestCase):
    def setUp(self):
        defs = contract_defs('write')
        self.tool = Draft202012Validator({'$defs': defs, '$ref': '#/$defs/dry_run_tool'})
        self.change = Draft202012Validator({'$defs': defs, '$ref': '#/$defs/dry_run_change'})

    def test_one_table_with_runbook_ids_for_every_step(self):
        self.assertIs(read_b.STEPS, update_plan.STEPS)
        self.assertEqual(len(update_plan.STEPS), 9)
        self.assertEqual(sorted(update_plan.RUNBOOK_IDS), list(range(1, 10)))
        for number in range(1, 10):
            ids = update_plan.RUNBOOK_IDS[number]
            self.assertRegex(ids, r'^J\d+')
            tools, changes = update_plan.step_plan(number)
            self.assertTrue(tools and changes)
            for tool in tools:
                self.assertTrue(self.tool.is_valid(tool), tool)
            tagged = set()
            for change in changes:
                self.assertTrue(self.change.is_valid(change), change)
                tag = re.match(r'^\[([^\]]+)\] ', change['note'])
                self.assertIsNotNone(tag, change['note'])
                tagged |= set(re.findall(r'[JA]\d+(?:-\d+)?', tag.group(1)))
            # Every note is tagged, and together the tags name exactly the step's runbook IDs.
            self.assertEqual(tagged, set(re.findall(r'[JA]\d+(?:-\d+)?', ids)), number)

    def test_step_five_writes_the_store_changelog(self):
        tools, changes = update_plan.step_plan(5)
        self.assertEqual(tools[0]['tool'], 'store:diff_versions.py')
        self.assertIn({'kind': 'store', 'target': 'changelog/jp', 'change': 'add'},
                      [{key: change[key] for key in ('kind', 'target', 'change')} for change in changes])
        self.assertNotIn('none', [change['kind'] for change in changes])

    def test_research_regression_stays_after_the_lock_and_does_not_block_it(self):
        self.assertEqual(update_plan.STEPS.index('연구 회귀 검사'), 7)
        self.assertLess(update_plan.STEPS.index('사용자 승인·고정 버전 갱신·동기화'), update_plan.STEPS.index('연구 회귀 검사'))
        _, changes = update_plan.step_plan(8)
        self.assertIn('production lock · 배포를 막지 않고', changes[0]['note'])

    def test_step_plan_returns_copies_and_unknown_steps_have_no_tools(self):
        tools, changes = update_plan.step_plan(5)
        tools.clear()
        changes[0]['note'] = 'changed'
        self.assertTrue(update_plan.step_plan(5)[0])
        self.assertNotEqual(update_plan.step_plan(5)[1][0]['note'], 'changed')
        self.assertEqual(update_plan.step_plan(42), ([], [{'kind': 'none', 'target': None, 'change': 'none',
                                                          'note': '이 단계의 실행 도구가 정해지지 않았습니다.'}]))


def _fingerprint(root):
    return sorted((str(path.relative_to(root)), path.stat().st_size if path.is_file() else -1)
                  for path in Path(root).rglob('*'))


class RealStdioTest(unittest.TestCase):
    """One real server process (-I -B) on isolated folders: read-only, exit 0 at EOF, no folder created."""

    def test_real_process_round_trip(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / 'cwd').mkdir()
            env = {key: value for key, value in os.environ.items() if not key.startswith('BA_')}
            env.update(BA_PLANNER_USER_DIR=str(root / 'user'), LOCALAPPDATA=str(root / 'local'),
                       BA_CLIENT_DATA_DIR=str(root / 'no-store'), BA_PLANNER_DISABLE_GAME_DISCOVERY='1',
                       BA_PLANNER_JP_CLIENT_DIR=str(root / 'no-client'))
            before = _fingerprint(root)
            started = time.monotonic()
            process = subprocess.Popen([sys.executable, '-I', '-B', str(SERVER)], stdin=subprocess.PIPE,
                                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env, cwd=str(root / 'cwd'))
            lines = queue.Queue()
            threading.Thread(target=lambda: [lines.put(line) for line in process.stdout], daemon=True).start()
            replies, timings, sizes = [], {}, {}
            try:
                def send(message, label=None):
                    sent = time.monotonic()
                    process.stdin.write(json.dumps(message, ensure_ascii=False).encode() + b'\n')
                    process.stdin.flush()
                    if 'id' not in message:
                        return None
                    reply = json.loads(lines.get(timeout=60))
                    timings[label or message['method']] = time.monotonic() - sent
                    replies.append(reply)
                    self.assertEqual(reply['id'], message['id'])
                    return reply

                init = send({'jsonrpc': '2.0', 'id': 1, 'method': 'initialize',
                             'params': {'protocolVersion': '2025-06-18', 'capabilities': {},
                                        'clientInfo': {'name': 'test', 'version': '0'}}})
                self.assertEqual(init['result']['protocolVersion'], '2025-06-18')
                send({'jsonrpc': '2.0', 'method': 'notifications/initialized'})
                tools = send({'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'})['result']['tools']
                self.assertEqual([tool['name'] for tool in tools], list(EXPECTED_TOOLS))
                status = send({'jsonrpc': '2.0', 'id': 3, 'method': 'tools/call',
                               'params': {'name': 'status', 'arguments': {}}}, 'status')['result']
                self.assertFalse(status['isError'])
                plan = send({'jsonrpc': '2.0', 'id': 4, 'method': 'tools/call',
                             'params': {'name': 'update_plan_get', 'arguments': {}}}, 'update_plan_get')['result']
                self.assertFalse(plan['isError'])
                plan_page = json.loads(plan['content'][0]['text'])
                self.assertEqual(len(plan_page['data']['steps']), 9)
                dry = send({'jsonrpc': '2.0', 'id': 5, 'method': 'tools/call', 'params': {
                    'name': 'update_step_dry_run',
                    'arguments': {'step_number': 5, 'expected_snapshot_id': plan_page['snapshot_id']}}},
                    'update_step_dry_run')['result']
                self.assertFalse(dry['isError'], dry['content'][0]['text'])
                dry_plan = json.loads(dry['content'][0]['text'])['data']['plan']
                self.assertFalse(dry_plan['written'])
                self.assertIn('changelog/jp', [change['target'] for change in dry_plan['expected_changes']])
                bad = send({'jsonrpc': '2.0', 'id': 6, 'method': 'tools/call',
                            'params': {'name': 'status', 'arguments': {'path': 'x'}}})
                self.assertEqual(bad['error']['code'], -32602)
                # MMC D1b: detection reaches the backend; with no store and no install it only says so.
                detected = send({'jsonrpc': '2.0', 'id': 50, 'method': 'tools/call',
                                 'params': {'name': 'update_detect', 'arguments': {}}}, 'update_detect')['result']
                self.assertFalse(detected['isError'], detected['content'][0]['text'])
                detected = json.loads(detected['content'][0]['text'])
                self.assertIn(detected['availability'], ('partial', 'unavailable'))
                self.assertTrue(detected['unavailable_reasons'])
                # C2-5: the four list tools answer within the 16 KiB budget on the repository's real data.
                for number, name in enumerate(LIST_TOOLS, 7):
                    listing = send({'jsonrpc': '2.0', 'id': number, 'method': 'tools/call',
                                    'params': {'name': name, 'arguments': {}}}, name)['result']
                    self.assertFalse(listing['isError'], name)
                    text = listing['content'][0]['text']
                    sizes[name] = len(text.encode('utf-8'))
                    page = json.loads(text)
                    row_key, fields = mcp.SUMMARY_FIELDS[name]
                    self.assertEqual(list(page)[-1], 'omitted', name)
                    if page['data'] and page['data'][row_key]:
                        self.assertTrue(page['omitted'], name)
                        self.assertFalse(any(field in row for row in page['data'][row_key] for field in fields), name)
                self.assertTrue(all(size <= DEFAULT_BUDGET for size in sizes.values()), sizes)
                process.stdin.close()
                self.assertEqual(process.wait(timeout=60), 0)
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()
                process.stdout.close()
                stderr = process.stderr.read().decode('utf-8', 'replace')
                process.stderr.close()
            self.assertLess(time.monotonic() - started, 120)
            self.assertEqual(stderr, '')
            self.assertEqual(_fingerprint(root), before)
            self.assertFalse((root / 'user').exists())
            joined = json.dumps(replies, ensure_ascii=False)
            self.assertIsNone(PATH_LIKE.search(joined))
            self.assertNotIn(str(root), joined)
            if os.environ.get('USERNAME', '') and len(os.environ['USERNAME']) >= 3:
                self.assertNotIn(os.environ['USERNAME'], joined)
            self.assertTrue(all(seconds < 60 for seconds in timings.values()), timings)


if __name__ == '__main__':
    unittest.main()
