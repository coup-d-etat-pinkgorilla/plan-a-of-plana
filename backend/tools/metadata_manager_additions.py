"""New JP students: the id and display-name check and the approve / hold writes (MMC M2 — regen/design.md §2 · §3 · §9,
contract draft developer-tools-metadata-additions-v1 draft 5).

A person names each new student when approving (CM 2026-11-23 23:12): nothing here proposes an id. One rule table
(`rules` of the contract) drives the screen's live check and the backend check on approve, so both refuse the same
inputs. An approval is bound to (new version id, character id, CharacterExcel row hash) — CM 2026-11-24 17:30 ② — so it
stays checkable after the lock pins the new version, and it can be released with hold and given again until the
student is installed (the catalog refs have the character id); after that nothing changes.

Writes go to the review-records file in the user folder (section student_additions, records schema 2) through the same
per-target lock, pin check and atomic replace as the other review writes. Approvals are made on the screen by a person:
the two writes are never MCP tools (only approvals.get is, M3).

Comparison is whole-value only (CM 2026-11-05 5): NFC, whitespace collapsed and trimmed, casefolded.

A candidate without a Japanese name in the version an approval would bind (no LocalizeEtcExcel name through its
localize_etc_id — the helper label falls back to dev_name) stays listed and its form opens, but it cannot be approved:
the form turns approve off with NAMELESS and approve refuses it the same way (CM 2026-11-28 15:00 ⑤ — the user keeps
JP 1.75.0's 10155 as the update check, and an approval by mistake would break that check). Once the version names it,
it is approvable like any candidate.

has_favorite_item is the Korean-server value (CM 2026-11-25 19:25, R-37 ②) — the planner screens use it first. The
Japanese-server value is not asked: it comes from the client data (CharacterGearExcel) when the files are regenerated,
and the catalog keeps both (has_favorite_item_kr / _jp) when they differ.
"""
from __future__ import annotations

from collections import Counter
from datetime import date
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import unicodedata

from tools import metadata_manager_detect as detect
from tools import metadata_manager_read as a
from tools import metadata_manager_write_store as store
from tools.metadata_manager_read import ReadError, digest, require

ID_PATTERN = '^[a-z][a-z0-9]*(?:_[a-z0-9]+)*$'
MACHINE_PATTERN = '^(jp|ch|cand)_[0-9]+$'
ID_SHAPE = re.compile(ID_PATTERN)
MACHINE = re.compile(MACHINE_PATTERN)
ID_MIN, ID_MAX = 2, 32
NAME_MAX = 100
CONTROL = re.compile('[\x00-\x1f\x7f]')
NAME_PARTS = re.compile(r'(?P<group>[^()]+)\((?P<variant>[^()]+)\)')
# R-11 (CM 2026-11-22 04:45): blocked standalone names beyond the catalog's own variants.
BLOCKED_SUPPLEMENT = ('정월', '수영', '메이드복', '밴드부', '응원', '성탄', '캠프', '체조복', '바니', '임전', '치어', '잠옷', '알바',
                      '신년', '설날', '산타', '차이나', '마법소녀', 'swimsuit')
# Table order of the contract labels (problems refuse the approval, notices only inform). request_shape (contract draft
# 4, CF A): a malformed approve or hold request — reported by the request check, never by check() below.
PROBLEMS = ('id_shape', 'id_machine_form', 'id_taken', 'id_alias', 'id_blocked', 'id_costume_only', 'id_batch_duplicate',
            'id_derived_taken', 'id_locked', 'name_shape', 'name_taken', 'already_installed', 'request_shape')
NOTICES = ('id_costume_hint', 'costume_new', 'costume_mismatch', 'digit_segment')
# CF C: the screen checks every other code itself from the rule table.
SCREEN_CHECKABLE = tuple(code for code in PROBLEMS
                         if code not in ('id_derived_taken', 'id_locked', 'already_installed', 'request_shape'))

# --- methods and request shapes (contract draft 5) -------------------------------------------------------------------
PREFIX = a.PREFIX
STUDENT = 'update.candidates.student.'
FORM, APPROVALS, APPROVE, HOLD = (STUDENT + name for name in ('form.get', 'approvals.get', 'approve', 'hold'))
METHODS = frozenset({FORM, APPROVALS, APPROVE, HOLD})
WRITES = frozenset({APPROVE, HOLD})
# M3: the MCP server lists APPROVALS only; APPROVE and HOLD are screen-only (regen design §3, CM 17:30).
MCP_EXPOSED = frozenset({APPROVALS})
PARAMS = {FORM: {'candidate_id'}, APPROVALS: set(),
          APPROVE: {'candidate_id', 'student_id', 'display_name', 'group', 'variant', 'has_favorite_item', 'reason',
                    'expected_snapshot_id', 'kr_release'},
          HOLD: {'candidate_id', 'reason', 'expected_snapshot_id'}}
