"""MMC writes over the metadata manager (contracts/developer-tools-metadata-write-v1.schema.json).

- Recording writes (경고 확인 · 변경 승인/보류 · 동봉물 확인) go to one review-records file in the
  user folder (user decision D1, 2026-11-17). One write changes one file, through a temporary file
  and os.replace; a failed write leaves the original bytes.
- Alias writes stay off while blocked_standalone is unverified (D4); item names have no manual path
  (D3). Generated files are never written.
- update.step.dry_run and release.build.dry_run write nothing and start no process. Real update and
  release execution have no method here (capability false: 사용자 PC 실행 전용 · 별도 승인).
- Optimistic lock: every write names the snapshot of the read it was based on. The read model is
  built outside the lock; inside the per-target lock the target file pin is compared again, so a
  concurrent writer that got there first turns this request into StaleSnapshot.
"""
from __future__ import annotations

from copy import deepcopy
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import unicodedata

from tools import metadata_manager_read as a
from tools import metadata_manager_read_b as b
from tools import metadata_manager_write_store as store
from tools import metadata_manager_update_plan as update_plan
from tools.metadata_manager_read import ReadError, require, digest, normalized

PREFIX = a.PREFIX
METHODS = frozenset({'write.capabilities', 'checks.acknowledge', 'students.aliases.set', 'items.name.set',
                     'changes.approve', 'changes.hold', 'release.bundle.set', 'update.step.dry_run',
                     'release.build.dry_run'})
CAPABILITY_KEYS = a.WRITES + ('checks_acknowledge', 'release_bundle_check', 'update_dry_run', 'release_dry_run')
NONE_STORAGE = {'kind': 'none', 'display': None}
ALIAS_STORAGE = {'kind': 'repository', 'display': a.ALIAS_REF}
USER_PC = '사용자 PC 실행 전용 · 별도 승인'
OUT_OF_SCOPE = '이번 쓰기 범위에 없습니다.'
ALIASES_OFF = '별명 단독 금지 목록 검토(CM) 완료 전에는 별명을 쓰지 않습니다.'
ITEM_NAMES_OFF = '항목 이름을 수동으로 저장할 경로가 아직 없습니다.'
NO_CHANGE = '바뀐 내용이 없습니다.'
NOT_PROCESSED = '쓰기 요청을 처리하지 못했습니다.'
REREAD_FAILED = '저장했지만 바뀐 자료를 다시 읽지 못했습니다. 다시 읽어 주세요.'
SHA = re.compile(r'[a-f0-9]{64}')
STUDENT_ID = re.compile(r'[a-z0-9_]{1,128}')
SHORT_TEXT = re.compile(r'[^\x00-\x1f\x7f]{1,100}')
MAX_ALIASES = 32
CIRCLED = '①②③④⑤⑥⑦⑧⑨'
CHANGES_PAGE = {'query': '', 'filter_ids': [], 'category_ids': [], 'cursor': None, 'limit': 1, 'base_id': None}
PARAMS = {
    'write.capabilities': set(),
    'checks.acknowledge': {'check_id', 'reason', 'expected_snapshot_id'},
    'students.aliases.set': {'student_id', 'aliases', 'expected_snapshot_id'},
    'items.name.set': {'item_id', 'name', 'expected_snapshot_id'},
    'changes.approve': {'change_ids', 'reason', 'expected_snapshot_id'},
    'changes.hold': {'change_id', 'reason', 'expected_snapshot_id'},
    'release.bundle.set': {'bundle_id', 'checked', 'expected_snapshot_id'},
    'update.step.dry_run': {'step_number', 'expected_snapshot_id'},
    'release.build.dry_run': {'expected_snapshot_id'},
}


def _tool(name, *arguments):
    return {'tool': name, 'arguments': list(arguments)}


def _change(kind, target, change, note):
    return {'kind': kind, 'target': target, 'change': change, 'note': note}


def _no_change(note):
    return {'kind': 'none', 'target': None, 'change': 'none', 'note': note}


RELEASE_TOOLS = [_tool('repo:frontend/tool/build_windows_release.ps1'),
                 _tool('repo:frontend/tool/sync_windows_release.ps1', '-CheckOnly')]
