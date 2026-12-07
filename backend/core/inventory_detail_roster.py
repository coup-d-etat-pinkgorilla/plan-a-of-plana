"""Bind each generated detail roster to the identities and PNG hashes reviewed together."""
from hashlib import sha256
import json


BASE = "c23793834f2949441f8a7fb8495329fd093d10c67e86a38cf08d19d65c0edb5f"
EXPANDED = "4486d92b81f955b8c2cd7d7c9b4290f3ad1adddb8d1eea506f3d6fb0e1bb24c7"
BLUEPRINTS = "3fbb43886d7b0c0b1823cd93690e7b69a28dee4ae659cb82dc5c1ec403db3a4a"


ELEPHS = "1e374bbf7b1dae9778fd7b2be6fbaf1bc486a317e6733be11e8cd18c0b61355f"
KOREAN_ELEPHS = "ab1cc4bdf2b9d879707a49d720b4edcade1f75085e3aab3a2f17287906dfba3c"


def reviewed_icons(assets, expected):
    if expected not in (BASE, EXPANDED, BLUEPRINTS, ELEPHS):
        return False
    pairs = []
    for asset in assets:
        if not isinstance(asset.identity, str) or not isinstance(asset.sha256, str):
            return False
        parts = asset.identity.split(":")
        if len(parts) != 2 or asset.path != f"templates/inventory_f9/inventory_detail/{parts[0]}/{parts[1]}.png":
            return False
        pairs.append((asset.identity, asset.sha256))
    raw = json.dumps(sorted(pairs), separators=(",", ":")).encode()
    actual = sha256(raw).hexdigest()
    return actual == expected or (expected == ELEPHS and actual == KOREAN_ELEPHS)
