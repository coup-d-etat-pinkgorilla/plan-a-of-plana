// 아이템 결과 검토 보드 순수 규칙(FE8-g5a, 시안 Scan-Item-Review, I-scan §7, FD-146 · FD-153).
//
// 근거: XB 2026-10-18 01:30 "FB-10 FE8-g3·g4·g5 기존 형식 고정 선언"(g5 부분 승인 · 영속 needs_review · R6e 미식별).
// - 종류 = 큐의 한 `inventory_scan_profile`(한 세션). 후보는 (session, generation, candidate) 열쇠([scanCandidateKey])로만
//   다루고 종류끼리 섞지 않는다.
// - 칸 = 후보 payload `entries`의 한 줄(식별된 아이템) 또는 `scanner.review.unresolved_slots`의 한 슬롯(미식별). 칸 상태는
//   아래 [scanItemCellStateFor] 순서로 정한다. 이전값은 지금 저장된 인벤토리 수량(모르면 '—', 0으로 채우지 않는다).
// - 근거(evidence)는 기존 field 이름 그대로 칸에 붙인다: `entries[<observed_slot>].*`(없으면 `index`), 0 채움 칸은
//   `zero_fill[<key>].*`, 미식별 슬롯은 `slots[<slot>]`. 상태 enum은 실제 값을 그대로 보이고, 안전 집합 밖이면 확인 필요다.
// - 부분 적용 payload([scanItemSubsetPayload]): 원 payload를 그대로 두고 `entries`만 승인한 칸으로 줄인다(직접 고친 칸은
//   그 수량 문자열). `catalog_revision` 등 다른 키는 그대로다. 승인 칸이 0이면 그 후보는 적용하지 않는다(빈 적용 commit 금지).
// - 고정 형식 밖 값(종류별 전체 분모 · 인벤토리 feedback · 칸 위치 행/열 · 다른 crop)은 쓰지 않는다.
import 'package:flutter/foundation.dart';

import '../../../app/theme.dart';
import '../../../services/app_service.dart';
import '../../../services/repository_service.dart';
import '../../../services/scanner_service.dart';
import '../../inventory/inventory_analysis.dart' show inventoryNoteTierLabel;
import '../../models/school_labels.dart';
import '../scan_header_progress.dart' show scanCandidateKey;
import '../scan_item_queue.dart';
import '../scan_pick_logic.dart';
import '../scan_student_review_logic.dart' show scanStudentSafeEvidenceStatuses;
import 'scan_item_review_actions.dart' show ScanItemApplyTarget;

/// 보드에 넘기는 큐 종류 하나(FE8-g5b: `controller.itemQueue.kinds` + `itemQueueResult` + 남은 후보).
@immutable
class ScanItemReviewKind {
  const ScanItemReviewKind({
    required this.queue,
    this.result,
    this.candidates = const [],
    this.appliedElsewhere = false,
  });

  /// 큐 안 종류(상태 · 마지막 진행 값). 칩 글자는 FE8-g3 [scanQueueKindChip] · [scanRecentChip]과 같다.
  final ScanQueueKind queue;

  /// 이 종류 세션의 끝난 기록. 시작하지 못했으면 null.
  final ScannerRecentSummary? result;

  /// 아직 적용 · 폐기하지 않은 후보(최신 revision). 같은 세션 · generation이어야 한다.
  final List<ScannerCandidate> candidates;

  /// 이 종류 후보 중 하나라도 스캔 화면 · 다른 탭에서 적용했는가(칩 `확정`).
  final bool appliedElsewhere;

  InventoryScanProfile get profile => queue.profile;
  String get label => scanInventoryProfileLabel(queue.profile);
}

/// 칸 상태(목록 · 검사기 · 부분 적용이 같은 값을 쓴다).
enum ScanItemCellState {
  /// 읽은 수량이 이전 확정값과 다르다(이전값을 모르면 바뀐 것으로 본다).
  changed,

  /// 읽은 수량이 이전 확정값과 같다.
  unchanged,

  /// 수량은 읽었지만 근거 하나라도 안전 집합 밖이다.
  needsReview,

  /// 식별은 됐지만 수량이 null(빗금, 0으로 보지 않음).
  unread,

  /// 아이템을 식별하지 못한 슬롯(기존 identity 검토로 지정).
  unidentified,
}

/// 분류 버튼(시안 `전체 58` · `확인 필요 2` · `바뀐 수량 5` · `그대로 51`).
enum ScanItemFilter {
  all('전체'),
  needsReview('확인 필요'),
  changed('바뀐 수량'),
  unchanged('그대로'),

  /// R-89 ④-A: K 표기 수량 칸(`abbreviated`)만. K 칸이 있을 때만 버튼이 보인다([scanItemFilterButtons]).
  thousands('K 수량');

  const ScanItemFilter(this.label);
  final String label;
}

/// 늘 보이는 분류 버튼 넷(시안 그대로). [ScanItemFilter.thousands]는 K 칸이 있을 때만 뒤에 붙는다.
const scanItemBaseFilters = [
  ScanItemFilter.all,
  ScanItemFilter.needsReview,
  ScanItemFilter.changed,
  ScanItemFilter.unchanged,
];

/// 그릴 분류 버튼: 넷 + K 칸이 있거나 지금 K 분류를 보고 있으면 `K 수량`.
List<ScanItemFilter> scanItemFilterButtons(
  Map<ScanItemFilter, int> counts,
  ScanItemFilter current,
) => [
  ...scanItemBaseFilters,
  if ((counts[ScanItemFilter.thousands] ?? 0) > 0 ||
      current == ScanItemFilter.thousands)
    ScanItemFilter.thousands,
];

