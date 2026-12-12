from __future__ import annotations

from typing import Any, Callable

from core.repository_store import RepositoryError
from core.scanner_session import ScannerError, ScannerSessionService
from core.student_relationship_review import relationship_inputs


METHODS = frozenset({
    "scanner.report.summary",
    "scanner.report.export",
    "scanner.target.list",
    "scanner.recognition.status",
    "scanner.session.start",
    "scanner.session.input.answer",
    "scanner.session.cancel",
    "scanner.session.pause",
    "scanner.session.resume",
    "scanner.session.snapshot",
    "scanner.candidate.get",
    "scanner.candidate.review",
    "scanner.candidate.revalidate",
    "scanner.candidate.commit",
    "scanner.candidate.defer",
    "scanner.review.pending",
    "scanner.review.unresolved_slots",
    "scanner.review.quantity_crop",
    "scanner.review.assign_identity",
    "scanner.review.read_detail",
    "scanner.review.cancel_detail",
})


class ScannerProtocolV1:
    def __init__(self, service: ScannerSessionService, *, report_log_dir=None) -> None:
        self.service = service
        # R-103: the real engine's `<user folder>/logs`; report ZIPs then carry the app's engine logs.
        self.report_log_dir = report_log_dir

    def handle(self, request: dict[str, Any]) -> dict[str, Any]:
        request_id = request.get("id")
        method = request.get("method")
        if not isinstance(request_id, str) or not request_id or method not in METHODS:
            return self._error(str(request_id or "unknown"), str(method or "unknown"), "unknown_method", "unknown scanner method")
        try:
            payload = self._object(request.get("payload"), "payload")
            result = self._dispatch(method, payload)
            return {"protocol": 1, "id": request_id, "type": "response", "method": method, "payload": result}
        except ScannerError as exc:
            return self._error(request_id, method, exc.code, exc.message, exc.details)
        except RepositoryError as exc:
            details = dict(exc.details)
            details.pop('stage', None)  # Raw filesystem exceptions can include user paths.
            details["retryable"] = exc.retryable
            message = {
                'persistence_failed': '저장에 실패했습니다. 저장 폴더의 쓰기 권한과 디스크 공간을 확인한 뒤 다시 시도해 주세요.',
                'profile_not_found': '저장할 계정을 찾을 수 없습니다. 계정을 선택하거나 새로 만든 뒤 다시 시도해 주세요.',
            }.get(exc.code, str(exc))
            return self._error(request_id, method, exc.code, message, details)

    def _dispatch(self, method: str, payload: dict[str, Any]) -> dict[str, Any]:
        if method == 'scanner.review.pending':
            self._exact(payload, {'profile_id'})
            return self.service.pending_students(self._text(payload['profile_id'], 'profile_id'))
        if method in {"scanner.report.summary", "scanner.report.export"}:
            from core.scan_report import session_summary, export_session
            required = {"session_id", "generation"}
            if method == "scanner.report.export":
                required |= {"candidate_ids", "include_images", "note", "context"}
            option={'include_diagnostics'} if method=='scanner.report.summary' else set()
            if not required.issubset(payload) or not set(payload).issubset(required|option):
                raise ScannerError('invalid_payload','report payload has invalid fields')
            session_id = self._text(payload["session_id"], "session_id")
            generation = self._integer(payload["generation"], "generation", minimum=1)
            if method == "scanner.report.summary":
                return session_summary(self.service, session_id, generation,
                                       include_diagnostics=self._diagnostics(payload))
            return export_session(self.service, session_id, generation, payload["candidate_ids"],
                                  payload["include_images"], payload["note"], payload["context"],
                                  client_log_dir=self.report_log_dir)
        if method == "scanner.target.list":
            self._exact(payload, set())
            return {"targets": self.service.targets()}
        if method == "scanner.recognition.status":
            self._exact(payload, set())
            return self.service.recognition_status()
        if method == 'scanner.session.input.answer':
            from core.cooperative_input import valid_lease
            self._exact(payload, {'session_id','generation','lease_id','decision'})
            if not valid_lease(payload['lease_id']) or not isinstance(payload['decision'],str) or payload['decision'] not in {'approve','decline'}:
                raise ScannerError('invalid_payload', 'invalid input answer')
            return self.service.input_answer(self._text(payload['session_id'],'session_id'),
                self._integer(payload['generation'],'generation',minimum=1), payload['lease_id'], payload['decision'])
        if method == "scanner.session.start":
            if not {"scan_kind", "target_id"}.issubset(payload) or not set(payload).issubset({
                "scan_kind", "target_id", "profile_id", "student_scan_mode", "inventory_scan_profile", "include_diagnostics", "student_identity_filters", "input_policy", "resume_effect_version",
                "inventory_events_version", "student_identity_override",
            }):
                raise ScannerError("invalid_payload", "start payload has invalid fields")
            from core.cooperative_input import POLICY
            from core.scanner_session_input import SESSION_POLICY
            if 'input_policy' in payload and payload['input_policy'] not in (POLICY, SESSION_POLICY):
                raise ScannerError('invalid_payload', 'unsupported input policy')
            profile_id = payload.get("profile_id")
            student_scan_mode = payload.get("student_scan_mode", "single")
            inventory_scan_profile = payload.get("inventory_scan_profile")
            options={'include_diagnostics':self._diagnostics(payload)} if 'include_diagnostics' in payload else {}
            if 'input_policy' in payload: options['input_policy'] = payload['input_policy']
            if 'resume_effect_version' in payload:
                version = payload['resume_effect_version']
                if type(version) is not int or version != 1:
                    raise ScannerError('invalid_payload', 'unsupported resume effect version')
                options['resume_effect_version'] = version
            if 'inventory_events_version' in payload:
                # R-89: no pressing, `input_finished` once and `slot_read` per slot (inventory only).
                events = payload['inventory_events_version']
                if type(events) is not int or events != 1:
                    raise ScannerError('invalid_payload', 'unsupported inventory events version')
                options['inventory_events_version'] = events
            if 'student_identity_override' in payload:
                # N1 (1.0.1): as in the schema, no null and no filters key; the service checks the rest.
                if type(payload['student_identity_override']) is not dict or 'student_identity_filters' in payload:
                    raise ScannerError('invalid_payload', 'student_identity_override needs an object and no filters')
                options['student_identity_override'] = payload['student_identity_override']
            selection_kwargs = ({"student_identity_filters": payload["student_identity_filters"]}
                                if "student_identity_filters" in payload else {})
            return self.service.start(
                self._text(payload["scan_kind"], "scan_kind"),
                self._text(payload["target_id"], "target_id"),
                self._text(profile_id, "profile_id") if profile_id is not None else None,
                self._text(student_scan_mode, "student_scan_mode"),
                self._text(inventory_scan_profile, "inventory_scan_profile")
                if inventory_scan_profile is not None else None,
                **selection_kwargs,
                **options,
            )
        if method in {"scanner.session.cancel", "scanner.session.snapshot", "scanner.session.pause", "scanner.session.resume"}:
            required={'session_id','generation'}
            option={'include_diagnostics'} if method=='scanner.session.snapshot' else set()
            if not required.issubset(payload) or not set(payload).issubset(required|option):
                raise ScannerError('invalid_payload','session payload has invalid fields')
            args = (self._text(payload["session_id"], "session_id"), self._integer(payload["generation"], "generation", minimum=1))
            options={'include_diagnostics':self._diagnostics(payload)} if 'include_diagnostics' in payload else {}
            return getattr(self.service, method.rsplit('.', 1)[1])(*args,**options)
        if method == "scanner.candidate.get":
            self._exact(payload, {"session_id", "generation", "candidate_id"})
            candidate = self.service.candidate(
                self._text(payload["session_id"], "session_id"),
                self._integer(payload["generation"], "generation", minimum=1),
                self._text(payload["candidate_id"], "candidate_id"),
            )
            return {"candidate": candidate}
        if method == "scanner.candidate.review":
            required = {"session_id", "generation", "candidate_id", "expected_candidate_revision", "candidate_payload", "approve", "reason"}
            if not required.issubset(payload) or not set(payload).issubset(required | {"relationship_ranks", "relationship_unowned_ids", "confirmed_fields"}):
                raise ScannerError("invalid_payload", "review payload has invalid fields")
            candidate_payload = self._object(payload["candidate_payload"], "candidate_payload")
            if not isinstance(payload["approve"], bool):
                raise ScannerError("invalid_payload", "approve must be a boolean")
            if "confirmed_fields" in payload and not isinstance(payload["confirmed_fields"], list):
                raise ScannerError("invalid_payload", "confirmed_fields must be an array")
            candidate = self.service.review(
                self._text(payload["session_id"], "session_id"),
                self._integer(payload["generation"], "generation", minimum=1),
                self._text(payload["candidate_id"], "candidate_id"),
                self._integer(payload["expected_candidate_revision"], "expected_candidate_revision", minimum=1),
                candidate_payload,
                approve=payload["approve"],
                reason=self._string(payload["reason"], "reason"),
                relationship_ranks=self._relationship_ranks(payload.get("relationship_ranks")),
                **self._relationship_options(payload),
                confirmed_fields=payload.get("confirmed_fields"),
            )
            return {"candidate": candidate}
        if method == "scanner.candidate.revalidate":
            required = {"session_id", "generation", "candidate_id", "expected_candidate_revision"}
            if not required.issubset(payload) or not set(payload).issubset(required | {"relationship_ranks", "relationship_unowned_ids"}):
                raise ScannerError("invalid_payload", "revalidate payload has invalid fields")
            return {"candidate": self.service.revalidate(
                self._text(payload["session_id"], "session_id"),
                self._integer(payload["generation"], "generation", minimum=1),
                self._text(payload["candidate_id"], "candidate_id"),
                self._integer(payload["expected_candidate_revision"], "expected_candidate_revision", minimum=1),
                self._relationship_ranks(payload.get("relationship_ranks")),
                **self._relationship_options(payload),
            )}
        if method == "scanner.review.quantity_crop":
            self._exact(payload, {"session_id", "generation", "candidate_id", "candidate_revision", "observed_slot"})
            return self.service.quantity_crop(
                self._text(payload["session_id"], "session_id"),
                self._integer(payload["generation"], "generation", minimum=1),
                self._text(payload["candidate_id"], "candidate_id"),
                self._integer(payload["candidate_revision"], "candidate_revision", minimum=1),
                self._integer(payload["observed_slot"], "observed_slot", minimum=0))
        if method == "scanner.review.unresolved_slots":
            self._exact(payload, {"session_id", "generation", "candidate_id"})
            return self.service.unresolved_slots(
                self._text(payload["session_id"], "session_id"),
                self._integer(payload["generation"], "generation", minimum=1),
                self._text(payload["candidate_id"], "candidate_id"),
            )
        if method == "scanner.review.assign_identity":
            required = {
                "session_id", "generation", "candidate_id", "expected_candidate_revision",
                "slot", "identity", "persist",
            }
            self._exact(payload, required)
            if not isinstance(payload["persist"], bool):
                raise ScannerError("invalid_payload", "persist must be a boolean")
            return self.service.assign_inventory_identity(
                self._text(payload["session_id"], "session_id"),
                self._integer(payload["generation"], "generation", minimum=1),
                self._text(payload["candidate_id"], "candidate_id"),
                self._integer(payload["expected_candidate_revision"], "expected_candidate_revision", minimum=1),
                self._integer(payload["slot"], "slot", minimum=0),
                self._text(payload["identity"], "identity"),
                payload["persist"],
            )
        if method == "scanner.review.cancel_detail":
            self._exact(payload, {"session_id", "generation", "check_id"})
            return self.service.cancel_inventory_detail(
                self._text(payload["session_id"], "session_id"),
                self._integer(payload["generation"], "generation", minimum=1),
                self._text(payload["check_id"], "check_id"),
            )
        if method == "scanner.review.read_detail":
            keys = {"session_id", "generation", "candidate_id", "expected_candidate_revision", "slot"}
            if "check_id" in payload:
                keys.add("check_id")
            self._exact(payload, keys)
            return self.service.read_inventory_detail(
                self._text(payload["session_id"], "session_id"), self._integer(payload["generation"], "generation", minimum=1),
                self._text(payload["candidate_id"], "candidate_id"),
                self._integer(payload["expected_candidate_revision"], "expected_candidate_revision", minimum=1),
                self._integer(payload["slot"], "slot", minimum=0),
                self._text(payload["check_id"], "check_id") if "check_id" in payload else None)
        if method in {"scanner.candidate.commit", "scanner.candidate.defer"}:
            required = {"session_id", "generation", "candidate_id", "candidate_revision", "profile_id", "expected_repository_revision", "idempotency_key"}
            self._exact(payload, required)
            operation = self.service.defer_student if method.endswith('.defer') else self.service.commit
            return operation(
                session_id=self._text(payload["session_id"], "session_id"),
                generation=self._integer(payload["generation"], "generation", minimum=1),
                candidate_id=self._text(payload["candidate_id"], "candidate_id"),
                candidate_revision=self._integer(payload["candidate_revision"], "candidate_revision", minimum=1),
                profile_id=self._text(payload["profile_id"], "profile_id"),
                expected_repository_revision=self._integer(payload["expected_repository_revision"], "expected_repository_revision", minimum=0),
                idempotency_key=self._text(payload["idempotency_key"], "idempotency_key"),
            )
        raise ScannerError("unknown_method", "unknown scanner method")

    @staticmethod
    def _error(request_id: str, method: str, code: str, message: str, details: dict[str, Any] | None = None) -> dict[str, Any]:
        error: dict[str, Any] = {"code": code, "message": message}
        if details:
            error["details"] = details
        return {"protocol": 1, "id": request_id, "type": "response", "method": method, "payload": {"error": error}}

    @staticmethod
    def _object(value: object, label: str) -> dict[str, Any]:
        if not isinstance(value, dict):
            raise ScannerError("invalid_payload", f"{label} must be an object")
        return value

    @staticmethod
    def _diagnostics(payload):
        value=payload.get('include_diagnostics',False)
        if type(value) is not bool:
            raise ScannerError('invalid_payload','include_diagnostics must be a boolean')
        return value

    @staticmethod
    def _exact(value: dict[str, Any], fields: set[str]) -> None:
        if set(value) != fields:
            raise ScannerError("invalid_payload", f"payload fields must be {sorted(fields)}")

    @staticmethod
    def _text(value: object, label: str) -> str:
        if not isinstance(value, str) or not value:
            raise ScannerError("invalid_payload", f"{label} must be a non-empty string")
        return value

    @staticmethod
    def _string(value: object, label: str) -> str:
        if not isinstance(value, str):
            raise ScannerError("invalid_payload", f"{label} must be a string")
        return value

    @staticmethod
    def _integer(value: object, label: str, *, minimum: int) -> int:
        if not isinstance(value, int) or isinstance(value, bool) or value < minimum:
            raise ScannerError("invalid_payload", f"{label} must be an integer >= {minimum}")
        return value

    @staticmethod
    def _relationship_ranks(value: object) -> dict[int, int] | None:
        if value is None:
            return None
        if not isinstance(value, dict):
            raise ScannerError("invalid_payload", "relationship_ranks must be an object")
        try:
            return relationship_inputs(value, [])[0]
        except ValueError as exc:
            raise ScannerError('invalid_payload', str(exc)) from exc

    @staticmethod
    def _relationship_options(payload):
        if 'relationship_ranks' in payload and payload['relationship_ranks'] is None:
            raise ScannerError('invalid_payload', 'relationship_ranks must be an object')
        if 'relationship_unowned_ids' not in payload:
            return {}
        value = payload['relationship_unowned_ids']
        if not isinstance(value, list):
            raise ScannerError('invalid_payload', 'relationship_unowned_ids must be an array')
        try:
            relationship_inputs(payload.get('relationship_ranks', {}), value)
        except ValueError as exc:
            raise ScannerError('invalid_payload', str(exc)) from exc
        return {'relationship_unowned_ids': value}
