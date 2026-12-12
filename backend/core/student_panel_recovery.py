"""Bounded panel transitions; visual state is independent of input API success."""
from __future__ import annotations

from dataclasses import dataclass
from functools import lru_cache
from threading import Event
from time import monotonic
from typing import Any, Protocol

from PIL import Image

from core.scanner_session import ScannerError
from core.cooperative_input import SectionStopped
from core.scan_context import ScanContext
from core.student_scan_recognizer import Observation, ratio_crop
from core.recognition_image_ops import color_similarity
from core import recognition_thresholds as rt
from core import weapon_panel_diagnostics as wpd
from core import native_navigation_headers as local_headers


PANEL_CLOSE_KEYS = {"weapon": "weapon_menu_quit_button", "equipment": "equipmentmenu_quit_button",
                    "skill": "skillmenu_quit_button", "stat": "statmenu_quit_button"}
TAB_KEYS = {"basic": "basic_info_button", "level": "levelcheck_button", "star": "star_menu_button"}


class PanelMenu(Protocol):
    """One student detail panel: open and return a verified frame, re-read it, close back to basic.

    ``recapture`` is needed only by callers that read with ``attempts > 1``.
    """

    def capture(self, target: dict[str, Any], cancel: Event) -> Image.Image: ...
    def recapture(self, target: dict[str, Any], cancel: Event) -> Image.Image: ...
    def close(self, target: dict[str, Any]) -> None: ...


def merge_observation(previous: Observation | None, current: Observation) -> Observation:
    """Keep known values; a confirmed disagreement is sticky review evidence."""
    if previous is None:
        return current
    if previous.source == "panel_value_conflict":
        return previous
    if previous.confirmed and current.confirmed and previous.value != current.value:
        return Observation(previous.value, min(previous.confidence, current.confidence), "uncertain",
                           "panel_value_conflict", f"{previous.source}={previous.value};{current.source}={current.value}")
    if previous.confirmed:
        return previous
    if current.confirmed or current.confidence > previous.confidence:
        return current
    return previous


def read_panel_fields(menu, kind, target, cancel, initial, fields, read, *, attempts=1, retry_if=None):
    from core.cooperative_native import run_transaction
    port = getattr(menu, 'port', None) or getattr(getattr(menu, 'recovery', None), 'capture', None)
    def collect():
        with wpd.collecting(target, kind):
            return _read_panel_fields(menu,kind,target,cancel,initial,fields,read,attempts=attempts,retry_if=retry_if)
    return run_transaction(port,target,cancel,collect)


def _read_panel_fields(menu, kind, target, cancel, initial, fields, read, *, attempts=1, retry_if=None):
    """Only a verified return makes a panel read failure recoverable as partial."""
    trace = ScanContext.of(target).recognition_trace
    weapon = trace.current.get('weapon') if trace is not None and trace.current and kind == 'weapon' else None
    if weapon is not None:trace.stage('weapon_detail')
    merged = {field: initial[field] for field in fields if field in initial}
    frame = None
    interrupted = False
    try:
        try:
            frame = menu.capture(target, cancel)
            if weapon is not None:weapon["detail_opened"] = True
            for attempt in range(attempts):
                if cancel.is_set():
                    raise ScannerError("cancelled", "panel reading cancelled")
                if attempt:
                    frame.close()
                    frame = None
                    frame = menu.recapture(target, cancel)
                if weapon is not None:weapon["detail_attempts"] = attempt + 1
                try:
                    port = getattr(menu, 'port', None) or getattr(getattr(menu, 'recovery', None), 'capture', None)
                    with wpd.reading(), wpd.event('detail_read', port, target):
                        observed = read(frame)
                except (ValueError, OSError) as exc:
                    raise ScannerError("panel_read_failed", str(exc)) from exc
                for field in fields:
                    if field in observed:
                        merged[field] = merge_observation(merged.get(field), observed[field])
                if all(field in merged and (merged[field].confirmed or merged[field].source == "panel_value_conflict") for field in fields):
                    break
                if retry_if is not None and not retry_if(merged):
                    break
        except SectionStopped:
            interrupted = True
            recovery = getattr(menu, "recovery", None)
            if isinstance(recovery, StudentPanelRecovery):
                recovery.interrupt()
            raise
        finally:
            if frame is not None:
                frame.close()
            try:
                if not interrupted:
                    menu.close(target)
                if weapon is not None:
                    returned = not interrupted and getattr(getattr(menu, 'recovery', None), 'state', None) == 'basic'
                    weapon['restore'] = 'basic' if returned else 'unknown'
            except Exception:
                if weapon is not None:weapon['restore'] = 'failed'
                raise
    except ScannerError as exc:
        safe = (exc.details.get("screen_state") == "basic"
                or getattr(getattr(menu, "recovery", None), "state", None) == "basic")
        if not safe or exc.code not in {"panel_open_failed", "panel_unconfirmed", "capture_failed", "capture_timeout", "panel_read_failed"}:
            raise
        merged[f"{kind}_panel"] = Observation(None, 0, "partial", "panel_recovery", exc.code+";same-student basic restored")
    if any(field not in merged or not merged[field].confirmed for field in fields):
        merged.setdefault(f"{kind}_panel", Observation(None, 0, "partial", "panel_recovery", "fields unresolved after bounded reads"))
    return merged