/// R-89 ④-A: K 칸의 까닭 한 줄(`자동 판독` 설명 자리).
const scanItemThousandsReason = '정확한 값은 게임 상세 창에만 있습니다';

/// R-89 ③: 품목을 가리지 못한 칸 묶음(종류마다 맨 앞) 제목(㉓ 10: 칸 표시와 같은 `품목 미식별`).
String scanItemUnidentifiedGroupTitle(ScanItemReviewKind kind, int count) =>
    '${kind.label} · ${ScanItemReviewReason.unidentified.label} $count칸';

/// R-89 ③: 그 묶음의 까닭 한 줄(소제목 옆).
const scanItemUnidentifiedGroupNote =
    '목록 그림만으로 품목을 가리지 못했습니다 · 칸 그림을 보고 고르면 다음 칸으로 넘어갑니다';

/// 칸 하나.
@immutable
class ScanItemCell {
  const ScanItemCell({
    required this.id,
    required this.kind,
    required this.candidate,
    required this.state,
    required this.name,
    required this.evidence,
    this.entryIndex,
    this.entry,
    this.slot,
    this.resourceKey,
    this.catalog,
    this.previous,
    this.scanned,
    this.observedSlot,
    this.proposalCatalog,
  });

  /// 보드 안 칸 열쇠: `<후보 열쇠>#k:<resource key>`(식별 칸) · `<후보 열쇠>#s:<slot>`(미식별 칸).
  final String id;
  final ScanItemReviewKind kind;
  final ScannerCandidate candidate;
  final ScanItemCellState state;

  /// 칸 이름(학교가 있으면 학교 이름, 없으면 카탈로그 이름, 그것도 없으면 key). 미식별은 `미식별`.
  final String name;
  final List<ScannerFieldEvidence> evidence;

  /// payload `entries` 안 자리 · 원 줄(식별 칸만).
  final int? entryIndex;
  final Map<String, dynamic>? entry;

  /// 미식별 슬롯(미식별 칸만).
  final ScannerUnresolvedSlot? slot;
  final String? resourceKey;
  final InventoryCatalogEntry? catalog;

  /// 지금 저장된 인벤토리 수량. 저장된 줄이 없거나 수량이 null이면 null('—').
  final int? previous;

  /// 읽은 수량. 읽지 못했으면 null.
  final int? scanned;

  /// 게임 그리드 안 읽은 순서(`observed_slot`, 0부터). 없으면 null.
  final int? observedSlot;

  /// R-45(나): 순서 제안 품목의 카탈로그 줄(제안이 없거나 카탈로그에 없으면 null).
  final InventoryCatalogEntry? proposalCatalog;

  /// R-45(나): 순서로 채운 제안(미식별 칸에만). 제안이 있어도 칸은 미식별이다(확정 수 · 저장량에 들지 않는다).
  ScannerOrderProposal? get orderProposal =>
      state == ScanItemCellState.unidentified ? slot?.orderProposal : null;

  /// R-45(나): 순서로 채운 칸(제안이 있는 미식별 칸).
  bool get orderFilled => orderProposal != null;

  String get candidateKey => scanCandidateKey(candidate);
  int? get tier => catalog?.tier;

  /// 분류 `확인 필요`에 드는 칸(확인 필요 · 읽지 못함 · 미식별).
  bool get reviewGroup =>
      state == ScanItemCellState.needsReview ||
      state == ScanItemCellState.unread ||
      state == ScanItemCellState.unidentified;

  /// 기본 승인: 바뀜 · 그대로만(확인 필요 · 읽지 못함 · 미식별은 빼고 적용 — 시안 `확인 필요 2칸은 빼고 적용합니다`).
  bool get approvedByDefault =>
      state == ScanItemCellState.changed ||
      state == ScanItemCellState.unchanged;

  /// 근거 field 하나(`entries[3].quantity` → `quantity`).
  ScannerFieldEvidence? evidenceFor(String suffix) {
    for (final item in evidence) {
      if (item.field.endsWith('.$suffix')) return item;
    }
    return null;
  }

  /// QPV1: 줄에 `quantity_kind` 키가 있다(값과 상관없이 기본 승인하지 않는다).
  bool get hasQuantityKind => entry?.containsKey('quantity_kind') ?? false;

  /// QPV1 `quantity_kind`(`numeric_candidate` · `abbreviated` · `unreadable`). 글자가 아니면 null.
  String? get quantityKind => switch (entry?['quantity_kind']) {
    final String kind => kind,
    _ => null,
  };

  /// K 표기 줄(`abbreviated`). 값은 사용자 선택으로만 정한다.
  bool get abbreviated => quantityKind == 'abbreviated';

  /// K 줄의 천 단위 값(정규 ASCII 정수 글자일 때만, 예 `27000`). 그 밖은 null.
  String? get thousandsQuantity => switch (entry?['thousands_quantity']) {
    final String text when scanItemQuantity(text) != null => text,
    _ => null,
  };

  /// 원판독 글자에서 앞의 `x` · `×`를 뗀 것(`x27K` → `27K`). 없거나 비면 null.
  String? get recognizedLabel {
    final text = entry?['recognized_text'];
    if (text is! String) return null;
    final label = text.replaceFirst(RegExp('^[x×]'), '');
    return label.isEmpty ? null : label;
  }
}

