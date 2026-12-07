"""Low-level scanner ports shared without depending on matcher implementations (C6)."""

from __future__ import annotations

from collections.abc import Mapping
from threading import Event
from typing import Any, Protocol

from PIL import Image


class CapturePort(Protocol):
    def capture(self, target: Mapping[str, Any]) -> Image.Image: ...
    def scroll(self, target: Mapping[str, Any], delta: int) -> None: ...
    def wait_stable(
        self,
        target: Mapping[str, Any],
        cancel: Event,
        timeout: float = 2.0,
    ) -> Image.Image: ...


class ClickCapturePort(CapturePort, Protocol):
    def click(
        self, target: Mapping[str, Any], x_ratio: float, y_ratio: float
    ) -> None: ...
    def press_key(self, target: Mapping[str, Any], key: str) -> bool: ...