CANDIDATE_ID = re.compile(r'cand\.student\.([0-9]{1,12})')
SHORT_TEXT = re.compile(r'[^\x00-\x1f\x7f]{1,100}')
SHA = re.compile(r'[a-f0-9]{64}')
KR_DATE = re.compile(r'20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])')
REFS = 'backend/data/metadata/v1/client-character-refs.json'
CATALOG = 'backend/data/metadata/v1/student_catalog.json'
PORTRAITS = 'frontend/assets/student_portraits'
ELEPHS = 'frontend/assets/student_elephs'
ELEPH = 'Item_Icon_SecretStone_'
CAPABILITY = 'student_additions_review'
SECTION = 'student_additions'

INSTALLED = '설치된 학생은 바꾸지 않습니다.'
HOLD_AFTER_APPROVAL = '승인한 뒤에만 보류할 수 있습니다.'
NOT_FOUND = '학생 추가 후보를 찾을 수 없습니다.'
NOT_MEASURABLE = '지금 새 버전에서 이 후보를 확인할 수 없습니다.'
NOTHING_TO_HOLD = '보류할 승인이 없습니다.'
NAMELESS = '일본어 이름이 없는 후보는 승인할 수 없습니다.'  # CM 2026-11-28 15:00 ⑤ (10155)
REFUSED = '승인할 수 없는 입력입니다.'
REQUEST_SHAPE = '요청 꼴이 맞지 않습니다.'
NOT_PROCESSED = '요청을 처리하지 못했습니다.'
REREAD_FAILED = '저장했지만 바뀐 자료를 다시 읽지 못했습니다. 다시 읽어 주세요.'
STALE = '자료가 바뀌었습니다. 후보를 다시 연 뒤 시도하세요.'


def norm(text):
    """The one comparison form: NFC, whitespace collapsed and trimmed, casefolded."""
    return ' '.join(unicodedata.normalize('NFC', text).split()).casefold()


def clean(text):
    """NFC with whitespace collapsed and trimmed (what is stored), case kept."""
    return ' '.join(unicodedata.normalize('NFC', text).split())


def split_name(display_name):
    """(group, variant) of a display name 'X(Y)', else (name, None) — regen design §1.1."""
    text = clean(display_name)
    match = NAME_PARTS.fullmatch(text)
    return (match['group'].strip(), match['variant'].strip()) if match else (text, None)


def costume_table(students):
    """[{segment, variant, count}] of '<base>_<segment>' ids whose base is an id and that carry a variant (§2.1)."""
    seen = {}
    for sid, record in students.items():
        base, _sep, segment = sid.partition('_')
        variant = record.get('variant')
        if segment and base in students and isinstance(variant, str) and variant.strip():
            seen.setdefault(segment, Counter())[clean(variant)] += 1
    rows = [{'segment': segment, 'variant': names.most_common(1)[0][0], 'count': sum(names.values())}
            for segment, names in seen.items()]
    return sorted(rows, key=lambda row: (-row['count'], row['segment']))


def build_rules(students, *, aliases=(), batch_ids=(), blocked_verified=False):
    """The contract `rules` object (draft additions-v1) for one candidate's form."""
    variants = {norm(record['variant']) for record in students.values()
                if isinstance(record.get('variant'), str) and record['variant'].strip()}
    return {'id_pattern': ID_PATTERN, 'id_min_length': ID_MIN, 'id_max_length': ID_MAX, 'machine_pattern': MACHINE_PATTERN,
            'taken_ids': sorted(students),
            # Contract draft 4 (CF B): normalized like aliases and blocked; the screen compares trimmed ASCII-lowered input.
            'taken_display_names': sorted({norm(record['display_name']) for record in students.values()}),
            'aliases': sorted({norm(alias) for alias in aliases if clean(alias)}),
            'blocked': sorted(variants | {norm(name) for name in BLOCKED_SUPPLEMENT}),
            'blocked_verified': bool(blocked_verified), 'costumes': costume_table(students),
            'batch_ids': sorted(set(batch_ids)), 'screen_checkable': list(SCREEN_CHECKABLE),
            # Contract draft 5 (CF E): display form for the costume hint only; the ids are exactly taken_ids.
            'students': [{'id': sid, 'display_name': record['display_name'], 'group': group_of(record)}
                         for sid, record in sorted(students.items())]}


def group_of(record):
    """The catalog group of a record, or None when it has none (the catalog loader requires one today)."""
    group = record.get('group')
    return group if isinstance(group, str) and group.strip() else None


