// CP1b: 학생 스캔 진행 화면의 입력 전용 구간 확인 패널 · C4 문구. main fixture 7 timeline을 컨트롤러 → 화면으로 재생하고
// (각 단계 패널 · 문구 · 버튼 · pause 이유), 승인 한 번 · 연타 0 · ended 뒤 0 · receipt로 active 복원 0, 넘침 0을 본다.
// 시각은 컨트롤러 `now`를 시험이 넘기는 가짜 시계, 타이머는 위젯 시험의 가짜 시간이다(실제 시간 대기 없음).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

const _fixturePath =
    '../contracts/fixtures/scanner_cooperative_sections_v1.json';

const _ready = ScannerTarget(
  id: 'mock-window',
  title: 'Mock Blue Archive',
  status: ScannerTargetStatus.ready,
  foreground: true,
  clientWidth: 2560,
  clientHeight: 1440,
  game: ScannerTargetGame.blueArchive,
);

const _statusRequested = '클릭이 필요한 구간입니다 · 승인을 기다립니다';
const _statusArming = '마우스 · 키보드에서 손을 떼 주세요';
const _statusActive = '입력 전용 구간 진행 중 · 손대지 마세요';

List<Map<String, dynamic>> _timeline(String name) {
  final fixture =
      jsonDecode(File(_fixturePath).readAsStringSync()) as Map<String, dynamic>;
  final item =
      (fixture['cases'] as List).firstWhere(
            (value) => (value as Map)['name'] == name,
          )
          as Map;
  return [
    for (final message in item['timeline'] as List)
      Map<String, dynamic>.from(message as Map),
  ];
}

