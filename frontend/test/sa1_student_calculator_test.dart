// SA1: 학생 · 계산기 피드백(사용자 2026-11-02 S1~S4 · S6~S8, S5는 XB 표시명 · S9는 AS1). 기능 검수 Mock(`feature-review`).
//
// - S1 애장품이 데이터상 없는 학생은 목록 애장품 칸이 비었다(T0 0). S2 장비 그림 = 그 학생 부위의 실제 티어 그림, 빈 칸은 배경만
//   어둡게 + 보유 학생만 `EMPTY` 배지, 티어 · 레벨 글자 '-'(사용자 결정 2026-11-03).
// - S3 보유 중이지만 애장품이 없는 학생의 `student-detail-favorite-value` = '-'(잠금 아이콘 0).
// - S4 계산기를 열 때 · 돌아갈 때 S1 · S2 · S4가 나가는 모드 그대로 퇴장한 뒤 새 모드로 들어온다. 애니메이션 끄기면 바로.
// - S6 미보유 학생은 현재 인연 1로 계산 · 표시한다. S7 현재 → 목표 화살표 가운데 = 행 rect 가운데(행 가운데들은 80° 한 축).
// - S8 최근 계산 안내 문구. 1280×720 · 1920×1080 학생(그리드 · 목록) · 계산기 넘침 0.
// 가짜 시간만 쓴다(pump · pumpAndSettle).
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/mock_feature_review_scenario.dart';
import 'package:ba_planner_v7/ui/kit/game_assets.dart';
import 'package:ba_planner_v7/ui/models/growth_calculator_adapter.dart';
import 'package:ba_planner_v7/ui/models/growth_calculator_rules.dart';
import 'package:ba_planner_v7/ui/models/growth_calculator_state.dart';
import 'package:ba_planner_v7/ui/widgets/bond_rank_portrait.dart';
import 'package:ba_planner_v7/ui/widgets/diagonal_media_list_item.dart';
import 'package:ba_planner_v7/ui/widgets/growth_calculator_section.dart';
import 'package:ba_planner_v7/ui/widgets/student_section_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

