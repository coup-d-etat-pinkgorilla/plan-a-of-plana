"""Development recipes for every recognition location, with explicit gaps.

Draft recipes do NOT claim production geometry. Missing source art is never
replaced with a look-alike, a user's capture, or a frontend UI asset.
"""
from __future__ import annotations

from hashlib import sha256
import json
from pathlib import Path

from tools.metadata_manager_targets import TARGETS
from tools.template_workbench_render import checked_bytes, mask_from_record, render

NUMERIC_SPEC = 'templates/student_numeric_synthetic/renderer_spec.json'
BANKS = {
    'studio': 'templates/student_numeric_studio/position_digit_bank.json',
    'equipment_position': 'templates/student_equipment/basic_position_digits.json',
    'whole': 'templates/student_numeric_synthetic/whole_value_bank.json',
}
# These are authoring seed values, not inferred game font sizes or calibrated
# thresholds. Each draft receipt carries these exact assumptions.
TEXT_DOMAINS = {
    'combat': [str(i) for i in range(10)],
    'basic_skill': [str(i) for i in range(1, 11)] + ['M'],
    'level_menu': [str(i) for i in range(10)],
    'skill_menu': [str(i) for i in range(1, 11)] + ['MAX', '확인'],
    'potential': [str(i) for i in range(51)],
    'entry': ['학생', '학생 정보'],
    'panel': ['기본 정보', '레벨', '스킬', '성급', '장비', '전용무기', '잠재력'],
    'weapon_menu_level': [str(i) for i in range(10)],
    'weapon_state': ['미보유', '잠김'],
    'equipment_level': [str(i) for i in range(10)],
    'equipment_tier': ['T' + str(i) for i in range(1, 11)],
    'equipment_flag': ['미장착', 'MAX'],
    'equipment_favorite': ['T1', 'T2'],
    'equipment_control': ['강화', '확인'],
    'inventory_detail_name': ['검수용 아이템 이름'],
    'inventory_detail_count': [str(i) for i in range(10)] + ['K', '보유 수량'],
    'inventory_page': ['아이템', '장비'],
    'inventory_navigation': ['필터', '정렬', '초기화', '확인'],
    'tactical_rank': [str(i) for i in range(10)],
    # Deliberately fictitious. Never read or publish actual opponent names.
    'tactical_name': ['검수표본'],
}
GAPS = {
    'student_portrait': '학생 원본 초상 텍스처가 현재 추출 cache에 없음 · 카드 배치/ROI 매핑 필요',
    'tactical_student': '전술대항전 원본 초상 및 슬롯 배치/ROI 매핑 필요',
    'attributes': '공격·방어·역할 원본 스프라이트와 색상/ROI 매핑 필요',
}


def pinned_json(root, relative):
    from tools.metadata_manager_preview import safe_path, read_json
    data, pin = read_json(safe_path(root, relative))
    return data, dict(root='registered', path=relative, sha256=pin)


