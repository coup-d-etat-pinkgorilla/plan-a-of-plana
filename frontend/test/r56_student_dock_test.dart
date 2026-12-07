// R-56(CM 11-28 17:32 · 19:30, 사용자 17:28): 학생 스캔도 게임 창 옆에 진행 창을 붙인다. 창 붙이기 · 되돌리기는 아이템과
// 같은 길(`WindowDockService`)이고, 끝나면(완료 · 실패 · 중지) 바로 되돌린다(사용자 19:3x). 옆 창 클릭 · 키는 ⑥-c가 '게임 밖
// 입력'으로 보아 자동 대기(이어서 없음)로 오고, 손을 떼면 백엔드가 스스로 이어 간다(XB R-56 입력 경로).
import 'dart:async';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_item_queue.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_student_companion.dart';
import 'package:ba_planner_v7/ui/widgets/scan_companion_dock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

/// 학생 세션 시작만 받고 이벤트는 시험이 낸다(`session_input_v1` · resume_effect 1).
class _StudentService extends MockAppService with F3dScannedHistory {
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<StudentScanMode> starts = [];
  final List<String> cancels = [];
  int _sequence = 0;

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
    starts.add(studentScanMode);
    return ScannerSession(
      id: 's-${starts.length}',
      generation: 1,
      kind: kind,
      studentScanMode: studentScanMode,
      inputPolicy: scannerSessionInputPolicy,
      resumeEffectVersion: scannerResumeEffectVersion,
    );
  }

  @override
  Future<Map<String, dynamic>> cancelScannerSession(
    ScannerSession session,
  ) async {
    cancels.add(session.id);
    return const {'accepted': true};
  }

  void emit(ScannerEventKind kind, Map<String, dynamic> payload) {
    _sequence += 1;
    events.add(
      ScannerEvent(
        sessionId: 's-${starts.length}',
        generation: 1,
        sequence: _sequence,
        kind: ScannerKind.student,
        eventKind: kind,
        payload: payload,
      ),
    );
  }

  void progress(int current, int? total) => emit(ScannerEventKind.progress, {
    'current': current,
    'total': total,
    'message_key': 'scanner.student.identify',
  });

  void terminal(String outcome) =>
      emit(ScannerEventKind.terminal, {'outcome': outcome});

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

class _RecordingDock implements WindowDockService {
  final List<String> calls = [];
  bool fail = false;

  @override
  Future<ScanDockPlacement> dockBeside(String targetId) async {
    calls.add('dock:$targetId');
    if (fail) throw StateError('no dock');
    return const ScanDockPlacement(
      side: 'right',
      width: 375,
      height: 750,
      gameResized: false,
    );
  }

  @override
  Future<void> restore() async => calls.add('restore');
}

class _Harness {
  _Harness(this.service)
    : controller = ScanSessionController(service: service) {
    controller
      ..windowDockService = dock
      ..onCompanionChanged = companions.add;
  }

  final _StudentService service;
  final ScanSessionController controller;
  final _RecordingDock dock = _RecordingDock();
  final List<ScanCompanionState?> companions = [];

  ScanCompanionState? get companion => companions.isEmpty ? null : companions.last;
}

Future<_Harness> _started(
  WidgetTester tester, {
  bool dockFails = false,
}) async {
  final service = _StudentService();
  addTearDown(service.dispose);
  final harness = _Harness(service);
  harness.dock.fail = dockFails;
  addTearDown(harness.controller.dispose);
  harness.controller.ensureStarted();
  await tester.pump();
  final profiles = await service.listProfiles();
  unawaited(
    harness.controller.selectProfile(
      profiles.firstWhere(
        (profile) => profile.selected,
        orElse: () => profiles.first,
      ),
    ),
  );
  await tester.pump();
  harness.controller.chooseTarget('mock-window');
  await tester.pump();
  harness.controller.pickStudent(StudentScanMode.full);
  unawaited(harness.controller.startPick());
  await _settle(tester);
  return harness;
}

Future<void> _settle(WidgetTester tester) async {
  for (var step = 0; step < 5; step += 1) {
    await tester.pump(const Duration(milliseconds: 1));
  }
}