def hint_label_values(rules, hint):
    """{base_id, base_name, group} for the id_costume_hint label (contract draft 5): the screen does the same lookup."""
    row = next((entry for entry in rules['students'] if entry['id'] == hint), None)
    return None if row is None else {'base_id': hint, 'base_name': row['display_name'], 'group': row['group']}


def check(rules, student_id, display_name, *, derived_taken=frozenset(), approved_id=None, installed=False):
    """(problems, notices, hint) in table order for one input; hint names the base student of a costume id or None.

    derived_taken: ids whose derived names are already used (<id>.png portrait or template, the inventory key
    Item_Icon_SecretStone_<id>) — the caller collects them. approved_id: the id this candidate is approved with now
    (a different id needs a hold first, CM 17:30 ②). installed: the student is in the catalog already.
    """
    found, notices, hint = set(), [], None
    taken = set(rules['taken_ids'])
    segments = {row['segment']: row for row in rules['costumes']}
    if not ID_SHAPE.fullmatch(student_id) or not rules['id_min_length'] <= len(student_id) <= rules['id_max_length']:
        found.add('id_shape')
    if MACHINE.fullmatch(student_id):
        found.add('id_machine_form')
    if student_id in taken:
        found.add('id_taken')
    if norm(student_id) in set(rules['aliases']):
        found.add('id_alias')
    if norm(student_id) in set(rules['blocked']):
        found.add('id_blocked')
    if student_id in segments:
        found.add('id_costume_only')
    if student_id in set(rules['batch_ids']):
        found.add('id_batch_duplicate')
    if student_id in derived_taken:
        found.add('id_derived_taken')
    if approved_id is not None and student_id != approved_id:
        found.add('id_locked')
    name = clean(display_name) if isinstance(display_name, str) else ''
    if not name or len(name) > NAME_MAX or CONTROL.search(display_name or ''):
        found.add('name_shape')
    elif norm(name) in set(rules['taken_display_names']):
        found.add('name_taken')
    if installed:
        found.add('already_installed')
    base, _sep, segment = student_id.partition('_')
    if segment and base in taken and 'id_shape' not in found:
        hint = base
        notices.append('id_costume_hint')
        row = segments.get(segment)
        if row is None:
            notices.append('costume_new')
        elif split_name(name)[1] != row['variant']:
            notices.append('costume_mismatch')
    if any(part.isdigit() for part in student_id.split('_')) and 'id_shape' not in found:
        notices.append('digit_segment')
    return [code for code in PROBLEMS if code in found], notices, hint


# --- approval binding (records schema 2, section student_additions) --------------------------------------------------

def character_row_sha256(row):
    """SHA-256 of one CharacterExcel row as canonical JSON (sorted keys, no spaces, UTF-8, the digest() form).

    The approval binding of CM 2026-11-24 17:30 ②; XB's recipe tool (regen design X1) uses this same function.
    """
    return digest(row)


def subject_digest(to_version_id, character_id, row_sha):
    return digest({'to_version_id': to_version_id, 'character_id': character_id, 'character_row_sha256': row_sha})


def approved_entries(records):
    """{candidate_id: entry} of the approved rows of a records document — the read for XB's recipe tool (X1).

    It does not say whether an approval still matches the new version; approvals.get does (subject_valid).
    """
    return {key: dict(entry) for key, entry in sorted(records.get(SECTION, {}).items()) if entry['state'] == 'approved'}


class Refused(ReadError):
    """A Validation of approve or hold with its problem codes (contract error_write details.problems)."""

    def __init__(self, problems, message=REFUSED):
        super().__init__('Validation', message)
        self.problems = [code for code in PROBLEMS if code in set(problems)]


class Context:
    def __init__(self, root, catalog_path=None, environ=None, lock_path=None, store_root=None, clock=None,
                 monotonic=None, replace=None):
        self.root = Path(root)
        self.catalog_path = Path(catalog_path) if catalog_path is not None else self.root / CATALOG
        self.environ = os.environ if environ is None else environ
        self.detect = detect.Context(self.root, lock_path, store_root, self.environ, clock, monotonic)
        self.clock, self.replace = clock, replace or os.replace


def _catalog(path):
    """({id: record}, sha) of the student catalog, or (None, None)."""
    from core.canonical_metadata import CanonicalMetadataCatalog
    try:
        raw = path.read_bytes()
        catalog = CanonicalMetadataCatalog.from_payload(json.loads(raw.decode('utf-8')))
    except (OSError, UnicodeError, ValueError, TypeError, KeyError):
        return None, None
    return {sid: dict(record) for sid, record in catalog.students.items()}, sha256(raw).hexdigest()