RELEASE_ARTIFACTS = [
    {'name': '.ba_planner_data_snapshot.json', 'kind': 'snapshot', 'note': '잠금 version-id · 해시와 묶은 배포용 자료'},
    {'name': 'first-run-extract-spec.json', 'kind': 'spec', 'note': '첫 실행 추출 명세(M4 ok 항목만)'},
    {'name': 'ba_planner_v7.exe', 'kind': 'executable', 'note': '앱 실행 파일'},
    {'name': 'backend', 'kind': 'folder', 'note': 'backend 실행 묶음(core · data · assets만)'},
    {'name': 'CHANGELOG-data.md', 'kind': 'changelog', 'note': '데이터 버전 · 잠금 해시 · L2 요약 · 앱 버전 한 줄 추가'},
]
RELEASE_CHANGES = [
    _change('release_output', '.ba_planner_data_snapshot.json', 'replace', '실제 빌드 때만 바뀝니다.'),
    _change('release_output', 'first-run-extract-spec.json', 'replace', '실제 빌드 때만 바뀝니다.'),
    _change('release_output', 'ba_planner_v7.exe', 'replace', '실제 빌드 때만 바뀝니다.'),
    _change('release_output', 'backend', 'replace', '실제 빌드 때만 바뀝니다.'),
    _change('release_output', 'CHANGELOG-data.md', 'modify', '실제 빌드 때만 한 줄이 붙습니다.'),
]


def _sha(value):
    return type(value) is str and SHA.fullmatch(value) is not None


def _record_id(value):
    return type(value) is str and store.RECORD_ID.fullmatch(value) is not None


def _line(value):
    return type(value) is str and store.LINE_TEXT.fullmatch(value) is not None


def _short(value):
    return type(value) is str and SHORT_TEXT.fullmatch(value) is not None


def validate(method, params):
    require(type(params) is dict and set(params) == PARAMS[method])
    if method != 'write.capabilities':
        require(_sha(params['expected_snapshot_id']))
    if method == 'checks.acknowledge':
        require(_record_id(params['check_id']) and _line(params['reason']))
    elif method == 'students.aliases.set':
        aliases = params['aliases']
        require(type(params['student_id']) is str and STUDENT_ID.fullmatch(params['student_id']))
        require(type(aliases) is list and len(aliases) <= MAX_ALIASES and all(_short(v) for v in aliases)
                and len(set(aliases)) == len(aliases))
    elif method == 'items.name.set':
        require(_record_id(params['item_id']) and _short(params['name']))
    elif method == 'changes.approve':
        ids = params['change_ids']
        require(type(ids) is list and 1 <= len(ids) <= 200 and all(_record_id(v) for v in ids)
                and len(set(ids)) == len(ids))
        require(params['reason'] is None or _line(params['reason']))
    elif method == 'changes.hold':
        require(_record_id(params['change_id']) and (params['reason'] is None or _line(params['reason'])))
    elif method == 'release.bundle.set':
        require(_record_id(params['bundle_id']) and type(params['checked']) is bool)
    elif method == 'update.step.dry_run':
        require(type(params['step_number']) is int and 1 <= params['step_number'] <= 99)


class Context:
    def __init__(self, root, catalog_path, environ, a_factory, b_factory, clock, replace):
        self.root, self.catalog_path = Path(root), catalog_path
        self.environ = os.environ if environ is None else environ
        self._a, self._b, self.clock = a_factory, b_factory, clock
        self.replace = replace or os.replace

    def a_model(self):
        return self._a() if self._a else a.load_model(self.root, self.catalog_path)

    def b_model(self, method):
        if self._b:
            return self._b(method)
        return b.load_model(self.root, self.catalog_path, method=method, environ=self.environ)


def expect(model, params):
    if model.snapshot != params['expected_snapshot_id']:
        raise ReadError('StaleSnapshot', store.STALE)


def receipt(capability, storage, revision, recorded_at):
    return {'capability': capability, 'storage': dict(storage), 'revision': revision, 'recorded_at': recorded_at}


