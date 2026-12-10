"""MM A read models. No repository, migration, extraction, or mutation entry points."""
from __future__ import annotations

import base64
from copy import deepcopy
from hashlib import sha256
import json
import math
from pathlib import Path
import re
import unicodedata

PREFIX = 'metadata.manager.'
READS = frozenset({'capabilities', 'status', 'students.list', 'students.basic.get',
    'students.forms.get', 'students.aliases.get', 'students.aliases.index', 'items.list', 'sources.get'})
ERRORS = frozenset({'RevisionConflict', 'StaleSnapshot', 'IdempotencyConflict', 'PreviewExpired',
    'Validation', 'Unavailable', 'NotFound', 'Busy', 'Cancelled', 'Internal'})
UNAVAILABLE_REASONS = frozenset({'catalog_unavailable', 'inventory_unavailable', 'aliases_unavailable',
    'store_status_unavailable', 'blocked_standalone_review_pending', 'checks_not_implemented',
    'field_provenance_unverified', 'shared_relations_unverified', 'source_verification_unavailable',
    'verification_incomplete'})
WRITES = ('aliases_edit', 'item_names_edit', 'installations_edit', 'assets_check',
          'checks_start', 'changes_review', 'update_execute', 'release_build', 'forms_edit')
CATEGORIES = ('equipment', 'material', 'blueprint', 'report', 'note', 'bd', 'ooparts',
              'workbook', 'gift', 'eleph', 'currency')
CATEGORY_LABELS = ('장비', '재료', '설계도', '보고서', '노트', 'BD', '오파츠', '워크북', '선물', '엘레프', '재화')
ITEM_CATEGORY = {'equipment': 'equipment', 'activity_report': 'report', 'tech_notes': 'note',
    'tactical_bd': 'bd', 'oopart': 'ooparts', 'workbook': 'workbook', 'present': 'gift',
    'student_eleph': 'eleph', 'credits': 'currency', 'eligma': 'currency'}
ALIAS_REF = 'backend/data/metadata/v1/overrides/student-aliases.json'
# CM 2026-11-05: blocked_standalone stays unverified (and alias writes stay off, user decision D4
# 2026-11-17) until the CM follow-up (supplement list, verified_by, catalog SHA) lands.
BLOCKED_STANDALONE_VERIFIED = False
SLOTS = ('stats', 'gifts', 'growth', 'portrait', 'eleph', 'recognition')
# V7 (MMC 12-10): tools.student_completeness checks (in its CHECKS order) -> students-list labels and slots. name_kr and
# search_tags_kr have no slot (problems only); gifts and recognition have no check (left unknown, not a problem).
CHECK_LABELS = {'skill_ex_rows': 'EX 스킬 재료 행', 'skill_rows': '스킬 재료 행', 'growth_materials': '능력 개방 재료',
    'name_kr': '한국어 이름', 'search_tags_kr': '한국어 검색 태그', 'portrait_recipe': '초상 화면 그림 행',
    'eleph_recipe': '엘레프 화면 그림 행', 'eleph_identity': '엘레프 인벤토리 행', 'base_stats': '기본 스탯 행',
    'plan_warnings': '최대 계획 경고', 'plan_unresolved': '재료 이름 풀이', 'plan_error': '최대 계획 계산'}
CHECK_SLOT = {'base_stats': 'stats', 'skill_ex_rows': 'growth', 'skill_rows': 'growth', 'growth_materials': 'growth',
    'plan_warnings': 'growth', 'plan_unresolved': 'growth', 'plan_error': 'growth', 'portrait_recipe': 'portrait',
    'eleph_recipe': 'eleph', 'eleph_identity': 'eleph'}
