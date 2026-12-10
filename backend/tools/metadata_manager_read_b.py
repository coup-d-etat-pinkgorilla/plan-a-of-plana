"""MM B read-only views. Unknown evidence is never promoted to approval.

MMC D1b: ⑥ changes.get also lists the item addition candidates of tools.metadata_manager_detect (a new
JP version loaded in the store, compared with the pinned one) as change rows that a person approves with
the existing changes.approve. Student candidates stay out of ⑥: a person names each new student when
approving (CM 2026-11-23 23:12) and D1 has no id input (user decision 2026-11-24).

MMC G5H (R-MMC-G5 ②, CM 2026-11-24 17:30): ⑧ update.plan.get derives each step state from the lock, the
store and a quick install check (tools.metadata_manager_update_state). They are facts, not an execution
record: history stays empty and update_execution_unavailable stays on the page.
"""
from __future__ import annotations

import base64
from copy import deepcopy
from hashlib import sha256
import json
from pathlib import Path
import re

from tools import metadata_manager_read as a
from tools.metadata_manager_read import ReadError, require, digest, normalized, source, status
from tools.metadata_manager_preview import PreviewCatalog, RESOLUTIONS, IDENT, read_json
from tools import metadata_manager_targets as targets
from tools import metadata_manager_write_store as store
from tools import metadata_manager_update_plan as update_plan
from tools import metadata_manager_update_state as update_state

READS = frozenset(('overview.get', 'students.detail.get', 'students.gifts.get', 'students.growth.get',
    'installations.links.get', 'recognition.get', 'changes.get', 'update.plan.get', 'release.plan.get'))
REASONS = a.UNAVAILABLE_REASONS | frozenset(('check_history_unavailable', 'asset_mapping_unverified',
    'gift_model_unavailable', 'gift_tier_unverified', 'growth_table_unavailable', 'installation_not_probed',
    'recognition_assets_unavailable', 'recognition_coverage_unverified', 'generation_receipt_unavailable',
    'baseline_unavailable', 'change_history_unavailable', 'update_execution_unavailable',
    'release_evidence_unavailable',
    # MMC D1b (CF 2026-11-23 22:28): candidate reasons keep their detect names on ⑥; only a lock or store
    # failure that leaves no candidates at all becomes candidates_unavailable.
    'candidate_versions_ambiguous', 'candidates_unavailable', 'gift_source_not_extracted', 'identity_invalid',
    'item_table_not_extracted', 'rule_parity_failed'))
LIST_PARAMS = {'query', 'filter_ids', 'category_ids', 'cursor', 'limit'}
ADDITION_READS = frozenset(('changes.get', 'release.plan.get'))
ADDITION_PREFIX = 'cand.item.'
# detect candidate reason -> ⑥ page reason (None: no new version is no error, CF reply 2; catalog_gap_only — the
# pinned version's old students, R-39 ① (가) — are student rows, and ⑥ reads item rows only)
ADDITION_REASONS = {'lock_unavailable': 'candidates_unavailable', 'store_disconnected': 'candidates_unavailable',
                    'no_new_version': None, 'catalog_gap_only': None}
# The screen words of contracts/developer-tools-metadata-detect-v1.labels.json.
ITEM_CATEGORIES = {'equipment': '장비', 'activity_report': '활동 보고서', 'tech_notes': '기술 노트',
                   'tactical_bd': '전술 BD', 'oopart': '오파츠', 'workbook': '워크북', 'present': '선물'}
EMPTY_OWNERS = {'human': '사람', 'xb_pending': 'XB 확인 대기', 'source_missing': '원본 칸 없음',
                'after_approval': '승인 뒤 채움'}
VERIFICATIONS = {'lock': '고정 기록(lock)으로 검증', 'store_internal': '저장소 자체 기록으로 검증'}
# The state words of the ⑥ screen (MmChangeState), so an addition row shows its review state.
ADDITION_STATES = {'pending': ('warn', '승인 대기'), 'approved': ('ok', '승인'), 'held': ('unknown', '보류')}
STEPS = update_plan.STEPS  # one table with the dry-run plan (metadata_manager_update_plan, CM K5)
BUNDLES = (('snapshot', '데이터 스냅샷'), ('first_run', '첫 실행 추출 명세'), ('release', '릴리스 빌드'))


