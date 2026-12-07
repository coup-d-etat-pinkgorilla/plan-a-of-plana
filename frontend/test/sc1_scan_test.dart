// SC1 스캔(사용자 피드백 2026-11-02 1차 C1~C11, C4 제외).
//
// - C1 스캔 탭 섹션 입장: 셸은 스캔 탭을 옮기지 않고, 왼쪽 레일은 왼쪽 · 가운데는 아래 · 오른쪽은 오른쪽에서 들어오며 반대
//   방향으로 나간다. 애니메이션 끄기면 바로.
// - C2 · C6 왼쪽 사선 `/`(키트 우측 트림, 뒤집기 없음): `scan-detail-switch` · `scan-review-apply` · `scan-item-approve`,
//   섹션 왼쪽 사선과 평행.
// - C3 창 선택 패널이 오른쪽 섹션 안(가운데 고르기 섹션과 겹침 0, 학생 탭에서 열 때도), 취소하면 오른쪽으로 빠지고 안내가
//   오른쪽에서 들어온다. 애니메이션 끄기면 바로.
// - C5 값 카드 = 학생 탭 S3 위젯(두 보기), 바뀐 칸 · 주석 배지.
// - C7 범위 칩이 제목 줄 오른쪽 끝(섹션 오른쪽 위).
// - C8 편집 칸 평행사변형 틀 하나(이중 테두리 0), 목록 두 곳 틀.
// - C9 편집 줄 · C10 보류 · 재검증 · 취소 평행사변형, C11 폐기 · 다음 우측 트림(폐기는 C10 모양이 아님).
// - 1280×720 · 1920×1080 스캔 검토 · 고르기 넘침 0.
// 가짜 시간(pump · pumpAndSettle)만 쓴다.
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_feature_review_scenario.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/app_section.dart';
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/ui/home/connect_target_panel.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_row.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_scrollbar.dart';
import 'package:ba_planner_v7/ui/kit/kit_pressable.dart';
import 'package:ba_planner_v7/ui/kit/section_morph.dart';
import 'package:ba_planner_v7/ui/models/growth_calculator_rules.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:ba_planner_v7/ui/studio/scan_review_studio_layout.dart';
import 'package:ba_planner_v7/ui/studio/scan_studio_layout.dart';
import 'package:ba_planner_v7/ui/widgets/student_section_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_item_review_board_fixture.dart';
import 'fixtures/scan_review_board_fixture.dart';

const _reference = Size(2560, 1392);
const _sizes = [Size(1280, 720), Size(1920, 1080)];

const _target = ScannerTarget(
  id: 'mock-window',
  title: 'Mock Blue Archive',
  status: ScannerTargetStatus.ready,
  foreground: true,
  clientWidth: 2560,
  clientHeight: 1440,
  game: ScannerTargetGame.blueArchive,
);

Finder _key(String key) => find.byKey(ValueKey(key));

Finder _affix(String prefix, String suffix) => find.byWidgetPredicate((widget) {
  final key = widget.key;
  return key is ValueKey<String> &&
      key.value.startsWith(prefix) &&
      key.value.endsWith(suffix);
});

Offset _translation(WidgetTester tester, String key) {
  final storage = tester.widget<Transform>(_key(key).first).transform.storage;
  return Offset(storage[12], storage[13]);
}

