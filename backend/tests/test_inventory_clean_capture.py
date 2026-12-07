from pathlib import Path
import sys,unittest
from threading import Event
from types import SimpleNamespace as NS
from PIL import Image,ImageDraw
from core.inventory_clean_capture import capture_clean_page,CleanInventoryLongImage
from core.scanner_session import ScannerError
from core.inventory_long_image import LongImageError
SLOTS={i:dict(x1=i/5,x2=(i+1)/5,y1=0,y2=1,cx=(i+.5)/5,cy=.5) for i in range(5)}
class Port:
    def __init__(self,selected=0):
        self.current=selected;self.calls=[];self.bad=False;self.moved=False
        self.recognizer=NS(selected=lambda frame,*_:frame.info['selection'])
    def frame(self):
        image=Image.new('RGB',(100,20));draw=ImageDraw.Draw(image)
        for i in range(5):draw.rectangle((i*20,0,i*20+19,19),fill=(20+i*30,40,70))
        draw.rectangle((self.current*20,0,self.current*20+19,19),outline='yellow',width=2)
        image.info['selection']=self.current
        return image
    def observe_selection(self,*args,**kwargs):return self.frame(),self.current
    def select(self,target,cancel,baseline,source,index,slots):
        self.calls.append(index)
        if not self.bad:self.current=index
        return self.frame()
    def same_grid(self,*args):return not self.moved
