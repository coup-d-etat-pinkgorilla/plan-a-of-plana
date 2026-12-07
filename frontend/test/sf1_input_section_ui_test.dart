// SF1 ②③(XB 실기 2026-11-04 01:49 · 01:57): 학생 진행 화면 —
// ② 일시정지 첫 화면부터 받은 wire 사유 그대로의 문구 + 이유 줄(사유 코드 · 직전에 마치지 못한 구간), 승인 패널 설명(백엔드
//    실제 사용 기준).
// ③ 승인을 누르면 answer를 보내기 직전에 현재 backend PID 하나에만 전경 권한(가짜 runner) → 그 뒤 answer 한 번. 거절 · 만료 ·
//    ended · PID 없음 · ASFW_ANY · 재시작 뒤 옛 PID에서 호출 0, 비전경(IFG4: runner가 not_foreground) · 채널 실패 · 시간 초과여도
//    answer 한 번.
// 시각은 컨트롤러 `now` 가짜 시계, 타이머는 위젯 시험의 가짜 시간이다(실제 시간 대기 0). IFG3: 진단 줄은 새 형식이고 앱 상태는
// 가짜(resumed)다.
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/foreground_grant_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_sections.dart'
    show scanRunNoteText;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

const _lease1 = '00000000-0000-4000-8000-0000000000a1';
const _lease2 = '00000000-0000-4000-8000-0000000000a2';
const _pid = 4242;

