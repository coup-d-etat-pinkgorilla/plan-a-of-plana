"""Read-only stdio MCP server for the metadata manager (MMC stage C1).

Design: debug/mm_complete_20261117/mcp/design.md, accepted by CM 2026-11-17 21:30 with K1 ~ K5.

- JSON-RPC 2.0 over stdio, one JSON object per line, standard library only. stdout carries only
  JSON-RPC; diagnostics go to stderr. Requests are served one at a time. stdin EOF ends with 0.
- Legacy (initialize-based) MCP only (user decision 2026-11-17 22:2x): the 2026-07-28 stateless
  revision is not served, so its server/discover probe gets -32601 and dual-era clients fall back
  to initialize.
- 25 tools: the 19 metadata manager reads plus write.capabilities, update.step.dry_run and
  release.build.dry_run, which write nothing and start no process, (MMC D1b) update.detect and
  update.candidates.get, which read the JP install, the store and the lock only, and (MMC M3)
  update.candidates.student.approvals.get, which reads the new-student approvals in the review
  records. The recording writes, aliases, item names and the new-student approve and hold are not
  tools; calling them by name is -32602. A person approves new students on the screen only.
- Calls go to the same in-process path as the developer tools (tools.developer_tools.dispatch,
  metadata.manager branch): no migration, no repository set-up, no user folder creation.
- Input schemas come from the approved contracts at start-up (local $ref expanded). Without the
  contract files the server does not start (fail-closed).
- One response channel (K1): content[0].text holds the contract Page as one JSON line; there is
  no structuredContent and no outputSchema.
- C2 (CM 2026-11-17 23:00, MCP layer only, contracts unchanged): per-tool default limits, a summary
  form for the four list tools (detail "summary" by default: row fields removed, paths in omitted;
  detail "full" is the contract Page), a size line on the four large single-student tools, and the
  generation target enum replaced by a description in tools/list.

Run: <v7>/backend/.venv/Scripts/python.exe -I -B <v7>/backend/tools/metadata_manager_mcp.py
"""
from __future__ import annotations

import base64
import contextlib
from copy import deepcopy
from hashlib import sha256
import json
from pathlib import Path
import sys

BACKEND_DIR = Path(__file__).resolve().parents[1]
V7_DIR = BACKEND_DIR.parent
CONTRACTS_DIR = V7_DIR / 'contracts'
PREFIX = 'metadata.manager.'
SUPPORTED_VERSIONS = ('2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05')
LATEST_VERSION = SUPPORTED_VERSIONS[0]
SERVER_INFO = {'name': 'ba-planner-metadata', 'version': '1'}
MAX_TEXT_BYTES = 64 * 1024
ANNOTATIONS = {'readOnlyHint': True, 'destructiveHint': False, 'idempotentHint': True, 'openWorldHint': False}
CONTRACT_FILES = {
    'read': 'developer-tools-metadata-read-v1.schema.json',
    'read_b': 'developer-tools-metadata-read-b-v1.schema.json',
    'generation': 'developer-tools-metadata-generation-v1.schema.json',
    'write': 'developer-tools-metadata-write-v1.schema.json',
    'detect': 'developer-tools-metadata-detect-v1.schema.json',
    'additions': 'developer-tools-metadata-additions-v1.schema.json',
}
# The writes this server never exposes (named here so a call by name is refused, never routed).
NOT_EXPOSED = ('checks_acknowledge', 'changes_approve', 'changes_hold', 'release_bundle_set',
               'students_aliases_set', 'items_name_set',
               # MMC M3 (regen design §3, CM 2026-11-24 17:30): new students are approved on the screen by a person only
               'update_candidates_student_approve', 'update_candidates_student_hold')

