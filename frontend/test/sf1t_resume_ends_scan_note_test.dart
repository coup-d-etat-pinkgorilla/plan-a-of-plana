// SF1T · SF1T2(XB SF1R 계약 contracts/scanner-resume-effect-sf1r-v1.md, CF 2026-11-06 01:35): 학생 cooperative 시작만
// `resume_effect_version: 1`을 보내고, `resume_effect` 닫힌 4값을 세션 기준으로 strict하게 받아 일시정지 각주 꼬리를 그 값으로만
// 정한다(active 이력 추론 0 — XB 00:41 반례). contracts/fixtures/scanner_resume_effect_sf1r_v1.json을 직접 읽는다(복사 0).
// 실제 시간 대기 없음(이벤트 고리 · 위젯 시험 가짜 시간만).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/foreground_grant_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/student_scan_diagnostic.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

const _fixturePath = '../contracts/fixtures/scanner_resume_effect_sf1r_v1.json';

const _effectNames = ['continue', 'reapprove', 'terminal', 'unknown'];

/// CF 결정 꼬리(계약 문서 "Frontend copy").
const _tails = <String, String>{
  'terminal':
      '이어서를 누르면 끊긴 동작을 다시 하지 않고 스캔을 끝냅니다. 읽은 칸은 남아 있습니다. Esc를 누르면 지금 중지합니다.',
  'reapprove': '읽은 칸은 남아 있습니다. 이어서를 누르면 입력 전용 구간 승인을 다시 요청합니다. Esc를 누르면 중지합니다.',
  'continue': '읽은 칸은 남아 있습니다. 이어서를 누르면 계속하고, Esc를 누르면 중지합니다.',
  'unknown': '읽은 칸은 남아 있습니다. 이어서를 누르면 상태를 다시 확인합니다. Esc를 누르면 중지합니다.',
};

/// 값 없음(opt-in 안 한 세션) = 지금 꼬리.
const _legacyTail = '읽은 칸은 남아 있습니다. 이어서를 누르면 계속하고, Esc를 누르면 중지합니다.';

/// wire 사유 → 각주 첫 문장(바뀌지 않는다).
const _firstLines = <String, String>{
  'user': '직접 일시정지했습니다.',
  'input_detected': '마우스·키보드 입력이 감지되어 일시정지했습니다.',
  'target_minimized': '게임 창이 최소화되어 일시정지했습니다. 창을 다시 연 뒤 이어서를 누르십시오.',
  'input_section_expired': '입력 전용 구간 시간이 지나 일시정지했습니다.',
  'input_focus_changed':
      '스캔 중 다른 창이 앞으로 나와 일시정지했습니다. 게임 창을 앞으로 둔 뒤 이어서를 누르십시오.',
  'input_geometry_changed':
      '스캔 중 게임 창 크기나 위치가 바뀌어 일시정지했습니다. 게임 창을 확인한 뒤 이어서를 누르십시오.',
};

const _lease = '00000000-0000-4000-8000-0000000000e1';

// fixture timeline 자리(시험 첫 그룹이 꼴을 단언한다).
const _iStartRequest = 0;
const _iStartResponse = 1;
const _iPauseRequested = 2;
const _iSnapshotRequested = 3;
const _iPausedEvent = 4;
const _iPausedControl = 5;
const _iSnapshotPaused = 6;
const _iResumeRejected = 7;
const _iSnapshotRejected = 8;
const _iResumedEvent = 9;
const _iResumeAccepted = 10;
const _iSnapshotRunning = 11;

Map<String, dynamic> _fixture() =>
    jsonDecode(File(_fixturePath).readAsStringSync()) as Map<String, dynamic>;

List<Map<String, dynamic>> _cases() => [
  for (final item in _fixture()['cases'] as List)
    Map<String, dynamic>.from(item as Map),
];

Map<String, dynamic> _case(String name) =>
    _cases().firstWhere((item) => item['name'] == name);

List<Map<String, dynamic>> _timeline(Map<String, dynamic> item) => [
  for (final message in item['timeline'] as List)
    Map<String, dynamic>.from(message as Map),
];

Map<String, dynamic> _payload(Map<String, dynamic> message) =>
    Map<String, dynamic>.from(message['payload'] as Map);

String _sessionId(Map<String, dynamic> item) =>
    _payload(_timeline(item)[_iStartResponse])['session_id'] as String;

Map<String, dynamic> _envelope(Map<String, dynamic> payload) => {
  'protocol': 1,
  'type': 'event',
  'method': 'scanner.session.event',
  'payload': payload,
};

Map<String, dynamic> _event(
  int sequence,
  Map<String, dynamic> rest, {
  String sessionId = 's1',
  String scanKind = 'student',
}) => {
  'session_id': sessionId,
  'generation': 1,
  'sequence': sequence,
  'scan_kind': scanKind,
  ...rest,
};

Map<String, dynamic> _control(
  String state, {
  String? reason,
  bool accepted = false,
  String? terminal,
  Map<String, dynamic> extra = const {},
}) => {
  'accepted': accepted,
  'control_state': state,
  'reason': reason,
  'terminal': terminal,
  ...extra,
};

Map<String, dynamic> _snapshot(
  String state, {
  String? reason,
  String? terminal,
  String scanKind = 'student',
  bool policy = true,
  List<Map<String, dynamic>> events = const [],
  Map<String, dynamic> extra = const {},
}) => {
  'session_id': 's1',
  'generation': 1,
  'scan_kind': scanKind,
  'last_sequence': events.length,
  'control_state': state,
  'reason': reason,
  'terminal': terminal,
  'events': [for (final event in events) _envelope(event)],
  'candidates': <dynamic>[],
  if (policy) 'input_policy': scannerCooperativeInputPolicy,
  if (policy) 'input_section': null,
  ...extra,
};

Map<String, dynamic> _section(String state, {String? outcome}) => {
  'version': 1,
  'lease_id': _lease,
  'state': state,
  'operation': 'panel_transaction',
  'reason': 'detail_required',
  if (state == 'requested') ...{
    'request_timeout_ms': 60000,
    'max_active_ms': 30000,
    'idle_ms': 500,
    'arming_timeout_ms': 5000,
  },
  if (state == 'active') 'max_active_ms': 30000,
  if (state == 'ended') 'outcome': outcome,
};

