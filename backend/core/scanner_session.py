from __future__ import annotations

from concurrent.futures import Future, ThreadPoolExecutor
import base64
from copy import deepcopy
from dataclasses import dataclass, field
from io import BytesIO
import inspect
import json
from threading import Event, RLock, Timer
from typing import Any, Callable, Mapping, Protocol
from uuid import uuid4

from PIL import Image

from core.inventory_catalog import BY_KEY, CATALOG_REVISION, SCAN_PROFILES, canonical_resource_key
from core.repository_inventory import rebase_inventory_snapshot
from core.current_history import HistoryError, canonical_students
from core.scan_commit_history_context import ScanCommitHistoryContext
from core.scan_context import ScanContext
from core.scanner_pause_control import ScannerPauseControl
from core.student_fallback_evidence import attach_student_fallback_details, remove_student_crop_images
from core.repository_dto import ConfirmedStudent, InventorySnapshot, RepositoryDTOError, canonical_json
from core.student_relationship_review import relationship_inputs, inputs_to_wire


NON_REVIEW_EVIDENCE_STATUSES = {
    "ok", "inferred", "skipped", "verified", "deferred", "shadow",
}


# Entry fields that describe the scan, not the stored inventory (C1 X05).
from core import inventory_quantity_review as quantity_review

SCANNER_ONLY_ENTRY_FIELDS = frozenset({"inventory_scan_profile"}) | quantity_review.ENTRY_FIELDS


class ProgressSink(Protocol):
    """Matcher progress callback. ``supports_feedback`` sinks also take per-field feedback."""

    supports_feedback: bool

    def __call__(self, current: int, total: int | None, message_key: str,
                 feedback: Mapping[str, Any] | None = None) -> None: ...


class ScannerError(RuntimeError):
    def __init__(self, code: str, message: str, *, details: dict[str, Any] | None = None) -> None:
        super().__init__(message)
        self.code = code
        self.message = message
        self.details = details or {}


class RepositoryCommitPort(Protocol):
    def get_state(self, profile_id: str) -> dict[str, Any]: ...

    def update_students(
        self, profile_id: str, students: list[dict[str, Any]], expected_revision: int,
        idempotency_key: str, *, history_context: ScanCommitHistoryContext | None = None,
    ) -> dict[str, Any]: ...

    def update_inventory(
        self, profile_id: str, inventory: dict[str, Any], expected_revision: int,
        idempotency_key: str, *, history_context: ScanCommitHistoryContext | None = None,
    ) -> dict[str, Any]: ...


@dataclass(slots=True)
class ScanBatchResult:
    """Internal ownership handoff. Images never enter the protocol envelope."""

    candidates: list[dict[str, Any]]
    outcome: str = "completed"
    error: ScannerError | None = None
    screen_state: str = "unknown"
    coverage_complete: bool = False
    termination: dict[str, Any] | None = None
    # R-68 row 2: True only when the scan proved that its student list showed every
    # owned student (R-74: read before the first input as tab All, no filter, search
    # closed and yellow-dot-only off; the KR client reads off from plain paper where the
    # JP toggle sits, gate 17). Only then is an outfit the scan did not visit taken as
    # unowned; R-88 (3) adds the outfits the user answered unowned in an earlier review.
    roster_complete: bool = False


Matcher = Callable[[dict[str, Any], Event, Callable[..., None]], list[dict[str, Any]] | ScanBatchResult]
EventSink = Callable[[dict[str, Any]], None]
TacticalLobbyCommitter = Callable[[str, dict[str, Any], int, str], dict[str, Any]]
StudentValidator = Callable[[Mapping[str, Any], str | None, Mapping[int, int] | None], dict[str, Any]]
CandidateReviewHook = Callable[[str, str, str, dict[str, Any], dict[str, Any], str, bool, tuple[str, ...]], int | None]
InventoryIdentityAssignmentHook = Callable[
    [str | None, tuple[int, int], str, Image.Image, str, int, bool], str | None
]


@dataclass(slots=True)
class SessionCandidate:
    candidate_id: str
    session_id: str
    generation: int
    scan_kind: str
    payload: dict[str, Any]
    evidence: list[dict[str, Any]]
    review_required: bool
    revision: int = 1
    approved: bool = False
    audit: list[dict[str, Any]] = field(default_factory=list)
    validation_relationship_ranks: dict[int, int] = field(default_factory=dict)
    validation_relationship_unowned_ids: set[int] = field(default_factory=set)
    answer_specimen: dict[str, Any] = field(default_factory=dict, repr=False)
    identified_inventory_keys: tuple[str, ...] = field(default=(), repr=False)
    reconciliation_context: dict[str, Any] | None = field(default=None, repr=False)
    quantity_observations: dict[str, Any] | None = field(default=None, repr=False)
    # R-88 (3): outfit answers the user gave in this session (id -> rank, 0 = unowned), never inferred ones.
    user_relationship_answers: dict[int, int] = field(default_factory=dict, repr=False)

    def to_wire(self) -> dict[str, Any]:
        return {
            "candidate_id": self.candidate_id,
            "session_id": self.session_id,
            "generation": self.generation,
            "revision": self.revision,
            "scan_kind": self.scan_kind,
            "payload": deepcopy(self.payload),
            "evidence": deepcopy(self.evidence),
            "review_required": self.review_required,
            "approved": self.approved,
            "audit": deepcopy(self.audit),
        }


@dataclass(slots=True)
class _Session:
    session_id: str
    generation: int
    scan_kind: str
    target: dict[str, Any]
    profile_id: str | None = None
    student_scan_mode: str = "single"
    cancel: Event = field(default_factory=Event)
    sequence: int = 0
    terminal: str | None = None
    events: list[dict[str, Any]] = field(default_factory=list)
    candidates: dict[str, SessionCandidate] = field(default_factory=dict)
    future: Future[None] | None = None
    control: ScannerPauseControl | None = None
    restored_review: bool = False
    input_failure: dict[str, Any] | None = None
    include_diagnostics: bool = False
    input_sections: Any = None
    recognition_trace: Any = None
    inventory_preparation: Any = None
    inventory_selection: Any = None
    recognition_candidate_ids: dict[str, str | None] = field(default_factory=dict)
    termination: dict[str, Any] | None = None
    # R-89: `inventory_events_version: 1` (no pressing, `input_finished` once, `slot_read` per slot).
    inventory_events_version: int | None = None
    input_finished_sent: bool = False
    # ㉕-b S4 (user 0.99.0): candidate id -> the revision a durable commit saved. A family edit elsewhere leaves a
    # candidate that is still at that revision as saved and approved (_refresh_reconciliation).
    committed_revisions: dict[str, int] = field(default_factory=dict)


@dataclass(frozen=True, slots=True)
class _FrozenCurrentCommit:
    public_request_json: str
    bucket: str
    current_json: str
    context: ScanCommitHistoryContext


def _overlay_student(saved: dict[str, Any] | None, scanned: dict[str, Any]) -> dict[str, Any]:
    """The saved confirmed record with the applied candidate laid over it (AW-64).

    Every value the candidate carries replaces the saved one, a value read, corrected or deliberately cleared to null in
    the review alike. A value it does not carry (an observation skipped or set aside, per-form stats the scan never
    reads) keeps the saved one, as the review promises ("the rest stays as it is"). Provenance follows its value.
    """
    if saved is None:
        return scanned
    provenance = {key: source for key, source in (saved.get("provenance") or {}).items()
                  if key not in scanned["values"]}
    provenance.update(scanned.get("provenance") or {})
    merged = {"version": scanned["version"], "student_id": scanned["student_id"],
              "values": {**saved["values"], **scanned["values"]}}
    if provenance:
        merged["provenance"] = provenance
    return merged


@dataclass(slots=True)
class _CurrentCommitReceipt:
    public_request_json: str
    request: _FrozenCurrentCommit | None
    response_json: str | None = None
    in_flight: bool = False