UI_CHECKS = ('portrait_recipe', 'eleph_recipe')  # the tool skips them for JP-only students (their art is the JP pack)
FIELD_LABELS = dict(display_name='이름', template_name='초상화 파일', group='캐릭터', variant='복장',
    schaledb_id='기존 참조 ID', favor_item_tags='선물 선호 태그', favor_item_unique_tags='고유 선물 태그',
    search_tags='검색 태그', kr_search_tags='한국어 검색 태그', school='학교', rarity='희귀도',
    recruit_type='모집 유형', attack_type='공격 속성', attack_type_trait='공격 특성', defense_type='방어 속성',
    growth_material_main='주 성장 재료', growth_material_sub='보조 성장 재료',
    equipment_slot_1='장비 1', equipment_slot_2='장비 2', equipment_slot_3='장비 3',
    combat_class='편성 분류', cover_type='엄폐', range_type='사거리', role='역할', weapon_type='무기 종류',
    position='위치', terrain_outdoor='야외 적성', terrain_urban='시가지 적성', terrain_indoor='실내 적성',
    weapon3_terrain_boost='전용무기 3성 지형 보너스', has_favorite_item='애장품 기존 정보',
    has_favorite_item_jp='애장품 일본', has_favorite_item_kr='애장품 한국', farmable='획득 경로',
    passive_stat='패시브 스탯', weapon_passive_stat='무기 패시브 스탯', extra_passive_stat='추가 패시브 스탯',
    skill_buff='강화 효과', skill_debuff='약화 효과', skill_cc='군중 제어', skill_special='특수 효과',
    skill_heal_targets='회복 대상', skill_dispel_targets='해제 대상', skill_reposition_targets='이동 대상',
    skill_summon_types='소환 유형', skill_ignore_cover='엄폐 무시', skill_is_area_damage='범위 피해',
    skill_buff_specials='스페셜 강화', skill_knockback='밀치기·당기기')


def scalar(value):
    return type(value) in (str, int, bool) or type(value) is float and math.isfinite(value)


class ReadError(Exception):
    def __init__(self, kind, message):
        assert kind in ERRORS
        self.kind, self.message = kind, message


def require(value, message='요청 형식이 올바르지 않습니다.'):
    if not value:
        raise ReadError('Validation', message)


def digest(value):
    return sha256(json.dumps(value, sort_keys=True, ensure_ascii=False,
                            separators=(',', ':'), allow_nan=False).encode('utf-8')).hexdigest()


def normalized(value):
    return ' '.join(unicodedata.normalize('NFC', value).split())


def source(kind=None, pin=None, ref=None, state='unverified'):
    return {'state': state, 'kind': kind, 'version_id': None, 'sha256': pin, 'relative_ref': ref}


def status(kind='unknown', code='not_verified', text='아직 검증되지 않았습니다.'):
    return {'kind': kind, 'code': code, 'text': text}


def capabilities():
    return {name: {'enabled': False, 'disabled_reason': '읽기 전용 단계입니다.'} for name in WRITES}


def checked_slots(sid, failed, jp_only):
    """V7: (completeness, problems, row status) of one student from its failed tools.student_completeness checks."""
    order = [c for c in CHECK_LABELS if c in failed] + sorted(c for c in failed if c not in CHECK_LABELS)
    completeness = []
    for slot in SLOTS:
        checks = [c for c, s in CHECK_SLOT.items() if s == slot and not (jp_only and c in UI_CHECKS)]
        missed = [CHECK_LABELS[c] for c in checks if c in failed]
        if missed:
            verdict = status('warn', 'completeness_failed', '완결성 미달: ' + ' · '.join(missed))
        elif jp_only and slot in ('portrait', 'eleph'):
            verdict = status('unknown', 'jp_only_art_outside_check', 'JP 전용 학생의 그림은 JP 초상 팩 몫이라 완결성 점검 밖입니다.')
        elif checks:
            verdict = status('ok', 'completeness_passed', '완결성 점검 통과: ' + ' · '.join(CHECK_LABELS[c] for c in checks))
        else:
            verdict = status('unknown', 'not_checked', '완결성 점검이 보지 않는 칸입니다.')
        completeness.append({'slot': slot, 'status': verdict})
    problems = []
    for check in order:
        text = CHECK_LABELS.get(check, check) + ' — 완결성 점검 미달'
        code = 'ui_file_missing' if check in UI_CHECKS else 'completeness_failed'  # the missing_ui facet (listing)
        problems.append({'id': check, 'status': status('warn', code, text), 'text': text,
                         'target_tab_id': 2, 'target_id': sid})
    if order:
        row = status('warn', 'completeness_failed',
                     f'완결성 미달 {len(order)}개: ' + ' · '.join(CHECK_LABELS.get(c, c) for c in order))
    else:
        passed = len(CHECK_LABELS) - (len(UI_CHECKS) if jp_only else 0)
        row = status('ok', 'completeness_passed', f'완결성 점검 {passed}개 통과 · 선물 · 인식 템플릿은 점검 밖')
    return completeness, problems, row


