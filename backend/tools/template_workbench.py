"""Build an offline, searchable synthesis review grid from pinned local inputs.

Usage (from backend): py -3.11 -m tools.template_workbench --registered PATH
    --extracted PATH --output ../debug/template-review [--recipes authoring.json]

Only the explicitly selected debug output is written. No scanner import installs
assets, no game lookup, extraction, profile mutation, or recognition fallback.
"""
from __future__ import annotations

import argparse
import base64
from collections import Counter
from hashlib import sha256
import html
import json
from pathlib import Path
from time import perf_counter

from tools.template_workbench_catalog import Workbench
from tools.template_workbench_render import checked_bytes, png_bytes

ROOT = Path(__file__).resolve().parents[2]
STATE_LABELS = {'runtime_renderer':'실행 생성기 재생성', 'bank_decode':'등록 은행 복원', 'draft':'새 합성 초안 · 실행 미연결'}


def write_grid(output, rows, coverage):
    cards = []
    for row in rows:
        image = ('<img loading="lazy" src="data:image/png;base64,' + row['image'] + '" alt="생성 결과">'
                 if row.get('image') else '<p class="error">생성 실패: ' + html.escape(row['error']) + '</p>')
        cards.append('<article data-target="'+html.escape(row['target'])+'" data-state="'+row['state']+'">'
            '<h3>'+html.escape(row['label'])+'</h3><small>'+STATE_LABELS[row['state']]+'</small>'
            '<div class="image">'+image+'</div><code>'+html.escape(row['id'])+'</code>'
            '<details><summary>출처 · 생성 규격</summary><pre>'+html.escape(json.dumps(
                {k:v for k,v in row.items() if k!='image'},ensure_ascii=False,indent=2))+'</pre></details></article>')
    options = ''.join('<option value="'+c['target']+'">'+html.escape(c['label'])+'</option>' for c in coverage)
    table = ''.join('<tr><td>'+html.escape(c['label'])+'</td><td>'+str(c['recipes'])+'</td><td>'+
        html.escape(c['note'])+'</td></tr>' for c in coverage)
    page = '''<!doctype html><html lang="ko"><meta charset="utf-8"><title>전체 인식 요소 · 합성 검수</title>
<style>*{box-sizing:border-box}body{margin:0;background:#142332;color:#eef4fa;font:15px system-ui}
header{padding:24px 32px;background:#203b50}h1{margin:0 0 12px;font-size:26px}p{line-height:1.6}
nav{position:sticky;top:0;padding:12px 32px;background:#203b50;display:flex;gap:12px;flex-wrap:wrap;z-index:1}
input,select,button{font:inherit;padding:9px;border-radius:6px;border:1px solid #8ab4c6;max-width:100%}
main{padding:24px 32px}.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(300px,1fr));gap:16px}
article{min-width:0;background:#233c50;padding:16px;border-radius:8px;border:1px solid #456277}
h3{margin:0 0 7px;overflow-wrap:anywhere}small{color:#b7d7ed}.image{height:170px;display:flex;align-items:center;
justify-content:center;margin:14px 0;background:repeating-conic-gradient(#172733 0% 25%,#2e485b 0% 50%) 50%/20px 20px}
img{max-width:100%;max-height:160px;image-rendering:pixelated;object-fit:contain;transform:scale(var(--zoom,1))}
.image{overflow:auto}code{display:block;overflow-wrap:anywhere;font-size:12px}details{margin:12px 0}
pre{white-space:pre-wrap;overflow-wrap:anywhere;font:12px monospace;max-height:350px;overflow:auto}
table{border-collapse:collapse;width:100%}td,th{padding:9px;text-align:left;border-bottom:1px solid #456277}
.error{color:#ffbcaa}article[hidden]{display:none}a{color:#a2defa}</style>
<header><h1>전체 인식 요소 · 합성 검수</h1><p>새 초안은 생성 기능의 출발점입니다. 글꼴 크기·배치·색·ROI는 아직 게임 화면과 맞추지 않았으며,
현재 판독기에 설치되지 않습니다. 등록 은행 복원은 기존 비트 마스크를 보여주는 기능이며 새 글꼴 합성과 구분합니다.</p>
<details><summary>전체 비교 위치와 남은 자료</summary><table><thead><tr><th>비교 위치</th><th>생성 정의</th><th>상태 / 다음 작업</th></tr></thead><tbody>TABLE</tbody></table></details>
<a href="authoring-recipes.json">초안 recipe JSON</a> · <a href="report.json">전체 생성 결과와 SHA-256</a></header>
<nav><select id="target" aria-label="비교 위치"><option value="">전체 비교 위치</option>OPTIONS</select>
<select id="state" aria-label="생성 상태"><option value="">전체 생성 상태</option><option value="draft">새 합성 초안</option>
<option value="runtime_renderer">실행 생성기 재생성</option><option value="bank_decode">등록 은행 복원</option></select>
<input id="query" type="search" placeholder="이름 · 숫자 · ID 검색" aria-label="검색"><select id="zoom" aria-label="확대"><option value="1">1×</option><option value="2">2×</option><option value="4">4×</option></select><span id="count" aria-live="polite"></span></nav>
<main><div class="grid">CARDS</div></main><script>
const target=document.querySelector('#target'),state=document.querySelector('#state'),query=document.querySelector('#query');
const cards=[...document.querySelectorAll('article')];
function filter(){let n=0;for(const c of cards){c.hidden=!!((target.value&&c.dataset.target!==target.value)||(state.value&&c.dataset.state!==state.value)||!c.textContent.toLowerCase().includes(query.value.toLowerCase()));if(!c.hidden)n++}document.querySelector('#count').textContent=n+' / '+cards.length+'개';}
for(const el of [target,state,query])el.addEventListener('input',filter);
document.querySelector('#zoom').addEventListener('change',e=>document.documentElement.style.setProperty('--zoom',e.target.value));filter();
</script></html>'''
    page = page.replace('TABLE',table).replace('OPTIONS',options).replace('CARDS',''.join(cards))
    (output/'index.html').write_text(page,encoding='utf-8')


