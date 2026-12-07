"""Selection-free acquisition: select elsewhere, never repair drawn digits.

The port is the existing verified detail-selection API.
Each saved slot is one complete, unselected observation, never a pixel blend.
"""
from dataclasses import dataclass,field
from time import monotonic
from PIL import Image
from core.scanner_matching import ratio_crop,image_has_visible_content
from core.scanner_session import ScannerError
from core.inventory_long_image import InventoryLongImage,LongImageError

class _CleanSelection:
    """One clean-page transaction's single-use verified observation, never a cache."""
    def __init__(self,port,target,cancel,source,slots,*,clock=monotonic):
        self.port,self.target,self.cancel,self.source,self.slots=port,target,cancel,source,slots
        self.clock=clock;self.proof=None

    def token(self):
        read=getattr(getattr(self.port,'capture',None),'selection_input_token',None)
        return read() if callable(read) else None

    def remember(self,frame,selected,before_token):
        token=self.token()
        self.proof=(frame,frame.size,selected,self.clock(),token,dict(self.target),[dict(s) for s in self.slots]) if token is not None and token==before_token else None

    def observe(self,baseline):
        self.proof=None
        before_token=self.token()
        frame,selected=self.port.observe_selection(self.target,self.cancel,baseline,self.source,slots=self.slots)
        try:self.remember(frame,selected,before_token)
        except BaseException:frame.close();raise
        return frame,selected

    def select(self,baseline,index):
        proof,self.proof=self.proof,None  # Consumed even when stale or an input raises.
        if self.cancel.is_set():raise ScannerError('cancelled','clean selection cancelled')
        before_token=self.token()
        click=getattr(self.port,'_click_until',None)
        fresh=(proof is not None and proof[0] is baseline and proof[1]==baseline.size
               and 0<=self.clock()-proof[3]<=.05 and proof[4] is not None
               and proof[4]==before_token and proof[5]==dict(self.target)
               and proof[6]==self.slots and type(proof[2]) is int and 0<=proof[2]<len(self.slots)
               and callable(click))
        if fresh:
            frame=(baseline.copy() if proof[2]==index else
                   click(self.target,self.cancel,baseline,self.source,index,proof[2],self.slots))
        else:
            frame=self.port.select(self.target,self.cancel,baseline,self.source,index,self.slots)
        try:self.remember(frame,index,before_token)  # Both existing paths verify the resulting selection.
        except BaseException:frame.close();raise
        return frame

    def close(self):
        self.proof=None

@dataclass
class CleanPage:
    frame: Image.Image
    crops: dict
    observations: dict
    anchor: int
    original: int
    # R-90: each slot's identity crop (measured columns), from the same unselected capture as its crop.
    identity_crops: dict = field(default_factory=dict)
    def close(self):
        self.frame.close()
        for image in self.crops.values():image.close()
        for image in self.identity_crops.values():image.close()

