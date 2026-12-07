"""Expected public student/form identities, independent of the scanner and character refs."""
import json
from pathlib import Path


def expected_student_forms():
    root = Path(__file__).resolve().parents[1] / "data/metadata/v1"
    historical = json.loads((root / "gift-exp-frozen-v2.json").read_bytes())
    expected = set(historical["affinities"])
    if len(expected) != 265:
        raise AssertionError("Historical roster changed")
    provenance = json.loads((root / "store-provenance.json").read_bytes())
    if "roster_extension" in provenance["gift_model"]:
        expected.update({
            "chiaki_swimsuit", "ibuki_swimsuit", "iroha_swimsuit",
            "makoto_swimsuit", "satsuki_swimsuit",
        })
    return expected | {"hoshino_battle#2", "shun_swimsuit#2"}


# ID and form bindings from the approved JP 1.75.0 CharacterExcel rows.
JP175_CHARACTER_IDS = {
    'kokoro': 10149, 'kotone': 10150, 'anna': 10151, 'tsumugi': 10152,
    'hifumi_racer': 10153, 'manami': 10154, 'kasumi_swimsuit': 20061, 'erina': 20062,
    'azusa_racer': 20063, 'urara': 20064, 'rana': 26017,
}
