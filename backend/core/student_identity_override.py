"""N1 (1.0.1): a single student scan reads the screen as the student the user named.

The named student replaces only the portrait match, after the basic tab is verified and without entry input. A
confident portrait of another base student refuses it. All five attribute axes read before identity must be accepted
and equal the named student's metadata, runtime and canonical alike (the build_candidates rule for form one). The
candidate keeps an uncertain user_selected_student row until the user confirms that student in review; the named
student is never a training label and no portrait sample is stored.
"""
from __future__ import annotations

import math
import re

from core import student_meta
from core.runtime_paths import resolve_metadata_catalog_path
from core.scanner_session import ScannerError
from core.student_attribute_filter import AXES, _canonical_snapshot, normalized
from core.student_identity_recovery import StudentIdentity

SOURCE = "user_selected_student"
_STUDENT_ID = re.compile(r"[a-z0-9_]{1,128}")


def override_payload(value):
    """The named base student ID; every refusal comes before the session starts (no game input)."""
    if not isinstance(value, dict) or set(value) != {"student_id"}:
        raise ScannerError("invalid_payload", "student_identity_override must be an object with student_id only")
    student_id = value["student_id"]
    if not isinstance(student_id, str) or _STUDENT_ID.fullmatch(student_id) is None:
        raise ScannerError("invalid_payload", "student_identity_override.student_id must be a base student ID")
    if student_meta.get(student_id) is None:
        reason = "unknown_student"
    elif student_meta.is_jp_only(student_id):
        reason = "not_kr_released"
    elif student_meta.is_multi_form(student_id):
        reason = "multi_form"
    else:
        return student_id
    raise ScannerError("identity_override_not_allowed", "the named student cannot be read this way",
                       details={"reason": reason, "student_id": student_id})


def expected_axes(student_id):
    """The named student's five axes; an axis is None when runtime and canonical metadata disagree or lack it."""
    try:
        catalog, _prefix = _canonical_snapshot(resolve_metadata_catalog_path().read_bytes())
    except (OSError, ValueError, TypeError, AttributeError):
        return dict.fromkeys(AXES)
    row = catalog["students"].get(student_id)
    canonical = dict(row) if isinstance(row, dict) else {}
    forms = catalog["forms"].get(student_id, [])
    if not isinstance(forms, list):
        canonical = {}
    elif forms:
        canonical = {**canonical, **forms[0]} if isinstance(forms[0], dict) else {}
    expected = {}
    for axis in AXES:
        value = normalized(axis, student_meta.field_for_form(student_id, axis, 1))
        expected[axis] = value if value is not None and value == normalized(axis, canonical.get(axis)) else None
    return expected


def _number(value):
    """A finite score for the evidence details (stored as JSON), else None."""
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        return None
    return float(value)


def check_axes(student_id, observations):
    """("match" | "mismatch" | "unverified", axes): only an accepted value counts, and a differing axis wins."""
    expected = expected_axes(student_id)
    axes = {}
    for axis in AXES:
        seen = observations.get(axis) if isinstance(observations, dict) else None
        seen = seen if isinstance(seen, dict) else {}
        observed = normalized(axis, seen.get("value")) if seen.get("accepted") is True else None
        axes[axis] = {"observed": observed, "expected": expected[axis],
                      "score": _number(seen.get("score")), "margin": _number(seen.get("margin"))}
    if any(row["observed"] is not None and row["expected"] is not None and row["observed"] != row["expected"]
           for row in axes.values()):
        return "mismatch", axes
    if any(row["observed"] is None or row["expected"] is None for row in axes.values()):
        return "unverified", axes
    return "match", axes


def selected_identity(student_id, found, observations):
    """The named student as this screen's identity, and the details its evidence row keeps."""
    portrait = getattr(found, "student_ref", None)
    if portrait is not None and student_meta.split_form_ref(portrait)[0] != student_id:
        raise ScannerError("identity_override_conflict", "the portrait on screen is another student",
                           details={"student_id": student_id, "recognized_ref": portrait})
    result, axes = check_axes(student_id, observations)
    if result == "mismatch":
        raise ScannerError("identity_override_mismatch", "an attribute on screen differs from the named student",
                           details={"student_id": student_id, "axes": axes})
    if result != "match":
        raise ScannerError("identity_override_unverified", "the attributes on screen could not all be checked",
                           details={"student_id": student_id, "axes": axes})
    return StudentIdentity(student_id, None, None, SOURCE), {"portrait_ref": portrait, "axes": axes}


def evidence_row(student_id, details):
    """The uncertain student_id row of a named student; review_required stays true until it is confirmed."""
    return {"field": "student_id", "status": "uncertain", "source": SOURCE, "confidence": None,
            "note": "student selected by the user; portrait match skipped; five attribute axes matched",
            "details": {"selected_student_id": student_id, **details}}


def is_selected_row(row):
    return isinstance(row, dict) and row.get("field") == "student_id" and row.get("source") == SOURCE


def confirm_selected(evidence):
    """The user confirmed the named student in an explicit revalidation; the row keeps its source."""
    return [{**row, "status": "verified", "confidence": 1.0,
             "note": "student selected by the user and confirmed in the scanner review workspace"}
            if is_selected_row(row) else row for row in evidence]
