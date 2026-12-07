"""Candidate-only reconciliation boundaries. Client receipts are never trusted."""
from copy import deepcopy
import re

from core.student_reconciliation_adapter import SCALARS, ENUMS, STATUSES, bounded
from core.student_stats_catalog import load_student_stat_catalog, student_stat_record

MARKER = 'inferred_by_reconciliation'
SOURCE = 'student_reconciliation_v1'
ZERO_BONUS_NOTE = ('All four observed stats match with either an unowned alternate or its first bond rank. '
                   'Alternate ownership and rank remain unknown.')
REASONS = {'missing_direct', 'low_confidence', 'multiple_unknowns', 'ambiguous',
    'saturated_interval', 'direct_conflict', 'equation_conflict', 'no_exact_solution',
    'incomplete_inputs', 'incomplete_outputs', 'structural_ambiguity'}


def require(condition):
    if not condition:
        raise ValueError('invalid reconciliation data')


def keys(value, names):
    require(type(value) is dict and set(value) == set(names.split()))


def rank(value, nullable=False):
    require(value is None and nullable or type(value) is int and 0 <= value <= 100)


def ranks(value):
    require(type(value) is list and len(value) <= 101)
    for item in value:
        rank(item)
    require(value == sorted(set(value)))


def field(value):
    require(type(value) is str and re.fullmatch(r'bond_rank|relationship_ranks\.[1-9][0-9]*', value))
    if value != 'bond_rank':
        require(int(value.split('.')[1]) in load_student_stat_catalog().students)


def sid(value, *, allow_catalog_path=False):
    require(type(value) is str and len(value) <= 128 and re.fullmatch(r'[a-z0-9_]+(?:#[1-9][0-9]*)?', value))
    if allow_catalog_path and any(r.path == value for r in load_student_stat_catalog().students.values()):
        return
    student_stat_record(value)


def reference(value):
    require(type(value) is str and re.fullmatch(r'observation:[0-9a-f]{24}:\d{1,4}', value))


def receipt(value):
    keys(value, 'method family_ids target_id context_sha256 domain solution_values solution_count invalid_values tolerance observations equations')
    require(value['method'] in {'direct_cross_scan', 'exact_inverse', 'constraint_review'})
    family = value['family_ids']
    require(type(family) is list and 1 <= len(family) <= 1000)
    require(all(type(n) is int and n in load_student_stat_catalog().students for n in family))
    require(family == sorted(set(family)))
    require(type(value['target_id']) is int and value['target_id'] in load_student_stat_catalog().students)
    require(type(value['context_sha256']) is str and re.fullmatch('[0-9a-f]{64}', value['context_sha256']))
    require(value['domain'] == list(range(101)) and all(type(n) is int for n in value['domain']))
    ranks(value['solution_values']); ranks(value['invalid_values'])
    count = value['solution_count']
    require(count is None and not value['solution_values'] or type(count) is int and count == len(value['solution_values']))
    require(not set(value['solution_values']) & set(value['invalid_values']))
    require(type(value['tolerance']) is int and value['tolerance'] == 0)
    require(type(value['observations']) is list and len(value['observations']) <= 1000)
    for row in value['observations']:
        keys(row, 'observation_ref student_id field value status source_kind confidence margin')
        reference(row['observation_ref']); sid(row['student_id'], allow_catalog_path=True)
        require(row['field'] in SCALARS and row['status'] in STATUSES)
        require(row['value'] is None or type(row['value']) is int or type(row['value']) is str and row['value'] in ENUMS)
        require(row['source_kind'] in {'direct_scan', 'user_confirmed'})
        require(row['confidence'] is None or bounded(row['confidence'], 0, 1) is not None)
        require(row['margin'] is None or bounded(row['margin'], -1, 1) is not None)
    require(type(value['equations']) is list and len(value['equations']) <= 1000)
    for row in value['equations']:
        keys(row, 'observation_ref student_id target_value expected observed matches')
        reference(row['observation_ref']); sid(row['student_id']); rank(row['target_value'], True)
        for name in ('expected', 'observed'):
            keys(row[name], 'MaxHP AttackPower DefensePower HealPower')
            require(all(v is None or type(v) is int and v >= 0 for v in row[name].values()))
        exact = all(type(v) is int for v in row['expected'].values()) and row['expected'] == row['observed']
        require(type(row['matches']) is bool and row['matches'] == exact)
    return deepcopy(value)


