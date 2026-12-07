"""MTW2 read-only generation inspection. No installation, extraction or writes.

Only rows on the requested page are rasterized. Runtime rows must first compare
against their pinned registered PNG. Other rows may have null image hashes until
selected for preview; the contract permits this. All source pins bind snapshot.
"""
from __future__ import annotations

import base64
from copy import deepcopy
from functools import lru_cache
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import unicodedata

from jsonschema import Draft202012Validator
from PIL import Image, __version__ as pillow_version

from tools.metadata_manager_read import ReadError, require, digest, status
from tools.metadata_manager_preview import png_image, safe_path, read_json
from tools.metadata_manager_targets import TARGETS
from tools.template_workbench_catalog import Workbench
from tools.template_workbench_render import checked_bytes

ROOT = Path(__file__).resolve().parents[2]
CONTRACT = ROOT / 'contracts/developer-tools-metadata-generation-v1.schema.json'
METHOD = 'metadata.manager.generation.get'
STATES = dict(runtime_renderer='실행 생성기', bank_decode='등록 마스크 복원', draft='새 합성 초안')
LOCATIONS = {'target.'+key: label for key, label in TARGETS.items() if key != 'other'}
MISSING = dict(student_portrait='portrait_source_and_layout_missing',
    tactical_student='tactical_portrait_source_and_layout_missing', attributes='attribute_source_and_layout_missing')
EXISTING = ('inventory_grid', 'inventory_detail_icon', 'inventory_count')


@lru_cache(maxsize=1)
def schema():
    return json.loads(CONTRACT.read_bytes())


@lru_cache(maxsize=8)
def validator(name):
    return Draft202012Validator({'$ref': '#/$defs/'+name, '$defs': schema()['$defs']})


def normalized(value):
    return unicodedata.normalize('NFKC', value).casefold()


def wire_recipe(recipe):
    result = deepcopy(recipe)
    if result['kind'] in ('runtime_numeric', 'tactical_rank'):
        result.pop('reference')
    elif result['kind'] == 'bank':
        result['record_sha256'] = digest(result.pop('record'))
    return result


def check_row(row):
    validator('row').validate(row)
    recipe = row['recipe']
    if recipe['kind'] in ('runtime_numeric', 'bank'):
        field = recipe['entry']['numeric_field'] if recipe['kind'] == 'runtime_numeric' else recipe['field']
        if row['target'] != 'target.'+field:
            raise ValueError('target does not match recipe')
    if 'size' in recipe and recipe['size'][0]*recipe['size'][1] > 1048576:
        raise ValueError('canvas bounds')
    if recipe['kind'] == 'compose':
        for layer in recipe['layers']:
            if any(a+b > c for a,b,c in zip(layer['at'],layer['recipe']['size'],recipe['size'])):
                raise ValueError('layer outside canvas')


def references(value):
    if isinstance(value, dict):
        if set(value) == {'root', 'path', 'sha256'}:
            yield value
        else:
            for child in value.values():
                yield from references(child)
    elif isinstance(value, list):
        for child in value:
            yield from references(child)


def check_reference(roots, ref):
    if not validator('pin').is_valid(ref):
        raise ValueError('invalid input pin')
    root = Path(roots[ref['root']])
    # Reject every linked component, including links that still resolve inside.
    if root.is_symlink():
        raise ValueError('linked root')
    current = root
    for part in ref['path'].split('/'):
        current /= part
        if current.is_symlink() or getattr(current, 'is_junction', lambda: False)():
            raise ValueError('linked source')
    return checked_bytes(root, ref['path'], ref['sha256'])


def code_pins():
    files = [Path(__file__), CONTRACT,
        *[ROOT/'backend/tools'/name for name in ('template_workbench_catalog.py',
            'template_workbench_render.py', 'metadata_manager_preview.py', 'metadata_manager_targets.py',
            'metadata_manager_read.py', 'export_tactical_rank_assets.py')],
        ROOT/'backend/core/student_numeric_renderer.py', ROOT/'backend/core/student_scan_recognizer.py',
        ROOT/'backend/core/recognition_assets.py']
    return {p.relative_to(ROOT).as_posix(): sha256(p.read_bytes()).hexdigest() for p in files}