class ScannerSessionService:
    """Headless scanner lifecycle, independent from UI and Windows imports."""

    def __init__(
        self,
        *,
        target_provider: Callable[[], list[dict[str, Any]]],
        student_matcher: Matcher,
        inventory_matcher: Matcher,
        tactical_lobby_matcher: Matcher | None = None,
        tactical_lobby_committer: TacticalLobbyCommitter | None = None,
        repository: RepositoryCommitPort,
        asset_status: Callable[[], dict[str, Any]],
        event_sink: EventSink | None = None,
        id_factory: Callable[[], str] | None = None,
        executor: ThreadPoolExecutor | None = None,
        student_validator: StudentValidator | None = None,
        candidate_review_hook: CandidateReviewHook | None = None,
        inventory_identity_assignment_hook: InventoryIdentityAssignmentHook | None = None,
        resource_close_hook: Callable[[], None] | None = None,
        report_context: Callable[[dict], dict] | None = None,
        inventory_preflight=None,
    ) -> None:
        self._repository = repository
        self._event_sink = event_sink or (lambda _event: None)
        self._id_factory = id_factory or (lambda: uuid4().hex)
        self._executor = executor or ThreadPoolExecutor(max_workers=1, thread_name_prefix="scanner")
        self._student_validator = student_validator
        self._reconciler = None
        self._owns_executor = executor is None
        self._lock = RLock()
        self._generation = 0
        self._active: _Session | None = None
        self._detail_cancel = None
        self._detail_job = None
        self._sessions: dict[str, _Session] = {}
        self._current_commits: dict[tuple[str, str], _CurrentCommitReceipt] = {}
        self._deferred_commits: dict[tuple[str, str], tuple[str, dict]] = {}
        self.bind_capture(target_provider=target_provider, student_matcher=student_matcher,
                          inventory_matcher=inventory_matcher, tactical_lobby_matcher=tactical_lobby_matcher,
                          tactical_lobby_committer=tactical_lobby_committer, asset_status=asset_status,
                          candidate_review_hook=candidate_review_hook, inventory_identity_assignment_hook=inventory_identity_assignment_hook,
                          resource_close_hook=resource_close_hook, report_context=report_context,
                          inventory_preflight=inventory_preflight)

    def bind_capture(self, *, target_provider, student_matcher, inventory_matcher, asset_status,
                     tactical_lobby_matcher=None, tactical_lobby_committer=None, candidate_review_hook=None,
                     inventory_identity_assignment_hook=None, resource_close_hook=None, report_context=None,
                     inventory_preflight=None):
        """Attach native capture to the same owner that restored saved review sessions."""
        with self._lock:
            self._target_provider = target_provider
            self._inventory_preflight = inventory_preflight
            self._matchers = {"student": student_matcher, "inventory": inventory_matcher}
            if tactical_lobby_matcher is not None:
                self._matchers["tactical_lobby"] = tactical_lobby_matcher
            self._tactical_lobby_committer = tactical_lobby_committer
            self._asset_status = asset_status
            self._candidate_review_hook = candidate_review_hook
            self._inventory_identity_assignment_hook = inventory_identity_assignment_hook
            self._resource_close_hook = resource_close_hook
            self._report_context = report_context or (lambda _target: {})

    def release_capture(self) -> None:
        """R-102: give up the native runtime and keep every scan session (CM 2026-12-04 00:50).

        Preparation replaces the catalog the runtime was built on. Sessions, candidates and their
        reviews stay, and saving needs no runtime. A running or paused scan keeps its runtime
        (scanner_busy). A live detail read is cancelled, and the old resources close on the scanner
        worker after it, never under it. Capture calls answer asset_manifest_invalid until
        bind_capture attaches a runtime built on the new catalog to this same owner; a review made
        before that keeps no answer sample, as on a cold-start review.
        """
        def unavailable(*_args, **_kwargs):
            raise ScannerError('asset_manifest_invalid', 'required recognition catalog is not prepared')

        with self._lock:
            if self._active is not None and self._active.terminal is None:
                raise ScannerError('scanner_busy', 'another scanner session is active')
            if self._detail_cancel is not None:
                self._detail_cancel.set()
            close = self._resource_close_hook
            self._target_provider = unavailable
            self._inventory_preflight = None
            self._matchers = {kind: unavailable for kind in self._matchers}
            self._asset_status = unavailable
            self._candidate_review_hook = None
            self._inventory_identity_assignment_hook = None
            self._resource_close_hook = None
            self._report_context = lambda _target: {}
            # The tactical lobby committer writes the repository only, so saving still works.
        if close is None:
            return
        try:
            closing = self._executor.submit(close)
        except RuntimeError:  # the worker already shut down, so nothing can still be reading
            close()
        else:
            closing.result()

    def targets(self) -> list[dict[str, Any]]:
        targets = self._target_provider()
        if not isinstance(targets, list) or any(not isinstance(item, dict) for item in targets):
            raise ScannerError("target_provider_failed", "target provider returned invalid data")
        return deepcopy(targets)

    def recognition_status(self) -> dict[str, Any]:
        value = self._asset_status()
        if not isinstance(value, dict):
            raise ScannerError("asset_catalog_failed", "asset status must be an object")
        return deepcopy(value)

    def set_event_sink(self, event_sink: EventSink) -> None:
        with self._lock:
            if self._active is not None and self._active.terminal is None:
                raise ScannerError("scanner_busy", "cannot replace event sink during a session")
            self._event_sink = event_sink

    def start(
        self,
        scan_kind: str,
        target_id: str,
        profile_id: str | None = None,
        student_scan_mode: str = "single",
        inventory_scan_profile: str | None = None,
        student_identity_filters: dict[str, str | None] | None = None,
        *, include_diagnostics: bool = False, input_policy: str | None = None, resume_effect_version: int | None = None,
        inventory_events_version: int | None = None,
        student_identity_override: dict[str, str] | None = None,
    ) -> dict[str, Any]:
        from core.cooperative_input import POLICY
        from core.scanner_session_input import SESSION_POLICY
        if inventory_events_version is not None and (type(inventory_events_version) is not int
                                                     or inventory_events_version != 1 or scan_kind != 'inventory'):
            raise ScannerError('invalid_payload', 'inventory events version 1 is only for inventory scans')
        if resume_effect_version is not None and (type(resume_effect_version) is not int or resume_effect_version != 1
                or input_policy not in (POLICY, SESSION_POLICY) or scan_kind not in {'student', 'inventory'}):
            raise ScannerError('invalid_payload', 'unsupported resume effect negotiation')
        if input_policy == SESSION_POLICY and resume_effect_version != 1:
            raise ScannerError('invalid_payload', 'session input requires resume effect version 1')
        if input_policy is not None and input_policy not in (POLICY, SESSION_POLICY):
            raise ScannerError('invalid_payload', 'unsupported input policy')
        if type(include_diagnostics) is not bool:
            raise ScannerError('invalid_payload', 'include_diagnostics must be a boolean')
        if scan_kind not in self._matchers:
            raise ScannerError("invalid_payload", "scan_kind must be student, inventory, or tactical_lobby")
        target = next((item for item in self.targets() if item.get("target_id") == target_id), None)
        if target is None:
            raise ScannerError("target_not_found", "capture target was not found")
        if student_scan_mode not in {"single", "full"}:
            raise ScannerError("invalid_payload", "student_scan_mode must be single or full")
        if inventory_scan_profile is not None and inventory_scan_profile not in SCAN_PROFILES:
            raise ScannerError("invalid_payload", "inventory_scan_profile is not supported")
        if scan_kind != "inventory" and inventory_scan_profile is not None:
            raise ScannerError("invalid_payload", "inventory_scan_profile is only valid for inventory scans")
        if student_identity_filters is not None:
            if scan_kind != "student":
                raise ScannerError("invalid_payload", "student_identity_filters is only valid for student scans")
            from core.student_attribute_filter import selected_filter_payload
            try:
                target["student_identity_filters"] = selected_filter_payload(student_identity_filters)
            except ValueError as exc:
                raise ScannerError("invalid_payload", str(exc)) from exc
        else:
            # Target discovery is not a trusted source of user selections.
            target.pop("student_identity_filters", None)
        if student_identity_override is not None:
            # N1 (1.0.1): one named student, for a single student scan without filters; refused before game input.
            if scan_kind != "student" or student_scan_mode != "single" or student_identity_filters is not None:
                raise ScannerError("invalid_payload",
                                   "student_identity_override needs a single student scan without filters")
            from core.student_identity_override import override_payload
            target["student_identity_override"] = {"student_id": override_payload(student_identity_override)}
        else:
            # Target discovery is not a trusted source of a named student either.
            target.pop("student_identity_override", None)
        target["student_scan_mode"] = student_scan_mode if scan_kind == "student" else "single"
        target["profile_id"] = profile_id
        if inventory_scan_profile is not None:
            target["inventory_scan_profile"] = inventory_scan_profile
        with self._lock:
            if self._detail_cancel is not None or (self._active is not None and self._active.terminal is None):
                raise ScannerError("scanner_busy", "another scanner session is active")
            if scan_kind in ('student', 'inventory'):
                size_check = getattr(self._target_provider, 'check_scan_resolution', None)
                if callable(size_check):
                    size_check(target)
            if scan_kind == "inventory" and self._inventory_preflight is not None:
                self._inventory_preflight(target)
            self._generation += 1
            session = _Session(
                self._id_factory(), self._generation, scan_kind, target, profile_id,
                student_scan_mode if scan_kind == "student" else "single",
            )
            for previous in self._sessions.values():
                if previous.recognition_trace is not None:
                    previous.recognition_trace.release()
            if scan_kind == "student":
                from core.recognition_diagnostics import RecognitionTrace
                session.recognition_trace = RecognitionTrace(session.generation)
            if scan_kind == "inventory":
                from core.inventory_preparation_diagnostics import InventoryPreparationTrace
                session.inventory_preparation = InventoryPreparationTrace(session.generation)
                from core.inventory_selection_diagnostics import InventorySelectionTrace
                session.inventory_selection = InventorySelectionTrace(target.get("inventory_scan_profile"))
            self._active = session
            session.include_diagnostics = include_diagnostics
            session.inventory_events_version = inventory_events_version
            session.control = ScannerPauseControl(
                self._lock, session.cancel,
                lambda kind, payload: self._emit_unchecked(session, kind, payload),
                cooperative=input_policy is not None, resume_effect_version=resume_effect_version,
                terminal_error_codes={'input_focus_changed', 'input_geometry_changed'} if scan_kind == 'student' else (),
                selection_trace=session.inventory_selection,
            )
            if input_policy == SESSION_POLICY:
                from core.scanner_session_input import SessionInput
                matcher = self._matchers[scan_kind]
                if scan_kind == 'student':
                    recognizer = getattr(matcher, 'entry_recovery', None)
                else:
                    recognizer = getattr(getattr(matcher, 'detail_recovery', None), 'recognizer', None)
                session.input_sections = SessionInput(session.control, getattr(recognizer, 'classify', None))
                session.control.session_input = session.input_sections
            elif input_policy is not None:
                from core.cooperative_input import InputSections
                session.input_sections = InputSections(
                    lambda kind, payload: self._emit_unchecked(session, kind, payload),
                    session.control.pause, lock=self._lock, cancel=session.cancel)
            self._sessions[session.session_id] = session
            # The session is registered before the worker can publish its first event.
            session.future = self._executor.submit(self._run, session)
            result = {
                "session_id": session.session_id,
                "generation": session.generation,
                "scan_kind": session.scan_kind,
            }
            if input_policy is not None:
                result["input_policy"] = input_policy
            if resume_effect_version is not None:
                result["resume_effect_version"] = resume_effect_version
            if inventory_events_version is not None:
                result["inventory_events_version"] = inventory_events_version
            if scan_kind == "student":
                result["student_scan_mode"] = session.student_scan_mode
            return result

    def cancel(self, session_id: str, generation: int) -> dict[str, Any]:
        session = self._session(session_id, generation)
        with self._lock:
            already_terminal = session.terminal is not None
            session.cancel.set()
            if session.input_sections is not None:
                session.input_sections.cancel()
            session.control.wake()
            return {"accepted": not already_terminal, "terminal": session.terminal}

    def pause(self, session_id: str, generation: int) -> dict[str, Any]:
        session = self._session(session_id, generation)
        with self._lock:
            receipt = session.control.pause()
            if receipt['accepted'] and session.input_sections is not None and session.control.session_input is None:
                session.input_sections.revoke('interrupted', 'user')
            return receipt

    def input_answer(self, session_id, generation, lease_id, decision):
        with self._lock:
            session = self._sessions.get(session_id)
            if session is None:
                return {'accepted':False,'state':None,'reason':'unknown_session'}
            if session.generation != generation:
                return {'accepted':False,'state':None,'reason':'stale_generation'}
            if session.input_sections is None or session.control.session_input is not None:
                return {'accepted':False,'state':None,'reason':'policy_not_enabled'}
            return session.input_sections.answer(lease_id, decision)

    def input_response_queued(self, payload):
        with self._lock:
            session = self._sessions.get(payload.get('session_id'))
            if (session is not None and session.generation == payload.get('generation')
                    and session.input_sections is not None and session.control.session_input is None):
                session.input_sections.response_queued(payload.get('lease_id'))

    def resume(self, session_id: str, generation: int) -> dict[str, Any]:
        session = self._session(session_id, generation)
        if session.control.wire()['control_state'] != 'paused':
            return session.control.wire()
        diagnose = getattr(self._target_provider, 'diagnose', None)
        if callable(diagnose):
            ready = diagnose(session.target).get('status') == 'ready'
        else:
            ready = any(t.get('target_id') == session.target['target_id'] and t.get('status') == 'ready'
                        for t in self.targets())
        return session.control.resume(ready)

    def snapshot(self, session_id: str, generation: int, *, include_diagnostics: bool = False) -> dict[str, Any]:
        if type(include_diagnostics) is not bool:
            raise ScannerError('invalid_payload', 'include_diagnostics must be a boolean')
        session = self._session(session_id, generation)
        with self._lock:
            section = session.input_sections.snapshot() if session.input_sections is not None else None
            result = {
                "session_id": session.session_id,
                "generation": session.generation,
                "scan_kind": session.scan_kind,
                "last_sequence": session.sequence,
                "terminal": session.terminal,
                "control_state": session.control.state,
                "reason": session.control.reason,
                "events": deepcopy(session.events),
                "candidates": [item.to_wire() for item in session.candidates.values()],
            }
            if session.input_sections is not None:
                from core.cooperative_input import POLICY
                policy = getattr(session.input_sections, 'policy', POLICY)
                result.update(input_policy=policy, input_section=section)
                if include_diagnostics and session.control.session_input is not None:
                    result['input_control_diagnostics'] = session.control.session_input.diagnostics()
            if session.control.resume_effect_version is not None:
                result['resume_effect_version'] = session.control.resume_effect_version
                result.update(session.control.effect_wire())
            if session.inventory_events_version is not None:
                result['inventory_events_version'] = session.inventory_events_version
            if include_diagnostics and session.scan_kind == 'student' and session.terminal is not None:
                from core.scanner_diagnostics import summary_termination
                result['termination'] = deepcopy(session.termination) if session.termination is not None else summary_termination(
                    result['candidates'], mode=session.student_scan_mode, outcome=session.terminal,
                    restored=session.restored_review)
            if include_diagnostics and session.input_failure is not None:
                result['input_failure'] = deepcopy(session.input_failure)
            return result

    def candidate(self, session_id: str, generation: int, candidate_id: str) -> dict[str, Any]:
        session = self._session(session_id, generation)
        with self._lock:
            item = session.candidates.get(candidate_id)
            if item is None:
                raise ScannerError("candidate_not_found", "scanner candidate was not found")
            return item.to_wire()

    def quantity_crop(self, session_id, generation, candidate_id, revision, slot):
        from core.inventory_quantity_reader import quantity_roi
        with self._lock:
            session = self._sessions.get(session_id)
            if session is None:
                raise ScannerError('quantity_crop_unavailable', 'capture session unavailable')
            if generation != session.generation or generation != self._generation:
                raise ScannerError('stale_generation', 'capture generation changed')
            item = session.candidates.get(candidate_id)
            if item is None:
                raise ScannerError('candidate_not_found', 'candidate unavailable')
            if item.revision != revision:
                raise ScannerError('candidate_revision_conflict', 'candidate changed')
            if item.scan_kind != 'inventory' or item.approved or revision != 1:
                raise ScannerError('quantity_crop_unavailable', 'original observation unavailable')
            if not any(row.get('observed_slot') == slot and row.get('item_id')
                       for row in item.payload.get('entries', ())):
                raise ScannerError('slot_not_found', 'identified slot unavailable')
            crop = item.answer_specimen.get('slot_crops', {}).get(slot)
            if not isinstance(crop, Image.Image):
                raise ScannerError('quantity_crop_unavailable', 'quantity observation unavailable')
            left, top, right, bottom = quantity_roi(crop.size)
            if right <= left or bottom <= top:
                raise ScannerError('quantity_crop_unavailable', 'empty quantity observation')
            if right - left > 512 or bottom - top > 128:
                raise ScannerError('quantity_crop_too_large', 'quantity strip exceeds dimensions')
            with crop.crop((left, top, right, bottom)) as strip, BytesIO() as stream:
                strip.save(stream, format='PNG')
                if stream.tell() > 65536:
                    raise ScannerError('quantity_crop_too_large', 'quantity strip exceeds byte limit')
                return dict(candidate_id=candidate_id, candidate_revision=revision, observed_slot=slot,
                            resolution=dict(width=strip.width, height=strip.height),
                            crop_png_base64=base64.b64encode(stream.getvalue()).decode('ascii'))

    def unresolved_slots(
        self, session_id: str, generation: int, candidate_id: str,
    ) -> dict[str, Any]:
        session = self._session(session_id, generation)
        with self._lock:
            item = session.candidates.get(candidate_id)
            if item is None:
                raise ScannerError("candidate_not_found", "scanner candidate was not found")
            if item.scan_kind != "inventory":
                raise ScannerError("invalid_candidate", "unresolved slots are only available for inventory candidates")
            return {
                "candidate_id": item.candidate_id,
                "candidate_revision": item.revision,
                "slots": self._unresolved_slots_wire(item),
            }

    def read_inventory_detail(self, session_id, generation, candidate_id, revision, slot, check_id=None):
        session = self._session(session_id, generation)
        key = (session_id, generation, candidate_id, revision, slot)
        with self._lock:
            item = session.candidates.get(candidate_id)
            if not item or item.revision != revision or item.approved:
                raise ScannerError('candidate_revision_conflict', 'inventory candidate changed')
            if check_id is not None:
                if self._detail_job is None or self._detail_job[:2] != (key, check_id):
                    raise ScannerError('unresolved_slot_not_found', 'detail request expired')
                if self._detail_job[3].is_set():
                    raise ScannerError('cancelled', 'inventory detail check cancelled')
                future = self._detail_job[2]
                if not future.done():
                    return {'check_id': check_id}
                identity = future.result()
                if any(row.get('item_id') == identity for row in item.payload['entries']):
                    raise ScannerError('identity_conflict', 'detail identity already belongs to another slot')
                return {'identity': identity}
            if self._detail_cancel is not None or (self._active and self._active.terminal is None):
                raise ScannerError('scanner_busy', 'another scanner operation is active')
            meta = item.answer_specimen.get('unresolved_slots', {}).get(slot, {})
            crop = item.answer_specimen.get('slot_crops', {}).get(slot)
            reader = getattr(self._matchers['inventory'], 'review_detail', None)
            if (not meta.get('detail_available') or not isinstance(crop, Image.Image) or not reader
                    or (session.input_sections is not None and session.control.session_input is None)
                    or session.restored_review):
                raise ScannerError('unresolved_slot_not_found', 'live detail is unavailable for this slot')
            from core.inventory_order_review import review_art
            alternatives = [review_art(other) for pos, other in item.answer_specimen['slot_crops'].items()
                            if pos != slot and isinstance(other, Image.Image)]
            cancel = Event()
            self._detail_cancel = cancel
            source_size = item.answer_specimen['source_size']
            # Serialize native capture and resource teardown on the scanner worker.
            def read(saved):
                with saved:
                    if cancel.is_set():
                        raise ScannerError('cancelled', 'inventory detail check cancelled')
                    target = next((t for t in self.targets() if t['target_id'] == session.target.get('target_id')), None)
                    if target is None:
                        raise ScannerError('target_not_found', 'original game window was not found')
                    target['profile_id'] = session.profile_id
                    identity = reader(target, cancel, meta['profile'], slot, saved, source_size, alternatives)
                    if cancel.is_set():
                        raise ScannerError('cancelled', 'inventory detail check cancelled')
                    return identity
            saved = crop.copy()
            try:
                future = self._executor.submit(read, saved)
            except BaseException:
                saved.close()
                self._detail_cancel = None
                raise
            check_id = uuid4().hex
            self._detail_job = (key, check_id, future, cancel)
            timer = Timer(90, cancel.set)
            timer.daemon = True
            timer.start()
            def release(completed):
                timer.cancel()
                if completed.cancelled():
                    saved.close()
                with self._lock:
                    if self._detail_cancel is cancel:
                        self._detail_cancel = None
            future.add_done_callback(release)
            return {'check_id': check_id}

    def cancel_inventory_detail(self, session_id, generation, check_id):
        with self._lock:
            job = self._detail_job
            if job is None or job[0][:2] != (session_id, generation) or job[1] != check_id:
                raise ScannerError('unresolved_slot_not_found', 'detail request expired')
            active = not job[2].done()
            if active:
                job[3].set()
            return {'check_id': check_id, 'cancel_requested': active}

    def assign_inventory_identity(
        self,
        session_id: str,
        generation: int,
        candidate_id: str,
        expected_candidate_revision: int,
        slot: int,
        identity: str,
        persist: bool,
    ) -> dict[str, Any]:
        session = self._session(session_id, generation)
        with self._lock:
            item = session.candidates.get(candidate_id)
            if item is None:
                raise ScannerError("candidate_not_found", "scanner candidate was not found")
            if item.revision != expected_candidate_revision:
                raise ScannerError("candidate_revision_conflict", "candidate revision is stale")
            if item.scan_kind != "inventory":
                raise ScannerError("invalid_candidate", "identity assignment requires an inventory candidate")
            unresolved = item.answer_specimen.get("unresolved_slots")
            slot_crops = item.answer_specimen.get("slot_crops")
            source_size = item.answer_specimen.get("source_size")
            if (not isinstance(unresolved, dict) or slot not in unresolved
                    or not isinstance(slot_crops, dict) or not isinstance(slot_crops.get(slot), Image.Image)
                    or not isinstance(source_size, tuple) or len(source_size) != 2):
                raise ScannerError("unresolved_slot_not_found", "unresolved inventory slot was not found")
            metadata = unresolved[slot]
            profile = metadata.get("profile") if isinstance(metadata, dict) else None
            row = BY_KEY.get(canonical_resource_key(identity))
            if not isinstance(profile, str) or row is None or row.profile_id != profile:
                raise ScannerError("invalid_identity", "identity is not part of the unresolved slot profile")
            entries = item.payload.get("entries")
            if not isinstance(entries, list):
                raise ScannerError("invalid_candidate", "inventory candidate entries are invalid")
            if any(entry.get("item_id") == row.item_id for entry in entries if isinstance(entry, dict)):
                raise ScannerError("identity_conflict", "identity is already present in this candidate")
            if self._inventory_identity_assignment_hook is None:
                raise ScannerError("assignment_unavailable", "inventory identity assignment is unavailable")
            try:
                sample_id = self._inventory_identity_assignment_hook(
                    session.profile_id, source_size, row.item_id, slot_crops[slot],
                    item.candidate_id, slot, persist,
                )
            except (OSError, ValueError) as exc:
                raise ScannerError("sample_storage_failed", str(exc)) from exc

            entries.append({
                "key": row.resource_key,
                "quantity": None,
                "item_id": row.item_id,
                "name": row.display_name,
                "observed_slot": slot,
                "profile_id": profile,
                "inventory_scan_profile": profile,
                **(metadata.get('quantity_review') or quantity_review.project({})),
            })
            self._remember_inventory_keys(item, item.payload)
            if item.quantity_observations is not None:
                item.quantity_observations['entries'].append(deepcopy(entries[-1]))
            else:
                item.quantity_observations = deepcopy(item.payload)
            item.evidence = [
                evidence for evidence in item.evidence
                if not (isinstance(evidence, dict) and evidence.get("field") == f"slots[{slot}]")
            ]
            item.evidence.extend([
                {"field": f"entries[{slot}].item_id", "status": "verified", "source": "user_label",
                 "confidence": 1.0, "note": "identity assigned by user"},
                {"field": f"entries[{slot}].quantity", "status": "deferred", "source": "user_label",
                 "confidence": None, "note": ("original grid quantity awaits user confirmation"
                    if 'quantity_review' in metadata else "identity assignment does not infer quantity")},
            ])
            unresolved.pop(slot)
            if unresolved and item.answer_specimen.get('order_review_enabled'):
                from core.inventory_catalog import CATALOG
                from core.inventory_order_review import order_choices
                order = {r.item_id: r.order_index for r in CATALOG if r.profile_id == profile}
                remaining = order_choices(order, entries, unresolved)
                for pos, info in unresolved.items():
                    info.pop('order_choices', None)
                    if pos in remaining:
                        info['order_choices'] = remaining[pos]
            assigned_slots = item.answer_specimen.setdefault("assigned_slots", set())
            if not isinstance(assigned_slots, set):
                raise ScannerError("invalid_candidate", "inventory assignment specimen is invalid")
            assigned_slots.add(slot)
            item.audit.append({
                "from_revision": item.revision,
                "source": "user_identity_assignment",
                "slot": slot,
                "identity": row.item_id,
                "persistence": "user_confirmed" if persist else "session",
                **({"sample_id": sample_id} if sample_id is not None else {}),
            })
            item.revision += 1
            item.approved = False
            item.review_required = True
            return {
                "candidate": item.to_wire(),
                "candidate_revision": item.revision,
                "slots": self._unresolved_slots_wire(item),
            }

    @staticmethod
    def _unresolved_slots_wire(item: SessionCandidate) -> list[dict[str, Any]]:
        unresolved = item.answer_specimen.get("unresolved_slots")
        crops = item.answer_specimen.get("slot_crops")
        source_size = item.answer_specimen.get("source_size")
        if not isinstance(unresolved, dict) or not isinstance(crops, dict):
            return []
        resolution = (
            {"width": source_size[0], "height": source_size[1]}
            if isinstance(source_size, tuple) and len(source_size) == 2 else None
        )
        result = []
        for slot in sorted(unresolved):
            metadata = unresolved[slot]
            crop = crops.get(slot)
            if not isinstance(slot, int) or not isinstance(metadata, dict) or not isinstance(crop, Image.Image):
                continue
            buffer = BytesIO()
            crop.save(buffer, format="PNG")
            row = {
                "slot": slot,
                "profile": metadata.get("profile"),
                "resolution": resolution,
                "crop_png_base64": base64.b64encode(buffer.getvalue()).decode("ascii"),
                "candidates": deepcopy(metadata.get("candidates", [])),
                **({"detail_available": True} if metadata.get("detail_available") else {}),
            }
            choices = metadata.get("order_choices")
            if choices:
                row["order_choices"] = list(choices)
                if row["profile"] == "equipment" and len(choices) == 1:
                    row["order_proposal"] = {"item_id": choices[0], "source": "catalog_order"}
            result.append(row)
        return result

    def revalidate(
        self, session_id: str, generation: int, candidate_id: str,
        expected_candidate_revision: int,
        relationship_ranks: Mapping[int, int] | None = None,
        relationship_unowned_ids: list[int] | None = None,
    ) -> dict[str, Any]:
        session = self._session(session_id, generation)
        with self._lock:
            item = session.candidates.get(candidate_id)
            if item is None:
                raise ScannerError("candidate_not_found", "scanner candidate was not found")
            if item.revision != expected_candidate_revision:
                raise ScannerError("candidate_revision_conflict", "candidate revision is stale")
            if item.scan_kind != "student" or self._student_validator is None:
                raise ScannerError("revalidation_unavailable", "student revalidation is unavailable")
            ranks, unowned = self._relationship_answers(item, item.payload, relationship_ranks, relationship_unowned_ids)
            discard_reconciliation = False
            if item.reconciliation_context is not None:
                from core.student_reconciliation_review import apply_request, changed_relationship_fields
                changed_answers = changed_relationship_fields(item.validation_relationship_ranks,
                    item.validation_relationship_unowned_ids, ranks, unowned)
                item.payload, retained = apply_request(item.payload, item.payload, item.evidence, ranks, unowned, False,
                    item.validation_relationship_ranks, item.validation_relationship_unowned_ids)
                discard_reconciliation = bool(changed_answers - {e['details']['field'] for e in retained})
                item.evidence = [e for e in item.evidence if e.get('source') != 'student_reconciliation_v1'] + retained
            self._revoke_favorite_proof(item)
            self._revalidate_student(session, item, ranks, unowned)
            self._refresh_reconciliation(session, item)
            if discard_reconciliation:
                self._discard_reconciliation(item)
            self._remember_relationship_answers(item, ranks, unowned, relationship_ranks, relationship_unowned_ids)
            item.revision += 1
            item.approved = False
            item.audit.append({"from_revision": item.revision - 1, "source": "second_pass_revalidation"})
            return item.to_wire()

    def review(
        self,
        session_id: str,
        generation: int,
        candidate_id: str,
        expected_candidate_revision: int,
        payload: dict[str, Any],
        *,
        approve: bool,
        reason: str,
        relationship_ranks: Mapping[int, int] | None = None,
        relationship_unowned_ids: list[int] | None = None,
        confirmed_fields: list[str] | tuple[str, ...] | None = None,
    ) -> dict[str, Any]:
        session = self._session(session_id, generation)
        with self._lock:
            item = session.candidates.get(candidate_id)
            if item is None:
                raise ScannerError("candidate_not_found", "scanner candidate was not found")
            if item.revision != expected_candidate_revision:
                raise ScannerError("candidate_revision_conflict", "candidate revision is stale")
            self._validated_payload(item.scan_kind, payload)
            self._review_values(item.scan_kind, payload)
            if item.scan_kind == 'inventory':
                try:
                    quantity_review.validate_review(item.quantity_observations or item.payload, payload, approve=approve)
                except ValueError as exc:
                    raise ScannerError('invalid_candidate', str(exc)) from exc
            ranks, unowned = self._relationship_answers(item, payload, relationship_ranks, relationship_unowned_ids)
            applied = []
            discard_reconciliation = False
            old_payload = deepcopy(item.payload)
            if item.scan_kind == 'student':
                from core.student_reconciliation_review import apply_request, changed_relationship_fields
                try:
                    changed_answers = changed_relationship_fields(item.validation_relationship_ranks,
                        item.validation_relationship_unowned_ids, ranks, unowned)
                    payload, applied = apply_request(item.payload, payload, item.evidence, ranks, unowned, approve,
                        item.validation_relationship_ranks, item.validation_relationship_unowned_ids)
                    discard_reconciliation = bool(changed_answers - {e['details']['field'] for e in applied})
                except ValueError as exc:
                    raise ScannerError('invalid_candidate', str(exc)) from exc
            named = False
            if item.scan_kind == 'student':
                # N1 (1.0.1): in a revalidation, 'student_id' in confirmed_fields confirms the student the user
                # named for this candidate (its user_selected_student row). It is no value field and no training
                # label, and stays refused elsewhere; approval waits for that confirmation.
                from core.student_identity_override import is_selected_row
                selected = [row for row in item.evidence if is_selected_row(row)]
                named = bool(selected and reason == 'edited_and_revalidated_in_scan_page'
                             and isinstance(confirmed_fields, (list, tuple))
                             and list(confirmed_fields).count('student_id') == 1
                             and payload.get('student_id') == item.payload.get('student_id'))
                if approve and not named and any(row.get('status') != 'verified' for row in selected):
                    raise ScannerError('review_required', 'confirm the selected student before approving')
            fields = self._confirmed_fields(item.scan_kind, payload, tuple(
                name for name in confirmed_fields if name != 'student_id') if named else confirmed_fields)
            inferred_fields = {row['details']['field'] for row in applied}
            fields = tuple(f for f in fields if f not in inferred_fields)
            report = self._train_answer_sample(session, item, payload, reason, approve, fields)
            blocked = report.get("blocked_fields", [])
            if item.scan_kind == "student" and blocked:
                approve = False  # Keep the specimen for the next revalidation.
            if approve or reason in {"discarded_in_scan_page", "discarded_in_student_page"}:
                self._release_candidate_images(session, item)
            if (
                item.scan_kind == "student"
                and reason == "edited_and_revalidated_in_scan_page"
            ):
                self._mark_user_verified(item, payload, fields, blocked)
                if named:
                    from core.student_identity_override import confirm_selected
                    item.evidence = confirm_selected(item.evidence)
                item.evidence = [e for e in item.evidence if not (
                    e.get("source") == "recognition_sample_safety" and e.get("field") in blocked
                )]
                for field in blocked:
                    item.evidence.append({"field": field, "status": "uncertain",
                        "source": "recognition_sample_safety", "confidence": 0.0,
                        "note": ("Sample verification could not finish. Retry verification."
                                 if report.get("verification_incomplete") else
                                 "cross-label collision; confirm the value against the captured screen")})
            item.audit.append({
                "from_revision": item.revision,
                "reason": reason,
                "approved": approve,
                "source": "user_review",
                "confirmed_fields": list(fields),
            })
            if item.scan_kind == "inventory":
                self._remember_inventory_keys(item, payload)
            item.payload = deepcopy(payload)
            if item.scan_kind == 'student':
                item.evidence = [e for e in item.evidence if e.get('source') != 'student_reconciliation_v1'] + applied
                for entry in item.evidence:
                    if entry.get('field') in inferred_fields:
                        entry.update(status='inferred', source='reconciliation_applied',
                                     note='value entered from a reviewed reconciliation proposal')
                if 'equip4' not in fields and (old_payload.get('values') != payload.get('values') or changed_answers):
                    self._revoke_favorite_proof(item)
                if 'equip4' not in fields and ((old_payload.get('values') or {}).get('equip4')
                                               != (payload.get('values') or {}).get('equip4')):
                    self._revoke_carryover(item)
            if item.scan_kind == "student" and self._student_validator is not None:
                self._revalidate_student(session, item, ranks, unowned)
                self._refresh_reconciliation(session, item, old_payload=old_payload, confirmed_fields=fields)
                if discard_reconciliation:
                    self._discard_reconciliation(item)
                if item.review_required:
                    for entry in applied:
                        entry.update(status='inferred')
                        entry['details'].update(stage='applied', grade='B')
            elif item.scan_kind == "student" and reason == "edited_and_revalidated_in_scan_page":
                item.review_required = any(
                    row.get("status") not in NON_REVIEW_EVIDENCE_STATUSES for row in item.evidence
                )
            if item.scan_kind == 'student':
                self._remember_relationship_answers(
                    item, ranks, unowned, relationship_ranks, relationship_unowned_ids,
                    same_student=old_payload.get('student_id') == payload.get('student_id'))
            item.revision += 1
            item.approved = approve
            return item.to_wire()

    @staticmethod
    def _review_values(scan_kind, payload) -> None:
        """R-88 ①: an equipment value entered in review must be one the scanner and the validator know.

        Slots 1-3 and the favorite (slot 4) take a closed set, and a tier's level lies within that tier's cap.
        12-02: a review stored equip1 as 'empty ' (trailing space), neither empty nor a tier; the student could
        never validate, and seven revalidations did not close it. Unread (None) stays allowed.
        """
        if scan_kind != 'student':
            return
        values = payload.get('values') if isinstance(payload, dict) else None
        if not isinstance(values, dict):
            return
        from core.planning_growth_rules import EQUIPMENT_TIER_MAX_LEVEL
        from core.student_scan_answers import favorite_values
        caps = {f'T{tier}': level for tier, level in EQUIPMENT_TIER_MAX_LEVEL.items() if tier}
        absent = ('empty', 'locked', 'level_locked')
        domains = {f'equip{slot}': (*absent, *caps) for slot in (1, 2, 3)}
        domains['equip4'] = favorite_values()
        for field, domain in domains.items():
            value = values.get(field)
            if value is not None and value not in domain:
                raise ScannerError('invalid_payload', f'{field} must be one of: {", ".join(domain)}',
                                   details={'field': field, 'allowed': list(domain)})
            level = values.get(f'{field}_level')
            if (field != 'equip4' and value in caps and type(level) is int
                    and not 1 <= level <= caps[value]):
                raise ScannerError('invalid_payload', f'{field}_level must be 1 to {caps[value]} for {value}',
                                   details={'field': f'{field}_level', 'allowed': [1, caps[value]]})

    @staticmethod
    def _confirmed_fields(scan_kind, payload, fields) -> tuple[str, ...]:
        if fields is None:
            return ()
        if (not isinstance(fields, (list, tuple)) or any(not isinstance(field, str) for field in fields)
                or len(set(fields)) != len(fields)):
            raise ScannerError("invalid_payload", "confirmed_fields must be distinct field names")
        values = payload.get("values", {}) if scan_kind == "student" else {}
        if any(field not in values for field in fields):
            raise ScannerError("invalid_payload", "confirmed_fields must belong to student values")
        return tuple(fields)

    def _train_answer_sample(self, session, item, payload, reason: str, approve: bool,
                             confirmed_fields: tuple[str, ...]) -> dict:
        """Only an explicit user answer becomes a stored recognition sample."""
        # QPV1 confirmation (especially K truncation) is not a training label.
        if item.scan_kind == 'inventory' and any('quantity_kind' in row for row in payload.get('entries', [])):
            return {}
        if not (
            self._candidate_review_hook is not None
            and session.profile_id is not None
            and item.answer_specimen
            and (
                (item.scan_kind == "student" and reason == "edited_and_revalidated_in_scan_page" and confirmed_fields)
                or (item.scan_kind == "inventory" and approve)
            )
        ):
            return {}
        try:
            sample_count = self._candidate_review_hook(
                item.scan_kind, session.profile_id, item.candidate_id,
                item.answer_specimen, payload, reason, approve,
                confirmed_fields,
            )
            report = item.answer_specimen.pop("_sample_training_report", {})
            item.audit.append({
                "source": "user_confirmed_answer_sample",
                "sample_count": sample_count or 0,
                **report,
            })
            return report
        except (OSError, ValueError) as exc:
            item.audit.append({
                "source": "user_confirmed_answer_sample",
                "status": "storage_failed",
                "message": "Student answer sample verification failed." if item.scan_kind == "student" else str(exc),
            })
            if item.scan_kind == "student":
                item.answer_specimen.pop("_sample_training_report", None)
                return {"blocked_fields": list(confirmed_fields), "verification_incomplete": True}
            return {}

    @staticmethod
    def _mark_user_verified(item, payload, confirmed_fields, blocked_fields=()) -> None:
        """Fields the user edited and revalidated no longer count as unresolved evidence."""
        values = payload.get("values") if isinstance(payload, dict) else None
        if not isinstance(values, dict):
            return
        reviewed: list[dict[str, Any]] = []
        for evidence in item.evidence:
            replacement = deepcopy(evidence)
            # A carried answer the user confirms again becomes their answer now (R-88 (3)): its
            # slot fingerprint stays in the row, so applying records the value for that slot.
            if (
                isinstance(replacement, dict)
                and replacement.get("field") in confirmed_fields
                and replacement.get("field") not in blocked_fields
                and (replacement.get("status") not in {"ok", "inferred", "skipped", "verified", "deferred"}
                     or replacement.get("source") == "user_carryover")
            ):
                replacement.update({
                    "status": "verified",
                    "source": "user_review",
                    "confidence": 1.0,
                    "note": "field confirmed in scanner review workspace",
                })
            reviewed.append(replacement)
        item.evidence = reviewed

    @staticmethod
    def _relationship_answers(item, payload, ranks, unowned):
        """Both fields replace the answer set; a single field keeps legacy patch behavior."""
        if ranks is None and unowned is None:
            if payload.get('student_id') != item.payload.get('student_id'):
                return {}, set()
            return dict(item.validation_relationship_ranks), set(item.validation_relationship_unowned_ids)
        if item.scan_kind != 'student' or not payload.get('student_id'):
            raise ScannerError('invalid_payload', 'relationship answers require an identified student')
        try:
            supplied_ranks, supplied_unowned = relationship_inputs(
                ranks if ranks is not None else {}, unowned if unowned is not None else [],
                student_id=payload['student_id'])
        except (KeyError, TypeError, ValueError) as exc:
            raise ScannerError('invalid_payload', str(exc)) from exc
        same_student = payload.get('student_id') == item.payload.get('student_id')
        replace = ranks is not None and unowned is not None
        next_ranks = dict(item.validation_relationship_ranks) if same_student and not replace else {}
        next_unowned = set(item.validation_relationship_unowned_ids) if same_student and not replace else set()
        if unowned is not None:
            next_unowned = supplied_unowned
            for number in next_unowned:
                next_ranks.pop(number, None)
        next_ranks.update(supplied_ranks)
        next_unowned.difference_update(supplied_ranks)
        return next_ranks, next_unowned

    def _revalidate_student(self, session, item, relationship_ranks, relationship_unowned_ids) -> None:
        evidence = self._validate_student(
            item.payload, None if item.reconciliation_context is not None else session.profile_id,
            relationship_ranks, relationship_unowned_ids)
        item.validation_relationship_ranks = dict(relationship_ranks)
        item.validation_relationship_unowned_ids = set(relationship_unowned_ids)
        item.evidence = [entry for entry in item.evidence if entry.get("field") != "student_stat_validation"]
        item.evidence.append(evidence)
        item.review_required = any(
            entry.get("status") not in NON_REVIEW_EVIDENCE_STATUSES
            for entry in item.evidence if isinstance(entry, dict)
        )

    def _discard_reconciliation(self, item):
        """Manual alternate answers use normal validation, never stale scan receipts."""
        self._reset_zero_bonus_validation(item)
        item.payload.pop('reconciliation', None)
        item.reconciliation_context = None
        item.payload['provenance'] = {k: v for k, v in (item.payload.get('provenance') or {}).items()
                                      if v != 'inferred_by_reconciliation'}
        item.evidence = [e for e in item.evidence if e.get('source') != 'student_reconciliation_v1']

        item.review_required = any(e.get('status') not in NON_REVIEW_EVIDENCE_STATUSES for e in item.evidence)

    def _roster_holds(self, session, candidates):
        """R-74 (CM 11-30 19:25): the walk's visits are the owned roster only when nothing could change it.

        Not after a pause (the list may have changed meanwhile), not with an unidentified visit (it may be
        the outfit then taken as unowned), and not when a student this profile already holds, confirmed or
        pending review, was not visited (the walk saw fewer students than before).
        """
        from core import student_meta
        if session.control is not None and session.control.paused_once:
            return False
        visited = set()
        for raw in candidates:
            sid = raw.get('payload', {}).get('student_id') if isinstance(raw, Mapping) else None
            if not isinstance(sid, str):
                return False
            visited.add(student_meta.split_form_ref(sid)[0])
        if session.profile_id is None:
            return True
        try:
            known = [row.get('student_id') for row in self._repository.get_state(session.profile_id)['students']]
            known += [(row.get('payload') or {}).get('student_id')
                      for row in self._repository.get_student_scan_review(session.profile_id)['candidates']]
        except Exception:
            return False
        return {student_meta.split_form_ref(sid)[0] for sid in known if isinstance(sid, str)} <= visited

    @staticmethod
    def _favorite_dot_sole_review(raw):
        """The matcher asked for review only because a favorite was read from its dot alone (R-73 plan 2)."""
        evidence = [e for e in raw.get('evidence') or [] if isinstance(e, Mapping)]
        marks = [e for e in evidence if e.get('source') == 'favorite_tier_not_checked']
        return (bool(marks) and all(e.get('field') == 'equip4' and e.get('status') == 'uncertain' for e in marks)
                and all(e.get('status') in {'ok', 'inferred', 'skipped'}
                        or (e.get('status') == 'shadow' and 'shadow' in str(e.get('source', '')))
                        for e in evidence if e.get('source') != 'favorite_tier_not_checked'))

    @staticmethod
    def _prove_favorite(item):
        for entry in item.evidence:
            if entry.get('field') == 'equip4' and entry.get('source') == 'favorite_tier_not_checked':
                entry.update(status='verified', source='favorite_stat_proof', confidence=None,
                             note='The four stats match with the favorite empty and every tier the bond opens '
                                  'would change them.')

    @staticmethod
    def _revoke_favorite_proof(item):
        """A user answer can change the bond or a family rank the proof used: review the favorite again."""
        for entry in item.evidence:
            if entry.get('field') == 'equip4' and entry.get('source') == 'favorite_stat_proof':
                entry.update(status='uncertain', source='favorite_tier_not_checked', confidence=None,
                             note='The upgrade dot does not establish the favorite gear tier.')

    @staticmethod
    def _revoke_carryover(item):
        """R-88 (3): an edit that changes slot 4 without confirming it no longer stands on the carried answer.

        The row keeps its slot fingerprint, so confirming the new value records it for the next scan.
        """
        for entry in item.evidence:
            if entry.get('field') == 'equip4' and entry.get('source') == 'user_carryover':
                entry.update(status='uncertain', source='favorite_tier_not_checked', confidence=None,
                             note='The upgrade dot does not establish the favorite gear tier.')

    @staticmethod
    def _remember_relationship_answers(item, ranks, unowned, supplied_ranks, supplied_unowned, same_student=True):
        """R-88 (3): the outfit answers the user gave (id -> rank, 0 = unowned), apart from inferred ones.

        Both fields replace the set, one field patches it, like `_relationship_answers`. Each kept answer
        follows the final ranks and unowned set, so a later patch can move an outfit between them.
        """
        answers = dict(item.user_relationship_answers) if same_student else {}
        if supplied_ranks is not None and supplied_unowned is not None:
            answers = {}
        for number in ({int(key) for key in (supplied_ranks or {})}
                       | {int(number) for number in (supplied_unowned or ())}):
            answers[number] = 0
        item.user_relationship_answers = {number: 0 if number in unowned else ranks[number]
                                          for number in answers if number in unowned or ranks.get(number)}

    def _carried_answers(self, session):
        """R-88 (3): answers the user gave in earlier reviews of this profile, or None when unavailable."""
        if session.scan_kind != 'student' or session.profile_id is None:
            return None
        reader = getattr(self._repository, 'get_student_scan_answers', None)
        if not callable(reader):
            return None
        try:
            from core.student_scan_answers import answers_from_wire
            return answers_from_wire(reader(session.profile_id))
        except Exception:
            return None

    def _carried_unowned(self, session, carried):
        """R-88 (3): outfits the user called unowned, less any this profile holds (saved or pending review).

        Reconciliation counts them as rank 0 only where the scan did not visit them.
        """
        from core.student_scan_answers import unowned_ids
        ids = unowned_ids(carried)
        if not ids:
            return ()
        from core.student_stats_catalog import student_stat_record
        engine = self._reconciliation_engine()
        try:
            held = [row.get('student_id') for row in self._repository.get_state(session.profile_id)['students']]
            held += [(row.get('payload') or {}).get('student_id')
                     for row in self._repository.get_student_scan_review(session.profile_id)['candidates']]
        except Exception:
            return ()
        owned = set()
        for sid in held:
            try:
                owned.add(engine.alias[student_stat_record(sid, catalog=engine.catalog).schaledb_id])
            except (KeyError, TypeError, ValueError):
                continue
        return tuple(number for number in ids if number in engine.alias and engine.alias[number] not in owned)

    def _reconciliation_engine(self):
        if self._reconciler is None:
            from core.student_reconciliation_adapter import StudentReconciliation
            self._reconciler = StudentReconciliation()
        return self._reconciler

    def _reset_zero_bonus_validation(self, item):
        from core.student_reconciliation_review import ZERO_BONUS_NOTE
        for index, entry in enumerate(item.evidence):
            if entry.get('field') == 'student_stat_validation' and entry.get('note') == ZERO_BONUS_NOTE:
                if self._student_validator is None:
                    entry.update(status='partial', confidence=0.0, note='Fresh stat validation unavailable.')
                    entry['details'].update(validation_status='partial', expected=None, delta={})
                else:
                    item.evidence[index] = self._validate_student(item.payload, None,
                        item.validation_relationship_ranks, item.validation_relationship_unowned_ids)
                break

    def _attach_reconciliation(self, item, result, *, independent_review=None):
        from core.student_reconciliation_review import reconciliation, zero_bonus_validation
        if item.payload.get('student_id') is None:
            # Gate 25-d V1 (MMC, CM 2026-12-09 09:55): an unidentified student keeps the exact scanner-only payload
            # {version: 1, student_id: null, values: {}, provenance: {}} (contracts/student-scan-review-v1.md); its
            # family result is always not_applicable. A full scan put that receipt in as a fifth key, and the app
            # refused the candidate event and ended the backend at the end of the scan (0.99.2, 242/242).
            item.payload.pop('reconciliation', None)
            item.reconciliation_context = None
            return
        rec = reconciliation(result['reconciliation'])
        # Old pending candidates can carry an applied inverse from before R-32.
        # Recomputed review fields cannot keep their former grade or inferred input.
        review_fields = {r['field'] for r in rec['reviews']}
        obsolete = [e for e in item.evidence if e.get('source') == 'student_reconciliation_v1'
                    and e['details']['field'] in review_fields]
        for evidence in obsolete:
            field = evidence['details']['field']
            item.evidence.remove(evidence)
            (item.payload.get('provenance') or {}).pop(field, None)
            if field.startswith('relationship_ranks.'):
                target = int(field.split('.')[1])
                item.validation_relationship_ranks.pop(target, None)
                item.validation_relationship_unowned_ids.discard(target)
        applied = {e['details']['field'] for e in item.evidence
                   if e.get('source') == 'student_reconciliation_v1'}
        rec['proposals'] = [p for p in rec['proposals'] if p['field'] not in applied]
        if rec['status'] == 'proposed' and not rec['proposals']:
            rec['status'] = 'verified'
        if not result['reconciliation']['proposals'] and rec['reviews']:
            for index, entry in enumerate(item.evidence):
                if entry.get('field') != 'student_stat_validation':
                    continue
                engine = self._reconciliation_engine()
                checked = zero_bonus_validation(rec, result['context'], entry, engine.catalog, engine.alias)
                if checked is not None:
                    item.evidence[index] = checked
                    rec.update(status='verified', reviews=[])
                    if independent_review is not None:
                        item.review_required = independent_review or any(
                            e.get('status') not in NON_REVIEW_EVIDENCE_STATUSES for e in item.evidence)
                break
        item.payload['reconciliation'] = rec
        item.reconciliation_context = deepcopy(result['context'])
        item.review_required |= rec['status'] == 'review_required' or bool(rec['proposals'])

    def _refresh_reconciliation(self, session, item, *, old_payload=None, confirmed_fields=()):
        """Rebuild affected family receipts, invalidate sibling revisions, never approve."""
        if item.reconciliation_context is None:
            return
        engine = self._reconciliation_engine()
        context = item.reconciliation_context
        old_refs = [row['ref'] for row in context['rows']]
        rows = deepcopy(context['rows'])
        at = old_refs.index(context['own_ref'])
        replacement = engine.normalize([{'payload': item.payload, 'evidence': item.evidence}])[0]
        if replacement is not None and old_payload is not None:
            before = old_payload.get('values', {})
            changed = {f for f, v in item.payload.get('values', {}).items() if before.get(f) != v}
            replacement['trusted'] = [f for f in replacement['trusted']
                                      if f not in changed or f in confirmed_fields]
            for observation in replacement['observations']:
                if observation['field'] in confirmed_fields:
                    observation.update(source_kind='user_confirmed', status='verified')
                elif observation['field'] in changed and observation['status'] in {'ok', 'verified'}:
                    observation['status'] = 'uncertain'
        rows[at] = replacement
        if context.get('kind') == 'single_missing':
            from core.student_reconciliation_single import analyze_context
            if replacement is None or replacement['student_id'] != context['rows'][at]['student_id']:
                self._discard_reconciliation(item)
                return
            self._attach_reconciliation(item, analyze_context(engine, {**context, 'rows': rows}))
            return
        # ㉕-b S3 boundary (CM 12-07 20:10, MMC option (나)): a fix that keeps the student keeps the roster the scan
        # proved (R-68 row 2, context v3), as a restart does (pending_students). A student change still analyzes
        # without it (more review, not less), as analyze_normalized's docstring describes for every refresh.
        keep_roster = (context.get('version') == 3 and replacement is not None
                       and replacement['student_id'] == context['rows'][at]['student_id'])
        results = engine.analyze_normalized(rows, unseen_unowned=keep_roster)
        family_changed = old_payload is not None and (
            old_payload.get('values') != item.payload.get('values') or
            old_payload.get('student_id') != item.payload.get('student_id'))
        for sibling in session.candidates.values():
            private = sibling.reconciliation_context
            if private is None or private['own_ref'] not in old_refs:
                continue
            if sibling is not item and not family_changed:
                continue
            result = results[old_refs.index(private['own_ref'])]
            if sibling is item:
                self._attach_reconciliation(item, result, independent_review=item.payload.get('student_id') is None)
            elif session.committed_revisions.get(sibling.candidate_id) == sibling.revision:
                # ㉕-b S4 (user 0.99.0): a sibling saved at this revision keeps its saved review and approval; only
                # the private family rows that a later edit starts from move on.
                sibling.reconciliation_context = deepcopy(result['context'])
            else:
                self._refresh_family_sibling(session, sibling, result)

    def _refresh_family_sibling(self, session, sibling, result):
        """Re-derive a sibling's receipt after another outfit's values changed (S6-F).

        ㉕-b S3 (user 0.99.0): the sibling loses its approval and gets a new revision only when what its review
        shows changes: values, receipt, provenance, evidence grades, or the ranks its stat check used. An edit that
        leaves all of that as it was (another outfit's level, say) no longer sends a verified outfit back. The
        favorite proof is withdrawn only when the ranks it stood on change.
        ㉕-b S3 boundary: the not-owned outfits the scan's proven roster gives (context v3) are passed on like the
        ranks; a refresh without that proof passes none, as before.
        """
        unowned = set(result['unowned'])
        ranks_changed = (dict(result['ranks']) != dict(sibling.validation_relationship_ranks)
                         or unowned != set(sibling.validation_relationship_unowned_ids))
        before = self._family_review_view(sibling)
        kept = (deepcopy(sibling.payload), list(sibling.evidence), sibling.review_required)
        if ranks_changed:
            self._revoke_favorite_proof(sibling)
        sibling.payload.pop('reconciliation', None)
        sibling.evidence = [e for e in sibling.evidence if e.get('source') != 'student_reconciliation_v1']
        sibling.payload['provenance'] = {k: v for k, v in (sibling.payload.get('provenance') or {}).items()
                                          if v != 'inferred_by_reconciliation'}
        # Keep explicit answers on the current review; update only safe direct context on siblings.
        self._revalidate_student(session, sibling, result['ranks'], unowned)
        self._attach_reconciliation(sibling, result, independent_review=sibling.payload.get('student_id') is None)
        if before is not None and self._family_review_view(sibling) == before:
            # Same review: keep the wire form of this revision byte for byte; only the private context is new.
            sibling.payload, sibling.evidence, sibling.review_required = kept
            return
        sibling.approved = False
        sibling.revision += 1
        sibling.audit.append({'source': 'family_reconciliation_changed', 'from_revision': sibling.revision - 1})

    @staticmethod
    def _family_review_view(item):
        """What a review shows of a candidate, evidence order aside; None when it cannot be compared."""
        try:
            return (canonical_json(item.payload), sorted(canonical_json(entry) for entry in item.evidence),
                    item.review_required, sorted(item.validation_relationship_ranks.items()),
                    sorted(item.validation_relationship_unowned_ids))
        except (TypeError, ValueError):
            return None

    def commit(
        self,
        *,
        session_id: str,
        generation: int,
        candidate_id: str,
        candidate_revision: int,
        profile_id: str,
        expected_repository_revision: int,
        idempotency_key: str,
    ) -> dict[str, Any]:
        request = {
            "session_id": session_id, "generation": generation,
            "candidate_id": candidate_id, "candidate_revision": candidate_revision,
            "profile_id": profile_id, "expected_repository_revision": expected_repository_revision,
            "idempotency_key": idempotency_key,
        }
        with self._lock:
            cached = self._current_commits.get((session_id, idempotency_key))
            if cached is not None and cached.public_request_json != canonical_json(request):
                raise ScannerError("idempotency_conflict", "idempotency key belongs to another scanner request")
            session = self._session(session_id, generation)
            if session.restored_review and session.profile_id != profile_id:
                raise ScannerError('profile_mismatch', 'scan candidate belongs to another profile')
            if session.restored_review and self._student_validator is not None:
                item = self._committable_candidate(session, candidate_id, candidate_revision)
                if not item.approved or not any(
                    row.get('field') == 'student_stat_validation' and row.get('status') == 'verified'
                    for row in item.evidence
                ):
                    raise ScannerError('review_required', 'restored student requires successful revalidation and approval')
            if session.scan_kind in {"student", "inventory"}:
                return self._commit_current(session, request)
            item = self._committable_candidate(session, candidate_id, candidate_revision)
            payload = self._validated_payload(item.scan_kind, item.payload)
        # Tactical persistence remains its existing four-argument path.
        if self._tactical_lobby_committer is None:
            raise ScannerError("persistence_deferred", "tactical lobby persistence is not configured")
        result = self._tactical_lobby_committer(
            profile_id, payload, expected_repository_revision, idempotency_key,
        )
        with self._lock:
            self._close_specimen(item.answer_specimen)
            item.answer_specimen = {}
        return {"candidate_id": candidate_id, "candidate_revision": candidate_revision,
                "profile_id": profile_id, **result}

    @staticmethod
    def _committable_candidate(session, candidate_id, candidate_revision):
        item = session.candidates.get(candidate_id)
        if item is None:
            raise ScannerError("candidate_not_found", "scanner candidate was not found")
        if item.revision != candidate_revision:
            raise ScannerError("candidate_revision_conflict", "candidate revision is stale")
        if session.terminal != "completed" and not (
            session.scan_kind == "student" and session.terminal in {"failed", "cancelled"}
        ):
            raise ScannerError("session_not_committable", "only a completed session can commit")
        if item.review_required and not item.approved:
            raise ScannerError("review_required", "candidate requires explicit review approval")
        return item

    @staticmethod
    def _inventory_keys(payload):
        return tuple(dict.fromkeys(canonical_resource_key(entry.get("item_id") or entry["key"])
                                  for entry in payload.get("entries", [])))

    @classmethod
    def _remember_inventory_keys(cls, item, payload):
        item.identified_inventory_keys = tuple(dict.fromkeys(
            (*item.identified_inventory_keys, *cls._inventory_keys(payload)),
        ))

    def _prepare_current_commit(self, session, item, request, public_request_json):
        payload = self._validated_payload(item.scan_kind, item.payload)
        bucket = "students" if item.scan_kind == "student" else "inventory"
        if bucket == "inventory":
            self._require_catalog_revision(item, payload)
        scanned = payload.to_dict()
        applied = ([scanned["student_id"]] if bucket == "students" else
                   [entry.get("item_id") or entry["key"] for entry in scanned["entries"]])
        canonical_applied = set(canonical_resource_key(key) for key in applied) if bucket == "inventory" else set(applied)
        excluded = [key for key in item.identified_inventory_keys if key not in canonical_applied] if bucket == "inventory" else []
        answers = None
        if bucket == "students":
            from core.student_scan_answers import commit_answers
            answers = commit_answers(scanned["student_id"], scanned, item.evidence, item.user_relationship_answers)
        try:
            context = ScanCommitHistoryContext.from_wire({
                "source": "scan", "session_id": session.session_id, "generation": session.generation,
                "candidate_id": item.candidate_id, "candidate_revision": item.revision,
                "scan_kind": session.scan_kind,
                "inventory_scan_profile": session.target.get("inventory_scan_profile"),
                "applied_keys": applied, "excluded_keys": excluded, "retry_of": None,
                **({'quantity_reviews': quantity_review.review_records(item.payload)}
                   if bucket == 'inventory' and quantity_review.review_records(item.payload) else {}),
                **({'review_answers': answers} if answers else {}),
            }, bucket=bucket)
            # Validate scope before get_state; empty/all-excluded never becomes an application.
            state = self._repository.get_state(request["profile_id"])
            if bucket == 'inventory':
                absences = [r for r in item.payload['entries'] if r.get('quantity_kind') == 'unseen_saved']
                if absences:
                    saved = {quantity_review.identity(r): r['quantity'] for r in state['inventory']['entries']}
                    if session.profile_id != request['profile_id'] or any(
                            saved.get(quantity_review.identity(r)) != r['previous_quantity'] for r in absences):
                        raise ScannerError('candidate_revision_conflict', 'saved inventory changed since scan')
            if bucket == "students":
                saved = next((row for row in state["students"] if row["student_id"] == scanned["student_id"]), None)
                current = canonical_students([
                    row for row in state["students"] if row["student_id"] != scanned["student_id"]
                ] + [_overlay_student(saved, scanned)])
            else:
                current = rebase_inventory_snapshot(self._merged_inventory(state["inventory"], scanned))
        except (HistoryError, RepositoryDTOError) as error:
            raise ScannerError("invalid_candidate", str(error), details={"reason": getattr(error, "reason", "invalid_candidate")}) from error
        return _FrozenCurrentCommit(public_request_json, bucket, canonical_json(current), context)

    @staticmethod
    def _invoke_current_writer(writer, request, frozen):
        try:
            parameters = inspect.signature(writer).parameters
        except (TypeError, ValueError) as error:
            raise ScannerError("persistence_deferred", "repository writer signature is unavailable") from error
        supports_context = ("history_context" in parameters and
                            parameters["history_context"].kind != inspect.Parameter.POSITIONAL_ONLY)
        supports_context = supports_context or any(p.kind == inspect.Parameter.VAR_KEYWORD for p in parameters.values())
        args = (request["profile_id"], json.loads(frozen.current_json),
                request["expected_repository_revision"], request["idempotency_key"])
        # Legacy four-argument test/callback ports remain usable; never retry a TypeError after a write.
        return writer(*args, history_context=frozen.context) if supports_context else writer(*args)

    def _commit_current(self, session, request):
        """Called under the service lock: freeze once, replay before revision/merge checks."""
        cache_key = (request["session_id"], request["idempotency_key"])
        public_request_json = canonical_json(request)
        receipt = self._current_commits.get(cache_key)
        if receipt is not None:
            if receipt.public_request_json != public_request_json:
                raise ScannerError("idempotency_conflict", "idempotency key belongs to another scanner request")
            if receipt.response_json is not None:
                return json.loads(receipt.response_json)
            if receipt.in_flight:
                raise ScannerError("persistence_deferred", "scanner commit is already in flight")
        else:
            item = self._committable_candidate(session, request["candidate_id"], request["candidate_revision"])
            frozen = self._prepare_current_commit(session, item, request, public_request_json)
            receipt = _CurrentCommitReceipt(public_request_json, frozen)
            self._current_commits[cache_key] = receipt
        receipt.in_flight = True
        try:
            frozen = receipt.request
            assert frozen is not None  # Pending receipts always retain the original submission.
            writer = self._repository.update_students if frozen.bucket == "students" else self._repository.update_inventory
            result = self._invoke_current_writer(writer, request, frozen)
            response = {"candidate_id": request["candidate_id"],
                        "candidate_revision": request["candidate_revision"],
                        "profile_id": request["profile_id"], **result}
            # The receipt is ready even if closing the accepted specimen fails after durable write.
            receipt.response_json = canonical_json(response)
            session.committed_revisions[request["candidate_id"]] = request["candidate_revision"]
            receipt.request = None  # Keep signature/response; release full bucket/context before cleanup.
            item = session.candidates.get(request["candidate_id"])
            if item is not None:
                self._release_candidate_images(session, item)
            return json.loads(receipt.response_json)
        finally:
            receipt.in_flight = False

    def wait(self, session_id: str, timeout: float = 5.0) -> None:
        session = self._sessions.get(session_id)
        if session is None:
            raise ScannerError("session_not_found", "scanner session was not found")
        if session.future is not None:
            session.future.result(timeout=timeout)

    def transport_failed(self) -> None:
        """Writer-thread notification: revoke via original cancellation; never join."""
        with self._lock:
            if self._detail_cancel is not None:
                self._detail_cancel.set()
            if self._active is not None:
                self._active.cancel.set()
                self._active.control.wake()

    def close(self) -> None:
        with self._lock:
            if self._detail_cancel is not None:
                self._detail_cancel.set()
            active = self._active
            if active is not None:
                active.cancel.set()
                active.control.wake()
        if self._owns_executor:
            self._executor.shutdown(wait=True, cancel_futures=True)
        if self._resource_close_hook is not None:
            self._resource_close_hook()
        with self._lock:
            for session in self._sessions.values():
                if session.recognition_trace is not None:
                    session.recognition_trace.release()
                for candidate in session.candidates.values():
                    self._release_candidate_images(session, candidate)

    def _release_candidate_images(self, session, item) -> None:
        specimen, item.answer_specimen = item.answer_specimen, {}
        if item.scan_kind == "student":
            if session.recognition_trace is not None:
                session.recognition_trace.release(session.recognition_candidate_ids.pop(item.candidate_id, item.payload.get("student_id")))
            remove_student_crop_images(item.evidence)
            for event in session.events:
                candidate = event.get("payload", {}).get("candidate")
                if isinstance(candidate, dict) and candidate.get("candidate_id") == item.candidate_id:
                    remove_student_crop_images(candidate.get("evidence"))
        # Redact retained copies before closing PIL resources, including when a
        # resource close raises after a durable repository write.
        self._close_specimen(specimen)

    @classmethod
    def _close_specimen(cls, value: object) -> None:
        if isinstance(value, Image.Image):
            value.close()
        elif isinstance(value, Mapping):
            for nested in value.values():
                cls._close_specimen(nested)
        elif isinstance(value, (tuple, list)):
            for nested in value:
                cls._close_specimen(nested)

    @classmethod
    def _close_raw_specimens(cls, candidates: object) -> None:
        if not isinstance(candidates, list):
            return
        for raw in candidates:
            if isinstance(raw, Mapping):
                cls._close_specimen(raw.get("_answer_specimen"))

    def _session(self, session_id: str, generation: int) -> _Session:
        with self._lock:
            session = self._sessions.get(session_id)
            if session is None:
                raise ScannerError("session_not_found", "scanner session was not found")
            if session.generation != generation:
                raise ScannerError("stale_generation", "scanner generation is stale")
            return session

    @staticmethod
    def _require_catalog_revision(item: SessionCandidate, payload: InventorySnapshot) -> None:
        """A scan is only meaningful against the catalog order it was recognized with."""
        if payload.catalog_revision == CATALOG_REVISION:
            return
        code = "catalog_revision_missing" if payload.catalog_revision is None else "catalog_revision_mismatch"
        details = {"expected": CATALOG_REVISION, "received": payload.catalog_revision}
        item.audit.append({"source": "catalog_revision_check", "status": "rejected", "code": code, **details})
        raise ScannerError(code, "inventory candidate catalog revision does not match the current catalog", details=details)

    @staticmethod
    def _merged_inventory(saved: dict[str, Any], scanned: dict[str, Any]) -> dict[str, Any]:
        """Upsert scanned entries by identity; a scan never deletes entries it did not observe."""
        def identity(entry: dict[str, Any]) -> str:
            return canonical_resource_key(entry.get("item_id") or entry["key"])
        updates = {identity(entry): entry for entry in scanned["entries"]}
        entries = [updates.pop(identity(entry), entry) for entry in saved.get("entries", [])]
        entries.extend(updates.values())
        return {"version": 1, "catalog_revision": scanned.get("catalog_revision"), "entries": entries}

    @staticmethod
    def _repository_inventory(payload: object) -> object:
        """Drop scanner-only entry fields; the repository keeps its catalog-derived profile_id."""
        if not isinstance(payload, dict) or not isinstance(payload.get("entries"), list):
            return payload
        entries = []
        for entry in payload["entries"]:
            if isinstance(entry, dict):
                try:
                    quantity_review.validate_entry(entry)
                except ValueError as exc:
                    raise RepositoryDTOError(str(exc)) from exc
                scan_profile = entry.get("inventory_scan_profile")
                if scan_profile is not None and scan_profile not in SCAN_PROFILES:
                    raise RepositoryDTOError("inventory_entry.inventory_scan_profile is not a scan profile")
                entry = {key: value for key, value in entry.items() if key not in SCANNER_ONLY_ENTRY_FIELDS}
            entries.append(entry)
        return {**payload, "entries": entries}

    @staticmethod
    def _validated_payload(scan_kind: str, payload: object) -> ConfirmedStudent | InventorySnapshot | dict[str, Any]:
        if scan_kind == "tactical_lobby":
            from core.tactical_lobby_scanner import canonical_tactical_lobby_candidate
            return canonical_tactical_lobby_candidate(payload)
        try:
            if scan_kind == 'student':
                from core.student_reconciliation_review import confirmed_payload
                payload = confirmed_payload(payload)
            return (
                ConfirmedStudent.from_dict(payload)
                if scan_kind == "student"
                else InventorySnapshot.from_dict(ScannerSessionService._repository_inventory(payload))
            )
        except RepositoryDTOError as exc:
            raise ScannerError("invalid_candidate", str(exc)) from exc

    def defer_student(self, **request):
        """Persist a review candidate without approving it or changing current/history."""
        signature = canonical_json(request)
        key = (request['session_id'], request['idempotency_key'])
        with self._lock:
            cached = self._deferred_commits.get(key)
            if cached is not None:
                if cached[0] != signature:
                    raise ScannerError('idempotency_conflict', 'key belongs to another review request')
                return deepcopy(cached[1])
            session = self._session(request['session_id'], request['generation'])
            if session.scan_kind != 'student' or session.terminal not in {'completed', 'failed', 'cancelled'}:
                raise ScannerError('session_not_committable', 'student review requires a terminal session')
            if session.profile_id is not None and session.profile_id != request['profile_id']:
                raise ScannerError('profile_mismatch', 'review belongs to another profile')
            item = session.candidates.get(request['candidate_id'])
            if item is None:
                raise ScannerError('candidate_not_found', 'scanner candidate was not found')
            if item.revision != request['candidate_revision']:
                raise ScannerError('candidate_revision_conflict', 'candidate revision is stale')
            writer = getattr(self._repository, 'save_student_scan_review', None)
            if not callable(writer):
                raise ScannerError('persistence_deferred', 'pending review persistence is unavailable')
            from core.student_stats_catalog import student_stat_record
            saved_ranks = {}
            if item.payload.get('student_id'):
                try:
                    alternate_ids = student_stat_record(item.payload['student_id']).relationship.alternate_ids
                    saved_ranks = {k: v for k, v in item.validation_relationship_ranks.items()
                                   if k in alternate_ids and type(v) is int and 1 <= v <= 100}
                except (KeyError, ValueError):
                    pass
            row = {'candidate_id': item.candidate_id, 'revision': item.revision,
                   'payload': item.payload, 'evidence': item.evidence, 'audit': item.audit,
                   'relationship_inputs': inputs_to_wire(saved_ranks,
                                                         item.validation_relationship_unowned_ids)}
            if item.reconciliation_context is not None:
                row['reconciliation_context'] = deepcopy(item.reconciliation_context)
            result = writer(request['profile_id'], row, request['expected_repository_revision'], request['idempotency_key'])
            response = {'candidate_id': item.candidate_id, 'candidate_revision': item.revision,
                        'profile_id': request['profile_id'], 'disposition': 'pending_review', **result}
            self._deferred_commits[key] = (signature, deepcopy(response))
            return response

    def pending_students(self, profile_id):
        """Open saved review rows in a completed, capture-free session after restart."""
        with self._lock:
            if self._active is not None and self._active.terminal is None:
                raise ScannerError('scanner_busy', 'another scanner session is active')
            saved = self._repository.get_student_scan_review(profile_id)
            from core.student_scan_review import open_rows
            # Q-P15 (MMC 12-10, CM 10:50): only the last row of each student that would still apply something reopens.
            # The read writes nothing: rows earlier builds saved stay stored until the next save or apply drops them.
            rows = open_rows(saved['candidates'], self._repository.get_state(profile_id)['students'])
            self._generation += 1
            session = _Session(self._id_factory(), self._generation, 'student',
                               {'target_id': 'pending-review'}, profile_id)
            session.control = ScannerPauseControl(self._lock, session.cancel,
                lambda kind, payload: self._emit_unchecked(session, kind, payload))
            session.terminal = 'completed'
            session.restored_review = True
            session.control.finish('completed')
            for row in rows:
                if (row.get('payload') or {}).get('student_id') is None:
                    # Gate 26 W1 (MMC, CM 2026-12-10 00:40): an unidentified row holds no values and cannot be
                    # approved, and only its commit (or deleting the profile) removes a pending row, so reopening
                    # it kept a pending review for good (0.99.3, Kokoro). The row stays stored as it is.
                    continue
                answers = row.get('relationship_inputs', {'ranks': {}, 'unowned_ids': []})
                ranks, unowned = relationship_inputs(answers['ranks'], answers['unowned_ids'])
                item = SessionCandidate(row['candidate_id'], session.session_id, session.generation,
                    'student', deepcopy(row['payload']), deepcopy(row['evidence']), True,
                    revision=row['revision'], audit=deepcopy(row['audit']),
                    validation_relationship_ranks=ranks, validation_relationship_unowned_ids=unowned)
                self._reset_zero_bonus_validation(item)
                # Like the zero-bonus note, a favorite proof is not carried across a restart (R-73 plan 2).
                self._revoke_favorite_proof(item)
                if row.get('reconciliation_context') is not None:
                    engine = self._reconciliation_engine()
                    context = row['reconciliation_context']
                    anchors_valid = True
                    if context.get('kind') == 'single_missing':
                        from core.student_reconciliation_single import anchors_match
                        anchors_valid = (anchors_match(context, ranks, unowned, item.evidence)
                            and context['rows'][0]['student_id'] == item.payload.get('student_id'))
                    if context['pin'] == engine.pin and anchors_valid:
                        own = next(i for i, r in enumerate(context['rows']) if r['ref'] == context['own_ref'])
                        restored_row = engine.normalize([{'payload': item.payload, 'evidence': item.evidence}])[0]
                        original_row = context['rows'][own]
                        if (restored_row is None or restored_row['values'] != original_row['values']
                                or restored_row['student_id'] != original_row['student_id']):
                            context = deepcopy(context)
                            context['rows'][own] = restored_row
                            item.evidence = [e for e in item.evidence if e.get('source') != 'student_reconciliation_v1']
                            item.payload['provenance'] = {k: v for k, v in (item.payload.get('provenance') or {}).items()
                                                          if v != 'inferred_by_reconciliation'}
                            item.revision += 1
                            item.audit.append({'source': 'reconciliation_context_changed'})
                        for entry in item.evidence:
                            if entry.get('source') == 'student_reconciliation_v1':
                                entry.update(status='inferred')
                                entry['details'].update(stage='applied', grade='B')
                        if context.get('kind') == 'single_missing':
                            from core.student_reconciliation_single import analyze_context
                            results = [analyze_context(engine, context)]
                        else:
                            # R-74 context v3: the scan proved its roster, so the restart keeps R-68 row 2.
                            results = engine.analyze_normalized(context['rows'],
                                                                unseen_unowned=context.get('version') == 3)
                        self._attach_reconciliation(item, results[own])
                    else:
                        item.payload.pop('reconciliation', None)
                        item.evidence = [e for e in item.evidence if e.get('source') != 'student_reconciliation_v1']
                        item.payload['provenance'] = {k: v for k, v in (item.payload.get('provenance') or {}).items()
                                                      if v != 'inferred_by_reconciliation'}
                        item.revision += 1
                        item.audit.append({'source': 'reconciliation_catalog_changed' if anchors_valid
                                           else 'reconciliation_context_changed'})
                session.candidates[item.candidate_id] = item
            self._sessions[session.session_id] = session
            return {'profile_id': profile_id, 'revision': saved['revision'],
                    'session': {'session_id': session.session_id, 'generation': session.generation,
                                'scan_kind': 'student', 'student_scan_mode': 'single'},
                    'snapshot': self.snapshot(session.session_id, session.generation)}

    def _run(self, session: _Session) -> None:
        candidates = []
        transferred = 0
        try:
            self._emit(session, "phase", {"phase": "capturing"})
            if session.cancel.is_set():
                self._terminal(session, "cancelled")
                return

            progress = _SessionProgress(self, session)

            context = ScanContext.of(session.target).replace(
                cancel=session.cancel, session_id=session.session_id, generation=session.generation,
                control=session.control, input_sections=session.input_sections,
                recognition_trace=session.recognition_trace,
                inventory_preparation=session.inventory_preparation,
                inventory_selection=session.inventory_selection,
            )
            result = self._matchers[session.scan_kind](context, session.cancel, progress)
            batch = result if isinstance(result, ScanBatchResult) else ScanBatchResult(result)
            if not isinstance(batch.candidates, list):
                raise ScannerError("matcher_failed", "matcher returned invalid candidates")
            candidates = batch.candidates
            if batch.outcome not in {"completed", "failed", "cancelled"}:
                raise ScannerError("matcher_failed", "matcher returned invalid outcome")
            # R-88 (3): a favorite the user answered for this same slot picture is not asked again.
            carried = self._carried_answers(session)
            if carried is not None:
                from core.student_scan_answers import carry_favorite
                for raw in candidates:
                    sole = isinstance(raw, Mapping) and self._favorite_dot_sole_review(raw)
                    if carry_favorite(raw, carried) and sole:
                        raw['review_required'] = False
            roster = (batch.outcome == 'completed' and batch.coverage_complete and batch.roster_complete
                      and self._roster_holds(session, candidates))
            full = (session.scan_kind == 'student' and session.student_scan_mode == 'full'
                    and getattr(self._student_validator, 'catalog', None) is not None)
            reconciled = (self._reconciliation_engine().analyze(candidates, unseen_unowned=roster,
                              known_unowned=() if roster or carried is None else self._carried_unowned(session, carried))
                          if full else None)
            for index, raw in enumerate(candidates):
                with session.control.operation(resume_effect='continue'):
                    candidate = self._make_candidate(session, raw,
                        reconciled[index]['ranks'] if reconciled is not None else {},
                        reconciled[index]['unowned'] if reconciled is not None else ())
                    if reconciled is not None:
                        independent = bool(raw.get('review_required')) or candidate.payload.get('student_id') is None
                        if reconciled[index].get('favorite_proof') and self._favorite_dot_sole_review(raw):
                            # R-73 plan 2: the favorite read from its dot alone was the only reason to review.
                            self._prove_favorite(candidate)
                            independent = candidate.payload.get('student_id') is None
                            candidate.review_required = independent or any(
                                e.get('status') not in NON_REVIEW_EVIDENCE_STATUSES for e in candidate.evidence)
                        self._attach_reconciliation(candidate, reconciled[index], independent_review=independent)
                    elif (session.scan_kind == 'student' and session.student_scan_mode == 'single'
                          and getattr(self._student_validator, 'catalog', None) is not None):
                        validation = next((e for e in candidate.evidence
                            if e.get('field') == 'student_stat_validation'), {})
                        # Out-of-scope single scans retain their exact old payload and read count.
                        dependencies = validation.get('details', {}).get('dependencies', [])
                        if (validation.get('status') == 'dependency_missing' and len(dependencies) == 1
                                and dependencies[0].get('kind') == 'alternate_relationship'):
                            from core.student_reconciliation_single import analyze_single
                            result = analyze_single(self._reconciliation_engine(),
                                {'payload': candidate.payload, 'evidence': candidate.evidence}, validation)
                            if result is not None:
                                candidate.validation_relationship_ranks = dict(result['ranks'])
                                candidate.validation_relationship_unowned_ids = set(result['unowned'])
                                # R-68 row 3 also applies to a single-student scan.
                                self._attach_reconciliation(candidate, result, independent_review=bool(
                                    raw.get('review_required')) or candidate.payload.get('student_id') is None)
                    with self._lock:
                        session.candidates[candidate.candidate_id] = candidate
                        if session.recognition_trace is not None:
                            session.recognition_candidate_ids[candidate.candidate_id] = candidate.payload.get("student_id")
                    transferred += 1
                    self._emit(session, "candidate", {"candidate": candidate.to_wire()})
            outcome = "cancelled" if session.cancel.is_set() else batch.outcome
            self._terminal(
                session, outcome,
                code=batch.error.code if batch.error and outcome == "failed" else None,
                message=batch.error.message if batch.error and outcome == "failed" else None,
                coverage_complete=batch.coverage_complete, reported_termination=batch.termination,
                error_details=batch.error.details if batch.error and outcome == 'failed' else None,
            )
        except ScannerError as exc:
            self._terminal(session, "cancelled" if session.cancel.is_set() or exc.code == "cancelled" else "failed", code=exc.code, message=exc.message, error_details=exc.details)
        except Exception as exc:
            self._terminal(session, "failed", code="matcher_failed", message=str(exc))
        finally:
            self._close_raw_specimens(candidates[transferred:])

    def _make_candidate(
        self,
        session: _Session,
        raw: Mapping[str, Any],
        relationship_ranks: Mapping[int, int] | None = None,
        relationship_unowned_ids: tuple[int, ...] | list[int] = (),
    ) -> SessionCandidate:
        if not isinstance(raw, Mapping):
            raise ScannerError("matcher_failed", "matcher candidate must be an object")
        payload = raw.get("payload")
        evidence = raw.get("evidence", [])
        if not isinstance(payload, dict) or not isinstance(evidence, list):
            raise ScannerError("matcher_failed", "matcher candidate has invalid payload/evidence")
        if session.scan_kind == "student":
            from core.student_scan_review import candidate_payload
            try:
                candidate_payload(payload)
            except (TypeError, ValueError) as exc:
                raise ScannerError('invalid_candidate', 'invalid student scan payload') from exc
        else:
            self._validated_payload(session.scan_kind, payload)
        if session.scan_kind == "student" and payload.get('student_id') is not None and self._student_validator is not None:
            evidence = [item for item in evidence if item.get("field") != "student_stat_validation"]
            evidence.append(self._validate_student(payload,
                None if session.student_scan_mode == 'full' else session.profile_id, relationship_ranks,
                set(relationship_unowned_ids)))
        review_required = (session.scan_kind == 'student' and payload.get('student_id') is None) or bool(raw.get("review_required", False)) or any(
            isinstance(item, dict) and item.get("status") not in NON_REVIEW_EVIDENCE_STATUSES
            for item in evidence
        )
        evidence = deepcopy(evidence)
        specimen = dict(raw.get("_answer_specimen", {})) if isinstance(raw.get("_answer_specimen"), Mapping) else {}
        absence_profile = specimen.pop('absence_profile', None)
        if (session.scan_kind == 'inventory' and session.profile_id and absence_profile is not None
                and absence_profile == session.target.get('inventory_scan_profile')):
            saved = self._repository.get_state(session.profile_id)['inventory']
            proposals = list(quantity_review.unseen_saved_entries(absence_profile, payload['entries'], saved))
            if proposals:
                payload = {**payload, 'entries': [*payload['entries'], *proposals]}
        if session.scan_kind == "student":
            attach_student_fallback_details(evidence, specimen)
        return SessionCandidate(
            candidate_id=str(raw.get("candidate_id") or self._id_factory()),
            session_id=session.session_id,
            generation=session.generation,
            scan_kind=session.scan_kind,
            payload=deepcopy(payload),
            evidence=evidence,
            review_required=review_required or (session.scan_kind == 'inventory' and any('quantity_kind' in row for row in payload['entries'])),
            quantity_observations=deepcopy(payload) if session.scan_kind == 'inventory' else None,
            identified_inventory_keys=(self._inventory_keys(payload) if session.scan_kind == "inventory" else ()),
            validation_relationship_ranks=dict(relationship_ranks or {}),
            validation_relationship_unowned_ids=set(relationship_unowned_ids),
            answer_specimen=specimen,
        )

    def _batch_relationship_ranks(self, candidates: list[dict[str, Any]]) -> dict[int, int]:
        ranks: dict[int, int] = {}
        if self._student_validator is None:
            return ranks
        catalog = getattr(self._student_validator, "catalog", None)
        if catalog is None:
            return ranks
        from core.student_stats_catalog import student_stat_record
        for raw in candidates:
            payload = raw.get("payload") if isinstance(raw, Mapping) else None
            values = payload.get("values") if isinstance(payload, Mapping) else None
            student_id = payload.get("student_id") if isinstance(payload, Mapping) else None
            rank = values.get("bond_rank") if isinstance(values, Mapping) else None
            if not isinstance(student_id, str) or not isinstance(rank, int) or isinstance(rank, bool):
                continue
            try:
                ranks[student_stat_record(student_id, catalog=catalog).schaledb_id] = rank
            except (KeyError, ValueError):
                continue
        return ranks

    def _validate_student(
        self,
        payload: Mapping[str, Any],
        profile_id: str | None,
        relationship_ranks: Mapping[int, int] | None,
        relationship_unowned_ids: set[int] | None = None,
    ) -> dict[str, Any]:
        if self._student_validator is None:
            raise ScannerError("revalidation_unavailable", "student revalidation is unavailable")
        if relationship_unowned_ids:
            return self._student_validator(payload, profile_id, relationship_ranks,
                                           frozenset(relationship_unowned_ids))
        return self._student_validator(payload, profile_id, relationship_ranks)

    def _emit(self, session: _Session, event_kind: str, data: dict[str, Any]) -> None:
        with session.control.operation(resume_effect='continue'):
            self._emit_unchecked(session, event_kind, data)

    def _emit_unchecked(self, session: _Session, event_kind: str, data: dict[str, Any]) -> None:
        with self._lock:
            if session.terminal is not None:
                return
            session.sequence += 1
            event = {
                "protocol": 1,
                "type": "event",
                "method": "scanner.session.event",
                "payload": {
                    "session_id": session.session_id,
                    "generation": session.generation,
                    "sequence": session.sequence,
                    "scan_kind": session.scan_kind,
                    "event_kind": event_kind,
                    **deepcopy(data),
                },
            }
            session.events.append(event)
        self._event_sink(deepcopy(event))

    def _terminal(
        self, session: _Session, outcome: str, *, code: str | None = None,
        message: str | None = None, coverage_complete: bool = False,
        reported_termination: dict[str, Any] | None = None,
        error_details: dict[str, Any] | None = None,
    ) -> None:
        if session.control.session_input is None or outcome not in ('failed', 'cancelled'):
            session.control.checkpoint(resume_effect='terminal')
        with self._lock:
            if session.terminal is not None:
                return
            if session.input_sections is not None:
                session.input_sections.finish()
            if code in {'input_focus_changed', 'input_geometry_changed', 'input_restore_failed'} and isinstance(error_details, dict):
                from core.scanner_input_diagnostics import input_failure
                try:
                    session.input_failure = input_failure(error_details.get('input_failure'))
                except (TypeError, ValueError):
                    session.input_failure = None
            if session.scan_kind == 'student':
                from core.scanner_diagnostics import summary_termination
                session.termination = summary_termination(
                    [row.to_wire() for row in session.candidates.values()],
                    mode=session.student_scan_mode, outcome=outcome, coverage=coverage_complete,
                    error_code=code, restored=session.restored_review, reported=reported_termination)
            session.sequence += 1
            session.terminal = outcome
            session.control.finish(outcome)
            payload: dict[str, Any] = {
                "session_id": session.session_id,
                "generation": session.generation,
                "sequence": session.sequence,
                "scan_kind": session.scan_kind,
                "event_kind": "terminal",
                "outcome": outcome,
            }
            if code is not None:
                payload["error"] = {"code": code, "message": message or code}
            if session.include_diagnostics and session.termination is not None:
                payload['termination'] = deepcopy(session.termination)
            if session.include_diagnostics and session.input_failure is not None:
                payload['input_failure'] = deepcopy(session.input_failure)
            event = {
                "protocol": 1, "type": "event", "method": "scanner.session.event",
                "payload": payload,
            }
            session.events.append(event)
            if self._active is session:
                self._active = None
        self._event_sink(deepcopy(event))


