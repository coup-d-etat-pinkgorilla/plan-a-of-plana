"""Optional, locally supplied JP display portraits from the reviewed 1.75.0 pack."""
from hashlib import sha256
from io import BytesIO
from zipfile import ZipFile

PACK = 'ui-assets/packs/jp-portrait-eleven.zip'
SIZE = 675005
SHA256 = '96cef322fc5102643f1e330ff11a480b722791be8811f3fa570ac0d84a4b58f1'
STUDENTS = {10149: 'kokoro', 10150: 'kotone', 10151: 'anna', 10152: 'tsumugi',
            20061: 'kasumi_swimsuit', 20062: 'erina',
            10153: 'hifumi_racer', 10154: 'manami', 20063: 'azusa_racer', 20064: 'urara', 26017: 'rana'}


def read_pack(path):
    try:
        if path.stat().st_size != SIZE or not path.is_file():
            return {}
        with path.open('rb') as stream:
            raw = stream.read(SIZE + 1)
    except OSError:
        return {}
    if len(raw) != SIZE or sha256(raw).hexdigest() != SHA256:
        return {}
    with ZipFile(BytesIO(raw)) as archive:
        return {f'assets/student_portraits/{sid}.png': archive.read(f'portraits/{cid}.png')
                for cid, sid in STUDENTS.items()}
