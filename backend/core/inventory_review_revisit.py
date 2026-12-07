"""Revisit equipment when the previously selected tile is outside the viewport."""
from core.scanner_matching import ratio_crop
from core.inventory_order_review import matches_review_art
from core.scanner_session import ScannerError


def first_selection(scan, cancel, visible, recovery):
    """Remember a positively observed first-page selection and its detail identity."""
    indices = sorted(visible)
    slots = [visible[i] for i in indices]
    try:
        frame, position = recovery.observe_selection(
            scan.target, cancel, scan.frame, scan.source_kind, slots=slots)
    except ScannerError as exc:
        if exc.code == 'inventory_selection_unknown':
            return None
        raise
    with frame:
        identity = recovery.recognizer.read(frame, scan.source_kind).identity
    if identity in scan.allowed_ids:
        return indices[position], identity, slots, position
    return None


def read_offscreen(adapter, scan, cancel, original, visible, index, specimen, alternatives):
    """Click only from a known grid with a known offscreen selection. Verify both returns."""
    recovery = adapter.detail_recovery
    reader = recovery.recognizer
    source, target = scan.source_kind, scan.target
    origin_index, origin_id, first_slots, origin_position = original
    indices = sorted(visible)
    slots = [visible[i] for i in indices]
    position = indices.index(index)

    def same_card(frame):
        with ratio_crop(frame, visible[index]) as current:
            return matches_review_art(current, specimen, alternatives)

    def check(condition, code, details=None):
        if cancel.is_set():
            raise ScannerError('cancelled', 'inventory revisit cancelled')
        if not condition:
            raise ScannerError(code, '장비 목록의 위치 또는 선택을 확인할 수 없습니다.', details=details)

    with adapter.capture.wait_stable(target, cancel) as before:
        check(recovery.same_grid(scan.frame, before, source, slots), 'inventory_page_changed')
        # The four checks before any input, in their original order; the error names the first that failed
        # (gate 15 live, equipment 112: stopped here without saying which).
        reason = ('origin_visible' if origin_index in visible
                  else 'selection_visible' if reader.selected(before, source, slots) is not None
                  else 'detail_not_origin' if reader.read(before, source).identity != origin_id
                  else 'card_changed' if not same_card(before) else None)
        if reason is not None:
            if cancel.is_set():
                raise ScannerError('cancelled', 'inventory revisit cancelled')
            adapter.navigation.restore_first_page(target, cancel, before, first=scan.first_page,
                                                  rows=(scan.read_until + 5)//5)
            raise ScannerError('inventory_detail_unconfirmed', '목록 카드와 기존 선택을 대조할 수 없습니다.',
                               details={'revisit_check': reason})
        with recovery.click_from_offscreen(target, cancel, before, source, position, slots, origin_id, same_card) as selected:
            identity = reader.read(selected, source).identity
            matched = same_card(selected) and identity in scan.allowed_ids and identity != origin_id
            # This is the last verified selection. Never navigate after a screen change.
            current, _ = recovery.observe_selection(target, cancel, selected, source, position, slots)
            with current:
                adapter.navigation.restore_first_page(target, cancel, current, first=scan.first_page,
                                                      rows=(scan.read_until + 5)//5)
    with adapter.capture.wait_stable(target, cancel) as first:
        check(recovery.same_grid(scan.first_page, first, source, first_slots, {origin_position}),
              'inventory_restore_failed')
        now = reader.selected(first, source, first_slots)
        active = reader.read(first, source).identity
        if active == origin_id:
            proof, _ = recovery.observe_selection(target, cancel, first, source, origin_position, first_slots)
            proof.close()
        elif now is None and identity and active == identity:
            with recovery.click_from_offscreen(target, cancel, first, source, origin_position, first_slots, identity) as restored:
                check(reader.read(restored, source).identity == origin_id, 'inventory_restore_failed')
        else:
            raise ScannerError('inventory_restore_failed', '원래 장비 선택을 확인할 수 없습니다.')
    check(matched, 'inventory_detail_unconfirmed', {'revisit_check': 'after_click'})
    return identity