PLACEHOLDER_TOOLS = (
    ('overview_get', '점검 실행 기록이 없습니다 — 학생 묶음의 완결성 수(통과/전체)는 읽을 때 계산한 값입니다'),
    ('changes_get', '새 JP 버전이 적재되기 전에는 비교 기준이 없어 빈 목록이고, 적재 뒤에도 아이템 추가 후보만 나옵니다'),
    ('release_plan_get', '배포 기록이 없습니다'),
    ('release_build_dry_run', '점검 기록이 없어 늘 막힘입니다'),
    ('installations_links_get', '설치본 점검을 실행하지 않았습니다'),
)
INSTRUCTIONS = (
    'BA Planner 메타데이터 관리자 읽기 전용 도구입니다. 쓰기(경고 확인 · 승인 · 보류 · 동봉물 확인 · 별명 · 항목 이름)는 '
    '사람이 개발자 도구 화면에서 합니다. 지금 자리만인 도구 — '
    + ' · '.join(f'{name}({why})' for name, why in PLACEHOLDER_TOOLS)
    + '. 이 도구들의 빈 목록이나 "막힘"은 "문제 없음"도 "고장"도 아닙니다(근거 없음). '
    '나머지 20개 도구는 저장소의 실제 자료를 답합니다. 목록 기본 행 수는 도구마다 5 ~ 20행이며 더 볼 때는 next_cursor를 같은 인자와 보냅니다. '
    '목록 5개(students_list · items_list · installations_links_get · recognition_get · update_candidates_get)는 '
    '요약형(detail "summary")이 기본입니다 — '
    '긴 필드를 빼기만 하고, 뺀 필드는 응답 끝 omitted에 적습니다. 계약 Page 그대로가 필요하면 detail "full"을 보냅니다. '
    'JP 업데이트는 update_detect(기본 quick, "확인 필요"이거나 "업데이트됨"인데 등록 여부가 null일 때만 full)로 설치본을 보고, '
    '새 버전이 저장소에 적재된 뒤 '
    'update_candidates_get으로 추가 후보를 봅니다. 후보 0이 사유와 함께 오면 "후보 없음"이 아니라 근거 없음입니다. '
    '새 학생 id는 사람이 승인할 때 정하므로 제안하지 않습니다. 사람이 화면에서 한 새 학생 승인 · 보류는 '
    'update_student_approvals_get으로 봅니다.'
)

LIST_DEFAULTS = {'query': '', 'filter_ids': [], 'category_ids': [], 'cursor': None, 'limit': 20}
ARG_NOTES = {
    'query': '검색어(기본 "").',
    'filter_ids': '필터 ID 목록(기본 []). 앞 응답의 filters에서 고릅니다.',
    'category_ids': '분류 ID 목록(기본 []). 앞 응답의 categories에서 고릅니다.',
    'target_ids': '위치 ID 목록(기본 []). 쓸 수 있는 값은 응답의 categories[].id(예: target.student_portrait)입니다. '
                  '모르는 값은 Validation 오류로 돌아옵니다.',
    'cursor': '더 보기: 앞 응답의 next_cursor(기본 null). 같은 인자와 함께 보냅니다. StaleSnapshot이면 cursor 없이 처음부터 읽습니다.',
    'server': '서버 facet: all · kr · jp(기본 all).',
    'base_id': '비교 기준 ID(기본 null).',
    'resolution_id': '해상도(기본 1280x720).',
    'snapshot_id': 'cursor를 보낼 때는 그 cursor를 준 응답의 snapshot_id를 함께 보냅니다(기본 null).',
    'student_id': '학생 ID(students_list 응답의 id).',
    'step_number': '단계 번호(update_plan_get 응답의 steps[].number).',
    'expected_snapshot_id': '먼저 부른 계획 읽기 도구(update_plan_get 또는 release_plan_get) 응답의 snapshot_id.',
    'mode': 'quick(기본): 버전 · 크기만 비교하고 해시하지 않음. full: 고정 파일 6개를 해시해 version id까지 정함(수 초).',
    'to_version_id': '비교할 새 JP 버전 id(기본 null = 고정되지 않은 적재 버전이 하나일 때 그 버전). '
                     '여러 개면 응답 versions에서 고릅니다.',
    'kind_ids': '후보 종류(기본 [] = 전부): student · item.',
}

LIMIT_NOTE = '한 페이지 행 수(기본 {limit}, 최대 200). 전체를 한 번에 받으려고 키우지 말고 검색어 · 필터로 좁힙니다.'
DETAIL = {
    'enum': ['summary', 'full'], 'default': 'summary',
    'description': 'summary(기본): 행의 긴 필드를 빼고 뺀 경로를 omitted에 적음. full: 계약 Page 그대로.',
}
# MCP-layer summary (CM 2026-11-17 23:00 C2-2): fields are only removed, never renamed or computed.
# tool -> (row list key inside data, fields removed from each row)
SUMMARY_FIELDS = {
    'students_list': ('rows', ('problems', 'completeness', 'source', 'portrait')),
    'items_list': ('rows', ('source', 'icon', 'line')),
    'installations_links_get': ('rows', ('detail_note', 'facts', 'explanation')),
    'recognition_get': ('templates', ('source',)),
    'update_candidates_get': ('candidates', ('filled', 'empty')),
}
# MCP-layer schema replacements (C2-4): the 32-value target enum becomes a description; the backend
# still checks the values against the contract.
SCHEMA_OVERRIDES = {
    'generation_get': {'target_ids': {'type': 'array', 'items': {'type': 'string', 'minLength': 1, 'maxLength': 128},
                                      'maxItems': 32, 'uniqueItems': True}},
}
BIG = '응답이 큽니다(학생 한 명에 약 {kb} KB) — 꼭 필요한 학생만 부른다.'