@dataclass(frozen=True, slots=True)
class PanelIdentity:
    student_ref: str
    attributes: dict[str, str]
    portrait: Image.Image
    # N1 (1.0.1): a student the user named; same_student then compares the five attributes.
    selected: bool = False

    def __iter__(self):
        # Recovery and existing callers close each retained crop on release.
        yield self.portrait


class _PanelReference:
    """Fixed half of the signed correlation, retaining the original summation order."""

    def __init__(self, template):
        self.size = template.size
        with template.convert("L") as grey:
            self.pixels = grey.tobytes()
        mean = sum(self.pixels) / len(self.pixels)
        self.centered = tuple(value - mean for value in range(256))
        self.energy = sum(self.centered[value] ** 2 for value in self.pixels)

    def score(self, crop):
        with crop.convert("L") as grey, grey.resize(self.size, Image.Resampling.LANCZOS) as scaled:
            pixels = scaled.tobytes()
        mean = sum(pixels) / len(pixels)
        centered = tuple(value - mean for value in range(256))
        squares = tuple(value ** 2 for value in centered)
        numerator = sum(centered[a] * self.centered[b] for a, b in zip(pixels, self.pixels, strict=True))
        denominator = (sum(squares[value] for value in pixels) * self.energy) ** 0.5
        return max(-1.0, min(1.0, numerator / denominator)) if denominator else 0.0


