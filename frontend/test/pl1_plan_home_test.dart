// PL1(사용자 피드백 2026-11-02 계획 P1 · P2 · P3 · P4 · P6 · P7): 활성 계획 홈 · 시나리오 보기 Detail.
//
// - P2(시안 A, 사용자 결정 = 첫 병목 페이즈로 "들어가는" 화살표): 페이즈 사이 화살표 수 = 페이즈 수 − 1, 병목 화살표만 부족 색
//   4px + "여기서 막힘", 병목 없음 · 첫 페이즈 병목이면 강조 0.
// - P1 · P3: 부족 칩 오른쪽 = 줄 오른쪽. P4: 번호에 올림 · 누르기 → 학생 그리드 팝업(학생 수 · 화면 안 · 팝업 위로 옮겨도
//   유지 · 바깥 누르기 · Esc 닫힘 · 많으면 팝업 안 스크롤). P6: 크레딧 줄 오른쪽 끝 (i) 내용. P7: 부족 타일만 부족 색.
// - 1280×720 · 1920×1080 계획 홈(기능 검수 Mock) 세 탭 넘침 0.
// 시간은 가짜 pump만 쓴다.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_feature_review_scenario.dart';
import 'package:ba_planner_v7/ui/kit/info_popover.dart';
import 'package:ba_planner_v7/ui/kit/kit_overlay.dart';
import 'package:ba_planner_v7/ui/kit/skew_box.dart';
import 'package:ba_planner_v7/ui/models/plan_scenario_detail.dart';
import 'package:ba_planner_v7/ui/models/planning_models.dart';
import 'package:ba_planner_v7/ui/pages/planning_page.dart';
import 'package:ba_planner_v7/ui/widgets/plan_flow_order_step.dart';
import 'package:ba_planner_v7/ui/widgets/plan_scenario_detail.dart';
import 'package:ba_planner_v7/ui/widgets/plan_student_grid_popup.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _notes = 'Item_Icon_SkillBook_Gehenna_3';
const _eleph = 'Item_Icon_SecretStone_aru';

Map<String, int?> _targets() => {
  for (final key in planningDocumentTargetKeys) key: null,
  'level': 80,
};

/// 페이즈 [students](페이즈마다 학생 id 목록)로 문서를 만든다. 단계 id = `<학생>-1`.
PlanningDocument _document(List<List<String>> students) => PlanningDocument(
  id: 'scenario',
  name: 'scenario',
  kind: PlanningDocumentKind.scenario,
  phases: [
    for (final (index, ids) in students.indexed)
      PlanningDocumentPhase(
        id: 'p${index + 1}',
        name: '페이즈 이름 ${index + 1}',
        stages: [
          for (final id in ids)
            PlanningDocumentStage(
              id: '$id-1',
              studentId: id,
              name: '1단계',
              targets: _targets(),
            ),
        ],
      ),
  ],
);

Map<String, dynamic> _row(
  String key,
  String category,
  int required,
  int? owned,
  List<String> affected,
) => {
  'resource_key': key,
  'item_id': key == 'credits' ? null : key,
  'display_name': key == 'credits' ? '크레딧' : key,
  'category': category,
  'required': required,
  'owned': owned,
  'shortage': owned == null ? null : (required - owned).clamp(0, required),
  'affected_stage_ids': affected,
};

Map<String, dynamic> _stageResource(
  String key,
  String category,
  int required,
  int owned,
) => {
  'resource_key': key,
  'item_id': key == 'credits' ? null : key,
  'category': category,
  'required': required,
  'owned_at_entry': owned,
  'shortage_at_entry': (required - owned).clamp(0, required),
};

