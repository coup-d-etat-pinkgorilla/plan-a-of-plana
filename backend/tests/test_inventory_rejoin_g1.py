"""No game or recorded frames. Exercise product page iteration on a numbered scroll surface."""
from pathlib import Path
import json
from threading import Event
from types import SimpleNamespace as NS
import unittest

import numpy as np
from PIL import Image

from core.inventory_matcher_adapter import InventoryMatcherAdapter, _InventoryScan
from core.inventory_navigation import InventoryNavigation, PreparedInventory, ITEM_SCAN_PROFILES
from core.inventory_scroll_recovery import UnmatchedPageShift, rejoin
from core.scan_context import ScanContext
from core.scanner_session import ScannerError

REGIONS = Path(__file__).resolve().parents[1]/"assets/recognition/v1/regions"
CASES = ((774,186,33.08),(735,53,33.87))


class ListSurface:
    """A frame source, not a mock of slot order. The card centre independently encodes its ID."""
    def __init__(self, case, profile="presents", repeated=False):
        self.jump, self.alias, self.residual = case
        self.at = 0
        self.deltas = []
        self.repeated = repeated
        self.cancel = Event()
        self.source = "equipment" if profile == "equipment" else "item"
        nav = self.nav = object.__new__(InventoryNavigation)
        nav.capture, nav.trace = self, []
        nav.regions = json.loads((REGIONS/"inventory_navigation_f10_regions.json").read_bytes())
        slots = [dict(cx=(750+105*c)/1280, cy=(204.5+98.4*r)/720,
                      x1=(700+105*c)/1280,x2=(800+105*c)/1280,
                      y1=(158.5+98.4*r)/720,y2=(250.5+98.4*r)/720)
                 for r in range(5 if self.source=="equipment" else 4) for c in range(5)]
        nav.detail_recognizer = NS(classify=lambda f:self.source,
                                   regions={"sources":{self.source:{"grid_slots":slots}}})
        nav._scan_slots = {self.source:slots}
        nav._grid_heights = {self.source:720}
        nav._wheel_sources = {self.source}
        nav.settled_after = lambda *a:(self.draw(),None)
        orig = nav.measure_shift
        def measured(a,b,s,expected=None):
            if self.at == self.jump and len(self.deltas)==1:
                return self.alias/720,self.residual
            return orig(a,b,s,expected)
        nav.measure_shift = measured
        self.adapter = object.__new__(InventoryMatcherAdapter)
        self.adapter.navigation = nav
        self.adapter.capture = self
        self.adapter._read_slot = self.record
        self.scan = _InventoryScan(self.draw(),(1280,720),ScanContext.of({"inventory_scan_profile":profile}),
            slots,source_kind=self.source,prepared=PreparedInventory(self.source,profile,True,True))
        self.scan.gutter_calibration = self.adapter._gutter_phase(self.scan,0)
        self.visits=[]

    def draw(self):
        arr=np.zeros((720,1280,3),dtype=np.uint8)
        # The gutter detector reports the first card pixel two pixels after the grey strip.
        bottom=690 if self.source=="equipment" else 610
        for r in range(13):
            y=round(158.5+98.4*r)-self.at
            if y+92<150 or y>=bottom:
                continue
            arr[max(150,y-6):max(150,y-2),700:1220]=204
            for c in range(5):
                i=r*5+c
                if i>=61:
                    continue
                x=700+105*c
                rng=np.random.default_rng(i)
                tile=rng.integers(35,180,(12,13,3),dtype=np.uint8).repeat(8,0).repeat(8,1)[:92,:100]
                tile[40:52,45:55]=i+1
                ya,yb=max(150,y),min(bottom,y+92)
                arr[ya:yb,x:x+100]=tile[ya-y:yb-y]
        top=158+round(self.at*0.34)
        arr[150:690,1242:1245]=230
        arr[top:top+(192 if self.source=="equipment" else 165),1242:1245]=(132,150,163)
        return Image.fromarray(arr)

    def record(self,scan,index,position,slots,crop,cancel,**kw):
        value=crop.getpixel((crop.width//2,crop.height//2))[0]
        if value:
            self.visits.append((index,value-1))
        return None

    def scroll(self,target,delta):
        self.deltas.append(delta)
        if delta<0:
            self.at=min(831,self.at+(self.jump if len(self.deltas)==1 or self.repeated else 226))
        else:
            self.at=max(0,self.at-round(self.jump*delta/30))

    def wait_stable(self,*a,**kw):
        return self.draw()

    def read(self,page):
        self.adapter._read_page(self.scan,page,self.cancel,lambda *a:None)

    def advance(self):
        return self.adapter._advance_page(self.scan,self.cancel)

    def close(self):
        self.scan.frame.close()
        for im in self.scan.seen_crops.values():
            im.close()


class RejoinTests(unittest.TestCase):
    def surface(self,*a,**kw):
        s=ListSurface(*a,**kw)
        self.addCleanup(s.close)
        return s

    def test_recorded_overshoots_complete_without_missing_or_duplicate_cards(self):
        for case in CASES:
            with self.subTest(case=case):
                s=self.surface(case)
                for page in range(14):
                    s.read(page)
                    if page==0:
                        self.assertEqual(s.scan.read_until,19)
                    if not s.advance():
                        break
                expected=list(range(61))
                self.assertTrue(s.scan.coverage_complete)
                self.assertEqual(s.visits,list(zip(expected,expected)))
                self.assertEqual(len(set(i//5 for i,v in s.visits)),13)
                self.assertEqual(s.deltas[-2:],[-30,-30])
                self.assertTrue(any(x.get("first_unread")==20 for x in s.nav.trace))
                self.assertEqual(s.nav.trace[1]["residual"],case[2])

    def test_all_profile_paths_have_the_same_rejoin(self):
        for profile in sorted(set(ITEM_SCAN_PROFILES)|{"equipment"}):
            with self.subTest(profile=profile):
                s=self.surface(CASES[0],profile)
                s.read(0)
                self.assertTrue(s.advance())
                s.read(1)
                first=25 if profile=="equipment" else 20
                self.assertEqual(s.visits[first],(first,first))

    def test_stationary_reverse_stops_and_does_not_commit_new_slots(self):
        s=self.surface(CASES[0])
        s.read(0)
        old=s.scroll
        s.scroll=lambda t,d:old(t,d) if d<0 else s.deltas.append(d)
        with self.assertRaises(UnmatchedPageShift):
            s.advance()
        self.assertEqual(len(s.deltas),2)
        self.assertEqual(s.scan.read_until,19)
        self.assertFalse(s.scan.coverage_complete)

    def test_unknown_handle_and_wrong_page_do_not_move_back(self):
        for mode in ("bar","page"):
            with self.subTest(mode=mode):
                s=self.surface(CASES[1])
                s.read(0)
                if mode=="bar":
                    s.scan.frame.paste("white",(1242,150,1245,610))
                else:
                    s.nav.detail_recognizer.classify=lambda f:"other"
                with self.assertRaises(ScannerError):
                    s.advance()
                self.assertEqual(s.deltas,[-30])

    def test_stop_if_the_reseen_art_disagrees(self):
        s=self.surface(CASES[0])
        s.read(0)
        for crop in s.scan.seen_crops.values():
            crop.paste("black",(0,0,crop.width,crop.height))
        with self.assertRaisesRegex(ScannerError,"re-seen tiles"):
            s.advance()
        self.assertEqual(len(s.visits),20)

    def test_cancel_before_reverse(self):
        s=self.surface(CASES[1])
        s.read(0)
        s.at=735
        s.cancel.set()
        with self.assertRaises(ScannerError) as exc:
            rejoin(s.nav,s.scan,s.cancel,UnmatchedPageShift("wheel",33.87))
        self.assertEqual(exc.exception.code,"cancelled")
        self.assertEqual(s.deltas,[])


    def test_repeated_overshoots_before_list_end(self):
        for case in CASES:
            with self.subTest(case=case):
                s=self.surface(case,repeated=True)
                for page in range(15):
                    s.read(page)
                    if not s.advance():
                        break
                self.assertTrue(s.scan.coverage_complete)
                self.assertEqual(s.visits,[(i,i) for i in range(61)])
                self.assertGreater(sum("first_unread" in row for row in s.nav.trace),1)

    def test_fresh_frame_already_has_overlap_no_reverse(self):
        s=self.surface(CASES[0])
        s.read(0)
        settled=s.nav.settled_after
        def settle(*a):
            if s.nav.trace[-1].get("residual"):
                s.at=226
            return settled(*a)
        s.nav.settled_after=settle
        self.assertTrue(s.advance())
        self.assertEqual(s.deltas,[-30])
        s.read(1)
        self.assertEqual(s.visits[20],(20,20))

    def test_equipment_drag_not_just_wheel(self):
        s=self.surface(CASES[0],"equipment")
        s.nav._wheel_sources.clear()
        s.nav.regions["scroll_track"]=dict(x=.975,start_y=.75)
        def drag(*args):
            s.deltas.append("drag")
            s.at=s.jump
        s.drag_path=drag
        s.read(0)
        self.assertTrue(s.advance())
        s.read(1)
        self.assertEqual(s.deltas[0],"drag")
        self.assertEqual(s.visits[25],(25,25))

    def test_disturbed_list_without_overshoot_is_not_rewound(self):
        s=self.surface(CASES[1])
        s.read(0)
        s.at=120
        s.nav.measure_shift=lambda *args:(53/720,33.87)
        with self.assertRaises(UnmatchedPageShift):
            rejoin(s.nav,s.scan,s.cancel,UnmatchedPageShift("wheel",33.87))
        self.assertEqual(s.deltas,[])

    def test_ordinary_motion_and_tail_do_not_request_recovery(self):
        s=self.surface(CASES[1])
        s.jump=226
        s.alias=226
        s.residual=4.03
        for page in range(10):
            s.read(page)
            if not s.advance():
                break
        self.assertTrue(s.scan.coverage_complete)
        self.assertEqual(s.visits,[(i,i) for i in range(61)])
        self.assertEqual(s.deltas,[-30]*6)
        self.assertFalse(any('rejoin' in row for row in s.nav.trace))


    def test_repetitive_icons_cannot_hide_a_large_move(self):
        # Residual passes the standard 20 ceiling but the handle moved multiple rows farther.
        s=self.surface((536,142,14.05),"tech_notes")
        s.read(0)
        self.assertTrue(s.advance())
        self.assertTrue(any(t.get("rejoin_alias") for t in s.nav.trace))
        self.assertTrue(any(d>0 for d in s.deltas))
        s.read(1)
        self.assertEqual(s.visits[20],(20,20))

    def test_changed_window_during_recovery_does_not_send_a_correction(self):
        s=self.surface(CASES[0])
        s.read(0)
        s.nav.settled_after=lambda *a:(Image.new("RGB",(1279,720)),None)
        with self.assertRaises(ScannerError) as exc:
            rejoin(s.nav,s.scan,s.cancel,UnmatchedPageShift("wheel",33.08))
        self.assertEqual(exc.exception.code,"input_geometry_changed")
        self.assertEqual(s.deltas,[])
