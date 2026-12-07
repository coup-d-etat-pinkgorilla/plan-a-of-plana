"""Pure family constraint pass. Never edits a scan or accepts a correction."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Callable, Mapping


DOMAIN = tuple(range(101))
STATS = ('MaxHP', 'AttackPower', 'DefensePower', 'HealPower')


@dataclass(frozen=True)
class Equation:
    ref: str
    student_id: str
    own: int
    variables: tuple[int, ...]
    observed: tuple[int | None, ...]
    # The adapter supplies a closed, read-only calculation over this observation.
    calculate: Callable[[Mapping[int, int]], tuple[int, ...] | None]
    eligible: bool = True


@dataclass(frozen=True)
class Decision:
    value: int | None
    reason: str | None
    direct: tuple[int, ...]
    solutions: tuple[int, ...] | None
    invalid: tuple[int, ...]
    equations: tuple[dict, ...]


def comparison(eq, assignment, target):
    expected = eq.calculate(assignment)
    observed = dict(zip(STATS, eq.observed))
    return {
        'observation_ref': eq.ref, 'student_id': eq.student_id,
        'target_value': assignment.get(target),
        'expected': dict(zip(STATS, expected or (None,) * 4)),
        'observed': observed,
        'matches': (expected is not None and len(expected) == 4
                    and all(type(v) is int for v in eq.observed)
                    and tuple(expected) == eq.observed),
    }


def solve_family(variables, direct, equations, *, observed_owned=()):
    """Solve only one unknown at a time, from independent anchored equations.

    Direct observations are sets, never votes. Conflicting variables are barriers.
    Inferred assignments are used only inside this pure analysis, never as approved
    validator context. Proofs retain the independent equations used to derive them.
    """
    variables = tuple(sorted(set(variables)))
    equations = tuple(sorted(equations, key=lambda e: e.ref))
    direct = {key: tuple(sorted(set(direct.get(key, ())))) for key in variables}
    known = {key: values[0] for key, values in direct.items() if len(values) == 1}
    decisions = {
        key: Decision(None, 'direct_conflict', values, None, (), ())
        for key, values in direct.items() if len(values) > 1
    }
    # Validate fixed direct assignments before allowing any of them to anchor inference.
    bad = {}
    for eq in equations:
        if not eq.eligible or not set(eq.variables).issubset(known):
            continue
        check = comparison(eq, known, eq.own)
        if not check['matches']:
            for key in eq.variables:
                bad.setdefault(key, []).append(comparison(eq, known, key))
    for key, checks in bad.items():
        decisions[key] = Decision(None, 'equation_conflict', direct[key], None, (), tuple(checks))
        known.pop(key, None)

    unresolved = set(variables) - set(known) - set(decisions)
    # Each round depends only on the previous round. No circular same-round proof.
    proofs = {}
    while unresolved:
        additions = {}
        for target in sorted(unresolved):
            eligible = [eq for eq in equations if eq.eligible and target in eq.variables
                        and (set(eq.variables) - {target}).issubset(known)]
            if not eligible:
                continue
            solutions, invalid, examples = [], [], {}
            # Repeated visits can observe the same equation. Count independent
            # constraints by their predictions across the complete rank domain.
            signatures = [[eq.observed] for eq in eligible]
            for value in DOMAIN:
                # Zero means unowned. A positively identified visit is evidence
                # of ownership even when its bond badge or stats were unreadable.
                if value == 0 and target in observed_owned:
                    invalid.append(value)
                    continue
                assignment = {**known, target: value}
                rows = [comparison(eq, assignment, target) for eq in eligible]
                for signature, row in zip(signatures, rows):
                    signature.append(tuple(row['expected'][stat] for stat in STATS))
                if any(any(v is None for v in row['expected'].values()) for row in rows):
                    invalid.append(value)
                if all(row['matches'] for row in rows):
                    solutions.append(value)
                    examples[value] = rows
            chosen = solutions[0] if solutions else (direct[target][0] if direct[target] else 1)
            rows = examples.get(chosen) or [comparison(eq, {**known, target: chosen}, target) for eq in eligible]
            for anchor in sorted(set().union(*(set(eq.variables) for eq in eligible)) - {target}):
                rows.extend(proofs.get(anchor, ()))
            # Preserve duplicate observations; remove only identical proof rows.
            unique_rows = []
            for row in rows:
                if row not in unique_rows:
                    unique_rows.append(row)
            reason = (None if len(solutions) == 1 else 'no_exact_solution' if not solutions
                      else 'saturated_interval' if solutions == list(range(50, 101)) else 'ambiguous')
            if reason is None and not direct[target] and len({tuple(s) for s in signatures}) == 1:
                reason = 'missing_direct'
            decisions[target] = Decision(solutions[0] if reason is None else None, reason,
                direct[target], tuple(solutions), tuple(invalid), tuple(unique_rows))
            if reason is None:
                additions[target] = solutions[0]
                proofs[target] = tuple(unique_rows)
        if not additions:
            break
        known.update(additions)
        unresolved.difference_update(additions)
    for key in variables:
        if key in decisions:
            continue
        if key in known:
            rows = [comparison(eq, known, key) for eq in equations
                    if eq.eligible and key in eq.variables and set(eq.variables).issubset(known)]
            decisions[key] = Decision(known[key], None, direct[key], None, (), tuple(rows))
        else:
            relevant = [eq for eq in equations if key in eq.variables]
            reason = ('multiple_unknowns' if any(eq.eligible for eq in relevant)
                      else 'incomplete_outputs' if any(None in eq.observed for eq in relevant)
                      else 'incomplete_inputs' if relevant else 'missing_direct')
            decisions[key] = Decision(None, reason, direct[key], None, (), ())
    return decisions