def completeness_overview(report):
    """V7: (kpis, coverage row, top issue) of the overview's students group from a completeness report."""
    total = len(report)
    done = sum(1 for failed in report.values() if not failed)
    counts = {}
    for failed in report.values():
        for check in failed:
            counts[check] = counts.get(check, 0) + 1
    note = '목록을 읽을 때 계산한 값이며 점검 실행 기록은 아닙니다.'
    if done == total:
        issue = status('ok', 'completeness_passed', f'학생 {total}명 모두 완결성 점검 통과 — {note}')
    else:
        detail = ' · '.join(f'{CHECK_LABELS.get(c, c)} {n}명'
                            for c, n in sorted(counts.items(), key=lambda pair: (-pair[1], pair[0])))
        issue = status('warn', 'completeness_failed', f'완결성 미달 {total - done}명({detail}) — {note}')
    return ([{'label': '완결성 통과', 'value': f'{done}/{total}'}],
            {'label': '완결성 통과 비율', 'percent': round(100 * done / total, 1)}, issue)


class ReadModel:
    def __init__(self, *, catalog, items, refs, stats, assets, aliases, store, pins, check_all=None):
        self.catalog, self.items, self.refs, self.stats = catalog, deepcopy(items), deepcopy(refs), stats
        self.assets, self.store, self.pins = frozenset(assets), deepcopy(store), dict(pins)
        # V7 (MMC 12-10): tools.student_completeness for the students list and the overview. load_model gives a loader
        # for this repository only; it runs on first use (no other read runs it) and stays out of the snapshot.
        self._check_all, self._report = check_all, None
        self.alias_revision, self.aliases, self.alias_valid = 0, {}, True
        try:
            if aliases is not None:
                require(type(aliases) is dict and set(aliases) == {'schema_version', 'revision', 'by_student'})
                require(type(aliases['schema_version']) is int and aliases['schema_version'] == 1)
                require(type(aliases['revision']) is int and aliases['revision'] >= 0)
                require(type(aliases['by_student']) is dict and catalog is not None)
                require(set(aliases['by_student']).issubset(catalog.students))
                for sid, values in aliases['by_student'].items():
                    require(type(values) is list and all(type(v) is str and len(v) <= 100 for v in values))
                    unique = {}
                    for raw in values:
                        value = normalized(raw)
                        if value:
                            unique.setdefault(value.casefold(), value)
                    self.aliases[sid] = list(unique.values())
                self.alias_revision = aliases['revision']
        except ReadError:
            self.alias_valid, self.aliases = False, {}
        self.snapshot = digest({'pins': pins, 'assets': sorted(self.assets), 'items': items,
            'aliases': aliases, 'store': self.store})

    def page(self, data, reasons=(), availability=None):
        if any(reason not in UNAVAILABLE_REASONS for reason in reasons):
            raise ReadError('Internal', '정의되지 않은 자료 상태입니다.')
        return {'schema_version': 1, 'availability': availability or ('partial' if reasons else 'available'),
            'snapshot_id': self.snapshot, 'state_revision': None, 'data': data,
            'unavailable_reasons': list(reasons)}

    def unavailable(self, reason):
        return self.page(None, [reason], 'unavailable')

    def catalog_source(self):
        return source('canonical_catalog', self.pins.get('catalog'),
                      'backend/data/metadata/v1/student_catalog.json' if self.pins.get('bundled_catalog') else None)

    def student(self, params):
        require(set(params) == {'student_id'})
        sid = params['student_id']
        require(type(sid) is str and re.fullmatch('[a-z0-9_]{1,128}', sid))
        if self.catalog is None:
            raise ReadError('Unavailable', '학생 카탈로그를 읽을 수 없습니다.')
        if sid not in self.catalog.students:
            raise ReadError('NotFound', '학생을 찾을 수 없습니다.')
        return sid, self.catalog.students[sid]

    def asset(self, ref):
        return {'id': ref, 'role': 'ui', 'relative_path': ref,
                'availability': 'present' if ref in self.assets else 'missing'}

    def completeness(self):
        """V7: {student id: {failed check: text}} of tools.student_completeness, or None (no loader, another root or
        catalog, or the check failed). Computed once per model."""
        if self._report is None:
            report = None
            if self._check_all is not None:
                try:
                    report = self._check_all()
                except Exception:
                    report = None
            self._report = report if isinstance(report, dict) and report else False
        return self._report or None

    def basic_rows(self):
        rows = []
        report = self.completeness()  # None: the slot rules below, as before V7 (synthetic models, other roots)
        for sid, meta in self.catalog.students.items():
            template = meta.get('template_name')
            safe_template = type(template) is str and re.fullmatch(r'[a-zA-Z0-9_-]+\.png', template)
            portrait = self.asset('assets/student_portraits/'+template) if safe_template else None
            eleph = self.asset(f'assets/student_elephs/Item_Icon_SecretStone_{sid}.png')
            jp_only = sid in self.catalog.jp_only_student_ids
            failed = report.get(sid) if report is not None else None
            if failed is not None:
                completeness, problems, row_status = checked_slots(sid, failed, jp_only)
            else:
                bound = self.refs.get(sid, [])
                stat_ok = bool(bound) and self.stats is not None and all(n in self.stats.students for n in bound)
                completeness = []
                for slot in SLOTS:
                    verdict = status()
                    if slot == 'stats' and stat_ok:
                        verdict = status('ok', 'catalog_association_valid', '정적 스탯 연결을 확인했습니다.')
                    if slot in ('portrait', 'eleph'):
                        asset = portrait if slot == 'portrait' else eleph
                        if asset and asset['availability'] == 'missing':
                            verdict = status('warn', 'ui_file_missing', 'UI 자산 파일이 없습니다.')
                        elif asset:
                            verdict = status('unknown', 'local_present_mapping_unverified', '로컬 UI 파일 있음 · 원본 매핑 미검증')
                    completeness.append({'slot': slot, 'status': verdict})
                problems = [{'id': c['slot'], 'status': c['status'], 'text': c['status']['text'],
                    'target_tab_id': 2, 'target_id': sid} for c in completeness if c['status']['kind'] != 'ok']
                row_status = status('warn' if any(p['status']['kind'] == 'warn' for p in problems) else 'unknown')
            rows.append({'student_id': sid, 'name': meta.get('display_name') or None, 'tag': None,
                'school': meta.get('school'), 'aliases': self.aliases.get(sid, []) if self.alias_valid else None,
                'attack': meta.get('attack_type'), 'defense': meta.get('defense_type'),
                'form_count': len(self.catalog.forms.get(sid, ())) or 1,
                'kr': 'unreleased' if jp_only else 'released', 'jp': 'released' if jp_only else 'unknown',
                'completeness': completeness, 'last_change_at': None, 'last_change_fields': None,
                'status': row_status,
                'portrait': portrait, 'group_label': meta.get('group'), 'source': self.catalog_source(),
                'flags': [p['id'] for p in problems], 'problems': problems})
        return rows

    def item_rows(self):
        rows = []
        for item in self.items:
            key, raw_id = item['resource_key'], item.get('item_id')
            category = ITEM_CATEGORY.get(item['category'], 'material')
            name = item['display_name'] if item['display_name'] not in {key, raw_id} else None
            matches = sorted(p for p in self.assets if raw_id and p.endswith('/'+raw_id+'.png')
                             and (p.startswith('assets/item_icons/') or p.startswith('assets/student_elephs/')))
            if key == 'credits':
                matches = [p for p in self.assets if p == 'assets/item_icons/currency/Currency_Icon_Gold.png']
            icon = self.asset(matches[0]) if len(matches) == 1 else None
            rows.append({'item_id': key, 'category': category, 'name': name,
                'name_state': 'id_only' if name is None else 'korean' if re.search('[가-힣]', name) else 'english',
                'icon_state': 'present' if icon else 'unknown' if len(matches) > 1 else 'missing',
                'scan_state': 'unknown', 'source': source('inventory_catalog', self.pins.get('inventory'),
                    'backend/core/inventory_catalog.py'), 'used_by': None, 'is_new': None, 'manual': False,
                'category_note': None, 'usage': None, 'address_key': None, 'jp_name': None, 'kr_note': None,
                'line_label': item.get('family'), 'line': sorted(other['resource_key'] for other in self.items
                    if item.get('family') and other.get('family') == item['family'] and other['category'] == item['category']),
                'previews': [], 'icon': icon})
        return rows

    def listing(self, params, *, students):
        expected = {'query', 'filter_ids', 'category_ids', 'cursor', 'limit'} | ({'server'} if students else set())
        require(set(params) == expected)
        require(type(params['query']) is str and len(params['query']) <= 200)
        require(type(params['limit']) is int and 1 <= params['limit'] <= 200)
        require(params['cursor'] is None or type(params['cursor']) is str and len(params['cursor']) <= 2048)
        if students:
            require(params['server'] in ('all', 'kr', 'jp'))
        for name in ('filter_ids', 'category_ids'):
            require(type(params[name]) is list and all(type(v) is str for v in params[name]))
        if self.catalog is None:
            return self.unavailable('catalog_unavailable')
        if not students and self.items is None:
            return self.unavailable('inventory_unavailable')
        rows = self.basic_rows() if students else self.item_rows()
        filter_labels = ({'needs_review': '검토 필요', 'missing_ui': 'UI 자산 없음', 'has_alias': '별명 있음'}
                         if students else {'missing_icon': '아이콘 없음', 'unknown': '미검증',
                                           'non_korean': '한글명 없음'})
        category_labels = {} if students else dict(zip(CATEGORIES, CATEGORY_LABELS))
        chosen_f, chosen_c = set(params['filter_ids']), set(params['category_ids'])
        require(chosen_f.issubset(filter_labels) and chosen_c.issubset(category_labels))
        query = normalized(params['query']).casefold()
        def filter_match(row, value):
            if students:
                return {'needs_review': bool(row['problems']),
                    'missing_ui': any(p['status']['code'] == 'ui_file_missing' for p in row['problems']),
                    'has_alias': bool(row['aliases'])}[value]
            return {'missing_icon': row['icon_state'] == 'missing', 'unknown': row['scan_state'] == 'unknown',
                    'non_korean': row['name_state'] != 'korean'}[value]
        base = []
        for row in rows:
            text = ' '.join([row['name'] or '', row['student_id' if students else 'item_id'],
                             *(row['aliases'] or [] if students else [])]).casefold()
            if query and query not in text:
                continue
            if students and params['server'] != 'all' and row[params['server']] != 'released':
                continue
            base.append(row)
        def selected(row, fs, cs):
            return (not fs or any(filter_match(row, f) for f in fs)) and (not cs or row['category'] in cs)
        filters = [{'id': f, 'label': label, 'count': sum(selected(r, {f}, chosen_c) for r in base)}
                   for f, label in filter_labels.items()]
        categories = [{'id': c, 'label': label, 'count': sum(selected(r, chosen_f, {c}) for r in base)}
                      for c, label in category_labels.items()]
        selected_rows = [r for r in base if selected(r, chosen_f, chosen_c)]
        key = 'student_id' if students else 'item_id'
        selected_rows.sort(key=lambda row: ((row['name'] or '').casefold(), row[key]))
        scope = digest({'kind': key, 'query': query, 'server': params.get('server'),
                        'filter_ids': sorted(chosen_f), 'category_ids': sorted(chosen_c)})
        offset = 0
        if params['cursor'] is not None:
            try:
                cursor = json.loads(base64.urlsafe_b64decode(params['cursor'].encode('ascii')))
                require(type(cursor) is dict and set(cursor) == {'snapshot', 'scope', 'offset'})
                if cursor['snapshot'] != self.snapshot or cursor['scope'] != scope:
                    raise ReadError('StaleSnapshot', '목록 조건이나 자료가 바뀌었습니다. 처음부터 다시 읽어 주세요.')
                require(type(cursor['offset']) is int and 0 <= cursor['offset'] <= len(selected_rows))
                offset = cursor['offset']
            except ReadError:
                raise
            except Exception:
                raise ReadError('Validation', '목록 이어읽기 값이 올바르지 않습니다.') from None
        end = offset + params['limit']
        next_cursor = None
        if end < len(selected_rows):
            next_cursor = base64.urlsafe_b64encode(json.dumps({'snapshot': self.snapshot,
                'scope': scope, 'offset': end}, separators=(',', ':')).encode()).decode()
        data = {'rows': selected_rows[offset:end], 'next_cursor': next_cursor,
                'total': len(selected_rows), 'filters': filters, 'categories': categories}
        if not students:
            data['new_count'] = None
        return self.page(data, ['verification_incomplete'])

    def alias_index(self):
        if self.catalog is None or not self.alias_valid:
            return self.unavailable('aliases_unavailable')
        by_alias, blocked = {}, {}
        for sid, meta in sorted(self.catalog.students.items()):
            for alias in self.aliases.get(sid, []):
                by_alias.setdefault(normalized(alias).casefold(), []).append(sid)
            # CM 2026-11-05: combat-form indices are not costume names.
            value = meta.get('variant')
            if type(value) is str and normalized(value):
                blocked.setdefault(normalized(value).casefold(), normalized(value))
        return self.page({'by_student': [{'student_id': sid, 'name': meta.get('display_name'),
                    'aliases': self.aliases.get(sid, [])} for sid, meta in sorted(self.catalog.students.items())],
            'by_alias': [{'normalized': name, 'student_ids': sorted(ids)} for name, ids in sorted(by_alias.items())],
            'blocked_standalone': [blocked[k] for k in sorted(blocked)], 'revision': self.alias_revision,
            'blocked_standalone_source': self.catalog_source(),
            'blocked_standalone_verified': BLOCKED_STANDALONE_VERIFIED},
            ['blocked_standalone_review_pending'])

    def handle(self, method, params):
        if method in ('students.list', 'items.list'):
            return self.listing(params, students=method == 'students.list')
        if method.startswith('students.') and method != 'students.aliases.index':
            sid, meta = self.student(params)
            if method == 'students.basic.get':
                fields = []
                for name, value in sorted(meta.items()):
                    if name not in FIELD_LABELS:
                        continue
                    valid = value is None or scalar(value) or (
                        type(value) in (list, tuple) and all(scalar(v) for v in value))
                    fields.append({'id': name, 'label': FIELD_LABELS[name],
                        'field': {'value': deepcopy(value) if valid else None,
                            'value_state': 'present' if valid and value is not None else 'unknown',
                            'source': self.catalog_source(), 'note': None}, 'badge': None,
                        'attributes': None, 'mono': False, 'origin': [], 'comparisons': []})
                return self.page({'student_id': sid, 'fields': fields}, ['field_provenance_unverified'])
            if method == 'students.aliases.get':
                index = self.alias_index()
                if index['data'] is None:
                    return index
                shared = [{'alias': alias, 'student_ids': row['student_ids']} for alias in self.aliases.get(sid, [])
                    for row in index['data']['by_alias'] if row['normalized'] == alias.casefold() and len(row['student_ids']) > 1]
                return self.page({'student_id': sid, 'aliases': self.aliases.get(sid, []),
                    'revision': self.alias_revision, 'schema_version': 1, 'storage_ref': ALIAS_REF,
                    'shared_with': shared, 'source': source('alias_override', self.pins.get('aliases'), ALIAS_REF,
                        'manual' if self.pins.get('aliases') else 'none')})
            if method == 'students.forms.get':
                numbers = set(self.refs.get(sid, []))
                alternates = set()
                if self.stats is not None:
                    for number in numbers:
                        if number in self.stats.students:
                            alternates.update(self.stats.students[number].relationship.alternate_ids)
                related = {sid} | {other for other, refs in self.refs.items() if set(refs) & alternates}
                members = []
                for other in sorted(related & self.catalog.students.keys()):
                    base = self.catalog.students[other]
                    forms = self.catalog.forms.get(other, ()) or ({},)
                    for i, form in enumerate(forms, 1):
                        members.append({'student_id': other, 'form_id': f'{other}#{i}',
                            'name': base.get('display_name'), 'form_label': form.get('label', base.get('variant')),
                            'attack': form.get('attack_type', base.get('attack_type')),
                            'defense': form.get('defense_type', base.get('defense_type')),
                            'kr': 'unreleased' if other in self.catalog.jp_only_student_ids else 'released',
                            'status': status(), 'tag': None})
                return self.page({'group_id': 'bond:'+str(min(numbers | alternates)) if numbers else None,
                    'members': members, 'shares': [{'kind': kind, 'shared': True if kind == 'bond' and alternates else None,
                        'source': source('stat_relationship' if kind == 'bond' else None,
                                         self.pins.get('stats') if kind == 'bond' else None),
                        'note': '계산 카탈로그의 다른 복장 인연 연결' if kind == 'bond' and alternates else None}
                        for kind in ('bond', 'gift_preference', 'favorite_gear', 'eleph')]}, ['shared_relations_unverified'])
        require(params == {})
        if method == 'capabilities':
            return self.page(capabilities())
        if method == 'students.aliases.index':
            return self.alias_index()
        locked = [{'server': server, 'version_id': pin['version_id'], 'sha256': None}
                  for server, pin in sorted((self.store or {}).get('pins', {}).items())]
        if method == 'status':
            return self.page({'store_connected': None if self.store is None else self.store['state'] == 'connected',
                'lock_versions': locked if self.store else None, 'install_jp': 'unknown', 'install_steam': 'unknown',
                'last_checked_at': None, 'release_readiness': status(), 'rail_badges': [
                    {'tab_id': n, 'status': status(), 'count': None, 'completed': None, 'total': None} for n in range(1, 10)],
                'capabilities': capabilities()}, ['checks_not_implemented'])
        if method == 'sources.get':
            if self.store is None:
                return self.unavailable('store_status_unavailable')
            return self.page({'store_path_display': '연결된 저장소' if self.store and self.store['state'] == 'connected' else None,
                'path_redacted': True, 'locked': locked, 'latest': None, 'behind_count': None, 'key_present': None,
                'kinds': [{'kind': ex['kind'], 'locked_version': ex['version_id'], 'latest_version': None,
                          'item_count': None, 'status': status()} for ex in (self.store or {}).get('extracts', [])],
                'checked_snapshot_id': None,
                'checks': [{'id': 'source_verification', 'label': '출처 검증', 'value': None,
                            'status': status(), 'source': None}],
                'generated': [{'id': key, 'label': label, 'value': None, 'status': status(),
                    'source': source(key, self.pins.get(key))} for key, label in (
                        ('catalog', '학생 카탈로그 생성 영수증'), ('stats', '스탯 카탈로그 생성 영수증'),
                        ('formula', '계산 공식 생성 영수증'))]}, ['source_verification_unavailable'])
        raise ReadError('NotFound', '읽기 기능을 찾을 수 없습니다.')


