// K0 아이템 배경 규칙(#11 · #30): v6 `_item_icon_background_path`에서 손으로 뽑은 parity 표
// (`test/fixtures/k0_item_background_parity.json`, v6 파일 · 줄 근거는 표의 `_v6_sources`)와 Dart 규칙이 같은지,
// 경계(끝 숫자 없음 · 4 이상 · 빈 id · 모르는 접두)와 파랑 배경 그림 경로를 본다.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/ui/kit/code_plate.dart';
import 'package:ba_planner_v7/ui/kit/game_assets.dart';
import 'package:ba_planner_v7/ui/kit/game_image.dart';
import 'package:ba_planner_v7/ui/kit/item_background_rule.dart';
import 'package:ba_planner_v7/ui/models/planning_resource_assets.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _Row = ({String id, String expected, String why});

List<_Row> _rows(Map<String, dynamic> table, String section) => [
  for (final row in (table[section] as List).cast<Map<String, dynamic>>())
    (
      id: row['id'] as String,
      expected: row['expected'] as String,
      why: row['why'] as String,
    ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final table =
      jsonDecode(
            File(
              'test/fixtures/k0_item_background_parity.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;

  group('parity 표', () {
    test('v6 근거가 적혀 있고 네 배경이 모두 나온다', () {
      final sources = (table['_v6_sources'] as List).cast<String>();
      expect(
        sources.where((line) => line.contains('viewer_shared.py:1041-1052')),
        isNotEmpty,
      );
      final expected = {for (final row in _rows(table, 'v6')) row.expected};
      expect(expected, {for (final value in ItemBackground.values) value.name});
    });

    for (final section in const ['v6', 'boundary', 'v7_extension']) {
      test('$section 절 전부 같다', () {
        final rows = _rows(table, section);
        expect(rows, isNotEmpty);
        for (final row in rows) {
          expect(
            itemBackgroundFor(row.id).name,
            row.expected,
            reason: '${row.id} (${row.why})',
          );
        }
      });
    }

    test('v7 확장 행은 v6 값과 다른 이유가 적혀 있다', () {
      for (final row
          in (table['v7_extension'] as List).cast<Map<String, dynamic>>()) {
        expect(row['v6'], isA<String>(), reason: '${row['id']}');
        expect((row['id'] as String).startsWith('Item_Icon_Material_'), isTrue);
      }
    });
  });

  group('경계', () {
    test('null · 빈 id는 기본', () {
      expect(itemBackgroundFor(null), ItemBackground.basic);
      expect(itemBackgroundFor(''), ItemBackground.basic);
    });

    test('끝 숫자 없음 · 4 이상 · 아주 큰 수는 기본', () {
      expect(
        itemBackgroundFor('Item_Icon_SkillBook_Gehenna'),
        ItemBackground.basic,
      );
      expect(itemBackgroundFor('Item_Icon_ExpItem_4'), ItemBackground.basic);
      expect(
        itemBackgroundFor('Equipment_Icon_Exp_99999999999999999999999'),
        ItemBackground.basic,
      );
    });

    test('모르는 접두는 끝 숫자가 있어도 기본', () {
      expect(itemBackgroundFor('Item_Icon_Unknown_3'), ItemBackground.basic);
      expect(
        itemBackgroundFor('Equipment_Icon_Hat_Tier3'),
        ItemBackground.basic,
      );
      expect(itemBackgroundFor('Student_1'), ItemBackground.basic);
    });

    test('아이콘 경로의 파일 이름으로도 같은 규칙을 쓴다', () {
      expect(
        itemBackgroundForIconAsset(
          planningResourceIconAsset(
            category: 'equipment',
            itemId: 'Equipment_Icon_WeaponExpGrowthA_1',
          ),
        ),
        ItemBackground.blue,
      );
      expect(
        itemBackgroundForIconAsset(
          planningResourceIconAsset(
            category: 'present',
            itemId: 'Item_Icon_Favor_SSR_2',
          ),
        ),
        ItemBackground.purple,
      );
      expect(
        itemBackgroundForIconAsset(GameAssets.creditIcon),
        ItemBackground.basic,
      );
      expect(itemBackgroundForIconAsset(null), ItemBackground.basic);
      expect(itemBackgroundForIconAsset('report_2'), ItemBackground.yellow);
    });
  });

  group('배경 그림', () {
    test('파랑은 학생 인연 배경과 같은 키를 쓴다(새 키 0)', () {
      expect(
        ItemBackground.blue.asset,
        'assets/student_bond_backgrounds/square_blue.png',
      );
    });

    // R-BUNDLE-15(사용자 결정 2026-11-24 20:40): 네 배경은 파일이 아니라 코드로 그린 판이다.
    test('네 배경은 코드로 그린 판이다(파일 없음)', () {
      for (final background in ItemBackground.values) {
        expect(
          File(background.asset).existsSync(),
          isFalse,
          reason: background.name,
        );
        expect(
          GameArtScope.fallback.resolve(background.asset),
          isA<CodePlateImage>(),
          reason: background.name,
        );
      }
    });
  });
}
