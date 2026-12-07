"""Prepare a local recognition pack from explicitly reviewed, pinned static PNGs.

This is a development preparation command, not an extractor or approval UI.
No game images or source skeleton interpreter are added to the distribution.
"""
from pathlib import Path
from hashlib import sha256
import argparse
import json

from core.runtime_paths import resolve_metadata_catalog_path
from core.student_portrait_pack import FORMAT, RECIPE, SIZE, MAX_ENTRIES, MAX_IMAGE_BYTES, _plain, _read, load_pack, allowed_identities


def prepare_pack(source_root, descriptor, output):
    source_root,output=_plain(source_root),_plain(output)
    if output.exists():
        raise ValueError('output_must_be_fresh')
    if not isinstance(descriptor,dict) or set(descriptor)!={'catalog_sha256','entries'}:
        raise ValueError('invalid_preparation_descriptor')
    rows=descriptor['entries']
    if not isinstance(rows,list) or not 1<=len(rows)<=MAX_ENTRIES:
        raise ValueError('invalid_preparation_count')
    identities=allowed_identities();seen=set();payload=[]
    for row in rows:
        if set(row)!={'identity','student_ref','file','sha256','source_receipt_sha256'}:
            raise ValueError('invalid_preparation_entry')
        identity=row['identity']
        if identity not in identities or identities[identity]!=row['student_ref'] or identity in seen:
            raise ValueError('invalid_preparation_form')
        # Only flat reviewed PNG names. No executable recipes or path traversal.
        name=row['file']
        if not isinstance(name,str) or '/' in name or '\\' in name or ':' in name or not name.endswith('.png') or name in ('.','..'):
            raise ValueError('invalid_preparation_path')
        data=_read(source_root/name,MAX_IMAGE_BYTES)
        if sha256(data).hexdigest()!=row['sha256']:
            raise ValueError('source_image_changed')
        payload.append((dict(identity=identity,student_ref=row['student_ref'],path=f'images/{identity}.png',
            bytes=len(data),sha256=row['sha256'],source_receipt_sha256=row['source_receipt_sha256']),data))
        seen.add(identity)
    manifest=dict(format=FORMAT,version=1,recipe=RECIPE,catalog_sha256=descriptor['catalog_sha256'],
        metadata_sha256=sha256(resolve_metadata_catalog_path().read_bytes()).hexdigest(),roi_size=list(SIZE),
        accepted_sizes=[list(SIZE)],source_grade='user_accepted_static_recipe',entries=[r for r,_ in payload])
    # Validation is performed before making the pack selectable by the runtime.
    output.mkdir(parents=True)
    (output/'images').mkdir()
    for row,data in payload:(output/row['path']).write_bytes(data)
    raw=(json.dumps(manifest,ensure_ascii=False,sort_keys=True,indent=2)+'\n').encode('utf-8')
    # .pending is never a selectable pack. On error keep artifacts for diagnosis.
    (output/'manifest.pending').write_bytes(raw)
    (output/'manifest.sha256').write_bytes((sha256(raw).hexdigest()+'\n').encode('ascii'))
    images,receipt=load_pack(output,catalog_sha256=descriptor['catalog_sha256'],metadata_sha256=manifest['metadata_sha256'],manifest_name='manifest.pending')
    for image in images.values():image.close()
    (output/'manifest.pending').rename(output/'manifest.json')
    return receipt


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source-root',type=Path,required=True)
    parser.add_argument('--descriptor',type=Path,required=True)
    parser.add_argument('--output',type=Path,required=True)
    args=parser.parse_args()
    print(json.dumps(prepare_pack(args.source_root,json.loads(args.descriptor.read_text(encoding='utf-8')),args.output),ensure_ascii=False))

if __name__=='__main__':main()
