"""Certify student combat digit decisions made with local, font-drawn samples."""
from hashlib import sha256
from io import BytesIO

from PIL import Image, ImageFilter, ImageFont

from core import native_sampled_digits as font_digits
from core.native_combat_bound_data import CATALOG, RECIPES
from core.scanner_session import ScannerError


PURPOSE = 'student-basic-combat-digit-template'
LOCAL_HASHES = frozenset(recipe[5] for recipe in RECIPES.values())


def registered(row):
    pin = CATALOG.get(row.get('path'))
    return (row.get('purpose') == PURPOSE and row.get('scan_kind') == 'student'
            and pin == (row.get('digit'), row.get('sha256')) and row.get('sha256') in RECIPES)


def accepts(original, actual):
    if not registered(original):
        return False
    *_, digest, length, _ = RECIPES[original['sha256']]
    return actual == dict(original, bytes=length, sha256=digest)


def render(rows, read_font, checkpoint):
    built, fonts, outlines = {}, {}, {}
    for row in rows:
        if not registered(row):
            continue
        checkpoint()
        name, em, grid, size, params, expected, length, _ = RECIPES[row['sha256']]
        if name not in fonts:
            raw = read_font(name)
            fonts[name] = raw if raw and sha256(raw).hexdigest() == font_digits.FONT_PINS[name] else None
        if not fonts[name]:
            continue
        key = name, em, row['digit']
        if key not in outlines:
            font = ImageFont.truetype(BytesIO(fonts[name]), em)
            outlines[key] = font_digits._outline(font, row['digit'])
        png = font_digits._png(outlines[key], *grid, size, params)
        if png and len(png) == length and sha256(png).hexdigest() == expected:
            built[row['path']] = png
    return built


def bits(mask):
    with mask.convert('1') as mono:
        return int.from_bytes(mono.tobytes(), 'little')


def regions(mask):
    if mask.size != (20, 28):
        raise ValueError('unexpected combat glyph dimensions')
    with mask.filter(ImageFilter.MinFilter(3)) as interior, mask.filter(ImageFilter.MaxFilter(3)) as exterior:
        inner, local, outer = bits(interior), bits(mask), bits(exterior)
    for left in (0, 10):
        for top in (0, 14):
            with Image.new('1', mask.size) as canvas:
                canvas.paste(255,(left,top,left+10,top+14))
                quad = bits(canvas)
            for area in (inner, local & ~inner, outer & ~local, ~outer):
                yield quad & area


class Sample:
    def __init__(self, normalized, counts):
        self.local = bits(normalized)
        self.parts = ()
        if counts is not None:
            areas = list(regions(normalized))
            if len(counts) != len(areas) or any(n < 0 or n > a.bit_count() for a,n in zip(areas,counts)):
                raise ValueError('combat counts do not fit local outline')
            self.parts = tuple((area,count,area.bit_count()-count) for area,count in zip(areas,counts) if area)

    def bounds(self, query):
        if not self.parts:
            value = (query & self.local).bit_count() / max(1,(query | self.local).bit_count())
            return value, value
        lower = upper = 0
        total = query.bit_count()
        for area,ink,paper in self.parts:
            covered = (query & area).bit_count()
            lower += max(0,covered-paper)
            upper += min(ink,covered)
            total += ink
        return lower / max(1,total-lower), upper / max(1,total-upper)


def checked_samples(observations):
    """Bind the entire competing bank when an alternate is present, including copied banks."""
    if not any(raw_hash in LOCAL_HASHES or asset.sha256 in LOCAL_HASHES for asset,raw_hash,_ in observations):
        return None
    if len(observations) != len(CATALOG) or {a.path for a,_,_ in observations} != CATALOG.keys():
        raise ScannerError('asset_manifest_invalid','incomplete combat competitors')
    result = {}
    for asset,digest,image in observations:
        digit, original = CATALOG[asset.path]
        if image is None or digit != asset.identity or digest != asset.sha256:
            raise ScannerError('asset_manifest_invalid','combat sample identity or digest changed')
        counts = None
        if digest != original:
            recipe = RECIPES.get(original)
            if not recipe or (digest,asset.bytes) != recipe[5:7]:
                raise ScannerError('asset_manifest_invalid','unknown combat rendering')
            counts = recipe[-1]
        result[id(image)] = Sample(image,counts)
    return result


def rank(glyph, templates, checked):
    if glyph is None:
        return None, 0.0, 0.0
    query = bits(glyph)
    scores = {}
    for digit,images in templates.items():
        if images:
            scores[digit] = tuple(map(max,zip(*(checked[id(image)].bounds(query) for image in images))))
    if not scores:
        return None, 0.0, 0.0
    digit = max(scores,key=lambda key:scores[key][0])
    low = scores[digit][0]
    competing = max((upper for key,(_,upper) in scores.items() if key != digit),default=0.0)
    return digit, low, low-competing
