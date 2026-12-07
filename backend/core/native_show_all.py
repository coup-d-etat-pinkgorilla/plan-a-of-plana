"""Rebuild growth-window show-all indicators from checked local UI sprites."""
from contextlib import ExitStack
from functools import lru_cache
from core.native_art_identity import matches_png
from hashlib import sha256
from io import BytesIO
import json

from PIL import Image, ImageFont

from core.native_potential_art import art_layer
from core.native_skill_art import label, png

PIN = '61fd6bf106365cc21b1e0e18e133ffe248a2ffa9065b0705be254eab57b48bd2'
PANELS = {
    'student_skill/check': ('student-skill-check-template', 'skill_value', 'skillcheck'),
    'student_equipment/f7': ('student-equipment-control-template', 'equipment_state', 'equipcheck'),
}


def registered(row):
    for panel,(purpose,field,legacy) in PANELS.items():
        label = row.get(field)
        accepted = ('true','false','possible','impossible') if field == 'equipment_state' else ('true','false')
        if (label in accepted and row.get('purpose') == purpose and row.get('scan_kind') == 'student'
                and row.get('source_path') == f'../v6/templates/{legacy}/{label}.png'
                and row.get('path') == f'templates/{panel}/{label}.png'):
            return True
    return False


@lru_cache(maxsize=1)
def read_recipe(raw):
    if sha256(raw).hexdigest() != PIN:
        raise ValueError('unverified show-all recipe')
    return json.loads(raw)


def allows(row, size, digest, recipe):
    return registered(row) and recipe['pins'].get(row['path']) == [row['sha256'],size,digest]


def render(recipe, read_sprite, font):
    if not font or sha256(font).hexdigest() != recipe['font']:
        return {}
    images = {}
    with ExitStack() as stack:
        sprites = {}
        for name,pin in recipe['sprites'].items():
            raw = read_sprite(name)
            if not matches_png(raw, pin):
                return {}
            with Image.open(BytesIO(raw)) as source:
                sprites[name] = stack.enter_context(source.convert('RGBA'))
        for path,layers in recipe['fields'].items():
            with Image.new('RGBA',tuple(layers[0]['output']),'white') as canvas:
                for spec in layers:
                    if 'label' in spec:
                        face = ImageFont.truetype(BytesIO(font), spec['em'])
                        with label(spec['label'], spec, face) as ink:
                            layer = ink.transform(canvas.size, Image.Transform.AFFINE, spec['affine'], Image.Resampling.BICUBIC)
                    elif spec.get('rotate180'):
                        name = spec['source']
                        with sprites[name].transpose(Image.Transpose.ROTATE_180) as rotated:
                            layer = art_layer(spec, {name: rotated})
                    else:
                        layer = art_layer(spec, sprites)
                    with layer:
                        canvas.alpha_composite(layer)
                with canvas.convert('RGB') as result:
                    images[path] = png(result)
    return images