def load_model(root, catalog_path):
    """Read exact local metadata and UI file names; never open images, keys or raw client files."""
    from core.canonical_metadata import CanonicalMetadataCatalog
    from core.student_stats_types import StudentStatCatalogV1
    from core.inventory_catalog import _rows
    from core.client_data_store import ClientDataStore
    root, catalog_path = Path(root), Path(catalog_path)
    pins = {}
    def read(label, path, optional=False):
        try:
            raw = path.read_bytes()
            pins[label] = sha256(raw).hexdigest()
            value = json.loads(raw.decode('utf-8'), parse_constant=lambda _: None)
            return value if type(value) is dict else {'invalid': True}
        except FileNotFoundError:
            pins[label] = None
            return None if optional else {}
        except (OSError, UnicodeError, ValueError):
            pins.setdefault(label, None)
            return {'invalid': True}
    data = read('catalog', catalog_path)
    pins['bundled_catalog'] = catalog_path.resolve() == (root/'backend/data/metadata/v1/student_catalog.json').resolve()
    try:
        catalog = CanonicalMetadataCatalog.from_payload(data)
    except (ValueError, TypeError, KeyError):
        catalog = None
    try:
        stats = StudentStatCatalogV1.from_dict(read('stats', root/'backend/data/student_stats/v1/catalog.json'))
    except (ValueError, TypeError, KeyError):
        stats = None
    read('formula', root/'backend/data/student_stats/v1/formula.json')
    refs = read('refs', root/'backend/data/metadata/v1/client-character-refs.json').get('students', {})
    if not isinstance(refs, dict) or any(not isinstance(v, list) or any(type(n) is not int for n in v) for v in refs.values()):
        refs = {}
    aliases = read('aliases', root/ALIAS_REF, optional=True)
    read('lock', root/'ba-data.lock')
    # V7: the completeness check reads the display-art recipe; its pin keeps a list cursor honest when it changes.
    read('display_art', root/'backend/assets/ui/display-art-v1.json', optional=True)
    try:
        raw_store = ClientDataStore(root/'ba-data.lock').status()
        store = {key: raw_store[key] for key in ('state', 'pins', 'extracts')}
    except (OSError, ValueError, KeyError):
        store = None
    assets = {p.relative_to(root/'frontend').as_posix() for folder in ('item_icons', 'student_portraits', 'student_elephs')
              for p in (root/'frontend/assets'/folder).rglob('*.png') if p.is_file()}
    items = None if catalog is None else [row.to_dict() for row in _rows(catalog.students,
        lambda sid: catalog.students[sid].get('display_name') or sid, lambda sid: sid in catalog.jp_only_student_ids)]
    pins['inventory'] = digest(items)
    return ReadModel(catalog=catalog, items=items, refs=refs, stats=stats, assets=assets,
                     aliases=aliases, store=store, pins=pins, check_all=completeness_loader(root, catalog))


