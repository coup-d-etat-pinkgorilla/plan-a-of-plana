// 아이템 결과 검토 보드 일괄 승인 순수 규칙(R-41 F9, CM 2026-11-26 00:35).
//
// 원칙(바꾸지 않는다):
// 1. 한 번 눌러 읽힌 줄을 모두 승인할 수 있다. 일괄 승인도 사용자 확인이다(R-30 "사용자 확인 없이 저장하지 않는다" 그대로 —
//    보드는 확인 단계 `n줄을 승인합니다 — 달라진 m줄`을 거친 뒤에만 승인하고, 저장은 지금 주 버튼이 한다).
// 2. 일괄에서 빠지는 것: K 선택이 필요한 줄(`abbreviated`) · 읽지 못한 줄(수량 null · `unreadable` — 승인할 값이 없다) ·
//    미식별 칸 · R-94(사용자 12-03 22:46 · CM 23:00)부터 수량이 읽힌 '확인 필요' 숫자 후보 줄(`numeric_candidate`)은 다시
//    일괄 대상이다(⑭ CM 11-29 23:58의 '하나씩 확인'을 바꾼다 — 달라진 줄은 확인 단계 위 묶음에 이전 → 이번 값으로 보인다) ·
//    '안 보인 품목 0으로' 줄(`unseen_saved` — 칸이 아니라 [ScanItemAbsence]라 이 규칙에 들어오지 않고, 확인 상자 기본 꺼짐
//    그대로다). 끝나지 않은 종류([scanItemKindApplicable])는 적용할 수 없어 뺀다. 사용자가 건너뛴 줄은 덮지 않는다.
// 3. 저장값과 달라진 줄을 위에 모은다. 기준값을 만들지 않는다 — 승인할 값이 저장값과 다른가(저장값을 모르면 다름)만 본다.
// 승인 payload는 기존 [scanItemSubsetPayload] 그대로다(숫자 후보 줄은 `user_confirmed_candidate`). 계약 변경 없음.
// 4. R-45(나)(사용자 결정 11-26 17:42 · CM 22:00): 순서로 채운 칸(`order_proposal`이 있는 장비 미식별 칸)은 수량 줄과 따로
//    [ScanItemBulkPlan.proposals]에 든다. 확인 단계는 `순서로 채운 n칸`을 따로 세고, 확인하면 기존 명시적 지정 경로
//    (품목 지정 → 새 revision에서 수량 검토 → 주 버튼 적용)를 탄다. 확인 전에는 미식별 칸이다(확정 수 · 저장량 0).
//    후보가 여럿인 칸(제안 없음)은 지금처럼 미식별로 빠진다. 끝나지 않은 종류 · 사용자가 건너뛴 칸은 지정하지 않는다.
import 'package:flutter/foundation.dart';

import '../scan_student_review_logic.dart' show scanStudentSafeEvidenceStatuses;
import 'scan_item_review_logic.dart';

/// R-41-ASK F9(사용자 결정 대기): 판독 신뢰도가 낮아 '확인 필요'인 숫자 후보 줄(근거 하나라도 안전 집합 밖)을 일괄 승인에
/// 넣는가. 기본은 CF 권고 "넣는다"(true) — 그 줄도 달라졌으면 위 묶음에 이전 → 이번 값과 조각 그림으로 보이고, '확인 필요'
/// 칩을 그대로 단다. 반대 결정이 오면 이 한 줄만 false로 바꾼다(규칙은 [scanItemBulkExclusion] 한 곳에서 이 값을 읽는다).
const bool scanItemBulkIncludesLowConfidence = true;

/// 일괄 승인 단추 글자(승인할 줄이 없을 때).
const scanItemBulkButtonLabel = '읽힌 줄 모두 승인';

/// R-94: 누르기 전에 몇 줄이 승인되는지 보이는 단추 글자(`읽힌 n줄 모두 승인`, 순서로 채운 칸이 있으면 `읽힌 n줄 · k칸 모두
/// 승인`). 승인할 줄 · 칸이 없으면 [scanItemBulkButtonLabel].
String scanItemBulkButtonText(ScanItemBulkPlan plan) {
  if (!plan.confirmable) return scanItemBulkButtonLabel;
  if (plan.proposals.isEmpty) return '읽힌 ${plan.count}줄 모두 승인';
  return '읽힌 ${plan.count}줄 · ${plan.proposals.length}칸 모두 승인';
}

/// 일괄 승인에서 빠지는 이유(확인 단계 요약 글자 순서). ㉓ 10: 칸 표시와 같은 갈래 이름([ScanItemReviewReason]).
enum ScanItemBulkExclusion {
  thousandsChoice('K 선택'),
  unread('수량 미판독'),
  unidentified('품목 미식별'),
  lowConfidence('신뢰도 낮음'),
  unfinished('끝나지 않은 스캔');

