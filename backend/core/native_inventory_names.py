"""Build inventory names from local font and UI art. The recipe contains only layout and pins."""
from contextlib import ExitStack
from core.native_art_identity import matches_png
from hashlib import sha256
from io import BytesIO
import json
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageChops

from core import native_inventory_label_layout as layout
from core.inventory_quantity_reader.rtl_private_font import private_font, raster
from core.native_inventory_name_scene import nine_slice, outline8, render_name

DIRECTORY = 'templates/inventory_f9/inventory_detail_names/'
BANK = 'templates/generated/inventory/detail_name_masks.json'
RECIPE = Path(__file__).resolve().parents[1] / 'assets/recognition/spec/native-inventory-names-v1.json'
PACK = 'add8a18c70bc22d296926913ae8e908044803042feffa242587c00340871114f'
SCREENS = ((1280, 720), (1920, 1080), (2560, 1440))


@lru_cache(maxsize=1)
def recipe_data():
    raw = RECIPE.read_bytes()
    if sha256(raw).hexdigest() != '6036fe5c2974990971c27bfc9b8df9085a86d59362682d002f46c4db2b0c3c99':
        raise ValueError('inventory name recipe changed')
    return json.loads(raw)


def accepts_pin(row, size, digest):
    if (size, digest) == (row['bytes'], row['sha256']):
        return True
    return recipe_data()['alternate_pins'].get(row['path']) == [row['sha256'], size, digest]


def label_member(row):
    if row['purpose'] == 'inventory-detail-generated-name-masks' and row['path'] == BANK:
        return True
    profile, sep, item = str(row.get('identity_value','')).partition(':')
    return (row['purpose'] == 'inventory-detail-name' and sep and item.isascii() and item.replace('_','').isalnum()
            and profile in ('equipment','activity_reports','ooparts','tactical_bd','tech_notes')
            and row['path'] == f'{DIRECTORY}{profile}/{item}.png')


def _compose(key, layers, sprites, tier_masks):
    size = tuple(layers[0]['size'])
    with Image.new('RGBA', size, (0,0,0,0) if key.startswith('tier') else 'white') as canvas:
        for layer in layers:
            with ExitStack() as stack:
                if 'glyphs' in layer:
                    ink, _ = layout.native_ink(layer['glyphs'],tier_masks,1)
                    stack.enter_context(ink)
                    image, _ = outline8(ink,glyph_rgb=layer['rgb'],effect_rgba=layer['effect'],
                                        final_alpha=layer['alpha'],distance=layer['distance'])
                    stack.enter_context(image)
                else:
                    source = sprites[layer['source']]
                    if 'widget' in layer:
                        source = stack.enter_context(nine_slice(source,layer['widget'],layer['borders'],native_ui_extent=True))
                    tint = stack.enter_context(Image.new('RGBA',source.size,tuple(layer['tint'])))
                    image = stack.enter_context(ImageChops.multiply(source,tint))
                interpolation = Image.Resampling.BILINEAR if layer.get('source')=='Img_Deco_Poli' else Image.Resampling.BICUBIC
                projected = stack.enter_context(image.transform(size,Image.Transform.AFFINE,layer['affine'],interpolation))
                canvas.alpha_composite(projected)
        return canvas.copy()


def render(font_path, inputs, checkpoint, *, observe=None):
    from core.inventory_detail_recovery import binary_bits
    recipe=recipe_data()
    if any(not matches_png(inputs.get(name), pin) for name,pin in recipe['source_pins'].items()):
        return {}
    if sha256(font_path.read_bytes()).hexdigest()!=recipe['font']:
        return {}
    profiles=recipe['profiles']
    banks={f'{w}x{h}':{} for w,h in SCREENS}
    primary={}
    result={}
    with ExitStack() as stack:
        sprites={}
        for name in recipe['source_pins']:
            with Image.open(BytesIO(inputs[name])) as image:
                sprites[name]=stack.enter_context(image.convert('RGBA'))
        tier_masks={}
        with private_font(font_path.read_bytes(),recipe['font'],em=54) as (gdi,dc):
            for char in 'T0123456789':
                _, mask=raster(gdi,dc,char,54)
                if mask is None:
                    raise ValueError('empty tier glyph')
                tier_masks[char]=stack.enter_context(mask)
        scenes={key:stack.enter_context(_compose(key,layers,sprites,tier_masks)) for key,layers in recipe['scenes'].items()}
        alphabet=''.join(sorted(set(''.join(r['text'] for r in recipe['roster']).replace('\n','')+')')))
        metrics,masks=layout.glyph_metrics(font_path,recipe['font'],alphabet,104,
                            round_advance=lambda n:int(layout.position_round(n)),allow_spaces=True)
        for mask in masks:
            if mask is not None:stack.enter_context(mask)
        glyphs={r['char']:r for r in metrics}
        atlas=dict(zip(alphabet,masks,strict=True))
        advances={c:r['advance'] for c,r in glyphs.items()}
        for row in recipe['roster']:
            checkpoint()
            ident=row['id']
            profile,item=ident.split(':')
            region=profiles[profile]
            role=region['source']
            text=layout.select_name(row['text'],advances,role=role+'_name',wrap_characters='')
            placement=layout.geometry(text,glyphs,glyphs[')'])
            ink,origin=layout.native_ink(placement['glyph_boxes_ui_y_up'],atlas,text['font_scale'])
            with ink:
                for w,h in SCREENS:
                    box=[round(region['name'][key]*extent) for key,extent in zip(('x1','y1','x2','y2'),(w,h)*2)]
                    badge=scenes.get(f"tier{row['tier']}/{w}")
                    with render_name(ink,origin,scenes[f'{profile}/{w}'],badge,recipe['world'][role],box,(w,h)) as image:
                        if w==1280:
                            name=f'{DIRECTORY}{profile}/{item}.png'
                            with BytesIO() as encoded:
                                image.save(encoded,'PNG')
                                raw=encoded.getvalue()
                            result[name]=raw
                            primary[ident]=sha256(raw).hexdigest()
                            if observe:observe(name,image,raw)
                        image.thumbnail((160,64))
                        width,height=image.size
                        bits=binary_bits(image,image.size)
                        banks[f'{w}x{h}'][ident]=[width,height,format(bits,f'0{(width*height+3)//4}x')]
        data=dict(version=1,source=PACK,profiles=profiles,banks=banks,primary=primary)
        result[BANK]=json.dumps(data,sort_keys=True,separators=(',',':')).encode('ascii')
    return result
