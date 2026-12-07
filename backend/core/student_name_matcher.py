"""O3-1 catalog name rendering, isolated from authoritative student identity.

Templates and fonts are never bundled here. Only a hash-verified font from an
existing local extraction cache is read. No extraction, game input or disk cache
mutation occurs. Results cannot select a student or change review decisions.
"""

from __future__ import annotations

import hashlib
import json
import math
import os
from dataclasses import dataclass, field
from pathlib import Path

import PIL
from PIL import Image, ImageDraw, ImageFont, features

from core import recognition_thresholds as rt
from core import student_meta
from core.runtime_paths import (
    BACKEND_DIR,
    resolve_extracted_asset_root,
    resolve_metadata_catalog_path,
)

# This lookup is identical to the per-template callable used by C5 originally.
# C0 retains its original point/render/packing path.
_C5_BINARY_LUT = tuple(255 if pixel > 128 else 0 for pixel in range(256))


@dataclass(frozen=True)
class NameMatch:
    student_ref: str | None
    score: float = 0.0
    margin: float = 0.0
    status: str = "unavailable"
    runner_up: str | None = None
    runner_exists: bool | None = field(default=None, compare=False)
    runner_margin: float | None = field(default=None, compare=False)


def cached_name_font():
    root = resolve_extracted_asset_root()
    caches = sorted(
        root.glob("*/manifest.json"), key=lambda p: p.stat().st_mtime, reverse=True
    )
    for path in caches:
        try:
            manifest = json.loads(path.read_text(encoding="utf-8"))
            entry = manifest["fonts"]["GyeonggiTitle-Bold"]
            font = (path.parent / entry["path"]).resolve()
            if not font.is_relative_to(path.parent.resolve()):
                continue
            digest = hashlib.sha256(font.read_bytes()).hexdigest()
            if digest == entry["sha256"]:
                return font, digest, manifest.get("catalog_sha256")
        except (OSError, ValueError, KeyError, TypeError):
            continue
    return None, None, None


