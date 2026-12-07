"""Produce the basic-screen tier bank from the registered gray equipment cards."""
from hashlib import sha256
from io import BytesIO
import json
from PIL import Image
from core.recognition_assets import RecognitionAssetCatalog
from core.student_equipment_cards import PURPOSE, StudentEquipmentCards

FAMILIES=("Hat","Gloves","Shoes","Bag","Badge","Hairpin","Charm","Watch","Necklace")
ATLAS="templates/student_equipment/basic_tier_inner_rois.png"
METADATA="templates/student_equipment/basic_tier_inner_rois.json"
SOURCE="generated:student-equipment-basic-card-inner-v1"


def build_inner_atlas(root):
    registration=root/"student_equipment_manifest.json"
    if not registration.is_file() or not any(r.get("purpose")==PURPOSE
            for r in json.loads(registration.read_bytes()).get("assets",[])):
        return {}, {}
    catalog=RecognitionAssetCatalog(root,game_finder=lambda:None)
    assets=catalog.assets("student",PURPOSE)
    if not assets:
        return {}, {}
    inputs={}
    sheets=StudentEquipmentCards(catalog)
    records=[]
    try:
        for asset in assets:
            path=catalog.resolve(asset.path)
            raw=path.read_bytes()
            if len(raw)!=asset.bytes or sha256(raw).hexdigest()!=asset.sha256:
                raise ValueError("Generated equipment sheet changed")
            inputs[path]=raw
        with Image.new("RGB",(700,360)) as atlas:
            for y,family in enumerate(FAMILIES):
                sheet=sheets.sheet(family)
                if sheet is None:
                    raise ValueError(f"Missing or unregistered generated equipment sheet: {family}")
                for x in range(10):
                    with sheets.crop(sheet,x+1,basic=True) as card, card.resize((100,80),Image.Resampling.LANCZOS) as native:
                        with native.crop((15,16,85,56)) as inner:
                            atlas.paste(inner,(70*x,40*y))
                    records.append(dict(family=family,tier=f"T{x+1}",atlas_box=[70*x,40*y,70*(x+1),40*(y+1)]))
            output=BytesIO()
            atlas.save(output,format="PNG")
            png=output.getvalue()
    finally:
        sheets.close()
    metadata=dict(schema_version=1,source="generated student equipment basic cards at 1280x720 reference scale",
        roi_size=[70,40],template_count=len(records),families=FAMILIES,tiers=[f"T{n}" for n in range(1,11)],
        atlas_path=ATLAS,atlas_sha256=sha256(png).hexdigest(),records=records)
    return {ATLAS:png,METADATA:(json.dumps(metadata,ensure_ascii=False,indent=2)+"\n").encode()},inputs
