"""Export the generated student menu sheets and their per-tier catalog entries."""

from hashlib import sha256
from pathlib import Path

from core.recognition_assets import RecognitionAssetCatalog
from core.student_equipment_card_tier import ASSET as CARD_ASSET
from core.student_equipment_card_tier import DIGEST as CARD_HASH
from core.student_equipment_tier_sheet import ASSET as TIER_ASSET
from core.student_equipment_tier_sheet import EquipmentTierSheet


def build_menu_assets(root: Path, regions: dict) -> list[dict]:
    catalog = RecognitionAssetCatalog(root)
    # The release builder verifies the source pixels before publishing registration.
    sheet = EquipmentTierSheet.load(catalog, regions, require_registration=False)
    if sheet is None:
        raise ValueError(
            "Generated equipment tier sheet or menu regions failed verification"
        )
    card = catalog.resolve(CARD_ASSET).read_bytes()
    if sha256(card).hexdigest() != CARD_HASH:
        raise ValueError("Generated equipment card glyphs failed verification")

    rows = []
    for path, purpose in (
        (TIER_ASSET, "student-equipment-generated-tier-sheet"),
        (CARD_ASSET, "student-equipment-generated-card-glyphs"),
    ):
        data = catalog.resolve(path).read_bytes()
        rows.append(
            {
                "path": path,
                "scan_kind": "student",
                "purpose": purpose,
                "required": True,
                "bytes": len(data),
                "sha256": sha256(data).hexdigest(),
            }
        )

    # An off-size crop is sampled directly from these files by the existing matcher.
    # Keep T10 on its native pixel grid so it goes through only one resize.
    for key, (tile,) in sorted(sheet.banks[(2560, 1440)].items()):
        slot, tier = key.split(":")
        if tier == "T10":
            tile = sheet.camera_t10[int(slot)]
        path = f"templates/student_equipment/menu/equip{slot}/equip{slot}_{tier}.png"
        destination = catalog.resolve(path)
        destination.parent.mkdir(parents=True, exist_ok=True)
        tile.save(destination)
        data = destination.read_bytes()
        rows.append(
            {
                "path": path,
                "scan_kind": "student",
                "purpose": "student-equipment-menu-tier-template",
                "required": True,
                "bytes": len(data),
                "sha256": sha256(data).hexdigest(),
                "source_path": TIER_ASSET,
                "equipment_value": key,
            }
        )
    return rows
