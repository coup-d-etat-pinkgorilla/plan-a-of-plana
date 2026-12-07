"""Verify and atomically publish all four inventory titles for a game client size."""
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
from tempfile import NamedTemporaryFile
from zipfile import ZIP_STORED, ZipFile, ZipInfo

from core import native_inventory_titles
from core.asset_preparation_cache import entry_path
from core.scanner_session import ScannerError
from core.ui_art_generation import safe_child
from core.windows_filesystem_paths import filesystem_path

DEFAULT = (1280, 720)
MAX_PIXELS = 16_777_216


def dimensions(value, *, preparation=False):
    error = 'invalid_payload' if preparation else 'capture_failed'
    if not isinstance(value, dict) or set(value) != {'width', 'height'}:
        raise ScannerError(error, 'client width and height are required')
    w, h = value['width'], value['height']
    if type(w) is not int or type(h) is not int or min(w, h) < 1 or w*h > MAX_PIXELS:
        raise ScannerError(error, 'invalid client dimensions')
    if w*9 != h*16:
        raise ScannerError('unsupported_window_aspect_ratio', 'expected a 16:9 client', details=dict(value))
    if preparation and (w,h) == DEFAULT:
        raise ScannerError(error, 'regular preparation provides 1280x720 titles')
    return w,h


class InventoryTitleSets:
    def __init__(self, user_root, recognition_root):
        self.root = filesystem_path(user_root)
        self.source = Path(recognition_root)

    def _render(self, cache, size):
        if cache is None:
            raise ScannerError('assets_missing', 'prepare the installed client resources first')
        raw = (self.source/'spec/native-inventory-titles-v1.json').read_bytes()
        recipe = native_inventory_titles.read_recipe(raw)
        regions_raw = (self.source/'v1/regions/inventory_detail_f9_regions.json').read_bytes()
        checked = cache.manifest
        def member(group, name):
            entry = checked[group][name]
            path = entry_path(cache.root, entry['path'])
            if sha256(path.read_bytes()).hexdigest() != entry['sha256']:
                raise ScannerError('asset_cache_invalid', 'title input fingerprint changed')
            return path
        try:
            images = native_inventory_titles.render(recipe, member('fonts','GyeonggiTitle-Bold'),
                lambda name: member('sprites',name).read_bytes(), window=size, regions=json.loads(regions_raw))
        except KeyError as exc:
            raise ScannerError('assets_missing','required title resource missing') from exc
        if len(images) != 4 or images.keys() != recipe['items'].keys():
            raise ScannerError('asset_cache_invalid','unverified inventory title sources')
        identity = [1, checked['catalog_sha256'], checked['bundle_revision'], sha256(raw).hexdigest(),
                    sha256(regions_raw).hexdigest(), sha256((self.source/'v1/manifest.json').read_bytes()).hexdigest()]
        source_id = sha256(json.dumps(identity,separators=(',',':')).encode()).hexdigest()
        dest = safe_child(self.root, f'recognition-assets/inventory-titles/v1/{source_id}/{size[0]}x{size[1]}.zip')
        return dest,images

    @staticmethod
    def _archive(images, step=None):
        with BytesIO() as stream:
            with ZipFile(stream,'w',compression=ZIP_STORED) as archive:
                for done,name in enumerate(sorted(images),1):
                    archive.writestr(ZipInfo(name,date_time=(1980,1,1,0,0,0)),images[name])
                    if step is not None:
                        step(done)
            return stream.getvalue()

    @staticmethod
    def _matches(path, expected):
        try:
            return path.stat().st_size == len(expected) and path.read_bytes() == expected
        except FileNotFoundError:
            return False

    def load(self, cache_loader, size):
        details = dict(width=size[0], height=size[1])
        dimensions(details)
        if size == DEFAULT:
            return {}
        from core.recognition_synth import SynthUnavailable
        try:
            path, images = self._render(cache_loader(),size)
            if self._matches(path,self._archive(images)):
                return images
        except (OSError, ValueError, KeyError, ScannerError, SynthUnavailable):
            pass
        raise ScannerError('recognition_resolution_not_prepared','prepare titles for this size',details=details)

    def prepare(self, cache, size, progress, checkpoint):
        dimensions(dict(width=size[0],height=size[1]), preparation=True)
        checkpoint()
        try:
            path, images = self._render(cache,size)
        except (OSError, KeyError) as exc:
            raise ScannerError('asset_cache_invalid','could not read verified title inputs') from exc
        def step(done):
            checkpoint()
            progress(done)
        expected = self._archive(images,step)
        checkpoint()
        if self._matches(path, expected):
            return 0,4
        path.parent.mkdir(parents=True,exist_ok=True)
        stream = NamedTemporaryFile(dir=path.parent,prefix='.building-',suffix='.tmp',delete=False)
        temporary = Path(stream.name)
        try:
            with stream:
                stream.write(expected)
                stream.flush()
                os.fsync(stream.fileno())
            if not self._matches(temporary,expected):
                raise ScannerError('asset_cache_invalid','rendered title archive did not verify')
            checkpoint()
            os.replace(temporary,path)
        finally:
            temporary.unlink(missing_ok=True)
        return 4,0
