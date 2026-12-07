"""Draw a reviewed basic badge or growth-panel pack for the F3 installer."""
from argparse import ArgumentParser
from base64 import b64decode
from contextlib import ExitStack
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory

from PIL import Image

if __package__:
    from .inventory_name_layout import native_ink
else:
    from inventory_name_layout import native_ink

RECIPES = Path(__file__).parent / "recognition_recipes"
REVIEWED = {
    "growth": ("1dbbc8ea582e28cfae3c9615636c68842ef6d569917f176d961ea13c4b911aaa",
               "d50894af3ba5fa54d4933b088d097ef0deab22e9a15cbc8340c135ef0ed2b447"),
    "basic": ("d94ad772db67d9c3a554d563909089478f8268a8313cb7a70db35b7dfb2588c7",
              "f3aa3d9995ba54e6b9dc85e3675a3438b515c97bd1db6c42f0696639b061ff80"),
}


def draw(base, layers, art, glyphs):
    with base.copy() as canvas:
        for layer in layers:
            if "fixed" in layer:
                canvas.alpha_composite(art[layer["fixed"]])
                continue
            with ExitStack() as stack:
                if "sprite" in layer:
                    source = art[layer["sprite"]]
                else:
                    ink, _ = native_ink(layer["glyphs"], glyphs, 1)
                    stack.callback(ink.close)
                    source = stack.enter_context(Image.new("RGBA",ink.size,tuple(layer["colour"])))
                    source.putalpha(ink)
                tile = stack.enter_context(source.transform(canvas.size,Image.Transform.AFFINE,
                                                            layer["affine"],Image.Resampling.BICUBIC))
                if "projected_colour" in layer:
                    tinted = stack.enter_context(Image.new("RGBA",tile.size,tuple(layer["projected_colour"])))
                    with tile.getchannel("A") as alpha:
                        tinted.putalpha(alpha)
                    tile = tinted
                canvas.alpha_composite(tile)
        return canvas.convert("RGB")


def build(destination, family="growth"):
    destination = Path(destination).absolute()
    if os.path.lexists(destination):
        raise FileExistsError(destination)
    recipe_pin, pack_pin = REVIEWED[family]
    raw = (RECIPES / f"potential-{family}-v1.json").read_bytes()
    if sha256(raw).hexdigest() != recipe_pin:
        raise ValueError(f"Unrecognized potential {family} recipe")
    recipe = json.loads(raw)
    fingerprints = []
    with ExitStack() as stack, TemporaryDirectory(dir=destination.parent) as temporary:
        staged = Path(temporary)/"pack"
        staged.mkdir()
        art = {}
        for key, encoded in recipe["art"].items():
            data = b64decode(encoded,validate=True)
            if sha256(data).hexdigest() != key:
                raise ValueError("Damaged potential artwork")
            with Image.open(BytesIO(data)) as image:
                art[key] = stack.enter_context(image.copy())
        glyphs = {c:art[k] for c,k in recipe["glyphs"].items()}
        axes = ("basic",) if family == "basic" else ("hp","atk","heal")
        for axis in axes:
            base = art[recipe["base"][axis]]
            for level in range(1 if axis=="basic" else 0,26):
                identity = f"{axis}:{level}"
                filename = (f"hp-2560-{level}-{'max' if level==25 else 'normal'}.png"
                            if axis=="basic" else f"{axis}-{level}-2560.png")
                path = staged/filename
                with draw(base,recipe["scenes"][identity],art,glyphs) as rendered:
                    rendered.save(path)
                fingerprints.append(f"{identity} {sha256(path.read_bytes()).hexdigest()}")
        result = sha256("\n".join(sorted(fingerprints)).encode()).hexdigest()
        if result != pack_pin:
            raise ValueError("Rendered potential templates differ from the reviewed F3 pack")
        if os.path.lexists(destination):
            raise FileExistsError(destination)
        staged.rename(destination)
    return result


if __name__=="__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--family",choices=tuple(REVIEWED),default="growth")
    parser.add_argument("--output",required=True,type=Path,help="New directory for the rendered PNGs")
    args = parser.parse_args()
    print(build(args.output,args.family))
