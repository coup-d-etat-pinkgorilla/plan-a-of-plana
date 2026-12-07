"""LSI1: collect a registered grid first, read quantities, then verify identities.

The existing adapter remains responsible for identity/detail input, review and
approval. It never receives a synthetic frame as a live input coordinate source.
R-93: a scan that presses no slot reads each page's quantities just before that
page's identities, so its slot results come out page by page.
"""
from time import perf_counter
from core.scan_context import ScanContext
from core.inventory_matcher_adapter import _InventoryScan
from core.inventory_clean_capture import CleanInventoryLongImage, capture_clean_page
from core.inventory_equipment_layout import EquipmentLayout
from core.inventory_order_review import PROFILES, matches_review_art

from PIL import Image
from core import recognition_thresholds as rt
from core.inventory_long_image import InventoryLongImage, LongImageError, ExactQuantityCache
from core.scanner_matchers import InventoryMatcherAdapter, image_has_visible_content, ratio_crop
from core.scanner_session import ScannerError


SUPPORTED_PROFILES = frozenset({'equipment', 'tactical_bd', 'ooparts'})
# Equipment can retain an unidentified tile for manual selection or a detail revisit.
# Other profiles keep the live detail read (R-29).
DEFERRED_DETAIL_PROFILES = frozenset({'equipment'}) & PROFILES


class _NeedsLiveDetail(Exception):
    """Internal control flow; never emitted as a scan error or candidate."""


