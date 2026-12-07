"""R-89 (CM 12-03 10:20, user 12-02 20:53): the item scan presses no slot, says when its game input is over and
reports each slot as it is read.

Only a session started with `inventory_events_version: 1` changes; without it nothing does. Such a session:
- presses no slot to identify it: a tile the grid cannot name goes to review on its own, and tactical BD and
  ooparts no longer drop the whole image pass for one undecided tile;
- emits `input_finished` once, after its last game input (a long-image scan returns the original selection
  first, says so, then analyzes); any later input attempt fails with `input_after_finished`;
- emits `slot_read` per slot, numbered like the final candidate's `observed_slot` and review rows.
Pictures are synthetic (random pixels, stripes); no game image is used.
"""
import json
from pathlib import Path
import random
from threading import Event, RLock
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

from jsonschema import Draft202012Validator
from PIL import Image

import test_inventory_long_image_lsi1 as lsi1
from core.inventory_catalog import CATALOG, SCAN_PROFILES
from core.inventory_long_image import ExactQuantityCache, InventoryLongImage
from core.inventory_matcher_adapter import PRESS_PROFILES
from core.inventory_navigation import PreparedInventory
from core.scanner_matchers import InventoryMatcherAdapter, ratio_crop
from core.scanner_pause_control import ScannerPauseControl
from core.scanner_protocol_v1 import ScannerProtocolV1
from core.scanner_session import ScanBatchResult, ScannerError, ScannerSessionService

ROOT = Path(__file__).resolve().parents[2]
SCHEMA = json.loads((ROOT / 'contracts/scanner-protocol-v1.schema.json').read_text(encoding='utf-8'))
VALIDATOR = Draft202012Validator(SCHEMA)
slots = lsi1.slots


def event(kind, body, sequence=1):
    return {'protocol': 1, 'type': 'event', 'method': 'scanner.session.event',
            'payload': {'session_id': 's', 'generation': 1, 'sequence': sequence, 'scan_kind': 'inventory',
                        'event_kind': kind, **body}}


def errors(message):
    return [error.message for error in VALIDATOR.iter_errors(message)]