/// K 줄 선택(QPV1F): 천 단위 값 사용 · 정확한 수량 직접 입력. 고르지 않았으면 맵에 없다.
enum ScanItemThousandsChoice { thousands, manual }

/// K 줄 첫 버튼 글자(`27000` → `27,000 사용 · 천 미만 생략`).
String scanItemThousandsLabel(String thousands) {
  final digits = thousands.split('');
  final grouped = StringBuffer();
  for (final (index, digit) in digits.indexed) {
    if (index > 0 && (digits.length - index) % 3 == 0) grouped.write(',');
    grouped.write(digit);
  }
  return '$grouped 사용 · 천 미만 생략';
}

/// 적용 줄 출처(QPV1 CF 줄 키). `quantity_kind`가 없는 칸이나 출처를 정할 수 없는 칸은 null.
/// - abbreviated: 천 단위 선택이면 값이 `thousands_quantity`와 같을 때 `user_selected_thousands`, 직접 입력 선택이면
///   직접 넣은 값이 있을 때 `user_entered_quantity`.
/// - numeric_candidate: 값이 읽은 값과 같으면 `user_confirmed_candidate`, 다르면 `user_entered_quantity`.
/// - unreadable: 직접 넣은 값이 있을 때 `user_entered_quantity`.
String? scanItemQuantityProvenance(
  ScanItemCell cell, {
  required int quantity,
  required bool entered,
  ScanItemThousandsChoice? choice,
}) {
  if (!cell.hasQuantityKind) return null;
  return switch (cell.quantityKind) {
    'abbreviated' => switch (choice) {
      ScanItemThousandsChoice.thousands
          when cell.thousandsQuantity == '$quantity' =>
        'user_selected_thousands',
      ScanItemThousandsChoice.manual when entered => 'user_entered_quantity',
      _ => null,
    },
    'numeric_candidate' =>
      cell.scanned != null && quantity == cell.scanned
          ? 'user_confirmed_candidate'
          : 'user_entered_quantity',
    'unreadable' => entered ? 'user_entered_quantity' : null,
    _ => null,
  };
}

/// payload 줄의 정규 resource key(`item_id`가 있으면 그것, 없으면 `key`). 둘 다 없으면 null.
String? scanItemEntryKey(Map<String, dynamic> entry) {
  final raw = entry['item_id'] ?? entry['key'];
  if (raw is! String || raw.isEmpty) return null;
  return historyCanonicalResourceKey(raw);
}

/// 수량 문자열(정규 음이 아닌 정수) → int. null · 형식 밖이면 null.
int? scanItemQuantity(Object? value) {
  if (value is int) return value >= 0 ? value : null;
  if (value is! String || !RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(value)) {
    return null;
  }
  return int.tryParse(value);
}

/// 저장된 인벤토리의 정규 key → 수량(null 포함). 줄이 없는 key는 맵에 없다.
Map<String, int?> scanItemStoredQuantities(RepositoryInventoryState? state) => {
  for (final entry in state?.entries ?? const <Map<String, dynamic>>[])
    ?scanItemEntryKey(entry): scanItemQuantity(entry['quantity']),
};

/// payload 줄의 근거 위치(`observed_slot`, 없으면 `index`). 없으면 null.
int? scanItemEntrySlot(Map<String, dynamic> entry) {
  final observed = entry['observed_slot'];
  if (observed is int) return observed;
  final index = entry['index'];
  return index is int ? index : null;
}

/// 줄 하나에 붙는 근거: `entries[<slot>].*`와 `zero_fill[<key>].*`.
List<ScannerFieldEvidence> scanItemEntryEvidence(
  List<ScannerFieldEvidence> evidence,
  Map<String, dynamic> entry,
) {
  final slot = scanItemEntrySlot(entry);
  final rawKey = entry['key'];
  final prefixes = [
    if (slot != null) 'entries[$slot].',
    if (rawKey is String) 'zero_fill[$rawKey].',
  ];
  return [
    for (final item in evidence)
      if (prefixes.any(item.field.startsWith)) item,
  ];
}

/// 미식별 슬롯의 근거(`slots[<slot>]`).
List<ScannerFieldEvidence> scanItemSlotEvidence(
  List<ScannerFieldEvidence> evidence,
  int slot,
) => [
  for (final item in evidence)
    if (item.field == 'slots[$slot]' || item.field.startsWith('slots[$slot].'))
      item,
];

/// 칸 상태(위에서 먼저 맞는 줄): 미식별 슬롯 → 미식별, 수량 null → 읽지 못함, 근거 하나라도 안전 집합 밖 → 확인 필요,
/// 이전값과 다름(이전값 모름 포함) → 바뀜, 같음 → 그대로. [quantityReview](QPV1 `quantity_kind`가 있는 줄)이면 근거와
/// 상관없이 확인 필요다.
ScanItemCellState scanItemCellStateFor({
  required bool unidentified,
  required int? scanned,
  required int? previous,
  required List<ScannerFieldEvidence> evidence,
  bool quantityReview = false,
}) {
  if (unidentified) return ScanItemCellState.unidentified;
  if (scanned == null) return ScanItemCellState.unread;
  if (quantityReview ||
      evidence.any(
        (item) => !scanStudentSafeEvidenceStatuses.contains(item.status),
      )) {
    return ScanItemCellState.needsReview;
  }
  if (previous == null || previous != scanned) {
    return ScanItemCellState.changed;
  }
  return ScanItemCellState.unchanged;
}