def validate(method, params):
    require(type(params) is dict)
    if method.startswith('students.'):
        require(set(params) == {'student_id'} and type(params['student_id']) is str
                and re.fullmatch('[a-z0-9_]{1,128}', params['student_id']))
    elif method in ('overview.get', 'update.plan.get', 'release.plan.get'):
        require(not params)
    else:
        extras = {'resolution_id', 'preview_id', 'snapshot_id'} if method == 'recognition.get' else {'base_id'} if method == 'changes.get' else set()
        require(set(params) == LIST_PARAMS | extras)
        require(type(params['query']) is str and len(params['query']) <= 200)
        require(type(params['limit']) is int and 1 <= params['limit'] <= 200)
        require(params['cursor'] is None or type(params['cursor']) is str and len(params['cursor']) <= 2048)
        for key in ('filter_ids', 'category_ids'):
            require(type(params[key]) is list and all(type(v) is str for v in params[key]))
        if method == 'recognition.get':
            require(type(params['resolution_id']) is str and params['resolution_id'] in RESOLUTIONS)
            require(params['preview_id'] is None or type(params['preview_id']) is str and IDENT.fullmatch(params['preview_id']))
            require(params['snapshot_id'] is None or type(params['snapshot_id']) is str and re.fullmatch('[a-f0-9]{64}', params['snapshot_id']))
            require(params['preview_id'] is None or params['snapshot_id'] is not None)
        if method == 'changes.get':
            require(params['base_id'] is None or type(params['base_id']) is str and IDENT.fullmatch(params['base_id']))


def paginate(rows, params, snapshot, scope_id, filter_labels, category_labels, filter_match, category, text,
             *, category_match=None, facet_selection=None):
    chosen_f, chosen_c = set(params['filter_ids']), set(params['category_ids'])
    require(chosen_f <= filter_labels.keys() and chosen_c <= category_labels.keys())
    query = normalized(params['query']).casefold()
    base = [row for row in rows if not query or query in normalized(text(row)).casefold()]
    def selected(row, fs, cs):
        return (not fs or any(filter_match(row, f) for f in fs)) and (
            category_match(row, cs) if category_match else not cs or category(row) in cs)
    filters = [dict(id=f, label=label, count=sum(selected(r, {f}, chosen_c) for r in base)) for f, label in filter_labels.items()]
    categories = [dict(id=c, label=label, count=sum(selected(r, chosen_f,
        facet_selection(chosen_c, c) if facet_selection else {c}) for r in base)) for c, label in category_labels.items()]
    picked = sorted((r for r in base if selected(r, chosen_f, chosen_c)), key=lambda r: r['id'])
    scope = digest([scope_id, query, sorted(chosen_f), sorted(chosen_c)])
    offset = 0
    if params['cursor'] is not None:
        try:
            cursor = json.loads(base64.b64decode(params['cursor'].encode('ascii'), altchars=b'-_', validate=True))
            require(type(cursor) is dict and set(cursor) == {'snapshot', 'scope', 'offset'})
            require(type(cursor['offset']) is int and cursor['offset'] >= 0)
            if cursor['snapshot'] != snapshot or cursor['scope'] != scope:
                raise ReadError('StaleSnapshot', '자료나 검색 조건이 바뀌었습니다. 처음부터 다시 읽어 주세요.')
            require(cursor['offset'] <= len(picked))
            offset = cursor['offset']
        except ReadError:
            raise
        except (ValueError, UnicodeError, TypeError):
            raise ReadError('Validation', '목록 이어읽기 값이 올바르지 않습니다.') from None
    end = offset + params['limit']
    cursor = None if end >= len(picked) else base64.urlsafe_b64encode(json.dumps(
        dict(snapshot=snapshot, scope=scope, offset=end), separators=(',', ':')).encode()).decode()
    return dict(rows=picked[offset:end], total=len(picked), next_cursor=cursor, filters=filters, categories=categories)


def addition_status(state):
    kind, text = ADDITION_STATES.get(state, ('unknown', '확인되지 않음'))
    return status(kind, 'change_' + state, text)


def _fact(fact_id, label, value, note, mono, fact_status):
    return dict(id=fact_id, label=label, value=value, note=note, mono=mono, status=fact_status, source=None,
                diff_from=None, diff_to=None)


