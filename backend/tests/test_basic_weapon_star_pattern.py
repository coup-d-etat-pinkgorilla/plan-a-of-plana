from pathlib import Path
from types import SimpleNamespace
import unittest

from PIL import Image

from core.basic_weapon_star_pattern import BasicWeaponStarPattern
from core.recognition_assets import RecognitionAssetCatalog
from core.student_scan_recognizer import Observation
from core.student_weapon_unlock_adapter import _WeaponUnlockStudentMatcher


class WeaponStarRecovery(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        root = Path(__file__).resolve().parents[1]
        cls.pattern = BasicWeaponStarPattern.load(RecognitionAssetCatalog(root/"assets/recognition/v1"))
        cls.fixture = root/"tests/fixtures/student_weapon_basic_regression"

    def test_only_four_stars_are_recovered(self):
        for name, expected in (("star_1_weapon_marking",False),("star_3_weapon_cyan",False),
                               ("star_4_tag_line",True),("star_4_old_width_misread",True)):
            with self.subTest(name=name), Image.open(self.fixture/(name+".png")) as crop:
                with crop.resize((103,27), Image.Resampling.BILINEAR) as small:
                    self.assertEqual(self.pattern.four_star_score(small) is not None,expected)

    def test_two_frames_must_agree_and_describe_a_stably_equipped_weapon(self):
        def obs(value):
            return Observation(value, 1, "ok" if value is not None else "uncertain", "fixture", "")
        adapter = object.__new__(_WeaponUnlockStudentMatcher)
        adapter.weapon_recognizer = SimpleNamespace(basic_star_pattern=self.pattern)
        with (Image.open(self.fixture/"star_4_tag_line.png") as four,
              Image.open(self.fixture/"star_3_weapon_cyan.png") as three):
            for second,level,state,rank,size,want in (
                (four,50,"weapon_equipped",None,(1280,720),4),
                (three,50,"weapon_equipped",None,(1280,720),None),
                (four,49,"weapon_equipped",None,(1280,720),None),
                (four,50,"weapon_unlocked_not_equipped",None,(1280,720),None),
                (four,50,"weapon_equipped",2,(1280,720),2),
                (four,50,"weapon_equipped",None,(1920,1080),None),
            ):
                with self.subTest(level=level,state=state,rank=rank,size=size,expected=want):
                    fields = {"weapon_level":obs(50),"weapon_star":obs(None)}
                    later = {"weapon_level":obs(level),"weapon_star":obs(rank)}
                    a = SimpleNamespace(source_size=(1280,720),images={"basic_weapon_star_region": four})
                    b = SimpleNamespace(source_size=size,images={"basic_weapon_star_region": second})
                    adapter._recover_four_stars(a,fields,obs("weapon_equipped"),b,later,obs(state))
                    self.assertEqual(later["weapon_star"].value,want)
                    self.assertIsNone(fields["weapon_star"].value)