# (tool name, contract key, contract request def, title, description, defaults, fixed params)
TOOLS = (
    ('status', 'read', 'request_status', '상태',
     '저장소 연결 · 잠금 버전 · 설치본 찾음 여부 · 레일 배지 · 배포 준비를 답한다. 작업을 시작할 때 기준 상태로 부른다. '
     '게임 패치 감지에는 쓰지 않는다(설치본을 다시 해시하지 않음).', {}, {}),
    ('sources_get', 'read', 'request_sources_get', '출처',
     '잠금(pin) 버전 · 추출 kind · 생성 영수증 요약을 답한다(경로는 가림). lock과 저장소 상태를 볼 때 부른다. '
     '최신 버전 감지 · 버전 비교에는 쓰지 않는다.', {}, {}),
    ('capabilities', 'read', 'request_capabilities', '읽기 계약 쓰기 표',
     'MM A 읽기 계약의 옛 쓰기 표(전부 꺼짐 · "읽기 전용 단계")를 답한다. 계약 확인용으로만 부른다. '
     '실제로 무엇을 화면에서 쓸 수 있는지는 write_capabilities를 부른다.', {}, {}),
    ('students_list', 'read', 'request_students_list', '학생 목록',
     '학생 목록 한 페이지(이름 · 학교 · 별명 · 출시 · 완결성 · 문제 · 서버 facet)를 답한다. 새 학생이 카탈로그에 있는지, '
     '검토가 필요한 학생을 찾을 때 부른다. 전체를 한 번에 받으려고 limit을 키우지 않는다 — 검색어 · 필터로 좁힌다.',
     {**LIST_DEFAULTS, 'limit': 5, 'server': 'all'}, {}),
    ('students_basic_get', 'read', 'request_students_basic_get', '학생 기본 필드',
     '학생 한 명의 기본 필드(값 · 출처 · 상태)를 답한다. 특정 학생 필드를 확인할 때 부른다. '
     '여러 학생을 비교할 때는 students_list로 먼저 좁힌다. ' + BIG.format(kb=17), {}, {}),
    ('students_forms_get', 'read', 'request_students_forms_get', '학생 폼',
     '폼 묶음과 공유 관계(인연 · 선물 선호 · 애장품 · 엘레프)를 답한다. 다른 복장 · 폼 연결을 볼 때 부른다. '
     '선물 수치는 students_gifts_get을 부른다.', {}, {}),
    ('students_aliases_get', 'read', 'request_students_aliases_get', '학생 별명',
     '학생 별명 · 판 · 다른 학생과 같이 쓰는 별명을 답한다. 검색 별명을 확인할 때 부른다. '
     '별명을 바꿀 수 없다(MCP 쓰기 없음 — 사람이 화면에서 하며, 지금은 검토 전이라 꺼짐).', {}, {}),
    ('students_aliases_index', 'read', 'request_students_aliases_index', '별명 색인',
     '전체 별명 색인과 단독 금지 목록(검토 전)을 답한다. 별명 겹침 · 금지 이름을 볼 때 부른다. '
     '한 학생만 볼 때는 students_aliases_get을 부른다.', {}, {}),
    ('items_list', 'read', 'request_items_list', '아이템 목록',
     '아이템 · 재화 목록 한 페이지(이름 상태 · 아이콘 · 분류 · facet)를 답한다. 새 아이템 · 한글명 없는 항목을 찾을 때 부른다. '
     '이름을 고칠 수 없다(수동 저장 경로 없음).', {**LIST_DEFAULTS, 'limit': 10}, {}),
    ('overview_get', 'read_b', 'request_overview_get', '① 배포 점검',
     '① 배포 점검 묶음 · 항목 상태 · 확인한 경고를 답한다. 배포 전 막힘 · 경고를 볼 때 부른다. '
     '점검을 실행하지 않는다(실행 기록이 없으면 미검증).', {}, {}),
    ('students_detail_get', 'read_b', 'request_students_detail_get', '학생 상세',
     '학생 상세(기본 · 폼 · UI 자산 · 매핑 번들 · 변경 기록)를 답한다. 한 학생을 깊게 볼 때 부른다. '
     '목록을 훑을 때는 쓰지 않는다. ' + BIG.format(kb=20), {}, {}),
    ('students_gifts_get', 'read_b', 'request_students_gifts_get', '학생 선물',
     '선물 4단과 계산 경험치(분류 전 포함)를 답한다. 선물 선호를 볼 때 부른다. '
     '분류 미확인 사유가 있으면 등급 판정 근거로 쓰지 않는다. ' + BIG.format(kb=32), {}, {}),
    ('students_growth_get', 'read_b', 'request_students_growth_get', '학생 성장 재화',
     '성장 재화 표(카테고리별 칸, 합계 없음)를 답한다. 성장 비용을 볼 때 부른다. 계획 계산의 정본은 앱 계산기다. '
     + BIG.format(kb=45), {}, {}),
    ('installations_links_get', 'read_b', 'request_installations_links_get', '④ 자산 매핑',
     '④ 자산 매핑 기록 한 페이지(주소 키 · 번들 · 텍스처)를 답한다. 매핑 기록을 볼 때 부른다. '
     '설치본 유효성 판정에는 쓰지 않는다(설치본을 검사하지 않음).', dict(LIST_DEFAULTS), {}),
    ('recognition_get', 'read_b', 'request_recognition_get', '⑤ 인식 템플릿',
     '⑤ 인식 템플릿 목록 한 페이지와 위치별 커버리지를 답한다(그림 없음). 템플릿 등록 · 비교 위치를 볼 때 부른다. '
     '실제 인식 성공 판단에는 쓰지 않는다(커버리지 미검증).',
     {**LIST_DEFAULTS, 'limit': 10, 'resolution_id': '1280x720'}, {'preview_id': None, 'snapshot_id': None}),
    ('generation_get', 'generation', 'request', '⑤ 생성 검수(초안)',
     '⑤ 생성 검수(초안) 목록 한 페이지와 위치별 커버리지를 답한다(그림 없음). 합성 초안의 생성 상태 · 실행 그림과 같은지를 볼 때 부른다. '
     '초안은 실행 인식에 쓰이지 않으니 승인 근거로 쓰지 않는다. cursor를 보낼 때는 snapshot_id도 함께 보낸다.',
     {'query': '', 'filter_ids': [], 'target_ids': [], 'cursor': None, 'limit': 8, 'snapshot_id': None},
     {'preview_id': None}),
    ('changes_get', 'read_b', 'request_changes_get', '⑥ 변경 목록',
     '⑥ 변경 목록 한 페이지(등급 · 승인 상태 · 사유)를 답한다. 검토 대기 변경을 볼 때 부른다. '
     '승인 · 보류는 사람이 화면에서 한다. 비교 기준이 없으면 빈 목록이다. 행이 커서(행당 약 2.7 KB) 기본 10행이다.',
     {**LIST_DEFAULTS, 'limit': 10, 'base_id': None}, {}),
    ('update_plan_get', 'read_b', 'request_update_plan_get', '⑧ 업데이트 계획',
     '⑧ 업데이트 단계 계획(JP M5 9단계 · 상태 · 근거 사실)과 snapshot을 답한다. 단계 진행을 보거나 update_step_dry_run 전에 부른다. '
     '상태는 lock · 저장소 · 설치본 quick 감지의 사실에서 유도한다(완료 · 할 차례 · 잠김 · 확인되지 않음 — ⑦~⑨는 앞 단계가 '
     '남았으면 잠김, ⑥까지 끝나면 기록이 없어 확인되지 않음). ⑥에는 사람이 한 새 학생 승인 수도 사실로 붙는다. '
     '실행 메서드는 없다. 단계 표는 JP M5 정적 표 · 실행 결과 아님 · KR(Steam)은 유지보수 절차서 런북 A를 따른다.',
     {}, {}),
    ('release_plan_get', 'read_b', 'request_release_plan_get', '⑨ 배포 계획',
     '⑨ 배포 계획(동봉물 확인 · 노트 초안 · 산출물)과 snapshot을 답한다. 배포 준비를 보거나 release_build_dry_run 전에 부른다. '
     '동봉물 확인 기록은 사람이 화면에서 한다.', {}, {}),
    ('write_capabilities', 'write', 'request_write_capabilities', '화면 쓰기 표',
     '화면 쓰기 표 13키(켜짐 · 꺼짐 사유 · 남는 자리)를 답한다. 어떤 일을 사람이 화면에서 할 수 있는지 알려 줄 때 부른다. '
     'MCP는 쓰지 않는다.', {}, {}),
    ('update_step_dry_run', 'write', 'request_update_step_dry_run', '⑧ 단계 미리보기',
     '⑧ 한 단계의 미리보기(준비 여부 · 막힌 이유 · 실제 실행 때 쓸 도구 · 바뀔 자리)를 답한다 — 쓰기 · 프로세스 0. '
     'update_plan_get의 snapshot_id로 "업데이트 준비 상태"를 설명할 때 부른다. 준비 여부는 update_plan_get의 유도 상태를 '
     '따르고, 쓸 도구 · 바뀔 자리는 JP M5 정적 표 · 실행 결과 아님 · KR(Steam)은 런북 A라 KR 판단 · 실행 근거로 쓰지 않는다.',
     {}, {}),
    ('release_build_dry_run', 'write', 'request_release_build_dry_run', '⑨ 배포본 미리보기',
     '⑨ 배포본 미리보기(준비 여부 · 막힌 이유 · 산출물 · 바뀔 자리)를 답한다 — 쓰기 0. release_plan_get의 snapshot_id로 '
     '배포 전 남은 일을 볼 때 부른다. 실제 빌드는 사용자 PC 전용 · 별도 승인이다.', {}, {}),
    ('update_detect', 'detect', 'request_update_detect', '⑧ 설치본 감지',
     '⑧ 설치된 JP 클라이언트가 고정 버전(lock)과 같은지 답한다(업데이트됨 · 그대로 · 설치본 없음 · 확인 필요). '
     'JP 업데이트 준비를 시작할 때 맨 먼저 부른다. 기본 quick(버전 · 크기만, 해시 0)이고, "확인 필요"일 때와 '
     '"업데이트됨"인데 installed.registered가 null일 때만 mode full(고정 파일 6개 SHA-256, 실제 설치본에서 1초 안팎 · '
     '상한 120초 · 걸린 시간 포함 — 그 version id를 다음 단계로 넘긴다) — 같은 대화에서 full을 되풀이하지 않는다. '
     '런처 · 게임을 켜지 않고 아무것도 쓰지 않는다.', {'mode': 'quick'}, {}),
    ('update_candidates_get', 'detect', 'request_update_candidates_get', '⑥ JP 추가 후보',
     '⑥ 저장소에 적재된 새 JP 버전을 고정 버전과 비교한 새 학생 · 새 아이템 추가 후보 한 페이지와 제외 감사를 답한다. '
     '고정 버전에 있으나 카탈로그에 아직 없는 예전 학생(일본어 이름이 있는 학생)도 학생 후보로 나온다. '
     '⑧ 적재 단계 뒤 "승인 전에 볼 것"을 정리할 때 부른다. 적재 전이면 예전 학생만 + 사유 catalog_gap_only · no_new_version, '
     '예전 학생도 없으면 빈 목록 + 사유 no_new_version이고 "후보 없음"이 아니다. '
     '새 학생 id는 사람이 승인할 때 정한다 — 감지도 이 도구를 부르는 쪽도 id를 제안하지 않는다. '
     '승인은 사람이 화면에서만 한다(학생은 사람이 id를 정해 승인한다 — MCP에는 승인 · 보류 쓰기가 없다).',
     {'to_version_id': None, 'kind_ids': [], 'query': '', 'cursor': None, 'limit': 10, 'snapshot_id': None}, {}),
    ('update_student_approvals_get', 'additions', 'request_approvals_get', '⑥ 새 학생 승인 기록',
     '⑥ 사람이 화면에서 한 새 학생 승인 · 보류 기록(id · 표시 이름 · 한국 출시 · 애장품(한국판 값) · 단계: 승인 대기 · '
     '설치 대기 · 설치됨)과 수를 답한다. 승인한 학생이 재생성 · 설치를 기다리는지 볼 때 부른다. '
     '승인 · 보류는 사람이 화면에서만 한다 — 이 서버에는 그 쓰기가 없고, 새 학생 id를 제안하지도 않는다.', {}, {}),
)
METHOD_BY_TOOL = {
    'generation_get': 'generation.get', 'write_capabilities': 'write.capabilities',
    'update_step_dry_run': 'update.step.dry_run', 'release_build_dry_run': 'release.build.dry_run',
    'update_student_approvals_get': 'update.candidates.student.approvals.get',
}


