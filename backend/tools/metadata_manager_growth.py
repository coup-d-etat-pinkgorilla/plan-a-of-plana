"""Static cost-table views; no current student, goals, or inventory reads."""
from tools.metadata_manager_read import source, status

CATEGORIES = (('level', '레벨'), ('ex_skill', 'EX 스킬'), ('normal_skills', '일반 스킬'),
              ('equipment', '장비'), ('weapon', '전용무기'), ('potential', '잠재력'),
              ('star', '성급'), ('bond', '인연'))


def cell(value, *, unused=False):
    if type(value) is int and value >= 0:
        return dict(state='value', value=value)
    return dict(state='not_used' if unused else 'missing', value=None)


def tables_for(sid, meta, refs, documents, pins, item_rows, bond_data):
    result = [dict(id=key, label=label, segment=label, status=status(),
                   note='정적 표 조회 · 사용자 현재값과 보유량은 사용하지 않습니다.', tables=[])
              for key, label in CATEGORIES]
    by_id = {r['id']: r for r in result}
    items = {r['display_name']: r for r in item_rows or []}
    reference = documents.get('reference_tables.json') or {}
    ref_source = source('planning_tables', pins.get('reference_tables.json'),
                        pins.get('reference_tables_ref'))

    def column(label):
        item = items.get(label)
        return dict(label=label, item_id=item['resource_key'] if item else None, icon=None)

    def add(key, title, labels, rows, src=ref_source, note=None):
        if not rows:
            return
        by_id[key]['tables'].append(dict(title=title, range=f"{rows[0]['stage']} ~ {rows[-1]['stage']}",
            columns=[column(label) for label in labels], rows=rows, sum=None, note=note, source=src))
        by_id[key]['status'] = status(code='static_table', text='계산기에 등록된 정적 표입니다.')

    def projected(key, table_key, stage, credit, fields, title=None):
        rows = []
        for raw in reference.get(table_key, {}).get('rows', []):
            if not isinstance(raw, dict) or type(raw.get(stage)) is not int or raw[stage] < 1:
                continue
            rows.append(dict(stage=str(raw[stage]), credit=cell(raw.get(credit)),
                             cells=[cell(raw.get(field)) for field in fields]))
        add(key, title or reference.get(table_key, {}).get('title', key), fields, rows,
            note='원천의 누적값입니다. 다른 표와 합산하지 않습니다. 빈 원천값은 미확인입니다.')

    projected('level', 'level_table', '레벨', '누적 크레딧', ['누적 경험치'], '레벨 누적 경험치·크레딧')
    for key, material_key, credit_key, stage_key, credit_field, title in (
            ('ex_skill', 'mapped_skill_ex_material_rows', 'credit_table_ex', 'EX Lv', '크레딧 필요량(누적)', 'EX 스킬'),
            ('normal_skills', 'mapped_skill_material_rows', 'credit_table_skill', 'Skill Lv', '크레딧 필요량 (누적)', '스킬 1개')):
        material_rows = meta.get(material_key)
        if not isinstance(material_rows, list):
            material_rows = []
        labels = sorted({label for row in material_rows if isinstance(row, dict) for label in row})
        credits = {r.get(stage_key): r.get(credit_field) for r in reference.get(credit_key, {}).get('rows', []) if isinstance(r, dict)}
        rows = []
        for level in range(2, 6 if key == 'ex_skill' else 11):
            raw = material_rows[level-2] if level-2 < len(material_rows) else None
            before, after = credits.get(level-1), credits.get(level)
            # The calculator treats the explicitly blank initial stage as zero.
            if level == 2 and before == '':
                before = 0
            credit = after-before if type(before) is int and type(after) is int and after >= before else None
            rows.append(dict(stage=f'{level-1} → {level}', credit=cell(credit),
                cells=[cell(raw.get(label), unused=label not in raw) if isinstance(raw, dict) else cell(None) for label in labels]))
        add(key, title + ' 단계별 비용', labels, rows,
            source('canonical_growth_and_credit_tables', pins.get('growth_inputs')),
            note='일반 스킬 표는 1개 기준입니다. 전체 합계는 산출하지 않습니다.' if labels else '재료 자료가 없어 크레딧만 표시합니다.')

    equipment = documents.get('equipment_calc.json') or {}
    rows = [dict(stage=str(r['Skill Lv']), credit=cell(r.get('크레딧 필요량(누적)')),
                 cells=[cell(r.get('장비 필요량 (누적)')), cell(r.get('티어내 Lv업 비용')), cell(r.get('티어업 비용'))])
            for r in equipment.get('rows', []) if isinstance(r, dict) and type(r.get('Skill Lv')) is int and r['Skill Lv'] >= 1]
    add('equipment', '장비 공통 계산표', ['장비 필요량 (누적)', '티어내 Lv업 비용', '티어업 비용'], rows,
        source('planning_tables', pins.get('equipment_calc.json'), pins.get('equipment_calc_ref')),
        '원천 표의 공통 기준값이며 학생별 장비 3칸의 총비용이 아닙니다.')

    runtime = documents.get('runtime_growth', {})
    calc_source = source('planning_calculator', pins.get('calculator'), 'backend/core/planning_calc.py')
    exp, credit = runtime.get('weapon_exp', {}), runtime.get('weapon_credit', {})
    rows = [dict(stage=str(level), credit=cell(credit.get(level)), cells=[cell(exp.get(level))])
            for level in sorted(exp) if level >= 1]
    add('weapon', '무기 레벨 누적 경험치·크레딧', ['무기 경험치'], rows, calc_source,
        '현재 계산기의 무기 레벨 표입니다. 별도 무기 성급 비용과 구분합니다.')
    main = meta.get('growth_material_main')
    labels = ['워크북', (main or '주 재료')+' T1', (main or '주 재료')+' T2']
    rows = [dict(stage=str(level), credit=cell(r.get('credits')),
                 cells=[cell(r.get(field)) for field in ('workbook','main_t1','main_t2')])
            for level,r in enumerate(runtime.get('potential', ())) if level >= 1]
    add('potential', '잠재력 1개 단계별 비용', labels, rows, calc_source,
        '현재 계산기 기준 · 잠재력 3개를 합산한 값이 아닙니다.')
    for key,prefix,title in (('star','star','학생 성급'),('weapon','weapon_star','무기 성급')):
        credit, eleph = runtime.get(prefix+'_credit',{}), runtime.get(prefix+'_eleph',{})
        rows = [dict(stage=str(level),credit=cell(credit.get(level)),cells=[cell(eleph.get(level))])
                for level in sorted(credit) if level >= 1]
        add(key, title+' 누적 비용', ['엘레프'], rows, calc_source,
            '학생 성급과 무기 성급은 각기 독립된 누적 기준입니다.')

    if bond_data is not None:
        exp, groups = bond_data
        char_ids = refs.get(sid, [])
        group_values = {groups.get(cid) for cid in char_ids}
        group = next(iter(group_values)) if len(group_values) == 1 else None
        if type(group) is int and group >= 1:
            rows = [dict(stage=f'{rank} → {rank+1}', credit=cell(None, unused=True),
                         cells=[cell(vector[group-1]) if group <= len(vector) else cell(None)])
                    for rank, vector in enumerate(exp[:99], 1)]
            add('bond', '인연 단계별 경험치', ['인연 경험치'], rows,
                source('bond_tables', pins.get('bond'), 'backend/core/student_bond_data.py'))
    return result
