"""Bounded italic nuisance family, generated only from the pinned font.

Same family budget for every competitor. Existing score/margin and all
structural quarantines inherited unchanged. No image fitting or learning.
"""
from PIL import Image,ImageFont,ImageDraw,ImageFilter
from .separated_count import SeparatedCount
from core.recognition_synth import GLYPH_INK,ink_map

SHEARS=(0.0,0.1,0.2,0.3,0.4)
EMS=(19,20,21)


def render_ink(font_path,em,text,shear):
    # Renderer parameters fixed before evaluating this family on any PNG.
    ss=4;font=ImageFont.truetype(str(font_path),em*ss)
    box=font.getbbox(text);w,h=box[2]-box[0],box[3]-box[1];pad=ss*4+round(h*abs(shear))
    mask=Image.new('L',(w+2*pad,h+2*pad),0)
    ImageDraw.Draw(mask).text((pad-box[0],pad-box[1]),text,font=font,fill=255)
    lean=mask.transform(mask.size,Image.Transform.AFFINE,(1,shear,-shear*(pad+h),0,1,0),Image.Resampling.BILINEAR)
    thick=lean.filter(ImageFilter.MaxFilter(5))
    rgb=Image.new('RGB',thick.size,(232,232,232));rgb.paste(GLYPH_INK,(0,0,thick.width,thick.height),thick)
    small=rgb.resize((thick.width//ss,thick.height//ss),Image.Resampling.BOX)
    ink=ink_map(small)
    for im in (mask,lean,thick,rgb,small):im.close()
    box=ink.point(lambda v:255 if v>51 else 0).getbbox()
    if box:
        result=ink.crop(box);ink.close();return result
    return ink


class ProceduralReader(SeparatedCount):
    def __init__(self,font_path):
        variants={(em,shear):{char:render_ink(font_path,em,char,shear) for char in 'x0123456789K'}
                  for em in EMS for shear in SHEARS}
        super().__init__(variants)
        for glyphs in variants.values():
            for image in glyphs.values():image.close()

    def read(self,crop):
        result=super().read(crop)
        result['source']='isolated_procedural_italic_family_evidence'
        return result