class ProtocolError(Exception):
    def __init__(self, code, message):
        super().__init__(message)
        self.code, self.message = code, message


class ContractError(Exception):
    """The contracts the input schemas come from are missing or malformed (fail-closed)."""


def contract_method(tool, contract_key, request_def):
    if tool in METHOD_BY_TOOL:
        return METHOD_BY_TOOL[tool]
    if request_def.startswith('request_'):
        return request_def[len('request_'):].replace('_', '.')
    raise ContractError(f'{tool}: no contract method')


def _expand(node, defs, depth=0):
    """Inline local $ref ('#/$defs/<name>'); any other reference fails closed."""
    if depth > 32:
        raise ContractError('$ref nesting too deep')
    if isinstance(node, list):
        return [_expand(value, defs, depth + 1) for value in node]
    if not isinstance(node, dict):
        return node
    if '$ref' in node:
        ref = node['$ref']
        if not (isinstance(ref, str) and ref.startswith('#/$defs/') and ref[len('#/$defs/'):] in defs):
            raise ContractError(f'unsupported $ref {ref!r}')
        merged = {**_expand(defs[ref[len('#/$defs/'):]], defs, depth + 1),
                  **{key: _expand(value, defs, depth + 1) for key, value in node.items() if key != '$ref'}}
        return merged
    return {key: _expand(value, defs, depth + 1) for key, value in node.items()}


