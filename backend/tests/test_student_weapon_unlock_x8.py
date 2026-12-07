from pathlib import Path
from contextlib import ExitStack
from types import SimpleNamespace
from unittest.mock import Mock, patch
import hashlib
import json
import unittest

from PIL import Image

from core.recognition_assets import RecognitionAsset, RecognitionAssetCatalog
from core.runtime_paths import BACKEND_DIR
from core.scanner_session import ScannerError
from core.student_candidate_validation import StudentCandidateValidator
from core.student_weapon_unlock_adapter import WeaponUnlockStudentMatcher as StudentMatcherAdapter
from core.student_scan_recognizer import Observation, StudentBasicCropSet, ratio_crop
from core.student_weapon_recognizer import StudentWeaponRecognizer
from core.student_weapon_unlock import WAIT_SECONDS, recapture_same_student, should_recapture

CANDIDATE = Path(__file__).resolve().parents[2]
MAIN = BACKEND_DIR.parent
ASSETS = CANDIDATE/'backend/assets/recognition/v1'
FIXTURES = Path(__file__).parent/'fixtures/student_weapon_unlock_x8'


def obs(value, status='ok'):
    return Observation(value, 1.0 if value is not None else 0.0, status, 'fixture', '')


def basic(star=5, level=None, weapon_star=None):
    return {'student_star': obs(star), 'weapon_level': obs(level), 'weapon_star': obs(weapon_star)}


class Cancel:
    def __init__(self, cancelled=False):
        self.cancelled, self.waits = cancelled, []
    def wait(self, seconds):
        self.waits.append(seconds)
        return self.cancelled
    def is_set(self):
        return self.cancelled


class CandidateCatalog(RecognitionAssetCatalog):
    def __init__(self):
        super().__init__(MAIN/'backend/assets/recognition/v1')
    def assets(self, kind, purpose):
        if purpose == 'student-weapon-lock-template':
            manifest = json.loads((ASSETS/'student_weapon_manifest.json').read_bytes())
            return [RecognitionAsset(r['path'], kind, purpose, True, r['bytes'], r['sha256'], r['weapon_value'])
                    for r in manifest['assets'] if r['purpose'] == purpose]
        return super().assets(kind, purpose)
    def resolve(self, relative):
        candidate = ASSETS/relative
        return candidate if candidate.exists() else super().resolve(relative)


