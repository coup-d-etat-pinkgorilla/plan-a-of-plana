// X5U golden: 스캔 문제 신고 창(시안 Scan-Report-Dialog, contracts/scan-report-v1).
//
// 앱 셸 없이 기준 viewport에 신고 창만 띄운다(스크림 `scan`). 값은 시안 예시: 요약 폴백으로 읽음 4칸 · 확정하지 못함 2칸 ·
// 못 읽은 칸 1칸, `이번 스캔 · 학생 전체 · 오늘 21:40`, 한계 null · pending(`허용 한계 · 실측 전이라 아직 정하지 않았습니다`).
// 후보 3명(합성): 노아 · 오토기(문제 칸 있음 — 미리 고름) · 리오(무장)(문제 없음 — 고르지 않음) → `신고에 넣을 후보 · 2 / 3`.
// `못 읽은 칸 그림 조각 포함` 켜짐(기본), 한 줄 메모 비어 있음(예시 글자) · `남은 글자 240`, 들어가는 것 / 안 들어가는 것 한 줄씩,
// 아래 `취소` · `ZIP 저장`.
// - `scan-report-panel`
// 공용 도구는 golden_harness.dart의 공개 함수만 쓴다(harness는 고치지 않는다).
//
// PNG 생성(사용자 PC, Windows):  .\frontend\tool\fe_gate.ps1 -UpdateGoldens
// 비교:                          .\frontend\tool\fe_gate.ps1
@Tags(['golden'])
library;

import 'dart:typed_data';

import 'package:ba_planner_v7/services/scan_report_file.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_controller.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_modal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'golden_harness.dart';

const _session = ScannerSession(
  id: 'golden-report-session',
  generation: 1,
  kind: ScannerKind.student,
  studentScanMode: StudentScanMode.full,
);

const _names = {'noa': '노아', 'otogi': '오토기', 'rio_armed': '리오(무장)'};

ScannerCandidate _candidate(String studentId, {required bool problem}) =>
    ScannerCandidate(
      id: 'golden-$studentId',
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

/// 시안 예시 요약 · 후보를 답하는 Mock.
class _ReportGoldenService extends GoldenMockAppService {
  @override
  Future<ScannerReportSummary> scannerReportSummary(
    ScannerSession session,
  ) async => ScannerReportSummary.fromWire({
    'fallback_cells': 4,
    'unconfirmed_cells': 2,
    'failed_slots': 1,
    'candidate_count': 3,
    'review_required_count': 2,
    'evidence_status_counts': {'ok': 1, 'uncertain': 2},
    'unlock_recaptures': 0,
    'limits': {
      'fallback_cells': null,
      'unconfirmed_cells': null,
      'failed_slots': null,
    },
    'limit_exceeded': null,
    'limit_calibration': 'pending',
  });

  @override
  Future<ScannerSessionSnapshot> scannerSnapshot(
    ScannerSession session,
  ) async => ScannerSessionSnapshot(
    sessionId: session.id,
    generation: session.generation,
    kind: session.kind,
    lastSequence: 1,
    terminal: 'completed',
    events: const [],
    candidates: [
      _candidate('noa', problem: true),
      _candidate('otogi', problem: true),
      _candidate('rio_armed', problem: false),
    ],
  );
}

class _NoFiles implements ScanReportFileService {
  @override
  Future<String?> save({
    required String suggestedName,
    required Uint8List bytes,
  }) async => null;
}

void main() {
  setUpAll(loadGoldenFonts);

  testWidgets('scan-report-panel', (tester) async {
    setGoldenViewport(tester);
    final service = _ReportGoldenService();
    addTearDown(service.dispose);
    final launcher = ScanReportLauncher();
    addTearDown(launcher.dispose);
    await tester.pumpWidget(
      goldenMaterialHost(ScanReportModal(launcher: launcher)),
    );
    launcher.open(
      ScanReportController(
        service: service,
        scanner: service,
        session: _session,
        files: _NoFiles(),
      ),
      scopeLabel: '학생 전체',
      timeLabel: '오늘 21:40',
      labelFor: (candidate) =>
          _names[candidate.payload['student_id']] ?? candidate.id,
    );
    await tester.pumpAndSettle();
    expect(find.text('신고에 넣을 후보 · 2 / 3'), findsOneWidget);
    expect(find.text('남은 글자 240'), findsOneWidget);
    await expectGoldenScene(tester, 'scan-report-panel');
  }, variant: goldenPlatform);
}
