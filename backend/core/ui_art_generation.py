"""Build and publish immutable, content-addressed display-art generations."""
from collections import defaultdict
from itertools import chain

from core import jp_portrait_supplement
from hashlib import sha256
import json
import os
from pathlib import Path, PureWindowsPath
import re
from tempfile import TemporaryDirectory, NamedTemporaryFile

from core.scanner_session import ScannerError
from core.ui_art_sources import PLATES, public_images
from core.windows_filesystem_paths import filesystem_path

RECIPE = Path(__file__).resolve().parents[1] / 'assets/ui/display-art-v1.json'
KEY = re.compile(r'assets/(?:(?:student_portraits|student_elephs|equipment_icons)/|item_icons/[A-Za-z0-9_-]+/)[A-Za-z0-9_-]+\.png')
DIGEST = re.compile(r'[0-9a-f]{64}')
PNG_SIGNATURE = b'\x89PNG\r\n\x1a\n'
REASONS = {'source_missing', 'source_ambiguous', 'recipe_missing', 'decode_failed', 'integrity_failed'}


def unique_pairs(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError('duplicate manifest key')
    return result


def safe_child(root, relative):
    path = root
    for part in ('', *relative.split('/')):
        path = path / part
        try:
            st = path.lstat()
        except FileNotFoundError:
            continue
        if path.is_symlink() or getattr(st, 'st_file_attributes', 0) & 0x400:
            raise ValueError('linked display artwork')
    return path


def empty(state):
    return dict(state=state, generation_sha256=None, catalog_sha256=None, bundle_revision=None,
                recipe_sha256=None, available=None, total=None, failed=None)


class DisplayArt:
    def __init__(self, user_root, recipe=RECIPE, renderer=public_images):
        self.user_root = filesystem_path(user_root)
        self.recipe = Path(recipe)
        self.renderer = renderer

    def _rules_and_portraits(self):
        raw = self.recipe.read_bytes()
        spec = json.loads(raw, object_pairs_hook=unique_pairs)
        rules = spec['entries']
        if spec['version'] != 1 or not rules or len({k.lower() for k in rules}) != len(rules):
            raise ValueError('invalid display recipe')
        for key, address in rules.items():
            if key in PLATES:
                if address != 'cache/sprites/' + PLATES[key]:
                    raise ValueError('invalid plate source')
                continue
            if len(key) > 250 or not KEY.fullmatch(key) or any(PureWindowsPath(p).is_reserved() for p in key.split('/')):
                raise ValueError('invalid display key')
            if not isinstance(address, str) or not re.fullmatch(r'uis/[a-z0-9_/.-]+', address) or '..' in address:
                raise ValueError('invalid public address')
        jp = jp_portrait_supplement
        portraits = jp.read_pack(safe_child(self.user_root, jp.PACK2), with_elephs=True)
        pin = jp.SHA256_2
        if not portraits:
            portraits = jp.read_pack(safe_child(self.user_root, jp.PACK))
            pin = jp.SHA256
        # ㉕ (12-07): a recipe row wins over the pack for the same key (a student released after the pack was
        # made); the pack only fills keys the recipe lacks, so one released student never voids the generation.
        recipe_keys = {key.lower() for key in rules}
        portraits = {key: data for key, data in portraits.items() if key.lower() not in recipe_keys}
        for key in portraits:
            rules[key] = key
        fingerprint = sha256(raw)
        if portraits:
            fingerprint.update(bytes.fromhex(pin))
        return rules, fingerprint.hexdigest(), portraits

    def rules(self):
        rules, fingerprint, _ = self._rules_and_portraits()
        return rules, fingerprint

    def status(self, game, *, check_files=False):
        if not game['valid']:
            return empty('unknown')
        try:
            base = safe_child(self.user_root, 'ui-assets/v1')
            pointer = safe_child(base, 'current.json')
            if not pointer.exists():
                return empty('missing')
            digest = json.loads(pointer.read_bytes(), object_pairs_hook=unique_pairs)['generation_sha256']
            if not isinstance(digest, str) or not DIGEST.fullmatch(digest):
                raise ValueError('invalid generation')
            root = safe_child(base, digest)
            raw = safe_child(root, 'manifest.json').read_bytes()
            if sha256(raw).hexdigest() != digest:
                raise ValueError('invalid generation hash')
            doc = json.loads(raw.decode('utf-8'), object_pairs_hook=unique_pairs)
            if (set(doc) != {'version', 'catalog_sha256', 'bundle_revision', 'recipe_sha256', 'entries'}
                    or type(doc['version']) is not int or doc['version'] != 1
                    or not DIGEST.fullmatch(doc['catalog_sha256']) or not DIGEST.fullmatch(doc['recipe_sha256'])
                    or not isinstance(doc['bundle_revision'], str) or not 1 <= len(doc['bundle_revision']) <= 128):
                raise ValueError('invalid display manifest')
            rules, recipe = self.rules()
            if (doc['catalog_sha256'], doc['bundle_revision'], doc['recipe_sha256']) != (
                    game['catalog_sha256'], game['bundle_revision'], recipe):
                return empty('stale')
            entries = doc['entries']
            if entries.keys() != rules.keys():
                raise ValueError('incomplete generation')
            count = 0
            for key, row in entries.items():
                if row.get('status') == 'failed' and set(row) == {'status','reason'} and row['reason'] in REASONS:
                    continue
                if (set(row) != {'status','bytes','sha256'} or row['status'] != 'available'
                        or type(row['bytes']) is not int or row['bytes'] <= 0 or not DIGEST.fullmatch(row['sha256'])):
                    raise ValueError('invalid display file record')
                if check_files:
                    image = safe_child(root, key)
                    if image.stat().st_size != row['bytes']:
                        raise ValueError('damaged display image')
                    data = image.read_bytes()
                    if not data.startswith(PNG_SIGNATURE) or sha256(data).hexdigest() != row['sha256']:
                        raise ValueError('damaged display image')
                count += 1
            return dict(state='ready' if count == len(entries) else 'partial', generation_sha256=digest,
                        catalog_sha256=doc['catalog_sha256'], bundle_revision=doc['bundle_revision'],
                        recipe_sha256=recipe, total=len(entries), available=count, failed=len(entries)-count)
        except (OSError, ValueError, TypeError, KeyError, AttributeError):
            return empty('invalid')

    def prepare(self, game, cache, progress, cancelled, current):
        def checkpoint():
            if cancelled():
                raise ScannerError('asset_prepare_cancelled', 'display preparation cancelled')

        rules, recipe, portraits = self._rules_and_portraits()
        total = len(rules)
        progress(0, total)
        previous = self.status(game, check_files=True)
        checkpoint()
        if previous['state'] == 'ready' and current() == game:
            progress(total, total)
            return previous
        base = safe_child(self.user_root, 'ui-assets/v1')
        base.mkdir(parents=True, exist_ok=True)
        by_address = defaultdict(list)
        for key, address in rules.items():
            by_address[address].append(key)
        with TemporaryDirectory(prefix='.building-', dir=base) as temporary:
            stage = Path(temporary)
            entries = {}
            native_addresses = [address for address in by_address if address not in portraits]
            native = self.renderer(Path(game['path']), cache, native_addresses, checkpoint)
            supplied = ((key, data, None) for key, data in portraits.items())
            for address, data, reason in chain(native, supplied):
                checkpoint()
                if reason is None and not data.startswith(PNG_SIGNATURE):
                    reason = 'decode_failed'
                for key in by_address[address]:
                    if reason is not None:
                        if reason not in REASONS:
                            raise ValueError('unknown display failure')
                        entries[key] = {'status':'failed', 'reason':reason}
                    else:
                        target = stage / key
                        target.parent.mkdir(parents=True, exist_ok=True)
                        target.write_bytes(data)
                        entries[key] = {'status':'available', 'bytes':len(data), 'sha256':sha256(data).hexdigest()}
                progress(len(entries), total)
            if entries.keys() != rules.keys():
                raise ValueError('incomplete display render')
            manifest = dict(version=1, catalog_sha256=game['catalog_sha256'], bundle_revision=game['bundle_revision'],
                            recipe_sha256=recipe, entries=entries)
            raw = json.dumps(manifest, sort_keys=True, separators=(',', ':')).encode()
            digest = sha256(raw).hexdigest()
            (stage/'manifest.json').write_bytes(raw)
            checkpoint()
            if current() != game:
                raise ScannerError('asset_cache_invalid', 'game changed during display generation')
            target = safe_child(base, digest)
            try:
                stage.rename(target)
            except OSError:
                if not target.is_dir():
                    raise
                # Another identical generation or a damaged prior generation. Repair only changed bytes.
                for key in ['manifest.json', *(k for k,v in entries.items() if v['status'] == 'available')]:
                    dst = safe_child(target, key)
                    src = stage / key
                    if not dst.is_file() or dst.read_bytes() != src.read_bytes():
                        dst.parent.mkdir(parents=True, exist_ok=True)
                        os.replace(src, dst)
            checkpoint()
            if current() != game or self.rules()[1] != recipe:
                raise ScannerError('asset_cache_invalid','display source changed before publication')
            pointer = safe_child(base, 'current.json')
            with NamedTemporaryFile(dir=base, prefix='.pointer-', delete=False) as stream:
                temp = Path(stream.name)
                stream.write(json.dumps({'generation_sha256':digest}).encode())
            try:
                os.replace(temp, pointer)
            finally:
                temp.unlink(missing_ok=True)
        return self.status(game)