/// 칸 이름: 학교가 있으면 학교 이름(시안 `밀레니엄`), 아니면 카탈로그 이름, 아니면 key.
String scanItemCellName(InventoryCatalogEntry? catalog, String? key) {
  final school = catalog?.school;
  if (school != null && school.isNotEmpty) return schoolLabel(school);
  return catalog?.displayName ?? key ?? '—';
}

/// 티어 이름: 노트 · BD는 `초급 · 일반 · 상급 · 최상급`(FD-098), 그 밖은 `T<n>`.
String scanItemTierLabel(InventoryScanProfile profile, int tier) =>
    switch (profile) {
      InventoryScanProfile.techNotes ||
      InventoryScanProfile.tacticalBd => inventoryNoteTierLabel(tier),
      _ => 'T$tier',
    };

/// 후보 하나의 칸. [candidate]는 적용 · 지정에 쓸 최신 후보, [base]는 칸을 만들 후보(보드가 기억한 원 후보 — 부분 승인
/// review가 줄인 payload가 아닌 것, 보통 [candidate]와 같다)다. [slots]는 미식별 슬롯이다.
List<ScanItemCell> scanItemCellsFor({
  required ScanItemReviewKind kind,
  required ScannerCandidate candidate,
  required ScannerCandidate base,
  required Map<String, int?> stored,
  required Map<String, InventoryCatalogEntry> catalogByKey,
  List<ScannerUnresolvedSlot> slots = const [],
}) {
  // R-30: QPV1 짝이 어긋난 후보는 칸을 하나도 그리지 않는다(종류 칩이 확인 필요를 알린다 — [scanItemRejectedCandidates]).
  if (!base.quantityReviewValid) return const [];
  final candidateKey = scanCandidateKey(candidate);
  final cells = <ScanItemCell>[];
  final seen = <String>{};
  final entries = base.payload['entries'];
  if (entries is List) {
    for (final (index, raw) in entries.indexed) {
      if (raw is! Map) continue;
      // R-30: 미관측 저장 품목은 그리드 칸이 아니다([scanItemAbsencesFor]).
      if (raw['quantity_kind'] == scanItemUnseenSavedKind) continue;
      final entry = Map<String, dynamic>.from(raw);
      final key = scanItemEntryKey(entry);
      if (key == null || !seen.add(key)) continue;
      final catalog = catalogByKey[key];
      final scanned = scanItemQuantity(entry['quantity']);
      final previous = stored[key];
      final evidence = scanItemEntryEvidence(base.evidence, entry);
      final observed = entry['observed_slot'];
      cells.add(
        ScanItemCell(
          id: '$candidateKey#k:$key',
          kind: kind,
          candidate: candidate,
          state: scanItemCellStateFor(
            unidentified: false,
            scanned: scanned,
            previous: previous,
            evidence: evidence,
            quantityReview: entry.containsKey('quantity_kind'),
          ),
          name: scanItemCellName(catalog, key),
          evidence: evidence,
          entryIndex: index,
          entry: entry,
          resourceKey: key,
          catalog: catalog,
          previous: previous,
          scanned: scanned,
          observedSlot: observed is int ? observed : null,
        ),
      );
    }
  }
  for (final slot in slots) {
    final proposal = slot.orderProposal;
    cells.add(
      ScanItemCell(
        id: '$candidateKey#s:${slot.slot}',
        kind: kind,
        candidate: candidate,
        state: ScanItemCellState.unidentified,
        name: '미식별',
        evidence: scanItemSlotEvidence(base.evidence, slot.slot),
        slot: slot,
        observedSlot: slot.slot,
        // R-45(나): 제안 품목 그림 · 이름(카탈로그에 없으면 null — 그림 자리는 지금 쓰는 자리 표시).
        proposalCatalog: proposal == null
            ? null
            : catalogByKey[scanItemEntryKey({'key': proposal.itemId}) ??
                  proposal.itemId],
      ),
    );
  }
  return cells;
}

// --- R-30 이번 스캔에서 안 보인 품목 -----------------------------------------------------
//
// 근거: XB ⑤ `inventory-quantity-review-v1`(`unseen_saved` · `user_confirmed_absence`), CF R-30 회신(필수 A · B · C).
// - 미관측 줄은 그리드 칸이 아니라 종류 그리드 아래 묶음의 한 줄이다. 확인 상자는 기본 해제이고, 켠 줄만 승인 payload에
//   `quantity:"0"` + `quantity_provenance:"user_confirmed_absence"`로 들어간다. 끈 줄은 payload에서 빠진다(저장값 유지).
// - 기본 승인 · 분류 숫자 · 확인 필요 칸 승인 신호 · 검사기에 들지 않는다. 숫자 후보 확인 · K 선택 · 직접 입력이 없다.
// - 카탈로그에 없는 key면 줄을 만들지 않는다(이름 없는 '0으로 바꿀까요'를 보이지 않는다).

/// R-30 미관측 저장 품목 `quantity_kind`.
const scanItemUnseenSavedKind = 'unseen_saved';

/// R-30 미관측 줄 승인 출처.
const scanItemConfirmedAbsenceProvenance = 'user_confirmed_absence';

/// 미관측 줄이 이보다 많으면 묶음을 접은 "n개 품목" 한 줄로 시작한다.
const scanItemAbsenceCollapseThreshold = 20;

/// 미관측 묶음 제목.
const scanItemAbsenceGroupTitle = '이번 스캔에서 안 보인 품목';