  const ScanItemBulkExclusion(this.label);
  final String label;
}

/// 판독 신뢰도가 낮은 줄: 근거 하나라도 안전 집합 밖이다(칸 상태 '확인 필요'의 근거 규칙과 같다).
bool scanItemLowConfidence(ScanItemCell cell) => cell.evidence.any(
  (item) => !scanStudentSafeEvidenceStatuses.contains(item.status),
);

/// 일괄 승인에서 빠지는 이유. 대상이면 null. [includeLowConfidence]는 시험 · 결정 전환용이고 기본은
/// [scanItemBulkIncludesLowConfidence]다.
ScanItemBulkExclusion? scanItemBulkExclusion(
  ScanItemCell cell, {
  bool includeLowConfidence = scanItemBulkIncludesLowConfidence,
}) {
  if (cell.state == ScanItemCellState.unidentified) {
    return ScanItemBulkExclusion.unidentified;
  }
  if (cell.abbreviated) return ScanItemBulkExclusion.thousandsChoice;
  // QPV1: `quantity_kind`가 있으면 숫자 후보(`numeric_candidate`)만 읽힌 줄이다(`unreadable` · 모르는 값은 읽지 못함).
  if (cell.scanned == null ||
      (cell.hasQuantityKind && cell.quantityKind != 'numeric_candidate')) {
    return ScanItemBulkExclusion.unread;
  }
  // R-94(사용자 12-03 22:46 · CM 23:00): 숫자 후보(`numeric_candidate` — 수량이 읽혔지만 '확인 필요')도 일괄 대상이다.
  // ⑭(CM 11-29 23:58)의 '하나씩 확인'은 끝났다 — 빼는 것은 품목 미확인 칸과 K 수량뿐이고(읽지 못한 줄은 승인할 값이 없다),
  // 달라진 줄은 확인 단계 위 묶음에 이전 → 이번 값과 '확인 필요' 칩으로 보인다.
  if (!scanItemKindApplicable(cell.kind)) {
    return ScanItemBulkExclusion.unfinished;
  }
  if (!includeLowConfidence && scanItemLowConfidence(cell)) {
    return ScanItemBulkExclusion.lowConfidence;
  }
  return null;
}

/// 승인할 값([value])이 저장값과 다른가. 저장값을 모르면(null) 다르다. 값이 없으면 다르지 않다(승인할 수 없다).
bool scanItemDiffersFromStored(ScanItemCell cell, int? value) =>
    value != null && (cell.previous == null || cell.previous != value);

/// 일괄 승인 계획(확인 단계 · 단추가 같은 값을 쓴다).
@immutable
class ScanItemBulkPlan {
  const ScanItemBulkPlan({
    required this.changed,
    required this.unchanged,
    required this.pending,
    required this.excluded,
    required this.kept,
    this.proposals = const [],
  });

  /// R-45(나): 순서로 채운 칸(확인하면 제안 품목으로 지정한다). 종류 순서 → 칸 순서. 수량 줄([count])과 따로 센다.
  final List<ScanItemCell> proposals;

  /// 승인할 줄 중 저장값과 달라진 줄(위 묶음). 종류 순서 → 칸 순서([scanItemCellOrder]).
  final List<ScanItemCell> changed;

  /// 승인할 줄 중 저장값과 같은 줄(같은 순서).
  final List<ScanItemCell> unchanged;

  /// 승인할 줄 중 지금 승인되지 않은 줄(일괄 승인이 실제로 바꾸는 줄).
  final List<ScanItemCell> pending;

  /// 빠진 이유 → 줄 수(0인 이유는 없다).
  final Map<ScanItemBulkExclusion, int> excluded;

  /// 사용자가 건너뛴 줄 수(일괄 승인이 덮지 않는다).
  final int kept;

  /// 승인할 줄(달라진 줄 먼저).
  List<ScanItemCell> get cells => [...changed, ...unchanged];

  int get count => changed.length + unchanged.length;

  /// 단추를 누를 수 있다(새로 승인할 줄이나 순서로 채운 칸이 있다).
  bool get actionable => pending.isNotEmpty || proposals.isNotEmpty;

  /// 확인 단추를 누를 수 있다(승인할 줄이나 순서로 채운 칸이 있다).
  bool get confirmable => count > 0 || proposals.isNotEmpty;

  /// 확인 단계 제목(`n줄을 승인합니다 — 달라진 m줄`). 순서로 채운 칸이 있으면 `n줄 · 순서로 채운 k칸을 승인합니다 — …`.
  String get title => proposals.isEmpty
      ? '$count줄을 승인합니다 — 달라진 ${changed.length}줄'
      : '$count줄 · 순서로 채운 ${proposals.length}칸을 승인합니다 — 달라진 ${changed.length}줄';