/// 페이즈 3개(P1 아야네 · 아루, P2 시로코, P3 호시노). P2 시로코 노트 30 / 보유 0(부족), 나머지 충분.
/// [bottleneckPhase]가 있으면 그 페이즈 번호의 병목 줄 하나.
PlanDetailData _data({int? bottleneckPhase}) {
  const phases = [
    ['ayane', 'aru'],
    ['shiroko'],
    ['hoshino'],
  ];
  return PlanDetailData.fromProjection(
    document: _document(phases),
    format: (value) => '$value',
    projection: {
      'stage_results': [
        {
          'stage_id': 'ayane-1',
          'phase_id': 'p1',
          'student_id': 'ayane',
          'resources': [_stageResource('credits', 'credits', 1000, 5000)],
        },
        {
          'stage_id': 'aru-1',
          'phase_id': 'p1',
          'student_id': 'aru',
          'resources': const <Object>[],
        },
        {
          'stage_id': 'shiroko-1',
          'phase_id': 'p2',
          'student_id': 'shiroko',
          'resources': [
            _stageResource('credits', 'credits', 500, 4000),
            _stageResource(_notes, 'tech_notes', 30, 0),
          ],
        },
        {
          'stage_id': 'hoshino-1',
          'phase_id': 'p3',
          'student_id': 'hoshino',
          'resources': [_stageResource(_eleph, 'student_eleph', 120, 200)],
        },
      ],
      'phase_results': [
        {
          'phase_id': 'p1',
          'stage_ids': ['ayane-1', 'aru-1'],
          'resources': [
            _row('credits', 'credits', 1000, 5000, ['ayane-1']),
          ],
        },
        {
          'phase_id': 'p2',
          'stage_ids': ['shiroko-1'],
          'resources': [
            _row('credits', 'credits', 500, 4000, ['shiroko-1']),
            _row(_notes, 'tech_notes', 30, 0, ['shiroko-1']),
          ],
        },
        {
          'phase_id': 'p3',
          'stage_ids': ['hoshino-1'],
          'resources': [
            _row(_eleph, 'student_eleph', 120, 200, ['hoshino-1']),
          ],
        },
      ],
      'overall': {
        'cost': {'credits': 1500},
        'resources': [
          _row('credits', 'credits', 1500, 5000, ['ayane-1', 'shiroko-1']),
          _row(_notes, 'tech_notes', 30, 0, ['shiroko-1']),
          _row(_eleph, 'student_eleph', 120, 200, ['hoshino-1']),
        ],
      },
      'bottlenecks': [
        if (bottleneckPhase != null)
          {
            'resource_key': _notes,
            'item_id': _notes,
            'display_name': _notes,
            'category': 'tech_notes',
            'remaining_at_entry': 0,
            'required_at_entry': 30,
            'shortage': 30,
            'phase_id': 'p$bottleneckPhase',
            'phase_number': bottleneckPhase,
            'stage_id': '${phases[bottleneckPhase - 1].first}-1',
            'student_id': phases[bottleneckPhase - 1].first,
            'student_step': 1,
            'stage_name': '1단계',
            'affected_stage_ids': ['${phases[bottleneckPhase - 1].first}-1'],
          },
      ],
    },
  );
}

