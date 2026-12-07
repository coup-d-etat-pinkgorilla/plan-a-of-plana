"""Read-only catalog and bounded, in-memory previews of production templates.

No extraction, SynthCache, game discovery, repository, or cache writes. A cache
version describes derived inputs; it is not evidence of the active game/session.
"""
from __future__ import annotations

import base64
from copy import deepcopy
from hashlib import sha256
import io
import json
from pathlib import Path
import re

from tools.metadata_manager_read import digest, source, status
from tools.metadata_manager_targets import attribute_render_label, generated_grid_icon, generated_inventory_detail
from tools.metadata_manager_student_templates import student_template_label

RESOLUTIONS = ('1280x720', '1920x1080', '2560x1440')
MAX_PNG = 1048576
IDENT = re.compile(r'[a-zA-Z0-9_.:-]{1,256}\Z')


def safe_path(root, relative):
    if not isinstance(relative, str) or '\\' in relative or ':' in relative:
        raise ValueError('invalid member')
    parts = relative.split('/')
    if any(p in ('', '.', '..') for p in parts):
        raise ValueError('invalid member')
    path = root.joinpath(*parts)
    if path.is_symlink() or not path.resolve().is_relative_to(root.resolve()):
        raise ValueError('invalid member')
    return path


def read_json(path, limit=16 * MAX_PNG):
    if path.stat().st_size > limit:
        raise ValueError('oversized metadata')
    raw = path.read_bytes()
    if len(raw) > limit:
        raise ValueError('oversized metadata')
    return json.loads(raw), sha256(raw).hexdigest()


def dimensions(size):
    return dict(width=size[0], height=size[1])


def basic_tier_regions(root, image, assets):
    path = 'templates/student_equipment/basic_tier_inner_rois'
    source_name = 'generated:student-equipment-basic-card-inner-v1'
    if (image.get('path'), image.get('scan_kind'), image.get('purpose'), image.get('source_path')) != (
            path+'.png', 'student', 'student-equipment-basic-tier-roi-atlas', source_name):
        return ()
    metadata = [r for r in assets if (r.get('path'), r.get('scan_kind'), r.get('source_path'), r.get('purpose')) ==
                (path+'.json', 'student', source_name, 'student-equipment-basic-tier-roi-metadata')]
    if len(metadata) != 1:
        return ()
    from core.student_equipment_cards import FAMILIES, TIERS
    try:
        document, pin = read_json(safe_path(root, path+'.json'), 128*1024)
        if pin != metadata[0]['sha256'] or document['atlas_path'] != image['path'] or document['atlas_sha256'] != image['sha256']:
            return ()
        records = [(r['family'],r['tier'],tuple(r['atlas_box'])) for r in document['records']]
        expected_slots = {(x,y,x+70,y+40) for x in range(0,700,70) for y in range(0,360,40)}
        if (len(records) != 90 or {box for _,_,box in records} != expected_slots or
                any(type(i) is not int for _,_,box in records for i in box) or
                {(f,t) for f,t,_ in records} != {(f,t) for f in FAMILIES for t in TIERS}):
            return ()
        return records
    except (OSError, ValueError, TypeError, KeyError):
        return ()


def png_image(image):
    if not (0 < image.width <= 2048 and 0 < image.height <= 2048
            and image.width * image.height <= MAX_PNG):
        raise ValueError('oversized preview')
    with image.convert('RGBA') as rgba:
        pixels = sha256(rgba.tobytes()).hexdigest()
        output = io.BytesIO()
        rgba.save(output, format='PNG')
    raw = output.getvalue()
    if len(raw) > MAX_PNG:
        raise ValueError('oversized preview')
    return dict(mime='image/png', encoding='base64', data=base64.b64encode(raw).decode('ascii'),
                sha256=sha256(raw).hexdigest(), pixel_sha256=pixels, dimensions=dimensions(image.size))


