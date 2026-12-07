// DG1: 신고 창의 인식 진단 이미지 안내(contracts/recognition-diagnostics-v1 "Images"). 그림 조각 포함 동의 설명(일러스트 ·
// 전용무기 상태 · 성급 · 레벨 · 인연 하트 · 숫자 칸), 저장 전 예상 포함 수(고른 학생 + 마지막 시도, 동의 on/off — 사용자
// 결정 2) · 빠진 까닭 · 최근 32번 시도 보관, 저장 뒤 export 응답의 실제 수, 동의 false면 PNG 0, 받은 ZIP bytes를 그대로
// 저장, 옛 응답(진단 없음)은 줄 없음, 1280×720 · 1920×1080 넘침 0. 가짜 시간 · 완료 대기만 쓴다.
import 'dart:convert';
import 'dart:typed_data';

import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_scan_report.dart';
import 'package:ba_planner_v7/services/scan_report_file.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/sha256.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_controller.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_modal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _session = ScannerSession(
  id: 'dg1-session',
  generation: 4,
  kind: ScannerKind.student,
  studentScanMode: StudentScanMode.full,
);

const _roiNames = [
  'identity_illustration',
  'weapon_state',
  'weapon_star',
  'weapon_level',
  'bond_heart',
  'bond_1_1',
  'bond_2_1',
  'bond_2_2',
  'bond_3_1',
  'bond_3_2',
  'bond_3_3',
];

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScL1WQAAAABJRU5ErkJggg==',
);

/// ROI 한 칸: [state]가 `available`이면 이미지 있음, 아니면 그 까닭.
Map<String, Object?> _roi(String name, String state) => state == 'available'
    ? {
        'name': name,
        'spec_version': 1,
        'crop_available': true,
        'unavailable_reason': null,
        'source_size': [1280, 720],
        'size': [1, 1],
        'bytes': _png.length,
        'sha256': sha256Hex(_png),
      }
    : {
        'name': name,
        'spec_version': 1,
        'crop_available': false,
        'unavailable_reason': state,
        'source_size': state == 'not_captured' ? null : [1280, 720],
        'size': null,
        'bytes': null,
        'sha256': null,
      };

/// 시도 하나: 앞 [kept]칸은 [keptState], 나머지는 [restState].
Map<String, Object?> _attempt(
  int visit,
  String? student, {
  int kept = 0,
  String keptState = 'consent_off',
  String restState = 'not_captured',
  Map<String, String> overrides = const {},
}) => {
  'version': 1,
  'generation': _session.generation,
  'visit_index': visit,
  'completed_visits': visit - 1,
  'stage': student == null ? 'identity' : 'basic',
  'attempt': 1,
  'student_id': student,
  'identity': null,
  'weapon': null,
  'bond': null,
  'rois': [
    for (final (i, name) in _roiNames.indexed)
      _roi(name, overrides[name] ?? (i < kept ? keptState : restState)),
  ],
};

/// 진단(version 1) — [attempts]와 지운 시도 [discarded].
Map<String, Object?> _diagnostics(
  List<Map<String, Object?>> attempts, {
  int discarded = 0,
  bool failure = false,
}) => {
  'version': 1,
  'readiness': null,
  'termination': null,
  'dpi': 96,
  'recognition_observations': {
    'version': 1,
    'generation': _session.generation,
    'discarded_count': discarded,
    'attempts': attempts,
  },
  if (failure)
    'recognition_failure': {
      'version': 1,
      'generation': _session.generation,
      'visit_index': attempts.last['visit_index'],
      'completed_visits': attempts.last['completed_visits'],
      'stage': 'identity',
      'attempt': 1,
      'student_id': null,
      'error_kind': 'value',
      'error_code': 'matcher_failed',
    },
};

/// summary 응답의 진단: 노아(고른 후보) 4칸 보관, 리오(안 고름) 2칸 보관, 마지막 실패 시도(후보 없음) 3칸 보관 +
/// 등록 영역 밖 1 · 한도 넘음 1. summary는 동의를 모르므로 보관한 칸이 모두 `consent_off`다.
final _summaryDiagnostics = _diagnostics(
  [
    _attempt(1, 'noa', kept: 4),
    _attempt(2, 'rio_armed', kept: 2),
    _attempt(
      3,
      null,
      kept: 3,
      overrides: {'bond_heart': 'unsafe_region', 'bond_1_1': 'limit_exceeded'},
    ),
  ],
  discarded: 5,
  failure: true,
);