/// 학생 [count]명이 한 페이즈에 있는 문서(P4 스크롤).
PlanDetailData _crowdData(int count) {
  final ids = [for (var i = 0; i < count; i++) 'student_$i'];
  return PlanDetailData.fromProjection(
    document: _document([ids]),
    format: (value) => '$value',
    projection: {
      'stage_results': [
        for (final id in ids)
          {
            'stage_id': '$id-1',
            'phase_id': 'p1',
            'student_id': id,
            'resources': const <Object>[],
          },
      ],
      'phase_results': [
        {
          'phase_id': 'p1',
          'stage_ids': [for (final id in ids) '$id-1'],
          'resources': [
            _row('credits', 'credits', 100, 5000, ['${ids.first}-1']),
          ],
        },
      ],
      'overall': {
        'cost': {'credits': 100},
        'resources': [
          _row('credits', 'credits', 100, 5000, ['${ids.first}-1']),
        ],
      },
      'bottlenecks': const <Object>[],
    },
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required PlanDetailData data,
  PlanDetailResourceTab tab = PlanDetailResourceTab.bottleneck,
  Size size = const Size(2560, 1392),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomLeft,
          child: SizedBox(
            width: size.width,
            height: size.height - 184 * size.height / 1392,
            child: PlanDetailWorkspace(
              keyPrefix: 'detail',
              animation: const AlwaysStoppedAnimation(1),
              data: data,
              studentName: (id) => '이름 $id',
              menuBuilder: (frame) => const SizedBox.shrink(),
              showComparison: false,
              resourceTab: tab,
              onResourceTab: (_) {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder _prefix(String prefix) => find.byWidgetPredicate((widget) {
  final key = widget.key;
  return key is ValueKey<String> && key.value.startsWith(prefix);
});

PlanFlowOrderArrowPainter _arrow(WidgetTester tester, int phase) =>
    tester
            .widget<CustomPaint>(
              find.byKey(ValueKey('detail-phase-arrow-$phase')),
            )
            .painter!
        as PlanFlowOrderArrowPainter;

/// 키 [key] 안 칩의 오른쪽과 그 칩을 담은 줄(가장 가까운 Row)의 오른쪽.
(double, double) _chipAndRowRight(WidgetTester tester, String key) {
  final chip = find.byKey(ValueKey(key));
  final row = find.ancestor(of: chip, matching: find.byType(Row)).first;
  return (tester.getRect(chip).right, tester.getRect(row).right);
}

Future<TestGesture> _mouse(WidgetTester tester) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(1, 1));
  addTearDown(mouse.removePointer);
  return mouse;
}

final _popup = find.byKey(const ValueKey('plan-student-grid-popup'));

void main() {
  group('P2 페이즈 사이 화살표', () {
    testWidgets('화살표 수 = 페이즈 수 − 1, 첫 병목 페이즈로 들어가는 화살표만 부족 색 4px + 여기서 막힘', (
      tester,
    ) async {
      await _pump(tester, data: _data(bottleneckPhase: 2));
      expect(
        _prefix('detail-phase-arrow-').evaluate().where((element) {
          final key = (element.widget.key! as ValueKey<String>).value;
          return !key.endsWith('-blocked');
        }).length,
        2,
      );
      expect(find.byKey(const ValueKey('detail-phase-arrow-1')), findsNothing);
      final blocked = _arrow(tester, 2);
      expect(blocked.color, AppColors.danger);
      expect(blocked.strokeWidth, 4);
      final plain = _arrow(tester, 3);
      expect(plain.color, planFlowOrderArrowColor);
      expect(plain.strokeWidth, 2);
      final tag = find.byKey(const ValueKey('detail-phase-arrow-2-blocked'));
      expect(tag, findsOneWidget);
      expect(
        find.descendant(of: tag, matching: find.text('여기서 막힘')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('detail-phase-arrow-3-blocked')),
        findsNothing,
      );
      // 화살표는 앞 페이즈 마지막 단계 행과 다음 헤더 사이 틈에 있다.
      final arrow = tester.getRect(
        find.byKey(const ValueKey('detail-phase-arrow-2')),
      );
      final lastStage = tester.getRect(
        find.byKey(const ValueKey('detail-stage-aru-1')),
      );
      final header = tester.getRect(
        find.byKey(const ValueKey('detail-phase-2')),
      );
      expect(arrow.top, greaterThanOrEqualTo(lastStage.bottom - 0.5));
      expect(arrow.bottom, lessThanOrEqualTo(header.top + 0.5));
      expect(tester.takeException(), isNull);
    });

    for (final (label, phase) in [('병목 없음', null), ('첫 페이즈 병목', 1)]) {
      testWidgets('$label이면 강조 0(모두 회색)', (tester) async {
        await _pump(tester, data: _data(bottleneckPhase: phase));
        for (final number in [2, 3]) {
          final painter = _arrow(tester, number);
          expect(painter.color, planFlowOrderArrowColor);
          expect(painter.strokeWidth, 2);
        }
        expect(_prefix('detail-phase-arrow-').evaluate(), hasLength(2));
        expect(find.text('여기서 막힘'), findsNothing);
      });
    }

    testWidgets('스크롤 가장자리 흐림은 그대로 남는다', (tester) async {
      await _pump(tester, data: _data(bottleneckPhase: 2));
      expect(
        find.byKey(const ValueKey('detail-phase-diagonal-fog')),
        findsOneWidget,
      );
    });
  });

  group('P1 · P3 칩 오른쪽 끝', () {
    testWidgets('P1 페이즈 헤더 칩(충분 · 부족 n종) 오른쪽 = 줄 오른쪽', (tester) async {
      await _pump(tester, data: _data(bottleneckPhase: 2));
      for (final phase in [1, 2, 3]) {
        final (chip, row) = _chipAndRowRight(
          tester,
          'detail-phase-$phase-shortage',
        );
        expect(chip, closeTo(row, 0.5), reason: 'P$phase');
      }
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('detail-phase-2-shortage')),
          matching: find.text('부족 1종'),
        ),
        findsOneWidget,
      );
    });

    for (final size in const [Size(2560, 1392), Size(1280, 720)]) {
      testWidgets('P3 페이즈 카드 칩 오른쪽 = 머리 줄 오른쪽 ($size)', (tester) async {
        await _pump(
          tester,
          data: _data(bottleneckPhase: 2),
          tab: PlanDetailResourceTab.byPhase,
          size: size,
        );
        for (final phase in [1, 2]) {
          final (chip, row) = _chipAndRowRight(
            tester,
            'detail-phase-card-$phase-shortage',
          );
          expect(chip, closeTo(row, 0.5), reason: 'P$phase');
        }
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('P4 학생 그리드 팝업', () {
    testWidgets('번호에 올리면 열리고, 팝업으로 옮겨도 유지, 벗어나면 닫힌다', (tester) async {
      await _pump(
        tester,
        data: _data(bottleneckPhase: 2),
        tab: PlanDetailResourceTab.byPhase,
      );
      final number = find.byKey(const ValueKey('detail-phase-card-1-number'));
      final mouse = await _mouse(tester);
      await mouse.moveTo(tester.getCenter(number));
      await tester.pump();
      expect(_popup, findsOneWidget);
      expect(_prefix('plan-student-grid-popup-student-'), findsNWidgets(2));
      expect(
        find.byKey(const ValueKey('plan-student-grid-popup-student-ayane')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _popup, matching: find.text('이름 aru')),
        findsOneWidget,
      );
      expect(find.text('페이즈 1 학생 · 2명'), findsOneWidget);
      final panel = tester.getRect(_popup);
      expect(
        const Rect.fromLTWH(0, 0, 2560, 1392).intersect(panel),
        panel,
        reason: '화면 안',
      );
      // 트리거와 팝업 사이 틈(트리거도 팝업도 아닌 자리)을 지나 팝업으로 간다.
      final trigger = tester.getRect(number);
      await mouse.moveTo(Offset(trigger.right + 4, trigger.center.dy));
      await tester.pump(const Duration(milliseconds: 80));
      await mouse.moveTo(panel.center);
      await tester.pump(const Duration(milliseconds: 400));
      expect(_popup, findsOneWidget);
      // 팝업 밖 빈 자리로 가면 유예 뒤 닫힌다.
      await mouse.moveTo(const Offset(5, 5));
      await tester.pump(kitOverlayHoverExitDelay * 2);
      expect(_popup, findsNothing);
    });

    testWidgets('누르면 고정되고 바깥 누르기 · Esc로 닫힌다', (tester) async {
      await _pump(
        tester,
        data: _data(bottleneckPhase: 2),
        tab: PlanDetailResourceTab.byPhase,
      );
      final number = find.byKey(const ValueKey('detail-phase-card-2-number'));
      await tester.tap(number);
      await tester.pump();
      expect(_popup, findsOneWidget);
      expect(_prefix('plan-student-grid-popup-student-'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(_popup, findsOneWidget, reason: '고정');
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      expect(_popup, findsNothing);

      await tester.tap(number);
      await tester.pump();
      expect(_popup, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(_popup, findsNothing);
    });

    for (final size in const [Size(2560, 1392), Size(1280, 720)]) {
      testWidgets('학생이 많으면 팝업 안에서 스크롤하고 화면 밖으로 넘치지 않는다 ($size)', (
        tester,
      ) async {
        await _pump(
          tester,
          data: _crowdData(150),
          tab: PlanDetailResourceTab.byPhase,
          size: size,
        );
        await tester.tap(
          find.byKey(const ValueKey('detail-phase-card-1-number')),
        );
        await tester.pump();
        final panel = tester.getRect(_popup);
        final screen = Offset.zero & size;
        expect(screen.intersect(panel), panel);
        expect(
          panel.height,
          lessThanOrEqualTo(size.height - planStudentGridPopupMargin * 2 + 0.5),
        );
        final scroll = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byKey(
                  const ValueKey('plan-student-grid-popup-scroll'),
                ),
                matching: find.byType(Scrollable),
              ),
            )
            .position;
        expect(scroll.maxScrollExtent, greaterThan(0));
        expect(tester.takeException(), isNull);
      });
    }

    test('열 쪽: 오른쪽이 모자라면 왼쪽', () {
      const width = 400.0;
      expect(
        planStudentGridPopupSide(
          trigger: const Rect.fromLTWH(100, 100, 40, 30),
          overlayWidth: 1280,
          width: width,
        ),
        KitOverlaySide.right,
      );
      expect(
        planStudentGridPopupSide(
          trigger: const Rect.fromLTWH(1100, 100, 40, 30),
          overlayWidth: 1280,
          width: width,
        ),
        KitOverlaySide.left,
      );
    });
  });

  testWidgets('P6 크레딧 줄 오른쪽 끝 (i): 진입 · 필요 · 종료 뜻', (tester) async {
    await _pump(
      tester,
      data: _data(bottleneckPhase: 2),
      tab: PlanDetailResourceTab.byPhase,
    );
    final info = find.byKey(const ValueKey('detail-phase-card-1-credits-info'));
    expect(info, findsOneWidget);
    expect(tester.widget<InfoPopover>(info).title, '크레딧 진입 · 필요 · 종료');
    expect(
      tester.getRect(info).right,
      closeTo(
        tester
            .getRect(find.byKey(const ValueKey('detail-phase-card-1-credits')))
            .right,
        0.5,
      ),
    );
    await tester.tap(info);
    await tester.pump();
    for (final text in [
      planDetailCreditsEntryInfo,
      planDetailCreditsRequiredInfo,
      planDetailCreditsExitInfo,
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    expect(
      planDetailCreditsEntryInfo,
      startsWith('진입: 이 페이즈를 시작할 때 갖고 있을 크레딧'),
    );
    expect(planDetailCreditsExitInfo, contains('모자라면 0'));
    // 문구가 설명하는 값 = 모델 계산(진입 5000 · 필요 1000 · 종료 = max(0, 진입 − 필요) 4000).
    final credits = _data(bottleneckPhase: 2).phaseResources.first.credits!;
    expect((credits.owned, credits.required, credits.exit), (5000, 1000, 4000));
  });

  testWidgets('P7 전체 탭: 부족 타일만 부족 색 테두리 · 수치 글자', (tester) async {
    await _pump(
      tester,
      data: _data(bottleneckPhase: 2),
      tab: PlanDetailResourceTab.overall,
    );
    SkewBox box(String key) => tester.widget<SkewBox>(
      find.byKey(ValueKey('detail-overall-tile-$key-box')),
    );
    Color? amounts(String key) => tester
        .widget<Text>(find.byKey(ValueKey('detail-overall-tile-$key-amounts')))
        .style
        ?.color;
    expect(box(_notes).border, AppColors.danger);
    expect(box(_notes).borderWidth, 1.5);
    expect(amounts(_notes), AppColors.danger);
    expect(box(_eleph).border, isNull);
    expect(box(_eleph).borderWidth, 0);
    expect(amounts(_eleph), AppColors.textMuted);
  });

  group('계획 홈 넘침 0(기능 검수 Mock)', () {
    for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
      testWidgets('$size 병목 · 페이즈별 · 전체', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final service = MockFeatureReviewScenario();
        addTearDown(service.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: BAPlannerTheme.dark(),
            home: Scaffold(
              body: PlanningPage(service: service, loadRepositoryPlan: true),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('plan-home-view')), findsOneWidget);
        expect(_prefix('plan-home-phase-arrow-'), findsWidgets);
        for (final label in ['페이즈별', '전체', '병목']) {
          await tester.tap(
            find.descendant(
              of: find.byKey(const ValueKey('plan-home-tab')),
              matching: find.text(label),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: label);
        }
      });
    }
  });
}
