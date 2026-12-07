// DG1: 실제 Python 백엔드(main `backend/core`)의 R3/R4 typed 인식 진단을 Dart 클라이언트로 — XB
// `test_no_candidate_failure_exports_attempt_not_previous_student`와 같은 합성 matcher(앞 두 학생 완료 → 세 번째 시도
// 신원 단계에서 후보 없이 실패, 등록 ROI만 합성 화면에서 자름, 게임 · native 호출 0). summary(include_diagnostics) ·
// export(동의 on/off)를 strict decoder로 받고, 신고 ZIP을 풀어 진단 필드 · ROI PNG · 한도 · 원문 0을 본다. PX2 격리 환경.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_modal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

const _backendScript = r'''
import os
import sys
sys.path.insert(0, os.getcwd())
sys.stdin.reconfigure(encoding="utf-8")
sys.stdout.reconfigure(encoding="utf-8")
from pathlib import Path
from PIL import Image
from core.application_protocol_v1 import ApplicationProtocolV1
from core.recognition_diagnostics import REGISTERED_REGIONS
from core.scanner_session import ScannerSessionService
from core.stdio_server import serve

root = Path(sys.argv[1])


def match(target, cancel, progress):
    trace = target.recognition_trace
    trace.begin(); trace.current["student_id"] = "hina_dress"; trace.completed += 1
    trace.begin(); trace.current["student_id"] = "himari"; trace.completed += 1
    trace.begin(); trace.stage("identity")
    with Image.new("RGB", (1280, 720), "pink") as image:
        trace.capture(image, REGISTERED_REGIONS)
    error = ValueError("PRIVATE_UID PRIVATE_PATH PRIVATE_NAME")
    trace.fail(error)
    raise error


scanner = ScannerSessionService(
    target_provider=lambda: [{"target_id": "synthetic", "title": "PRIVATE_TITLE", "status": "ready"}],
    student_matcher=match,
    inventory_matcher=match,
    repository=None,
    asset_status=lambda: {"ready": True, "manifest_version": 1, "missing": [], "corrupt": []},
)
serve(protocol=ApplicationProtocolV1(storage_root=root, scanner_service=scanner))
''';

/// 완료 대기: [found]가 값을 낼 때까지(최대 10초) 이벤트 고리를 넘긴다.
Future<T> _until<T>(T? Function() found, String what) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    final value = found();
    if (value != null) return value;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('no $what from the real backend');
}

/// 신고 ZIP의 파일들(local header만 — 백엔드는 sizes를 local header에 쓴다). deflate는 raw inflate로 푼다.
Map<String, Uint8List> _unzip(Uint8List zip) {
  final data = ByteData.sublistView(zip);
  final files = <String, Uint8List>{};
  var offset = 0;
  while (offset + 30 <= zip.length &&
      data.getUint32(offset, Endian.little) == 0x04034b50) {
    final flags = data.getUint16(offset + 6, Endian.little);
    final method = data.getUint16(offset + 8, Endian.little);
    final compressed = data.getUint32(offset + 18, Endian.little);
    final nameLength = data.getUint16(offset + 26, Endian.little);
    final extraLength = data.getUint16(offset + 28, Endian.little);
    expect(flags & 0x08, 0, reason: 'no data descriptor');
    final name = utf8.decode(
      zip.sublist(offset + 30, offset + 30 + nameLength),
    );
    final start = offset + 30 + nameLength + extraLength;
    final raw = zip.sublist(start, start + compressed);
    files[name] = switch (method) {
      0 => raw,
      8 => Uint8List.fromList(ZLibCodec(raw: true).decode(raw)),
      _ => fail('unknown ZIP method $method'),
    };
    offset = start + compressed;
  }
  return files;
}

class _Backend {
  _Backend._(this.service, this.events);

  final ProcessAppService service;
  final List<ScannerEvent> events;

  static Future<_Backend> start() async {
    final storageRoot = await Directory.systemTemp.createTemp(
      'ba_planner_v7_dg1_recognition_',
    );
    addTearDown(() => storageRoot.delete(recursive: true));
    final script = File(
      '${storageRoot.path}${Platform.pathSeparator}dg1_recognition_backend.py',
    )..writeAsStringSync(_backendScript);
    final dataRoot = Directory(
      '${storageRoot.path}${Platform.pathSeparator}data',
    )..createSync();
    final backendDirectory = Directory('../backend');
    final virtualEnvironmentPython = File(
      '${backendDirectory.path}${Platform.pathSeparator}.venv'
      '${Platform.pathSeparator}${Platform.isWindows ? 'Scripts' : 'bin'}'
      '${Platform.pathSeparator}${Platform.isWindows ? 'python.exe' : 'python'}',
    );
    final executable = virtualEnvironmentPython.existsSync()
        ? virtualEnvironmentPython.absolute.path
        : Platform.isWindows
        ? 'py'
        : 'python3';
    final usesPyLauncher =
        executable.split(RegExp(r'[/\\]')).last.toLowerCase() == 'py';
    final config = BackendProcessConfig(
      executable: executable,
      arguments: [
        if (Platform.isWindows && usesPyLauncher) '-3.11',
        '-u',
        script.absolute.path,
        dataRoot.absolute.path,
      ],
      workingDirectory: backendDirectory.absolute.path,
      environment: isolatedBackendEnvironment(
        label: 'dg1',
        storageRoot: dataRoot,
        extra: {'BA_PLANNER_ASSET_DIR': backendDirectory.absolute.path},
      ),
    );
    final service = ProcessAppService(
      PlanningProtocolClient(
        () => startBackendProcess(config),
        defaultTimeout: const Duration(seconds: 10),
      ),
    );
    final events = <ScannerEvent>[];
    final subscription = service.scannerEvents.listen(events.add);
    addTearDown(subscription.cancel);
    await service.reconnect();
    return _Backend._(service, events);
  }
}

