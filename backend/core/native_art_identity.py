"""Exact visible identity of an installed game image, including its geometry."""
from functools import lru_cache
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import struct
from PIL import Image


@lru_cache(maxsize=1)
def _visible_pins():
    path = Path(__file__).resolve().parents[1] / "assets/recognition/spec/native-visible-sprites-v1.json"
    raw = path.read_bytes()
    if sha256(raw).hexdigest() != "da84019256f4dc61755b860bcf172c06646dce39dfc5a8209d1fc332116a906f":
        raise ValueError("unverified sprite identity table")
    return {row[k]: row["visible"] for row in json.loads(raw).values() for k in ("png", "rgba", "sized_rgba")}


def visible_sha256(rgba):
    if rgba.mode != "RGBA":
        raise ValueError("expected RGBA pixels")
    digest = sha256(b"kr-visible-rgba-v1\0" + struct.pack(">II", *rgba.size))
    with rgba.copy() as pixels, rgba.getchannel("A") as alpha, alpha.point([255] + [0] * 255) as clear:
        pixels.paste((0, 0, 0, 0), mask=clear)
        digest.update(pixels.tobytes())
    return digest.hexdigest()


def matches_rgba(image, reviewed_pin):
    expected = _visible_pins().get(reviewed_pin)
    return expected is not None and visible_sha256(image) == expected


def matches_png(raw, reviewed_pin):
    if not raw:
        return False
    if sha256(raw).hexdigest() == reviewed_pin:
        return True
    if reviewed_pin not in _visible_pins():
        return False
    try:
        with Image.open(BytesIO(raw)) as image:
            if image.format != "PNG":
                return False
            with image.convert("RGBA") as rgba:
                return matches_rgba(rgba, reviewed_pin)
    except (ValueError, OSError):
        return False
