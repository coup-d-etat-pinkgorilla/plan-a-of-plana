"""Verified, local-only static portraits. No Spine runtime or extraction dependency.

The preparation tool writes a complete immutable pack. A damaged/stale pack is
disabled as a whole; the ordinary bundled bank remains available. Runtime does
not write images, replace captures, or guess a missing form/alias.
"""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import re
import stat

from PIL import Image

from core import student_meta
from core.file_digest_cache import sha256_file
from core.recognition_image_ops import normalized_rgb_similarity
from core.runtime_paths import resolve_recognition_asset_dir, resolve_metadata_catalog_path
from core.scanner_matching import TemplateMatcher
from core.scanner_session import ScannerError

FORMAT = 'ba-student-static-portraits'
RECIPE = 'static-00-idle-zero-v1'
MAX_ENTRIES = 1024
MAX_IMAGE_BYTES = 1024 * 1024
MAX_PACK_BYTES = 256 * 1024 * 1024
SIZE = (323, 265)
CATALOG_DIRECTORY = 'templates/generated/student_static/v1'
CATALOG_PURPOSE = 'student-static-pack-index'
PORTRAIT_SIZES = (SIZE, (485, 397), (647, 530))
EMBEDDED_SIZES = {2: PORTRAIT_SIZES, 3: (SIZE, (404, 331), *PORTRAIT_SIZES[1:])}
HEX = re.compile(r'^[0-9a-f]{64}$')
# Historical local bank filename, verified against canonical ID20057 / CH0307
# and the existing portrait. Applied only when that canonical synthesis exists.
LEGACY_IDENTITIES = {'akane_student_uniform': 'akane_school_uniform'}


class PackUnavailable(ValueError):
    """A closed reason, safe to include in diagnostic notes without local paths."""


class ClientCatalogMissing(PackUnavailable):
    """The installed client catalog required to verify the synthetic portraits is absent."""


CLIENT_CATALOG_MEMBER = 'Catalog/Windows/catalog_Windows.bytes'


def allowed_identities():
    result = {}
    for student_id in student_meta.all_ids():
        if not student_meta.has_scan_portrait(student_id):
            continue
        for form in student_meta.form_indexes(student_id):
            identity = Path(student_meta.template_path_for_form(student_id, form)).stem
            ref = student_meta.format_form_ref(student_id, form)
            if identity in result and result[identity] != ref:
                raise PackUnavailable('ambiguous_canonical_identity')
            result[identity] = ref
    return result


def default_pack_root(catalog_root=None):
    override = os.environ.get('BA_PLANNER_STUDENT_PORTRAIT_PACK')
    root = Path(catalog_root) if catalog_root is not None else resolve_recognition_asset_dir()
    return Path(override).expanduser() if override else root.parent / 'student-static' / 'v1'


def catalog_has_portrait_pack(catalog):
    indexes = catalog.assets('student', CATALOG_PURPOSE)
    if any(getattr(asset, 'purpose', None) == CATALOG_PURPOSE for asset in indexes):
        return True
    return any(asset.path.startswith(CATALOG_DIRECTORY + '/')
               for asset in catalog.assets('student', 'student-template'))


def _validated_rows(rows, identities):
    entries = {}
    total = 0
    for row in rows:
        if not isinstance(row, dict) or set(row) != {'identity','student_ref','path','bytes','sha256','source_receipt_sha256'}:
            raise PackUnavailable('invalid_entry')
        identity = row['identity']
        if not isinstance(identity, str) or not re.fullmatch(r'[a-z0-9_]{1,128}', identity) or identity in entries:
            raise PackUnavailable('duplicate_or_invalid_identity')
        if identity not in identities or identities[identity] != row['student_ref']:
            raise PackUnavailable('unknown_canonical_form')
        if row['path'] != f'images/{identity}.png':
            raise PackUnavailable('invalid_entry_path')
        if not HEX.fullmatch(str(row['sha256'])) or not HEX.fullmatch(str(row['source_receipt_sha256'])):
            raise PackUnavailable('invalid_entry_pin')
        if type(row['bytes']) is not int or not 1 <= row['bytes'] <= MAX_IMAGE_BYTES:
            raise PackUnavailable('invalid_entry_bytes')
        total += row['bytes']
        if total > MAX_PACK_BYTES:
            raise PackUnavailable('pack_size_limit')
        entries[identity] = row
    return entries