def _aliases(root):
    """(every alias as given, file sha or None, readable)."""
    try:
        raw = (root / a.ALIAS_REF).read_bytes()
    except FileNotFoundError:
        return [], None, True
    except OSError:
        return [], None, False
    pin = sha256(raw).hexdigest()
    try:
        rows = json.loads(raw.decode('utf-8'))['by_student']
    except (UnicodeError, ValueError, TypeError, KeyError):
        return [], pin, False
    if not isinstance(rows, dict) or any(not isinstance(values, list) or any(not isinstance(v, str) for v in values)
                                         for values in rows.values()):
        return [], pin, False
    return [alias for values in rows.values() for alias in values], pin, True


def derived_taken(root):
    """Ids whose derived names are in use: an app portrait <id>.png or eleph image, or the inventory key
    Item_Icon_SecretStone_<id> (design 2.2 id_derived_taken — files without a catalog student included)."""
    from core import inventory_catalog
    found = set()
    for folder, prefix in ((PORTRAITS, ''), (ELEPHS, ELEPH)):
        try:
            with os.scandir(root / folder) as entries:
                for entry in entries:
                    if entry.is_file() and entry.name.endswith('.png') and entry.name.startswith(prefix):
                        found.add(entry.name[len(prefix):-len('.png')])
        except OSError:
            pass
    found.update(row['resource_key'][len(ELEPH):] for row in inventory_catalog.catalog_payload()
                 if row['resource_key'].startswith(ELEPH))
    return frozenset(found)


def _tables(reader):
    """({character id: CharacterExcel row}, {LocalizeEtcExcel key: Japanese name}) of one extract reader."""
    characters = detect._index(detect._rows(reader.json('CharacterExcel.json')))
    localize = detect._rows(reader.json(detect.LOCALIZE_TABLE)) if detect.LOCALIZE_TABLE in reader.files else None
    return characters, detect._names(localize)[0]