def load_contracts(directory):
    contracts = {}
    for key, name in CONTRACT_FILES.items():
        path = Path(directory) / name
        try:
            document = json.loads(path.read_text(encoding='utf-8'))
        except (OSError, ValueError) as error:
            raise ContractError(f'contract {name} unreadable: {type(error).__name__}') from None
        if not isinstance(document, dict) or not isinstance(document.get('$defs'), dict):
            raise ContractError(f'contract {name} has no $defs')
        contracts[key] = document['$defs']
    return contracts


def build_tools(contracts):
    """Tool entries and the call table, from the contract request params."""
    entries, table = [], {}
    for name, key, request_def, title, description, defaults, fixed in TOOLS:
        defs = contracts[key]
        request = defs.get(request_def)
        try:
            params = request['properties']['params']
            method = request['properties']['method']['const']
            if params.get('maxProperties') == 0 and 'properties' not in params:
                # A read without arguments written as an empty object only (additions-v1 approvals.get): closed, none.
                params = {'type': 'object', 'properties': {}, 'required': [], 'additionalProperties': False}
            properties = params['properties']
            required = list(params.get('required', []))
        except (KeyError, TypeError):
            raise ContractError(f'{name}: request params missing') from None
        if method != PREFIX + contract_method(name, key, request_def):
            raise ContractError(f'{name}: method {method!r} does not match')
        if set(required) != set(properties) or params.get('additionalProperties') is not False:
            raise ContractError(f'{name}: contract params are not closed and fully required')
        if not set(defaults) | set(fixed) <= set(properties) or set(defaults) & set(fixed):
            raise ContractError(f'{name}: defaults do not match the contract')
        schema_properties = {}
        for arg, value in properties.items():
            if arg in fixed:
                continue
            expanded = deepcopy(SCHEMA_OVERRIDES.get(name, {}).get(arg)) or _expand(value, defs)
            note = LIMIT_NOTE.format(limit=defaults.get(arg)) if arg == 'limit' else ARG_NOTES.get(arg)
            if note:
                expanded['description'] = note
            if arg in defaults:
                expanded['default'] = deepcopy(defaults[arg])
            schema_properties[arg] = expanded
        if name in SUMMARY_FIELDS:
            schema_properties['detail'] = deepcopy(DETAIL)
        input_schema = {
            'type': 'object', 'properties': schema_properties,
            'required': [arg for arg in required if arg not in defaults and arg not in fixed],
            'additionalProperties': False,
        }
        entries.append({'name': name, 'title': title, 'description': description,
                        'inputSchema': input_schema, 'annotations': dict(ANNOTATIONS)})
        table[name] = {'method': method, 'arguments': frozenset(schema_properties), 'defaults': defaults,
                       'fixed': fixed, 'required': frozenset(input_schema['required']),
                       'summary': SUMMARY_FIELDS.get(name)}
    return entries, table


