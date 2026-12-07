"""⑧ update step states derived from facts (MMC G5H — R-MMC-G5 ②, CM 2026-11-24 17:30). Reads only.

update.plan.get answered every step as unknown. Its states now follow what the lock, the store and the
installed client's launcher config show. They are no execution record: nothing records a run (history stays
empty and the page keeps update_execution_unavailable), nothing here hashes the install (update.detect quick
only), and no key, process, game or write is involved. The step table itself stays
tools.metadata_manager_update_plan (JP M5).

Which update the plan describes (its target):
- a registered, unpinned JP version that is not older than the pin (detect.not_older, T2): that update is in
  progress. With several, the highest numeric one; when they cannot be ordered, the one whose tables are loaded
  (exceldb-json, the candidates' own rule) if exactly one is (R-49, CM 2026-11-27 08:02 ③), else every state stays
  unknown.
- else, when quick detection says the install differs from the pin: a new client that is not registered yet.
- else the pinned version itself: its update went through the lock.

Evidence per step (the step facts carry it; a state is done only with evidence):
1 the target is registered, so its version id was set; an install that differs with nothing registered: current
2 keys are never recorded (no key value is shown or written); done when step 4 is, since extraction needed them
3 clients/jp/<target>/manifest.json
4 every extract kind the lock pins for the pinned version is loaded for the target
5 changelog/jp/<pinned>__<target>.json and status/jp/<target>.md; for the pinned version any
  changelog/jp/<previous>__<pinned>.json and its status/jp/<pinned>.md, else unknown
6 the lock pins the target. Beside it (MMC M3, R-39): the counts of the new-student approvals a person made on
  the screen (update.candidates.student.approvals.get) — a fact only, never a state: the lock may move before every
  new student is named, and an approval of the pinned version waits for the install anyway
7 ~ 9 have no record here: unknown once step 6 is done, else locked
State words: done (evidence), current (the first step whose earlier steps are all done), locked (a later step of
an update in progress), unknown (the facts cannot be read, or this module cannot see the step).
"""
from __future__ import annotations

import os

from core.client_data_store import ClientDataStoreError, _relative
from tools import metadata_manager_detect as detect

SERVER = detect.SERVER
STEP_COUNT = 9
VERDICTS = {'updated': '고정 버전과 다름', 'same': '고정 버전과 같음', 'no_install': '설치본 없음',
            'unconfirmed': '확인 필요', None: '판정 없음'}
REASON_TEXT = {
    'lock_unavailable': '고정 기록(lock)을 읽지 못해 단계 상태를 정하지 못했습니다.',
    'store_disconnected': '자료 저장소가 연결되어 있지 않아 단계 상태를 정하지 못했습니다.',
    'store_unreadable': '자료 저장소의 버전 목록을 읽지 못해 단계 상태를 정하지 못했습니다.',
    'pinned_manifest_unavailable': '고정 버전의 등록 기록이 저장소에 없어 단계 상태를 정하지 못했습니다(lock · 저장소 확인).',
    'versions_ambiguous': '고정되지 않은 새 JP 버전이 여러 개이고 순서를 정할 수 없어 단계 상태를 정하지 못했습니다.',
    'evidence_failed': '사실을 읽다가 실패해 단계 상태를 정하지 못했습니다.',
}
DONE = {
    1: '버전 id가 정해져 저장소에 등록돼 있습니다.',
    2: '④ 적재가 끝나 키 확인을 거친 것으로 봅니다(키 확인은 기록이 남지 않습니다).',
    3: '저장소에 등록 기록이 있습니다.',
    4: '고정 버전에 있는 추출 kind가 모두 적재돼 있습니다.',
    5: '차이 파일과 버전 상태 문서가 있습니다.',
    6: 'lock이 이 버전을 고정합니다.',
}
CURRENT = {
    1: '설치본이 고정 버전과 다릅니다 — update_detect full로 version id를 정하고 등록할 차례입니다.',
    2: '키 확인 차례입니다(사람 — 키 값은 표시 · 기록하지 않습니다).',
    3: '새 버전을 저장소에 등록할 차례입니다.',
    4: '추출 kind를 적재할 차례입니다.',
    5: '이전 버전과 차이를 검토할 차례입니다(diff_versions · 버전 상태 문서).',
    6: '사용자 승인 뒤 lock을 바꿀 차례입니다.',
}
UNSEEN = {
    7: '회귀 검사 결과(gate)는 이 표가 읽지 않습니다 — CF gate 기록을 봅니다.',
    8: '연구 회귀 보고서는 이 표가 읽지 않습니다.',
    9: '분석 프로젝트 receipt는 이 표가 읽지 않습니다.',
}
LOCKED = '앞 단계가 끝나지 않았습니다.'
NO_DIFF = '이전 버전과의 차이 기록이 없습니다(첫 고정 버전이면 차이 검토가 없었습니다).'
NO_KINDS = 'lock이 고정한 추출 kind가 없어 정하지 못했습니다.'