ScannerReportRequest _request(ScannerSession session, bool includeImages) =>
    ScannerReportRequest(
      session: session,
      candidateIds: const [],
      includeImages: includeImages,
      note: '',
      context: scanReportContextFor(),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a no-candidate failure after two students reports the attempt, '
      'the exact generation and consented ROI PNGs', () async {
    final backend = await _Backend.start();
    try {
      final session = await backend.service.startScannerSession(
        ScannerKind.student,
        'synthetic',
      );
      final terminal = await _until(
        () => backend.events
            .where(
              (event) =>
                  event.sessionId == session.id &&
                  event.eventKind == ScannerEventKind.terminal,
            )
            .firstOrNull,
        'terminal',
      );
      expect(terminal.payload['outcome'], 'failed');

      // summary: 동의를 모르므로 보관한 칸은 consent_off, 이미지 0.
      final summary = await backend.service.scannerReportSummary(session);
      final diagnostics = summary.diagnostics!;
      final observations = diagnostics.recognitionObservations!;
      final failure = diagnostics.recognitionFailure!;
      expect(observations.generation, session.generation);
      expect(failure.generation, session.generation);
      expect(observations.attempts.map((attempt) => attempt.visitIndex), [
        1,
        2,
        3,
      ]);
      expect(observations.attempts.map((attempt) => attempt.studentId), [
        'hina_dress',
        'himari',
        null,
      ]);
      expect(failure.visitIndex, 3);
      expect(failure.completedVisits, 2);
      expect(failure.studentId, isNull);
      expect(failure.stage, ScannerRecognitionStage.identity);
      expect(failure.errorKind, ScannerRecognitionErrorKind.value);
      expect(failure.errorCode, ScannerRecognitionErrorCode.matcherFailed);
      expect(observations.includedImages, 0);
      final kept =
          observations.omittedReasons[ScannerRecognitionRoiReason.consentOff] ??
          0;
      expect(kept, greaterThan(0));

      // export(동의 on): 후보가 없어도 마지막 시도의 등록 ROI가 PNG로 들어간다 — 다시 읽기 그림은 아니다.
      final withImages = await backend.service.exportScannerReport(
        _request(session, true),
      );
      expect(withImages.recognitionReplay, isFalse);
      expect(withImages.imagesIncluded, withImages.diagnosticImagesIncluded);
      expect(withImages.imagesIncluded, kept);
      expect(withImages.imagesIncluded, lessThanOrEqualTo(128));
      final exported = withImages.summary.diagnostics!;
      expect(exported.recognitionFailure!.visitIndex, 3);
      expect(exported.recognitionObservations!.attempts.last.studentId, isNull);
      expect(
        exported.recognitionObservations!.attempts.last.rois
            .where((roi) => roi.cropAvailable)
            .every(
              (roi) =>
                  roi.bytes! <= scannerRecognitionRoiMaxBytes &&
                  roi.size!.$1 <= scannerRecognitionRoiMaxSide &&
                  roi.size!.$2 <= scannerRecognitionRoiMaxSide,
            ),
        isTrue,
      );
      expect(withImages.bytes, lessThanOrEqualTo(scannerReportMaxBytes));
      final files = _unzip(withImages.zip);
      final pngs = files.keys.where((name) => name.startsWith('roi/'));
      expect(pngs, hasLength(withImages.imagesIncluded));
      for (final name in pngs) {
        final png = files[name]!;
        expect(png.sublist(0, 4), [0x89, 0x50, 0x4e, 0x47]);
        expect(png.length, lessThanOrEqualTo(scannerRecognitionRoiMaxBytes));
      }
      final diagnostic =
          jsonDecode(utf8.decode(files['diagnostic.json']!)) as Map;
      final zipDiagnostics = diagnostic['scanner_diagnostics'] as Map;
      expect(
        ScannerDiagnostics.fromWire(
          zipDiagnostics,
        ).recognitionObservations!.includedImages,
        withImages.imagesIncluded,
      );
      expect(zipDiagnostics['recognition_failure']['student_id'], isNull);
      for (final raw in files.values) {
        expect(
          utf8.decode(raw, allowMalformed: true),
          isNot(contains('PRIVATE')),
        );
      }

      // export(동의 off): PNG 0, 보관한 칸은 consent_off.
      final withoutImages = await backend.service.exportScannerReport(
        _request(session, false),
      );
      expect(withoutImages.imagesIncluded, 0);
      expect(
        withoutImages
            .summary
            .diagnostics!
            .recognitionObservations!
            .omittedReasons[ScannerRecognitionRoiReason.consentOff],
        kept,
      );
      expect(
        _unzip(withoutImages.zip).keys.where((name) => name.startsWith('roi/')),
        isEmpty,
      );
    } finally {
      await backend.service.dispose();
    }
  });
}