void main() {
  testWidgets('student scan docks beside the game window and shows progress', (
    tester,
  ) async {
    final harness = await _started(tester);
    final controller = harness.controller;
    expect(harness.service.starts, [StudentScanMode.full]);
    expect(harness.dock.calls, ['dock:mock-window']);
    expect(controller.companionActive, isTrue);
    var state = harness.companion!;
    expect(state.names, '학생 전체 스캔');
    expect(state.countText, '—');
    expect(state.kinds.single.label, '학생 전체');
    expect(state.onCancel, isNotNull);

    harness.service.progress(34, 128);
    await _settle(tester);
    state = harness.companion!;
    expect(state.phase, ScanCompanionPhase.running);
    expect(state.chipLabel, '진행 중');
    expect(state.countText, '34');
    expect(state.countCaption, '/ 128명');
    expect(state.fraction, closeTo(34 / 128, 1e-9));
    expect(state.kinds.single.chipLabel, '34 / 128명');
    expect(state.reading?.label, '학생 전체');
  });

  testWidgets('a click in the side window is an automatic wait, then resumes', (
    tester,
  ) async {
    final harness = await _started(tester);
    harness.service.progress(10, 128);
    harness.service.emit(ScannerEventKind.paused, {
      'reason': 'input_focus_changed',
      'resume_effect': 'continue',
    });
    await _settle(tester);
    var state = harness.companion!;
    expect(state.phase, ScanCompanionPhase.paused);
    expect(state.autoResume, isTrue);
    expect(state.autoResumeFocus, isTrue);
    expect(state.chipLabel, scanFocusResumeWaitStatus);
    expect(state.card?.title, scanFocusResumeWaitTitle);
    expect(state.card?.body, '손을 떼고 3초가 지나면 자동으로 이어 갑니다. 읽은 학생은 그대로 남습니다.');
    expect(state.onResume, isNull, reason: 'no resume button in an automatic wait');
    expect(state.onPause, isNotNull, reason: 'manual pause wins');
    expect(state.onCancel, isNotNull);
    expect(state.barColor, AppColors.warning);

    harness.service.emit(ScannerEventKind.resumed, {
      'reason': 'game_focus_restored',
    });
    await _settle(tester);
    state = harness.companion!;
    expect(state.phase, ScanCompanionPhase.running);
    expect(state.card, isNull);
    expect(harness.dock.calls, ['dock:mock-window'], reason: 'still docked');
  });

  testWidgets('game input wait in the side window uses the student sentence', (
    tester,
  ) async {
    final harness = await _started(tester);
    harness.service.emit(ScannerEventKind.paused, {
      'reason': 'game_input_detected',
      'resume_effect': 'continue',
    });
    await _settle(tester);
    final state = harness.companion!;
    expect(state.chipLabel, scanAutoResumeWaitStatus);
    expect(state.card?.title, scanAutoResumeWaitTitle);
    expect(
      state.card?.body,
      '$scanStudentResumeOnIdleBody 읽은 학생은 그대로 남습니다.',
    );
    // 아이템 진행 창 카드는 지금 그대로다.
    expect(
      scanQueuePausedCard(ScannerPauseReason.gameInputDetected, 12).body,
      '$scanInventoryResumeOnIdleBody 읽은 12칸은 그대로 남습니다.',
    );
  });

  testWidgets('completion restores the planner window right away', (
    tester,
  ) async {
    final harness = await _started(tester);
    harness.service.progress(128, 128);
    harness.service.terminal('completed');
    await _settle(tester);
    expect(harness.dock.calls, ['dock:mock-window', 'restore']);
    expect(harness.controller.companionActive, isFalse);
    expect(harness.companion, isNull);
  });

  testWidgets('stop: cancel is sent, then the window is restored', (
    tester,
  ) async {
    final harness = await _started(tester);
    harness.service.progress(5, 128);
    await _settle(tester);
    harness.companion!.onCancel!();
    await _settle(tester);
    expect(harness.service.cancels, ['s-1']);
    expect(harness.companion?.phase, ScanCompanionPhase.cancelling);
    expect(harness.companion?.onCancel, isNull);
    harness.service.terminal('cancelled');
    await _settle(tester);
    expect(harness.dock.calls, ['dock:mock-window', 'restore']);
    expect(harness.companion, isNull);
  });

  testWidgets('no dock (native failure or virtual target): scan goes on', (
    tester,
  ) async {
    final harness = await _started(tester, dockFails: true);
    expect(harness.dock.calls, ['dock:mock-window']);
    expect(harness.service.starts, [StudentScanMode.full]);
    expect(harness.controller.companionActive, isFalse);
    expect(harness.companion, isNull);
    expect(harness.controller.stage, ScanSessionStage.running);
  });

  testWidgets('a one-student scan (about 10 s) does not dock', (tester) async {
    final service = _StudentService();
    addTearDown(service.dispose);
    final harness = _Harness(service);
    addTearDown(harness.controller.dispose);
    harness.controller.ensureStarted();
    await tester.pump();
    final profiles = await service.listProfiles();
    unawaited(harness.controller.selectProfile(profiles.first));
    await tester.pump();
    harness.controller.chooseTarget('mock-window');
    await tester.pump();
    harness.controller.pickStudent(StudentScanMode.single);
    unawaited(harness.controller.startPick());
    await _settle(tester);
    expect(service.starts, [StudentScanMode.single]);
    expect(harness.dock.calls, isEmpty);
    expect(harness.controller.companionActive, isFalse);
  });

  test('inventory builder stays null for students and vice versa', () {
    final controller = ScanSessionController(service: MockAppService());
    addTearDown(controller.dispose);
    expect(controller.kind, ScannerKind.student);
    expect(scanCompanionStateFor(controller), isNull);
    expect(scanStudentCompanionStateFor(controller), isNotNull);
    controller.selectKind(ScannerKind.inventory);
    expect(scanStudentCompanionStateFor(controller), isNull);
  });
}