ScannerCandidate _candidate(String studentId, {required bool problem}) =>
    ScannerCandidate(
      id: 'dg1-$studentId',
      sessionId: _session.id,
      generation: _session.generation,
      revision: 1,
      kind: ScannerKind.student,
      payload: {
        'version': 1,
        'student_id': studentId,
        'values': const {'level': 90},
      },
      evidence: [
        ScannerFieldEvidence(
          field: problem ? 'weapon_level_fallback' : 'level',
          status: problem ? 'uncertain' : 'ok',
          source: problem ? 'weapon_panel_fallback' : 'fixture',
        ),
      ],
      reviewRequired: problem,
      approved: false,
    );

/// summary · snapshot · export를 정해 답하는 Mock. export는 고른 학생 + 마지막 시도를 백엔드처럼 고르고, 동의가 켜졌으면
/// 보관한 칸에 이미지를 넣는다(마지막 시도의 첫 칸은 만료 — 실제 수가 예상치보다 작을 수 있다).
class _Service extends MockAppService {
  _Service({this.summaryDiagnostics});

  final Map<String, Object?>? summaryDiagnostics;
  final List<ScannerReportRequest> requests = [];

  @override
  Future<ScannerReportSummary> scannerReportSummary(
    ScannerSession session,
  ) async => ScannerReportSummary.fromWire(
    mockScanReportSummaryWire([
      _candidate('noa', problem: true),
      _candidate('rio_armed', problem: false),
    ], diagnostics: summaryDiagnostics?.cast<String, dynamic>()),
  );

  @override
  Future<ScannerSessionSnapshot> scannerSnapshot(
    ScannerSession session,
  ) async => ScannerSessionSnapshot(
    sessionId: session.id,
    generation: session.generation,
    kind: session.kind,
    lastSequence: 1,
    terminal: 'failed',
    events: const [],
    candidates: [
      _candidate('noa', problem: true),
      _candidate('rio_armed', problem: false),
    ],
  );

  @override
  Future<ScannerReportExport> exportScannerReport(
    ScannerReportRequest request,
  ) async {
    requests.add(request);
    final summaryDiagnostics = this.summaryDiagnostics;
    Map<String, Object?>? diagnostics;
    final images = <String, List<int>>{};
    if (summaryDiagnostics != null) {
      final source = jsonDecode(jsonEncode(summaryDiagnostics)) as Map;
      final observations = source['recognition_observations'] as Map;
      final attempts = (observations['attempts'] as List).cast<Map>();
      final students = {
        for (final id in request.candidateIds) id.substring('dg1-'.length),
      };
      final last = attempts.last['visit_index'];
      final kept = [
        for (final attempt in attempts)
          if (attempt['visit_index'] == last ||
              students.contains(attempt['student_id']))
            attempt,
      ];
      for (final attempt in kept) {
        for (final (i, roi) in (attempt['rois'] as List).cast<Map>().indexed) {
          if (roi['unavailable_reason'] != 'consent_off' ||
              !request.includeImages) {
            continue;
          }
          if (attempt['visit_index'] == last && i == 0) {
            roi
              ..['unavailable_reason'] = 'expired'
              ..['source_size'] = [1280, 720];
            continue;
          }
          roi.addAll(_roi(roi['name'] as String, 'available'));
          images['roi/${images.length.toString().padLeft(4, '0')}.png'] = _png;
        }
      }
      observations['attempts'] = kept;
      diagnostics = source.cast<String, Object?>();
    }
    final zip = mockStoredZip({
      'diagnostic.json': utf8.encode(
        jsonEncode({'scanner_diagnostics': diagnostics}),
      ),
      ...images,
    });
    final export = ScannerReportExport.fromWire({
      'filename': scannerReportFilename,
      'zip_base64': base64.encode(zip),
      'bytes': zip.length,
      'sha256': sha256Hex(zip),
      'summary': mockScanReportSummaryWire(
        const [],
        diagnostics: diagnostics?.cast<String, dynamic>(),
      ),
      'recognition_replay': false,
      'images_included': images.length,
    })..checkRequest(request);
    return export;
  }
}