def write_page(page, previous, data):
    if page['availability'] not in ('available', 'partial') or page['snapshot_id'] is None:
        raise ReadError('Internal', REREAD_FAILED)
    return {'schema_version': 1, 'availability': page['availability'], 'snapshot_id': page['snapshot_id'],
            'previous_snapshot_id': previous, 'state_revision': None, 'data': data,
            'unavailable_reasons': list(page['unavailable_reasons'])}


def record_write(ctx, read_method, params, change):
    """Run change(model, records) -> new records and replace the review-records file atomically."""
    location = store.records_location(ctx.environ)
    if location.reason is not None:
        raise ReadError('Unavailable', location.reason)
    model = ctx.b_model(read_method)
    expect(model, params)
    if model.records_state == 'invalid':
        raise ReadError('Unavailable', store.INVALID_FILE)
    if model.records_state not in ('ok', 'missing'):
        raise ReadError('Unavailable', store.NO_USER_FOLDER)
    updated = change(model, model.records)
    target = store.checked_target(location.root, store.RECORDS_RELATIVE)
    with store.target_lock(target, location.root):
        if store.current_pin(target) != model.pins.get('review_records'):
            raise ReadError('StaleSnapshot', store.STALE)
        store.write_bytes(target, store.serialize(updated), replace=ctx.replace)
    return updated['revision']


def capabilities(ctx, params):
    location = store.records_location(ctx.environ)
    reason = location.reason
    if reason is None and store.load_records(location.path)[2] == 'invalid':
        reason = store.INVALID_FILE

    def cap(enabled, why, storage):
        return {'enabled': enabled, 'disabled_reason': None if enabled else why, 'storage': dict(storage)}

    table = {
        'aliases_edit': cap(a.BLOCKED_STANDALONE_VERIFIED, ALIASES_OFF, ALIAS_STORAGE),
        'item_names_edit': cap(False, ITEM_NAMES_OFF, NONE_STORAGE),
        'installations_edit': cap(False, OUT_OF_SCOPE, NONE_STORAGE),
        'assets_check': cap(False, OUT_OF_SCOPE, NONE_STORAGE),
        'checks_start': cap(False, OUT_OF_SCOPE, NONE_STORAGE),
        'changes_review': cap(reason is None, reason, store.RECORDS_STORAGE),
        'update_execute': cap(False, USER_PC, NONE_STORAGE),
        'release_build': cap(False, USER_PC, NONE_STORAGE),
        'forms_edit': cap(False, OUT_OF_SCOPE, NONE_STORAGE),
        'checks_acknowledge': cap(reason is None, reason, store.RECORDS_STORAGE),
        'release_bundle_check': cap(reason is None, reason, store.RECORDS_STORAGE),
        'update_dry_run': cap(True, None, NONE_STORAGE),
        'release_dry_run': cap(True, None, NONE_STORAGE),
    }
    return {'schema_version': 1, 'availability': 'available', 'snapshot_id': digest(table),
            'state_revision': None, 'data': table, 'unavailable_reasons': []}


def acknowledge(ctx, params):
    check_id, reason = params['check_id'], params['reason'].strip()
    recorded_at = store.now_text(ctx.clock)

    def change(model, records):
        item = next((item for group in model.overview_groups() for item in group['items']
                     if item['id'] == check_id), None)
        if item is None:
            raise ReadError('NotFound', '점검 항목을 찾을 수 없습니다.')
        if item['status']['kind'] != 'warn':
            raise ReadError('Validation', '경고만 확인할 수 있습니다.')
        if not reason:
            raise ReadError('Validation', '확인 사유 한 줄이 필요합니다.')
        subject = store.check_subject(item)
        current = records['acknowledged'].get(check_id)
        if current and current['reason'] == reason and current['subject_digest'] == subject:
            raise ReadError('Validation', NO_CHANGE)
        return store.with_entries(records, 'acknowledged', {check_id: {
            'reason': reason, 'subject_digest': subject, 'recorded_at': recorded_at}})

    revision = record_write(ctx, 'overview.get', params, change)
    page = ctx.b_model('overview.get').handle('overview.get', {})
    return write_page(page, params['expected_snapshot_id'], {
        'receipt': receipt('checks_acknowledge', store.RECORDS_STORAGE, revision, recorded_at), 'view': page['data']})


def _reason(value):
    text = value.strip() if value is not None else ''
    return text or None


