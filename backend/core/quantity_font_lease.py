"""One scan's verified font; unrelated images are never read through this lease."""
from hashlib import sha256
from core.asset_preparation_cache import digest, entry_path
from core.recognition_synth import SynthUnavailable


class QuantityFontLease:
    def __init__(self, assets_loader):
        self.load = assets_loader
        self.clear()

    def clear(self):
        self.root = self.font = self.font_sha = self.manifest_sha = None

    def _current(self):
        return (self.font is not None and not self.root.is_symlink()
                and not self.font.is_symlink()
                and self.font.resolve().is_relative_to(self.root.resolve())
                and digest(self.root/'manifest.json') == self.manifest_sha
                and digest(self.font) == self.font_sha)

    def __call__(self):
        try:
            if self._current():
                return self.font
        except (OSError, ValueError):
            pass
        self.clear()
        try:
            assets = self.load()  # Full existing validation, including a changed manifest/font.
            if assets is None:
                return None
            raw = (assets.root/'manifest.json').read_bytes()
            import json
            if json.loads(raw) != assets.manifest:
                raise ValueError('prepared manifest changed during validation')
            entry = assets.manifest['fonts']['GyeonggiTitle-Bold']
            font = entry_path(assets.root, entry['path'])
            if digest(font) != entry['sha256']:
                raise ValueError('prepared font changed during validation')
            self.root, self.font = assets.root, font
            self.font_sha, self.manifest_sha = entry['sha256'], sha256(raw).hexdigest()
            return font
        except (OSError, ValueError, KeyError, TypeError) as exc:
            self.clear()
            raise SynthUnavailable('prepared quantity font unavailable') from exc
