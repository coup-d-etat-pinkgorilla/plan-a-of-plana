// S6FL ③(XB S6-F 실기 전체 2차 2026-11-05 00:26): "다음 입력 구간 승인 → `전경 권한 전달: 성공(계산 엔진 프로세스)` → 1명에서
// 일시정지 → 접근성 트리에 사유 문장 없음 → 이어서 → terminal" 재현 시험. 일시정지(`running` · `paused`)면 각주
// `scan-run-note`가 늘 사유 문장이고 버튼이 `이어서`, 칩이 `일시정지`인지 단언한다. 사유 null · user · input_detected ·
// input_section_*, 입력 구간 패널이 열린 채 · 닫힌 뒤, 응답(구간 answer · 일시정지 control)과 paused 이벤트 순서 앞뒤.
// wire · 사유 enum은 그대로다. 시각은 컨트롤러 `now` 가짜 시계, 타이머는 위젯 시험의 가짜 시간이다(실제 시간 대기 0).
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/foreground_grant_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_sections.dart'
    show scanRunNoteText;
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

const _lease = '00000000-0000-4000-8000-0000000000b1';
const _pid = 5151;

/// wire 사유(null = 사유 없음) → 각주 첫 문장.
const _firstLines = <String?, String>{
  null: '일시정지했습니다.',
  'user': '직접 일시정지했습니다.',
  'input_detected': '마우스·키보드 입력이 감지되어 일시정지했습니다.',
  'input_section_declined': '입력 전용 구간을 거절해 일시정지했습니다.',
  'input_section_expired': '입력 전용 구간 시간이 지나 일시정지했습니다.',
  'input_section_unavailable': '입력 전용 구간을 안전하게 시작하지 못해 일시정지했습니다.',
  'input_focus_changed':
      '스캔 중 다른 창이 앞으로 나와 일시정지했습니다. 게임 창을 앞으로 둔 뒤 이어서를 누르십시오.',
  'input_geometry_changed':
      '스캔 중 게임 창 크기나 위치가 바뀌어 일시정지했습니다. 게임 창을 확인한 뒤 이어서를 누르십시오.',
};