/// 커버리지 조건 미충족 닫힌 코드(`scan_coverage` 근거 note의 `;` 토큰) → 화면 글자.
const scanItemCoverageReasonLabels = {
  'end_unverified': '목록 끝을 확인하지 못함',
  'order_unverified': '정렬 · 순서를 확인하지 못함',
  'unidentified_slots': '미식별 칸이 있음',
  'unregistered_items': '등록되지 않은 품목이 있음',
};

/// 이번 스캔에서 안 보인 저장 품목 한 줄.
@immutable
class ScanItemAbsence {
  const ScanItemAbsence({
    required this.id,
    required this.kind,
    required this.candidate,
    required this.entry,
    required this.resourceKey,
    required this.catalog,
    required this.name,
    required this.previous,
    required this.evidenceLine,
  });

  /// 보드 안 줄 열쇠: `<후보 열쇠>#u:<resource key>`.
  final String id;
  final ScanItemReviewKind kind;
  final ScannerCandidate candidate;

  /// 원 줄(승인 payload는 이 줄에 `quantity` · `quantity_provenance`만 더한다).
  final Map<String, dynamic> entry;
  final String resourceKey;
  final InventoryCatalogEntry catalog;
  final String name;

  /// 동결된 저장 수량(`previous_quantity`, 양의 십진 글자).
  final String previous;

  /// 근거 한 줄(커버리지, 원문 코드 없음).
  final String evidenceLine;

  String get candidateKey => scanCandidateKey(candidate);

  /// 확인 상자 글자(`저장 37 → 0으로 바꿀까요?`).
  String get question => '저장 $previous → 0으로 바꿀까요?';
}

/// [candidate] 근거 중 마지막 `scan_coverage`. 없으면 null.
ScannerFieldEvidence? _scanItemCoverage(ScannerCandidate candidate) {
  ScannerFieldEvidence? found;
  for (final item in candidate.evidence) {
    if (item.field == 'scan_coverage') found = item;
  }
  return found;
}

/// `scan_coverage` 근거 note의 닫힌 미충족 코드(나온 순서, 중복 없음). 그 밖 토큰은 버린다.
List<String> scanItemCoverageReasons(ScannerCandidate candidate) {
  final note = _scanItemCoverage(candidate)?.note ?? '';
  return [
    ...{
      for (final token in note.split(';'))
        if (scanItemCoverageReasonLabels.containsKey(token.trim()))
          token.trim(),
    },
  ];
}

/// 미관측 줄 근거 한 줄: 커버리지가 `ok`이고 미충족 코드가 없으면 끝 · 순서 확인 · 미식별 0이다.
String scanItemAbsenceEvidenceLine(ScannerCandidate candidate) {
  final coverage = _scanItemCoverage(candidate);
  return coverage != null &&
          coverage.status == 'ok' &&
          scanItemCoverageReasons(candidate).isEmpty
      ? '목록 끝 · 정렬 순서 확인 · 미식별 0칸'
      : '목록 끝 · 순서 확인 근거 없음';
}

/// 미관측 0 제안을 하지 않은 이유 한 줄(닫힌 미충족 코드가 있을 때만). 없으면 null.
String? scanItemAbsenceWithheldNote(ScannerCandidate candidate) {
  final reasons = scanItemCoverageReasons(candidate);
  if (reasons.isEmpty) return null;
  return '안 보인 품목을 0으로 제안하지 않았습니다 — '
      '${reasons.map((code) => scanItemCoverageReasonLabels[code]).join(' · ')}';
}

/// 후보 하나의 미관측 줄(payload 순서). QPV1 짝이 어긋난 후보 · 카탈로그에 없는 key는 줄을 만들지 않는다.
List<ScanItemAbsence> scanItemAbsencesFor({
  required ScanItemReviewKind kind,
  required ScannerCandidate candidate,
  required ScannerCandidate base,
  required Map<String, InventoryCatalogEntry> catalogByKey,
}) {
  if (!base.quantityReviewValid) return const [];
  final entries = base.payload['entries'];
  if (entries is! List) return const [];
  final candidateKey = scanCandidateKey(candidate);
  final line = scanItemAbsenceEvidenceLine(base);
  final rows = <ScanItemAbsence>[];
  for (final raw in entries) {
    if (raw is! Map || raw['quantity_kind'] != scanItemUnseenSavedKind) {
      continue;
    }
    final entry = Map<String, dynamic>.from(raw);
    final key = scanItemEntryKey(entry);
    final catalog = key == null ? null : catalogByKey[key];
    final previous = entry['previous_quantity'];
    if (key == null || catalog == null || previous is! String) continue;
    rows.add(
      ScanItemAbsence(
        id: '$candidateKey#u:$key',
        kind: kind,
        candidate: candidate,
        entry: entry,
        resourceKey: key,
        catalog: catalog,
        name: scanItemCellName(catalog, key),
        previous: previous,
        evidenceLine: line,
      ),
    );
  }
  return rows;
}

/// 분류에 드는가.
bool scanItemCellInFilter(ScanItemCell cell, ScanItemFilter filter) =>
    switch (filter) {
      ScanItemFilter.all => true,
      ScanItemFilter.needsReview => cell.reviewGroup,
      ScanItemFilter.changed => cell.state == ScanItemCellState.changed,
      ScanItemFilter.unchanged => cell.state == ScanItemCellState.unchanged,
      ScanItemFilter.thousands => cell.abbreviated,
    };

/// 분류 버튼 숫자(늘 보이는 넷). K 칸 수는 [scanItemThousandsCount].
Map<ScanItemFilter, int> scanItemCounts(Iterable<ScanItemCell> cells) => {
  for (final filter in scanItemBaseFilters)
    filter: cells.where((cell) => scanItemCellInFilter(cell, filter)).length,
};

