// X5U: 스캔 문제 신고(contracts/scan-report-v1, XB cf-x5-handoff 2026-10-25). DTO 엄격 해독(예시 · 거부), 새 scanner 오류
// 4종, Mock summary · export, 신고 창(후보 체크 · 빈 선택 규칙 · 그림 조각 · 메모 240 · SHA 불일치 거부 · 저장 취소 쓰기 0 ·
// 저장 성공), 스캔 탭 띠 · 머리 버튼, 설정 '스캔 문제 신고' 줄, 1280×720 넘침 0. 실제 백엔드는
// scan_report_x5u_process_e2e_test.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/app_service.dart'
    show BackendConnection;
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/external_link.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_scan_report.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scan_report_file.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/sha256.dart';
import 'package:ba_planner_v7/ui/pages/settings_page.dart';
import 'package:ba_planner_v7/ui/settings/settings_sections.dart'
    show SettingsActionButton;
import 'package:ba_planner_v7/ui/scan/report/scan_report_band.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_controller.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_modal.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_panel.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

/// XB `sample-rpc-trace-main.json`의 summary 응답(실제 main 백엔드 값).
Map<String, dynamic> _summaryWire({
  int fallback = 1,
  int unconfirmed = 0,
  int failed = 0,
}) => {
  'fallback_cells': fallback,
  'unconfirmed_cells': unconfirmed,
  'failed_slots': failed,
  'candidate_count': 2,
  'review_required_count': 0,
  'evidence_status_counts': {'ok': 1},
  'unlock_recaptures': 0,
  'limits': {
    'fallback_cells': null,
    'unconfirmed_cells': null,
    'failed_slots': null,
  },
  'limit_exceeded': null,
  'limit_calibration': 'pending',
};

Map<String, dynamic> _exportWire(Uint8List zip, {String? sha, int? bytes}) => {
  'filename': scannerReportFilename,
  'zip_base64': base64.encode(zip),
  'bytes': bytes ?? zip.length,
  'sha256': sha ?? sha256Hex(zip),
  'summary': _summaryWire(),
  'recognition_replay': false,
  'images_included': 0,
};

final _zip = mockStoredZip({'diagnostic.json': utf8.encode('{"x5u":true}')});

const _session = ScannerSession(
  id: 's1',
  generation: 1,
  kind: ScannerKind.student,
);

ScannerReportRequest _request({
  List<String> ids = const ['c1'],
  String note = '',
  ScannerReportContext context = const ScannerReportContext(),
}) => ScannerReportRequest(
  session: _session,
  candidateIds: ids,
  includeImages: true,
  note: note,
  context: context,
);

/// 저장 대화상자 대역: [directory]에 쓴다. [cancel]이면 아무것도 쓰지 않고 null.
class _Files implements ScanReportFileService {
  _Files(this.directory, {this.cancel = false});

  final Directory directory;
  bool cancel;
  final List<String> names = [];

  @override
  Future<String?> save({
    required String suggestedName,
    required Uint8List bytes,
  }) async {
    names.add(suggestedName);
    if (cancel) return null;
    final file = File(
      '${directory.path}${Platform.pathSeparator}$suggestedName',
    )..writeAsBytesSync(bytes);
    return file.path;
  }
}

/// export를 바꿔 끼우는 Mock(오류 코드 · 변조 응답).
class _ReportMock extends F3dScannedMockAppService {
  _ReportMock({super.scannerScenario});

  /// 이 코드로 export를 거절한다.
  String? exportError;

  /// export 응답의 sha256을 바꾼다(DTO가 거부해야 한다).
  bool tamper = false;
  int exports = 0;

  @override
  Future<ScannerReportExport> exportScannerReport(
    ScannerReportRequest request,
  ) async {
    exports += 1;
    final code = exportError;
    if (code != null) {
      throw BackendRemoteException(code: code, message: 'test $code');
    }
    if (tamper) {
      final wire = _exportWire(_zip, sha: 'f' * 64);
      return ScannerReportExport.fromWire(wire);
    }
    return super.exportScannerReport(request);
  }
}

/// Mock 스캔 하나를 끝까지 돌린다(실제 시간 — `test` 안).
Future<ScannerSession> _runMockScan(
  MockAppService service, {
  ScannerKind kind = ScannerKind.student,
}) async {
  final terminal = service.scannerEvents.firstWhere(
    (event) => event.eventKind == ScannerEventKind.terminal,
  );
  final session = await service.startScannerSession(
    kind,
    'mock-window',
    studentScanMode: StudentScanMode.full,
    inventoryScanProfile: kind == ScannerKind.inventory
        ? InventoryScanProfile.activityReports
        : null,
  );
  await terminal.timeout(const Duration(seconds: 5));
  return session;
}

