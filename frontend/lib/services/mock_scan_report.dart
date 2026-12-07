// X5U Mock 스캔 신고(개발 · 시험용). 요약은 백엔드 `core/scan_report.py` `summarize`의 셈 규칙을 그대로 옮기고(후보 · 필드
// 단위로 서로 다른 칸, shadow · deferred · skipped · 능력치 검증 · 잠금 해제 재캡처 제외), export는 작은 합성 ZIP(무압축)을
// 만든다. 실제 진단 ZIP의 내용 · 재생 의미를 흉내 내지 않는다 — 계약 모양(키 · 크기 · SHA-256)만 맞춘다.
// DIC1: inventory 후보에서 성공한 필수 상세 ID 행(template · ok · observed_slot 유일 · token item_id · 7 profile)은 fallback에서 빼고, pitch · item-bank 수량 행은 센다.
// RPC1: 그 칸 규칙은 신고 창 판정과 함께 쓰는 `scan_report_cell_rules.dart` 한 벌이다.
import 'dart:convert';
import 'dart:typed_data';

import 'scan_report_cell_rules.dart';
import 'scanner_service.dart';
import 'sha256.dart';

/// 백엔드 `NON_REVIEW_EVIDENCE_STATUSES`.
const _settled = {
  'ok',
  'inferred',
  'skipped',
  'verified',
  'deferred',
  'shadow',
};

final _token = RegExp(r'^[A-Za-z0-9_.:\[\]-]{1,128}$');
final _slot = RegExp(r'^(?:slots|entries)\[(\d+)\](.*)$');

/// [candidates](한 세션)의 `scanner.report.summary` 응답. 한계는 모두 null · `pending`이다(실측 전). X2V: [diagnostics]가
/// 있을 때만 선택 키 `diagnostics`를 싣는다(없으면 예전 10키).
Map<String, dynamic> mockScanReportSummaryWire(
  List<ScannerCandidate> candidates, {
  Map<String, dynamic>? diagnostics,
}) {
  final fallback = <String>{};
  final unconfirmed = <String>{};
  final failed = <String>{};
  final statuses = <String, int>{};
  var unlock = 0;
  for (final (position, candidate) in candidates.indexed) {
    final inventory = candidate.kind == ScannerKind.inventory;
    final entries = inventory
        ? scanReportUniqueSlotEntries(candidate)
        : const <int, Map<dynamic, dynamic>?>{};
    for (final row in candidate.evidence) {
      if (![row.field, row.source, row.status].every(_token.hasMatch)) continue;
      statuses[row.status] = (statuses[row.status] ?? 0) + 1;
      if (row.source == 'bounded_weapon_unlock') {
        unlock += 1;
        continue;
      }
      if (const {'shadow', 'deferred', 'skipped'}.contains(row.status) ||
          row.field == 'student_stat_validation') {
        continue;
      }
      var canonical = row.field.endsWith('_fallback')
          ? row.field.substring(0, row.field.length - '_fallback'.length)
          : row.field;
      final slot = _slot.firstMatch(canonical);
      if (slot != null) canonical = 'slots[${slot[1]}]${slot[2]}';
      final key = '$position|$canonical';
      // 이 성공한 필수 ID 행만 빼고(칸 중복 제거 전), 같은 칸의 다른 fallback 행은 그대로 센다.
      if (scanReportFallbackCell(
        row,
        inventory: inventory,
        slotEntries: entries,
      )) {
        fallback.add(key);
      }
      if (!_settled.contains(row.status)) {
        unconfirmed.add(key);
        if (slot != null && (slot[2] == '' || slot[2] == '.item_id')) {
          failed.add('$position|${slot[1]}');
        }
      }
    }
  }
  return {
    'fallback_cells': fallback.length,
    'unconfirmed_cells': unconfirmed.length,
    'failed_slots': failed.length,
    'candidate_count': candidates.length,
    'review_required_count': candidates
        .where((candidate) => candidate.reviewRequired)
        .length,
    'evidence_status_counts': Map.fromEntries(
      statuses.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    ),
    'unlock_recaptures': unlock,
    'limits': const {
      'fallback_cells': null,
      'unconfirmed_cells': null,
      'failed_slots': null,
    },
    'limit_exceeded': null,
    'limit_calibration': 'pending',
    'diagnostics': ?diagnostics,
  };
}