class OfflinePassTests(unittest.TestCase):
    setup_adapter = lsi1.AdapterTests.setup_adapter
    banked_case = lsi1.AdapterTests.banked_case
    close_candidates = lsi1.AdapterTests.close_candidates

    def no_press(self, scan, profile):
        scan.prepared = PreparedInventory('equipment', profile, True, True)
        scan.no_press = True
        self.seen = []
        scan.slot_events = self.seen.append

    def check_slots(self, entries, review):
        observed = {entry['observed_slot']: entry['item_id'] for entry in entries}
        self.assertEqual(list(range(10)), [slot['index'] for slot in self.seen])
        self.assertEqual({1}, {slot['revision'] for slot in self.seen})
        for slot in self.seen:
            self.assertEqual([], errors(event('slot_read', {'slot': slot})))
            if slot['index'] in review:
                self.assertEqual(('review', None), (slot['state'], slot['item_id']))
            else:
                self.assertEqual(('identified', observed[slot['index']], []),
                                 (slot['state'], slot['item_id'], slot['candidates']))
                self.assertEqual('abbreviated', slot['quantity']['quantity_kind'])

    def test_an_undecided_tile_goes_to_review_and_the_rest_stand(self):
        for profile in ('tactical_bd', 'ooparts', 'equipment'):
            with self.subTest(profile=profile):
                adapter, scan, long, rows = self.banked_case()
                del scan.bank.entries[rows[-1].item_id]
                self.no_press(scan, profile)
                result = adapter._try_offline(scan, long, [(0, slots())], Event())
                self.assertIsNotNone(result)
                self.addCleanup(self.close_candidates, result)
                candidate, = result
                review = candidate['_answer_specimen']['unresolved_slots']
                self.assertEqual([9], sorted(review))
                self.assertEqual(9, len(candidate['payload']['entries']))
                self.assertTrue(candidate['review_required'])
                self.assertEqual(profile in ('equipment', 'ooparts'), review[9].get('detail_available', False))
                for name in ('begin_page', 'read', 'end_page'):
                    getattr(adapter.detail_recovery, name).assert_not_called()
                self.check_slots(candidate['payload']['entries'], {9})

    def test_an_empty_bank_sends_every_tile_to_review_without_pressing(self):
        adapter, scan, long, rows = self.banked_case()
        scan.bank.entries.clear()
        self.no_press(scan, 'ooparts')
        result = adapter._try_offline(scan, long, [(0, slots())], Event())
        self.addCleanup(self.close_candidates, result)
        candidate, = result
        self.assertEqual(list(range(10)), sorted(candidate['_answer_specimen']['unresolved_slots']))
        self.assertEqual([], candidate['payload']['entries'])
        self.check_slots([], set(range(10)))

    def test_a_pass_that_may_be_discarded_reports_nothing_until_it_stands(self):
        # Events were asked for but this profile still presses (PRESS_PROFILES): the image pass may be discarded.
        adapter, scan, long, rows = self.banked_case()
        held = []
        scan.slot_events = held.append
        del scan.bank.entries[rows[-1].item_id]
        self.assertIsNone(adapter._try_offline(scan, long, [(0, slots())], Event()))
        self.assertEqual(([], {}), (held, scan.slot_revisions))
        adapter, scan, long, rows = self.banked_case()
        scan.slot_events = held.append
        result = adapter._try_offline(scan, long, [(0, slots())], Event())
        self.addCleanup(self.close_candidates, result)
        self.assertEqual(list(range(10)), [slot['index'] for slot in held])
        self.assertEqual({index: 1 for index in range(10)}, scan.slot_revisions)

    def two_pages(self, log):
        """R-93: page 0's ten tiles (banked_case), then page 1's five new ones (5-9 overlap), all banked; the
        quantity reader and the progress write to `log`."""
        adapter, scan, _, _ = self.banked_case()
        self.no_press(scan, 'equipment')
        # setup_adapter's one-page stub would show page 1 the same ten tiles: use the adapter's own visible slots.
        del adapter._visible_slots
        rows = sorted((r for r in CATALOG if r.profile_id == 'equipment'), key=lambda r: r.order_index)[:15]
        scan.allowed_ids = {r.item_id for r in rows}
        scan.order = {r.item_id: r.order_index for r in rows}
        long = InventoryLongImage()
        self.addCleanup(long.close)
        # Synthetic random pixels for the page below, like banked_case's first page.
        with Image.frombytes('RGB', scan.source_size, random.Random(914).randbytes(1280 * 720 * 3)) as below:
            long.add(scan.frame, slots(), page=0)
            long.add(below, slots(5), page=1)
            for index in range(10, 15):
                with ratio_crop(below, slots(5)[index]) as crop:
                    scan.bank.add(rows[index].item_id, crop)
        long.seal()
        reader = lambda *_: log.append('read') or dict(text='x27K')  # noqa: E731
        adapter._long_cache = ExactQuantityCache(reader, adapter.last_long_image_metrics)
        adapter.quantity_reader = adapter._long_cache
        adapter._collected_quantity_text = {}
        adapter._long_progress = lambda current, *_: log.append(('progress', current))
        return adapter, scan, long, rows

    def test_page_by_page_reads_what_reading_every_quantity_first_read(self):
        # R-93: only the order changes. Gate 21 read every quantity first, then ran the image pass. Both orders, on the
        # same two pages with page 1's last tile undecided (it goes to review on its collected quantity text), give
        # the same candidate, slot results, quantity texts and reader inputs.
        outcomes = []
        for by_page in (False, True):
            log, primed, seen = [], set(), []
            adapter, scan, long, rows = self.two_pages(log)
            del scan.bank.entries[rows[14].item_id]
            adapter.last_long_image_metrics['restored'] = True
            scan.slot_events = seen.append

            def prime(visible, current, adapter=adapter, scan=scan, long=long, primed=primed):
                adapter._prime_quantities(scan, long, visible, Event(), primed, current)
            if not by_page:
                prime(long.boxes, lambda: 0)
            result = adapter._try_offline(scan, long, [(0, slots()), (1, slots(5))], Event(),
                                          prime=prime if by_page else None)
            self.addCleanup(self.close_candidates, result)
            candidate, = result
            metrics = adapter.last_long_image_metrics
            outcomes.append(dict(
                payload=candidate['payload'], evidence=candidate['evidence'], review=candidate['review_required'],
                unresolved=candidate['_answer_specimen']['unresolved_slots'], slots=seen, reads=log.count('read'),
                texts=dict(adapter._collected_quantity_text),
                metrics=(metrics['long_reads'], metrics['exact_reuse'], metrics['fresh_reads'])))
        before, after = outcomes
        self.assertEqual([14], sorted(after['unresolved']))
        self.assertTrue(after['unresolved'][14]['detail_available'])
        self.assertEqual(14, len(after['payload']['entries']))
        self.assertEqual(list(range(15)), [slot['index'] for slot in after['slots']])
        self.assertEqual((15, (15, 15, 0)), (after['reads'], after['metrics']))
        self.assertEqual(before, after)

    def test_without_pressing_each_page_reads_its_quantities_then_reports_its_slots(self):
        # R-93 (CM 12-04 00:50, option B): page 0's ten tiles, then page 1's five new ones (5-9 overlap).
        log, primed = [], set()
        adapter, scan, long, _ = self.two_pages(log)
        scan.slot_events = lambda slot: log.append(('slot', slot['index']))
        result = adapter._try_offline(
            scan, long, [(0, slots()), (1, slots(5))], Event(),
            prime=lambda visible, current: adapter._prime_quantities(scan, long, visible, Event(), primed, current))
        self.addCleanup(self.close_candidates, result)
        work = [item if item == 'read' else item[1] for item in log if item == 'read' or item[0] == 'slot']
        self.assertEqual(['read'] * 10 + list(range(10)) + ['read'] * 5 + list(range(10, 15)), work)
        progress = [item[1] for item in log if item != 'read' and item[0] == 'progress']
        self.assertEqual(sorted(progress), progress)  # the recognized count only rises
        reads = [position for position, item in enumerate(log) if item == 'read']
        self.assertLess(log.index(('progress', 10)), reads[10])  # page 0's count before page 1 is read
        self.assertEqual(15, progress[-1])
        self.assertEqual(15, len(result[0]['payload']['entries']))
        metrics = adapter.last_long_image_metrics
        self.assertEqual((15, 15, 0), (metrics['long_reads'], metrics['exact_reuse'], metrics['fresh_reads']))
        self.assertEqual({index: 'x27K' for index in range(15)}, adapter._collected_quantity_text)

    def test_a_page_walk_reviews_the_undecided_tile_without_pressing(self):
        adapter, scan, long, rows = self.banked_case()
        del scan.bank.entries[rows[-1].item_id]
        self.no_press(scan, 'tech_notes')
        scan.coverage_complete = True
        InventoryMatcherAdapter._read_page(adapter, scan, 0, Event(), lambda *_: None)
        candidate, = InventoryMatcherAdapter._finalize(adapter, scan)
        self.addCleanup(self.close_candidates, [candidate])
        for crop in scan.seen_crops.values():
            crop.close()
        self.assertEqual([9], sorted(candidate['_answer_specimen']['unresolved_slots']))
        self.assertNotIn('detail_available', candidate['_answer_specimen']['unresolved_slots'][9])
        for name in ('begin_page', 'read', 'end_page'):
            getattr(adapter.detail_recovery, name).assert_not_called()
        self.assertEqual((1, set(range(10))), (scan.pages_read, scan.content_slots))
        self.check_slots(candidate['payload']['entries'], {9})


