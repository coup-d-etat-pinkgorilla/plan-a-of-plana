// X2AD: 입력 실패 관측 `input_failure`(contracts/scanner-diagnostics-v1 "Input failure observation (R2/R3)", schema
// `$defs/inputFailure`) 받기 — 끝 이벤트 · snapshot · 신고 요약 `diagnostics` 세 자리에 선택 키로만, 엄격 해석(모르는 키 ·
// 모르는 enum · bool 아닌 플래그는 거절). 입력 문제로 끝난 학생 스캔의 끝 사유 아래 안내 한 줄. 신고 context는 readiness만 —
// `input_failure`를 되돌려 보내지 않는다. 관측이 없으면 줄도 없다(정상이라는 뜻이 아니다).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/app_service.dart' show BackendConnection;
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_scan_report.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scan_report_file.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_band.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_controller.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_modal.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

/// XB 실제 ScannerProtocolV1 응답(`debug/xb_r2_r3_20261101/artifacts/wire-examples.json`)의 `input_failure` 값 그대로 —
/// 같은 프로세스 · 다른 root 대화상자가 대상 위치를 가린 경우. 원래 class 이름 · 제목 · PID · HWND · 경로 · 좌표 없음.
Map<String, dynamic> _example() => {
  'version': 1,
  'action': 'click',
  'stage': 'occlusion',
  'target_class': 'unity',
  'foreground': {
    'same_process': true,
    'same_root': true,
    'window_class': 'unity',
  },
  'hit': {'same_process': true, 'same_root': false, 'window_class': 'dialog'},
};

/// 같은 응답의 학생 끝 기록.
Map<String, dynamic> _termination() => {
  'version': 1,
  'reason': 'failed',
  'last_student_id': null,
  'last_student_index': null,
  'processed_students': 0,
  'collected_candidates': 0,
  'total_students': null,
  'coverage_complete': false,
};

/// 같은 응답의 terminal 이벤트 payload([inputFailure]가 null이면 키를 넣지 않는다 = 옛 모양).
Map<String, dynamic> _terminalPayload({
  Object? inputFailure,
  bool withInputFailure = true,
  String outcome = 'failed',
  String kind = 'student',
  int sequence = 2,
}) => {
  'session_id': '328dca99ea384162a2f7070769c81574',
  'generation': 1,
  'sequence': sequence,
  'scan_kind': kind,
  'event_kind': 'terminal',
  'outcome': outcome,
  'error': {
    'code': 'input_focus_changed',
    'message': 'input target lost focus',
  },
  if (kind == 'student') 'termination': _termination(),
  if (withInputFailure) 'input_failure': inputFailure ?? _example(),
};

/// 같은 응답의 snapshot payload.
Map<String, dynamic> _snapshotWire({
  Object? inputFailure,
  bool withInputFailure = true,
  String? terminal = 'failed',
  String kind = 'student',
}) => {
  'session_id': '328dca99ea384162a2f7070769c81574',
  'generation': 1,
  'scan_kind': kind,
  'last_sequence': 2,
  'terminal': terminal,
  'control_state': terminal == null ? 'running' : 'terminal',
  'reason': null,
  'events': [
    {
      'protocol': 1,
      'type': 'event',
      'method': 'scanner.session.event',
      'payload': {
        'session_id': '328dca99ea384162a2f7070769c81574',
        'generation': 1,
        'sequence': 1,
        'scan_kind': kind,
        'event_kind': 'phase',
        'phase': 'capturing',
      },
    },
    if (terminal != null)
      {
        'protocol': 1,
        'type': 'event',
        'method': 'scanner.session.event',
        'payload': _terminalPayload(
          kind: kind,
          withInputFailure: withInputFailure,
          inputFailure: inputFailure,
        ),
      },
  ],
  'candidates': <dynamic>[],
  if (kind == 'student' && terminal != null) 'termination': _termination(),
  if (withInputFailure) 'input_failure': inputFailure ?? _example(),
};

/// 같은 응답의 요약 `diagnostics`.
Map<String, dynamic> _diagnostics({
  Object? inputFailure,
  bool withInputFailure = true,
}) => {
  'version': 1,
  'readiness': null,
  'termination': _termination(),
  'dpi': null,
  if (withInputFailure) 'input_failure': inputFailure ?? _example(),
};

