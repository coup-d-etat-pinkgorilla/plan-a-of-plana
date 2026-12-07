"""Generate the right-aligned blue stars in the exclusive weapon popup."""
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path

from PIL import Image


SPEC_DIR = Path(__file__).resolve().parents[1] / "assets/recognition/spec"


def generate_basic_weapon_star(destination: Path) -> dict:
    source = (SPEC_DIR / "sprites/Common_Icon_Formation_Star_2.png").read_bytes()
    if sha256(source).hexdigest() != "8fb2234e8fb6c2529ee9e92ec6774e47b981ec750309690380fa35cd567b3d4d":
        raise ValueError("Unreviewed basic weapon star source")
    relative = "templates/generated/weapon_basic/star.png"
    path = destination / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    with Image.open(BytesIO(source)) as original, original.resize((40, 37), Image.Resampling.BILINEAR) as tile:
        tile.save(path)
    data = path.read_bytes()
    digest = sha256(data).hexdigest()
    if digest != "570b752c96c78244bcba3458a558ad919084a05681b95b93239e2213cdbdfeed":
        raise ValueError("Basic weapon star differs from the reviewed render")
    return dict(path=relative, scan_kind="student", purpose="student-weapon-basic-star-template",
                required=True, weapon_value="reference", source_path="generated:weapon-basic-star-v1",
                bytes=len(data), sha256=digest)


def generate_weapon_stars(destination: Path) -> list[dict]:
    recipe = json.loads((SPEC_DIR / "weapon-growth-stars-v1.json").read_bytes())
    source = (SPEC_DIR / recipe["sprite"]).read_bytes()
    if sha256(source).hexdigest() != recipe["sprite_sha256"]:
        raise ValueError("Weapon star sprite differs from the approved recipe")
    width, height = recipe["screen"]
    left, top, right, bottom = (
        round(value * axis) for value, axis in zip(recipe["roi"], (width, height, width, height))
    )
    size = right - left, bottom - top
    scale = 4
    assets = []
    with Image.open(BytesIO(source)) as original, original.convert("RGBA") as sprite:
        slots = recipe["slots_left_to_right"]
        for grade in range(1, len(slots) + 1):
            with Image.new("RGBA", (size[0] * scale, size[1] * scale), "white") as canvas:
                for x1, y1, x2, y2 in slots[-grade:]:
                    star_size = round((x2 - x1) * width * scale), round((y2 - y1) * height * scale)
                    origin = round((x1 * width - left) * scale), round((y1 * height - top) * scale)
                    with sprite.resize(star_size, Image.Resampling.LANCZOS) as star:
                        canvas.alpha_composite(star, origin)
                relative = f"templates/generated/weapon_growth/stars/{grade}.png"
                path = destination / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                with canvas.resize(size, Image.Resampling.LANCZOS) as scaled, scaled.convert("RGB") as rgb:
                    rgb.save(path)
            data = path.read_bytes()
            purpose = "student-weapon-menu-star-template" if grade <= 4 else "student-weapon-menu-star-rejection"
            assets.append(dict(path=relative, scan_kind="student", purpose=purpose,
                               required=True, bytes=len(data), sha256=sha256(data).hexdigest(),
                               source_path="generated:weapon-growth-stars-v1", weapon_value=str(grade)))
    return assets