/// 합성 opt-in 세션의 다른 자리 event(그 자리에 `resume_effect`를 얹어 거절을 본다).
final _otherEvents = <String, Map<String, dynamic>>{
  'phase': {'event_kind': 'phase', 'phase': 'scan'},
  'progress': {
    'event_kind': 'progress',
    'current': 1,
    'total': null,
    'message_key': 'scanner.student.complete',
  },
  'feedback': {
    'event_kind': 'feedback',
    'student_id': 'aris',
    'field': 'student_id',
    'values': <String, dynamic>{},
  },
  'diagnostic': {
    'event_kind': 'diagnostic',
    'code': 'synthetic',
    'message': 'synthetic',
  },
  'candidate': {
    'event_kind': 'candidate',
    'candidate': {
      'candidate_id': 'c1',
      'session_id': 's1',
      'generation': 1,
      'revision': 1,
      'scan_kind': 'student',
      'payload': {
        'version': 1,
        'student_id': 'aris',
        'values': {'level': 90},
      },
      'evidence': <dynamic>[],
      'review_required': false,
      'approved': false,
      'audit': <dynamic>[],
    },
  },
  'resumed': {'event_kind': 'resumed', 'reason': null},
  'terminal': {'event_kind': 'terminal', 'outcome': 'completed'},
  'input_section_required': {
    'event_kind': 'input_section_required',
    'input_section': _section('requested'),
  },
  'input_section_active': {
    'event_kind': 'input_section_active',
    'input_section': _section('active'),
  },
  'input_section_ended': {
    'event_kind': 'input_section_ended',
    'input_section': _section('ended', outcome: 'completed'),
  },
};

// ---- 서비스 · protocol 층 대역 ----

class _Process implements BackendProcessHandle {
  final StreamController<String> stdout = StreamController();
  final StreamController<String> stderr = StreamController();
  final Completer<int> exited = Completer();
  final List<String> writes = [];

  @override
  Stream<String> get stdoutLines => stdout.stream;
  @override
  Stream<String> get stderrLines => stderr.stream;
  @override
  Future<int> get exitCode => exited.future;
  @override
  void writeLine(String line) => writes.add(line);
  @override
  Future<void> closeInput() async {
    if (!exited.isCompleted) exited.complete(0);
  }

  @override
  bool terminate([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (!exited.isCompleted) exited.complete(-1);
    return true;
  }

  List<Map<String, dynamic>> requests(String method) => [
    for (final line in writes)
      if ((jsonDecode(line) as Map)['method'] == method)
        Map<String, dynamic>.from(jsonDecode(line) as Map),
  ];

  void respond(String method, Map<String, dynamic> payload) {
    stdout.add(
      jsonEncode({
        'protocol': 1,
        'id': requests(method).last['id'],
        'type': 'response',
        'method': method,
        'payload': payload,
      }),
    );
  }

  void event(Map<String, dynamic> payload) =>
      stdout.add(jsonEncode(_envelope(payload)));
}

/// 실제 PlanningProtocolClient(protocol 층) + ScannerProtocolClient(서비스 층), 가짜 process.
class _Harness {
  _Harness() {
    transport = PlanningProtocolClient(() async => process);
    scanner = ScannerProtocolClient(transport);
    _subscriptions = [
      scanner.scannerEvents.listen(events.add, onError: errors.add),
      transport.events.listen(wireEvents.add),
    ];
  }

  final process = _Process();
  late final PlanningProtocolClient transport;
  late final ScannerProtocolClient scanner;
  late final List<StreamSubscription<Object?>> _subscriptions;
  final events = <ScannerEvent>[];
  final errors = <Object>[];
  final wireEvents = <Map<String, dynamic>>[];

  bool get connected =>
      transport.connection.value == BackendConnection.connected;

  Future<void> open() => transport.start();

  Future<void> close() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await scanner.dispose();
    await transport.dispose();
  }

  Future<Map<String, dynamic>> exchange(
    String method,
    Map<String, dynamic> request,
    Map<String, dynamic> response,
  ) async {
    final result = transport.send(method, request);
    await pumpEventQueue();
    process.respond(method, response);
    return result;
  }

  Future<T> answer<T>(
    Future<T> Function() call,
    String method,
    Map<String, dynamic> payload,
  ) async {
    final result = call();
    await pumpEventQueue();
    process.respond(method, payload);
    return result;
  }

  /// 제품 경로: 학생 시작(opt-in 협상). 응답은 [response].
  Future<ScannerSession> startStudent({
    Map<String, dynamic> response = const {
      'session_id': 's1',
      'generation': 1,
      'scan_kind': 'student',
      'student_scan_mode': 'single',
      'input_policy': scannerCooperativeInputPolicy,
      'resume_effect_version': 1,
    },
  }) => answer(
    () => scanner.startScannerSession(ScannerKind.student, 'w1'),
    'scanner.session.start',
    response,
  );

  /// 제품 경로: 옵션 없는 기본 세션(아이템).
  Future<ScannerSession> startInventory({
    Map<String, dynamic> extra = const {},
  }) => answer(
    () => scanner.startScannerSession(
      ScannerKind.inventory,
      'w1',
      inventoryScanProfile: InventoryScanProfile.equipment,
    ),
    'scanner.session.start',
    {'session_id': 's1', 'generation': 1, 'scan_kind': 'inventory', ...extra},
  );

  /// protocol 층만 cooperative로 등록한다(`resume_effect_version` 없음 — 계약 legacy 세션).
  Future<ScannerSession> startCooperativeLegacy() async {
    await exchange(
      'scanner.session.start',
      {
        'scan_kind': 'student',
        'target_id': 'w1',
        'input_policy': scannerCooperativeInputPolicy,
      },
      {
        'session_id': 's1',
        'generation': 1,
        'scan_kind': 'student',
        'input_policy': scannerCooperativeInputPolicy,
      },
    );
    return const ScannerSession(
      id: 's1',
      generation: 1,
      kind: ScannerKind.student,
      inputPolicy: scannerCooperativeInputPolicy,
    );
  }
}

/// 비교 가능한 목록(fixture message 쪽 · 서비스 decode 쪽이 같은 꼴).
List<Object?> _expected(Map<String, dynamic> message) {
  final payload = _payload(message);
  return switch (message['method']) {
    'scanner.session.pause' || 'scanner.session.resume' => [
      payload['accepted'],
      payload['control_state'],
      payload['reason'],
      payload['terminal'],
      payload['resume_effect'],
    ],
    'scanner.session.snapshot' => [
      payload['control_state'],
      payload['reason'],
      payload['terminal'],
      payload['resume_effect_version'],
      payload['resume_effect'],
      [
        for (final event in payload['events'] as List)
          [
            ((event as Map)['payload'] as Map)['event_kind'],
            (event['payload'] as Map)['reason'],
            (event['payload'] as Map)['resume_effect'],
          ],
      ],
    ],
    _ => [payload['event_kind'], payload['reason'], payload['resume_effect']],
  };
}

List<Object?> _observedControl(ScannerSessionControl control) => [
  control.accepted,
  control.controlState.wireName,
  control.reason?.wireName,
  control.terminal,
  control.resumeEffect?.wireName,
];

List<Object?> _observedSnapshot(ScannerSessionSnapshot snapshot) => [
  snapshot.controlState.wireName,
  snapshot.reason?.wireName,
  snapshot.terminal,
  snapshot.resumeEffectVersion,
  snapshot.resumeEffect?.wireName,
  [
    for (final event in snapshot.events)
      [
        event.eventKind.wireName,
        event.pauseReason?.wireName,
        event.resumeEffect?.wireName,
      ],
  ],
];

