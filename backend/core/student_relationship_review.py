"""Candidate-local relationship answers; never writes another student's current state."""
from collections.abc import Mapping

from core.student_stats_catalog import student_stat_record


def relationship_inputs(ranks, unowned_ids, *, student_id=None):
    if not isinstance(ranks, Mapping) or not isinstance(unowned_ids, (list, tuple, set, frozenset)):
        raise ValueError('relationship answers must be a rank object and an unowned ID array')
    parsed = {}
    for key, rank in ranks.items():
        if type(key) is int:
            number = key
        elif isinstance(key, str) and key.isascii() and key.isdecimal() and str(int(key)) == key:
            number = int(key)
        else:
            raise ValueError('relationship IDs must be canonical positive integers')
        if number < 1 or type(rank) is not int or not 1 <= rank <= 100:
            raise ValueError('relationship ranks must be integers from 1 to 100')
        if number in parsed:
            raise ValueError('duplicate relationship ID')
        parsed[number] = rank
    if any(type(number) is not int or number < 1 for number in unowned_ids):
        raise ValueError('unowned IDs must be positive integers')
    unowned = set(unowned_ids)
    if len(unowned) != len(unowned_ids) or unowned.intersection(parsed):
        raise ValueError('relationship answers must be distinct and disjoint')
    if student_id is not None and (parsed or unowned):
        try:
            allowed = set(student_stat_record(student_id).relationship.alternate_ids)
        except (KeyError, TypeError, ValueError) as exc:
            raise ValueError('relationship answers require student static data') from exc
        if (set(parsed) | unowned) - allowed:
            raise ValueError('relationship answers must belong to this student\'s alternate costumes')
    return parsed, unowned


def inputs_to_wire(ranks, unowned_ids):
    return {'ranks': {str(k): v for k, v in sorted(ranks.items())},
            'unowned_ids': sorted(unowned_ids)}
