"""Bounded, cancel-aware recovery of the device's first weapon-unlock animation."""
from __future__ import annotations

from core.scanner_session import ScannerError
from core import recognition_thresholds as rt

WAIT_SECONDS = rt.value('student.weapon.unlock.wait_seconds')


def should_recapture(observations, state):
    star = observations.get('student_star')
    if star is not None and star.confirmed and type(star.value) is int and star.value < 5:
        return False
    return not (state.confirmed and state.value == 'weapon_equipped'
                and all(observations.get(key) is not None and observations[key].confirmed
                        for key in ('weapon_level', 'weapon_star')))


def recapture_same_student(capture, identify, expected_ref, target, cancel):
    """One full-frame capture only; no key/click and no identity retry loop."""
    if cancel.wait(WAIT_SECONDS):
        raise ScannerError('cancelled', 'weapon unlock wait cancelled')
    frame = capture.wait_stable(target, cancel)
    try:
        if cancel.is_set():
            raise ScannerError('cancelled', 'weapon unlock capture cancelled')
        identity = identify(frame)
        if identity is None or identity.student_ref != expected_ref:
            raise ScannerError('identity_unconfirmed', 'weapon unlock recapture changed or lost the student identity')
        return frame
    except BaseException:
        frame.close()
        raise
