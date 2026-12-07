from copy import deepcopy
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import Mock, patch

from PIL import Image
from core.inventory_detail_recovery import DetailCount, DetailRecoveryResult, DetailResult
from core.inventory_navigation import PageMove, PreparedInventory
from core.inventory_quantity_reader.provider import QuantityReaderProvider
from core.repository_store import JsonRepository
from core.scanner_matchers import CountMatch, InventoryMatcherAdapter, Match
from core.scanner_session import ScanBatchResult, ScannerError, ScannerSessionService
from test_inventory_detail_f9 import GridUI, ITEM, OTHER
from test_student_panel_f2 import FastEvent


def slot_for(size):
    width, height = size
    scale = height / 720
    w, h = round(117 * scale), round(95 * scale)
    top = round(.2 * height)
    return dict(x1=0, x2=w / width, y1=top / height, y2=(top + h) / height,
                cx=w / 2 / width, cy=(top + h / 2) / height)


class SizedUI(GridUI):
    """GridUI of the product fixture, with a real client size instead of 40x40."""
    def __init__(self, size):
        super().__init__(slots=[slot_for(size)])
        self.size = size

    def wait_stable(self, target, cancel, timeout=2):
        if cancel.is_set():
            raise ScannerError('cancelled', 'fixture')
        frame = Image.new('RGB', self.size, 'white')
        frame.putpixel((0, 0), (self.selected, 0, 0))
        frame.putpixel((1, 0), (self.page, 0, 0))
        return frame


