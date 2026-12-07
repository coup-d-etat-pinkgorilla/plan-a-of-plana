"""Small synthetic native catalog and extracted-font inputs."""
import hashlib
import io
import json
from pathlib import Path

from PIL import Image

from core.native_recognition_catalog import NativeCatalogBuilder
from core.recognition_asset_extract import AssetCache
from core.recognition_assets import RecognitionAssetCatalog


def pin(raw):
    return {'bytes': len(raw), 'sha256': hashlib.sha256(raw).hexdigest()}


def write_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    raw=(json.dumps(value, sort_keys=True)+'\n').encode()
    path.write_bytes(raw)
    return raw


def fake_renderer(_font, _entry, _fields):
    output=io.BytesIO()
    with Image.new('L',(20,28),255) as image:image.save(output,'PNG')
    return output.getvalue()


def make_inputs(root, *, unresolved=True):
    source=root/'source'
    source.mkdir(parents=True)
    extracted=root/'extracted'
    (extracted/'fonts').mkdir(parents=True)
    font=b'synthetic font bytes; renderer is injected in unit tests'
    (extracted/'fonts/medium.ttf').write_bytes(font)
    spec={'schema_version':1,'font':pin(font),'fields':{}}
    path='templates/student_numeric_synthetic/renderer_spec.json'
    raw=write_json(source/path,spec)
    entries=[{'path':path,'scan_kind':'student','purpose':'student-synthetic-digit-template','required':True,**pin(raw)}]
    for path,purpose in [('templates/student_numeric_synthetic/GyeonggiTitle-Medium.ttf','student-synthetic-digit-template'),
                         ('templates/student_equipment/equipment_level_medium.ttf','student-equipment-font')]:
        entries.append({'path':path,'scan_kind':'student','purpose':purpose,'required':True,**pin(font)})
    entries.append({'path':'templates/student_numeric_synthetic/0.png','scan_kind':'student',
                    'purpose':'student-synthetic-digit-template','required':True,'digit':'0',
                    **pin(b'unused historical image')})
    if unresolved:
        entries.append({'path':'templates/control.png','scan_kind':'student','purpose':'student-panel-template',
                        'required':True,**pin(b'legacy capture bytes must never be copied')})
        (source/'templates/control.png').write_bytes(b'legacy capture bytes must never be copied')
    write_json(source/'manifest.json',{'version':1,'assets':entries})
    for name in RecognitionAssetCatalog.AUXILIARY_MANIFESTS:
        write_json(source/name,{'version':1,'assets':[]})
    cache=AssetCache(extracted,{'catalog_sha256':'a'*64,'bundle_revision':'123',
                              'fonts':{'GyeonggiTitle-Medium':{'path':'fonts/medium.ttf','sha256':pin(font)['sha256']}}})
    return source,cache,NativeCatalogBuilder(source,root/'native',renderer=fake_renderer)
