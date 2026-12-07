"""Normalize scanner observations into the pure S6-F family pass.

Only static identifiers, scalar fields and bounded numeric confidence enter receipts.
The calculator is the existing validator with profile access disabled.
"""
from __future__ import annotations

from copy import deepcopy
from dataclasses import asdict
from hashlib import sha256
import json
import math
import re

from core import student_meta
from core.client_character_refs import load_refs
from core.planning_growth_rules import EQUIPMENT_SLOT_UNLOCK_LEVEL, EQUIPMENT_TIER_MAX_LEVEL, FAVORITE_ITEM_UNLOCK_BOND_RANK
from core.repository_dto import CONFIRMED_STUDENT_VALUE_FIELDS
from core.student_candidate_validation import StudentCandidateValidator, STAT_FIELDS
from core.student_reconciliation import DOMAIN, Equation, solve_family
from core.student_scan_answers import USER_ANSWER_SOURCES
from core.student_stats_catalog import student_stat_record


SCALARS = frozenset(CONFIRMED_STUDENT_VALUE_FIELDS) - {'form_combat_stats'}
LEVEL_LOCK_FIELDS = {f'equip{slot}': level for slot, level in EQUIPMENT_SLOT_UNLOCK_LEVEL.items()}
# R-75: on an owned student's basic info the orange dot of general equipment slot 1-3 is drawn only for an
# opened, empty slot (Lead R-76 (1); XB KR 11-30: 42/42 empty slots dotted, 0/566 equipped T1-T10 slots).
# Slot 4 is not here: the same dot also marks an equipped favorite that can still grow (3/51 equipped).
DOT_PROOF_SLOTS = {'equip1': 1, **LEVEL_LOCK_FIELDS}
# R-73 plan 2: the matcher's mark for a favorite read from its dot alone, before and after a stat proof.
FAVORITE_DOT_SOURCES = frozenset(('favorite_tier_not_checked', 'favorite_stat_proof'))
ENUMS = frozenset(('empty', 'locked', 'level_locked', 'no_weapon_system',
    'weapon_unlocked', 'weapon_unlocked_not_equipped', 'weapon_equipped', 'unknown',
    *(f'T{n}' for n in range(1, 11))))
STATUSES = frozenset(('ok', 'verified', 'inferred', 'uncertain', 'missing',
                     'invalid', 'conflict', 'skipped'))


def digest(value):
    return sha256(json.dumps(value, sort_keys=True, separators=(',', ':'),
                            allow_nan=False).encode()).hexdigest()


def scalar(value):
    return value if type(value) is int or isinstance(value, str) and value in ENUMS else None


def bounded(value, low, high):
    return value if type(value) in (int, float) and math.isfinite(value) and low <= value <= high else None


class NoProfile:
    def get_state(self, _):
        raise AssertionError('reconciliation must not read a user profile')


