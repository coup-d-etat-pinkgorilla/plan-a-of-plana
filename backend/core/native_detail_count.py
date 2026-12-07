"""Assemble detail-count reference cells from the locally installed Korean font."""
from collections import defaultdict
from contextlib import ExitStack
from functools import lru_cache
from hashlib import sha256
import json
import struct
import zlib
import numpy as np
from PIL import Image
from core.inventory_quantity_reader.rtl_private_font import private_font, raster
from core.native_inventory_label_layout import native_ink
from core.student_scan_recognizer import quad_crop


PIN = "bd0f2af1a15758167c3ceea62739a50310fef2cfc5883b4a20e9c0095cc523c0"


def encode_cell(image):
    """One stored DEFLATE block makes these small RGB PNGs byte-stable across encoders."""
    if image.mode != "RGB":
        raise ValueError("RGB cell expected")
    stride = image.width * 3
    pixels = image.tobytes()
    scanlines = b"".join(b"\0" + pixels[i:i+stride] for i in range(0, len(pixels), stride))
    size = len(scanlines)
    if not 0 < size <= 65535:
        raise ValueError("Cell exceeds a stored block")
    def chunk(kind, value):
        return struct.pack(">I", len(value)) + kind + value + struct.pack(">I", zlib.crc32(kind + value))
    compressed = b"\x78\x01\x01" + struct.pack("<HH", size, size ^ 65535) + scanlines + struct.pack(">I", zlib.adler32(scanlines))
    header = struct.pack(">IIBBBBB", image.width, image.height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", compressed) + chunk(b"IEND", b"")


@lru_cache(maxsize=1)
def read_recipe(raw):
    if sha256(raw).hexdigest() != PIN:
        raise ValueError("Unverified inventory count layout")
    return json.loads(raw)


def registered(row):
    return row.get("purpose") == "inventory-detail-count" and row.get("scan_kind") == "inventory"


def allows(row, size, digest, recipe):
    pin = recipe["members"].get(row["path"])
    return bool(registered(row) and pin and
                (row.get("identity_value"), row["sha256"], size, digest) ==
                (pin["identity"], pin["original"], pin["bytes"], pin["sha"]))


def render(recipe, raw_font, checkpoint):
    if not raw_font or sha256(raw_font).hexdigest() != recipe["font"]:
        return {}
    groups = defaultdict(list)
    for path, member in recipe["members"].items():
        groups[member["scene"]].append((path, member))
    output = {}
    with ExitStack() as stack:
        gdi, dc = stack.enter_context(private_font(raw_font, recipe["font"], em=58))
        glyphs = {}
        for char in "x0123456789":
            _, mask = raster(gdi, dc, char, 58)
            glyphs[char] = stack.enter_context(mask)
        for key, cells in groups.items():
            checkpoint()
            scene = recipe["scenes"][key]
            ink, _ = native_ink(scene["glyphs"], glyphs, scene["scale"])
            x, y, r, b = scene["box"]
            inverse = np.linalg.inv(scene["matrix"]) @ [[1, 0, x], [0, 1, y], [0, 0, 1]]
            with ink, ink.transform((r-x, b-y), Image.Transform.AFFINE, inverse[:2].ravel(), Image.Resampling.BICUBIC) as mask:
                with Image.new("RGB", (2560, 1440)) as frame:
                    frame.paste(tuple(recipe["colours"][scene["source"]]), (x, y, r, b), mask)
                    for path, cell in cells:
                        with quad_crop(frame, cell["region"]) as crop:
                            raw = encode_cell(crop)
                        if len(raw) != cell["bytes"] or sha256(raw).hexdigest() != cell["sha"]:
                            return {}
                        output[path] = raw
    return output