def approve(ctx, params):
    ids, reason = params['change_ids'], _reason(params['reason'])
    recorded_at = store.now_text(ctx.clock)

    def change(model, records):
        rows = {row['id']: row for row in model.applied_changes()}
        if any(change_id not in rows for change_id in ids):
            raise ReadError('NotFound', '변경을 찾을 수 없습니다.')
        picked = [rows[change_id] for change_id in ids]
        if len(picked) > 1 and any(row['level'] != 'L1' for row in picked):
            raise ReadError('Validation', '일괄 승인은 L1만 할 수 있습니다.')
        for row in picked:
            if reason is None and row['level'] == 'L3':
                raise ReadError('Validation', 'L3 승인은 사유 한 줄이 필요합니다.')
            if reason is None and row['level'] is None:
                raise ReadError('Validation', '단계가 정해지지 않은 변경은 사유 한 줄이 필요합니다.')
        recorded = reason if reason is not None else ('일괄' if len(picked) > 1 else None)
        entries = {}
        for row in picked:
            subject = store.change_subject(row)
            current = records['changes'].get(row['id'])
            if current and (current['state'], current['reason'], current['subject_digest']) == ('approved', recorded, subject):
                continue
            entries[row['id']] = {'state': 'approved', 'reason': recorded, 'subject_digest': subject,
                                  'recorded_at': recorded_at}
        if not entries:
            raise ReadError('Validation', NO_CHANGE)
        return store.with_entries(records, 'changes', entries)

    revision = record_write(ctx, 'changes.get', params, change)
    model = ctx.b_model('changes.get')
    page = model.handle('changes.get', dict(CHANGES_PAGE))
    rows = {row['id']: row for row in model.applied_changes()}
    if any(change_id not in rows for change_id in ids):
        raise ReadError('Internal', REREAD_FAILED)
    return write_page(page, params['expected_snapshot_id'], {
        'receipt': receipt('changes_review', store.RECORDS_STORAGE, revision, recorded_at),
        'changes': [rows[change_id] for change_id in ids]})


def hold(ctx, params):
    change_id, reason = params['change_id'], _reason(params['reason'])
    recorded_at = store.now_text(ctx.clock)

    def change(model, records):
        row = next((row for row in model.applied_changes() if row['id'] == change_id), None)
        if row is None:
            raise ReadError('NotFound', '변경을 찾을 수 없습니다.')
        subject = store.change_subject(row)
        current = records['changes'].get(change_id)
        if current and (current['state'], current['reason'], current['subject_digest']) == ('held', reason, subject):
            raise ReadError('Validation', NO_CHANGE)
        return store.with_entries(records, 'changes', {change_id: {
            'state': 'held', 'reason': reason, 'subject_digest': subject, 'recorded_at': recorded_at}})

    revision = record_write(ctx, 'changes.get', params, change)
    model = ctx.b_model('changes.get')
    page = model.handle('changes.get', dict(CHANGES_PAGE))
    row = next((row for row in model.applied_changes() if row['id'] == change_id), None)
    if row is None:
        raise ReadError('Internal', REREAD_FAILED)
    return write_page(page, params['expected_snapshot_id'], {
        'receipt': receipt('changes_review', store.RECORDS_STORAGE, revision, recorded_at), 'change': row})


def bundle_set(ctx, params):
    bundle_id, checked = params['bundle_id'], params['checked']
    recorded_at = store.now_text(ctx.clock)

    def change(model, records):
        bundle = next((row for row in model.applied_bundles() if row['id'] == bundle_id), None)
        if bundle is None:
            raise ReadError('NotFound', '동봉물을 찾을 수 없습니다.')
        if bundle['checked'] is checked:
            raise ReadError('Validation', NO_CHANGE)
        version, data_version = model.release_meta()
        return store.with_entries(records, 'bundles', {bundle_id: {
            'checked': checked, 'subject_digest': store.bundle_subject(bundle, version, data_version),
            'recorded_at': recorded_at}})

    revision = record_write(ctx, 'release.plan.get', params, change)
    page = ctx.b_model('release.plan.get').handle('release.plan.get', {})
    return write_page(page, params['expected_snapshot_id'], {
        'receipt': receipt('release_bundle_check', store.RECORDS_STORAGE, revision, recorded_at), 'view': page['data']})


