from threading import Event
import unittest
from PIL import Image,ImageDraw
from core.inventory_clean_capture import capture_clean_page
from test_inventory_clean_capture import Port

class TopRowTests(unittest.TestCase):
    def test_rightmost_top_card_can_clean_all_rows_and_restore_original(self):
        slots={}
        for i in range(25):
            row,col=divmod(i,5)
            slots[i]=dict(x1=col/5,x2=(col+1)/5,y1=row/5,y2=(row+1)/5,cx=(col+.5)/5,cy=(row+.5)/5)
        class Grid(Port):
            def frame(self):
                frame=Image.new("RGB",(100,100))
                draw=ImageDraw.Draw(frame)
                for i in slots:
                    row,col=divmod(i,5)
                    draw.rectangle((col*20,row*20,col*20+19,row*20+19),fill=(40+i,80,120),
                                   outline="yellow" if i==self.current else (40+i,80,120),width=2)
                frame.info["selection"]=self.current
                return frame
        for original in (0,4,21,24):
            with self.subTest(original=original):
                port=Grid(original)
                with port.frame() as frame:
                    result=capture_clean_page(port,{},Event(),frame,"equipment",slots,occupied=lambda _:True)
                try:
                    self.assertEqual(4,result.anchor)
                    self.assertEqual(original,port.current)
                    self.assertEqual(set(slots),set(result.crops))
                    for i,crop in result.crops.items():
                        self.assertEqual([(400,(40+i,80,120))],crop.getcolors())
                finally:
                    result.close()
