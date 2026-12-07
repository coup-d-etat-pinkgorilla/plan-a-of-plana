"""Font metrics, wrapping, placement and ink from the reviewed Korean name renderer."""


import math
import struct
from hashlib import sha256
from pathlib import Path
from PIL import Image, ImageChops, ImageFont


def f32(value):
    value=float(value)
    if not math.isfinite(value) or abs(value)>1_000_000:
        raise ValueError('Finite UI coordinate domain |x|<=1,000,000 required')
    return struct.unpack('<f',struct.pack('<f',value))[0]


def position_round(value):
    """RVA13920: preserve float32 +/-0.5 before floor/ceil, exact half-even."""
    x=f32(value)
    integral=math.trunc(x)
    fraction=x-integral
    if x<0:
        if fraction==-0.5:
            result=integral-1 if integral & 1 else integral
        else:
            result=math.ceil(f32(x-0.5))
        return -0.0 if result==0 else float(result)
    if fraction==0.5:
        return float(integral+1 if integral & 1 else integral)
    return float(math.floor(f32(x+0.5)))


SPACE = {' ', '\u2009', '\u200a', '\u200b'}


def _end_line(s):
    return s[:-1]+'\n' if len(s)>1 and s[-1] in SPACE else s+'\n'


def _plain(text):
    if not text or len(text)>512: raise ValueError('bounded nonempty name required')
    for c in text:
        n=ord(c)
        if c in '[]' or n>65535 or 0xd800<=n<=0xdfff or (n<32 and c!='\n'):
            raise ValueError('unsupported control, markup or non-BMP text')
        if n>0x2fff and not 0xac00<=n<=0xd7af:
            raise ValueError('non-Hangul CJK character-wrap branch outside this contract')


def wrap_plain(text, advances104, *, scale, width, height, spacing_x, spacing_y, wrap_characters):
    _plain(text)
    if not isinstance(wrap_characters,str):raise ValueError('explicit WrapCharacters string required')
    if not 0<scale<=1 or width<=0 or height<=0:raise ValueError('invalid layout inputs')
    sx=f32(f32(spacing_x)*scale)
    line_h=f32(f32(104+spacing_y)*scale)
    cap=math.floor(f32(f32(min(1000000,f32(height/line_h)))+f32(0.01))) if line_h>=1 else 0
    def step(ch):
        a=advances104.get(ch)
        if type(a) is not int or a<=0 or a>10000:raise ValueError('positive base104 integer advances required')
        # GetGlyphWidth: advance*fontScale*pixelDensity (density=1).
        v=f32(f32(f32(a)*scale)+sx)
        if v<=0:raise ValueError('nonpositive advance+spacing unsupported')
        return v
    if cap<1:return {'fits':False,'reason':'height','line_capacity':cap}
    start=i=0;line=1;first_word=True;used=f32(0);out=''
    while i<len(text):
        c=text[i]
        if c=='\n':
            if line==cap:return {'fits':False,'reason':'explicit_newline_height','line_capacity':cap}
            out+=text[start:i+1];start=i+1;used=f32(0);line+=1;first_word=True;i+=1;continue
        whitespace=c in SPACE;new_first=first_word
        increment=step(c);used=f32(used+increment)
        if whitespace and start<i:
            end=i if line==cap and used>=width else i+1
            out+=text[start:end];start=i+1;new_first=False
        overflow=used>width
        if i+1<len(text) and text[i+1] in wrap_characters:
            overflow=overflow or f32(step(text[i+1])+used)>width
        if overflow:
            if not first_word and line!=cap:
                while start<len(text) and text[start] in SPACE:start+=1
                i=start;used=f32(0);line+=1;first_word=True;out=_end_line(out);continue
            if not whitespace:
                # Source marks forced non-CJK word split false; ShrinkContent retries.
                return {'fits':False,'reason':'word_split_or_last_line_overflow','line_capacity':cap}
            if line==cap:return {'fits':False,'reason':'line_capacity','line_capacity':cap}
            out+=text[start:i] if start<i else ''
            out=_end_line(out);line+=1;start=i+1;used=f32(0);new_first=True
        first_word=new_first;i+=1
    out+=text[start:]
    return {'fits':True,'text':out,'line_capacity':cap,'line_count':line,'line_height':line_h,'spacing_x':sx}


def select_name(text, advances104, *, role, wrap_characters):
    if role=='item_name':width,height,sx,sy=964,145,-5,5
    elif role=='equipment_name':width,height,sx,sy=932,128,-2,0
    else:raise ValueError('unsupported role')
    trials=[]
    for candidate in range(104,1,-2):
        scale=f32(candidate/104)
        result=wrap_plain(text,advances104,scale=scale,width=width,height=height,spacing_x=sx,spacing_y=sy,wrap_characters=wrap_characters)
        trials.append({'candidate':candidate,'fits':result['fits'],'reason':result.get('reason')})
        if result['fits']:
            return dict(result,candidate_size=candidate,base_font_size=104,font_scale=scale,widget_size=[width,height],trials=trials,metrics_status='SUPPLIED_INPUT_NOT_GAME_EXPECTED')
    return {'fits':False,'reason':'exhausted_supported_candidates','trials':trials}