def addition_change(row, item_source):
    """One detect item candidate as a ⑥ change row (design section 5).

    after is the inventory key the approval adds (null while it is unknown), so a review record stays bound
    to the key, the label, the category and the level. The note line is the changelog line of an approved
    row. CF 5(d): the row says how each side was verified (the new side is never in the lock yet).
    """
    number, label, key = row['source_row_id'], row['label'], row['item_key']
    category = ITEM_CATEGORIES.get(row['category'], row['category'])
    from_item_table = row['source']['relative_ref'] == 'ItemExcel.json' and item_source and item_source['from']
    pinned = item_source['from']['verification'] if from_item_table else 'lock'
    facts = [_fact('verification', '검증 수준', f"새 쪽 {VERIFICATIONS['store_internal']} · 고정 쪽 {VERIFICATIONS[pinned]}",
                   None, False, status('warn', 'store_internal',
                                       '새 버전은 아직 고정 기록(lock)에 없어 저장소 자체 기록으로만 검증했습니다.'))]
    if key is not None:
        # EQUIP-KEY plan 1: an equipment key folds a blueprint piece into its tier.
        how = '아이콘 이름의 마지막 성분' + (' · 설계도 조각은 티어 키로 접음' if row['category'] == 'equipment' else '')
        facts.append(_fact('item_key', '아이템 키', key, None, True, status('ok', 'icon_name', how)))
    facts += [_fact(fact['id'], fact['label'], fact['value'], fact['table'], False,
                    status('ok', 'source_value', '새 버전 원본 값')) for fact in row['filled']]
    facts += [_fact(fact['id'], fact['label'], None, EMPTY_OWNERS.get(fact['owner'], fact['owner']), False,
                    status('manual', 'field_empty', '비어 있음')) for fact in row['empty']]
    return dict(id=row['candidate_id'], level=row['level'], state='pending', kind='item',
                target=label if label.endswith(f'#{number}') else f'{label} #{number}',
                field=f'새 아이템 추가 · {category}', source=deepcopy(row['source']), status=addition_status('pending'),
                before=None, after=key, deleted=False, target_mono=label == key, subject=None, reason=None,
                note_line=f'새 아이템 — {category} · {label}', portrait=None, facts=facts, related=[])


def load_plan_evidence(root, environ):
    """⑧ step evidence (metadata_manager_update_state.evidence). Reads only; a fault leaves every step unknown."""
    try:
        return update_state.evidence(root, environ)
    except Exception:  # noqa: BLE001 — reading the facts must never break the ⑧ page
        return {'reason': 'evidence_failed'}


def load_additions(root, environ):
    """⑥ item addition rows from the detect candidates: dict(base, rows, reasons, snapshot). Reads only.

    Every page of update.candidates.get (items only) comes from one snapshot. When detection fails in any
    way, ⑥ and ⑨ still answer: no base, no rows and candidates_unavailable.
    """
    try:
        from tools import metadata_manager_detect as detect
        context = detect.Context(root, environ=environ)
        params = dict(to_version_id=None, kind_ids=['item'], query='', cursor=None, limit=200, snapshot_id=None)
        rows = []
        while True:
            page = detect.candidates(context, params)
            data = page['data']
            if data is None or data['to'] is None:
                break
            rows += data['candidates']
            if data['next_cursor'] is None:
                break
            params = dict(params, cursor=data['next_cursor'], snapshot_id=page['snapshot_id'])
    except Exception:  # noqa: BLE001 — a stale page or a detection fault leaves ⑥ without candidates only
        return dict(base=None, rows=[], reasons=['candidates_unavailable'], snapshot=None)
    reasons = [reason for reason in (ADDITION_REASONS.get(code, code) for code in page['unavailable_reasons'])
               if reason]
    if data is None or data['to'] is None:
        return dict(base=None, rows=[], reasons=reasons, snapshot=page['snapshot_id'])
    pinned, target = data['from']['version_id'], data['to']['version_id']
    return dict(base=dict(id=target, label=f'{pinned} → {target} · JP 추가 후보'), reasons=reasons,
                rows=[addition_change(row, data['item_source']) for row in rows if row['kind'] == 'item'],
                snapshot=page['snapshot_id'])


