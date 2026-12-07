"""First-run equipment level glyph generation and registered-bank validation."""
from hashlib import sha256

from core.equipment_digit_certificate import LevelBank
from core.equipment_digit_font import recipe_png
from core.equipment_digit_recipes import RECIPES
from core.native_sampled_digits import FONT_PINS
from core.scanner_session import ScannerError

PURPOSE = 'student-equipment-menu-digit-template'
LOCAL_HASHES = frozenset(r['local'] for r in RECIPES.values())


def registered(row):
    recipe = RECIPES.get(row.get('equipment_value'))
    return bool(recipe and row.get('purpose') == PURPOSE and row.get('scan_kind') == 'student'
                and row.get('path') == recipe['path'] and row.get('sha256') == recipe['original'])


def accepts(source, actual):
    if not registered(source):
        return False
    recipe = RECIPES[source['equipment_value']]
    return actual == dict(source,bytes=recipe['length'],sha256=recipe['local'])


def render(rows, read_font, checkpoint):
    fonts, result = {}, {}
    for row in rows:
        if not registered(row):
            continue
        checkpoint()
        recipe = RECIPES[row['equipment_value']]
        name = recipe['drawing']['font']
        if name not in fonts:
            data = read_font(name)
            fonts[name] = data if data and sha256(data).hexdigest() == FONT_PINS[name] else None
        if fonts[name] is None:
            continue
        png = recipe_png(recipe['drawing'],fonts[name])
        if len(png) == recipe['length'] and sha256(png).hexdigest() == recipe['local']:
            result[row['path']] = png
    return result


def checked_groups(rows):
    if not any(asset.sha256 in LOCAL_HASHES or digest in LOCAL_HASHES for asset,digest,_ in rows):
        return {}
    def invalid():
        return ScannerError('asset_manifest_invalid','incomplete or inconsistent equipment level bank')
    if len(rows)!=len(RECIPES) or {a.identity for a,_,_ in rows}!=RECIPES.keys():
        raise invalid()
    grouped = {}
    for asset,digest,image in rows:
        recipe = RECIPES[asset.identity]
        if (asset.path!=recipe['path'] or digest!=asset.sha256
                or digest not in (recipe['local'],recipe['original'])
                or image.size!=tuple(recipe['drawing']['size'])
                or (digest==recipe['local'] and asset.bytes!=recipe['length'])):
            raise invalid()
        slot,pos,label=asset.identity.split(':')
        grouped.setdefault((int(slot),int(pos)),{})[label]=(image,digest==recipe['local'],recipe)
    result={}
    for key,items in grouped.items():
        if not any(local for _,local,_ in items.values()):
            continue
        # A mixture of original and generated neighbors has no shared basis certificate.
        # Leave that cell unproven; groups consisting entirely of originals keep legacy NCC.
        result[key]=None
        if all(local for _,local,_ in items.values()):
            result[key]=LevelBank({k:item[0] for k,item in items.items()},
                                  {k:item[2]['certificate'] for k,item in items.items()})
    return result
