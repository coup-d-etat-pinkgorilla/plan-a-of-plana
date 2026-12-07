import 'dart:io';

import 'package:ba_planner_v7/ui/kit/game_image.dart';
import 'package:ba_planner_v7/ui/models/planning_resource_assets.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // R-13 2단계: 게임 그림은 번들에 없고 사용자 PC 세대에서 읽는다. 키는 게임 그림 키여야 하고 번들 목록에는 없어야 한다.
  // 개발용 사본(BA_PLANNER_DEV_ART_DIR)이 있으면 그 파일이 디코드되는지도 본다.
  test(
    'canonical resource IDs resolve to game art keys (generation, not bundle)',
    () async {
      final samples = [
        ('tech_notes', 'Item_Icon_SkillBook_Abydos_0'),
        ('tactical_bd', 'Item_Icon_Material_ExSkill_Trinity_3'),
        ('equipment', 'Equipment_Icon_Shoes_Tier10'),
        ('student_eleph', 'Item_Icon_SecretStone_ayane'),
        ('oopart', 'Item_Icon_Material_Nebra_0'),
        ('present', 'Item_Icon_Favor_0'),
        ('activity_report', 'Item_Icon_ExpItem_0'),
        ('activity_report', 'Item_Icon_ExpItem_1'),
        ('activity_report', 'Item_Icon_ExpItem_2'),
        ('activity_report', 'Item_Icon_ExpItem_3'),
        ('workbook', 'Item_Icon_WorkBook_PotentialMaxHP'),
        ('workbook', 'Item_Icon_WorkBook_PotentialAttack'),
        ('workbook', 'Item_Icon_WorkBook_PotentialHealPower'),
      ];
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      for (final sample in samples) {
        final path = planningResourceIconAsset(
          category: sample.$1,
          itemId: sample.$2,
        )!;
        expect(gameArtKindOf(path), GameArtKind.gameArt, reason: sample.$2);
        expect(manifest.listAssets(), isNot(contains(path)), reason: sample.$2);
        final dev = Platform.environment['BA_PLANNER_DEV_ART_DIR'];
        if (dev == null || !File('$dev/$path').existsSync()) continue;
        final image = await decodeImageFromList(
          File('$dev/$path').readAsBytesSync(),
        );
        expect(image.width, greaterThan(16));
        expect(image.height, greaterThan(16));
        image.dispose();
      }
      expect(
        planningResourceIconAsset(category: 'unknown', itemId: 'missing'),
        isNull,
      );
    },
  );
}