class World:
    """Everything one request reads, once: lock and store, catalog and refs, aliases, records, the new version."""

    def __init__(self, ctx):
        self.ctx, self.reason = ctx, None
        self._new = self._pinned = self._candidate_ids = self._derived = self._gap_ids = None
        self.location = store.records_location(ctx.environ)
        if self.location.reason is None:
            self.records, self.records_pin, self.records_state = store.load_records(self.location.path)
        else:
            self.records, self.records_pin, self.records_state = None, None, 'unavailable'
        self.entries = dict(self.records[SECTION]) if self.records_state in ('ok', 'missing') else {}
        self.aliases, self.aliases_pin, self.aliases_ok = _aliases(ctx.root)
        self.students, self.catalog_sha = _catalog(ctx.catalog_path)
        opened = ctx.detect.open_store()
        if opened is None:
            self.reason = 'lock_unavailable'
            return
        self.store, self.lock_sha = opened
        if not self.store.root.is_dir():
            self.reason = 'store_disconnected'
            return
        refs = detect._load_refs(ctx.root)
        if refs is None or self.students is None:
            self.reason = 'catalog_unavailable'
            return
        self.refs, self.refs_sha = refs
        self.installed_ids = {number for numbers in self.refs.values() for number in numbers}
        pin = self.store.lock['pins'][detect.SERVER]
        self.pinned = pin['version_id']
        try:
            listing = self.store.versions()['versions']
        except (detect.ClientDataStoreError, OSError):
            self.reason = 'source_verification_unavailable'
            return
        unpinned = [row for row in listing if row['server'] == detect.SERVER and not row['pinned']]
        loaded = [row['version_id'] for row in unpinned if detect.not_older(row['client_version'], pin['client_version'])
                  and detect._has_kind(self.store.root, row['version_id'], detect.EXCEL_KIND)]
        self.to = loaded[0] if len(loaded) == 1 else None
        self.to_reason = None if len(loaded) == 1 else 'candidate_versions_ambiguous' if loaded else 'no_new_version'

    def new_tables(self):
        if self._new is None:
            manifest, _sha = self.store._manifest(detect.SERVER, self.to)
            files = detect._manifest_hashes(manifest)
            self._new = _tables(detect.UnpinnedExtract(self.store.root, self.to, detect.EXCEL_KIND, files))
        return self._new

    def pinned_tables(self):
        if self._pinned is None:
            self._pinned = _tables(detect.LockedExtract(self.store, detect.EXCEL_KIND))
        return self._pinned

    def candidate_ids(self):
        """Character ids of the student rows of update.candidates.get for the new version (the same rule)."""
        if self._candidate_ids is None:
            params = {'to_version_id': self.to, 'kind_ids': ['student'], 'query': '', 'cursor': None, 'limit': 200,
                      'snapshot_id': None}
            ids, page = set(), detect.candidates(self.ctx.detect, params)
            while page['data'] is not None:
                ids.update(row['character_id'] for row in page['data']['candidates'])
                if page['data']['next_cursor'] is None:
                    break
                page = detect.candidates(self.ctx.detect, dict(params, cursor=page['data']['next_cursor'],
                                                               snapshot_id=page['snapshot_id']))
            if page['data'] is None:
                raise detect.ClientDataStoreError('store_malformed_data', 'candidates unavailable')
            self._candidate_ids = ids
        return self._candidate_ids

    def gap_ids(self):
        """Pinned-version students the catalog never took (R-39, user 11-25 16:24: the old JP students go in for 1.0).

        The same rule the candidates list uses (detect.old_students, CM 17:35 ① (가)): strict S1 ~ S3 on the pinned
        tables, minus every referenced character, minus rows without a Japanese name (R-39 ④ — 1.73.0's 10152). The S3
        parity fallback of new-version comparisons (Q6) does not apply: it would add hidden form rows (10144).
        """
        if self._gap_ids is None:
            reader = detect.LockedExtract(self.store, detect.EXCEL_KIND)
            characters, names = self.pinned_tables()
            skills = detect._rows(reader.json('CharacterSkillListExcel.json'))
            self._gap_ids = set(detect.old_students(characters, skills, self.refs, names))
        return self._gap_ids

    def derived(self):
        """Derived names in use by no catalog student (a catalog id is id_taken already; this guards orphan files)."""
        if self._derived is None:
            self._derived = derived_taken(self.ctx.root) - set(self.students or ())
        return self._derived

    def _pinned_row(self, cid):
        """(row or None, names) of the pinned version; (None, {}) when its tables cannot be verified."""
        try:
            characters, names = self.pinned_tables()
        except (detect.ClientDataStoreError, detect.IdentityError, OSError, KeyError):
            return None, {}
        return characters.get(cid), names

    def resolve(self, cid, entry):
        """{phase, version, row, names, row_sha, valid} of one character now; NotFound when it is nothing to name.

        installed: the refs have the character id (only with a record: a student installed some other way is no
        candidate). awaiting_install: the record is bound to the pinned version, measured there. candidate: the
        character is a student candidate of the one new version, or (without a record) a pinned-version student the
        catalog never took (gap_ids — then the approval binds the pinned version and waits for install at once). A
        record bound to anything else stays a candidate whose subject no longer matches (it counts as not approved and
        locks no id).
        """
        if cid in self.installed_ids:
            if entry is None:
                raise ReadError('NotFound', NOT_FOUND)
            row, names = self._pinned_row(cid)
            return {'phase': 'installed', 'version': entry['to_version_id'], 'row': row, 'names': names,
                    'row_sha': entry['character_row_sha256'], 'valid': True}
        if entry is not None and entry['to_version_id'] == self.pinned:
            row, names = self._pinned_row(cid)
            row_sha = character_row_sha256(row) if row is not None else None
            return {'phase': 'awaiting_install', 'version': self.pinned, 'row': row, 'names': names,
                    'row_sha': row_sha, 'valid': row_sha is not None and row_sha == entry['character_row_sha256']}
        try:
            # No new version loaded: an old student (R-39) is a candidate of the pinned version ("six first"). With a
            # new version loaded the candidates list carries the old students too, measured in the new tables, so
            # they take the branch below and bind the new version (the approval survives the lock move).
            if entry is None and self.to is None and cid in self.gap_ids():
                characters, names = self.pinned_tables()
                row = characters[cid]
                return {'phase': 'candidate', 'version': self.pinned, 'row': row, 'names': names,
                        'row_sha': character_row_sha256(row), 'valid': True}
            if self.to is not None and cid in self.candidate_ids():
                characters, names = self.new_tables()
                row = characters[cid]
                row_sha = character_row_sha256(row)
                valid = entry is None or (entry['to_version_id'], entry['character_row_sha256']) == (self.to, row_sha)
                return {'phase': 'candidate', 'version': self.to, 'row': row, 'names': names, 'row_sha': row_sha,
                        'valid': valid}
        except (detect.ClientDataStoreError, detect.IdentityError, OSError, KeyError):
            if entry is None:
                raise ReadError('Unavailable', NOT_MEASURABLE) from None
        if entry is None:
            raise ReadError('NotFound', NOT_FOUND)
        return {'phase': 'candidate', 'version': entry['to_version_id'], 'row': None, 'names': {}, 'row_sha': None,
                'valid': False}

    def records_reason(self):
        if self.location.reason is not None:
            return self.location.reason
        if self.records_state == 'invalid':
            return store.INVALID_FILE
        return None

    def batch_ids(self, candidate_id, version):
        """Ids other records keep until install. Every version counts: the old JP students (bound to the pinned version)
        and the new students of the next one go into the same regeneration, so one id may not appear in both.
        `version` stays in the signature (callers name the batch they write into)."""
        del version
        return [entry['student_id'] for key, entry in self.entries.items()
                if key != candidate_id and entry['student_id'] is not None
                and entry['character_id'] not in self.installed_ids]

    def form(self, candidate_id):
        """(page, details) of form.get for one candidate; details is None when the page is unavailable."""
        if self.reason is not None:
            return detect._page(None, [self.reason], None), None
        cid = int(CANDIDATE_ID.fullmatch(candidate_id)[1])
        entry = self.entries.get(candidate_id)
        resolved = self.resolve(cid, entry)
        if resolved['phase'] == 'installed' and entry['state'] != 'approved':
            entry = None  # installed while held: the hold no longer means anything (contract: installed is approved)
        rules = build_rules(self.students, aliases=self.aliases if self.aliases_ok else (),
                            batch_ids=self.batch_ids(candidate_id, resolved['version']),
                            blocked_verified=a.BLOCKED_STANDALONE_VERIFIED)
        records_reason = self.records_reason()
        installed = resolved['phase'] == 'installed'
        can_approve = (INSTALLED if installed else records_reason or (NOT_MEASURABLE if resolved['row_sha'] is None
                                                                       else NAMELESS if _nameless(resolved) else None))
        can_hold = (INSTALLED if installed else records_reason
                    or (None if entry is not None and entry['state'] == 'approved' else HOLD_AFTER_APPROVAL))
        data = {'candidate_id': candidate_id, 'character_id': cid, 'to_version_id': resolved['version'],
                'helper': _helper(cid, resolved), 'rules': rules,
                'approval': None if entry is None else _view(candidate_id, entry, resolved),
                'phase': resolved['phase'], 'can_approve': _capability(can_approve), 'can_hold': _capability(can_hold)}
        reasons = [] if a.BLOCKED_STANDALONE_VERIFIED else ['blocked_standalone_review_pending']
        if not self.aliases_ok:
            reasons.append('aliases_unavailable')
        if records_reason is not None:
            reasons.append('records_unavailable')
        # 'name': the Japanese name turns approve on or off (NAMELESS) and is the helper label, outside the row hash.
        snapshot = digest({'method': FORM, 'candidate_id': candidate_id, 'phase': resolved['phase'],
                           'version': resolved['version'], 'row': resolved['row_sha'], 'valid': resolved['valid'],
                           'name': _japanese_name(resolved),
                           'lock': self.lock_sha, 'refs': self.refs_sha, 'catalog': self.catalog_sha,
                           'aliases': self.aliases_pin, 'records': [self.records_state, self.records_pin],
                           'derived': digest(sorted(self.derived())), 'rules': digest(rules)})
        details = {'cid': cid, 'entry': entry, 'resolved': resolved, 'rules': rules, 'records_reason': records_reason}
        return detect._page(data, reasons, snapshot), details