List<Object?> _observedEvent(ScannerEvent event) => [
  event.eventKind.wireName,
  event.pauseReason?.wireName,
  event.resumeEffect?.wireName,
];

/// 서비스 층: 학생 opt-in은 제품 경로, legacy · inventory는 fixture 시작 요청으로 protocol 층에 등록하고 같은 서비스 메서드 ·
/// 같은 decoder를 쓴다(제품은 그 둘에 버전을 보내지 않는다).
Future<List<List<Object?>>> _replayService(
  _Harness harness,
  Map<String, dynamic> item,
) async {
  final timeline = _timeline(item);
  final start = _payload(timeline[_iStartResponse]);
  final optedIn = item['opted_in'] == true;
  final productPath = optedIn && item['scan_kind'] == 'student';
  final ScannerSession session;
  if (productPath) {
    session = await harness.startStudent(response: start);
    expect(session.reportsResumeEffect, isTrue);
  } else {
    await harness.exchange(
      'scanner.session.start',
      _payload(timeline[_iStartRequest]),
      start,
    );
    session = ScannerSession(
      id: start['session_id'] as String,
      generation: 1,
      kind: ScannerKindWire.fromWire(item['scan_kind'] as String),
      inputPolicy: scannerCooperativeInputPolicy,
      resumeEffectVersion: optedIn ? 1 : null,
    );
  }
  final observed = <List<Object?>>[];
  for (final message in timeline.skip(_iStartResponse + 1)) {
    final payload = _payload(message);
    switch (message['method']) {
      case 'scanner.session.pause':
        observed.add(
          _observedControl(
            await harness.answer(
              () => harness.scanner.pauseScannerSession(session),
              'scanner.session.pause',
              payload,
            ),
          ),
        );
      case 'scanner.session.resume':
        observed.add(
          _observedControl(
            await harness.answer(
              () => harness.scanner.resumeScannerSession(session),
              'scanner.session.resume',
              payload,
            ),
          ),
        );
      case 'scanner.session.snapshot':
        observed.add(
          _observedSnapshot(
            await harness.answer(
              () => harness.scanner.scannerSnapshot(session),
              'scanner.session.snapshot',
              payload,
            ),
          ),
        );
      default:
        final before = harness.events.length;
        harness.process.event(payload);
        await pumpEventQueue();
        if (productPath) {
          expect(harness.events, hasLength(before + 1));
          observed.add(_observedEvent(harness.events.last));
        } else {
          observed.add(
            _observedEvent(ScannerEvent.fromEnvelope(harness.wireEvents.last)),
          );
        }
    }
  }
  expect(harness.errors, isEmpty, reason: '${item['name']}');
  expect(harness.connected, isTrue, reason: '${item['name']}');
  return observed;
}

// ---- 컨트롤러 대역 ----

class _Service extends MockAppService
    with F3dScannedHistory
    implements ScannerInputSectionService {
  _Service({this.sessionId = 's1', this.resumeEffectVersion = 1});

  final String sessionId;
  final int? resumeEffectVersion;
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<String> calls = [];
  ScannerSession? lastSession;
  Map<String, dynamic>? snapshot;
  Map<String, dynamic>? nextControl;
  Completer<void>? holdPause;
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
  }) async => lastSession = ScannerSession(
    id: sessionId,
    generation: 1,
    kind: kind,
    studentScanMode: studentScanMode,
    inputPolicy: scannerCooperativeInputPolicy,
    resumeEffectVersion: resumeEffectVersion,
  );

  @override
  Future<ScannerSessionControl> pauseScannerSession(
    ScannerSession session,
  ) async {
    calls.add('pause');
    final control = ScannerSessionControl.fromWire(nextControl!);
    await holdPause?.future;
    return control;
  }

  @override
  Future<ScannerSessionControl> resumeScannerSession(
    ScannerSession session,
  ) async {
    calls.add('resume');
    return ScannerSessionControl.fromWire(nextControl!);
  }

  @override
  Future<ScannerSessionSnapshot> scannerSnapshot(
    ScannerSession session,
  ) async => ScannerSessionSnapshot.fromWire(snapshot!);

  @override
  Future<ScannerInputReceipt> answerScannerInputSection(
    ScannerSession session, {
    required String leaseId,
    required ScannerInputDecision decision,
  }) => throw UnimplementedError('no section answers in SF1T');

  void deliver(Map<String, dynamic> message) =>
      events.add(ScannerEvent.fromEnvelope(message));

  void emit(Map<String, dynamic> rest) {
    final session = lastSession!;
    events.add(
      ScannerEvent.fromPayload({
        'session_id': session.id,
        'generation': session.generation,
        'sequence': ++_sequence,
        'scan_kind': 'student',
        ...rest,
      }),
    );
  }

  void section(String kind, String state, {String? outcome}) => emit({
    'event_kind': kind,
    'input_section': _section(state, outcome: outcome),
  });

  void paused(String reason, [String? effect]) => emit({
    'event_kind': 'paused',
    'reason': reason,
    'resume_effect': ?effect,
  });

  void resumed() => emit({'event_kind': 'resumed', 'reason': null});

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

/// IFG4: 앞 창 판정은 runner 하나 — 가짜 runner가 다른 프로세스가 앞이라고 답한다(실제 채널 호출 0).
class _NotForegroundRunner implements ForegroundGrantService {
  const _NotForegroundRunner();

  @override
  Future<ForegroundGrantResult> allowBackendForeground(int pid) async =>
      const ForegroundGrantResult(
        ForegroundGrantCode.notForeground,
        owner: ForegroundOwner.other,
      );
}

Future<void> _settle(WidgetTester tester) async {
  for (var step = 0; step < 5; step += 1) {
    await tester.pump(const Duration(milliseconds: 1));
  }
}

Future<ScanSessionController> _startStudent(
  WidgetTester tester,
  _Service service,
) async {
  addTearDown(service.dispose);
  final controller = ScanSessionController(service: service)
    ..foregroundGrantService = const _NotForegroundRunner()
    ..now = () => DateTime.utc(2026, 11, 6, 3, 10);
  addTearDown(controller.dispose);
  controller.ensureStarted();
  await tester.pump();
  final profiles = await service.listProfiles();
  unawaited(
    controller.selectProfile(
      profiles.firstWhere(
        (profile) => profile.selected,
        orElse: () => profiles.first,
      ),
    ),
  );
  await tester.pump();
  controller.chooseTarget('mock-window');
  await tester.pump();
  controller.pickStudent(StudentScanMode.single);
  unawaited(controller.startPick());
  await _settle(tester);
  expect(controller.stage, ScanSessionStage.running);
  return controller;
}

// ---- 셸 화면(1266×713 + 앞선 실패 배너) ----

const _ready = ScannerTarget(
  id: 'mock-window',
  title: 'Mock Blue Archive',
  status: ScannerTargetStatus.ready,
  foreground: true,
  clientWidth: 2560,
  clientHeight: 1440,
  game: ScannerTargetGame.blueArchive,
);