class LongImageInventoryMatcherAdapter(InventoryMatcherAdapter):
    def review_detail(self, target, cancel, profile, index, specimen, source_size, alternatives):
        """Find the photographed tile on the live sorted list before selecting it."""
        context = ScanContext.of(target).replace(cancel=cancel, inventory_scan_profile=profile)
        frame = self.capture.wait_stable(context, cancel)
        scan = _InventoryScan(frame=frame, source_size=frame.size, target=context, slots=self.slots)
        completed = False
        original = None
        try:
            if scan.source_size != source_size:
                raise ScannerError('inventory_scroll_unverified', 'game resolution changed')
            # Normal verified filter, sort and grid geometry, without starting a long scan.
            self._prepare_inventory_page(scan, cancel)
            if (not scan.prepared or scan.prepared.profile_id != profile or
                    not scan.prepared.sort_verified or not scan.prepared.filter_verified):
                raise ScannerError('inventory_profile_mismatch', 'cannot verify the inventory profile')
            for page in range(self.max_pages):
                self._check_cancel(cancel)
                if scan.frame.size != source_size or self.detail_recovery.recognizer.classify(scan.frame) != scan.source_kind:
                    raise ScannerError('inventory_scroll_unverified', 'inventory screen changed during detail check')
                visible = self._visible_slots(scan, page)
                if page == 0 and index not in visible and profile == 'equipment' and scan.source_size == (1280, 720):
                    from core.inventory_review_revisit import first_selection
                    original = first_selection(scan, cancel, visible, self.detail_recovery)
                if index in visible:
                    try:
                        identity = self._review_visible_slot(scan, cancel, visible, index, specimen, alternatives)
                    except ScannerError as exc:
                        if exc.code == 'inventory_selection_unknown' and scan.offset > 0 and not cancel.is_set():
                            # No slot was selected. Only rewind a page we can still identify.
                            with self.capture.wait_stable(scan.target, cancel) as current:
                                completed = self.detail_recovery.same_grid(
                                    scan.frame, current, scan.source_kind, list(visible.values())
                                )
                            if completed and original and original[0] not in visible:
                                from core.inventory_review_revisit import read_offscreen
                                # This operation owns the return after it changes selection.
                                completed = False
                                return read_offscreen(self, scan, cancel, original, visible, index,
                                                      specimen, alternatives)
                        raise
                    completed = True
                    if identity is None:
                        raise ScannerError('inventory_detail_unconfirmed',
                            '같은 카드와 상세창 품목을 모두 확인할 수 없어 검토 상태로 남겼습니다.')
                    return identity
                self._retain_overlap(scan, visible)
                if not super()._advance_page(scan, cancel):
                    completed = True
                    break
            raise ScannerError('inventory_scroll_unverified', 'requested inventory slot was not reached')
        finally:
            try:
                if completed and scan.first_page is not None and scan.offset > 0 and not cancel.is_set():
                    self.navigation.restore_first_page(scan.target, cancel, scan.frame,
                        first=scan.first_page, rows=(scan.read_until + 5)//5)
            finally:
                scan.frame.close()
                if scan.first_page is not None:
                    scan.first_page.close()
                for saved in scan.seen_crops.values():
                    saved.close()

    def _review_visible_slot(self, scan, cancel, visible, index, specimen, alternatives):
        ordered = sorted(visible)
        recovery = self.detail_recovery
        def same_card():
            with ratio_crop(recovery.page.baseline, visible[index]) as current:
                return matches_review_art(current, specimen, alternatives)

        recovery.begin_page(scan.target, cancel, scan.frame, [visible[i] for i in ordered])
        try:
            if recovery.page.source != scan.source_kind or not same_card():
                return None
            outcome = recovery.read(scan.target, cancel, ordered.index(index), None, None, False,
                                    scan_profile=scan.prepared.profile_id)
            if outcome.failure:
                raise outcome.failure
            if outcome.detail and outcome.detail.identity in scan.allowed_ids and same_card():
                return outcome.detail.identity
            return None
        finally:
            recovery.end_page(scan.target)

    def __call__(self, target, cancel, progress):
        self.last_long_image_metrics = dict(enabled=False, pages=0, slots=0,
            long_reads=0, exact_reuse=0, fresh_reads=0, collected=False,
            restored=False, collect_seconds=0.0, read_seconds=0.0, identity_pass='unsupported')
        self._clean_crops = None
        self._clean_identity = None
        self._offline_image = None
        self._offline_identity = None
        original_reader = self.quantity_reader
        self._long_progress = progress
        self._long_cache = ExactQuantityCache(original_reader, self.last_long_image_metrics)
        self._long_offline_result = None
        self._long_offline_visible = None
        try:
            return super().__call__(target, cancel, progress)
        finally:
            self.quantity_reader = original_reader
            self._long_cache.clear()
            self._collected_quantity_text = {}
            self._long_cache = None
            self._long_progress = None
            self._long_offline_result = None
            self._long_offline_visible = None

    def _prepare_scan(self, scan, cancel):
        self._collected_quantity_text = {}
        super()._prepare_scan(scan, cancel)
        if (scan.source_size != (1280, 720) or self.quantity_reader is None
                or self.navigation is None or scan.prepared is None
                or scan.prepared.profile_id not in SUPPORTED_PROFILES
                or getattr(self, 'count_detail_shadow', False)):
            return
        metrics = self.last_long_image_metrics
        metrics['enabled'] = True
        metrics['identity_pass'] = 'live'
        # Own separate collection state; collecting a row does not make it a
        # recognized candidate, nor does collection completion complete replay.
        collected = type(scan)(frame=scan.frame.copy(), source_size=scan.source_size,
            target=scan.target, slots=scan.slots, source_kind=scan.source_kind,
            prepared=scan.prepared, gutter_calibration=scan.gutter_calibration,
            rows_per_move=scan.rows_per_move, row_centering=scan.row_centering,
            first_page=scan.first_page.copy(), identity_state=scan.identity_state,
            identity_columns=scan.identity_columns)
        long_image = CleanInventoryLongImage()
        identity_crops = {}
        pages = []
        started = perf_counter()
        try:
            for page in range(self.max_pages):
                self._check_cancel(cancel)
                visible = self._visible_slots(collected, page)
                if page == 0 and getattr(self, 'detail_recovery', None) is not None:
                    try:
                        clean = self._capture_clean(collected, cancel, visible)
                    except ScannerError as exc:
                        if exc.code == 'inventory_selection_unknown' and exc.details.get('clean_capture_unavailable'):
                            # No input occurred. A one-item inventory retains its
                            # existing detail path instead of clicking an empty slot.
                            metrics.update(enabled=False, identity_pass='live',
                                fallback_reason='selection_clean_requires_two_items')
                            return
                        raise
                    try:
                        long_image.add(collected.frame, visible, page=page, crops=clean.crops)
                        metrics['selection_clean_slots'] = len(clean.crops)
                        self._keep_identity_crops(collected, long_image, page, visible, identity_crops,
                                                  getattr(clean, 'identity_crops', None))
                    finally:
                        clean.close()
                else:
                    long_image.add(collected.frame, visible, page=page)
                    self._keep_identity_crops(collected, long_image, page, visible, identity_crops)
                pages.append((collected.offset, visible))
                self._retain_overlap(collected, visible)
                metrics['pages'] += 1
                self._long_progress(0, None, 'scanner.inventory.grid')
                if not super()._advance_page(collected, cancel):
                    break
            if not collected.coverage_complete:
                raise ScannerError('inventory_scroll_unverified', 'long-image collection reached page limit')
            metrics.update(collected=True, slots=len(long_image.boxes),
                           collect_seconds=perf_counter()-started)
            self._check_cancel(cancel)
            # A verified return precedes all OCR work and every subsequent input. R-95 (CM 12-03 23:00): through the
            # filter menu's confirm first; the wheel is its fallback.
            self.navigation.restore_first_page(scan.target, cancel, collected.frame,
                first=scan.first_page, rows=(collected.read_until+5)//5, by_filter=True)
            way = getattr(self.navigation, 'last_restore', None)
            metrics['restore'] = way if isinstance(way, str) else 'unknown'
            replacement = self.capture.wait_stable(scan.target, cancel)
            scan.frame.close()
            scan.frame = replacement
            if scan.frame.size != scan.source_size:
                raise ScannerError('inventory_scroll_unverified', 'window size changed after collection')
            scan.gutter_calibration = self._gutter_phase(scan, 0.0)
            metrics['restored'] = True
            restore_note = None
            if scan.no_press:
                # R-89: every game input comes before the analysis. Return the original selection now and
                # say the input is over; the quantity and identity passes below never touch the game.
                long_image.seal()
                restore_note = self._restore_selection_now(scan, cancel)
                self._check_cancel(cancel)
                self._announce_input_finished(scan, pages=metrics['pages'], slots=self._content_count(long_image))
            started = perf_counter()
            long_image.seal()
            primed = set()
            if scan.no_press:
                # R-93 (CM 12-04 00:50, option B): the image pass below is the only pass, so it reads page by
                # page - that page's quantities, then its identities, then each slot's result - and the
                # analysis band rises from the moment the input is over instead of waiting at 0 while every
                # quantity is read first. The same reader inputs in the same slot order; no game input.
                metrics['read_seconds'] = 0.0

                def prime(visible, current):
                    begun = perf_counter()
                    try:
                        self._prime_quantities(scan, long_image, visible, cancel, primed, current)
                    finally:
                        metrics['read_seconds'] += perf_counter()-begun
            else:
                prime = None
                self._prime_quantities(scan, long_image, long_image.boxes, cancel, primed)
                metrics['read_seconds'] = perf_counter()-started
            self._check_cancel(cancel)
            self.quantity_reader = self._long_cache
            if scan.no_press or (scan.bank is not None and len(scan.bank)):
                # R-89: without pressing, the image pass is the only pass, even with an empty bank.
                self._long_offline_result = self._try_offline(scan, long_image, pages, cancel,
                                                              identity_crops=identity_crops, prime=prime)
                if self._long_offline_result is not None:
                    metrics['identity_pass'] = 'offline'
                    # The image pass owns the result and the live state owns the selection.
                    if scan.no_press:
                        note = restore_note
                    elif scan.source_kind == 'equipment':
                        note = self._finish_equipment_selection(scan, cancel)
                    else:
                        note = None
                    if note is not None:
                        for candidate in self._long_offline_result:
                            candidate['evidence'].append(note)
                    return
                if scan.no_press:
                    raise ScannerError('inventory_offline_incomplete', 'grid analysis ended without a result')
            # OCR may take time. Never use its old capture as live click geometry.
            fresh = self.capture.wait_stable(scan.target, cancel)
            try:
                if fresh.size != scan.source_size:
                    raise ScannerError('inventory_scroll_unverified', 'window size changed during analysis')
                shift, residual = self.navigation.measure_shift(scan.first_page, fresh, scan.source_kind)
                if (abs(shift) > rt.value('inventory.shift.no_motion')
                        or residual > rt.value('inventory.shift.max_residual')):
                    raise ScannerError('inventory_scroll_unverified', 'first page changed during analysis')
            except Exception:
                fresh.close()
                raise
            scan.frame.close()
            scan.frame = fresh
        except LongImageError as exc:
            raise ScannerError('inventory_scroll_unverified', str(exc)) from exc
        finally:
            long_image.close()
            collected.frame.close()
            collected.first_page.close()
            for crop in collected.seen_crops.values():
                crop.close()
            for crop in identity_crops.values():
                crop.close()

    @staticmethod
    def _keep_identity_crops(scan, long_image, page, visible, kept, clean=None):
        """R-90: the identity crop of every tile this page added to the long image, from the same observation.

        The long image packs legacy boxes side by side, so a box at the measured columns cannot be cut from it
        later. The first page's come from the clean capture (each tile unselected), like its legacy crops.
        """
        columns = getattr(scan, 'identity_columns', None)
        if columns is None:
            return
        for index in sorted(visible):
            if index in kept or long_image.origins.get(index, (None,))[0] != page:
                continue
            if clean and index in clean:
                kept[index] = clean[index].copy()
            else:
                kept[index] = scan.frame.crop(columns.box(visible[index], scan.frame.width, scan.frame.height))

    @staticmethod
    def _check_cancel(cancel):
        if cancel.is_set():
            raise ScannerError('cancelled', 'inventory scan cancelled')

    def _restore_selection_now(self, scan, cancel):
        """R-89: return the game's original selection right after collection, as the last game input.

        A failed return keeps the collected rows (as the equipment return always did) and becomes a note.
        """
        if scan.source_kind == 'equipment':
            return self._finish_equipment_selection(scan, cancel)
        if scan.original_item_slot is None:
            return None
        try:
            self._restore_item_selection(scan, cancel)
        except ScannerError as exc:
            if exc.code == 'cancelled':
                raise
            return dict(field='inventory_restore', status='skipped', source='inventory_first_page_restore',
                        confidence=None, note=f'item return unverified: {exc.code}')
        return None

    def _prime_quantities(self, scan, long_image, indices, cancel, primed, current=lambda: 0):
        """Each occupied tile's quantity from the long image, once and in slot order: the exact reader
        input the identity pass then reuses. `current` is the recognized count the progress reports."""
        for index in sorted(indices):
            if index in primed:
                continue
            primed.add(index)
            self._check_cancel(cancel)
            with long_image.crop(index) as crop:
                if image_has_visible_content(crop):
                    right = self._quantity_right(scan, index, crop)
                    result = (self._long_cache.prime(crop, scan.source_size) if right is None
                              else self._long_cache.prime(crop, scan.source_size, right=right))
                    if result and isinstance(result.get('text'), str):
                        self._collected_quantity_text[index] = result['text']
            self._long_progress(current(), None, 'scanner.inventory.grid')

    @staticmethod
    def _content_count(long_image):
        """R-89: occupied tiles of the sealed long image (the `slots` of `input_finished`)."""
        count = 0
        for index in long_image.boxes:
            with long_image.crop(index) as crop:
                count += bool(image_has_visible_content(crop))
        return count

    def _try_offline(self, scan, long_image, pages, cancel, identity_crops=None, prime=None):
        # A separate state owns tentative specimens. A missing identity cannot
        # leak partial results into the real pass or trigger input on this frame.
        # R-89: a pass that may still be discarded for a live read holds its slot results back.
        # R-93: `prime(visible, current)` reads a page's quantities just before its identities.
        held = [] if scan.slot_events is not None and not scan.no_press else None
        offline = type(scan)(frame=Image.new(long_image.image.mode, scan.source_size),
            source_size=scan.source_size, target=scan.target, slots=scan.slots,
            source_kind=scan.source_kind, prepared=scan.prepared,
            allowed_ids=scan.allowed_ids, order=scan.order, bank=scan.bank,
            count_bank=scan.count_bank, allow_synth=scan.allow_synth,
            glyph_seeds=scan.glyph_seeds, coverage_complete=True,
            evidence=list(scan.evidence), no_press=scan.no_press,
            slot_events=scan.slot_events if held is None else held.append,
            slot_revisions=scan.slot_revisions if held is None else dict(scan.slot_revisions),
            identity_state=getattr(scan, 'identity_state', 'legacy'),
            identity_columns=getattr(scan, 'identity_columns', None))
        success = False
        reuse_before = self.last_long_image_metrics['exact_reuse']
        fresh_before = self.last_long_image_metrics['fresh_reads']
        try:
            offline.equipment_patches = scan.equipment_patches
            offline.equipment_layout = self._equipment_layout(offline, long_image, cancel)
            for page, (offset, visible) in enumerate(pages):
                self._check_cancel(cancel)
                offline.offset = offset
                self._long_offline_visible = visible
                self._offline_image = long_image
                self._offline_identity = identity_crops
                # Read each stored crop directly. Overlapping original coordinates
                # must never be pasted onto a synthetic frame and overwrite a neighbour.
                for index in visible:
                    if index > offline.read_until and long_image.origins[index][0] != page:
                        raise LongImageError('offline source page mismatch')
                if prime is not None:
                    prime([index for index in visible if index in long_image.boxes], lambda: len(offline.entries))
                # Actual existing matcher and order logic, with an input barrier
                # in _apply_detail. Never weaken bank qualification to finish.
                super()._read_page(offline, page, cancel, lambda *_:None)
                self._long_progress(0 if prime is None else len(offline.entries), None, 'scanner.inventory.grid')
            if offline.unresolved_slots and not offline.entries and not offline.no_press:
                raise _NeedsLiveDetail()
            result = super()._finalize(offline)
            self._long_progress(len(offline.entries), None, 'scanner.inventory.grid')
            success = True
            if held:
                scan.slot_revisions.update(offline.slot_revisions)
                for slot in held:
                    scan.slot_events(slot)
            return result
        except _NeedsLiveDetail:
            self.last_long_image_metrics['exact_reuse'] = reuse_before
            self.last_long_image_metrics['fresh_reads'] = fresh_before
            return None
        finally:
            self._long_offline_visible = None
            self._offline_image = None
            self._offline_identity = None
            offline.frame.close()
            for crop in offline.seen_crops.values():
                crop.close()
            if not success:
                for crop in offline.slot_crops.values():
                    crop.close()

    def _equipment_layout(self, offline, long_image, cancel):
        """The equipment page's compressed-grid correction, measured on the long image's legacy crops - or None.

        R-96 (CM 12-03 23:00): identity crops cut at the measured columns are already in place, so the correction is
        neither measured nor applied to them; the legacy and unmeasured cuts keep it.
        """
        if getattr(offline, 'identity_columns', None) is not None:
            return None
        return EquipmentLayout.from_page(offline, long_image, lambda: self._check_cancel(cancel))

    def _visible_slots(self, scan, page):
        if getattr(self, '_long_offline_visible', None) is not None:
            return self._long_offline_visible
        return super()._visible_slots(scan, page)

    def _apply_detail(self, *args, **kwargs):
        if self._long_offline_visible is not None:
            raise _NeedsLiveDetail()
        return super()._apply_detail(*args, **kwargs)

    def _defer_detail(self, scan, index, crop, grid_review):
        # A readable quantity is independent evidence that the tile is occupied.
        # With a cold bank, acquire live anchors on each row during the fallback pass.
        offline = getattr(self, '_offline_image', None) is not None
        profile = scan.prepared.profile_id if scan.prepared else None
        if (profile in DEFERRED_DETAIL_PROFILES and getattr(self, 'last_long_image_metrics', {}).get('restored')
                and scan.prepared.filter_verified and scan.prepared.sort_verified
                and not scan.count_shadow_phase and (offline or index % 5 != 0)
                and grid_review['quantity_kind'] != 'unreadable'
                and grid_review['recognized_text'] == self._collected_quantity_text.get(index)):
            scan.slot_crops[index] = crop.copy()
            scan.unresolved_slots[index] = dict(profile=profile, candidates=[],
                quantity_review=grid_review, detail_available=True)
            scan.evidence.append(dict(field=f'slots[{index}]', status='partial',
                source='inventory_grid', confidence=None, note='identity pending user review'))
            scan.review_required = True
            return True
        return False

    def _capture_clean(self, scan, cancel, visible):
        columns = getattr(scan, 'identity_columns', None)
        # R-90: the clean page also cuts each tile's identity crop from the capture that gives its crop.
        identity = {} if columns is None else {'identity': lambda frame, slot: frame.crop(
            columns.box(slot, frame.width, frame.height))}
        clean = capture_clean_page(self.detail_recovery, scan.target, cancel,
            scan.frame, scan.source_kind, visible, nearby_anchor=scan.source_kind == "equipment", columns=columns, **identity)
        scan.frame.close()
        scan.frame = clean.frame.copy()
        return clean

    def _slot_crop(self, scan, index, slot):
        if getattr(self, '_offline_image', None) is not None:
            return self._offline_image.crop(index)
        if getattr(self, '_clean_crops', None) is not None and index in self._clean_crops:
            return self._clean_crops[index].copy()
        return super()._slot_crop(scan, index, slot)

    def _identity_crop(self, scan, index, slot):
        """R-90: in the image pass the identity crop kept at collection; on a live first page the clean capture's."""
        if getattr(self, '_offline_image', None) is not None:
            kept = getattr(self, '_offline_identity', None)
            if kept and index in kept:
                return kept[index].copy()
            return self._offline_image.crop(index)
        clean = getattr(self, '_clean_identity', None)
        if clean and index in clean:
            return clean[index].copy()
        return super()._identity_crop(scan, index, slot)

    def _read_page(self, scan, page, cancel, progress):
        if self._long_offline_result is not None:
            return
        clean = None
        try:
            # A live detail fallback gets fresh verified observations; never reuse
            # an earlier crop just because its slot number is unchanged.
            if page == 0 and self.last_long_image_metrics['enabled'] and getattr(self, 'detail_recovery', None) is not None:
                clean = self._capture_clean(scan, cancel, self._visible_slots(scan, page))
                self._clean_crops = clean.crops
                self._clean_identity = getattr(clean, 'identity_crops', None)
            return super()._read_page(scan, page, cancel, progress)
        finally:
            self._clean_crops = None
            self._clean_identity = None
            if clean is not None:
                clean.close()

    def _advance_page(self, *args, **kwargs):
        if self._long_offline_result is not None:
            return False
        return super()._advance_page(*args, **kwargs)

    @staticmethod
    def _retain_overlap(scan, visible):
        for index in sorted(visible):
            if index <= scan.read_until:
                continue
            with ratio_crop(scan.frame, visible[index]) as crop:
                if image_has_visible_content(crop):
                    scan.seen_crops[index] = crop.copy()
        if visible:
            scan.read_until = max(scan.read_until, max(visible))
        for index in list(scan.seen_crops):
            if index < scan.read_until-50:
                scan.seen_crops.pop(index).close()

    def _finalize(self, scan):
        candidates = (self._long_offline_result if self._long_offline_result is not None
                      else super()._finalize(scan))
        metrics = self.last_long_image_metrics
        if metrics['enabled']:
            # Existing free-text evidence note only: no new wire key or enum.
            suffix = ';long_image=rows_v1;identity_pass=' + metrics['identity_pass'] + ';' + ';'.join(
                f'{key}={metrics[key]}' for key in ('pages', 'slots', 'long_reads', 'exact_reuse', 'fresh_reads'))
            if metrics.get('restore'):
                # R-95: which way the list went back to its first page (filter, wheel or prepare).
                suffix += ';restore=' + str(metrics['restore'])
            for candidate in candidates:
                for evidence in candidate.get('evidence', []):
                    if evidence.get('field') == 'scan_coverage':
                        evidence['note'] = evidence.get('note', '') + suffix
        return candidates