def scrub_binary(value):
    """Replace any {mime: image/png, encoding: base64, data} payload with a size and digest marker."""
    if isinstance(value, list):
        return [scrub_binary(item) for item in value]
    if not isinstance(value, dict):
        return value
    if value.get('mime') == 'image/png' and value.get('encoding') == 'base64' and isinstance(value.get('data'), str):
        try:
            raw = base64.b64decode(value['data'], validate=True)
            marker = f'(생략 · PNG {len(raw)} · sha256 {sha256(raw).hexdigest()[:12]})'
        except ValueError:
            marker = '(생략 · PNG)'
        return {**{key: scrub_binary(item) for key, item in value.items() if key != 'data'}, 'data': marker}
    return {key: scrub_binary(item) for key, item in value.items()}


def summarize(page, row_key, fields):
    """Remove the listed row fields (nothing renamed or computed) and append the removed paths as omitted."""
    summary = dict(page)
    data = page.get('data')
    removed = []
    if isinstance(data, dict) and isinstance(data.get(row_key), list):
        rows = [dict(row) if isinstance(row, dict) else row for row in data[row_key]]
        for field in fields:
            if any(isinstance(row, dict) and field in row for row in rows):
                removed.append(f'data.{row_key}[].{field}')
                for row in rows:
                    if isinstance(row, dict):
                        row.pop(field, None)
        summary['data'] = {**data, row_key: rows}
    summary.pop('omitted', None)
    summary['omitted'] = removed
    return summary


