"""Regenerate the basic skill sheet from the resolved layout, art atlas and Korean font."""

import argparse
import json
from hashlib import sha256
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory

from PIL import Image, ImageDraw, ImageFont

ASSET = "templates/generated/student_basic_skills/levels.png"

SPEC_ROOT = (
    Path(__file__).resolve().parent / "recognition_recipes/student-basic-skills-v1"
)
LAYOUT_SHA = "4f83711ecf2c4149e0e0401fd04e56b91130ad6d69de1d77187318bc570d8318"


def checked(path, digest, *, text=False):
    raw = path.read_bytes()
    if text:
        raw = raw.replace(b"\r\n", b"\n")
    if sha256(raw).hexdigest() != digest:
        raise ValueError(f"Source hash mismatch for {path.name}")
    return raw


def label(text, spec, font):
    canvas = Image.new("RGBA", spec["canvas"])
    width = sum(font.getlength(c) for c in text) + spec["spacing"] * (len(text) - 1)
    x = (canvas.width - width) * spec["alignment"]
    ascent, descent = font.getmetrics()
    baseline = (canvas.height - ascent - descent) / 2 + ascent
    draw = ImageDraw.Draw(canvas)
    for char in text:
        draw.text((x, baseline), char, font=font, fill=tuple(spec["rgba"]), anchor="ls")
        x += font.getlength(char) + spec["spacing"]
    return canvas


def build(font_path, spec_root=SPEC_ROOT):
    layout = json.loads(checked(spec_root / "layout.json", LAYOUT_SHA, text=True))
    font_bytes = checked(font_path, layout["font_sha256"])
    art_bytes = checked(spec_root / "art.png", layout["art_sha256"])
    rows = layout["positions"]
    width = sum(r["size"][0] for r in rows)
    height = max(r["size"][1] * (5 if r["layout"] == "circle" else 10) for r in rows)
    with (
        Image.open(BytesIO(art_bytes)) as art,
        Image.new("RGB", (width, height), "white") as sheet,
    ):
        x = 0
        outputs = {}
        for row in rows:
            is_ex = row["layout"] == "circle"
            limit = 5 if is_ex else 10
            font = ImageFont.truetype(BytesIO(font_bytes), row["font"]["em"])
            for value in range(1, limit + 1):
                with Image.new("RGBA", row["size"], "white") as cell:
                    if is_ex:
                        with art.crop(layout["art"][f"circle_{row['width']}"]) as arc:
                            cell.alpha_composite(arc)
                    if is_ex and value == limit:
                        with art.crop(layout["art"][f"max_{row['width']}"]) as glyph:
                            cell.alpha_composite(glyph)
                    elif is_ex:
                        with (
                            label(f"Lv.{value}", row["font"], font) as raw,
                            raw.transform(
                                cell.size,
                                Image.Transform.AFFINE,
                                row["inverse"],
                                Image.Resampling.BICUBIC,
                            ) as glyph,
                        ):
                            cell.alpha_composite(glyph)
                    else:
                        if value == limit:
                            raw = art.crop(layout["art"]["normal_max"])
                            box = row["max"]
                        else:
                            raw = label(f"Lv.{value}", row["font"], font)
                            box = row["number"]
                        with (
                            raw,
                            raw.resize(box["size"], Image.Resampling.LANCZOS) as glyph,
                        ):
                            cell.alpha_composite(glyph, box["position"])
                    with cell.convert("RGB") as rgb:
                        sheet.paste(rgb, (x, (value - 1) * rgb.height))
                        if row["width"] == 2560:
                            add_reference(outputs, row["layout"], value, limit, rgb)
            x += row["size"][0]
        with BytesIO() as stream:
            sheet.save(stream, format="PNG")
            blob = stream.getvalue()
        if (
            len(blob) != layout["sheet_bytes"]
            or sha256(blob).hexdigest() != layout["sheet_sha256"]
        ):
            raise ValueError(
                "Rendered basic skill sheet differs from the reviewed scanner input"
            )
        outputs[ASSET] = blob
    return outputs


def add_reference(outputs, layout, value, limit, image):
    if layout in ("normal2", "normal3") and value != limit:
        return
    label = "max" if value == limit else str(value)
    basename = {"normal2": "max_2", "normal3": "max_3"}.get(layout, label)
    group = "ex" if layout == "circle" else "normal"
    path = f"templates/student_basic/basic_skill/{group}/{basename}.png"
    with BytesIO() as stream:
        if layout == "normal2":
            # Preserve the 89-pixel reference width consumed by the older bank.
            with image.resize((89, 50), Image.Resampling.LANCZOS) as adapted:
                adapted.save(stream, format="PNG")
        else:
            image.save(stream, format="PNG")
        outputs[path] = stream.getvalue()


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--font", type=Path, required=True)
    p.add_argument("--out", type=Path, required=True)
    args = p.parse_args()
    if args.out.exists():
        p.error("output directory must be new")
    outputs = build(args.font)
    with TemporaryDirectory(dir=args.out.parent) as temp:
        staged = Path(temp) / "generated"
        for path, blob in outputs.items():
            dest = staged / path
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_bytes(blob)
        staged.rename(args.out)
