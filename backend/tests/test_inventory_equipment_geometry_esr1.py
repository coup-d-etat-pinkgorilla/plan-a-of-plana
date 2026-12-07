"""ESR1: equipment tab preparation and bounded, scan-local row geometry."""
from copy import deepcopy
import json
from pathlib import Path
from threading import Event
import unittest
from unittest.mock import Mock

from PIL import Image, ImageDraw
import core.inventory_detail_recovery as detail_module
from core.inventory_detail_recovery import InventoryDetailRecognizer
from core.inventory_grid_geometry import GridGeometryError, fit_equipment_grid
from core.inventory_navigation import InventoryNavigation
from core.recognition_assets import RecognitionAssetCatalog
from core.scanner_session import ScannerError
from test_inventory_navigation_f10 import bare, FakeCapture

BACKEND = Path(detail_module.__file__).parents[1]


def regions():
    return json.loads((BACKEND/'assets/recognition/v1/regions/inventory_detail_f9_regions.json').read_text())


def reader():
    result = object.__new__(InventoryDetailRecognizer)
    result.regions = regions()
    result.classify = lambda frame: 'equipment'
    return result


def navigation():
    nav = InventoryNavigation(FakeCapture(), RecognitionAssetCatalog(), reader())
    return nav


class EquipmentPreparationTests(unittest.TestCase):
    def test_filter_tab_reopen_switches_sort_before_reading_radio(self):
        nav = bare('equipment')
        nav.menu_ready = lambda *_: True
        def score(_frame, name):
            self.assertEqual('eq_sort_rule_check', name)
            return .9 if 'sort_tab' in [r.get('input') for r in nav.trace] else .2
        nav.score = score
        nav.prepare({}, Event(), nav.capture.frame)
        self.assertEqual(['eq_filtermenu_button','sort_tab','eq_filter_confirm_button'],
                         [r['input'] for r in nav.trace if 'input' in r])

    def test_unverified_tab_cancels_without_sort_radio_or_confirm(self):
        nav = bare('equipment')
        nav.menu_ready = lambda *_: True
        nav.tab_active = lambda *_: False
        nav.score = Mock(return_value=.2)
        with self.assertRaises(ScannerError) as exc:
            nav.prepare({}, Event(), nav.capture.frame)
        self.assertEqual('inventory_tab_unconfirmed', exc.exception.code)
        self.assertEqual(['eq_filtermenu_button','sort_tab','sort_tab','filter_cancel_button'],
                         [r['input'] for r in nav.trace if 'input' in r])
        self.assertTrue(nav.trace[-1]['cleanup'])
        nav.score.assert_called_once()

    def test_verified_legacy_sort_needs_no_second_tab_or_radio_click(self):
        nav=bare('equipment');nav.menu_ready=lambda *_:True
        nav.score=lambda *_:.9
        nav.tab_active=Mock(side_effect=AssertionError('legacy menu has no second tab'))
        nav.prepare({},Event(),nav.capture.frame)
        self.assertEqual(['eq_filtermenu_button','eq_filter_confirm_button'],
                         [r['input'] for r in nav.trace if 'input' in r])
        nav.tab_active.assert_not_called()

    def test_unverified_sort_cancels_without_confirm(self):
        nav = bare('equipment')
        nav.menu_ready = lambda *_: True
        nav.score = lambda *_: .2
        with self.assertRaises(ScannerError) as exc:
            nav.prepare({}, Event(), nav.capture.frame)
        self.assertEqual('inventory_sort_unconfirmed', exc.exception.code)
        names = [r['input'] for r in nav.trace if 'input' in r]
        self.assertEqual(2, names.count('eq_sort_rule_check'))
        self.assertEqual('filter_cancel_button', names[-1])
        self.assertNotIn('eq_filter_confirm_button', names)


