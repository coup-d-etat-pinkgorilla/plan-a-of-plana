"""Recover evidence from a single plausible row band; never raise confidence."""
from copy import deepcopy
from PIL import ImageDraw
from .anchored2_grid_reader import Anchored2GridReader
from core.inventory_count_bank import count_label,STRIP
from core.recognition_synth import ink_map
from core import recognition_thresholds as rt

class BandRecoveryReader:
    def __init__(self,font_path):
        self.base=Anchored2GridReader(font_path)
        self.min_height=min(im.height for refs in self.base.references.values() for im in refs)*.8

    def read(self,crop):return self.recover(crop,self.base.read(crop))

    def recover(self,crop,result):
        if result['text'] or not (110<=crop.width<=120 and 90<=crop.height<=100):return deepcopy(result)
        ink=count_label(crop,self.base.max_height)
        if ink is None:return deepcopy(result)
        short=ink.height<self.min_height;ink.close()
        if not short:return deepcopy(result)
        x0=round(STRIP[0]*crop.width);y0=round(STRIP[1]*crop.height)
        with crop.crop((x0,y0,crop.width,crop.height)) as strip:
            with ink_map(strip) as raw:
                threshold=rt.value('inventory.count_label.ink_strong')
                rows=[sum(raw.getpixel((x,y))>threshold for x in range(raw.width))>=2 for y in range(raw.height)]
        bands=[];start=None
        for y,occupied in enumerate(rows+[False]):
            if occupied and start is None:start=y
            elif not occupied and start is not None:bands.append((start,y));start=None
        if not bands:return deepcopy(result)
        plausible=[(top,bottom) for top,bottom in bands[:-1] if self.min_height<=bottom-top<=self.base.max_height]
        if len(plausible)!=1:return deepcopy(result)
        top,bottom=plausible[0]
        with crop.copy() as masked:
            ImageDraw.Draw(masked).rectangle((x0,y0+bottom,crop.width-1,crop.height-1),fill=(255,255,255))
            recovered=self.base.read(masked)
        if not recovered['text']:return deepcopy(result)
        recovered['flags']=list(dict.fromkeys([*recovered['flags'],'lower_ink_excluded_for_band_recovery']))
        recovered.update(hypothetical_guard_pass=False,approved=False,product_eligible=False,review_required=True,
            source='isolated_single_band_review_evidence',band_recovery=dict(original_label_size=result.get('label_size'),
                selected_band=[top+y0,bottom+y0],excluded_below=bottom+y0,plausible_bands=len(plausible)))
        return recovered