Future<MockFeatureReviewScenario> _pumpApp(
  WidgetTester tester,
  Size size, {
  bool reduceMotion = false,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  if (reduceMotion) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  final service = MockFeatureReviewScenario();
  addTearDown(service.dispose);
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  return service;
}

Future<void> _openScanTab(
  WidgetTester tester, {
  bool viaStudents = false,
}) async {
  if (viaStudents) {
    await tester.tap(_key('top-tab-students'));
    await tester.pumpAndSettle();
    await tester.tap(_key('student-open-scan'));
  } else {
    await tester.tap(_key('top-tab-scan'));
  }
  await tester.pumpAndSettle();
}

/// 고르기 화면을 연결된 상태로 연다(오른쪽 = 안내 섹션).
Future<void> _openConnectedPick(WidgetTester tester) async {
  final page = tester.widget<ScanTabPage>(
    find.byType(ScanTabPage, skipOffstage: false),
  );
  page.connectedTarget!.connect(_target);
  await tester.pumpAndSettle();
  await _openScanTab(tester);
  if (_key('scan-detail-switch').evaluate().isEmpty) {
    await tester.tap(_key('scan-pick-student-full'));
    await tester.pumpAndSettle();
  }
}

Future<GlobalKey<ScanReviewBoardHarnessState>> _pumpBoard(
  WidgetTester tester, {
  Size size = _reference,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final key = GlobalKey<ScanReviewBoardHarnessState>();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: ScanReviewBoardHarness(
          key: key,
          actions: FakeScanReviewActions(),
          candidates: scanReviewFixtureCandidates(),
          repositoryRevision: scanReviewFixtureRevision,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return key;
}

Future<void> _pumpItemBoard(
  WidgetTester tester, {
  Size size = _reference,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: ScanItemReviewBoardHarness(actions: FakeScanItemReviewActions()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 첫 학생(노아)을 고치기 화면으로.
Future<void> _startEdit(WidgetTester tester) async {
  await tester.tap(_key('scan-review-fix-c-noa'));
  await tester.pumpAndSettle();
}

/// polygon의 왼쪽 · 오른쪽 변 x(높이 [y]). 위 · 아래 변 끝점을 잇는다.
double _edgeX(List<Offset> points, double y, {required bool left}) {
  final top = points.map((point) => point.dy).reduce((a, b) => a < b ? a : b);
  final bottom = points
      .map((point) => point.dy)
      .reduce((a, b) => a > b ? a : b);
  double pick(double edgeY) {
    final xs = [
      for (final point in points)
        if ((point.dy - edgeY).abs() < 0.5) point.dx,
    ]..sort();
    return left ? xs.first : xs.last;
  }

  final a = pick(top);
  final b = pick(bottom);
  return a + (b - a) * ((y - top) / (bottom - top));
}

/// 캔버스 좌표 polygon을 화면 좌표로(섹션 surface rect가 캔버스 전체다).
List<Offset> _screenPolygon(Rect canvas, List<Offset> points) => [
  for (final point in points) point + canvas.topLeft,
];

/// [key] 위젯 위의 가장 가까운 키트 사선 행 clipper.
DiagonalRowClipper _rowClipper(WidgetTester tester, Finder target) {
  for (final widget in tester.widgetList<ClipPath>(
    find.ancestor(of: target, matching: find.byType(ClipPath)),
  )) {
    final clipper = widget.clipper;
    if (clipper is DiagonalRowClipper) return clipper;
  }
  for (final widget in tester.widgetList<ClipPath>(
    find.descendant(of: target, matching: find.byType(ClipPath)),
  )) {
    final clipper = widget.clipper;
    if (clipper is DiagonalRowClipper) return clipper;
  }
  throw StateError('no diagonal row clipper');
}

/// 왼쪽 변이 `/`인가(위 왼쪽 비고 아래 왼쪽 차 있음) — path 점으로 본다.
void _expectLeftSlash(Path path, Size size) {
  final cut = diagonalCutDepth(size.height);
  expect(
    path.contains(Offset(cut * 0.5, size.height * 0.25)),
    isFalse,
    reason: 'top-left of a `/` edge is outside',
  );
  expect(
    path.contains(Offset(cut * 0.5, size.height * 0.75)),
    isTrue,
    reason: 'bottom-left of a `/` edge is inside',
  );
}

/// 오른쪽 변: [vertical]이면 수직(아래 오른쪽 차 있음), 아니면 `/`(아래 오른쪽 비어 있음). 위 오른쪽은 둘 다 차 있다.
void _expectRightEdge(Path path, Size size, {required bool vertical}) {
  final cut = diagonalCutDepth(size.height);
  final x = size.width - cut * 0.5;
  expect(path.contains(Offset(x, size.height * 0.25)), isTrue);
  expect(path.contains(Offset(x, size.height * 0.75)), vertical);
}

void _expectNoFlip(WidgetTester tester, Finder target) {
  final flips = find.ancestor(
    of: target,
    matching: find.byWidgetPredicate(
      (widget) => widget is Transform && widget.transform.storage[0] < 0,
    ),
  );
  expect(flips, findsNothing);
}

void _expectTrimRightButton(WidgetTester tester, String key) {
  final finder = _key(key);
  final button = tester.widget<RailButton>(finder);
  expect(button.shape, DiagonalRowVariant.trimRight);
  _expectNoFlip(tester, finder);
  final size = tester.getSize(finder);
  final path = _rowClipper(tester, finder).getClip(size);
  _expectLeftSlash(path, size);
  _expectRightEdge(path, size, vertical: true);
}

void main() {
  final scanIndex = AppSection.values.indexOf(AppSection.scan);

  group('C1 scan tab section motion', () {
    testWidgets('sections enter from their own sides, the shell stays', (
      tester,
    ) async {
      await _pumpApp(tester, _reference);
      await tester.tap(_key('top-tab-scan'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final left = _translation(tester, 'scan-section-motion-left');
      final center = _translation(tester, 'scan-section-motion-center');
      final right = _translation(tester, 'scan-section-motion-right');
      expect(left.dx, lessThan(-_reference.width / 2));
      expect(left.dy, closeTo(0, 0.01));
      expect(center.dy, greaterThan(_reference.height / 2));
      expect(center.dx, closeTo(0, 0.01));
      expect(right.dx, greaterThan(_reference.width / 2));
      expect(right.dy, closeTo(0, 0.01));
      // 셸은 스캔 탭을 통째로 옮기지 않는다(독립 연출).
      expect(_translation(tester, 'animated-section-$scanIndex'), Offset.zero);

      // 기다림(앞 탭 당김 · 퇴장) 뒤 들어오는 중: 같은 방향에서 0 쪽으로.
      await tester.pump(const Duration(milliseconds: 420 + 180 - 16));
      final midLeft = _translation(tester, 'scan-section-motion-left');
      final midCenter = _translation(tester, 'scan-section-motion-center');
      final midRight = _translation(tester, 'scan-section-motion-right');
      expect(midLeft.dx, inExclusiveRange(left.dx, 0));
      expect(midCenter.dy, inExclusiveRange(0, center.dy));
      expect(midRight.dx, inExclusiveRange(0, right.dx));

      await tester.pumpAndSettle();
      for (final slot in const ['left', 'center', 'right']) {
        expect(_translation(tester, 'scan-section-motion-$slot'), Offset.zero);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('sections leave the opposite way', (tester) async {
      await _pumpApp(tester, _reference);
      await _openScanTab(tester);
      await tester.tap(_key('top-tab-home'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final left = _translation(tester, 'scan-section-motion-left');
      final center = _translation(tester, 'scan-section-motion-center');
      final right = _translation(tester, 'scan-section-motion-right');
      expect(left.dx, lessThan(0));
      expect(center.dy, greaterThan(0));
      expect(right.dx, greaterThan(0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('opened from the student tab the same way', (tester) async {
      await _pumpApp(tester, _reference);
      await tester.tap(_key('top-tab-students'));
      await tester.pumpAndSettle();
      await tester.tap(_key('student-open-scan'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(_translation(tester, 'scan-section-motion-left').dx, lessThan(0));
      expect(
        _translation(tester, 'scan-section-motion-right').dx,
        greaterThan(0),
      );
      await tester.pumpAndSettle();
      expect(_translation(tester, 'scan-section-motion-right'), Offset.zero);
    });

    testWidgets('reduce motion: at once', (tester) async {
      await _pumpApp(tester, _reference, reduceMotion: true);
      await tester.tap(_key('top-tab-scan'));
      await tester.pump();
      for (final slot in const ['left', 'center', 'right']) {
        expect(_translation(tester, 'scan-section-motion-$slot'), Offset.zero);
      }
      await tester.pumpAndSettle();
      await tester.tap(_key('top-tab-home'));
      await tester.pump();
      expect(
        _translation(tester, 'scan-section-motion-left').dx,
        lessThan(-_reference.width),
      );
      expect(
        _translation(tester, 'scan-section-motion-right').dx,
        greaterThan(_reference.width),
      );
      await tester.pumpAndSettle();
    });
  });

  group('C2 · C6 left edge `/`', () {
    testWidgets('scan-detail-switch: trim right, parallel to the section', (
      tester,
    ) async {
      await _pumpApp(tester, _reference);
      await _openConnectedPick(tester);
      _expectTrimRightButton(tester, 'scan-detail-switch');
      final rect = tester.getRect(_key('scan-detail-switch'));
      final canvas = tester.getRect(_key('scan-detail-surface'));
      final points = _screenPolygon(
        canvas,
        sectionCanvasElementPolygon(
          canvas.size,
          scanSection(scanDetailSectionId),
        ),
      );
      final cut = diagonalCutDepth(rect.height);
      final topGap = rect.left + cut - _edgeX(points, rect.top, left: true);
      final bottomGap = rect.left - _edgeX(points, rect.bottom, left: true);
      expect(topGap, closeTo(bottomGap, 0.5));
    });

    testWidgets('scan-review-apply: trim right, parallel to the section', (
      tester,
    ) async {
      await _pumpBoard(tester);
      _expectTrimRightButton(tester, 'scan-review-apply');
      final rect = tester.getRect(_key('scan-review-apply'));
      final canvas = tester.getRect(_key('scan-review-detail-surface'));
      final points = _screenPolygon(
        canvas,
        sectionCanvasElementPolygon(
          canvas.size,
          scanReviewSection(scanReviewDetailSectionId),
        ),
      );
      final cut = diagonalCutDepth(rect.height);
      final topGap = rect.left + cut - _edgeX(points, rect.top, left: true);
      final bottomGap = rect.left - _edgeX(points, rect.bottom, left: true);
      expect(topGap, closeTo(bottomGap, 0.5));
    });

    testWidgets('scan-item-approve: trim right', (tester) async {
      await _pumpItemBoard(tester);
      _expectTrimRightButton(tester, 'scan-item-approve');
    });
  });

  group('C3 connect panel in the right section', () {
    Future<void> expectNoOverlap(WidgetTester tester) async {
      final panel = tester.getRect(_key('home-connect-panel'));
      final canvas = tester.getRect(_key('scan-pick-surface'));
      final pick = _screenPolygon(
        canvas,
        sectionCanvasElementPolygon(
          canvas.size,
          scanSection(scanPickSectionId),
        ),
      );
      final detail = _screenPolygon(
        canvas,
        sectionCanvasElementPolygon(
          canvas.size,
          scanSection(scanDetailSectionId),
        ),
      );
      final scale = panel.height / ConnectTargetPanel.designSize.height;
      double panelLeft(double y) =>
          panel.left +
          ConnectTargetPanel.cutDepth *
              scale *
              (1 - (y - panel.top) / panel.height);
      for (var step = 0; step <= 4; step++) {
        final y = panel.top + panel.height * step / 4;
        expect(
          panelLeft(y),
          greaterThanOrEqualTo(_edgeX(pick, y, left: false)),
          reason: 'panel left edge vs pick section right edge at $y',
        );
        expect(
          panelLeft(y),
          closeTo(_edgeX(detail, y, left: true), 1),
          reason: 'panel left edge lies on the right section edge at $y',
        );
      }
      expect(panel.right, closeTo(canvas.right, 0.5));
    }

    for (final viaStudents in const [false, true]) {
      for (final size in const [_reference, Size(1920, 1080)]) {
        testWidgets('no overlap (students=$viaStudents, $size)', (
          tester,
        ) async {
          await _pumpApp(tester, size);
          await _openScanTab(tester, viaStudents: viaStudents);
          expect(_key('home-connect-panel'), findsOneWidget);
          await expectNoOverlap(tester);
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('cancel: the panel leaves right, the guide comes from right', (
      tester,
    ) async {
      await _pumpApp(tester, _reference);
      await _openScanTab(tester, viaStudents: true);
      final start = tester.getRect(_key('home-connect-panel')).left;
      await tester.tap(_key('home-connect-panel-cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(
        tester.getRect(_key('home-connect-panel')).left,
        greaterThan(start),
      );
      expect(_key('scan-detail-surface'), findsNothing);
      await tester.pump(const Duration(milliseconds: 360));
      expect(_key('home-connect-panel'), findsNothing);
      expect(_key('scan-detail-surface'), findsOneWidget);
      final entering = _translation(tester, 'scan-right-slot-motion');
      expect(entering.dx, greaterThan(0));
      await tester.pumpAndSettle();
      expect(_translation(tester, 'scan-right-slot-motion'), Offset.zero);
      expect(_key('home-connect-panel'), findsNothing);

      // 다시 열면 반대로(안내가 빠지고 패널이 오른쪽에서 들어온다).
      await tester.tap(_key('scan-reselect-target'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(_translation(tester, 'scan-right-slot-motion').dx, greaterThan(0));
      expect(_key('scan-detail-surface'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(_key('home-connect-panel'), findsOneWidget);
      await expectNoOverlap(tester);
    });

    testWidgets('reduce motion: cancel at once', (tester) async {
      await _pumpApp(tester, _reference, reduceMotion: true);
      await _openScanTab(tester);
      await tester.tap(_key('home-connect-panel-cancel'));
      await tester.pump();
      expect(_key('home-connect-panel'), findsNothing);
      expect(_key('scan-detail-surface'), findsOneWidget);
      expect(_translation(tester, 'scan-right-slot-motion'), Offset.zero);
    });
  });

  group('C5 value card = student tab S3', () {
    testWidgets('scanned and current views use the S3 widgets', (tester) async {
      await _pumpBoard(tester);
      final scanned = _key('scan-review-value-card-scanned');
      expect(scanned, findsOneWidget);
      final indicators = tester.widget<StudentStatusIndicators>(
        find.descendant(
          of: scanned,
          matching: find.byType(StudentStatusIndicators),
        ),
      );
      expect(indicators.values?['level'], 90);
      expect(
        indicators.changedRows,
        containsAll({GrowthCalculatorRow.level, GrowthCalculatorRow.exSkill}),
      );
      final foundation = tester
          .widgetList<CustomPaint>(
            find.descendant(of: scanned, matching: find.byType(CustomPaint)),
          )
          .map((paint) => paint.painter)
          .whereType<StudentSectionFoundationPainter>()
          .single;
      expect(foundation.sectionIds, {'element-3'});
      expect(
        tester
            .widgetList<CustomPaint>(
              find.descendant(of: scanned, matching: find.byType(CustomPaint)),
            )
            .map((paint) => paint.painter)
            .whereType<StudentGridCardOverlayPainter>(),
        hasLength(1),
      );
      // 주석 배지는 칸 오른쪽 위, 카드 안.
      final card = tester.getRect(_key('scan-review-card'));
      for (final key in const [
        'scan-review-note-level',
        'scan-review-note-skill',
        'scan-review-flag-weapon',
      ]) {
        final rect = tester.getRect(_key(key));
        expect(card.inflate(12).contains(rect.center), isTrue, reason: key);
      }
      expect(find.text('이전 85'), findsOneWidget);
      expect(find.text('EX 스킬 이전 3'), findsOneWidget);

      await tester.tap(find.text('현재 확정값'));
      await tester.pumpAndSettle();
      final current = _key('scan-review-value-card-current');
      final currentIndicators = tester.widget<StudentStatusIndicators>(
        find.descendant(
          of: current,
          matching: find.byType(StudentStatusIndicators),
        ),
      );
      expect(currentIndicators.values?['level'], 85);
      expect(currentIndicators.changedRows, isEmpty);
      expect(_key('scan-review-note-level'), findsNothing);
      expect(_key('scan-review-flag-weapon'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('C7 scope chip', () {
    testWidgets('sits at the right end of the title row', (tester) async {
      await _pumpBoard(tester);
      final chip = tester.getRect(_key('scan-review-scope'));
      final canvas = tester.getRect(_key('scan-review-list-surface'));
      final points = _screenPolygon(
        canvas,
        sectionCanvasElementPolygon(
          canvas.size,
          scanReviewSection(scanReviewListSectionId),
        ),
      );
      final top = points
          .map((point) => point.dy)
          .reduce((a, b) => a < b ? a : b);
      final topRight = points
          .where((point) => (point.dy - top).abs() < 0.5)
          .map((point) => point.dx)
          .reduce((a, b) => a > b ? a : b);
      expect(
        chip.right,
        closeTo(topRight - ScanReviewMetrics.titleRightInset, 0.5),
      );
      final titleTop = top + ScanReviewMetrics.titleTop;
      expect(chip.top, greaterThanOrEqualTo(titleTop - 0.5));
      expect(
        chip.bottom,
        lessThanOrEqualTo(titleTop + ScanReviewMetrics.titleHeight + 0.5),
      );
    });
  });

  group('C8 scrollbar frames', () {
    testWidgets('edit list: one parallelogram frame, no row boxes', (
      tester,
    ) async {
      await _pumpBoard(tester);
      await _startEdit(tester);
      expect(
        _key('scan-review-edit-c-noa-diagonal-scrollbar-frame'),
        findsOneWidget,
      );
      expect(_key('scan-review-edit-c-noa-fog-frame-clip'), findsOneWidget);
      final card = _key('scan-review-card');
      final frames = tester
          .widgetList<CustomPaint>(
            find.descendant(of: card, matching: find.byType(CustomPaint)),
          )
          .map((paint) => paint.painter)
          .whereType<DiagonalScrollbarFramePainter>()
          .toList();
      expect(frames, hasLength(1));
      expect(frames.single.frame, DiagonalScrollbarFrame.parallelogram);
      // 이중 테두리 0: 예전 줄 상자(둥근 DecoratedBox)가 없다.
      final boxes = tester
          .widgetList<DecoratedBox>(
            find.descendant(of: card, matching: find.byType(DecoratedBox)),
          )
          .where(
            (box) =>
                box.decoration is BoxDecoration &&
                ((box.decoration as BoxDecoration).border != null ||
                    (box.decoration as BoxDecoration).borderRadius != null),
          );
      expect(boxes, isEmpty);
    });

    testWidgets('student and item lists have the frame', (tester) async {
      await _pumpBoard(tester);
      expect(
        _affix('scan-review-list-', '-diagonal-scrollbar-frame'),
        findsOneWidget,
      );
      await _pumpItemBoard(tester);
      expect(
        _affix('scan-item-list-', '-diagonal-scrollbar-frame'),
        findsOneWidget,
      );
    });
  });

  group('C9 · C10 · C11 shapes', () {
    testWidgets('edit rows are kit parallelograms', (tester) async {
      await _pumpBoard(tester);
      await _startEdit(tester);
      final slot = _key('scan-review-edit-c-noa-row-0');
      final row = tester.widget<DiagonalRow>(
        find.descendant(of: slot, matching: find.byType(DiagonalRow)),
      );
      expect(row.variant, DiagonalRowVariant.row);
      final size = tester.getSize(slot);
      final path = _rowClipper(
        tester,
        find.descendant(of: slot, matching: find.byType(DiagonalRow)),
      ).getClip(size);
      _expectLeftSlash(path, size);
      _expectRightEdge(path, size, vertical: false);
    });

    void expectShape(
      WidgetTester tester,
      String key,
      DiagonalRowVariant shape,
    ) {
      final finder = _key(key);
      expect(tester.widget(finder), isA<KitPressable>(), reason: key);
      final clipper = _rowClipper(tester, finder);
      expect(clipper.variant, shape, reason: key);
      final size = tester.getSize(finder);
      final path = clipper.getClip(size);
      _expectLeftSlash(path, size);
      _expectRightEdge(
        path,
        size,
        vertical: shape == DiagonalRowVariant.trimRight,
      );
    }

    testWidgets('C10 parallelograms · C11 trim right', (tester) async {
      await _pumpBoard(tester);
      expectShape(tester, 'scan-review-detail-hold', DiagonalRowVariant.row);
      expectShape(tester, 'scan-review-discard', DiagonalRowVariant.trimRight);
      expectShape(tester, 'scan-review-next', DiagonalRowVariant.trimRight);
      // 폐기는 C10 평행사변형이 아니다.
      expect(
        _rowClipper(tester, _key('scan-review-discard')).variant,
        isNot(DiagonalRowVariant.row),
      );
      await _startEdit(tester);
      expectShape(tester, 'scan-review-revalidate', DiagonalRowVariant.row);
      expectShape(tester, 'scan-review-edit-cancel', DiagonalRowVariant.row);
      expectShape(tester, 'scan-review-discard', DiagonalRowVariant.trimRight);
    });

    testWidgets('buttons still act', (tester) async {
      final board = await _pumpBoard(tester);
      expect(find.text('노아 · 학생 정보'), findsOneWidget);
      await tester.tap(_key('scan-review-next'));
      await tester.pumpAndSettle();
      expect(find.text('오토기 · 학생 정보'), findsOneWidget);
      await _startEditOf(tester, 'c-otogi');
      await tester.tap(_key('scan-review-edit-cancel'));
      await tester.pumpAndSettle();
      expect(_key('scan-review-value-card-scanned'), findsOneWidget);
      expect(board.currentState, isNotNull);
    });
  });

  group('overflow', () {
    for (final size in _sizes) {
      testWidgets('scan review boards $size', (tester) async {
        await _pumpBoard(tester, size: size);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('현재 확정값'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await _startEdit(tester);
        expect(tester.takeException(), isNull);
        await _pumpItemBoard(tester, size: size);
        expect(tester.takeException(), isNull);
      });

      testWidgets('scan pick with panel and after cancel $size', (
        tester,
      ) async {
        await _pumpApp(tester, size);
        await _openScanTab(tester, viaStudents: true);
        expect(tester.takeException(), isNull);
        await tester.tap(_key('home-connect-panel-cancel'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });
}

Future<void> _startEditOf(WidgetTester tester, String id) async {
  await tester.tap(_key('scan-review-fix-$id'));
  await tester.pumpAndSettle();
}