/// 실제 백엔드처럼 학생 시작을 opt-in으로 돌려주고, answer · 전경 권한을 같은 순서 기록([order])에 남긴다.
class _Sf1Service extends MockAppService
    with F3dScannedHistory
    implements ScannerInputSectionService, BackendProcessIdentityService {
  _Sf1Service(this.order);

  final List<String> order;
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<(String, ScannerInputDecision)> answers = [];
  ScannerSession? lastSession;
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
    id: 'sf1-session',
    generation: 1,
    kind: kind,
    studentScanMode: studentScanMode,
    inputPolicy: scannerCooperativeInputPolicy,
  );

  @override
  Future<ScannerSessionControl> resumeScannerSession(
    ScannerSession session,
  ) async => const ScannerSessionControl(
    accepted: true,
    controlState: ScannerControlState.running,
  );

  @override
  Future<ScannerInputReceipt> answerScannerInputSection(
    ScannerSession session, {
    required String leaseId,
    required ScannerInputDecision decision,
  }) async {
    answers.add((leaseId, decision));
    order.add('answer:$leaseId:${decision.wireName}');
    return decision == ScannerInputDecision.approve
        ? ScannerInputReceipt.fromWire(const {
            'accepted': true,
            'state': 'arming',
            'reason': 'approved',
          })
        : ScannerInputReceipt.fromWire(const {
            'accepted': true,
            'state': 'ended',
            'reason': 'declined',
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

  void required(
    String lease, {
    String operation = 'panel_transaction',
    String reason = 'detail_required',
  }) => emit({
    'event_kind': 'input_section_required',
    'input_section': {
      'version': 1,
      'lease_id': lease,
      'state': 'requested',
      'operation': operation,
      'reason': reason,
      'request_timeout_ms': 60000,
      'max_active_ms': 30000,
      'idle_ms': 500,
      'arming_timeout_ms': 5000,
    },
  });

  void active(String lease, {String operation = 'panel_transaction'}) => emit({
    'event_kind': 'input_section_active',
    'input_section': {
      'version': 1,
      'lease_id': lease,
      'state': 'active',
      'operation': operation,
      'reason': 'detail_required',
      'max_active_ms': 30000,
    },
  });

  void ended(
    String lease,
    String outcome, {
    String operation = 'panel_transaction',
  }) => emit({
    'event_kind': 'input_section_ended',
    'input_section': {
      'version': 1,
      'lease_id': lease,
      'state': 'ended',
      'operation': operation,
      'reason': 'detail_required',
      'outcome': outcome,
    },
  });

  void paused(String reason) =>
      emit({'event_kind': 'paused', 'reason': reason});

  void resumed() => emit({'event_kind': 'resumed', 'reason': null});

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

/// 가짜 runner: 부른 PID를 [order]에 남기고 [answer]로 답한다.
class _Grants implements ForegroundGrantService {
  _Grants(this.order);

  final List<String> order;
  final List<int> pids = [];
  Future<ForegroundGrantResult> Function(int pid) answer = (_) async =>
      const ForegroundGrantResult(
        ForegroundGrantCode.granted,
        target: ForegroundGrantTarget.child,
      );

  @override
  Future<ForegroundGrantResult> allowBackendForeground(int pid) {
    pids.add(pid);
    order.add('grant:$pid');
    return answer(pid);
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

class _Rig {
  _Rig(this.service, this.grants, this.controller, this.order);

  final _Sf1Service service;
  final _Grants grants;
  final ScanSessionController controller;
  final List<String> order;
}

/// 셸을 띄우고 창을 연결해 학생 스캔을 시작한 뒤 컨트롤러에 가짜 runner · 앱 상태를 넣는다.
Future<_Rig> _start(
  WidgetTester tester, {
  Size size = const Size(2560, 1392),
}) async {
  final order = <String>[];
  final service = _Sf1Service(order);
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
  final clock = DateTime.utc(2026, 11, 4, 12);
  controller.now = () => clock;
  final grants = _Grants(order);
  final rig = _Rig(service, grants, controller, order);
  controller
    ..foregroundGrantService = grants
    ..plannerLifecycle = (() => AppLifecycleState.resumed);
  expect(controller.stage, ScanSessionStage.running);
  expect(service.lastSession!.cooperativeInput, isTrue);
  return rig;
}

Future<void> _approve(WidgetTester tester) async {
  await tester.tap(_key('scan-input-section-approve'));
  await _settle(tester);
}

void main() {
  group('② 일시정지 첫 화면 · 이유 줄', () {
    final firstLines = {
      'user': '직접 일시정지했습니다.',
      'input_detected': '마우스·키보드 입력이 감지되어 일시정지했습니다.',
      'target_minimized': '게임 창이 최소화되어 일시정지했습니다.',
      'input_section_declined': '입력 전용 구간을 거절해 일시정지했습니다.',
      'input_section_expired': '입력 전용 구간 시간이 지나 일시정지했습니다.',
      'input_section_unavailable': '입력 전용 구간을 안전하게 시작하지 못해 일시정지했습니다.',
      'input_focus_changed':
          '스캔 중 다른 창이 앞으로 나와 일시정지했습니다. 게임 창을 앞으로 둔 뒤 이어서를 누르십시오.',
      'input_geometry_changed':
          '스캔 중 게임 창 크기나 위치가 바뀌어 일시정지했습니다. 게임 창을 확인한 뒤 이어서를 누르십시오.',
    };

    // R-42: `game_input_detected`는 `session_input_v1` 세션 사유라 이 C안 세션 표 밖이다(r42_auto_resume_ui_test가 본다).
    test('표가 C안 세션 wire 사유 전부다', () {
      expect(
        firstLines.keys.toSet(),
        ScannerPauseReason.values
            .where((item) => !item.isSessionInput)
            .map((item) => item.wireName)
            .toSet(),
      );
    });

    for (final MapEntry(key: reason, value: line) in firstLines.entries) {
      testWidgets('paused($reason) 첫 프레임부터 그 사유 문구 · 이유 줄', (tester) async {
        final rig = await _start(tester);
        rig.service.paused(reason);
        await tester.pump();
        await tester.pump();
        expect(rig.controller.control, ScannerControlState.paused);
        expect(_text(tester, 'scan-run-note'), startsWith(line));
        expect(
          _text(tester, 'scan-pause-reason-detail'),
          scanPauseDetailText(ScannerPauseReason.fromWire(reason), null),
        );
        expect(
          _text(tester, 'scan-pause-reason-detail'),
          contains('($reason)'),
        );
      });
    }

    testWidgets(
      '승인 → active → ended(interrupted) → paused(input_detected): 첫 화면에 '
      '직전 구간 결과, 이어서 뒤에는 이유 줄 없음 · 다음 사용자 일시정지는 사유만',
      (tester) async {
        final rig = await _start(tester);
        rig.service.required(_lease1);
        await _settle(tester);
        // 승인 패널 설명: click(학생 넘기기 포함)은 panel_transaction · detail_required.
        expect(
          _text(tester, 'scan-input-section-detail'),
          '게임 창을 클릭합니다(학생 넘기기 · 상세 패널 열고 닫기 등). '
          '클릭은 게임 창을 앞에 두고 보내야 합니다.',
        );
        await _approve(tester);
        rig.service.active(_lease1);
        await _settle(tester);
        rig.service.ended(_lease1, 'interrupted');
        rig.service.paused('input_detected');
        await tester.pump();
        await tester.pump();
        expect(
          _text(tester, 'scan-run-note'),
          startsWith('마우스·키보드 입력이 감지되어 일시정지했습니다.'),
        );
        expect(
          _text(tester, 'scan-pause-reason-detail'),
          '사유: 마우스 · 키보드 입력 감지(input_detected) · '
          '직전 입력 전용 구간(클릭): 입력이 감지되어 중단됨(interrupted)',
        );
        // 다른 창 · 포커스 사유는 일시정지 wire에 없다 — 추측해 보이지 않는다.
        expect(
          _text(tester, 'scan-pause-reason-detail'),
          isNot(contains('포커스')),
        );

        rig.service.resumed();
        await _settle(tester);
        expect(rig.controller.control, ScannerControlState.running);
        expect(_key('scan-pause-reason-detail'), findsNothing);
        expect(_text(tester, 'scan-run-note'), scanRunNoteText);

        rig.service.paused('user');
        await _settle(tester);
        expect(_text(tester, 'scan-pause-reason-detail'), '사유: 일시정지 요청(user)');
      },
    );

    testWidgets('마친(completed) 구간은 이유 줄에 넣지 않는다 · 거절은 넣는다', (tester) async {
      final rig = await _start(tester);
      rig.service.required(_lease1);
      await _settle(tester);
      await _approve(tester);
      rig.service.active(_lease1);
      rig.service.ended(_lease1, 'completed');
      rig.service.paused('user');
      await _settle(tester);
      expect(_text(tester, 'scan-pause-reason-detail'), '사유: 일시정지 요청(user)');
      rig.service.resumed();
      rig.service.required(
        _lease2,
        operation: 'key_fallback',
        reason: 'background_unavailable',
      );
      await _settle(tester);
      expect(
        _text(tester, 'scan-input-section-detail'),
        '게임 창을 앞에 두고 키 입력을 보냅니다. 게임 창을 뒤에 둔 채로는 할 수 없는 동작입니다.',
      );
      await tester.tap(_key('scan-input-section-decline'));
      await _settle(tester);
      rig.service.ended(_lease2, 'declined', operation: 'key_fallback');
      rig.service.paused('input_section_declined');
      await _settle(tester);
      expect(
        _text(tester, 'scan-pause-reason-detail'),
        '사유: 입력 전용 구간 거절(input_section_declined) · '
        '직전 입력 전용 구간(키 입력): 거절함(declined)',
      );
    });

    testWidgets('1280×720: 일시정지 두 줄 · 승인 뒤 전경 권한 줄 넘침 0', (tester) async {
      final rig = await _start(tester, size: const Size(1280, 720));
      rig.service.required(_lease1);
      await _settle(tester);
      await _approve(tester);
      expect(_key('scan-input-section-foreground-grant'), findsOneWidget);
      expect(tester.takeException(), isNull);
      rig.service.active(_lease1);
      rig.service.ended(_lease1, 'target_changed');
      rig.service.paused('input_section_unavailable');
      await _settle(tester);
      expect(_key('scan-pause-reason-detail'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('③ 승인 직전 전경 권한', () {
    testWidgets('승인: 현재 PID 하나에 한 번 → 그 뒤 answer 한 번 · 진단 줄', (tester) async {
      final rig = await _start(tester);
      rig.service.required(_lease1);
      await _settle(tester);
      expect(_key('scan-input-section-foreground-grant'), findsNothing);
      await _approve(tester);
      expect(rig.order, ['grant:$_pid', 'answer:$_lease1:approve']);
      expect(rig.grants.pids, [_pid]);
      expect(rig.controller.inputSectionPhase, ScanInputSectionPhase.arming);
      expect(
        _text(tester, 'scan-input-section-foreground-grant'),
        '전경 권한 전달: 성공(스캐너 프로세스)',
      );
      expect(
        rig.controller.diagnosticRecord,
        contains(
          'foreground_grant code=granted target=child last_error=0'
          ' check=runner lifecycle=resumed owner=unknown',
        ),
      );
      expect(
        rig.controller.diagnosticRecord.join('\n'),
        isNot(contains('$_pid')),
      );
      // active에서도 같은 lease면 보이고, 끝나면 패널과 함께 닫힌다.
      rig.service.active(_lease1);
      await _settle(tester);
      expect(_key('scan-input-section-foreground-grant'), findsOneWidget);
      rig.service.ended(_lease1, 'completed');
      await _settle(tester);
      expect(_key('scan-input-section-foreground-grant'), findsNothing);
      // 연타 · 같은 lease 다시 승인 → 0.
      await rig.controller.approveInputSection();
      expect(rig.grants.pids, [_pid]);
      expect(rig.service.answers, hasLength(1));
    });

    testWidgets('거절 · 만료 · ended · terminal 뒤에는 호출 0', (tester) async {
      final rig = await _start(tester);
      rig.service.required(_lease1);
      await _settle(tester);
      await tester.tap(_key('scan-input-section-decline'));
      await _settle(tester);
      expect(rig.order, ['answer:$_lease1:decline']);

      rig.service.ended(_lease1, 'declined');
      rig.service.paused('input_section_declined');
      rig.service.resumed();
      rig.service.required(_lease2);
      await _settle(tester);
      rig.service.ended(_lease2, 'expired');
      await _settle(tester);
      await rig.controller.approveInputSection();
      await _settle(tester);
      expect(rig.grants.pids, isEmpty);
      expect(rig.service.answers, hasLength(1));

      rig.service.emit({'event_kind': 'terminal', 'outcome': 'cancelled'});
      await _settle(tester);
      await rig.controller.approveInputSection();
      expect(rig.grants.pids, isEmpty);
      expect(rig.service.answers, hasLength(1));
    });

    testWidgets('runner가 앞 창이 아니라고 하면(not_foreground) answer는 한 번', (
      tester,
    ) async {
      final rig = await _start(tester);
      // IFG4: 앞 창 판정은 runner 하나 — 가짜 runner가 다른 프로세스가 앞이라고 답한다.
      rig.grants.answer = (_) async => const ForegroundGrantResult(
        ForegroundGrantCode.notForeground,
        owner: ForegroundOwner.other,
      );
      rig.service.required(_lease1);
      await _settle(tester);
      await _approve(tester);
      expect(rig.grants.pids, [_pid]);
      expect(rig.order, ['grant:$_pid', 'answer:$_lease1:approve']);
      expect(
        _text(tester, 'scan-input-section-foreground-grant'),
        '전경 권한 전달 안 함: 플래너가 앞 창이 아닙니다 · 승인은 그대로 보냈습니다',
      );
    });

    for (final (label, pid) in [
      ('PID 없음', null),
      ('0', 0),
      ('ASFW_ANY', foregroundGrantAnyProcess),
    ]) {
      testWidgets('현재 PID $label이면 호출 0 · answer는 한 번', (tester) async {
        final rig = await _start(tester);
        rig.service.currentBackendProcessId = pid;
        rig.service.required(_lease1);
        await _settle(tester);
        await _approve(tester);
        expect(rig.grants.pids, isEmpty);
        expect(rig.order, ['answer:$_lease1:approve']);
        expect(
          rig.controller.diagnosticRecord,
          contains(
            'foreground_grant code=no_process target=none last_error=0'
            ' check=none lifecycle=resumed owner=unknown',
          ),
        );
      });
    }

    testWidgets('backend 재시작 뒤에는 새 PID만 — 옛 PID 호출 0', (tester) async {
      final rig = await _start(tester);
      rig.service.required(_lease1);
      await _settle(tester);
      await _approve(tester);
      rig.service.active(_lease1);
      rig.service.ended(_lease1, 'completed');
      // 재시작: 서비스가 아는 현재 PID가 바뀌었다(옛 프로세스는 끝남).
      rig.service.currentBackendProcessId = 5151;
      rig.service.required(_lease2);
      await _settle(tester);
      await _approve(tester);
      expect(rig.grants.pids, [_pid, 5151]);
      expect(rig.order, [
        'grant:$_pid',
        'answer:$_lease1:approve',
        'grant:5151',
        'answer:$_lease2:approve',
      ]);
    });

    for (final (label, answer, line) in [
      (
        '채널 오류',
        (int _) async => throw PlatformException(code: 'boom'),
        '전경 권한 전달 안 함: 권한 채널을 쓸 수 없습니다 · 승인은 그대로 보냈습니다',
      ),
      (
        'runner 실패',
        (int _) async => const ForegroundGrantResult(
          ForegroundGrantCode.allowFailed,
          target: ForegroundGrantTarget.child,
          lastError: 5,
        ),
        '전경 권한 전달: 실패(오류 5) · 승인은 그대로 보냈습니다',
      ),
      (
        'runner 비전경',
        (int _) async =>
            const ForegroundGrantResult(ForegroundGrantCode.notForeground),
        '전경 권한 전달 안 함: 플래너가 앞 창이 아닙니다 · 승인은 그대로 보냈습니다',
      ),
      (
        'launcher 자식 없음',
        (int _) async => const ForegroundGrantResult(
          ForegroundGrantCode.interpreterNotFound,
        ),
        '전경 권한 전달 안 함: 스캐너 프로세스를 확인하지 못했습니다(interpreter_not_found) · 승인은 그대로 보냈습니다',
      ),
    ]) {
      testWidgets('$label이어도 answer는 한 번(권한 뒤)', (tester) async {
        final rig = await _start(tester);
        rig.grants.answer = answer;
        rig.service.required(_lease1);
        await _settle(tester);
        await _approve(tester);
        expect(rig.order, ['grant:$_pid', 'answer:$_lease1:approve']);
        expect(_text(tester, 'scan-input-section-foreground-grant'), line);
      });
    }

    testWidgets('runner가 답하지 않으면 1초 뒤 answer 한 번(가짜 시간)', (tester) async {
      final rig = await _start(tester);
      final never = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => never.future;
      rig.service.required(_lease1);
      await _settle(tester);
      await tester.tap(_key('scan-input-section-approve'));
      await tester.pump(const Duration(milliseconds: 900));
      expect(rig.order, ['grant:$_pid']);
      // 기다리는 동안에도 다시 누를 수 없다.
      expect(rig.controller.canAnswerInputSection, isFalse);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(rig.order, ['grant:$_pid', 'answer:$_lease1:approve']);
      await _settle(tester);
      expect(
        _text(tester, 'scan-input-section-foreground-grant'),
        '전경 권한 전달 안 함: 권한 채널이 답하지 않았습니다 · 승인은 그대로 보냈습니다',
      );
    });

    testWidgets('권한을 묻는 동안 구간이 끝나면(만료) 늦은 승인은 보내지 않는다', (tester) async {
      final rig = await _start(tester);
      final pending = Completer<ForegroundGrantResult>();
      rig.grants.answer = (_) => pending.future;
      rig.service.required(_lease1);
      await _settle(tester);
      await tester.tap(_key('scan-input-section-approve'));
      await tester.pump();
      rig.service.ended(_lease1, 'expired');
      await tester.pump();
      pending.complete(
        const ForegroundGrantResult(
          ForegroundGrantCode.granted,
          target: ForegroundGrantTarget.child,
        ),
      );
      await _settle(tester);
      expect(rig.order, ['grant:$_pid']);
      expect(rig.service.answers, isEmpty);
    });
  });
}