class StudentPanelRecognizer:

    def __init__(self, catalog):
        self._catalog = catalog
        self._portraits = None
        self._identity_reader = None
        self.regions = catalog.region_for_purpose("student", "student-panel-regions")
        self.portrait_region = catalog.region("student")["student_texture_region"]
        self.templates = {}
        self._references = {}
        self._header_guards = {}
        self.panel_indeterminate = False
        for asset in catalog.assets("student", "student-panel-template"):
            if local_headers.generated_asset(asset):
                self._header_guards[asset.identity] = local_headers.Guard(asset,catalog.resolve(asset.path))
            with Image.open(catalog.resolve(asset.path)) as source:
                self.templates[asset.identity] = source.convert("RGB")
        if set(self.templates) != set(PANEL_CLOSE_KEYS) | set(TAB_KEYS):
            self.close()
            raise ScannerError("template_missing", "panel titles and active tabs are required")
        self.scores = {}

    def _correlation(self, state, crop):
        if state not in self._references:
            self._references[state] = _PanelReference(self.templates[state])
        return self._references[state].score(crop)

    def classify(self, frame):
        scores = {}
        bounds = {}
        for state, template in self.templates.items():
            crop = ratio_crop(frame, self.regions[TAB_KEYS.get(state, "title")])
            try:
                if state in self._header_guards:
                    bounds[state] = self._header_guards[state].score_bounds(crop,tab=state in TAB_KEYS,
                            correlation_floor=rt.value("student.panel.tab.correlation_floor"))
                    scores[state] = bounds[state][0]
                    continue
                correlation = self._correlation(state, crop)
                color = color_similarity(crop, template)
                # Active tabs depend on both light surface and dark glyphs. A separate
                # NCC floor tolerates 1280 glyph antialiasing without accepting blank UI.
                scores[state] = (color if correlation >= rt.value("student.panel.tab.correlation_floor") else 0) if state in TAB_KEYS else .7 * correlation + .3 * color
            finally:
                crop.close()
        self.scores = scores
        if self._header_guards:
            for k,v in scores.items(): bounds.setdefault(k,(v,v))
            state, self.panel_indeterminate = self._bounded_state(bounds)
            return state
        titles = sorted(PANEL_CLOSE_KEYS, key=lambda name: scores[name], reverse=True)
        if scores[titles[0]] >= rt.value("student.panel.title.score") and scores[titles[0]] - scores[titles[1]] >= rt.value("student.panel.title.margin"):
            return titles[0]
        # Do not accept a dimmed underlying tab when a panel title is ambiguous.
        if scores[titles[0]] >= rt.value("student.panel.title.ambiguous"):
            return "unknown"
        tabs = [name for name in TAB_KEYS if scores[name] >= rt.value("student.panel.tab.score")]
        return tabs[0] if len(tabs) == 1 else "unknown"

    @staticmethod
    def _bounded_state(bounds):
        gate=rt.value("student.panel.title.score")
        gap=rt.value("student.panel.title.margin")
        ambiguous=rt.value("student.panel.title.ambiguous")
        possible_title=False
        for name in PANEL_CLOSE_KEYS:
            low,high=bounds[name]
            rivals=[bounds[k] for k in PANEL_CLOSE_KEYS if k!=name]
            if low>=gate and low-max(r[1] for r in rivals)>=gap:
                return name,False
            possible_title |= high>=gate and high-max(r[0] for r in rivals)>=gap
        if possible_title:return "unknown",True
        if max(bounds[k][0] for k in PANEL_CLOSE_KEYS)>=ambiguous:return "unknown",False
        tab_gate=rt.value("student.panel.tab.score")
        certain=[k for k in TAB_KEYS if bounds[k][0]>=tab_gate]
        possible=[k for k in TAB_KEYS if bounds[k][1]>=tab_gate]
        if len(certain)>1 or not possible:return "unknown",False
        if max(bounds[k][1] for k in PANEL_CLOSE_KEYS)<ambiguous and certain==possible and len(certain)==1:
            return certain[0],False
        return "unknown",True

    def _student_ref(self, frame):
        from core.student_identity_recovery import StudentIdentityRecognizer
        from core.student_matcher_adapter import StudentMatcherAdapter
        from core.student_portrait_pack import StudentPortraitMatcher

        if self._portraits is None:
            self._portraits = StudentPortraitMatcher(self._catalog)
        if self._identity_reader is None:
            self._identity_reader = StudentIdentityRecognizer(self._catalog)
            self._canonical_ref = lru_cache(maxsize=1024)(StudentMatcherAdapter._canonical_student_ref)
        found = self._identity_reader.identify(
            frame, self._portraits, self.portrait_region, self._canonical_ref,
            rt.value("student.identity.template.score"), rt.value("student.identity.template.margin"),
        )
        if found is None or not self._identity_reader.last_attributes:
            return None
        # During transitions the illustration may still belong to the previous
        # student. Require agreement with independently read basic-screen icons.
        evidence = self._identity_reader.last_filter_evidence
        if found.student_ref not in evidence["axis_intersection_refs"]:
            return None
        return found.student_ref

    def _selected_attributes(self, frame, selected_ref):
        """N1 (1.0.1): the five attributes on screen when all equal the named student's metadata, else None."""
        from core.student_identity_override import check_axes
        from core.student_identity_recovery import StudentIdentityRecognizer
        from core.student_matcher_adapter import StudentMatcherAdapter

        if self._identity_reader is None:
            self._identity_reader = StudentIdentityRecognizer(self._catalog)
            self._canonical_ref = lru_cache(maxsize=1024)(StudentMatcherAdapter._canonical_student_ref)
        try:
            self._identity_reader.attributes(frame)
        except (OSError, ValueError, KeyError, TypeError, ScannerError):
            return None
        if check_axes(selected_ref, self._identity_reader.last_attribute_observations)[0] != "match":
            return None
        return dict(self._identity_reader.last_attributes)

    def identity(self, frame, selected_ref=None):
        if selected_ref is not None:
            # N1 (1.0.1): a named student has no portrait identity; its baseline is its five matching attributes.
            attributes = self._selected_attributes(frame, selected_ref)
            if attributes is None:
                raise ScannerError("panel_student_changed", "selected student could not be verified")
            return PanelIdentity(selected_ref, attributes, ratio_crop(frame, self.portrait_region), True)
        ref = self._student_ref(frame)
        if ref is None:
            raise ScannerError("panel_student_changed", "starting student could not be verified")
        return PanelIdentity(ref, dict(self._identity_reader.last_attributes), ratio_crop(frame, self.portrait_region))

    def same_student(self, frame, baseline):
        with ratio_crop(frame, self.portrait_region) as current:
            if color_similarity(current, baseline.portrait) < rt.value("student.panel.same_student.portrait_color"):
                return False
        if getattr(baseline, "selected", False):
            # N1 (1.0.1): the return screen shows the same five attributes, all equal to the named student's.
            return self._selected_attributes(frame, baseline.student_ref) == baseline.attributes
        if self._student_ref(frame) != baseline.student_ref:
            return False
        current_attributes = self._identity_reader.last_attributes
        shared = current_attributes.keys() & baseline.attributes.keys()
        return bool(shared) and all(current_attributes[key] == baseline.attributes[key] for key in shared)

    def close(self):
        if self._identity_reader is not None:
            self._identity_reader.close()
            self._identity_reader = None
        if self._portraits is not None:
            self._portraits.close()
            self._portraits = None
        for image in self.templates.values():
            image.close()
        self.templates.clear()
        self._references.clear()
        self._header_guards.clear()