/// 저장 대화상자 대역(메모리) — 받은 bytes를 그대로 둔다.
class _Files implements ScanReportFileService {
  final List<Uint8List> saved = [];

  @override
  Future<String?> save({
    required String suggestedName,
    required Uint8List bytes,
  }) async {
    saved.add(bytes);
    return 'C:/report/$suggestedName';
  }
}

Finder _key(String key) => find.byKey(ValueKey(key));

String? _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data;

Future<ScanReportController> _pump(
  WidgetTester tester,
  _Service service,
  _Files files, {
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
  final controller = ScanReportController(
    service: service,
    scanner: service,
    session: _session,
    files: files,
    context: scanReportContextFor(),
  );
  launcher.open(controller, scopeLabel: '학생 전체');
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  testWidgets('the consent detail names every diagnostic cell', (tester) async {
    final service = _Service(summaryDiagnostics: _summaryDiagnostics);
    addTearDown(service.dispose);
    await _pump(tester, service, _Files());
    final detail = _text(tester, 'scan-report-images-consent-detail')!;
    for (final cell in [
      '일러스트',
      '전용무기 상태',
      '성급',
      '레벨',
      '인연 하트',
      '숫자 칸',
      '하나도 넣지 않습니다',
    ]) {
      expect(detail, contains(cell));
    }
    expect(_key('scan-report-include-images'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('consent on: planned count is the selected student plus the '
      'last attempt', (tester) async {
    final service = _Service(summaryDiagnostics: _summaryDiagnostics);
    addTearDown(service.dispose);
    final controller = await _pump(tester, service, _Files());
    expect(controller.includeImages, isTrue);
    expect(controller.selected, {'dg1-noa'});
    final images = controller.diagnosticImages!;
    expect(images.planned, isTrue);
    expect(images.attempts, 2);
    expect(images.included, 4 + 3);
    expect(images.discarded, 5);
    expect(images.omitted, {
      ScannerRecognitionRoiReason.notCaptured: 7 + 6,
      ScannerRecognitionRoiReason.limitExceeded: 1,
      ScannerRecognitionRoiReason.unsafeRegion: 1,
    });
    expect(
      _text(tester, 'scan-report-diagnostic-images-count'),
      '진단 이미지 최대 7개 넣을 예정(고른 학생 · 마지막 시도 2번) · 최근 32번 시도만 보관하고 오래된 시도부터 지웁니다 · '
      '지운 시도 5번',
    );
    expect(
      _text(tester, 'scan-report-diagnostic-images-omitted'),
      '빠진 진단 이미지 · 캡처하지 않음 13개 · 크기 · 개수 한도 넘음 1개 · 등록 영역 밖 1개',
    );

    // 리오를 더 고르면 리오의 보관 칸도 넣을 예정이다.
    controller.setSelected('dg1-rio_armed', true);
    await tester.pumpAndSettle();
    expect(controller.diagnosticImages!.included, 9);
    expect(controller.diagnosticImages!.attempts, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets('consent off: planned 0 and every kept cell is consent_off', (
    tester,
  ) async {
    final service = _Service(summaryDiagnostics: _summaryDiagnostics);
    addTearDown(service.dispose);
    final controller = await _pump(tester, service, _Files());
    await tester.tap(_key('scan-report-include-images'));
    await tester.pumpAndSettle();
    expect(controller.includeImages, isFalse);
    final images = controller.diagnosticImages!;
    expect(images.included, 0);
    expect(images.omitted[ScannerRecognitionRoiReason.consentOff], 7);
    expect(
      _text(tester, 'scan-report-diagnostic-images-omitted'),
      startsWith('빠진 진단 이미지 · 캡처하지 않음 13개 · 포함 동의 꺼짐 7개'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved with consent: actual counts from the export and the ZIP '
      'bytes unchanged', (tester) async {
    final service = _Service(summaryDiagnostics: _summaryDiagnostics);
    addTearDown(service.dispose);
    final files = _Files();
    final controller = await _pump(tester, service, files);
    await tester.tap(_key('scan-report-save'));
    await tester.pumpAndSettle();
    expect(controller.phase, ScanReportPhase.saved);
    final export = controller.export!;
    expect(files.saved.single, export.zip);
    // 마지막 시도의 첫 칸이 만료돼 실제 6개(예상 최대 7개).
    expect(export.imagesIncluded, 6);
    expect(export.diagnosticImagesIncluded, 6);
    final images = controller.diagnosticImages!;
    expect(images.planned, isFalse);
    expect(images.included, 6);
    expect(images.omitted[ScannerRecognitionRoiReason.expired], 1);
    expect(
      _text(tester, 'scan-report-diagnostic-images-count'),
      startsWith('진단 이미지 6개 넣음(시도 2번)'),
    );
    expect(
      _text(tester, 'scan-report-diagnostic-images-omitted'),
      contains('이미 지움(새 스캔 · 삭제 · 적용) 1개'),
    );
    expect(
      _text(tester, 'scan-report-saved-diagnostic'),
      '진단 칸 그림만 담은 진단 전용 파일입니다 — 인식 다시 읽기 그림은 없습니다',
    );
    // 요청은 동의 그대로 · 진단 opt-in context · 인식 필드를 되돌려 보내지 않는다.
    final request = service.requests.single;
    expect(request.includeImages, isTrue);
    final context = request.toWire()['context'] as Map;
    expect(context['scanner_diagnostics'], {'readiness': null});
    expect(jsonEncode(context), isNot(contains('recognition')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved without consent: no PNG and consent_off reasons', (
    tester,
  ) async {
    final service = _Service(summaryDiagnostics: _summaryDiagnostics);
    addTearDown(service.dispose);
    final controller = await _pump(tester, service, _Files());
    controller.setIncludeImages(false);
    await tester.pumpAndSettle();
    await tester.tap(_key('scan-report-save'));
    await tester.pumpAndSettle();
    expect(controller.phase, ScanReportPhase.saved);
    expect(service.requests.single.includeImages, isFalse);
    expect(controller.export!.imagesIncluded, 0);
    final images = controller.diagnosticImages!;
    expect(images.included, 0);
    expect(images.omitted[ScannerRecognitionRoiReason.consentOff], 7);
    expect(
      _text(tester, 'scan-report-saved-diagnostic'),
      '그림 조각 없이 만든 진단 전용 파일입니다',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('an old summary without recognition shows no count lines', (
    tester,
  ) async {
    final service = _Service();
    addTearDown(service.dispose);
    final controller = await _pump(tester, service, _Files());
    expect(controller.diagnosticImages, isNull);
    expect(_key('scan-report-images-consent-detail'), findsOneWidget);
    expect(_key('scan-report-diagnostic-images-count'), findsNothing);
    expect(_key('scan-report-diagnostic-images-omitted'), findsNothing);
    await tester.tap(_key('scan-report-save'));
    await tester.pumpAndSettle();
    expect(controller.phase, ScanReportPhase.saved);
    expect(controller.diagnosticImages, isNull);
    expect(
      _text(tester, 'scan-report-saved-diagnostic'),
      '그림 조각 없이 만든 진단 전용 파일입니다',
    );
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
    testWidgets(
      'the report panel with diagnostics does not overflow at $size',
      (tester) async {
        final service = _Service(
          summaryDiagnostics: _diagnostics(
            [
              for (var visit = 1; visit <= 32; visit += 1)
                _attempt(
                  visit,
                  visit == 32 ? null : 'noa',
                  kept: 2,
                  overrides: {
                    'bond_heart': 'unsafe_region',
                    'bond_1_1': 'limit_exceeded',
                    'bond_2_1': 'not_supported',
                    'bond_2_2': 'expired',
                  },
                ),
            ],
            discarded: 1500,
            failure: true,
          ),
        );
        addTearDown(service.dispose);
        final controller = await _pump(tester, service, _Files(), size: size);
        controller.setIncludeImages(false);
        await tester.pumpAndSettle();
        for (final key in [
          'scan-report-images-consent-detail',
          'scan-report-diagnostic-images-count',
          'scan-report-diagnostic-images-omitted',
        ]) {
          expect(_key(key), findsOneWidget);
          final box = tester.getRect(_key(key));
          final panel = tester.getRect(_key('scan-report-panel'));
          expect(box.left >= panel.left && box.right <= panel.right, isTrue);
        }
        expect(tester.takeException(), isNull);
        await tester.tap(_key('scan-report-save'));
        await tester.pumpAndSettle();
        expect(controller.phase, ScanReportPhase.saved);
        expect(_key('scan-report-diagnostic-images-count'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
