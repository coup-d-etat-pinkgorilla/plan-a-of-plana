"""Matcher primitives shared by student, inventory and tactical adapters (C6)."""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path
from threading import RLock
from typing import Any

from PIL import Image, ImageStat

from core import recognition_thresholds as rt
from core.recognition_assets import RecognitionAssetCatalog
from core.recognition_image_ops import image_similarity
from core.scanner_session import ScannerError


def ratio_crop(image: Image.Image, region: dict[str, Any]) -> Image.Image:
    try:
        box = (
            round(image.width * float(region["x1"])),
            round(image.height * float(region["y1"])),
            round(image.width * float(region["x2"])),
            round(image.height * float(region["y2"])),
        )
    except (KeyError, TypeError, ValueError) as exc:
        raise ScannerError("region_missing", "invalid ratio region") from exc
    if box[0] >= box[2] or box[1] >= box[3]:
        raise ScannerError("region_missing", "ratio region is empty")
    return image.crop(box)


def image_has_visible_content(image: Image.Image) -> bool:
    """Reject capture padding before a large template catalog can guess an identity."""
    luminance = image.convert("L")
    histogram = luminance.histogram()
    visible = sum(histogram[13:])
    if visible / max(1, luminance.width * luminance.height) < rt.value(
        "inventory.visible_content.ratio"
    ):
        return False
    width, height = luminance.size
    with luminance.crop(
        (int(width * 0.18), int(height * 0.18), int(width * 0.82), int(height * 0.82))
    ) as inner:
        return ImageStat.Stat(inner).stddev[0] > rt.value("inventory.empty_tile.stddev")


@dataclass(frozen=True, slots=True)
class Match:
    identity: str
    score: float
    margin: float
    source: str = "bundled"
    # Additive diagnostics; legacy positional construction/equality are retained.
    runner_exists: bool | None = field(default=None, compare=False)
    runner_margin: float | None = field(default=None, compare=False)
    runner_identity: str | None = field(default=None, compare=False)
    runner_score: float | None = field(default=None, compare=False)


class NoProfileTemplates(ScannerError):
    """The matcher has assets, but none can rank the requested profile."""

    def __init__(self):
        super().__init__("template_missing", "no templates match the requested inventory profile")