class QuantityReviewCases(unittest.TestCase):
    def test_absence_only_for_positive_saved_items_in_the_selected_catalog(self):
        from core.inventory_quantity_review import unseen_saved_entries
        saved = {'entries': [
            {'key': ITEM, 'quantity': '9'},
            {'key': OTHER, 'quantity': '37'},
            {'key': 'not_in_the_catalog', 'quantity': '5'},
        ]}
        seen = [{'key': ITEM, 'observed_slot': 0}]
        result = list(unseen_saved_entries('tech_notes', seen, saved))
        self.assertEqual([OTHER], [row['item_id'] for row in result])
        self.assertEqual([], list(unseen_saved_entries('equipment', seen, saved)))
        saved['entries'][1]['quantity'] = '0'
        self.assertEqual([], list(unseen_saved_entries('tech_notes', seen, saved)))

    def test_session_rechecks_game_catalog_and_bundle_before_game_input(self):
        from core.scanner_runtime import inventory_revision_guard
        initial = dict(valid=True, catalog_sha256='a', bundle_revision='1')
        for change in (dict(valid=False), dict(catalog_sha256='b'), dict(bundle_revision='2')):
            with self.subTest(change=change), patch('core.asset_preparation_cache.game_identity',
                    side_effect=[initial, initial, {**initial, **change}]):
                check = inventory_revision_guard(lambda: Path('.'))
                check()
                with self.assertRaises(ScannerError) as error:
                    check()
                self.assertEqual('asset_manifest_invalid', error.exception.code)

    def scan(self, size, quantity_reader, *, detail_quantity='42', order_verified=True):
        """Same wiring as F9AdapterTests.test_f10_verified_terminal_enables_profile_zero_fill."""
        ui = SizedUI(size)
        slot = ui.slots[0]
        adapter = object.__new__(InventoryMatcherAdapter)
        adapter.capture = ui
        adapter.threshold, adapter.margin, adapter.max_pages = .8, .03, 2
        adapter.answer_samples = None
        adapter.slots = [slot]
        adapter.matcher = Mock(templates=[1])
        adapter.matcher.match.return_value = Match(ITEM, .7, .1)      # grid icon is not confident
        adapter.count_matcher = Mock()
        adapter.count_matcher.match.return_value = CountMatch(None, 0, 0)
        reader = ui.reader()
        reader.regions = {'sources': {'item': {'grid_slots': [slot]}}}
        adapter.detail_recovery = Mock(recognizer=reader)
        adapter.detail_recovery.read.return_value = DetailRecoveryResult(
            DetailResult(ITEM, .95, .1, DetailCount(detail_quantity, .9)))
        nav = Mock()
        nav.phase_residuals.return_value = [0.0, 0.0]
        nav.page_slots.return_value = {0: slot}
        nav.prepare.return_value = PreparedInventory('item', 'tech_notes', True, True)
        nav.verify_profile_order.return_value = order_verified
        nav.advance.side_effect = lambda *_: PageMove(ui.wait_stable({}, FastEvent()), 0.0, True, 'verified_no_motion')
        adapter.navigation = nav
        adapter.quantity_reader = quantity_reader
        with patch('core.inventory_matcher_adapter.image_has_visible_content', return_value=True):
            result = adapter({}, FastEvent(), lambda *_: None)
        self.assertNotIsInstance(result, ScanBatchResult, getattr(getattr(result, 'error', None), 'message', None))
        candidate = result[0]
        for crop in candidate.get('_answer_specimen', {}).get('slot_crops', {}).values():
            crop.close()
        candidate['_answer_specimen'].pop('slot_crops', None)
        return candidate


    def assert_review_rows(self, size, reader):
        candidate = self.scan(size, reader)
        self.assertTrue(candidate['review_required'])
        self.assertEqual([(ITEM, '42', 'numeric_candidate')], [
            (r['item_id'], r['quantity'], r['quantity_kind']) for r in candidate['payload']['entries']])
        self.assertFalse(any(e['source'] == 'verified_profile_zero_fill' for e in candidate['evidence']))
        return candidate

    def test_720_with_reader(self):
        self.assert_review_rows((1280, 720), lambda *_: {'text':'x42'})

    def test_900_without_quantity_reader_result(self):
        self.assert_review_rows((1600, 900), QuantityReaderProvider(lambda: None))

    def test_720_without_font(self):
        self.assert_review_rows((1280, 720), QuantityReaderProvider(lambda: None))

    def test_720_with_missing_font_file(self):
        self.assert_review_rows((1280, 720), QuantityReaderProvider(lambda: 'Z:/no/such/font.ttf'))

    def test_no_quantity_from_either_source_keeps_the_identified_row(self):
        result = self.scan((1600, 900), QuantityReaderProvider(lambda: None), detail_quantity=None)
        row, = result['payload']['entries']
        self.assertEqual((ITEM, None, 'unreadable'), (row['item_id'], row['quantity'], row['quantity_kind']))
        self.assertTrue(result['review_required'])
        self.assertTrue(any(r['note'] == 'quantity_reader_unavailable' for r in result['evidence']))

    def test_unverified_order_cannot_offer_to_clear_saved_items(self):
        result = self.scan((1280, 720), lambda *_: {'text': 'x42'}, order_verified=False)
        self.assertNotIn('absence_profile', result['_answer_specimen'])
        coverage, = [r for r in result['evidence'] if r['field'] == 'scan_coverage']
        self.assertEqual('partial', coverage['status'])
        self.assertIn('order_unverified', coverage['note'])


