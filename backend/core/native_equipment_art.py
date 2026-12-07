"""Reproduce the two approved equipment card layouts from user-local game art."""
from io import BytesIO
from hashlib import sha256
import re

from PIL import Image
from core.native_art_identity import matches_png

from core.student_equipment_cards import FAMILIES, PREFIX, PURPOSE, StudentEquipmentCards

INNER = 'templates/student_equipment/basic_tier_inner_rois.png'
ATLAS_ORDER = ('Hat', 'Gloves', 'Shoes', 'Bag', 'Badge', 'Hairpin', 'Charm', 'Watch', 'Necklace')
FILTER = Image.Resampling.LANCZOS
BACKGROUND = 'templates/student_equipment/card_background.png'
PUBLIC_GRAY = '8d6496b253bc1b7dbb755b0242ef72c5595d9baeb8f02d18102f57c600d4b7c1'
GRAY_FILES = {PUBLIC_GRAY: 24357, '6d6b28f5602400bfd048b0ae8f016998700dd7eaf5c85d289a142710d11f6374': 23517}
STOCK_GRAY = 'b86f0e8119d0bc08c5a65c623521ad4fc5a4f9782e182e36ec807c83fc598694'


def background_member(row):
    return (row.get('path') == BACKGROUND and row.get('purpose') == 'student-equipment-card-background'
            and row.get('scan_kind') == 'student' and row.get('sha256') == STOCK_GRAY and row.get('bytes') == 33517)


def accepts_background(row, actual):
    pin = actual.get('sha256')
    return pin in GRAY_FILES and background_member(row) and actual == dict(row, bytes=GRAY_FILES[pin], sha256=pin)


def background_file(raw):
    if not matches_png(raw, PUBLIC_GRAY):
        return None
    if sha256(raw).hexdigest() == PUBLIC_GRAY:
        return raw
    with decode(raw, (256, 210)) as rgba, rgba.getchannel("A") as alpha, alpha.point([255] + [0] * 255) as clear:
        rgba.paste((0, 0, 0, 0), mask=clear)
        data = encode(rgba)
    return data if GRAY_FILES.get(sha256(data).hexdigest()) == len(data) else None


def registered(row):
    if row.get('scan_kind') != 'student':
        return False
    if row['path'] == INNER:
        return row['purpose'] == 'student-equipment-basic-tier-roi-atlas'
    return row['purpose'] == PURPOSE and row['path'] in {PREFIX + name + '.png' for name in FAMILIES}


def encode(image):
    with BytesIO() as stream:
        image.save(stream, format='PNG')
        return stream.getvalue()


def decode(raw, size):
    with Image.open(BytesIO(raw)) as source:
        if source.format != 'PNG' or source.size != size:
            raise ValueError('unexpected equipment source dimensions')
        return source.convert('RGBA')


def draw_family(sheet, background, family, icon_bytes):
    for number in range(1, 11):
        raw = icon_bytes(f'Equipment_Icon_{family}_Tier{number}')
        if raw is None:
            return False
        x = (number-1) % 5 * 304
        top = (number-1) // 5 * 400
        with decode(raw, (304, 240)) as art:
            for offset, size, icon in ((0, (304, 240), (304, 240)), (240, (200, 160), (199, 157))):
                with background.resize(size, FILTER) as card, art.resize(icon, FILTER) as ink:
                    card.alpha_composite(ink)
                    sheet.paste(card, (x, top+offset))
    return True


def restore_family(catalog, family):
    """Recover a missing sheet only from local art. Its caller verifies the original sheet hash."""
    if family not in FAMILIES:
        return None
    rows = catalog.assets('student', 'student-equipment-card-background')
    if len(rows) != 1 or rows[0].path != BACKGROUND or rows[0].sha256 not in GRAY_FILES:
        return None
    try:
        with catalog.resolve(BACKGROUND).open('rb') as stream:
            gray = stream.read(24358)
        if sha256(gray).hexdigest() != rows[0].sha256:
            return None
        public=public_icon_root(catalog)
        def icon_bytes(key):
            if public is not None:
                from core.native_recognition_catalog import _member
                path=_member(public, f'icons/equipment/{key}.png')
            else:
                path=catalog.resolve(f'templates/inventory/equipment/{key}.png')
            with path.open('rb') as stream:
                raw=stream.read(1024*1024+1)
            return raw if len(raw)<=1024*1024 else None
        with decode(gray,(256,210)) as bg, Image.new('RGBA',(1520,800)) as sheet:
            if draw_family(sheet,bg,family,icon_bytes):
                return encode(sheet)
    except (OSError, ValueError):
        return None
    return None


def public_icon_root(catalog):
    """Use only the extraction cache associated with this owned native generation."""
    from core.native_recognition_catalog import _checked, _member
    from core.runtime_paths import resolve_extracted_asset_root
    manifest=catalog.load()
    tag=manifest.get('native_card_source')
    key=manifest.get('native_source_key')
    if not isinstance(tag,str) or not re.fullmatch('[0-9a-f]{16}',tag):
        return None
    if not isinstance(key,str) or not re.fullmatch('[0-9a-f]{64}',key):
        return None
    generation=getattr(catalog,'root',None)
    if generation is None or not re.fullmatch('[0-9a-f]{32}',generation.name):
        return None
    root=_checked(resolve_extracted_asset_root())
    if _checked(generation.parent)!=_member(root,'.native-v1/'+key):
        return None
    return _member(root,tag)


def render(read_input, checkpoint):
    gray = read_input('sprites', 'Card_Item_Bg_N', 'sprites/Card_Item_Bg_N.png')
    if gray is None:
        return {}
    generated = {}
    with decode(gray, (256, 210)) as background, Image.new('RGB', (700, 360)) as atlas:
        for y, family in enumerate(ATLAS_ORDER):
            checkpoint()
            with Image.new('RGBA', (1520, 800)) as sheet:
                if not draw_family(sheet,background,family,lambda key:read_input('icons',key,f'icons/equipment/{key}.png')):
                    continue
                for number in range(1,11):
                    with StudentEquipmentCards.crop(sheet, number, basic=True) as card, card.resize((100, 80), FILTER) as small:
                        with small.crop((15, 16, 85, 56)) as tile:
                            atlas.paste(tile, ((number-1)*70, y*40))
                generated[PREFIX + family + '.png'] = encode(sheet)
        if len(generated) == len(ATLAS_ORDER):
            generated[INNER] = encode(atlas)
    return generated
