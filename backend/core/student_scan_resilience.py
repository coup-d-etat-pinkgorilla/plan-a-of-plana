"""Keep identity failures local to a review candidate, without inventing a student ID.

The mixin works with the committed matcher and the local C6 split alike.
Navigation/capture/input errors retain their existing fail-stop behavior.
"""
from dataclasses import dataclass
from core import student_meta
from core.scanner_session import ScannerError


def unidentified_candidate(error):
    return {'payload': {'version': 1, 'student_id': None, 'values': {}, 'provenance': {}},
            'evidence': [{'field': 'student_id', 'status': 'uncertain',
                          'source': 'student_identity_unconfirmed', 'confidence': 0.0,
                          'note': 'Identity unresolved; select a student before applying.',
                          'details': {'error_code': error.code,
                                      'catalog_membership': 'unknown'}}],
            'review_required': True}


@dataclass(frozen=True)
class RevisitedStudent:
    """An identified navigation observation with no candidate or field reads."""
    base_id: str
    student_ref: str


class StudentScanResilience:
    def __call__(self,target,cancel,progress):
        if target.get('student_scan_mode','single')!='full':
            return super().__call__(target,cancel,progress)
        from core.scanner_diagnostics import StudentVisitProgress
        collected=StudentVisitProgress(progress)
        return collected.finish(super().__call__(target,cancel,collected))

    def _revisit(self, walker, student_id, previous_student_id, progress, results):
        # A repeated non-start identity may be a transient read or a revisited
        # card. It does not prove that the whole student ring was traversed.
        first = next((row.get('payload', {}).get('student_id') for row in results
                      if isinstance(row.get('payload', {}).get('student_id'), str)), None)
        first_base = student_meta.split_form_ref(first)[0] if first else None
        if (walker.direction == 'right' and student_id != previous_student_id
                and student_id != first_base):
            progress(len(results), None, 'scanner.student.full.navigation_revisit')
            if not walker.step():
                return 'break'
            return 'break' if walker.cancel.wait(.45) else 'moved'
        return super()._revisit(walker, student_id, previous_student_id, progress, results)

    def _scan_with_forms(self, target, cancel, progress):
        try:
            return super()._scan_with_forms(target, cancel, progress)
        except ScannerError as error:
            if error.code != 'identity_unconfirmed' or cancel.is_set():
                raise
            # A failed form restoration is a navigation safety error, not a fresh
            # unidentified Basic Info screen. Preserve its existing fail-stop handoff.
            if hasattr(error, 'completed_candidates'):
                raise
            return [unidentified_candidate(error)]

    def _scan_full_student(self, target, cancel, progress, results, seen):
        # The inherited full walker needs an internal visit key for a null identity.
        # It never enters payload/current and never counts as a recognized student.
        if len(results) >= 8 and all(row.get('payload', {}).get('student_id') is None for row in results[-8:]):
            progress(len(results), None, 'scanner.student.full.identity_review_limit')
            return None
        begin=getattr(progress,'begin',None)
        if callable(begin):begin()
        def visit(key,rows,observed_ref=None):
            record=getattr(progress,'record',None)
            if callable(record):
                if observed_ref is None:
                    record(key,rows)
                else:
                    record(key,rows,observed_ref=observed_ref)
            return key,rows
        class CollectedProgress:
            supports_feedback = getattr(progress, 'supports_feedback', False)
            def __call__(_self, current, total, message, *feedback):
                progress(len(results), None, message, *feedback)
        if callable(getattr(target, 'replace', None)):
            context = target.replace(first_student=not seen, seen_students=tuple(seen))
        else:
            context = {**target, '_first_student': not seen, '_seen_students': tuple(seen)}
        try:
            scanned = self._scan_with_forms(context, cancel, CollectedProgress())
        except ScannerError as error:
            completed=getattr(error,'completed_candidates',[])
            if completed:
                results.extend(completed)
                base=student_meta.split_form_ref(completed[0].get('payload',{}).get('student_id'))[0]
                visit(base or f'__unidentified_visit_{len(results)}',completed)
            raise
        if isinstance(scanned, RevisitedStudent):
            return visit(scanned.base_id, [], observed_ref=scanned.student_ref)
        if not scanned:
            return None if cancel.is_set() else visit(f'__unidentified_visit_{len(results)}',
                [unidentified_candidate(ScannerError('identity_unconfirmed', 'no candidate'))])
        student_id = scanned[0].get('payload', {}).get('student_id')
        if student_id is None:
            return visit(f'__unidentified_visit_{len(results)}', scanned)
        if not isinstance(student_id, str):
            self._close_answer_specimens(scanned)
            raise ScannerError('matcher_failed', 'student candidate identity is invalid')
        if any(e.get('field') == 'student_id' and e.get('status') != 'ok'
               for row in scanned if row.get('payload', {}).get('student_id') is not None
               for e in row.get('evidence', [])):
            self._close_answer_specimens(scanned)
            return visit(f'__unidentified_visit_{len(results)}', [unidentified_candidate(
                ScannerError('identity_unconfirmed', 'student identity is uncertain'))])
        base, _form = student_meta.split_form_ref(student_id)
        return visit(base, scanned)
