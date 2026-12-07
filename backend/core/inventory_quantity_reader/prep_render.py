from PIL import Image,ImageFont,ImageDraw,ImageFilter
from .exact_primitives import max_filter5
from core.recognition_synth import GLYPH_INK
from .init_pixels import ink_map,bbox51
from .separated_count import upright
from .init_pixels import tight

def render_ink(font_path,em,text,shear,font=None):
    # Renderer parameters fixed before evaluating this family on any PNG.
    ss=4
    if font is None:font=ImageFont.truetype(str(font_path),em*ss)
    box=font.getbbox(text);w,h=box[2]-box[0],box[3]-box[1];pad=ss*4+round(h*abs(shear))
    mask=Image.new('L',(w+2*pad,h+2*pad),0)
    ImageDraw.Draw(mask).text((pad-box[0],pad-box[1]),text,font=font,fill=255)
    lean=mask.transform(mask.size,Image.Transform.AFFINE,(1,shear,-shear*(pad+h),0,1,0),Image.Resampling.BILINEAR)
    thick=max_filter5(lean)
    rgb=Image.new('RGB',thick.size,(232,232,232));rgb.paste(GLYPH_INK,(0,0,thick.width,thick.height),thick)
    small=rgb.resize((thick.width//ss,thick.height//ss),Image.Resampling.BOX)
    ink=ink_map(small)
    for im in (mask,lean,thick,rgb,small):im.close()
    box=bbox51(ink)
    if box:
        result=ink.crop(box);ink.close();return result
    return ink

def grid_ink(font_path,em,text,shear,phase,font=None):
    ss=4
    if font is None:font=ImageFont.truetype(str(font_path),em*ss)
    box=font.getbbox(text);w,h=box[2]-box[0],box[3]-box[1]
    pad=4*ss+round(h*abs(shear));px,py=phase
    width=((w+2*pad+ss+3)//4)*4
    height=((h+2*pad+ss+3)//4)*4
    mask=Image.new('L',(width,height),0)
    ImageDraw.Draw(mask).text((pad-box[0]+px,pad-box[1]+py),text,font=font,fill=255)
    lean=mask.transform(mask.size,Image.Transform.AFFINE,(1,shear,-shear*(pad+h+py),0,1,0),Image.Resampling.BILINEAR)
    thick=max_filter5(lean)
    rgb=Image.new('RGB',thick.size,(232,232,232));rgb.paste(GLYPH_INK,(0,0,thick.width,thick.height),thick)
    small=rgb.resize((width//ss,height//ss),Image.Resampling.BOX)
    ink=ink_map(small)
    for im in (mask,lean,thick,rgb,small):im.close()
    box=bbox51(ink)
    if box:
        result=ink.crop(box);ink.close();return result
    return ink

def init_refs(self,seed_candidates):
        self.references={}
        self.max_height=max(im.height for variant in seed_candidates.values() for im in variant.values())
        for variant in seed_candidates.values():
            for char,ink in variant.items():
                with upright(ink) as normalized:
                    reference=tight(normalized)
                if reference is None:raise ValueError('empty seed')
                self.references.setdefault(char,[]).append(reference)
        self.x_heights=sorted({im.height for im in self.references['x']})
        self.prefix_budget=round(2.25*max(im.width for im in self.references['x']))+2
        self.max_width=1.25*max(im.width for refs in self.references.values() for im in refs)
        widths=sorted(im.width for char,refs in self.references.items() if char!='K' for im in refs)
        self.nominal_width=widths[len(widths)//2]
