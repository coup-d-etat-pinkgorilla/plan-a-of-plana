"""Explicitly synthetic tutorial scenarios through the ordinary scanner service.

No native window, installed client asset, recognition sample writer or training
hook is reachable from this module. Tactical BD is synthetic, not a golden run.
"""
from copy import deepcopy
import json
from pathlib import Path
from uuid import uuid4

from core.inventory_catalog import CATALOG_REVISION
from core.scanner_session import ScannerSessionService, ScanBatchResult, ScannerError
from core.tutorial_dataset import CONTENT_REVISION, tutorial_dataset

TARGET = {'target_id': 'tutorial:1280x720', 'title': '가상 게임 창 · 튜토리얼',
          'status': 'ready', 'foreground': False, 'client_width': 1280,
          'client_height': 720, 'game': 'blue_archive'}


def _synthetic_student_validator():
    """Verify only the fixed practice fixture, never real combat-stat accuracy.

    Use the ordinary validation hook so edited candidates lose their previous
    fixture verdict. The two intentional review examples stay reviewable.
    """
    examples = {row['student']['student_id']: row
                for row in tutorial_dataset()['student_examples']}

    def validate(payload, _profile_id, _relationship_ranks):
        student_id = payload.get('student_id')
        example = examples.get(student_id) if isinstance(student_id, str) else None
        matches = bool(example is not None and payload.get('version') == 1
                       and payload.get('values') == example['student']['values'])
        needs_review = bool(example and example['review_required'])
        status = ('suspicious' if needs_review else 'verified') if matches else 'dependency_missing'
        return {'field': 'student_stat_validation', 'status': status,
                'source': 'tutorial-synthetic-validation-v1',
                'confidence': 1.0 if matches else 0.0,
                'note': 'Fixed synthetic tutorial fixture check; not a native combat-stat calculation.',
                'details': {'synthetic': True, 'validation_kind': 'tutorial_fixture',
                            'content_revision': CONTENT_REVISION,
                            'fixture_matches': matches}}
    return validate


def replay_candidates(kind, target):
    data = tutorial_dataset()
    if kind == 'student':
        rows = []
        for example in data['student_examples']:
            evidence = [{'field': 'level', 'status': 'uncertain' if example['review_required'] else 'ok',
                         'source': 'tutorial-synthetic-v1', 'confidence': 1.0,
                         'note': 'Fixed synthetic tutorial; no native recognition claim.'}]
            if example['fallback_capture_required']:
                fixture = Path(__file__).parents[1] / 'data/tutorial/v1/yuuka-fallback-evidence.json'
                evidence.append(json.loads(fixture.read_text(encoding='utf-8')))
                evidence.append({'field': 'student_stat_validation', 'status': 'suspicious',
                    'source': 'tutorial-synthetic-v1', 'confidence': 1.0,
                    'note': 'Synthetic disagreement example; inspect the labeled synthetic crop.'})
            rows.append({'payload': example['student'], 'evidence': evidence,
                         'review_required': example['review_required']})
        return rows
    profile = target.get('inventory_scan_profile')
    if kind != 'inventory' or profile not in ('tech_notes', 'tactical_bd'):
        raise ScannerError('invalid_payload', 'tutorial replay parameters are unsupported')
    examples = data['inventory_examples'][profile]
    return [{'payload': {'version': 1, 'catalog_revision': CATALOG_REVISION,
                         'entries': [deepcopy(e['entry']) for e in examples]},
             'evidence': [{'field': f"quantity:{e['entry']['key']}",
                'status': 'uncertain' if e['review_required'] else 'ok',
                'source': 'tutorial-synthetic-v1', 'confidence': 1.0,
                'note': 'Synthetic tactical BD scenario; not native golden evidence.' if profile == 'tactical_bd' else 'Fixed synthetic tech-note scenario.'}
                for e in examples], 'review_required': True}]


def build_tutorial_scanner(repository, event_sink=None, *, step=None):
    def matcher(kind):
        def run(target, cancelled, progress):
            rows = replay_candidates(kind, target)
            total = len(rows) if kind == 'student' else len(rows[0]['payload']['entries'])
            for index in range(total):
                target.control.checkpoint()
                if cancelled.is_set():
                    return ScanBatchResult([], outcome='cancelled')
                if step is not None:
                    step(kind, index, target)
                if kind == 'student':
                    student = rows[index]['payload']
                    progress(index + 1, total, 'scanner.student.matched',
                             {'student_id': student['student_id'], 'values': student['values'], 'field': 'level'})
                else:
                    progress(index + 1, total, 'scanner.inventory.grid')
            batch=ScanBatchResult(rows, screen_state='ready', coverage_complete=True)
            if kind=='student':
                from core.scanner_diagnostics import summary_termination,student_ref
                end=summary_termination(rows,mode='full',coverage=True)
                end['total_students']=end['processed_students']
                end['last_student_id']=student_ref(rows[-1]['payload'].get('student_id')) if rows else None
                end['last_student_index']=end['processed_students'] or None
                batch.termination=end
            return batch
        return run
    return ScannerSessionService(target_provider=lambda: [deepcopy(TARGET)],
        student_matcher=matcher('student'), inventory_matcher=matcher('inventory'),
        repository=repository, asset_status=lambda: {'ready': True, 'manifest_version': 1, 'missing': [], 'corrupt': []},
        student_validator=_synthetic_student_validator(),
        event_sink=event_sink, id_factory=lambda: 'tutorial:' + uuid4().hex)