/// Mock `scanner.report.export` 응답: 고른 [selected] 후보의 상태 요약만 담은 합성 ZIP(계정 · 창 제목 · 경로 · 자유 메모
/// 없음 — 사용자의 한 줄 [note]만). [images]는 넣을 그림 조각 PNG(이미 남아 있는 것만, 다시 캡처하지 않는다).
Map<String, dynamic> mockScanReportExportWire({
  required ScannerSession session,
  required List<ScannerCandidate> selected,
  required String note,
  required Map<String, dynamic> context,
  List<Uint8List> images = const [],
  Map<String, dynamic>? diagnostics,
}) {
  final summary = mockScanReportSummaryWire(selected, diagnostics: diagnostics);
  final diagnostic = {
    'format': 'ba_planner_scan_report',
    'version': 1,
    'mock': true,
    'scan_kind': session.kind.wireName,
    'context': context,
    'note': note,
    'summary': summary,
    'candidates': [
      for (final (index, candidate) in selected.indexed)
        {
          'ordinal': index + 1,
          'review_required': candidate.reviewRequired,
          'evidence': [
            for (final row in candidate.evidence)
              {'field': row.field, 'status': row.status, 'source': row.source},
          ],
        },
    ],
  };
  final files = <String, List<int>>{
    'diagnostic.json': utf8.encode(jsonEncode(diagnostic)),
    for (final (index, image) in images.indexed)
      'roi/${(index + 1).toString().padLeft(4, '0')}.png': image,
  };
  files['manifest.json'] = utf8.encode(
    jsonEncode({
      'format': 'ba_planner_scan_report',
      'version': 1,
      'members': {
        for (final entry in files.entries) entry.key: sha256Hex(entry.value),
      },
    }),
  );
  final zip = mockStoredZip(files);
  return {
    'filename': scannerReportFilename,
    'zip_base64': base64.encode(zip),
    'bytes': zip.length,
    'sha256': sha256Hex(zip),
    'summary': summary,
    'recognition_replay': images.isNotEmpty,
    'images_included': images.length,
  };
}

/// 무압축(stored) ZIP. 날짜는 1980-01-01 고정이라 같은 입력이면 같은 bytes다.
Uint8List mockStoredZip(Map<String, List<int>> files) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  void u16(BytesBuilder to, int value) => to.add([value & 0xff, value >> 8]);
  void u32(BytesBuilder to, int value) => to.add([
    value & 0xff,
    (value >> 8) & 0xff,
    (value >> 16) & 0xff,
    (value >> 24) & 0xff,
  ]);
  for (final entry in files.entries) {
    final name = utf8.encode(entry.key);
    final data = entry.value;
    final crc = _crc32(data);
    final offset = out.length;
    u32(out, 0x04034b50);
    for (final value in [20, 0x0800, 0, 0, 0x0021]) {
      u16(out, value);
    }
    u32(out, crc);
    u32(out, data.length);
    u32(out, data.length);
    u16(out, name.length);
    u16(out, 0);
    out
      ..add(name)
      ..add(data);
    u32(central, 0x02014b50);
    for (final value in [20, 20, 0x0800, 0, 0, 0x0021]) {
      u16(central, value);
    }
    u32(central, crc);
    u32(central, data.length);
    u32(central, data.length);
    u16(central, name.length);
    for (var i = 0; i < 4; i += 1) {
      u16(central, 0);
    }
    u32(central, 0);
    u32(central, offset);
    central.add(name);
  }
  final centralOffset = out.length;
  final centralBytes = central.takeBytes();
  out.add(centralBytes);
  u32(out, 0x06054b50);
  u16(out, 0);
  u16(out, 0);
  u16(out, files.length);
  u16(out, files.length);
  u32(out, centralBytes.length);
  u32(out, centralOffset);
  u16(out, 0);
  return out.takeBytes();
}

int _crc32(List<int> data) {
  var crc = 0xffffffff;
  for (final byte in data) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit += 1) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  return crc ^ 0xffffffff;
}
