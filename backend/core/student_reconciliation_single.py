"""Single missing alternate rank: pure exhaustive inverse, never changes a candidate."""
from copy import deepcopy

from core.student_reconciliation import DOMAIN, Decision, Equation, comparison
from core.student_candidate_validation import STAT_FIELDS
from core.student_stats_catalog import student_stat_record


def structural_rank_classes(record):
    """Equal four-stat contributions, mechanically derived from the pinned catalog."""
    from core.student_stats import relationship_stat_values
    groups = {}
    for rank in DOMAIN:
        contribution = relationship_stat_values(record, rank) if rank else {}
        vector = tuple(contribution.get(stat, 0) for stat in STAT_FIELDS)
        groups.setdefault(vector, []).append(rank)
    return [{'vector': dict(zip(STAT_FIELDS, vector)), 'ranks': ranks}
            for vector, ranks in groups.items() if len(ranks) > 1]


def anchors_match(context, ranks, unowned, evidence):
    """An edited persisted answer cannot keep a receipt for an older anchor."""
    values = {str(n): rank for n, rank in ranks.items() if n != context['target_id']}
    values.update({str(n): 0 for n in unowned if n != context['target_id']})
    target = context['target_id']
    applied = [e.get('details', {}).get('to') for e in evidence
               if e.get('source') == 'student_reconciliation_v1'
               and e.get('details', {}).get('field') == f'relationship_ranks.{target}']
    actual = 0 if target in unowned else ranks.get(target)
    return (values == context['known_ranks']
            and (applied == [actual] if actual is not None else not applied))


def solve_missing(equation, target):
    """Evaluate all 101 values; even one undefined calculation blocks inference."""
    if not equation.eligible:
        reason = ('incomplete_outputs' if any(type(v) is not int for v in equation.observed)
                  else 'low_confidence')
        return Decision(None, reason, (), None, (), ())
    checks = [comparison(equation, {target: rank}, target) for rank in DOMAIN]
    invalid = tuple(rank for rank, row in zip(DOMAIN, checks)
                    if any(type(v) is not int for v in row['expected'].values()))
    solutions = tuple(rank for rank, row in zip(DOMAIN, checks)
                      if rank not in invalid and row['matches'])
    reason = ('incomplete_inputs' if invalid else
              'no_exact_solution' if not solutions else
              None if len(solutions) == 1 else
              'saturated_interval' if solutions == tuple(range(50, 101)) else 'ambiguous')
    selected = solutions[0] if solutions else 0
    return Decision(solutions[0] if reason is None else None, reason, (), solutions,
                    invalid, (checks[selected],))


def analyze_single(engine, candidate, validation):
    """Use only the validator's already collected, sanitized alternate inputs."""
    detail = validation.get('details', {})
    missing = detail.get('dependencies', [])
    if (validation.get('status') != 'dependency_missing' or len(missing) != 1
            or missing[0].get('kind') != 'alternate_relationship'):
        return None
    row = engine.normalize([candidate])[0]
    if row is None:
        return None
    record = student_stat_record(row['student_id'], catalog=engine.catalog)
    try:
        target = int(missing[0]['key'])
    except (ValueError, TypeError, KeyError):
        return None
    if target not in record.relationship.alternate_ids:
        return None
    known = {}
    for entry in detail.get('relationship_contributions', []):
        number = entry.get('schaledb_id')
        if number == target or number not in record.relationship.alternate_ids:
            continue
        if entry.get('ownership') == 'unowned':
            known[str(number)] = 0
        elif entry.get('ownership') == 'owned' and type(entry.get('rank')) is int:
            if 1 <= entry['rank'] <= 100:
                known[str(number)] = entry['rank']
    context = {'version': 2, 'kind': 'single_missing', 'pin': engine.pin,
               'target_id': target, 'known_ranks': known, 'rows': [row]}
    return analyze_context(engine, context)


def analyze_context(engine, context):
    """Rebuild proof from private baseline; an applied inferred answer is not an anchor."""
    from core.student_reconciliation_adapter import digest
    context = deepcopy(context)
    row, = context['rows']
    row.pop('ref', None)
    row['ref'] = f'observation:{digest(row)[:24]}:0'
    context['own_ref'] = row['ref']
    target = context['target_id']
    record = student_stat_record(row['student_id'], catalog=engine.catalog)
    known = {int(n): rank for n, rank in context['known_ranks'].items()}
    ranks = {n: rank for n, rank in known.items() if rank}
    unowned = {n for n, rank in known.items() if rank == 0}

    def calculate(assignment):
        rank = assignment[target]
        inputs = {**ranks, **({target: rank} if rank else {})}
        absent = frozenset(unowned | ({target} if rank == 0 else set()))
        evidence = engine.validator({'student_id': row['student_id'], 'values': row['values']},
                                    None, inputs, absent)
        details = evidence['details']
        expected = details.get('expected')
        if (details.get('dependencies') or not expected
                or any(type(expected.get(s)) is not int for s in STAT_FIELDS)):
            return None
        return tuple(expected[s] for s in STAT_FIELDS)

    eligible = (target in record.relationship.alternate_ids
                and set(known) == set(record.relationship.alternate_ids) - {target}
                and row['identified']
                and (engine.required(row, record) | {'bond_rank'}).issubset(row['trusted']))
    equation = Equation(row['ref'], row['student_id'], record.schaledb_id, (target,),
        tuple(row['values'].get(f) for f in STAT_FIELDS.values()), calculate, eligible)
    decision = solve_missing(equation, target)
    observations = [{**obs, 'observation_ref': row['ref']} for obs in row['observations']]
    for number in sorted({*known, target}):
        observations.append({'observation_ref': row['ref'],
            'student_id': engine.validator.student_ids.get(number, engine.catalog.students[number].path),
            'field': 'bond_rank',
            'value': known.get(number), 'status': 'verified' if number in known else 'missing',
            'source_kind': 'user_confirmed', 'confidence': None, 'margin': None})
    receipt = {'method': 'constraint_review',
        'family_ids': list(engine.family(engine.alias[record.schaledb_id])),
        'target_id': target, 'context_sha256': digest(context), 'domain': list(DOMAIN),
        'solution_values': list(decision.solutions or ()),
        'solution_count': None if decision.solutions is None else len(decision.solutions),
        'invalid_values': list(decision.invalid), 'tolerance': 0,
        'observations': observations, 'equations': list(decision.equations)}
    field = f'relationship_ranks.{target}'
    review = {'field': field, 'reason': decision.reason or 'missing_direct',
              'candidate_values': list(decision.solutions or ()), 'receipt': receipt}
    return {'reconciliation': {'version': 1,
            'status': 'review_required', 'proposals': [], 'reviews': [review]},
            'ranks': ranks, 'unowned': sorted(unowned), 'context': context}