def _catalog_binding(catalog, manifest, raw):
    index = catalog.assets('student', CATALOG_PURPOSE)
    if (len(index)!=2 or any(not a.required for a in index) or
            {a.path for a in index} != {CATALOG_DIRECTORY+'/manifest.json', CATALOG_DIRECTORY+'/manifest.sha256'}):
        raise PackUnavailable('pack_index_incomplete')
    assets = catalog.assets('student','student-template')
    canonical = allowed_identities()
    expected = canonical.keys()
    index_files = {'manifest.json': raw, 'manifest.sha256': _read(catalog.root / CATALOG_DIRECTORY / 'manifest.sha256', 66)}
    for asset in index:
        content = index_files[Path(asset.path).name]
        if asset.bytes != len(content) or asset.sha256 != sha256(content).hexdigest():
            raise PackUnavailable('catalog_index_hash_mismatch')
    entries = _validated_rows(manifest['entries'], canonical)
    if (len(manifest['entries'])!=len(expected) or entries.keys()!=expected or len(assets) != len(expected) or
            {a.identity for a in assets} != expected or
            any(not a.required or a.path!=f'{CATALOG_DIRECTORY}/images/{a.identity}.png' or
                entries[a.identity]['path']!=f'images/{a.identity}.png' or
                entries[a.identity]['student_ref']!=canonical[a.identity] or
                (a.bytes,a.sha256)!=(entries[a.identity]['bytes'],entries[a.identity]['sha256']) for a in assets)):
        raise PackUnavailable('pack_identities_incomplete')


def installed_catalog_pin(game_finder=None):
    # No Unity import, extraction, game process access, or writes.
    from core.recognition_asset_extract import find_game_dir, resource_dir
    game = find_game_dir() if game_finder is None else game_finder()
    if game is None:
        raise ClientCatalogMissing('client_catalog_unavailable')
    path = resource_dir(game) / CLIENT_CATALOG_MEMBER
    try:
        # R-100: every recognition check pins this game file; reuse the digest while it is unchanged.
        return sha256_file(path)[1]
    except FileNotFoundError as exc:
        raise ClientCatalogMissing('client_catalog_unavailable') from exc


def _plain(path):
    path = Path(os.path.abspath(path))
    if os.name == 'nt' and not str(path).startswith('\\\\?\\'):
        name = str(path)
        path = Path('\\\\?\\UNC\\' + name[2:] if name.startswith('\\\\') else '\\\\?\\' + name)
    for part in (path, *path.parents):
        try:
            info = part.lstat()
        except FileNotFoundError:
            continue
        if stat.S_ISLNK(info.st_mode) or getattr(info, 'st_file_attributes', 0) & 0x400:
            raise PackUnavailable('linked_pack_path')
    return path


def _read(path, limit):
    path = _plain(path)
    if path.stat().st_size > limit:
        raise PackUnavailable('pack_size_limit')
    data = path.read_bytes()
    if len(data) > limit:
        raise PackUnavailable('pack_size_limit')
    return data


def _read_index(root, catalog_sha256, metadata_sha256, manifest_name, embedded):
    root = _plain(root)
    if manifest_name not in ('manifest.json', 'manifest.pending'):
        raise PackUnavailable('invalid_manifest_name')
    raw = _read(root / manifest_name, 2 * 1024 * 1024)
    manifest_pin = _read(root / 'manifest.sha256', 66).decode('ascii').strip()
    if manifest_pin != sha256(raw).hexdigest():
        raise PackUnavailable('manifest_hash_mismatch')
    manifest = json.loads(raw)
    expected = {'format', 'version', 'recipe', 'catalog_sha256', 'metadata_sha256', 'roi_size', 'accepted_sizes', 'entries', 'source_grade'}
    if not isinstance(manifest, dict) or set(manifest) != expected or manifest['format'] != FORMAT or type(manifest['version']) is not int or manifest['recipe'] != RECIPE:
        raise PackUnavailable('pack_contract_mismatch')
    if manifest['version'] not in (EMBEDDED_SIZES if embedded else (1,)):
        raise PackUnavailable('pack_contract_mismatch')
    if not HEX.fullmatch(str(catalog_sha256)) or manifest['catalog_sha256'] != catalog_sha256:
        raise PackUnavailable('client_catalog_changed')
    if not HEX.fullmatch(str(metadata_sha256)) or manifest['metadata_sha256'] != metadata_sha256:
        raise PackUnavailable('metadata_changed')
    sizes = EMBEDDED_SIZES[manifest['version']] if embedded else (SIZE,)
    if manifest['roi_size'] != list(SIZE) or manifest['accepted_sizes'] != list(map(list,sizes)):
        raise PackUnavailable('unverified_roi_size')
    if manifest['source_grade'] != 'user_accepted_static_recipe':
        raise PackUnavailable('unaccepted_recipe')
    rows = manifest['entries']
    if not isinstance(rows, list) or not 1 <= len(rows) <= MAX_ENTRIES:
        raise PackUnavailable('invalid_entry_count')
    return raw,manifest_pin,manifest


