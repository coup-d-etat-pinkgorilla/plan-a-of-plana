"""Durable unconfirmed scan results, separate from confirmed student current."""
from __future__ import annotations

from copy import deepcopy
import json

from core.repository_dto import ConfirmedStudent, canonical_json
from core.student_relationship_review import relationship_inputs, inputs_to_wire


def candidate_payload(value):
    from core.student_reconciliation_review import reconciliation
    extension = value.get('reconciliation') if isinstance(value, dict) else None
    value = deepcopy(value)
    if isinstance(value, dict):
        value.pop('reconciliation', None)
    if isinstance(value, dict) and value == {
        'version': 1, 'student_id': None, 'values': {}, 'provenance': {},
    } and type(value['version']) is int:
        return deepcopy(value)
    result = ConfirmedStudent.from_dict(value).to_dict()
    if extension is not None:
        result['reconciliation'] = reconciliation(extension)
    return result


def pending_from_wire(value):
    if (not isinstance(value, dict) or set(value) != {'version', 'candidates'}
            or type(value['version']) is not int or value['version'] != 1
            or not isinstance(value['candidates'], list) or len(value['candidates']) > 1000):
        raise ValueError('invalid pending student review collection')
    rows, ids = [], set()
    for row in value['candidates']:
        required = {'candidate_id', 'revision', 'payload', 'evidence', 'audit'}
        if not isinstance(row, dict) or not required.issubset(row) or not set(row).issubset(required | {'relationship_inputs', 'reconciliation_context'}):
            raise ValueError('invalid pending student candidate')
        key = row['candidate_id']
        if not isinstance(key, str) or not 1 <= len(key) <= 128 or key in ids:
            raise ValueError('invalid pending student candidate ID')
        if type(row['revision']) is not int or row['revision'] < 1:
            raise ValueError('invalid pending student candidate revision')
        if not isinstance(row['evidence'], list) or not isinstance(row['audit'], list):
            raise ValueError('invalid pending student candidate evidence')
        if any(not isinstance(e, dict) for e in row['evidence'] + row['audit']):
            raise ValueError('invalid pending student evidence entry')
        ids.add(key)
        normalized = {**deepcopy(row), 'payload': candidate_payload(row['payload'])}
        if 'reconciliation_context' in row:
            from core.student_reconciliation_review import context
            normalized['reconciliation_context'] = context(row['reconciliation_context'])
        if 'relationship_inputs' in row:
            answers = row['relationship_inputs']
            if not isinstance(answers, dict) or set(answers) != {'ranks', 'unowned_ids'} or not isinstance(answers['unowned_ids'], list):
                raise ValueError('invalid pending relationship inputs')
            ranks, unowned = relationship_inputs(answers['ranks'], answers['unowned_ids'],
                                                student_id=normalized['payload']['student_id'])
            if normalized['payload']['student_id'] is None and (ranks or unowned):
                raise ValueError('unidentified student cannot have relationship inputs')
            normalized['relationship_inputs'] = inputs_to_wire(ranks, unowned)
        rows.append(normalized)
    result = {'version': 1, 'candidates': rows}
    if len(json.dumps(result, ensure_ascii=False, allow_nan=False).encode('utf-8')) > 16 * 1024 * 1024:
        raise ValueError('pending student review is too large')
    return result


def applies_nothing(row, confirmed):
    """Q-P15 (MMC 12-10, CM 10:50): applying this pending row would leave the confirmed record as it is.

    Applying lays the row's values over the saved record (AW-64), so that is the case when every value the row carries
    is already the student's confirmed value. An unidentified row, or a row of a student not confirmed yet, applies
    something.
    """
    student_id = row['payload'].get('student_id')
    saved = confirmed.get(student_id) if student_id is not None else None
    if saved is None:
        return False
    current = saved.get('values') or {}
    return all(key in current and current[key] == value for key, value in row['payload']['values'].items())


def open_rows(rows, students):
    """Q-P15: the saved rows a restored review reopens - the last row of each student (rows keep no time, so the order
    of saving decides), unless it would apply nothing. Builds before 1.0.1 saved more; reading them writes nothing."""
    confirmed = {row['student_id']: row for row in students}
    last = {row['payload']['student_id']: row['candidate_id'] for row in rows}
    return [row for row in rows if row['payload']['student_id'] is None
            or (last[row['payload']['student_id']] == row['candidate_id'] and not applies_nothing(row, confirmed))]


def prune(profile, applied_student_ids=()):
    """Q-P15: after an applied scan, drop the saved rows of the students it applied (older readings), the rows that
    now apply nothing and unidentified rows (A5: only builds before 1.0.0 saved them; they carry no values)."""
    if 'student_scan_review' not in profile:
        return
    pending = pending_from_wire(profile['student_scan_review'])
    confirmed = {row['student_id']: row for row in profile.get('students', [])}
    applied = set(applied_student_ids)
    pending['candidates'] = [row for row in pending['candidates'] if row['payload']['student_id'] is not None
                             and row['payload']['student_id'] not in applied and not applies_nothing(row, confirmed)]
    if pending['candidates']:
        profile['student_scan_review'] = pending
    else:
        profile.pop('student_scan_review', None)


def save_pending(repository, profile_id, candidate, expected_revision, idempotency_key):
    from core.repository_store import RepositoryError
    try:
        row = pending_from_wire({'version': 1, 'candidates': [candidate]})['candidates'][0]
    except (TypeError, ValueError) as exc:
        raise RepositoryError('invalid_payload', 'invalid pending student review') from exc
    def mutate(_catalog, profile):
        pending = pending_from_wire(profile.get('student_scan_review', {'version': 1, 'candidates': []}))
        old = next((r for r in pending['candidates'] if r['candidate_id'] == row['candidate_id']), None)
        if old is not None and old['revision'] > row['revision']:
            raise RepositoryError('candidate_revision_conflict', 'a newer pending student review is already saved')
        # Q-P15 (MMC 12-10, CM 10:50 and 12:00 A5): one row per student. This newer reading replaces the saved rows of
        # its student (a row per scan piled up); saved rows that would apply nothing and unidentified rows an earlier
        # build saved go. The row itself is kept as sent.
        student_id = row['payload']['student_id']
        confirmed = {r['student_id']: r for r in profile.get('students', [])}
        pending['candidates'] = [r for r in pending['candidates'] if r['candidate_id'] != row['candidate_id']
                                 and r['payload']['student_id'] is not None
                                 and r['payload']['student_id'] != student_id
                                 and not applies_nothing(r, confirmed)] + [row]
        try:
            profile['student_scan_review'] = pending_from_wire(pending)
        except ValueError as exc:
            raise RepositoryError('review_queue_full',
                '검토 대기 저장 공간이 가득 찼습니다. 기존 대기 항목을 검토한 뒤 다시 저장해 주세요.') from exc
    return repository._catalog_mutation(profile_id, expected_revision, idempotency_key,
                                        'student-scan-review:' + canonical_json(row), mutate)


def remove_applied(profile, candidate_id):
    if 'student_scan_review' not in profile:
        return
    pending = pending_from_wire(profile['student_scan_review'])
    pending['candidates'] = [r for r in pending['candidates'] if r['candidate_id'] != candidate_id]
    if pending['candidates']:
        profile['student_scan_review'] = pending
    else:
        profile.pop('student_scan_review', None)
