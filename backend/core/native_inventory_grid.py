"""Rebuild the registered grid from a user-configured, version-pinned JP installation."""
from collections import defaultdict
from functools import lru_cache
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path


PIN = 'b1d0e71ce62242fdd59ed8a220f765a93a91396489d80ea15b9ce776397eea77'
RECIPE = 'spec/native-inventory-grid-v1.json'


@lru_cache(maxsize=1)
def read_recipe(raw):
    if sha256(raw).hexdigest() != PIN:
        raise ValueError('unverified inventory source recipe')
    return json.loads(raw)


def registered(row):
    item = row.get('item_id')
    category = row.get('category')
    return (row.get('scan_kind') == 'inventory' and row.get('purpose') == 'inventory-template'
            and category in ('equipment','ooparts','skill_book','skill_db') and isinstance(item,str)
            and row.get('path') == f'templates/inventory/{category}/{item}.png'
            and row.get('source_path') == 'generated/public-inventory-art-v1/jp/' + item)


@lru_cache(maxsize=16)
def _digest(path, size, stamp):
    with path.open('rb') as file:
        h = sha256()
        remaining = size
        while remaining:
            block = file.read(min(remaining, 1024*1024))
            if not block:
                return None
            h.update(block)
            remaining -= len(block)
        return None if file.read(1) else h.hexdigest()


def source(recipe, member):
    configured = os.environ.get('BA_PLANNER_JP_CLIENT_DIR')
    if not configured:
        return None
    client = Path(configured)
    if not client.is_absolute() or client.drive.startswith('\\\\') or '..' in client.parts:
        return None
    try:
        root = member(client, 'BlueArchive_Data/StreamingAssets')
        required = [('catalog_Remote.json', recipe['catalog'])]
        required.extend(('AssetBundles/'+name, pin) for name,pin in recipe['bundles'].items())
        for name,pin in required:
            path = member(root,name)
            st = path.stat()
            if st.st_size != pin['size'] or _digest(path,st.st_size,(st.st_dev,st.st_ino,st.st_ctime_ns,st.st_mtime_ns)) != pin['sha']:
                return None
    except (OSError, ValueError):
        return None
    return root


def render(root, recipe, rows, member, checkpoint):
    import UnityPy
    members = recipe['items']
    if rows.keys() != members.keys() or any(rows[p]['sha256'] != m['original'] or
            rows[p]['bytes'] != m['bytes'] or rows[p]['item_id'] != m['id'] for p,m in members.items()):
        return {}
    groups = defaultdict(list)
    for path,m in members.items():
        groups[m['bundle']].append((path,m))
    result = {}
    for bundle, cells in groups.items():
        pin = recipe['bundles'][bundle]
        checkpoint()
        with member(root,'AssetBundles/'+bundle).open('rb') as file:
            raw = file.read(pin['size']+1)
        if len(raw) != pin['size'] or sha256(raw).hexdigest() != pin['sha']:
            raise ValueError('inventory source changed during preparation')
        environment = UnityPy.load(raw)
        objects = environment.container
        for path,m in cells:
            checkpoint()
            try:
                obj = objects[m['address']]
            except KeyError as exc:
                raise ValueError('missing inventory texture binding') from exc
            if obj.type.name != 'Texture2D' or obj.path_id != m['object_id']:
                raise ValueError('unexpected inventory texture binding')
            texture = obj.read()
            if texture.m_Name != m['id'] or (texture.m_Width,texture.m_Height) != (304,240):
                raise ValueError('unexpected inventory texture name or dimensions')
            with texture.image as image, image.convert('RGBA') as rgba, BytesIO() as stream:
                if sha256(str(rgba.size).encode()+rgba.tobytes()).hexdigest() != m['pixels']:
                    raise ValueError('unverified inventory texture pixels')
                rgba.save(stream,format='PNG')
                png = stream.getvalue()
            if len(png) != m['bytes'] or sha256(png).hexdigest() != m['original']:
                return {}
            result[path] = png
    return result