def check_embedded_index(catalog):
    raw,_,manifest = _read_index(catalog.root/CATALOG_DIRECTORY,installed_catalog_pin(getattr(catalog, 'game_finder', None)),
        sha256_file(resolve_metadata_catalog_path())[1],'manifest.json',True)
    _catalog_binding(catalog, manifest, raw)


def load_pack(root, *, catalog_sha256, metadata_sha256, identities=None, manifest_name='manifest.json', catalog=None):
    """Return owned RGB images and public provenance. Close images after use."""
    root = _plain(root)
    raw,manifest_pin,manifest = _read_index(root,catalog_sha256,metadata_sha256,manifest_name,catalog is not None)
    if catalog is not None:
        _catalog_binding(catalog, manifest, raw)
    identities = allowed_identities() if identities is None else identities
    rows = _validated_rows(manifest['entries'], identities)
    images = [None] * len(rows)

    def load_image(index, row):
        data = _read(root / row['path'], MAX_IMAGE_BYTES)
        if len(data) != row['bytes'] or sha256(data).hexdigest() != row['sha256']:
            raise PackUnavailable('image_hash_mismatch')
        with Image.open(BytesIO(data)) as image:
            if image.format != 'PNG' or image.size != SIZE or image.mode not in ('RGB','RGBA'):
                raise PackUnavailable('image_format_mismatch')
            images[index] = image.convert('RGB')

    try:
        if len(rows) >= 32:
            with ThreadPoolExecutor(max_workers=6, thread_name_prefix='portrait-load') as pool:
                for _ in pool.map(load_image, range(len(rows)), rows.values()):
                    pass
        else:
            for index, row in enumerate(rows.values()):
                load_image(index, row)
        if _read(root / manifest_name, 2 * 1024 * 1024) != raw:
            raise PackUnavailable('pack_changed_during_read')
        loaded = dict(zip(rows, images))
        receipt = {'manifest_sha256': manifest_pin, 'recipe': RECIPE, 'count': len(loaded), 'source': 'synth_bank'}
        if catalog is not None:
            receipt['accepted_sizes'] = manifest['accepted_sizes']
        return loaded, receipt
    except BaseException:
        for image in images:
            if image is not None:
                image.close()
        raise