/// 실제 백엔드처럼 학생 시작을 opt-in으로 돌려준다. 구간 answer · 일시정지 control 응답은 [holdAnswer] · [holdPause]로
/// 붙잡아 이벤트보다 늦게 줄 수 있다.
class _Service extends MockAppService
    with F3dScannedHistory
    implements ScannerInputSectionService, BackendProcessIdentityService {
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<String> calls = [];
  ScannerSession? lastSession;
  Completer<void>? holdAnswer;
  Completer<void>? holdPause;
  var _sequence = 0;

  @override
  int? currentBackendProcessId = _pid;

  @override
  Stream<ScannerEvent> get scannerEvents => events.stream;

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async => lastSession = ScannerSession(
    id: 's6fl-pause-session',
    generation: 1,
    kind: kind,
    studentScanMode: studentScanMode,
    inputPolicy: scannerCooperativeInputPolicy,
  );

  @override
  Future<ScannerSessionControl> pauseScannerSession(
    ScannerSession session,
  ) async {
    calls.add('pause');
    await holdPause?.future;
    return const ScannerSessionControl(
      accepted: true,
      controlState: ScannerControlState.pauseRequested,
      reason: ScannerPauseReason.user,
    );
  }

  @override
  Future<ScannerSessionControl> resumeScannerSession(
    ScannerSession session,
  ) async {
    calls.add('resume');
    return const ScannerSessionControl(
      accepted: true,
      controlState: ScannerControlState.running,
    );
  }

  @override
  Future<ScannerInputReceipt> answerScannerInputSection(
    ScannerSession session, {
    required String leaseId,
    required ScannerInputDecision decision,
  }) async {
    calls.add('answer:${decision.wireName}');
    await holdAnswer?.future;
    return ScannerInputReceipt.fromWire(const {
      'accepted': true,
      'state': 'arming',
      'reason': 'approved',
    });
  }

  void emit(Map<String, dynamic> payload) {
    final session = lastSession!;
    events.add(
      ScannerEvent.fromPayload({
        'session_id': session.id,
        'generation': session.generation,
        'sequence': ++_sequence,
        'scan_kind': 'student',
        ...payload,
      }),
    );
  }

  void progress(int current) => emit({
    'event_kind': 'progress',
    'current': current,
    'total': null,
    'message_key': 'scanner.student.complete',
  });

  void identify(String studentId) => emit({
    'event_kind': 'feedback',
    'student_id': studentId,
    'field': 'student_id',
    'values': <String, dynamic>{},
  });

  void required() => emit({
    'event_kind': 'input_section_required',
    'input_section': {
      'version': 1,
      'lease_id': _lease,
      'state': 'requested',
      'operation': 'panel_transaction',
      'reason': 'detail_required',
      'request_timeout_ms': 60000,
      'max_active_ms': 30000,
      'idle_ms': 500,
      'arming_timeout_ms': 5000,
    },
  });

  void active() => emit({
    'event_kind': 'input_section_active',
    'input_section': {
      'version': 1,
      'lease_id': _lease,
      'state': 'active',
      'operation': 'panel_transaction',
      'reason': 'detail_required',
      'max_active_ms': 30000,
    },
  });

  void ended(String outcome) => emit({
    'event_kind': 'input_section_ended',
    'input_section': {
      'version': 1,
      'lease_id': _lease,
      'state': 'ended',
      'operation': 'panel_transaction',
      'reason': 'detail_required',
      'outcome': outcome,
    },
  });

  /// paused 이벤트. 사유 null은 schema(event `paused` → 사유 enum 필수) 밖이라 strict 디코더(`fromPayload`)가 거부하므로,
  /// 컨트롤러의 null 처리만 보려고 디코더를 거치지 않은 이벤트로 넣는다.
  void paused(String? reason) {
    if (reason != null) {
      emit({'event_kind': 'paused', 'reason': reason});
      return;
    }
    final session = lastSession!;
    events.add(
      ScannerEvent(
        sessionId: session.id,
        generation: session.generation,
        sequence: ++_sequence,
        kind: session.kind,
        eventKind: ScannerEventKind.paused,
        payload: {
          'session_id': session.id,
          'generation': session.generation,
          'sequence': _sequence,
          'scan_kind': 'student',
          'event_kind': 'paused',
          'reason': null,
        },
      ),
    );
  }

  void resumed() => emit({'event_kind': 'resumed', 'reason': null});

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

/// 가짜 runner: 계산 엔진 프로세스(`self`)에 전달 성공.
class _Grants implements ForegroundGrantService {
  final List<int> pids = [];

  @override
  Future<ForegroundGrantResult> allowBackendForeground(int pid) async {
    pids.add(pid);
    return const ForegroundGrantResult(
      ForegroundGrantCode.granted,
      target: ForegroundGrantTarget.self,
    );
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

/// 셸을 띄우고 창을 연결해 학생 전체 스캔을 시작한 뒤 아리스 1명을 읽은 상태로 둔다.
Future<(_Service, ScanSessionController)> _start(
  WidgetTester tester, {
  Size size = const Size(2560, 1392),
}) async {
  final service = _Service();
  addTearDown(service.dispose);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  _tab(tester).connectedTarget!.connect(_ready);
  await tester.pumpAndSettle();
  await tester.tap(_key('top-tab-scan'));
  await tester.pumpAndSettle();
  await tester.tap(_key('scan-pick-start'));
  await _settle(tester);
  final controller = _tab(tester).controller;
  controller
    ..now = (() => DateTime.utc(2026, 11, 5, 0, 20))
    ..foregroundGrantService = _Grants();
  expect(controller.stage, ScanSessionStage.running);
  expect(service.lastSession!.studentScanMode, StudentScanMode.full);
  service
    ..identify('aris')
    ..progress(1);
  await _settle(tester);
  return (service, controller);
}

/// 다음 입력 구간 요청 → 승인(전경 성공 · 계산 엔진 프로세스).
Future<void> _approveNextSection(WidgetTester tester, _Service service) async {
  service.required();
  await _settle(tester);
  await tester.tap(_key('scan-input-section-approve'));
  await _settle(tester);
}

/// 일시정지 화면 단언: 각주 = 사유 문장, 버튼 `이어서`(key `scan-run-resume`), 칩 `일시정지`.
void _expectPausedNote(
  WidgetTester tester,
  ScanSessionController controller,
  String firstLine, {
  required String scenario,
}) {
  expect(controller.stage, ScanSessionStage.running, reason: scenario);
  expect(controller.control, ScannerControlState.paused, reason: scenario);
  expect(controller.sessionError, isNull, reason: scenario);
  final note = _text(tester, 'scan-run-note');
  expect(note, startsWith(firstLine), reason: scenario);
  expect(note, isNot(scanRunNoteText), reason: scenario);
  expect(note, contains('이어서를 누르면 계속하고'), reason: scenario);
  expect(_key('scan-pause-reason-detail'), findsOneWidget, reason: scenario);
  expect(_key('scan-run-pause'), findsNothing, reason: scenario);
  expect(
    tester.widget<TonalButton>(_key('scan-run-resume')).label,
    '이어서',
    reason: scenario,
  );
  expect(
    tester.widget<BaChip>(_key('scan-run-mode-chip')).label,
    '일시정지',
    reason: scenario,
  );
  expect(tester.takeException(), isNull, reason: scenario);
}

void main() {
  test('paused 사유 null wire는 strict 디코더가 거부한다(schema 그대로 · 바꾸지 않음)', () {
    expect(
      () => ScannerEvent.fromPayload({
        'session_id': 's',
        'generation': 1,
        'sequence': 1,
        'scan_kind': 'student',
        'event_kind': 'paused',
        'reason': null,
      }),
      throwsFormatException,
    );
  });

  // R-42: `game_input_detected`는 `session_input_v1` 세션 사유라 이 C안 세션 표 밖이다(r42_auto_resume_ui_test가 본다).
  test('사유 표가 C안 세션 wire 사유 전부(target_minimized 제외)와 null이다', () {
    expect(
      {
        ..._firstLines.keys.whereType<String>(),
        ScannerPauseReason.targetMinimized.wireName,
      },
      ScannerPauseReason.values
          .where((item) => !item.isSessionInput)
          .map((item) => item.wireName)
          .toSet(),
    );
    expect(_firstLines.containsKey(null), isTrue);
  });

  group('입력 구간 승인(전경 성공 · 계산 엔진 프로세스) → paused', () {
    for (final MapEntry(key: reason, value: line) in _firstLines.entries) {
      testWidgets('패널이 열린 채 paused(${reason ?? 'null'})', (tester) async {
        final (service, controller) = await _start(tester);
        await _approveNextSection(tester, service);
        expect(
          _text(tester, 'scan-input-section-foreground-grant'),
          '전경 권한 전달: 성공(계산 엔진 프로세스)',
        );
        service.active();
        await _settle(tester);
        expect(_key('scan-input-section-panel'), findsOneWidget);
        service.paused(reason);
        await tester.pump();
        await tester.pump();
        _expectPausedNote(tester, controller, line, scenario: 'open/$reason');
        await _settle(tester);
        _expectPausedNote(tester, controller, line, scenario: 'open/$reason');
      });

      testWidgets('패널이 닫힌 뒤 paused(${reason ?? 'null'})', (tester) async {
        final (service, controller) = await _start(tester);
        await _approveNextSection(tester, service);
        service
          ..active()
          ..ended('interrupted');
        await _settle(tester);
        expect(_key('scan-input-section-panel'), findsNothing);
        service.paused(reason);
        await tester.pump();
        await tester.pump();
        _expectPausedNote(tester, controller, line, scenario: 'closed/$reason');
        expect(
          _text(tester, 'scan-pause-reason-detail'),
          contains('직전 입력 전용 구간(클릭)'),
        );
      });
    }

    testWidgets('마친 구간(completed) 뒤 paused(null) · 승인 전(requested)에 paused', (
      tester,
    ) async {
      final (service, controller) = await _start(tester);
      await _approveNextSection(tester, service);
      service
        ..active()
        ..ended('completed')
        ..paused(null);
      await _settle(tester);
      _expectPausedNote(tester, controller, '일시정지했습니다.', scenario: 'completed');
      service.resumed();
      await _settle(tester);
      expect(_text(tester, 'scan-run-note'), scanRunNoteText);

      // 다음 구간이 requested인 채(승인 전) paused.
      service
        ..required()
        ..paused('input_section_expired');
      await _settle(tester);
      _expectPausedNote(
        tester,
        controller,
        _firstLines['input_section_expired']!,
        scenario: 'requested',
      );
    });

    testWidgets('구간 answer 응답보다 paused 이벤트가 먼저 와도 사유 문장', (tester) async {
      final (service, controller) = await _start(tester);
      service.required();
      await _settle(tester);
      final hold = service.holdAnswer = Completer<void>();
      await tester.tap(_key('scan-input-section-approve'));
      await tester.pump();
      expect(service.calls, contains('answer:approve'));
      service
        ..ended('interrupted')
        ..paused('input_section_unavailable');
      await tester.pump();
      await tester.pump();
      _expectPausedNote(
        tester,
        controller,
        _firstLines['input_section_unavailable']!,
        scenario: 'answer-late/before',
      );
      hold.complete();
      await _settle(tester);
      _expectPausedNote(
        tester,
        controller,
        _firstLines['input_section_unavailable']!,
        scenario: 'answer-late/after',
      );
    });

    testWidgets('이어서 → resumed → 다시 paused도 사유 문장', (tester) async {
      final (service, controller) = await _start(tester);
      await _approveNextSection(tester, service);
      service
        ..active()
        ..paused('input_detected');
      await _settle(tester);
      _expectPausedNote(
        tester,
        controller,
        _firstLines['input_detected']!,
        scenario: 'first',
      );
      await tester.tap(_key('scan-run-resume'));
      await tester.pump();
      expect(service.calls, contains('resume'));
      service.resumed();
      await _settle(tester);
      expect(controller.control, ScannerControlState.running);
      expect(_text(tester, 'scan-run-note'), scanRunNoteText);
      service
        ..ended('interrupted')
        ..paused('input_detected');
      await _settle(tester);
      _expectPausedNote(
        tester,
        controller,
        _firstLines['input_detected']!,
        scenario: 'second',
      );
    });
  });

  group('접근성 트리(실기 관찰 = UI 자동화가 읽은 트리)', () {
    for (final size in const [
      Size(2560, 1392),
      Size(1920, 1032),
      Size(1600, 860),
      Size(1280, 680),
    ]) {
      testWidgets(
        '${size.width.toInt()}×${size.height.toInt()}: 패널이 열린 채 · 닫힌 뒤 사유 문장이 트리에 있다',
        (tester) async {
          final semantics = tester.ensureSemantics();
          final (service, controller) = await _start(tester, size: size);
          await _approveNextSection(tester, service);
          service
            ..active()
            ..paused('input_detected');
          await _settle(tester);
          final line = _firstLines['input_detected']!;
          _expectPausedNote(tester, controller, line, scenario: '$size/open');
          expect(
            find.bySemanticsLabel(RegExp(RegExp.escape(line))),
            findsOneWidget,
            reason: '$size/open',
          );
          expect(
            find.bySemanticsLabel('이어서'),
            findsOneWidget,
            reason: '$size/open',
          );
          service.ended('interrupted');
          await _settle(tester);
          expect(
            find.bySemanticsLabel(RegExp(RegExp.escape(line))),
            findsOneWidget,
            reason: '$size/closed',
          );
          semantics.dispose();
        },
      );
    }
  });

  group('사용자 일시정지: control 응답 · paused 이벤트 순서', () {
    testWidgets('응답(pauseRequested) 먼저 → paused 이벤트', (tester) async {
      final (service, controller) = await _start(tester);
      await _approveNextSection(tester, service);
      await tester.tap(_key('scan-run-pause'));
      await tester.pump();
      await tester.pump();
      expect(controller.control, ScannerControlState.pauseRequested);
      expect(
        tester.widget<TonalButton>(_key('scan-run-pause')).label,
        '멈추는 중…',
      );
      service.paused('user');
      await tester.pump();
      await tester.pump();
      _expectPausedNote(
        tester,
        controller,
        '직접 일시정지했습니다.',
        scenario: 'response-first',
      );
    });

    testWidgets('paused 이벤트 먼저 → 응답(pauseRequested)', (tester) async {
      final (service, controller) = await _start(tester);
      await _approveNextSection(tester, service);
      final hold = service.holdPause = Completer<void>();
      await tester.tap(_key('scan-run-pause'));
      await tester.pump();
      expect(service.calls, contains('pause'));
      service.paused('user');
      await tester.pump();
      await tester.pump();
      _expectPausedNote(
        tester,
        controller,
        '직접 일시정지했습니다.',
        scenario: 'event-first/before',
      );
      hold.complete();
      await _settle(tester);
      _expectPausedNote(
        tester,
        controller,
        '직접 일시정지했습니다.',
        scenario: 'event-first/after',
      );
    });
  });
}