class ReadModel:
    def __init__(self, base, *, documents=None, pins=None, preview=None, gifts=None, gift_identities=None,
                 common_tags=(), bond_data=None, records=None, records_state='not_loaded', additions=None,
                 plan_evidence=None):
        self.base = base
        # Review records (MMC writes): applied only where the subject digest still matches. Their file
        # pin, when the file exists, is part of `pins` and so of the snapshot.
        self.records, self.records_state = deepcopy(records), records_state
        self.documents, self.pins = deepcopy(documents or {}), dict(pins or {})
        self.preview_catalog = preview
        self.gifts = deepcopy(dict(gifts)) if gifts is not None else None
        self.gift_identities = deepcopy(dict(gift_identities or {}))
        self.common_tags = frozenset(common_tags)
        self.bond_data = (bond_data[0], dict(bond_data[1])) if bond_data else None
        # ⑥ item additions (load_additions); None when they were not read (no environment, other methods).
        self.additions = deepcopy(additions)
        # ⑧ step evidence (load_plan_evidence); None when it was not read (no environment, other methods).
        self.plan_evidence = deepcopy(plan_evidence)
        parts = [base.snapshot, self.pins, self.documents, preview.snapshot if preview else None, self.gifts,
                 self.gift_identities, sorted(self.common_tags), self.bond_data]
        if self.additions is not None:
            parts.append(self.additions)
        if self.plan_evidence is not None:
            parts.append({'update_plan': self.plan_evidence})
        self.snapshot = digest(parts)

    def page(self, data, reasons=()):
        if not set(reasons) <= REASONS:
            raise ReadError('Internal', '정의되지 않은 자료 상태입니다.')
        return dict(schema_version=1, availability='unavailable' if data is None else 'partial' if reasons else 'available',
            snapshot_id=self.snapshot, state_revision=None, data=data, unavailable_reasons=list(dict.fromkeys(reasons)))

    def handle(self, method, params):
        validate(method, params)
        if method.startswith('students.'):
            sid, meta = self.base.student(params)
            if method == 'students.detail.get':
                return self.detail(sid, meta)
            if method == 'students.gifts.get':
                return self.student_gifts(sid, meta)
            from tools.metadata_manager_growth import tables_for
            categories = tables_for(sid, meta, self.base.refs or {}, self.documents, self.pins,
                                    self.base.items, self.bond_data)
            return self.page(dict(student_id=sid, calc_version=self.pins.get('growth_inputs'),
                                  categories=categories, totals=[]), ['growth_table_unavailable'])
        return {'overview.get': self.overview, 'installations.links.get': self.links,
                'recognition.get': self.recognition, 'changes.get': self.changes,
                'update.plan.get': self.update_plan, 'release.plan.get': self.release_plan}[method](params)

    def detail(self, sid, meta):
        basic = self.base.handle('students.basic.get', dict(student_id=sid))
        forms = self.base.handle('students.forms.get', dict(student_id=sid))
        assets, bundles = [], []
        template = meta.get('template_name')
        portrait = ('assets/student_portraits/' + template
                    if type(template) is str and re.fullmatch(r'[a-zA-Z0-9_-]+\.png', template) else None)
        for label, relative in (('학생 초상화', portrait),
                                ('학생 엘레프', f'assets/student_elephs/Item_Icon_SecretStone_{sid}.png')):
            mapping = next((r for r in self.documents.get('asset-map.json', {}).get('assets', [])
                            if relative is not None and r.get('plannerPath') == 'frontend/' + relative), None)
            assets.append(dict(label=label, status=status(text='UI 파일 존재와 원본 연결 검증은 별개입니다.'),
                address_key=mapping.get('addressKey') if mapping else None, note='인식 템플릿이 아닌 UI 자산입니다.',
                preview=self.base.asset(relative) if relative is not None else None))
            if mapping:
                bundles.append(dict(label=label, status=status(text='매핑 문서의 기록 · 설치본 미검증'),
                    bundle=mapping.get('bundle'), texture=mapping.get('textureName'), note=None))
        return self.page(dict(student_id=sid, headline=meta.get('display_name'), basic=basic['data'], forms=forms['data'],
            assets=assets, bundles=bundles, asset_scope='UI 자산과 인식 자산은 분리됩니다.',
            asset_note='현재 설치본을 점검하지 않았습니다.', history=[]),
            [*basic['unavailable_reasons'], *forms['unavailable_reasons'], 'asset_mapping_unverified', 'change_history_unavailable'])

    def student_gifts(self, sid, meta):
        tiers = [dict(id=key, label=label, collapsed=key == 'normal', gifts=[]) for key, label in
                 zip(('favorite','liked','okay','normal'), ('최애','좋아함','괜찮음','보통'))]
        affinities = getattr(self.base.catalog, 'gift_affinities', {})
        affinity = affinities.get(sid)
        src = source('gift_model', self.pins.get('gifts'), 'backend/core/gift_meta_data.py', 'generated')
        unclassified = []
        items = {r['item_id']: r for r in self.base.item_rows()} if self.base.items is not None else {}
        for gid, gift in sorted((self.gifts or {}).items()):
            ident = self.gift_identities.get(gid)
            key, name = (ident[0], ident[1]) if ident else ('gift.' + str(gid), None)
            favor = None
            if affinity is not None:
                tags = set(affinity['preferred_tags']) | set(affinity['unique_tags']) | self.common_tags
                favor = gift['exp_value'] * (1 + min(3, len(set(gift['tags']) & tags)))
            item = items.get(key)
            unclassified.append(dict(item_id=key, name=name, personal=None, favor=favor, source=src,
                icon=item['icon'] if item else None, liked_by=None,
                status=status(code='tier_unverified', text='계산 경험치 · 네 단계 분류는 미확인입니다.')))
        reasons = ['gift_tier_unverified', 'shared_relations_unverified']
        if self.gifts is None or affinity is None:
            reasons.append('gift_model_unavailable')
        return self.page(dict(student_id=sid, tiers=tiers, source=src, calc_version=self.pins.get('gifts'),
            shared_with=None, group_id=meta.get('group'), manual_count=None, unclassified=unclassified), reasons)

    def record_section(self, section):
        return (self.records or {}).get(section, {})

    def overview_groups(self):
        groups = []
        for key, title, tab, count, src in (
            ('students', '학생 메타데이터', 2, len(self.base.catalog.students) if self.base.catalog else None, self.base.catalog_source()),
            ('items', '아이템 메타데이터', 3, len(self.base.items) if self.base.items is not None else None, source('inventory_catalog', self.base.pins.get('inventory'))),
            ('links', '자산 원본 연결', 4, len(self.documents['asset-map.json']['assets']) if 'asset-map.json' in self.documents else None,
             source('asset_map', self.pins.get('asset-map.json'), 'backend/data/asset_map/v1/asset-map.json'))):
            groups.append(dict(id=key, title=title, target_tab_id=tab,
                items=[dict(id=key+'.count', name='등록 자료 수', note='개수는 검사 통과 수가 아닙니다.',
                    value=str(count) if count is not None else None, value_note=None, diff_from=None, diff_to=None,
                    mono=False, source=src, status=status())], top_issue=status(text='점검 실행 기록을 연결하지 않았습니다.'),
                foot_note=None, kpis=[], coverage=[dict(label='검증 완료 비율', percent=None)]))
        return groups

    def check_runs(self):
        return []

    def applied_acknowledged(self, groups):
        records = self.record_section('acknowledged')
        return [dict(check_id=item['id'], reason=records[item['id']]['reason'])
                for group in groups for item in group['items']
                if item['id'] in records and item['status']['kind'] == 'warn'
                and records[item['id']]['subject_digest'] == store.check_subject(item)]

    def overview(self, params):
        groups = self.overview_groups()
        report = self.base.completeness()
        if report:
            # V7: the students group shows tools.student_completeness, computed for this read (not a check run). Its
            # items, which acknowledge and the release dry run read through overview_groups(), stay as they were.
            group = next(group for group in groups if group['id'] == 'students')
            group['kpis'], coverage, group['top_issue'] = a.completeness_overview(report)
            group['coverage'].append(coverage)
        return self.page(dict(groups=groups, runs=self.check_runs(), base_release=None, checked_at=None,
                              duration_ms=None, acknowledged=self.applied_acknowledged(groups)),
                         ['check_history_unavailable'])

    def links(self, params):
        raw_rows = self.documents.get('asset-map.json', {}).get('assets')
        filters = dict(unknown='미검증', manual='수동 연결', mapped='매핑 기록 있음')
        categories = dict(ui='UI 자산', recognition='인식 자산')
        rows, metadata = [], {}
        for raw in raw_rows or []:
            path = raw.get('plannerPath')
            if not isinstance(path, str) or not re.fullmatch(r'[a-zA-Z0-9_./-]+', path) or '..' in path.split('/'):
                continue
            key = 'link.' + digest(path)
            metadata[key] = raw
            rows.append(dict(id=key, label=Path(path).name, planner_path=path,
                status=status(text='매핑 기록 · 현재 설치본 미검증'), address_key=raw.get('addressKey'),
                address_note=None, bundle=raw.get('bundle'), bundle_note=None, texture=raw.get('textureName'),
                detail_note='원본 검색이나 추출을 실행하지 않았습니다.', facts=[], explanation=None))
        listing = paginate(rows, params, self.snapshot, 'links', filters, categories,
            lambda r, f: f == 'unknown' or (metadata[r['id']].get('source') == 'manual' if f == 'manual' else bool(r['address_key'])),
            lambda r: metadata[r['id']].get('role'), lambda r: ' '.join((r['label'],r['planner_path'],r['address_key'] or '')))
        if raw_rows is None:
            listing['total'] = None
            for f in (*listing['filters'], *listing['categories']): f['count'] = None
        return self.page(dict(**listing, folders=[dict(label='게임 설치본', path_display=None, found='unknown', note='읽기 요청은 설치본을 검색하지 않습니다.')],
            run=dict(status=status(), text='설치본 점검 미실행', progress=None, failed=None, counts=[]), scope='등록된 자산 매핑',
            impact=status(), impact_note='현재 설치본의 유효성은 별도 점검이 필요합니다.', impact_facts=[],
            supplement_title=None, supplement=[], folder_search=None, failures=None), ['asset_mapping_unverified','installation_not_probed'])

    def recognition(self, params):
        if params['snapshot_id'] is not None and params['snapshot_id'] != self.snapshot:
            raise ReadError('StaleSnapshot', '자료가 바뀌었습니다. 목록부터 다시 읽어 주세요.')
        catalog = self.preview_catalog
        rows = catalog.rows(params['resolution_id']) if catalog else []
        labels = dict(equipment='장비', tactical_bd='BD', tech_notes='노트', ooparts='오파츠', presents='선물',
                      items='기타 아이템', student='학생', inventory='인벤토리', tactical_lobby='전술대항전',
                      activity_reports='활동 보고서', student_elephs='학생 엘레프')
        categories = {c: labels.get(c, c) for c in sorted({r['category_id'] for r in rows})}
        parents = {row['id']: 'inventory' for row in rows if row['category_id'] != 'inventory'
                   and catalog.entries[row['id']][1]['kind'] == 'registered'
                   and catalog.entries[row['id']][1]['raw'].get('scan_kind') == 'inventory'}
        if parents:
            categories['inventory'] = labels['inventory']
        locations = {r['id']: targets.target_for(catalog.entries[r['id']][1]) for r in rows}
        synthetic = {r['id'] for r in rows if targets.is_synthetic(catalog.entries[r['id']][1])}
        location_labels = {targets.PREFIX + key: label for key, label in targets.READ_TARGETS.items()
                           if targets.PREFIX + key in set(locations.values())}
        filters = dict(unknown='실제 인식 미검증', synthetic='합성 템플릿', registered='등록 템플릿')
        listing = paginate(rows, params, self.snapshot, ['recognition-targets-v4',params['resolution_id']], filters,
            {**categories, **location_labels},
            lambda r, f: f == 'unknown' or (r['id'] in synthetic if f == 'synthetic' else r['recipe'] is None),
            lambda r: r['category_id'], lambda r: ' '.join((r['identity'], r['label'] or '',r['source']['version_id'] or '')),
            category_match=lambda r, cs: targets.matches_categories(r, cs, locations, parents),
            facet_selection=targets.facet_selection)
        coverage = [dict(id=key, label=label, usage='등록 정의 수 · 인식 성공 수와 다릅니다.', status=status(), percent=None,
                        found=None, total=sum(r['category_id'] == key or parents.get(r['id']) == key for r in rows),
                        by_resolution=[dict(resolution_id=res, percent=None) for res in RESOLUTIONS])
                    for key, label in categories.items()]
        preview = catalog.preview(params['preview_id'], self.snapshot) if params['preview_id'] and catalog else None
        if params['preview_id'] and preview is None:
            preview = dict(template_id=params['preview_id'], snapshot_id=self.snapshot, image=None,
                status=status(code='preview_unavailable', text='미리보기 이미지를 읽지 못했습니다.'),
                unavailable_reasons=['template_preview_unavailable'])
        reasons = ['recognition_coverage_unverified', 'generation_receipt_unavailable']
        if not catalog or not catalog.registered_ok or not catalog.derived_ok:
            reasons.append('recognition_assets_unavailable')
        return self.page(dict(resolutions=list(RESOLUTIONS), resolution_labels=[dict(id=r,label=r.replace('x',' × ')) for r in RESOLUTIONS],
            categories=coverage[:32], gaps=[], runs=[], bundle_version=', '.join(sorted(set(catalog.versions))) if catalog and catalog.versions else None,
            templates=listing['rows'], next_cursor=listing['next_cursor'], total=listing['total'], filters=listing['filters'],
            template_categories=listing['categories'], preview=preview,
            summary_truncated=dict(gaps=False, categories=len(coverage)>32, runs=False)), reasons)

    def change_rows(self):
        return deepcopy(self.additions['rows']) if self.additions else []

    def applied_changes(self):
        records, rows = self.record_section('changes'), []
        for change in deepcopy(self.change_rows()):
            record = records.get(change['id'])
            if record and record['subject_digest'] == store.change_subject(change):
                change['state'], change['reason'] = record['state'], record['reason']
            if change['id'].startswith(ADDITION_PREFIX):
                change['status'] = addition_status(change['state'])
            rows.append(change)
        return rows

    def changes(self, params):
        base = self.additions['base'] if self.additions else None
        if params['base_id'] is not None:
            require(base is not None, '현재 선택할 수 있는 비교 기준이 없습니다.')
            if params['base_id'] != base['id']:
                raise ReadError('NotFound', '그 비교 기준이 없습니다. 목록부터 다시 읽어 주세요.')
        listing = paginate(self.applied_changes(), params, self.snapshot, 'changes', {}, {}, lambda r,f:False,
                           lambda r:'', lambda r:' '.join((r['target'], r['field'], r['after'] or '')))
        # The JP additions are one comparison base (pinned -> new); without it the old empty review stays.
        reasons = ['change_history_unavailable'] if base else ['baseline_unavailable', 'change_history_unavailable']
        return self.page(dict(bases=[base] if base else [], base_id=base['id'] if base else None,
            changes=listing['rows'], total=listing['total'] if base else None, next_cursor=listing['next_cursor'],
            filters=[], categories=[]), reasons + (self.additions['reasons'] if self.additions else []))

    def update_plan(self, params):
        # Without evidence (models built with no environment) every step stays unknown, as before G5H.
        found = self.plan_evidence
        derived = update_state.steps(found) if found is not None else None
        steps = []
        for number, title in enumerate(STEPS, 1):
            row = derived[number - 1] if derived else dict(state='unknown', facts=[],
                status=status(text='실행 근거 없음 · 읽기 전용 단계입니다.'))
            steps.append(dict(number=number, title=title, state=row['state'], status=row['status'], when=None,
                              output=None, sha256=None, log=[], facts=row['facts'], executable=False))
        reasons = ['update_execution_unavailable'] + (['store_status_unavailable'] if found and 'reason' in found else [])
        return self.page(dict(title='게임 패치 후 업데이트 계획 · 읽기 전용', steps=steps, history=[]), reasons)

    def release_meta(self):
        """(app version, data version) the bundle checks belong to; unknown today."""
        return None, None

    def bundle_rows(self):
        return [dict(id=key, label=label, status=status(), checked=None) for key, label in BUNDLES]

    def applied_bundles(self):
        version, data_version = self.release_meta()
        records, rows = self.record_section('bundles'), []
        for bundle in deepcopy(self.bundle_rows()):
            record = records.get(bundle['id'])
            if record and record['subject_digest'] == store.bundle_subject(bundle, version, data_version):
                bundle['checked'] = record['checked']
            rows.append(bundle)
        return rows

    def release_plan(self, params):
        version, data_version = self.release_meta()
        groups = self.overview_groups()
        names = {item['id']: item['name'] for group in groups for item in group['items']}
        acknowledged = [f"확인한 경고 · {names.get(row['check_id'], row['check_id'])} — {row['reason']}"
                        for row in self.applied_acknowledged(groups)]
        notes = list(dict.fromkeys(change['note_line'] for change in self.applied_changes()
                                   if change['state'] == 'approved' and change['note_line']))
        return self.page(dict(version=version, data_version=data_version, snapshot=[], first_run=[], history=[],
            bundles=self.applied_bundles(), note_title='배포 기록 미확인', note_lines=notes,
            note_acknowledged=acknowledged, planned=[], artifacts=None, built_at=None), ['release_evidence_unavailable'])


