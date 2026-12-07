"""Reproduce registered combat digits from a verified local typeface."""
from hashlib import sha256
from io import BytesIO
from pathlib import PurePosixPath

from PIL import Image, ImageDraw, ImageFont

from core.recognition_image_ops import normalize_mask


FONT = "GyeonggiTitle-Bold"
FONT_SHA = "f490194d9bf161f70076d01c9fb0a24d0019a324102de46c5fef579188ee96e6"

# Height, width adjustment, sampling phase (x, y), ink threshold and right crop.
# Several registered observations have the same PNG digest.
RECIPES = {
    '148d26b32863a54bee4f0a6099df795663017a377dfa0fa6cc153669f7e81c65': (25, 0.5, 0, 0.5, 176, 1),
    '3a946652a503e8f3461f28a28b59d2b5248c49b65b8bd5692ddf7b9704f9637d': (28, 0.0, 0, 0, 208, 0),
    '63a9e263bbbaf7a4c2aada940381cf44848af53ef81c09a9f40fe4a688530efa': (22, 0.0, 0.5, 0, 48, 0),
    '65a573f111272a81bbe78cfabf749f3254a0778037dc3544376ec69ec61491d4': (22, 0.5, 0, 0, 48, 0),
    '9113a3ffa2116fa231c2f276c2e7a6b6180d93b8a7c53b652fccdeb65045853a': (22, 0.5, 0, 0, 144, 0),
    '96f06a660ff79a285c1a041afcf76f28669aa22d2bd4f751abf8ea91f71c14fe': (28, 0.0, 0, 0, 112, 0),
    'd7a4ec4452d966a765edf9e3d79895e2c170a27a1e08fcbc7ba4950c1a115b5d': (25, 0.0, 0.5, 0.5, 80, 1),
}


def registered(row):
    name = PurePosixPath(row["path"])
    return (row.get("scan_kind") == "student" and row.get("purpose") == "student-basic-combat-digit-template"
            and row.get("digit") == "1" and row.get("sha256") in RECIPES
            and name.parent.as_posix() == "templates/student_basic/basic_combat_stat_digits/1"
            and name.suffix == ".png"
            and row.get("source_path") == "../v6/templates/basic_combat_stat_digits/1/" + name.name)


def render(font):
    if not font or sha256(font).hexdigest() != FONT_SHA:
        return {}
    face = ImageFont.truetype(BytesIO(font), 128)
    left, top, right, bottom = face.getbbox("1")
    outputs = {}
    with Image.new("L", (right-left, bottom-top)) as canvas:
        ImageDraw.Draw(canvas).text((-left, -top), "1", font=face, fill=255)
        with canvas.crop(canvas.getbbox()) as source:
            for digest, (height, adjustment, dx, dy, threshold, right_crop) in RECIPES.items():
                width = height * source.width / source.height + adjustment
                sx, sy = source.width / width, source.height / height
                affine = (sx, 0, -(1+dx)*sx, 0, sy, -(1+dy)*sy)
                with source.transform((round(width)+4, height+4), Image.Transform.AFFINE,
                                      affine, Image.Resampling.BICUBIC) as projected:
                    with projected.point(lambda v: 255 if v >= threshold else 0) as ink:
                        box = ink.getbbox()
                        if box is None or box[2]-right_crop <= box[0]:
                            continue
                        with ink.crop((box[0],box[1],box[2]-right_crop,box[3])) as cropped:
                            mask = normalize_mask(cropped)
                if mask is not None:
                    with mask, BytesIO() as stream:
                        mask.save(stream, format="PNG")
                        raw = stream.getvalue()
                    if sha256(raw).hexdigest() == digest:
                        outputs[digest] = raw
    return outputs
