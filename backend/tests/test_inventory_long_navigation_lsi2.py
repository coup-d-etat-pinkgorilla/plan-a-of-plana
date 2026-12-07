from copy import deepcopy
import math
from threading import Event
from types import SimpleNamespace
import unittest
from unittest.mock import Mock
from PIL import Image,ImageDraw
from core.inventory_grid_geometry import fit_equipment_grid
from core.inventory_detail_recovery import InventoryDetailRecovery
from core.scanner_session import ScannerError
from core.scanner_matchers import InventoryMatcherAdapter
from test_inventory_equipment_geometry_esr1 import navigation


class ItemGridTests(unittest.TestCase):
    def test_restore_failure_retains_first_selection_error(self):
        recovery = InventoryDetailRecovery(Mock(), Mock())
        recovery.page = SimpleNamespace(source='item', slots=[{},{}], selected=0, baseline=Mock())
        recovery._click_until = Mock(side_effect=ScannerError('inventory_detail_unconfirmed','no selection'))
        recovery.end_page = Mock(side_effect=ScannerError('inventory_restore_failed','no return'))
        with self.assertRaises(ScannerError) as raised:
            recovery._read_detail({},Event(),1,None,None,False)
        self.assertEqual('inventory_restore_failed',raised.exception.code)
        self.assertEqual('inventory_detail_unconfirmed',raised.exception.details['original_error_code'])

    def setUp(self):
        self.nav=navigation()
        self.nav.detail_recognizer.classify=lambda _:'item'
        self.nav.gutter_tops=lambda *_:[258,357,455,553]
        self.addCleanup(self.nav.close)
        self.addCleanup(self.nav.capture.frame.close)

    def calibrate(self,profile='tactical_bd'):
        self.nav.calibrate_grid({'inventory_scan_profile':profile},Event(),self.nav.capture.frame,'item')

    def test_two_supported_profiles_fit_same_bounds_without_asset_mutation(self):
        saved=deepcopy(self.nav.detail_recognizer.regions)
        for profile in ('tactical_bd','ooparts'):
            self.calibrate(profile)
            slots=self.nav.grid_slots('item')
            self.assertAlmostEqual(98.3,(slots[5]['cy']-slots[0]['cy'])*720)
            self.assertEqual(saved,self.nav.detail_recognizer.regions)
            self.assertEqual(set(range(20)),set(self.nav.page_slots('item',0)))
            self.assertEqual(set(range(25)),set(self.nav.page_slots('item',0,readable=False)))

    def test_all_item_profiles_repeat_first_page_fit(self):
        for profile in ('tech_notes','activity_reports','student_elephs','presents'):
            self.calibrate(profile)
            self.assertAlmostEqual(98.3,(self.nav.grid_slots('item')[5]['cy']-
                                        self.nav.grid_slots('item')[0]['cy'])*720)

    def test_sparse_item_uses_measured_layout_only_when_visible_edges_agree(self):
        for tops in ([],[257],[257,355],[257,355,454]):
            self.nav.gutter_tops=lambda *_: tops
            self.calibrate('activity_reports')
            slots=self.nav.grid_slots('item')
            self.assertAlmostEqual(158.5,slots[0]['y1']*720)
            self.assertAlmostEqual(98.4,(slots[5]['cy']-slots[0]['cy'])*720)
        self.nav.gutter_tops=lambda *_: [270,368]
        with self.assertRaises(ScannerError):self.calibrate('activity_reports')

    def test_second_frame_drift_rejects_coordinates(self):
        rows=iter(([258,357,455,553],[260,359,457,555]))
        self.nav.gutter_tops=lambda *_:next(rows)
        with self.assertRaises(ScannerError):self.calibrate()
        self.assertNotIn('item',getattr(self.nav,'_scan_slots',{}))

    def test_legacy_item_geometry_preserves_regions(self):
        base=self.nav.grid_slots('item')
        origin=base[0]['y1']*720
        pitch=(base[5]['cy']-base[0]['cy'])*720
        self.nav.gutter_tops=lambda *_:[origin+i*pitch for i in range(1,5)]
        self.calibrate()
        self.assertIs(base,self.nav.grid_slots('item'))

    def test_corrected_second_row_selection_keeps_strict_colour_rules(self):
        self.calibrate()
        slots=self.nav.grid_slots('item')
        for colour,expected in (((255,220,80),5),((235,225,205),None)):
            with Image.new('RGB',(1280,720),'#789abc') as frame:
                draw=ImageDraw.Draw(frame);s=slots[5]
                x1,x2=round(s['x1']*1280),round(s['x2']*1280)-1
                y1,y2=round(s['y1']*720),round(s['y2']*720)-1
                for a,b in ((x1,x1+21),(x2-21,x2)):
                    draw.rectangle((a,y1,b,y1+4),fill=colour)
                    draw.rectangle((a,y2-4,b,y2),fill=colour)
                self.assertEqual(expected,self.nav.detail_recognizer.selected(frame,'item',slots))

    def setup_motion(self,readings):
        self.calibrate()
        self.nav.capture.drag_path=Mock()
        self.nav.capture.scroll=Mock()
        self.nav.measure_shift=Mock(side_effect=readings)
        self.before=Image.new('RGB',(1280,720),'#cccccc')
        self.addCleanup(self.before.close)
        def settled(*_):
            f=self.before.copy();self.addCleanup(f.close);return f,[]
        self.nav.settled_after=settled

    def test_corrected_item_starts_with_verified_small_wheel_without_drag(self):
        self.setup_motion([(.15,2),(.12,2)])
        first=self.nav.advance({},Event(),self.before,'item',.4)
        second=self.nav.advance({},Event(),first.frame,'item',.4)
        self.addCleanup(first.frame.close);self.addCleanup(second.frame.close)
        self.assertFalse(first.terminal);self.assertFalse(second.terminal)
        self.nav.capture.drag_path.assert_not_called()
        self.assertEqual(2,self.nav.capture.scroll.call_count)

    def test_filled_clipped_item_tail_blocks_false_completed(self):
        self.setup_motion([(0,1)]*2)
        tail=self.nav.page_slots('item',0,readable=False)[20]
        ImageDraw.Draw(self.before).rectangle((710,round(tail['y1']*720),760,round(tail['y2']*720)-1),fill='black')
        scan=SimpleNamespace(target={},frame=self.before,source_kind='item',source_size=(1280,720),
            offset=0,rows_per_move=3,row_centering=0,evidence=[],read_until=19,coverage_complete=False)
        adapter=object.__new__(InventoryMatcherAdapter);adapter.navigation=self.nav
        with self.assertRaises(ScannerError):adapter._advance_page(scan,Event())
        self.assertFalse(scan.coverage_complete)
        self.assertEqual(2,self.nav.capture.scroll.call_count)

    def test_bad_wheel_measurement_fails_without_enabling_mode(self):
        self.setup_motion([(.15,100)])
        with self.assertRaises(ScannerError):self.nav.advance({},Event(),self.before,'item',.4)
        self.assertNotIn('item',getattr(self.nav,'_wheel_sources',set()))


