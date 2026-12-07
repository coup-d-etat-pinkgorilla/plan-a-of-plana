"""Fixed raster grid experiment. No captured glyphs, quantity priors or labels."""
from collections import OrderedDict
from PIL import Image,ImageFont,ImageDraw,ImageFilter
from .batch_lattice import BatchLatticeReader
from .procedural_reader import render_ink,EMS,SHEARS
from .separated_count import SeparatedCount
from core.recognition_synth import GLYPH_INK,ink_map

PHASES=((0,0),(0,2),(2,0),(2,2))  # high-resolution units; 0 and 0.5 native pixel

def grid_ink(font_path,em,text,shear,phase):
    ss=4;font=ImageFont.truetype(str(font_path),em*ss)
    box=font.getbbox(text);w,h=box[2]-box[0],box[3]-box[1]
    pad=4*ss+round(h*abs(shear));px,py=phase
    width=((w+2*pad+ss+3)//4)*4
    height=((h+2*pad+ss+3)//4)*4
    mask=Image.new('L',(width,height),0)
    ImageDraw.Draw(mask).text((pad-box[0]+px,pad-box[1]+py),text,font=font,fill=255)
    lean=mask.transform(mask.size,Image.Transform.AFFINE,(1,shear,-shear*(pad+h+py),0,1,0),Image.Resampling.BILINEAR)
    thick=lean.filter(ImageFilter.MaxFilter(5))
    rgb=Image.new('RGB',thick.size,(232,232,232));rgb.paste(GLYPH_INK,(0,0,thick.width,thick.height),thick)
    small=rgb.resize((width//ss,height//ss),Image.Resampling.BOX)
    ink=ink_map(small)
    for im in (mask,lean,thick,rgb,small):im.close()
    box=ink.point(lambda v:255 if v>51 else 0).getbbox()
    if box:
        result=ink.crop(box);ink.close();return result
    return ink

class GridPhaseReader(BatchLatticeReader):
    def __init__(self,font_path):
        variants={}
        for em in EMS:
            for shear in SHEARS:
                variants[(em,shear,'legacy')]={c:render_ink(font_path,em,c,shear) for c in 'x0123456789K'}
                for phase in PHASES:
                    variants[(em,shear,phase)]={c:grid_ink(font_path,em,c,shear,phase) for c in 'x0123456789K'}
        SeparatedCount.__init__(self,variants)
        self._results=OrderedDict()
        for glyphs in variants.values():
            for im in glyphs.values():im.close()

    def _read_uncached(self,crop):
        result=super()._read_uncached(crop)
        result['source']='isolated_grid_phase_family'
        return result