class ReadModel:
    def __init__(self, workbench=None, *, source_pins=None, implementation_pins=None):
        self.workbench = workbench
        self.rows = deepcopy(workbench.rows) if workbench else []
        self.source_pins = list(source_pins or [])
        self.implementation_pins = implementation_pins
        self.snapshot = digest(dict(inputs=self.source_pins, code=implementation_pins,
            rows=self.rows, schema=schema(), pillow=pillow_version, available=workbench is not None))
        self.index = {row['id']: row for row in self.rows}
        if len(self.index) != len(self.rows):
            raise ValueError('duplicate generation id')
        self.rendered = {}

    def check_sources(self):
        if self.workbench is None:
            return
        try:
            for ref in self.source_pins:
                check_reference(self.workbench.roots, ref)
            if self.implementation_pins is not None and code_pins() != self.implementation_pins:
                raise ValueError('generator changed')
        except (OSError, ValueError, KeyError):
            raise ReadError('StaleSnapshot', '입력 자료가 바뀌었습니다. 목록부터 다시 읽어 주세요.') from None

    def envelope(self, data, reasons=()):
        return dict(schema_version=1, availability='unavailable' if data is None else 'partial' if reasons else 'available',
            snapshot_id=self.snapshot, state_revision=None, data=data, unavailable_reasons=list(reasons))

    def image(self, row):
        if row['id'] not in self.rendered:
            with self.workbench.image(row) as image:
                png = png_image(image)
                parity = 'not_checked'
                if row['state'] == 'runtime_renderer':
                    raw = check_reference(self.workbench.roots, row['recipe']['reference'])
                    with Image.open(BytesIO(raw)) as expected:
                        if expected.format != 'PNG' or expected.width*expected.height > 1048576:
                            raise ValueError('invalid reference PNG')
                        with expected.convert('RGBA') as rgba, image.convert('RGBA') as actual:
                            parity = 'equal' if actual.size == rgba.size and actual.tobytes() == rgba.tobytes() else 'different'
                self.rendered[row['id']] = (png, parity)
        return self.rendered[row['id']]

    def wire_row(self, row):
        runtime = row['state'] == 'runtime_renderer'
        png, parity = self.image(row) if runtime or row['id'] in self.rendered else (None, 'not_checked')
        size = row['recipe'].get('size')
        return dict(id=row['id'], target='target.'+row['target'], label=row['label'], state=row['state'],
            runtime_parity=parity, basis=row['basis'], recipe=wire_recipe(row['recipe']), resolution_id=None,
            dimensions=png['dimensions'] if png else dict(zip(('width','height'), size)) if size else None,
            png_sha256=png['sha256'] if png else None, pixel_sha256=png['pixel_sha256'] if png else None,
            status=status(code='generation_review', text='생성 검수 그림 · 실행 인식에 쓰이지 않습니다.'))

    def coverage(self):
        result = []
        for target, label in LOCATIONS.items():
            key = target.removeprefix('target.')
            counts = {s: sum(r['target'] == key and r['state'] == s for r in self.rows) for s in STATES}
            state, reason = ('existing_recognition_generator', 'existing_inventory_generator') if key in EXISTING else (
                ('missing_source', MISSING[key]) if key in MISSING else ('generated', 'generation_recipes_available'))
            result.append(dict(target=target, label=label, state=state, reason=reason, counts=counts))
        return result

    def handle(self, params):
        if params['snapshot_id'] is not None and params['snapshot_id'] != self.snapshot:
            raise ReadError('StaleSnapshot', '자료가 바뀌었습니다. 목록부터 다시 읽어 주세요.')
        if self.workbench is None:
            return self.envelope(None, ['generation_inputs_unavailable'])
        self.check_sources()
        query = normalized(params['query'])
        chosen_f, chosen_t = set(params['filter_ids']), set(params['target_ids'])
        base = [r for r in self.rows if query in normalized(' '.join((r['label'], r['id'], 'target.'+r['target'])))]
        def picked(row, fs, ts):
            return (not fs or row['state'] in fs) and (not ts or 'target.'+row['target'] in ts)
        selected = sorted((r for r in base if picked(r, chosen_f, chosen_t)), key=lambda r:r['id'])
        scope = digest([query, sorted(chosen_f), sorted(chosen_t)])
        offset = 0
        if params['cursor'] is not None:
            try:
                cursor = json.loads(base64.b64decode(params['cursor'].encode('ascii'), altchars=b'-_', validate=True))
                require(type(cursor) is dict and set(cursor) == {'snapshot', 'scope', 'offset'})
                require(type(cursor['offset']) is int and cursor['offset'] >= 0)
                require(type(cursor['snapshot']) is str and type(cursor['scope']) is str)
                if cursor['snapshot'] != self.snapshot or cursor['scope'] != scope:
                    raise ReadError('StaleSnapshot', '목록 조건이 바뀌었습니다. 처음부터 다시 읽어 주세요.')
                require(cursor['offset'] <= len(selected))
                offset = cursor['offset']
            except ReadError:
                raise
            except (ValueError, TypeError, UnicodeError):
                raise ReadError('Validation', '목록 이어읽기 값이 올바르지 않습니다.') from None
        preview = None
        if params['preview_id'] is not None:
            if params['preview_id'] not in self.index:
                raise ReadError('NotFound', '생성 정의를 찾을 수 없습니다.')
            preview = dict(template_id=params['preview_id'], snapshot_id=self.snapshot, image=None,
                status=status(code='preview_unavailable', text='검수 이미지를 만들지 못했습니다.'),
                unavailable_reasons=['template_preview_unavailable'])
            try:
                png, _ = self.image(self.index[params['preview_id']])
                preview.update(image=png, status=status(code='generation_review', text='실행 인식 미적용 검수 이미지'), unavailable_reasons=[])
            except (OSError, ValueError, TypeError, KeyError):
                pass
        end = offset + params['limit']
        try:
            rows = [self.wire_row(row) for row in selected[offset:end]]
        except (OSError, ValueError, TypeError, KeyError):
            # Missing comparison evidence can never emit a runtime parity guess.
            return self.envelope(None, ['generation_inputs_unavailable'])
        self.check_sources()
        next_cursor = None if end >= len(selected) else base64.urlsafe_b64encode(json.dumps(
            dict(snapshot=self.snapshot, scope=scope, offset=end), separators=(',',':')).encode()).decode()
        return self.envelope(dict(apply_supported=False, rows=rows, total=len(selected), next_cursor=next_cursor,
            filters=[dict(id=s,label=label,count=sum(picked(r,{s},chosen_t) for r in base)) for s,label in STATES.items()],
            categories=[dict(id=t,label=label,count=sum(picked(r,chosen_f,{t}) for r in base)) for t,label in LOCATIONS.items()],
            coverage=self.coverage(), preview=preview), ['draft_layout_unverified', 'generation_source_missing'])