class TemplateMatcher:
    _MATCH_SIZE = (96, 96)

    def __init__(
        self, catalog: RecognitionAssetCatalog, scan_kind: str, purpose: str, *, lazy: bool = False
    ) -> None:
        self.catalog = catalog
        self._lock = RLock()
        self._assets = [asset for asset in catalog.assets(scan_kind, purpose)
                        if asset.identity is not None]
        if not self._assets:
            raise ScannerError("template_missing", f"no {scan_kind} templates")
        self._decoded: dict[int, tuple[str, Image.Image]] = {}
        self._templates: list[tuple[str, Image.Image]] | None = None
        self.user_templates: dict[str, tuple[str, Image.Image]] = {}
        if not lazy:
            self._templates = self._selected_templates(None)

    def _selected_templates(self, allowed: set[str] | None) -> list[tuple[str, Image.Image]]:
        # Keep catalog order and duplicate observations: both affect runner margins.
        if self._templates is not None:
            return self._templates if allowed is None else [
                item for item in self._templates if item[0] in allowed]
        result = []
        for index, asset in enumerate(self._assets):
            if allowed is not None and asset.identity not in allowed:
                continue
            if index not in self._decoded:
                self._decoded[index] = (asset.identity, self._load_template(self.catalog.resolve(asset.path)))
            result.append(self._decoded[index])
        return result

    @property
    def templates(self) -> list[tuple[str, Image.Image]]:
        # Explicit whole-bank consumers retain the original mutable-list interface.
        with self._lock:
            if self._templates is None:
                self._templates = self._selected_templates(None)
            return self._templates

    @templates.setter
    def templates(self, value: list[tuple[str, Image.Image]]) -> None:
        with self._lock:
            self._templates = value

    def replace_user_templates(
        self, samples: list[tuple[str, str, Image.Image]]
    ) -> None:
        with self._lock:
            for _identity, image in self.user_templates.values():
                image.close()
            self.user_templates = {
                sample_id: (
                    identity,
                    image.convert("RGB").resize(
                        self._MATCH_SIZE, Image.Resampling.BILINEAR
                    ),
                )
                for sample_id, identity, image in samples
            }

    def add_user_template(
        self, sample_id: str, identity: str, image: Image.Image
    ) -> None:
        with self._lock:
            if sample_id in self.user_templates:
                return
            self.user_templates[sample_id] = (
                identity,
                image.convert("RGB").resize(
                    self._MATCH_SIZE, Image.Resampling.BILINEAR
                ),
            )

    @classmethod
    def _load_template(cls, path: Path) -> Image.Image:
        with Image.open(path) as image:
            return image.convert("RGB").resize(
                cls._MATCH_SIZE, Image.Resampling.BILINEAR
            )

    @staticmethod
    def _center(image: Image.Image, trim: float) -> Image.Image:
        if trim <= 0:
            return image
        return image.crop(
            (
                round(image.width * trim),
                round(image.height * trim),
                round(image.width * (1 - trim)),
                round(image.height * (1 - trim)),
            )
        )

    def match(
        self,
        image: Image.Image,
        *,
        center_trim: float = 0.0,
        prefer_user: bool = False,
        threshold: float = 0.0,
        margin: float = 0.0,
        allowed_identities: set[str] | None = None,
    ) -> Match:
        with self._lock:
            if prefer_user and self.user_templates:
                preferred = self._match_preferred(
                    image, center_trim, allowed_identities
                )
                if (
                    preferred.source == "user_confirmed"
                    and preferred.score >= threshold
                    and preferred.margin >= margin
                ):
                    return preferred
            templates = self._selected_templates(allowed_identities)
            if not templates:
                raise NoProfileTemplates()
            return self._match_templates(image, templates, center_trim, "bundled")

    def _match_preferred(
        self,
        image: Image.Image,
        center_trim: float,
        allowed_identities: set[str] | None = None,
    ) -> Match:
        best_by_identity: dict[str, tuple[float, str]] = {}
        variants = [
            *((identity, template, "bundled") for identity, template in self._selected_templates(allowed_identities)),
            *(
                (identity, template, "user_confirmed")
                for identity, template in self.user_templates.values()
            ),
        ]
        if allowed_identities is not None:
            variants = [item for item in variants if item[0] in allowed_identities]
        if not variants:
            raise NoProfileTemplates()
        for identity, template, source in variants:
            score = image_similarity(
                self._center(image, center_trim),
                self._center(template, center_trim),
            )
            previous = best_by_identity.get(identity)
            if (
                previous is None
                or score > previous[0]
                or (score == previous[0] and source == "user_confirmed")
            ):
                best_by_identity[identity] = (score, source)
        ranked = sorted(
            best_by_identity.items(), key=lambda item: item[1][0], reverse=True
        )
        identity, (score, source) = ranked[0]
        second = ranked[1][1][0] if len(ranked) > 1 else 0.0
        return Match(identity, score, score - second, source,
                     runner_exists=len(ranked) > 1,
                     runner_margin=score - second if len(ranked) > 1 else None,
                     runner_identity=ranked[1][0] if len(ranked)>1 else None,
                     runner_score=second if len(ranked)>1 else None)

    def _match_templates(
        self,
        image: Image.Image,
        templates: list[tuple[str, Image.Image]],
        center_trim: float,
        source: str,
    ) -> Match:
        ranked = self._rank_templates(image, templates, center_trim)
        best_id, best_score = ranked[0]
        second = ranked[1][1] if len(ranked) > 1 else 0.0
        return Match(best_id, best_score, best_score - second, source,
                     runner_exists=len(ranked) > 1,
                     runner_margin=best_score - second if len(ranked) > 1 else None,
                     runner_identity=ranked[1][0] if len(ranked)>1 else None,
                     runner_score=second if len(ranked)>1 else None)

    def _rank_templates(self, image, templates, center_trim):
        best_by_identity: dict[str, float] = {}
        for identity, template in templates:
            score = image_similarity(
                self._center(image, center_trim),
                self._center(template, center_trim),
            )
            best_by_identity[identity] = max(score, best_by_identity.get(identity, 0.0))
        return sorted(
            best_by_identity.items(), key=lambda item: item[1], reverse=True
        )

    @property
    def identities(self) -> frozenset[str]:
        with self._lock:
            if self._templates is None:
                return frozenset(asset.identity for asset in self._assets)
            return frozenset(identity for identity, _template in self._templates)

    def rank(self, image: Image.Image) -> list[tuple[str, float]]:
        """Full bundled portrait ranking; no candidate hint may remove a competitor."""
        with self._lock:
            return self._rank_templates(image, self.templates, 0.0)