/// R-89 ④-A: K 표기 수량 칸 수.
int scanItemThousandsCount(Iterable<ScanItemCell> cells) =>
    cells.where((cell) => cell.abbreviated).length;

/// 칸 정렬: 카탈로그 순서(없으면 뒤) → 읽은 순서 → id.
int scanItemCellOrder(ScanItemCell a, ScanItemCell b) {
  final ao = a.catalog?.orderIndex;
  final bo = b.catalog?.orderIndex;
  if (ao != null && bo != null && ao != bo) return ao.compareTo(bo);
  if (ao != null && bo == null) return -1;
  if (ao == null && bo != null) return 1;
  final as = a.observedSlot;
  final bs = b.observedSlot;
  if (as != null && bs != null && as != bs) return as.compareTo(bs);
  return a.id.compareTo(b.id);
}

/// 한 종류 안의 티어 묶음(높은 티어 먼저, 티어를 모르는 칸은 맨 끝 한 묶음).
@immutable
class ScanItemTierGroup {
  const ScanItemTierGroup({required this.tier, required this.cells});

  final int? tier;
  final List<ScanItemCell> cells;

  int get changedCount =>
      cells.where((cell) => cell.state == ScanItemCellState.changed).length;
  bool get hasReview => cells.any((cell) => cell.reviewGroup);
}

List<ScanItemTierGroup> scanItemTierGroups(Iterable<ScanItemCell> cells) {
  final byTier = <int?, List<ScanItemCell>>{};
  for (final cell in cells) {
    byTier.putIfAbsent(cell.tier, () => []).add(cell);
  }
  final tiers = byTier.keys.whereType<int>().toList()
    ..sort((a, b) => b.compareTo(a));
  return [
    for (final tier in [...tiers, if (byTier.containsKey(null)) null])
      ScanItemTierGroup(
        tier: tier,
        cells: byTier[tier]!..sort(scanItemCellOrder),
      ),
  ];
}

/// 묶음 제목(시안 `기술 노트 · 최상급 7칸`). 티어를 모르면 `기술 노트 · 7칸`.
String scanItemGroupTitle(ScanItemReviewKind kind, int? tier, int count) =>
    tier == null
    ? '${kind.label} · $count칸'
    : '${kind.label} · ${scanItemTierLabel(kind.profile, tier)} $count칸';

/// 접은 아래 티어 요약(시안 `하급 · 중급 · 상급 21칸은 바뀐 칸 없음 · 펼치기` · `… 18칸 · 1칸 바뀜 · 펼치기`).
String scanItemCollapsedNote(
  ScanItemReviewKind kind,
  List<ScanItemTierGroup> collapsed,
) {
  final names = [
    for (final group in collapsed.reversed)
      group.tier == null ? '그 밖' : scanItemTierLabel(kind.profile, group.tier!),
  ].join(' · ');
  final count = collapsed.fold<int>(
    0,
    (sum, group) => sum + group.cells.length,
  );
  final changed = collapsed.fold<int>(
    0,
    (sum, group) => sum + group.changedCount,
  );
  return changed == 0
      ? '$names $count칸은 바뀐 칸 없음 · 펼치기'
      : '$names $count칸 · $changed칸 바뀜 · 펼치기';
}

/// 종류 칩(FE8-g3 종류별 검토 줄과 같은 말): 끝난 기록이 있으면 최근 스캔 칩(`검토 n` · `확인 n` · `확정` · `결과 없음` ·
/// `실패` …), 없으면 큐 칩(`대기` · `실패` · `읽지 않음` …). [pending]은 보드가 아직 적용하지 않은 후보다.
(String, AppTone) scanItemKindChip(
  ScanItemReviewKind kind, {
  required List<ScannerCandidate> pending,
  bool appliedHere = false,
}) {
  final result = kind.result;
  if (result == null) return scanQueueKindChip(kind.queue);
  return scanRecentChip(
    result,
    pending,
    applied: kind.appliedElsewhere || appliedHere,
  );
}

/// 승인한 칸으로 줄인 review payload. [quantities]는 칸 id → 적용할 수량(직접 고친 값 포함), [choices]는 K 줄 선택이다.
/// 승인 칸이 없으면 null. `quantity_kind`가 있는 줄에만 `quantity_provenance`를 더하고([scanItemQuantityProvenance]),
/// 출처를 정할 수 없으면 그 줄을 넣지 않는다. K 줄은 읽은 `quantity`를 쓰지 않는다. R-30: [absences]는 사용자가 확인
/// 상자를 켠 미관측 줄이다 — `quantity:"0"` + `user_confirmed_absence`로 넣는다(그 밖의 미관측 줄은 넣지 않는다).
Map<String, dynamic>? scanItemSubsetPayload({
  required Map<String, dynamic> payload,
  required List<ScanItemCell> approved,
  required Map<String, int> quantities,
  Map<String, ScanItemThousandsChoice> choices = const {},
  List<ScanItemAbsence> absences = const [],
}) {
  final entries = <Map<String, dynamic>>[];
  for (final cell in approved) {
    final entry = cell.entry;
    final quantity =
        quantities[cell.id] ?? (cell.abbreviated ? null : cell.scanned);
    if (entry == null || quantity == null) continue;
    if (!cell.hasQuantityKind) {
      entries.add({...entry, 'quantity': '$quantity'});
      continue;
    }
    final provenance = scanItemQuantityProvenance(
      cell,
      quantity: quantity,
      entered: quantities.containsKey(cell.id),
      choice: choices[cell.id],
    );
    if (provenance == null) continue;
    entries.add({
      ...entry,
      'quantity': '$quantity',
      'quantity_provenance': provenance,
    });
  }
  for (final absence in absences) {
    if (absence.entry['quantity_kind'] != scanItemUnseenSavedKind) continue;
    entries.add({
      ...absence.entry,
      'quantity': '0',
      'quantity_provenance': scanItemConfirmedAbsenceProvenance,
    });
  }
  if (entries.isEmpty) return null;
  return {...payload, 'entries': entries};
}