/// 같은 응답의 `scanner.report.summary` payload.
Map<String, dynamic> _summaryWire({Map<String, dynamic>? diagnostics}) => {
  'fallback_cells': 0,
  'unconfirmed_cells': 0,
  'failed_slots': 0,
  'candidate_count': 0,
  'review_required_count': 0,
  'evidence_status_counts': <String, dynamic>{},
  'unlock_recaptures': 0,
  'limits': {
    'fallback_cells': null,
    'unconfirmed_cells': null,
    'failed_slots': null,
  },
  'limit_exceeded': null,
  'limit_calibration': 'pending',
  'diagnostics': diagnostics ?? _diagnostics(),
};

Map<String, dynamic> _window({
  Object? sameProcess,
  Object? sameRoot,
  Object? windowClass = 'other',
}) => {
  'same_process': sameProcess,
  'same_root': sameRoot,
  'window_class': windowClass,
};

Map<String, dynamic> _failure({
  String stage = 'focus',
  Object? foreground,
  Object? hit,
}) => {..._example(), 'stage': stage, 'foreground': foreground, 'hit': hit};

/// 계약 밖 모양(전부 [FormatException]이어야 한다).
Map<String, Object?> _rejected() => {
  'unknown action': {..._example(), 'action': 'type'},
  'unknown stage': {..._example(), 'stage': 'hover'},
  'raw target class': {..._example(), 'target_class': 'UnityWndClass'},
  'null target class': {..._example(), 'target_class': null},
  'raw window class': _failure(
    foreground: _window(windowClass: 'Chrome_WidgetWin_1'),
  ),
  'null window class': _failure(foreground: _window(windowClass: null)),
  'unknown nested key': _failure(
    hit: {..._window(sameProcess: true), 'pid': 4242},
  ),
  'missing nested key': _failure(
    foreground: {'same_process': true, 'window_class': 'dialog'},
  ),
  'unknown top key': {..._example(), 'hwnd': 1234},
  'missing top key': Map<String, dynamic>.from(_example())..remove('hit'),
  'string flag': _failure(foreground: _window(sameProcess: 'true')),
  'int flag': _failure(hit: _window(sameRoot: 1)),
  'string relationship': _failure(foreground: 'dialog'),
  // CP1b(C안 wire v1 §5): version 2(planner)는 DTO가 받는다 — 옛 세션 거부는 세션 쪽(cp1b 시험). 그 밖 version · v1 planner는
  // 거부한다.
  'version 3': {..._example(), 'version': 3},
  'version 1 planner target': {..._example(), 'target_class': 'planner'},
  'version 1 planner window': _failure(
    foreground: _window(windowClass: 'planner'),
  ),
  'string version': {..._example(), 'version': '1'},
  'not an object': 'occlusion',
};

const _target = ScannerTarget(
  id: 'mock-window',
  title: 'Mock Blue Archive',
  status: ScannerTargetStatus.ready,
  foreground: true,
  clientWidth: 2560,
  clientHeight: 1440,
  game: ScannerTargetGame.blueArchive,
);

/// 기록 있는 계정(F3d) + X2AD Mock 인자. export 요청 JSON을 그대로 남긴다.
class _Mock extends MockAppService with F3dScannedHistory {
  _Mock({
    super.scannerScenario,
    super.scannerFailureError,
    super.scannerTermination,
    super.scannerInputFailure,
  });

  final List<String> exportRequests = [];

  /// 있으면 [scannerReadiness]가 이 응답을 준다(시작 뒤 준비 결과를 바꾼다).
  Map<String, dynamic>? readinessNow;

  @override
  Future<Map<String, dynamic>> scannerReadiness() {
    final now = readinessNow;
    return now == null ? super.scannerReadiness() : Future.value(now);
  }

  @override
  Future<ScannerReportExport> exportScannerReport(
    ScannerReportRequest request,
  ) {
    exportRequests.add(jsonEncode(request.toWire()));
    return super.exportScannerReport(request);
  }
}

/// 저장 대화상자 대역(임시 폴더).
class _Files implements ScanReportFileService {
  _Files(this.directory);

  final Directory directory;

  @override
  Future<String?> save({
    required String suggestedName,
    required Uint8List bytes,
  }) async {
    final file = File(
      '${directory.path}${Platform.pathSeparator}$suggestedName',
    )..writeAsBytesSync(bytes);
    return file.path;
  }
}