  /// 확인 단추 글자(`n줄 승인`, 순서로 채운 칸이 있으면 `n줄 · k칸 승인`).
  String get confirmLabel => proposals.isEmpty
      ? '$count줄 승인'
      : '$count줄 · ${proposals.length}칸 승인';

  /// R-45(나): 확인 단계에서 따로 세는 순서로 채운 칸 한 줄. 없으면 null.
  String? get proposalNote => proposals.isEmpty
      ? null
      : '순서로 채운 ${proposals.length}칸 · 승인하면 품목만 지정하고 수량은 지정 뒤 다시 검토합니다';

  /// 확인 단계 요약(빠진 줄 · 그대로 두는 줄). 없으면 null.
  String? get note {
    final parts = [
      for (final reason in ScanItemBulkExclusion.values)
        if (excluded[reason] case final count? when count > 0)
          '${reason.label} $count줄',
    ];
    final lines = [
      if (parts.isNotEmpty) '빠지는 줄: ${parts.join(' · ')}',
      if (kept > 0) '건너뛴 $kept줄은 그대로 둡니다',
    ];
    return lines.isEmpty ? null : lines.join(' · ');
  }
}

/// R-45(나): 순서로 채운 칸 지정이 끝난 뒤 주 버튼 옆 글자. [assigned]는 지정한 칸, [changed]는 새 revision에서 제안이
/// 바뀌었거나 사라져 지정하지 않은 칸, [stopped]는 지정이 revision을 바꾸지 못해 멈췄는가다.
String scanItemProposalOutcomeText({
  required int assigned,
  required int changed,
  required bool stopped,
}) {
  final parts = [
    if (stopped)
      '순서로 채운 칸 지정이 멈췄습니다 · 지정 $assigned칸 · 남은 칸은 미식별로 둡니다'
    else
      '순서로 채운 $assigned칸을 지정했습니다 · 수량을 검토한 뒤 적용합니다',
    if (changed > 0) '제안이 바뀐 $changed칸은 다시 확인해 주십시오',
  ];
  return parts.join(' · ');
}

/// [cells](범위 안 칸)의 일괄 승인 계획. [value]는 칸에 승인할 값(직접 고친 값 포함), [approved]는 지금 승인 여부,
/// [userSkipped]는 사용자가 건너뛴 칸이다. 미관측 줄은 칸이 아니라 여기 들어오지 않는다. R-45(나): [proposalSkipped]는
/// 사용자가 건너뛴 순서로 채운 칸(미식별 칸 건너뛰기)이다 — 지정하지 않고 [ScanItemBulkPlan.kept]에 센다.
ScanItemBulkPlan scanItemBulkPlan(
  Iterable<ScanItemCell> cells, {
  required int? Function(ScanItemCell cell) value,
  required bool Function(ScanItemCell cell) approved,
  required bool Function(ScanItemCell cell) userSkipped,
  bool Function(ScanItemCell cell)? proposalSkipped,
  bool includeLowConfidence = scanItemBulkIncludesLowConfidence,
}) {
  final kindOrder = <String, int>{};
  final targets = <ScanItemCell>[];
  final proposals = <ScanItemCell>[];
  final excluded = <ScanItemBulkExclusion, int>{};
  var kept = 0;
  for (final cell in cells) {
    kindOrder.putIfAbsent(cell.kind.profile.wireName, () => kindOrder.length);
    if (cell.orderFilled) {
      if (!scanItemKindApplicable(cell.kind)) {
        excluded[ScanItemBulkExclusion.unfinished] =
            (excluded[ScanItemBulkExclusion.unfinished] ?? 0) + 1;
      } else if (proposalSkipped?.call(cell) ?? false) {
        kept += 1;
      } else {
        proposals.add(cell);
      }
      continue;
    }
    final reason = scanItemBulkExclusion(
      cell,
      includeLowConfidence: includeLowConfidence,
    );
    if (reason != null) {
      excluded[reason] = (excluded[reason] ?? 0) + 1;
    } else if (userSkipped(cell)) {
      kept += 1;
    } else if (value(cell) != null) {
      targets.add(cell);
    }
  }
  int order(ScanItemCell a, ScanItemCell b) {
    final kind = kindOrder[a.kind.profile.wireName]!.compareTo(
      kindOrder[b.kind.profile.wireName]!,
    );
    return kind != 0 ? kind : scanItemCellOrder(a, b);
  }

  targets.sort(order);
  proposals.sort(order);
  return ScanItemBulkPlan(
    proposals: proposals,
    changed: [
      for (final cell in targets)
        if (scanItemDiffersFromStored(cell, value(cell))) cell,
    ],
    unchanged: [
      for (final cell in targets)
        if (!scanItemDiffersFromStored(cell, value(cell))) cell,
    ],
    pending: [
      for (final cell in targets)
        if (!approved(cell)) cell,
    ],
    excluded: excluded,
    kept: kept,
  );
}