def reconciliation(value):
    keys(value, 'version status proposals reviews')
    require(type(value['version']) is int and value['version'] == 1)
    require(value['status'] in {'not_applicable', 'verified', 'proposed', 'review_required'})
    for name in ('proposals', 'reviews'):
        require(type(value[name]) is list and len(value[name]) <= 100)
        fields = set()
        for row in value[name]:
            keys(row, 'field from to grade receipt' if name == 'proposals' else 'field reason candidate_values receipt')
            field(row['field']); receipt(row['receipt'])
            require(row['field'] not in fields)
            fields.add(row['field'])
            if name == 'proposals':
                rank(row['from'], True); rank(row['to'])
                require(row['grade'] == 'B' and (row['field'] != 'bond_rank' or row['to'] > 0))
                if row['receipt']['method'] == 'exact_inverse':
                    require(row['receipt']['solution_values'] == [row['to']])
            else:
                require(row['reason'] in REASONS); ranks(row['candidate_values'])
    require(not {p['field'] for p in value['proposals']} & {r['field'] for r in value['reviews']})
    status = value['status']
    require(status == 'review_required' if value['reviews'] else
            status == 'proposed' if value['proposals'] else status in {'verified', 'not_applicable'})
    return deepcopy(value)


def zero_bonus_validation(rec, private, validation, catalog, alias=None):
    """Verify the observed student's four outputs without assigning an unknown outfit.

    R-68 row 3: only when every possible rank of the outfit gives a zero bonus, in a full
    scan (family context) or a single-student scan. R-68 row 1: an outfit this scan read
    is checked with its read rank elsewhere and is never solved for here.
    """
    from core.student_candidate_validation import STAT_FIELDS
    from core.student_stats import relationship_stat_values

    family = bool(private) and private.get('version') in (1, 3)
    single = bool(private) and private.get('version') == 2 and private.get('kind') == 'single_missing'
    if (not (family or single) or rec['status'] != 'review_required'
            or len(rec['reviews']) != 1 or rec['proposals'] or validation.get('status') != 'dependency_missing'):
        return None
    review = rec['reviews'][0]
    proof = review['receipt']
    number = proof['target_id']
    key = (alias or {}).get(number, number)
    for row in private.get('rows', ()):
        try:
            seen = student_stat_record(row['student_id'], catalog=catalog).schaledb_id
        except (KeyError, ValueError, TypeError):
            return None
        if seen == number or (alias or {}).get(seen, seen) == key:
            return None
    if (review['field'] != f'relationship_ranks.{number}' or review['reason'] != 'ambiguous'
            or review['candidate_values'] != [0, 1] or proof['method'] != 'constraint_review'
            or proof['solution_values'] != [0, 1] or proof['solution_count'] != 2
            or proof['invalid_values'] or proof['tolerance'] != 0):
        return None
    details = validation['details']
    expected = details.get('expected')
    if (details.get('dependencies') != [{'kind': 'alternate_relationship', 'key': str(number)}]
            or not isinstance(expected, dict) or expected.keys() != STAT_FIELDS.keys()
            or any(type(value) is not int for value in expected.values()) or expected != details.get('observed')):
        return None
    alternate = next((row for row in details['relationship_contributions']
                      if row['schaledb_id'] == number and row['kind'] == 'alternate'), None)
    if (alternate is None or alternate['ownership'] != 'unknown' or alternate['rank'] is not None
            or number not in catalog.students or any(relationship_stat_values(catalog.students[number], 1).values())):
        return None
    if not any(row['observation_ref'] == private['own_ref'] and row['matches'] and row['target_value'] == 0
               and row['expected'] == expected and row['observed'] == expected for row in proof['equations']):
        return None
    checked = deepcopy(validation)
    checked.update(status='verified', confidence=1.0, note=ZERO_BONUS_NOTE)
    checked['details'].update(validation_status='verified', dependencies=[], suggestion=None,
                              delta={key: 0 for key in expected})
    return checked


def confirmed_payload(payload):
    """Remove only candidate extensions; confirmed DTO remains strict."""
    result = deepcopy(payload)
    if isinstance(result, dict):
        result.pop('reconciliation', None)
        if isinstance(result.get('provenance'), dict) and isinstance(result.get('values'), dict):
            result['provenance'] = {k: v for k, v in result['provenance'].items() if k in result['values']}
    return result


def target_value(payload, name, ranks, unowned):
    if name == 'bond_rank':
        return payload.get('values', {}).get(name)
    number = int(name.split('.')[1])
    return 0 if number in unowned else ranks.get(number)


def changed_relationship_fields(before_ranks, before_unowned, ranks, unowned):
    before = {**before_ranks, **{n: 0 for n in before_unowned}}
    after = {**ranks, **{n: 0 for n in unowned}}
    return {f'relationship_ranks.{n}' for n in before.keys() | after.keys()
            if before.get(n) != after.get(n)}