class Workbench:
    def __init__(self, registered_root, extracted_root):
        self.roots = dict(registered=Path(registered_root), extracted=Path(extracted_root))
        self.rows = []
        self.inputs = {}
        self.gaps = dict(GAPS)
        self._registered()
        self._extracted()

    def add(self, target, key, label, recipe, *, state='draft', basis='authoring_seed'):
        if target not in TARGETS or target == 'other':
            raise ValueError('unknown comparison location')
        if state not in ('draft', 'runtime_renderer', 'bank_decode'):
            raise ValueError('invalid provenance state')
        self.rows.append(dict(id=key, target=target, label=label, state=state,
            basis=basis, recipe=recipe, runtime_installed=False))

    def _registered(self):
        root = self.roots['registered']
        spec, spec_ref = pinned_json(root, NUMERIC_SPEC)
        self.inputs['numeric_spec'] = spec_ref
        font = dict(root='registered', **{k: spec['font'][k] for k in ('path', 'sha256')})
        checked_bytes(root, font['path'], font['sha256'])
        self.inputs['numeric_font'] = font
        from core.recognition_assets import RecognitionAssetCatalog
        catalog = RecognitionAssetCatalog(root)
        self.rank_refs = {}
        for raw in catalog.load()['assets']:
            if raw.get('source_path') == 'generated:tactical-rank-gyeonggi-bold-v1':
                if raw.get('purpose') == 'tactical-rank-glyph-sheet':
                    sample = 'glyph_sheet'
                elif raw.get('purpose') == 'tactical-rank-template':
                    sample = raw['rank']
                else:
                    raise ValueError('unknown rank asset')
                if sample in self.rank_refs:
                    raise ValueError('duplicate rank generation reference')
                self.rank_refs[sample] = dict(root='registered', path=raw['path'], sha256=raw['sha256'])
            if raw.get('purpose') != 'student-synthetic-digit-template' or not raw['path'].endswith('.png'):
                continue
            field = raw['numeric_field']
            key = f"numeric.{field}.{raw['layout_width']}.{raw['position']}.{raw['digit']}.{raw['font_size']}"
            recipe = dict(kind='runtime_numeric', entry={k: raw[k] for k in
                ('numeric_field', 'layout_width', 'position', 'digit', 'font_size')},
                font=font, spec=spec_ref, reference=dict(root='registered',
                    path=raw['path'], sha256=raw['sha256']))
            self.add(field, key, f"{raw['digit']} · {raw['layout_width']}자리/{raw['position']+1} · em{raw['font_size']}",
                     recipe, state='runtime_renderer', basis='core.student_numeric_renderer')
        for name, relative in BANKS.items():
            bank, ref = pinned_json(root, relative)
            self.inputs[name] = ref
            if name == 'whole':
                records = [(field, f'{field}:{r["value"]}', r, bank['match_size'])
                    for field, group in bank['fields'].items() for r in group['templates']]
            elif name == 'studio':
                records = [(r['field'], r['roi'] + ':' + r['digit'], r, [r['width'], r['height']])
                    for r in bank['templates']]
            else:
                records = [('equipment_level', f'{r["position"]}:{r["digit"]}', r, [20, 28])
                    for r in bank['templates']]
            for index, (field, label, record, dimensions) in enumerate(records):
                self.add(field, f'bank.{name}.{index}', label,
                    dict(kind='bank', source=ref, index=index, field=field,
                         size=dimensions, record={k:record[k] for k in ('bits_hex', 'ink', 'pixels')}),
                    state='bank_decode', basis='registered_bitset_decode_not_new_font_synthesis')

    def _extracted(self):
        root = self.roots['extracted']
        manifest, _ = pinned_json(root, 'manifest.json')
        self.inputs['extracted_manifest'] = dict(root='extracted', path='manifest.json',
            sha256=sha256((root/'manifest.json').read_bytes()).hexdigest())
        if self.rank_refs:
            if set(self.rank_refs) != {'glyph_sheet','5','6','7','8'}:
                raise ValueError('incomplete rank generation references')
            bold = manifest['fonts']['GyeonggiTitle-Bold']
            font = dict(root='extracted', path=bold['path'], sha256=bold['sha256'])
            for sample, ref in self.rank_refs.items():
                label = '순위 판독 글자 · 숫자, 쉼표, 위' if sample == 'glyph_sheet' else sample + '위'
                self.add('tactical_rank', 'rank.' + sample, label, dict(kind='tactical_rank',
                    sample=sample,font=font,reference=ref),state='runtime_renderer',basis='tools.export_tactical_rank_assets')
        medium = manifest.get('fonts', {}).get('GyeonggiTitle-Medium')
        if medium:
            font = dict(root='extracted', **{k:medium[k] for k in ('path', 'sha256')})
            for target, texts in TEXT_DOMAINS.items():
                if target == 'tactical_rank' and self.rank_refs:
                    continue
                for index, text in enumerate(texts):
                    self.add(target, f'draft.{target}.{index}', text,
                        dict(kind='text', size=[256, 64], text=text, font=font, font_size=28,
                             fill=[255,255,255,255], stroke=1, outline=[80,88,120,255], shear=0),
                        basis='draft_medium28_centered_not_game_geometry')
        else:
            for target in TEXT_DOMAINS:
                self.gaps[target] = '검증 가능한 GyeonggiTitle-Medium 추출 폰트 필요'
        sprites = manifest.get('sprites', {})
        def sprite(key, dimensions):
            entry = sprites.get(key)
            if entry is None:
                raise ValueError('missing required sprite: ' + key)
            return dict(kind='sprite', size=dimensions, source=dict(root='extracted',
                **{k:entry[k] for k in ('path', 'sha256')}))
        for target, maximum in [('star',5), ('weapon_menu_star',4)]:
            if 'Common_Icon_Formation_Star' not in sprites:
                self.gaps[target] = '별 원본 스프라이트 필요'
                continue
            for count in range(1, maximum+1):
                self.add(target, f'draft.{target}.{count}', f'{count}성 · 배치 초안',
                    dict(kind='compose',size=[maximum*36,40],layers=[dict(at=[i*36,4],
                        recipe=sprite('Common_Icon_Formation_Star',[32,32])) for i in range(count)]),
                    basis='extracted_star_art_draft32px_spacing36px')
        for target, key in [('weapon_state','Common_Icon_Lock'),
                            ('equipment_control','Common_Icon_Check_B'),
                            ('equipment_background','Card_Bg')]:
            if key in sprites:
                self.add(target, 'draft.sprite.'+target, key, sprite(key,[96,80]),
                         basis='extracted_sprite_draft96x80_not_runtime_roi')
            else:
                self.gaps[target] = '원본 스프라이트 필요: ' + key
        # Existing runtime generators remain accessible in the metadata manager;
        # the new tool does not duplicate thousands of already-visible variants.
        for target in ('inventory_grid','inventory_detail_icon','inventory_count'):
            self.gaps.setdefault(target, '기존 메타데이터 관리자 생성기 연결 유지 · 이 검수표는 새 항목 중심')

    def image(self, row):
        recipe = row['recipe']
        if recipe['kind'] == 'tactical_rank':
            from tools.export_tactical_rank_assets import images_from_font
            font = recipe['font']
            blob = checked_bytes(self.roots[font['root']],font['path'],font['sha256'])
            for _, image, fields in images_from_font(blob):
                if fields.get('rank','glyph_sheet') == recipe['sample']:
                    return image
                image.close()
            raise ValueError('unknown rank sample')
        if recipe['kind'] == 'runtime_numeric':
            from core.student_numeric_renderer import render_numeric_template
            from io import BytesIO
            from PIL import Image
            spec_ref, font_ref = recipe['spec'], recipe['font']
            fields = json.loads(checked_bytes(self.roots[spec_ref['root']], spec_ref['path'], spec_ref['sha256']))['fields']
            font_data = checked_bytes(self.roots[font_ref['root']], font_ref['path'], font_ref['sha256'])
            # Production renderer expects a filesystem path. Validate both sides
            # of the call; never accept a preview whose font changed meanwhile.
            path = self.roots[font_ref['root']] / font_ref['path']
            raw = render_numeric_template(path, recipe['entry'], fields)
            if checked_bytes(self.roots[font_ref['root']], font_ref['path'], font_ref['sha256']) != font_data:
                raise ValueError('font changed')
            with Image.open(BytesIO(raw)) as image:
                return image.copy()
        if recipe['kind'] == 'bank':
            ref = recipe['source']
            checked_bytes(self.roots[ref['root']], ref['path'], ref['sha256'])
            return mask_from_record(recipe['record'], recipe['size'])
        return render(recipe, self.roots)

    def coverage(self):
        result = []
        for target, label in TARGETS.items():
            if target == 'other':
                continue
            rows = [r for r in self.rows if r['target'] == target]
            result.append(dict(target=target, label=label, recipes=len(rows),
                states=sorted({r['state'] for r in rows}),
                note=self.gaps.get(target, '초안 배치/색상은 육안 검수와 실물 대조 필요' if
                    any(r['state']=='draft' for r in rows) else '실행 생성기 또는 등록 은행 시각화 · 실기 성공 보장 아님')))
        return result
