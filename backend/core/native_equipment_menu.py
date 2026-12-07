"""Generate the registered equipment menu badge and level sheets from installed art."""
from contextlib import ExitStack
from core.native_art_identity import matches_png
from hashlib import sha256
from io import BytesIO
import json

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from core.inventory_quantity_reader.rtl_private_font import private_font, raster

from core.native_equipment_projection import Badge
from core.native_inventory_label_layout import native_ink
from core.native_inventory_name_scene import outline8
from core.native_potential_art import art_layer
from core.student_equipment_card_tier import ASSET as CARDS, SIZES
from core.student_equipment_tier_sheet import ASSET as TIERS, LAYOUT


RECIPE = 'native-equipment-menu-v1'
PIN = 'cfed08b99331d778449521a8cb7914f904911ebadf05ed0d9969f902efb45929'
BOLD = 'f490194d9bf161f70076d01c9fb0a24d0019a324102de46c5fef579188ee96e6'
PUBLIC_MEDIUM = 'da6fc2e29f3fdc1f25a1f94e18549040acef06ac8d7d9dc373e0f6eabbcae8da'
SPRITES = ('Common_Bg_Raius20px', 'Common_Line_Raius20px')
CANVAS = ((117,55), (116,57), (115,58))


def fallback(slot, tier):
    return f'templates/student_equipment/menu/equip{slot}/equip{slot}_T{tier}.png'


FALLBACKS = {fallback(s,t):f'{s}:T{t}' for s in range(1,5) for t in range(1,3 if s==4 else 11)}


def registered(row):
    name = row['path']
    if row.get('scan_kind') != 'student':
        return False
    if name in FALLBACKS:
        return (row.get('purpose') == 'student-equipment-menu-tier-template'
                and row.get('equipment_value') == FALLBACKS[name] and row.get('source_path') == TIERS)
    return (name == TIERS and row.get('purpose') == 'student-equipment-generated-tier-sheet'
            or name == CARDS and row.get('purpose') == 'student-equipment-generated-card-glyphs')


def _png(image):
    with BytesIO() as buf:
        image.save(buf, 'PNG')
        return buf.getvalue()


def _scene(spec, sprites, masks, stack):
    size = tuple(spec['size'])
    label = spec['layers'][-1]
    with Image.new('RGBA', size, 'white') as scene, Image.new('RGBA', size, 'white') as clean:
        for layer in spec['layers'][:-1]:
            with art_layer(layer, sprites) as art:
                scene.alpha_composite(art)
        with native_ink(label['boxes'], masks, 1)[0] as ink:
            text, _ = outline8(ink, glyph_rgb=label['glyph'][:3], effect_rgba=label['effect'],
                               final_alpha=label['glyph'][3], distance=label['distance'])
        with text, text.transform(size, Image.Transform.AFFINE, label['affine'], Image.Resampling.BICUBIC) as glyph:
            scene.alpha_composite(glyph)
            clean.alpha_composite(glyph)
        with clean.convert('RGB') as rgb:
            tile = stack.enter_context(rgb.crop(label['crop']))
        return stack.enter_context(scene.convert('L')), tile


def _planes(gray, label, masks, size):
    base = np.array(gray)
    ink = np.zeros_like(base)
    x,y,r,b = label['crop']
    ink[y:b,x:r] = 255-base[y:b,x:r]
    base[y:b,x:r] = 255
    def resized(array):
        with Image.fromarray(array) as im, im.resize(size, Image.Resampling.BILINEAR) as result:
            return np.array(result)
    planes = []
    for entry in label['boxes']:
        with ExitStack() as stack:
            selected = {c:mask if c==entry['character'] else stack.enter_context(Image.new('L',mask.size))
                        for c,mask in masks.items()}
            with native_ink(label['boxes'], selected, 1)[0] as canvas:
                projected = canvas.transform(gray.size, Image.Transform.AFFINE, label['affine'], Image.Resampling.BICUBIC)
                with projected, projected.resize(size,Image.Resampling.BILINEAR) as small:
                    planes.append(np.array(small, float))
    return resized(base), resized(ink), planes


def _cards(tiles, medium):
    font = ImageFont.truetype(BytesIO(medium),30)
    with ExitStack() as stack, Image.new('RGB',(sum(w for w,h in SIZES), max(h for w,h in SIZES)),'white') as sheet:
        for digit in '0123456789':
            with Image.new('L',(40,50)) as canvas:
                ImageDraw.Draw(canvas).text((3,0),digit,fill=255,font=font)
                tiles.append(stack.enter_context(canvas.crop(canvas.getbbox())))
        if [tile.size for tile in tiles] != list(SIZES):
            return None
        x = 0
        for tile in tiles:
            sheet.paste(tile,(x,0))
            x += tile.width
        return _png(sheet)


def render(raw, bold, medium, read_sprite, checkpoint):
    # The reviewed file uses CRLF. Git may deliver the same lines with LF.
    if b'\r' not in raw:
        raw = raw.replace(b'\n', b'\r\n')
    if sha256(raw).hexdigest() != PIN:
        raise ValueError('equipment badge recipe changed')
    if not bold or sha256(bold).hexdigest() != BOLD:
        return {}
    recipe = json.loads(raw)
    with ExitStack() as stack:
        use = stack.enter_context
        sprites = {}
        for name,pin in recipe['sprites'].items():
            data = read_sprite(name)
            if not matches_png(data, pin):
                return {}
            with Image.open(BytesIO(data)) as sprite:
                sprites[name] = use(sprite.convert('RGBA'))
        dc = use(private_font(bold,BOLD,em=54,italic=True))
        masks = {c:use(raster(*dc,c,54)[1]) for c in 'T0123456789'}
        planes, raw_scenes, captions = {}, {}, {}
        for key,spec in recipe['scenes'].items():
            checkpoint()
            gray, caption = _scene(spec,sprites,masks,stack)
            slot = int(key[0])
            if slot == 4:
                raw_scenes[key] = gray
            else:
                planes[key] = _planes(gray,spec['layers'][-1],masks,CANVAS[slot-1])
                if slot == 1:
                    captions[key] = caption
        result = {}
        sheet = use(Image.new('L',(1160,496),255))
        y = 0
        for (width,_), boxes in LAYOUT.items():
            for slot,(left,top,right,bottom) in enumerate(boxes,1):
                checkpoint()
                size = right-left, bottom-top
                count = 2 if slot==4 else 10
                for col in range(count + int(width==1280 and slot<=3)):
                    tier = min(count,col+1)
                    if slot==4:
                        tile = raw_scenes[f'{slot}:T{tier}@{width}'].copy()
                    else:
                        group = f'{slot}-{len(str(tier))+1}char'
                        data = planes[f'{slot}:T{tier}@2560']
                        badge = Badge(*data,CANVAS[slot-1],size,recipe['style'][group])
                        samples = badge.draw(recipe['camera' if col==count else 'native'][group])
                        tile = Image.fromarray(np.uint8(np.clip(np.rint(samples),0,255)))
                    with tile:
                        sheet.paste(tile,(col*size[0],y))
                        if col==count or width==2560 and (slot==4 or tier!=10):
                            result[fallback(slot,tier)] = _png(tile)
                y += size[1]
        result[TIERS] = _png(sheet)
        if medium and sha256(medium).hexdigest() == PUBLIC_MEDIUM:
            cards = _cards([captions[f'1:T{t}@2560'] for t in range(1,11)],medium)
            if cards:
                result[CARDS] = cards
        return result