def _capability(reason):
    return {'enabled': reason is None, 'disabled_reason': reason}


def _japanese_name(resolved):
    """The candidate's Japanese name in the version it binds (LocalizeEtcExcel through localize_etc_id), or None.
    detect._names keeps non-blank names only, so this is the name the helper label and the candidates list show."""
    row = resolved['row'] or {}
    key = row.get('localize_etc_id')
    return resolved['names'].get(key) if type(key) is int else None


def _nameless(resolved):
    """A measured row without a Japanese name: approve is off (CM 2026-11-28 15:00 ⑤)."""
    return resolved['row'] is not None and not _japanese_name(resolved)


def _helper(cid, resolved):
    """What lets a person recognise the student (CM 23:12 5): never an id suggestion."""
    from core import inventory_catalog
    row = resolved['row'] or {}
    dev = row.get('dev_name')
    dev_name = detect._text(dev.strip()) if isinstance(dev, str) and dev.strip() else None
    name = _japanese_name(resolved)
    school = row.get('school')
    school_raw = detect._text(school) if isinstance(school, str) and school.strip() else None
    return {'label': detect._text(name) if name else dev_name or f'#{cid}', 'dev_name': dev_name,
            'school_raw': school_raw, 'school_label': inventory_catalog._SCHOOL_NAMES_KR.get(school_raw),
            'portrait': None}