def records_inputs(environ):
    """Review records for a read model: (records or None, file pin or None, state). Reads only."""
    location = store.records_location(environ)
    if location.reason is not None:
        return None, None, 'unavailable'
    return store.load_records(location.path)


def load_model(root, catalog_path, *, method=None, environ=None):
    base = a.load_model(root, catalog_path)
    docs, pins = {}, {}
    for name, relative in (('asset-map.json', 'backend/data/asset_map/v1/asset-map.json'),
                           ('reference_tables.json','backend/data/planning/reference_tables.json'),
                           ('equipment_calc.json','backend/data/planning/equipment_calc.json')):
        try:
            docs[name], pins[name] = read_json(root/relative)
        except (OSError, ValueError):
            pass
    gifts = identities = bond_data = None
    common_tags = ()
    try:
        from core.gift_meta_data import GIFT_ITEMS, COMMON_FAVOR_ITEM_TAGS
        from core.student_bond_data import GIFT_IDENTITIES, FAVOR_EXP_BY_RANK, GROUP_BY_CHARACTER
        gifts, identities, common_tags = GIFT_ITEMS, GIFT_IDENTITIES, COMMON_FAVOR_ITEM_TAGS
        bond_data = (FAVOR_EXP_BY_RANK, GROUP_BY_CHARACTER)
        pins['gifts'] = sha256((root/'backend/core/gift_meta_data.py').read_bytes()).hexdigest()
        pins['bond'] = sha256((root/'backend/core/student_bond_data.py').read_bytes()).hexdigest()
    except (ImportError, OSError):
        pass
    if method == 'students.growth.get':
        from core import planning_calc as calc
        # Consume the same static inputs as the calculator, including its data-root selection.
        for name in ('reference_tables.json', 'equipment_calc.json'):
            try:
                docs[name], pins[name] = read_json(calc.PLANNING_DIR/name)
            except (OSError, ValueError):
                docs.pop(name, None)
                pins.pop(name, None)
            pins[name.removesuffix('.json')+'_ref'] = ('backend/data/planning/'+name
                if calc.PLANNING_DIR.resolve() == (root/'backend/data/planning').resolve() else None)
        exp, credit = calc._weapon_level_cumulative_maps()
        docs['runtime_growth'] = dict(weapon_exp=exp, weapon_credit=credit,
            star_credit=calc._STAR_CREDIT_CUMULATIVE, star_eleph=calc._STAR_ELEPH_CUMULATIVE,
            weapon_star_credit=calc._WEAPON_STAR_CREDIT_CUMULATIVE,
            weapon_star_eleph=calc._WEAPON_STAR_ELEPH_CUMULATIVE, potential=calc._STAT_LEVEL_COSTS)
        pins['calculator'] = sha256((root/'backend/core/planning_calc.py').read_bytes()).hexdigest()
    pins['growth_inputs'] = digest([base.pins, pins])
    preview = None
    if method == 'recognition.get':
        from core.runtime_paths import resolve_recognition_asset_dir, resolve_extracted_asset_root
        registered_root = resolve_recognition_asset_dir()
        registered_ref = ('backend/assets/recognition/v1' if registered_root.resolve() ==
                          (root/'backend/assets/recognition/v1').resolve() else None)
        from tools.metadata_manager_student_templates import portrait_labels
        preview = PreviewCatalog(registered_root=registered_root, extracted_root=resolve_extracted_asset_root(),
            portraits=portrait_labels(base.catalog),
            generator_path=root/'backend/core/recognition_synth.py', spec_path=root/'backend/assets/recognition/spec/ba-ui-template-spec-v1.json',
            names={r['item_id']:r['display_name'] for r in base.items or [] if r.get('item_id')}, registered_ref=registered_ref)
    records, records_state = None, 'not_loaded'
    if environ is not None:
        # Only the developer tools process and the writer pass the environment; tests that build
        # models without it never look at a user folder.
        records, pin, records_state = records_inputs(environ)
        if pin is not None:
            pins['review_records'] = pin
    # ⑥ and the ⑨ note lines of approved rows read the JP additions; models built without an environment
    # (tests) never open a lock or a store.
    additions = load_additions(root, environ) if environ is not None and method in ADDITION_READS else None
    # ⑧ (and its dry run, which reads this method's model) derive the step states from the same evidence.
    plan_evidence = load_plan_evidence(root, environ) if environ is not None and method == 'update.plan.get' else None
    return ReadModel(base, documents=docs, pins=pins, preview=preview, gifts=gifts,
                     gift_identities=identities, common_tags=common_tags, bond_data=bond_data,
                     records=records, records_state=records_state, additions=additions,
                     plan_evidence=plan_evidence)


def dispatch(request, factory):
    try:
        require(type(request) is dict and set(request) == {'version','method','params'})
        require(type(request['version']) is int and request['version'] == 1)
        require(type(request['method']) is str and request['method'].startswith(a.PREFIX))
        method = request['method'][len(a.PREFIX):]
        if method not in READS:
            raise ReadError('NotFound', '읽기 기능을 찾을 수 없습니다.')
        validate(method, request['params'])
        return dict(version=1, ok=True, result=factory().handle(method,request['params']))
    except ReadError as exc:
        return dict(version=1, ok=False, error=dict(type=exc.kind,message=exc.message))
    except Exception:
        return dict(version=1, ok=False, error=dict(type='Internal',message='자료를 읽지 못했습니다.'))