/// SEV1: 종류 세션이 완료(`completed`)로 끝났을 때만 그 종류 칸을 적용한다. 실패 · 중지 · 결과 없음이면 칸 보기 · 고치기 ·
/// K 선택 · 신고는 그대로이고 적용 대상에서만 빠진다(백엔드는 완료 세션만 commit한다 — `session_not_committable`).
bool scanItemKindApplicable(ScanItemReviewKind kind) =>
    kind.result?.outcome == 'completed';

/// SEV1: 범위 안 적용 대상이 끝나지 않은 종류 때문에 0일 때 주 버튼 부제.
const scanItemApplyBlockedReason = '끝나지 않은 스캔은 적용할 수 없습니다';

/// SEV2: 범위 안 적용 가능 칸이 0이고 끝나지 않아 빠진 종류도 0일 때(빈 끝 상태 보드) 주 버튼 부제.
const scanItemApplyEmptySubtitle = '적용할 칸이 없습니다';

/// 주 버튼 부제(시안 `확인 필요 2칸은 빼고 적용합니다`). [review]는 승인하지 않은 확인 필요 분류 칸, [skipped]는 건너뛴
/// 바뀜 · 그대로 칸이다. [excluded]는 끝나지 않아 빠진 종류(이름 · 칸 수, SEV1 — `끝나지 않은 장비 5칸`)다.
/// ㉓ 10: [reasons]([scanItemReviewReasonCounts])가 있으면 [review] 대신 갈래별로 센다(`승인 대기 98칸 · K 선택 15칸 …`).
String scanItemApplySubtitle({
  required int review,
  required int skipped,
  List<(String, int)> excluded = const [],
  Map<ScanItemReviewReason, int>? reasons,
}) {
  if (review == 0 && skipped == 0 && excluded.isEmpty) {
    return '빼는 칸 없이 적용합니다';
  }
  final parts = [
    if (reasons != null)
      for (final MapEntry(key: reason, value: cells) in reasons.entries)
        if (cells > 0) '${reason.label} $cells칸',
    if (reasons == null && review > 0) '확인 필요 $review칸',
    if (skipped > 0) '건너뛴 $skipped칸',
    for (final (label, cells) in excluded) '끝나지 않은 $label $cells칸',
  ];
  return '${parts.join(' · ')}은 빼고 적용합니다';
}

/// 승인 칸으로 만든 부분 적용 대상([scanItemSubsetPayload]). 적용 칸 수는 payload `entries`에 실제로 들어간 줄 수다
/// (출처를 정할 수 없어 빠진 칸은 세지 않는다). 들어간 줄이 없으면 null.
ScanItemApplyTarget? scanItemApplyTarget({
  required ScannerCandidate candidate,
  required Map<String, dynamic> payload,
  required List<ScanItemCell> approved,
  required Map<String, int> quantities,
  Map<String, ScanItemThousandsChoice> choices = const {},
  List<ScanItemAbsence> absences = const [],
}) {
  final subset = scanItemSubsetPayload(
    payload: payload,
    approved: approved,
    quantities: quantities,
    choices: choices,
    absences: absences,
  );
  if (subset == null) return null;
  return ScanItemApplyTarget(
    candidate: candidate,
    payload: subset,
    cellCount: (subset['entries'] as List).length,
  );
}

/// ㉓ 10(사용자 12-05 · XB 12-06 01:00 짝 · CM 06:50): 검토 칸(분류 `확인 필요`)이 왜 남았는지 네 갈래로 가른 표시.
/// 숫자를 읽은 칸까지 '확인 필요'로 보여 품목을 못 알아본 것처럼 보이던 것을 나눈다. 칸 상태 · 분류 · 승인 규칙은 그대로다.
enum ScanItemReviewReason {
  /// 수량 숫자를 읽었고 사용자 승인을 기다린다(QPV1 `numeric_candidate`).
  approval('승인 대기'),

  /// 품목을 가리지 못한 칸.
  unidentified('품목 미식별'),

  /// K 표기 수량(`abbreviated`) — 천 단위 값 사용이나 직접 입력을 골라야 한다.
  thousands('K 선택'),

  /// 품목은 알지만 수량을 읽지 못했다(수량 null · `unreadable`).
  unread('수량 미판독'),

  /// 그 밖(QPV1 줄이 아닌데 근거가 안전 집합 밖).
  check('확인 필요');

  const ScanItemReviewReason(this.label);
  final String label;
}

/// 검토 칸의 갈래. 검토 칸이 아니면(바뀜 · 그대로) null.
ScanItemReviewReason? scanItemReviewReasonOf(ScanItemCell cell) {
  if (!cell.reviewGroup) return null;
  if (cell.state == ScanItemCellState.unidentified) {
    return ScanItemReviewReason.unidentified;
  }
  if (cell.abbreviated) return ScanItemReviewReason.thousands;
  if (cell.state == ScanItemCellState.unread) {
    return ScanItemReviewReason.unread;
  }
  return cell.quantityKind == 'numeric_candidate'
      ? ScanItemReviewReason.approval
      : ScanItemReviewReason.check;
}