def _text_result(text, is_error):
    return {'content': [{'type': 'text', 'text': text}], 'isError': is_error}


def _default_dispatch(request):
    from tools import developer_tools
    return developer_tools.dispatch(request)


class Server:
    def __init__(self, *, dispatch=None, contracts_dir=CONTRACTS_DIR, log=None):
        self.tools, self.table = build_tools(load_contracts(contracts_dir))
        self.methods = frozenset(spec['method'] for spec in self.table.values())
        self.dispatch = dispatch or _default_dispatch
        self.log = log or (lambda text: print(text, file=sys.stderr, flush=True))

    # ---- JSON-RPC ----
    def handle_line(self, line):
        """One input line (bytes or str) -> one output line (str, no newline) or None."""
        if isinstance(line, bytes):
            try:
                line = line.decode('utf-8')
            except UnicodeDecodeError:
                return self._error(None, -32700, 'Parse error')
        if not line.strip():
            return None
        try:
            message = json.loads(line)
        except ValueError:
            return self._error(None, -32700, 'Parse error')
        if isinstance(message, list):
            return self._error(None, -32600, 'Invalid Request: batch is not supported')
        if not isinstance(message, dict):
            return self._error(None, -32600, 'Invalid Request')
        has_id = 'id' in message
        request_id = message.get('id')
        if has_id and not (request_id is None or isinstance(request_id, str)
                           or (isinstance(request_id, int) and not isinstance(request_id, bool))):
            return self._error(None, -32600, 'Invalid Request: id')
        if message.get('jsonrpc') != '2.0' or not isinstance(message.get('method'), str):
            if not has_id and 'method' not in message:
                return None  # a stray response from the client; nothing to answer
            return self._error(request_id, -32600, 'Invalid Request')
        method, params = message['method'], message.get('params', {})
        if not has_id:
            return None  # notifications (initialized, cancelled, others) get no reply
        try:
            if params is None:
                params = {}
            if not isinstance(params, dict):
                raise ProtocolError(-32602, 'params must be an object')
            result = self._call(method, params)
        except ProtocolError as error:
            return self._error(request_id, error.code, error.message)
        except Exception as error:  # never leak paths or stacks to stdout
            self.log(f'ba-planner-metadata: internal error {type(error).__name__}')
            return self._error(request_id, -32603, 'Internal error')
        return json.dumps({'jsonrpc': '2.0', 'id': request_id, 'result': result},
                          ensure_ascii=False, separators=(',', ':'))

    def _error(self, request_id, code, message):
        return json.dumps({'jsonrpc': '2.0', 'id': request_id, 'error': {'code': code, 'message': message}},
                          ensure_ascii=False, separators=(',', ':'))

    def _call(self, method, params):
        if method == 'initialize':
            requested = params.get('protocolVersion')
            version = requested if requested in SUPPORTED_VERSIONS else LATEST_VERSION
            return {'protocolVersion': version, 'capabilities': {'tools': {'listChanged': False}},
                    'serverInfo': dict(SERVER_INFO), 'instructions': INSTRUCTIONS}
        if method == 'ping':
            return {}
        if method == 'tools/list':
            return {'tools': deepcopy(self.tools)}
        if method == 'tools/call':
            return self.call_tool(params)
        raise ProtocolError(-32601, f'Method not found: {method}')

    # ---- tools ----
    def call_tool(self, params):
        name, arguments = params.get('name'), params.get('arguments', {})
        if not isinstance(name, str) or name not in self.table:
            raise ProtocolError(-32602, f'알 수 없는 도구입니다: {name if isinstance(name, str) else "?"}')
        if arguments is None:
            arguments = {}
        if not isinstance(arguments, dict):
            raise ProtocolError(-32602, 'arguments는 객체여야 합니다.')
        spec = self.table[name]
        unknown = sorted(set(arguments) - spec['arguments'])
        if unknown:
            raise ProtocolError(-32602, f'{name}: 알 수 없는 인자입니다: {", ".join(unknown)}')
        missing = sorted(spec['required'] - set(arguments))
        if missing:
            raise ProtocolError(-32602, f'{name}: 필수 인자가 없습니다: {", ".join(missing)}')
        arguments = dict(arguments)
        detail = arguments.pop('detail', 'summary') if spec['summary'] else 'full'
        if detail not in DETAIL['enum']:
            raise ProtocolError(-32602, f'{name}: detail은 summary 또는 full입니다.')
        request_params = {**deepcopy(spec['defaults']), **deepcopy(arguments), **deepcopy(spec['fixed'])}
        response = self._dispatch({'version': 1, 'method': spec['method'], 'params': request_params})
        if not isinstance(response, dict) or response.get('version') != 1 or not isinstance(response.get('ok'), bool):
            raise RuntimeError('malformed backend response')
        if not response['ok']:
            error = response.get('error') or {}
            text = f"{error.get('type', 'Internal')}: {error.get('message', '')}"
            if error.get('type') == 'Validation':
                text = f'{text} {self._argument_hint(name)}'.rstrip()
            return _text_result(text, True)
        page = scrub_binary(response.get('result'))
        if detail == 'summary' and isinstance(page, dict):
            page = summarize(page, *spec['summary'])
        text = json.dumps(page, ensure_ascii=False, separators=(',', ':'))
        size = len(text.encode('utf-8'))
        if size > MAX_TEXT_BYTES:
            return _text_result(f'응답이 너무 큽니다({size / 1024:.1f} KiB) — limit을 줄이거나 검색어 · 필터를 주세요.', True)
        return _text_result(text, False)

    def _argument_hint(self, name):
        """For a Validation answer: the tool's arguments with kind and range, and for the required ones where the
        value comes from - read from the tool's own input schema (the backend's closed checks do not name it)."""
        kind_names = {'integer': '정수', 'number': '수', 'string': '문자열', 'boolean': '참/거짓', 'array': '목록',
                      'object': '객체', 'null': 'null'}
        schema = next((entry['inputSchema'] for entry in self.tools if entry['name'] == name), {})
        required = set(schema.get('required') or ())
        parts = []
        for arg, prop in (schema.get('properties') or {}).items():
            if not isinstance(prop, dict):
                parts.append(arg)
                continue
            options = [item for item in prop.get('anyOf') or prop.get('oneOf') or () if isinstance(item, dict)]
            kinds = [item.get('type') for item in options] or (
                prop.get('type') if isinstance(prop.get('type'), list) else [prop.get('type')])
            kind = '/'.join(dict.fromkeys(kind_names.get(item, str(item)) for item in kinds if item)) or '값'
            if prop.get('enum'):
                kind += ' ' + '/'.join(str(item) for item in prop['enum'][:6])
            if 'minimum' in prop or 'maximum' in prop:
                kind += ' %s~%s' % (prop.get('minimum', ''), prop.get('maximum', ''))
            if prop.get('pattern') == '^[a-f0-9]{64}$':
                kind += ' 64자 16진수'
            if arg in required:
                note = (prop.get('description') or '').rstrip('.')
                kind += ' · 필수' + (' — ' + note if note else '')
            parts.append(f'{arg}({kind})')
        return '— 이 도구의 인자: ' + ' · '.join(parts) if parts else ''

    def _dispatch(self, request):
        method = request['method']
        if method not in self.methods or method[len(PREFIX):].replace('.', '_') in NOT_EXPOSED:
            raise RuntimeError('refused method')
        # Keep stdout JSON-RPC only even if a backend module prints.
        with contextlib.redirect_stdout(sys.stderr):
            return self.dispatch(request)

    def serve(self, stdin, stdout):
        """Read lines until EOF; write one response line per request, flushed."""
        for raw in stdin:
            reply = self.handle_line(raw)
            if reply is not None:
                stdout.write(reply.encode('utf-8') + b'\n')
                stdout.flush()
        return 0


def main():
    if str(BACKEND_DIR) not in sys.path:
        sys.path.insert(0, str(BACKEND_DIR))
    try:
        server = Server()
    except ContractError as error:
        print(f'ba-planner-metadata: not started — {error}', file=sys.stderr, flush=True)
        return 2
    stdout = sys.stdout.buffer
    return server.serve(sys.stdin.buffer, stdout)


if __name__ == '__main__':
    raise SystemExit(main())