class EquipmentGeometryTests(unittest.TestCase):
    def setUp(self):
        self.base = regions()['sources']['equipment']['grid_slots']

    def test_regular_compressed_grid_fits_without_mutating_reference(self):
        saved = deepcopy(self.base)
        fit = fit_equipment_grid(self.base, [258,357,455,553,652],720)
        self.assertAlmostEqual(98.4, fit.pitch*720)
        self.assertEqual(saved,self.base)
        for row in range(5):
            self.assertAlmostEqual(159.8+row*98.4,fit.slots[row*5]['y1']*720)
        self.assertEqual(self.base[9]['cx'],fit.slots[9]['cx'])

    def test_scale_invariant_for_native_resolutions(self):
        expected=fit_equipment_grid(self.base,[258,357,455,553,652],720)
        for scale in (1.5,2):
            fit=fit_equipment_grid(self.base,[y*scale for y in [258,357,455,553,652]],720*scale)
            self.assertAlmostEqual(expected.pitch,fit.pitch)
            self.assertAlmostEqual(expected.origin,fit.origin)

    def test_900p_equipment_with_visible_top_reproduces_five_gutter_fit(self):
        edges=[199,323,445,568,691,814]
        expected=fit_equipment_grid(self.base,edges[1:],900,pixel_edges=True)
        self.assertIsNotNone(expected)
        self.assertEqual(expected,fit_equipment_grid(self.base,edges,900,pixel_edges=True))
        with self.assertRaises(GridGeometryError):
            fit_equipment_grid(self.base,edges,900,pixel_edges=False)

    def test_visible_top_does_not_replace_missing_rows_or_override_a_disagreement(self):
        for edges in ([199,323,445,568,691], [199,323,445,568,691,803],
                      [200,319,442,565,688,811], [194,323,445,568,691,814]):
            with self.subTest(edges=edges), self.assertRaises(GridGeometryError):
                fit_equipment_grid(self.base,edges,900,pixel_edges=True)

    def test_legacy_and_sparse_geometry_remain_exactly_unchanged(self):
        origin=self.base[0]['y1']*720
        pitch=(self.base[5]['cy']-self.base[0]['cy'])*720
        self.assertIsNone(fit_equipment_grid(self.base,[origin+i*pitch for i in range(1,6)],720))
        for tops in ([],[258],[258,357],[258,357,455]):
            self.assertIsNone(fit_equipment_grid(self.base,tops,720))

    def test_irregular_duplicate_missing_far_shift_and_large_scale_fail_closed(self):
        for tops in ([258,357,470,553,652],[258,357,357,553,652],
                     [258,357,553,652],[265,364,462,560,659],
                     [250,341,432,523,614],[357,455,553,652],
                     [258,357,float('nan'),553,652]):
            with self.subTest(tops=tops),self.assertRaises(GridGeometryError):
                fit_equipment_grid(self.base,tops,720)

    def test_selection_uses_same_strict_classifier_and_rejects_faded_or_ambiguous(self):
        fit=fit_equipment_grid(self.base,[258,357,455,553,652],720)
        recognizer=reader()
        def frame_for(indices,colour):
            image=Image.new('RGB',(1280,720),'#789abc')
            draw=ImageDraw.Draw(image)
            # Analytic rounded-card surrogate, not a user capture or a learned template.
            for index in indices:
                row,col=divmod(index,5)
                x1=round(self.base[col]['x1']*1280);x2=round(self.base[col]['x2']*1280)-1
                y1=round(159.8+row*98.4);y2=round(159.8+row*98.4+92.6)-1
                for left,right in ((x1,x1+21),(x2-21,x2)):
                    draw.rectangle((left,y1,right,y1+4),fill=colour)
                    draw.rectangle((left,y2-4,right,y2),fill=colour)
            return image
        for index in (5,10,15,20):
            with frame_for([index],(255,220,80)) as frame:
                if index>=10:
                    self.assertIsNone(recognizer.selected(frame,'equipment'))
                self.assertEqual(index,recognizer.selected(frame,'equipment',fit.slots))
        for indices,colour in (([5,10],(255,220,80)),([5],(235,225,205)),([], (255,220,80))):
            with frame_for(indices,colour) as frame:
                self.assertIsNone(recognizer.selected(frame,'equipment',fit.slots))

    def test_two_frame_fit_is_scan_local_and_drives_scroll_geometry(self):
        nav=navigation();saved=deepcopy(nav.detail_recognizer.regions)
        nav.gutter_tops=lambda *_:[258,357,455,553,652]
        nav.calibrate_grid({},Event(),nav.capture.frame,'equipment')
        base=nav.grid_slots('equipment')
        self.assertEqual(saved,nav.detail_recognizer.regions)
        self.assertAlmostEqual(98.4,(base[5]['cy']-base[0]['cy'])*720)
        first=nav.page_slots('equipment',0)
        self.assertEqual(set(range(25)),set(first))
        centering=nav.row_centering('equipment')
        distance=nav.page_distance('equipment',0,4,centering)
        second=nav.page_slots('equipment',distance)
        self.assertIn(20,second)
        self.assertIn(25,second)
        self.assertAlmostEqual(4*98.4-centering*720,distance*720)
        self.assertLess(max(abs(v) for v in nav.phase_residuals(nav.capture.frame,'equipment',0)),1)

    def test_changed_second_frame_or_cancel_never_install_coordinates(self):
        for second in ([258,357,455,553,652],[260,359,457,555,654],[]):
            nav=navigation()
            tops=iter(([258,357,455,553,652],second))
            nav.gutter_tops=lambda *_:next(tops)
            cancel=Event()
            if second[0:1]==[258]:cancel.set()
            with self.subTest(second=second),self.assertRaises(ScannerError):
                nav.calibrate_grid({},cancel,nav.capture.frame,'equipment')
            self.assertIs(nav.grid_slots('equipment'),nav.detail_recognizer.regions['sources']['equipment']['grid_slots'])

    def test_next_prepare_clears_stale_calibration_even_on_failure(self):
        nav=navigation()
        nav._scan_slots={'equipment':[{'old':True}]}
        nav.open_menu=Mock(side_effect=ScannerError('capture_failed','fixture'))
        with self.assertRaises(ScannerError):nav.prepare({},Event(),nav.capture.frame)
        self.assertEqual({},nav._scan_slots)

    def test_items_never_calibrate(self):
        nav=navigation();nav.gutter_tops=Mock(side_effect=AssertionError('item calibration'))
        nav.calibrate_grid({},Event(),nav.capture.frame,'item')
        nav.gutter_tops.assert_not_called()

    def test_approved_legacy_first_page_fixtures_keep_reference_geometry(self):
        nav=navigation()
        for folder,name in (('inventory_navigation_f10_live','equipment-page0.png'),
                            ('inventory_detail_f9_live','equipment.png')):
            with self.subTest(name=name),Image.open(BACKEND/'tests/fixtures'/folder/name) as frame:
                self.assertIsNone(fit_equipment_grid(self.base,nav.gutter_tops(frame,'equipment'),frame.height))


if __name__=='__main__':unittest.main()