def _view(candidate_id, entry, resolved):
    return {'candidate_id': candidate_id, 'character_id': entry['character_id'], 'state': entry['state'],
            'student_id': entry['student_id'], 'display_name': entry['display_name'], 'group': entry['group'],
            'variant': entry['variant'], 'has_favorite_item': entry['has_favorite_item'], 'reason': entry['reason'],
            'recorded_at': entry['recorded_at'], 'subject_valid': resolved['valid'], 'phase': resolved['phase'],
            'kr_release': entry['kr_release']}


# --- handlers -----------------------------------------------------------------------------------------------------

def form_get(ctx, params):
    return World(ctx).form(params['candidate_id'])[0]


def approvals_get(ctx, params):
    world = World(ctx)
    if world.reason is not None:
        return detect._page(None, [world.reason], None)
    if world.records_reason() is not None:
        return detect._page(None, ['records_unavailable'], None)
    rows = []
    for candidate_id, entry in sorted(world.entries.items(), key=lambda pair: pair[1]['character_id']):
        resolved = world.resolve(entry['character_id'], entry)
        if resolved['phase'] == 'installed' and entry['state'] != 'approved':
            continue  # installed while held (see World.form)
        rows.append(_view(candidate_id, entry, resolved))
    counts = {'approved': sum(row['state'] == 'approved' and row['subject_valid'] for row in rows),
              'held': sum(row['state'] == 'held' and row['subject_valid'] for row in rows),
              'invalid': sum(not row['subject_valid'] for row in rows),
              'awaiting_install': sum(row['state'] == 'approved' and row['phase'] == 'awaiting_install' for row in rows),
              'installed': sum(row['phase'] == 'installed' for row in rows)}
    version = world.to if world.to is not None else (
        world.pinned if any(entry['to_version_id'] == world.pinned for entry in world.entries.values()) else None)
    reasons = [world.to_reason] if world.to is None else []
    snapshot = digest({'method': APPROVALS, 'lock': world.lock_sha, 'refs': world.refs_sha, 'to': world.to,
                       'records': [world.records_state, world.records_pin], 'rows': rows})
    return detect._page({'to_version_id': version, 'approvals': rows, 'counts': counts}, reasons, snapshot)


def _write(ctx, params, change):
    """Check the form snapshot, run change(world, details) -> (entry, notices) and replace the records file."""
    world = World(ctx)
    page, details = world.form(params['candidate_id'])
    if details is None:
        raise ReadError('Unavailable', NOT_MEASURABLE)
    if page['snapshot_id'] != params['expected_snapshot_id']:
        raise ReadError('StaleSnapshot', STALE)
    if details['records_reason'] is not None:
        raise ReadError('Unavailable', details['records_reason'])
    entry, notices = change(world, details)
    revision, recorded_at = world.records['revision'], None
    if entry != details['entry']:
        recorded_at = entry['recorded_at']
        updated = store.with_entries(world.records, SECTION, {params['candidate_id']: entry})
        target = store.checked_target(world.location.root, store.RECORDS_RELATIVE)
        with store.target_lock(target, world.location.root):
            if store.current_pin(target) != world.records_pin:
                raise ReadError('StaleSnapshot', store.STALE)
            store.write_bytes(target, store.serialize(updated), replace=ctx.replace)
        revision = updated['revision']
    else:  # the same approval again: nothing to write (the receipt names the stored revision)
        recorded_at = entry['recorded_at']
    after, after_details = World(ctx).form(params['candidate_id'])
    if after_details is None or after_details['entry'] is None or after['availability'] not in ('available', 'partial'):
        raise ReadError('Internal', REREAD_FAILED)
    return {'schema_version': 1, 'availability': after['availability'], 'snapshot_id': after['snapshot_id'],
            'previous_snapshot_id': params['expected_snapshot_id'], 'state_revision': None,
            'data': {'receipt': {'capability': CAPABILITY, 'storage': dict(store.RECORDS_STORAGE),
                                 'revision': max(1, revision), 'recorded_at': recorded_at},
                     'view': after['data']['approval'], 'notices': notices},
            'unavailable_reasons': list(after['unavailable_reasons'])}


