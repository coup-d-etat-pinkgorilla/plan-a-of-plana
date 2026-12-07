"""Build the two closed growth-slot references from the Korean UI hierarchy."""
from contextlib import ExitStack
from functools import lru_cache
from core.native_art_identity import matches_png
from hashlib import sha256
from io import BytesIO
import json

from PIL import Image, ImageFont

from core.native_potential_art import art_layer
from core.native_skill_art import label, png

PIN = '1a47445af2691642d70430c6b3ea37d54593ee80d1323e744a3cef26e1a087b7'
PATHS = {f'templates/student_skill/{field}/locked.png': field for field in ('skill2', 'skill3')}


def registered(row):
    field = PATHS.get(row['path'])
    return (field is not None and row.get('scan_kind') == 'student' and row.get('purpose') == 'student-skill-template'
            and row.get('skill_value') == field + ':locked')


@lru_cache(maxsize=1)
def read_recipe(raw):
    if sha256(raw).hexdigest() != PIN:
        raise ValueError('unverified skill lock geometry')
    return json.loads(raw)


def allows(row, size, digest, recipe):
    return registered(row) and recipe['pins'][row['path']] == [row['sha256'], size, digest]


def render(recipe, font, read_sprite, skills):
    if font is None or sha256(font).hexdigest() != recipe['font']:
        return {}
    output = {}
    with ExitStack() as stack:
        sprites = {}
        for name, pin in recipe['sprites'].items():
            raw = read_sprite(name)
            if not matches_png(raw, pin):
                return {}
            with Image.open(BytesIO(raw)) as source:
                sprites[name] = stack.enter_context(source.convert('RGBA'))
        for path, field in PATHS.items():
            raw = skills.get(f'templates/student_skill/{field}/1.png')
            if raw is None:
                return {}
            with Image.open(BytesIO(raw)) as original, original.convert('RGBA') as canvas:
                for spec in recipe['fields'][field]:
                    if 'label' in spec:
                        face = ImageFont.truetype(BytesIO(font), spec['em'])
                        with label(spec['label'], spec, face) as ink:
                            layer = ink.transform(canvas.size, Image.Transform.AFFINE, spec['affine'], Image.Resampling.BICUBIC)
                    else:
                        layer = art_layer(spec, sprites)
                    with layer:
                        canvas.alpha_composite(layer)
                with canvas.convert('RGB') as rgb:
                    output[path] = png(rgb)
    return output