class LongImageOrderTests(unittest.TestCase):
    setup_adapter = lsi1.AdapterTests.setup_adapter

    def run_prepare(self, adapter, scan):
        with patch.object(InventoryMatcherAdapter, '_prepare_scan'), \
                patch.object(InventoryMatcherAdapter, '_advance_page', lsi1.AdapterTests.finish):
            adapter._prepare_scan(scan, Event())

    def opt_in(self, scan):
        scan.no_press = True
        scan.input_events = lambda data: self.events.append(('input_finished', data))

    def test_the_selection_returns_and_the_scan_says_so_before_any_analysis(self):
        adapter, scan = self.setup_adapter()
        self.opt_in(scan)
        adapter._finish_equipment_selection = lambda _scan, _cancel: self.events.append('select')
        # R-93: without pressing, quantities are read inside the image pass, page by page.
        adapter._try_offline = Mock(side_effect=lambda *_a, prime, **_k: prime(range(10), lambda: 0) or [])
        self.run_prepare(adapter, scan)
        finished = next(i for i, item in enumerate(self.events) if isinstance(item, tuple))
        self.assertLess(self.events.index('restore'), self.events.index('select'))
        self.assertLess(self.events.index('select'), finished)
        self.assertLess(finished, self.events.index('read'))
        self.assertEqual({'inventory_scan_profile': 'equipment', 'pages': 1, 'slots': 10, 'read_slots': 0},
                         self.events[finished][1])
        self.assertEqual([], errors(event('input_finished', {'input_finished': self.events[finished][1]})))
        adapter._try_offline.assert_called_once()  # even with no bank: there is no live pass to fall back to
        self.assertEqual([], adapter._long_offline_result)

    def test_a_failed_item_return_keeps_the_rows_as_a_note(self):
        adapter, scan = self.setup_adapter(profile='ooparts')
        self.opt_in(scan)
        scan.source_kind, scan.original_item_slot = 'item', 3

        def fail(_scan, _cancel):
            self.events.append('return')
            raise ScannerError('inventory_restore_failed', 'original item page unverified')
        adapter._restore_item_selection = fail
        candidate = {'evidence': []}
        adapter._try_offline = Mock(return_value=[candidate])
        self.run_prepare(adapter, scan)
        note, = candidate['evidence']
        self.assertEqual(('inventory_restore', 'skipped'), (note['field'], note['status']))
        self.assertIn('inventory_restore_failed', note['note'])
        finished = next(i for i, item in enumerate(self.events) if isinstance(item, tuple))
        self.assertLess(self.events.index('return'), finished)

    def test_no_result_without_pressing_is_an_error_not_a_live_pass(self):
        adapter, scan = self.setup_adapter()
        self.opt_in(scan)
        adapter._finish_equipment_selection = lambda *_: None
        adapter._try_offline = Mock(return_value=None)
        with self.assertRaises(ScannerError) as caught:
            self.run_prepare(adapter, scan)
        self.assertEqual('inventory_offline_incomplete', caught.exception.code)