class PreviewCatalog:
    def __init__(self, *, registered_root=None, extracted_root=None, generator_path=None, spec_path=None, names=None,
                 registered_ref=None, portraits=None):
        self.entries, self.pins, self.versions = {}, {}, []
        self.names = names or {}
        self.portraits = portraits or {}
        self.registered_ref = registered_ref
        self.generator_pin = self._pin(generator_path)
        self.spec_pin = self._pin(spec_path)
        self.grid_localization = {}
        if spec_path is not None and Path(spec_path).name == "ba-ui-template-spec-v1.json":
            try:
                source_path = safe_path(Path(spec_path).parent, "item-rarity-v1.json")
                metadata, local_pin = read_json(source_path)
                self.grid_localization = {
                    key: row["name_kr"] for key, row in metadata["items"].items()
                    if isinstance(row, dict) and isinstance(row.get("name_kr"), str) and row["name_kr"]
                }
                self.pins[source_path.name] = local_pin
            except (OSError, ValueError, KeyError, AttributeError, TypeError):
                pass
        self.registered_ok = self.derived_ok = False
        if registered_root is not None:
            self._registered(Path(registered_root))
        if extracted_root is not None:
            self._derived(Path(extracted_root))
        self.snapshot = digest([self.pins, 'student-review-v2', self.portraits])

    def _pin(self, path):
        try:
            value = sha256(Path(path).read_bytes()).hexdigest()
            self.pins[Path(path).name] = value
            return value
        except (TypeError, OSError):
            return None

    def _registered(self, root):
        from core.recognition_assets import RecognitionAssetCatalog
        try:
            manifests = ('manifest.json', *RecognitionAssetCatalog.AUXILIARY_MANIFESTS)
            entries = {}
            for name in manifests:
                path = safe_path(root, name)
                if not path.is_file():
                    if name == 'manifest.json':
                        return
                    continue
                data, pin = read_json(path)
                if data.get('version') != 1 or not isinstance(data.get('assets'), list):
                    raise ValueError('invalid manifest')
                self.pins['registered:' + name] = pin
                for raw in data['assets']:
                    relative = raw.get('path', '')
                    # Only registered assets, never adaptive samples/holdout directories.
                    if not relative.lower().endswith('.png'):
                        continue
                    safe_path(root, relative)
                    key = 'registered.' + digest(relative)
                    identity = raw.get('identity')
                    identity = identity if isinstance(identity, str) and IDENT.fullmatch(identity) else key
                    if generated_grid_icon(raw):
                        identity = raw['item_id']
                    category = raw.get('scan_kind', 'other')
                    category = category if isinstance(category, str) and IDENT.fullmatch(category) else 'other'
                    binding = raw.get('identity_value')
                    if category == 'inventory' and generated_inventory_detail(raw) and isinstance(binding, str):
                        parts = binding.split(':')
                        if len(parts) == 2 and all(IDENT.fullmatch(part) for part in parts):
                            category, identity = parts
                    row = dict(id=key, identity=identity, label=self.names.get(identity) or Path(relative).stem,
                        category_id=category, role='recognition', variant='runtime',
                        representation='registered_template', resolution_id=None, dimensions=None,
                        pixel_sha256=None, status=status(text='등록된 인식 자산 · 이미지 검증 전'),
                        source=source('recognition_manifest', pin,
                                      self.registered_ref + '/' + name if self.registered_ref else None), recipe=None)
                    if (raw.get('category') == 'equipment' and generated_grid_icon(raw)
                            and identity.endswith('_Piece') and not self.names.get(identity)):
                        equipment_name = self.names.get(identity.removesuffix('_Piece'))
                        if equipment_name:
                            row['label'] = f'{equipment_name} · 설계도'
                    if (generated_grid_icon(raw) and row["label"] == Path(relative).stem
                            and identity in self.grid_localization):
                        row["label"] = self.grid_localization[identity]
                    if raw.get('source_path') == 'generated:tactical-rank-gyeonggi-bold-v1':
                        rank = str(raw.get('rank', ''))
                        if raw.get('purpose') == 'tactical-rank-template' and rank.isascii() and rank.isdecimal():
                            row['label'] = rank + '위'
                        elif raw.get('purpose') == 'tactical-rank-glyph-sheet':
                            row['label'] = '순위 판독 글자 · 숫자, 쉼표, 위'
                    entry = dict(kind='registered', root=root, raw=raw)
                    student_label = attribute_render_label(raw) or student_template_label(raw, self.portraits)
                    if student_label:
                        row['label'] = student_label
                    regions = basic_tier_regions(root, raw, data['assets'])
                    if regions:
                        from core.equipment_items import EQUIPMENT_USEALL_ITEMS
                        names = dict(EQUIPMENT_USEALL_ITEMS)
                        for family,tier,box in regions:
                            label = names['Equipment_Icon_'+family+'_Useall_Piece'].removesuffix(' 만능 설계도')
                            card_key = 'registered.'+digest([relative,family,tier,'basic-inner'])
                            inner_row = dict(row,id=card_key,identity=f'{family}.{tier}.basic_inner',
                                             label=f'{label} {tier} · 기본창 티어 판독 영역')
                            entries[card_key] = (inner_row,dict(entry,basic_tier_box=box))
                    if raw.get('purpose') == 'student-equipment-combined-cards':
                        from core.student_equipment_cards import FAMILIES, PREFIX
                        family = Path(relative).stem
                        if (family in FAMILIES and relative == PREFIX+family+'.png'
                                and raw.get('source_path') == 'generated:equipment-gray-card-v1/'+family):
                            from core.equipment_items import EQUIPMENT_USEALL_ITEMS
                            label = dict(EQUIPMENT_USEALL_ITEMS)['Equipment_Icon_'+family+'_Useall_Piece'].removesuffix(' 만능 설계도')
                            for number in range(1,11):
                                for layout,text in (('basic','레벨 비교'),('native','티어 비교')):
                                    card_key = 'registered.'+digest([relative,number,layout])
                                    card_row = dict(row,id=card_key,identity=f'{family}.T{number}.{layout}',
                                                    label=f'{label} T{number} · {text}')
                                    entries[card_key] = (card_row,dict(entry,card=(number,layout)))
                            continue
                    entries[key] = (row, entry)
            self.entries.update(entries)
            self.registered_ok = True
        except (OSError, ValueError, TypeError, KeyError):
            self.registered_ok = False

    def _derived(self, root):
        try:
            children = sorted(root.iterdir()) if root.is_dir() else []
        except OSError:
            return
        from core import recognition_synth as synth
        from core import inventory_colour_roi
        self._pin(inventory_colour_roi.__file__)
        from core.recognition_asset_extract import EXTRACTOR_VERSION
        from core.inventory_catalog import CATALOG
        profiles = {r.item_id: r.profile_id for r in CATALOG}
        registered_details = {(row['category_id'], row['identity']) for row, entry in self.entries.values()
                              if entry['kind'] == 'registered' and entry['raw'].get('purpose') == 'inventory-detail-icon'
                              and generated_inventory_detail(entry['raw'])}
        for child in children:
            if not child.is_dir() or child.is_symlink() or not re.fullmatch('[a-f0-9]{16}', child.name):
                continue
            try:
                manifest, pin = read_json(safe_path(child, 'manifest.json'))
                rarity, rarity_pin = read_json(safe_path(child, 'item-rarity.json'))
                if (manifest.get('extractor_version') != EXTRACTOR_VERSION
                        or manifest.get('rarity_sha256') != rarity_pin
                        or not re.fullmatch('[a-f0-9]{64}', str(manifest.get('catalog_sha256', '')))
                        or manifest['catalog_sha256'][:16] != child.name):
                    continue
                entries = {}
                version = manifest.get('bundle_revision')
                version = str(version) if isinstance(version, (str, int)) else None
                for group in ('items', 'equipment'):
                    for identity, item in sorted(rarity.get(group, {}).items()):
                        if not IDENT.fullmatch(identity):
                            continue
                        if group == 'equipment' and identity.endswith('_Piece') and identity[:-6] in rarity[group]:
                            continue
                        profile = 'equipment' if group == 'equipment' else profiles.get(identity) or 'items'
                        blueprint = group == 'equipment' and item.get('category') not in synth.ITEM_CARD_EQUIPMENT
                        icon = identity + '_Piece' if blueprint and identity + '_Piece' in manifest['icons'] else identity
                        # Missing icons still appear as unverified definitions; selection fails locally.
                        for representation, size in (('normalized_grid', synth.TILE_SIZE), ('detail', synth.DETAIL_SIZE)):
                            if representation == 'detail' and (profile, identity) in registered_details:
                                continue
                            key = 'synth.' + digest([child.name, profile, identity, representation])
                            recipe = self._recipe(synth, blueprint, icon, item, representation)
                            if profile == 'equipment' and representation == 'normalized_grid':
                                recipe['status'] = status(text=(
                                    '제품 합성 전체 이미지 · 색 확인 ROI .20,.12,.80,.66 / .26,.18,.76,.62 · '
                                    'RGB 공동 평균 · 두 영역/두 정합 일치 + 기존 NCC gate 필수'))
                            recipe['input_fingerprint'] = digest([pin, rarity_pin, identity, representation])
                            src = source('synthetic_template_generator', self.generator_pin,
                                         'backend/core/recognition_synth.py', 'generated')
                            src['version_id'] = 'generator-' + str(synth.GENERATOR_VERSION) + (':' + version if version else '')
                            row = dict(id=key, identity=identity, label=self.names.get(identity) or identity,
                                category_id=profile, role='recognition', variant='runtime',
                                representation=representation, resolution_id=None, dimensions=dimensions(size),
                                pixel_sha256=None, status=status(text='현재 생성기 정의 · 생성 및 실제 인식 검증 전'),
                                source=src, recipe=recipe)
                            entries[key] = (row, dict(kind='synth', root=child, manifest=manifest,
                                rarity=rarity, pin=pin, rarity_pin=rarity_pin, profile=profile,
                                icon=icon, identity=identity, representation=representation))
                self.entries.update(entries)
                self.pins['derived:' + child.name] = [pin, rarity_pin]
                from tools.metadata_manager_glyph_preview import add_count_references
                add_count_references(self, child, manifest, pin)
                if version:
                    self.versions.append(version)
                self.derived_ok = True
            except (OSError, ValueError, KeyError, TypeError, AttributeError):
                continue

    def _recipe(self, s, blueprint, icon, item, representation):
        if representation == 'detail':
            crop = tuple(round(v * n) for v, n in zip(s.DETAIL_ROI, (1920, 1080, 1920, 1080)))
            scale, offset, background, size = 1.0, None, 'detail_rgb_181_227_244', s.DETAIL_SIZE
        else:
            x, y, w, h = s.SLOT_CROP_720
            k = s.S_NORMAL / s.S_720
            crop = (1 + round(x*k), 1 + round(y*k), 1 + round((x+w)*k), 1 + round((y+h)*k))
            scale = s.EQUIPMENT_FIT['scale'] if blueprint else s.ICON_SCALE
            offset = s.EQUIPMENT_FIT['offset'] if blueprint else s.ICON_OFFSET
            background = s.card_background_key(item)
            size = s.TILE_SIZE
        return dict(generator_id='recognition_synth', generator_sha256=self.generator_pin,
            spec_sha256=self.spec_pin, input_fingerprint=None, background_key=background,
            icon_key=icon, icon_scale=scale, offset_units=None if offset is None else dict(x=offset[0], y=offset[1]),
            alpha=s.EQUIPMENT_FIT['alpha'] if blueprint and representation == 'normalized_grid' else 1.0,
            crop_px=dict(zip(('left','top','right','bottom'), crop)), normalization=dimensions(size),
            status=status(text='제품 생성 조건 · 1080p 기준 정규화, 실제 세션 은행 미확인'))

    def rows(self, resolution):
        rows = [deepcopy(value[0]) for value in self.entries.values()
                if value[1]['kind'] != 'count_reference' or resolution == '1280x720']
        for row in rows:
            row['resolution_id'] = resolution
        return rows

    def _checked_image(self, root, entry):
        from PIL import Image
        path = safe_path(root, entry['path'])
        if path.stat().st_size > 16 * MAX_PNG:
            raise ValueError('oversized input')
        raw = path.read_bytes()
        if len(raw) > 16 * MAX_PNG or sha256(raw).hexdigest() != entry['sha256']:
            raise ValueError('corrupt input')
        with Image.open(io.BytesIO(raw)) as image:
            if image.format != 'PNG' or image.width * image.height > 16 * MAX_PNG:
                raise ValueError('invalid input image')
            image.load()
            return image.copy(), path, sha256(raw).hexdigest()

    def image(self, key):
        from core import recognition_synth as synth
        row, entry = self.entries[key]
        if entry['kind'] == 'count_reference':
            from tools.metadata_manager_glyph_preview import count_reference_image
            return count_reference_image(entry)
        if entry['kind'] == 'registered':
            image, _, _ = self._checked_image(entry['root'], entry['raw'])
            with image:
                if 'basic_tier_box' in entry:
                    if image.size != (700,360) or image.mode != 'RGB':
                        raise ValueError('unexpected basic equipment tier atlas')
                    with image.crop(entry['basic_tier_box']) as card:
                        return png_image(card)
                if 'card' in entry:
                    from core.student_equipment_cards import StudentEquipmentCards
                    if image.size != (1520,800) or image.mode != 'RGBA':
                        raise ValueError('unexpected equipment card sheet')
                    number,layout = entry['card']
                    with StudentEquipmentCards.crop(image,number,basic=layout=='basic') as card:
                        return png_image(card)
                return png_image(image)
        manifest, root = entry['manifest'], entry['root']
        if (read_json(root/'manifest.json')[1] != entry['pin']
                or read_json(root/'item-rarity.json')[1] != entry['rarity_pin']):
            raise ValueError('changed cache')
        checked = {}
        names = ['Card_Item_Bg_' + n for n in synth.RARITIES]
        for section, name in [('icons', entry['icon']), *[('sprites', n) for n in names]]:
            image, path, pin = self._checked_image(root, manifest[section][name])
            image.close()
            checked[(section, name)] = (path, pin)
        class Cache:
            def icon(self, name): return checked[('icons', name)][0]
            def sprite(self, name): return checked[('sprites', name)][0]
            def font(self, name): return None
        cache = Cache()
        cache.manifest = manifest
        result = synth.synthesize(cache, entry['rarity'], profile=entry['profile'],
                                  identities=[entry['identity']], glyph_sizes=())
        try:
            bank = result.tiles if entry['representation'] == 'normalized_grid' else result.details
            image = png_image(bank[entry['identity']])
            if any(sha256(path.read_bytes()).hexdigest() != pin for path, pin in checked.values()):
                raise ValueError('changed input')
            return image
        finally:
            result.close()

    def preview(self, key, snapshot):
        result = dict(template_id=key, snapshot_id=snapshot, image=None,
            status=status(code='preview_unavailable', text='미리보기 이미지를 읽지 못했습니다.'),
            unavailable_reasons=['template_preview_unavailable'])
        try:
            result['image'] = self.image(key)
            result['status'] = status(code='preview_generated', text='현재 이미지 · 실제 인식 정확도는 미검증입니다.')
            result['unavailable_reasons'] = []
        except Exception:
            # Decoders have their own exception types (including decompression
            # bombs). A bad image must never invalidate an otherwise valid page.
            pass
        return result
