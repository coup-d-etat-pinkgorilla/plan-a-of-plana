"""Rebuild exact registered scan digits from local font outlines and crop geometry."""
from hashlib import sha256
from io import BytesIO
from pathlib import PurePosixPath

from PIL import Image, ImageDraw, ImageFont

from core.native_sampled_digit_recipes import RECIPES
from core.recognition_image_ops import normalize_mask

FONT_PINS = {
    'GyeonggiTitle-Bold': 'f490194d9bf161f70076d01c9fb0a24d0019a324102de46c5fef579188ee96e6',
    'GyeonggiTitle-Medium': '11a877937389617c0fa4ba621d0a75da2e36b22556d0faded51401697ff29fb0',
}
DIRECTORIES = {
    'student-basic-combat-digit-template': 'templates/student_basic/basic_combat_stat_digits/{digit}',
    'student-relationship-rank-digit-template': 'templates/student_relationship_rank_digits/{digit}',
    'student-basic-level-digit-template': 'templates/student_basic/basic_student/level_digits',
    'student-basic-weapon-level-digit-template': 'templates/student_basic/weaponlevel_glyph',
}


def registered(row):
    recipe = RECIPES.get(row.get('sha256'))
    directory = DIRECTORIES.get(row.get('purpose'))
    if not recipe or not directory or row.get('scan_kind') != 'student' or row.get('digit') != recipe[0]:
        return False
    path = PurePosixPath(row['path'])
    return path.parent.as_posix() == directory.format(digit=recipe[0]) and path.suffix == '.png'


def _distance_to(mask):
    import numpy as np
    height, width = mask.shape
    x = np.arange(width)
    left = x - np.maximum.accumulate(np.where(mask, x, -9999), axis=1)
    right = np.minimum.accumulate(np.where(mask, x, 9999)[:, ::-1], axis=1)[:, ::-1] - x
    horizontal = np.minimum(left, right) ** 2
    y = np.arange(height)
    return np.stack([np.sqrt((horizontal + (y-i)[:, None]**2).min(axis=0)) for i in y])


def _outline(font, digit):
    import numpy as np
    l, t, r, b = font.getbbox(digit)
    with Image.new('L', (r-l, b-t)) as ink:
        ImageDraw.Draw(ink).text((-l,-t), digit, font=font, fill=255)
        with ink.crop(ink.getbbox()) as glyph:
            mask = np.pad(np.asarray(glyph) >= 128, 12)
    return _distance_to(~mask) - _distance_to(mask)


def _png(field, width, height, size, parameters):
    import numpy as np
    a,b,c,d,e,f,weight = parameters[:7]
    y,x = np.indices((height,width))
    x,y = (x+.5)/width-.5, (y+.5)/height-.5
    u = a*x + b*y + c
    v = d*x + e*y + f
    if len(parameters) == 11:
        slope_x, slope_y, quad_x, quad_y = parameters[7:]
        cross = x*y
        u += quad_x*cross
        v += quad_y*cross
        weight = weight + slope_x*x + slope_y*y
    u = np.clip(u, 0, field.shape[1]-1.001)
    v = np.clip(v, 0, field.shape[0]-1.001)
    i,j = u.astype(int),v.astype(int)
    fx,fy = u-i,v-j
    top = (1-fx)*field[j,i] + fx*field[j,i+1]
    bottom = (1-fx)*field[j+1,i] + fx*field[j+1,i+1]
    with Image.fromarray((((1-fy)*top + fy*bottom + weight) >= 0).astype('uint8')*255) as ink:
        mask = normalize_mask(ink,size=size)
    if mask is None:
        return None
    with mask, BytesIO() as stream:
        mask.save(stream,format='PNG')
        return stream.getvalue()


def render(rows, read_font, checkpoint):
    inputs = {}
    faces = {}
    fields = {}
    generated = {}
    for digest in sorted({row['sha256'] for row in rows if registered(row)}):
        checkpoint()
        digit, name, em, width, height, size, affine = RECIPES[digest]
        if name not in inputs:
            raw = read_font(name)
            inputs[name] = raw if raw and sha256(raw).hexdigest() == FONT_PINS[name] else None
        if inputs[name] is None:
            continue
        if (name,em) not in faces:
            faces[name,em] = ImageFont.truetype(BytesIO(inputs[name]), em)
        if (name,em,digit) not in fields:
            fields[name,em,digit] = _outline(faces[name,em],digit)
        png = _png(fields[name,em,digit],width,height,size,affine)
        if png and sha256(png).hexdigest() == digest:
            generated[digest] = png
    return generated
