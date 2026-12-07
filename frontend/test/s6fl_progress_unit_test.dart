// S6FL ①(XB S6-F 실기 2026-11-05 00:26): 학생 1명 스캔(single)의 progress는 학생 수가 아니라 backend 단계 4개
// (capture · identify · basic_fields · equipment_fields)다. single이면 큰 수치 분모 · 레일 첫 행 · `지금까지`를 `단계`로
// 쓰고 남은 시간을 그리지 않는다. 전체 스캔(full)은 `명` · 남은 시간 그대로. 막대 비율 · % 는 그대로.
// 시각은 컨트롤러 `now` 가짜 시계, 타이머는 위젯 시험의 가짜 시간이다(실제 시간 대기 0).
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/skew_bar.dart';
import 'package:ba_planner_v7/ui/scan/scan_run_logic.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

const _ready = ScannerTarget(
  id: 'mock-window',
  title: 'Mock Blue Archive',
  status: ScannerTargetStatus.ready,
  foreground: true,
  clientWidth: 2560,
  clientHeight: 1440,
  game: ScannerTargetGame.blueArchive,
);

/// 세션 시작만 받고 진행 이벤트는 시험이 낸다(FB-10 고정 범위 키만).
class _HeldService extends MockAppService with F3dScannedHistory {
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<String> calls = [];
  ScannerSession? lastSession;
  var _sequence = 0;

  @override
  Stream<ScannerEvent> get scannerEvents => events.stream;

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async {
    calls.add('start:${kind.name}:${studentScanMode.name}');
    return lastSession = ScannerSession(
      id: 's6fl-session',
      generation: 1,
      kind: kind,
      studentScanMode: studentScanMode,
    );
  }

  /// backend `student_matcher_adapter`의 단일 스캔 progress 꼴(`progress(i, 4, "scanner.student.<단계>")`).
  void progress(int? current, int? total, {String key = 'scanner.student'}) {
    final session = lastSession!;
    events.add(
      ScannerEvent(
        sessionId: session.id,
        generation: session.generation,
        sequence: ++_sequence,
        kind: session.kind,
        eventKind: ScannerEventKind.progress,
        payload: {'current': current, 'total': total, 'message_key': key},
      ),
    );
  }

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

Finder _key(String key) => find.byKey(ValueKey(key));

String? _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data;

ScanTabPage _tab(WidgetTester tester) =>
    tester.widget<ScanTabPage>(find.byType(ScanTabPage, skipOffstage: false));

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}

Finder _soFar(String text) =>
    find.descendant(of: _key('scan-run-so-far'), matching: find.text(text));

/// 셸을 띄우고 창을 연결해 스캔 탭에서 [mode]로 학생 스캔을 시작한다.
Future<ScanSessionController> _start(
  WidgetTester tester,
  _HeldService service,
  StudentScanMode mode,
) async {
  await tester.binding.setSurfaceSize(const Size(2560, 1392));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  _tab(tester).connectedTarget!.connect(_ready);
  await tester.pumpAndSettle();
  await tester.tap(_key('top-tab-scan'));
  await tester.pumpAndSettle();
  final controller = _tab(tester).controller;
  controller.pickStudent(mode);
  await tester.pumpAndSettle();
  await tester.tap(_key('scan-pick-start'));
  await _settle(tester);
  expect(controller.stage, ScanSessionStage.running);
  expect(service.calls, ['start:student:${mode.name}']);
  return controller;
}

/// 시작 시각에서 [elapsed]가 지난 가짜 시계.
void _clock(ScanSessionController controller, Duration elapsed) {
  final startedAt = controller.recentDetail(controller.session!)!.startedAt;
  controller.now = () => startedAt.add(elapsed);
}

