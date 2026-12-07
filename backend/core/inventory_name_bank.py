"""Resolution-specific name masks compiled after the normal detail thumbnail step."""
from hashlib import sha256
import json

from core.scanner_session import ScannerError


PURPOSE = "inventory-detail-generated-name-masks"
ASSET_PATH = "templates/generated/inventory/detail_name_masks.json"
WINDOWS = {(1280, 720), (1920, 1080), (2560, 1440)}
BASE_NAME_COUNT = 286
NAME_COUNT = 295
# Each of these packs contains the bit masks compiled from its primary 720p PNGs.
BASE_MASK_PIN = "03b8052fc4de8580c0d17e24e180892a1d8e48f85dce3ede60e871d4bb301f9a"
MASK_PIN = "01839b63e2e006ee3b8d6a7289dc424a02f52cab666a2ae55bd962e06ae321d1"


class InventoryNameBank:
    def __init__(self, catalog, profiles):
        self.catalog = catalog
        self.names = catalog.assets("inventory", "inventory-detail-name")
        self.paths = {row.identity: row.path for row in self.names}
        self.fallback_checked = False
        self.primary_masks = None
        self.banks = {}
        rows = catalog.assets("inventory", PURPOSE)
        self.compiled_install = bool(rows)
        if self.compiled_install and (len(self.paths) != len(self.names)
                                      or len(self.names) not in (BASE_NAME_COUNT, NAME_COUNT)):
            raise ScannerError("asset_manifest_invalid", "inventory detail name roster is incomplete")
        if len(rows) != 1:
            return
        asset = rows[0]
        try:
            if not 0 < asset.bytes <= 4_000_000:
                return
            with catalog.resolve(asset.path).open("rb") as stream:
                raw = stream.read(asset.bytes + 1)
            if sha256(raw).hexdigest() != asset.sha256 or len(raw) != asset.bytes:
                return
            pack = json.loads(raw)
            if (pack["version"] != 1 or pack["profiles"] != profiles
                    or pack["primary"] != {r.identity: r.sha256 for r in self.names}):
                return
            banks = {}
            for width, height in WINDOWS:
                window = (width, height)
                rows = pack["banks"][f"{width}x{height}"]
                if rows.keys() != self.paths.keys():
                    return
                bank = {}
                for identity, (w, h, encoded) in rows.items():
                    if not (type(w) is int and type(h) is int and 0 < w <= 160 and 0 < h <= 64):
                        return
                    if len(encoded) != (w * h + 3) // 4:
                        return
                    bits = int(encoded, 16)
                    if bits <= 0 or bits.bit_length() > w*h or bits.bit_count() == w*h:
                        return
                    bank[identity] = ((w, h), bits)
                banks[window] = bank
            self.banks = banks
            if asset.sha256 in (BASE_MASK_PIN, MASK_PIN, "701420ea35c6c7db524728d384f3d09cc5f536985498c08903f5d3cae62e51c7"):
                self.primary_masks = banks[(1280, 720)]
        except (OSError, ValueError, TypeError, KeyError, AttributeError):
            return

    def for_frame(self, window):
        masks = self.banks.get(window)
        if masks is None and self.compiled_install and not self.fallback_checked:
            # The whole primary PNG bank must be intact before falling back to it.
            try:
                for row in self.names:
                    if not 0 < row.bytes <= 1_048_576:
                        raise ValueError("invalid name PNG size")
                    with self.catalog.resolve(row.path).open("rb") as stream:
                        raw = stream.read(row.bytes + 1)
                    if len(raw) != row.bytes or sha256(raw).hexdigest() != row.sha256:
                        raise ValueError("name PNG integrity")
            except (OSError, ValueError) as exc:
                raise ScannerError("asset_manifest_invalid", "inventory detail name fallback is incomplete") from exc
            self.fallback_checked = True
        # The unsupported-size PNG comparison resizes the screen crop to the primary
        # template. Its target dimensions and binary template are exactly the 720p row.
        return masks if masks is not None else self.primary_masks
