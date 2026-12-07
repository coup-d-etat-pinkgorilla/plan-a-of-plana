// X2V: 스캐너 진단 v1(contracts/scanner-diagnostics-v1, XB `e2a518889`) 소비 — start · snapshot · summary
// `include_diagnostics`, 학생 terminal `termination`으로 끝 줄(방문 순번 · 학생 · 까닭 9개, 조기 종료 줄), 신고 context
// `scanner_diagnostics.readiness`(수 · 이름 · 허용 목록 코드, 거절되면 진단 없이 다시 만들기), 요약 `diagnostics.dpi` 실측 줄.
// 진단이 없는 예전 응답 · 이벤트 · Mock 기본은 x2r 동작 그대로다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/app_service.dart' show BackendConnection;
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scan_report_file.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_controller.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_modal.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_panel.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

/// 계약 생산 예시(읽기만).
Map<String, dynamic> _fixture() =>
    jsonDecode(
          File(
            '../contracts/fixtures/scanner_diagnostics_x2r.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

Map<String, dynamic> _termination({
  required String reason,
  String? id,
  int? index,
  int processed = 0,
  int collected = 0,
  int? total,
  bool? coverage,
}) => {
  'version': 1,
  'reason': reason,
  'last_student_id': id,
  'last_student_index': index,
  'processed_students': processed,
  'collected_candidates': collected,
  'total_students': total,
  'coverage_complete': coverage,
};

Map<String, dynamic> _diagnostics({int? dpi, Object? termination}) => {
  'version': 1,
  'readiness': null,
  'termination': termination,
  'dpi': dpi,
};

const _notReady = <String, dynamic>{
  'ready': false,
  'manifest_version': 1,
  'missing': [
    'templates/student/identity/aris.png',
    'regions/student_identity_regions.json',
  ],
  'corrupt': ['templates/student/level/level_digits.png'],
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

/// 기록 있는 계정(F3d) + X2V Mock 인자. export 요청을 남긴다.
class _Mock extends MockAppService with F3dScannedHistory {
  _Mock({
    super.scannerScenario,
    super.scannerReadiness,
    super.scannerFailureError,
    super.scannerTermination,
    super.scannerSummaryDiagnostics,
    super.scannerExportDiagnosticsError,
  });

  final List<Map<String, dynamic>> exportContexts = [];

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
    exportContexts.add(
      Map<String, dynamic>.from(request.toWire()['context'] as Map),
    );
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

/// 학생 전체 스캔을 시작한다. [cancel]이면 진행 중에 중지한다.
Future<ScanSessionController> _runFullScan(
  WidgetTester tester, {
  bool cancel = false,
}) async {
  await tester.tap(_key('scan-pick-student-full'));
  await tester.pump();
  await tester.tap(_key('scan-pick-start'));
  await tester.pump();
  final controller = _controller(tester);
  if (cancel) await controller.cancel();
  await _drainMockScan(tester);
  return controller;
}

/// 진단 기록에 경로 · 계정 이름 · 창 제목 · 백엔드 자유 글이 없다.
void _expectPrivateRecord(List<String> record) {
  for (final line in record) {
    expect(line, isNot(contains('/')), reason: line);
    expect(line, isNot(contains(r'\')), reason: line);
    expect(line, isNot(contains('Users')), reason: line);
    expect(line, isNot(contains('nick')), reason: line);
    expect(line, isNot(contains('Mock Blue Archive')), reason: line);
    expect(line, isNot(contains('Mock scan failed')), reason: line);
  }
}

/// Mock 기본 카탈로그의 학생(이름은 실제 카탈로그 값).
const _studentId = 'aru';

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

  Map<String, dynamic> last(String method) => writes
      .map((line) => jsonDecode(line) as Map<String, dynamic>)
      .lastWhere((message) => message['method'] == method);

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

void main() {
  group('contract fixture', () {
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

    Future<ScannerSession> start({String mode = 'full'}) async {
      final started = scanner.startScannerSession(
        ScannerKind.student,
        'example-target',
        studentScanMode: StudentScanMode.values.byName(mode),
      );
      await _flush();
      process.respond(process.last('scanner.session.start'), {
        'session_id': 'example-session',
        'generation': 1,
        'scan_kind': 'student',
        'student_scan_mode': mode,
        // CP1b: 학생 시작은 입력 정책을 협상한다(echo가 없으면 클라이언트가 취소).
        'input_policy': scannerCooperativeInputPolicy,
        // SF1R: 재개 결과 버전도 같이 협상한다.
        'resume_effect_version': 1,
      });
      return started;
    }

    test(
      'start · snapshot · summary send the fixture opt-in payloads',
      () async {
        final requests = {
          for (final request in _fixture()['requests'] as List)
            (request as Map)['method']: request['payload'],
        };
        final session = await start();
        // CP1b · SF1R: 학생 시작 payload는 x2r fixture + `input_policy` · `resume_effect_version`(학생만 opt-in).
        expect(process.last('scanner.session.start')['payload'], {
          ...requests['scanner.session.start'] as Map,
          'input_policy': scannerCooperativeInputPolicy,
          'resume_effect_version': 1,
        });
        final snapshot = scanner.scannerSnapshot(session);
        await _flush();
        expect(
          process.last('scanner.session.snapshot')['payload'],
          requests['scanner.session.snapshot'],
        );
        process.respond(process.last('scanner.session.snapshot'), {
          'session_id': 'example-session',
          'generation': 1,
          'scan_kind': 'student',
          'last_sequence': 0,
          'terminal': null,
          'control_state': 'running',
          'reason': null,
          'events': <dynamic>[],
          'candidates': <dynamic>[],
          'input_policy': scannerCooperativeInputPolicy,
          'input_section': null,
          'resume_effect_version': 1,
        });
        expect((await snapshot).termination, isNull);
        final summary = scanner.scannerReportSummary(session);
        await _flush();
        expect(
          process.last('scanner.report.summary')['payload'],
          requests['scanner.report.summary'],
        );
        final example =
            ((_fixture()['examples'] as List).first as Map)['summary_response']
                as Map<String, dynamic>;
        process.respond(
          process.last('scanner.report.summary'),
          Map<String, dynamic>.from(example['payload'] as Map),
        );
        expect((await summary).diagnostics?.dpi, 144);
      },
    );

    for (final raw in _fixture()['examples'] as List) {
      final example = Map<String, dynamic>.from(raw as Map);
      test('producer example ${example['name']} passes the client', () async {
        final events = <ScannerEvent>[];
        final subscription = scanner.scannerEvents.listen(
          events.add,
          onError: (_) {},
        );
        addTearDown(subscription.cancel);
        await start();
        final terminal = Map<String, dynamic>.from(
          example['terminal_event'] as Map,
        );
        // 예시 sequence(6 · 10 · 4)는 앞 이벤트가 있던 세션의 것 — 이 시험 세션의 첫 이벤트로 옮긴다.
        process.envelope({
          ...terminal,
          'payload': {...terminal['payload'] as Map, 'sequence': 1},
        });
        await _flush();
        expect(transport.connection.value, BackendConnection.connected);
        final event = events.single;
        final wire =
            (terminal['payload'] as Map)['termination'] as Map<String, dynamic>;
        final termination = event.termination!;
        expect(termination.reason.wireName, wire['reason']);
        expect(termination.lastStudentId, wire['last_student_id']);
        expect(termination.lastStudentIndex, wire['last_student_index']);
        expect(termination.processedStudents, wire['processed_students']);
        expect(termination.collectedCandidates, wire['collected_candidates']);
        expect(termination.totalStudents, wire['total_students']);
        expect(termination.coverageComplete, wire['coverage_complete']);

        final response = Map<String, dynamic>.from(
          (example['summary_response'] as Map)['payload'] as Map,
        );
        final summary = ScannerReportSummary.fromWire(response);
        expect(isValidScannerReportSummaryWire(response), isTrue);
        expect(summary.diagnostics!.readiness, isNull);
        expect(summary.diagnostics!.dpi, 144);
        expect(summary.diagnostics!.termination!.reason, termination.reason);
        expect(
          summary.diagnostics!.termination!.coverageComplete,
          termination.coverageComplete,
        );
      });
    }

    test('old shapes without diagnostics keep the x2r result', () async {
      final events = <ScannerEvent>[];
      final subscription = scanner.scannerEvents.listen(
        events.add,
        onError: (_) {},
      );
      addTearDown(subscription.cancel);
      await start();
      process.envelope({
        'protocol': 1,
        'type': 'event',
        'method': 'scanner.session.event',
        'payload': {
          'session_id': 'example-session',
          'generation': 1,
          'sequence': 1,
          'scan_kind': 'student',
          'event_kind': 'terminal',
          'outcome': 'completed',
        },
      });
      await _flush();
      expect(transport.connection.value, BackendConnection.connected);
      expect(events.single.termination, isNull);
      final summary = Map<String, dynamic>.from(
        ((_fixture()['examples'] as List).first
                as Map)['summary_response']['payload']
            as Map,
      )..remove('diagnostics');
      expect(ScannerReportSummary.fromWire(summary).diagnostics, isNull);
      expect(
        ScannerTarget.fromWire({
          'target_id': 'w1',
          'title': 'x',
          'status': 'ready',
        }).dpi,
        isNull,
      );
    });

    test('a termination that breaks the schema drops the connection', () async {
      await start();
      final payload = Map<String, dynamic>.from(
        ((_fixture()['examples'] as List).first
                as Map)['terminal_event']['payload']
            as Map,
      );
      payload['termination'] = {
        ...payload['termination'] as Map,
        'coverage_complete': false,
      };
      process.envelope({
        'protocol': 1,
        'type': 'event',
        'method': 'scanner.session.event',
        'payload': payload,
      });
      await _flush();
      expect(transport.connection.value, BackendConnection.disconnected);
    });

    test('rejected termination · diagnostics · readiness · target shapes', () {
      final good = _termination(
        reason: 'identity_review_limit',
        index: 8,
        processed: 8,
        collected: 8,
        coverage: false,
      );
      expect(isValidScannerTerminationWire(good), isTrue);
      for (final bad in <Object?>[
        {...good, 'extra': 1},
        {...good, 'version': 2},
        {...good, 'reason': 'arisu_stop'},
        {...good, 'last_student_id': 'Aris'},
        {...good, 'last_student_id': r'C:\aris'},
        {...good, 'last_student_index': 0},
        {...good, 'processed_students': -1},
        {...good, 'total_students': -1},
        {...good, 'coverage_complete': true},
        {...good, 'coverage_complete': null},
        _termination(reason: 'full_complete', coverage: false),
        _termination(reason: 'single_complete', coverage: false),
        _termination(reason: 'restored_review', coverage: true),
        _termination(reason: 'unknown', coverage: true),
        _termination(reason: 'cancelled', coverage: null),
        Map.of(good)..remove('total_students'),
        null,
        'x',
      ]) {
        expect(isValidScannerTerminationWire(bad), isFalse, reason: '$bad');
      }
      expect(
        isValidScannerTerminationWire(
          _termination(reason: 'unknown', coverage: null),
        ),
        isTrue,
      );
      expect(
        isValidScannerTerminationWire({...good, 'last_student_id': 'mika#2'}),
        isTrue,
      );
      // 학생 terminal 이벤트 밖의 termination.
      expect(
        () => ScannerEvent.fromPayload({
          'session_id': 's',
          'generation': 1,
          'sequence': 1,
          'scan_kind': 'inventory',
          'event_kind': 'terminal',
          'outcome': 'completed',
          'termination': good,
        }),
        throwsFormatException,
      );
      // diagnostics: dpi 범위 · 키 · version.
      for (final bad in <Object?>[
        _diagnostics(dpi: 47),
        _diagnostics(dpi: 961),
        {..._diagnostics(dpi: 144), 'extra': 1},
        {..._diagnostics(), 'version': 2},
        _diagnostics(termination: {...good, 'version': 2}),
      ]) {
        expect(
          () => ScannerDiagnostics.fromWire(bad),
          throwsFormatException,
          reason: '$bad',
        );
      }
      expect(ScannerDiagnostics.fromWire(_diagnostics(dpi: 96)).dpi, 96);
      // readiness 진단: 상태와 값의 짝.
      final ready = ScannerReadinessDiagnostic.ready().toWire();
      expect(
        ScannerReadinessDiagnostic.fromWire(ready).state.wireName,
        'ready',
      );
      for (final bad in <Map<String, dynamic>>[
        {...ready, 'ready': false},
        {...ready, 'missing_count': 1},
        {...ready, 'state': 'not_ready'},
        {...ready, 'error_code': 'something_else'},
        {
          ...ScannerReadinessDiagnostic.requestFailed().toWire(),
          'missing_count': 0,
        },
        {
          ...ScannerReadinessDiagnostic.notReady(
            missingCount: 1,
            corruptCount: 0,
          ).toWire(),
          'missing_names': ['templates/a.png'],
        },
      ]) {
        expect(
          () => ScannerReadinessDiagnostic.fromWire(bad),
          throwsFormatException,
          reason: '$bad',
        );
      }
      // target dpi(읽기 모델에만 받는다).
      Map<String, dynamic> target(Object? dpi) => {
        'target_id': 'w1',
        'title': 'x',
        'status': 'ready',
        'dpi': dpi,
      };
      expect(ScannerTarget.fromWire(target(144)).dpi, 144);
      expect(ScannerTarget.fromWire(target(null)).dpi, isNull);
      expect(() => ScannerTarget.fromWire(target(30)), throwsFormatException);
    });

    test('summary keys: only diagnostics is optional', () {
      final payload = Map<String, dynamic>.from(
        ((_fixture()['examples'] as List).first
                as Map)['summary_response']['payload']
            as Map,
      );
      expect(isValidScannerReportSummaryWire(payload), isTrue);
      expect(
        isValidScannerReportSummaryWire({...payload, 'extra': 1}),
        isFalse,
      );
      expect(
        isValidScannerReportSummaryWire(Map.of(payload)..remove('limits')),
        isFalse,
      );
    });
  });

  group('end line from termination', () {
    String nameOf(ScanSessionController controller) =>
        controller.studentCatalog[_studentId]!.displayName;

    testWidgets(
      'completed + coverage false (early stop) shows the new line and report path',
      (tester) async {
        final service = _Mock(
          scannerTermination: _termination(
            reason: 'identity_review_limit',
            id: _studentId,
            index: 8,
            processed: 8,
            collected: 8,
            coverage: false,
          ),
        );
        addTearDown(service.dispose);
        await _openScanTab(tester, service);
        final controller = await _runFullScan(tester);
        expect(controller.outcome, 'completed');
        final line =
            '전체를 다 돌지 못하고 끝났습니다 — 누구인지 확정하지 못한 학생이 한도만큼 이어졌습니다'
            ' · 8번째 학생 ${nameOf(controller)}에서 · 8명 처리';
        expect(scanEndReasonFor(controller)!.line, line);
        expect(scanEndReasonFor(controller)!.warn, isTrue);
        // 결과가 있으니 학생 검토 보드의 끝 사유 띠에 보인다.
        expect(_key('scan-end-reason-band'), findsOneWidget);
        expect(_text(tester, 'scan-report-band-text'), line);
        expect(
          controller.diagnosticRecord.last,
          endsWith(
            ' reason=identity_review_limit index=8 processed=8 total=-'
            ' coverage=false end_student=$_studentId',
          ),
        );
        _expectPrivateRecord(controller.diagnosticRecord);
        await tester.tap(_key('scan-report-band-open'));
        await tester.pumpAndSettle();
        expect(_key('scan-report-panel'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('a known total says N명 중 and a null id is an unread frame', (
      tester,
    ) async {
      final service = _Mock(
        scannerTermination: _termination(
          reason: 'unknown',
          index: 3,
          processed: 3,
          collected: 2,
          total: 9,
          coverage: false,
        ),
      );
      addTearDown(service.dispose);
      await _openScanTab(tester, service);
      final controller = await _runFullScan(tester);
      expect(
        scanEndReasonFor(controller)!.line,
        '전체를 다 돌지 못하고 끝났습니다 — 이유를 받지 못했습니다'
        ' · 3번째 · 읽지 못한 화면에서 · 9명 중 3명 처리',
      );
      expect(tester.takeException(), isNull);
    });

    for (final (reason, coverage) in const [
      ('full_complete', true),
      ('single_complete', null),
      ('restored_review', null),
      ('unknown', null),
    ]) {
      testWidgets('completed $reason (coverage $coverage) adds no line', (
        tester,
      ) async {
        final service = _Mock(
          scannerTermination: _termination(
            reason: reason,
            index: reason == 'restored_review' ? null : 1,
            id: reason == 'restored_review' ? null : _studentId,
            processed: 4,
            collected: 4,
            coverage: coverage,
          ),
        );
        addTearDown(service.dispose);
        await _openScanTab(tester, service);
        final controller = await _runFullScan(tester);
        expect(controller.outcome, 'completed');
        expect(controller.terminationFor(controller.session!), isNotNull);
        expect(scanEndReasonFor(controller), isNull);
        expect(_key('scan-end-reason-band'), findsNothing);
        expect(_key('scan-end-reason'), findsNothing);
        expect(controller.diagnosticRecord.last, contains(' reason=$reason '));
        expect(tester.takeException(), isNull);
      });
    }

    for (final (reason, code, expected) in const [
      (
        'failed',
        'capture_failed',
        '학생 스캔이 실패로 끝났습니다 · 읽지 못한 화면에서 · 게임 창을 캡처하지 못했습니다 (capture_failed)',
      ),
      ('failed', null, '학생 스캔이 실패로 끝났습니다 · 3번째 학생 #NAME에서 · 이유를 받지 못했습니다'),
      (
        'navigation_limit',
        null,
        '학생 스캔이 실패로 끝났습니다 · 3번째 학생 #NAME에서 · 학생 넘기기 횟수 한도에 닿았습니다',
      ),
      (
        'navigation_unconfirmed',
        'navigation_unconfirmed',
        '학생 스캔이 실패로 끝났습니다 · 3번째 학생 #NAME에서 · 다음 학생으로 넘어갔는지 확인하지 못했습니다 (navigation_unconfirmed)',
      ),
      (
        'identity_review_limit',
        null,
        '학생 스캔이 실패로 끝났습니다 · 3번째 학생 #NAME에서 · 누구인지 확정하지 못한 학생이 한도만큼 이어졌습니다',
      ),
      ('unknown', null, '학생 스캔이 실패로 끝났습니다 · 3번째 학생 #NAME에서 · 이유를 받지 못했습니다'),
    ]) {
      testWidgets(
        'failed $reason (${code ?? 'no code'}) uses the termination',
        (tester) async {
          final unread = code == 'capture_failed';
          final service = _Mock(
            scannerScenario: MockScannerScenario.failed,
            scannerFailureError: code == null
                ? const {}
                : {'code': code, 'message': r'C:\Users\nick\raw message'},
            scannerTermination: _termination(
              reason: reason,
              id: unread ? null : _studentId,
              index: unread ? null : 3,
              processed: 2,
              collected: 2,
              coverage: false,
            ),
          );
          addTearDown(service.dispose);
          await _openScanTab(tester, service);
          final controller = await _runFullScan(tester);
          expect(controller.outcome, 'failed');
          final line = expected.replaceAll('#NAME', nameOf(controller));
          expect(_text(tester, 'scan-end-reason'), line);
          expect(_key('scan-end-reason-report'), findsOneWidget);
          expect(
            controller.diagnosticRecord.last,
            contains(' reason=$reason index=${unread ? '-' : 3} processed=2'),
          );
          _expectPrivateRecord(controller.diagnosticRecord);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('cancelled shows the stop place without an extra reason', (
      tester,
    ) async {
      final service = _Mock(
        scannerTermination: _termination(
          reason: 'cancelled',
          id: _studentId,
          index: 2,
          processed: 1,
          coverage: false,
        ),
      );
      addTearDown(service.dispose);
      await _openScanTab(tester, service);
      final controller = await _runFullScan(tester, cancel: true);
      expect(controller.outcome, 'cancelled');
      expect(
        _text(tester, 'scan-end-reason'),
        '학생 스캔을 중지했습니다 · 2번째 학생 ${nameOf(controller)}에서',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('an unknown student id shows the visit index only', (
      tester,
    ) async {
      final service = _Mock(
        scannerScenario: MockScannerScenario.failed,
        scannerFailureError: const {'code': 'input_failed', 'message': 'x'},
        scannerTermination: _termination(
          reason: 'failed',
          id: 'zz_not_in_catalog',
          index: 5,
          processed: 4,
          coverage: false,
        ),
      );
      addTearDown(service.dispose);
      await _openScanTab(tester, service);
      await _runFullScan(tester);
      expect(
        _text(tester, 'scan-end-reason'),
        '학생 스캔이 실패로 끝났습니다 · 5번째 학생에서 · 게임 창에 입력을 보내지 못했습니다 (input_failed)',
      );
      expect(tester.takeException(), isNull);
    });

    test('reason texts cover all nine reasons', () {
      expect({
        for (final reason in ScannerTerminationReason.values)
          reason.wireName: scanTerminationReasonText(reason),
      }, hasLength(9));
      final schema =
          jsonDecode(
                File(
                  '../contracts/scanner-protocol-v1.schema.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final wire =
          (schema[r'$defs']['studentTermination']['properties']['reason']['enum']
                  as List)
              .cast<String>()
              .toSet();
      expect(
        ScannerTerminationReason.values.map((item) => item.wireName).toSet(),
        wire,
      );
    });
  });

  group('readiness in the report context', () {
    test('ready · not_ready with names · uncertain names · 33+ names', () {
      expect(
        scanReadinessDiagnosticOf({
          'ready': true,
          'missing': <String>[],
          'corrupt': <String>[],
        }).toWire(),
        {
          'state': 'ready',
          'ready': true,
          'missing_count': 0,
          'corrupt_count': 0,
          'missing_names': <String>[],
          'corrupt_names': <String>[],
          'error_code': null,
        },
      );
      expect(scanReadinessDiagnosticOf(_notReady).toWire(), {
        'state': 'not_ready',
        'ready': false,
        'missing_count': 2,
        'corrupt_count': 1,
        'missing_names': ['aris.png', 'student_identity_regions.json'],
        'corrupt_names': ['level_digits.png'],
        'error_code': null,
      });
      final many = scanReadinessDiagnosticOf({
        'ready': false,
        'missing': [for (var i = 0; i < 40; i++) 'templates/t$i.png'],
        'corrupt': <String>[],
      }).toWire();
      expect(many['missing_count'], 40);
      expect(many['missing_names'], hasLength(32));
      expect((many['missing_names'] as List).first, 't0.png');
      // 하나라도 확실하지 않으면(자리표시 · 비문자열 · 앞뒤 공백) 수만 보낸다.
      for (final odd in <Object>[
        'scanner-samples/{account_id}',
        42,
        'templates/ spaced.png',
      ]) {
        final wire = scanReadinessDiagnosticOf({
          'ready': false,
          'missing': ['templates/a.png', odd],
          'corrupt': ['templates/b.png'],
        }).toWire();
        expect(wire['missing_count'], 2, reason: '$odd');
        expect(wire['corrupt_count'], 1, reason: '$odd');
        expect(wire['missing_names'], isEmpty, reason: '$odd');
        expect(wire['corrupt_names'], isEmpty, reason: '$odd');
      }
      // 응답이 없거나 꼴이 어긋나면 unknown(수 · ready null).
      for (final readiness in <Map<String, dynamic>?>[
        null,
        {'ready': true},
        {
          'ready': true,
          'missing': ['a.png'],
          'corrupt': <String>[],
        },
      ]) {
        expect(scanReadinessDiagnosticOf(readiness).toWire(), {
          'state': 'unknown',
          'ready': null,
          'missing_count': null,
          'corrupt_count': null,
          'missing_names': <String>[],
          'corrupt_names': <String>[],
          'error_code': null,
        });
      }
    });

    test(
      'request_failed keeps only allowlisted codes and no raw text',
      () async {
        for (final (error, code) in <(Object, String?)>[
          (
            BackendRemoteException(
              code: 'asset_manifest_invalid',
              message: r'C:\Users\nick\manifest broken',
            ),
            'asset_manifest_invalid',
          ),
          (
            BackendRemoteException(code: 'weird_backend_code', message: 'x'),
            null,
          ),
          (TimeoutException('slow'), 'request_timeout'),
          (BackendDisconnectedException('gone'), 'backend_disconnected'),
          (const FormatException('bad'), 'invalid_response'),
        ]) {
          final service = MockAppService(scannerReadinessError: error);
          addTearDown(service.dispose);
          final controller = ScanSessionController(service: service);
          addTearDown(controller.dispose);
          await controller.refreshPreparation();
          final wire = scanReadinessDiagnosticFor(controller).toWire();
          expect(wire, {
            'state': 'request_failed',
            'ready': null,
            'missing_count': null,
            'corrupt_count': null,
            'missing_names': <String>[],
            'corrupt_names': <String>[],
            'error_code': code,
          }, reason: '$error');
          final encoded = jsonEncode(wire);
          expect(encoded, isNot(contains('Users')));
          expect(encoded, isNot(contains('message')));
        }
        // 아직 읽지 않았으면 unknown.
        final service = MockAppService();
        addTearDown(service.dispose);
        final fresh = ScanSessionController(service: service);
        addTearDown(fresh.dispose);
        expect(
          scanReadinessDiagnosticFor(fresh).state,
          ScannerReadinessDiagnosticState.unknown,
        );
      },
    );

    test('context wire adds scanner_diagnostics only when given', () {
      expect(const ScannerReportContext().toWire().keys, hasLength(6));
      final context = scanReportContextFor(
        appVersion: '1.2.0',
        scannerDiagnostics: ScannerReportClientDiagnostics(
          readiness: scanReadinessDiagnosticOf(_notReady),
        ),
      );
      final wire = context.toWire();
      expect(wire.keys, hasLength(7));
      expect(
        (wire['scanner_diagnostics'] as Map)['readiness']['state'],
        'not_ready',
      );
      expect(jsonEncode(wire), isNot(contains('templates/')));
      expect(context.withoutScannerDiagnostics().toWire().keys, hasLength(6));
      expect(const ScannerReportClientDiagnostics().toWire(), {
        'readiness': null,
      });
    });

    testWidgets(
      'the scan tab keeps the last not_ready readiness for the report',
      (tester) async {
        final service = _Mock(
          scannerScenario: MockScannerScenario.failed,
          scannerReadiness: _notReady,
        );
        addTearDown(service.dispose);
        await _openScanTab(tester, service);
        final controller = _controller(tester);
        // 준비가 끝나지 않은 결과를 기억한 채 신고 창을 연다(준비 응답만 바꿔 스캔은 연다).
        expect(
          scanReadinessDiagnosticFor(controller).state,
          ScannerReadinessDiagnosticState.notReady,
        );
        final record = scanReadinessDiagnosticFor(controller).toWire();
        final panelContext = scanReportContextFor(
          scannerDiagnostics: ScannerReportClientDiagnostics(
            readiness: scanReadinessDiagnosticFor(controller),
          ),
        ).toWire()['scanner_diagnostics'];
        expect((panelContext as Map)['readiness'], record);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'the report panel from the scan tab carries scanner_diagnostics',
      (tester) async {
        final service = _Mock(
          scannerScenario: MockScannerScenario.failed,
          scannerFailureError: const {'code': 'capture_failed', 'message': 'x'},
        );
        addTearDown(service.dispose);
        await _openScanTab(tester, service);
        await _runFullScan(tester);
        await tester.tap(_key('scan-end-reason-report'));
        await tester.pumpAndSettle();
        final panel = tester.widget<ScanReportPanel>(
          find.byType(ScanReportPanel),
        );
        expect(
          panel.controller.context.scannerDiagnostics?.readiness?.toWire(),
          ScannerReadinessDiagnostic.ready().toWire(),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('report panel', () {
    Future<(ScanReportLauncher, ScanReportController)> pumpPanel(
      WidgetTester tester,
      _Mock service, {
      ScannerReportClientDiagnostics? diagnostics,
      Size size = const Size(2560, 1392),
    }) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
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
      final temp = Directory.systemTemp.createTempSync('ba_x2v_report_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final controller = ScanReportController(
        service: service,
        scanner: service,
        session: session,
        files: _Files(temp),
        context: scanReportContextFor(scannerDiagnostics: diagnostics),
      );
      launcher.open(controller, scopeLabel: '학생 전체');
      await tester.pumpAndSettle();
      for (final candidate in controller.candidates) {
        controller.setSelected(candidate.id, true);
      }
      await tester.pumpAndSettle();
      return (launcher, controller);
    }

    for (final (dpi, text) in const [
      (144, '창 배율 · 150% (144 DPI)'),
      (96, '창 배율 · 100% (96 DPI)'),
      (null, '창 배율 · 이 화면에서는 모릅니다 — Windows 설정 → 시스템 → 디스플레이 → 배율에서 확인합니다'),
    ]) {
      testWidgets('summary dpi $dpi → $text', (tester) async {
        final service = _Mock(
          scannerSummaryDiagnostics: _diagnostics(dpi: dpi),
        );
        addTearDown(service.dispose);
        await pumpPanel(tester, service);
        expect(_text(tester, 'scan-report-dpi'), text);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Mock default summary keeps the old shape and the guide line', (
      tester,
    ) async {
      final service = _Mock();
      addTearDown(service.dispose);
      final (_, controller) = await pumpPanel(tester, service);
      expect(controller.summary!.diagnostics, isNull);
      expect(_text(tester, 'scan-report-dpi'), scanReportDpiText(null));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'an accepted export carries the readiness back in the summary',
      (tester) async {
        final service = _Mock();
        addTearDown(service.dispose);
        final (_, controller) = await pumpPanel(
          tester,
          service,
          diagnostics: ScannerReportClientDiagnostics(
            readiness: ScannerReadinessDiagnostic.ready(),
          ),
        );
        await tester.tap(_key('scan-report-save'));
        await tester.pumpAndSettle();
        expect(controller.phase, ScanReportPhase.saved);
        expect(service.exportContexts.single['scanner_diagnostics'], {
          'readiness': ScannerReadinessDiagnostic.ready().toWire(),
        });
        expect(
          controller.export!.summary.diagnostics!.readiness!.state,
          ScannerReadinessDiagnosticState.ready,
        );
        expect(tester.takeException(), isNull);
      },
    );

    for (final size in const [
      Size(1280, 720),
      Size(1920, 1080),
      Size(2560, 1440),
    ]) {
      testWidgets(
        'a rejected diagnostics export shows why and retries without them at $size',
        (tester) async {
          final service = _Mock(
            scannerExportDiagnosticsError: BackendRemoteException(
              code: 'invalid_payload',
              message: r'C:\Users\nick\scanner diagnostics fields are invalid',
            ),
            scannerSummaryDiagnostics: _diagnostics(dpi: 144),
          );
          addTearDown(service.dispose);
          final (_, controller) = await pumpPanel(
            tester,
            service,
            size: size,
            diagnostics: ScannerReportClientDiagnostics(
              readiness: scanReadinessDiagnosticOf(_notReady),
            ),
          );
          await tester.tap(_key('scan-report-save'));
          await tester.pumpAndSettle();
          expect(controller.phase, ScanReportPhase.ready);
          expect(controller.diagnosticsRejected, isTrue);
          expect(
            _text(tester, 'scan-report-error'),
            '계산 엔진이 진단 요약의 꼴을 받지 않았습니다 (invalid_payload) — 진단 없이 다시 만들 수 있습니다',
          );
          expect(_text(tester, 'scan-report-error'), isNot(contains('Users')));
          expect(_text(tester, 'scan-report-dpi'), '창 배율 · 150% (144 DPI)');
          expect(_key('scan-report-retry-without-diagnostics'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.tap(_key('scan-report-retry-without-diagnostics'));
          await tester.pumpAndSettle();
          expect(controller.phase, ScanReportPhase.saved);
          expect(service.exportContexts, hasLength(2));
          expect(
            service.exportContexts.first.containsKey('scanner_diagnostics'),
            isTrue,
          );
          expect(
            service.exportContexts.last.containsKey('scanner_diagnostics'),
            isFalse,
          );
          expect(service.exportContexts.last.keys, hasLength(6));
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('a report-own error keeps the normal text and no retry path', (
      tester,
    ) async {
      final service = _Mock(
        scannerExportDiagnosticsError: BackendRemoteException(
          code: 'report_too_large',
          message: 'x',
        ),
      );
      addTearDown(service.dispose);
      final (_, controller) = await pumpPanel(
        tester,
        service,
        diagnostics: const ScannerReportClientDiagnostics(),
      );
      await tester.tap(_key('scan-report-save'));
      await tester.pumpAndSettle();
      expect(controller.diagnosticsRejected, isFalse);
      expect(
        _text(tester, 'scan-report-error'),
        '신고 파일이 너무 큽니다 — 그림 조각을 빼거나 고른 후보를 줄여 주십시오',
      );
      expect(_key('scan-report-retry-without-diagnostics'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('no overflow', () {
    for (final size in const [
      Size(1280, 720),
      Size(1920, 1080),
      Size(2560, 1440),
    ]) {
      testWidgets('the longest end line, band and report panel fit at $size', (
        tester,
      ) async {
        final service = _Mock(
          scannerScenario: MockScannerScenario.failed,
          scannerFailureError: const {
            'code': 'input_geometry_changed',
            'message': 'x',
          },
          scannerTermination: _termination(
            reason: 'navigation_unconfirmed',
            id: _studentId,
            index: 187,
            processed: 186,
            collected: 186,
            total: 240,
            coverage: false,
          ),
          scannerSummaryDiagnostics: _diagnostics(dpi: 144),
        );
        addTearDown(service.dispose);
        await _openScanTab(tester, service, size: size);
        final controller = await _runFullScan(tester);
        service.readinessNow = _notReady;
        await controller.refreshPreparation();
        await tester.pumpAndSettle();
        expect(_key('scan-start-detail'), findsOneWidget);
        expect(_key('scan-end-reason'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(_key('scan-end-reason-report'));
        await tester.pumpAndSettle();
        expect(_text(tester, 'scan-report-dpi'), '창 배율 · 150% (144 DPI)');
        expect(tester.takeException(), isNull);
      });

      testWidgets('the early-stop band fits at $size', (tester) async {
        final service = _Mock(
          scannerTermination: _termination(
            reason: 'identity_review_limit',
            id: _studentId,
            index: 187,
            processed: 186,
            collected: 186,
            total: 240,
            coverage: false,
          ),
        );
        addTearDown(service.dispose);
        await _openScanTab(tester, service, size: size);
        await _runFullScan(tester);
        expect(_key('scan-end-reason-band'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
