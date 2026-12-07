// R-41 F8: 통계 · 전술대항전 · 인벤토리 · 설정 탭도 학생 · 계획 · 스캔처럼 셸이 탭을 통째로 옮기지 않고, 섹션마다 부착면
// 방향(§1.4)으로 들어오고 나간다(키트 `tab_section_motion.dart`, 셸 `_sectionMotionTabs`). 스캔 C1(`sc1_scan_test.dart`)과
// 같은 틀이다: 첫 프레임 방향 부호 · 셸 offset 0 · 기다림 뒤 들어오는 중 · 정착하면 0 · 떠날 때 반대 방향 · 애니메이션
// 끄기면 바로. 인벤토리 · 설정은 R-41-ASK F8 사용자 답(2026-11-26 07:16 "같이 맞춘다")으로 2차에 더했다.
// Mock 셸(BAPlannerApp + MockAppService)만 쓴다. 실제 게임 · 사용자 폴더 0.
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/app_section.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_workspace.dart';
import 'package:ba_planner_v7/ui/kit/tab_section_motion.dart';
import 'package:ba_planner_v7/ui/pages/settings_page.dart';
import 'package:ba_planner_v7/ui/studio/inventory_studio_layout.dart';
import 'package:ba_planner_v7/ui/studio/section_template.dart';
import 'package:ba_planner_v7/ui/studio/settings_studio_layout.dart';
import 'package:ba_planner_v7/ui/studio/statistics_studio_layout.dart';
import 'package:ba_planner_v7/ui/studio/tactical_studio_layout.dart';
import 'package:ba_planner_v7/ui/widgets/animated_section_stack.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _reference = Size(2560, 1392);

Finder _key(String key) => find.byKey(ValueKey(key));

Offset _translation(WidgetTester tester, String key) {
  final storage = tester.widget<Transform>(_key(key).first).transform.storage;
  return Offset(storage[12], storage[13]);
}

String _statistics(String id) => 'statistics-section-motion-$id';

Future<void> _pumpApp(WidgetTester tester, {bool reduceMotion = false}) async {
  await tester.binding.setSurfaceSize(_reference);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  if (reduceMotion) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  final service = MockAppService();
  addTearDown(service.dispose);
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
}

/// 전술대항전 기록 화면 네 섹션 표면의 지금 왼쪽 위.
Map<String, Offset> _tacticalSections(WidgetTester tester) => {
  for (final id in const [
    tacticalRecordsSectionId,
    tacticalEditorSectionId,
    tacticalJokboSectionId,
    tacticalLobbySectionId,
  ])
    id: tester.getTopLeft(_key('tactical-section-$id').first),
};