class _SessionProgress:
    """Emits progress and per-field feedback events for one running session."""

    supports_feedback = True

    def __init__(self, service: "ScannerSessionService", session: "_Session") -> None:
        self._service, self._session = service, session

    def __call__(self, current: int, total: int | None, message_key: str,
                 feedback: Mapping[str, Any] | None = None) -> None:
        session = self._session
        if session.cancel.is_set():
            return
        data = {"current": current, "total": total, "message_key": message_key}
        if (message_key == "scanner.student.full.collected" and session.scan_kind == "student"
                and feedback == {"student_id": None, "outcome": "unidentified"}):
            data.update(student_id=None, outcome="unidentified")
        self._service._emit(session, "progress", data)
        if feedback is None:
            return
        student_id = feedback.get("student_id")
        values = feedback.get("values")
        field = feedback.get("field")
        if (
            isinstance(student_id, str)
            and student_id
            and isinstance(values, Mapping)
            and isinstance(field, str)
            and field
        ):
            self._service._emit(session, "feedback", {
                "student_id": student_id,
                "field": field,
                "values": dict(values),
            })

    @property
    def inventory_events_version(self) -> int | None:
        """R-89: the inventory matcher reads this; only version 1 sessions get the two events below."""
        return self._session.inventory_events_version

    def input_finished(self, data: Mapping[str, Any]) -> None:
        """R-89: once, after the session's last game input. From here the session refuses any input."""
        session = self._session
        if session.inventory_events_version != 1 or session.input_finished_sent or session.cancel.is_set():
            return
        session.input_finished_sent = True
        session.control.close_input()
        self._service._emit(session, "input_finished", {"input_finished": dict(data)})

    def slot_read(self, slot: Mapping[str, Any]) -> None:
        """R-89: one slot's result as it is read (display only; the final candidate decides)."""
        session = self._session
        if session.inventory_events_version != 1 or session.cancel.is_set():
            return
        self._service._emit(session, "slot_read", {"slot": dict(slot)})


@dataclass(slots=True)
class ScannerEventCursor:
    """Deterministic consumer policy shared by fixtures and typed clients."""

    session_id: str
    generation: int
    last_sequence: int = 0
    terminal: bool = False

    def consume(self, event: Mapping[str, Any]) -> str:
        payload = event.get("payload")
        if not isinstance(payload, Mapping):
            return "invalid"
        if payload.get("session_id") != self.session_id or payload.get("generation") != self.generation:
            return "stale"
        sequence = payload.get("sequence")
        if not isinstance(sequence, int) or isinstance(sequence, bool) or sequence < 1:
            return "invalid"
        if self.terminal:
            return "after_terminal"
        if sequence <= self.last_sequence:
            return "duplicate_or_out_of_order"
        if sequence != self.last_sequence + 1:
            return "snapshot_required"
        self.last_sequence = sequence
        if payload.get("event_kind") == "terminal":
            self.terminal = True
        return "accepted"
