"""G1: rejoin a verified prefix after a scroll lost the entire overlap.

The scrollbar steers the wheel only. Never assign a slot from a thumb estimate.
"""
from statistics import median
from core import recognition_thresholds as rt
from core.scan_context import ScanContext
from core.scanner_session import ScannerError


class UnmatchedPageShift(ScannerError):
    def __init__(self, kind, residual=None):
        message = ("scrollbar and image shifts disagree" if residual is None
                   else f"{kind} shift unmatched residual={residual:.2f}")
        super().__init__("inventory_scroll_unverified", message)
        self.kind = kind


def thumb(frame, viewport):
    """KR 720p list gutter. Require a single contiguous handle on three scanlines."""
    if frame.size != (1280, 720):
        return None
    top, bottom = (round(viewport[k] * frame.height) for k in ("y1", "y2"))
    # Same horizontal track as the navigation input's right padding, sampled inside its shaft.
    with frame.crop((1242, top, 1245, bottom)) as strip, strip.convert("RGB") as rgb:
        pixels = rgb.load()
        runs = []
        for x in range(3):
            ink = []
            for y in range(rgb.height):
                r, g, b = pixels[x, y]
                if r + g + b < 3 * 160:
                    ink.append(y)
            if len(ink) < 12 or ink[-1] - ink[0] + 1 != len(ink):
                return None
            r, g, b = pixels[x, ink[len(ink) // 2]]
            if not r < g < b:
                return None
            runs.append((ink[0], len(ink)))
    starts, heights = zip(*runs)
    if max(starts) - min(starts) > 3 or max(heights) - min(heights) > 4:
        return None
    return median(starts), median(heights)


def lost_overlap(nav, scan, moved):
    """A repetitive list can match the wrong row even below the residual limit.

    A thumb disagreement is a veto only: never use the estimated offset for indexing.
    """
    if (not getattr(scan, "prepared", None) or scan.source_size != (1280, 720) or scan.gutter_calibration is None
            or scan.read_until < 0 or len(scan.seen_crops) < 2 or not getattr(nav, "_scan_slots", None)
            or scan.source_kind not in nav._scan_slots):
        return False
    view = nav.regions["list_viewport"][scan.source_kind]
    start, end = thumb(scan.frame, view), thumb(moved.frame, view)
    if start is None or end is None or abs(end[1] - start[1]) > 4:
        return False
    slots = nav.grid_slots(scan.source_kind)
    pitch = slots[5]["cy"] - slots[0]["cy"]
    estimate = (end[0] - start[0]) * (view["y2"] - view["y1"]) / start[1]
    # A one-row alias beyond two rows is a reason to re-observe, not proof of a gap.
    if estimate > 2 * pitch and estimate - moved.shift > pitch:
        nav.trace.append(dict(rejoin_alias=True, predicted_px=round(estimate * scan.frame.height),
                              measured_px=round(moved.shift * scan.frame.height)))
        return True
    return False


def rejoin(nav, scan, cancel, failure):
    """Return an owned frame and measured net advance, or keep the original failure."""
    source = scan.source_kind
    if (not getattr(scan, "prepared", None) or not scan.prepared.filter_verified or not scan.prepared.sort_verified
            or scan.gutter_calibration is None or scan.read_until < 0 or len(scan.seen_crops) < 2
            or not callable(getattr(nav.capture, "scroll", None))):
        raise failure
    view = nav.regions["list_viewport"][source]
    origin = thumb(scan.frame, view)
    if origin is None:
        raise failure
    slots = nav.grid_slots(source)
    h = scan.frame.height
    pitch = (slots[5]["cy"] - slots[0]["cy"]) * h
    extent = (view["y2"] - view["y1"]) * h
    point = (slots[2]["cx"], (view["y1"] + view["y2"]) / 2)
    context = ScanContext.of(scan.target).replace(cancel=cancel, scroll_point=point)
    # Keep two complete rows for independent icon verification. The first gain is
    # a conservative steering estimate; update from each actual reverse movement.
    previous = None
    for attempt in range(7):
        if cancel.is_set():
            raise ScannerError("cancelled", "inventory rejoin cancelled")
        current, _ = nav.settled_after(scan.target, cancel, source)
        try:
            if current.size != scan.frame.size:
                raise ScannerError("input_geometry_changed", "inventory client size changed during rejoin")
            if nav.detail_recognizer.classify(current) != source or len(nav.gutter_tops(current, source)) < 2:
                raise failure
            pos = thumb(current, view)
            if pos is None or abs(pos[1] - origin[1]) > 4:
                raise failure
            estimate = (pos[0] - origin[0]) * extent / origin[1]
            shift, residual = nav.measure_shift(scan.frame, current, source)
            net = shift * h
            nav.trace.append(dict(rejoin=attempt, thumb_px=pos[0], estimated_px=round(estimate, 1),
                                  net_px=round(net), residual=round(residual, 3)))
            if estimate <= 0:
                raise failure
            if (residual <= rt.value("inventory.shift.max_residual")
                    and shift > rt.value("inventory.shift.no_motion") and abs(net - estimate) < pitch / 2):
                visible = nav.page_slots(source, scan.offset + shift)
                if scan.read_until + 1 in visible and len(scan.seen_crops.keys() & visible.keys()) >= 2:
                    return current.copy(), shift
            # No backwards input for ordinary recognition failures or near-stationary frames.
            if attempt == 6 or estimate <= 2 * pitch:
                raise failure
            if previous is None:
                gain = estimate / 30 if failure.kind == "wheel" else pitch / 4
            else:
                old, delta = previous
                if estimate >= old:
                    raise failure
                gain = (old - estimate) / delta
            delta = max(1, min(12, round((estimate - 1.75 * pitch) / gain)))
            previous = estimate, delta
            if cancel.is_set():
                raise ScannerError("cancelled", "inventory rejoin cancelled")
            nav.capture.scroll(context, delta)
            nav.trace.append(dict(input="rejoin_wheel", delta=delta, attempt=attempt+1))
        finally:
            current.close()
    raise failure

