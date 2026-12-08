// NM2: 기능 검수 Mock 카탈로그의 오파츠 80 · WB 3 표시명 = 백엔드 `material-names-ko.json`(S5 · P5, XB `85b4b032f`).
//
// - 이름: 카탈로그 오파츠 · 교본 행이 원천 JSON `names`와 key · 순서 · 글자까지 같다(런타임은 Dart 상수, 시험만 원천을 읽는다).
// - 불변: 83행의 resource_key · item_id · 순서 · 분류 · family · tier, 다른 행 전부(이름 포함), 인벤토리 수량,
//   부족 계산 · 계획 문서 계산 수치는 NM2 전 값의 지문과 같다(83행 이름만 가린다).
// - WB 3: workbook 분류 · 정확 item_id로 부족 · 문서 계산 행에 나온다.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/feature_review/feature_review_catalog.dart';
import 'package:ba_planner_v7/services/feature_review/feature_review_inventory.dart';
import 'package:ba_planner_v7/services/mock_feature_review_scenario.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _sourcePath = '../backend/data/inventory/v1/material-names-ko.json';

const _workbookKeys = [
  'Item_Icon_WorkBook_PotentialMaxHP',
  'Item_Icon_WorkBook_PotentialAttack',
  'Item_Icon_WorkBook_PotentialHealPower',
];

/// 원천 JSON의 `names`(파일 순서 그대로).
Map<String, String> _sourceNames() {
  final wire =
      jsonDecode(File(_sourcePath).readAsStringSync()) as Map<String, dynamic>;
  return (wire['names'] as Map<String, dynamic>).cast<String, String>();
}

/// FNV-1a 64(UTF-8) — NM2 전 값과 대조하는 지문.
String _fingerprint(Object? value) {
  var hash = 0xcbf29ce484222325;
  for (final byte in utf8.encode(jsonEncode(value))) {
    hash = (hash ^ byte) * 0x100000001b3;
  }
  String hex(int part) => part.toRadixString(16).padLeft(8, '0');
  return hex(hash >>> 32) + hex(hash & 0xffffffff);
}

/// [value] 안에서 resource_key가 [masked]인 행의 display_name을 가린다.
Object? _maskNames(Object? value, Set<String> masked) => switch (value) {
  Map() => {
    for (final MapEntry(:key, value: inner) in value.entries)
      key: key == 'display_name' && masked.contains(value['resource_key'])
          ? '*'
          : _maskNames(inner, masked),
  },
  List() => [for (final inner in value) _maskNames(inner, masked)],
  _ => value,
};

List<Map<String, dynamic>> _current(RepositoryState state) => [
  for (final student in state.students)
    {'student_id': student.studentId, ...student.values},
];

Map<String, dynamic> _goals(RepositoryState state) => {
  'version': 1,
  'goals': [
    for (final goal in state.goals)
      {'student_id': goal.studentId, ...goal.values},
  ],
};

Map<String, dynamic> _row(InventoryCatalogEntry item, Set<String> masked) => {
  'resource_key': item.resourceKey,
  'item_id': item.itemId,
  'display_name': masked.contains(item.resourceKey) ? '*' : item.displayName,
  'category': item.category,
  'profile_id': item.profileId,
  'order_index': item.orderIndex,
  'zero_fill_allowed': item.zeroFillAllowed,
  'school': item.school,
  'family': item.family,
  'tier': item.tier,
};