def completeness_loader(root, catalog):
    """V7: a loader for tools.student_completeness.check_all(), or None. The tool reads the catalog through
    core.student_meta (loaded once per process) and its tables from the backend it is imported from, so a loader exists
    only for this repository and answers only while core.student_meta holds an equal catalog (a long-lived MCP server
    keeps the catalog of its first import)."""
    if catalog is None or Path(root).resolve() != Path(__file__).resolve().parents[2]:
        return None
    def run():
        from core import student_meta
        if student_meta._catalog != catalog:  # frozen dataclass equality (core/canonical_metadata.py:72-81)
            return None
        from tools import student_completeness
        return student_completeness.check_all()
    return run


def dispatch(request, factory):
    try:
        require(type(request) is dict and set(request) == {'version', 'method', 'params'})
        require(type(request['version']) is int and request['version'] == 1)
        require(type(request['method']) is str and request['method'].startswith(PREFIX))
        require(type(request['params']) is dict)
        method = request['method'][len(PREFIX):]
        if method not in READS:
            raise ReadError('NotFound', '읽기 기능을 찾을 수 없습니다.')
        result = factory().handle(method, request['params'])
        return {'version': 1, 'ok': True, 'result': result}
    except ReadError as exc:
        return {'version': 1, 'ok': False, 'error': {'type': exc.kind, 'message': exc.message}}
    except Exception:
        return {'version': 1, 'ok': False, 'error': {'type': 'Internal', 'message': '자료를 읽지 못했습니다.'}}
