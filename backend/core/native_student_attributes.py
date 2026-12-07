"""Render Student Info attribute labels from public art in the installed Korean client."""
from contextlib import ExitStack
from functools import lru_cache
from core.native_art_identity import matches_png
from hashlib import sha256
from io import BytesIO
import json
from PIL import Image, ImageChops
from core.native_inventory_label_layout import native_ink
from core.native_inventory_name_scene import nine_slice
from core.native_skill_art import png, tinted
from core.inventory_quantity_reader.rtl_private_font import private_font, raster

def tiles(scenes, art, font, pin, checkpoint):
    results={}
    with ExitStack() as common:
        glyphs={}
        for identity,widths in scenes.items():
            checkpoint()
            for width,scene in widths.items():
                with Image.new('RGBA',scene['size'],tuple(scene['background'])) as image:
                    for row in scene['layers']:
                        with ExitStack() as stack:
                            take=stack.enter_context
                            if 'glyphs' in row:
                                key=row['em'],row['italic']
                                if key not in glyphs:
                                    glyphs[key]=(common.enter_context(private_font(font,pin,em=key[0],italic=key[1])),{})
                                (gdi,dc),bank=glyphs[key]
                                for box in row['glyphs']:
                                    ch=box['character']
                                    if ch not in bank:
                                        _,mask=raster(gdi,dc,ch,key[0])
                                        bank[ch]=common.enter_context(mask)
                                coverage=take(native_ink(row['glyphs'],bank,1)[0])
                                source=take(Image.new('RGBA',coverage.size,tuple(row['rgba'])))
                                with Image.new('L',coverage.size,row['rgba'][3]) as alpha,ImageChops.multiply(alpha,coverage) as ink:
                                    source.putalpha(ink)
                            else:
                                src=art[row['source']]
                                if row.get('flip'):
                                    src=take(src.transpose(Image.Transpose.FLIP_LEFT_RIGHT))
                                if 'borders' in row:
                                    src=take(nine_slice(src,row['size'],row['borders'],native_ui_extent=True))
                                else:
                                    src=take(src.resize(row['size'],Image.Resampling.BILINEAR))
                                source=take(tinted(src,row['rgba']))
                            image.alpha_composite(take(source.transform(image.size,Image.Transform.AFFINE,row['affine'],Image.Resampling.BICUBIC)))
                    with image.convert('RGB') as rgb:
                        results[identity,int(width)]=png(rgb)
    return results


PIN = "adb009037568cfc60d1fadc43df5c4a99a30cd381b63f3e0b965166813a42493"
SOURCE = "generated:jp-student-attribute-renders-v1"
ATTRIBUTE = "student-attribute-template"
SHEET = "student-attribute-render-sheet"


@lru_cache(maxsize=1)
def read_recipe(raw):
    if sha256(raw).hexdigest() != PIN:
        raise ValueError("unverified student attribute recipe")
    return json.loads(raw)


def registered(row):
    return (row.get("scan_kind") == "student" and row.get("source_path") == SOURCE
            and row.get("purpose") in (ATTRIBUTE, SHEET))


def allows(row, size, digest, recipe):
    entry = recipe["members"].get(row["path"])
    return bool(registered(row) and entry
                and [row["identity_value"], row["purpose"], row["bytes"], row["sha256"], size, digest] == entry)


def assemble(images):
    """Yield the 19 full-size templates and the three sheets in the reader's sort order."""
    keys = sorted(identity for identity,width in images if width == 2560)
    output = {"templates/student_identity/attributes/" + key.replace(":", "/") + ".png":
              images[key,2560] for key in keys}
    for width in (1280,1600,1920):
        with ExitStack() as scope:
            parts = [scope.enter_context(Image.open(BytesIO(images[key,width]))) for key in keys]
            with Image.new("RGB",(max(im.width for im in parts),sum(im.height for im in parts))) as sheet:
                y = 0
                for im in parts:
                    sheet.paste(im,(0,y))
                    y += im.height
                output[f"templates/student_identity/attribute_renders/{width}.png"] = png(sheet)
    return output


def render(recipe, font, read_sprite, checkpoint):
    if font is None or sha256(font).hexdigest() != recipe["font"]:
        return {}
    with ExitStack() as stack:
        art = {}
        for name,pin in recipe["sprites"].items():
            raw = read_sprite(name)
            if not matches_png(raw, pin):
                return {}
            with Image.open(BytesIO(raw)) as im:
                art[name] = stack.enter_context(im.convert("RGBA"))
        return assemble(tiles(recipe["scenes"],art,font,recipe["font"],checkpoint))


