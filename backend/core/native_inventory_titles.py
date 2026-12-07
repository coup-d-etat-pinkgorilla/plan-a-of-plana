"""Draw the two inventory headers and their list captions from local Korean UI art."""
from contextlib import ExitStack
from functools import lru_cache
from hashlib import sha256
from io import BytesIO
import json
from PIL import Image
from core.native_detail_count import encode_cell
from core.native_inventory_label_layout import glyph_metrics, native_ink, position_round
from core.native_inventory_name_scene import nine_slice, outline8

from core.native_art_identity import matches_rgba


@lru_cache(maxsize=1)
def read_recipe(raw):
    if sha256(raw).hexdigest() != "5a6064245279f5f7195eccb90fcc42c6330a476877a2e47a0504c8fffe326f85":
        raise ValueError("Unverified inventory title layout")
    return json.loads(raw)


def registered(row):
    return row.get("scan_kind") == "inventory" and row.get("purpose") == "inventory-page-template"


def allows(row, size, digest, recipe):
    pin = recipe["items"].get(row["path"])
    return bool(registered(row) and pin and (row.get("identity_value"), row["sha256"], size, digest) ==
                (pin["identity"], pin["original"], pin["bytes"], pin["sha"]))


def _title(row, sprite, font, font_pin, *, base_size=True):
    with ExitStack() as stack:
        use = stack.enter_context
        native = use(nine_slice(sprite, row["native"], row["borders"], native_ui_extent=True))
        left, top, right, bottom = row["padding"]
        padded = use(Image.new("RGBA", (native.width + left + right, native.height + top + bottom)))
        padded.paste(native, (left, top))
        canvas = use(Image.new("RGBA", row["size"], "white"))
        def project(image, affine):
            with image.transform(canvas.size, Image.Transform.AFFINE, affine, Image.Resampling.BICUBIC) as layer:
                canvas.alpha_composite(layer)
        project(padded, row["background_affine"])
        _, masks = glyph_metrics(font, font_pin, row["text"], row["em"], round_advance=lambda n:int(position_round(n)))
        atlas = {char:use(mask) for char, mask in zip(row["text"], masks, strict=True)}
        coverage, _ = native_ink(row["glyphs"], atlas, 1)
        use(coverage)
        colour = tuple(row["colour"][c] for c in "rgb")
        if row["outline"]:
            layer, _ = outline8(coverage, glyph_rgb=colour, effect_rgba=tuple(row["effect"][c] for c in "rgba"),
                                final_alpha=row["colour"]["a"], distance=tuple(row["distance"][c] for c in "xy"))
            use(layer)
        else:
            layer = use(Image.new("RGBA", coverage.size, tuple(round(v*255) for v in colour)+(255,)))
            layer.putalpha(coverage)
        project(layer, row["label_affine"])
        rgb = use(canvas.convert("RGB"))
        if base_size:
            return encode_cell(rgb)
        with BytesIO() as output:
            rgb.save(output, format="PNG")
            return output.getvalue()


def _project_crop(row, region, window):
    width, height = window
    if width < 1 or height < 1 or width * height > 16777216 or width * 9 != height * 16:
        raise ValueError("unsupported inventory title dimensions")
    def box(w,h):
        return tuple(round(region[k]*n) for k,n in (('x1',w),('y1',h),('x2',w),('y2',h)))
    bx,by,_,_ = box(1280,720)
    x1,y1,x2,y2 = box(width,height)
    if x2 <= x1 or y2 <= y1:
        raise ValueError("empty inventory title crop")
    inv = 1280 / width
    dx, dy = x1*inv - bx, y1*inv - by
    result = dict(row, size=(x2-x1,y2-y1))
    for key in ('background_affine','label_affine'):
        a,b,c,d,e,f = row[key]
        result[key] = (a*inv,b*inv,c+a*dx+b*dy,d*inv,e*inv,f+d*dx+e*dy)
    return result


def render(recipe, font, read_sprite, *, window=(1280,720), regions=None):
    if not font.is_file() or sha256(font.read_bytes()).hexdigest() != recipe["font"]:
        return {}
    with ExitStack() as stack:
        sprites = {}
        for name, pin in recipe["sprites"].items():
            raw = read_sprite(name)
            if not raw:
                return {}
            with Image.open(BytesIO(raw)) as image:
                if image.format != "PNG":
                    return {}
                sprite = stack.enter_context(image.convert("RGBA"))
            if not matches_rgba(sprite, pin):
                return {}
            sprites[name] = sprite
        pictures = {}
        for path,row in recipe["items"].items():
            if window != (1280,720):
                region = regions[row["identity"].split(':')[1]]
                row = _project_crop(row, region, window)
            pictures[path] = _title(row, sprites[row["sprite"]], font, recipe["font"], base_size=window==(1280,720))
        return pictures