/// 실제 백엔드처럼 학생 시작을 opt-in으로 돌려주고, 승인 · 거절 receipt는 시험이 정한 때에 돌려준다.
class _SectionService extends MockAppService
    with F3dScannedHistory
    implements ScannerInputSectionService {
  _SectionService({this.generation = 1});

  final int generation;
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<String> calls = [];
  final List<(String, ScannerInputDecision)> answers = [];
  final List<Completer<ScannerInputReceipt>> pendingReceipts = [];
  ScannerSession? lastSession;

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
    calls.add('start:${kind.name}');
    return lastSession = ScannerSession(
      id: 'cp1b-session',
      generation: generation,
      kind: kind,
      studentScanMode: studentScanMode,
      inputPolicy: kind == ScannerKind.student
          ? scannerCooperativeInputPolicy
          : null,
    );
  }

  @override
  Future<Map<String, dynamic>> cancelScannerSession(
    ScannerSession session,
  ) async {
    calls.add('cancel');
    return const {'accepted': true, 'terminal': null};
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
  }) {
    answers.add((leaseId, decision));
    final completer = Completer<ScannerInputReceipt>();
    pendingReceipts.add(completer);
    return completer.future;
  }

  /// fixture event payload를 이 세션 id · 세대로 바꿔 낸다(sequence · 나머지는 그대로).
  void emitWire(Map<String, dynamic> payload) {
    final session = lastSession!;
    events.add(
      ScannerEvent.fromPayload({
        ...payload,
        'session_id': session.id,
        'generation': session.generation,
      }),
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

String _buttonLabel(WidgetTester tester, String key) => tester
    .widgetList<Text>(
      find.descendant(of: _key(key), matching: find.byType(Text)),
    )
    .map((text) => text.data)
    .whereType<String>()
    .join(' ');

/// 탭 전환과 이벤트 → 알림 → 다시 그리기가 끝날 만큼 프레임을 넘긴다(가짜 시간).
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}

/// 셸을 띄우고 창을 연결해 스캔 탭 기본 고르기(학생 전체)로 시작한다. 컨트롤러 시계는 [clock]을 읽는다.
Future<ScanSessionController> _start(
  WidgetTester tester,
  _SectionService service, {
  Size size = const Size(2560, 1392),
  required DateTime Function() clock,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  _tab(tester).connectedTarget!.connect(_ready);
  await tester.pumpAndSettle();
  await tester.tap(_key('top-tab-scan'));
  await tester.pumpAndSettle();
  // C4(사용자 결정 2): 고르기 화면 학생 행 칩도 `백그라운드`만.
  expect(find.text('백그라운드 · 플래너를 계속 쓸 수 있습니다'), findsNothing);
  await tester.tap(_key('scan-pick-start'));
  await _settle(tester);
  final controller = _tab(tester).controller;
  controller.now = clock;
  expect(controller.stage, ScanSessionStage.running);
  expect(service.lastSession!.cooperativeInput, isTrue);
  return controller;
}

bool _enabled(WidgetTester tester, String key) =>
    _key(key).evaluate().isNotEmpty &&
    tester.widget<TonalButton>(_key(key)).onPressed != null;

/// 지금 화면이 [phase] 확인 패널인지(없으면 null = 패널 닫힘) 본다.
void _expectPanel(WidgetTester tester, ScanInputSectionPhase? phase) {
  if (phase == null) {
    expect(_key('scan-input-section-panel'), findsNothing);
    return;
  }
  expect(_key('scan-input-section-panel'), findsOneWidget);
  expect(_text(tester, 'scan-input-section-status'), switch (phase) {
    ScanInputSectionPhase.requested => _statusRequested,
    ScanInputSectionPhase.arming => _statusArming,
    ScanInputSectionPhase.active => _statusActive,
  });
  // 패널이 열려 있는 동안 `방금 읽은 학생` 자리를 대신한다.
  expect(_key('scan-run-recent-empty'), findsNothing);
  expect(
    _key('scan-input-section-approve'),
    phase == ScanInputSectionPhase.requested ? findsOneWidget : findsNothing,
  );
  expect(
    _key('scan-input-section-countdown'),
    phase == ScanInputSectionPhase.arming ? findsNothing : findsOneWidget,
  );
}

/// fixture case를 화면으로 재생한다. answer 요청은 버튼을 누르고(지금 lease · 세대에 맞을 때만 — 그 밖은 화면이 보내지 않음을
/// 확인), response는 보낸 요청의 receipt로 돌려준다. 단계마다 [_expectPanel]과 pause 문구를 본다.
Future<void> _replay(
  WidgetTester tester,
  String name,
  _SectionService service,
  ScanSessionController controller,
) async {
  final sentIds = <String>{};
  var completed = 0;
  for (final message in _timeline(name)) {
    final payload = Map<String, dynamic>.from(message['payload'] as Map);
    switch ((message['type'], message['method'])) {
      case ('request', 'scanner.session.start'):
      case ('response', 'scanner.session.start'):
        break;
      case ('request', 'scanner.session.cancel'):
        await tester.tap(_key('scan-run-cancel'));
        await tester.pump();
        expect(service.calls.last, 'cancel');
      case ('response', 'scanner.session.cancel'):
        break;
      case ('request', 'scanner.session.input.answer'):
        final before = service.answers.length;
        // 옛 세대 answer는 화면이 만들 수 없다(지금 세션으로만 보낸다) — 재생하지 않는다.
        if (payload['generation'] != service.lastSession!.generation) break;
        final current = controller.canAnswerInputSection;
        final key = payload['decision'] == 'approve'
            ? 'scan-input-section-approve'
            : 'scan-input-section-decline';
        if (current) {
          expect(_enabled(tester, key), isTrue, reason: '$name $key');
          await tester.tap(_key(key));
          await tester.pump();
          expect(service.answers, hasLength(before + 1));
          expect(service.answers.last.$1, payload['lease_id']);
          expect(service.answers.last.$2.wireName, payload['decision']);
          // 보낸 뒤에는 같은 lease에 다시 보낼 수 없다(연타 0).
          expect(controller.canAnswerInputSection, isFalse);
          sentIds.add(message['id'] as String);
        } else {
          // 중복 · 모순 · 옛 세대 · 끝난 뒤: 화면은 보내지 않는다.
          if (key == 'scan-input-section-approve') {
            await controller.approveInputSection();
          } else {
            await controller.declineInputSection();
          }
          expect(
            service.answers,
            hasLength(before),
            reason: '$name ${message['id']}',
          );
        }
      case ('response', 'scanner.session.input.answer'):
        if (!sentIds.contains(message['id'])) break;
        service.pendingReceipts[completed].complete(
          ScannerInputReceipt.fromWire(payload),
        );
        completed += 1;
        await _settle(tester);
        final section = controller.inputSection;
        if (payload['state'] == 'arming' &&
            section != null &&
            section.state == ScannerInputSectionState.requested) {
          _expectPanel(tester, ScanInputSectionPhase.arming);
        } else {
          // receipt는 active · ended를 되살리거나 바꾸지 않는다.
          _expectPanel(tester, controller.inputSectionPhase);
        }
      case ('event', _):
        service.emitWire(payload);
        await _settle(tester);
        switch (payload['event_kind']) {
          case 'input_section_required':
            _expectPanel(tester, ScanInputSectionPhase.requested);
            expect(_enabled(tester, 'scan-input-section-approve'), isTrue);
            expect(_enabled(tester, 'scan-input-section-decline'), isTrue);
            expect(
              _text(tester, 'scan-input-section-detail'),
              // SF1: 백엔드 실제 사용 기준 문구(사용자 결정 3).
              '게임 창을 앞에 두고 키 입력을 보냅니다. 게임 창을 뒤에 둔 채로는 할 수 없는 동작입니다.',
            );
          case 'input_section_active':
            _expectPanel(tester, ScanInputSectionPhase.active);
          case 'input_section_ended':
            _expectPanel(tester, null);
          case 'paused':
            _expectPanel(tester, null);
            expect(controller.control, ScannerControlState.paused);
            expect(_text(tester, 'scan-run-note'), controller.pausedLabel);
            expect(
              controller.pausedLabel,
              startsWith(switch (payload['reason']) {
                'input_section_declined' => '입력 전용 구간을 거절해 일시정지했습니다.',
                'input_section_expired' => '입력 전용 구간 시간이 지나 일시정지했습니다.',
                'input_section_unavailable' =>
                  '입력 전용 구간을 안전하게 시작하지 못해 일시정지했습니다.',
                _ => '마우스·키보드 입력이 감지되어 일시정지했습니다.',
              }),
            );
            expect(_buttonLabel(tester, 'scan-run-resume'), contains('이어서'));
          case 'terminal':
            expect(controller.stage, ScanSessionStage.terminal);
            expect(controller.inputSectionPhase, isNull);
            expect(_key('scan-input-section-panel'), findsNothing);
        }
    }
  }
}

void main() {
  final cases = {
    'approved': 1,
    'declined': 1,
    'expired': 1,
    'cancelled': 1,
    'input_interrupted': 1,
    'duplicate_answer': 1,
    'generation_changed': 2,
  };
  for (final MapEntry(key: name, value: generation) in cases.entries) {
    testWidgets('fixture timeline $name replays to the run view', (
      tester,
    ) async {
      final service = _SectionService(generation: generation);
      addTearDown(service.dispose);
      final clock = DateTime(2026, 11, 3, 12);
      final controller = await _start(tester, service, clock: () => clock);
      await _replay(tester, name, service, controller);
      // 한 lease에 많아야 한 번(expired · cancelled는 0번).
      expect(
        service.answers.length,
        name == 'expired' || name == 'cancelled' ? 0 : 1,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('C4 run copy: chip, two-line note and the input row', (
    tester,
  ) async {
    final service = _SectionService();
    addTearDown(service.dispose);
    final clock = DateTime(2026, 11, 3, 12);
    await _start(tester, service, clock: () => clock);
    expect(_buttonLabel(tester, 'scan-run-mode-chip'), '게임 창 사용');
    expect(
      _text(tester, 'scan-run-note'),
      '게임 창이 앞으로 나오니 기다려 주십시오.\n클릭이 필요한 구간은 승인을 묻습니다.',
    );
    expect(
      find.descendant(
        of: _key('scan-run-background-1'),
        matching: find.text('게임 창에 하면 멈춤'),
      ),
      findsOneWidget,
    );
    expect(find.text('자유롭게 사용'), findsNothing);
    expect(find.text('백그라운드 · 플래너를 계속 쓸 수 있습니다'), findsNothing);
  });

  testWidgets('approve is sent once: double tap and after ended send nothing', (
    tester,
  ) async {
    final service = _SectionService();
    addTearDown(service.dispose);
    final clock = DateTime(2026, 11, 3, 12);
    final controller = await _start(tester, service, clock: () => clock);
    final timeline = _timeline('approved');
    Map<String, dynamic> event(int index) =>
        timeline
                .where((item) => item['type'] == 'event')
                .elementAt(index)['payload']
            as Map<String, dynamic>;
    service.emitWire(event(1));
    await _settle(tester);
    _expectPanel(tester, ScanInputSectionPhase.requested);

    // 같은 프레임에서 두 번 — 하나만 간다.
    unawaited(controller.approveInputSection());
    unawaited(controller.approveInputSection());
    await tester.tap(_key('scan-input-section-approve'), warnIfMissed: false);
    await tester.pump();
    expect(service.answers, hasLength(1));
    expect(_enabled(tester, 'scan-input-section-approve'), isFalse);
    expect(_enabled(tester, 'scan-input-section-decline'), isFalse);

    // 응답 전에 active · ended가 먼저 와도 늦은 receipt는 패널을 되살리지 않는다.
    service.emitWire(event(2));
    await _settle(tester);
    _expectPanel(tester, ScanInputSectionPhase.active);
    service.emitWire(event(3));
    await _settle(tester);
    _expectPanel(tester, null);
    service.pendingReceipts.single.complete(
      const ScannerInputReceipt(
        accepted: true,
        state: ScannerInputSectionState.arming,
        reason: ScannerInputReceiptReason.approved,
      ),
    );
    await _settle(tester);
    _expectPanel(tester, null);
    expect(controller.inputSectionPhase, isNull);

    // 끝난 구간에는 보내지 않는다.
    await controller.approveInputSection();
    await controller.declineInputSection();
    expect(service.answers, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a receipt alone never turns arming into active', (tester) async {
    final service = _SectionService();
    addTearDown(service.dispose);
    final clock = DateTime(2026, 11, 3, 12);
    final controller = await _start(tester, service, clock: () => clock);
    final required = _timeline('approved').firstWhere(
      (item) =>
          item['type'] == 'event' &&
          (item['payload'] as Map)['event_kind'] == 'input_section_required',
    );
    service.emitWire(Map<String, dynamic>.from(required['payload'] as Map));
    await _settle(tester);
    await tester.tap(_key('scan-input-section-approve'));
    await tester.pump();
    service.pendingReceipts.single.complete(
      const ScannerInputReceipt(
        accepted: true,
        state: ScannerInputSectionState.arming,
        reason: ScannerInputReceiptReason.approved,
      ),
    );
    await _settle(tester);
    _expectPanel(tester, ScanInputSectionPhase.arming);
    // 시간이 지나도 active는 event로만 온다.
    await tester.pump(const Duration(seconds: 5));
    _expectPanel(tester, ScanInputSectionPhase.arming);
    expect(controller.inputSection!.state, ScannerInputSectionState.requested);
  });

  testWidgets('a refused answer keeps the request and shows why', (
    tester,
  ) async {
    final service = _SectionService();
    addTearDown(service.dispose);
    final clock = DateTime(2026, 11, 3, 12);
    final controller = await _start(tester, service, clock: () => clock);
    final required = _timeline('approved').firstWhere(
      (item) =>
          item['type'] == 'event' &&
          (item['payload'] as Map)['event_kind'] == 'input_section_required',
    );
    service.emitWire(Map<String, dynamic>.from(required['payload'] as Map));
    await _settle(tester);
    await tester.tap(_key('scan-input-section-approve'));
    await tester.pump();
    service.pendingReceipts.single.complete(
      const ScannerInputReceipt(
        accepted: false,
        state: ScannerInputSectionState.ended,
        reason: ScannerInputReceiptReason.expired,
      ),
    );
    await _settle(tester);
    _expectPanel(tester, ScanInputSectionPhase.requested);
    expect(_text(tester, 'scan-input-section-guide'), '승인 시간이 지났습니다');
    expect(controller.canAnswerInputSection, isFalse);
  });

  testWidgets('the reference countdown follows the controller clock', (
    tester,
  ) async {
    final service = _SectionService();
    addTearDown(service.dispose);
    var clock = DateTime(2026, 11, 3, 12);
    await _start(tester, service, clock: () => clock);
    final events = [
      for (final item in _timeline('approved'))
        if (item['type'] == 'event')
          Map<String, dynamic>.from(item['payload'] as Map),
    ];
    service.emitWire(events[1]);
    await _settle(tester);
    expect(
      _buttonLabel(tester, 'scan-input-section-countdown'),
      '남은 시간 약 60초 · 참고',
    );
    clock = clock.add(const Duration(seconds: 12));
    await tester.pump(const Duration(seconds: 1));
    expect(
      _buttonLabel(tester, 'scan-input-section-countdown'),
      '남은 시간 약 48초 · 참고',
    );
    clock = clock.add(const Duration(minutes: 5));
    await tester.pump(const Duration(seconds: 1));
    // 참고 표시는 0 아래로 내려가지 않고, 만료는 서버 event가 정한다.
    expect(
      _buttonLabel(tester, 'scan-input-section-countdown'),
      '남은 시간 약 0초 · 참고',
    );
    _expectPanel(tester, ScanInputSectionPhase.requested);
    service.emitWire(events[2]);
    await _settle(tester);
    expect(
      _buttonLabel(tester, 'scan-input-section-countdown'),
      '구간 상한 약 30초 · 참고',
    );
  });

  testWidgets('a service without the answer interface keeps buttons off', (
    tester,
  ) async {
    final service = _PlainService();
    addTearDown(service.dispose);
    await tester.binding.setSurfaceSize(const Size(2560, 1392));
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
    final required = _timeline('approved').firstWhere(
      (item) =>
          item['type'] == 'event' &&
          (item['payload'] as Map)['event_kind'] == 'input_section_required',
    );
    service.emitWire(Map<String, dynamic>.from(required['payload'] as Map));
    await _settle(tester);
    expect(controller.canAnswerInputSection, isFalse);
    expect(_enabled(tester, 'scan-input-section-approve'), isFalse);
    await controller.approveInputSection();
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
    testWidgets(
      'the panel fits ${size.width.toInt()}x${size.height.toInt()} in every phase',
      (tester) async {
        final service = _SectionService();
        addTearDown(service.dispose);
        final clock = DateTime(2026, 11, 3, 12);
        await _start(tester, service, size: size, clock: () => clock);
        final events = [
          for (final item in _timeline('approved'))
            if (item['type'] == 'event')
              Map<String, dynamic>.from(item['payload'] as Map),
        ];
        service.emitWire(events[1]);
        await _settle(tester);
        _expectPanel(tester, ScanInputSectionPhase.requested);
        expect(tester.takeException(), isNull);
        final panel = tester.getRect(_key('scan-input-section-panel'));
        final surface = tester.getRect(_key('scan-run-surface'));
        expect(panel.top, greaterThanOrEqualTo(surface.top));
        expect(panel.bottom, lessThanOrEqualTo(surface.bottom));
        expect(
          tester.getRect(_key('scan-input-section-approve')).bottom,
          lessThanOrEqualTo(panel.bottom),
        );
        await tester.tap(_key('scan-input-section-approve'));
        await tester.pump();
        service.pendingReceipts.single.complete(
          const ScannerInputReceipt(
            accepted: true,
            state: ScannerInputSectionState.arming,
            reason: ScannerInputReceiptReason.approved,
          ),
        );
        await _settle(tester);
        _expectPanel(tester, ScanInputSectionPhase.arming);
        expect(tester.takeException(), isNull);
        service.emitWire(events[2]);
        await _settle(tester);
        _expectPanel(tester, ScanInputSectionPhase.active);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

/// 답 인터페이스가 없는 서비스(Mock · 튜토리얼과 같은 자리) — 패널은 보이지만 버튼은 꺼진다.
class _PlainService extends MockAppService with F3dScannedHistory {
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  ScannerSession? lastSession;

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
    id: 'cp1b-plain',
    generation: 1,
    kind: kind,
    studentScanMode: studentScanMode,
    inputPolicy: scannerCooperativeInputPolicy,
  );

  void emitWire(Map<String, dynamic> payload) {
    final session = lastSession!;
    events.add(
      ScannerEvent.fromPayload({
        ...payload,
        'session_id': session.id,
        'generation': session.generation,
      }),
    );
  }

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}
