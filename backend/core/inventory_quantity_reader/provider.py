"""Lazy, session-local review reader for the evaluated 1280x720 geometry."""
from pathlib import Path
from hashlib import sha256
from contextlib import contextmanager, nullcontext
from core.recognition_synth import SynthUnavailable


class QuantityReaderProvider:
    def __init__(self, font_loader, *, session_factory=None):
        self.font_loader = font_loader
        self.session_factory = session_factory or nullcontext
        self.reader = None
        self.font_path = None
        self.font_stamp = None

    @contextmanager
    def scan_session(self):
        self.close()
        try:
            with self.session_factory():
                yield
        finally:
            self.close()

    def __call__(self, crop, source_size, right=None):
        if tuple(source_size) != (1280, 720) or not (110 <= crop.width <= 120 and 90 <= crop.height <= 100):
            return None  # Other geometries retain the existing detail path.
        try:
            font = self.font_loader()
        except SynthUnavailable:
            return None
        if font is None or not Path(font).is_file():
            return None
        content_sha = sha256(Path(font).read_bytes()).hexdigest()
        stamp = (Path(font).stat().st_size, Path(font).stat().st_mtime_ns, content_sha)
        if self.reader is None or Path(font) != self.font_path or stamp != self.font_stamp:
            self.close()
            from .rtl_templates import FONT_SHA256, ensure_bank
            if content_sha == FONT_SHA256:
                try:
                    ensure_bank(font)
                except (ValueError, OSError):
                    return None
                from .rtl_reader import RtlQuantityReader
                self.reader = RtlQuantityReader()
            else:
                from .prep_reader import PrepReader
                self.reader = PrepReader(font)
            self.font_path = Path(font)
            self.font_stamp = stamp
        if right is None or not getattr(self.reader, 'takes_right', False):
            return self.reader.read(crop)
        return self.reader.read(crop, right=right)  # R-82: the column-fitted end of the quantity strip

    def close(self):
        if self.reader is not None:
            close = getattr(self.reader, 'close', None)
            if close is not None:
                close()
            else:
                for refs in self.reader.probe.references.values():
                    for image in refs:
                        image.close()
            self.reader = None
        self.font_path = None
        self.font_stamp = None