class Tests(unittest.TestCase):
    def test_neighbour_border_is_taken_from_second_capture_too(self):
        overlap={i:dict(x1=i*.17,x2=i*.17+.30,y1=0,y2=1,cx=i*.17+.15,cy=.5) for i in range(5)}
        class OverlapPort(Port):
            def frame(self):
                im=Image.new('RGB',(100,20),(40,60,90));d=ImageDraw.Draw(im);slot=overlap[self.current]
                d.rectangle((round(100*slot['x1']),0,round(100*slot['x2'])-1,19),outline='yellow',width=2)
                im.info['selection']=self.current;return im
        port=OverlapPort()
        with port.frame() as first:
            result=capture_clean_page(port,{},Event(),first,'equipment',overlap,occupied=lambda _:True)
        for crop in result.crops.values():self.assertNotIn((255,255,0),set(crop.getdata()))
        self.assertEqual('second_unselected',result.observations[3]);self.assertEqual(0,port.current)
        result.close()

    def test_only_adjacent_occupied_anchors_keep_legacy_path_without_clicks(self):
        overlap={i:dict(x1=i*.17,x2=i*.17+.30,y1=0,y2=1,cx=i*.17+.15,cy=.5) for i in range(5)}
        port=Port();answers=iter([True,True,False,False,False]*2)
        with port.frame() as first,self.assertRaises(ScannerError) as caught:
            capture_clean_page(port,{},Event(),first,'equipment',overlap,occupied=lambda _:next(answers))
        self.assertTrue(caught.exception.details['clean_capture_unavailable']);self.assertEqual([],port.calls)

    def test_every_slot_is_unselected_and_original_restored(self):
        for original in (0,2,4):
            port=Port(original)
            with port.frame() as first:
                result=capture_clean_page(port,{},Event(),first,'equipment',SLOTS,occupied=lambda _:True)
            self.assertEqual(4,result.anchor);self.assertEqual(original,port.current)
            self.assertEqual('second_unselected',result.observations[4])
            for i,crop in result.crops.items():
                self.assertEqual({(20+i*30,40,70)},set(crop.getdata()))
            result.close()
    def test_second_observation_restores_a_separated_original(self):
        port = Port(2)
        with port.frame() as first:
            result = capture_clean_page(port, {}, Event(), first, 'equipment', SLOTS, occupied=lambda _: True)
        self.addCleanup(result.close)
        self.assertEqual([4, 2], port.calls)
        self.assertEqual(2, port.current)
        for crop in result.crops.values():
            self.assertNotIn((255, 255, 0), set(crop.getdata()))

    def test_nearer_equipment_anchor_preserves_every_unselected_crop(self):
        for original in (0, 2, 4):
            port = Port(original)
            with port.frame() as first:
                old = capture_clean_page(port, {}, Event(), first, 'equipment', SLOTS, occupied=lambda _: True)
                port.calls.clear()
                new = capture_clean_page(port, {}, Event(), first, 'equipment', SLOTS,
                                         occupied=lambda _: True, nearby_anchor=True)
            self.addCleanup(old.close)
            self.addCleanup(new.close)
            self.assertEqual(original, port.current)
            self.assertEqual(2, abs(original-new.anchor))
            self.assertEqual([new.anchor, original], port.calls)
            self.assertEqual([v.tobytes() for _, v in sorted(old.crops.items())],
                             [v.tobytes() for _, v in sorted(new.crops.items())])

    def test_measured_identity_edges_exclude_a_near_but_overlapping_anchor(self):
        port = Port(0)
        # Slot 2's identity crop reaches slot 0. It must never become the nearby anchor.
        def box(slot, width, height):
            left = 0 if slot == SLOTS[2] else round(slot['x1']*width)
            return left, 0, round(slot['x2']*width), height
        with port.frame() as first:
            result = capture_clean_page(port, {}, Event(), first, 'equipment', SLOTS,
                                        occupied=lambda _: True, nearby_anchor=True, columns=NS(box=box))
        self.addCleanup(result.close)
        self.assertEqual(3, result.anchor)
        self.assertEqual(0, port.current)

    def test_unconfirmed_click_stops_without_extra_input(self):
        port=Port();port.bad=True
        with port.frame() as first,self.assertRaises(ScannerError):capture_clean_page(port,{},Event(),first,'equipment',SLOTS,occupied=lambda _:True)
        self.assertEqual([4],port.calls)
    def test_changed_page_stops_without_cleanup_click(self):
        port=Port();port.moved=True
        with port.frame() as first,self.assertRaises(ScannerError):capture_clean_page(port,{},Event(),first,'equipment',SLOTS,occupied=lambda _:True)
        self.assertEqual([4],port.calls)
    def test_cancel_and_single_occupied_never_click(self):
        for cancelled in (True,False):
            port=Port();event=Event()
            if cancelled:event.set()
            with port.frame() as first,self.assertRaises(ScannerError):capture_clean_page(port,{},event,first,'equipment',SLOTS,occupied=lambda _:False)
            self.assertEqual([],port.calls)
    def test_one_occupied_slot_is_not_moved_to_a_blank(self):
        port=Port();answers=iter([True,False,False,False,False])
        with port.frame() as first,self.assertRaises(ScannerError):capture_clean_page(port,{},Event(),first,'equipment',SLOTS,occupied=lambda _:next(answers))
        self.assertEqual([],port.calls)
    def test_empty_page_does_not_require_a_selected_slot(self):
        port=Port()
        port.observe_selection=lambda *_a,**_k: self.fail('empty inventory must keep legacy path without observing selection')
        with port.frame() as first,self.assertRaises(ScannerError) as caught:
            capture_clean_page(port,{},Event(),first,'equipment',SLOTS,occupied=lambda _:False)
        self.assertTrue(caught.exception.details['clean_capture_unavailable'])
        self.assertEqual([],port.calls)
    def test_second_selection_failure_publishes_no_partial_page(self):
        class FailedSecond(Port):
            def select(self,*args):
                if self.calls:self.bad=True
                return super().select(*args)
        port=FailedSecond()
        with port.frame() as first,self.assertRaises(ScannerError):capture_clean_page(port,{},Event(),first,'equipment',SLOTS,occupied=lambda _:True)
        self.assertEqual([4,0],port.calls)
    def test_sealed_crops_are_exact_and_first_observation_wins(self):
        port=Port()
        with port.frame() as first:
            result=capture_clean_page(port,{},Event(),first,'equipment',SLOTS,occupied=lambda _:True)
            bank=CleanInventoryLongImage();bank.add(first,SLOTS,page=0,crops=result.crops)
            bank.add(first,SLOTS,page=1);bank.seal()
            for i in SLOTS:
                with bank.crop(i) as crop:self.assertEqual(result.crops[i].tobytes(),crop.tobytes())
            self.assertEqual(0,bank.origins[4][0]);bank.close();result.close()
    def test_memory_and_geometry_limits_remain(self):
        port=Port()
        with port.frame() as first:
            with self.assertRaises(LongImageError):CleanInventoryLongImage(max_pixels=10).add(first,SLOTS,page=0)
            with self.assertRaises(LongImageError):CleanInventoryLongImage().add(first,{k:v for k,v in SLOTS.items() if k!=3},page=0)
    def test_overlapping_source_rois_do_not_overwrite_clean_slot_pixels(self):
        with Image.new('RGB',(100,20)) as frame:
            visible={i:dict(x1=i*.15,x2=i*.15+.3,y1=0,y2=1) for i in range(5)}
            crops={i:Image.new('RGB',(30,20),(i*40,20,30)) for i in range(5)}
            bank=CleanInventoryLongImage();bank.add(frame,visible,page=0,crops=crops)
            for i in visible:
                with bank.crop(i) as im:self.assertEqual(crops[i].tobytes(),im.tobytes())
            bank.close()
            for im in crops.values():im.close()
    def test_changed_crop_size_rejected_without_adding_row(self):
        with Image.new('RGB',(100,20)) as frame:
            crops={i:Image.new('RGB',(19 if i==4 else 20,20)) for i in range(5)}
            bank=CleanInventoryLongImage()
            with self.assertRaises(LongImageError):bank.add(frame,SLOTS,page=0,crops=crops)
            self.assertEqual([],bank.rows);self.assertEqual({},bank.boxes)
            for im in crops.values():im.close()
if __name__=='__main__':unittest.main(verbosity=2)
