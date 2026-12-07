"""Public lobby scene with fictional labels and an explicitly enrolled test catalog."""
from hashlib import sha256
import json
from pathlib import Path
import shutil

from core.recognition_assets import RecognitionAssetCatalog
from core.tactical_name_field import FONT, PURPOSE

PORTABLE = Path(__file__).parent / "fixtures/tactical_fictional_lobby"
WORDS = ("가상표본가", "누리", "별빛검수학생")
REFERENCE_PINS = (
    "b82d1047cbd19e2c257c33a81e3a9ea710bc59afdb48255f1942ef6505e7eeae",
    "75b589932e0264814838aeb7d900af4bf9f2166c236ba6956aa428702d2c8660",
    "dd92161668f497f39a6a4b8fdc6ae28edc72b823bb281d7082472d5d55893b20",
)


class EnrolledReferenceCatalog(RecognitionAssetCatalog):
    """Keep the original gate fixture's enrollment in memory and its files in place."""
    def __init__(self, root, rows):
        super().__init__(root)
        self.fixture_rows = rows

    def load(self):
        manifest = super().load()
        entries = manifest["assets"]
        if any(row["purpose"] == PURPOSE for row in entries):
            raise ValueError("fixture requires the default unenrolled distribution")
        entries.extend(self.fixture_rows)
        return manifest


def enrollment_rows(base, words, pins):
    rows = []
    for i, (name, pin) in enumerate(zip(words, pins, strict=True)):
        path = f"templates/tactical_lobby/names/opponent_{i}.png"
        data = base.resolve(path).read_bytes()
        if sha256(data).hexdigest() != pin:
            raise ValueError("fixture name reference changed")
        rows.append(dict(path=path, scan_kind="tactical_lobby", purpose=PURPOSE, required=True,
                         bytes=len(data), sha256=pin, opponent_name=name))
    return rows


def catalog_for_reference(base, words, pins):
    return EnrolledReferenceCatalog(base.root, enrollment_rows(base, words, pins))


def portable_catalog(root):
    source = RecognitionAssetCatalog()
    rows = [r for r in source.load()["assets"]
            if (r["scan_kind"] == "tactical_lobby" and r["purpose"] != PURPOSE) or r["path"] == FONT]
    for row in rows:
        path = root / row["path"]
        path.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source.resolve(row["path"]), path)
    (root/"unenrolled.json").write_text(json.dumps(dict(version=1,assets=rows)),encoding="utf8")
    base = RecognitionAssetCatalog(root)
    pins = []
    for i in range(len(WORDS)):
        src = PORTABLE / f"label-{i}.png"
        dst = base.resolve(f"templates/tactical_lobby/names/opponent_{i}.png")
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, dst)
        pins.append(sha256(src.read_bytes()).hexdigest())
    enrolled = enrollment_rows(base, WORDS, pins)
    (root/"manifest.json").write_text(json.dumps(dict(version=1,assets=rows+enrolled)),encoding="utf8")
    return base