class StudentPortraitMatcher(TemplateMatcher):
    """Student-only tier: user samples, prepared synthesis, bundled fallback.

Unverified crop sizes keep the complete bundled bank. The same bank is used by
both match and rank, so the base/form fallback cannot silently change rivals.
"""
    def __init__(self, catalog, *, pack_root=None, catalog_sha256=None):
        self.embedded = catalog_has_portrait_pack(catalog)
        self._accepted_sizes = frozenset()
        super().__init__(catalog, 'student', 'student-template', lazy=True)
        self.pack_receipt = None
        self.pack_failure = None
        self._synthetic = None
        self._synth_ids = frozenset()
        self._last_pack_used = False
        self._last_user_match = None
        root = default_pack_root(catalog.root) if pack_root is None else Path(pack_root)
        if self.embedded:
            root = catalog.root / CATALOG_DIRECTORY
        if not (root / 'manifest.json').is_file():
            if self.embedded:
                raise ScannerError('asset_manifest_invalid','required student portrait index is missing')
            self._templates = self._selected_templates(None)
            return
        images = {}
        try:
            self._game_finder = getattr(catalog, 'game_finder', None)
            self._catalog_pin = installed_catalog_pin(self._game_finder) if catalog_sha256 is None else catalog_sha256
            self._metadata_pin = sha256(resolve_metadata_catalog_path().read_bytes()).hexdigest()
            images, receipt = load_pack(root, catalog_sha256=self._catalog_pin,
                metadata_sha256=self._metadata_pin,
                catalog=catalog if self.embedded else None)
            normalized = [(identity, image.resize(self._MATCH_SIZE, Image.Resampling.BILINEAR)) for identity,image in sorted(images.items())]
            self._synth_ids = frozenset(images)
            missing = {a.identity for a in self._assets
                       if LEGACY_IDENTITIES.get(a.identity, a.identity) not in images}
            self._synthetic = self._selected_templates(missing) + normalized
            self.pack_receipt = receipt
            if self.embedded:
                self._accepted_sizes = frozenset(map(tuple, receipt['accepted_sizes']))
        except (OSError, ValueError, KeyError, TypeError) as exc:
            self.pack_failure = str(exc) if isinstance(exc, PackUnavailable) else 'pack_unreadable'
            if self.embedded:
                raise ScannerError('asset_manifest_invalid', 'student portrait pack: '+self.pack_failure) from exc
            self._templates = self._selected_templates(None)
        finally:
            for image in images.values():image.close()

    def check_session_source(self):
        if self.pack_receipt is None:
            return
        try:
            if installed_catalog_pin(self._game_finder) != self._catalog_pin:
                raise PackUnavailable('client_catalog_changed')
            if sha256(resolve_metadata_catalog_path().read_bytes()).hexdigest() != self._metadata_pin:
                raise PackUnavailable('metadata_changed')
        except (OSError, ValueError) as exc:
            raise ScannerError('asset_manifest_invalid', 'student portrait inputs require revalidation') from exc

    def _rank_templates(self, image, templates, center_trim):
        if center_trim or not self.embedded or templates is not self._synthetic:
            return super()._rank_templates(image, templates, center_trim)
        # Each registered portrait was converted to RGB and resized at pack load.
        scores = {}
        with image.convert("RGB") as rgb, rgb.resize(self._MATCH_SIZE, Image.Resampling.BILINEAR) as capture:
            for identity, template in templates:
                score = normalized_rgb_similarity(capture, template)
                scores[identity] = max(score, scores.get(identity, 0.0))
        return sorted(scores.items(), key=lambda row: row[1], reverse=True)

    @property
    def _bundled(self):
        return self.templates

    def _bank(self, image):
        if self.embedded:
            if image.size not in self._accepted_sizes:
                raise ScannerError('matcher_failed','student portrait crop size is unsupported')
            return self._synthetic
        return self._synthetic if self._synthetic is not None and image.size == SIZE else self.templates

    @property
    def identities(self):
        with self._lock:
            bank = self._synthetic if self._synthetic is not None else self._bundled
            return frozenset(identity for identity, _ in bank)

    def match(self, image, **kwargs):
        with self._lock:
            bank = self._bank(image)
            previous = self._templates
            self.templates = bank
            self._last_pack_used = self._synthetic is not None and self.templates is self._synthetic
            try:
                matched = super().match(image, **kwargs)
                if self.templates is self._synthetic and matched.source == 'bundled' and matched.identity in self._synth_ids:
                    matched = replace(matched, source='synth_bank')
                self._last_user_match = matched.identity if matched.source == 'user_confirmed' else None
                return matched
            finally:
                self._templates = previous

    def rank(self, image):
        with self._lock:
            bank = self._bank(image)
            previous = self._templates
            self.templates = bank
            self._last_pack_used = self._synthetic is not None and self.templates is self._synthetic
            self._last_user_match = None
            try:return super().rank(image)
            finally:self._templates = previous

    def evidence_note(self, student_ref):
        base, form = student_meta.split_form_ref(student_ref)
        identity = Path(student_meta.template_path_for_form(base, form)).stem
        if self._last_user_match == identity:
            return 'template_bank=user_confirmed'
        if self._last_pack_used and identity in self._synth_ids:
            return 'template_bank=synth_bank;recipe='+RECIPE+';pack_sha256='+self.pack_receipt['manifest_sha256']
        if self.pack_failure:
            return 'template_bank=bundled;synthetic_unavailable='+self.pack_failure
        if self.pack_receipt and not self._last_pack_used:
            return 'template_bank=bundled;synthetic_unavailable=unverified_roi_size'
        return ''

    def close(self):
        with self._lock:
            # _synthetic shares untouched bundled members; close each image once.
            images={id(image):image for _,image in [*self._decoded.values(),*(self._templates or []),*(self._synthetic or [])]}
            images.update({id(image):image for _,image in self.user_templates.values()})
            for image in images.values():image.close()
            self.user_templates.clear()
