"""Compose the registered static student ROI using the Korean client's public textures."""
from contextlib import ExitStack
from functools import lru_cache
from hashlib import sha256
from io import BytesIO
import json

from PIL import Image

from core.recognition_asset_extract import AddressablesCatalog, resource_dir
from core.student_portrait_pack import CATALOG_DIRECTORY, SIZE

RECIPE = "spec/native-student-portraits-v1.json"
PIN = "366bd1cf7ef5cf3b73ddf0f76b918963674b3e0f2b01c600c7a631dcc6282242"
INDEX = f"{CATALOG_DIRECTORY}/manifest.json"
INDEX_HASH = f"{CATALOG_DIRECTORY}/manifest.sha256"


def registered(row):
    identity = row.get("student_id")
    return (isinstance(identity, str) and row.get("scan_kind") == "student"
            and row.get("purpose") == "student-template"
            and row.get("source_path") == "generated:static-00-idle-zero-v1"
            and row["path"] == f"{CATALOG_DIRECTORY}/images/{identity}.png")


@lru_cache(maxsize=1)
def read_recipe(raw):
    if sha256(raw).hexdigest() != PIN:
        raise ValueError("unverified student portrait projection")
    return json.loads(raw)


def is_index(row):
    return (row["path"] in (INDEX,INDEX_HASH) and row.get("scan_kind")=="student"
            and row.get("purpose")=="student-static-pack-index")


def allows(row, size, digest, recipe):
    if registered(row):
        item = recipe["items"].get(row["student_id"])
        if item is None or item["sha"] != row["sha256"]:
            return False
        alternate = item["encoded"]
    elif is_index(row):
        original,alternate = recipe["indexes"][row["path"].rsplit("/",1)[1]]
        if original != [row["bytes"],row["sha256"]]:
            return False
    else:
        return False
    return [size,digest] in ([row["bytes"],row["sha256"]],alternate)


def crop_background(image, width, height):
    left, top = 640-width/2, 360-height/2
    right, bottom = 640+width/2, 360+height/2
    sx, sy = image.width/(right-left), image.height/(bottom-top)
    return image.transform(SIZE, Image.Transform.AFFINE, (sx,0,(204-left)*sx,0,sy,(47-top)*sy),
                           Image.Resampling.BILINEAR)


def paint(layers, images, background):
    import cv2
    import numpy as np

    textures = []
    for image in images:
        tex = np.asarray(image).astype(np.float32)/255
        tex[:,:,:3] *= tex[:,:,3:]
        textures.append(tex)
    canvas = np.ones((SIZE[1],SIZE[0],4),np.float32)
    canvas[:,:,:3] = np.asarray(background)/255
    for info in layers:
        layer = np.zeros_like(canvas)
        for (x,y,right,bottom), projection, corners in info["triangles"]:
            size = right-x,bottom-y
            sampled = cv2.warpAffine(textures[info["page"]],np.array(projection),size,
                                     flags=cv2.INTER_LINEAR,borderMode=cv2.BORDER_CONSTANT)
            mask = np.zeros(size[::-1],np.uint8)
            cv2.fillConvexPoly(mask,np.array(corners,np.int32),255,shift=8)
            covered = mask > 0
            layer[y:bottom,x:right][covered] = sampled[covered]
        tint = np.array(info["tint"])
        layer[:,:,:3] *= tint[:3]*tint[3]
        layer[:,:,3] *= tint[3]
        if info["blend"] == "additive":
            canvas[:,:,:3] += layer[:,:,:3]
        else:
            canvas = layer+canvas*(1-layer[:,:,3:])
    with Image.fromarray(np.round(np.clip(canvas[:,:,:3],0,1)*255).astype(np.uint8)) as image, BytesIO() as output:
        image.save(output,format="PNG")
        return output.getvalue(),sha256(image.tobytes()).hexdigest()


