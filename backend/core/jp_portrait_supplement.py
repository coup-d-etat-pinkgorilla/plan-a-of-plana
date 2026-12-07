"""Optional, locally supplied JP display portraits from the reviewed 1.75.0 pack."""
from hashlib import sha256
from io import BytesIO
from zipfile import ZipFile

PACK = 'ui-assets/packs/jp-portrait-six.zip'
SIZE = 370850
SHA256 = '280dcfe1fb9ac996e3e8b1cd6f7736f573b0c36a41d8562c553fb2a58d4d0680'
STUDENTS = {10149: 'kokoro', 10150: 'kotone', 10151: 'anna', 10152: 'tsumugi',
            20061: 'kasumi_swimsuit', 20062: 'erina'}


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
