// A1D: XB 알파-1 BD · 노트 한글 표시명 88(`backend/tests/fixtures/inventory_names_kr_v1.json`의 `before.display_name` →
// `display_name_kr`)을 프론트 Mock이 그대로 쓰는지 추적 fixture를 읽어 대조한다(손으로 옮긴 표가 아니라 fixture가 기준).
// - 기본 Mock · design-review 인벤토리 카탈로그: 이름은 fixture 한글, key · category · profile · school · family · tier는
//   fixture `before` 그대로. design-review catalog_revision은 백엔드 새 revision.
// - 학생 계산 Mock: 공유 fixture 거울(고정 예시)과 MC1 규칙표(학교 11 × 노트 · BD 4티어 = 88 전부).
// - 튜토리얼 Mock: 노트 · BD 60칸 + 지난 인벤토리 10칸.
// 어느 Mock에도 영문 이름(`before.display_name`)이 남지 않는다. 시험만 JSON을 읽는다(앱은 읽지 않는다).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/design_review/inventory_fe6a_data.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_design_review_scenario.dart';
import 'package:ba_planner_v7/services/mock_student_calculation_fixture.dart';
import 'package:ba_planner_v7/services/mock_tutorial_practice.dart';
import 'package:flutter_test/flutter_test.dart';

const _namesKrPath = '../backend/tests/fixtures/inventory_names_kr_v1.json';

/// fixture 한 행: `before`(백엔드 카탈로그 행, 영문 이름)와 한글 이름.
typedef _NameRow = ({Map<String, dynamic> before, String kr});

/// resource key → fixture 행(88).
Map<String, _NameRow> _namesKr() {
  final wire =
      jsonDecode(File(_namesKrPath).readAsStringSync()) as Map<String, dynamic>;
  return {
    for (final row in wire['rows'] as List)
      ((row as Map)['before'] as Map)['resource_key'] as String: (
        before: Map<String, dynamic>.from(row['before'] as Map),
        kr: row['display_name_kr'] as String,
      ),
  };
}

/// 카탈로그 항목 중 88 key인 것: 이름은 한글, 나머지 메타는 fixture `before` 그대로. 고른 key 목록을 돌려준다.
List<String> _expectCatalogKr(
  List<InventoryCatalogEntry> items,
  Map<String, _NameRow> names,
) {
  final keys = <String>[];
  for (final item in items) {
    final key = item.resourceKey;
    final row = names[key];
    if (row == null) continue;
    keys.add(key);
    expect(item.displayName, row.kr, reason: key);
    expect(item.itemId, row.before['item_id'], reason: key);
    expect(item.category, row.before['category'], reason: key);
    expect(item.profileId, row.before['profile_id'], reason: key);
    expect(item.school, row.before['school'], reason: key);
    expect(item.family, row.before['family'], reason: key);
    expect(item.tier, row.before['tier'], reason: key);
  }
  return keys;
}

void main() {
  final names = _namesKr();
  final english = {for (final row in names.values) row.before['display_name']};

  test('fixture: 88 rows, 11 schools × (notes · BD) × 4 tiers, unique KR', () {
    expect(names, hasLength(88));
    expect({for (final row in names.values) row.kr}, hasLength(88));
    expect({
      for (final row in names.values) row.before['school'],
    }, hasLength(11));
    expect(
      {for (final row in names.values) row.before['family']},
      {'tech_notes', 'tactical_bd'},
    );
    expect({for (final row in names.values) row.before['tier']}, {1, 2, 3, 4});
  });

  test(
    'design-review inventory catalog: KR names · new catalog revision',
    () async {
      expect(
        inventoryFixtureRevision,
        '1ea60c211fc41b130886bff7b6e6575f1e766a93bd9dfdde3e1e9756b98ca373',
      );
      final service = MockDesignReviewScenario();
      addTearDown(service.dispose);
      final catalog = await service.listInventoryItems();
      expect(catalog.catalogRevision, inventoryFixtureRevision);
      expect(_expectCatalogKr(catalog.items, names), [
        'Item_Icon_SkillBook_Gehenna_3',
        'Item_Icon_SkillBook_Abydos_0',
        'Item_Icon_Material_ExSkill_Gehenna_3',
      ]);
      expect(_expectCatalogKr(inventoryFixtureCatalog, names), hasLength(3));
      for (final item in catalog.items) {
        expect(
          english,
          isNot(contains(item.displayName)),
          reason: item.resourceKey,
        );
      }
    },
  );

  test(
    'default Mock inventory catalog: KR names (revision unchanged)',
    () async {
      final service = MockAppService(fullStudentCatalog: true);
      addTearDown(service.dispose);
      final catalog = await service.listInventoryItems();
      expect(catalog.catalogRevision, '0' * 64);
      expect(_expectCatalogKr(catalog.items, names), [
        'Item_Icon_SkillBook_Gehenna_0',
      ]);
      for (final item in catalog.items) {
        expect(
          english,
          isNot(contains(item.displayName)),
          reason: item.resourceKey,
        );
      }
    },
  );

  test('student calculation Mock: canned mirror rows are KR', () {
    final rows = [
      for (final row in mockStudentCalculationWire['resources'] as List)
        Map<String, dynamic>.from(row as Map),
    ];
    final kr = [
      for (final row in rows)
        if (names[row['resource_key']] case final name?)
          [row['resource_key'], row['display_name'], name.kr],
    ];
    expect(kr, hasLength(3));
    for (final [key, shown, expected] in kr) {
      expect(shown, expected, reason: key as String);
    }
    for (final row in rows) {
      expect(english, isNot(contains(row['display_name'])));
    }
  });

  test(
    'student calculation Mock rule table: all 88 note · BD names are KR',
    () {
      final seen = <String>{};
      for (final school in {
        for (final row in names.values) row.before['school'] as String,
      }) {
        // EX 1 → 5(BD 4티어), 스킬 1 → 10(노트 4티어).
        final wire = mockGoalAwareStudentCalculationWire(
          currentStudent: const {
            'student_id': 'a1d',
            'ex_skill': 1,
            'skill1': 1,
            'skill2': 1,
            'skill3': 1,
          },
          targets: const {
            'ex_skill': 5,
            'skill1': 10,
            'skill2': 10,
            'skill3': 10,
          },
          displayName: 'A1D',
          school: school,
        );
        for (final row in wire['resources'] as List) {
          final key = (row as Map)['resource_key'] as String;
          if (key == 'credits') continue;
          expect(names[key], isNotNull, reason: key);
          expect(row['display_name'], names[key]!.kr, reason: key);
          expect(row['category'], names[key]!.before['category'], reason: key);
          seen.add(key);
        }
      }
      expect(seen, names.keys.toSet());
    },
  );

  test('tutorial Mock: 60 note · BD slots and 10 previous slots are KR', () {
    final catalog = tutorialPracticeCatalogEntries();
    expect(catalog, hasLength(60));
    expect(_expectCatalogKr(catalog, names), hasLength(60));
    for (final item in [
      ...tutorialPracticeTechNotes,
      ...tutorialPracticeTacticalBd,
    ]) {
      expect(item.name, names[item.key]!.kr, reason: item.key);
    }
    final previous = tutorialPracticePreviousInventory();
    expect(previous, hasLength(10));
    for (final row in previous) {
      expect(row['name'], names[row['key']]!.kr, reason: row['key'] as String);
    }
  });
}
