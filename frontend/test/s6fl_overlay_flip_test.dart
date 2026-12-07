// S6FL ②(XB S6-F 실기 2026-11-05 00:26 — 근거 (i) 팝오버가 화면 아래로 넘침): 공용 아래 열림(`KitOverlaySide.below`)은
// (a) 아래에 들어가면 예전과 같은 자리, (b) 아니고 위에 들어가면 위로 뒤집기(꼬리는 패널 아래), (c) 둘 다 아니면 남는 높이가
// 큰 쪽에 그 높이로 열고 내용을 세로 스크롤한다(사용자 결정 2026-11-05). 옆 열림은 그대로.
// 실제 시간 대기 0(오버레이에 애니메이션 없음, pump만).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/info_popover.dart';
import 'package:ba_planner_v7/ui/kit/kit_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

const _bounds = Rect.fromLTWH(100, 50, 600, 400);
const _panel = Size(330, 120);
const _placement = KitOverlayPlacement.below(outset: 7, tailInset: 14);

KitOverlayLayout _layout(
  Rect trigger, {
  Size panel = _panel,
  KitOverlayPlacement placement = _placement,
}) => layoutKitOverlay(
  placement: placement,
  trigger: trigger,
  bounds: _bounds,
  panel: panel,
);

/// 패널 · 꼬리가 [bounds] 안(오차 1e-9)인지.
void _expectInside(Rect rect, Rect bounds) {
  expect(rect.left, greaterThanOrEqualTo(bounds.left - 1e-9));
  expect(rect.top, greaterThanOrEqualTo(bounds.top - 1e-9));
  expect(rect.right, lessThanOrEqualTo(bounds.right + 1e-9));
  expect(rect.bottom, lessThanOrEqualTo(bounds.bottom + 1e-9));
}

Finder _key(String key) => find.byKey(ValueKey(key));

// ---- 검토 판(S6F fixture 재사용) ------------------------------------------------

const _fixturePath = '../contracts/fixtures/student-reconciliation-v1.json';

Map<String, dynamic> _case(String name) => jsonDecode(
  jsonEncode(
    (jsonDecode(File(_fixturePath).readAsStringSync()) as List).firstWhere(
      (item) => (item as Map)['case'] == name,
    ),
  ),
)['reconciliation'];

ScannerCandidate _mika(Map<String, dynamic> reconciliation) => ScannerCandidate(
  id: 'candidate-mika',
  sessionId: 'review-session',
  generation: 1,
  revision: 1,
  kind: ScannerKind.student,
  payload: {
    'version': 1,
    'student_id': 'mika',
    'values': {...scanReviewFixtureBase(), 'level': 88},
    'reconciliation': reconciliation,
  },
  evidence: [
    ScannerFieldEvidence(
      field: 'student_stat_validation',
      status: 'suspicious',
      source: 'student_stats_v1',
      confidence: 1,
      details: {
        'expected': {'MaxHP': 52480},
        'observed': {'MaxHP': 52480},
        'delta': {'MaxHP': 0},
        'relationship_contributions': [
          {'kind': 'self', 'schaledb_id': 10059, 'student_id': 'mika'},
          {
            'kind': 'alternate',
            'schaledb_id': 10122,
            'student_id': 'mika_swimsuit',
            'display_name': '미카(수영복)',
            'ownership': 'unknown',
            'rank': null,
          },
        ],
      },
    ),
  ],
  reviewRequired: true,
  approved: false,
);

