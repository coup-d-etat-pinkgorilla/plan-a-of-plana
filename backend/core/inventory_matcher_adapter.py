from __future__ import annotations

from dataclasses import dataclass, field
from contextlib import nullcontext
import json
import os
from pathlib import Path
from statistics import median
from threading import Event
from typing import Any, Callable
from uuid import uuid4

from PIL import Image

from core.recognition_image_ops import image_similarity, ncc_per_channel_icon
from core.scanner_ports import CapturePort
from core.scanner_matching import (
    Match,
    NoProfileTemplates,
    TemplateMatcher,
    image_has_visible_content,
    ratio_crop,
)
from core.slot_count_matcher import CountMatch, SlotCountMatcher
from core import inventory_scroll_recovery as scroll_recovery
from core.inventory_tile_bank import TileBank
from core.inventory_equipment_layout import EquipmentLayout, reference_patches
from core.inventory_order_rules import increasing_run
from core.recognition_synth import SynthUnavailable, synth_grid_enabled
from core.recognition_synth_cache import SynthDriftGuard
from core.inventory_count_bank import COUNT_FASTPATH_ENABLED_WINDOWS, CountBank
from core.recognition_assets import RecognitionAssetCatalog
from core.recognition_answer_samples import RecognitionAnswerSampleStore
from core import recognition_thresholds as rt
from core.inventory_catalog import CATALOG, CATALOG_REVISION
from core.scanner_session import ScanBatchResult, ScannerError
from core.scan_context import ScanContext


LEGACY_INVENTORY_EVIDENCE_SOURCES = {
    "detail_template_fallback": "grid_same_crop_rematch"
}


def canonical_inventory_evidence(
    evidence: list[dict[str, Any]], entries: list[dict[str, Any]]
) -> list[dict[str, Any]]:
    """Rename pre-C1 inventory evidence to the current field/source contract."""
    result = []
    for item in evidence:
        item = dict(item)
        item["source"] = LEGACY_INVENTORY_EVIDENCE_SOURCES.get(
            item.get("source"), item.get("source")
        )
        note = str(item.get("note", ""))
        if (
            item.get("field") == "scroll_overlap"
            and item["source"] == "verified_row_overlap"
            and ";reason=" in note
        ):
            item["source"] = note.rsplit(";reason=", 1)[1]
        field = str(item.get("field", ""))
        if (
            item["source"] == "verified_profile_zero_fill"
            and field.startswith("entries[")
            and field.endswith("].quantity")
        ):
            position = field[len("entries[") : -len("].quantity")]
            if position.isdigit() and int(position) < len(entries):
                item["field"] = f"zero_fill[{entries[int(position)]['key']}].quantity"
        result.append(item)
    return result


# Detail read failures that stay per-slot partial once the original selection is verified.
DETAIL_RECOVERABLE_CODES = frozenset(
    {"inventory_detail_unconfirmed", "capture_timeout", "capture_failed"}
)

# R-89 (CM 12-03 10:20, user 12-02 20:53): a session that asked for inventory events
# (`inventory_events_version: 1`) never presses a slot to identify it; a slot the grid cannot name
# goes to review with its picture and candidates. A profile the user decides to keep pressing in
# 1.0 is listed here (one line); its events still apply.
PRESS_PROFILES: frozenset[str] = frozenset()
# Profiles whose review rows offer the single-slot live detail read (unchanged by R-89).
DETAIL_REVISIT_PROFILES = frozenset({"equipment", "ooparts"})
# R-90 (CM 12-03 16:45 ①): the item page's identity crops follow the list's measured columns. R-96 (CM 12-03 23:00):
# so do the equipment page's. Its list narrowed the same way (XB gate-19 live: 697-1225 against the legacy 692-1236),
# and on the legacy cut the grid named tiles of columns 1 and 2 only (20 of 113). The equipment colour check scales
# its windows with the crop like the bank does; the compressed-grid correction (EquipmentLayout) re-cuts legacy crops,
# so a cut at the measured columns never takes it.
IDENTITY_COLUMN_SOURCES = frozenset({"item", "equipment"})
# navigation.identity_columns states. Only "unmeasured" stops the grid from confirming an identity.
IDENTITY_COLUMN_STATES = frozenset({"fitted", "session", "legacy", "unmeasured"})
QUANTITY_REVIEW_KEYS = ("quantity_kind", "recognized_text", "quantity", "thousands_quantity")


@dataclass(slots=True)
class _SlotReading:
    """One slot's identity/quantity observation before it becomes an entry."""

    index: int
    identity: str | None
    score: float
    margin: float
    source: str
    status: str
    quantity: str | None
    count_score: float
    count_source: str
    note: str
    profile_confirmed: bool
    detail_identity: bool = False
    detail_read: bool = False
    quantity_review: dict | None = None
    quantity_diagnostics: dict | None = None


@dataclass
class _InventoryScan:
    """Mutable state of one inventory scan, owned by InventoryMatcherAdapter.__call__."""

    frame: Image.Image
    source_size: tuple[int, int]
    target: dict[str, Any]
    slots: list[dict[str, Any]]
    source_kind: str | None = None
    prepared: Any = None
    allowed_ids: set[str] | None = None
    entries: list[dict[str, Any]] = field(default_factory=list)
    evidence: list[dict[str, Any]] = field(default_factory=list)
    slot_crops: dict[int, Image.Image] = field(default_factory=dict)
    observed_profile_ids: list[str] = field(default_factory=list)
    review_required: bool = False
    coverage_complete: bool = False
    offset: float = 0.0
    read_until: int = -1
    gutter_calibration: float | None = None
    rows_per_move: int = 1
    row_centering: float = 0.0
    first_page: Image.Image | None = None
    seen_crops: dict[int, Image.Image] = field(default_factory=dict)
    selected_index: int | None = None
    original_item_slot: int | None = None
    original_equipment_id: str | None = None
    bank: Any = None
    order: dict[str, int] = field(default_factory=dict)
    bank_guesses: dict[int, Any] = field(default_factory=dict)
    bank_anchors: set[int] = field(default_factory=set)
    bank_stats: dict[str, int] = field(
        default_factory=lambda: {
            "confident": 0,
            "order_prior": 0,
            "order_conflict": 0,
            "unknown_new": 0,
            "skipped_detail": 0,
            "agree": 0,
            "disagree": 0,
            "learned": 0,
            "count_read": 0,
            "count_checked": 0,
            "count_agree": 0,
            "count_disagree": 0,
            "numeric_synth_checked": 0,
            "numeric_synth_agree": 0,
        }
    )
    unknown_new: set[int] = field(default_factory=set)
    unresolved_slots: dict[int, dict[str, Any]] = field(default_factory=dict)
    order_review_enabled: bool = False
    page_order_failed: bool = False
    allow_synth: bool = False
    equipment_patches: dict = field(default_factory=dict)
    equipment_layout: EquipmentLayout | None = None
    count_bank: Any = None
    glyph_seeds: dict[int, Any] = field(default_factory=dict)
    detail_confirmed: list[tuple[str, Image.Image]] = field(default_factory=list)
    completed: bool = False
    page_open: bool = False
    input_stopped: ScannerError | None = None
    count_shadow_phase: str | None = None
    # R-89: set only for a session that asked for inventory events.
    input_events: Any = None  # callable(input_finished dict)
    slot_events: Any = None  # callable(slot dict)
    no_press: bool = False
    input_announced: bool = False
    slot_revisions: dict[int, int] = field(default_factory=dict)
    content_slots: set[int] = field(default_factory=set)
    pages_read: int = 0
    # R-90: how this scan cuts identity crops (navigation.identity_columns) and the columns it cuts them at.
    identity_state: str = "legacy"
    identity_columns: Any = None
    # R-90 ③: tiles the grid did not confirm because a card outside the catalog looked as much like them.
    outside_like: set[int] = field(default_factory=set)

    def skip(self, index: int, confidence: float, note: str) -> None:
        self.evidence.append(
            {
                "field": f"slots[{index}]",
                "status": "skipped",
                "source": "inventory_profile_catalog",
                "confidence": confidence,
                "note": note,
            }
        )

    def candidate(
        self, evidence: list[dict[str, Any]], review_required: bool
    ) -> dict[str, Any]:
        specimen: dict[str, Any] = {
            "source_size": self.source_size,
            "slot_crops": self.slot_crops,
        }
        if self.unresolved_slots:
            specimen["unresolved_slots"] = self.unresolved_slots
            specimen["assigned_slots"] = set()
            if self.order_review_enabled:
                specimen["order_review_enabled"] = True
        return {
            "payload": {
                "version": 1,
                "catalog_revision": CATALOG_REVISION,
                "entries": self.entries,
            },
            "evidence": evidence,
            "review_required": review_required,
            "_answer_specimen": specimen,
        }


