"""Gift tag revisions for the eleven approved JP 1.75.0 students."""
from functools import lru_cache
from hashlib import sha256
import json
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1] / 'data/metadata/v1/gift-roster-jp175.json'
PIN = 'c409d94f3986880b7219692a7000478354df1dbf1e0351babec4a5bd145ed4cb'


@lru_cache(maxsize=1)
def load_supplement():
    data = json.loads(SOURCE.read_bytes())
    canonical = json.dumps(data, sort_keys=True, ensure_ascii=False, separators=(',', ':')).encode()
    if sha256(canonical).hexdigest() != PIN:
        raise ValueError('Unreviewed JP gift roster supplement')
    return data


def gift_tags(student_id, gift_id, retained):
    supplement = load_supplement()
    if student_id in supplement['students']:
        return supplement['gift_tag_overrides'].get(str(gift_id), retained)
    return retained