def _dry_page(page, model, data):
    if page['availability'] not in ('available', 'partial'):
        raise ReadError('Unavailable', '미리보기에 필요한 자료를 읽을 수 없습니다.')
    return {'schema_version': 1, 'availability': page['availability'], 'snapshot_id': model.snapshot,
            'previous_snapshot_id': model.snapshot, 'state_revision': None, 'data': data,
            'unavailable_reasons': list(page['unavailable_reasons'])}


def _circled(number):
    return CIRCLED[number - 1] if 1 <= number <= len(CIRCLED) else f'{number}단계'


def _blockers(lines):
    return lines if len(lines) <= 32 else lines[:31] + [f'그 밖에 {len(lines) - 31}개']


def update_dry_run(ctx, params):
    model = ctx.b_model('update.plan.get')
    expect(model, params)
    page = model.handle('update.plan.get', {})
    steps = (page['data'] or {}).get('steps', [])
    step = next((row for row in steps if row['number'] == params['step_number']), None)
    if step is None:
        raise ReadError('NotFound', '계획에 없는 단계입니다.')
    # G5H: the states come from facts (update.plan.get), not from a run record.
    blocked = [f'앞 단계 {_circled(row["number"])}의 완료가 확인되지 않았습니다.' for row in steps
               if row['number'] < step['number'] and row['state'] != 'done']
    # One static table (metadata_manager_update_plan, CM K5); the dry run never runs these tools.
    tools, changes = update_plan.step_plan(step['number'])
    return _dry_page(page, model, {'plan': {
        'step_number': step['number'], 'title': step['title'], 'ready': not blocked, 'blocked_by': _blockers(blocked),
        'would_run': tools, 'expected_changes': changes, 'requires_user_pc': True, 'written': False}})


def release_dry_run(ctx, params):
    model = ctx.b_model('release.plan.get')
    expect(model, params)
    page = model.handle('release.plan.get', {})
    if page['data'] is None:
        raise ReadError('Unavailable', '미리보기에 필요한 자료를 읽을 수 없습니다.')
    groups = model.overview_groups()
    acknowledged = {row['check_id'] for row in model.applied_acknowledged(groups)}
    items = [item for group in groups for item in group['items']]
    blocked = []
    if not model.check_runs():
        blocked.append('① 배포 점검 실행 기록이 없습니다.')
    stopped = sum(item['status']['kind'] == 'blocked' for item in items)
    if stopped:
        blocked.append(f'① 배포 점검: 막힘이 {stopped}개 있습니다.')
    open_warnings = sum(item['status']['kind'] == 'warn' and item['id'] not in acknowledged for item in items)
    if open_warnings:
        blocked.append(f'① 배포 점검: 확인하지 않은 경고가 {open_warnings}개 있습니다.')
    bundles = page['data']['bundles']
    left = sum(bundle['checked'] is not True for bundle in bundles)
    if left:
        blocked.append(f'동봉물 {len(bundles)}개 중 {left}개를 아직 확인하지 않았습니다.')
    return _dry_page(page, model, {'plan': {
        'ready': not blocked, 'blocked_by': _blockers(blocked), 'would_run': deepcopy(RELEASE_TOOLS),
        'expected_artifacts': deepcopy(RELEASE_ARTIFACTS), 'expected_changes': deepcopy(RELEASE_CHANGES),
        'requires_user_pc': True, 'written': False}})


def normalize_aliases(raw):
    """The A read rule: NFC, trimmed, single spaces, empty dropped, casefold duplicates keep the first."""
    unique = {}
    for value in raw:
        text = normalized(value)
        if text:
            unique.setdefault(text.casefold(), text)
    return list(unique.values())


def alias_problems(aliases, blocked_standalone):
    """CM 2026-11-05: no digit/symbol-only alias; no full match of a blocked standalone costume name."""
    blocked = {normalized(value).casefold() for value in blocked_standalone}
    problems = []
    for alias in aliases:
        if not any(unicodedata.category(char).startswith('L') for char in alias):
            problems.append(f'숫자 · 기호만인 별명은 쓸 수 없습니다: {alias}')
        elif alias.casefold() in blocked:
            problems.append(f'단독으로 쓸 수 없는 이름입니다: {alias}')
    if len(aliases) > MAX_ALIASES:
        problems.append(f'학생 한 명의 별명은 {MAX_ALIASES}개까지입니다.')
    return problems