def _exists(root, relative):
    try:
        return _relative(root, relative).is_file()
    except (ClientDataStoreError, OSError):
        return False


def _has_kind(root, version_id, kind):
    try:
        return detect._has_kind(root, version_id, kind)
    except (ClientDataStoreError, OSError):
        return False


def _previous_changelog(root, version_id):
    """The last changelog/jp/<previous>__<version>.json name, or None."""
    try:
        with os.scandir(_relative(root, f'changelog/{SERVER}')) as entries:
            names = sorted(entry.name for entry in entries
                           if entry.is_file() and entry.name.endswith(f'__{version_id}.json'))
    except (ClientDataStoreError, OSError):
        return None
    return names[-1] if names else None


def _target(newer):
    """(row, ambiguous) among the registered, unpinned versions that are not older than the pin."""
    if len(newer) <= 1:
        return (newer[0] if newer else None), False
    orders = [detect.version_order(row['client_version']) for row in newer]
    if None in orders or len(set(orders)) != len(orders):
        return None, True
    return max(zip(orders, newer), key=lambda pair: pair[0])[1], False


def _approvals(root, environ):
    """Counts of the new-student approvals (approved · held · invalid · awaiting_install · installed), or None when
    the review records cannot be read (no user folder, lock, store or catalog). Reads only, like approvals.get."""
    try:
        from tools import metadata_manager_additions as additions
        response = additions.dispatch({'version': 1, 'method': additions.PREFIX + additions.APPROVALS, 'params': {}},
                                      root=root, environ=environ)
    except Exception:  # noqa: BLE001 — a fact beside step 6; it never breaks the ⑧ page
        return None
    data = response['result']['data'] if response.get('ok') else None
    return None if data is None else dict(data['counts'])