class StudentNameMatcher:
    def __init__(
        self,
        font_path: Path | None = None,
        *,
        names=None,
        spec=None,
        variant=None,
        layout_engine=None,
    ):
        # Explicit selection is for offline callers. App construction still occurs
        # only behind the adapter's existing master switch.
        if variant is None:
            variant = (
                "c5"
                if (
                    os.environ.get("BA_PLANNER_STUDENT_NAME_SHADOW") == "1"
                    and os.environ.get("BA_PLANNER_STUDENT_NAME_SHADOW_V2") == "1"
                )
                else "c0"
            )
        if variant not in ("c0", "c5", "c6"):
            raise ValueError("variant must be c0, c5 or c6")
        if layout_engine not in (None, "BASIC", "RAQM"):
            raise ValueError("layout_engine must be BASIC or RAQM")
        if layout_engine == "RAQM" and not features.check("raqm"):
            raise RuntimeError("requested RAQM layout engine is unavailable")
        self.variant = variant
        self._supersampled = variant in ("c5", "c6")
        self.layout_engine = layout_engine or (
            "RAQM" if features.check("raqm") else "BASIC"
        )
        self._layout = getattr(ImageFont.Layout, self.layout_engine)
        self.last_v2_evidence = None
        self.template_fingerprint = None
        self.font_path = Path(font_path) if font_path is not None else None
        self.font_sha = self.catalog_sha = None
        self.names = names
        self.spec = spec
        self._templates = {}
        self._attempted_font = False
        self.last_candidate_scope = None

    @property
    def last_v3_evidence(self):
        """C6 offline trace; C0/C5 keep their existing observation interfaces."""
        return self.last_v2_evidence if self.variant == "c6" else None

    def _load(self):
        if self.names is None:
            catalog_bytes = resolve_metadata_catalog_path().read_bytes()
            self.name_catalog_sha = hashlib.sha256(catalog_bytes).hexdigest()
            data = json.loads(catalog_bytes)
            self.names = {
                key: row["display_name"] for key, row in data["students"].items()
            }
        if self.spec is None:
            version = {"c0": 1, "c5": 2, "c6": 3}[self.variant]
            path = (
                BACKEND_DIR
                / f"assets/recognition/spec/student-name-shadow-v{version}.json"
            )
            spec_bytes = path.read_bytes()
            self.spec_sha = hashlib.sha256(spec_bytes).hexdigest()
            self.spec = json.loads(spec_bytes)
        if not self._attempted_font:
            self._attempted_font = True
            if self.font_path is None:
                self.font_path, self.font_sha, self.catalog_sha = cached_name_font()
            else:
                self.font_sha = hashlib.sha256(self.font_path.read_bytes()).hexdigest()
        if self.template_fingerprint is None:
            canonical = lambda data: json.dumps(
                data, sort_keys=True, ensure_ascii=False, separators=(",", ":")
            ).encode("utf-8")
            self.template_fingerprint = {
                "variant": self.variant,
                "spec_version": self.spec.get(
                    "version", {"c0": 1, "c5": 2, "c6": 3}[self.variant]
                ),
                "spec_sha256": getattr(
                    self, "spec_sha", hashlib.sha256(canonical(self.spec)).hexdigest()
                ),
                "font_sha256": self.font_sha,
                "catalog_sha256": getattr(
                    self,
                    "name_catalog_sha",
                    hashlib.sha256(canonical(self.names)).hexdigest(),
                ),
                "asset_catalog_sha256": self.catalog_sha,
                "pillow_version": PIL.__version__,
                "freetype_version": features.version("freetype2"),
                "layout_engine": self.layout_engine,
                "raqm_version": features.version("raqm"),
                "banks": [],
            }

    def roi(self, size):
        width, height = size
        if height <= 0 or abs(width / height - 16 / 9) > 0.02:
            raise ValueError("unvalidated name-label aspect")
        spec = self.spec
        scale = height / round(spec["root_width"] / (width / height))
        label, pad = spec["label"], spec["padding"]
        box = (
            math.floor((label["x"] - pad["left"]) * scale),
            math.floor(
                height - (label["y"] + label["height"] / 2 + pad["top"]) * scale
            ),
            math.ceil(
                max(
                    (label["x"] + label["width"]) * scale,
                    width * spec["observed_right_ratio"],
                )
            ),
            math.ceil(
                height - (label["y"] - label["height"] / 2 - pad["bottom"]) * scale
            ),
        )
        self._roi_fingerprint = {
            "source_size": [width, height],
            "roi": list(box),
            "scale": scale,
            "translation_radius": max(1, round(2 * height / 1440)),
        }
        return box, scale

    @staticmethod
    def white_mask(image, height):
        threshold, chroma = (200, 40) if height >= 1440 else (190, 50)
        with image.convert("RGB") as rgb:
            mask = Image.new("L", rgb.size)
            mask.putdata(
                [
                    255 if min(p) > threshold and max(p) - min(p) < chroma else 0
                    for p in rgb.getdata()
                ]
            )
        return mask

    @staticmethod
    def _bits(mask, size):
        box = mask.getbbox()
        if box is None:
            return 0, 0
        with mask.crop(box) as tight, Image.new("1", size) as canvas:
            canvas.paste(tight.convert("1"), (4, 4))
            bits = int.from_bytes(canvas.tobytes(), "big")
        return bits, bits.bit_count()

    @staticmethod
    def _template_bits(mask, size):
        """Pack a binary C5 template with the exact legacy canvas coordinates.

        Encoding only the occupied temporary canvas avoids rasterizing thousands
        of known-zero pixels. Row padding and the bottom shift restore the full
        canvas bits; matching, translations and differential columns see the
        identical integer. Observations and C0 still use _bits unchanged.
        """
        if size[0] % 8 or size[0] <= 4 or size[1] <= 4:
            return StudentNameMatcher._bits(mask, size)
        box = mask.getbbox()
        if box is None:
            return 0, 0
        # Legacy paste clips oversized binary templates at the right/bottom.
        box = (
            box[0],
            box[1],
            min(box[2], box[0] + size[0] - 4),
            min(box[3], box[1] + size[1] - 4),
        )
        with mask.crop(box) as tight:
            packed = (min(size[0], ((tight.width + 4 + 7) // 8) * 8), tight.height + 4)
            with Image.new("1", packed) as canvas, tight.convert("1") as binary:
                canvas.paste(binary, (4, 4))
                raw = canvas.tobytes()
        count = int.from_bytes(raw, "big").bit_count()
        stride = packed[0] // 8
        tail = bytes((size[0] - packed[0]) // 8)
        rows = b"".join(
            raw[index : index + stride] + tail for index in range(0, len(raw), stride)
        )
        bits = int.from_bytes(rows, "big") << ((size[1] - packed[1]) * size[0])
        return bits, count

    @staticmethod
    def _c6_canvas_geometry(bbox):
        """Preserve bbox origin; add zero pixels only on the right/bottom."""
        left, top, right, bottom = bbox
        width, height = right - left, bottom - top
        return (width + width % 2, height + height % 2), (-left, -top)

    def _render(self, size, scale):
        ems = (
            tuple(
                range(
                    2 * round(self.spec["em_design"] * scale) - 2,
                    2 * round(self.spec["em_design"] * scale) + 3,
                )
            )
            if self._supersampled
            else tuple(
                range(
                    max(1, round(self.spec["em_design"] * scale) - 1),
                    round(self.spec["em_design"] * scale) + 2,
                )
            )
        )
        key = (size, ems, self.font_sha, self.layout_engine, self.variant)
        if key not in self._templates:
            templates = {}
            fonts = {
                em: ImageFont.truetype(
                    str(self.font_path), em, layout_engine=self._layout
                )
                for em in ems
            }
            for sid, text in self.names.items():
                variants = []
                for em in ems:
                    font = fonts[em]
                    bbox = font.getbbox(text)
                    raster_size = (bbox[2] - bbox[0], bbox[3] - bbox[1])
                    draw_origin = (-bbox[0], -bbox[1])
                    if self.variant == "c6":
                        if min(raster_size) <= 0:
                            variants.append((0, 0))
                            continue
                        raster_size, draw_origin = self._c6_canvas_geometry(bbox)
                    with Image.new("L", raster_size, 0) as image:
                        ImageDraw.Draw(image).text(
                            draw_origin, text, font=font, fill=255
                        )
                        if self._supersampled:
                            with (
                                image.resize(
                                    (
                                        max(1, image.width // 2),
                                        max(1, image.height // 2),
                                    ),
                                    Image.Resampling.BILINEAR,
                                ) as reduced,
                                reduced.point(_C5_BINARY_LUT) as binary,
                            ):
                                variants.append(self._template_bits(binary, size))
                        else:
                            with image.point(lambda p: 255 if p > 128 else 0) as binary:
                                variants.append(self._bits(binary, size))
                templates[sid] = variants
            self._templates[key] = templates
            self.template_fingerprint["banks"].append(
                {
                    "canvas_size": list(size),
                    "roi_context": getattr(self, "_roi_fingerprint", None),
                    "scale": scale,
                    "ems": list(ems),
                    "roi_geometry": {
                        key: self.spec[key]
                        for key in (
                            "label",
                            "padding",
                            "root_width",
                            "observed_right_ratio",
                        )
                    },
                    "render_scale": 2 if self._supersampled else 1,
                    "reduction": (
                        "BILINEAR even-right-bottom exact-half >128"
                        if self.variant == "c6"
                        else "BILINEAR floor-half >128"
                        if self.variant == "c5"
                        else None
                    ),
                    "translation_radius": max(
                        1,
                        round(
                            2
                            * round(scale * round(self.spec["root_width"] / (16 / 9)))
                            / 1440
                        ),
                    ),
                    "differential": self.spec.get("differential"),
                    **(
                        {"raster_geometry": self.spec["render"]["raster_geometry"]}
                        if self.variant == "c6"
                        else {}
                    ),
                }
            )
        return self._templates[key]

    @staticmethod
    def _differential_region(first, second, size):
        """Project aligned XOR onto columns and expand by one on each side."""
        width, height = size
        xor = first ^ second
        columns = 0
        row_mask = (1 << width) - 1
        for _ in range(height):
            columns |= xor & row_mask
            xor >>= width
        columns = (columns | columns << 1 | columns >> 1) & row_mask
        region = int.from_bytes(columns.to_bytes(width // 8, "big") * height, "big")
        return region, columns.bit_count()

    def _rerank(self, actual, ranked, aligned, size):
        whole_score, whole_sid = ranked[0]
        whole_runner_score, whole_runner = ranked[1] if len(ranked) > 1 else (0.0, None)
        whole_margin = whole_score - whole_runner_score
        trace = {
            "trigger": 0.06,
            "fired": False,
            "fallback": None,
            "reason": "whole_margin_above_trigger"
            if len(ranked) > 1
            else "single_candidate",
            "whole_before": {
                "winner": whole_sid,
                "runner_up": whole_runner,
                "score": whole_score,
                "runner_score": whole_runner_score,
                "margin": whole_margin,
            },
            "whole_candidates": [
                {"student_ref": sid, "score": score, "alignment": aligned[sid][1]}
                for score, sid in ranked[:2]
            ],
            "differential": None,
            "column_count": 0,
            "region": None,
        }
        sid, runner, score, margin = whole_sid, whole_runner, whole_score, whole_margin
        if len(ranked) > 1 and whole_margin <= 0.06:
            trace["fired"] = True
            region, count = self._differential_region(
                aligned[sid][0], aligned[runner][0], size
            )
            trace["column_count"] = count
            trace["region"] = {
                "canvas_size": list(size),
                "columns": [
                    x for x in range(size[0]) if region & (1 << (size[0] - 1 - x))
                ],
                "pixel_count": count * size[1],
                "sha256": hashlib.sha256(
                    region.to_bytes(size[0] // 8 * size[1], "big")
                ).hexdigest(),
            }
            if not count:
                trace["fallback"] = trace["reason"] = "empty_differential_region"
            else:
                scores = []
                actual_region = actual & region
                for candidate in (sid, runner):
                    template_region = aligned[candidate][0] & region
                    value = (
                        2
                        * (actual_region & template_region).bit_count()
                        / max(
                            1, actual_region.bit_count() + template_region.bit_count()
                        )
                    )
                    scores.append((value, candidate))
                scores.sort(key=lambda pair: (-pair[0], pair[1]))
                trace["differential"] = {
                    "candidates": [
                        {"student_ref": ref, "score": value} for value, ref in scores
                    ],
                    "winner": scores[0][1],
                    "runner_up": scores[1][1],
                    "score": scores[0][0],
                    "runner_score": scores[1][0],
                    "margin": scores[0][0] - scores[1][0],
                }
                if scores[0][0] == scores[1][0]:
                    trace["fallback"] = trace["reason"] = "differential_tie"
                else:
                    (score, sid), (runner_score, runner) = scores
                    margin = score - runner_score
                    trace["reason"] = "rerank:differential"
        whole = {ref: value for value, ref in ranked}
        trace["whole_after"] = {
            "winner": sid,
            "runner_up": runner,
            "score": whole[sid],
            "runner_score": whole.get(runner, 0.0),
            "margin": whole[sid] - whole.get(runner, 0.0),
        }
        trace["final"] = {
            "winner": sid,
            "runner_up": runner,
            "score": score,
            "margin": margin,
            "measurement": "differential_dice"
            if trace["reason"] == "rerank:differential"
            else "whole_dice",
        }
        trace["whole_score_gate_passed"] = whole[sid] >= rt.value(
            "student.identity.name.score"
        )
        self.last_v2_evidence.update(trace)
        status = (
            "shadow_match"
            if (
                trace["whole_score_gate_passed"]
                and score >= rt.value("student.identity.name.score")
                and margin >= rt.value("student.identity.name.margin")
            )
            else "ambiguous"
        )
        return NameMatch(sid, score, margin, status, runner,
                         runner_exists=runner is not None,
                         runner_margin=margin if runner is not None else None)

    def _finish(self, result):
        if self._supersampled:
            self.last_v2_evidence["status"] = result.status
            self.last_v2_evidence["template_fingerprint"] = self.template_fingerprint
            if self.last_candidate_scope is not None:
                self.last_v2_evidence["candidate_scope"] = dict(self.last_candidate_scope)
        return result

    def match(self, frame, *, allowed_student_refs=None):
        allowed = (None if allowed_student_refs is None else
                   frozenset(student_meta.split_form_ref(ref)[0] for ref in allowed_student_refs))
        self.last_candidate_scope = None
        if self._supersampled:
            self.last_v2_evidence = {
                "variant": self.variant,
                "fired": False,
                "reason": "guard",
            }
        try:
            self._load()
            if allowed is not None:
                selected = sorted(set(self.names) & allowed)
                self.last_candidate_scope = {
                    "contract": "student-attribute-prefilter-v1",
                    "before_count": len(self.names), "after_count": len(selected),
                    "candidate_ids": selected, "margin_scope": "attribute_conditioned",
                    "full_catalog_gate_comparable": False,
                    "candidate_set_sha256": hashlib.sha256(json.dumps(selected).encode('utf-8')).hexdigest(),
                    "singleton_handling": "shadow_only_finite_margin" if len(selected)==1 else "not_singleton",
                }
                if not selected:
                    return self._finish(NameMatch(None, status="candidate_empty"))
            if self.font_path is None:
                return self._finish(NameMatch(None, status="font_unavailable"))
            box, scale = self.roi(frame.size)
            if self._supersampled:
                self.last_v2_evidence.update(
                    {"roi": list(box), "scale": scale, "source_size": list(frame.size)}
                )
            with frame.crop(box) as crop, self.white_mask(crop, frame.height) as mask:
                bbox = mask.getbbox()
                if bbox is None:
                    return self._finish(NameMatch(None, status="blank"))
                if (
                    bbox[0] == 0
                    or bbox[1] == 0
                    or bbox[2] == mask.width
                    or bbox[3] == mask.height
                ):
                    return self._finish(NameMatch(None, status="clipped"))
                # A padded common canvas avoids resizing and wraparound translation.
                size = (
                    max(1024, ((frame.width + 7) // 8) * 8),
                    max(128, round(100 * scale) + 16),
                )
                actual, ink = self._bits(mask, size)
            templates = self._render(size, scale)
            radius = max(1, round(2 * frame.height / 1440))
            ranked = []
            aligned = {}
            for sid, variants in templates.items():
                if allowed is not None and sid not in allowed:
                    continue
                score = 0.0
                winning = None
                for variant_index, (bits, count) in enumerate(variants):
                    for dy in range(-radius, radius + 1):
                        for dx in range(-radius, radius + 1):
                            shift = dy * size[0] + dx
                            moved = bits << shift if shift >= 0 else bits >> -shift
                            candidate_score = (
                                2 * (actual & moved).bit_count() / max(1, ink + count)
                            )
                            if self._supersampled and winning is None:
                                winning = (
                                    moved,
                                    {
                                        "variant_index": variant_index,
                                        "dx": dx,
                                        "dy": dy,
                                    },
                                )
                            if candidate_score > score:
                                score = candidate_score
                                if self._supersampled:
                                    winning = (
                                        moved,
                                        {
                                            "variant_index": variant_index,
                                            "dx": dx,
                                            "dy": dy,
                                        },
                                    )
                ranked.append((score, sid))
                if self._supersampled:
                    aligned[sid] = winning
            ranked.sort(key=lambda pair: (-pair[0], pair[1]))
            if not ranked:
                return self._finish(NameMatch(None, status="catalog_empty"))
            if self._supersampled:
                self.last_v2_evidence["translation_radius"] = radius
                return self._finish(self._rerank(actual, ranked, aligned, size))
            score, sid = ranked[0]
            margin = score - (ranked[1][0] if len(ranked) > 1 else 0.0)
            status = (
                "shadow_match"
                if score >= rt.value("student.identity.name.score")
                and margin >= rt.value("student.identity.name.margin")
                else "ambiguous"
            )
            return NameMatch(
                sid, score, margin, status, ranked[1][1] if len(ranked) > 1 else None,
                runner_exists=len(ranked) > 1,
                runner_margin=margin if len(ranked) > 1 else None,
            )
        except (OSError, ValueError, KeyError, TypeError) as error:
            if self._supersampled:
                self.last_v2_evidence["guard_error"] = {
                    "type": type(error).__name__,
                    "message": str(error),
                }
            return self._finish(NameMatch(None, status="unavailable"))

    def compare(self, frame, identity, *, allowed_student_refs=None, prefilter_evidence=None):
        result = (self.match(frame) if allowed_student_refs is None else
                  self.match(frame, allowed_student_refs=allowed_student_refs))
        base, _form = student_meta.split_form_ref(identity.student_ref)
        # Source/score/margin of the illustration identity are not overwritten.
        comparison = {
            "evidence_schema_version": 2,
            "authoritative": False,
            "illustration": identity.student_ref,
            "name": result.student_ref,
            "name_status": result.status,
            "margin": result.margin,
            "runner_up": result.runner_up,
            "runner_exists": getattr(result, "runner_exists", None),
            "runner_margin": getattr(result, "runner_margin", None),
            "agrees": result.student_ref == base,
            "font_sha256": self.font_sha,
            "asset_catalog_sha256": self.catalog_sha,
            "source_size": list(frame.size),
        }
        if allowed_student_refs is not None or prefilter_evidence is not None:
            comparison["candidate_scope"] = self.last_candidate_scope or {
                "margin_scope": "full_catalog", "full_catalog_gate_comparable": True,
                "before_count": len(self.names) if self.names is not None else None,
                "after_count": len(self.names) if self.names is not None else None,
                "candidate_ids": sorted(self.names) if self.names is not None else None,
                "candidate_set_sha256": hashlib.sha256(json.dumps(sorted(self.names)).encode('utf-8')).hexdigest() if self.names is not None else None,
                "singleton_handling": "shadow_only_finite_margin" if self.names is not None and len(self.names)==1 else "not_singleton",
            }
            comparison["candidate_scope"]["cohort"] = "attribute-prefilter-v1"
            comparison["candidate_scope"]["historical_gate_eligible"] = False
            comparison["attribute_prefilter"] = prefilter_evidence
        if self.variant == "c5":
            comparison["v2"] = self.last_v2_evidence
        elif self.variant == "c6":
            comparison["v3"] = self.last_v3_evidence
        return {
            "field": "student_id",
            "status": "ok",
            "source": "student_name_shadow",
            "confidence": result.score,
            "note": json.dumps(comparison, ensure_ascii=False, sort_keys=True),
        }