/// NM2 전(`f5425b052`) 카탈로그 · 수량 · 계산 지문(오파츠 · WB 83행 이름만 가림).
const _preNm2 = <String, String>{
  'catalog': 'c44b9d2ed5a23cc9',
  'owned': '169d401f5d3ff93d',
  'inventory': '386eca31fe66d672',
  'shortages': 'c6e279e4bc6db19c',
  'projection': '38b26c8e2fe6c333',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockFeatureReviewScenario service;
  late Map<String, String> source;

  setUp(() {
    service = MockFeatureReviewScenario();
    addTearDown(service.dispose);
    source = _sourceNames();
  });

  test('source lists 80 ooparts and 3 workbooks', () {
    expect(source, hasLength(83));
    expect(
      source.keys.where((key) => key.startsWith('Item_Icon_Material_')),
      hasLength(80),
    );
    expect(source.keys.skip(80), _workbookKeys);
  });

  test(
    'oopart and workbook names are the source Korean names, key by key',
    () async {
      final rows = [
        for (final item in (await service.listInventoryItems()).items)
          if (item.profileId == 'ooparts') item,
      ];
      expect([for (final item in rows) item.resourceKey], source.keys);
      for (final item in rows) {
        expect(item.displayName, source[item.resourceKey], reason: item.itemId);
      }
    },
  );

  test('keys, order, family and tier of the 83 rows are unchanged', () async {
    final rows = [
      for (final item in (await service.listInventoryItems()).items)
        if (item.profileId == 'ooparts') item,
    ];
    for (final (index, item) in rows.indexed) {
      expect(item.itemId, item.resourceKey);
      expect(item.orderIndex, index);
      expect(item.zeroFillAllowed, isTrue);
      expect(item.school, isNull);
      if (index < 80) {
        final family = item.resourceKey.substring(
          'Item_Icon_Material_'.length,
          item.resourceKey.lastIndexOf('_'),
        );
        expect(item.category, 'oopart');
        expect(item.family, 'oopart:$family');
        expect(item.tier, index % 4 + 1);
        expect(item.resourceKey, endsWith('_${index % 4}'));
      } else {
        expect(item.category, 'workbook');
        expect(
          item.family,
          'workbook:${item.resourceKey.substring('Item_Icon_WorkBook_'.length)}',
        );
        expect(item.tier, isNull);
      }
    }
  });

  test(
    'the rest of the catalog, quantities and calculations match pre-NM2 values',
    () async {
      final masked = source.keys.toSet();
      final catalog = (await service.listInventoryItems()).items;
      // R-03: 새 수영복 5명의 엘레프 5종이 더해져 631 → 636이다(KR 출시 학생마다 엘레프 1종).
      // JP 전용 이관(R-MMC-JP-ONLY, kr_release): JP 전용이던 6명이 풀려 엘레프 6종이 더해져 636 → 642이다.
      // ㉕-b(0.99.1): 코코로 · 코토네 한국판 출시(2026-12-08)로 엘레프 2종이 더해져 642 → 644이다.
      // NM2 전 지문은 이 13행을 빼고 남은 엘레프의 order_index를 다시 0부터 매겨 대조한다.
      final r03ElephKeys = {
        for (final id in const [
          'chiaki_swimsuit',
          'ibuki_swimsuit',
          'iroha_swimsuit',
          'makoto_swimsuit',
          'satsuki_swimsuit',
        ])
          featureReviewElephKey(id),
      };
      final jpOnlyElephKeys = {
        for (final id in const [
          'erika',
          'haruka_dress',
          'kisaki_swimsuit',
          'kokoro',
          'kotone',
          'mutsuki_dress',
          'nagusa_swimsuit',
          'shun_swimsuit',
        ])
          featureReviewElephKey(id),
      };
      expect(catalog, hasLength(644));
      expect(
        catalog.where((item) => r03ElephKeys.contains(item.resourceKey)),
        hasLength(5),
      );
      expect(
        catalog.where((item) => jpOnlyElephKeys.contains(item.resourceKey)),
        hasLength(8),
      );
      final addedElephKeys = {...r03ElephKeys, ...jpOnlyElephKeys};
      var elephIndex = 0;
      final preR03Rows = [
        for (final item in catalog)
          if (!addedElephKeys.contains(item.resourceKey))
            item.category == 'student_eleph'
                ? {..._row(item, masked), 'order_index': elephIndex++}
                : _row(item, masked),
      ];
      final state = await service.loadRepositoryState(featureReviewProfileId);
      final owned = featureReviewOwned();
      final shortages = (await service.calculateShortages(
        currentStudents: _current(state),
        plan: _goals(state),
        inventory: state.inventory.toWire(),
      )).rows;
      final plan = await service.loadRepositoryPlan(featureReviewProfileId);
      final projection = await service.calculatePlanningDocument(
        currentStudents: _current(state),
        inventory: state.inventory.toWire(),
        document: plan.document.toWire(),
      );
      expect({
        'catalog': _fingerprint(preR03Rows),
        'owned': _fingerprint([
          for (final key in owned.keys.toList()..sort()) [key, owned[key]],
        ]),
        'inventory': _fingerprint(state.inventory.toWire()),
        'shortages': _fingerprint([
          for (final row in shortages)
            [
              row.resourceKey,
              row.itemId,
              masked.contains(row.resourceKey) ? '*' : row.displayName,
              row.category,
              row.requiredAmount,
              row.owned,
              row.shortage,
              row.affectedStudentIds,
              row.resolved,
            ],
        ]),
        'projection': _fingerprint(_maskNames(projection, masked)),
      }, _preNm2);
    },
  );

  test('workbooks resolve as workbook rows with their exact item id', () async {
    final state = await service.loadRepositoryState(featureReviewProfileId);
    final shortages = {
      for (final row in (await service.calculateShortages(
        currentStudents: _current(state),
        plan: _goals(state),
        inventory: state.inventory.toWire(),
      )).rows)
        row.resourceKey: row,
    };
    final planned = shortages[_workbookKeys.first]!;
    expect(planned.itemId, _workbookKeys.first);
    expect(planned.category, 'workbook');
    expect(planned.resolved, isTrue);
    expect(planned.displayName, source[_workbookKeys.first]);

    final plan = await service.loadRepositoryPlan(featureReviewProfileId);
    final projection = await service.calculatePlanningDocument(
      currentStudents: _current(state),
      inventory: state.inventory.toWire(),
      document: plan.document.toWire(),
    );
    final overall = {
      for (final row in (projection['overall'] as Map)['resources'] as List)
        (row as Map)['resource_key'] as String: row,
    };
    for (final row in overall.values) {
      final key = row['resource_key'] as String;
      if (source.containsKey(key)) {
        expect(row['display_name'], source[key], reason: key);
      }
    }
    expect(overall[_workbookKeys.first]?['display_name'], '교양 체육 WB');
  });
}