def evidence(root, environ):
    """Stable facts for the ⑧ states (no time, no path, no key): a dict, with 'reason' when they cannot be read."""
    ctx = detect.Context(root, environ=environ)
    opened = ctx.open_store()
    if opened is None:
        return {'reason': 'lock_unavailable'}
    store, lock_sha = opened
    pin = store.lock['pins'][SERVER]
    pinned = {'version_id': pin['version_id'], 'client_version': pin['client_version']}
    found = {'lock': lock_sha, 'pinned': pinned, 'approvals': _approvals(root, environ)}
    if not store.root.is_dir():
        return dict(found, reason='store_disconnected')
    try:
        listing = [row for row in store.versions()['versions'] if row['server'] == SERVER]
    except (ClientDataStoreError, OSError):
        return dict(found, reason='store_unreadable')
    if not _exists(store.root, f'clients/{SERVER}/{pinned["version_id"]}/manifest.json'):
        return dict(found, reason='pinned_manifest_unavailable')
    newer = sorted((row for row in listing if not row['pinned']
                    and detect.not_older(row['client_version'], pin['client_version'])), key=lambda row: row['version_id'])
    quick = detect._detect(ctx, 'quick')
    data = quick['data'] or {}
    found.update(kinds=sorted(kind for server, kind in store.extracts if server == SERVER),
                 newer=[{'version_id': row['version_id'], 'client_version': row['client_version']} for row in newer],
                 install={'verdict': data.get('verdict'),
                          'client_version': (data.get('installed') or {}).get('client_version'),
                          'reasons': sorted(quick['unavailable_reasons'])})
    target, ambiguous = _target(newer)
    if ambiguous:
        # R-49 (CM 11-27 02:55): one client version registered before and after the game's data download. The one whose
        # tables are loaded is the update in progress — the version update.candidates.get compares (its own rule).
        loaded = [row for row in newer if _has_kind(store.root, row['version_id'], detect.EXCEL_KIND)]
        if len(loaded) != 1:
            return dict(found, reason='versions_ambiguous')
        target = loaded[0]
    if target is None and found['install']['verdict'] == 'updated':
        return dict(found, target=None)
    is_pin = target is None
    version_id = pinned['version_id'] if is_pin else target['version_id']
    changelog = (_previous_changelog(store.root, version_id) if is_pin else
                 f'{pinned["version_id"]}__{version_id}.json'
                 if _exists(store.root, f'changelog/{SERVER}/{pinned["version_id"]}__{version_id}.json') else None)
    found['target'] = {
        'version_id': version_id, 'client_version': pinned['client_version'] if is_pin else target['client_version'],
        'pinned': is_pin, 'registered': _exists(store.root, f'clients/{SERVER}/{version_id}/manifest.json'),
        'loaded': [kind for kind in found['kinds'] if _has_kind(store.root, version_id, kind)],
        'changelog': changelog, 'status_doc': _exists(store.root, f'status/{SERVER}/{version_id}.md')}
    return found


def _status(kind, code, text):
    return {'kind': kind, 'code': code, 'text': text}


def _fact(fact_id, label, value, note=None, *, mono=False, kind='ok', code='observed', text='읽은 사실'):
    return {'id': fact_id, 'label': label, 'value': value, 'note': note, 'mono': mono,
            'status': _status(kind, code, text), 'source': None, 'diff_from': None, 'diff_to': None}


def _version(row):
    return f'{row["version_id"]} ({row["client_version"] or "버전 글자 없음"})'