def build(registered, extracted, output, recipes=None):
    output = Path(output).resolve()
    debug = (ROOT/'debug').resolve()
    if not output.is_relative_to(debug) or output == debug:
        raise ValueError('output must be a dedicated directory below workspace/debug')
    if output.exists() and any(output.iterdir()):
        raise ValueError('choose an empty output directory; existing artifacts are preserved')
    started = perf_counter()
    workbench = Workbench(registered, extracted)
    from PIL import __version__ as pillow_version
    code_paths=[Path(__file__),Path(__file__).with_name('template_workbench_catalog.py'),
                Path(__file__).with_name('template_workbench_render.py'),
                ROOT/'backend/core/student_numeric_renderer.py',
                ROOT/'backend/core/student_scan_recognizer.py',
                ROOT/'backend/tools/metadata_manager_preview.py']
    code_pins={p.relative_to(ROOT).as_posix():sha256(p.read_bytes()).hexdigest() for p in code_paths}
    if recipes is not None:
        raw = Path(recipes).read_bytes()
        if len(raw)>1024*1024:
            raise ValueError('authoring recipes too large')
        custom = json.loads(raw)
        if not isinstance(custom,list) or len(custom)>2000:
            raise ValueError('invalid authoring recipe list')
        # Custom data can never self-promote to runtime provenance.
        for i,row in enumerate(custom):
            workbench.add(row['target'],f'custom.{i}',row['label'],row['recipe'],state='draft')
    output.mkdir(parents=True,exist_ok=True)
    (output/'images').mkdir()
    result=[]
    for row in workbench.rows:
        record=dict(row)
        try:
            with workbench.image(row) as image:
                content=png_bytes(image)
                with image.convert('RGBA') as rgba:
                    pixels=rgba.tobytes()
                record.update(dimensions=list(image.size),png_sha256=sha256(content).hexdigest(),
                    pixel_sha256=sha256(pixels).hexdigest())
                if row['state']=='runtime_renderer':
                    from PIL import Image
                    from io import BytesIO
                    ref=row['recipe']['reference']
                    original=checked_bytes(workbench.roots[ref['root']],ref['path'],ref['sha256'])
                    with Image.open(BytesIO(original)) as expected:
                        with expected.convert('RGBA') as rgba:
                            record['registered_pixel_equal']=(image.size==expected.size and pixels==rgba.tobytes())
                filename=sha256(row['id'].encode()).hexdigest()+'.png'
                (output/'images'/filename).write_bytes(content)
                record['file']='images/'+filename
                record['image']=base64.b64encode(content).decode('ascii')
        except (ValueError,KeyError,OSError,TypeError) as exc:
            # Do not leak user paths or image metadata in public receipts.
            record['error']=type(exc).__name__+' · 입력/recipe 검증 실패'
        result.append(record)
    coverage=workbench.coverage()
    write_grid(output,result,coverage)
    for ref in workbench.inputs.values():
        checked_bytes(workbench.roots[ref['root']],ref['path'],ref['sha256'])
    if any(sha256((ROOT/p).read_bytes()).hexdigest()!=pin for p,pin in code_pins.items()):
        raise ValueError('generator changed during rendering')
    receipt=dict(version=1,runtime_installed=False,inputs=workbench.inputs,coverage=coverage,
        generator_sha256=code_pins,pillow_version=pillow_version,
        counts=dict(Counter(r['state'] for r in result)),failed=sum('error' in r for r in result),
        runtime_pixel_equal=sum(r.get('registered_pixel_equal') is True for r in result),
        runtime_pixel_different=sum(r.get('registered_pixel_equal') is False for r in result),
        seconds=perf_counter()-started,rows=[{k:v for k,v in r.items() if k!='image'} for r in result])
    (output/'report.json').write_text(json.dumps(receipt,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    drafts=[dict(target=r['target'],label=r['label'],recipe=r['recipe']) for r in workbench.rows if r['state']=='draft']
    (output/'authoring-recipes.json').write_text(json.dumps(drafts,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    return {k:v for k,v in receipt.items() if k not in ('rows','inputs','coverage','generator_sha256')}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ('registered','extracted','output'):
        parser.add_argument('--'+name,type=Path,required=True)
    parser.add_argument('--recipes',type=Path)
    args=parser.parse_args()
    result=build(args.registered,args.extracted,args.output,args.recipes)
    print(json.dumps(result,ensure_ascii=False))
    if result['failed'] or result['runtime_pixel_different']:
        raise SystemExit(1)


if __name__=='__main__':
    main()
