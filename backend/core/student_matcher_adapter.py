from __future__ import annotations

from pathlib import Path
import json
from threading import Event
from typing import Any, Callable

from PIL import Image

from core.scanner_ports import CapturePort, ClickCapturePort
from core.scanner_matching import TemplateMatcher, ratio_crop
from core.recognition_assets import RecognitionAssetCatalog
from core.recognition_answer_samples import RecognitionAnswerSampleStore
from core.numeric_sample_safety import numeric_mask_issue
from core import recognition_thresholds as rt
from core.scanner_session import ScanBatchResult, ScannerError
from core.scan_context import ScanContext
from core.student_scan_resilience import RevisitedStudent
from core.student_scan_recognizer import (
    Observation,
    StudentBasicCropSet,
    StudentBasicRecognizer,
)
from core.student_equipment_recognizer import (
    EquipmentMenuRecognizer,
    StudentEquipmentRecognizer,
)
from core.student_weapon_recognizer import StudentWeaponRecognizer
from core.student_panel_recovery import (
    PanelMenu,
    StudentPanelRecovery,
    read_panel_fields,
)
from core.student_potential_recognizer import StudentPotentialRecognizer
from core.student_level_recognizer import StudentLevelRecognizer
from core.student_star_recognizer import StudentStarRecognizer
from core.student_skill_recognizer import StudentSkillRecognizer
from core.student_equipment_recovery import (
    EquipmentControlRecognizer,
    resolve_equipment_menu,
)
from core.student_identity_recovery import StudentIdentityRecognizer
from core import student_identity_override as identity_override
from core.studio_numeric_bank import source_digit_mask
from core.session_calibration import SessionCalibrationStore
from core.student_fallback_evidence import weapon_fallback_review_details
from core import student_meta


class SkillMenuCaptureAdapter:
    """Open, positively enable show-all once, then return one verified skill frame."""

    def __init__(self, capture, catalog, *, recovery=None, recognizer=None):
        self.port = capture
        self.recovery = recovery or StudentPanelRecovery(capture, catalog)
        self.recognizer = recognizer or StudentSkillRecognizer(catalog)

    def capture(self, target, cancel):
        frame = self.recovery.open(
            target, cancel, "skill", self.recognizer.regions["skill_menu_button"]
        )
        try:
            if cancel.is_set():
                raise ScannerError("cancelled", "skill open cancelled")
            check = self.recognizer.read_check(frame)
            self.recovery.trace.append(
                {"show_all": check.value, "status": check.status}
            )
            if not check.confirmed:
                raise ScannerError(
                    "panel_read_failed", "skill show-all state is unknown"
                )
            if check.value is False:
                if cancel.is_set():
                    raise ScannerError("cancelled", "skill check cancelled")
                self.port.click(
                    ScanContext.of(target).replace(cancel=cancel),
                    *self.recovery._center(
                        self.recognizer.regions["skill_all_view_check_region"]
                    ),
                )
                self.recovery.trace.append(
                    {"input": "enable_show_all", "panel": "skill"}
                )
                frame.close()
                frame = None
                frame = self.recovery.recapture(target, cancel, "skill")
                if cancel.is_set():
                    raise ScannerError("cancelled", "skill recapture cancelled")
                check = self.recognizer.read_check(frame)
                self.recovery.trace.append(
                    {"show_all": check.value, "status": check.status}
                )
                if not check.confirmed or check.value is not True:
                    raise ScannerError(
                        "panel_read_failed", "skill show-all enable was not verified"
                    )
            return frame
        except Exception:
            if frame is not None:
                frame.close()
            self.recovery.restore(target)
            raise

    def close(self, target):
        self.recovery.restore(target)


class StarMenuCaptureAdapter:
    """Read-only star tab navigation, with F2 verified basic return."""

    def __init__(self, capture, catalog, *, recovery=None):
        self.recovery = recovery or StudentPanelRecovery(capture, catalog)

    def capture(self, target, cancel):
        return self.recovery.open(
            target, cancel, "star", self.recovery.regions["star_menu_button"]
        )

    def close(self, target):
        self.recovery.restore(target)


class EquipmentMenuCaptureAdapter:
    """Equipment detail transport backed by verified panel transitions."""

    def __init__(
        self,
        capture: ClickCapturePort,
        catalog: RecognitionAssetCatalog,
        *,
        recovery=None,
        controls=None,
    ) -> None:
        self.port = capture
        self.regions = catalog.region_for_purpose(
            "student", "student-equipment-menu-regions"
        )
        self.recovery = recovery or StudentPanelRecovery(capture, catalog)
        self.controls = controls or EquipmentControlRecognizer(catalog)

    def _check(self, frame, cancel):
        if cancel.is_set():
            raise ScannerError("cancelled", "equipment check cancelled")
        check = self.controls.read_check(frame)
        self.recovery.trace.append(
            {"show_all": check.value, "status": check.status, "panel": "equipment"}
        )
        if not check.confirmed:
            raise ScannerError("panel_read_failed", "equipment show-all state unknown")
        return check.value

    def capture(self, target, cancel):
        frame = self.recovery.open(
            target, cancel, "equipment", self.regions["equipment_button"]
        )
        try:
            checked = self._check(frame, cancel)
            if checked is False:
                frame.close()
                frame = None
                frame = self.recovery.recapture(target, cancel, "equipment")
                checked = self._check(frame, cancel)
            if checked is False:
                if cancel.is_set():
                    raise ScannerError("cancelled", "equipment enable cancelled")
                self.port.click(
                    ScanContext.of(target).replace(cancel=cancel),
                    *self.recovery._center(
                        self.regions["equipment_all_view_check_region"]
                    ),
                )
                self.recovery.trace.append(
                    {"input": "enable_show_all", "panel": "equipment"}
                )
                frame.close()
                frame = None
                frame = self.recovery.recapture(target, cancel, "equipment")
                if self._check(frame, cancel) is not True:
                    raise ScannerError(
                        "panel_read_failed", "equipment show-all enable unconfirmed"
                    )
            return frame
        except Exception:
            if frame is not None:
                frame.close()
            self.recovery.restore(target)
            raise

    def recapture(self, target, cancel):
        frame = self.recovery.recapture(target, cancel, "equipment")
        try:
            if self._check(frame, cancel) is not True:
                raise ScannerError(
                    "panel_read_failed", "equipment show-all changed during retry"
                )
            return frame
        except Exception:
            frame.close()
            raise

    def close(self, target):
        self.recovery.restore(target)