def _facts(found):
    """{step number: [b_fact]} from the evidence."""
    facts = {number: [] for number in range(1, STEP_COUNT + 1)}
    pinned, install, target = found.get('pinned'), found.get('install'), found.get('target')
    if pinned:
        facts[1].append(_fact('pinned_version', '고정 버전(lock)', _version(pinned), mono=True))
        facts[6].append(_fact('lock_pin', 'lock이 고정한 버전', pinned['version_id'], mono=True))
    approvals = found.get('approvals')
    if approvals is not None:
        value = (f'승인 {approvals["approved"]} · 보류 {approvals["held"]} · 설치 대기 {approvals["awaiting_install"]} · '
                 f'설치됨 {approvals["installed"]}')
        if approvals['invalid']:
            value += f' · 근거가 안 맞음 {approvals["invalid"]}'
        facts[6].append(_fact('student_approvals', '새 학생 승인(사람)', value,
                              '승인 · 보류는 사람이 화면에서 합니다. 행은 update_student_approvals_get으로 봅니다.',
                              kind='warn' if approvals['invalid'] else 'ok'))
    if install:
        reasons = ' · '.join(install['reasons']) or None
        facts[1].append(_fact('installed_client', '설치본(quick 감지)',
                              f'{install["client_version"] or "알 수 없음"} · {VERDICTS.get(install["verdict"], "판정 없음")}',
                              reasons, kind='warn' if install['verdict'] == 'updated' else 'ok',
                              code='quick_detect', text='해시하지 않은 빠른 확인입니다.'))
    if found.get('reason') == 'versions_ambiguous':
        facts[1].append(_fact('new_versions', '고정되지 않은 새 버전', ' · '.join(_version(row) for row in found['newer']),
                              'update_candidates_get의 versions에서 고릅니다.', mono=True, kind='warn'))
    if not target:
        return facts
    if not target['pinned']:
        facts[1].append(_fact('target_version', '이번 업데이트 대상', _version(target), mono=True))
    facts[2].append(_fact('key_record', '키 확인 기록', '없음', '키 값은 표시 · 기록하지 않습니다. ④ 적재가 끝났으면 된 것으로 봅니다.',
                          kind='manual', code='not_recorded', text='기록하지 않는 단계입니다.'))
    facts[3].append(_fact('registered', '등록 기록', '있음' if target['registered'] else '없음',
                          f'clients/{SERVER}/{target["version_id"]}/manifest.json', mono=True,
                          kind='ok' if target['registered'] else 'warn'))
    missing = [kind for kind in found['kinds'] if kind not in target['loaded']]
    facts[4].append(_fact('kinds_loaded', '적재된 추출 kind', f'{len(target["loaded"])} / {len(found["kinds"])}',
                          '고정 버전의 lock에 있는 kind를 기준으로 셉니다.', kind='ok' if not missing else 'warn'))
    if missing:
        facts[4].append(_fact('kinds_missing', '빠진 추출 kind', ' · '.join(missing), mono=True, kind='warn'))
    facts[5].append(_fact('changelog', '차이 파일(changelog)', target['changelog'] or '없음', mono=bool(target['changelog']),
                          kind='ok' if target['changelog'] else 'warn'))
    facts[5].append(_fact('status_doc', '버전 상태 문서', '있음' if target['status_doc'] else '없음',
                          f'status/{SERVER}/{target["version_id"]}.md', mono=True,
                          kind='ok' if target['status_doc'] else 'warn'))
    return facts


def _evidence_done(found):
    """{step number: True (done) | False (not done) | None (unknown)} for a found target."""
    target = found['target']
    if target is None:  # a new client that is not registered yet
        return {number: False for number in range(1, STEP_COUNT + 1)}
    loaded = target['registered'] and bool(found['kinds']) and set(found['kinds']) <= set(target['loaded'])
    diff = bool(target['changelog']) and target['status_doc']
    done = {1: target['registered'], 3: target['registered'], 4: loaded if found['kinds'] else None,
            6: target['pinned']}
    done[2] = True if done[4] else False
    done[5] = True if diff else (None if target['pinned'] else False)
    for number in UNSEEN:
        done[number] = None if target['pinned'] else False
    return done


def steps(found):
    """[{state, status, facts}] for the nine steps of tools.metadata_manager_update_plan."""
    facts = _facts(found)
    if 'reason' in found:
        text = REASON_TEXT[found['reason']]
        return [{'state': 'unknown', 'status': _status('unknown', 'evidence_unavailable', text), 'facts': facts[number]}
                for number in range(1, STEP_COUNT + 1)]
    done = _evidence_done(found)
    rows, before = [], True
    for number in range(1, STEP_COUNT + 1):
        value = done[number]
        if value is True:
            state, status = 'done', _status('ok', 'derived_done', DONE[number])
        elif value is None:
            text = UNSEEN.get(number) or (NO_KINDS if number == 4 else NO_DIFF)
            state, status = 'unknown', _status('unknown', 'not_recorded', text)
        elif before:
            state, status = 'current', _status('warn', 'derived_current', CURRENT.get(number, '이 단계 차례입니다.'))
        else:
            state, status = 'locked', _status('unknown', 'derived_locked', LOCKED)
        before = before and state == 'done'
        rows.append({'state': state, 'status': status, 'facts': facts[number]})
    return rows
