"""Verified, lazily decoded student equipment card sheets for the two comparison layouts."""
from hashlib import sha256
from io import BytesIO
import json

from PIL import Image


PURPOSE = "student-equipment-combined-cards"
PREFIX = "templates/generated/student_equipment/cards/"
REGISTRY_SHA256 = "1a494a01dc0fa990671c237cd7652960a898d3e79684b5eb62a6804a6d994094"
TIERS = tuple(f"T{number}" for number in range(1, 11))
FAMILIES = ("Badge", "Bag", "Charm", "Gloves", "Hairpin", "Hat", "Necklace", "Shoes", "Watch")


def registry_digest(rows):
    return sha256(json.dumps(sorted(rows), separators=(",", ":")).encode()).hexdigest()


class StudentEquipmentCards:
    def __init__(self, catalog):
        self.catalog = catalog
        self._assets = {}
        self._family = None
        self._sheet = None
        self.loads = 0
        assets = catalog.assets("student", PURPOSE)
        rows = [(a.path, a.bytes, a.sha256, a.required) for a in assets]
        if registry_digest(rows) == REGISTRY_SHA256:
            by_path = {a.path: a for a in assets}
            self._assets = {f: by_path[PREFIX+f+".png"] for f in FAMILIES}

    def sheet(self, family):
        if family == self._family:
            return self._sheet
        asset = self._assets.get(family)
        if asset is None:
            return None
        try:
            with self.catalog.resolve(asset.path).open("rb") as file:
                raw = file.read(asset.bytes + 1)
        except FileNotFoundError:
            from core.native_equipment_art import restore_family
            raw = restore_family(self.catalog, family)
            if raw is None:
                return None
        except OSError:
            return None
        if len(raw) != asset.bytes or sha256(raw).hexdigest() != asset.sha256:
            return None
        with Image.open(BytesIO(raw)) as image:
            if image.mode != "RGBA" or image.format != "PNG" or image.size != (1520,800):
                return None
            decoded = image.copy()
        self.close()
        self._sheet = decoded
        self._family = family
        self.loads += 1
        return decoded

    @staticmethod
    def crop(sheet, number, *, basic):
        x = ((number-1) % 5) * 304
        y = ((number-1) // 5) * 400
        if basic:
            return sheet.crop((x,y+240,x+200,y+400))
        return sheet.crop((x,y,x+304,y+240))

    def close(self):
        if self._sheet is not None:
            self._sheet.close()
        self._sheet = None
        self._family = None