Future<MockFeatureReviewScenario> _openStudents(
  WidgetTester tester, {
  Size size = const Size(2560, 1392),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final service = MockFeatureReviewScenario();
  addTearDown(service.dispose);
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  await tester.tap(_key('top-tab-students'));
  await tester.pumpAndSettle();
  return service;
}

Future<void> _openListView(WidgetTester tester) async {
  await tester.tap(_key('student-list-view-button'));
  await tester.pumpAndSettle();
}

StudentListItem _listItem(WidgetTester tester, String studentId) =>
    tester.widget<StudentListItem>(_key('student-list-$studentId'));

/// 목록 행 콜백으로 학생을 고른다(행이 화면 밖이어도 된다).
Future<void> _select(WidgetTester tester, String studentId) async {
  _listItem(tester, studentId).onTap!();
  await tester.pumpAndSettle();
}

Future<void> _openCalculator(WidgetTester tester) async {
  await tester.tap(_key('student-open-calculator'));
  await tester.pumpAndSettle();
  await tester.pump(growthCalculatorDebounce);
  await tester.pumpAndSettle();
}

GrowthCalculatorState _state(WidgetTester tester) => tester
    .widget<StudentSectionLayout>(find.byType(StudentSectionLayout))
    .calculator!
    .state;

String _text(WidgetTester tester, Finder finder) =>
    tester.widget<Text>(finder).data!;

/// 섹션 motion의 지금 이동량.
Offset _motionOffset(WidgetTester tester, int section) {
  final transform = tester.widget<Transform>(
    find
        .descendant(
          of: _key('student-section-$section-motion'),
          matching: find.byType(Transform),
        )
        .first,
  );
  final translation = transform.transform.getTranslation();
  return Offset(translation.x, translation.y);
}

/// 목록 행 안 장비 칸 i의 키트 그림 경로.
String _equipmentAsset(WidgetTester tester, String studentId, int index) {
  final item = tester.widget<DiagonalMediaListItem>(
    find.descendant(
      of: _key('student-list-$studentId'),
      matching: find.byType(DiagonalMediaListItem),
    ),
  );
  return item.data.equipment[index].assetPath;
}

String _favoriteLabel(WidgetTester tester, String studentId) {
  final item = tester.widget<DiagonalMediaListItem>(
    find.descendant(
      of: _key('student-list-$studentId'),
      matching: find.byType(DiagonalMediaListItem),
    ),
  );
  return item.data.favoriteItem.value;
}

StudentCatalogEntry _student({String? slot3, bool hasFavoriteItem = false}) =>
    StudentCatalogEntry(
      studentId: 'sa1_test',
      displayName: '시험',
      templateName: 'sa1_test.png',
      group: '시험',
      variant: null,
      school: 'Gehenna',
      rarity: '3',
      attackType: 'Explosive',
      defenseType: 'Light',
      combatClass: 'striker',
      role: 'dealer',
      position: 'back',
      equipmentSlot1: 'Hat',
      equipmentSlot2: 'Hairpin',
      equipmentSlot3: slot3,
      hasFavoriteItem: hasFavoriteItem,
      searchTags: const [],
      krSearchTags: const [],
    );

/// 계산기 현재값(직접 띄우는 레이아웃 시험용).
const _layoutCurrent = <String, int>{
  'level': 70,
  'student_star': 3,
  'weapon_level': 0,
  'weapon_star': 0,
  'bond_rank': 10,
  'ex_skill': 3,
  'skill1': 4,
  'skill2': 4,
  'skill3': 4,
  'equip1_tier': 6,
  'equip2_tier': 6,
  'equip3_tier': 6,
  'equip1_level': 55,
  'equip2_level': 55,
  'equip3_level': 50,
  'equip4_tier': 0,
  'stat_hp': 0,
  'stat_atk': 0,
  'stat_heal': 0,
};

Future<void> _pumpItem(
  WidgetTester tester, {
  required bool owned,
  required Map<String, dynamic> values,
  StudentCatalogEntry? student,
}) async {
  await tester.binding.setSurfaceSize(const Size(1400, 200));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 1100,
            height: studentListItemHeight,
            child: StudentListItem(
              key: const ValueKey('student-list-sa1_test'),
              order: 1,
              student: student ?? _student(),
              currentValues: values,
              owned: owned,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('S1 · S2 목록 행', () {
    testWidgets('보유 학생: 실제 티어 그림, 빈 칸은 배경 + 어둡게 + EMPTY, 애장품 없는 학생은 애장품 칸 비움', (
      tester,
    ) async {
      await _pumpItem(
        tester,
        owned: true,
        values: const {
          'level': 70,
          'equip1': 'T5',
          'equip1_level': 40,
          'equip2': 'empty',
          'equip3': 'T3',
          'equip3_level': 20,
          'equip4': 'T2',
        },
      );
      // S2: 1번 칸 = 모자 T5 그림(T10 아님). 2번 칸 = 장비 없음, 3번 칸 = 부위 데이터 없음(티어는 있다).
      expect(
        _equipmentAsset(tester, 'sa1_test', 0),
        GameAssets.equipmentIcon('Hat', 5),
      );
      expect(
        _equipmentAsset(tester, 'sa1_test', 1),
        defaultStudentPortraitBackgroundAsset,
      );
      expect(
        _equipmentAsset(tester, 'sa1_test', 2),
        defaultStudentPortraitBackgroundAsset,
      );
      expect(_key('student-list-equipment-empty-0'), findsNothing);
      expect(_key('student-list-equipment-empty-1'), findsOneWidget);
      // 부위 데이터만 없는 칸은 장비가 있으므로 빈 칸 표시가 아니다(배경만, 배지 0).
      expect(_key('student-list-equipment-empty-2'), findsNothing);
      expect(
        find.descendant(
          of: _key('student-list-equipment-empty-1'),
          matching: _key('student-list-equipment-empty-badge'),
        ),
        findsOneWidget,
      );
      final darkening = tester.widget<ColorFiltered>(
        find.descendant(
          of: _key('student-list-equipment-empty-1'),
          matching: _key('student-list-equipment-empty-darkening'),
        ),
      );
      expect(darkening.colorFilter, StudentListItem.darkening);
      expect(find.text('EMPTY'), findsOneWidget);
      // 빈 칸 티어 · 레벨 글자 '-', 있는 칸은 그대로.
      final item = tester.widget<DiagonalMediaListItem>(
        find.byType(DiagonalMediaListItem),
      );
      expect(item.data.equipment[0].tier.value, 'T5');
      expect(item.data.equipment[0].level.value, 'Lv.40');
      expect(item.data.equipment[1].tier.value, '-');
      expect(item.data.equipment[1].level.value, '-');
      expect(item.data.equipment[2].tier.value, 'T3');
      // S1: catalog에 애장품이 없으면 값이 있어도(T2) 칸을 비운다. T0 글자 0.
      expect(item.data.favoriteItem.value, '');
      expect(find.text('T0'), findsNothing);
      // 빈 칸 덮개는 키트 장비 그림 자리(현재 상태 배율 1.15) 그대로다.
      final slot = tester.getRect(_key('diagonal-media-equipment-1'));
      final cover = tester.getRect(_key('student-list-equipment-empty-1'));
      expect(cover.center.dx, closeTo(slot.center.dx, 0.5));
      expect(cover.center.dy, closeTo(slot.center.dy, 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('미보유 학생: 세 칸 모두 어둡게만(배지 0 — 행에 UNOWNED), 애장품 있는 학생은 T0', (
      tester,
    ) async {
      final withFavorite = _student(slot3: 'Watch', hasFavoriteItem: true);
      await _pumpItem(
        tester,
        owned: false,
        student: withFavorite,
        values: const {'equip1': 'T9'},
      );
      for (var index = 0; index < 3; index++) {
        expect(
          _equipmentAsset(tester, 'sa1_test', index),
          defaultStudentPortraitBackgroundAsset,
        );
        expect(_key('student-list-equipment-empty-$index'), findsOneWidget);
      }
      expect(_key('student-list-equipment-empty-badge'), findsNothing);
      expect(_key('diagonal-media-list-unowned-badge'), findsOneWidget);
      final item = tester.widget<DiagonalMediaListItem>(
        find.byType(DiagonalMediaListItem),
      );
      expect(item.data.equipment.map((slot) => slot.tier.value), [
        '-',
        '-',
        '-',
      ]);
      expect(item.data.favoriteItem.value, 'T0');
      expect(tester.takeException(), isNull);
    });

    testWidgets('기능 검수 Mock 목록: 보유 학생 실제 티어 그림 · 애장품 없는 학생 빈 칸 · 미보유 빈 칸', (
      tester,
    ) async {
      await _openStudents(tester);
      await _openListView(tester);
      // 마리(보유, 장비 T8 · T7 · T7, 애장품 있음).
      final mari = _listItem(tester, 'mari');
      expect(mari.owned, isTrue);
      final mariTiers = [8, 7, 7];
      final mariTypes = [
        mari.student.equipmentSlot1,
        mari.student.equipmentSlot2,
        mari.student.equipmentSlot3,
      ];
      for (var index = 0; index < 3; index++) {
        expect(
          _equipmentAsset(tester, 'mari', index),
          GameAssets.equipmentIcon(mariTypes[index]!, mariTiers[index]),
        );
      }
      expect(_favoriteLabel(tester, 'mari'), 'T2');
      // 마코토(보유, 애장품 없음): 애장품 칸 비움.
      expect(_listItem(tester, 'makoto').student.hasFavoriteItem, isFalse);
      expect(_favoriteLabel(tester, 'makoto'), '');
      // 나구사(미보유): 세 칸 빈 칸, 배지 0.
      expect(_listItem(tester, 'nagusa').owned, isFalse);
      for (var index = 0; index < 3; index++) {
        expect(
          find.descendant(
            of: _key('student-list-nagusa'),
            matching: _key('student-list-equipment-empty-$index'),
          ),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(
          of: _key('student-list-nagusa'),
          matching: _key('student-list-equipment-empty-badge'),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('S3 보유 · 애장품 없는 학생(love_locked 값)의 상세 애장품 = "-"', (tester) async {
    await _openStudents(tester);
    await _openListView(tester);
    await _select(tester, 'makoto');
    expect(_key('student-detail-favorite-locked'), findsNothing);
    expect(_text(tester, _key('student-detail-favorite-value')), '-');
    // 애장품이 있는 보유 학생은 그대로(T2).
    await _select(tester, 'mari');
    expect(_text(tester, _key('student-detail-favorite-value')), 'T2');
  });

  group('S4 계산기 열기 · 돌아가기 섹션 전환', () {
    testWidgets('열 때: 학생 S1 · S2 · S4가 먼저 빠지고 계산기가 들어온다', (tester) async {
      await _openStudents(tester);
      expect(_motionOffset(tester, 2), Offset.zero);
      await tester.tap(_key('student-open-calculator'));
      await tester.pump();
      await tester.pump(AppMotion.section ~/ 2);
      // 퇴장 중: 나가는 학생 그리드 · 버튼이 그대로이고 계산기는 아직 없다. 세 섹션이 움직이는 중이다.
      expect(_key('growth-calculator-section'), findsNothing);
      expect(find.byType(StudentDiagonalGrid), findsOneWidget);
      expect(_key('student-open-calculator'), findsOneWidget);
      for (final section in const [1, 2, 4]) {
        expect(_motionOffset(tester, section), isNot(Offset.zero));
      }
      // S3는 바로 계산기 표시다(지금처럼).
      expect(_key('calculator-s3-indicators'), findsOneWidget);
      // 퇴장이 끝나면 계산기가 들어오는 중이다.
      await tester.pump(
        AppMotion.section ~/ 2 + const Duration(milliseconds: 20),
      );
      await tester.pump(AppMotion.section ~/ 2);
      expect(_key('growth-calculator-section'), findsOneWidget);
      expect(find.byType(StudentDiagonalGrid), findsNothing);
      expect(_motionOffset(tester, 2), isNot(Offset.zero));
      await tester.pumpAndSettle();
      for (final section in const [1, 2, 4]) {
        expect(_motionOffset(tester, section), Offset.zero);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('돌아갈 때: 계산기 S1 · S2 · S4가 빠진 뒤 학생 섹션이 들어온다', (tester) async {
      await _openStudents(tester);
      await _openCalculator(tester);
      expect(_key('growth-calculator-section'), findsOneWidget);
      await tester.tap(_key('page-header-back-chip'));
      await tester.pump();
      await tester.pump(AppMotion.section ~/ 2);
      // 퇴장 중: 계산기 내용이 고정된 채 빠진다(상태는 페이지가 이미 버렸다 — 다시 만들지 않는다).
      expect(_key('growth-calculator-section'), findsOneWidget);
      expect(find.byType(StudentDiagonalGrid), findsNothing);
      expect(_motionOffset(tester, 2), isNot(Offset.zero));
      await tester.pumpAndSettle();
      expect(_key('growth-calculator-section'), findsNothing);
      expect(find.byType(StudentDiagonalGrid), findsOneWidget);
      expect(_motionOffset(tester, 2), Offset.zero);
      expect(tester.takeException(), isNull);
    });

    testWidgets('퇴장 중 다시 바꾸면 끝 모드로 들어오고, 퇴장 중 누르기는 막힌다', (tester) async {
      await _openStudents(tester);
      await _openCalculator(tester);
      await tester.tap(_key('page-header-back-chip'));
      await tester.pump();
      await tester.pump(AppMotion.section ~/ 3);
      // 퇴장 중인 섹션(StudentSectionMotion 바로 안 IgnorePointer)은 누르기를 받지 않는다.
      final pointer = tester.widget<IgnorePointer>(
        find
            .descendant(
              of: _key('student-section-2-motion'),
              matching: find.byType(IgnorePointer),
            )
            .first,
      );
      expect(pointer.ignoring, isTrue);
      await tester.pumpAndSettle();
      await tester.tap(_key('student-open-calculator'));
      await tester.pump();
      await tester.pump(AppMotion.section ~/ 3);
      await tester.tap(_key('page-header-back-chip'));
      await tester.pumpAndSettle();
      expect(_key('growth-calculator-section'), findsNothing);
      expect(find.byType(StudentDiagonalGrid), findsOneWidget);
      expect(_motionOffset(tester, 2), Offset.zero);
      expect(tester.takeException(), isNull);
    });

    // 앱 셸은 OS 애니메이션 끄기에서 학생 탭을 다르게 연다(시험 환경에서 active=false — SA1 밖, status 기록). 그래서
    // 레이아웃을 바로 띄우고 계산기 모드만 바꾼다.
    testWidgets('애니메이션 끄기면 바로 바뀐다(열기 · 돌아가기)', (tester) async {
      tester.view.physicalSize = const Size(2560, 1208);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final search = TextEditingController();
      addTearDown(search.dispose);
      final state = GrowthCalculatorState(
        studentId: 'aru',
        confirmedCurrent: _layoutCurrent,
        hasFavoriteItem: true,
      );
      addTearDown(state.dispose);
      final student = _student(slot3: 'Watch', hasFavoriteItem: true);
      GrowthCalculatorModeData? calculator;
      late StateSetter setMode;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setMode = setState;
                return StudentSectionLayout(
                  students: [student],
                  ownedIds: const {'sa1_test'},
                  selectedId: 'sa1_test',
                  selectedStudent: student,
                  selectedValues: const {'level': 70},
                  studentValuesById: const {},
                  searchController: search,
                  onSearchChanged: (_) {},
                  onStudentSelected: (_) {},
                  onAddToPlan: () {},
                  onOpenScan: null,
                  onOpenFilter: () {},
                  calculator: calculator,
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(_motionOffset(tester, 2), Offset.zero);
      setMode(
        () => calculator = GrowthCalculatorModeData(
          state: state,
          engine: null,
          student: student,
        ),
      );
      await tester.pump();
      expect(_key('growth-calculator-section'), findsOneWidget);
      expect(find.byType(StudentDiagonalGrid), findsNothing);
      for (final section in const [1, 2, 4]) {
        expect(_motionOffset(tester, section), Offset.zero);
      }
      await tester.pumpAndSettle();
      setMode(() => calculator = null);
      await tester.pump();
      expect(_key('growth-calculator-section'), findsNothing);
      expect(find.byType(StudentDiagonalGrid), findsOneWidget);
      for (final section in const [1, 2, 4]) {
        expect(_motionOffset(tester, section), Offset.zero);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('S6 미보유 학생은 현재 인연 1로 계산 · 표시한다', (tester) async {
    await _openStudents(tester);
    await _openListView(tester);
    await _select(tester, 'nagusa');
    await _openCalculator(tester);
    final state = _state(tester);
    expect(state.current['bond_rank'], 1);
    expect(_text(tester, _key('calculator-bond-title')), '인연 1');
    state.setRowTarget(GrowthCalculatorRow.bond, 3);
    await tester.pump();
    await tester.pump(growthCalculatorDebounce);
    await tester.pumpAndSettle();
    expect(_text(tester, _key('calculator-bond-title')), '인연 1 → 3');
    expect(_key('calculator-bond-guide'), findsNothing);
    // 보유 학생인데 인연을 모르면(이 Mock의 마리) 지금처럼 미확인이다.
    final repository = await tester.runAsync(
      () => MockFeatureReviewScenario().loadRepositoryState(
        featureReviewProfileId,
      ),
    );
    final owned = GrowthCalculatorState(
      studentId: 'mari',
      confirmedCurrent: state.confirmedCurrent,
      hasFavoriteItem: true,
    );
    addTearDown(owned.dispose);
    final unowned = GrowthCalculatorState(
      studentId: 'nagusa',
      confirmedCurrent: state.confirmedCurrent,
      hasFavoriteItem: false,
    );
    addTearDown(unowned.dispose);
    expect(
      GrowthCalculatorRequest.fromState(
        unowned,
        repository: repository,
      ).currentBondRank,
      1,
    );
    expect(
      GrowthCalculatorRequest.fromState(
        owned,
        repository: repository,
      ).currentBondRank,
      isNull,
    );
  });

  testWidgets('S7 현재 → 목표 화살표 가운데 = 행 가운데, 행 가운데들은 레일과 나란한 한 축 · S8 안내 문구', (
    tester,
  ) async {
    await _openStudents(tester);
    await _openCalculator(tester);
    final centers = <Offset>[];
    for (final row in const [
      GrowthCalculatorRow.level,
      GrowthCalculatorRow.weapon,
      GrowthCalculatorRow.exSkill,
      GrowthCalculatorRow.normalSkill,
    ]) {
      final rowRect = tester.getRect(_key('calculator-row-${row.name}'));
      final arrow = tester.getRect(
        find.descendant(
          of: _key('calculator-row-${row.name}-arrow'),
          matching: find.byType(Icon),
        ),
      );
      expect(
        arrow.center.dx,
        closeTo(rowRect.center.dx, 0.5),
        reason: row.name,
      );
      expect(
        arrow.center.dy,
        closeTo(rowRect.center.dy, 0.5),
        reason: row.name,
      );
      // 화살표는 현재 글자와 목표 조절 사이에 있다.
      final current = tester.getRect(
        _key('calculator-row-${row.name}-current'),
      );
      final decrease = tester.getRect(
        _key('calculator-row-${row.name}-decrease'),
      );
      expect(arrow.left, greaterThan(current.left));
      expect(arrow.right, lessThanOrEqualTo(decrease.left + 0.5));
      centers.add(arrow.center);
    }
    // 목표 행은 translate 사선 목록이라 가운데들이 level 행 가운데를 지나는 80° 선 위에 있다.
    for (final center in centers.skip(1)) {
      expect(
        centers.first.dx - center.dx,
        closeTo(diagonalCutDepth(center.dy - centers.first.dy), 0.5),
      );
    }
    expect(find.text('방금 적용해본 목표로 다시 열어볼 수 있습니다'), findsOneWidget);
    expect(find.textContaining('그때 목표로'), findsNothing);
  });

  for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
    testWidgets('$size 학생 그리드 · 목록 · 계산기 넘침 0', (tester) async {
      await _openStudents(tester, size: size);
      expect(tester.takeException(), isNull);
      await _openListView(tester);
      await _select(tester, 'makoto');
      expect(tester.takeException(), isNull);
      await _openCalculator(tester);
      expect(_key('growth-calculator-section'), findsOneWidget);
      // 줄어든 행에서도 화살표는 현재 글자와 목표 조절 사이에 있다.
      final arrow = tester.getRect(
        find.descendant(
          of: _key('calculator-row-level-arrow'),
          matching: find.byType(Icon),
        ),
      );
      final current = tester.getRect(_key('calculator-row-level-current'));
      final decrease = tester.getRect(_key('calculator-row-level-decrease'));
      expect(arrow.left, greaterThan(current.left));
      expect(arrow.right, lessThanOrEqualTo(decrease.left + 0.5));
      expect(tester.takeException(), isNull);
      await tester.tap(_key('page-header-back-chip'));
      await tester.pumpAndSettle();
      expect(find.byType(StudentDiagonalList), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