def capture_clean_page(port,target,cancel,baseline,source,visible,*,occupied=image_has_visible_content,identity=None,nearby_anchor=False,columns=None):
    """identity (R-90): optional callable(frame, slot) -> that slot's identity crop of the frame."""
    indices=sorted(visible);slots=[visible[i] for i in indices]
    if not indices or any(i not in indices for row in {i//5 for i in indices} for i in range(row*5,row*5+5)):
        raise ScannerError('inventory_scroll_unverified','clean capture requires complete rows')
    frames=[];crops={};identity_crops={};success=False;selection=_CleanSelection(port,target,cancel,source,slots)
    def check():
        if cancel.is_set():raise ScannerError('cancelled','clean collection cancelled')
    def checked(frame,previous,expected,ignore):
        if (frame.size!=baseline.size or port.recognizer.selected(frame,source,slots)!=expected
                or not port.same_grid(previous,frame,source,slots,ignore)):
            raise ScannerError('inventory_detail_unconfirmed','selection-free collection unverified')
        check()
    try:
        check()
        # Empty/one-item inventories may not expose any selected card. Decide
        # whether movement is possible before demanding a visible selection.
        initial=[]
        for position,slot in enumerate(slots):
            with ratio_crop(baseline,slot) as crop:
                if occupied(crop):initial.append(position)
        if len(initial)<2:
            raise ScannerError('inventory_selection_unknown','two occupied slots required; do not click blanks',
                               details={'clean_capture_unavailable': True})
        observed,original=selection.observe(baseline)
        frames.append(observed)
        if original not in range(len(slots)):
            raise ScannerError('inventory_selection_unknown','original selection not visible')
        candidates=[]
        for position,slot in enumerate(slots):
            with ratio_crop(observed,slot) as crop:
                if occupied(crop):candidates.append(position)
        if len(candidates)<2:
            raise ScannerError('inventory_selection_unknown','two occupied slots required; do not click blanks',
                               details={'clean_capture_unavailable': True})
        # Fixed geometry order, independent of recognition scores or proposed values.
        anchor=max(candidates,key=lambda p:(slots[p]['cx'],-slots[p]['cy']))
        def intersects(a,b):
            return (max(a['x1'],b['x1']) < min(a['x2'],b['x2'])
                    and max(a['y1'],b['y1']) < min(a['y2'],b['y2']))
        bounds = slots
        if nearby_anchor and columns is not None:
            # The selection, legacy quantity crop and measured identity crop can have
            # different edges. Treat their union as occupied when checking clearance.
            width, height = observed.size
            bounds = []
            for slot in slots:
                x1, y1, x2, y2 = columns.box(slot, width, height)
                bounds.append(dict(x1=min(slot['x1'], x1/width), y1=min(slot['y1'], y1/height),
                                   x2=max(slot['x2'], x2/width), y2=max(slot['y2'], y2/height)))
        def affected_by(index):
            return {p for p, box in enumerate(bounds) if intersects(box, bounds[index])}
        if nearby_anchor and original in candidates:
            # Keep a whole card between selections. Verify even the neighbours of the
            # second crop are clear of the original border before shortening the trip.
            same_row = [p for p in candidates if p // 5 == original // 5 and abs(p-original) >= 2]
            for p in sorted(same_row, key=lambda n: abs(slots[n]['cx']-slots[original]['cx'])):
                if all(not intersects(bounds[original], bounds[q]) for q in affected_by(p)):
                    anchor = p
                    break
        affected = affected_by(anchor)
        # A neighbouring ROI can contain the selected anchor's border. Take
        # every intersecting crop from the second capture, with a distant anchor.
        # Prefer the original selection for the second observation when its border
        # cannot touch any crop we still need. That observation also verifies restoration.
        separated = [p for p in candidates
                     if all(not intersects(bounds[p], bounds[q]) for q in affected)]
        other = original if source == "equipment" and original in separated else next(iter(separated), None)
        if other is None:
            raise ScannerError('inventory_selection_unknown','separated occupied anchors required',
                               details={'clean_capture_unavailable':True})
        first=selection.select(observed,anchor);frames.append(first)
        checked(first,observed,anchor,(original,anchor))
        observations={}
        for position,index in enumerate(indices):
            if position not in affected:
                crops[index]=ratio_crop(first,slots[position]);observations[index]='first_unselected'
                if identity is not None:identity_crops[index]=identity(first,slots[position])
        check()
        second=selection.select(first,other);frames.append(second)
        checked(second,first,other,(anchor,other))
        for position in sorted(affected):
            crops[indices[position]]=ratio_crop(second,slots[position]);observations[indices[position]]='second_unselected'
            if identity is not None:identity_crops[indices[position]]=identity(second,slots[position])
        # Restore through the same verified input boundary, not a blind cleanup click.
        restored=second
        if other!=original:
            check()
            restored=selection.select(second,original);frames.append(restored)
            checked(restored,second,original,(other,original))
        result=CleanPage(restored.copy(),crops,observations,indices[anchor],indices[original],identity_crops);success=True
        return result
    finally:
        selection.close()
        for frame in frames:frame.close()
        if not success:
            for image in crops.values():image.close()
            for image in identity_crops.values():image.close()
        # An unverified transition stops input. Do not attempt blind restoration.

class CleanInventoryLongImage(InventoryLongImage):
    """Independent slot cells prevent overlapping source ROIs overwriting neighbours."""
    def add(self,frame,visible,*,page,crops=None):
        if self.image is not None:raise LongImageError('already sealed')
        for row in sorted({index//5 for index in visible}):
            indices=list(range(row*5,row*5+5))
            if indices[-1] in self.boxes:continue
            if indices[0]!=len(self.boxes) or any(i not in visible for i in indices):
                raise LongImageError('non-contiguous or incomplete row')
            boxes={i:tuple(round(frame.size[a%2]*float(visible[i][key])) for a,key in enumerate(('x1','y1','x2','y2'))) for i in indices}
            if any(not (0<=x1<x2<=frame.width and 0<=y1<y2<=frame.height) for x1,y1,x2,y2 in boxes.values()):
                raise LongImageError('slot outside frame')
            pieces=[]
            try:
                for i in indices:
                    box=boxes[i];piece=(crops[i].copy() if crops is not None else frame.crop(box))
                    pieces.append(piece)
                    if piece.size!=(box[2]-box[0],box[3]-box[1]) or piece.mode!=frame.mode:
                        raise LongImageError('slot pixels do not match source geometry')
                width=sum(p.width for p in pieces);height=max(p.height for p in pieces)
                if self.width and width!=self.width:raise LongImageError('grid width changed')
                if width*(self.height+height)>self.max_pixels:raise LongImageError('long image memory limit')
                packed=Image.new(frame.mode,(width,height));left=0
                for i,piece in zip(indices,pieces):
                    packed.paste(piece,(left,0))
                    self.boxes[i]=(left,self.height,left+piece.width,self.height+piece.height)
                    self.origins[i]=(page,boxes[i]);left+=piece.width
                self.rows.append(packed);self.width=width;self.height+=height
            finally:
                for piece in pieces:piece.close()
