"""First-run font renderings and evidence for the independent relationship-rank reader."""
from hashlib import sha256

from core import native_bond_drawing as drawing
from core import native_bond_recipe_data as data
from core import native_bond_framing_data as framing
from core.bond_mask_evidence import MaskBank
from core.native_bond_recipe_data import REGISTERED_QUERIES
from core.native_sampled_digits import FONT_PINS
from core.scanner_session import ScannerError

DIGITS='student-relationship-rank-digit-template'
WHOLE='student-relationship-rank-template'
CATALOG = data.CATALOG | framing.CATALOG
RECIPES = data.RECIPES | framing.LAYOUTS
ALTERNATES = frozenset(row[3] for index in (data.CATALOG, CATALOG)
                       for row in index.values() if row[3] != row[2])


def registered(row):
    rec=CATALOG.get(row.get('path'))
    return bool(rec and row.get('scan_kind')=='student' and row.get('purpose')==rec[0]
                and row.get('relationship_rank' if rec[0]==WHOLE else 'digit')==rec[1]
                and row.get('sha256')==rec[2] and rec[2] in RECIPES)


def accepts(original,actual):
    if not registered(original):
        return False
    rec=CATALOG[original['path']]
    return actual==dict(original,sha256=rec[3],bytes=rec[4])


def render(rows,read_font,checkpoint):
    fonts={}
    files={}
    for row in rows:
        if not registered(row):continue
        checkpoint()
        rec=CATALOG[row['path']]
        layout=RECIPES[rec[2]]
        framed = rec[2] in framing.FRAMED
        names={letter[0] for letter in layout[2]} if framed else {layout[0]}
        for name in names-fonts.keys():
            raw=read_font(name)
            fonts[name]=raw if raw and sha256(raw).hexdigest()==FONT_PINS[name] else None
        if not all(fonts[n] for n in names):continue
        mode = False if rec[2] in framing.LAYOUTS else data.PLACEMENT.get(rec[2],False)
        raw=drawing.framed_rank(layout,fonts) if framed else drawing.single(layout,fonts,positioned=mode)
        if len(raw)==rec[4] and sha256(raw).hexdigest()==rec[3]:
            files[row['path']]=raw
    return files


def positioned(path,digest):
    rec=CATALOG.get(path)
    if not rec or digest==rec[2]:
        return False
    if path in framing.CATALOG and digest==rec[3]:
        return rec[2] in framing.FRAMED
    previous=data.CATALOG[path]
    return digest==previous[3] and previous[2] in data.PLACEMENT


def checked(purpose,rows):
    if not any(asset.sha256 in ALTERNATES or digest in ALTERNATES for asset,digest,_ in rows):
        return None
    members={k for k,v in CATALOG.items() if v[0]==purpose}
    if len(rows)!=len(members) or {asset.path for asset,_,_ in rows}!=members:
        raise ScannerError('asset_manifest_invalid','incomplete bond glyph competition')
    checked=[]
    for asset,digest,im in rows:
        rec=CATALOG[asset.path]
        if digest not in (rec[2],rec[3]):
            rec=data.CATALOG[asset.path]
        _,label,orig,local,length,counts=rec
        if (im is None or asset.identity!=label or asset.sha256!=digest or digest not in (orig,local)
                or (digest!=orig and asset.bytes!=length)):
            raise ScannerError('asset_manifest_invalid','incorrect bond sample identity or content')
        checked.append((label,im,counts if digest!=orig else None))
    return MaskBank(checked,REGISTERED_QUERIES[purpose])