class WeaponMenuCaptureAdapter:
    """Weapon detail transport backed by the same panel state contract."""

    def __init__(
        self,
        capture: ClickCapturePort,
        catalog: RecognitionAssetCatalog,
        *,
        recovery=None,
    ) -> None:
        self.port = capture
        self.regions = catalog.region_for_purpose("student", "student-weapon-regions")
        self.recovery = recovery or StudentPanelRecovery(capture, catalog)

    def capture(self, target, cancel):
        return self.recovery.open(
            target, cancel, "weapon", self.regions["weapon_info_menu_button"]
        )

    def recapture(self, target, cancel):
        return self.recovery.recapture(target, cancel, "weapon")

    def close(self, target):
        self.recovery.restore(target)


class StatMenuCaptureAdapter:
    """Read-only ability-release panel using F2 same-student recovery."""

    def __init__(
        self,
        capture: ClickCapturePort,
        catalog: RecognitionAssetCatalog,
        *,
        recovery=None,
    ):
        self.regions = catalog.region_for_purpose(
            "student", "student-potential-regions"
        )
        self.recovery = recovery or StudentPanelRecovery(capture, catalog)

    def capture(self, target, cancel):
        return self.recovery.open(
            target, cancel, "stat", self.regions["stat_menu_button"]
        )

    def recapture(self, target, cancel):
        return self.recovery.recapture(target, cancel, "stat")

    def close(self, target):
        self.recovery.restore(target)


class LevelMenuCaptureAdapter:
    """Level tab transport; the only input is tab navigation, never growth."""

    def __init__(
        self,
        capture: ClickCapturePort,
        catalog: RecognitionAssetCatalog,
        *,
        recovery=None,
    ):
        self.recovery = recovery or StudentPanelRecovery(capture, catalog)

    def capture(self, target, cancel):
        return self.recovery.open(
            target, cancel, "level", self.recovery.regions["levelcheck_button"]
        )

    def recapture(self, target, cancel):
        return self.recovery.recapture(target, cancel, "level")

    def close(self, target):
        self.recovery.restore(target)


# Kind-named aliases of the PanelMenu methods, kept until C6 for tools and the F12 audit matrix.
SkillMenuCaptureAdapter.capture_skill_menu = SkillMenuCaptureAdapter.capture
SkillMenuCaptureAdapter.close_skill_menu = SkillMenuCaptureAdapter.close
StarMenuCaptureAdapter.capture_star_menu = StarMenuCaptureAdapter.capture
StarMenuCaptureAdapter.close_star_menu = StarMenuCaptureAdapter.close
EquipmentMenuCaptureAdapter.capture_equipment_menu = EquipmentMenuCaptureAdapter.capture
EquipmentMenuCaptureAdapter.recapture_equipment_menu = (
    EquipmentMenuCaptureAdapter.recapture
)
EquipmentMenuCaptureAdapter.close_equipment_menu = EquipmentMenuCaptureAdapter.close
WeaponMenuCaptureAdapter.capture_weapon_menu = WeaponMenuCaptureAdapter.capture
WeaponMenuCaptureAdapter.recapture_weapon_menu = WeaponMenuCaptureAdapter.recapture
WeaponMenuCaptureAdapter.close_weapon_menu = WeaponMenuCaptureAdapter.close
StatMenuCaptureAdapter.capture_stat_menu = StatMenuCaptureAdapter.capture
StatMenuCaptureAdapter.recapture_stat_menu = StatMenuCaptureAdapter.recapture
StatMenuCaptureAdapter.close_stat_menu = StatMenuCaptureAdapter.close
LevelMenuCaptureAdapter.capture_level_menu = LevelMenuCaptureAdapter.capture
LevelMenuCaptureAdapter.recapture_level_menu = LevelMenuCaptureAdapter.recapture
LevelMenuCaptureAdapter.close_level_menu = LevelMenuCaptureAdapter.close


class _CollectedProgress:
    """Full-scan ProgressSink: every step reports the number of students collected so far."""

    def __init__(self, progress, results: list[dict[str, Any]]) -> None:
        self._progress, self._results = progress, results
        self.supports_feedback = getattr(progress, "supports_feedback", False)

    def __call__(
        self,
        _current: int,
        _total: int | None,
        message: str,
        feedback: dict[str, Any] | None = None,
    ) -> None:
        if feedback is None:
            self._progress(len(self._results), None, message)
        else:
            self._progress(len(self._results), None, message, feedback)


class _StudentWalker:
    """Moves to the next student by arrow key, falling back to the on-screen arrow button."""

    BUTTON_X = {"right": 0.9777, "left": 0.0223}
    BUTTON_Y = 0.53465

    def __init__(self, capture, click, target, cancel: Event) -> None:
        self.capture, self.click, self.target, self.cancel = (
            capture,
            click,
            target,
            cancel,
        )
        self.direction = "right"
        self.pending_button_fallback = False

    def navigate(self) -> None:
        if self.cancel.is_set():
            raise ScannerError("cancelled", "navigation cancelled")
        press_key = getattr(self.capture, "press_key", None)
        try:
            used_key = callable(press_key) and bool(
                press_key(self.target, self.direction)
            )
        except ScannerError as exc:
            # Only an API failure before insertion is safe to retry as a click.
            if exc.code != "input_failed":
                raise
            used_key = False
        self.pending_button_fallback = used_key
        if not used_key:
            if self.cancel.is_set():
                raise ScannerError("cancelled", "navigation cancelled")
            self.click(ScanContext.of(self.target).replace(input_purpose='student_navigation'),
                       self.BUTTON_X[self.direction], self.BUTTON_Y)

    def step(self) -> bool:
        if self.cancel.is_set():
            return False
        self.navigate()
        return True

    def retry_button(self, navigation_check=None) -> None:
        """A key that did not move the list is retried once with the button."""
        target = ScanContext.of(self.target).replace(input_purpose='student_navigation',
                                                     navigation_check=navigation_check)
        self.click(target, self.BUTTON_X[self.direction], self.BUTTON_Y)
        self.pending_button_fallback = False