/// 앞선 실패 배너 높이(S6FL2 시험 측정값).
const _bannerHeight = 120.0;

Finder _key(String key) => find.byKey(ValueKey(key));

ScanTabPage _tab(WidgetTester tester) =>
    tester.widget<ScanTabPage>(find.byType(ScanTabPage, skipOffstage: false));

Future<void> _settleShell(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}

void _expectWithin(
  WidgetTester tester,
  Finder finder,
  Rect area, {
  required String reason,
}) {
  expect(finder, findsOneWidget, reason: reason);
  final rect = tester.getRect(finder);
  final window = Offset.zero & tester.view.physicalSize;
  for (final bounds in [area, window]) {
    expect(rect.left, greaterThanOrEqualTo(bounds.left - 0.5), reason: reason);
    expect(rect.right, lessThanOrEqualTo(bounds.right + 0.5), reason: reason);
    expect(rect.top, greaterThanOrEqualTo(bounds.top - 0.5), reason: reason);
    expect(rect.bottom, lessThanOrEqualTo(bounds.bottom + 0.5), reason: reason);
  }
}

void main() {
  group('contracts fixture 직접 소비', () {
    test('6 timeline: 4값 · legacy · inventory, 같은 자리 꼴', () {
      final cases = _cases();
      expect(_fixture()['resume_effect_version'], 1);
      expect(
        [for (final item in cases) item['name']],
        [..._effectNames, 'legacy_no_new_keys', 'inventory_opt_in'],
      );
      for (final item in cases) {
        final timeline = _timeline(item);
        final name = item['name'];
        expect(timeline, hasLength(12), reason: '$name');
        expect(
          _payload(timeline[_iPauseRequested])['control_state'],
          'pause_requested',
        );
        expect(
          _payload(timeline[_iSnapshotRequested])['control_state'],
          'pause_requested',
        );
        expect(_payload(timeline[_iPausedEvent])['event_kind'], 'paused');
        expect(_payload(timeline[_iPausedControl])['control_state'], 'paused');
        expect(_payload(timeline[_iSnapshotPaused])['control_state'], 'paused');
        expect(_payload(timeline[_iResumeRejected])['accepted'], isFalse);
        expect(
          _payload(timeline[_iResumeRejected])['reason'],
          'target_minimized',
        );
        expect(
          _payload(timeline[_iSnapshotRejected])['reason'],
          'target_minimized',
        );
        expect(_payload(timeline[_iResumedEvent])['event_kind'], 'resumed');
        expect(_payload(timeline[_iResumeAccepted])['accepted'], isTrue);
        expect(
          _payload(timeline[_iSnapshotRunning])['control_state'],
          'running',
        );
      }
    });

    test('닫힌 4값 enum = fixture 값, 그 밖은 거절', () {
      expect(
        ScannerResumeEffect.values.map((item) => item.wireName),
        _effectNames,
      );
      for (final bad in <Object?>[null, 'active', 'CONTINUE', 1, false]) {
        expect(
          () => ScannerResumeEffect.fromWire(bad),
          throwsFormatException,
          reason: '$bad',
        );
      }
    });
  });

  group('protocol 층(PlanningProtocolClient): 6 timeline 그대로 통과', () {
    for (final item in _cases()) {
      test('${item['name']}', () async {
        final harness = _Harness();
        addTearDown(harness.close);
        await harness.open();
        final timeline = _timeline(item);
        final sessionId = _sessionId(item);
        final start = await harness.exchange(
          'scanner.session.start',
          _payload(timeline[_iStartRequest]),
          _payload(timeline[_iStartResponse]),
        );
        expect(start, _payload(timeline[_iStartResponse]));
        for (final message in timeline.skip(_iStartResponse + 1)) {
          final payload = _payload(message);
          if (message['type'] == 'response') {
            final result = await harness.exchange(message['method'] as String, {
              'session_id': sessionId,
              'generation': 1,
            }, payload);
            expect(result, payload);
          } else {
            final before = harness.wireEvents.length;
            harness.process.event(payload);
            await pumpEventQueue();
            expect(harness.wireEvents, hasLength(before + 1));
            expect(harness.wireEvents.last['payload'], payload);
          }
          expect(harness.connected, isTrue, reason: '${message['method']}');
        }
      });
    }
  });

  group('서비스 층(ScannerProtocolClient): 6 timeline decode = fixture', () {
    for (final item in _cases()) {
      test('${item['name']}', () async {
        final harness = _Harness();
        addTearDown(harness.close);
        await harness.open();
        final observed = await _replayService(harness, item);
        expect(observed, [
          for (final message in _timeline(item).skip(_iStartResponse + 1))
            _expected(message),
        ]);
      });
    }
  });

  group('시작 요청 바이트', () {
    late _Harness harness;

    setUp(() async {
      harness = _Harness();
      await harness.open();
    });

    tearDown(() => harness.close());

    Map<String, dynamic> lastStart() => Map<String, dynamic>.from(
      harness.process.requests('scanner.session.start').last['payload'] as Map,
    );

    test('학생 cooperative만 resume_effect_version: 1', () async {
      final session = await harness.startStudent();
      expect(session.cooperativeInput, isTrue);
      expect(session.reportsResumeEffect, isTrue);
      expect(lastStart(), {
        'scan_kind': 'student',
        'target_id': 'w1',
        'student_scan_mode': 'single',
        'include_diagnostics': true,
        'input_policy': scannerCooperativeInputPolicy,
        'resume_effect_version': 1,
      });
    });

    test('아이템은 지금 요청 그대로', () async {
      final session = await harness.startInventory();
      expect(session.reportsResumeEffect, isFalse);
      expect(lastStart(), {
        'scan_kind': 'inventory',
        'target_id': 'w1',
        'inventory_scan_profile': InventoryScanProfile.equipment.wireName,
      });
    });

    test('전술 로비는 지금 요청 그대로', () async {
      final session = await harness.answer(
        () => harness.scanner.startScannerSession(
          ScannerKind.tacticalLobby,
          'w1',
        ),
        'scanner.session.start',
        {'session_id': 's1', 'generation': 1, 'scan_kind': 'tactical_lobby'},
      );
      expect(session.reportsResumeEffect, isFalse);
      expect(lastStart(), {'scan_kind': 'tactical_lobby', 'target_id': 'w1'});
    });
  });

  group('음성: start 응답 echo', () {
    late _Harness harness;

    setUp(() async {
      harness = _Harness();
      await harness.open();
    });

    tearDown(() => harness.close());

    const base = {
      'session_id': 's1',
      'generation': 1,
      'scan_kind': 'student',
      'student_scan_mode': 'single',
      'input_policy': scannerCooperativeInputPolicy,
    };

    test('학생: echo 없음 → 협상 실패 · 취소 요청', () async {
      final started = harness.scanner.startScannerSession(
        ScannerKind.student,
        'w1',
      );
      await pumpEventQueue();
      harness.process.respond('scanner.session.start', base);
      await pumpEventQueue();
      expect(harness.process.requests('scanner.session.cancel'), hasLength(1));
      harness.process.respond('scanner.session.cancel', {'accepted': true});
      await expectLater(started, throwsA(isA<ScannerInputPolicyException>()));
      expect(harness.connected, isTrue);
    });

    for (final bad in <Object?>[2, '1', true, null, 1.5]) {
      test('학생: echo $bad → protocol 거절', () async {
        final started = harness.scanner.startScannerSession(
          ScannerKind.student,
          'w1',
        );
        await pumpEventQueue();
        harness.process.respond('scanner.session.start', {
          ...base,
          'resume_effect_version': bad,
        });
        await expectLater(started, throwsA(isA<BackendProtocolException>()));
        expect(harness.connected, isFalse);
      });
    }

    test('보내지 않은 세션(아이템)의 echo → protocol 거절', () async {
      await expectLater(
        harness.startInventory(extra: {'resume_effect_version': 1}),
        throwsA(isA<BackendProtocolException>()),
      );
      expect(harness.connected, isFalse);
    });
  });

  group('음성: opt-in 안 한 세션에 resume_effect', () {
    late _Harness harness;

    setUp(() async {
      harness = _Harness();
      await harness.open();
    });

    tearDown(() => harness.close());

    final starters = <String, Future<ScannerSession> Function(_Harness)>{
      '기본 세션(아이템)': (harness) => harness.startInventory(),
      'cooperative legacy': (harness) => harness.startCooperativeLegacy(),
    };
    for (final MapEntry(key: label, value: start) in starters.entries) {
      final kind = label == '기본 세션(아이템)' ? 'inventory' : 'student';
      final policy = kind == 'student';

      test('$label: paused event', () async {
        await start(harness);
        harness.process.event(
          _event(1, {
            'event_kind': 'paused',
            'reason': 'user',
            'resume_effect': 'continue',
          }, scanKind: kind),
        );
        await pumpEventQueue();
        expect(harness.connected, isFalse);
        expect(harness.wireEvents, isEmpty);
      });

      test('$label: control', () async {
        final session = await start(harness);
        await expectLater(
          harness.answer(
            () => harness.scanner.pauseScannerSession(session),
            'scanner.session.pause',
            _control(
              'paused',
              reason: 'user',
              extra: {'resume_effect': 'continue'},
            ),
          ),
          throwsA(isA<BackendProtocolException>()),
        );
        expect(harness.connected, isFalse);
      });

      test('$label: snapshot 최상위', () async {
        final session = await start(harness);
        await expectLater(
          harness.answer(
            () => harness.scanner.scannerSnapshot(session),
            'scanner.session.snapshot',
            _snapshot(
              'paused',
              reason: 'user',
              scanKind: kind,
              policy: policy,
              extra: {'resume_effect': 'continue'},
            ),
          ),
          throwsA(isA<BackendProtocolException>()),
        );
        expect(harness.connected, isFalse);
      });

      test('$label: snapshot echo', () async {
        final session = await start(harness);
        await expectLater(
          harness.answer(
            () => harness.scanner.scannerSnapshot(session),
            'scanner.session.snapshot',
            _snapshot(
              'running',
              scanKind: kind,
              policy: policy,
              extra: {'resume_effect_version': 1},
            ),
          ),
          throwsA(isA<BackendProtocolException>()),
        );
        expect(harness.connected, isFalse);
      });

      test('$label: snapshot.events 안 paused', () async {
        final session = await start(harness);
        await expectLater(
          harness.answer(
            () => harness.scanner.scannerSnapshot(session),
            'scanner.session.snapshot',
            _snapshot(
              'running',
              scanKind: kind,
              policy: policy,
              events: [
                _event(1, {
                  'event_kind': 'paused',
                  'reason': 'user',
                  'resume_effect': 'continue',
                }, scanKind: kind),
              ],
            ),
          ),
          throwsA(isA<BackendProtocolException>()),
        );
        expect(harness.connected, isFalse);
      });
    }

    // protocol 층이 opt-in으로 아는 세션 id라도 서비스 층 세션이 opt-in이 아니면 서비스 층이 따로 거절한다(겹 방어).
    group('서비스 층 단독', () {
      Future<ScannerSession> optedAtProtocolOnly() async {
        await harness.exchange(
          'scanner.session.start',
          {
            'scan_kind': 'student',
            'target_id': 'w1',
            'input_policy': scannerCooperativeInputPolicy,
            'resume_effect_version': 1,
          },
          {
            'session_id': 's1',
            'generation': 1,
            'scan_kind': 'student',
            'input_policy': scannerCooperativeInputPolicy,
            'resume_effect_version': 1,
          },
        );
        return const ScannerSession(
          id: 's1',
          generation: 1,
          kind: ScannerKind.student,
          inputPolicy: scannerCooperativeInputPolicy,
        );
      }

      test('control → FormatException, 연결 유지', () async {
        final session = await optedAtProtocolOnly();
        await expectLater(
          harness.answer(
            () => harness.scanner.pauseScannerSession(session),
            'scanner.session.pause',
            _control(
              'paused',
              reason: 'user',
              extra: {'resume_effect': 'continue'},
            ),
          ),
          throwsFormatException,
        );
        expect(harness.connected, isTrue);
      });

      test('snapshot echo → 협상 어긋남 · 취소 요청', () async {
        final session = await optedAtProtocolOnly();
        final snapshot = harness.scanner.scannerSnapshot(session);
        await pumpEventQueue();
        harness.process.respond(
          'scanner.session.snapshot',
          _snapshot('running', extra: {'resume_effect_version': 1}),
        );
        await pumpEventQueue();
        harness.process.respond('scanner.session.cancel', {'accepted': true});
        await expectLater(
          snapshot,
          throwsA(isA<ScannerInputPolicyException>()),
        );
      });
    });
  });

  group('음성: opt-in 세션에 없음', () {
    late _Harness harness;
    late ScannerSession session;

    setUp(() async {
      harness = _Harness();
      await harness.open();
      session = await harness.startStudent();
    });

    tearDown(() => harness.close());

    test('paused event → protocol 거절', () async {
      harness.process.event(
        _event(1, {'event_kind': 'paused', 'reason': 'user'}),
      );
      await pumpEventQueue();
      expect(harness.connected, isFalse);
      expect(harness.events, isEmpty);
    });

    for (final state in const ['pause_requested', 'paused']) {
      test('control $state → protocol 거절', () async {
        await expectLater(
          harness.answer(
            () => harness.scanner.pauseScannerSession(session),
            'scanner.session.pause',
            _control(state, reason: 'user'),
          ),
          throwsA(isA<BackendProtocolException>()),
        );
        expect(harness.connected, isFalse);
      });

      test('snapshot 최상위 $state → protocol 거절', () async {
        await expectLater(
          harness.answer(
            () => harness.scanner.scannerSnapshot(session),
            'scanner.session.snapshot',
            _snapshot(
              state,
              reason: 'user',
              extra: {'resume_effect_version': 1},
            ),
          ),
          throwsA(isA<BackendProtocolException>()),
        );
        expect(harness.connected, isFalse);
      });
    }

    test('snapshot.events 안 paused → protocol 거절', () async {
      await expectLater(
        harness.answer(
          () => harness.scanner.scannerSnapshot(session),
          'scanner.session.snapshot',
          _snapshot(
            'running',
            events: [
              _event(1, {'event_kind': 'paused', 'reason': 'user'}),
            ],
            extra: {'resume_effect_version': 1},
          ),
        ),
        throwsA(isA<BackendProtocolException>()),
      );
      expect(harness.connected, isFalse);
    });

    test('snapshot echo 없음 → 협상 어긋남 · 취소 요청', () async {
      final snapshot = harness.scanner.scannerSnapshot(session);
      await pumpEventQueue();
      harness.process.respond('scanner.session.snapshot', _snapshot('running'));
      await pumpEventQueue();
      expect(harness.process.requests('scanner.session.cancel'), hasLength(1));
      harness.process.respond('scanner.session.cancel', {'accepted': true});
      await expectLater(snapshot, throwsA(isA<ScannerInputPolicyException>()));
      expect(harness.connected, isTrue);
    });

    test('snapshot echo 없이 값만 → protocol 거절', () async {
      await expectLater(
        harness.answer(
          () => harness.scanner.scannerSnapshot(session),
          'scanner.session.snapshot',
          _snapshot(
            'paused',
            reason: 'user',
            extra: {'resume_effect': 'continue'},
          ),
        ),
        throwsA(isA<BackendProtocolException>()),
      );
      expect(harness.connected, isFalse);
    });

    test('서비스 층 단독: 세션만 opt-in이면 control · paused event 거절', () async {
      final other = _Harness();
      addTearDown(other.close);
      await other.open();
      await other.startCooperativeLegacy();
      const opted = ScannerSession(
        id: 's1',
        generation: 1,
        kind: ScannerKind.student,
        inputPolicy: scannerCooperativeInputPolicy,
        resumeEffectVersion: 1,
      );
      await expectLater(
        other.answer(
          () => other.scanner.pauseScannerSession(opted),
          'scanner.session.pause',
          _control('paused', reason: 'user'),
        ),
        throwsFormatException,
      );
      expect(other.connected, isTrue);
    });
  });

  group('음성: 모르는 값 · null', () {
    for (final bad in <Object?>[null, 'active', 'CONTINUE', 1, false]) {
      group('값 $bad', () {
        late _Harness harness;
        late ScannerSession session;

        setUp(() async {
          harness = _Harness();
          await harness.open();
          session = await harness.startStudent();
        });

        tearDown(() => harness.close());

        test('paused event', () async {
          harness.process.event(
            _event(1, {
              'event_kind': 'paused',
              'reason': 'user',
              'resume_effect': bad,
            }),
          );
          await pumpEventQueue();
          expect(harness.connected, isFalse);
        });

        test('control', () async {
          await expectLater(
            harness.answer(
              () => harness.scanner.pauseScannerSession(session),
              'scanner.session.pause',
              _control('paused', reason: 'user', extra: {'resume_effect': bad}),
            ),
            throwsA(isA<BackendProtocolException>()),
          );
        });

        test('snapshot 최상위', () async {
          await expectLater(
            harness.answer(
              () => harness.scanner.scannerSnapshot(session),
              'scanner.session.snapshot',
              _snapshot(
                'paused',
                reason: 'user',
                extra: {'resume_effect_version': 1, 'resume_effect': bad},
              ),
            ),
            throwsA(isA<BackendProtocolException>()),
          );
        });

        test('snapshot.events 안', () async {
          await expectLater(
            harness.answer(
              () => harness.scanner.scannerSnapshot(session),
              'scanner.session.snapshot',
              _snapshot(
                'running',
                events: [
                  _event(1, {
                    'event_kind': 'paused',
                    'reason': 'user',
                    'resume_effect': bad,
                  }),
                ],
                extra: {'resume_effect_version': 1},
              ),
            ),
            throwsA(isA<BackendProtocolException>()),
          );
        });

        test('decoder 단독', () {
          expect(
            () => ScannerEvent.fromPayload(
              _event(1, {
                'event_kind': 'paused',
                'reason': 'user',
                'resume_effect': bad,
              }),
            ),
            throwsFormatException,
          );
          expect(
            () => ScannerSessionControl.fromWire(
              _control('paused', reason: 'user', extra: {'resume_effect': bad}),
            ),
            throwsFormatException,
          );
          expect(
            () => ScannerSessionSnapshot.fromWire(
              _snapshot(
                'paused',
                reason: 'user',
                extra: {'resume_effect_version': 1, 'resume_effect': bad},
              ),
            ),
            throwsFormatException,
          );
        });
      });
    }
  });

  group('음성: 다른 자리', () {
    late _Harness harness;
    late ScannerSession session;

    setUp(() async {
      harness = _Harness();
      await harness.open();
      session = await harness.startStudent();
    });

    tearDown(() => harness.close());

    for (final MapEntry(key: name, value: rest) in _otherEvents.entries) {
      test('$name event: 원래 꼴은 통과, 값을 얹으면 거절', () async {
        expect(
          () => ScannerEvent.fromPayload(
            _event(1, {...rest, 'resume_effect': 'continue'}),
          ),
          throwsFormatException,
        );
        harness.process.event(_event(1, rest));
        await pumpEventQueue();
        expect(harness.connected, isTrue, reason: '$name 원래 꼴');
        harness.process.event(
          _event(2, {...rest, 'resume_effect': 'continue'}),
        );
        await pumpEventQueue();
        expect(harness.connected, isFalse, reason: '$name + resume_effect');
      });
    }

    test('running control', () async {
      await expectLater(
        harness.answer(
          () => harness.scanner.resumeScannerSession(session),
          'scanner.session.resume',
          _control(
            'running',
            accepted: true,
            extra: {'resume_effect': 'continue'},
          ),
        ),
        throwsA(isA<BackendProtocolException>()),
      );
    });

    test('terminal control', () async {
      await expectLater(
        harness.answer(
          () => harness.scanner.resumeScannerSession(session),
          'scanner.session.resume',
          _control(
            'terminal',
            terminal: 'failed',
            extra: {'resume_effect': 'terminal'},
          ),
        ),
        throwsA(isA<BackendProtocolException>()),
      );
    });

    test('running snapshot', () async {
      await expectLater(
        harness.answer(
          () => harness.scanner.scannerSnapshot(session),
          'scanner.session.snapshot',
          _snapshot(
            'running',
            extra: {'resume_effect_version': 1, 'resume_effect': 'continue'},
          ),
        ),
        throwsA(isA<BackendProtocolException>()),
      );
    });

    test('terminal snapshot', () async {
      await expectLater(
        harness.answer(
          () => harness.scanner.scannerSnapshot(session),
          'scanner.session.snapshot',
          _snapshot(
            'terminal',
            terminal: 'failed',
            extra: {'resume_effect_version': 1, 'resume_effect': 'terminal'},
          ),
        ),
        throwsA(isA<BackendProtocolException>()),
      );
    });

    test('decoder 단독: running · terminal control과 snapshot', () {
      expect(
        () => ScannerSessionControl.fromWire(
          _control(
            'running',
            accepted: true,
            extra: {'resume_effect': 'continue'},
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => ScannerSessionSnapshot.fromWire(
          _snapshot(
            'running',
            extra: {'resume_effect_version': 1, 'resume_effect': 'continue'},
          ),
        ),
        throwsFormatException,
      );
    });
  });

  group('음성: pause_requested는 unknown만', () {
    for (final effect in const ['continue', 'reapprove', 'terminal']) {
      test('$effect: control · snapshot · decoder', () async {
        final harness = _Harness();
        addTearDown(harness.close);
        await harness.open();
        final session = await harness.startStudent();
        expect(
          () => ScannerSessionControl.fromWire(
            _control(
              'pause_requested',
              reason: 'user',
              extra: {'resume_effect': effect},
            ),
          ),
          throwsFormatException,
        );
        expect(
          () => ScannerSessionSnapshot.fromWire(
            _snapshot(
              'pause_requested',
              reason: 'user',
              extra: {'resume_effect_version': 1, 'resume_effect': effect},
            ),
          ),
          throwsFormatException,
        );
        await expectLater(
          harness.answer(
            () => harness.scanner.pauseScannerSession(session),
            'scanner.session.pause',
            _control(
              'pause_requested',
              reason: 'user',
              extra: {'resume_effect': effect},
            ),
          ),
          throwsA(isA<BackendProtocolException>()),
        );
        expect(harness.connected, isFalse);
      });
    }
  });

  group('컨트롤러: fixture 값 → 각주 꼬리', () {
    for (final name in [..._effectNames, 'legacy_no_new_keys']) {
      testWidgets('$name: 정지 처리 중 → paused → 재접속 → 거절 유지 → resume 뒤 지움', (
        tester,
      ) async {
        final item = _case(name);
        final optedIn = item['opted_in'] == true;
        final timeline = _timeline(item);
        final service = _Service(
          sessionId: _sessionId(item),
          resumeEffectVersion: optedIn ? 1 : null,
        );
        final controller = await _startStudent(tester, service);
        final wire = _payload(timeline[_iPausedEvent])['reason'] as String;
        final tail = optedIn ? _tails[name]! : _legacyTail;
        final effect = optedIn ? ScannerResumeEffect.fromWire(name) : null;

        // pause_requested: 지금 동작 그대로(일시정지 문구 없음).
        service.nextControl = _payload(timeline[_iPauseRequested]);
        unawaited(controller.pause());
        await _settle(tester);
        expect(controller.control, ScannerControlState.pauseRequested);
        expect(controller.pausedLabel, isNull);
        expect(
          controller.resumeEffect,
          optedIn ? ScannerResumeEffect.unknown : null,
        );
        service.snapshot = _payload(timeline[_iSnapshotRequested]);
        await controller.recoverSnapshot();
        await _settle(tester);
        expect(controller.control, ScannerControlState.pauseRequested);
        expect(controller.pausedLabel, isNull);

        // paused event.
        service.deliver(timeline[_iPausedEvent]);
        await _settle(tester);
        expect(controller.control, ScannerControlState.paused);
        expect(controller.resumeEffect, effect);
        expect(controller.pausedLabel, '${_firstLines[wire]} $tail');

        // 재접속 snapshot: 같은 값 · 같은 문구.
        service.snapshot = _payload(timeline[_iSnapshotPaused]);
        await controller.recoverSnapshot();
        await _settle(tester);
        expect(controller.resumeEffect, effect);
        expect(controller.pausedLabel, '${_firstLines[wire]} $tail');

        // 대상 창 미준비로 거절: 사유만 바뀌고 값은 유지.
        service.nextControl = _payload(timeline[_iResumeRejected]);
        await controller.resume();
        await _settle(tester);
        expect(controller.control, ScannerControlState.paused);
        expect(controller.pauseReason, ScannerPauseReason.targetMinimized);
        expect(controller.resumeEffect, effect);
        expect(
          controller.pausedLabel,
          '${_firstLines['target_minimized']} $tail',
        );
        service.snapshot = _payload(timeline[_iSnapshotRejected]);
        await controller.recoverSnapshot();
        await _settle(tester);
        expect(controller.resumeEffect, effect);
        expect(
          controller.pausedLabel,
          '${_firstLines['target_minimized']} $tail',
        );

        // 받아들인 이어서: resumed에서 지운다, running snapshot에도 값이 없다(지난 paused는 events에 그대로).
        service.nextControl = _payload(timeline[_iResumeAccepted]);
        unawaited(controller.resume());
        service.deliver(timeline[_iResumedEvent]);
        await _settle(tester);
        expect(controller.control, ScannerControlState.running);
        expect(controller.resumeEffect, isNull);
        expect(controller.pausedLabel, isNull);
        final running = _payload(timeline[_iSnapshotRunning]);
        service.snapshot = running;
        await controller.recoverSnapshot();
        await _settle(tester);
        expect(controller.control, ScannerControlState.running);
        expect(controller.resumeEffect, isNull);
        expect(controller.pausedLabel, isNull);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('terminal event에서 지운다', (tester) async {
      final service = _Service();
      final controller = await _startStudent(tester, service);
      service.paused('input_focus_changed', 'terminal');
      await _settle(tester);
      expect(controller.resumeEffect, ScannerResumeEffect.terminal);
      service.resumed();
      await _settle(tester);
      expect(controller.resumeEffect, isNull);
      service.emit({
        'event_kind': 'terminal',
        'outcome': 'failed',
        'error': {
          'code': 'input_focus_changed',
          'message': 'input target changed',
        },
      });
      await _settle(tester);
      expect(controller.stage, ScanSessionStage.terminal);
      expect(controller.resumeEffect, isNull);
      expect(controller.pausedLabel, isNull);
    });

    testWidgets('paused가 끝나면 값도 끝: 끝난 뒤 새 시작에 남지 않는다', (tester) async {
      final service = _Service();
      final controller = await _startStudent(tester, service);
      service.paused('input_section_expired', 'reapprove');
      await _settle(tester);
      expect(controller.resumeEffect, ScannerResumeEffect.reapprove);
      service.emit({'event_kind': 'terminal', 'outcome': 'cancelled'});
      await _settle(tester);
      expect(controller.resumeEffect, isNull);
      controller.pickStudent(StudentScanMode.single);
      unawaited(controller.startPick());
      await _settle(tester);
      expect(controller.stage, ScanSessionStage.running);
      expect(controller.resumeEffect, isNull);
    });

    testWidgets('paused event가 응답보다 먼저 와도 event 값(응답으로 덮지 않음)', (tester) async {
      final service = _Service();
      final controller = await _startStudent(tester, service);
      final hold = service.holdPause = Completer<void>();
      service.nextControl = _control(
        'pause_requested',
        reason: 'user',
        accepted: true,
        extra: {'resume_effect': 'unknown'},
      );
      unawaited(controller.pause());
      await _settle(tester);
      service.paused('user', 'continue');
      await _settle(tester);
      expect(controller.resumeEffect, ScannerResumeEffect.continues);
      hold.complete();
      await _settle(tester);
      expect(controller.control, ScannerControlState.paused);
      expect(controller.resumeEffect, ScannerResumeEffect.continues);
      expect(
        controller.pausedLabel,
        '${_firstLines['user']} ${_tails['continue']}',
      );
    });
  });

  group('컨트롤러: active 이력으로 추측하지 않는다', () {
    testWidgets('XB 00:41 반례: active → ended(expired) → reapprove = 승인 다시 요청', (
      tester,
    ) async {
      final service = _Service();
      final controller = await _startStudent(tester, service);
      service
        ..section('input_section_required', 'requested')
        ..section('input_section_active', 'active')
        ..section('input_section_ended', 'ended', outcome: 'expired')
        ..paused('input_section_expired', 'reapprove');
      await _settle(tester);
      expect(
        controller.pausedLabel,
        '${_firstLines['input_section_expired']} ${_tails['reapprove']}',
      );
    });

    testWidgets('승인 대기 이력이어도 terminal 값이면 끝낸다는 꼬리', (tester) async {
      final service = _Service();
      final controller = await _startStudent(tester, service);
      service
        ..section('input_section_required', 'requested')
        ..section('input_section_ended', 'ended', outcome: 'target_changed')
        ..paused('input_geometry_changed', 'terminal');
      await _settle(tester);
      expect(
        controller.pausedLabel,
        '${_firstLines['input_geometry_changed']} ${_tails['terminal']}',
      );
    });

    testWidgets('값 없는 세션: active → ended → focus여도 지금 꼬리(fallback 0)', (
      tester,
    ) async {
      final service = _Service(resumeEffectVersion: null);
      final controller = await _startStudent(tester, service);
      service
        ..section('input_section_required', 'requested')
        ..section('input_section_active', 'active')
        ..section('input_section_ended', 'ended', outcome: 'failed')
        ..paused('input_focus_changed');
      await _settle(tester);
      expect(controller.resumeEffect, isNull);
      expect(
        controller.pausedLabel,
        '${_firstLines['input_focus_changed']} $_legacyTail',
      );
    });
  });

  group('진단 문서(schema 그대로 · 열린 event)', () {
    test('paused payload의 resume_effect는 원문 그대로 남는다', () {
      const session = ScannerSession(
        id: 's1',
        generation: 1,
        kind: ScannerKind.student,
        inputPolicy: scannerCooperativeInputPolicy,
        resumeEffectVersion: 1,
      );
      final document =
          jsonDecode(
                encodeStudentScanDiagnosticDocument(
                  buildStudentScanDiagnosticDocument(
                    session: session,
                    snapshot: ScannerSessionSnapshot.fromWire(
                      _snapshot(
                        'terminal',
                        terminal: 'completed',
                        events: [
                          _event(1, {
                            'event_kind': 'paused',
                            'reason': 'user',
                            'resume_effect': 'continue',
                          }),
                          _event(2, {'event_kind': 'resumed', 'reason': null}),
                          _event(3, {
                            'event_kind': 'terminal',
                            'outcome': 'completed',
                          }),
                        ],
                        extra: {'resume_effect_version': 1},
                      ),
                    ),
                    repositoryState: RepositoryState.fromWire({
                      'profile_id': '0123456789abcdef01234567',
                      'revision': 1,
                      'students': <dynamic>[],
                      'inventory': {'version': 1, 'entries': <dynamic>[]},
                      'goals': {'version': 1, 'goals': <dynamic>[]},
                    }),
                    generatedAt: DateTime.utc(2026, 11, 6),
                  ),
                ),
              )
              as Map;
      final exported = (document['events'] as List).first as Map;
      expect((exported['payload'] as Map)['resume_effect'], 'continue');
    });
  });

  group('1266×713 + 앞선 실패 배너: 각주 넘침 0', () {
    testWidgets('4값 · 값 없음 꼬리: 한 줄 자리 같고 섹션 · 창 안, 접근성 트리에 전문', (tester) async {
      final service = _Service();
      addTearDown(service.dispose);
      await tester.binding.setSurfaceSize(const Size(1266, 713));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(BAPlannerApp(service: service));
      await tester.pumpAndSettle();
      _tab(tester).connectedTarget!.connect(_ready);
      await tester.pumpAndSettle();
      service.setScanPhase(ScanPhase.failed);
      await tester.tap(_key('top-tab-scan'));
      await tester.pumpAndSettle();
      await tester.tap(_key('scan-pick-start'));
      await _settleShell(tester);
      final controller = _tab(tester).controller
        ..foregroundGrantService = const _NotForegroundRunner()
        ..now = () => DateTime.utc(2026, 11, 6, 3, 10);
      service.nextControl = _control('running', accepted: true);

      final results = <String>[];
      Rect? first;
      // 가장 긴 첫 문장(geometry)으로 네 꼬리를 차례로.
      for (final effect in const [
        'terminal',
        'reapprove',
        'unknown',
        'continue',
      ]) {
        service.paused('input_geometry_changed', effect);
        await _settleShell(tester);
        expect(controller.control, ScannerControlState.paused);
        expect(find.byType(MaterialBanner), findsOneWidget);
        expect(
          tester.getRect(find.byType(MaterialBanner)).height,
          _bannerHeight,
        );
        final label = controller.pausedLabel!;
        expect(label, endsWith(_tails[effect]!), reason: effect);
        final note = tester.widget<Text>(_key('scan-run-note'));
        expect(note.data, label, reason: effect);
        final surface = tester.getRect(_key('scan-run-surface'));
        _expectWithin(tester, _key('scan-run-note'), surface, reason: effect);
        _expectWithin(
          tester,
          _key('scan-pause-reason-detail'),
          surface,
          reason: '$effect detail',
        );
        final handle = tester.ensureSemantics();
        expect(
          find.bySemanticsLabel(RegExp(RegExp.escape(_tails[effect]!))),
          findsWidgets,
          reason: '$effect semantics',
        );
        handle.dispose();
        expect(tester.takeException(), isNull, reason: effect);
        final rect = tester.getRect(_key('scan-run-note'));
        first ??= rect;
        expect(rect.top, first.top, reason: effect);
        expect(rect.height, first.height, reason: effect);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: _key('scan-run-note'),
            matching: find.byType(RichText),
          ),
        );
        results.add('$effect ellipsized=${paragraph.didExceedMaxLines}');
        await tester.tap(_key('scan-run-resume'));
        await tester.pump();
        service.resumed();
        await _settleShell(tester);
        expect(controller.control, ScannerControlState.running);
      }
      debugPrint('SF1T footnote 1266x713+banner $results');
    });
  });
}
