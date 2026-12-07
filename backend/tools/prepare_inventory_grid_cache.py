"""Pre-render profile cards from a prepared asset directory into a new scanner-compatible cache."""
from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryDirectory

from core.inventory_catalog import CATALOG, SCAN_PROFILES
from core.recognition_asset_extract import AssetCache, pixel_sha
from core.recognition_synth import ITEM_CARD_EQUIPMENT, SYNTH_GRID_ENABLED_WINDOWS, card_background_key, profile_sources, profile_universe
from core.recognition_synth_cache import SynthCache
from PIL import Image


def verify_image(assets, section, key):
    entry = assets.manifest[section][key]
    path = (assets.root / entry["path"]).resolve()
    if not path.is_relative_to(assets.root) or sha256(path.read_bytes()).hexdigest() != entry["sha256"]:
        raise ValueError(f"source file mismatch for {key}")
    with Image.open(path) as image:
        if pixel_sha(image) != entry["pixel_sha256"]:
            raise ValueError(f"source pixels mismatch for {key}")


def prepare(source, destination):
    source = Path(source).resolve()
    destination = Path(destination).resolve()
    if destination.exists() or destination.is_relative_to(source):
        raise ValueError("output must be a new directory outside the source")
    assets = AssetCache(source, json.loads((source/"manifest.json").read_bytes()))
    rarity_bytes = assets.rarity_path.read_bytes()
    rarity_hash = assets.manifest.get("rarity_sha256")
    if rarity_hash and sha256(rarity_bytes).hexdigest() != rarity_hash:
        raise ValueError("source rarity table changed")
    rarity = json.loads(rarity_bytes)
    verified = set()
    counts = {}
    # All card sprites are opened by synthesize, including colours unused by an individual profile.
    for name in ("N","R","SR","SSR"):
        verify_image(assets, "sprites", "Card_Item_Bg_"+name)
    with TemporaryDirectory(dir=destination.parent) as temp:
        output = Path(temp)/"cache"
        cache = SynthCache(output)
        for profile in SCAN_PROFILES:
            table, bindings = profile_sources(profile, rarity)
            allowed = {row.item_id for row in CATALOG if row.profile_id==profile}
            universe = profile_universe(profile, rarity)
            requested = universe if profile in SYNTH_GRID_ENABLED_WINDOWS else [i for i in universe if i in allowed]
            wanted = set()
            for identity in requested:
                row = table[identity]
                key = bindings.get(identity,identity)
                if (profile=="equipment" and row.get("category") not in ITEM_CARD_EQUIPMENT
                        and identity+"_Piece" in assets.manifest["icons"]):
                    key = identity+"_Piece"
                if key not in assets.manifest["icons"] or card_background_key(row) not in assets.manifest["sprites"]:
                    continue  # Same unavailable identity as normal first-scan synthesis.
                if key not in verified:
                    verify_image(assets, "icons", key)
                    verified.add(key)
                wanted.add(identity)
            templates = cache.templates(assets,rarity,profile=profile,identities=wanted,glyph_sizes=())
            try:
                detail_ids={key for key in wanted if bindings.get(key,key)==key}
                if set(templates.tiles)!=wanted or set(templates.details)!=detail_ids:
                    raise ValueError(f"incomplete pre-render for {profile}")
                counts[profile] = {"ready":len(wanted),"unavailable":len(requested)-len(wanted),
                                   "unmapped_catalog":len(allowed-set(table)),"details":len(detail_ids)}
            finally:
                templates.close()
        if not any(row["ready"] for row in counts.values()):
            raise ValueError("no supported inventory cards")
        if destination.exists():
            raise FileExistsError(destination)
        output.rename(destination)
    return counts


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("prepared_assets", type=Path)
    parser.add_argument("new_directory", type=Path)
    args = parser.parse_args()
    print(json.dumps(prepare(args.prepared_assets,args.new_directory),sort_keys=True))


if __name__=="__main__":
    main()