class StudentReconciliation:
    """Read-only static adapter; each analyze call owns all mutable analysis state."""

    def __init__(self, validator=None):
        self.validator = validator or StudentCandidateValidator(NoProfile())
        self.catalog = self.validator.catalog
        self.alias = {number: number for number in self.catalog.students}
        for ids in load_refs().values():
            present = sorted(set(ids) & self.catalog.students.keys())
            if present:
                self.alias.update({number: present[0] for number in present})
        self.graph = {self.alias[n]: set() for n in self.catalog.students}
        for number, record in self.catalog.students.items():
            key = self.alias[number]
            for other in record.relationship.alternate_ids:
                if other in self.alias:
                    self.graph[key].add(self.alias[other])
                    self.graph[self.alias[other]].add(key)
        # Pins include the actual formula artifact, not just its version number.
        from core.student_stats_catalog import DEFAULT_STUDENT_STAT_FORMULA_PATH
        def canonical(value):
            if isinstance(value, dict):
                return [[repr(key), canonical(item)] for key, item in sorted(value.items(), key=lambda kv: repr(kv[0]))]
            if isinstance(value, (list, tuple)):
                return [canonical(item) for item in value]
            return value
        self.pin = digest({'catalog': canonical(asdict(self.catalog)),
                           'formula': sha256(DEFAULT_STUDENT_STAT_FORMULA_PATH.read_bytes()).hexdigest(),
                           'aliases': self.alias})

    def normalize(self, candidates):
        rows = []
        for candidate in candidates:
            payload = candidate.get('payload', {})
            sid = payload.get('student_id')
            try:
                record = student_stat_record(sid, catalog=self.catalog)
            except (KeyError, ValueError, TypeError):
                rows.append(None)
                continue
            values = {key: scalar(value) for key, value in payload.get('values', {}).items()
                      if key in SCALARS and scalar(value) is not None}
            evidence = candidate.get('evidence', [])
            identity = [e for e in evidence if e.get('field') == 'student_id']
            identified = any(e.get('status') in {'ok', 'verified'} for e in identity)
            identified &= not any(e.get('status') in {'conflict', 'invalid', 'uncertain'} for e in identity)
            # The level gate is deterministic; a visually empty slot counts only as the R-75 dot of slot 1-3.
            level = values.get('level')
            level_reads = [e for e in evidence if e.get('field') == 'level'
                           and e.get('status') != 'shadow' and 'shadow' not in str(e.get('source', ''))]
            provenance = payload.get('provenance', {})
            level_trusted = (type(level) is int and level >= 1 and bool(level_reads)
                             and all(e.get('status') in {'ok', 'verified'} for e in level_reads)
                             and not (isinstance(provenance, dict)
                                      and provenance.get('level') == 'inferred_by_reconciliation'))
            observations, trusted = [], []
            for field in sorted(SCALARS & (values.keys() | {'bond_rank'})):
                primary = [e for e in evidence if e.get('field') == field
                           and e.get('status') != 'shadow' and 'shadow' not in str(e.get('source', ''))]
                good = bool(primary) and all(e.get('status') in {'ok', 'verified'} for e in primary)
                # R-88 (2): the user looked at the game and confirmed this field in review. That answer
                # outranks what the scan inferred (an orange dot cannot tell an empty favorite from T1).
                # R-88 (3): so does that answer carried to a later scan that shows the same slot picture.
                good |= any(e.get('source') in USER_ANSWER_SOURCES and e.get('status') == 'verified'
                            for e in primary)
                unlock = LEVEL_LOCK_FIELDS.get(field)
                if (unlock is not None and level_trusted and level < unlock
                        and values.get(field) == 'level_locked'):
                    good |= bool(primary) and all(e.get('source') == 'student_level_unlock_rule'
                                                 and e.get('status') == 'inferred' for e in primary)
                # R-75: the dot is direct evidence of an empty slot, but only where the trusted level opened it.
                opened = DOT_PROOF_SLOTS.get(field)
                if (opened is not None and level_trusted and level >= opened
                        and values.get(field) == 'empty'):
                    good |= bool(primary) and all(e.get('source') == 'equipment_empty_dot'
                                                 and e.get('status') == 'inferred' for e in primary)
                # A fresh, absent ability badge deterministically means zero, not an OCR guess.
                if field in {'stat_hp', 'stat_atk', 'stat_heal'} and values.get(field) == 0:
                    good |= bool(primary) and all(e.get('source') == 'potential_badge_absent'
                                                 and e.get('status') == 'inferred' for e in primary)
                provenance = payload.get('provenance')
                if isinstance(provenance, dict) and provenance.get(field) == 'inferred_by_reconciliation':
                    good = False
                if good and identified and values.get(field) is not None:
                    trusted.append(field)
                for e in primary or [{}]:
                    status = e.get('status', 'missing')
                    status = status if status in STATUSES else 'uncertain'
                    margin = bounded(e.get('margin'), -1, 1)
                    if margin is None:
                        match = re.search(r'(?:^|[ ;,])margin[=: ]+(-?\d+(?:\.\d+)?)', str(e.get('note', '')))
                        margin = bounded(float(match[1]), -1, 1) if match else None
                    observations.append({'student_id': sid, 'field': field,
                        'value': values.get(field), 'status': status,
                        'source_kind': 'user_confirmed' if e.get('source') in USER_ANSWER_SOURCES else 'direct_scan',
                        'confidence': bounded(e.get('confidence'), 0, 1), 'margin': margin})
            # Never retain raw notes, candidate IDs, account IDs, paths or screenshots.
            rows.append({'student_id': sid, 'values': values, 'identified': bool(identified),
                         'trusted': sorted(trusted), 'observations': observations})
        return rows

    @staticmethod
    def favorite_dot_flags(candidates):
        """R-73 plan 2: which candidates' favorite the matcher read from its dot alone.

        Kept beside the normalized rows, never in them: rows are stored in review contexts whose
        key set is closed (`student_reconciliation_review.context`).
        """
        return [any(isinstance(e, dict) and e.get('field') == 'equip4' and e.get('source') in FAVORITE_DOT_SOURCES
                    for e in candidate.get('evidence', [])) for candidate in candidates]

    def family(self, own):
        found, pending = set(), [own]
        while pending:
            key = pending.pop()
            if key not in found:
                found.add(key)
                pending.extend(self.graph[key] - found)
        return tuple(sorted(found))

    def required(self, row, record, *, full_scan=False):
        values = row['values']
        fields = {'level', 'student_star', *STAT_FIELDS.values()}
        for slot in range(1, 4):
            fields.add(f'equip{slot}')
            if values.get(f'equip{slot}') not in {'empty', 'locked', 'level_locked'}:
                fields.add(f'equip{slot}_level')
        bond = values.get('bond_rank')
        before_favorite_unlock = (
            full_scan and row['identified'] and 'bond_rank' in row['trusted']
            and type(bond) is int and 1 <= bond < FAVORITE_ITEM_UNLOCK_BOND_RANK[1]
            and values.get('equip4') in {None, 'locked', 'level_locked', 'empty'}
        )
        if self.favorite_released(row, record) and not before_favorite_unlock:
            fields.add('equip4')
        if values.get('student_star', 0) >= 5:
            fields.add('weapon_state')
            if values.get('weapon_state') == 'weapon_equipped':
                fields.update(('weapon_star', 'weapon_level'))
            if values.get('level', 0) >= 90:
                fields.update(('stat_hp', 'stat_atk', 'stat_heal'))
        return fields

    @staticmethod
    def favorite_released(row, record):
        """R-73 plan 1: the favorite exists where the scanned client shows it.

        The scanner reads slot 4 only when the student catalog's KR flag says so
        (`student_meta.favorite_item_enabled`). The stat catalog's region flags are kept by hand and
        are wrong for some students (Ayane), so here they only say whether stat data exists.
        """
        base, _form = student_meta.split_form_ref(row['student_id'])
        return any(record.favorite_gear_released) and student_meta.favorite_item_enabled(base)

    def analyze(self, candidates, *, unseen_unowned=False, known_unowned=()):
        return self.analyze_normalized(self.normalize(candidates), unseen_unowned=unseen_unowned,
                                       favorite_dot_only=self.favorite_dot_flags(candidates),
                                       known_unowned=known_unowned)

    def verifies_empty_slot(self, row, record, direct_context):
        """Verify an existing empty read only after every relevant bond is independently anchored."""
        missing = self.required(row, record, full_scan=True).difference(row['trusted'])
        if len(missing) != 1 or not row['identified'] or 'bond_rank' not in row['trusted']:
            return False
        field, = missing
        values = row['values']
        if field not in {'equip1', 'equip2', 'equip3', 'equip4'} or values.get(field) not in {'empty', 'locked'}:
            return False
        if values.get(field+'_level') is not None:
            return False
        observations = [o for o in row['observations'] if o['field'] == field]
        if not observations or any(o['status'] not in {'inferred','verified','ok'} for o in observations):
            return False
        if (direct_context.get(record.schaledb_id) != values['bond_rank']
                or any(number not in direct_context for number in record.relationship.alternate_ids)):
            return False
        # A proven-unowned outfit (R-68 row 2) is context 0, which the validator takes as unowned.
        ranks = {number:direct_context[number] for number in record.relationship.alternate_ids
                 if direct_context[number]}
        unowned = frozenset(number for number in record.relationship.alternate_ids
                            if direct_context[number] == 0)
        observed = {stat:values.get(key) for stat,key in STAT_FIELDS.items()}
        if not all(type(n) is int for n in observed.values()):
            return False

        def exact(changes):
            check = self.validator({'student_id':row['student_id'], 'values':{**values, **changes}}, None, ranks,
                                   unowned)
            details = check['details']
            expected = details.get('expected') or {}
            if (details.get('dependencies') or not all(type(expected.get(s)) is int for s in observed)):
                return None
            return expected == observed

        if exact({}) is not True:
            return False
        if field == 'equip4':
            if not record.favorite_gear or not self.favorite_released(row, record):
                return False
            return all(exact({field:f'T{tier}'}) is False for tier, rank in FAVORITE_ITEM_UNLOCK_BOND_RANK.items()
                       if values['bond_rank'] >= rank)
        slot = int(field[-1])
        if values['level'] < EQUIPMENT_SLOT_UNLOCK_LEVEL.get(slot, 1):
            return False
        category = record.equipment[slot-1]
        limits = {tier:gear.max_level for (group,tier),gear in self.catalog.equipment.items() if group == category}
        if limits != {t:cap for t,cap in EQUIPMENT_TIER_MAX_LEVEL.items() if t}:
            return False
        return all(exact({field:f'T{tier}', field+'_level':level}) is False
                   for tier,cap in limits.items() for level in range(1,cap+1))

    def favorite_dot_proof(self, row, record, direct_context):
        """R-73 plan 2: prove a favorite read from its orange dot alone is empty.

        The caller passes only such rows (`favorite_dot_flags`). Holds only when every other required
        field is trusted, every other outfit's bond is anchored, the four stats match exactly with the
        favorite empty, the bond opens at least one tier, and every opened tier would change the four
        stats. A favorite that raises none of the four (Asuna, Michiru ...) never passes, and the dot
        itself is never taken as proof (Lead R-76 (1)).
        """
        values = row['values']
        bond = values.get('bond_rank')
        if (not row['identified'] or 'bond_rank' not in row['trusted']
                or type(bond) is not int or values.get('equip4') != 'empty'
                or not record.favorite_gear or not self.favorite_released(row, record)):
            return False
        if self.required(row, record, full_scan=True).difference(row['trusted']) != {'equip4'}:
            return False
        tiers = [tier for tier, rank in FAVORITE_ITEM_UNLOCK_BOND_RANK.items() if bond >= rank]
        if not tiers:
            return False
        alternates = record.relationship.alternate_ids
        if alternates and (direct_context.get(record.schaledb_id) != bond
                           or any(number not in direct_context for number in alternates)):
            return False
        ranks = {number: direct_context[number] for number in alternates if direct_context[number]}
        unowned = frozenset(number for number in alternates if direct_context[number] == 0)
        observed = {stat: values.get(key) for stat, key in STAT_FIELDS.items()}
        if not all(type(n) is int for n in observed.values()):
            return False

        def exact(changes):
            check = self.validator({'student_id': row['student_id'], 'values': {**values, **changes}}, None, ranks,
                                   unowned)
            details = check['details']
            expected = details.get('expected') or {}
            if details.get('dependencies') or not all(type(expected.get(s)) is int for s in observed):
                return None
            return expected == observed

        return exact({}) is True and all(exact({'equip4': f'T{tier}'}) is False for tier in tiers)

    def analyze_normalized(self, rows, *, unseen_unowned=False, favorite_dot_only=(), known_unowned=()):
        """rows are private, generated normalized data (not client supplied wire).

        unseen_unowned is R-68 row 2: the caller proved that the scan covered a list showing
        every owned student, so a family member with no visit is not owned (rank 0). It is
        kept only as context version 3, which a restart restores (R-74); a refresh after an
        edit analyzes without it (more review, not less).
        favorite_dot_only holds `favorite_dot_flags` of the same candidates (R-73 plan 2); a
        refresh or restore passes none, so no favorite is proven there.
        known_unowned holds outfit IDs the user called unowned in an earlier review (R-88 (3)). Like
        row 2, each counts as rank 0 only where this scan did not visit it. The context does not keep
        them, so a restart or a refresh asks again (more review, not less).
        """
        dot_only = {index for index, flag in enumerate(favorite_dot_only) if flag}
        known = {self.alias[number] for number in known_unowned if number in self.alias}
        rows = deepcopy(rows)
        groups, refs = {}, {}
        # Stable refs are independent of traversal order; duplicates remain multi-observations.
        for index, row in enumerate(rows):
            if row is None:
                continue
            row.pop('ref', None)
            record = student_stat_record(row['student_id'], catalog=self.catalog)
            family = self.family(self.alias[record.schaledb_id])
            groups.setdefault(family, []).append(index)
            key = digest(row)
            count = refs.get(key, 0)
            refs[key] = count + 1
            row['ref'] = f'observation:{key[:24]}:{count}'
        results = [{'reconciliation': {'version': 1, 'status': 'not_applicable',
                    'proposals': [], 'reviews': []}, 'ranks': {}, 'unowned': [], 'context': None,
                    'favorite_proof': False}
                   for _ in rows]
        for family, indices in groups.items():
            if len(family) < 2:
                # No other outfit: only the R-73 plan 2 favorite proof applies.
                for index in indices:
                    if index in dot_only:
                        record = student_stat_record(rows[index]['student_id'], catalog=self.catalog)
                        results[index]['favorite_proof'] = self.favorite_dot_proof(rows[index], record, {})
                continue
            direct = {key: set() for key in family}
            observed_owned = set()
            equations, public_obs = [], []
            for index in indices:
                row = rows[index]
                record = student_stat_record(row['student_id'], catalog=self.catalog)
                own = self.alias[record.schaledb_id]
                if row['identified']:
                    observed_owned.add(own)
                variables = tuple(sorted({own, *(self.alias[n] for n in record.relationship.alternate_ids)}))
                rank = row['values'].get('bond_rank')
                if 'bond_rank' in row['trusted'] and type(rank) is int and 1 <= rank <= 100:
                    direct[own].add(rank)
                public_obs.extend({**o, 'observation_ref': row['ref']} for o in row['observations'])
                def calculate(assignment, row=row, record=record, own=own):
                    if assignment.get(own, 0) == 0:
                        return None
                    payload = {'student_id': row['student_id'],
                               'values': {**row['values'], 'bond_rank': assignment.get(own)}}
                    ranks, unowned = {}, set()
                    for number in record.relationship.alternate_ids:
                        rank = assignment.get(self.alias[number])
                        if rank == 0:
                            unowned.add(number)
                        elif rank is not None:
                            ranks[number] = rank
                    evidence = self.validator(payload, None, ranks, frozenset(unowned))
                    detail = evidence['details']
                    expected = detail.get('expected')
                    if detail.get('dependencies') or not expected or any(type(expected.get(s)) is not int for s in STAT_FIELDS):
                        return None
                    return tuple(expected[s] for s in STAT_FIELDS)
                equations.append(Equation(row['ref'], row['student_id'], own, variables,
                    tuple(row['values'].get(f) for f in STAT_FIELDS.values()), calculate,
                    row['identified'] and self.required(row, record, full_scan=True).issubset(row['trusted'])))
            if unseen_unowned or known:
                visited = {self.alias[student_stat_record(rows[i]['student_id'], catalog=self.catalog).schaledb_id]
                           for i in indices}
                for key in family:
                    if key not in visited and not direct[key] and (unseen_unowned or key in known):
                        direct[key].add(0)
            decisions = solve_family(family, direct, equations, observed_owned=observed_owned)
            # Only non-conflicting DIRECT observations resolve normal validator dependencies.
            direct_context = {number: decisions[self.alias[number]].value for number in self.catalog.students
                              if self.alias[number] in decisions and decisions[self.alias[number]].direct
                              and decisions[self.alias[number]].reason is None}
            context_rows = sorted((rows[i] for i in indices), key=lambda row: row['ref'])
            context_hash = digest({'pin': self.pin, 'rows': context_rows})
            public_obs.sort(key=lambda o: (o['observation_ref'], o['field'], digest(o)))
            for index in indices:
                row = rows[index]
                record = student_stat_record(row['student_id'], catalog=self.catalog)
                own = self.alias[record.schaledb_id]
                proposals, reviews = [], []
                for number in (record.schaledb_id, *record.relationship.alternate_ids):
                    key = self.alias[number]
                    decision = decisions[key]
                    field = 'bond_rank' if number == record.schaledb_id else f'relationship_ranks.{number}'
                    before = row['values'].get('bond_rank') if field == 'bond_rank' else None
                    receipt = {'method': 'direct_cross_scan' if decision.direct and decision.reason is None
                               else 'exact_inverse' if decision.reason is None else 'constraint_review',
                        'family_ids': list(family), 'target_id': number, 'context_sha256': context_hash,
                        'domain': list(DOMAIN), 'solution_values': list(decision.solutions or ()),
                        'solution_count': None if decision.solutions is None else len(decision.solutions),
                        'invalid_values': list(decision.invalid), 'tolerance': 0,
                        'observations': deepcopy(public_obs), 'equations': deepcopy(list(decision.equations))}
                    if decision.reason:
                        reviews.append({'field': field, 'reason': decision.reason,
                            'candidate_values': sorted(set(decision.direct) | set(decision.solutions or ())),
                            'receipt': receipt})
                    elif decision.value != before and (not decision.direct or field == 'bond_rank'):
                        proposals.append({'field': field, 'from': before, 'to': decision.value,
                                          'grade': 'B', 'receipt': receipt})
                eligible = next(eq.eligible for eq in equations if eq.ref == row['ref'])
                favorite_proof = index in dot_only and self.favorite_dot_proof(row, record, direct_context)
                if (not eligible and not reviews and not favorite_proof
                        and not self.verifies_empty_slot(row, record, direct_context)):
                    # The current row cannot substantiate its own validation.
                    # A field cannot be both actionable and under review.
                    proposals = [p for p in proposals if p['field'] != 'bond_rank']
                    target = record.schaledb_id
                    receipt = {'method': 'constraint_review', 'family_ids': list(family),
                        'target_id': target, 'context_sha256': context_hash, 'domain': list(DOMAIN),
                        'solution_values': [], 'solution_count': None, 'invalid_values': [], 'tolerance': 0,
                        'observations': deepcopy(public_obs), 'equations': []}
                    reviews.append({'field': 'bond_rank', 'reason': 'incomplete_inputs',
                                    'candidate_values': [], 'receipt': receipt})
                results[index] = {'reconciliation': {'version': 1,
                    'status': 'review_required' if reviews else 'proposed' if proposals else 'verified',
                    'proposals': proposals, 'reviews': reviews},
                    'ranks': {n: direct_context[n] for n in record.relationship.alternate_ids
                              if direct_context.get(n)},
                    'unowned': sorted(n for n in record.relationship.alternate_ids
                                      if direct_context.get(n) == 0),
                    # R-74 context v3 (same keys as v1): the scan proved its roster, so a restart keeps row 2.
                    'context': {'version': 3 if unseen_unowned else 1, 'pin': self.pin,
                                              'rows': deepcopy(context_rows), 'own_ref': row['ref']},
                    'favorite_proof': favorite_proof}
        return results