def extracted_root(root):
    root = Path(root)
    if root.is_symlink():
        raise ValueError('linked cache root')
    if (root/'manifest.json').is_file():
        return root
    from core.recognition_asset_extract import EXTRACTOR_VERSION
    candidates = []
    for child in root.iterdir():
        if child.is_symlink() or not child.is_dir() or not re.fullmatch('[a-f0-9]{16}', child.name):
            continue
        try:
            manifest, _ = read_json(safe_path(child, 'manifest.json'))
            if manifest.get('extractor_version') == EXTRACTOR_VERSION and manifest.get('catalog_sha256', '')[:16] == child.name:
                candidates.append(child)
        except (OSError, ValueError):
            continue
    if not candidates:
        raise ValueError('no extracted inputs')
    # Deterministic local cache selection, not a claim about the running game.
    return max(candidates, key=lambda p: ((p/'manifest.json').stat().st_mtime_ns, p.name))


def load_model(registered=None, extracted=None):
    from core.runtime_paths import resolve_recognition_asset_dir, resolve_extracted_asset_root
    try:
        registered = Path(registered) if registered is not None else resolve_recognition_asset_dir()
        extracted = extracted_root(extracted if extracted is not None else resolve_extracted_asset_root())
        implementation = code_pins()
        pins = []
        # Catalogs define the set of rows, so they also participate in snapshot.
        from core.recognition_assets import RecognitionAssetCatalog
        for name in ('manifest.json', *RecognitionAssetCatalog.AUXILIARY_MANIFESTS):
            path = safe_path(registered, name)
            if path.is_file():
                _, pin = read_json(path)
                pins.append(dict(root='registered',path=name,sha256=pin))
        workbench = Workbench(registered, extracted)
        pins.extend(workbench.inputs.values())
        pins.extend(references(workbench.rows))
        pins = list({(r['root'],r['path'],r['sha256']):r for r in pins}.values())
        for ref in pins:
            check_reference(workbench.roots, ref)
        for row in workbench.rows:
            probe = dict(id=row['id'],target='target.'+row['target'],label=row['label'],state=row['state'],
                runtime_parity='equal' if row['state']=='runtime_renderer' else 'not_checked', basis=row['basis'],
                recipe=wire_recipe(row['recipe']),resolution_id=None,dimensions=None,png_sha256=None,pixel_sha256=None,status=status())
            check_row(probe)
        model = ReadModel(workbench, source_pins=pins, implementation_pins=implementation)
        validator('coverage').validate(model.coverage())
        model.check_sources()
        return model
    except ReadError:
        raise
    except Exception:
        # Input errors are a closed availability state; never disclose paths.
        return ReadModel()


def dispatch(request, factory=load_model):
    try:
        require(type(request) is dict and validator('request').is_valid(request))
        # JSON Schema considers 1.0 an integer; Python slices and the strict
        # client decoder require integer tokens. Reject before loading sources.
        require(type(request['version']) is int and type(request['params']['limit']) is int)
        return dict(version=1,ok=True,result=factory().handle(request['params']))
    except ReadError as exc:
        return dict(version=1,ok=False,error=dict(type=exc.kind,message=exc.message))
    except Exception:
        return dict(version=1,ok=False,error=dict(type='Internal',message='생성 검수 자료를 읽지 못했습니다.'))