class PageWalkOrderTests(unittest.TestCase):
    def walk(self, progress):
        adapter = object.__new__(InventoryMatcherAdapter)
        adapter.count_detail_shadow, adapter.max_pages, adapter.slots = False, 5, []
        frame = Image.new('RGB', (1280, 720))
        self.addCleanup(frame.close)
        adapter.capture = SimpleNamespace(wait_stable=lambda *_: frame.copy())
        order = self.order = []

        def prepare(scan, _cancel):
            scan.prepared = PreparedInventory('item', 'tech_notes', True, True)
            scan.source_kind, scan.original_item_slot = 'item', 2

        def read(scan, page, *_):
            scan.pages_read += 1
            order.append(('page', page))

        def advance(scan, _cancel):
            if scan.pages_read < 2:
                return True
            scan.coverage_complete = True
            return False
        with patch.object(InventoryMatcherAdapter, '_prepare_scan', side_effect=prepare, autospec=False), \
                patch.object(InventoryMatcherAdapter, '_read_page', side_effect=read), \
                patch.object(InventoryMatcherAdapter, '_advance_page', side_effect=advance), \
                patch.object(InventoryMatcherAdapter, '_restore_item_selection',
                             side_effect=lambda *_: order.append('return')), \
                patch.object(InventoryMatcherAdapter, '_finalize', side_effect=lambda *_: order.append('final') or []):
            return adapter._scan({}, Event(), progress)

    def test_the_walk_says_so_after_the_selection_returns(self):
        progress = SimpleNamespace(inventory_events_version=1,
                                   input_finished=lambda data: self.order.append(('input_finished', data)),
                                   slot_read=lambda slot: self.order.append(('slot', slot['index'])))
        self.walk(progress)
        self.assertEqual([('page', 0), ('page', 1), 'return',
                          ('input_finished', {'inventory_scan_profile': 'tech_notes', 'pages': 2, 'slots': 0,
                                              'read_slots': 0}), 'final'], self.order)

    def test_a_session_that_did_not_ask_gets_no_signal(self):
        self.walk(lambda *_: None)
        self.assertEqual([('page', 0), ('page', 1), 'return', 'final'], self.order)