/// 갈래별 칸 수(enum 순서, 0은 뺀다).
Map<ScanItemReviewReason, int> scanItemReviewReasonCounts(
  Iterable<ScanItemCell> cells,
) {
  final counts = <ScanItemReviewReason, int>{};
  for (final cell in cells) {
    final reason = scanItemReviewReasonOf(cell);
    if (reason != null) counts[reason] = (counts[reason] ?? 0) + 1;
  }
  return {
    for (final reason in ScanItemReviewReason.values)
      if (counts[reason] case final count? when count > 0) reason: count,
  };
}

/// K 칸(abbreviated)이 아직 고르지 않아 읽지 못함 상태다(QPV1F2: 칩 · 타일은 `K 선택` — ㉓ 10).
bool scanItemAwaitingChoice(
  ScanItemCell cell,
  ScanItemThousandsChoice? choice,
) =>
    cell.abbreviated &&
    choice == null &&
    cell.state == ScanItemCellState.unread;

/// 검사기 머리 칩. [choice]는 그 칸의 K 선택이다(고르기 전 K 칸은 `선택 필요`, 고른 뒤는 `선택함` — SEV1, 중립 톤).
/// 칸 상태 enum · 분류 · 승인 규칙은 칩과 상관없이 그대로다.
(String, AppTone) scanItemCellChip(
  ScanItemCell cell, {
  ScanItemThousandsChoice? choice,
}) => cell.abbreviated && choice != null
    ? ('선택함', AppTones.gray)
    : switch (cell.state) {
        // ㉓ 10: 검토 칸은 갈래 이름(승인 대기 · K 선택 · 수량 미판독 · 품목 미식별)으로 보인다.
        ScanItemCellState.needsReview => (
          scanItemReviewReasonOf(cell)!.label,
          AppTones.warn,
        ),
        ScanItemCellState.unread when scanItemAwaitingChoice(cell, choice) => (
          ScanItemReviewReason.thousands.label,
          AppTones.warn,
        ),
        ScanItemCellState.unread => (
          ScanItemReviewReason.unread.label,
          AppTones.warn,
        ),
        ScanItemCellState.unidentified when cell.orderFilled => (
          scanItemOrderFilledLabel,
          AppTones.warn,
        ),
        ScanItemCellState.unidentified => (
          ScanItemReviewReason.unidentified.label,
          AppTones.warn,
        ),
        ScanItemCellState.changed => ('바뀐 수량', AppTones.pink),
        ScanItemCellState.unchanged => ('그대로', AppTones.gray),
      };

/// R-45(나): 순서로 채운 칸 표시 글자.
const scanItemOrderFilledLabel = '순서로 채움';

/// R-45(나): 제안 품목 이름(카탈로그 이름, 없으면 item id).
String scanItemProposalName(ScanItemCell cell) =>
    cell.proposalCatalog?.displayName ?? cell.orderProposal?.itemId ?? '—';

/// 근거 field의 끝 이름 → 화면 이름(`item_id` 식별 · `quantity` 수량 · `order` 순서). 모르면 field 그대로.
String scanItemEvidenceLabel(ScannerFieldEvidence evidence) {
  final field = evidence.field;
  if (field.endsWith('.item_id')) return '식별';
  if (field.endsWith('.quantity')) return '수량';
  if (field.endsWith('.order')) return '순서';
  if (field.startsWith('slots[')) return '슬롯';
  return field;
}

/// 수량 판독 근거(`entries[n].quantity` · `slots[n].quantity`).
bool scanItemQuantityEvidence(ScannerFieldEvidence evidence) =>
    evidence.field.endsWith('.quantity');

/// B-3① 신뢰도 구절: 수량 판독 근거의 신뢰도가 0.0이면 판독기가 신뢰도를 내지 않은 것이라 `사람 확인 필요`다. 그 밖은
/// `신뢰도 0.58`. 신뢰도가 없으면 null.
String? scanItemConfidenceText(ScannerFieldEvidence evidence) {
  final confidence = evidence.confidence;
  if (confidence == null) return null;
  if (confidence == 0 && scanItemQuantityEvidence(evidence)) {
    return '사람 확인 필요';
  }
  return '신뢰도 ${confidence.toStringAsFixed(2)}';
}

/// 근거 note 화면 글자: 닫힌 코드(R-30 판독기 대체 `quantity_reader_unavailable`)는 한국어 한 줄이고 원문을 보이지 않는다.
/// 그 밖의 note는 고정 형식 값 그대로다.
String scanItemEvidenceNoteText(String note) => switch (note) {
  'quantity_reader_unavailable' => '수량 판독기 결과 없이 다른 근거로 읽음',
  _ => note,
};

/// R-30: QPV1 짝이 어긋나 칸을 그리지 않는 후보.
List<ScannerCandidate> scanItemRejectedCandidates(
  Iterable<ScannerCandidate> candidates,
) => [
  for (final candidate in candidates)
    if (!candidate.quantityReviewValid) candidate,
];

/// R-30: 거절한 후보만 있는 종류의 빈 줄 설명.
const scanItemRejectedNote = '수량 검토 형식이 맞지 않아 후보를 표시하지 않습니다 · 다시 스캔해 주십시오';
