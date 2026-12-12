"""X8 recovery layered on the public adapter, before any growth-panel input.

Works with both the committed monolith and the C6 compatibility facade. All
later reads, equipment and answer specimens share the same replacement frame.
"""
from types import SimpleNamespace

from core.scanner_matchers import StudentMatcherAdapter
from core.scanner_session import ScannerError
from core.student_scan_recognizer import Observation, ratio_crop
from core.student_weapon_unlock import WAIT_SECONDS, should_recapture, recapture_same_student
from core.student_scan_resilience import StudentScanResilience
from core import student_skill_plus as r108
from core import student_identity_override as identity_override


from core.recognition_diagnostic_adapter import RecognitionDiagnosticsMixin

class _WeaponUnlockStudentMatcher(StudentScanResilience, StudentMatcherAdapter):
    def _basic_crops(self, frame):
        lock = None
        labels = {}
        try:
            region = self.weapon_recognizer.regions.get('basic_weapon_lock_region')
            if isinstance(region, dict):
                lock = ratio_crop(frame, region)
            # R-108: the two skill-name bands, cut before the inherited method closes the frame.
            labels = r108.crop_bands(frame)
            crops = super()._basic_crops(frame)
        except BaseException:
            if lock is not None:
                lock.close()
            for label in labels.values():
                label.close()
            frame.close()
            raise
        if lock is not None:
            crops.images['basic_weapon_lock_region'] = lock
        if labels:
            crops.images.update(labels)
        return crops

    def _weapon_basic_state(self, crops, observations):
        star = observations.get('student_star')
        student_star = star.value if star is not None and star.confirmed and type(star.value) is int else None
        return self.weapon_recognizer.read_state(
            crops.images.get('basic_weapon_state_region'), student_star=student_star,
            lock_crop=crops.images.get('basic_weapon_lock_region'))

    @staticmethod
    def _shows_unmounted_weapon(fields, state):
        stars = fields.get('student_star')
        return (state.confirmed and state.value == 'weapon_unlocked_not_equipped'
                and stars is not None and stars.confirmed and type(stars.value) is int and stars.value == 5
                and all(fields.get(key) is not None and fields[key].value is None
                        for key in ('weapon_level', 'weapon_star')))

    def _recapture_weapon_unlock(self, crops, observations, identity, target, cancel):
        state = self._weapon_basic_state(crops, observations)
        if not should_recapture(observations, state):
            return crops, observations, []
        selection = ({'selected_filters': target['student_identity_filters']}
                     if 'student_identity_filters' in target else {})
        selected = target.get('student_identity_override')
        def identify(frame):
            found = self.identity_recognizer.identify(
                frame, self.matcher, self.texture_region, self._canonical_student_ref,
                self.threshold, self.margin, **selection)
            if selected is None:
                return found
            # N1 (1.0.1): the first capture's five-axis check; a failure ends the scan with its own code.
            return identity_override.selected_identity(
                selected['student_id'], found,
                getattr(self.identity_recognizer, 'last_attribute_observations', None) or {})[0]
        try:
            frame = recapture_same_student(self.capture, identify, identity.student_ref, target, cancel)
            replacement = self._basic_crops(frame)  # closes the full frame
        except ScannerError as error:
            if error.code not in {'capture_failed', 'capture_timeout'}:
                raise
            return crops, observations, [{
                'field': 'weapon_unlock_recapture', 'status': 'uncertain',
                'source': 'bounded_weapon_unlock', 'confidence': 0.0,
                'note': f'recaptures=1;wait_seconds={WAIT_SECONDS};result={error.code}',
            }]
        try:
            later = self.basic_recognizer.recognize(replacement)
            later_state = self._weapon_basic_state(replacement, later)
            self._recover_four_stars(crops, observations, state, replacement, later, later_state)
            unresolved = should_recapture(later, later_state)
            if (self._shows_unmounted_weapon(observations, state)
                    and self._shows_unmounted_weapon(later, later_state)):
                unresolved = False
        except BaseException:
            replacement.close()
            raise
        crops.close()
        return replacement, later, [{
            'field': 'weapon_unlock_recapture', 'status': 'uncertain' if unresolved else 'ok',
            'source': 'bounded_weapon_unlock', 'confidence': later_state.confidence,
            'note': f'recaptures=1;wait_seconds={WAIT_SECONDS};same_student=true;result=' +
                    ('needs_review' if unresolved else 'reread_confirmed'),
        }]

    def _recover_four_stars(self, first_crop, first, first_state, next_crop, later, later_state):
        pattern = getattr(getattr(self, "weapon_recognizer", None), "basic_star_pattern", None)
        if pattern is None:
            return
        for crops, fields, state in ((first_crop, first, first_state), (next_crop, later, later_state)):
            level, star = fields.get("weapon_level"), fields.get("weapon_star")
            if (getattr(crops, "source_size", None) != (1280, 720)
                    or not state.confirmed or state.value != "weapon_equipped"
                    or level is None or not level.confirmed or star is None or star.confirmed):
                return
        if first["weapon_level"].value != later["weapon_level"].value:
            return
        scores = [pattern.four_star_score(c.images.get("basic_weapon_star_region")) for c in (first_crop, next_crop)]
        if all(score is not None for score in scores):
            later["weapon_star"] = Observation(4, min(scores), "ok", "basic_weapon_star_pattern",
                                               "four stars on both confirmed same-student frames")

    def _read_growth_fields(self, crops, student_ref, target, cancel):
        """Basic fields, then level/star/skill/potential with their own panel fallbacks, in that order."""
        self._unlock_evidence = []
        self._favorite_slot_fingerprint = None
        self._r108_rows = []
        observations = self.basic_recognizer.recognize(crops)
        replacement, observations, self._unlock_evidence = self._recapture_weapon_unlock(
            crops, observations, SimpleNamespace(student_ref=student_ref), target, cancel)
        if replacement is not crops:
            # The inherited pipeline owns this container through equipment reads
            # and answer specimens. Transfer the later crops into that same owner.
            crops.images = replacement.images
            crops.cell_groups = replacement.cell_groups
            crops.source_size = replacement.source_size
            crops.regions = replacement.regions
            replacement.images = {}
            replacement.cell_groups = {}
        basic_level = observations.get("level")
        observations.update(
            self.level_recognizer.resolve(
                observations,
                self.level_menu,
                target,
                cancel,
            )
        )
        resolved_level = observations.get("level")
        if (
            (basic_level is None or not basic_level.confirmed)
            and resolved_level is not None
            and resolved_level.confirmed
            and resolved_level.source == "level_tab_template"
        ):
            self._add_session_numeric_sample(
                target=target,
                source_size=crops.source_size,
                student_ref=student_ref,
                field="student_level",
                value=int(resolved_level.value),
                cells=crops.cell_groups.get("basic_student_level_studio_cells"),
                roi_names=("studentlevel_digit1", "studentlevel_digit2"),
                detail_source=resolved_level.source,
            )
        independent_weapon = self._weapon_basic_state(crops, observations)
        observations.update(
            self.star_recognizer.resolve(
                observations,
                independent_weapon,
                self.star_menu,
                target,
                cancel,
            )
        )
        observations.update(
            self.skill_recognizer.resolve(observations, self.skill_menu, target, cancel)
        )
        observations.update(
            self.potential_recognizer.resolve(
                crops.images,
                observations,
                self.stat_menu,
                target,
                cancel,
            )
        )
        return observations, independent_weapon

    def _resolve_weapon(self, observations, independent_weapon, target, cancel):
        star = observations.get('student_star')
        under_five = (star is not None and star.confirmed and type(star.value) is int
                      and star.value < 5)
        if not under_five and independent_weapon.value in {'weapon_locked', 'no_weapon_system'}:
            observations['weapon_state'] = Observation(
                'weapon_locked' if independent_weapon.value == 'weapon_locked' else None,
                independent_weapon.confidence, 'uncertain', 'weapon_unlock_pending',
                'unlock state unresolved after bounded recapture')
            for field in ('weapon_level', 'weapon_star'):
                observations[field] = Observation(None, 0.0, 'uncertain', 'weapon_unlock_pending',
                                                  'later weapon state must be confirmed')
            return []
        return super()._resolve_weapon(observations, independent_weapon, target, cancel)

    @staticmethod
    def _favorite_read_from_dot(favorite):
        return (favorite is not None and favorite.source == 'equipment_empty_dot'
                and favorite.value == 'empty' and favorite.status == 'inferred')

    def _resolve_equipment(self, crops, observations, *args, **kwargs):
        super()._resolve_equipment(crops, observations, *args, **kwargs)
        # R-108 (next-version candidate): read both skill names' '+' and the favorite's label place while the crops
        # are open. Only a dot-only empty may change (to a read empty); a clash with R-83 is a review row.
        self._r108_rows = r108.apply_r108(crops, observations)
        # R-88 (3): while the crops are open, keep a small picture of the favorite's tier area beside a
        # dot-only read, so an answer the user gives can be carried to a later scan of the same picture.
        if self._favorite_read_from_dot(observations.get('equip4')):
            from core.student_scan_answers import slot_fingerprint
            self._favorite_slot_fingerprint = slot_fingerprint(crops.images.get('basic_favorite_tier_region'))

    def _assemble_student(self, identity, student_ref, observations, fallback_evidence,
                          answer_specimen, *args, **kwargs):
        unlock = getattr(self, '_unlock_evidence', [])
        r108_rows, self._r108_rows = getattr(self, '_r108_rows', []), []
        checks = [*fallback_evidence, *unlock, *r108_rows]
        dot_only = self._favorite_read_from_dot(observations.get('equip4'))
        fingerprint, self._favorite_slot_fingerprint = getattr(self, '_favorite_slot_fingerprint', None), None
        if dot_only:
            mark = {'field': 'equip4', 'status': 'uncertain', 'source': 'favorite_tier_not_checked',
                    'confidence': None, 'note': 'The upgrade dot does not establish the favorite gear tier.'}
            if fingerprint is not None:
                mark['details'] = {'slot_fingerprint': fingerprint}
            checks.append(mark)
        result = super()._assemble_student(
            identity, student_ref, observations, checks, answer_specimen,
            *args, **kwargs)
        if dot_only or any(row['status'] == 'uncertain' for row in (*unlock, *r108_rows)):
            result['review_required'] = True
        return result


class WeaponUnlockStudentMatcher(RecognitionDiagnosticsMixin, _WeaponUnlockStudentMatcher):
    """Production adapter with passive, session-scoped diagnostic observation."""
