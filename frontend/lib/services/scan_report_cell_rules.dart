// RPC1: 스캔 신고의 칸 규칙 한 벌. Mock 요약 셈(`mock_scan_report.dart`)과 신고 창 문제 후보 판정
// (`scan_report_controller.dart` `scanReportProblemCandidate`)이 같은 함수를 쓴다. 백엔드 `core/scan_report.py`의
// `FALLBACK_SOURCES` · `REQUIRED_DETAIL_PROFILES` · `_unique_slot_entries` · `_required_detail_identity` ·
// `_inventory_quantity_fallback`와 `summarize`의 fallback 기여 식(contracts/scan-report-v1 "DIC1 mandatory detail identity and
// quantity fallback")을 옮긴다. shadow · deferred · skipped · 능력치 검증 · 잠금 해제 재캡처 제외는 부르는 쪽이 먼저 한다.
import 'scanner_service.dart';

/// 백엔드 `FALLBACK_SOURCES`.
const _fallbackSources = {
  'weapon_panel_fallback',
  'inventory_detail_template',
  'inventory_detail_panel',
  'synth_detail_icon',
  'verified_grid_count_fallback',
};

/// 백엔드 `REQUIRED_DETAIL_PROFILES`(DIC1): 이 profile의 성공한 필수 상세 ID 판독은 fallback으로 세지 않는다.
const scanReportRequiredDetailProfiles = {
  'equipment',
  'activity_reports',
  'tech_notes',
  'tactical_bd',
  'ooparts',
  'presents',
  'student_elephs',
};

/// 백엔드 `INVENTORY_QUANTITY_FALLBACK_SOURCES`(DIC1).
const _inventoryQuantityFallbackSources = {
  'inventory_detail_pitch',
  'inventory_detail_item_bank',
};
final _token = RegExp(r'^[A-Za-z0-9_.:\[\]-]{1,128}$');
final _slot = RegExp(r'^(?:slots|entries)\[(\d+)\](.*)$');

bool _isToken(Object? value) => value is String && _token.hasMatch(value);

/// 백엔드 `_unique_slot_entries`: payload 배열 위치가 아니라 정수 `observed_slot`(0 이상)으로 묶고, 같은 칸이 둘 이상이면 null.
Map<int, Map<dynamic, dynamic>?> scanReportUniqueSlotEntries(
  ScannerCandidate candidate,
) {
  final slots = <int, Map<dynamic, dynamic>?>{};
  final entries = candidate.payload['entries'];
  if (entries is! List) return slots;
  for (final entry in entries) {
    if (entry is! Map) continue;
    final index = entry['observed_slot'];
    if (index is int && index >= 0) {
      slots[index] = slots.containsKey(index) ? null : entry;
    }
  }
  return slots;
}

/// 백엔드 `_explicit_fallback`: 필드 접미사 `_fallback`, 근거 이름에 `fallback`, 또는 [_fallbackSources].
bool scanReportExplicitFallback(ScannerFieldEvidence row) =>
    row.field.endsWith('_fallback') ||
    row.source.contains('fallback') ||
    _fallbackSources.contains(row.source);

/// 백엔드 `_required_detail_identity`: 이 한 행이 성공한 필수 상세 ID 판독인가.
bool scanReportRequiredDetailIdentity(
  ScannerFieldEvidence row,
  Map<int, Map<dynamic, dynamic>?> slotEntries,
) {
  if (row.source != 'inventory_detail_template' || row.status != 'ok') {
    return false;
  }
  final slot = _slot.firstMatch(row.field);
  if (slot == null || slot[2] != '.item_id') return false;
  final index = int.tryParse(slot[1]!);
  final entry = index == null ? null : slotEntries[index];
  return entry != null &&
      _isToken(entry['item_id']) &&
      scanReportRequiredDetailProfiles.contains(
        entry['inventory_scan_profile'],
      );
}

/// 백엔드 `_inventory_quantity_fallback`: 정확한 `entries[n].quantity` · `slots[n].quantity`의 pitch · item-bank 행.
bool scanReportInventoryQuantityFallback(ScannerFieldEvidence row) {
  final slot = _slot.firstMatch(row.field);
  return _inventoryQuantityFallbackSources.contains(row.source) &&
      slot != null &&
      slot[2] == '.quantity';
}

/// 이 한 evidence 행이 fallback 칸으로 세어지는가(백엔드 `summarize`의 기여 식). [inventory]는 후보 kind,
/// [slotEntries]는 그 후보의 [scanReportUniqueSlotEntries](학생이면 비어 있어도 된다). 성공한 필수 ID 행만 빼고(칸 중복 제거
/// 전), 같은 칸의 다른 fallback 행은 그대로 센다. inventory에서는 pitch · item-bank 수량 행을 더 센다.
bool scanReportFallbackCell(
  ScannerFieldEvidence row, {
  required bool inventory,
  required Map<int, Map<dynamic, dynamic>?> slotEntries,
}) =>
    (scanReportExplicitFallback(row) &&
        !(inventory && scanReportRequiredDetailIdentity(row, slotEntries))) ||
    (inventory && scanReportInventoryQuantityFallback(row));
