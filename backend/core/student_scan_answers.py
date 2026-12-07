"""R-88 (3): answers the user gave in student scan review, kept so the next scan does not ask again.

Two kinds come from an applied (committed) review:

- favorites: the favorite (slot 4) the user picked where the scanner saw only its orange dot. The answer
  is kept with a small grey fingerprint of the slot's tier area at that time. The next scan takes it only
  when its own dot-only read shows the same picture; crafting, upgrading or anything else that redraws the
  slot gives another picture, and the question comes back.
- unowned: other outfits the user said they do not own. The next scan counts them as rank 0 only for an
  outfit it did not visit and that the profile does not hold.

The record is the optional profile key `student_scan_answers`, written in the same transaction as the
application that carries it (`ScanCommitHistoryContext.review_answers`). It is never on the wire; a carried
answer shows on the next candidate as one `user_carryover` evidence row.
"""
from __future__ import annotations

from copy import deepcopy
import re

VERSION = 1
FAVORITE_REASON = 'favorite_tier_not_checked'
CARRYOVER_SOURCE = 'user_carryover'
USER_ANSWER_SOURCES = frozenset(('user_review', CARRYOVER_SOURCE))
FINGERPRINT_SIDE = 16
FINGERPRINT = re.compile('[0-9a-f]{%d}' % (FINGERPRINT_SIDE * FINGERPRINT_SIDE * 2))
# Mean absolute grey difference (0-255 per pixel) up to which a slot counts as unchanged. Two captures of
# one state differ by resampling noise; a tier label appearing or changing moves the mean far past it.
# Chosen without live captures: XB's gate-21 check (same slot twice, then after a change) confirms it.
SAME_SLOT_MEAN_DIFFERENCE = 10
MAX_ROWS = 2000
TIMESTAMP = re.compile(r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z')
EMPTY = {'version': VERSION, 'favorites': [], 'unowned': []}


def favorite_values() -> tuple[str, ...]:
    """Slot 4 values a review accepts (R-88 (1)); the scanner's reads are a subset."""
    from core.planning_growth_rules import FAVORITE_ITEM_UNLOCK_BOND_RANK
    return ('empty', 'locked', 'level_locked', 'love_locked',
            *(f'T{tier}' for tier in sorted(FAVORITE_ITEM_UNLOCK_BOND_RANK)))


def slot_fingerprint(image) -> str | None:
    """16 x 16 grey box average of the favorite tier area, as 512 hex digits (None without a picture)."""
    if image is None or 0 in getattr(image, 'size', (0, 0)):
        return None
    from PIL import Image
    grey = image.convert('L')
    try:
        small = grey.resize((FINGERPRINT_SIDE, FINGERPRINT_SIDE), Image.Resampling.BOX)
    finally:
        grey.close()
    try:
        return small.tobytes().hex()
    finally:
        small.close()


def is_fingerprint(value) -> bool:
    return isinstance(value, str) and FINGERPRINT.fullmatch(value) is not None


def same_slot(first, second) -> bool:
    if not (is_fingerprint(first) and is_fingerprint(second)):
        return False
    left, right = bytes.fromhex(first), bytes.fromhex(second)
    return sum(abs(a - b) for a, b in zip(left, right)) <= SAME_SLOT_MEAN_DIFFERENCE * len(left)


def _student_id(value) -> bool:
    return isinstance(value, str) and 1 <= len(value) <= 1024


def _ids(value) -> list[int]:
    if (not isinstance(value, list) or len(value) > 64
            or any(type(number) is not int or not 1 <= number <= 10 ** 9 for number in value)
            or value != sorted(set(value))):
        raise ValueError('outfit IDs must be a sorted array of distinct positive integers')
    return list(value)


def answers_from_wire(value) -> dict:
    """The stored record, strictly: unknown keys, duplicates or bad values are corrupt data."""
    if (not isinstance(value, dict) or set(value) != {'version', 'favorites', 'unowned'}
            or type(value['version']) is not int or value['version'] != VERSION
            or not isinstance(value['favorites'], list) or not isinstance(value['unowned'], list)
            or len(value['favorites']) > MAX_ROWS or len(value['unowned']) > MAX_ROWS):
        raise ValueError('invalid student scan answers')
    students, outfits = set(), set()
    for row in value['favorites']:
        if (not isinstance(row, dict)
                or set(row) != {'student_id', 'value', 'reason', 'slot_fingerprint', 'answered_at'}
                or not _student_id(row['student_id']) or row['student_id'] in students
                or row['value'] not in favorite_values() or row['reason'] != FAVORITE_REASON
                or not is_fingerprint(row['slot_fingerprint'])
                or not isinstance(row['answered_at'], str) or not TIMESTAMP.fullmatch(row['answered_at'])):
            raise ValueError('invalid favorite answer')
        students.add(row['student_id'])
    for row in value['unowned']:
        if (not isinstance(row, dict) or set(row) != {'schaledb_id', 'student_id', 'answered_at'}
                or type(row['schaledb_id']) is not int or not 1 <= row['schaledb_id'] <= 10 ** 9
                or row['schaledb_id'] in outfits or not _student_id(row['student_id'])
                or not isinstance(row['answered_at'], str) or not TIMESTAMP.fullmatch(row['answered_at'])):
            raise ValueError('invalid unowned outfit answer')
        outfits.add(row['schaledb_id'])
    return deepcopy(value)


def commit_answers_from_wire(value, student_id) -> dict:
    """The answers one student application records (internal scan commit context, never public)."""
    keys = {'student_id', 'unowned_ids', 'owned_ids'}
    if not isinstance(value, dict) or not keys <= set(value) <= keys | {'favorite'}:
        raise ValueError('review answers must have student_id, unowned_ids, owned_ids and an optional favorite')
    if value['student_id'] != student_id:
        raise ValueError('review answers belong to another student')
    unowned, owned = _ids(value['unowned_ids']), _ids(value['owned_ids'])
    if set(unowned) & set(owned):
        raise ValueError('an outfit cannot be both owned and unowned')
    result = {'student_id': student_id, 'unowned_ids': unowned, 'owned_ids': owned}
    if 'favorite' in value:
        favorite = value['favorite']
        if (not isinstance(favorite, dict) or set(favorite) != {'value', 'slot_fingerprint'}
                or favorite['value'] not in favorite_values() or not is_fingerprint(favorite['slot_fingerprint'])):
            raise ValueError('favorite answer must have a review value and a slot fingerprint')
        result['favorite'] = dict(favorite)
    elif not unowned and not owned:
        raise ValueError('review answers must record something')
    return result


def commit_answers(student_id, payload, evidence, relationship_answers) -> dict | None:
    """What applying this candidate records, or None.

    The favorite counts only where the user confirmed slot 4 on a dot-only read (its `user_review` row
    still holds the slot fingerprint the matcher took). Outfits count only as the user answered them in
    this session; ranks and unowned outfits that reconciliation inferred are not answers.
    """
    values = payload.get('values') if isinstance(payload, dict) else None
    value = values.get('equip4') if isinstance(values, dict) else None
    favorite = None
    for row in evidence or ():
        details = row.get('details') if isinstance(row, dict) else None
        if (isinstance(details, dict) and row.get('field') == 'equip4' and row.get('source') == 'user_review'
                and row.get('status') == 'verified' and is_fingerprint(details.get('slot_fingerprint'))
                and value in favorite_values()):
            favorite = {'value': value, 'slot_fingerprint': details['slot_fingerprint']}
    unowned = sorted(number for number, rank in relationship_answers.items() if rank == 0)
    owned = sorted(number for number, rank in relationship_answers.items() if rank)
    if favorite is None and not unowned and not owned:
        return None
    result = {'student_id': student_id, 'unowned_ids': unowned, 'owned_ids': owned}
    if favorite is not None:
        result['favorite'] = favorite
    return result


def record(profile, answers, answered_at) -> None:
    """Fold one application's answers into the profile record (inside the repository transaction)."""
    stored = answers_from_wire(profile.get('student_scan_answers', EMPTY))
    student = answers['student_id']
    favorites = stored['favorites']
    if 'favorite' in answers:
        favorites = [row for row in favorites if row['student_id'] != student]
        favorites.append({'student_id': student, 'value': answers['favorite']['value'],
                          'reason': FAVORITE_REASON, 'slot_fingerprint': answers['favorite']['slot_fingerprint'],
                          'answered_at': answered_at})
    changed = set(answers['unowned_ids']) | set(answers['owned_ids'])
    unowned = [row for row in stored['unowned'] if row['schaledb_id'] not in changed]
    unowned += [{'schaledb_id': number, 'student_id': student, 'answered_at': answered_at}
                for number in answers['unowned_ids']]
    # Bounded by the catalog in practice; past the bound the oldest answers go first.
    favorites = sorted(favorites, key=lambda row: row['answered_at'])[-MAX_ROWS:]
    unowned = sorted(unowned, key=lambda row: row['answered_at'])[-MAX_ROWS:]
    result = answers_from_wire({'version': VERSION,
                                'favorites': sorted(favorites, key=lambda row: row['student_id']),
                                'unowned': sorted(unowned, key=lambda row: row['schaledb_id'])})
    if result['favorites'] or result['unowned']:
        profile['student_scan_answers'] = result
    else:
        profile.pop('student_scan_answers', None)


def carry_favorite(raw, answers) -> bool:
    """Before reconciliation: a dot-only favorite whose slot looks as it did takes the user's answer.

    The `favorite_tier_not_checked` row becomes one `verified` `user_carryover` row, which reconciliation
    trusts like the user's own confirmation (R-88 (2)). Returns whether the answer was carried.
    """
    if not isinstance(raw, dict) or not answers:
        return False
    payload, evidence = raw.get('payload'), raw.get('evidence')
    values = payload.get('values') if isinstance(payload, dict) else None
    if not isinstance(values, dict) or not isinstance(evidence, list):
        return False
    stored = next((row for row in answers['favorites'] if row['student_id'] == payload.get('student_id')), None)
    marks = [index for index, row in enumerate(evidence) if isinstance(row, dict) and row.get('field') == 'equip4'
             and row.get('source') == FAVORITE_REASON and row.get('status') == 'uncertain']
    if stored is None or len(marks) != 1:
        return False
    details = evidence[marks[0]].get('details')
    fingerprint = details.get('slot_fingerprint') if isinstance(details, dict) else None
    if not same_slot(fingerprint, stored['slot_fingerprint']):
        return False
    values['equip4'] = stored['value']
    if isinstance(payload.get('provenance'), dict):
        payload['provenance']['equip4'] = CARRYOVER_SOURCE
    evidence[marks[0]] = {
        'field': 'equip4', 'status': 'verified', 'source': CARRYOVER_SOURCE, 'confidence': 1.0,
        'note': 'favorite the user picked in an earlier review; the slot looks the same',
        'details': {'answered_at': stored['answered_at'], 'value': stored['value'], 'slot_fingerprint': fingerprint},
    }
    return True


def unowned_ids(answers) -> tuple[int, ...]:
    return tuple(row['schaledb_id'] for row in (answers or EMPTY)['unowned'])
