"""Resolve display artwork by its reviewed public address in the Korean installation."""
from collections import defaultdict
from hashlib import sha256
from io import BytesIO
from pathlib import PureWindowsPath

from PIL import Image

from core.asset_preparation_cache import entry_path
from core.recognition_asset_extract import AddressablesCatalog, _bundle_file, resource_dir

PLATES = {
    'assets/item_backgrounds/square.png': 'Card_Item_Bg_N',
    # R-69: the favorite item (gear) card behind its icon: address uis/00_images/card_item_bg_c (UITexture
    # Card_Bg_Gear), 256x210, the same pixels in the KR and JP clients. Every preparation already extracts it.
    'assets/item_backgrounds/square_pink.png': 'Card_Item_Bg_C',
    'assets/studio_features/square.png': 'Card_Item_Bg_N',
    'assets/item_backgrounds/square_purple.png': 'Card_Item_Bg_SSR',
    'assets/student_bond_backgrounds/square_purple.png': 'Card_Item_Bg_SSR',
    'assets/item_backgrounds/square_yellow.png': 'Card_Item_Bg_SR',
    'assets/student_bond_backgrounds/square_yellow.png': 'Card_Item_Bg_SR',
    'assets/student_bond_backgrounds/square_blue.png': 'Card_Item_Bg_R',
}


def cached_png(cache, entry):
    data = entry_path(cache.root, entry['path']).read_bytes()
    if sha256(data).hexdigest() != entry['sha256']:
        raise ValueError('extracted image has changed')
    with Image.open(BytesIO(data)) as image:
        if image.format != 'PNG' or list(image.size) != entry['size']:
            raise ValueError('invalid image')
        image.load()
    return data


def public_images(game, cache, addresses, checkpoint):
    """Yield (address, PNG bytes or None, failure reason or None) once per address."""
    resources = resource_dir(game)
    catalog_bytes = (resources/'Catalog/Windows/catalog_Windows.bytes').read_bytes()
    if sha256(catalog_bytes).hexdigest() != cache.manifest['catalog_sha256']:
        raise ValueError('game catalog changed')
    catalog = AddressablesCatalog(catalog_bytes)
    icons = {k.lower(): v for k, v in cache.manifest['icons'].items()}
    bundles = defaultdict(dict)
    for address in sorted(addresses):
        checkpoint()
        if address.startswith('cache/sprites/'):
            sprite = address.removeprefix('cache/sprites/')
            entry = cache.manifest['sprites'].get(sprite)
            if sprite not in PLATES.values() or not entry:
                yield address, None, 'source_missing'
                continue
            try:
                with Image.open(BytesIO(cached_png(cache, entry))) as source:
                    with source.resize((252, 204), Image.Resampling.LANCZOS) as plate, BytesIO() as buffer:
                        plate.save(buffer, format='PNG')
                        data = buffer.getvalue()
            except (OSError, KeyError, ValueError):
                yield address, None, 'integrity_failed'
            else:
                yield address, data, None
            continue
        bundle = catalog.bundle_for(address)
        stem = address.rsplit('/', 1)[-1]
        if not bundle or PureWindowsPath(bundle).name != bundle:
            yield address, None, 'source_missing'
            continue
        icon = icons.get(stem)
        if icon is not None and icon['bundle'] == bundle:
            try:
                data = cached_png(cache, icon)
            except (OSError, KeyError, ValueError):
                yield address, None, 'integrity_failed'
            else:
                yield address, data, None
        else:
            bundles[bundle].setdefault(stem, []).append(address)
    import UnityPy
    for name, targets in bundles.items():
        checkpoint()
        path = _bundle_file(resources, name)
        if path is None:
            for addresses in targets.values():
                for address in addresses:
                    yield address, None, 'source_missing'
            continue
        try:
            env = UnityPy.load(str(path))
            objects = defaultdict(list)
            for obj in env.objects:
                if obj.type.name == 'Texture2D':
                    stem = (obj.peek_name() or '').lower()
                    if stem in targets:
                        objects[stem].append(obj)
        except Exception:
            for addresses in targets.values():
                for address in addresses:
                    yield address, None, 'decode_failed'
            continue
        for stem, addresses in targets.items():
            checkpoint()
            matches = objects[stem]
            data = None
            if not matches:
                reason = 'source_missing'
            elif len(matches) != 1 or len(addresses) != 1:
                reason = 'source_ambiguous'
            else:
                try:
                    with matches[0].read().image as source, source.convert('RGBA') as image, BytesIO() as buffer:
                        image.save(buffer, format='PNG')
                        data = buffer.getvalue()
                    reason = None
                except Exception:
                    reason = 'decode_failed'
            for address in addresses:
                yield address, data, reason
