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


# Pack 1 remains readable for installations upgraded without a fresh download.
PACK2 = 'ui-assets/packs/jp-portrait-eleph.zip'
SIZE2 = 1178008
SHA256_2 = 'ad2b5bf97c5bc28631d15d5f03e9259f9283e22fe02072aee3ef50247e5372fe'
STUDENTS2 = {cid: sid for cid, sid in STUDENTS.items() if cid not in (10149, 10150)}


def read_pack(path, *, with_elephs=False):
    size, pin = (SIZE2, SHA256_2) if with_elephs else (SIZE, SHA256)
    try:
        if path.stat().st_size != size or not path.is_file():
            return {}
        with path.open('rb') as stream:
            raw = stream.read(size + 1)
    except OSError:
        return {}
    if len(raw) != size or sha256(raw).hexdigest() != pin:
        return {}
    with ZipFile(BytesIO(raw)) as archive:
        if with_elephs:
            images = {}
            for cid, sid in STUDENTS2.items():
                images[f'assets/student_portraits/{sid}.png'] = archive.read(f'portraits/{cid}.png')
                images[f'assets/student_elephs/Item_Icon_SecretStone_{sid}.png'] = archive.read(f'elephs/{cid}.png')
            return images
        return {f'assets/student_portraits/{sid}.png': archive.read(f'portraits/{cid}.png')
                for cid, sid in STUDENTS.items()}