def render(game, recipe, rows, member, checkpoint, index_raw, progress=None):
    import UnityPy

    if (rows.keys() != recipe["items"].keys() or not index_raw
            or [len(index_raw),sha256(index_raw).hexdigest()] != recipe["indexes"]["manifest.json"][0]
            or any(r["sha256"] != recipe["items"][k]["sha"] for k,r in rows.items())):
        return {}
    root = resource_dir(game)
    catalog_raw = member(root,"Catalog/Windows/catalog_Windows.bytes").read_bytes()
    catalog = AddressablesCatalog(catalog_raw)

    @lru_cache(maxsize=2)
    def bundle(name):
        for folder in ("GameData","Preload"):
            path = member(root, f"{folder}/Windows/{name}")
            if path.is_file():
                return UnityPy.load(str(path))
        return None

    def texture(address):
        _,object_id,size,pixel_sha = recipe["textures"][address]
        name = catalog.bundle_for(address)
        if not name or "/" in name or "\\" in name or ":" in name:
            return None
        env = bundle(name)
        if env is None:
            return None
        matches = [obj for obj in env.objects if obj.path_id == object_id and obj.type.name == "Texture2D"]
        if not matches:
            stem = address.rsplit("/", 1)[-1].rsplit(".", 1)[0].casefold()
            matches = [obj for obj in env.objects if obj.type.name == "Texture2D"
                       and (obj.peek_name() or "").casefold() == stem]
        if len(matches) != 1:
            return None
        with matches[0].read().image as source:
            image = source.convert("RGBA")
        if list(image.size) == size and sha256(image.tobytes()).hexdigest() == pixel_sha:
            return image
        image.close()
        return None

    output = {}
    zoom = 1280/2960
    with ExitStack() as common:
        overlay = texture(recipe["overlay"])
        if overlay is None:
            return {}
        common.enter_context(overlay)
        effect = common.enter_context(crop_background(overlay,3120*zoom,3120*zoom))
        with effect.getchannel("A") as alpha,alpha.point(lambda v:round(v*.35)) as faded:
            effect.putalpha(faded)
        backgrounds = {}
        for drawn,(identity,r) in enumerate(recipe["items"].items()):
            checkpoint()
            if progress is not None:
                progress(drawn)  # gate 25-d B3: portraits drawn before this one
            address = r["background"]
            if address not in backgrounds:
                source = texture(address)
                backgrounds[address] = None
                if source is not None:
                    with source,crop_background(source,3120*zoom,2340*zoom) as base,Image.alpha_composite(base,effect) as combined:
                        backgrounds[address] = common.enter_context(combined.convert("RGB"))
            if backgrounds[address] is None:
                continue
            with ExitStack() as student:
                images = []
                for address in r["textures"]:
                    source = texture(address)
                    if source is None:
                        break
                    images.append(student.enter_context(source))
                else:
                    png,rgb = paint(r["layers"],images,backgrounds[r["background"]])
                    if rgb == r["rgb"] and [len(png),sha256(png).hexdigest()]==r["encoded"]:
                        output[rows[identity]["path"]] = png
        bundle.cache_clear()
    if member(root, "Catalog/Windows/catalog_Windows.bytes").read_bytes() != catalog_raw:
        raise ValueError("client catalog changed during portrait preparation")
    if len(output) != len(rows):
        return {r["path"]:output[r["path"]] for r in rows.values()
                if r["path"] in output and recipe["items"][r["student_id"]]["encoded"]==[r["bytes"],r["sha256"]]}
    output.update(bound_indexes(recipe, index_raw, sha256(catalog_raw).hexdigest()))
    return output


def bound_indexes(recipe, index_raw, catalog_sha):
    """Only the installed catalog binding may differ from the reviewed index."""
    if [len(index_raw), sha256(index_raw).hexdigest()] != recipe["indexes"]["manifest.json"][0]:
        raise ValueError("unverified source portrait index")
    index = json.loads(index_raw)
    for entry in index["entries"]:
        entry["bytes"],entry["sha256"] = recipe["items"][entry["identity"]]["encoded"]
    local = (json.dumps(index,ensure_ascii=False,sort_keys=True,indent=2)+"\n").encode()
    receipt = (sha256(local).hexdigest()+"\n").encode()
    for name,data in ((INDEX,local),(INDEX_HASH,receipt)):
        if [len(data),sha256(data).hexdigest()]!=recipe["indexes"][name.rsplit("/",1)[1]][1]:
            raise ValueError("unverified local student portrait index")
    index["catalog_sha256"] = catalog_sha
    local = (json.dumps(index,ensure_ascii=False,sort_keys=True,indent=2)+"\n").encode()
    return {INDEX: local, INDEX_HASH: (sha256(local).hexdigest()+"\n").encode()}