class SessionCase(unittest.TestCase):
    def setUp(self):
        self.directory = TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.repository = JsonRepository(Path(self.directory.name))
        self.profile_id = self.repository.create_profile('owj', 'create')['profile']['profile_id']
        revision = self.repository.get_state(self.profile_id)['revision']
        # The scan sees ITEM but never sees the 37 saved units of OTHER.
        self.repository.update_inventory(self.profile_id, {'version': 1, 'entries': [
            {'key': ITEM, 'quantity': '7', 'item_id': ITEM}, {'key': OTHER, 'quantity': '37', 'item_id': OTHER},
        ]}, revision, 'seed')

    def service(self, candidate):
        ids = iter(['s1', 'c1'])
        service = ScannerSessionService(
            target_provider=lambda: [{'target_id': 'w1', 'title': 'Blue Archive', 'status': 'ready'}],
            student_matcher=lambda *_: [], inventory_matcher=lambda *_: [candidate],
            repository=self.repository,
            asset_status=lambda: {'ready': True, 'manifest_version': 1, 'missing': []},
            id_factory=lambda: next(ids))
        self.addCleanup(service.close)
        service.start('inventory', 'w1', profile_id=self.profile_id, inventory_scan_profile='tech_notes')
        service.wait('s1')
        return service

    def commit(self, service, revision=1):
        return service.commit(session_id='s1', generation=1, candidate_id='c1', candidate_revision=revision,
                              profile_id=self.profile_id,
                              expected_repository_revision=self.repository.get_state(self.profile_id)['revision'],
                              idempotency_key=f'commit-{revision}')

    def quantities(self):
        entries = self.repository.get_state(self.profile_id)['inventory']['entries']
        return {entry.get('item_id') or entry['key']: entry['quantity'] for entry in entries}



    def test_commit_requires_explicit_review_at_900_and_720(self):
        for size in ((1600,900),(1280,720)):
            with self.subTest(size=size):
                candidate = QuantityReviewCases().scan(size, QuantityReaderProvider(lambda: None))
                service = self.service(candidate)
                with self.assertRaises(ScannerError) as blocked:
                    self.commit(service)
                self.assertEqual('review_required', blocked.exception.code)
                self.assertEqual({ITEM:'7', OTHER:'37'}, self.quantities())

    def check_absence(self, accept):
        candidate = QuantityReviewCases().scan((1280,720), lambda *_: {'text':'x42'})
        service = self.service(candidate)
        wire = service.candidate('s1', 1, 'c1')
        payload = wire['payload']
        observed, absent = payload['entries']
        self.assertEqual((OTHER, '37', None, None), (absent['item_id'], absent['previous_quantity'],
                                                    absent['observed_slot'], absent['quantity']))
        self.assertEqual('37', self.quantities()[OTHER])
        observed['quantity_provenance'] = 'user_confirmed_candidate'
        for qty, provenance in [('1','user_confirmed_absence'), ('0','user_entered_quantity')]:
            wrong = deepcopy(payload)
            wrong['entries'][1].update(quantity=qty, quantity_provenance=provenance)
            with self.assertRaises(ScannerError):
                service.review('s1', 1, 'c1', wire['revision'], wrong, approve=True, reason='applied_in_scan_page')
        if accept:
            absent.update(quantity='0', quantity_provenance='user_confirmed_absence')
        else:
            payload['entries'].remove(absent)
        approved = service.review('s1', 1, 'c1', wire['revision'], payload, approve=True, reason='applied_in_scan_page')
        self.commit(service, approved['revision'])
        self.assertEqual({ITEM:'42', OTHER:'0' if accept else '37'}, self.quantities())
        events = self.repository.get_history_events({'profile_id': self.profile_id})['events']
        scan_event = next(e for e in events if e['source'] == 'scan')
        self.assertEqual([OTHER] if accept else [],
                         [r['resource_key'] for r in scan_event.get('quantity_reviews', [])])
        if accept:
            record = scan_event['quantity_reviews'][0]
            self.assertEqual(('37', '0', 'user_confirmed_absence'),
                             (record['previous_quantity'], record['quantity'], record['quantity_provenance']))
            from core.scan_report import _payload
            report = _payload(payload, 'inventory', [])
            self.assertEqual('user_confirmed_absence', report['entries'][0]['quantity_provenance'])

    def test_unselected_absence_keeps_saved_value(self):
        self.check_absence(False)

    def test_explicit_absence_commits_zero(self):
        self.check_absence(True)

    def test_confirmed_absence_does_not_overwrite_a_newer_saved_count(self):
        candidate = QuantityReviewCases().scan((1280, 720), lambda *_: {'text': 'x42'})
        service = self.service(candidate)
        wire = service.candidate('s1', 1, 'c1')
        payload = wire['payload']
        observed, absent = payload['entries']
        observed['quantity_provenance'] = 'user_confirmed_candidate'
        absent.update(quantity='0', quantity_provenance='user_confirmed_absence')
        reviewed = service.review('s1', 1, 'c1', wire['revision'], payload,
                                  approve=True, reason='applied_in_scan_page')
        state = self.repository.get_state(self.profile_id)
        inventory = deepcopy(state['inventory'])
        next(row for row in inventory['entries'] if row['key'] == OTHER)['quantity'] = '41'
        self.repository.update_inventory(self.profile_id, inventory, state['revision'], 'external-edit')
        with self.assertRaises(ScannerError) as error:
            self.commit(service, reviewed['revision'])
        self.assertEqual('candidate_revision_conflict', error.exception.code)
        self.assertEqual({ITEM: '7', OTHER: '41'}, self.quantities())