def approve(ctx, params):
    recorded_at = store.now_text(ctx.clock)

    def change(world, details):
        entry, resolved = details['entry'], details['resolved']
        if resolved['row_sha'] is None and resolved['phase'] != 'installed':
            raise ReadError('NotFound', NOT_MEASURABLE)
        if resolved['phase'] != 'installed' and _nameless(resolved):
            raise ReadError('NotFound', NAMELESS)  # the form's can_approve says the same (no details: not Validation)
        approved_id = entry['student_id'] if entry and entry['state'] == 'approved' and resolved['valid'] else None
        problems, notices, _hint = check(details['rules'], params['student_id'], params['display_name'],
                                         derived_taken=world.derived(), approved_id=approved_id,
                                         installed=resolved['phase'] == 'installed')
        if problems:
            raise Refused(problems)
        variant = clean(params['variant']) if params['variant'] is not None else ''
        reason = clean(params['reason']) if params['reason'] is not None else ''
        new = {'state': 'approved', 'character_id': details['cid'], 'to_version_id': resolved['version'],
               'character_row_sha256': resolved['row_sha'], 'student_id': params['student_id'],
               'display_name': clean(params['display_name']), 'group': clean(params['group']),
               'variant': variant or None, 'has_favorite_item': params['has_favorite_item'],
               'kr_release': params['kr_release'], 'reason': reason or None,
               'subject_digest': subject_digest(resolved['version'], details['cid'], resolved['row_sha']),
               'recorded_at': recorded_at}
        if entry is not None and dict(entry, recorded_at=None) == dict(new, recorded_at=None):
            return entry, notices
        return new, notices

    return _write(ctx, params, change)


def hold(ctx, params):
    recorded_at = store.now_text(ctx.clock)

    def change(_world, details):
        entry = details['entry']
        if details['resolved']['phase'] == 'installed':
            raise Refused(['already_installed'])
        if entry is None or entry['state'] != 'approved':
            raise ReadError('NotFound', NOTHING_TO_HOLD)
        # The released approval keeps its id, names and binding (the id stays reserved in this batch).
        return dict(entry, state='held', has_favorite_item=None, reason=clean(params['reason']),
                    recorded_at=recorded_at), []

    return _write(ctx, params, change)


HANDLERS = {FORM: form_get, APPROVALS: approvals_get, APPROVE: approve, HOLD: hold}


def _short(value):
    return type(value) is str and SHORT_TEXT.fullmatch(value) is not None and bool(clean(value))


def _kr_release(value):
    if value is None or value == 'released':
        return True
    if type(value) is not str or not KR_DATE.fullmatch(value):
        return False
    try:
        date.fromisoformat(value)
    except ValueError:
        return False
    return True


def validate(method, params):
    """The request shape (contract draft 5). A string id or name that breaks the rules is id_shape or name_shape from
    check(), not a malformed request, so the person sees why."""
    require(type(params) is dict and set(params) == PARAMS[method])
    if method != APPROVALS:
        candidate_id = params['candidate_id']
        require(type(candidate_id) is str and len(candidate_id) <= 128 and CANDIDATE_ID.fullmatch(candidate_id))
    if method in WRITES:
        require(type(params['expected_snapshot_id']) is str and SHA.fullmatch(params['expected_snapshot_id']))
    if method == APPROVE:
        require(type(params['student_id']) is str and type(params['display_name']) is str)
        require(_short(params['group']))
        require(params['variant'] is None or type(params['variant']) is str and SHORT_TEXT.fullmatch(params['variant']))
        require(type(params['has_favorite_item']) is str and params['has_favorite_item'] in ('yes', 'no'))
        require(params['reason'] is None or type(params['reason']) is str and SHORT_TEXT.fullmatch(params['reason']))
        require(_kr_release(params['kr_release']))
    elif method == HOLD:
        require(_short(params['reason']))


def dispatch(request, *, root, catalog_path=None, environ=None, lock_path=None, store_root=None, clock=None,
             monotonic=None, replace=None):
    method = None
    try:
        require(type(request) is dict and set(request) == {'version', 'method', 'params'})
        require(type(request['version']) is int and request['version'] == 1)
        require(type(request['method']) is str and request['method'].startswith(PREFIX))
        method = request['method'][len(PREFIX):]
        if method not in METHODS:
            method = None
            raise ReadError('NotFound', '학생 추가 기능을 찾을 수 없습니다.')
        validate(method, request['params'])
        context = Context(root, catalog_path, environ, lock_path, store_root, clock, monotonic, replace)
        return {'version': 1, 'ok': True, 'result': HANDLERS[method](context, request['params'])}
    except Refused as error:
        return {'version': 1, 'ok': False, 'error': {'type': 'Validation', 'message': error.message,
                                                     'details': {'problems': error.problems}}}
    except ReadError as error:
        body = {'type': error.kind, 'message': error.message}
        if error.kind == 'Validation' and method in WRITES:
            # Contract draft 4 (CF A): no Validation of a write is without codes; a malformed request is request_shape.
            body = {'type': 'Validation', 'message': REQUEST_SHAPE, 'details': {'problems': ['request_shape']}}
        return {'version': 1, 'ok': False, 'error': body}
    except Exception:
        return {'version': 1, 'ok': False, 'error': {'type': 'Internal', 'message': NOT_PROCESSED}}
