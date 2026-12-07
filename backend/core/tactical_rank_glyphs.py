"""Isolated Korean rank recognizer. All reference shapes come from the bundled font."""
from functools import lru_cache
from itertools import groupby
from io import BytesIO
import re

import numpy as np
from PIL import Image, ImageChops


CHARS = "0123456789,위"


@lru_cache(maxsize=1)
def atlas(sheet_bytes):
    with Image.open(BytesIO(sheet_bytes)) as sheet:
        if sheet.mode != "L" or sheet.size != (len(CHARS)*112,228):
            raise ValueError("Invalid tactical rank glyph sheet")
        return sheet.copy()


@lru_cache(maxsize=32)
def tile(char, native, sheet_bytes):
    x = CHARS.index(char)*112
    return atlas(sheet_bytes).crop((x,128 if native else 0,x+112,228 if native else 128))


def advance(char):
    return 19 if char == "," else 67 if char == "위" else 44


def spans(active):
    for enabled, group in groupby(enumerate(active), key=lambda item: bool(item[1])):
        points = list(group)
        if enabled:
            yield points[0][0], points[-1][0] + 1


def normalize(binary):
    y, x = np.where(binary)
    if not x.size:
        return None
    tight = binary[y.min():y.max() + 1, x.min():x.max() + 1]
    height, width = tight.shape
    target = (max(1, round(48 * width / height)), 48)
    resampled = Image.fromarray(tight.astype("uint8") * 255).resize(target, Image.Resampling.BILINEAR)
    return np.asarray(resampled, dtype=float) / 255


@lru_cache(maxsize=16)
def glyph(char, sheet_bytes):
    return normalize(np.asarray(tile(char,False,sheet_bytes)) >= 128)


def similarity(first, second):
    width = max(first.shape[1], second.shape[1])
    centered = []
    for image in (first, second):
        left = (width - image.shape[1]) // 2
        centered.append(np.pad(image, ((0, 0), (left, width - image.shape[1] - left))))
    a, b = centered
    return float(2 * np.minimum(a, b).sum() / (a.sum() + b.sum()))


@lru_cache(maxsize=1024)
def shape(text, sheet_bytes):
    image = Image.new("L", (max(96, len(text) * 82), 112))
    x = 3
    for char in text:
        ink = tile(char,True,sheet_bytes)
        box = (x,5,x+ink.width,5+ink.height)
        image.paste(ImageChops.screen(image.crop(box),ink),box[:2])
        x += advance(char)
    return normalize(np.asarray(image) >= 128)


def inspect_separated(image, pen_x, em, sheet_bytes):
    rgb = np.asarray(image.convert("RGB"), dtype=int)
    ink = (rgb.max(axis=2) < 145) & (np.ptp(rgb, axis=2) < 55)
    # The public prefab is left-aligned; the region left of the pen is UI decoration.
    ink[:, :max(0, int(pen_x - em * .15))] = False
    bands = [(t, b) for t, b in spans(ink.sum(axis=1) > 3) if b - t >= 12]
    if len(bands) != 1:
        return dict(value=None, reason="line_count")
    top, bottom = bands[0]
    if top == 0 or bottom == image.height:
        return dict(value=None, reason="vertical_clip")
    line = ink[top:bottom]
    parts = list(spans(line.any(axis=0)))
    if not 2 <= len(parts) <= 8:
        return dict(value=None, reason="part_count")
    if parts[0][0] == 0 or parts[-1][1] == image.width:
        return dict(value=None, reason="horizontal_clip")
    if not -.12 <= (parts[0][0] - pen_x) / em <= .27:
        return dict(value=None, reason="missing_first")
    readings = []
    for left, right in parts:
        mask = normalize(line[:, left:right])
        scores = sorted(((similarity(mask, glyph(char,sheet_bytes)), char) for char in "0123456789위,"), reverse=True)
        best, char = scores[0]
        readings.append(dict(char=char, score=round(best, 6), margin=round(best - scores[1][0], 6)))
    text = "".join(r["char"] for r in readings)
    if text.endswith("위"):
        left, right = parts[-1]
        rows = np.where(line[:,left:right].any(axis=1))[0]
        nominal = np.where(cell("위",sheet_bytes) >= .5)[0]
        expected_height = (int(nominal.max()) - int(nominal.min()) + 1) * em / 82
        if abs(int(rows[-1] - rows[0]) + 1 - expected_height) > 2 + .10 * expected_height:
            return dict(value=None, reason="glyph_size")
    number = text[:-1]
    complete = text.endswith("위") and re.fullmatch(r"[1-9][0-9]{0,2}(?:,[0-9]{3})*", number)
    agreement = similarity(normalize(line), shape(text,sheet_bytes))
    confident = agreement >= .88 and all(r["score"] >= .88 and r["margin"] >= .035 for r in readings)
    return dict(value=int(number.replace(",", "")) if complete and confident else None,
                text=text, readings=readings, line_score=round(agreement, 6),
                reason="ok" if complete and confident else "format_or_score")


