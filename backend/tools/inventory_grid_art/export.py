"""Publish all inventory comparison icons using two public game art sources."""
from contextlib import ExitStack
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from PIL import Image
import UnityPy
from .directory_publish import publish_directory


def digest(data):
    return sha256(data).hexdigest()


def emit(root, entry, img):
    key, category = entry["id"], entry["category"]
    if not key.isascii() or not key.replace("_","").isalnum() or category not in {
        "equipment","skill_book","skill_db","ooparts","presents"
    }:
        raise ValueError("unexpected inventory identifier")
    path=f"templates/inventory/{category}/{key}.png"
    out=root/path
    out.parent.mkdir(parents=True,exist_ok=True)
    with img.convert("RGBA") as rgba:
        if rgba.size!=(304,240) or digest(str(rgba.size).encode()+rgba.tobytes())!=entry["pixel_sha256"]:
            raise ValueError("inventory artwork differs from the verified version")
        with out.open("xb") as fp:
            rgba.save(fp,format="PNG")
    raw=out.read_bytes()
    source = (f"asset-pack/icons/items/{key}.png" if entry["region"]=="kr"
              else f"generated/public-inventory-art-v1/jp/{key}")
    return dict(item_id=key,path=path,sha256=digest(raw),bytes=len(raw),source_path=source)


def publish(kr, jp, dest):
    if dest.exists() or dest.is_symlink():
        raise FileExistsError(dest)
    spec=json.loads(Path(__file__).with_name("recipe.json").read_bytes())
    jp_catalog=(jp/"catalog_Remote.json").read_bytes()
    kr_catalog=json.loads((kr/"manifest.json").read_bytes())
    if digest(jp_catalog)!=spec["jp_catalog"] or kr_catalog["catalog_sha256"]!=spec["kr_catalog"]:
        raise ValueError("unsupported catalog version")
    rows=spec["rows"]
    if len(rows)!=497 or len({r["id"] for r in rows})!=497:
        raise ValueError("inventory recipe is incomplete")
    with TemporaryDirectory(dir=dest.parent) as temporary, ExitStack() as stack:
        root=Path(temporary)/"inventory"
        published={}
        archives=[stack.enter_context(ZipFile(f)) for f in sorted(kr.glob("icons-*.zip"))]
        for row in (r for r in rows if r["region"]=="kr"):
            icon=kr_catalog["icons"][row["id"]]
            archive,=[z for z in archives if icon["path"] in z.namelist()]
            raw=archive.read(icon["path"])
            if digest(raw)!=icon["sha256"] or icon["sha256"]!=row["png_sha256"]:
                raise ValueError("unverified Korean item texture")
            with Image.open(BytesIO(raw)) as image:
                published[row["id"]]=emit(root,row,image)
        for name,pin in spec["jp_bundles"].items():
            if Path(name).name!=name or not name.endswith(".bundle"):
                raise ValueError("invalid bundle name")
            raw=(jp/"AssetBundles"/name).read_bytes()
            if digest(raw)!=pin:
                raise ValueError("unverified Japanese item bundle")
            container=UnityPy.load(raw).container
            for row in (r for r in rows if r["region"]=="jp" and r["bundle"]==name):
                pointer=container[row["address"]]
                if pointer.type.name!="Texture2D" or pointer.path_id!=row["path_id"]:
                    raise ValueError("unverified Japanese texture reference")
                texture=pointer.read()
                if texture.m_Name!=row["id"]:
                    raise ValueError("unexpected Japanese item name")
                with texture.image as image:
                    published[row["id"]]=emit(root,row,image)
        output=[published[row["id"]] for row in rows]
        (root/"rows.json").write_text(json.dumps(output,indent=2),encoding="utf8")
        publish_directory(root,dest)
