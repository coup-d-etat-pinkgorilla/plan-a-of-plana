// R-69(CM 11-30 01:10): 애용품 아이콘은 회색 장비 판이 아니라 분홍 판 위에 그린다. 판 키는
// `assets/item_backgrounds/square_pink.png`(XB · MMC 만드는 목록과 같은 키) — 만든 그림이 없으면 코드로 그린 분홍 판이다.
// R-70: 홈 스캔 팝업의 학생 타일은 그림이 있는 학생에서만 무작위로 고른다(배포본에는 게임 그림이 없다).
import 'package:ba_planner_v7/services/ui_asset_generation.dart';
import 'package:ba_planner_v7/ui/home/home_scan_popup.dart';
import 'package:ba_planner_v7/ui/kit/code_plate.dart';
import 'package:ba_planner_v7/ui/kit/game_assets.dart';
import 'package:ba_planner_v7/ui/kit/game_image.dart';
import 'package:ba_planner_v7/ui/widgets/student_section_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 애용품 아이콘만 그림으로 준다(코드 판 그림을 빌려 쓴다 — 동기 디코드).
class _FavoriteIconArt extends GameArtSource {
  const _FavoriteIconArt();

  @override
  ImageProvider? resolve(String key) =>
      key == GameAssets.favoriteItemIcon('hoshino')
      ? const CodePlateImage(CodePlateTone.blue, key: 'favorite-icon')
      : GameArtScope.fallback.resolve(key);
}

void main() {
  test('R-69: 분홍 판 키는 코드 판 · 세대 manifest 판 키에 함께 있다', () {
    expect(
      GameAssets.itemBackgroundFavorite,
      'assets/item_backgrounds/square_pink.png',
    );
    expect(
      codePlateKeys[GameAssets.itemBackgroundFavorite],
      CodePlateTone.pink,
    );
    expect(uiAssetPlateKeys, contains(GameAssets.itemBackgroundFavorite));
    expect(uiAssetPlateKeys, codePlateKeys.keys.toSet());
    final plate = GameArtScope.fallback.resolve(
      GameAssets.itemBackgroundFavorite,
    );
    expect(plate, isA<CodePlateImage>());
    expect((plate! as CodePlateImage).tone, CodePlateTone.pink);
  });

  testWidgets('R-69: 학생 상세 애용품 아이콘 뒤 판은 분홍 판이다(장비 칸은 그대로 회색 판)', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: GameArtScope(
          source: const _FavoriteIconArt(),
          child: const Center(
            child: SizedBox(
              width: 520,
              height: 140,
              child: StudentEquipmentStatus(
                student: null,
                tiers: ['T3', 'T3', 'T3'],
                levels: [30, 30, 30],
                favoriteItem: 'T2',
                favoriteItemLocked: false,
                equipmentTypes: ['Hat', 'Hairpin', 'Watch'],
                favoriteItemAssetPath: 'assets/equipment_icons/favorite_hoshino.png',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final plate = tester.widget<GameImage>(
      find.byKey(const ValueKey('student-detail-favorite-plate')),
    );
    expect(plate.asset, GameAssets.itemBackgroundFavorite);
    expect(
      find.byKey(const ValueKey('student-detail-favorite-icon')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  test('R-70: 그림이 있는 보유 학생에서만 고르고, 없으면 그림이 있는 카탈로그 학생, 둘 다 없으면 빈 목록', () {
    bool drawable(String id) => id != 'aru' && id != 'mutsuki';
    final owned = ['aru', 'hoshino', 'mutsuki', 'shiroko', 'serika'];
    final picks = homeScanStudentPicks(
      owned: owned,
      catalog: const ['airi', 'akane'],
      drawable: drawable,
      count: 3,
      seed: 7,
    );
    expect(picks, hasLength(3));
    expect(picks.toSet(), {'hoshino', 'shiroko', 'serika'});
    // 같은 씨앗이면 같은 순서, 순서는 입력 순서와 무관하다.
    expect(
      homeScanStudentPicks(
        owned: owned.reversed,
        catalog: const ['airi', 'akane'],
        drawable: drawable,
        count: 3,
        seed: 7,
      ),
      picks,
    );
    // 그림이 있는 보유 학생이 없으면 카탈로그에서.
    expect(
      homeScanStudentPicks(
        owned: const ['aru', 'mutsuki'],
        catalog: const ['airi', 'aru'],
        drawable: drawable,
        count: 1,
        seed: 1,
      ),
      ['airi'],
    );
    // 그림이 하나도 없으면(준비 전 PC) 빈 판.
    expect(
      homeScanStudentPicks(
        owned: owned,
        catalog: const ['airi'],
        drawable: (_) => false,
        count: 3,
        seed: 1,
      ),
      isEmpty,
    );
  });
}
