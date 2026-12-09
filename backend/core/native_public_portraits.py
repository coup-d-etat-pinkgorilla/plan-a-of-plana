"""Refresh tactical card portraits from the Korean client's public full-size artwork."""

from collections import defaultdict
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path, PureWindowsPath

from PIL import Image

from core.recognition_asset_extract import AddressablesCatalog, _bundle_file, resource_dir



RECIPE = Path(__file__).resolve().parents[1] / "assets/recognition/spec/tactical-public-portraits-v1.json"
METADATA = Path(__file__).resolve().parents[1] / "data/metadata/v1/student_catalog.json"
REVIEWED_RECIPE = "aa617aceecd173a7bff7f94b2c5a532cea34dde14e3abb85651d984c78411405"
DIRECTORY = "templates/tactical_lobby/public_portraits/"
PURPOSE = "tactical-student-template"
SOURCE = "public:tactical-character-portrait-v1"


def load_recipe():
    recipe = json.loads(RECIPE.read_bytes())
    data = json.dumps(recipe, sort_keys=True, separators=(",", ":")).encode()
    if sha256(data).hexdigest() != REVIEWED_RECIPE:
        raise ValueError("Unreviewed tactical portrait recipe")
    return recipe


def render(game, rows, catalog_sha256, *, checkpoint=lambda: None, progress=None):
    resources = resource_dir(game)
    catalog_path = resources / "Catalog/Windows/catalog_Windows.bytes"
    original = catalog_path.read_bytes()
    if sha256(original).hexdigest() != catalog_sha256:
        # Retained pixels at an old address do not verify a new costume-to-address mapping.
        raise ValueError("Client catalog changed; review the portrait address mapping")
    import UnityPy

    catalog = AddressablesCatalog(original)
    groups = defaultdict(dict)
    for stem, row in rows.items():
        address = row["address"]
        name = catalog.bundle_for(address)
        if not name or PureWindowsPath(name).name != name:
            raise ValueError(f"Missing public portrait bundle for {stem}")
        groups[name][address.rsplit("/", 1)[1]] = stem
    pictures = {}
    for name, stems in groups.items():
        checkpoint()
        file = _bundle_file(resources, name)
        if file is None:
            raise ValueError(f"Public portrait bundle is unavailable: {name}")
        env = UnityPy.load(str(file))
        for obj in env.objects:
            if obj.type.name != "Texture2D":
                continue
            stem = stems.get((obj.peek_name() or "").lower())
            if stem is None:
                continue
            if stem in pictures:
                raise ValueError(f"Ambiguous public texture for {stem}")
            with obj.read().image as source, source.convert("RGBA") as image:
                if image.size != (252, 204) or sha256(image.tobytes()).hexdigest() != rows[stem]["pixel_sha256"]:
                    raise ValueError(f"Public portrait needs review: {stem}")
                with BytesIO() as stream:
                    image.save(stream, format="PNG")
                    pictures[stem] = stream.getvalue()
            if progress is not None:
                progress(len(pictures))  # gate 25-d B3: portraits read so far
    if pictures.keys() != rows.keys() or original != catalog_path.read_bytes():
        raise ValueError("Incomplete or changing public portrait catalog")
    return pictures


