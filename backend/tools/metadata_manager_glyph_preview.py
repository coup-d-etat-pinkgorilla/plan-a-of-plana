"""Procedural count-bank definitions; list without rendering or mutable caches."""
from hashlib import sha256
from pathlib import Path

from tools.metadata_manager_read import digest, source, status


def add_count_references(catalog, root, manifest, manifest_pin):
    from tools.metadata_manager_preview import safe_path
    from core.inventory_quantity_reader.reference_preview import CHARACTERS, variants
    font = manifest.get('fonts', {}).get('GyeonggiTitle-Bold')
    if not isinstance(font, dict) or not isinstance(font.get('sha256'), str):
        return
    try:
        safe_path(root, font['path'])
    except (ValueError, KeyError, TypeError):
        return
    backend = Path(__file__).resolve().parents[1]
    code = {p.relative_to(backend).as_posix(): sha256(p.read_bytes()).hexdigest()
            for p in sorted((backend/'core/inventory_quantity_reader').glob('*.py'))}
    for name in ('recognition_synth.py', 'recognition_thresholds.py'):
        code['core/'+name] = sha256((backend/'core'/name).read_bytes()).hexdigest()
    code_pin = digest(code)
    catalog.pins['count_reference_code'] = code_pin
    catalog.pins['count_reference_font:' + root.name] = font['sha256']
    from core.inventory_quantity_reader.rtl_templates import FONT_SHA256, META
    if font['sha256'] == FONT_SHA256:
        catalog.pins['count_rtl_bank'] = META['array_sha256']
        for char in CHARACTERS:
            identity = f'count.{char}.rtl.source44'
            key = 'count.' + digest([root.name, identity])
            recipe = dict(generator_id='inventory_quantity_reader.RtlQuantityReader',
                generator_sha256=code_pin, spec_sha256=META['array_sha256'],
                input_fingerprint=digest([font['sha256'], code_pin, identity, META['array_sha256']]),
                background_key='continuous_density_0_background_255_ink', icon_key=identity,
                icon_scale=None, offset_units=None, alpha=None, crop_px=None, normalization=None,
                status=status(text='실제 역방향 판독 템플릿 · source44 · 크기 정규화 없음'))
            row = dict(id=key, identity=identity, label=f'{char} · 역방향 source44 · 원래 크기 · 720p',
                category_id='inventory', role='recognition', variant='runtime', representation='normalized_grid',
                resolution_id='1280x720', dimensions=None, pixel_sha256=None,
                status=status(text='현재 목록 수량 판독 템플릿 · 검토 전용 · 1280×720'),
                source=source('procedural_count_reference', code_pin,
                    'backend/core/inventory_quantity_reader/rtl_reader.py', 'generated'), recipe=recipe)
            catalog.entries[key] = (row, dict(kind='count_reference', root=root,
                font=dict(font), variant='rtl_source44', char=char, pin=manifest_pin))
        return
    for index, variant in enumerate(variants()):
        em, shear, phase = variant
        phase_label = 'legacy' if phase is None else f'{phase[0]}/4,{phase[1]}/4'
        for char in CHARACTERS:
            identity = f'count.{char}.em{em}.shear{round(shear*10)}.phase{index:03d}'
            key = 'count.' + digest([root.name, identity])
            label = f'{char} · em{em} · 기울기{shear:.1f} · 위상{phase_label} · 720p'
            recipe = dict(generator_id='inventory_quantity_reader.PrepProbe',
                generator_sha256=code_pin, spec_sha256=None,
                input_fingerprint=digest([font['sha256'], code_pin, identity]),
                background_key='ink_mask_0_background_255_ink', icon_key=identity,
                icon_scale=None, offset_units=None, alpha=None, crop_px=None, normalization=None,
                status=status(text='실제 PrepProbe 정규화 reference · 1280×720 · 세션 학습 표본 제외'))
            row = dict(id=key, identity=identity, label=label, category_id='inventory',
                role='recognition', variant='runtime', representation='normalized_grid',
                resolution_id='1280x720', dimensions=None, pixel_sha256=None,
                status=status(text='현재 목록 수량 판독 은행 · 1280×720 전용'),
                source=source('procedural_count_reference', code_pin,
                    'backend/core/inventory_quantity_reader/prep_reader.py', 'generated'), recipe=recipe)
            catalog.entries[key] = (row, dict(kind='count_reference', root=root,
                font=dict(font), variant=variant, char=char, pin=manifest_pin))


def count_reference_image(entry):
    from tools.metadata_manager_preview import safe_path, read_json, png_image, MAX_PNG
    from core.inventory_quantity_reader.reference_preview import reference
    root, font = entry['root'], entry['font']
    if read_json(root/'manifest.json')[1] != entry['pin']:
        raise ValueError('changed cache')
    path = safe_path(root, font['path'])
    if path.stat().st_size > 16*MAX_PNG:
        raise ValueError('oversized font')
    raw = path.read_bytes()
    if len(raw) > 16*MAX_PNG or sha256(raw).hexdigest() != font['sha256']:
        raise ValueError('corrupt font')
    if entry['variant'] == 'rtl_source44':
        from PIL import Image
        import numpy as np
        from core.inventory_quantity_reader.rtl_templates import BANK, FONT_SHA256, ensure_bank
        if font['sha256'] != FONT_SHA256:
            raise ValueError('unexpected RTL font')
        ensure_bank(path)
        preview = Image.fromarray(np.rint(BANK[entry['char']+'_t']*255).astype('uint8'))
    else:
        preview = reference(path, entry['variant'], entry['char'])
    with preview as image:
        result = png_image(image)
    if sha256(path.read_bytes()).hexdigest() != font['sha256']:
        raise ValueError('changed font')
    return result