class RasterBoundaryTests(unittest.TestCase):
    def setUp(self):
        self.nav=navigation()
        self.addCleanup(self.nav.close)
        self.addCleanup(self.nav.capture.frame.close)

    def test_raster_edges_keep_full_margin_at_each_resolution(self):
        # Analytic boundaries, not captured game pixels or learned coordinates.
        for source in ('equipment','item'):
            viewport=self.nav.regions['list_viewport'][source]
            margin=self.nav.regions['list_viewport']['edge_margin']
            for height in (720,1080,1440):
                self.nav._scan_slots={source:self.nav.grid_slots(source)}
                self.nav._grid_heights={source:height}
                padding=math.ceil(margin*height)
                top=round(viewport['y1']*height)+padding
                bottom=round(viewport['y2']*height)-padding
                for edge,accepted in ((.24,True),(.76,False)):
                    lower=dict(y1=top/height,y2=(bottom+edge)/height)
                    upper=dict(y1=(top-edge)/height,y2=bottom/height)
                    with self.subTest(source=source,height=height,edge=edge):
                        self.assertEqual(accepted,self.nav._inside_viewport(lower,source,margin))
                        self.assertEqual(accepted,self.nav._inside_viewport(upper,source,margin))
                        if accepted:
                            self.assertGreaterEqual(round(viewport['y2']*height)-round(lower['y2']*height),padding)
                            self.assertGreaterEqual(round(upper['y1']*height)-round(viewport['y1']*height),padding)

    def test_tail_with_identical_crop_boundary_is_readable_but_next_pixel_is_not(self):
        source='equipment';base=self.nav.grid_slots(source)
        fit=fit_equipment_grid(base,[258,357,455,553,652],720)
        self.nav._scan_slots={source:list(fit.slots)}
        self.nav._grid_heights={source:720}
        # Project the same analytic last row onto either side of the float limit.
        bottom=682
        pitch=fit.pitch*720
        last_bottom=fit.slots[0]['y2']*720+22*pitch
        for extra,expected in ((-.24,True),(.24,True),(.76,False)):
            offset=(last_bottom-bottom-extra)/720
            readable=self.nav.page_slots(source,offset)
            self.assertEqual(expected,110 in readable)
            self.assertIn(110,self.nav.page_slots(source,offset,readable=False))
            if expected:
                self.assertEqual(682,round(readable[110]['y2']*720))

    def test_legacy_float_rule_and_unverified_height_stay_unchanged(self):
        source='equipment';viewport=self.nav.regions['list_viewport'][source]
        margin=self.nav.regions['list_viewport']['edge_margin']
        region=dict(y1=viewport['y1']+margin,y2=viewport['y2']-margin+.2/720)
        self.assertFalse(self.nav._inside_viewport(region,source,margin))
        self.nav._scan_slots={source:self.nav.grid_slots(source)}
        self.assertFalse(self.nav._inside_viewport(region,source,margin))

    def test_prepare_discards_previous_pixel_height_even_if_menu_fails(self):
        self.nav._grid_heights={'equipment':1440}
        self.nav.open_menu=Mock(side_effect=ScannerError('capture_failed','synthetic'))
        with self.assertRaises(ScannerError):self.nav.prepare({},Event(),self.nav.capture.frame)
        self.assertEqual({},self.nav._grid_heights)



if __name__=='__main__':unittest.main()