def apply_request(current, incoming, evidence, ranks, unowned, approve,
                  previous_ranks=None, previous_unowned=()):
    """Return sanitized input and server-owned applied evidence, without mutation."""
    result = deepcopy(incoming)
    result.pop('reconciliation', None)  # Accept and discard even arbitrary forged client data.
    provenance = result.get('provenance')
    if not isinstance(provenance, dict):
        provenance = {}
    requested = {k for k, v in provenance.items() if v == MARKER}
    result['provenance'] = {k: v for k, v in provenance.items()
                            if k in result.get('values', {}) and v != MARKER}
    same = result.get('student_id') == current.get('student_id')
    changed_answers = changed_relationship_fields(previous_ranks or {}, previous_unowned, ranks, unowned)
    if same and result.get('values') == current.get('values'):
        for review in current.get('reconciliation', {}).get('reviews', ()):
            name = review['field']
            if name in requested and review['reason'] == 'missing_direct':
                require([target_value(result, name, ranks, unowned)] != review['candidate_values'])
    retained, applied = [], []
    for row in evidence:
        if row.get('source') != SOURCE:
            continue
        detail = row.get('details', {})
        proof = detail.get('receipt', {})
        if proof.get('method') == 'exact_inverse' and len(proof.get('equations', ())) == 1:
            continue
        name = detail.get('field')
        if (same and not changed_answers and result.get('values') == current.get('values') and name in requested
                and target_value(result, name, ranks, unowned) == detail.get('to')):
            copied = deepcopy(row)
            copied['status'] = 'verified' if approve else 'inferred'
            copied['details'].update(stage='approved' if approve else 'applied', grade='A' if approve else 'B')
            retained.append(copied)
            result['provenance'][name] = MARKER
    for proposal in current.get('reconciliation', {}).get('proposals', []) if same else ():
        name = proposal['field']
        if changed_answers - {name}:
            continue
        if name not in requested or target_value(result, name, ranks, unowned) != proposal['to']:
            continue
        allowed = {'bond_rank'} if name == 'bond_rank' else set()
        before_values, after_values = current.get('values', {}), result.get('values', {})
        if any(before_values.get(k) != after_values.get(k) for k in before_values.keys() | after_values.keys() if k not in allowed):
            continue
        # Applying and approving must remain two distinct explicit actions.
        require(not approve or any(r['details']['field'] == name for r in retained))
        if any(r['details']['field'] == name for r in retained):
            continue
        detail = {'version': 1, 'stage': 'applied', 'field': name, 'from': proposal['from'],
                  'to': proposal['to'], 'grade': 'B', 'receipt': deepcopy(proposal['receipt'])}
        applied.append({'field': 'student_reconciliation', 'source': SOURCE,
                        'status': 'inferred', 'confidence': None,
                        'note': 'user applied reconciliation proposal', 'details': detail})
        result['provenance'][name] = MARKER
    return result, retained + applied


def applied_details(value):
    keys(value, 'version stage field from to grade receipt')
    require(type(value['version']) is int and value['version'] == 1)
    require((value['stage'], value['grade']) in {('applied', 'B'), ('approved', 'A')})
    field(value['field']); rank(value['from'], True); rank(value['to']); receipt(value['receipt'])
    return deepcopy(value)


def context(value):
    single = value.get('version') == 2 if type(value) is dict else False
    keys(value, 'version pin rows own_ref kind target_id known_ranks' if single else 'version pin rows own_ref')
    # Version 3 is a family context whose scan proved its student roster (R-74); same keys as version 1.
    require(type(value['version']) is int and value['version'] in (1, 2, 3))
    if single:
        require(value['kind'] == 'single_missing')
        require(type(value['target_id']) is int)
        require(type(value['rows']) is list and len(value['rows']) == 1)
        record = student_stat_record(value['rows'][0]['student_id'])
        require(value['target_id'] in record.relationship.alternate_ids)
        known = value['known_ranks']
        require(type(known) is dict and set(known) == {
            str(n) for n in record.relationship.alternate_ids if n != value['target_id']})
        for number in known:
            rank(known[number])
    require(type(value['pin']) is str and re.fullmatch('[0-9a-f]{64}', value['pin']))
    reference(value['own_ref'])
    require(type(value['rows']) is list and 1 <= len(value['rows']) <= 1000)
    refs = set()
    for row in value['rows']:
        keys(row, 'student_id values identified trusted observations ref')
        sid(row['student_id']); reference(row['ref'])
        require(row['ref'] not in refs)
        refs.add(row['ref'])
        require(type(row['values']) is dict and set(row['values']).issubset(SCALARS))
        require(all(type(v) is int or type(v) is str and v in ENUMS for v in row['values'].values()))
        require(type(row['identified']) is bool)
        require(type(row['trusted']) is list and all(type(f) is str and f in SCALARS for f in row['trusted']))
        require(type(row['observations']) is list and len(row['observations']) <= 1000)
        number = student_stat_record(row['student_id']).schaledb_id
        test = {'method': 'constraint_review', 'family_ids': [number], 'target_id': number,
            'context_sha256': value['pin'], 'domain': list(range(101)), 'solution_values': [],
            'solution_count': None, 'invalid_values': [], 'tolerance': 0, 'equations': [],
            'observations': [{**o, 'observation_ref': row['ref']} for o in row['observations']]}
        receipt(test)
    require(value['own_ref'] in refs)
    return deepcopy(value)