void main() {
  group('진행 단위 규칙(scan_run_logic 한 곳)', () {
    test('single = 단계, full = 명', () {
      expect(scanRunProgressUnit(StudentScanMode.single), '단계');
      expect(scanRunProgressUnit(StudentScanMode.full), '명');
      expect(scanRunCountText(2, 4, StudentScanMode.single), '2 / 4단계');
      expect(scanRunCountText(2, null, StudentScanMode.single), '2단계');
      expect(scanRunCountText(null, 4, StudentScanMode.single), '—');
      expect(scanRunCountText(34, 128, StudentScanMode.full), '34 / 128명');
      expect(scanRunCountText(35, null, StudentScanMode.full), '35명');
    });

    test('single: 분모 `/ 4단계` · `지금까지 · 2단계` · 남은 시간 없음 · 막대 · % 그대로', () {
      const single = ScanRunNumbers(
        current: 2,
        total: 4,
        mode: StudentScanMode.single,
      );
      final start = DateTime(2026, 11, 5, 1);
      expect(single.unit, '단계');
      expect(single.totalText, '/ 4단계');
      expect(single.soFarText, '지금까지 · 2단계');
      expect(single.fraction, closeTo(0.5, 1e-9));
      expect(single.percentText, '50%');
      expect(
        single.remaining(
          startedAt: start,
          now: start.add(const Duration(seconds: 20)),
        ),
        isNull,
      );
      const unknown = ScanRunNumbers(
        current: 2,
        total: null,
        mode: StudentScanMode.single,
      );
      expect(unknown.totalText, isNull);
      expect(unknown.soFarText, '지금까지 · 2단계');
      const none = ScanRunNumbers(
        current: null,
        total: 4,
        mode: StudentScanMode.single,
      );
      expect(none.soFarText, '지금까지 · —');
    });

    test('full(기본값): `/ 128명` · `지금까지 · 34명` · 남은 시간 그대로', () {
      const full = ScanRunNumbers(current: 34, total: 128);
      expect(full.mode, StudentScanMode.full);
      expect(full.totalText, '/ 128명');
      expect(full.soFarText, '지금까지 · 34명');
      final start = DateTime(2026, 10, 4, 12);
      final remaining = full.remaining(
        startedAt: start,
        now: start.add(const Duration(seconds: 130)),
      );
      expect(scanRemainingText(remaining!), '남은 시간 약 6분');
    });
  });

  group('진행 화면', () {
    testWidgets('single: `2 / 4단계` · 레일 `2 / 4단계` · 남은 시간 없음', (tester) async {
      final service = _HeldService();
      addTearDown(service.dispose);
      final controller = await _start(tester, service, StudentScanMode.single);
      expect(_text(tester, 'scan-recent-row-live-title'), '학생 1명 · 진행 중');
      expect(_text(tester, 'scan-recent-row-live-count'), '—');
      expect(_soFar('지금까지 · —'), findsOneWidget);

      _clock(controller, const Duration(seconds: 20));
      service.progress(2, 4, key: 'scanner.student.basic_fields');
      await _settle(tester);
      expect(_text(tester, 'scan-run-current'), '2');
      expect(_text(tester, 'scan-run-total'), '/ 4단계');
      expect(_text(tester, 'scan-run-percent'), '50%');
      expect(_key('scan-run-remaining'), findsNothing);
      expect(
        tester.widget<SkewBar>(_key('scan-run-bar')).fraction,
        closeTo(0.5, 1e-9),
      );
      expect(_soFar('지금까지 · 2단계'), findsOneWidget);
      expect(_text(tester, 'scan-recent-row-live-count'), '2 / 4단계');
      // 머리글 칩은 단위 없이 그대로.
      expect(_text(tester, 'scan-run-chip-sample-label'), '학생 스캔 2 / 4');
      expect(find.textContaining('4명'), findsNothing);
      expect(find.textContaining('남은 시간'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('single total null: `2단계`, 분모 · % · 남은 시간 없음', (tester) async {
      final service = _HeldService();
      addTearDown(service.dispose);
      final controller = await _start(tester, service, StudentScanMode.single);
      _clock(controller, const Duration(seconds: 20));
      service.progress(2, null);
      await _settle(tester);
      expect(_text(tester, 'scan-run-current'), '2');
      expect(_key('scan-run-total'), findsNothing);
      expect(_key('scan-run-percent'), findsNothing);
      expect(_key('scan-run-remaining'), findsNothing);
      expect(tester.widget<SkewBar>(_key('scan-run-bar')).fraction, isNull);
      expect(_text(tester, 'scan-recent-row-live-count'), '2단계');
      expect(_soFar('지금까지 · 2단계'), findsOneWidget);
    });

    testWidgets('full: `/ 128명` · 레일 `34 / 128명` · 남은 시간 그대로', (tester) async {
      final service = _HeldService();
      addTearDown(service.dispose);
      final controller = await _start(tester, service, StudentScanMode.full);
      _clock(controller, const Duration(seconds: 130));
      service.progress(34, 128, key: 'scanner.student.complete');
      await _settle(tester);
      expect(_text(tester, 'scan-recent-row-live-title'), '학생 전체 · 진행 중');
      expect(_text(tester, 'scan-run-total'), '/ 128명');
      expect(_text(tester, 'scan-run-percent'), '27%');
      expect(_text(tester, 'scan-run-remaining'), '남은 시간 약 6분');
      expect(_soFar('지금까지 · 34명'), findsOneWidget);
      expect(_text(tester, 'scan-recent-row-live-count'), '34 / 128명');
      expect(find.textContaining('단계'), findsNothing);

      service.progress(35, null);
      await _settle(tester);
      expect(_text(tester, 'scan-recent-row-live-count'), '35명');
      expect(_key('scan-run-remaining'), findsNothing);
    });
  });
}