def geometry(selected,glyphs104,probe):
    """Place successful processed text, using existing JP Calculate/Print/offset path."""
    if not selected.get('fits'):raise ValueError('successful selection required')
    scale=selected['font_scale'];spacing=selected['spacing_x'];line_h=selected['line_height']
    for k in ('minY','maxY'):
        if type(probe.get(k)) is not int:raise ValueError('integer baseline probe required')
    if probe['maxY']==0:raise ValueError('verified A fallback required')
    baseline=position_round(f32(f32(f32(f32(104-probe['maxY'])+probe['minY'])*0.5)+probe['maxY']))
    cursor=maximum=line_y=f32(0);boxes=[]
    for ch in selected['text']:
        if ch=='\n':
            maximum=max(maximum,cursor);cursor=f32(0);line_y=f32(line_y+line_h);continue
        g=glyphs104.get(ch)
        if not g or any(type(g.get(k)) is not int for k in ('advance','minX','maxX','minY','maxY')):raise ValueError('complete integer glyph metrics required')
        inc=f32(f32(g['advance']*scale)+spacing)
        next_cursor=f32(cursor+inc)
        if next_cursor>f32(selected['widget_size'][0]+0.01):raise ValueError('unexpected Print overflow')
        if ch not in SPACE:
            boxes.append({'character':ch,'bounds':[f32(cursor+f32(g['minX']*scale)),f32(f32(f32(g['minY']-baseline)*scale)-line_y),f32(cursor+f32(g['maxX']*scale)),f32(f32(f32(g['maxY']-baseline)*scale)-line_y)]})
        maximum=max(maximum,next_cursor);cursor=next_cursor
    calculated_h=math.ceil(f32(line_y+line_h));H=selected['widget_size'][1]
    delta=f32(calculated_h-H);a=f32(f32(-H*0.5)+H);b=f32(f32(-delta*0.5)+delta)
    offset=position_round(f32(b+a))
    for box in boxes:
        box['bounds'][1]=f32(box['bounds'][1]+offset);box['bounds'][3]=f32(box['bounds'][3]+offset)
    return {'baseline104':baseline,'calculated_size':[math.ceil(maximum),calculated_h],'label_offset':[0,offset],'glyph_boxes_ui_y_up':boxes,'raster_status':'EXTERNAL_APPROXIMATION_OR_VALIDATED_INPUT_REQUIRED'}


def glyph_metrics(font_path, expected_sha256, text, final_size, *, round_advance, allow_spaces=False):
    path=Path(font_path)
    if sha256(path.read_bytes()).hexdigest()!=expected_sha256:
        raise ValueError('font pin mismatch')
    if type(final_size)is not int or not 1<=final_size<=256:
        raise ValueError('bounded explicit font size required')
    if not text or any(ord(c)<32 or ord(c)>0xffff for c in text):
        raise ValueError('plain single-line BMP text required')
    font=ImageFont.truetype(str(path),final_size,layout_engine=ImageFont.Layout.BASIC)
    rows=[];masks=[]
    try:
        for char in text:
            bitmap,offset=font.getmask2(char,mode='L',anchor='ls')
            width,height=bitmap.size
            empty=width<=0 or height<=0
            if empty and not (allow_spaces and char==' '):
                raise ValueError('empty glyph outside this title-only helper')
            x,y=offset;advance=float(font.getlength(char))
            rounded=round_advance(advance)
            if type(rounded)is not int or rounded<1:
                raise ValueError('explicit integer CharacterInfo advance approximation required')
            rows.append(dict(char=char,minX=0 if empty else x,maxX=0 if empty else x+width,
                             minY=0 if empty else -(y+height),maxY=0 if empty else -y,
                             advance=rounded,freetype_advance=advance,
                             approximation='FreeType BASIC bearings and bitmap; rounded advance, not Unity CharacterInfo'))
            masks.append(None if empty else Image.frombytes('L',(width,height),bytes(bitmap)))
    except Exception:
        for mask in masks:
            if mask is not None:mask.close()
        raise
    return rows,masks


def native_ink(boxes,masks,scale):
    left=math.floor(min(b['bounds'][0] for b in boxes));top=math.ceil(max(b['bounds'][3] for b in boxes))
    right=math.ceil(max(b['bounds'][2] for b in boxes));bottom=math.floor(min(b['bounds'][1] for b in boxes))
    canvas=Image.new('L',(right-left,top-bottom))
    for glyph in boxes:
        x0,y0,x1,y1=glyph['bounds'];mask=masks[glyph['character']]
        dx=x0-left;dy=top-y1
        patch=(math.floor(dx),math.floor(dy),math.ceil(x1-left),math.ceil(top-y0))
        size=(patch[2]-patch[0],patch[3]-patch[1])
        assert min(size)>0 and mask is not None
        affine=(1/scale,0,(patch[0]-dx)/scale,0,1/scale,(patch[1]-dy)/scale)
        with mask.transform(size,Image.Transform.AFFINE,affine,Image.Resampling.BICUBIC) as rendered:
            with canvas.crop(patch) as previous,ImageChops.lighter(previous,rendered) as combined:canvas.paste(combined,patch[:2])
    return canvas,(left,top)