class _FakeProcess implements BackendProcessHandle {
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

  String lastLine(String method) =>
      writes.lastWhere((line) => (jsonDecode(line) as Map)['method'] == method);

  Map<String, dynamic> last(String method) =>
      jsonDecode(lastLine(method)) as Map<String, dynamic>;

  void respond(Map<String, dynamic> request, Map<String, dynamic> payload) =>
      stdout.add(
        jsonEncode({
          'protocol': 1,
          'id': request['id'],
          'type': 'response',
          'method': request['method'],
          'payload': payload,
        }),
      );

  void envelope(Map<String, dynamic> message) =>
      stdout.add(jsonEncode(message));
}

Future<void> _flush() => Future<void>.delayed(const Duration(milliseconds: 5));

Finder _key(String key) => find.byKey(ValueKey(key));

String? _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data;

ScanSessionController _controller(WidgetTester tester) => tester
    .widget<ScanTabPage>(find.byType(ScanTabPage, skipOffstage: false))
    .controller;

Future<void> _openScanTab(
  WidgetTester tester,
  MockAppService service, {
  Size size = const Size(2560, 1392),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  tester
      .widget<ScanTabPage>(find.byType(ScanTabPage, skipOffstage: false))
      .connectedTarget!
      .connect(_target);
  await tester.pumpAndSettle();
  await tester.tap(_key('top-tab-scan'));
  await tester.pumpAndSettle();
}

Future<void> _drainMockScan(WidgetTester tester) async {
  for (var step = 0; step < 6; step++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pumpAndSettle();
}

/// 학생 전체 스캔을 시작해 Mock 재생을 끝까지 돌린다.
Future<ScanSessionController> _runFullScan(WidgetTester tester) async {
  await tester.tap(_key('scan-pick-student-full'));
  await tester.pump();
  await tester.tap(_key('scan-pick-start'));
  await tester.pump();
  final controller = _controller(tester);
  await _drainMockScan(tester);
  return controller;
}

void _expectExample(ScannerInputFailure? failure) {
  expect(failure, isNotNull);
  expect(failure!.action, ScannerInputFailureAction.click);
  expect(failure.stage, ScannerInputFailureStage.occlusion);
  expect(failure.targetClass, ScannerWindowClass.unity);
  expect(failure.foreground!.sameProcess, isTrue);
  expect(failure.foreground!.sameRoot, isTrue);
  expect(failure.foreground!.windowClass, ScannerWindowClass.unity);
  expect(failure.hit!.sameProcess, isTrue);
  expect(failure.hit!.sameRoot, isFalse);
  expect(failure.hit!.windowClass, ScannerWindowClass.dialog);
}

void main() {
  group('parse', () {
    test('the real wire example has only contract keys', () {
      expect(_example().keys.toSet(), ScannerInputFailure.wireKeys);
      for (final side in ['foreground', 'hit']) {
        expect(
          (_example()[side] as Map).keys.toSet(),
          ScannerInputFailureWindow.wireKeys,
        );
      }
      final text = jsonEncode(_example());
      for (final raw in [
        'pid',
        'hwnd',
        'title',
        'path',
        'Users',
        r'\',
        'coord',
      ]) {
        expect(text, isNot(contains(raw)), reason: raw);
      }
      _expectExample(ScannerInputFailure.fromWire(_example()));
    });

    test('terminal event · snapshot · summary all read it', () {
      final event = ScannerEvent.fromPayload(_terminalPayload());
      _expectExample(event.inputFailure);
      final snapshot = ScannerSessionSnapshot.fromWire(_snapshotWire());
      _expectExample(snapshot.inputFailure);
      _expectExample(snapshot.events.last.inputFailure);
      final summary = ScannerReportSummary.fromWire(_summaryWire());
      _expectExample(summary.diagnostics!.inputFailure);
      expect(summary.diagnostics!.termination!.reason.wireName, 'failed');
    });

    test('inventory terminal event and snapshot read it too', () {
      final event = ScannerEvent.fromPayload(
        _terminalPayload(kind: 'inventory', outcome: 'cancelled'),
      );
      _expectExample(event.inputFailure);
      final snapshot = ScannerSessionSnapshot.fromWire(
        _snapshotWire(kind: 'inventory', terminal: 'cancelled'),
      );
      _expectExample(snapshot.inputFailure);
    });

    test('the old shapes without it mean no observation', () {
      expect(
        ScannerEvent.fromPayload(
          _terminalPayload(withInputFailure: false),
        ).inputFailure,
        isNull,
      );
      expect(
        ScannerSessionSnapshot.fromWire(
          _snapshotWire(withInputFailure: false),
        ).inputFailure,
        isNull,
      );
      final diagnostics = ScannerDiagnostics.fromWire(
        _diagnostics(withInputFailure: false),
      );
      expect(diagnostics.inputFailure, isNull);
      expect(diagnostics.termination, isNotNull);
    });

    test('null relationships and null flags stay unknown', () {
      final none = ScannerInputFailure.fromWire(
        _failure(stage: 'geometry', foreground: null, hit: null),
      );
      expect(none.foreground, isNull);
      expect(none.hit, isNull);
      final unknown = ScannerInputFailure.fromWire(
        _failure(foreground: _window(windowClass: 'unknown')),
      );
      expect(unknown.foreground!.sameProcess, isNull);
      expect(unknown.foreground!.sameRoot, isNull);
      expect(unknown.foreground!.windowClass, ScannerWindowClass.unknown);
    });

    test('a same-process overlay with a different root is kept as is', () {
      final failure = ScannerInputFailure.fromWire(
        _failure(
          stage: 'occlusion',
          hit: _window(
            sameProcess: true,
            sameRoot: false,
            windowClass: 'app_frame',
          ),
        ),
      );
      expect(failure.hit!.sameProcess, isTrue);
      expect(failure.hit!.sameRoot, isFalse);
      expect(failure.hit!.windowClass, ScannerWindowClass.appFrame);
    });

    test('every class token maps and nothing else does', () {
      // CP1b: `planner`는 version 2에만 있다(version 1이면 거부 — cp1b 시험).
      for (final windowClass in ScannerWindowClass.values.where(
        (item) => item != ScannerWindowClass.planner,
      )) {
        final failure = ScannerInputFailure.fromWire({
          ..._example(),
          'target_class': windowClass.wireName,
          'foreground': _window(windowClass: windowClass.wireName),
        });
        expect(failure.targetClass, windowClass);
        expect(failure.foreground!.windowClass, windowClass);
      }
      for (final action in ScannerInputFailureAction.values) {
        expect(
          ScannerInputFailure.fromWire({
            ..._example(),
            'action': action.wireName,
          }).action,
          action,
        );
      }
    });

    for (final MapEntry(key: name, value: bad) in _rejected().entries) {
      test('rejects $name in all three places', () {
        expect(() => ScannerInputFailure.fromWire(bad), throwsFormatException);
        expect(ScannerInputFailure.tryParse(bad), isNull);
        expect(
          () => ScannerEvent.fromPayload(_terminalPayload(inputFailure: bad)),
          throwsFormatException,
        );
        expect(
          () =>
              ScannerSessionSnapshot.fromWire(_snapshotWire(inputFailure: bad)),
          throwsFormatException,
        );
        expect(
          () => ScannerReportSummary.fromWire(
            _summaryWire(diagnostics: _diagnostics(inputFailure: bad)),
          ),
          throwsFormatException,
        );
      });
    }

    test('an explicit null input_failure is rejected', () {
      final event = _terminalPayload()..['input_failure'] = null;
      expect(() => ScannerEvent.fromPayload(event), throwsFormatException);
      final diagnostics = _diagnostics()..['input_failure'] = null;
      expect(
        () => ScannerDiagnostics.fromWire(diagnostics),
        throwsFormatException,
      );
    });

    test(
      'diagnostics keep four required keys and only input_failure extra',
      () {
        expect(
          () => ScannerDiagnostics.fromWire({
            ..._diagnostics(withInputFailure: false),
            'window_title': 'x',
          }),
          throwsFormatException,
        );
        expect(
          () => ScannerDiagnostics.fromWire({
            ..._diagnostics(),
            'foreground_pid': 1,
          }),
          throwsFormatException,
        );
        for (final required in ScannerDiagnostics.wireKeys) {
          expect(
            () => ScannerDiagnostics.fromWire(
              Map<String, dynamic>.from(_diagnostics())..remove(required),
            ),
            throwsFormatException,
            reason: required,
          );
        }
      },
    );

    test('it belongs only to failed or cancelled terminal shapes', () {
      for (final payload in [
        _terminalPayload(outcome: 'completed'),
        {
          'session_id': 's',
          'generation': 1,
          'sequence': 1,
          'scan_kind': 'student',
          'event_kind': 'phase',
          'phase': 'capturing',
          'input_failure': _example(),
        },
      ]) {
        expect(() => ScannerEvent.fromPayload(payload), throwsFormatException);
      }
      for (final terminal in [null, 'completed']) {
        expect(
          () => ScannerSessionSnapshot.fromWire(
            _snapshotWire(terminal: terminal)..['events'] = <dynamic>[],
          ),
          throwsFormatException,
          reason: '$terminal',
        );
      }
    });
  });

  group('protocol client', () {
    late _FakeProcess process;
    late PlanningProtocolClient transport;
    late ScannerProtocolClient scanner;

    setUp(() async {
      process = _FakeProcess();
      transport = PlanningProtocolClient(() async => process);
      scanner = ScannerProtocolClient(transport);
      await transport.start();
    });

    tearDown(() async {
      await scanner.dispose();
      await transport.dispose();
    });

    Future<ScannerSession> start() async {
      final started = scanner.startScannerSession(
        ScannerKind.student,
        'example-target',
        studentScanMode: StudentScanMode.full,
      );
      await _flush();
      process.respond(process.last('scanner.session.start'), {
        'session_id': '328dca99ea384162a2f7070769c81574',
        'generation': 1,
        'scan_kind': 'student',
        'student_scan_mode': 'full',
        // CP1b: 학생 시작은 입력 정책을 협상한다(echo가 없으면 클라이언트가 취소).
        'input_policy': scannerCooperativeInputPolicy,
        // SF1R: 재개 결과 버전도 같이 협상한다.
        'resume_effect_version': 1,
      });
      return started;
    }

    test(
      'event · snapshot · summary read it and export never sends it back',
      () async {
        final events = <ScannerEvent>[];
        final subscription = scanner.scannerEvents.listen(
          events.add,
          onError: (_) {},
        );
        addTearDown(subscription.cancel);
        final session = await start();
        process.envelope({
          'protocol': 1,
          'type': 'event',
          'method': 'scanner.session.event',
          'payload': _terminalPayload(sequence: 1),
        });
        await _flush();
        expect(transport.connection.value, BackendConnection.connected);
        _expectExample(events.single.inputFailure);

        final snapshot = scanner.scannerSnapshot(session);
        await _flush();
        process.respond(process.last('scanner.session.snapshot'), {
          ..._snapshotWire(),
          'input_policy': scannerCooperativeInputPolicy,
          'input_section': null,
          'resume_effect_version': 1,
        });
        _expectExample((await snapshot).inputFailure);

        final summary = scanner.scannerReportSummary(session);
        await _flush();
        process.respond(process.last('scanner.report.summary'), _summaryWire());
        final read = await summary;
        _expectExample(read.diagnostics!.inputFailure);

        final context = scanReportContextFor(
          scannerDiagnostics: const ScannerReportClientDiagnostics(),
        );
        final export = scanner.exportScannerReport(
          ScannerReportRequest(
            session: session,
            candidateIds: const [],
            includeImages: false,
            note: '',
            context: context,
          ),
        );
        await _flush();
        final line = process.lastLine('scanner.report.export');
        expect(line, isNot(contains('input_failure')));
        expect(line, isNot(contains('foreground')));
        final sent = process.last('scanner.report.export');
        final sentContext = (sent['payload'] as Map)['context'] as Map;
        expect(sentContext['scanner_diagnostics'], {'readiness': null});
        process.respond(
          sent,
          mockScanReportExportWire(
            session: session,
            selected: const [],
            note: '',
            context: context.toWire(),
            diagnostics: _diagnostics(),
          ),
        );
        _expectExample((await export).summary.diagnostics!.inputFailure);
      },
    );

    test('a malformed input_failure event drops the connection', () async {
      await start();
      process.envelope({
        'protocol': 1,
        'type': 'event',
        'method': 'scanner.session.event',
        'payload': _terminalPayload(
          sequence: 1,
          inputFailure: {..._example(), 'title': 'x'},
        ),
      });
      await _flush();
      expect(transport.connection.value, BackendConnection.disconnected);
    });
  });

  group('stop guidance text', () {
    test('three stages', () {
      expect(
        scanInputStopText(
          ScannerInputFailure.fromWire(
            _failure(foreground: _window(windowClass: 'chromium')),
          ),
        ),
        '다른 창이 앞으로 나와 입력을 멈췄습니다 — 브라우저 창',
      );
      expect(
        scanInputStopText(ScannerInputFailure.fromWire(_example())),
        '다른 창이 게임을 가려 입력을 멈췄습니다 — 대화상자 (게임 안의 창)',
      );
      expect(
        scanInputStopText(
          ScannerInputFailure.fromWire(
            _failure(
              stage: 'geometry',
              foreground: _window(sameProcess: true, windowClass: 'dialog'),
              hit: _window(windowClass: 'shell'),
            ),
          ),
        ),
        '클릭 위치가 게임 화면 밖이라 입력을 멈췄습니다',
      );
    });

    test('focus reads foreground and occlusion reads hit', () {
      final focus = _failure(
        foreground: _window(windowClass: 'shell'),
        hit: _window(windowClass: 'chromium'),
      );
      expect(
        scanInputStopText(ScannerInputFailure.fromWire(focus)),
        endsWith('— 작업 표시줄 · 바탕화면'),
      );
      expect(
        scanInputStopText(
          ScannerInputFailure.fromWire({...focus, 'stage': 'occlusion'}),
        ),
        endsWith('— 브라우저 창'),
      );
    });

    test('class table · null · same-process tail', () {
      const kinds = {
        'unity': '게임 창',
        'dialog': '대화상자',
        'chromium': '브라우저 창',
        'app_frame': '앱 창',
        'shell': '작업 표시줄 · 바탕화면',
        'other': '다른 프로그램 창',
        'unknown': '알 수 없는 창',
      };
      for (final MapEntry(key: token, value: text) in kinds.entries) {
        expect(
          scanInputFailureWindowText(
            ScannerInputFailureWindow.fromWire(_window(windowClass: token)),
          ),
          text,
        );
        expect(
          scanInputFailureWindowText(
            ScannerInputFailureWindow.fromWire(
              _window(sameProcess: false, sameRoot: true, windowClass: token),
            ),
          ),
          text,
        );
        expect(
          scanInputFailureWindowText(
            ScannerInputFailureWindow.fromWire(
              _window(sameProcess: true, windowClass: token),
            ),
          ),
          '$text (게임 안의 창)',
        );
      }
      expect(scanInputFailureWindowText(null), '알 수 없는 창');
      expect(
        scanInputStopText(
          ScannerInputFailure.fromWire(_failure(stage: 'occlusion')),
        ),
        '다른 창이 게임을 가려 입력을 멈췄습니다 — 알 수 없는 창',
      );
    });
  });

  group('end summary line', () {
    for (final (stage, foreground, hit, expected) in [
      (
        'focus',
        _window(sameProcess: false, windowClass: 'chromium'),
        null,
        '다른 창이 앞으로 나와 입력을 멈췄습니다 — 브라우저 창',
      ),
      (
        'occlusion',
        _window(sameProcess: true, sameRoot: true, windowClass: 'unity'),
        _window(sameProcess: true, sameRoot: false, windowClass: 'dialog'),
        '다른 창이 게임을 가려 입력을 멈췄습니다 — 대화상자 (게임 안의 창)',
      ),
      ('geometry', null, null, '클릭 위치가 게임 화면 밖이라 입력을 멈췄습니다'),
    ]) {
      testWidgets('$stage shows one line under the end reason', (tester) async {
        final service = _Mock(
          scannerScenario: MockScannerScenario.failed,
          scannerFailureError: const {
            'code': 'input_focus_changed',
            'message': 'input target lost focus',
          },
          scannerTermination: _termination(),
          scannerInputFailure: _failure(
            stage: stage,
            foreground: foreground,
            hit: hit,
          ),
        );
        addTearDown(service.dispose);
        await _openScanTab(tester, service);
        final controller = await _runFullScan(tester);
        expect(controller.outcome, 'failed');
        expect(
          _text(tester, 'scan-end-reason'),
          '학생 스캔이 실패로 끝났습니다 · 스캔 중 다른 창이 앞으로 나왔습니다 (input_focus_changed)',
        );
        expect(_text(tester, 'scan-end-input-stop'), expected);
        final stop = tester.widget<Text>(_key('scan-end-input-stop'));
        expect(stop.maxLines, 1);
        expect(stop.overflow, TextOverflow.ellipsis);
        expect(scanEndReasonFor(controller)!.inputStopLine, expected);
        // 끝 이벤트 · snapshot 모두 관측을 싣는다(Mock 계약 모양).
        final session = controller.session!;
        expect(controller.inputFailureFor(session)?.stage.wireName, stage);
        expect(
          (await service.scannerSnapshot(session)).inputFailure?.stage.wireName,
          stage,
        );
        // 진단 기록에는 창 관측을 남기지 않는다.
        for (final line in controller.diagnosticRecord) {
          expect(line, isNot(contains('dialog')), reason: line);
          expect(line, isNot(contains('chromium')), reason: line);
          expect(line, isNot(contains('same_process')), reason: line);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('without input_failure there is no line (old shape)', (
      tester,
    ) async {
      final service = _Mock(
        scannerScenario: MockScannerScenario.failed,
        scannerFailureError: const {
          'code': 'input_focus_changed',
          'message': 'input target lost focus',
        },
        scannerTermination: _termination(),
      );
      addTearDown(service.dispose);
      await _openScanTab(tester, service);
      final controller = await _runFullScan(tester);
      expect(_key('scan-end-reason'), findsOneWidget);
      expect(_key('scan-end-input-stop'), findsNothing);
      expect(scanEndReasonFor(controller)!.inputStopLine, isNull);
      expect(controller.inputFailureFor(controller.session!), isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a non-input end code shows no line even with an observation', (
      tester,
    ) async {
      final service = _Mock(
        scannerScenario: MockScannerScenario.failed,
        scannerFailureError: const {'code': 'capture_failed', 'message': 'x'},
        scannerInputFailure: _example(),
      );
      addTearDown(service.dispose);
      await _openScanTab(tester, service);
      final controller = await _runFullScan(tester);
      expect(_key('scan-end-reason'), findsOneWidget);
      expect(_key('scan-end-input-stop'), findsNothing);
      expect(controller.inputFailureFor(controller.session!), isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('input_restore_failed keeps the original observation line', (
      tester,
    ) async {
      final service = _Mock(
        scannerScenario: MockScannerScenario.failed,
        scannerFailureError: const {
          'code': 'input_restore_failed',
          'message': 'x',
        },
        scannerInputFailure: _example(),
      );
      addTearDown(service.dispose);
      await _openScanTab(tester, service);
      await _runFullScan(tester);
      expect(
        _text(tester, 'scan-end-input-stop'),
        '다른 창이 게임을 가려 입력을 멈췄습니다 — 대화상자 (게임 안의 창)',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the end band shows the line under its message', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 900,
                height: scanReportBandHeight,
                child: ScanReportBand(
                  failedSlots: 0,
                  unconfirmedCells: 0,
                  fallbackCells: 0,
                  message: '학생 스캔이 실패로 끝났습니다 · 스캔 중 다른 창이 앞으로 나왔습니다',
                  actionLabel: '신고 파일 만들기',
                  maxLines: 2,
                  detail: '다른 창이 게임을 가려 입력을 멈췄습니다 — 대화상자 (게임 안의 창)',
                  onReport: () {},
                  onDismiss: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(
        _text(tester, 'scan-report-band-detail'),
        '다른 창이 게임을 가려 입력을 멈췄습니다 — 대화상자 (게임 안의 창)',
      );
      expect(tester.widget<Text>(_key('scan-report-band-text')).maxLines, 1);
      final detail = tester.widget<Text>(_key('scan-report-band-detail'));
      expect(detail.maxLines, 1);
      expect(detail.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 900,
                height: scanReportBandHeight,
                child: ScanReportBand(
                  failedSlots: 0,
                  unconfirmedCells: 0,
                  fallbackCells: 0,
                  message: '학생 스캔이 실패로 끝났습니다',
                  actionLabel: '신고 파일 만들기',
                  maxLines: 2,
                  onReport: () {},
                  onDismiss: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(_key('scan-report-band-detail'), findsNothing);
      expect(tester.widget<Text>(_key('scan-report-band-text')).maxLines, 2);
    });

    testWidgets('an inventory session keeps the observation without a line', (
      tester,
    ) async {
      final service = _Mock(
        scannerScenario: MockScannerScenario.failed,
        scannerFailureError: const {
          'code': 'input_focus_changed',
          'message': 'x',
        },
        scannerInputFailure: _example(),
      );
      addTearDown(service.dispose);
      final session = await service.startScannerSession(
        ScannerKind.inventory,
        'mock-window',
      );
      for (var step = 0; step < 10; step += 1) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      _expectExample((await service.scannerSnapshot(session)).inputFailure);
    });
  });

  group('report export', () {
    testWidgets('the export request carries readiness only', (tester) async {
      await tester.binding.setSurfaceSize(const Size(2560, 1392));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = _Mock(
        scannerScenario: MockScannerScenario.failed,
        scannerFailureError: const {
          'code': 'input_focus_changed',
          'message': 'x',
        },
        scannerTermination: _termination(),
        scannerInputFailure: _example(),
      );
      addTearDown(service.dispose);
      final session = await service.startScannerSession(
        ScannerKind.student,
        'mock-window',
        studentScanMode: StudentScanMode.full,
      );
      for (var step = 0; step < 10; step += 1) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      final launcher = ScanReportLauncher();
      addTearDown(launcher.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Stack(
              children: [
                Positioned.fill(child: ScanReportModal(launcher: launcher)),
              ],
            ),
          ),
        ),
      );
      final temp = Directory.systemTemp.createTempSync('ba_x2ad_report_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final controller = ScanReportController(
        service: service,
        scanner: service,
        session: session,
        files: _Files(temp),
        context: scanReportContextFor(
          scannerDiagnostics: ScannerReportClientDiagnostics(
            readiness: ScannerReadinessDiagnostic.ready(),
          ),
        ),
      );
      launcher.open(controller, scopeLabel: '학생 전체');
      await tester.pumpAndSettle();
      await tester.tap(_key('scan-report-save'));
      await tester.pumpAndSettle();
      expect(controller.phase, ScanReportPhase.saved);
      // 응답 요약에는 백엔드 관측이 있다 — 받기만 하고 되돌려 보내지 않는다.
      _expectExample(controller.export!.summary.diagnostics!.inputFailure);
      expect(service.exportRequests, hasLength(1));
      final request = service.exportRequests.single;
      expect(request, isNot(contains('input_failure')));
      expect(request, isNot(contains('same_process')));
      expect(request, isNot(contains('window_class')));
      final context =
          (jsonDecode(request) as Map)['context'] as Map<String, dynamic>;
      expect((context['scanner_diagnostics'] as Map).keys, ['readiness']);
      expect(tester.takeException(), isNull);
    });
  });

  group('no overflow', () {
    for (final size in const [
      Size(1280, 720),
      Size(1920, 1080),
      Size(2560, 1440),
    ]) {
      testWidgets('readiness detail · end reason · stop line fit at $size', (
        tester,
      ) async {
        final service = _Mock(
          scannerScenario: MockScannerScenario.failed,
          scannerFailureError: const {
            'code': 'input_focus_changed',
            'message': 'x',
          },
          scannerTermination: {
            ..._termination(),
            'last_student_id': 'aru',
            'last_student_index': 187,
            'processed_students': 186,
            'collected_candidates': 186,
            'total_students': 240,
          },
          scannerInputFailure: _failure(
            foreground: _window(sameProcess: true, windowClass: 'shell'),
          ),
        );
        addTearDown(service.dispose);
        await _openScanTab(tester, service, size: size);
        final controller = await _runFullScan(tester);
        expect(_key('scan-end-input-stop'), findsOneWidget);
        expect(tester.takeException(), isNull);
        service.readinessNow = const {
          'ready': false,
          'manifest_version': 1,
          'missing': ['regions/student_identity_regions.json'],
          'corrupt': <String>[],
        };
        await controller.refreshPreparation();
        await tester.pumpAndSettle();
        expect(_key('scan-start-detail'), findsOneWidget);
        expect(_key('scan-end-reason'), findsOneWidget);
        expect(_key('scan-end-input-stop'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
