"""Draw registered potential badges and growth panels from the installed Korean UI."""
from contextlib import ExitStack
from core.native_art_identity import matches_png
from hashlib import sha256
from functools import lru_cache
from io import BytesIO
import json

from PIL import Image

from core.inventory_quantity_reader.rtl_private_font import private_font, raster
from core.native_inventory_label_layout import native_ink
from core.native_inventory_name_scene import nine_slice
from core.native_skill_art import png, tinted

PIN = 'e7432514ef3f7300e8c76edd5dafae4b530d6c7eadcdff42541817de09f69b38'
DIRECTORY = 'templates/student_potential/'
FOLDERS = {'basic': 'basic_additional_stat_values', 'hp': 'stat_hp',
           'atk': 'stat_atk', 'heal': 'stat_heal'}


LEVELS = {axis: {str(i) for i in range(int(axis == 'basic'), 26)} for axis in FOLDERS}


@lru_cache(maxsize=1)
def read_recipe(raw):
    if sha256(raw).hexdigest() != PIN:
        raise ValueError('unverified potential layout')
    return json.loads(raw)


def allows(row, size, digest, recipe):
    if (row['bytes'], row['sha256']) == (size, digest):
        return True
    return (registered(row) and
            recipe['compared'].get(row['path']) == [row['sha256'], size, digest])


def registered(row):
    if row.get('purpose') != 'student-potential-template' or row.get('scan_kind') != 'student':
        return False
    axis, _, number = str(row.get('potential_value', '')).partition(':')
    if axis not in FOLDERS or number not in LEVELS[axis]:
        return False
    source = (f'generated:jp-potential-basic-v2/hp-2560-{number}' if axis == 'basic'
              else f'generated:jp-potential-growth-reflow-v2/{axis}-{number}-2560.png')
    return (row.get('source_path') == source
            and row['path'] == f'{DIRECTORY}{FOLDERS[axis]}/{number}.png')


def art_layer(spec, sprites):
    source = sprites[spec['source']]
    if 'borders' in spec:
        native = nine_slice(source, spec['size'], spec['borders'], native_ui_extent=True)
    else:
        native = source.resize(spec['size'], Image.Resampling.BILINEAR)
    with native:
        ink = tinted(native, spec['tint'])
    if 'output' not in spec:
        return ink
    with ink:
        return ink.transform(tuple(spec['output']), Image.Transform.AFFINE, spec['affine'], Image.Resampling.BICUBIC)


def draw_value(base, layers, art, glyphs):
    with base.copy() as canvas:
        for layer in layers:
            if 'fixed' in layer:
                canvas.alpha_composite(art(layer['fixed']))
                continue
            with ExitStack() as stack:
                if 'art' in layer:
                    source = art(layer['art'])
                else:
                    ink, _ = native_ink(layer['glyphs'], glyphs, 1)
                    stack.enter_context(ink)
                    source = stack.enter_context(Image.new('RGBA', ink.size, tuple(layer['colour'])))
                    source.putalpha(ink)
                tile = stack.enter_context(source.transform(canvas.size, Image.Transform.AFFINE,
                                                           layer['affine'], Image.Resampling.BICUBIC))
                if 'projected_colour' in layer:
                    color = stack.enter_context(Image.new('RGBA', tile.size, tuple(layer['projected_colour'])))
                    with tile.getchannel('A') as alpha:
                        color.putalpha(alpha)
                    tile = color
                canvas.alpha_composite(tile)
        return canvas.convert('RGB')


def render(recipe_raw, font, read_sprite, checkpoint):
    recipe = read_recipe(recipe_raw)
    if font is None or sha256(font).hexdigest() != recipe['font']:
        return {}
    output = {}
    with ExitStack() as stack:
        sprites = {}
        for name, pin in recipe['sprites'].items():
            raw = read_sprite(name)
            if not matches_png(raw, pin):
                return {}
            with Image.open(BytesIO(raw)) as image:
                sprites[name] = stack.enter_context(image.convert('RGBA'))
        cache = {}
        def art(spec):
            key = json.dumps(spec, sort_keys=True)
            if key not in cache:
                cache[key] = stack.enter_context(art_layer(spec, sprites))
            return cache[key]
        for family in recipe['families'].values():
            glyphs = {}
            with private_font(font, recipe['font'], em=family['em'], italic=False) as (gdi, dc):
                for symbol in family['alphabet']:
                    _, mask = raster(gdi, dc, symbol, family['em'])
                    if mask is None:
                        raise ValueError('empty potential glyph')
                    glyphs[symbol] = stack.enter_context(mask)
            for axis, backdrop in family['base'].items():
                with Image.new('RGBA', backdrop[0]['output'], 'white') as base:
                    for spec in backdrop:
                        base.alpha_composite(art(spec))
                    for level in range(int(axis == 'basic'), 26):
                        checkpoint()
                        with draw_value(base, family['scenes'][f'{axis}:{level}'], art, glyphs) as image:
                            output[f'{DIRECTORY}{FOLDERS[axis]}/{level}.png'] = png(image)
    return output