class StudentMatcherAdapter:
    def __init__(
        self,
        capture: CapturePort,
        catalog: RecognitionAssetCatalog,
        *,
        threshold: float = rt.value("student.identity.template.score"),
        margin: float = rt.value("student.identity.template.margin"),
        equipment_menu: PanelMenu | None = None,
        weapon_menu: PanelMenu | None = None,
        stat_menu: PanelMenu | None = None,
        level_menu: PanelMenu | None = None,
        star_menu: PanelMenu | None = None,
        skill_menu: PanelMenu | None = None,
        answer_samples: RecognitionAnswerSampleStore | None = None,
        entry_recovery=None,
        form_recovery=None,
        name_matcher=None,
        portrait_pack_root: Path | None = None,
    ) -> None:
        self.capture = capture
        self.catalog = catalog
        self.threshold = threshold
        self.margin = margin
        self._check_portrait_source = None
        if portrait_pack_root is None:
            self.matcher = TemplateMatcher(catalog, 'student', 'student-template')
        else:
            from core.student_portrait_pack import StudentPortraitMatcher
            self.matcher = StudentPortraitMatcher(catalog, pack_root=portrait_pack_root)
            self._check_portrait_source = self.matcher.check_session_source
        self.identity_recognizer = StudentIdentityRecognizer(catalog)
        self.name_matcher = name_matcher  # Explicit offline test dependency.
        self.entry_recovery = entry_recovery
        self.form_recovery = form_recovery
        self.regions = catalog.region("student")
        self.texture_region = self.regions.get("student_texture_region")
        if not isinstance(self.texture_region, dict):
            raise ScannerError("region_missing", "student texture region is missing")
        self.basic_recognizer = StudentBasicRecognizer(catalog)
        self.equipment_recognizer = StudentEquipmentRecognizer(catalog)
        self.equipment_menu = equipment_menu
        self.equipment_controls = getattr(
            equipment_menu, "controls", None
        ) or EquipmentControlRecognizer(catalog)
        self.equipment_menu_recognizer = (
            EquipmentMenuRecognizer(catalog) if equipment_menu is not None else None
        )
        self.weapon_menu = weapon_menu
        self.weapon_recognizer = StudentWeaponRecognizer(catalog)
        self.stat_menu = stat_menu
        self.potential_recognizer = StudentPotentialRecognizer(catalog)
        self.level_menu = level_menu
        self.level_recognizer = StudentLevelRecognizer(catalog)
        self.star_menu = star_menu
        self.star_recognizer = StudentStarRecognizer(catalog)
        self.skill_menu = skill_menu
        self.skill_recognizer = getattr(
            skill_menu, "recognizer", None
        ) or StudentSkillRecognizer(catalog)
        self.answer_samples = answer_samples
        self.session_calibration: SessionCalibrationStore | None = None

    @staticmethod
    def _numeric_groups(
        crops: StudentBasicCropSet,
    ) -> dict[str, tuple[Image.Image, ...]]:
        return {
            key: tuple(image.copy() for image in cells)
            for key, cells in crops.cell_groups.items()
            if key in StudentBasicCropSet.STUDIO_NUMERIC_KEYS
        }

    @staticmethod
    def _close_answer_specimens(candidates: list[dict[str, Any]]) -> None:
        for candidate in candidates:
            specimen = candidate.get("_answer_specimen")
            if not isinstance(specimen, dict):
                continue
            groups = specimen.get("numeric_groups")
            if isinstance(groups, dict):
                for cells in groups.values():
                    if isinstance(cells, tuple):
                        for image in cells:
                            if isinstance(image, Image.Image):
                                image.close()
            candidate["_answer_specimen"] = {}

    def _activate_numeric_samples(
        self, profile_id: str | None, source_size: tuple[int, int], student_ref: str
    ) -> None:
        banks = (
            self.basic_recognizer.studio_numeric_bank,
            self.equipment_recognizer.studio_numeric_bank,
        )
        for bank in banks:
            bank.clear_user_templates()
            bank.clear_session_templates()
        if self.answer_samples is not None and profile_id is not None:
            samples = self.answer_samples.load_numeric(profile_id, source_size)
            try:
                for sample in samples:
                    for bank in banks:
                        bank.add_user_template(
                            sample.roi_name,
                            sample.digit,
                            sample.image,
                            sample_id=sample.sample_id,
                            validated=sample.validated,
                        )
            finally:
                self.answer_samples.close(samples)
        calibration = self.session_calibration
        if calibration is None or not calibration.bind_scope(profile_id, source_size):
            return
        for sample in calibration.numeric_samples(
            profile_id=profile_id,
            source_size=source_size,
            student_ref=student_ref,
        ):
            for bank in banks:
                bank.add_session_template(
                    sample.roi_name,
                    sample.digit,
                    sample.image,
                    sample_id=sample.sample_id,
                )

    def _add_session_numeric_sample(
        self,
        *,
        target: dict[str, Any],
        source_size: tuple[int, int],
        student_ref: str,
        field: str,
        value: int,
        cells: tuple[Image.Image, ...] | None,
        roi_names: tuple[str, ...],
        detail_source: str,
        conflict: bool = False,
    ) -> int:
        calibration = self.session_calibration
        if calibration is None:
            return 0
        return calibration.add_numeric(
            profile_id=target.get("profile_id"),
            source_size=source_size,
            student_ref=student_ref,
            field=field,
            value=value,
            cells=cells,
            roi_names=roi_names,
            detail_source=detail_source,
            detail_panel_verified=True,
            value_confirmed=True,
            conflict=conflict,
        )

    def _clear_active_session_templates(self) -> None:
        for recognizer_name in ("basic_recognizer", "equipment_recognizer"):
            recognizer = getattr(self, recognizer_name, None)
            bank = getattr(recognizer, "studio_numeric_bank", None)
            clear = getattr(bank, "clear_session_templates", None)
            if callable(clear):
                clear()

    @staticmethod
    def _numeric_spec(
        field: str, value: int
    ) -> tuple[str, str, tuple[str, ...]] | None:
        if field == "level":
            return (
                "student_level",
                "basic_student_level_studio_cells",
                (
                    "studentlevel_digit1",
                    "studentlevel_digit2",
                ),
            )
        if field == "weapon_level":
            return (
                "weapon_level",
                "basic_weapon_level_studio_cells",
                (
                    "weaponlevel_digit1",
                    "weaponlevel_digit2",
                ),
            )
        if field == "bond_rank":
            digits = len(str(value))
            rois = {
                1: ("affectionlevel_1digit_digit1",),
                2: ("affectionlevel_digit1", "affectionlevel_digit2"),
                3: (
                    "affectionlevel_3digit_digit1",
                    "affectionlevel_3digit_digit2",
                    "affectionlevel_3digit_digit3",
                ),
            }.get(digits)
            return (
                None
                if rois is None
                else (
                    "relationship_rank",
                    f"basic_relationship_rank_studio_{digits}_cells",
                    rois,
                )
            )
        if field in {"equip1_level", "equip2_level", "equip3_level"}:
            slot = int(field[5])
            return (
                "equipment_level",
                f"basic_equipment_{slot}_level_studio_cells",
                (
                    f"equip{slot}level_digit1",
                    f"equip{slot}level_digit2",
                ),
            )
        return None

    def train_user_answer(
        self,
        profile_id: str,
        candidate_id: str,
        specimen: dict[str, Any],
        payload: dict[str, Any],
        confirmed_fields: tuple[str, ...] = (),
    ) -> int:
        if self.answer_samples is None:
            return 0
        source_size = specimen.get("source_size")
        groups = specimen.get("numeric_groups")
        values = payload.get("values")
        if (
            not isinstance(source_size, tuple)
            or len(source_size) != 2
            or not isinstance(groups, dict)
            or not isinstance(values, dict)
        ):
            return 0
        saved = reused = quarantined = rejected = 0
        issues, blocked_fields = [], set()
        for field in (
            "level",
            "bond_rank",
            "weapon_level",
            "equip1_level",
            "equip2_level",
            "equip3_level",
        ):
            if field not in confirmed_fields:
                continue
            value = values.get(field)
            if not isinstance(value, int) or isinstance(value, bool):
                continue
            spec = self._numeric_spec(field, value)
            if spec is None:
                continue
            sample_field, group_name, roi_names = spec
            cells = groups.get(group_name)
            digits = str(value)
            if (
                not isinstance(cells, tuple)
                or len(cells) < len(digits)
                or len(roi_names) < len(digits)
            ):
                continue
            for cell, roi_name, digit in zip(cells, roi_names, digits):
                mask = source_digit_mask(cell, sample_field)
                try:
                    issue = numeric_mask_issue(mask, sample_field, roi_name)
                    if issue:
                        rejected += 1
                        issues.append({"field": field, "roi": roi_name, "reason": issue})
                        continue
                    banks = (self.basic_recognizer.studio_numeric_bank,
                             self.equipment_recognizer.studio_numeric_bank)
                    bank = banks[1] if sample_field == "equipment_level" else banks[0]
                    conflict = bank.sample_conflict(roi_name, digit, mask)
                    receipt = self.answer_samples.write_numeric(
                        profile_id,
                        source_size,
                        field=sample_field,
                        roi_name=roi_name,
                        digit=digit,
                        mask=mask,
                        candidate_id=candidate_id,
                        quarantine_reason=conflict,
                    )
                    if receipt.quarantined:
                        quarantined += int(receipt.created)
                        blocked_fields.add(field)
                        issues.append({"field": field, "roi": roi_name, "reason": conflict})
                        continue
                    for bank in banks:
                        bank.add_user_template(
                            roi_name, digit, mask, sample_id=receipt.sample_id, validated=True,
                        )
                    saved += int(receipt.created)
                    reused += int(not receipt.created)
                finally:
                    mask.close()
        specimen["_sample_training_report"] = {
            "sample_count": saved, "reused_count": reused, "quarantined_count": quarantined,
            "rejected_count": rejected, "blocked_fields": sorted(blocked_fields), "issues": issues,
        }
        return saved

    @staticmethod
    def _canonical_student_ref(identity: str) -> str:
        for student_id in student_meta.all_ids():
            for form_index in student_meta.form_indexes(student_id):
                template_stem = Path(
                    student_meta.template_path_for_form(student_id, form_index)
                ).stem
                if template_stem == identity:
                    return student_meta.format_form_ref(student_id, form_index)
        return identity

    @staticmethod
    def _report_student_feedback(
        progress: Callable[..., None],
        current: int,
        total: int | None,
        message: str,
        student_id: str,
        field: str,
        values: dict[str, Any],
    ) -> None:
        if not getattr(progress, "supports_feedback", False):
            return
        progress(
            current,
            total,
            message,
            {
                "student_id": student_id,
                "field": field,
                "values": values,
            },
        )

    def _capture_identified(self, target, cancel, *, max_attempts=2):
        trace = ScanContext.of(target).recognition_trace
        if trace is not None and trace.current:trace.current["student_id"] = None
        recovery = self._panel_recovery()
        attempts, entered = 0, False
        diagnostic_capture_attempts = 0
        self.last_identity_filter_evidence = None
        filter_attempts = []
        # N1 (1.0.1): the student the user named for this single scan replaces only the portrait match.
        selected = target.get("student_identity_override")
        self.last_selected_identity, selected_error = None, None
        while attempts < max_attempts:
            if cancel.is_set():
                raise ScannerError('cancelled', 'identity capture cancelled')
            trace = ScanContext.of(target).recognition_trace
            diagnostic_capture_attempts += 1
            if trace is not None:
                trace.stage('capture')
                if trace.current:trace.current['attempt'] = min(3,diagnostic_capture_attempts)
            frame = self.capture.wait_stable(target, cancel)
            try:
                state = (
                    self.entry_recovery.classify(frame)
                    if self.entry_recovery is not None
                    else recovery.recognizer.classify(frame)
                    if recovery is not None
                    else 'basic'
                )
                if recovery is not None:
                    recovery.state = state
                if state != 'basic':
                    frame.close()
                    if (
                        not entered
                        and attempts == 0
                        and selected is None  # N1: no entry input; the first list student may be another student
                        and ScanContext.of(target).first_student is not False
                        and self.entry_recovery is not None
                    ):
                        entered = True
                        self.entry_recovery.recover(target, cancel, state)
                        continue
                    raise ScannerError(
                        'panel_wrong_start', 'identity requires verified basic tab'
                    )
                attempts += 1
                if trace is not None:
                    trace.stage('identity')
                    getattr(self,"_diagnostic_capture",lambda frame:None)(frame)
                selection_kwargs = ({"selected_filters": target["student_identity_filters"]}
                                    if "student_identity_filters" in target else {})
                identity = self.identity_recognizer.identify(
                    frame,
                    self.matcher,
                    self.texture_region,
                    self._canonical_student_ref,
                    self.threshold,
                    self.margin,
                    **selection_kwargs,
                )
                filter_note = getattr(self.identity_recognizer, "last_filter_evidence", None)
                if isinstance(filter_note, dict) and filter_note:
                    filter_attempts.append(dict(filter_note))
                    self.last_identity_filter_evidence = {
                        **filter_note, "capture_attempts": list(filter_attempts),
                    }
                if selected is not None:
                    try:
                        identity, self.last_selected_identity = identity_override.selected_identity(
                            selected["student_id"], identity,
                            getattr(self.identity_recognizer, "last_attribute_observations", None) or {})
                    except ScannerError as error:
                        identity, selected_error = None, error
                if trace is not None:getattr(self,"_diagnostic_identity",lambda identity:None)(identity)
                if identity is not None:
                    return frame, identity
            except Exception:
                frame.close()
                raise
            frame.close()
            if attempts < max_attempts and cancel.wait(0.6):
                raise ScannerError('cancelled', 'identity retry cancelled')
        if selected_error is not None:
            raise selected_error  # N1: never identity_unconfirmed, which would become an unidentified card again
        raise ScannerError(
            'identity_unconfirmed',
            'student identity unresolved after bounded captures',
            details={"identity_prefilter": self.last_identity_filter_evidence},
        )

    def _panel_recovery(self):
        """The shared StudentPanelRecovery behind whichever panel menus are wired."""
        return (
            getattr(self.weapon_menu, "recovery", None)
            or getattr(self.equipment_menu, "recovery", None)
            or getattr(self.stat_menu, "recovery", None)
            or getattr(self.level_menu, "recovery", None)
            or getattr(self.star_menu, "recovery", None)
            or getattr(self.skill_menu, "recovery", None)
        )

    def _scan_current(
        self, target: dict[str, Any], cancel: Event, progress: Callable[..., None]
    ) -> list[dict[str, Any]] | RevisitedStudent:
        """identify -> basic reads -> panel fallbacks -> assemble, for the student on screen."""
        if cancel.is_set():
            return []
        progress(0, 4, "scanner.student.capture")
        frame, identity = self._capture_identified(target, cancel)
        if cancel.is_set():
            frame.close()
            return []
        seen = ScanContext.of(target).seen_students
        if seen:
            base, _ = student_meta.split_form_ref(identity.student_ref)
            if base in seen:
                frame.close()
                self._report_student_feedback(progress, 1, 4, "scanner.student.identify",
                                              identity.student_ref, "student_id", {})
                return RevisitedStudent(base, identity.student_ref)
        identity_shadow = None
        identity_filter = getattr(self, "last_identity_filter_evidence", None)
        if self.name_matcher is not None:
            try:
                if isinstance(identity_filter, dict):
                    identity_shadow = self.name_matcher.compare(
                        frame, identity,
                        allowed_student_refs=self.identity_recognizer.last_name_candidates,
                        prefilter_evidence=identity_filter,
                    )
                else:
                    identity_shadow = self.name_matcher.compare(frame, identity)
            except Exception:
                # Optional shadow evaluation must never break the production scan.
                identity_shadow = None
        crops = self._basic_crops(frame)
        fallback_evidence: list[dict[str, Any]] = []
        try:
            student_ref = identity.student_ref
            self._activate_numeric_samples(
                target.get("profile_id"),
                crops.source_size,
                student_ref,
            )
            progress(1, 4, "scanner.student.identify")
            if target.get("student_scan_mode") == "full":
                self._report_student_feedback(
                    progress,
                    1,
                    4,
                    "scanner.student.identify",
                    student_ref,
                    "student_id",
                    {},
                )
            if cancel.is_set():
                return []
            progress(2, 4, "scanner.student.basic_fields")
            target = ScanContext.of(target).replace(panel_student_ref=student_ref)
            observations, independent_weapon = self._read_growth_fields(
                crops, student_ref, target, cancel
            )
            fallback_evidence = self._resolve_weapon(
                observations, independent_weapon, target, cancel
            )
            self._resolve_equipment(
                crops, observations, student_ref, target, cancel, progress
            )
            answer_specimen = {
                "source_size": crops.source_size,
                "numeric_groups": self._numeric_groups(crops),
            }
            review_details = weapon_fallback_review_details(fallback_evidence, crops)
            if review_details:
                answer_specimen["fallback_review_details"] = review_details
        finally:
            crops.close()
        candidate = self._assemble_student(
            identity, student_ref, observations, fallback_evidence, answer_specimen,
            identity_shadow=identity_shadow,
            identity_filter=identity_filter,
        )
        progress(4, 4, "scanner.student.matched")
        return [candidate]

    def _basic_crops(self, frame: Image.Image) -> StudentBasicCropSet:
        """Verify the basic tab and cut every basic-screen crop; the frame is closed here."""
        try:
            recovery = self._panel_recovery()
            if recovery is not None:
                recovery.state = recovery.recognizer.classify(frame)
                if recovery.state != "basic":
                    raise ScannerError(
                        "panel_wrong_start",
                        "student reading requires verified basic tab",
                    )
            getattr(self,"_diagnostic_capture",lambda frame:None)(frame)
            crops = StudentBasicCropSet.from_frame(frame, self.regions)
            for key, region in self.potential_recognizer.regions["basic"].items():
                crops.images["potential_badge_" + key] = ratio_crop(frame, region)
            state_region = self.weapon_recognizer.regions.get(
                "basic_weapon_state_region"
            )
            if isinstance(state_region, dict):
                crops.images["basic_weapon_state_region"] = ratio_crop(
                    frame, state_region
                )
            crops.images["equipment_growth_button"] = ratio_crop(
                frame, self.equipment_controls.regions["equipment_button"]
            )
            return crops
        finally:
            frame.close()

    def _read_growth_fields(self, crops, student_ref, target, cancel):
        """Basic fields, then level/star/skill/potential with their own panel fallbacks, in that order."""
        observations = self.basic_recognizer.recognize(crops)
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
        independent_weapon = self.weapon_recognizer.read_state(
            crops.images.get("basic_weapon_state_region"),
            student_star=None,
        )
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

    def _resolve_weapon(
        self, observations, independent_weapon, target, cancel
    ) -> list[dict[str, Any]]:
        """Gate weapon fields by weapon state; open the weapon panel only for an equipped, unresolved weapon."""
        student_star = observations.get("student_star")
        observations["weapon_state"] = independent_weapon
        if (
            student_star is not None
            and student_star.confirmed
            and int(student_star.value) < 5
        ):
            observations["weapon_state"] = Observation(
                "no_weapon_system",
                1.0,
                "inferred",
                "student_star_gate",
                f"student_star={student_star.value}",
            )
        weapon_state = observations["weapon_state"]
        fields = ("weapon_level", "weapon_star")
        if weapon_state.confirmed and weapon_state.value != "weapon_equipped":
            for field in fields:
                observations[field] = Observation(
                    None,
                    weapon_state.confidence,
                    "skipped",
                    "basic_weapon_state_template",
                    f"state={weapon_state.value}",
                )
            return []
        if not (
            weapon_state.confirmed
            and weapon_state.value == "weapon_equipped"
            and not all(observations[field].confirmed for field in fields)
            and self.weapon_menu is not None
        ):
            return []
        unresolved_weapon = {
            field: observations[field]
            for field in fields
            if not observations[field].confirmed
        }
        observations.update(
            read_panel_fields(
                self.weapon_menu,
                "weapon",
                target,
                cancel,
                observations,
                fields,
                self.weapon_recognizer.recognize_menu,
                attempts=3,
            )
        )
        evidence = []
        for field, trigger in unresolved_weapon.items():
            result = observations.get(field)
            recovered = result is not None and result.confirmed
            evidence.append(
                {
                    "field": f"{field}_fallback",
                    "status": "ok" if recovered else "uncertain",
                    "source": "weapon_panel_fallback",
                    "confidence": result.confidence if result is not None else 0.0,
                    "note": (
                        f"trigger_status={trigger.status};trigger_source={trigger.source};"
                        f"trigger_confidence={trigger.confidence:.6f};"
                        f"trigger_note={trigger.note};result_source="
                        f"{result.source if result is not None else 'missing'}"
                    ),
                }
            )
        return evidence

    def _resolve_equipment(
        self, crops, observations, student_ref, target, cancel, progress
    ) -> None:
        """Basic equipment reads, then the equipment panel for unresolved slots (learning confirmed digits)."""
        equipment_observations, unresolved = self.equipment_recognizer.recognize(
            crops,
            student_ref=student_ref,
            student_level=(
                int(observations["level"].value)
                if observations.get("level") is not None
                and observations["level"].confirmed
                else None
            ),
            favorite_growth_active=self.equipment_controls.read_growth(
                crops.images.get("equipment_growth_button")
            ).value,
        )
        observations.update(equipment_observations)
        progress(3, 4, "scanner.student.equipment_fields")
        if not (
            unresolved
            and self.equipment_menu is not None
            and self.equipment_menu_recognizer is not None
        ):
            return
        self.equipment_recognizer.metrics.menu_captures += 1
        fallback = resolve_equipment_menu(
            self.equipment_menu,
            self.equipment_menu_recognizer,
            target,
            cancel,
            observations,
            unresolved,
        )
        observations.update(fallback)
        for slot in unresolved:
            learned = fallback.get(f"equip{slot}_level")
            if (
                slot <= 3
                and learned is not None
                and learned.confirmed
                and learned.source == "equipment_menu_digit"
            ):
                self._add_session_numeric_sample(
                    target=target,
                    source_size=crops.source_size,
                    student_ref=student_ref,
                    field="equipment_level",
                    value=int(learned.value),
                    cells=crops.cell_groups.get(
                        f"basic_equipment_{slot}_level_studio_cells"
                    ),
                    roi_names=(
                        f"equip{slot}level_digit1",
                        f"equip{slot}level_digit2",
                    ),
                    detail_source=learned.source,
                )

    @staticmethod
    def _evidence_rows(observations: dict[str, Observation]) -> list[dict[str, Any]]:
        return [
            {
                "field": field,
                "status": observation.status,
                "source": observation.source,
                "confidence": observation.confidence,
                "note": observation.note,
            }
            for field, observation in observations.items()
        ]

    def _portrait_evidence_note(self, student_ref: str, note: str) -> str:
        describe = getattr(getattr(self, "matcher", None), "evidence_note", None)
        if callable(describe):
            source = describe(student_ref)
            if isinstance(source, str) and source:
                return f"{note};{source}"
        return note

    def _assemble_student(
        self, identity, student_ref, observations, fallback_evidence, answer_specimen,
        identity_shadow=None,
        identity_filter=None,
    ) -> dict[str, Any]:
        kept = {
            field: observation
            for field, observation in observations.items()
            if observation.confirmed or observation.source == "panel_value_conflict"
        }
        values = {field: observation.value for field, observation in kept.items()}
        provenance = {"student_id": identity.source}
        provenance.update(
            {field: observation.source for field, observation in kept.items()}
        )
        evidence = [
            # N1 (1.0.1): a student the user named keeps an uncertain row until it is confirmed in review.
            identity_override.evidence_row(student_ref, getattr(self, "last_selected_identity", None) or {})
            if identity.source == identity_override.SOURCE else
            {
                "field": "student_id",
                "status": "ok",
                "source": identity.source,
                "confidence": identity.score,
                "note": self._portrait_evidence_note(student_ref, f"margin={identity.margin:.6f};form_ref={student_ref}"),
            }
        ]
        evidence.extend(self._evidence_rows(observations))
        evidence.extend(fallback_evidence)
        evidence.extend(
            self._evidence_rows(self.equipment_recognizer.last_binary_shadow)
        )
        evidence.extend(
            self._evidence_rows(self.equipment_recognizer.last_generated_binary_shadow)
        )
        evidence.extend(
            self._evidence_rows(self.equipment_recognizer.last_position_binary_shadow)
        )
        review_required = identity.source == identity_override.SOURCE or any(
            observation.status not in {"ok", "inferred", "skipped"}
            for observation in observations.values()
        )
        if identity_shadow is not None:
            evidence.append(identity_shadow)
        if isinstance(identity_filter, dict):
            evidence.append({
                "field": "student_id", "status": "ok",
                "source": "student_attribute_prefilter", "confidence": identity.score,
                "note": json.dumps(identity_filter, ensure_ascii=False, sort_keys=True),
            })
        return {
            "payload": {
                "version": 1,
                "student_id": student_ref,
                "values": values,
                "provenance": provenance,
            },
            "evidence": evidence,
            "review_required": review_required,
            "_answer_specimen": answer_specimen,
        }

    def _scan_with_forms(self, target, cancel, progress):
        rows = self._scan_current(target, cancel, progress)
        if isinstance(rows, RevisitedStudent):
            return rows
        if not rows or getattr(self, 'form_recovery', None) is None:
            return rows
        original = rows[0]
        original_ref = original['payload']['student_id']
        base, _ = student_meta.split_form_ref(original_ref)
        if not student_meta.is_multi_form(base) or base in (
            ScanContext.of(target).seen_students or ()
        ):
            return rows
        combat = {
            'combat_hp': ('hp', 4),
            'combat_atk': ('atk', 2),
            'combat_def': ('def', 1),
            'combat_heal': ('heal', 2),
        }

        def read_form(frame, identity):
            form_ref = identity.student_ref
            crops = StudentBasicCropSet.from_frame(frame, self.regions)
            try:
                observations = {
                    key: self.basic_recognizer.read_combat(
                        crops.cell_groups.get(f'basic_combat_{group}_digits'),
                        group,
                        minimum,
                    )
                    for key, (group, minimum) in combat.items()
                }
            finally:
                crops.close()
            # Shared growth values are safe; combat values and training specimens are not shared.
            payload = original['payload']
            values = {k: v for k, v in payload['values'].items() if k not in combat}
            provenance = {
                k: v for k, v in payload['provenance'].items() if k not in combat
            }
            provenance['student_id'] = 'student_form_verified'
            evidence = [
                dict(e)
                for e in original['evidence']
                if e['field'] not in {*combat, 'student_id'}
            ]
            evidence.append(
                dict(
                    field='student_id',
                    status='ok',
                    source='student_form_verified',
                    confidence=identity.score,
                    note=self._portrait_evidence_note(form_ref, f'form_ref={form_ref};margin={identity.margin:.6f}'),
                )
            )
            for key, observation in observations.items():
                if observation.confirmed:
                    values[key] = observation.value
                    provenance[key] = observation.source
                evidence.append(
                    dict(
                        field=key,
                        status=observation.status,
                        source=observation.source,
                        confidence=observation.confidence,
                        note=observation.note,
                    )
                )
            rows.append(
                dict(
                    payload=dict(
                        version=1,
                        student_id=form_ref,
                        values=values,
                        provenance=provenance,
                    ),
                    evidence=evidence,
                    review_required=original['review_required']
                    or any(not o.confirmed for o in observations.values()),
                )
            )

        trace = ScanContext.of(target).recognition_trace
        if trace is not None:trace.stage('forms')
        try:
            self.form_recovery.collect(
                target, cancel, original_ref, self._capture_identified, read_form
            )
        except Exception as exc:
            if trace is not None:trace.fail(exc)
            error = (
                exc
                if isinstance(exc, ScannerError)
                else ScannerError('form_read_failed', str(exc))
            )
            if (
                error.details.get('form_restored')
                and error.code
                in {
                    'form_unconfirmed',
                    'region_missing',
                    'form_read_failed',
                    'identity_unconfirmed',
                    'capture_failed',
                    'capture_timeout',
                }
                and not cancel.is_set()
            ):
                original['evidence'].append(
                    dict(
                        field='student_forms',
                        status='partial',
                        source='student_form_recovery',
                        confidence=0.0,
                        note=error.code + ';original form restored',
                    )
                )
                original['review_required'] = True
                return rows
            error.completed_candidates = rows
            raise error
        return rows

    def __call__(
        self, target: dict[str, Any], cancel: Event, progress: Callable[..., None]
    ) -> list[dict[str, Any]] | ScanBatchResult:
        if not cancel.is_set() and self._check_portrait_source is not None:
            self._check_portrait_source()
        target = ScanContext.of(target).replace(cancel=cancel)
        session_id = str(target.session_id or "standalone")
        generation = target.generation if target.generation is not None else 1
        self.session_calibration = SessionCalibrationStore(
            session_id,
            int(generation)
            if isinstance(generation, int) and not isinstance(generation, bool)
            else 1,
        )
        try:
            if target.get("student_scan_mode", "single") != "full":
                try:
                    return self._scan_with_forms(target, cancel, progress)
                except ScannerError as exc:
                    if not hasattr(exc, 'completed_candidates'):
                        raise
                    return ScanBatchResult(
                        exc.completed_candidates,
                        'cancelled'
                        if cancel.is_set() or exc.code == 'cancelled'
                        else 'failed',
                        exc,
                    )
            results: list[dict[str, Any]] = []
            self.last_roster_gate = None
            try:
                complete = self._scan_full(target, cancel, progress, results)
                gate = self.last_roster_gate
                return ScanBatchResult(
                    results,
                    "cancelled" if cancel.is_set() else "completed",
                    screen_state="unknown",
                    coverage_complete=complete,
                    roster_complete=bool(complete and gate is not None and gate.shows_every_owned),
                )
            except Exception as exc:
                trace = ScanContext.of(target).recognition_trace
                if trace is not None:trace.fail(exc)
                error = (
                    exc
                    if isinstance(exc, ScannerError)
                    else ScannerError("matcher_failed", str(exc))
                )
                return ScanBatchResult(
                    results,
                    "cancelled"
                    if cancel.is_set() or error.code == "cancelled"
                    else "failed",
                    error,
                )
        finally:
            self._clear_active_session_templates()
            if self.session_calibration is not None:
                self.session_calibration.close()
            self.session_calibration = None

    def _scan_full(self, target, cancel, progress, results) -> bool:
        """Walk the student list until the first student comes around again (True) or the walk stops."""
        click = getattr(self.capture, "click", None)
        if not callable(click):
            raise ScannerError(
                "input_unavailable", "full student scan requires click input"
            )
        self.last_roster_gate = self._roster_gate(target, cancel)
        walker = _StudentWalker(self.capture, click, target, cancel)
        seen: set[str] = set()
        previous_student_id: str | None = None
        for _index in range(500):
            if cancel.is_set():
                break
            scanned = self._scan_full_student(target, cancel, progress, results, seen)
            if scanned is None:
                break
            student_id, rows = scanned
            if student_id in seen:
                self._close_answer_specimens(rows)
                action = self._revisit(
                    walker, student_id, previous_student_id, progress, results
                )
                if action == "complete":
                    return True
                if action == "break":
                    break
                if action == "moved":
                    previous_student_id = student_id
                continue
            seen.add(student_id)
            previous_student_id = student_id
            results.extend(rows)
            if (getattr(progress, 'supports_feedback', False) and len(rows) == 1
                    and rows[0].get('payload', {}).get('student_id', '') is None):
                progress(len(results), None, "scanner.student.full.collected",
                         {"student_id": None, "outcome": "unidentified"})
            else:
                progress(len(results), None, "scanner.student.full.collected")
            if not walker.step():
                break
            progress(len(results), None, "scanner.student.full.navigating")
            if cancel.wait(0.45):
                break
        else:
            raise ScannerError(
                "navigation_limit", "student navigation budget exhausted"
            )
        return False

    def _roster_gate(self, target, cancel):
        """R-74 (CM 11-30 19:25): start on the student list and read it before the first student input.

        A full scan starts on the student list, or on the lobby with one press of its student-list button.
        A tab other than All or a lit filter marker refuses the scan (`student_list_filtered`), as does an
        unread tab or marker (`student_list_unread`); any other screen refuses it with no input
        (`student_list_required`). The reading also says whether the list shows every owned student.
        The lobby keeps moving, so its stable capture can time out; two plain frames that both read as the
        lobby then allow the press (gate 16 live, CM 12-01 11:00).
        Without entry recovery (fixtures) nothing is read and no roster is proven.
        """
        entry = getattr(self, 'entry_recovery', None)
        if entry is None:
            return None
        from core import student_list_gate

        def screen(stable=True):
            frame = self.capture.wait_stable(target, cancel) if stable else self.capture.capture(target, cancel=cancel)
            try:
                state = entry.classify(frame)
                return state, student_list_gate.read_list_gate(frame) if state == 'student_list' else None
            finally:
                frame.close()

        try:
            state, reading = screen()
        except ScannerError as exc:
            # Gate 16 live: started on the lobby, the first stable capture timed out (1.34 s, twice). Two plain
            # frames that both read as the lobby (its student-list button region) still allow the one press; the
            # list is then read from stable frames as before. Any other screen keeps the timeout and no input.
            if exc.code != 'capture_timeout' or not callable(getattr(self.capture, 'capture', None)):
                raise
            if screen(stable=False)[0] != 'lobby' or screen(stable=False)[0] != 'lobby':
                raise
            state, reading = 'lobby', None
        if state == 'lobby':
            entry.enter_list(target, cancel)
            state, reading = screen()
        if state != 'student_list':
            raise ScannerError('student_list_required',
                               'a full student scan starts from the student list or the lobby')
        if reading.unread:
            raise ScannerError('student_list_unread',
                               f'student list tab or filter marker unread ({reading.describe()})')
        if reading.filtered:
            raise ScannerError('student_list_filtered',
                               f'student list tab or filter can hide owned students ({reading.describe()})')
        return reading

    def _scan_full_student(self, target, cancel, progress, results, seen):
        """Scan the student on screen; (base student id, rows), or None when cancelled without a candidate."""
        current_progress = _CollectedProgress(progress, results)
        try:
            scanned = self._scan_with_forms(
                ScanContext.of(target).replace(
                    first_student=not seen, seen_students=tuple(seen)
                ),
                cancel,
                current_progress,
            )
        except ScannerError as exc:
            results.extend(getattr(exc, 'completed_candidates', []))
            raise
        if isinstance(scanned, RevisitedStudent):
            return scanned.base_id, []
        if not scanned:
            if cancel.is_set():
                return None
            raise ScannerError(
                "identity_unconfirmed", "student capture returned no candidate"
            )
        student_id = scanned[0].get("payload", {}).get("student_id")
        if not isinstance(student_id, str):
            self._close_answer_specimens(scanned)
            raise ScannerError(
                "matcher_failed", "student candidate identity is missing"
            )
        if any(
            e.get("field") == "student_id" and e.get("status") != "ok"
            for item in scanned
            for e in item.get("evidence", [])
        ):
            self._close_answer_specimens(scanned)
            raise ScannerError(
                "identity_unconfirmed", "student identity is not confirmed"
            )
        student_id, _form = student_meta.split_form_ref(student_id)
        return student_id, scanned

    def _still_on_student(self, walker, expected):
        # Inside the navigation grant, inspect Basic Info once, without entry
        # recovery or attribution to the previous diagnostic visit.
        context = ScanContext.of(walker.target).replace(first_student=False, recognition_trace=None)
        frame, identity = self._capture_identified(context, walker.cancel, max_attempts=1)
        try:
            return student_meta.split_form_ref(identity.student_ref)[0] == expected
        finally:
            frame.close()

    def _revisit(
        self, walker: "_StudentWalker", student_id, previous_student_id, progress, results
    ) -> str:
        """Decide what an already-seen student means: retry, reverse, completion or a plain move."""
        cancel = walker.cancel
        if student_id == previous_student_id and walker.pending_button_fallback:
            progress(len(results), None, "scanner.student.full.navigation_retry")
            if cancel.is_set():
                return "break"
            check = None
            if ScanContext.of(walker.target).input_sections is not None:
                check = lambda: self._still_on_student(walker, student_id)
            walker.retry_button(check)
            return "break" if cancel.wait(0.45) else "retried"
        if student_id == previous_student_id and walker.direction == "right":
            walker.direction = "left"
            progress(
                len(results),
                None,
                "scanner.student.full.navigation_reverse",
            )
            if not walker.step():
                return "break"
            return "break" if cancel.wait(0.45) else "reversed"
        if student_id == previous_student_id:
            raise ScannerError(
                "navigation_unconfirmed",
                "no movement after key/button; edge is not verified",
            )
        if walker.direction == "right":
            progress(
                len(results),
                len(results),
                "scanner.student.full.complete",
            )
            return "complete"
        if not walker.step():
            return "break"
        progress(len(results), None, "scanner.student.full.navigating")
        return "break" if cancel.wait(0.45) else "moved"


# Pre-C1 inventory evidence names, kept so old diagnostic JSON reads with current meaning.