class WeaponUnlockX8Tests(unittest.TestCase):
    def test_inherited_pipeline_uses_later_crops_for_equipment_and_answer_specimens(self):
        adapter = StudentMatcherAdapter.__new__(StudentMatcherAdapter)
        identity = SimpleNamespace(student_ref='mika', source='fixture', score=1., margin=1.)
        def crops(color):
            return StudentBasicCropSet(
                {'basic_weapon_level_digits_quad':Image.new('RGB',(8,4),color)},
                {'basic_weapon_level_studio_cells':(Image.new('RGB',(8,4),color),)},
                (1280,720), {})
        initial, later = crops('red'), crops('blue')
        adapter.name_matcher = None
        adapter._capture_identified = Mock(return_value=(Image.new('RGB',(1,1)),identity))
        def cut(frame):
            frame.close()
            return initial if adapter._basic_crops.call_count == 1 else later
        adapter._basic_crops = Mock(side_effect=cut)
        adapter._activate_numeric_samples = Mock()
        adapter.basic_recognizer = SimpleNamespace(recognize=Mock(side_effect=[basic(5,60,None),basic(5,60,4)]))
        adapter.capture = SimpleNamespace(wait_stable=Mock(return_value=Image.new('RGB',(1,1))))
        adapter.identity_recognizer = SimpleNamespace(identify=Mock(return_value=identity))
        adapter.matcher,adapter.texture_region,adapter.threshold,adapter.margin = None,None,0.9,0.1
        adapter._weapon_basic_state = Mock(side_effect=[obs('weapon_locked'),obs('weapon_equipped'),obs('weapon_equipped')])
        for name in ('level','star','skill','potential'):
            setattr(adapter,name+'_recognizer',SimpleNamespace(resolve=Mock(return_value={})))
            setattr(adapter,name+'_menu',None)
        adapter.stat_menu = None
        adapter.weapon_menu = None
        adapter.equipment_recognizer = SimpleNamespace(
            last_binary_shadow={},last_generated_binary_shadow={},last_position_binary_shadow={})
        def equipment(owned,*args):
            self.assertIs(initial,owned)
            self.assertEqual((0,0,255),owned.images['basic_weapon_level_digits_quad'].getpixel((0,0)))
        adapter._resolve_equipment = Mock(side_effect=equipment)
        cancel = Cancel()
        rows = adapter._scan_current({},cancel,lambda *_:None)
        try:
            self.assertEqual([1.5],cancel.waits)
            self.assertEqual(4,rows[0]['payload']['values']['weapon_star'])
            self.assertEqual(1,sum(e['field']=='weapon_unlock_recapture' for e in rows[0]['evidence']))
            self.assertFalse(rows[0]['review_required'])
            specimen = rows[0]['_answer_specimen']['numeric_groups']['basic_weapon_level_studio_cells'][0]
            self.assertEqual((0,0,255),specimen.getpixel((0,0)))
            self.assertEqual({},initial.images)
            self.assertEqual({},later.images)
            adapter.capture.wait_stable.assert_called_once()
            adapter.identity_recognizer.identify.assert_called_once()
            adapter._activate_numeric_samples.assert_called_once()
        finally:
            adapter._close_answer_specimens(rows)

    def test_production_factory_selects_recovery_adapter_without_opening_a_real_window(self):
        from core import scanner_runtime as runtime
        constructors = ('RecognitionAssetCatalog','WindowsCaptureInputAdapter','JsonRepository',
            'RecognitionAnswerSampleStore','TacticalV2Store','StudentPanelRecovery','EquipmentMenuCaptureAdapter',
            'WeaponMenuCaptureAdapter','StatMenuCaptureAdapter','LevelMenuCaptureAdapter','StarMenuCaptureAdapter',
            'SkillMenuCaptureAdapter','StudentEntryRecovery','StudentFormRecovery','InventoryDetailRecognizer',
            'LongImageInventoryMatcherAdapter','InventoryDetailRecovery','InventoryNavigation','SynthProvider',
            'ScannerSessionService','StudentCandidateValidator','TacticalLobbyMatcherAdapter')
        with ExitStack() as stack:
            for name in constructors:
                stack.enter_context(patch.object(runtime,name))
            recovery = stack.enter_context(patch.object(runtime,'WeaponUnlockStudentMatcher'))
            runtime.build_scanner_service(Path('unused-synthetic-root'))
            recovery.assert_called_once()
            self.assertIs(recovery.return_value,runtime.ScannerSessionService.call_args.kwargs['student_matcher'])
            runtime.LongImageInventoryMatcherAdapter.assert_called_once()
            self.assertIs(runtime.LongImageInventoryMatcherAdapter.return_value,
                          runtime.ScannerSessionService.call_args.kwargs['inventory_matcher'])

    def test_new_decisions_obey_the_existing_c4_registry_policy(self):
        import test_recognition_thresholds_c4 as policy
        with patch.object(policy, 'BACKEND', CANDIDATE/'backend'):
            for path in ('core/student_weapon_recognizer.py', 'core/student_weapon_unlock_adapter.py', 'core/student_weapon_unlock.py'):
                unexpected = [(value, detector, line) for file, value, detector, line in policy.threshold_literals(path)
                              if (file, value, detector) not in policy.ALLOWLIST]
                self.assertEqual([], unexpected)
        policy.RecognitionThresholdRegistryTests('test_every_entry_is_named_typed_and_traceable').test_every_entry_is_named_typed_and_traceable()

    def test_under_five_costs_zero_even_with_a_lock_or_unknown_numbers(self):
        for star in range(1, 5):
            self.assertFalse(should_recapture(basic(star), obs('weapon_locked')))

    def test_only_fully_confirmed_equipped_state_avoids_the_wait_for_five_or_unknown_stars(self):
        for star in (None, 5):
            self.assertFalse(should_recapture(basic(star, 60, 4), obs('weapon_equipped')))
            for state in (None, 'weapon_locked', 'no_weapon_system', 'weapon_unlocked_not_equipped'):
                self.assertTrue(should_recapture(basic(star, 60, 4), obs(state)))
            self.assertTrue(should_recapture(basic(star, None, 4), obs('weapon_equipped')))
            self.assertTrue(should_recapture(basic(star, 60, None), obs('weapon_equipped')))

    def test_whole_frame_is_captured_once_and_only_after_the_cancel_aware_wait(self):
        cancel = Cancel()
        frame = Image.new('RGB', (1280,720))
        def later(*args):
            self.assertEqual([1.5], cancel.waits)
            return frame
        capture = SimpleNamespace(wait_stable=Mock(side_effect=later))
        identify = Mock(return_value=SimpleNamespace(student_ref='mika'))
        result = recapture_same_student(capture, identify, 'mika', {}, cancel)
        self.assertIs(frame, result)
        capture.wait_stable.assert_called_once()
        identify.assert_called_once_with(frame)
        frame.close()

    def test_cancel_during_delay_never_captures_or_sends_input(self):
        capture = Mock()
        cancel = Cancel(True)
        with self.assertRaises(ScannerError) as caught:
            recapture_same_student(capture, Mock(), 'mika', {}, cancel)
        self.assertEqual('cancelled', caught.exception.code)
        self.assertEqual([WAIT_SECONDS], cancel.waits)
        self.assertEqual([], capture.mock_calls)

    def test_name_mismatch_or_missing_name_discards_the_later_frame_without_retry(self):
        for identity in (None, SimpleNamespace(student_ref='other')):
            frame = Mock()
            capture = SimpleNamespace(wait_stable=Mock(return_value=frame))
            with self.assertRaises(ScannerError) as caught:
                recapture_same_student(capture, Mock(return_value=identity), 'mika', {}, Cancel())
            self.assertEqual('identity_unconfirmed', caught.exception.code)
            capture.wait_stable.assert_called_once()
            frame.close.assert_called_once()

    def test_six_synthetic_locks_never_certify_no_weapon_and_normal_later_frame_is_equipped(self):
        manifest = json.loads((FIXTURES/'manifest.json').read_bytes())
        self.assertEqual(6, len(manifest['fixtures']))
        recognizer = StudentWeaponRecognizer(CandidateCatalog())
        try:
            state_crop = recognizer.state_templates['no_weapon_system']
            for row in manifest['fixtures']:
                with self.subTest(student=row['student_ref']):
                    path = FIXTURES/row['fixture']
                    self.assertEqual(row['sha256'], hashlib.sha256(path.read_bytes()).hexdigest())
                    self.assertTrue(row['synthetic'])
                    with Image.open(path) as lock:
                        locked = recognizer.read_state(state_crop, student_star=5, lock_crop=lock)
                    self.assertEqual('weapon_locked', locked.value)
                    normal = recognizer.read_state(recognizer.state_templates['weapon_equipped'], student_star=5)
                    self.assertEqual('weapon_equipped', normal.value)
                    self.assertTrue(normal.confirmed)
        finally:
            recognizer.close()

    def test_real_equipped_basic_card_is_not_a_synthetic_lock(self):
        recognizer = StudentWeaponRecognizer(CandidateCatalog())
        try:
            with Image.open(MAIN/'backend/tests/fixtures/student_level_f4_live/mika-basic.png') as frame:
                state = ratio_crop(frame, recognizer.regions['basic_weapon_state_region'])
                lock = ratio_crop(frame, recognizer.regions['basic_weapon_lock_region'])
                try:
                    result = recognizer.read_state(state, student_star=5, lock_crop=lock)
                finally:
                    state.close(); lock.close()
            self.assertEqual('weapon_equipped', result.value)
        finally:
            recognizer.close()

    def test_persistent_lock_and_five_star_no_system_clear_visible_level_to_review(self):
        adapter = StudentMatcherAdapter.__new__(StudentMatcherAdapter)
        adapter.weapon_menu = Mock()
        for state in ('weapon_locked', 'no_weapon_system'):
            fields = basic(5,60,4)
            adapter._resolve_weapon(fields, obs(state), {}, Cancel())
            self.assertEqual('uncertain', fields['weapon_state'].status)
            self.assertNotEqual('no_weapon_system', fields['weapon_state'].value)
            for key in ('weapon_level','weapon_star'):
                self.assertFalse(fields[key].confirmed)
                self.assertIsNone(fields[key].value)
            self.assertEqual([], adapter.weapon_menu.mock_calls)

    def test_locked_candidate_cannot_pass_calculation_as_an_absent_weapon(self):
        validator = StudentCandidateValidator(None)
        evidence = validator({'version':1, 'student_id':'mika', 'values':{
            'level':90, 'bond_rank':1, 'student_star':5, 'skill2':1,
            'equip1':'empty','equip2':'empty','equip3':'empty','weapon_state':'weapon_locked',
            'weapon_level':60,'weapon_star':4}}, None)
        self.assertEqual('dependency_missing', evidence['status'])
        self.assertIn({'kind':'candidate_field','key':'weapon_state'}, evidence['details']['dependencies'])

    def test_adapter_uses_the_later_numbers_after_a_single_same_name_recapture(self):
        adapter = StudentMatcherAdapter.__new__(StudentMatcherAdapter)
        before, after = basic(5,60,None), basic(5,60,4)
        original = SimpleNamespace(images={}, close=Mock())
        replacement = SimpleNamespace(images={}, close=Mock())
        frame = Mock()
        adapter.capture = SimpleNamespace(wait_stable=Mock(return_value=frame))
        adapter.identity_recognizer = SimpleNamespace(identify=Mock(return_value=SimpleNamespace(student_ref='mika')))
        adapter.matcher, adapter.texture_region, adapter.threshold, adapter.margin = None, None, 0.9, 0.1
        adapter.basic_recognizer = SimpleNamespace(recognize=Mock(return_value=after))
        with (patch.object(adapter, '_weapon_basic_state', side_effect=[obs('weapon_locked'), obs('weapon_equipped')]),
              patch.object(adapter, '_basic_crops', return_value=replacement)):
            result, values, evidence = adapter._recapture_weapon_unlock(original,before,SimpleNamespace(student_ref='mika'),{},Cancel())
        self.assertIs(result,replacement)
        self.assertEqual(4,values['weapon_star'].value)
        self.assertEqual('ok',evidence[0]['status'])
        self.assertIn('recaptures=1;wait_seconds=1.5;same_student=true',evidence[0]['note'])
        original.close.assert_called_once()
        adapter.capture.wait_stable.assert_called_once()

    def test_six_scripted_students_schedule_exactly_six_captures_and_nine_seconds(self):
        manifest = json.loads((FIXTURES/'manifest.json').read_bytes())
        counts, waits = [], []
        for row in manifest['fixtures']:
            with self.subTest(student=row['student_ref']):
                capture = SimpleNamespace(wait_stable=Mock(return_value=Image.new('RGB',(1280,720))))
                cancel = Cancel()
                frame = recapture_same_student(capture, lambda _:SimpleNamespace(student_ref=row['student_ref']),
                                               row['student_ref'], {}, cancel)
                frame.close()
                counts.append(capture.wait_stable.call_count)
                waits.extend(cancel.waits)
        self.assertEqual([1]*6,counts)
        self.assertEqual([1.5]*6,waits)
        self.assertEqual(9.0,sum(waits))

    def test_failed_later_capture_preserves_original_crops_and_records_review(self):
        adapter = StudentMatcherAdapter.__new__(StudentMatcherAdapter)
        original = SimpleNamespace(images={}, close=Mock())
        adapter.capture = SimpleNamespace(wait_stable=Mock(side_effect=ScannerError('capture_timeout','fixture')))
        adapter.identity_recognizer = SimpleNamespace(identify=Mock())
        adapter.matcher, adapter.texture_region, adapter.threshold, adapter.margin = None,None,0.9,0.1
        values = basic(5,60,None)
        with patch.object(adapter, '_weapon_basic_state', return_value=obs('weapon_locked')):
            crops, result, evidence = adapter._recapture_weapon_unlock(original, values,
                SimpleNamespace(student_ref='mika'),{},Cancel())
        self.assertIs(original,crops)
        self.assertIs(values,result)
        original.close.assert_not_called()
        adapter.capture.wait_stable.assert_called_once()
        adapter.identity_recognizer.identify.assert_not_called()
        self.assertEqual('uncertain',evidence[0]['status'])
        self.assertIn('recaptures=1;wait_seconds=1.5;result=capture_timeout',evidence[0]['note'])