Future<void> _pumpBoard(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: ScanReviewBoardHarness(
          key: UniqueKey(),
          actions: FakeScanReviewActions(),
          candidates: [_mika(_case('saturated-interval'))],
          currentStudents: {
            'mika': ConfirmedStudentState.fromValues(
              'mika',
              scanReviewFixtureBase(),
            ),
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

// ---- 화면 아래쪽 (i) ------------------------------------------------------------

/// [size] 화면의 아래 [bottom] 자리에 (i) 하나. [items]가 본문 목록이다.
Future<void> _pumpInfo(
  WidgetTester tester, {
  required Size size,
  required double bottom,
  required List<String> items,
  double top = double.nan,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: Stack(
          children: [
            Positioned(
              left: 40,
              top: top.isNaN ? null : top,
              bottom: top.isNaN ? bottom : null,
              child: InfoPopover(
                key: const ValueKey('s6fl-info'),
                label: '시험',
                title: '시험 근거',
                children: [InfoPopoverList(items)],
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _open(WidgetTester tester, Finder trigger) async {
  await tester.tap(trigger);
  await tester.pump();
  await tester.pump();
}

Rect _panelRect(WidgetTester tester) =>
    tester.getRect(find.byType(KitOverlayPanel));

Rect _tailRect(WidgetTester tester) =>
    tester.getRect(find.byType(KitOverlayTail));

void main() {
  group('layoutKitOverlay 아래 열림(순수 계산)', () {
    test('(a) 아래에 들어가면 예전 식 그대로(같은 Rect · 꼬리)', () {
      // 예전 계산: top = 트리거 아래 + 10, 꼬리 top − 6, 왼쪽 = 트리거 왼쪽 − 7, 꼬리 왼쪽 + 14.
      // 둘째는 아래 끝에 딱 맞음(320 + 10 + 120 = 450 = 경계 아래).
      for (final trigger in const [
        Rect.fromLTWH(140, 90, 24, 24),
        Rect.fromLTWH(140, 296, 24, 24),
      ]) {
        final layout = _layout(trigger);
        expect(layout.above, isFalse);
        expect(
          layout.panel,
          Rect.fromLTWH(133, trigger.bottom + 10, _panel.width, _panel.height),
        );
        expect(layout.tail, Offset(147, trigger.bottom + 10 - 6));
        expect(layout.align, KitOverlayAlign.start);
      }
      expect(_layout(const Rect.fromLTWH(140, 296, 24, 24)).panel.bottom, 450);
    });

    test('(b) 아래 안 들어가고 위 들어가면 뒤집는다(꼬리 아래쪽 · 패널 bounds 안)', () {
      const trigger = Rect.fromLTWH(140, 380, 24, 24);
      final layout = _layout(trigger);
      expect(layout.above, isTrue);
      // 패널 아래 = 트리거 위 − 10.
      expect(layout.panel, const Rect.fromLTWH(133, 250, 330, 120));
      _expectInside(layout.panel, _bounds);
      // 꼬리 상자(11×11)는 패널 아래로 6 나온다(아래 열림의 거울). 가로는 (a)와 같다.
      expect(layout.tail, const Offset(147, 365));
      expect(layout.tail.dy + kitOverlayTailSize, layout.panel.bottom + 6);
      expect(
        layout.tail.dy + kitOverlayTailSize,
        lessThanOrEqualTo(trigger.top),
      );
    });

    test('(c) 둘 다 안 들어가면 넓은 쪽 · 그 높이(bounds 안 · 높이 ≤ bounds)', () {
      const tall = Size(330, 300);
      // 아래가 넓다: 아래 남는 높이 450 − 234 = 216, 위 190 − 50 = 140.
      final below = _layout(const Rect.fromLTWH(140, 200, 24, 24), panel: tall);
      expect(below.above, isFalse);
      expect(below.panel, const Rect.fromLTWH(133, 234, 330, 216));
      expect(below.tail, const Offset(147, 228));
      _expectInside(below.panel, _bounds);
      // 위가 넓다: 아래 450 − 294 = 156, 위 250 − 50 = 200.
      final above = _layout(const Rect.fromLTWH(140, 260, 24, 24), panel: tall);
      expect(above.above, isTrue);
      expect(above.panel, const Rect.fromLTWH(133, 50, 330, 200));
      expect(above.tail, const Offset(147, 245));
      _expectInside(above.panel, _bounds);
      // bounds보다 큰 패널도 bounds 높이를 넘지 않는다.
      final huge = _layout(
        const Rect.fromLTWH(140, 20, 24, 24),
        panel: const Size(330, 900),
      );
      _expectInside(huge.panel, _bounds);
      expect(huge.panel.height, lessThanOrEqualTo(_bounds.height));
      // 트리거가 bounds 아래에 있어도 패널은 bounds 안이다.
      final out = _layout(const Rect.fromLTWH(140, 480, 24, 24), panel: tall);
      expect(out.above, isTrue);
      _expectInside(out.panel, _bounds);
    });

    test('가로 밀기 · 정렬은 뒤집혀도 예전 그대로', () {
      const low = 380.0;
      // 오른쪽 끝의 왼쪽 정렬: 패널 오른쪽 = 경계, 꼬리는 원래 자리(트리거 왼쪽 − 7 + 14).
      final pushed = _layout(const Rect.fromLTWH(600, low, 24, 24));
      expect(pushed.above, isTrue);
      expect(pushed.panel.right, closeTo(_bounds.right, 1e-9));
      expect(pushed.panel.left, closeTo(370, 1e-9));
      expect(pushed.tail.dx, closeTo(607, 1e-9));
      // auto는 오른쪽 정렬을 고른다.
      final auto = _layout(
        const Rect.fromLTWH(600, low, 24, 24),
        placement: const KitOverlayPlacement.below(
          align: KitOverlayAlign.auto,
          outset: 7,
          tailInset: 14,
        ),
      );
      expect(auto.align, KitOverlayAlign.end);
      expect(auto.panel.left, closeTo(301, 1e-9));
      // 경계보다 넓은 패널은 왼쪽에 붙는다.
      final wide = layoutKitOverlay(
        placement: const KitOverlayPlacement.below(),
        trigger: const Rect.fromLTWH(300, low, 24, 24),
        bounds: const Rect.fromLTWH(100, 50, 200, 400),
        panel: _panel,
      );
      expect(wide.panel.left, closeTo(100, 1e-9));
      expect(wide.above, isTrue);
    });

    test('옆 열림은 바뀌지 않는다(뒤집기 0)', () {
      final right = layoutKitOverlay(
        placement: const KitOverlayPlacement.right(gap: 14, crossOffset: -12),
        trigger: const Rect.fromLTWH(200, 420, 380, 46),
        bounds: _bounds,
        panel: _panel,
      );
      expect(right.above, isFalse);
      expect(right.panel, const Rect.fromLTWH(594, 330, 330, 120));
    });
  });

  group('위젯', () {
    testWidgets('화면 위쪽 (i)는 예전처럼 아래로 연다 · 스크롤로 감싸지 않는다', (tester) async {
      await _pumpInfo(
        tester,
        size: const Size(800, 600),
        bottom: 0,
        top: 40,
        items: const ['한 줄', '두 줄'],
      );
      await _open(tester, _key('s6fl-info'));
      final trigger = tester.getRect(_key('s6fl-info'));
      final panel = _panelRect(tester);
      expect(panel.top, closeTo(trigger.bottom + 10, 1e-6));
      expect(panel.left, closeTo(trigger.left - 7, 1e-6));
      expect(_tailRect(tester).center.dy, lessThan(panel.top + 1));
      expect(_key('kit-overlay-panel-scroll'), findsNothing);
      expect(find.byType(SingleChildScrollView), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('화면 아래쪽 (i)는 위로 뒤집혀 화면 안에 열린다 · Esc로 닫힌다', (tester) async {
      await _pumpInfo(
        tester,
        size: const Size(800, 600),
        bottom: 12,
        items: const ['정의역: 0 ~ 100', '해 개수: —', '관측 23개 · 방정식 0개', '허용오차 0'],
      );
      await _open(tester, _key('s6fl-info'));
      final trigger = tester.getRect(_key('s6fl-info'));
      final panel = _panelRect(tester);
      _expectInside(panel, Offset.zero & const Size(800, 600));
      expect(panel.bottom, closeTo(trigger.top - 10, 1e-6));
      // 꼬리는 패널 아래 가장자리에서 트리거 쪽으로 나온다.
      final tail = _tailRect(tester);
      expect(tail.center.dy, greaterThan(panel.bottom - 1));
      expect(tail.bottom, lessThanOrEqualTo(trigger.top));
      expect(_key('kit-overlay-panel-scroll'), findsNothing);
      // 접근성 이름 · 닫기는 그대로.
      final semantics = tester.ensureSemantics();
      await tester.pump();
      expect(find.bySemanticsLabel('시험 도움말'), findsOneWidget);
      semantics.dispose();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(KitOverlayPanel), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('긴 내용: 화면 안 · 높이 ≤ 화면, 스크롤로 끝 줄까지 닿는다', (tester) async {
      final items = [for (var i = 1; i <= 60; i++) '근거 줄 $i'];
      await _pumpInfo(
        tester,
        size: const Size(800, 600),
        bottom: 260,
        items: items,
      );
      await _open(tester, _key('s6fl-info'));
      final screen = Offset.zero & const Size(800, 600);
      final panel = _panelRect(tester);
      _expectInside(panel, screen);
      expect(panel.height, lessThanOrEqualTo(600));
      expect(_key('kit-overlay-panel-scroll'), findsOneWidget);
      // 트리거를 덮지 않는다(넓은 쪽에 연다).
      final trigger = tester.getRect(_key('s6fl-info'));
      expect(panel.overlaps(trigger), isFalse);
      expect(tester.takeException(), isNull);

      final last = find.text('근거 줄 60');
      expect(tester.getRect(last).top, greaterThan(panel.bottom));
      await tester.drag(
        _key('kit-overlay-panel-scroll'),
        const Offset(0, -5000),
      );
      await tester.pump();
      final lastRect = tester.getRect(last);
      expect(lastRect.bottom, lessThanOrEqualTo(_panelRect(tester).bottom));
      expect(lastRect.top, greaterThanOrEqualTo(_panelRect(tester).top));
      _expectInside(_panelRect(tester), screen);
      expect(tester.takeException(), isNull);
    });

    testWidgets('근거 (i)가 든 검토 판: 낮은 창에서 열어도 패널이 화면 안', (tester) async {
      for (final size in const [Size(1280, 720), Size(1600, 640)]) {
        await _pumpBoard(tester, size);
        final receipt = _key(
          'scan-reconciliation-receipt-relationship_ranks.10122',
        );
        expect(receipt, findsOneWidget);
        await _open(tester, receipt);
        expect(find.text('후보 값: 50 ~ 100'), findsOneWidget);
        final panel = _panelRect(tester);
        _expectInside(panel, Offset.zero & size);
        // 이 두 창 크기에서 (i)는 화면 아래쪽이라 아래에 안 들어가 위로 뒤집힌다(실기 관찰 자리).
        expect(
          panel.bottom,
          closeTo(tester.getRect(receipt).top - 10, 1e-6),
          reason: '$size',
        );
        expect(
          panel.overlaps(tester.getRect(receipt)),
          isFalse,
          reason: '$size',
        );
        expect(tester.takeException(), isNull);
      }
    });
  });
}
