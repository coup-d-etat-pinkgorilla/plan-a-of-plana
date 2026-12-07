"""Build an inventory-detail Korean name pack for the existing F9 publisher."""
import argparse
from contextlib import ExitStack
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

import numpy as np
from PIL import Image

if __package__:
    from . import inventory_name_layout as layout
else:
    import inventory_name_layout as layout


RECIPE = Path(__file__).resolve().parent / "recognition_recipes/inventory-names-v1"
WINDOWS = ((1280, 720), (1920, 1080), (2560, 1440))


def render(native, origin, base, badge, world, box, window):
    width, height = window
    left, top = origin
    scale = height / 1665
    screen = np.array([[scale,0,width/2],[0,-scale,height/2],[0,0,1]])
    to_screen = screen @ world @ np.array([[1,0,left],[0,-1,top],[0,0,1]])
    x,y,right,bottom = box
    inverse = np.linalg.inv(to_screen) @ np.array([[1,0,x],[0,1,y],[0,0,1]])
    if base.size != (right-x,bottom-y) or (badge is not None and badge.size != base.size):
        raise ValueError("Inconsistent name scene dimensions")
    with native.transform(base.size, Image.Transform.AFFINE, tuple(inverse[:2].reshape(-1)), Image.Resampling.BICUBIC) as ink:
        with base.copy() as canvas, Image.new("RGBA",base.size,"white") as letters:
            letters.putalpha(ink)
            canvas.alpha_composite(letters)
            if badge is not None:
                canvas.alpha_composite(badge)
            return canvas.convert("RGB")


def preserve_encoding(image, current, reference, profile, item, approved):
    if sha256(current).hexdigest()==approved:
        return current
    path=(reference/"templates/inventory_f9/inventory_detail_names"/profile/(item+".png")).resolve()
    if path.is_relative_to(reference) and path.is_file() and path.stat().st_size<=1_048_576:
        encoded=path.read_bytes()
        if sha256(encoded).hexdigest()==approved:
            with Image.open(BytesIO(encoded)) as previous:
                if previous.mode==image.mode and previous.size==image.size and previous.tobytes()==image.tobytes():
                    return encoded
    return current


def build(font, destination, labels=None, reference=None):
    if destination.exists() or destination.is_symlink():
        raise FileExistsError(destination)
    if reference is not None:
        reference=reference.resolve(strict=True)
    recipe = json.loads((RECIPE/"recipe.json").read_bytes())
    rows = recipe["roster"]
    names = {r["id"]:r["text"] for r in rows}
    if labels is not None:
        if not isinstance(labels,dict) or labels.keys()-names.keys():
            raise ValueError("Name changes must identify registered items")
        names.update(labels)
    if any(not isinstance(s,str) or not s.strip() or len(s)>512 for s in names.values()):
        raise ValueError("Invalid display name")
    alphabet = "".join(sorted(set("".join(names.values()).replace("\n","")+")")))
    header = recipe["manifest_header"]
    entries = []
    with TemporaryDirectory(dir=destination.parent) as temp, ExitStack() as stack:
        staged = Path(temp)/"pack"
        staged.mkdir()
        metrics, masks = layout.glyph_metrics(font,recipe["font_sha256"],alphabet,104,
            round_advance=lambda n:int(layout.position_round(n)),allow_spaces=True)
        for mask in masks:
            if mask is not None:
                stack.callback(mask.close)
        glyphs = {m["char"]:m for m in metrics}
        atlas = dict(zip(alphabet,masks))
        advances = {c:g["advance"] for c,g in glyphs.items()}
        layers = {}
        with ZipFile(RECIPE/"layers.zip") as archive:
            for key, member in recipe["layers"].items():
                raw = archive.read(member)
                if member != sha256(raw).hexdigest()+".png":
                    raise ValueError("Damaged inventory name layer")
                with Image.open(BytesIO(raw)) as image:
                    if image.mode!="RGBA" or image.format!="PNG":
                        raise ValueError("Invalid name layer format")
                    layers[key] = stack.enter_context(image.copy())
        for row in rows:
            identity = row["id"]
            profile, item = identity.split(":")
            if not all(i.replace("_","").isalnum() for i in (profile,item)):
                raise ValueError("Invalid item identity")
            config = header["profiles"][profile]
            role = config["source"]
            chosen = layout.select_name(names[identity],advances,role=role+"_name",wrap_characters="")
            geometry = layout.geometry(chosen,glyphs,glyphs[")"])
            native, origin = layout.native_ink(geometry["glyph_boxes_ui_y_up"],atlas,chosen["font_scale"])
            with native:
                for width,height in WINDOWS:
                    box = [round(config["name"][k]*n) for k,n in zip(("x1","y1","x2","y2"),(width,height)*2)]
                    base = layers[f"{profile}/{width}"]
                    badge = layers[f"tier{row['tier']}/{width}"] if row["tier"] is not None else None
                    name = f"{profile}--{item}-{width}.png"
                    with render(native,origin,base,badge,recipe["world"][role],box,(width,height)) as image:
                        with BytesIO() as out:
                            image.save(out,format="PNG")
                            raw=out.getvalue()
                        if reference is not None and width==1280:
                            raw=preserve_encoding(image,raw,reference,profile,item,row["primary_sha256"])
                    (staged/name).write_bytes(raw)
                    entries.append(dict(identity=identity,window=[width,height],bytes=len(raw),sha256=sha256(raw).hexdigest(),roi_box=box,path=name))
        manifest = dict(version=header["version"],kind=header["kind"],entries=entries,
                        profiles=header["profiles"],background_condition=header["background_condition"],
                        limits=header["limits"],base_manifest_sha256=header["base_manifest_sha256"])
        content = (json.dumps(manifest,ensure_ascii=False,indent=2)+"\n").encode()
        (staged/"manifest.json").write_bytes(content)
        staged.rename(destination)
    return len(entries),sha256(content).hexdigest()


if __name__=="__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--font",type=Path,required=True,help="Reviewed Korean GyeonggiTitle-Bold.ttf")
    parser.add_argument("--output",type=Path,required=True,help="New folder under an existing directory")
    parser.add_argument("--labels",type=Path,help="Optional UTF-8 JSON changes mapping known item IDs to new display text")
    parser.add_argument("--reference-v1",type=Path,help="Preserve the reviewed 720p PNG encoding when every RGB pixel matches")
    args = parser.parse_args()
    count,pin = build(args.font,args.output,json.loads(args.labels.read_bytes()) if args.labels else None,args.reference_v1)
    print(f"{count} name images, manifest SHA-256 {pin}")
