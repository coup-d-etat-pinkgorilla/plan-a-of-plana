// DIC1F: 공유 fixture(`contracts/fixtures/scan_report_detail_count_dic1_v1.json`, 합성 63 case)를 `ScannerCandidate.fromWire`로
// 읽어 Mock `mockScanReportSummaryWire`의 세 숫자가 백엔드 `summarize`의 기대값과 case마다 같은지 본다. case를 건너뛰거나
// 기대값을 고치지 않는다. Python은 snapshot `scan_kind`로, Mock은 후보 kind로 inventory를 가르므로 둘이 같은지 먼저 단언한다.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/mock_scan_report.dart';
import 'package:ba_planner_v7/services/scan_report_cell_rules.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/sha256.dart';
import 'package:flutter_test/flutter_test.dart';

const _fixturePath =
    '../contracts/fixtures/scan_report_detail_count_dic1_v1.json';
const _fixtureSha =
    'c52d1ca909d13bf612e1d6eef6c13e3eda3bf5010b2d2c93a2d6e1d94465e812';
const _metrics = ['fallback_cells', 'unconfirmed_cells', 'failed_slots'];

void main() {
  final raw = File(_fixturePath).readAsBytesSync();
  final fixture = jsonDecode(utf8.decode(raw)) as Map<String, dynamic>;
  final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();

  test('fixture bytes are the agreed DIC1 fixture', () {
    expect(sha256Hex(raw), _fixtureSha);
    expect(fixture['version'], 1);
    expect(cases, hasLength(63));
    expect(cases.map((item) => item['id']).toSet(), hasLength(63));
  });

  test('Mock required detail profiles equal the fixture profiles', () {
    expect(
      scanReportRequiredDetailProfiles,
      (fixture['required_detail_profiles'] as List).cast<String>().toSet(),
    );
  });

  test('every candidate kind equals its snapshot scan_kind', () {
    for (final item in cases) {
      final snapshot = item['snapshot'] as Map<String, dynamic>;
      for (final candidate in snapshot['candidates'] as List) {
        expect(
          (candidate as Map)['scan_kind'],
          snapshot['scan_kind'],
          reason: item['id'] as String,
        );
      }
    }
  });

  group('fixture case', () {
    for (final item in cases) {
      final id = item['id'] as String;
      test(id, () {
        final snapshot = item['snapshot'] as Map<String, dynamic>;
        final candidates = [
          for (final wire in snapshot['candidates'] as List)
            ScannerCandidate.fromWire(Map<String, dynamic>.from(wire as Map)),
        ];
        for (final candidate in candidates) {
          expect(candidate.kind.wireName, snapshot['scan_kind'], reason: id);
        }
        final summary = mockScanReportSummaryWire(candidates);
        final expected = item['expected'] as Map<String, dynamic>;
        expect(expected.keys.toSet(), _metrics.toSet(), reason: id);
        expect(
          {for (final key in _metrics) key: summary[key]},
          {for (final key in _metrics) key: expected[key]},
          reason: id,
        );
      });
    }
  });
}