class StudentPanelRecovery:
    OPEN_CAPTURES, OPEN_SECONDS, CLOSE_SECONDS = 4, 4.0, 5.0

    def __init__(self, capture, catalog, *, recognizer=None):
        self.capture = capture
        self.recognizer = recognizer or StudentPanelRecognizer(catalog)
        self.regions = self.recognizer.regions
        self.baseline = None
        self.target_id = None
        self.state = "unknown"
        self.trace = []

    @staticmethod
    def _center(region):
        return ((region["x1"] + region["x2"]) / 2, (region["y1"] + region["y2"]) / 2)

    def _observe(self, target, cancel, deadline):
        if cancel.is_set():
            raise ScannerError("cancelled", "panel transition cancelled")
        remaining = deadline - monotonic()
        if remaining <= 0:
            raise ScannerError("panel_timeout", "panel observation budget exhausted")
        with wpd.event('capture', self.capture, target):
            frame = self.capture.wait_stable(target, cancel, timeout=min(1.0, remaining))
        try:
            with wpd.event('menu_check', self.capture, target, self) as diagnostic:
                self.state = self.recognizer.classify(frame)
                wpd.classified(diagnostic, self)
                self.trace.append({"state": self.state, "scores": dict(self.recognizer.scores)})
                if cancel.is_set():
                    raise ScannerError("cancelled", "cancelled during panel observation")
                if self.state == "basic" and self.baseline is not None and not self.recognizer.same_student(frame, self.baseline):
                    self.state = "unknown"
                    raise ScannerError("panel_student_changed", "return screen belongs to another student")
            return frame
        except Exception:
            frame.close()
            raise

    def _poll(self, target, cancel, expected, deadline, count):
        for index in range(count):
            delay = .35 if index == count - 1 else .15
            if cancel.wait(min(delay, max(0, deadline - monotonic()))):
                raise ScannerError("cancelled", "panel transition cancelled")
            try:
                frame = self._observe(target, cancel, deadline)
            except ScannerError as exc:
                if exc.code not in {"capture_failed", "capture_timeout", "panel_timeout"}:
                    raise
                self.state = "unknown"
                self.trace.append({"error": exc.code})
                continue
            if self.state == expected:
                return frame
            frame.close()
        with wpd.event('menu_check', self.capture, target, self) as diagnostic:
            # No new classification here: preserve only a verified last observation.
            if self.state != 'unknown':
                wpd.classified(diagnostic, self)
            raise ScannerError("panel_unconfirmed", f"expected {expected}; observed {self.state}")

    @wpd.phase('open')
    def open(self, target, cancel, panel, button):
        if self.baseline is not None:
            raise ScannerError("panel_active", "previous panel has not returned safely")
        self.trace = []
        target = ScanContext.of(target).replace(cancel=cancel)
        deadline = monotonic() + self.OPEN_SECONDS
        frame = self._observe(target, cancel, deadline)
        try:
            if self.state != "basic":
                raise ScannerError("panel_wrong_start", "open requires verified basic tab")
            selected = target.get("student_identity_override")
            # N1 (1.0.1): a named student starts from its five attributes, not from a portrait identity.
            self.baseline = (self.recognizer.identity(frame, selected_ref=selected["student_id"])
                             if isinstance(selected, dict) else self.recognizer.identity(frame))
            if target.panel_student_ref is not None and getattr(self.baseline, "student_ref", None) != target.panel_student_ref:
                self.interrupt()
                raise ScannerError("panel_student_changed", "student changed before opening the growth panel")
            self.target_id = target.get("target_id")
        finally:
            frame.close()
        try:
            with wpd.event('open_input', self.capture, target):
                self.capture.click(target, *self._center(button))
            self.trace.append({"input": "open", "panel": panel})
            return self._poll(target, cancel, panel, deadline, self.OPEN_CAPTURES)
        except SectionStopped:
            self.interrupt()
            raise
        except Exception as exc:
            if isinstance(exc, ScannerError) and exc.code == "panel_student_changed":
                self.interrupt()
                raise
            self.restore(target)
            if cancel.is_set():
                raise ScannerError("cancelled", "panel opening cancelled; basic restored") from exc
            if isinstance(exc, ScannerError) and (exc.code.startswith("input_") or exc.code.startswith("target_")):
                raise
            raise ScannerError("panel_open_failed", "panel did not open; basic restored",
                               details={"screen_state": "basic"}) from exc

    @wpd.phase('read')
    def recapture(self, target, cancel, panel):
        if self.baseline is None or target.get("target_id") != self.target_id:
            raise ScannerError("panel_not_active", "recapture has no matching open panel")
        return self._poll(ScanContext.of(target).replace(cancel=cancel), cancel, panel, monotonic() + 2.0, 2)

    def _clear_baseline(self):
        for image in self.baseline or ():
            image.close()
        self.baseline = None
        self.target_id = None

    def interrupt(self):
        """Drop the unverified baseline without issuing input on the stopped lease."""
        self.state = "unknown"
        self._clear_baseline()

    @wpd.phase('restore')
    def restore(self, target):
        if self.baseline is None:
            return
        if target.get("target_id") != self.target_id:
            raise ScannerError("panel_target_changed", "cleanup target differs from open target")
        cleanup = ScanContext.of(target).replace(cleanup=True, cancel=Event())
        cancel = cleanup.cancel
        deadline = monotonic() + self.CLOSE_SECONDS
        try:
            for attempt in range(4):
                try:
                    frame = self._poll(cleanup, cancel, "basic", deadline, 1 if attempt == 0 else 2)
                    frame.close()
                    return
                except ScannerError as exc:
                    if exc.code != "panel_unconfirmed":
                        raise
                if attempt == 3 or monotonic() >= deadline:
                    break
                if self.state in PANEL_CLOSE_KEYS and attempt < 2:
                    x, y = self._center(self.regions[PANEL_CLOSE_KEYS[self.state]])
                    if attempt == 1:
                        x += self.regions["alternate_close_dx"]
                    try:
                        with wpd.event('restore_input', self.capture, cleanup):
                            self.capture.click(cleanup, x, y)
                    except ScannerError as exc:
                        if exc.code != "input_failed":
                            raise
                elif self.state in {"level", "star"} and attempt < 2:
                    with wpd.event('restore_input', self.capture, cleanup):
                        self.capture.click(cleanup, *self._center(self.regions["basic_info_button"]))
                else:
                    with wpd.event('restore_input', self.capture, cleanup):
                        if not self.capture.press_key(cleanup, "escape"):
                            raise ScannerError("input_failed", "Escape was rejected")
                self.trace.append({"input": "restore", "attempt": attempt + 1})
            raise ScannerError("panel_restore_failed", f"basic return unconfirmed: {self.state}")
        except SectionStopped:
            self.state = "unknown"
            raise
        except Exception as exc:
            self.state = "unknown"
            raise ScannerError("panel_restore_failed", "same-student basic return not verified") from exc
        finally:
            self._clear_baseline()

    def close(self):
        self._clear_baseline()
        self.recognizer.close()