@lru_cache(maxsize=16)
def cell(char,sheet_bytes):
    width = 72 if char == "위" else advance(char)
    return np.asarray(tile(char,True,sheet_bytes).crop((0,0,width,100)), dtype=float) / 255


def overlap(a, b):
    return float(2 * np.minimum(a, b).sum() / (a.sum() + b.sum()))


def grid_read(image, pen_x, em, sheet_bytes):
    # All digits use the same advance in the source font. Even touching glyphs
    # have separate cells; the comma uses its own advance and baseline.
    rgb = np.asarray(image.convert("RGB"), dtype=int)
    ink = (rgb.max(axis=2) < 145) & (np.ptp(rgb, axis=2) < 55)
    ink[:, :max(0, int(pen_x - em * .15))] = False
    bands = [(t, b) for t, b in spans(ink.sum(axis=1) > 3) if b-t >= 12]
    if len(bands) != 1:
        return None
    top, bottom = bands[0]
    cols = np.where(ink[top:bottom].any(axis=0))[0]
    if top == 0 or bottom == image.height or cols[0] == 0 or cols[-1] == image.width - 1:
        return None
    suffix = cell("위",sheet_bytes)
    sy, sx = np.where(suffix >= .5)
    scale = em / 82
    binary = Image.fromarray(ink.astype("uint8") * 255)
    accepted = {}
    for length in range(1, 8):
        pattern = format(10 ** (length - 1), ",").replace("1","0") + "위"
        widths = [cell(c,sheet_bytes).shape[1] for c in pattern]
        suffix_x = sum(widths[:-1])
        x = cols[-1] + .5 - scale * (suffix_x + sx.max() + .5)
        if abs(x - pen_x) > em * .12:
            continue
        sx_start = max(0, round(x + scale * suffix_x))
        rows = np.where(ink[top:bottom, sx_start:cols[-1]+1].sum(1) > 1)[0]
        if not len(rows):
            continue
        y = top + rows[0] + .5 - scale * (sy.min() + .5)
        for dx in (-.6, 0, .6):
            for dy in (-.6, 0, .6):
                mapped = binary.transform((sum(widths), 100), Image.Transform.AFFINE,
                         (scale,0,x+dx,0,scale,y+dy), Image.Resampling.BILINEAR)
                seen = np.asarray(mapped, dtype=float) / 255
                steps, start = [], 0
                for kind, width in zip(pattern, widths):
                    part = seen[:,start:start+width]
                    start += width
                    if kind == "0":
                        scores = sorted(((overlap(part, cell(c,sheet_bytes)), c) for c in "0123456789"), reverse=True)
                        score, char = scores[0]
                        margin = score - scores[1][0]
                    else:
                        char = kind
                        score = overlap(part, cell(kind,sheet_bytes))
                        # Also require punctuation and suffix to beat similarly sized alien shapes.
                        masked = normalize(part >= .5)
                        if masked is None:
                            break
                        margin = similarity(masked, glyph(kind,sheet_bytes)) - max(similarity(masked, glyph(c,sheet_bytes)) for c in "0123456789")
                    if score < .88 or margin < .035:
                        break
                    steps.append(dict(char=char, score=round(score,6), margin=round(margin,6)))
                if len(steps) != len(widths) or steps[0]["char"] == "0":
                    continue
                text = "".join(s["char"] for s in steps)
                expected = np.concatenate([cell(c,sheet_bytes) for c in text], axis=1)
                score = overlap(seen, expected)
                if score < .88:
                    continue
                result = dict(value=int(text[:-1].replace(",","")), text=text, readings=steps,
                              line_score=round(score,6),reason="source_grid")
                if text not in accepted or score > accepted[text]["line_score"]:
                    accepted[text] = result
    return next(iter(accepted.values())) if len(accepted) == 1 else None


def inspect(image, pen_x, em, sheet_bytes):
    first = inspect_separated(image, pen_x, em, sheet_bytes)
    if first["value"] is not None or first["reason"] in ("line_count","vertical_clip","horizontal_clip","missing_first"):
        return first
    return grid_read(image, pen_x, em, sheet_bytes) or first