class InventoryMatcherAdapter:
    def __init__(
        self,
        capture: CapturePort,
        catalog: RecognitionAssetCatalog,
        *,
        threshold: float = rt.value("inventory.grid_icon.score"),
        margin: float = rt.value("inventory.grid_icon.margin"),
        max_pages: int = 60,
        answer_samples: RecognitionAnswerSampleStore | None = None,
        detail_recovery=None,
        navigation=None,
        synth_provider=None,
        count_detail_shadow: bool | None = None,
        quantity_reader=None,
    ) -> None:
        self.quantity_reader = quantity_reader
        self.capture = capture
        self.catalog = catalog
        self.threshold = threshold
        self.margin = margin
        self.max_pages = max_pages
        self.matcher = TemplateMatcher(catalog, "inventory", "inventory-template", lazy=True)
        from core.inventory_local_grid import LocalGrid
        self.local_grid = LocalGrid.from_catalog(catalog,self.matcher)
        self.count_matcher = SlotCountMatcher(catalog)
        self.answer_samples = answer_samples
        self.detail_recovery = detail_recovery
        self.synth_provider = synth_provider
        self.navigation = navigation
        self.count_detail_shadow = (os.environ.get("BA_PLANNER_INVENTORY_COUNT_SHADOW") == "1"
                                    if count_detail_shadow is None else count_detail_shadow)
        self._count_shadow_completed = set()
        self._count_shadow_run = uuid4().hex[:12]
        regions = catalog.region("inventory").get("item", {})
        self.slots = regions.get("grid_slots")
        if not isinstance(self.slots, list) or not self.slots:
            raise ScannerError("region_missing", "inventory grid slots are missing")

    def __call__(
        self,
        target: dict[str, Any],
        cancel: Event,
        progress: Callable[[int, int | None, str], None],
    ) -> list[dict[str, Any]] | ScanBatchResult:
        session = getattr(getattr(self, 'quantity_reader', None), 'scan_session', None)
        with session() if session is not None else nullcontext():
            return self._scan(target, cancel, progress)

    def _scan(self, target, cancel, progress):
        target = ScanContext.of(target).replace(cancel=cancel)
        frame = self.capture.wait_stable(target, cancel)
        scan = _InventoryScan(
            frame=frame, source_size=frame.size, target=target, slots=self.slots
        )
        if getattr(progress, "inventory_events_version", None) == 1:
            # R-89: only a session that asked for inventory events gets them (and no pressing).
            scan.input_events = progress.input_finished
            scan.slot_events = progress.slot_read
        try:
            self._prepare_scan(scan, cancel)
            shadow_key = (scan.source_size, getattr(scan.prepared, "profile_id", "visible-grid"))
            if getattr(self, "count_detail_shadow", False):
                if self.detail_recovery is None:
                    raise ScannerError("count_shadow_unavailable", "quantity validation requires a detail reader")
                scan.count_shadow_phase = "B" if shadow_key in self._count_shadow_completed else "A"
            for page in range(self.max_pages):
                self._read_page(scan, page, cancel, progress)
                if not self._advance_page(scan, cancel):
                    break
            if scan.coverage_complete and scan.source_kind == 'equipment' and scan.prepared is not None:
                note = self._finish_equipment_selection(scan, cancel)
                if note is not None:
                    scan.evidence.append(note)
            elif scan.coverage_complete and scan.original_item_slot is not None:
                self._restore_item_selection(scan,cancel)
            # R-89: the walk and its returns were the last game input (a long-image scan said so earlier).
            self._announce_input_finished(scan)
            candidates = self._finalize(scan)
            if scan.count_shadow_phase:
                self._write_count_shadow(scan)
                if scan.coverage_complete and scan.count_bank is not None and scan.count_bank.ready():
                    self._count_shadow_completed.add(shadow_key)
            scan.completed = True
            return candidates
        except Exception as exc:
            return self._interrupted(scan, exc, cancel)
        finally:
            scan.frame.close()
            if scan.first_page is not None:
                scan.first_page.close()
            for crop in scan.seen_crops.values():
                crop.close()
            for _identity, crop in scan.detail_confirmed:
                crop.close()
            if not scan.completed:
                for crop in scan.slot_crops.values():
                    crop.close()

    def _prepare_inventory_page(self, scan: "_InventoryScan", cancel: Event) -> None:
        detail_port = getattr(self, 'detail_recovery', None)
        navigation = getattr(self, 'navigation', None)
        if detail_port is not None:
            scan.source_kind = detail_port.recognizer.classify(scan.frame)
            if scan.source_kind is None:
                raise ScannerError(
                    'inventory_page_unknown',
                    'inventory detail input requires a verified item/equipment page',
                )
            scan.slots = detail_port.recognizer.regions['sources'][scan.source_kind][
                'grid_slots'
            ]
        if navigation is not None:
            scan.prepared = navigation.prepare(scan.target, cancel, scan.frame)
            before = scan.frame
            scan.frame = self.capture.wait_stable(scan.target, cancel)
            try:
                if scan.prepared.source == 'equipment' and detail_port is not None:
                    equipment_slots = list(navigation.page_slots('equipment', 0).values())
                    original = detail_port.recognizer.selected(before, 'equipment', equipment_slots)
                    scan.original_equipment_id = detail_port.recognizer.read(before, 'equipment').identity
                    active = detail_port.recognizer.selected(scan.frame, 'equipment', equipment_slots)
                    changing = {n for n in (original, active) if n is not None}
                    if original is not None and detail_port.same_grid(
                            before, scan.frame, 'equipment', equipment_slots, changing):
                        scan.original_item_slot = original
                elif scan.prepared.source == 'item' and detail_port is not None:
                    slots = list(navigation.page_slots('item', 0).values())
                    original = detail_port.recognizer.selected(before, 'item', slots)
                    active = detail_port.recognizer.selected(scan.frame, 'item', slots)
                    if (original is not None and active is not None and original != active
                            and detail_port.same_grid(before, scan.frame, 'item', slots, {original,active})):
                        scan.original_item_slot = original
            finally:
                before.close()
            scan.source_kind = scan.prepared.source
            scan.target = scan.target.replace(
                inventory_scan_profile=scan.prepared.profile_id
            )
            scan.identity_state, scan.identity_columns = self._identity_columns(scan)
            if scan.identity_state in ("session", "unmeasured"):
                scan.evidence.append({
                    "field": "identity_columns",
                    "status": "ok" if scan.identity_state == "session" else "uncertain",
                    "source": "inventory_grid",
                    "confidence": 1.0 if scan.identity_state == "session" else 0.0,
                    "note": ("R-90: columns not measurable on this page; identity crops use the columns measured "
                             "earlier in this session" if scan.identity_state == "session" else
                             "R-90: columns not measured; identity crops at the legacy place confirm nothing"),
                })
            scan.gutter_calibration = self._gutter_phase(scan, 0.0)
            # C5e-1 (E6): move one row less than the fully readable rows, so one read row overlaps.
            first_rows = {
                index // 5 for index in navigation.page_slots(scan.source_kind, 0.0)
            }
            scan.rows_per_move = max(1, len(first_rows) - 1)
            scan.row_centering = navigation.row_centering(scan.source_kind)
            scan.first_page = scan.frame.copy()
        if scan.prepared is not None:
            scan.allowed_ids = {
                row.item_id
                for row in CATALOG
                if row.profile_id == scan.prepared.profile_id
            }

    def _prepare_scan(self, scan: "_InventoryScan", cancel: Event) -> None:
        self._prepare_inventory_page(scan, cancel)
        self._load_answer_samples(scan.target.get("profile_id"), scan.source_size)
        if scan.prepared is not None:
            scan.order = {
                row.item_id: row.order_index
                for row in CATALOG
                if row.profile_id == scan.prepared.profile_id
            }
            scan.bank = self._tile_bank(scan.source_size)
            scan.count_bank = self.__dict__.setdefault("count_banks", {}).setdefault(
                tuple(scan.source_size), CountBank(scale=scan.source_size[1] / 720)
            )
            self._load_synth(scan)
        # R-89: identity from the grid only. The count shadow is a diagnostic that needs detail reads.
        scan.no_press = (scan.input_events is not None and scan.prepared is not None
                         and scan.prepared.profile_id not in PRESS_PROFILES
                         and not getattr(self, "count_detail_shadow", False))

    def _announce_input_finished(self, scan, *, pages=None, slots=None) -> None:
        """R-89: once per scan, after the last game input; the session then refuses any input."""
        if scan.input_events is None or scan.input_announced or scan.prepared is None:
            return
        scan.input_announced = True
        scan.input_events({
            "inventory_scan_profile": scan.prepared.profile_id,
            "pages": scan.pages_read if pages is None else pages,
            "slots": len(scan.content_slots) if slots is None else slots,
            "read_slots": len(scan.slot_revisions),
        })

    @staticmethod
    def _slot_read(scan, index, recorded) -> None:
        """R-89: one slot's result as it is read. Display only: the final candidate decides."""
        if getattr(scan, "slot_events", None) is None:
            return
        if recorded:
            entry = scan.entries[-1]
            slot = {"state": "identified", "item_id": entry["item_id"], "candidates": [],
                    "quantity": ({key: entry.get(key) for key in QUANTITY_REVIEW_KEYS}
                                 if "quantity_kind" in entry else None)}
        elif index in scan.unresolved_slots:
            row = scan.unresolved_slots[index]
            review = row.get("quantity_review")
            slot = {"state": "review", "item_id": None,
                    "candidates": [{"item_id": str(choice["identity"]), "score": float(choice["score"])}
                                   for choice in row.get("candidates", [])[:3]],
                    "quantity": ({key: review.get(key) for key in QUANTITY_REVIEW_KEYS}
                                 if isinstance(review, dict) else None)}
        else:
            return
        revision = scan.slot_revisions.get(index, 0) + 1
        scan.slot_revisions[index] = revision
        scan.slot_events({"index": index, "revision": revision, **slot})

    def _tile_bank(self, source_size: tuple[int, int]) -> TileBank:
        """C5e-2 session bank for this client size; it outlives one scan so later scans start from it."""
        banks = self.__dict__.setdefault("tile_banks", {})
        return banks.setdefault(tuple(source_size), TileBank())

    def _synth_guard(self) -> SynthDriftGuard:
        return self.__dict__.setdefault("synth_guard", SynthDriftGuard())

    def _load_synth(self, scan: "_InventoryScan") -> None:
        """C5e-6c: the synthetic tier below the session bank, for D16-gated profiles only."""
        provider = getattr(self, "synth_provider", None)
        profile = scan.prepared.profile_id
        if provider is None:
            return
        if not synth_grid_enabled(profile, scan.source_size):
            # Count glyph seeds and detail icons do not depend on the grid-tile gate (C5e-3, 6d); tiles stay out.
            try:
                # Grid-disabled profiles only consume filtered detail icons and glyphs.
                # Keep the complete provider route for older providers and all grid diagnostics.
                subset = getattr(provider, "for_candidates", None)
                templates = (subset(profile, scan.source_size, scan.allowed_ids)
                             if callable(subset) and scan.allowed_ids is not None
                             else provider(profile, scan.source_size))
            except SynthUnavailable:
                return
            scan.glyph_seeds = dict(templates.glyphs)
            self._load_synth_details(scan, templates)
            return
        if not self._synth_guard().enabled(profile, scan.source_size):
            scan.evidence.append(
                {
                    "field": "synth_tier",
                    "status": "uncertain",
                    "source": "synth_bank",
                    "confidence": 0.0,
                    "note": f"profile={profile};window={scan.source_size[0]}x{scan.source_size[1]};"
                    "disabled after synth_drift_detected",
                }
            )
            return
        try:
            templates = provider(profile, scan.source_size)
        except SynthUnavailable as exc:
            scan.evidence.append(
                {
                    "field": "synth_tier",
                    "status": "uncertain",
                    "source": "synth_bank",
                    "confidence": 0.0,
                    "note": f"profile={profile};unavailable;{exc.reason}",
                }
            )
            return
        allowed = getattr(scan, "allowed_ids", None)
        absent = getattr(templates, "absent", None)
        absent = absent if isinstance(absent, frozenset) and allowed is not None else frozenset()
        absent = absent & frozenset(allowed) if absent else absent
        if absent:
            # R-90 ② (CM 12-03 16:45): catalog identities this client never shows need no card (KR: three swimsuit
            # Elephs with neither an item row nor an icon); every other catalog identity still needs its card.
            allowed = frozenset(allowed) - absent
        missing = scan.bank.replace_profile_synth(profile, templates.tiles, allowed)
        tiles = {} if missing else templates.tiles
        if profile == "equipment":
            scan.bank.set_equipment_colour(tiles)
            if scan.source_size == (1280, 720):
                scan.equipment_patches = reference_patches(tiles)
        scan.glyph_seeds = dict(templates.glyphs)
        self._load_synth_details(scan, templates)
        if missing:
            scan.allow_synth = False
            scan.evidence.append({
                "field": "synth_tier", "status": "uncertain", "source": "synth_bank",
                "confidence": 0.0, "note": f"profile={profile};missing_grid_candidates={len(missing)}",
            })
            return
        scan.allow_synth = True
        scan.evidence.append(
            {
                "field": "synth_tier",
                "status": "ok",
                "source": "synth_bank",
                "confidence": 1.0,
                "note": f"profile={profile};window={scan.source_size[0]}x{scan.source_size[1]};"
                f"tiles={len(templates.tiles)}" + (
                    ";identity_check=equipment_photo_joint_rgb_v1;reduced_rois=2;legacy_gate=required"
                    if profile == "equipment" else "") + (f";client_absent={len(absent)}" if absent else ""),
            }
        )

    def _load_synth_details(self, scan: "_InventoryScan", templates) -> None:
        recognizer = getattr(getattr(self, "detail_recovery", None), "recognizer", None)
        if (
            recognizer is None
            or getattr(recognizer, "uses_linear_icons", False) is True
            or not hasattr(recognizer, "synth_details")
            or not templates.details
        ):
            return
        from core.recognition_image_ops import icon_vectors

        allowed = scan.allowed_ids
        recognizer.synth_details[scan.source_kind] = {
            identity: icon_vectors(image)
            for identity, image in templates.details.items()
            if allowed is None or identity in allowed
        }

    def _load_answer_samples(
        self, profile_id: object, source_size: tuple[int, int]
    ) -> None:
        if self.answer_samples is None or not isinstance(profile_id, str):
            self.matcher.replace_user_templates([])
            return
        samples = self.answer_samples.load_inventory(profile_id, source_size)
        try:
            self.matcher.replace_user_templates(
                [(sample.sample_id, sample.item_id, sample.image) for sample in samples]
            )
            # User-approved tile samples (D1) are the bank's persistent tier.
            bank = self._tile_bank(source_size)
            for sample in samples:
                bank.add(sample.item_id, sample.image, "user_confirmed")
        finally:
            self.answer_samples.close(samples)

    def _visible_slots(
        self, scan: "_InventoryScan", page: int
    ) -> dict[int, dict[str, Any]]:
        """Content index -> slot region on the current frame.

        With navigation the rows follow the measured scroll offset (C5), so an index names the same
        tile on every page; the navigation-free fallback keeps one fixed grid per page.
        """
        navigation = getattr(self, 'navigation', None)
        if navigation is not None and scan.prepared is not None:
            return navigation.page_slots(scan.source_kind, scan.offset)
        return {
            page * len(scan.slots) + position: slot
            for position, slot in enumerate(scan.slots)
        }

    def _slot_crop(self, scan, index, slot):
        return ratio_crop(scan.frame, slot)

    def _identity_columns(self, scan) -> tuple[str, Any]:
        """R-90: (state, columns) for this scan's identity crops; an older navigation double means the legacy cut."""
        read = getattr(getattr(self, "navigation", None), "identity_columns", None)
        if scan.prepared is None or scan.source_kind not in IDENTITY_COLUMN_SOURCES or not callable(read):
            return "legacy", None
        answer = read(scan.source_kind, scan.source_size)
        if (not isinstance(answer, tuple) or len(answer) != 2 or answer[0] not in IDENTITY_COLUMN_STATES
                or not (answer[1] is None or callable(getattr(answer[1], "box", None)))):
            return "legacy", None
        return answer

    @staticmethod
    def _identity_box(scan, slot) -> tuple[int, int, int, int] | None:
        """R-90: the pixel box a slot's identity crop is cut from, or None for the legacy slot crop."""
        columns = getattr(scan, "identity_columns", None)
        if columns is None:
            return None
        return columns.box(slot, scan.frame.width, scan.frame.height)

    def _identity_crop(self, scan, index, slot):
        """R-90 (CM 12-03 16:45 ①): the slot's picture for identity - bank match, order prior, bank learning and the
        synthetic drift check - cut at the list's measured columns (the R-82 fit that also ends the quantity strip).
        Without them it is the legacy slot crop. Quantity reads, review pictures, answer samples and revisits keep
        the legacy crop."""
        box = self._identity_box(scan, slot)
        if box is None:
            return self._slot_crop(scan, index, slot)
        if box[0] >= box[2] or box[1] >= box[3]:
            raise ScannerError("region_missing", "identity region is empty")
        return scan.frame.crop(box)

    @staticmethod
    def _grid_confirms(scan) -> bool:
        """R-90: a scan whose columns were measured by no category this session confirms no identity from the grid."""
        return getattr(scan, "identity_state", "legacy") != "unmeasured"

    def _quantity_right(self, scan, index, crop):
        """R-82: where this slot's quantity strip ends (crop px) under the scan's column fit, or None."""
        quantity_right = getattr(getattr(self, 'navigation', None), 'quantity_right', None)
        if scan.prepared is None or not callable(quantity_right):
            return None
        right = quantity_right(scan.source_kind, index, crop.width)
        return right if type(right) is int else None

    def _read_page(
        self, scan: "_InventoryScan", page: int, cancel: Event, progress
    ) -> None:
        page_ids: list[str] = []
        page_unresolved = False
        scan.pages_read += 1
        visible = self._visible_slots(scan, page)
        slots = [visible[index] for index in sorted(visible)]
        unread = [index for index in visible if index > scan.read_until]
        if scan.prepared is not None and unread and min(unread) != scan.read_until + 1:
            # A tile row that was never fully visible would otherwise be skipped silently.
            raise ScannerError(
                "inventory_scroll_unverified",
                f"rows skipped: next visible index {min(unread)} after {scan.read_until}",
            )
        self._match_page_bank(scan, visible)
        try:
            for position, index in enumerate(sorted(visible)):
                if index <= scan.read_until:
                    continue
                if cancel.is_set():
                    raise ScannerError("cancelled", "inventory scan cancelled")
                crop = self._slot_crop(scan, index, visible[index])
                identity_crop = None
                try:
                    if getattr(scan, "identity_columns", None) is not None:
                        identity_crop = self._identity_crop(scan, index, visible[index])
                    if scan.prepared is not None and image_has_visible_content(crop):
                        scan.seen_crops[index] = crop.copy()
                        scan.content_slots.add(index)
                    reading = self._read_slot(
                        scan, index, position, slots, crop, cancel, identity_crop=identity_crop
                    )
                    if index in scan.unresolved_slots:
                        page_unresolved = True
                    recorded = reading is not None and self._record_entry(scan, reading, crop)
                    if recorded:
                        if isinstance(reading.identity, str):
                            page_ids.append(reading.identity)
                        if reading.status != 'ok' or reading.quantity is None:
                            page_unresolved = True
                        progress(len(scan.entries), None, "scanner.inventory.grid")
                    self._slot_read(scan, index, recorded)
                finally:
                    crop.close()
                    if identity_crop is not None:
                        identity_crop.close()
                if scan.input_stopped is not None:
                    # C5d: an unconfirmed selection already made its verified return; no further input.
                    raise scan.input_stopped
            if scan.page_open:
                # C5e-1: the last verified selection sits in the bottom rows and stays visible after the
                # next ~one-row drag, so a completed page keeps it instead of returning (no anchor click).
                scan.page_open = False
                self.detail_recovery.end_page(scan.target, keep_selection=True)
        except ScannerError as original:
            if scan.page_open:
                scan.page_open = False
                try:
                    self.detail_recovery.end_page(scan.target)
                except ScannerError as restore:
                    if restore.code=='inventory_restore_failed':
                        restore.details.setdefault('original_error_code',original.code)
                    raise
            raise
        finally:
            if scan.page_open:
                scan.page_open = False
                self.detail_recovery.end_page(scan.target)
        if visible:
            scan.read_until = max(scan.read_until, max(visible))
            # Only the rows a move can keep on screen are needed for the next overlap check.
            for index in [
                index for index in scan.seen_crops if index < scan.read_until - 10 * 5
            ]:
                scan.seen_crops.pop(index).close()
        if scan.prepared is not None:
            # D23: order is judged once per scan at the end (longest increasing run); a page out of order only
            # withholds the verified-profile flag that permits grid-count fallbacks.
            ordered_page = bool(page_ids) and self.navigation.verify_profile_order(
                scan.prepared.profile_id, page_ids
            )
            if page_ids and not ordered_page:
                scan.page_order_failed = True
            scan.observed_profile_ids.extend(page_ids)
            scan.target = scan.target.replace(
                inventory_profile_verified=ordered_page and not page_unresolved
            )

    def _match_page_bank(
        self, scan: "_InventoryScan", visible: dict[int, dict[str, Any]]
    ) -> None:
        """C5e-2 pass 1: match every new tile against the bank; confident tiles in catalog order are anchors."""
        scan.bank_guesses, scan.bank_anchors = {}, set()
        if scan.bank is None or not len(scan.bank):
            return
        previous = self._last_confirmed_order(scan)
        candidates = self._bank_candidates(scan, scan.allowed_ids)
        # R-90: without measured columns the guesses only name review candidates.
        confirms = self._grid_confirms(scan)
        outside = self._outside_ids(scan)
        for index in sorted(visible):
            if index <= scan.read_until:
                continue
            with self._identity_crop(scan, index, visible[index]) as crop:
                if not image_has_visible_content(crop):
                    continue
                guess = scan.bank.match(crop, candidates, allow_synth=scan.allow_synth)
                if scan.equipment_layout is not None and getattr(scan, "identity_columns", None) is None:
                    # R-96: the compressed-grid correction moves a legacy crop; a measured cut is already in place.
                    guess = scan.equipment_layout.qualify(crop, index % 5, scan, candidates, guess)
                looks_outside = confirms and guess.confident and self._looks_outside(
                    scan, index, crop, outside, guess, rt.value("inventory.tile_bank.margin"))
            scan.bank_guesses[index] = guess
            order = scan.order.get(guess.identity)
            # An anchor must continue the sorted order; a confident tile out of order goes to the detail panel.
            if (
                confirms
                and guess.confident
                and not looks_outside
                and order is not None
                and (previous is None or order > previous)
            ):
                scan.bank_anchors.add(index)
                previous = order

    @staticmethod
    def _learn_count(scan: "_InventoryScan", crop: Image.Image, quantity: str) -> None:
        """Check the grid read against the detail quantity (evidence), then learn the label's glyphs."""
        bank, stats = scan.count_bank, scan.bank_stats
        if scan.glyph_seeds and not bank.seed:
            bank.set_seeds(scan.glyph_seeds)
        if quantity.isdigit() and int(quantity) < 10000:
            if bank.ready():
                read = bank.read(crop)
                stats["count_checked"] += 1
                if read.confident:
                    stats[
                        "count_agree" if read.value == quantity else "count_disagree"
                    ] += 1
            if bank.seed:
                # D20: synthetic digits are evidence only until the profile passes the numeric gate.
                seed_read = bank.read(crop, use_seed=True)
                stats["numeric_synth_checked"] += 1
                stats["numeric_synth_agree"] += seed_read.value == quantity
        if getattr(scan, "count_shadow_phase", None) != "B":
            bank.learn(crop, quantity)

    @staticmethod
    def _bank_candidates(scan: "_InventoryScan", pool) -> set[str]:
        """Bank candidates for a new tile: each item appears once in the list, so identities already recorded
        in this scan cannot be it (live first scans: 14 of 14 confident wrong matches were such identities)."""
        recorded = {entry["item_id"] for entry in scan.entries}
        return set(pool if pool is not None else scan.bank.entries) - recorded

    @staticmethod
    def _last_confirmed_order(scan: "_InventoryScan") -> int | None:
        for entry in reversed(scan.entries):
            if (
                entry.get("observed_slot") is not None
                and entry["item_id"] in scan.order
            ):
                return scan.order[entry["item_id"]]
        return None

    def _bank_identity(
        self, scan: "_InventoryScan", index: int, crop: Image.Image
    ) -> "Any | None":
        """C5e-2 pass 2: a confident bank identity for this tile, using the order prior when needed."""
        guess = scan.bank_guesses.get(index)
        if guess is None or not self._grid_confirms(scan):
            return None
        if index in scan.bank_anchors:
            scan.bank_stats["confident"] += 1
            return guess
        low = self._last_confirmed_order(scan)
        later = [
            scan.order[scan.bank_guesses[i].identity]
            for i in sorted(scan.bank_anchors)
            if i > index
        ]
        high = later[0] if later else None
        if low is None and high is None:
            return None
        overall, between = scan.bank.match_between(
            crop,
            self._bank_candidates(scan, scan.allowed_ids),
            scan.order,
            low,
            high,
            scan.allow_synth,
        )
        outside = self._outside_ids(scan)
        # The best candidate overall must itself lie between the neighbours; otherwise the detail panel decides.
        if (between.confident and overall.identity == between.identity
                and not self._looks_outside(scan, index, crop, outside, between, rt.value("inventory.tile_bank.margin"))):
            scan.bank_stats["order_prior"] += 1
            return between
        rescued = self._order_rescue(scan, index, overall, between, low, high, crop, outside)
        if rescued is not None:
            scan.bank_stats["order_prior"] += 1
            return rescued
        aligned = self._aligned_equipment(scan, index, crop, guess, overall, between, low, high, outside)
        if aligned is not None:
            scan.bank_stats["order_prior"] += 1
            return aligned
        # D23: the prior only narrows. A tile that confidently looks like a banked item (any profile) which
        # cannot sit between its neighbours is an order conflict; either way the detail panel decides.
        full = scan.bank.match(
            crop, self._bank_candidates(scan, None), allow_synth=scan.allow_synth
        )
        order = scan.order.get(full.identity)
        if full.confident and (
            order is None
            or (low is not None and order <= low)
            or (high is not None and order >= high)
        ):
            scan.bank_stats["order_conflict"] += 1
        return None

    def _aligned_equipment(self, scan, index, crop, first, overall, between, low, high, outside):
        """IE1: recheck the same equipment artwork after vertical jitter, without adding anchors.

        Keep the original colour veto and full roster of competitors. Only an independent
        full-score match can confirm; no order-only identity or cross-scan voting.
        """
        if (getattr(scan, "source_kind", None) != "equipment"
                or getattr(scan, "source_size", None) != (1280, 720)
                or getattr(scan, "identity_state", None) != "fitted"
                or getattr(scan, "identity_columns", None) is None
                or not scan.allow_synth or not scan.allowed_ids or low is None or high is None
                or getattr(scan.prepared, "profile_id", None) != "equipment"
                or not getattr(scan.prepared, "sort_verified", False)
                or not getattr(scan.prepared, "filter_verified", False)):
            return None
        identity = first.identity
        order = scan.order.get(identity)
        margin = rt.value("inventory.tile_bank.margin")
        if (not identity or order is None or not low < order < high
                or any(g.identity != identity or g.tier != "synth" or not g.colour_confirmed
                       or g.score < rt.value("inventory.tile_bank.rescue_score") or g.margin < margin
                       for g in (first, overall, between))
                or first.confident or index in getattr(scan, "outside_like", ())
                or self._looks_outside(scan, index, crop, outside, first, margin)):
            return None
        # The original runner-up still competes, even if another slot has since claimed it.
        pool = set(scan.allowed_ids) | set(outside)
        width, height = crop.size
        reach = int(rt.value("inventory.tile_bank.shift"))
        if not 0 < reach < height:
            return None
        best = None
        runner = first.score - first.margin
        for distance in range(1, reach + 1):
            for dy in (-distance, distance):
                with crop.crop((0, dy, width, height + dy)) as moved:
                    # Extend just the outer edge, never sample the next row or another capture.
                    edge = 0 if dy < 0 else height - 1
                    with crop.crop((0, edge, width, edge + 1)) as line:
                        for y in range(distance):
                            moved.paste(line, (0, y if dy < 0 else height - 1 - y))
                    trial = scan.bank.match(moved, pool, allow_synth=True)
                if trial.identity != identity or trial.tier != "synth" or not trial.colour_confirmed:
                    return None
                runner = max(runner, trial.score - trial.margin)
                if trial.confident and (best is None or trial.score > best.score):
                    best = trial
        if best is None or best.score - runner < margin:
            return None
        scan.evidence.append(dict(field=f"order_rescue[{index}]", status="ok",
                                  source="tile_bank_order_rescue", confidence=best.score,
                                  note=f"aligned_y;original={first.score:.6f};margin={best.score-runner:.6f}"))
        return best

    @staticmethod
    def _outside_ids(scan) -> frozenset[str]:
        """R-90 ③ (CM 12-03 16:45): this list's synthetic cards outside the catalog (random and selection boxes, the
        used card, notes the catalog lacks). They never name a tile, so a tile of theirs is matched among catalog cards
        only; it must not be confirmed as the catalog card that looks most like it. Item and equipment pages (R-96) with
        the synthetic tier only."""
        allowed = getattr(scan, "allowed_ids", None)
        read = getattr(getattr(scan, "bank", None), "profile_identities", None)
        if (allowed is None or getattr(scan, "prepared", None) is None or not getattr(scan, "allow_synth", False)
                or getattr(scan, "source_kind", None) not in IDENTITY_COLUMN_SOURCES or not callable(read)):
            return frozenset()
        identities = read(scan.prepared.profile_id)
        return identities - frozenset(allowed) if isinstance(identities, frozenset) else frozenset()

    @staticmethod
    def _looks_outside(scan, index, crop, outside, match, margin) -> bool:
        """R-90 ③: whether a card outside the catalog scores within ``margin`` of this tile's best catalog card - the
        same lead the bank gate asks over the other catalog cards. Such a tile is left to review."""
        if not outside or match.identity is None:
            return False
        other = scan.bank.match(crop, outside, allow_synth=scan.allow_synth)
        if other.identity is None or other.score <= match.score - margin:
            return False
        seen = getattr(scan, "outside_like", None)
        if isinstance(seen, set) and index not in seen:
            seen.add(index)
            scan.evidence.append({
                "field": f"outside_like[{index}]",
                "status": "uncertain",
                "source": "tile_bank_outside",
                "confidence": other.score,
                "note": f"identity={match.identity};score={match.score:.6f};outside={other.identity}",
            })
        return True

    @staticmethod
    def _order_rescue(scan, index, overall, between, low, high, crop=None, outside=frozenset()):
        """R-90 ③ (CM 12-03 16:45): the sorted order confirms a tile held just under the bank gate.

        The tile's best identity over every candidate must also be the best between its confirmed neighbours, score
        at least ``inventory.tile_bank.rescue_score`` and lead every other candidate - and every card outside the
        catalog - by at least ``inventory.tile_bank.rescue_margin``; the bank gate itself (.90, margin .015) is
        unchanged. Both neighbours are required: an earlier recorded tile (or this tile being the list's first) and a
        later anchor on this page. Item and equipment pages (R-96), on a cut at measured columns (the layout the rescue
        was measured on: XB 12-03 live, debug/mmc_r90_20261203/runs/rescue90.json). The tile's own best match names it,
        never its position, so a missing tile or a tile outside the catalog moves no identity onto a neighbour.
        """
        if (getattr(scan, "source_kind", None) not in IDENTITY_COLUMN_SOURCES
                or getattr(scan, "identity_columns", None) is None
                or not InventoryMatcherAdapter._grid_confirms(scan)
                or high is None or (low is None and index != 0)):
            return None
        if (overall.identity is None or overall.identity != between.identity or not overall.colour_confirmed
                or overall.score < rt.value("inventory.tile_bank.rescue_score")
                or overall.margin < rt.value("inventory.tile_bank.rescue_margin")):
            return None
        if crop is not None and InventoryMatcherAdapter._looks_outside(
                scan, index, crop, outside, overall, rt.value("inventory.tile_bank.rescue_margin")):
            return None
        scan.evidence.append({
            "field": f"order_rescue[{index}]",
            "status": "ok",
            "source": "tile_bank_order_rescue",
            "confidence": overall.score,
            "note": f"identity={overall.identity};margin={overall.margin:.6f};low={low};high={high}",
        })
        return overall

    def _read_slot(
        self,
        scan: "_InventoryScan",
        index: int,
        position: int,
        slots: list[dict[str, Any]],
        crop: Image.Image,
        cancel: Event,
        identity_crop: Image.Image | None = None,
    ) -> "_SlotReading | None":
        """Match one visible slot, consult the detail panel when needed and apply the profile gate.

        identity_crop (R-90) is the slot cut at the measured columns: the bank reads and learns from it; every
        other read (quantity, glyph counts, bundled icons, review picture) keeps the legacy crop.
        """
        if not image_has_visible_content(crop):
            return None
        identity_image = crop if identity_crop is None else identity_crop
        detail_port = getattr(self, 'detail_recovery', None)
        allowed = scan.allowed_ids
        profile_confirmed = allowed is None
        # Bundled icon art does not match current-client tiles (C5 live: tech notes all rank as one icon,
        # equipment ranks as its blueprint piece), so a profile scan with a detail panel never skips or
        # labels from the grid alone: identity and membership come from the detail panel.
        detail_required = scan.prepared is not None and detail_port is not None
        banked = self._bank_identity(scan, index, identity_image) if detail_required else None
        # On the item page the verified category filter is the membership evidence, but only when the
        # detail panel names the tile; without it the F12 gate below still applies.
        category_filtered = detail_required and scan.prepared.source == "item"
        profile_confirmed = profile_confirmed or category_filtered
        local_grid=getattr(self,'local_grid',None)
        if allowed is not None and not detail_required and local_grid is not None:
            disposition=local_grid.membership(crop,allowed,self.threshold,self.margin,
                                               rt.value("inventory.profile_gate.outside_score"))
            if disposition=='outside':
                scan.skip(index,0.0,"verified grid identity is outside the explicit scan profile")
                return None
            if disposition=='undetermined':
                self._hold_local_grid(scan,index,crop)
                return None
            profile_confirmed=disposition=='inside'
        elif allowed is not None and not detail_required:
            global_match = self.matcher.match(
                crop,
                center_trim=0.15,
                prefer_user=True,
                threshold=self.threshold,
                margin=self.margin,
            )
            # A near-tie with an outside identity is not evidence of membership either way (C0-1):
            # it falls through to profile-restricted matching and the detail panel.
            if (
                global_match.score >= rt.value("inventory.profile_gate.outside_score")
                and global_match.margin >= self.margin
                and global_match.identity not in allowed
            ):
                scan.skip(
                    index,
                    global_match.score,
                    "confident visible identity is outside the explicit scan profile",
                )
                return None
            profile_confirmed = (
                global_match.score >= self.threshold
                and global_match.margin >= self.margin
                and global_match.identity in allowed
            )
        review_result = None
        grid_review = collected_review = None
        quantity_disagrees = False
        quantity_reader = getattr(self, 'quantity_reader', None)
        if quantity_reader is not None and detail_required and not scan.count_shadow_phase:
            right = self._quantity_right(scan, index, crop)
            review_result = (quantity_reader(crop, scan.source_size) if right is None
                             else quantity_reader(crop, scan.source_size, right=right))
            if review_result is not None:
                from core.inventory_quantity_review import project
                grid_review = project(review_result)
                previous_text = getattr(self, '_collected_quantity_text', {}).get(index)
                if previous_text is not None:
                    collected_review = project({'text': previous_text})
                    quantity_disagrees = (collected_review['quantity'] is not None
                        and grid_review['quantity'] is not None and collected_review['quantity'] != grid_review['quantity'])
        undetermined=False
        if banked is not None and review_result is not None and not scan.count_shadow_phase:
            # The verified bank identity will replace the grid result below. Preserve all count
            # diagnostics and profile/order gates, but avoid an unused bundled-icon search.
            match = Match(banked.identity, banked.score, banked.margin)
            fast_confident = True
        elif local_grid is not None:
            kind,match=local_grid.read(crop,allowed,self.threshold,self.margin,detail_required,
                                       detail_port is None,rt.value("inventory.grid_icon.floor_without_detail"))
            fast_confident=kind in ('grid_icon_template','user_confirmed_grid_sample')
            undetermined=kind=='undetermined'
            if kind=='no_profile_templates':
                raise NoProfileTemplates()
            if kind=='below_floor':
                return None
            if undetermined and detail_port is None:
                self._hold_local_grid(scan,index,crop)
                return None
        else:
            try:
                fast = self.matcher.match(
                    crop, center_trim=0.15, prefer_user=True, threshold=self.threshold,
                    margin=self.margin, allowed_identities=allowed,
                )
                fast_confident = fast.score >= self.threshold and fast.margin >= self.margin
                match = fast if fast_confident else self.matcher.match(crop, allowed_identities=allowed)
            except NoProfileTemplates:
                if not detail_required or allowed is None:
                    raise
                # The independently read detail panel can still identify this slot.
                match, fast_confident = None, False
        if match is None:
            identity, score, margin = None, 0.0, 0.0
            source = "inventory_detail_panel"
        else:
            identity, score, margin = match.identity, match.score, match.margin
            source = ("user_confirmed_grid_sample" if match.source == "user_confirmed"
                      else "grid_icon_template" if fast_confident else "grid_same_crop_rematch")
        if (
            score < rt.value("inventory.grid_icon.floor_without_detail")
            and detail_port is None
        ):
            return None
        confident = match is not None and score >= self.threshold and margin >= self.margin
        count = self.count_matcher.match(crop)
        count_source = 'slot_count_glyph'
        count_bank = getattr(scan, "count_bank", None)
        read = None
        if scan.count_shadow_phase and count_bank is not None and count_bank.ready():
            read = count_bank.read(crop)
        if count.value is None and count_bank is not None and count_bank.ready():
            # C5e-3: the session glyph bank reads the current client's labels (the v6 glyphs never do).
            read = read if read is not None else count_bank.read(crop)
            count_fastpath_enabled = scan.source_size in COUNT_FASTPATH_ENABLED_WINDOWS
            if not count_fastpath_enabled or read.structural_flags:
                scan.evidence.append({
                    "field": f"slots[{index}].quantity",
                    "status": "shadow",
                    "source": read.source,
                    "confidence": read.score,
                    "note": (f"value={read.value};text={read.text};margin={read.margin:.6f};"
                             f"window={scan.source_size};fastpath_enabled={count_fastpath_enabled};"
                             f"structural_flags={list(read.structural_flags)}"),
                })
            if read.confident and count_fastpath_enabled:
                count, count_source = (
                    CountMatch(read.value, read.score, read.margin),
                    read.source,
                )
                scan.bank_stats["count_read"] += 1
        reading = _SlotReading(
            index=index,
            identity=identity,
            score=score,
            margin=margin,
            source=source,
            status='ok' if confident else 'uncertain',
            quantity=None if scan.count_shadow_phase else count.value,
            count_score=count.score,
            count_source=count_source,
            note=f'margin={count.margin:.6f}',
            profile_confirmed=profile_confirmed,
        )
        if banked is not None and (count.value is not None or review_result is not None) and not scan.count_shadow_phase and not quantity_disagrees:
            # C5e-2 fast path: a banked identity with a confident grid count needs no detail panel.
            reading.identity, reading.score, reading.margin = (
                banked.identity,
                banked.score,
                banked.margin,
            )
            # A slot confirmed by a synthetic tile alone is recorded as such (C5e-6 principle).
            reading.source = (
                "synth_bank" if banked.tier == "synth" else f"tile_bank_{banked.tier}"
            )
            reading.status, reading.detail_identity = "ok", True
            reading.profile_confirmed = banked.identity in (scan.allowed_ids or ())
            scan.bank_stats["skipped_detail"] += 1
        elif undetermined:
            self._hold_local_grid(scan,index,crop,None if quantity_disagrees else grid_review)
            return None
        elif detail_port is not None and (
            scan.count_shadow_phase or detail_required or not (fast_confident and count.value is not None)
        ):
            if (banked is None and grid_review is not None and not quantity_disagrees
                    and self._defer_detail(scan, index, crop, grid_review)):
                return None
            if getattr(scan, "no_press", False):
                # R-89: the grid could not name this slot (or its two quantity reads disagree). It goes to
                # review with its picture and candidates; nothing is pressed.
                self._defer_slot(scan, index, crop, None if quantity_disagrees else grid_review, banked)
                return None
            self._apply_detail(
                scan, reading, position, slots,
                CountMatch(None, 0.0, 0.0) if scan.count_shadow_phase else count,
                confident, cancel
            )
            if (
                detail_required
                and reading.detail_identity
                and reading.source in ("inventory_detail_template", "synth_detail_icon")
            ):
                if banked is not None:
                    scan.bank_stats[
                        "agree" if banked.identity == reading.identity else "disagree"
                    ] += 1
                if scan.bank is not None:
                    scan.bank.add(reading.identity, identity_image)
                    scan.bank_stats["learned"] += 1
                if scan.count_bank is not None and reading.quantity:
                    self._learn_count(scan, crop, reading.quantity)
                    if scan.allow_synth:
                        scan.detail_confirmed.append((reading.identity, identity_image.copy()))
        if scan.count_shadow_phase:
            independent = (reading.detail_read and reading.quantity is not None and
                           reading.count_source != "verified_grid_count_fallback")
            if not independent:
                reading.quantity = None
            bank_candidate = read is not None and read.confident
            detail_value = reading.quantity if independent else None
            comparison = ("unavailable" if not independent or not bank_candidate else
                          "agree" if read.value == detail_value else "disagree")
            would_skip = count.value is not None and (banked is not None or fast_confident)
            grid_comparison = ("unavailable" if not independent or count.value is None else
                               "agree" if count.value == detail_value else "disagree")
            scan.evidence.append({
                "field": f"slots[{index}].quantity", "status": "shadow",
                "source": "inventory_count_detail_shadow",
                "confidence": read.score if read is not None else 0.0,
                "note": json.dumps({"phase": scan.count_shadow_phase, "slot": index,
                    "window": scan.source_size, "bank_value": read.value if read else None,
                    "bank_candidate": bank_candidate, "bank_margin": read.margin if read else 0.0,
                    "structural_flags": list(read.structural_flags) if read else [],
                    "grid_value": count.value, "detail_value": detail_value,
                    "detail_source": reading.count_source, "comparison": comparison,
                    "would_skip_detail": would_skip, "grid_comparison": grid_comparison,
                }, ensure_ascii=False, sort_keys=True),
            })
        if review_result is not None and reading.status != 'ok':
            reading.detail_identity = False
        if detail_required and not reading.detail_identity:
            # Never record a grid-guessed identity on a profile scan: keep the slot as unresolved evidence.
            # D23: a tile the detail panel read but could not name is not a catalog item (new, or not yet in the
            # catalog like blueprint pieces); it waits for labeling (6e). A failed read is not a new item.
            flag = ""
            reviewable = (scan.prepared.profile_id in {'equipment', 'ooparts'} and
                          scan.source_size == (1280, 720) and grid_review is not None and
                          grid_review['quantity_kind'] != 'unreadable' and not quantity_disagrees)
            if reading.detail_read:
                scan.unknown_new.add(index)
                scan.bank_stats["unknown_new"] += 1
                flag = "unknown_new;"
            if reading.detail_read or reviewable:
                scan.slot_crops[index] = crop.copy()
                guess = scan.bank_guesses.get(index)
                ranked = getattr(guess, "ranked", ()) if guess is not None else ()
                scan.unresolved_slots[index] = {
                    "profile": scan.prepared.profile_id,
                    "candidates": [
                        {"identity": identity, "score": score}
                        for identity, score in ranked[:3]
                    ],
                }
                if scan.prepared.profile_id in {'equipment', 'ooparts'} and scan.source_size == (1280, 720):
                    scan.unresolved_slots[index]['detail_available'] = True
                    if grid_review is not None and not quantity_disagrees:
                        scan.unresolved_slots[index]['quantity_review'] = grid_review
            scan.evidence.append(
                {
                    "field": f"slots[{index}]",
                    "status": "partial",
                    "source": "inventory_detail_panel",
                    "confidence": 0.0,
                    "note": f"{flag}identity unresolved by detail panel;{reading.note}",
                }
            )
            scan.review_required = True
            return None
        if allowed is not None and reading.identity not in allowed:
            scan.skip(
                index,
                reading.score,
                "visible identity is outside the explicit scan profile",
            )
            return None
        if not reading.profile_confirmed:
            scan.skip(
                index, reading.score, "profile membership was not positively verified"
            )
            return None
        if review_result is not None:
            comparison = None
            if (grid_review['quantity_kind'] == 'unreadable' and reading.quantity is not None
                    and reading.detail_read and reading.detail_identity and not quantity_disagrees
                    and reading.count_source in {'inventory_detail_count','inventory_detail_item_bank','inventory_detail_pitch'}):
                from core.inventory_quantity_review import project
                grid_review = project({'text': reading.quantity})
            if collected_review is not None:
                from core.inventory_quantity_review import compare_numeric_observations
                independent = (reading.detail_read and reading.detail_identity and reading.count_source in
                               {'inventory_detail_count','inventory_detail_item_bank','inventory_detail_pitch'})
                grid_review, comparison = compare_numeric_observations(
                    grid_review, collected_review, reading.quantity if independent else None)
            reading.quantity_review = grid_review
            reading.quantity = reading.quantity_review['quantity']
            reading.count_score = float(review_result.get('score', 0.0))
            reading.count_source = 'quantity_review_v1'
            reading.quantity_diagnostics = {'guard_pass': bool(review_result.get('hypothetical_guard_pass')),
                                            'flags': list(review_result.get('flags', []))}
            note = dict(reading.quantity_diagnostics)
            if comparison is not None:
                note['quantity_comparison'] = comparison
            reading.note = json.dumps(note, sort_keys=True)
        if reading.quantity_review is None:
            from core.inventory_quantity_review import project
            reading.quantity_review = project({'text': reading.quantity or ''})
            reading.quantity = reading.quantity_review['quantity']
            reading.note = 'quantity_reader_unavailable'
        return reading

    @staticmethod
    def _hold_local_grid(scan,index,crop,quantity_review=None):
        scan.evidence.append(dict(field=f'slots[{index}]',status='partial',confidence=0.0,
                                  source='grid_icon_template',note='local icon comparison is inconclusive'))
        scan.review_required=True
        if scan.prepared is not None and scan.prepared.profile_id in ('equipment','ooparts') and scan.source_size==(1280,720):
            scan.slot_crops[index]=crop.copy()
            guess=scan.bank_guesses.get(index)
            ranked=getattr(guess,'ranked',()) if guess is not None else ()
            scan.unresolved_slots[index]=dict(profile=scan.prepared.profile_id,detail_available=True,
                candidates=[dict(identity=key,score=score) for key,score in ranked[:3]])
            if quantity_review is not None:
                scan.unresolved_slots[index]['quantity_review']=quantity_review
        elif getattr(scan, "no_press", False) and scan.prepared is not None:
            # R-89: every profile keeps an undecided tile for review when nothing is pressed.
            InventoryMatcherAdapter._review_row(scan, index, crop, quantity_review)

    @staticmethod
    def _review_row(scan, index, crop, quantity_review, first=None) -> None:
        """R-89: an unresolved-slot review row (picture, bank candidates, quantity read) for any profile."""
        profile = scan.prepared.profile_id
        scan.slot_crops[index] = crop.copy()
        guess = scan.bank_guesses.get(index)
        ranked = list(getattr(guess, "ranked", ()) if guess is not None else ())
        if first is not None:
            # A confident bank identity whose quantity reads disagree stays the first candidate.
            ranked = [(first.identity, first.score)] + [pair for pair in ranked if pair[0] != first.identity]
        row = {"profile": profile,
               "candidates": [{"identity": key, "score": score} for key, score in ranked[:3]]}
        if profile in DETAIL_REVISIT_PROFILES and scan.source_size == (1280, 720):
            row["detail_available"] = True
        if quantity_review is not None:
            row["quantity_review"] = quantity_review
        scan.unresolved_slots[index] = row

    @staticmethod
    def _defer_slot(scan, index, crop, quantity_review, banked=None) -> None:
        """R-89: no detail press; the slot waits for the user's choice in review."""
        InventoryMatcherAdapter._review_row(scan, index, crop, quantity_review, banked)
        scan.evidence.append({"field": f"slots[{index}]", "status": "partial", "source": "inventory_grid",
                              "confidence": None, "note": "identity pending user review; not pressed (R-89)"})
        scan.review_required = True

    def _write_count_shadow(self, scan: "_InventoryScan") -> None:
        """Optional bounded A/B report; no raw-frame copy or repository mutation."""
        destination = os.environ.get("BA_PLANNER_INVENTORY_COUNT_SHADOW_DIR")
        if not destination:
            return
        folder = Path(destination)
        folder.mkdir(parents=True, exist_ok=True)
        profile = getattr(scan.prepared, "profile_id", "visible-grid")
        safe_profile = "".join(c if c.isalnum() or c in "_-" else "_" for c in profile)
        width, height = scan.source_size
        rows = [json.loads(item["note"]) for item in scan.evidence
                if item.get("source") == "inventory_count_detail_shadow"]
        report = {"schema": "ba-planner.inventory-count-detail-shadow.v1",
                  "phase": scan.count_shadow_phase, "window": list(scan.source_size),
                  "profile": profile, "coverage_complete": scan.coverage_complete,
                  "bank_ready": scan.count_bank is not None and scan.count_bank.ready(),
                  "rows": rows}
        # One A and one latest B per profile/size within this backend run.
        path = folder / f"{self._count_shadow_run}-{width}x{height}-{safe_profile}-{scan.count_shadow_phase}.json"
        path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    def _defer_detail(self, scan, index, crop, grid_review):
        return False

    def _finish_equipment_selection(self, scan, cancel):
        """Restore only a verified first-page card. Preserve collected rows if this fails."""
        recovery = self.detail_recovery
        reader = recovery.recognizer
        slots = list(self.navigation.page_slots('equipment', 0).values())
        original = scan.original_item_slot
        expected = scan.original_equipment_id
        step = 'starting slot'
        try:
            if original is None or not (0 <= original < len(slots)) or scan.first_page is None:
                raise ScannerError('inventory_selection_unknown', 'original equipment slot unavailable')
            if cancel.is_set():
                raise ScannerError('cancelled', 'equipment restore cancelled')
            step = 'first page'
            previous = None
            if scan.offset:
                with self.capture.wait_stable(scan.target, cancel) as last:
                    if last.size != scan.source_size or reader.classify(last) != 'equipment':
                        raise ScannerError('inventory_page_changed', 'equipment screen changed')
                    previous = reader.read(last, 'equipment').identity
                    self.navigation.restore_first_page(scan.target, cancel, last, first=scan.first_page,
                                                       rows=scan.read_until // 5 + 1)
            with self.capture.wait_stable(scan.target, cancel) as first:
                selected = reader.selected(first, 'equipment', slots)
                changing = {n for n in (original, selected) if n is not None}
                if not recovery.same_grid(scan.first_page, first, 'equipment', slots, changing):
                    raise ScannerError('inventory_restore_failed', 'original equipment page unverified')
                step = 'original slot'
                if selected is None:
                    if not previous or reader.read(first, 'equipment').identity != previous:
                        raise ScannerError('inventory_selection_unknown', 'offscreen selection unverified')
                    restored = recovery.click_from_offscreen(scan.target, cancel, first, 'equipment',
                                                             original, slots, previous)
                elif selected != original:
                    restored = recovery.select(scan.target, cancel, first, 'equipment', original, slots)
                else:
                    restored = first.copy()
                with restored:
                    if (not recovery.same_grid(scan.first_page, restored, 'equipment', slots, changing)
                            or reader.selected(restored, 'equipment', slots) != original):
                        raise ScannerError('inventory_restore_failed', 'selected equipment slot unverified')
                    step = 'original identity'
                    if not expected or reader.read(restored, 'equipment').identity != expected:
                        raise ScannerError('inventory_restore_failed', 'selected equipment identity unverified')
        except ScannerError as exc:
            return dict(field='inventory_restore', status='skipped',
                        source='inventory_first_page_restore', confidence=None,
                        note=f'equipment return unverified ({step}): {exc.code}')
        return None

    def _restore_item_selection(self, scan, cancel):
        recovery = self.detail_recovery
        nav = self.navigation
        source = scan.source_kind
        slots = list(nav.page_slots(source, 0).values())
        original = scan.original_item_slot
        if scan.offset:
            with self.capture.wait_stable(scan.target, cancel) as current:
                # Reapply the verified filter and sort to return to its first page.
                # Unlike a wheel rewind this also exposes a visible selection.
                if recovery.recognizer.classify(current) != source:
                    raise ScannerError('inventory_restore_failed','inventory screen changed')
                nav.prepare(scan.target, cancel, current)
        with self.capture.wait_stable(scan.target, cancel) as first:
            now = recovery.recognizer.selected(first, source, slots)
            if now is None or not recovery.same_grid(scan.first_page, first, source, slots, {original,now}):
                raise ScannerError('inventory_restore_failed','original item page unverified')
            if now != original:
                with recovery.select(scan.target, cancel, first, source, original, slots):
                    pass

    def _apply_detail(
        self,
        scan: "_InventoryScan",
        reading: "_SlotReading",
        position: int,
        slots: list[dict[str, Any]],
        count: CountMatch,
        confident: bool,
        cancel: Event,
    ) -> None:
        if not scan.page_open:
            # C5d batch selection: one page session, slots selected in order, one verified return at the end.
            self.detail_recovery.begin_page(scan.target, cancel, scan.frame, slots)
            scan.page_open = True
            if (scan.source_kind=='item' and scan.first_page is not None and scan.offset==0
                    and scan.original_item_slot is None):
                scan.original_item_slot=self.detail_recovery.recognizer.selected(scan.first_page,'item',slots)
            if (scan.source_kind == 'equipment' and scan.first_page is not None and scan.offset == 0
                    and scan.original_item_slot is None):
                reader = self.detail_recovery.recognizer
                candidate = reader.selected(scan.first_page, 'equipment', slots)
                identity = reader.read(scan.first_page, 'equipment').identity
                if candidate is not None and identity and identity == scan.original_equipment_id:
                    scan.original_item_slot = candidate
        outcome = self.detail_recovery.read(
            scan.target,
            cancel,
            position,
            reading.identity,
            count.value,
            confident,
            profile_verified=scan.target.inventory_profile_verified is True,
            scan_profile=scan.target.get('inventory_scan_profile'),
        )
        if not outcome.stop:
            scan.selected_index = reading.index
        if outcome.failure is not None:
            if outcome.failure.code not in DETAIL_RECOVERABLE_CODES:
                raise outcome.failure
            if outcome.stop:
                # The session made its verified return already; this slot is partial and input stops.
                scan.page_open = False
                scan.input_stopped = outcome.failure
                reading.note = (
                    outcome.failure.code + ';original selection restored;input stopped'
                )
            else:
                reading.note = (
                    outcome.failure.code + ';selection confirmed;detail unread'
                )
            reading.status = 'partial'
            return
        reading.detail_read = True
        detail = outcome.detail
        reading.detail_identity = detail.identity is not None
        if detail.identity is not None:
            reading.identity = detail.identity
            if detail.source != 'verified_grid_detail_fallback':
                reading.score, reading.margin = detail.score, detail.margin
            reading.source, reading.status = detail.source, 'ok'
        if detail.source == 'inventory_detail_conflict':
            reading.status, reading.quantity, reading.count_source = (
                'conflict',
                None,
                detail.source,
            )
        elif detail.identity is not None:
            reading.quantity, reading.count_score, reading.count_source = (
                detail.count.value,
                detail.count.score,
                detail.count.source,
            )
            if detail.count.source == 'verified_grid_count_fallback':
                reading.count_score = count.score
        else:
            reading.quantity, reading.status = None, 'partial'
        reading.note = detail.count.reason
        if detail.identity is not None and scan.allowed_ids is not None:
            reading.profile_confirmed = detail.identity in scan.allowed_ids

    @staticmethod
    def _record_entry(
        scan: "_InventoryScan", reading: "_SlotReading", crop: Image.Image
    ) -> bool:
        previous = next(
            (entry for entry in scan.entries if entry["item_id"] == reading.identity),
            None,
        )
        if previous is not None:
            if scan.prepared is not None and previous["observed_slot"] != reading.index:
                # Every tile is read once by content index, so one identity at two indices means the
                # page's rows were mapped to the wrong content rows (C5e-1 live: a one-row shift alias).
                raise ScannerError(
                    "inventory_scroll_unverified",
                    f"{reading.identity} seen at slots {previous['observed_slot']} and {reading.index}",
                )
            return False
        scan_profile = scan.prepared.profile_id if scan.prepared is not None else None
        scan.entries.append(
            {
                "key": reading.identity,
                "quantity": reading.quantity,
                "item_id": reading.identity,
                "name": None,
                "observed_slot": reading.index,
                "profile_id": scan_profile
                if scan_profile is not None
                else "visible-grid",
                "inventory_scan_profile": scan_profile,
                **(reading.quantity_review or {}),
            }
        )
        scan.slot_crops[reading.index] = crop.copy()
        quantity_confident = reading.quantity is not None and reading.quantity_review is None
        scan.evidence.extend(
            [
                {
                    "field": f"entries[{reading.index}].item_id",
                    "status": reading.status,
                    "source": reading.source,
                    "confidence": reading.score,
                    "note": f"margin={reading.margin:.6f}",
                },
                {
                    "field": f"entries[{reading.index}].quantity",
                    "status": "ok" if quantity_confident else "uncertain",
                    "source": reading.count_source,
                    "confidence": reading.count_score,
                    "note": reading.note,
                    **({'details': reading.quantity_diagnostics} if reading.quantity_diagnostics is not None else {}),
                },
            ]
        )
        scan.review_required = (
            scan.review_required or reading.status != 'ok' or not quantity_confident
        )
        return True

    def _advance_page(self, scan: "_InventoryScan", cancel: Event) -> bool:
        """Move to the next page; False ends the page loop.

        With navigation the list end is two drags without measured motion after the last rows were
        read, so a residual tail page is always followed by a no-motion check (X07, C2-2).
        """
        navigation = getattr(self, 'navigation', None)
        if navigation is None and len(scan.entries) >= len(self.matcher.templates):
            scan.coverage_complete = True
            return False
        if cancel.is_set():
            raise ScannerError("cancelled", "inventory scan cancelled")
        if navigation is None:
            return self._wheel_page(scan, cancel)
        recovered = False
        try:
            moved = navigation.advance(
                scan.target,
                cancel,
                scan.frame,
                scan.source_kind,
                self.navigation.page_distance(
                    scan.source_kind, scan.offset, scan.rows_per_move, scan.row_centering
                ),
            )
            if scroll_recovery.lost_overlap(navigation, scan, moved):
                moved.frame.close()
                raise scroll_recovery.UnmatchedPageShift("alias")
        except scroll_recovery.UnmatchedPageShift as failure:
            from core.inventory_navigation import PageMove
            frame, shift = scroll_recovery.rejoin(navigation, scan, cancel, failure)
            moved = PageMove(frame, shift)
            recovered = True
        shift_px = round(moved.shift * scan.source_size[1])
        requested = getattr(moved, "requested", None)
        requested_note = (
            ""
            if requested is None
            else f";requested_px={requested * scan.source_size[1]:.1f}"
        )
        scan.evidence.append(
            {
                "field": "scroll_overlap",
                "status": "ok",
                "source": moved.reason,
                "confidence": 1.0,
                "note": f"shift_px={shift_px};reason={moved.reason}{requested_note}",
            }
        )
        if moved.terminal:
            moved.frame.close()
            self._require_tail_read(scan)
            scan.coverage_complete = True
            return False
        scan.offset += moved.shift
        scan.frame.close()
        scan.frame = moved.frame
        self._align_to_gutters(scan, cancel)
        self._verify_overlap(scan)
        if recovered:
            # Verify after phase correction, including any replacement frame it requested.
            visible = navigation.page_slots(scan.source_kind, scan.offset)
            overlap = scan.evidence[-1]
            if (overlap.get("field") != "overlap_identity" or overlap.get("status") != "ok"
                    or scan.read_until + 1 not in visible):
                raise ScannerError("inventory_scroll_unverified", "rejoin did not verify the next row")
            navigation.trace.append(dict(rejoined_after=scan.read_until, first_unread=scan.read_until+1))
        return True

    def _require_tail_read(self, scan: "_InventoryScan") -> None:
        """At the verified end, a filled tile that never became readable is a coverage gap, not an end."""
        clipped = self.navigation.page_slots(
            scan.source_kind, scan.offset, readable=False
        )
        for index in sorted(clipped):
            if index <= scan.read_until:
                continue
            with ratio_crop(scan.frame, clipped[index]) as crop:
                if image_has_visible_content(crop):
                    raise ScannerError(
                        "inventory_scroll_unverified",
                        f"tile {index} is filled but never readable at the list end",
                    )

    def _gutter_phase(self, scan: "_InventoryScan", calibration: float) -> float | None:
        """Median row-phase error of the gutters that agree with it, or None with fewer than two (C5e-1)."""
        errors = self.navigation.phase_residuals(
            scan.frame, scan.source_kind, scan.offset, calibration
        )
        if len(errors) < 2:
            return None
        middle = median(errors)
        tolerance = rt.value("inventory.gutter.agreement") * scan.source_size[1]
        agreeing = [error for error in errors if abs(error - middle) <= tolerance]
        return median(agreeing) if len(agreeing) >= 2 else None

    def _align_to_gutters(self, scan: "_InventoryScan", cancel: Event) -> None:
        """Verify the measured offset on the observed tile rows (C5e-1, E1/E6).

        A deterministic drag keeps the row phase, so the gutters normally confirm it within the phase
        tolerance; beyond it the frame is captured again before the gutters' phase is trusted.
        """
        height = scan.source_size[1]
        tolerance = rt.value("inventory.scroll.phase_tolerance_px") / 720 * height
        error = (
            None
            if scan.gutter_calibration is None
            else self._gutter_phase(scan, scan.gutter_calibration)
        )
        remeasured = False
        if error is not None and abs(error) > tolerance:
            scan.frame.close()
            scan.frame = self.capture.wait_stable(scan.target, cancel)
            error, remeasured = self._gutter_phase(scan, scan.gutter_calibration), True
        if (
            error is None
            or abs(error) > rt.value("inventory.gutter.max_correction") * height
        ):
            note = (
                "no calibration"
                if scan.gutter_calibration is None
                else "fewer than two agreeing gutters"
                if error is None
                else f"correction_px={error:.1f}"
            )
            raise ScannerError(
                "inventory_scroll_unverified", f"tile row phase unverified: {note}"
            )
        # Within the tolerance the move is verified; the observed phase still refines the offset, since a
        # row ending about a pixel from the list edge decides whether the last row is readable (live tail).
        scan.offset -= error / height
        scan.evidence.append(
            {
                "field": "scroll_alignment",
                "status": "ok",
                "source": "gutter_phase",
                "confidence": 1.0,
                "note": f"correction_px={error:.1f}{';remeasured' if remeasured else ''}",
            }
        )

    def _verify_overlap(self, scan: "_InventoryScan") -> None:
        """Cross-check the content index of re-seen tiles against their first reading (C5e-1).

        The kept selection tints its own tile, so it is left out; a row mapped one row off scores like a
        different tile (live: <= .814 vs >= .905 for the same tile).
        """
        visible = self.navigation.page_slots(scan.source_kind, scan.offset)
        scores = []
        for index in sorted(visible):
            if (
                index > scan.read_until
                or index == scan.selected_index
                or index not in scan.seen_crops
            ):
                continue
            with ratio_crop(scan.frame, visible[index]) as crop:
                if image_has_visible_content(crop):
                    scores.append(ncc_per_channel_icon(scan.seen_crops[index], crop))
        if len(scores) < 2:
            scan.evidence.append(
                {
                    "field": "overlap_identity",
                    "status": "uncertain",
                    "source": "overlap_identity",
                    "confidence": 0.0,
                    "note": f"compared={len(scores)}",
                }
            )
            return
        middle = median(scores)
        if middle < rt.value("inventory.scroll.overlap_icon"):
            raise ScannerError(
                "inventory_scroll_unverified",
                f"re-seen tiles do not match their first reading: median={middle:.3f}",
            )
        scan.evidence.append(
            {
                "field": "overlap_identity",
                "status": "ok",
                "source": "overlap_identity",
                "confidence": round(middle, 6),
                "note": f"compared={len(scores)}",
            }
        )

    def _wheel_page(self, scan: "_InventoryScan", cancel: Event) -> bool:
        """Navigation-free fallback: wheel once and compare whole frames."""
        self.capture.scroll(scan.target, -480)
        next_frame = self.capture.wait_stable(scan.target, cancel)
        overlap = image_similarity(scan.frame, next_frame)
        if overlap >= rt.value("inventory.wheel.same_frame"):
            next_frame.close()
            scan.evidence.append(
                {
                    "field": "scroll_terminal",
                    "status": "ok",
                    "source": "stable_frame_overlap",
                    "confidence": overlap,
                    "note": "tail-or-no-motion",
                }
            )
            return False
        if overlap <= rt.value("inventory.wheel.zero_overlap"):
            scan.evidence.append(
                {
                    "field": "scroll_overlap",
                    "status": "uncertain",
                    "source": "frame_overlap",
                    "confidence": overlap,
                    "note": "near-zero overlap; no zero-fill",
                }
            )
            scan.review_required = True
        scan.frame.close()
        scan.frame = next_frame
        return True

    def _finalize(self, scan: "_InventoryScan") -> list[dict[str, Any]]:
        prepared = scan.prepared
        if prepared is not None and scan.allow_synth:
            # C5e-6b/D19: synth vs real on detail-confirmed tiles; two low scans switch the tier off.
            scores = [
                score
                for identity, crop in scan.detail_confirmed
                if (score := scan.bank.synth_score(identity, crop)) is not None
            ]
            scan.evidence.append(
                self._synth_guard().record(
                    prepared.profile_id, scan.source_size, scores
                )
            )
        if prepared is not None and scan.bank is not None:
            stats = scan.bank_stats
            trusted = not stats["disagree"] and not stats["count_disagree"]
            scan.evidence.append(
                {
                    "field": "tile_bank",
                    "status": "ok" if trusted else "uncertain",
                    "source": "tile_bank",
                    "confidence": 1.0 if trusted else 0.0,
                    "note": ";".join(f"{key}={value}" for key, value in stats.items())
                    + f";bank={len(scan.bank)}",
                }
            )
        if prepared is not None:
            excluded = self._order_outliers(scan)
            from core.inventory_order_review import PROFILES, order_choices
            if (scan.unresolved_slots and prepared.profile_id in PROFILES and scan.coverage_complete
                    and prepared.sort_verified and prepared.filter_verified and not excluded):
                scan.order_review_enabled = True
                for index, choices in order_choices(scan.order, scan.entries, scan.unresolved_slots).items():
                    scan.unresolved_slots[index]['order_choices'] = choices
            # A scan that observed no catalog item has no order evidence at all: never zero-fill from it.
            observed = any(
                entry.get("observed_slot") is not None
                and entry["item_id"] in scan.order
                for entry in scan.entries
            )
            ordered_ok = observed and not excluded and not scan.page_order_failed
            reasons = []
            if not scan.coverage_complete:
                reasons.append('end_unverified')
            if not ordered_ok or not prepared.sort_verified or not prepared.filter_verified:
                reasons.append('order_unverified')
            if (scan.unresolved_slots or scan.bank_stats['disagree']
                    or any((e['field'].startswith('slots[') and e['field'].endswith(']')) or
                           (e['field'].endswith('].item_id') and e['status'] not in ('ok', 'verified'))
                           for e in scan.evidence)):
                reasons.append('unidentified_slots')
            if scan.unknown_new:
                reasons.append('unregistered_items')
            verified = not reasons
            scan.evidence.append(
                {
                    "field": "scan_coverage",
                    "status": "ok" if verified else "partial",
                    "source": "inventory_navigation",
                    "confidence": 1.0 if verified else 0.0,
                    "note": f"profile={prepared.profile_id};terminal={scan.coverage_complete};ordered={ordered_ok}"
                            + ''.join(';' + reason for reason in reasons),
                }
            )
            scan.review_required = (
                scan.review_required or not verified
            )
        candidate = scan.candidate(scan.evidence, scan.review_required)
        if prepared is not None and verified:
            candidate['_answer_specimen']['absence_profile'] = prepared.profile_id
        return [candidate]

    @staticmethod
    def _order_outliers(scan: "_InventoryScan") -> list[tuple[int | None, int | None]]:
        """D23: flag observed entries outside the longest increasing catalog-order run.

        Returns, per flagged entry, the open catalog-order window between its in-run neighbours: a flagged
        tile may really be any item in that window, so those items are not zero-filled.
        """
        observed = [
            entry for entry in scan.entries if entry.get("observed_slot") is not None
        ]
        orders = [scan.order.get(entry["item_id"]) for entry in observed]
        run = increasing_run(orders)
        windows = []
        for position, entry in enumerate(observed):
            if position in run:
                continue
            low = max((orders[i] for i in run if i < position), default=None)
            high = min((orders[i] for i in run if i > position), default=None)
            windows.append((low, high))
            scan.evidence.append(
                {
                    "field": f"entries[{entry['observed_slot']}].order",
                    "status": "uncertain",
                    "source": "inventory_order_run",
                    "confidence": 0.0,
                    "note": "outside the longest increasing catalog-order run"
                    if orders[position] is not None
                    else "not in the profile catalog",
                }
            )
        return windows

    def _interrupted(
        self, scan: "_InventoryScan", exc: Exception, cancel: Event
    ) -> ScanBatchResult:
        error = (
            exc
            if isinstance(exc, ScannerError)
            else ScannerError("matcher_failed", str(exc))
        )
        if error.code == 'inventory_restore_failed' and 'original_error_code' in error.details:
            # Terminal events carry code and message. Keep structured details in
            # the batch and expose the original scanner code to existing clients.
            error = ScannerError(error.code,
                                 f"{error.message} (original_error_code={error.details['original_error_code']})",
                                 details=error.details)
        if (
            error.code == "inventory_scroll_unverified"
            and scan.prepared is not None
            and not cancel.is_set()
        ):
            # Safe abort returns the list to its first page by re-applying verified settings (X10).
            try:
                self.navigation.restore_first_page(
                    scan.target,
                    Event(),
                    scan.frame,
                    scan.first_page,
                    scan.read_until // 5 + 1,
                )
                restored, restore_note = (
                    True,
                    "display settings re-applied; first page shown",
                )
            except ScannerError as restore_error:
                restored, restore_note = False, restore_error.code
            error.details["first_page_restored"] = restored
            scan.evidence.append(
                {
                    "field": "inventory_restore",
                    "status": "ok" if restored else "failed",
                    "source": "inventory_first_page_restore",
                    "confidence": 1.0 if restored else 0.0,
                    "note": restore_note,
                }
            )
        retained = []
        if scan.entries:
            retained = [
                scan.candidate(
                    [
                        *scan.evidence,
                        {
                            "field": "scan_coverage",
                            "status": "partial",
                            "source": "scan_interrupted",
                            "confidence": 0.0,
                            "note": error.code,
                        },
                    ],
                    True,
                )
            ]
            scan.completed = (
                True  # ownership of complete slot specimens transfers to the session
            )
        return ScanBatchResult(
            retained,
            "cancelled" if cancel.is_set() or error.code == "cancelled" else "failed",
            error,
        )

    def train_user_answer(
        self,
        profile_id: str,
        candidate_id: str,
        specimen: dict[str, Any],
        payload: dict[str, Any],
    ) -> int:
        if self.answer_samples is None:
            return 0
        source_size = specimen.get("source_size")
        slot_crops = specimen.get("slot_crops")
        assigned_slots = specimen.get("assigned_slots", set())
        entries = payload.get("entries")
        if (
            not isinstance(source_size, tuple)
            or not isinstance(slot_crops, dict)
            or not isinstance(entries, list)
            or not isinstance(assigned_slots, set)
        ):
            return 0
        saved = 0
        for entry in entries:
            if not isinstance(entry, dict):
                continue
            item_id = entry.get("item_id")
            observed_slot = entry.get("observed_slot")
            crop = slot_crops.get(observed_slot)
            if observed_slot in assigned_slots or observed_slot in specimen.get('order_inferred_slots', ()):
                # C5e-6e labels are learned immediately with their explicit persistence choice.
                continue
            if (
                not isinstance(item_id, str)
                or not isinstance(observed_slot, int)
                or not isinstance(crop, Image.Image)
            ):
                continue
            sample_id = self.answer_samples.save_inventory(
                profile_id,
                source_size,
                item_id=item_id,
                crop=crop,
                candidate_id=candidate_id,
                observed_slot=observed_slot,
            )
            self.matcher.add_user_template(sample_id, item_id, crop)
            saved += 1
        return saved

    def assign_user_identity(
        self,
        profile_id: str | None,
        source_size: tuple[int, int],
        item_id: str,
        crop: Image.Image,
        candidate_id: str,
        observed_slot: int,
        persist: bool,
    ) -> str | None:
        """Learn one explicit C5e-6e label at the requested persistence tier."""
        bank = self._tile_bank(source_size)
        if not persist:
            bank.add(item_id, crop, "session")
            return None
        if self.answer_samples is None or profile_id is None:
            raise ValueError(
                "persistent inventory labels require an account profile and sample store"
            )
        sample_id = self.answer_samples.save_inventory(
            profile_id,
            source_size,
            item_id=item_id,
            crop=crop,
            candidate_id=candidate_id,
            observed_slot=observed_slot,
        )
        bank.add(item_id, crop, "user_confirmed")
        self.matcher.add_user_template(sample_id, item_id, crop)
        return sample_id