void main() {
  // R-98: 1.0에서는 전술대항전으로 들어가는 길(탭 · 홈 카드 · 팝업 칸)이 숨겨진다. 이 파일은 그 길을 연 채로 본다.
  setUpAll(() => debugTacticalArenaOverride = true);
  tearDownAll(() => debugTacticalArenaOverride = null);
  final statisticsIndex = AppSection.values.indexOf(AppSection.statistics);
  final tacticalIndex = AppSection.values.indexOf(AppSection.pvp);

  testWidgets('independent motion tabs: students · plan · inventory · pvp · '
      'statistics · scan · settings', (tester) async {
    await _pumpApp(tester);
    final stack = tester.widget<AnimatedSectionStack>(
      find.byType(AnimatedSectionStack),
    );
    expect(stack.independentMotionIndices, {
      for (final section in const [
        AppSection.students,
        AppSection.plan,
        AppSection.inventory,
        AppSection.pvp,
        AppSection.statistics,
        AppSection.scan,
        AppSection.settings,
      ])
        AppSection.values.indexOf(section),
    });
  });

  group('statistics', () {
    testWidgets('sections enter from their own sides, the shell stays', (
      tester,
    ) async {
      await _pumpApp(tester);
      await tester.tap(_key('top-tab-statistics'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final scope = _translation(tester, _statistics(statisticsScopeSectionId));
      final widgets = _translation(
        tester,
        _statistics(statisticsWidgetsSectionId),
      );
      final evidence = _translation(
        tester,
        _statistics(statisticsEvidenceSectionId),
      );
      // 왼쪽 주제 = 왼쪽에서(0°), 가운데 위젯 = 아래에서(80°), 오른쪽 근거 = 오른쪽에서(180°).
      expect(scope.dx, lessThan(-_reference.width / 2));
      expect(scope.dy, closeTo(0, 0.01));
      expect(widgets.dy, greaterThan(_reference.height / 2));
      expect(evidence.dx, greaterThan(_reference.width / 2));
      expect(evidence.dy, closeTo(0, 0.01));
      // 셸은 통계 탭을 통째로 옮기지 않는다.
      expect(
        _translation(tester, 'animated-section-$statisticsIndex'),
        Offset.zero,
      );

      // 기다림(앞 탭 당김 · 퇴장) 뒤 들어오는 중.
      await tester.pump(const Duration(milliseconds: 420 + 180 - 16));
      final midScope = _translation(
        tester,
        _statistics(statisticsScopeSectionId),
      );
      final midWidgets = _translation(
        tester,
        _statistics(statisticsWidgetsSectionId),
      );
      final midEvidence = _translation(
        tester,
        _statistics(statisticsEvidenceSectionId),
      );
      expect(midScope.dx, inExclusiveRange(scope.dx, 0));
      expect(midWidgets.dy, inExclusiveRange(0, widgets.dy));
      expect(midEvidence.dx, inExclusiveRange(0, evidence.dx));

      await tester.pumpAndSettle();
      for (final id in const [
        statisticsScopeSectionId,
        statisticsWidgetsSectionId,
        statisticsEvidenceSectionId,
      ]) {
        expect(_translation(tester, _statistics(id)), Offset.zero);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('sections leave the opposite way', (tester) async {
      await _pumpApp(tester);
      await tester.tap(_key('top-tab-statistics'));
      await tester.pumpAndSettle();
      await tester.tap(_key('top-tab-home'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        _translation(tester, _statistics(statisticsScopeSectionId)).dx,
        lessThan(0),
      );
      expect(
        _translation(tester, _statistics(statisticsWidgetsSectionId)).dy,
        greaterThan(0),
      );
      expect(
        _translation(tester, _statistics(statisticsEvidenceSectionId)).dx,
        greaterThan(0),
      );
      expect(
        _translation(tester, 'animated-section-$statisticsIndex'),
        Offset.zero,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('reduced motion: in place at once', (tester) async {
      await _pumpApp(tester, reduceMotion: true);
      await tester.tap(_key('top-tab-statistics'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      for (final id in const [
        statisticsScopeSectionId,
        statisticsWidgetsSectionId,
        statisticsEvidenceSectionId,
      ]) {
        expect(_translation(tester, _statistics(id)), Offset.zero);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('tactical', () {
    testWidgets('sections enter from their own sides, the shell stays', (
      tester,
    ) async {
      await _pumpApp(tester);
      // 정착 자리를 먼저 잰다.
      await tester.tap(_key('top-tab-pvp'));
      await tester.pumpAndSettle();
      final settled = _tacticalSections(tester);
      await tester.tap(_key('top-tab-home'));
      await tester.pumpAndSettle();

      await tester.tap(_key('top-tab-pvp'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      Map<String, Offset> moved() => {
        for (final MapEntry(:key, :value) in _tacticalSections(tester).entries)
          key: value - settled[key]!,
      };
      final first = moved();
      // 기록 목록 = 왼쪽(0°), 작성 = 아래(80°), 족보 = 오른쪽(180°), 로비 = 위(260°).
      expect(
        first[tacticalRecordsSectionId]!.dx,
        lessThan(-_reference.width / 2),
      );
      expect(
        first[tacticalEditorSectionId]!.dy,
        greaterThan(_reference.height / 2),
      );
      expect(
        first[tacticalJokboSectionId]!.dx,
        greaterThan(_reference.width / 2),
      );
      expect(
        first[tacticalLobbySectionId]!.dy,
        lessThan(-_reference.height / 2),
      );
      expect(
        _translation(tester, 'animated-section-$tacticalIndex'),
        Offset.zero,
      );

      await tester.pump(const Duration(milliseconds: 420 + 180 - 16));
      final mid = moved();
      expect(
        mid[tacticalRecordsSectionId]!.dx,
        inExclusiveRange(first[tacticalRecordsSectionId]!.dx, 0),
      );
      expect(
        mid[tacticalEditorSectionId]!.dy,
        inExclusiveRange(0, first[tacticalEditorSectionId]!.dy),
      );

      await tester.pumpAndSettle();
      for (final offset in moved().values) {
        expect(offset, Offset.zero);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('sections leave the opposite way and buttons act after', (
      tester,
    ) async {
      await _pumpApp(tester);
      await tester.tap(_key('top-tab-pvp'));
      await tester.pumpAndSettle();
      final settled = _tacticalSections(tester);
      await tester.tap(_key('top-tab-home'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final now = _tacticalSections(tester);
      expect(
        (now[tacticalRecordsSectionId]! - settled[tacticalRecordsSectionId]!)
            .dx,
        lessThan(0),
      );
      expect(
        (now[tacticalEditorSectionId]! - settled[tacticalEditorSectionId]!).dy,
        greaterThan(0),
      );
      expect(
        (now[tacticalJokboSectionId]! - settled[tacticalJokboSectionId]!).dx,
        greaterThan(0),
      );
      expect(
        (now[tacticalLobbySectionId]! - settled[tacticalLobbySectionId]!).dy,
        lessThan(0),
      );
      await tester.pumpAndSettle();

      // 돌아오면 하위 화면 전환(기록 → 분석)도 그대로 된다.
      await tester.tap(_key('top-tab-pvp'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tactical-view-analysis'));
      await tester.pumpAndSettle();
      expect(_key('tactical-screen-analysis'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  test('inventory · settings directions follow the Studio faces (§1.4)', () {
    const table = <SectionAttachmentFace, TabSectionDirection>{
      SectionAttachmentFace.left: (intro: 0, outro: 180),
      SectionAttachmentFace.right: (intro: 180, outro: 0),
      SectionAttachmentFace.bottom: (intro: 80, outro: 260),
      SectionAttachmentFace.top: (intro: 260, outro: 80),
    };
    for (final document in [
      inventoryStudioDocument,
      inventoryAnalysisStudioDocument,
      inventoryAnalysisOpaStudioDocument,
      inventoryTiersStudioDocument,
    ]) {
      for (final element in document.elements) {
        expect(
          inventoryTabSectionMotion(element.id),
          table[element.spec.face],
          reason: element.id,
        );
      }
    }
    for (final element in settingsStudioDocument.elements) {
      expect(
        settingsSectionMotion(element.id),
        table[element.spec.face],
        reason: element.id,
      );
    }
  });

  group('inventory', () {
    final inventoryIndex = AppSection.values.indexOf(AppSection.inventory);
    String inventory(String id) => 'inventory-tab-motion-$id';

    testWidgets('list sections enter from their own sides, the shell stays', (
      tester,
    ) async {
      await _pumpApp(tester);
      await tester.tap(_key('top-tab-inventory'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final sidebar = _translation(
        tester,
        inventory(inventorySidebarSectionId),
      );
      final kpis = _translation(tester, inventory(inventoryKpiSectionId));
      final risk = _translation(tester, inventory(inventoryRiskSectionId));
      final detail = _translation(tester, inventory(inventoryDetailSectionId));
      // 사이드바 = 왼쪽에서(0°), KPI · 상세 = 오른쪽에서(180°), 위험도 = 아래에서(80°).
      expect(sidebar.dx, lessThan(-_reference.width / 2));
      expect(sidebar.dy, closeTo(0, 0.01));
      expect(kpis.dx, greaterThan(_reference.width / 2));
      expect(kpis.dy, closeTo(0, 0.01));
      expect(risk.dy, greaterThan(_reference.height / 2));
      expect(detail.dx, greaterThan(_reference.width / 2));
      // 여러 섹션 표면을 한 번에 그리는 painter도 같은 스코프로 섹션마다 옮겨 그린다.
      final painter =
          tester.widget<CustomPaint>(_key('inventory-surfaces')).painter!
              as dynamic;
      final scope = painter.tab as TabSectionMotionScope;
      expect(scope.phase, TabSectionMotionPhase.entering);
      // 셸은 인벤토리 탭을 통째로 옮기지 않는다.
      expect(
        _translation(tester, 'animated-section-$inventoryIndex'),
        Offset.zero,
      );

      // 기다림(앞 탭 당김 · 퇴장) 뒤 들어오는 중.
      await tester.pump(const Duration(milliseconds: 420 + 180 - 16));
      expect(
        _translation(tester, inventory(inventorySidebarSectionId)).dx,
        inExclusiveRange(sidebar.dx, 0),
      );
      expect(
        _translation(tester, inventory(inventoryRiskSectionId)).dy,
        inExclusiveRange(0, risk.dy),
      );
      expect(
        _translation(tester, inventory(inventoryDetailSectionId)).dx,
        inExclusiveRange(0, detail.dx),
      );

      await tester.pumpAndSettle();
      for (final id in const [
        inventorySidebarSectionId,
        inventoryKpiSectionId,
        inventoryRiskSectionId,
        inventoryDetailSectionId,
      ]) {
        expect(_translation(tester, inventory(id)), Offset.zero);
      }
      final settledPainter =
          tester.widget<CustomPaint>(_key('inventory-surfaces')).painter!
              as dynamic;
      expect(
        (settledPainter.tab as TabSectionMotionScope).phase,
        TabSectionMotionPhase.settled,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('list sections leave the opposite way', (tester) async {
      await _pumpApp(tester);
      await tester.tap(_key('top-tab-inventory'));
      await tester.pumpAndSettle();
      await tester.tap(_key('top-tab-home'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        _translation(tester, inventory(inventorySidebarSectionId)).dx,
        lessThan(0),
      );
      expect(
        _translation(tester, inventory(inventoryKpiSectionId)).dx,
        greaterThan(0),
      );
      expect(
        _translation(tester, inventory(inventoryRiskSectionId)).dy,
        greaterThan(0),
      );
      expect(
        _translation(tester, inventory(inventoryDetailSectionId)).dx,
        greaterThan(0),
      );
      expect(
        _translation(tester, 'animated-section-$inventoryIndex'),
        Offset.zero,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('analysis sections enter from their own sides', (tester) async {
      await _pumpApp(tester);
      await tester.tap(_key('top-tab-inventory'));
      await tester.pumpAndSettle();
      await tester.tap(_key('inventory-mode-analysis'));
      await tester.pumpAndSettle();
      await tester.tap(_key('top-tab-home'));
      await tester.pumpAndSettle();

      await tester.tap(_key('top-tab-inventory'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      // S1 학교별 = 위에서(260°), S5 최근 변화 = 아래에서(80°), S2 · S4 = 오른쪽에서(180°), 사이드바 = 왼쪽에서(0°).
      expect(
        _translation(tester, inventory(inventoryAnalysisSchoolsSectionId)).dy,
        lessThan(-_reference.height / 2),
      );
      expect(
        _translation(tester, inventory(inventoryAnalysisChangesSectionId)).dy,
        greaterThan(_reference.height / 2),
      );
      expect(
        _translation(tester, inventory(inventoryAnalysisOopartsSectionId)).dx,
        greaterThan(_reference.width / 2),
      );
      expect(
        _translation(tester, inventory(inventoryAnalysisTiersSectionId)).dx,
        greaterThan(_reference.width / 2),
      );
      expect(
        _translation(tester, inventory(inventorySidebarSectionId)).dx,
        lessThan(-_reference.width / 2),
      );
      expect(
        _translation(tester, 'animated-section-$inventoryIndex'),
        Offset.zero,
      );

      await tester.pumpAndSettle();
      for (final id in const [
        inventoryAnalysisSchoolsSectionId,
        inventoryAnalysisChangesSectionId,
        inventoryAnalysisOopartsSectionId,
        inventoryAnalysisTiersSectionId,
        inventorySidebarSectionId,
      ]) {
        expect(_translation(tester, inventory(id)), Offset.zero);
      }
      expect(_key('inventory-analysis-surfaces'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reduced motion: in place at once', (tester) async {
      await _pumpApp(tester, reduceMotion: true);
      await tester.tap(_key('top-tab-inventory'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      for (final id in const [
        inventorySidebarSectionId,
        inventoryKpiSectionId,
        inventoryRiskSectionId,
        inventoryDetailSectionId,
      ]) {
        expect(_translation(tester, inventory(id)), Offset.zero);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('settings', () {
    final settingsIndex = AppSection.values.indexOf(AppSection.settings);
    String settings(String id) => 'settings-section-motion-$id';
    const ids = [
      settingsHeaderSectionId,
      settingsProfilesSectionId,
      settingsBackendSectionId,
      settingsScannerSectionId,
      settingsDiagnosticsSectionId,
    ];

    testWidgets('sections enter from their own sides, the shell stays', (
      tester,
    ) async {
      await _pumpApp(tester);
      await tester.tap(_key('top-tab-settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final first = {
        for (final id in ids) id: _translation(tester, settings(id)),
      };
      // 머리 띠 · 프로필 · Scanner = 왼쪽에서(0°), Backend · 고급 진단 = 오른쪽에서(180°).
      for (final id in const [
        settingsHeaderSectionId,
        settingsProfilesSectionId,
        settingsScannerSectionId,
      ]) {
        expect(first[id]!.dx, lessThan(-_reference.width / 2), reason: id);
        expect(first[id]!.dy, closeTo(0, 0.01), reason: id);
      }
      for (final id in const [
        settingsBackendSectionId,
        settingsDiagnosticsSectionId,
      ]) {
        expect(first[id]!.dx, greaterThan(_reference.width / 2), reason: id);
        expect(first[id]!.dy, closeTo(0, 0.01), reason: id);
      }
      expect(
        _translation(tester, 'animated-section-$settingsIndex'),
        Offset.zero,
      );

      await tester.pump(const Duration(milliseconds: 420 + 180 - 16));
      for (final id in ids) {
        final now = _translation(tester, settings(id)).dx;
        final start = first[id]!.dx;
        expect(
          now,
          start < 0 ? inExclusiveRange(start, 0) : inExclusiveRange(0, start),
          reason: id,
        );
      }

      await tester.pumpAndSettle();
      for (final id in ids) {
        expect(_translation(tester, settings(id)), Offset.zero, reason: id);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('sections leave the opposite way and take taps once settled', (
      tester,
    ) async {
      await _pumpApp(tester);
      await tester.tap(_key('top-tab-settings'));
      await tester.pumpAndSettle();
      await tester.tap(_key('top-tab-home'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      for (final id in const [
        settingsHeaderSectionId,
        settingsProfilesSectionId,
        settingsScannerSectionId,
      ]) {
        expect(_translation(tester, settings(id)).dx, lessThan(0), reason: id);
      }
      for (final id in const [
        settingsBackendSectionId,
        settingsDiagnosticsSectionId,
      ]) {
        expect(
          _translation(tester, settings(id)).dx,
          greaterThan(0),
          reason: id,
        );
      }
      expect(
        _translation(tester, 'animated-section-$settingsIndex'),
        Offset.zero,
      );
      await tester.pumpAndSettle();

      // 돌아와 정착하면 섹션 층이 누르기를 막지 않는다(움직이는 동안만 막는다).
      await tester.tap(_key('top-tab-settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      IgnorePointer gate(String id) => tester.widget<IgnorePointer>(
        find
            .descendant(
              of: _key(settings(id)),
              matching: find.byType(IgnorePointer),
            )
            .first,
      );
      expect(gate(settingsHeaderSectionId).ignoring, isTrue);
      await tester.pumpAndSettle();
      for (final id in ids) {
        expect(gate(id).ignoring, isFalse, reason: id);
      }
      expect(_key('settings-help'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reduced motion: in place at once', (tester) async {
      await _pumpApp(tester, reduceMotion: true);
      await tester.tap(_key('top-tab-settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      for (final id in ids) {
        expect(_translation(tester, settings(id)), Offset.zero, reason: id);
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