/// 위젯 시험 안에서 Mock 스캔 하나를 끝낸다(가짜 시간).
Future<ScannerSession> _pumpMockScan(
  WidgetTester tester,
  MockAppService service,
) async {
  final session = await service.startScannerSession(
    ScannerKind.student,
    'mock-window',
    studentScanMode: StudentScanMode.full,
  );
  for (var step = 0; step < 10; step += 1) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(service.lastTerminalScannerSession.value?.id, session.id);
  return session;
}

Future<ScanReportLauncher> _pumpPanel(
  WidgetTester tester,
  MockAppService service,
  ScannerSession session,
  ScanReportFileService files, {
  Size size = const Size(2560, 1392),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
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
  launcher.open(
    ScanReportController(
      service: service,
      scanner: service,
      session: session,
      files: files,
    ),
    scopeLabel: '학생 전체',
  );
  await tester.pumpAndSettle();
  return launcher;
}

String? _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key))).data;

Future<void> _tapSave(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('scan-report-save')));
  await tester.pumpAndSettle();
}

void main() {
  group('sha256', () {
    test('FIPS 180-4 vectors', () {
      expect(
        sha256Hex(const []),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        sha256Hex(utf8.encode('abc')),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(
        sha256Hex(
          utf8.encode(
            'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
          ),
        ),
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
      );
      expect(
        sha256Hex(Uint8List(1000000)..fillRange(0, 1000000, 0x61)),
        'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0',
      );
    });
  });

  group('summary DTO', () {
    test('accepts the main backend example and keeps null limits null', () {
      final summary = ScannerReportSummary.fromWire(_summaryWire());
      expect(summary.fallbackCells, 1);
      expect(summary.problemCells, 1);
      expect(summary.evidenceStatusCounts, {'ok': 1});
      expect(summary.limits.fallbackCells, isNull);
      expect(summary.limits.unconfirmedCells, isNull);
      expect(summary.limits.failedSlots, isNull);
      expect(summary.limitExceeded, isNull);
      expect(summary.limitCalibration, ScannerReportLimitCalibration.pending);
      expect(isValidScannerReportSummaryWire(_summaryWire()), isTrue);
    });

    test('accepts configured limits with an exceeded flag', () {
      final summary = ScannerReportSummary.fromWire({
        ..._summaryWire(),
        'limits': {
          'fallback_cells': 0,
          'unconfirmed_cells': 3,
          'failed_slots': null,
        },
        'limit_exceeded': true,
        'limit_calibration': 'configured',
      });
      expect(summary.limits.fallbackCells, 0);
      expect(summary.limits.failedSlots, isNull);
      expect(summary.limitExceeded, isTrue);
    });

    final rejects = <String, Object?>{
      'missing key': {..._summaryWire()}..remove('unlock_recaptures'),
      'unknown key': {..._summaryWire(), 'extra': 0},
      'negative count': {..._summaryWire(), 'failed_slots': -1},
      'double count': {..._summaryWire(), 'fallback_cells': 1.0},
      'string count': {..._summaryWire(), 'candidate_count': '2'},
      'status count 0': {
        ..._summaryWire(),
        'evidence_status_counts': {'ok': 0},
      },
      'status count string': {
        ..._summaryWire(),
        'evidence_status_counts': {'ok': '1'},
      },
      'limits missing key': {
        ..._summaryWire(),
        'limits': {'fallback_cells': null, 'unconfirmed_cells': null},
      },
      'limits extra key': {
        ..._summaryWire(),
        'limits': {
          'fallback_cells': null,
          'unconfirmed_cells': null,
          'failed_slots': null,
          'x': null,
        },
      },
      'limit negative': {
        ..._summaryWire(),
        'limits': {
          'fallback_cells': -1,
          'unconfirmed_cells': null,
          'failed_slots': null,
        },
      },
      'limit_exceeded string': {..._summaryWire(), 'limit_exceeded': 'no'},
      'calibration unknown': {..._summaryWire(), 'limit_calibration': 'auto'},
      'not an object': ['fallback_cells'],
    };
    for (final MapEntry(:key, :value) in rejects.entries) {
      test('rejects $key', () {
        expect(
          () => ScannerReportSummary.fromWire(value),
          throwsFormatException,
        );
        expect(isValidScannerReportSummaryWire(value), isFalse);
      });
    }
  });

  group('export request', () {
    test('sends exactly six keys and a six-key context with nulls', () {
      final wire = _request(
        note: '노아 전용무기',
        context: const ScannerReportContext(
          appVersion: '0.1.0',
          windowSize: (1280, 720),
        ),
      ).toWire();
      expect(wire.keys.toSet(), {
        'session_id',
        'generation',
        'candidate_ids',
        'include_images',
        'note',
        'context',
      });
      expect(wire['context'], {
        'app_version': '0.1.0',
        'data_version_id': null,
        'asset_version': null,
        'window_size': [1280, 720],
        'dpi': null,
        'scan_profile': null,
      });
      expect(wire['candidate_ids'], ['c1']);
    });

    test('allows an empty selection on the wire (backend decides)', () {
      expect(_request(ids: const []).toWire()['candidate_ids'], isEmpty);
    });

    test('note limit counts code points and forbids line breaks', () {
      expect(_request(note: '가' * 240).toWire()['note'], hasLength(240));
      expect(() => _request(note: '가' * 241).toWire(), throwsFormatException);
      expect(() => _request(note: 'a\nb').toWire(), throwsFormatException);
      expect(() => _request(note: 'a\rb').toWire(), throwsFormatException);
      // 이모지 하나 = code point 1(UTF-16 2) — 240개까지 받는다.
      expect(_request(note: '😀' * 240).toWire()['note'], isNotEmpty);
    });

    test('rejects duplicate or empty ids and invalid context values', () {
      expect(
        () => _request(ids: const ['a', 'a']).toWire(),
        throwsFormatException,
      );
      expect(() => _request(ids: const ['']).toWire(), throwsFormatException);
      for (final context in const [
        ScannerReportContext(appVersion: 'C:\\Users\\name'),
        ScannerReportContext(scanProfile: 'has space'),
        ScannerReportContext(windowSize: (0, 720)),
        ScannerReportContext(windowSize: (1280, 16385)),
        ScannerReportContext(dpi: 47),
        ScannerReportContext(dpi: 961),
      ]) {
        expect(
          () => _request(context: context).toWire(),
          throwsFormatException,
        );
      }
      expect(ScannerReportContext.token('Blue Archive'), isNull);
      expect(ScannerReportContext.token('jp-1.73.0'), 'jp-1.73.0');
    });
  });

  group('export response DTO', () {
    test('decodes a valid ZIP and checks size and SHA-256', () {
      final export = ScannerReportExport.fromWire(_exportWire(_zip));
      expect(export.zip, _zip);
      expect(export.bytes, _zip.length);
      expect(export.sha256, sha256Hex(_zip));
      expect(export.recognitionReplay, isFalse);
      expect(export.imagesIncluded, 0);
    });

    final rejects = <String, Map<String, dynamic>>{
      'SHA-256 mismatch': _exportWire(_zip, sha: 'f' * 64),
      'size mismatch': _exportWire(_zip, bytes: _zip.length + 1),
      'uppercase sha': _exportWire(_zip, sha: sha256Hex(_zip).toUpperCase()),
      'other filename': {..._exportWire(_zip), 'filename': 'report.zip'},
      'unknown key': {..._exportWire(_zip), 'path': 'C:/x.zip'},
      'missing key': {..._exportWire(_zip)}..remove('images_included'),
      'replay without images': {
        ..._exportWire(_zip),
        'recognition_replay': true,
      },
      'too many images': {..._exportWire(_zip), 'images_included': 129},
      'not base64': {..._exportWire(_zip), 'zip_base64': '***'},
      'not a zip': _exportWire(Uint8List.fromList(utf8.encode('not a zip'))),
      'over 8 MiB': _exportWire(_zip, bytes: 8388609),
      'bad summary': {..._exportWire(_zip), 'summary': <String, dynamic>{}},
    };
    for (final MapEntry(:key, :value) in rejects.entries) {
      test('rejects $key', () {
        expect(
          () => ScannerReportExport.fromWire(value),
          throwsFormatException,
        );
      });
    }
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

    Map<String, dynamic> last() =>
        jsonDecode(process.writes.last) as Map<String, dynamic>;

    test(
      'summary sends exactly {session_id, generation, include_diagnostics}',
      () async {
        final future = scanner.scannerReportSummary(_session);
        await Future<void>.delayed(Duration.zero);
        expect(last()['method'], 'scanner.report.summary');
        // X2V: scanner-diagnostics-v1 opt-in(`e2a518889`).
        expect(last()['payload'], {
          'session_id': 's1',
          'generation': 1,
          'include_diagnostics': true,
        });
        process.respond(last(), _summaryWire(unconfirmed: 2));
        expect((await future).unconfirmedCells, 2);
      },
    );

    test('export round trip verifies the digest', () async {
      final future = scanner.exportScannerReport(_request());
      await Future<void>.delayed(Duration.zero);
      expect(last()['method'], 'scanner.report.export');
      expect((last()['payload'] as Map).keys.toSet(), hasLength(6));
      process.respond(last(), _exportWire(_zip));
      expect((await future).zip, _zip);
    });

    test('a digest mismatch fails that request only', () async {
      final future = scanner.exportScannerReport(_request());
      await Future<void>.delayed(Duration.zero);
      process.respond(last(), _exportWire(_zip, sha: '0' * 64));
      await expectLater(future, throwsFormatException);
      expect(transport.connection.value, BackendConnection.connected);
    });

    test('an invalid request is refused before it is sent', () async {
      final writes = process.writes.length;
      await expectLater(
        scanner.exportScannerReport(_request(note: 'a\nb')),
        throwsFormatException,
      );
      expect(process.writes.length, writes);
    });

    for (final code in [
      ...scannerReportErrorCodes,
      'practice_profile_required',
    ]) {
      test('accepts the scanner error $code', () async {
        final future = scanner.exportScannerReport(_request());
        await Future<void>.delayed(Duration.zero);
        process.respond(last(), {
          'error': {'code': code, 'message': 'x'},
        });
        await expectLater(
          future,
          throwsA(
            isA<BackendRemoteException>().having((e) => e.code, 'code', code),
          ),
        );
        expect(transport.connection.value, BackendConnection.connected);
      });
    }

    test(
      'an unknown error code or summary shape is a protocol error',
      () async {
        final future = scanner.scannerReportSummary(_session);
        await Future<void>.delayed(Duration.zero);
        process.respond(last(), {..._summaryWire(), 'extra': 1});
        await expectLater(future, throwsA(isA<BackendProtocolException>()));
      },
    );

    test(
      'a terminal student session becomes the last reportable one',
      () async {
        final started = scanner.startScannerSession(ScannerKind.student, 'w1');
        await Future<void>.delayed(Duration.zero);
        process.respond(last(), {
          'session_id': 's1',
          'generation': 1,
          'scan_kind': 'student',
          // CP1b: 학생 시작은 입력 정책을 협상한다(echo가 없으면 클라이언트가 취소).
          'input_policy': scannerCooperativeInputPolicy,
          // SF1R: 재개 결과 버전도 같이 협상한다.
          'resume_effect_version': 1,
        });
        await started;
        expect(scanner.lastTerminalScannerSession.value, isNull);
        process.event({
          'session_id': 's1',
          'generation': 1,
          'sequence': 1,
          'scan_kind': 'student',
          'event_kind': 'terminal',
          'outcome': 'failed',
        });
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(scanner.lastTerminalScannerSession.value?.id, 's1');
      },
    );
  });

  group('Mock', () {
    test(
      'summary counts the review cell; a running session is not ready',
      () async {
        final service = MockAppService(
          scannerScenario: MockScannerScenario.reviewRequired,
        );
        addTearDown(service.dispose);
        final running = await service.startScannerSession(
          ScannerKind.student,
          'mock-window',
        );
        await expectLater(
          service.scannerReportSummary(running),
          throwsA(
            isA<BackendRemoteException>().having(
              (e) => e.code,
              'code',
              'report_not_ready',
            ),
          ),
        );
        await service.scannerEvents
            .firstWhere((event) => event.eventKind == ScannerEventKind.terminal)
            .timeout(const Duration(seconds: 5));
        final summary = await service.scannerReportSummary(running);
        expect(summary.unconfirmedCells, 1);
        expect(summary.fallbackCells, 0);
        expect(summary.candidateCount, 1);
        expect(summary.limits.failedSlots, isNull);
        expect(service.lastTerminalScannerSession.value?.id, running.id);
      },
    );

    test('export needs an explicit selection when candidates exist', () async {
      final service = MockAppService();
      addTearDown(service.dispose);
      final session = await _runMockScan(service);
      await expectLater(
        service.exportScannerReport(
          ScannerReportRequest(
            session: session,
            candidateIds: const [],
            includeImages: false,
            note: '',
            context: const ScannerReportContext(),
          ),
        ),
        throwsA(
          isA<BackendRemoteException>().having(
            (e) => e.code,
            'code',
            'invalid_payload',
          ),
        ),
      );
      final snapshot = await service.scannerSnapshot(session);
      final export = await service.exportScannerReport(
        ScannerReportRequest(
          session: session,
          candidateIds: [snapshot.candidates.single.id],
          includeImages: true,
          note: '한 줄',
          context: const ScannerReportContext(),
        ),
      );
      expect(export.filename, scannerReportFilename);
      expect(sha256Hex(export.zip), export.sha256);
      expect(export.recognitionReplay, isFalse);
      expect(
        utf8.decode(export.zip, allowMalformed: true),
        contains('diagnostic.json'),
      );
    });

    test(
      'a failed session with no candidates exports a diagnostic ZIP',
      () async {
        final service = MockAppService(
          scannerScenario: MockScannerScenario.failed,
        );
        addTearDown(service.dispose);
        final session = await _runMockScan(service);
        final summary = await service.scannerReportSummary(session);
        expect(summary.candidateCount, 0);
        final export = await service.exportScannerReport(
          ScannerReportRequest(
            session: session,
            candidateIds: const [],
            includeImages: true,
            note: '',
            context: const ScannerReportContext(),
          ),
        );
        expect(export.imagesIncluded, 0);
        expect(export.recognitionReplay, isFalse);
      },
    );

    test(
      'unknown session, unknown candidate and ended tutorial sessions',
      () async {
        final service = MockAppService();
        addTearDown(service.dispose);
        await expectLater(
          service.scannerReportSummary(_session),
          throwsA(
            isA<BackendRemoteException>().having(
              (e) => e.code,
              'code',
              'session_not_found',
            ),
          ),
        );
        final session = await _runMockScan(service);
        await expectLater(
          service.exportScannerReport(
            ScannerReportRequest(
              session: session,
              candidateIds: const ['missing'],
              includeImages: false,
              note: '',
              context: const ScannerReportContext(),
            ),
          ),
          throwsA(
            isA<BackendRemoteException>().having(
              (e) => e.code,
              'code',
              'candidate_not_found',
            ),
          ),
        );

        // 임시 계정 세션을 끝내면 그 세션은 practice_profile_required(계약 "ended/replaced practice sessions").
        final created = (await service.createPractice(
          PracticeCreateRequest(
            originProfileId: f3dDefaultProfileId,
            expectedOriginRevision: 0,
            idempotencyKey: 'x5u-practice',
          ),
        )).practice!;
        final terminal = service.scannerEvents.firstWhere(
          (event) => event.eventKind == ScannerEventKind.terminal,
        );
        final practice = await service.startScannerSession(
          ScannerKind.student,
          practiceVirtualTargetId,
          profileId: created.profileId,
          studentScanMode: StudentScanMode.full,
        );
        await terminal.timeout(const Duration(seconds: 10));
        final current = (await service.currentPractice()).practice!;
        await service.endPractice(
          PracticeEndRequest(
            profileId: current.profileId,
            expectedRevision: current.revision,
            idempotencyKey: 'x5u-practice-end',
            reason: PracticeEndReason.dismissed,
          ),
        );
        await expectLater(
          service.scannerReportSummary(practice),
          throwsA(
            isA<BackendRemoteException>().having(
              (e) => e.code,
              'code',
              'practice_profile_required',
            ),
          ),
        );
      },
    );
  });

  group('report panel', () {
    late Directory temp;

    setUp(() => temp = Directory.systemTemp.createTempSync('ba_planner_x5u_'));
    tearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows가 늦게 놓으면 남긴다.
      }
    });

    for (final size in const [Size(1280, 720), Size(2560, 1392)]) {
      testWidgets(
        'problem candidates are preselected; save writes the ZIP at $size',
        (tester) async {
          final service = _ReportMock(
            scannerScenario: MockScannerScenario.reviewRequired,
          );
          addTearDown(service.dispose);
          final session = await _pumpMockScan(tester, service);
          final files = _Files(temp);
          final launcher = await _pumpPanel(
            tester,
            service,
            session,
            files,
            size: size,
          );
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('scan-report-panel')),
            findsOneWidget,
          );
          expect(_text(tester, 'scan-report-scope'), '이번 스캔 · 학생 전체 · —');
          expect(
            _text(tester, 'scan-report-candidate-count'),
            '신고에 넣을 후보 · 1 / 1',
          );
          expect(
            _text(tester, 'scan-report-limits'),
            '허용 한계 · 실측 전이라 아직 정하지 않았습니다',
          );
          expect(_text(tester, 'scan-report-privacy'), scanReportPrivacyText);
          expect(_text(tester, 'scan-report-note-remaining'), '남은 글자 240');
          // 패널이 창 안에 있다.
          final panel = tester.getRect(
            find.byKey(const ValueKey('scan-report-panel')),
          );
          expect(panel.top, greaterThanOrEqualTo(0));
          expect(panel.bottom, lessThanOrEqualTo(size.height));
          expect(panel.right, lessThanOrEqualTo(size.width));

          await _tapSave(tester);
          expect(tester.takeException(), isNull);
          expect(files.names, [scannerReportFilename]);
          expect(_text(tester, 'scan-report-saved'), scanReportSavedTitle);
          final saved = File(
            '${temp.path}${Platform.pathSeparator}$scannerReportFilename',
          );
          expect(saved.existsSync(), isTrue);
          final bytes = saved.readAsBytesSync();
          expect(sha256Hex(bytes), launcher.controller!.export!.sha256);
          expect(bytes.sublist(0, 2), [0x50, 0x4b]);
          expect(
            find.byKey(const ValueKey('scan-report-saved-diagnostic')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('scan-report-issues')),
            findsOneWidget,
          );
        },
      );
    }

    testWidgets(
      'unchecking every candidate blocks saving; checking again allows it',
      (tester) async {
        final service = _ReportMock(
          scannerScenario: MockScannerScenario.reviewRequired,
        );
        addTearDown(service.dispose);
        final session = await _pumpMockScan(tester, service);
        final launcher = await _pumpPanel(
          tester,
          service,
          session,
          _Files(temp),
        );
        final id = launcher.controller!.candidates.single.id;
        await tester.tap(find.byKey(ValueKey('scan-report-candidate-$id')));
        await tester.pumpAndSettle();
        expect(
          _text(tester, 'scan-report-blocked'),
          '신고에 넣을 후보를 하나 이상 골라 주십시오',
        );
        expect(launcher.controller!.canSave, isFalse);
        await _tapSave(tester);
        expect(service.exports, 0);
        await tester.tap(find.byKey(ValueKey('scan-report-candidate-$id')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('scan-report-blocked')), findsNothing);
        expect(launcher.controller!.canSave, isTrue);
      },
    );

    testWidgets('a session without candidates allows the empty selection', (
      tester,
    ) async {
      final service = _ReportMock(scannerScenario: MockScannerScenario.failed);
      addTearDown(service.dispose);
      final session = await _pumpMockScan(tester, service);
      final files = _Files(temp);
      final launcher = await _pumpPanel(tester, service, session, files);
      expect(
        find.byKey(const ValueKey('scan-report-no-candidates')),
        findsOneWidget,
      );
      expect(launcher.controller!.canSave, isTrue);
      await _tapSave(tester);
      expect(files.names, hasLength(1));
      expect(_text(tester, 'scan-report-saved'), scanReportSavedTitle);
      // 공개 저장소(CM 11-24 20:42): 'GitHub Issues 열기'는 새 글 주소만 연다(파일은 보내지 않는다).
      expect(_text(tester, 'scan-report-issues'), scanReportIssuesText);
      final opened = <String>[];
      final previous = externalLinkOpener;
      externalLinkOpener = (link) async {
        opened.add(link);
        return true;
      };
      addTearDown(() => externalLinkOpener = previous);
      await tester.tap(find.byKey(const ValueKey('scan-report-open-issues')));
      await tester.pump();
      expect(opened, [publicIssuesNewUrl]);
    });

    testWidgets('image toggle defaults on and the note keeps one line of 240', (
      tester,
    ) async {
      final service = _ReportMock(
        scannerScenario: MockScannerScenario.reviewRequired,
      );
      addTearDown(service.dispose);
      final session = await _pumpMockScan(tester, service);
      final launcher = await _pumpPanel(tester, service, session, _Files(temp));
      final controller = launcher.controller!;
      expect(controller.includeImages, isTrue);
      await tester.tap(
        find.byKey(const ValueKey('scan-report-include-images')),
      );
      await tester.pumpAndSettle();
      expect(controller.includeImages, isFalse);

      await tester.enterText(
        find.byKey(const ValueKey('scan-report-note')),
        '${'가' * 200}\n${'나' * 100}',
      );
      await tester.pumpAndSettle();
      expect(controller.note.runes.length, 240);
      expect(controller.note.contains('\n'), isFalse);
      expect(_text(tester, 'scan-report-note-remaining'), '남은 글자 0');
      expect(tester.takeException(), isNull);
    });

    testWidgets('cancelling the save dialog writes nothing', (tester) async {
      final service = _ReportMock(
        scannerScenario: MockScannerScenario.reviewRequired,
      );
      addTearDown(service.dispose);
      final session = await _pumpMockScan(tester, service);
      final files = _Files(temp, cancel: true);
      final launcher = await _pumpPanel(tester, service, session, files);
      await _tapSave(tester);
      expect(files.names, [scannerReportFilename]);
      expect(temp.listSync(), isEmpty);
      expect(launcher.controller!.phase, ScanReportPhase.ready);
      expect(_text(tester, 'scan-report-notice'), '저장을 취소했습니다 — 아무것도 쓰지 않았습니다');
    });

    testWidgets('a SHA-256 mismatch is refused and nothing is saved', (
      tester,
    ) async {
      final service = _ReportMock(
        scannerScenario: MockScannerScenario.reviewRequired,
      )..tamper = true;
      addTearDown(service.dispose);
      final session = await _pumpMockScan(tester, service);
      final files = _Files(temp);
      await _pumpPanel(tester, service, session, files);
      await _tapSave(tester);
      expect(files.names, isEmpty);
      expect(temp.listSync(), isEmpty);
      expect(
        _text(tester, 'scan-report-error'),
        '받은 신고 파일이 손상되었습니다 — 다시 만들어 주십시오',
      );
    });

    for (final (code, text) in const [
      ('report_not_ready', '스캔이 끝난 뒤에만 신고 파일을 만들 수 있습니다'),
      ('report_unsupported', '이 스캔 종류는 신고 파일을 지원하지 않습니다'),
      ('report_too_large', '신고 파일이 너무 큽니다 — 그림 조각을 빼거나 고른 후보를 줄여 주십시오'),
      ('invalid_report_image', '그림 조각을 넣지 못했습니다 — 그림 조각을 빼고 다시 만들어 주십시오'),
    ]) {
      testWidgets('shows the $code error and stays editable', (tester) async {
        final service = _ReportMock(
          scannerScenario: MockScannerScenario.reviewRequired,
        )..exportError = code;
        addTearDown(service.dispose);
        final session = await _pumpMockScan(tester, service);
        final files = _Files(temp);
        final launcher = await _pumpPanel(tester, service, session, files);
        await _tapSave(tester);
        expect(_text(tester, 'scan-report-error'), text);
        expect(launcher.controller!.errorCode, code);
        expect(launcher.controller!.phase, ScanReportPhase.ready);
        expect(files.names, isEmpty);
        expect(find.textContaining(code), findsNothing);
      });
    }

    testWidgets('an ended tutorial session shows the blocked reason', (
      tester,
    ) async {
      final service = _ReportMock();
      addTearDown(service.dispose);
      final launcher = await _pumpPanel(
        tester,
        service,
        _session,
        _Files(temp),
      );
      // Mock이 모르는 세션 → 요약 실패 패널.
      expect(
        _text(tester, 'scan-report-error'),
        '이 스캔 기록이 더 이상 없습니다 — 다시 스캔한 뒤 신고해 주십시오',
      );
      expect(launcher.controller!.phase, ScanReportPhase.failed);
      expect(
        scanReportErrorText(
          BackendRemoteException(
            code: 'practice_profile_required',
            message: 'x',
          ),
        ),
        '튜토리얼 연습 스캔은 신고할 수 없습니다',
      );
    });
  });

  group('scan tab band', () {
    const target = ScannerTarget(
      id: 'mock-window',
      title: 'Mock Blue Archive',
      status: ScannerTargetStatus.ready,
      foreground: true,
      clientWidth: 2560,
      clientHeight: 1440,
      game: ScannerTargetGame.blueArchive,
    );

    Future<ScanTabPage> openScanTab(
      WidgetTester tester,
      MockAppService service,
      Size size,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(BAPlannerApp(service: service));
      await tester.pumpAndSettle();
      final page = tester.widget<ScanTabPage>(
        find.byType(ScanTabPage, skipOffstage: false),
      );
      page.connectedTarget!.connect(target);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('top-tab-scan')));
      await tester.pumpAndSettle();
      return page;
    }

    Future<void> finishScan(WidgetTester tester, ScanTabPage page) async {
      page.controller.pickStudent(StudentScanMode.full);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('scan-pick-start')));
      for (var step = 0; step < 20; step += 1) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpAndSettle();
    }

    for (final size in const [Size(1280, 720), Size(2560, 1392)]) {
      testWidgets('review board shows the band and opens the panel at $size', (
        tester,
      ) async {
        final service = F3dScannedMockAppService(
          scannerScenario: MockScannerScenario.reviewRequired,
        );
        addTearDown(service.dispose);
        final page = await openScanTab(tester, service, size);
        await finishScan(tester, page);
        expect(find.byKey(const ValueKey('scan-review')), findsOneWidget);
        expect(find.byKey(const ValueKey('scan-report-band')), findsOneWidget);
        // SRB1: Mock 표본은 확정 못 한 칸 1칸(보조 방식 · 못 읽은 칸 0)이다.
        expect(
          _text(tester, 'scan-report-band-text'),
          scanReportBandText(
            failedSlots: 0,
            unconfirmedCells: 1,
            fallbackCells: 0,
          ),
        );
        expect(
          find.byKey(const ValueKey('scan-report-header-open')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        // 띠는 제목 위, 제목은 띠 아래.
        final band = tester.getRect(
          find.byKey(const ValueKey('scan-report-band')),
        );
        final title = tester.getRect(find.text('학생 스캔 결과 검토').first);
        expect(band.bottom, lessThanOrEqualTo(title.top + 0.5));
        expect(band.right, lessThanOrEqualTo(size.width));

        await tester.tap(find.byKey(const ValueKey('scan-report-band-open')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('scan-report-panel')), findsOneWidget);
        expect(
          _text(tester, 'scan-report-candidate-count'),
          '신고에 넣을 후보 · 1 / 1',
        );
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('scan-report-cancel')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('scan-report-panel')), findsNothing);

        await tester.tap(find.byKey(const ValueKey('scan-report-band-close')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('scan-report-band')), findsNothing);
        expect(
          find.byKey(const ValueKey('scan-report-header-open')),
          findsOneWidget,
        );
      });
    }

    testWidgets('zero problem cells leave only the quiet header entry', (
      tester,
    ) async {
      final service = F3dScannedMockAppService();
      addTearDown(service.dispose);
      final page = await openScanTab(tester, service, const Size(2560, 1392));
      await finishScan(tester, page);
      expect(find.byKey(const ValueKey('scan-review')), findsOneWidget);
      expect(find.byKey(const ValueKey('scan-report-band')), findsNothing);
      expect(
        find.byKey(const ValueKey('scan-report-header-open')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('scan-report-header-open')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('scan-report-panel')), findsOneWidget);
      // 문제 없는 후보는 미리 고르지 않는다.
      expect(_text(tester, 'scan-report-candidate-count'), '신고에 넣을 후보 · 0 / 1');
    });
  });

  group('settings row', () {
    Future<void> pumpSettings(
      WidgetTester tester,
      MockAppService service, {
      Size size = const Size(2560, 1392),
    }) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: SettingsPage(
              service: service,
              onOpenScan: () {},
              onOpenDiagnostics: () {},
              onProfileChanged: () {},
              onRecoveryCompleted: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    bool enabled(WidgetTester tester) =>
        tester
            .widget<SettingsActionButton>(
              find.byKey(const ValueKey('settings-scan-report-button')),
            )
            .onPressed !=
        null;

    for (final size in const [Size(1280, 720), Size(2560, 1392)]) {
      testWidgets(
        'disabled without a finished scan, opens the panel after one at $size',
        (tester) async {
          final service = F3dScannedMockAppService(
            scannerScenario: MockScannerScenario.reviewRequired,
          );
          addTearDown(service.dispose);
          await pumpSettings(tester, service, size: size);
          expect(enabled(tester), isFalse);
          expect(
            find.textContaining(settingsScanReportDisabledReason),
            findsWidgets,
          );

          await _pumpMockScan(tester, service);
          await tester.pumpAndSettle();
          expect(enabled(tester), isTrue);
          await tester.tap(
            find.byKey(const ValueKey('settings-scan-report-button')),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('scan-report-panel')),
            findsOneWidget,
          );
          expect(_text(tester, 'scan-report-scope'), '이번 스캔 · 학생 전체 · —');
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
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

  void event(Map<String, dynamic> payload) => stdout.add(
    jsonEncode({
      'protocol': 1,
      'type': 'event',
      'method': 'scanner.session.event',
      'payload': payload,
    }),
  );
}