class SessionTests(unittest.TestCase):
    def service(self, matcher):
        self.sink = []
        service = ScannerSessionService(target_provider=lambda: [{'target_id': 'fake', 'status': 'ready'}],
                                        student_matcher=lambda *_: [], inventory_matcher=matcher, repository=None,
                                        event_sink=self.sink.append, asset_status=lambda: {'ready': True})
        self.addCleanup(service.close)
        return service

    def test_only_inventory_sessions_may_ask_and_the_answer_is_echoed(self):
        service = self.service(lambda *_: [])
        protocol = ScannerProtocolV1(service)

        def start(payload):
            return protocol.handle({'protocol': 1, 'type': 'request', 'id': 'r', 'method': 'scanner.session.start',
                                    'payload': payload})
        for payload in ({'scan_kind': 'student', 'target_id': 'fake', 'inventory_events_version': 1},
                        {'scan_kind': 'inventory', 'target_id': 'fake', 'inventory_events_version': 2},
                        {'scan_kind': 'inventory', 'target_id': 'fake', 'inventory_events_version': True}):
            with self.subTest(payload=payload):
                self.assertEqual('invalid_payload', start(payload)['payload']['error']['code'])
        started = start({'scan_kind': 'inventory', 'target_id': 'fake', 'inventory_events_version': 1})
        self.assertEqual([], errors(started))
        self.assertEqual(1, started['payload']['inventory_events_version'])
        session = started['payload']
        service.wait(session['session_id'])
        snapshot = service.snapshot(session['session_id'], session['generation'])
        self.assertEqual(1, snapshot['inventory_events_version'])
        legacy = start({'scan_kind': 'inventory', 'target_id': 'fake'})['payload']
        self.assertNotIn('inventory_events_version', legacy)
        service.wait(legacy['session_id'])
        self.assertNotIn('inventory_events_version', service.snapshot(legacy['session_id'], legacy['generation']))

    def run_session(self, **options):
        seen = {}

        def matcher(context, _cancel, progress):
            seen['version'] = getattr(progress, 'inventory_events_version', None)
            progress.slot_read({'index': 0, 'revision': 1, 'state': 'review', 'item_id': None, 'candidates': [],
                                'quantity': None})
            progress.input_finished({'inventory_scan_profile': 'ooparts', 'pages': 1, 'slots': 1, 'read_slots': 1})
            progress.input_finished({'inventory_scan_profile': 'ooparts', 'pages': 1, 'slots': 1, 'read_slots': 1})
            seen['closed'] = context.control.input_closed
            return ScanBatchResult([], 'completed', coverage_complete=True)
        service = self.service(matcher)
        started = service.start('inventory', 'fake', None, **options)
        service.wait(started['session_id'])
        snapshot = service.snapshot(started['session_id'], started['generation'])
        return seen, snapshot

    def test_the_events_reach_the_log_once_and_close_the_input(self):
        seen, snapshot = self.run_session(inventory_events_version=1)
        kinds = [item['payload']['event_kind'] for item in snapshot['events']]
        self.assertEqual((1, 1), (kinds.count('slot_read'), kinds.count('input_finished')))
        self.assertLess(kinds.index('slot_read'), kinds.index('input_finished'))
        self.assertEqual('terminal', kinds[-1])
        self.assertEqual({'version': 1, 'closed': True}, seen)
        self.assertEqual([], errors({'protocol': 1, 'id': 'r', 'type': 'response',
                                     'method': 'scanner.session.snapshot', 'payload': snapshot}))

    def test_a_session_that_did_not_ask_sends_neither_event_and_keeps_its_input(self):
        seen, snapshot = self.run_session()
        kinds = {item['payload']['event_kind'] for item in snapshot['events']}
        self.assertFalse(kinds & {'slot_read', 'input_finished'})
        self.assertEqual({'version': None, 'closed': False}, seen)


class InputBarrierTests(unittest.TestCase):
    def test_after_the_signal_every_guarded_input_is_refused(self):
        from core.windows_scanner_adapter import _guarded
        calls = []

        class Port:
            @_guarded
            def click(self, target, x_ratio, y_ratio):
                calls.append((x_ratio, y_ratio))
        control = ScannerPauseControl(RLock(), Event(), lambda *_: None)
        self.assertFalse(control.input_closed)
        control.close_input()
        with self.assertRaises(ScannerError) as caught:
            Port().click({'_scanner_control': control}, .5, .5)
        self.assertEqual('input_after_finished', caught.exception.code)
        self.assertEqual([], calls)


class ContractTests(unittest.TestCase):
    def test_shared_cases_have_the_expected_schema_result(self):
        fixture = json.loads((ROOT / 'contracts/fixtures/scanner_inventory_events_r89_v1.json').read_text(encoding='utf-8'))
        self.assertEqual(1, fixture['version'])
        self.assertEqual((16, 7), (len(fixture['cases']), sum(case['valid'] for case in fixture['cases'])))
        for case in fixture['cases']:
            with self.subTest(case=case['name']):
                found = errors(case['message'])
                self.assertEqual(case['valid'], not found, found)

    def test_profiles_follow_the_catalog_and_nothing_presses_by_default(self):
        payload = SCHEMA['$defs']['event']['properties']['payload']['properties']
        self.assertEqual(list(SCAN_PROFILES), payload['input_finished']['properties']['inventory_scan_profile']['enum'])
        self.assertEqual(frozenset(), PRESS_PROFILES)


if __name__ == '__main__':
    unittest.main()