def alias_document(previous, student_id, aliases):
    """The next override document (MM A format); an emptied student is removed."""
    document = deepcopy(previous) if previous is not None else {'schema_version': 1, 'revision': 0, 'by_student': {}}
    if aliases:
        document['by_student'][student_id] = list(aliases)
    else:
        document['by_student'].pop(student_id, None)
    document['revision'] += 1
    return document


def aliases_set(ctx, params):
    if not a.BLOCKED_STANDALONE_VERIFIED:
        raise ReadError('Unavailable', ALIASES_OFF)
    return _aliases_write(ctx, params)


def _aliases_write(ctx, params):
    """Kept for the CM follow-up; unreachable while BLOCKED_STANDALONE_VERIFIED is False (D4)."""
    model = ctx.a_model()
    expect(model, params)
    if model.catalog is None:
        raise ReadError('Unavailable', '학생 카탈로그를 읽을 수 없습니다.')
    if not model.alias_valid:
        raise ReadError('Unavailable', store.INVALID_FILE)
    student_id = params['student_id']
    if student_id not in model.catalog.students:
        raise ReadError('NotFound', '학생을 찾을 수 없습니다.')
    aliases = normalize_aliases(params['aliases'])
    problems = alias_problems(aliases, model.alias_index()['data']['blocked_standalone'])
    if problems:
        raise ReadError('Validation', problems[0])
    if aliases == model.aliases.get(student_id, []):
        raise ReadError('Validation', NO_CHANGE)
    recorded_at = store.now_text(ctx.clock)
    target = store.checked_target(ctx.root, a.ALIAS_REF)
    with store.target_lock(target, ctx.root):
        try:
            raw = target.read_bytes()
        except FileNotFoundError:
            raw = None
        if (sha256(raw).hexdigest() if raw is not None else None) != model.pins.get('aliases'):
            raise ReadError('StaleSnapshot', store.STALE)
        document = alias_document(json.loads(raw.decode('utf-8')) if raw is not None else None, student_id, aliases)
        store.write_bytes(target, store.serialize(document), replace=ctx.replace)
    page = ctx.a_model().handle('students.aliases.get', {'student_id': student_id})
    return write_page(page, params['expected_snapshot_id'], {
        'receipt': receipt('aliases_edit', ALIAS_STORAGE, document['revision'], recorded_at), 'view': page['data']})


def item_name_set(ctx, params):
    # D3 (2026-11-17): no manual path for item names exists; generated files are never edited.
    raise ReadError('Unavailable', ITEM_NAMES_OFF)


HANDLERS = {
    'write.capabilities': capabilities, 'checks.acknowledge': acknowledge, 'students.aliases.set': aliases_set,
    'items.name.set': item_name_set, 'changes.approve': approve, 'changes.hold': hold,
    'release.bundle.set': bundle_set, 'update.step.dry_run': update_dry_run, 'release.build.dry_run': release_dry_run,
}


def dispatch(request, *, root, catalog_path, environ=None, a_factory=None, b_factory=None, clock=None, replace=None):
    try:
        require(type(request) is dict and set(request) == {'version', 'method', 'params'})
        require(type(request['version']) is int and request['version'] == 1)
        require(type(request['method']) is str and request['method'].startswith(PREFIX))
        method = request['method'][len(PREFIX):]
        if method not in METHODS:
            raise ReadError('NotFound', '쓰기 기능을 찾을 수 없습니다.')
        validate(method, request['params'])
        context = Context(root, catalog_path, environ, a_factory, b_factory, clock, replace)
        return {'version': 1, 'ok': True, 'result': HANDLERS[method](context, request['params'])}
    except ReadError as error:
        return {'version': 1, 'ok': False, 'error': {'type': error.kind, 'message': error.message}}
    except Exception:
        return {'version': 1, 'ok': False, 'error': {'type': 'Internal', 'message': NOT_PROCESSED}}
