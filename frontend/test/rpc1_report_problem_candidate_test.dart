// RPC1: 신고 창 문제 후보 판정(`scanReportProblemCandidate`)이 Mock 요약과 같은 공용 칸 규칙(`scan_report_cell_rules.dart`)을
// 쓰는지 공유 fixture(`contracts/fixtures/scan_report_detail_count_dic1_v1.json`, 합성)로 본다. 후보 하나짜리 case마다 기대값은
// "reviewRequired이거나 기대 세 숫자 합 > 0"이다. 이 규칙과 다른 case는 기대값을 고치지 않고 [_ruleExceptions]에 까닭과 함께
// 따로 단언한다. 끝으로 깨끗한 오파츠 후보 · pitch 후보가 함께 있을 때 신고 창이 pitch 후보만 미리 고르는지 본다.
import 'dart:convert';
import 'dart:io';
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

const _fixturePath =
    '../contracts/fixtures/scan_report_detail_count_dic1_v1.json';
const _fixtureSha =
    'c52d1ca909d13bf612e1d6eef6c13e3eda3bf5010b2d2c93a2d6e1d94465e812';
const _metrics = ['fallback_cells', 'unconfirmed_cells', 'failed_slots'];

/// 규칙과 다른 case → 신고 창 판정. RPC1은 폴백 근거 식만 공용 규칙으로 바꾸고 다른 차이는 맞추지 않는다.
/// - `ignore_stat_and_unlock`: 요약은 `bounded_weapon_unlock` 근거를 재캡처로만 세고 칸으로 세지 않지만, 신고 창은 이 근거를
///   따로 빼지 않아 `weapon_level_fallback` 필드가 폴백 근거로 남는다(그대로 둔 차이).
const _ruleExceptions = {'ignore_stat_and_unlock': true};

/// 프롬프트가 정한 최소 기대값(fixture가 바뀌어 규칙 식이 이 값을 잃으면 여기서 걸린다).
const _required = {
  'required_id_equipment': false,
  'required_id_activity_reports': false,
  'required_id_tech_notes': false,
  'required_id_tactical_bd': false,
  'required_id_ooparts': false,
  'required_id_presents': false,
  'required_id_student_elephs': false,
  'inventory_detail_pitch': true,
  'inventory_detail_item_bank': true,
  'profile_unknown': true,
  'duplicate_binding': true,
  'same_cell_real_fallback': true,
};

ScannerCandidate _fromWire(Object? wire) =>
    ScannerCandidate.fromWire(Map<String, dynamic>.from(wire as Map));

const _session = ScannerSession(
  id: 'rpc1-session',
  generation: 1,
  kind: ScannerKind.inventory,
);

/// 합성 inventory 후보: 칸 7의 필수 상세 ID는 성공, 수량은 [quantitySource]로 읽었다.
ScannerCandidate _inventoryCandidate(
  String id, {
  required String profile,
  required String quantitySource,
}) => _fromWire({
  'candidate_id': id,
  'session_id': _session.id,
  'generation': _session.generation,
  'revision': 1,
  'scan_kind': 'inventory',
  'payload': {
    'version': 1,
    'catalog_revision': 'synthetic',
    'entries': [
      {
        'key': 'synthetic_item',
        'item_id': 'synthetic_item',
        'quantity': '42',
        'observed_slot': 7,
        'inventory_scan_profile': profile,
      },
    ],
  },
  'evidence': [
    {
      'field': 'entries[7].item_id',
      'source': 'inventory_detail_template',
      'status': 'ok',
      'confidence': 1.0,
      'note': '',
    },
    {
      'field': 'entries[7].quantity',
      'source': quantitySource,
      'status': 'ok',
      'confidence': 1.0,
      'note': '',
    },
  ],
  'review_required': false,
  'approved': false,
  'audit': [],
});

final _clean = _inventoryCandidate(
  'rpc1-clean-ooparts',
  profile: 'ooparts',
  quantitySource: 'inventory_detail_count',
);
final _pitch = _inventoryCandidate(
  'rpc1-pitch',
  profile: 'activity_reports',
  quantitySource: 'inventory_detail_pitch',
);

/// summary · snapshot을 정해 답하는 Mock(깨끗한 후보가 먼저 온다).
class _Service extends MockAppService {
  @override
  Future<ScannerReportSummary> scannerReportSummary(
    ScannerSession session,
  ) async => ScannerReportSummary.fromWire(
    mockScanReportSummaryWire([_clean, _pitch]),
  );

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
    candidates: [_clean, _pitch],
  );
}

/// 저장 대화상자 대역(쓰지 않는다).
class _Files implements ScanReportFileService {
  @override
  Future<String?> save({
    required String suggestedName,
    required Uint8List bytes,
  }) async => null;
}

Finder _problemMark(String candidateId) => find.descendant(
  of: find.byKey(ValueKey('scan-report-candidate-$candidateId')),
  matching: find.text('문제 칸 있음'),
);

void main() {
  final raw = File(_fixturePath).readAsBytesSync();
  final fixture = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
  final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();
  final single = [
    for (final item in cases)
      if (((item['snapshot'] as Map)['candidates'] as List).length == 1) item,
  ];

  test('fixture bytes are the agreed DIC1 fixture', () {
    expect(sha256Hex(raw), _fixtureSha);
    expect(cases, hasLength(63));
    expect(single, hasLength(61));
  });

  test('named minimum cases and exceptions are single-candidate cases', () {
    final ids = {for (final item in single) item['id'] as String};
    expect(ids, containsAll(_required.keys));
    expect(ids, containsAll(_ruleExceptions.keys));
  });

  group('fixture case', () {
    for (final item in single) {
      final id = item['id'] as String;
      test(id, () {
        final snapshot = item['snapshot'] as Map<String, dynamic>;
        final candidate = _fromWire((snapshot['candidates'] as List).single);
        expect(candidate.kind.wireName, snapshot['scan_kind'], reason: id);
        final expected = item['expected'] as Map<String, dynamic>;
        final total = _metrics.fold<int>(
          0,
          (sum, key) => sum + (expected[key] as int),
        );
        final rule = candidate.reviewRequired || total > 0;
        final actual = scanReportProblemCandidate(candidate);
        final exception = _ruleExceptions[id];
        if (exception == null) {
          expect(actual, rule, reason: id);
        } else {
          expect(rule, isNot(exception), reason: '$id is still an exception');
          expect(actual, exception, reason: id);
        }
        final named = _required[id];
        if (named != null) expect(actual, named, reason: id);
      });
    }
  });

  testWidgets('a clean ooparts candidate is not preselected; the pitch '
      'candidate is', (tester) async {
    expect(scanReportProblemCandidate(_clean), isFalse);
    expect(scanReportProblemCandidate(_pitch), isTrue);
    final service = _Service();
    addTearDown(service.dispose);
    await tester.binding.setSurfaceSize(const Size(2560, 1392));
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
      files: _Files(),
    );
    launcher.open(controller, scopeLabel: '오파츠');
    await tester.pumpAndSettle();
    expect(controller.phase, ScanReportPhase.ready);
    expect(controller.selected, {_pitch.id});
    expect(controller.candidates.map((candidate) => candidate.id), [
      _pitch.id,
      _clean.id,
    ]);
    expect(_problemMark(_pitch.id), findsOneWidget);
    expect(_problemMark(_clean.id), findsNothing);
    expect(
      find.byKey(ValueKey('scan-report-candidate-${_clean.id}')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
