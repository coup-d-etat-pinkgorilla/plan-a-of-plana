part of 'scan_student_review_board.dart';

// S6F 학생 후보 reconciliation 표시(XB wire v1, CF 대조 2026-11-04 09:40).
//
// - 상세: status 한 줄(verified · proposed · review_required — not_applicable은 그리지 않는다), 적용 evidence 줄(서버 등급
//   그대로 B/A), proposal 줄(칸 이름 · 전 → 후 · B 배지 · "적용" · 근거 (i)), review 줄(이유 한 줄 · 근거 (i), 버튼 없음).
// - 목록 행: status 짧은 글 하나(`scan-reconciliation-status-<후보 id>`).
// - reconciliation 꼴이 어긋나면([studentReconciliationOf] null) 이 영역만 그리지 않는다 — 후보 화면은 그대로다.
// - 근거 (i)에는 context_sha256 · 원 note · 경로를 그리지 않는다(방법 · 가족 이름 · 탐색 범위 · 해 · 해 개수 · 관측 수 ·
//   방정식 수 · 허용오차 0만).
// - R-88 직접 고르기(계약 debug/mmc_g21_20261202/r88-contract.md): 애장품 근거가 `favorite_tier_not_checked`면 맨 앞 줄에
//   `없음 / T1 / T2`(누르면 그 값 + `confirmed_fields: ['equip4']`로 재검증), 사용자 답으로 닫힌 애장품은 `직접 확인함` ·
//   `지난번 직접 확인함` 한 줄. 다른 복장 review 줄에는 `미보유`(그 칸만 바꿔 재검증) · `랭크 입력`(고치기) 단추.

/// 상세 영역이 한 번에 보이는 줄 수(가족은 복장 4벌 이하라 칸도 4개 이하다). 넘치면 `외 n건`.
const scanReviewReconciliationMaxLines = 4;

/// 상세 · 행이 그릴 reconciliation 내용. 그릴 것이 없으면 [scanReviewReconciliationViewOf]가 null이다.
class ScanReviewReconciliationView {
  const ScanReviewReconciliationView({
    required this.statusText,
    required this.rowText,
    required this.applied,
    required this.proposals,
    required this.reviews,
    this.favoritePick = false,
    this.favoriteAnswer,
  });

  final String? statusText;
  final String? rowText;
  final List<StudentReconciliationApplied> applied;
  final List<StudentReconciliationProposal> proposals;
  final List<StudentReconciliationReview> reviews;

  /// R-88: 애장품 티어를 직접 고르는 줄을 그린다.
  final bool favoritePick;

  /// R-88: 사용자 답으로 닫힌 애장품 줄 글자(`직접 확인함` · `지난번 직접 확인함`). 고르는 줄이 있으면 그리지 않는다.
  final String? favoriteAnswer;

  bool get _favoriteLine => favoritePick || favoriteAnswer != null;

  int get lineCount =>
      (_favoriteLine ? 1 : 0) +
      applied.length +
      proposals.length +
      reviews.length;
}

/// [candidate]의 표시 내용. reconciliation이 없거나 꼴이 어긋나고 적용 evidence도 없으면, 또는 not_applicable이고 적용
/// evidence가 없으면 null(R-88 애장품 줄이 있으면 그 줄만으로도 그린다).
ScanReviewReconciliationView? scanReviewReconciliationViewOf(
  ScannerCandidate candidate,
) {
  final reconciliation = studentReconciliationOf(candidate);
  final applied = studentReconciliationAppliedOf(candidate);
  final statusText = reconciliation == null
      ? null
      : scanReconciliationStatusText(reconciliation);
  final view = ScanReviewReconciliationView(
    statusText: statusText,
    rowText: reconciliation == null
        ? null
        : scanReconciliationRowText(reconciliation),
    applied: applied,
    proposals: reconciliation?.proposals ?? const [],
    reviews: reconciliation?.reviews ?? const [],
    favoritePick: scanReviewNeedsFavoritePick(candidate),
    favoriteAnswer: scanReviewFavoriteAnswerText(candidate),
  );
  if (statusText == null && view.lineCount == 0) return null;
  return view;
}

/// 정적 숫자 학생 id → 이름: 후보 계산 검증 근거의 다른 복장 행(`schaledb_id` · `display_name` · `student_id`)에서 찾는다.
/// 행에 없으면 null(화면은 숫자 그대로).
String? scanReviewStudentNumberName(
  ScannerCandidate candidate,
  int number, {
  required String Function(String studentId) name,
}) {
  for (final row in scanStudentRelationshipContributions(candidate)) {
    if (row['schaledb_id'] != number) continue;
    final display = scanStudentAlternateDisplayName(row);
    if (display != null) return display;
    final studentId = row['student_id'];
    if (studentId is String && studentId.isNotEmpty) return name(studentId);
  }
  return null;
}

/// 칸 이름: `bond_rank` = 인연 랭크, `relationship_ranks.<id>` = "<그 학생 이름> 인연 랭크"(이름이 없으면 id).
String scanReviewReconciliationFieldLabel(
  StudentReconciliationField field, {
  required ScannerCandidate candidate,
  required String Function(String studentId) name,
}) => switch (field.kind) {
  StudentReconciliationFieldKind.bondRank => '인연 랭크',
  StudentReconciliationFieldKind.relationshipRank =>
    '${scanReviewStudentNumberName(candidate, field.studentNumber!, name: name) ?? field.studentNumber} 인연 랭크',
};

/// 칸 값 글자: null = '—', 다른 복장 0 = '보유하지 않음', 그 밖은 숫자.
String scanReviewReconciliationValueText(
  StudentReconciliationField field,
  int? value,
) {
  if (value == null) return '—';
  if (value == 0 &&
      field.kind == StudentReconciliationFieldKind.relationshipRank) {
    return '보유하지 않음';
  }
  return '$value';
}

/// 값 목록 글자: 이어진 구간은 `50 ~ 100`, 나머지는 쉼표. 비면 '없음'.
String scanReviewValueRangeText(List<int> values) {
  if (values.isEmpty) return '없음';
  final sorted = values.toSet().toList()..sort();
  final parts = <String>[];
  var start = sorted.first;
  var previous = start;
  void flush() => parts.add(
    previous - start >= 2
        ? '$start ~ $previous'
        : start == previous
        ? '$start'
        : '$start, $previous',
  );
  for (final value in sorted.skip(1)) {
    if (value == previous + 1) {
      previous = value;
      continue;
    }
    flush();
    start = value;
    previous = value;
  }
  flush();
  return parts.join(', ');
}

/// ㉓ 피드백 6: `미보유` 단추가 붙는 다른 복장 review 줄의 schaledb id(그리는 순서).
List<int> scanReviewAlternateReviewNumbers(ScanReviewReconciliationView view) =>
    [
      for (final review in view.reviews)
        if (review.field.kind ==
                StudentReconciliationFieldKind.relationshipRank &&
            review.field.studentNumber != null)
          review.field.studentNumber!,
    ];

/// 다른 복장 행의 처음 답 전체(보유하지 않음 · 1~100 랭크, 그 밖은 넣지 않음). 적용이 그 칸만 바꿔 보낸다.
ScanRelationshipAnswers scanReviewInitialRelationshipAnswers(
  ScannerCandidate candidate,
) {
  final ranks = <int, int>{};
  final unowned = <int>{};
  for (final row in scanStudentRelationshipContributions(candidate)) {
    if (!scanStudentIsAlternate(row)) continue;
    final number = scanStudentAlternateId(row);
    if (number == null) continue;
    final initial = scanStudentAlternateInitialAnswer(row);
    if (initial.unowned) {
      unowned.add(number);
      continue;
    }
    final rank = scanStudentRelationshipRank(initial.rank);
    if (rank != null) ranks[number] = rank;
  }
  return ScanRelationshipAnswers(ranks: ranks, unownedIds: unowned);
}

/// 근거 (i) 본문 줄(receipt). context_sha256 · note · 경로는 넣지 않는다.
List<String> scanReviewReceiptLines(
  StudentReconciliationReceipt receipt, {
  required ScannerCandidate candidate,
  required String Function(String studentId) name,
  List<int>? candidateValues,
}) {
  final family = [
    for (final number in receipt.familyIds)
      scanReviewStudentNumberName(candidate, number, name: name) ?? '$number',
  ];
  final matched = receipt.equations.where((row) => row.matches).length;
  final count = receipt.solutionCount;
  return [
    '방법: ${scanReconciliationMethodText(receipt.method)}',
    '가족: ${family.join(' · ')}',
    '탐색 범위: ${StudentReconciliationReceipt.domainMin} ~ ${StudentReconciliationReceipt.domainMax}',
    '해: ${count == null ? '탐색하지 않음' : scanReviewValueRangeText(receipt.solutionValues)}',
    '해 개수: ${count ?? '—'}',
    if (candidateValues != null)
      '후보 값: ${scanReviewValueRangeText(candidateValues)}',
    '관측 ${receipt.observations.length}개 · 방정식 ${receipt.equations.length}개(일치 $matched)',
    '허용오차 ${StudentReconciliationReceipt.tolerance}',
  ];
}

/// 상세 reconciliation 영역. [compact]면 폴백 카드 아래 한 줄(status + 줄들을 가로로, 넘치면 자른다).
class _ReconciliationPanel extends StatelessWidget {
  const _ReconciliationPanel({
    super.key,
    required this.entry,
    required this.board,
    required this.view,
    this.compact = false,
  });

  final ScanReviewEntry entry;
  final _ScanStudentReviewBoardState board;
  final ScanReviewReconciliationView view;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final candidate = entry.candidate;
    // ㉓ 피드백 6: 다른 복장 review 줄이 둘 이상이면 `미보유`는 고르기(켬/끔)이고, 고른 것을 한 번에 보내는 단추가 status 줄에 붙는다.
    final alternates = scanReviewAlternateReviewNumbers(view);
    final multi = alternates.length >= 2;
    final picks = multi
        ? board._unownedPicksOf(candidate).intersection(alternates.toSet())
        : const <int>{};
    final lines = <Widget>[
      if (view.favoritePick)
        _FavoritePickLine(entry: entry, board: board)
      else if (view.favoriteAnswer case final answer?)
        _FavoriteAnswerLine(candidate: candidate, text: answer),
      for (final applied in view.applied)
        _ReconciliationLine.applied(
          candidate: candidate,
          board: board,
          applied: applied,
        ),
      for (final proposal in view.proposals)
        _ReconciliationLine.proposal(
          entry: entry,
          board: board,
          proposal: proposal,
        ),
      for (final review in view.reviews)
        _ReconciliationLine.review(
          entry: entry,
          board: board,
          review: review,
          multi: multi,
          picked: picks,
        ),
    ];
    final statusText = view.statusText;
    final statusLine = statusText == null
        ? null
        : Text(
            statusText,
            key: const ValueKey('scan-reconciliation-status'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _body(
              AppType.popoverBodySize,
              weight: AppType.bold,
              color: _warnNumber,
            ),
          );
    final enabled =
        !board._busy(entry.id) && !board._editing.contains(entry.id);
    final send = picks.isEmpty
        ? null
        : TonalButton(
            key: const ValueKey('scan-alternate-unowned-send'),
            label: '미보유 ${picks.length}개 재검증',
            variant: TonalButtonVariant.primary,
            height: 28,
            horizontalPadding: 12,
            onPressed: enabled ? () => board._sendUnownedPicks(entry) : null,
          );
    final Widget? status = send == null
        ? statusLine
        : Row(
            children: [
              if (statusLine != null) Flexible(child: statusLine),
              const SizedBox(width: 10),
              send,
            ],
          );
    if (compact) {
      // 폴백 카드 아래 한 줄: status + 첫 줄(나머지는 `외 n건`).
      final rest = lines.length - 1;
      return Row(
        children: [
          if (status != null) Flexible(child: status),
          if (lines.isNotEmpty) ...[
            if (status != null) const SizedBox(width: 14),
            Flexible(
              flex: 3,
              child: KeyedSubtree(
                key: const ValueKey('scan-reconciliation-line-0'),
                child: lines.first,
              ),
            ),
          ],
          if (rest > 0) ...[
            const SizedBox(width: 8),
            Text(
              '외 $rest건',
              key: const ValueKey('scan-reconciliation-more'),
              maxLines: 1,
              style: _body(AppType.captionPlusSize, color: _muted),
            ),
          ],
        ],
      );
    }
    final shown = lines.take(scanReviewReconciliationMaxLines).toList();
    final hidden = lines.length - shown.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (status != null) ...[status, const SizedBox(height: 6)],
        for (final (index, line) in shown.indexed)
          KeyedSubtree(
            key: ValueKey('scan-reconciliation-line-$index'),
            child: SizedBox(height: 34, child: line),
          ),
        if (hidden > 0)
          Text(
            '외 $hidden건',
            key: const ValueKey('scan-reconciliation-more'),
            maxLines: 1,
            style: _body(AppType.captionPlusSize, color: _muted),
          ),
      ],
    );
  }
}

/// 한 줄: 칸 이름 · 값 · 등급 배지 · (적용 버튼) · 근거 (i), 또는 칸 이름 · 이유 · 근거 (i).
class _ReconciliationLine extends StatelessWidget {
  const _ReconciliationLine._({
    required this.rowKey,
    required this.field,
    required this.label,
    required this.receipt,
    required this.board,
    required this.candidate,
    this.value,
    this.grade,
    this.trailingText,
    this.action,
    this.candidateValues,
  });

  factory _ReconciliationLine.applied({
    required ScannerCandidate candidate,
    required _ScanStudentReviewBoardState board,
    required StudentReconciliationApplied applied,
  }) => _ReconciliationLine._(
    rowKey: ValueKey('scan-reconciliation-applied-${applied.field.wireName}'),
    field: applied.field,
    label: scanReviewReconciliationFieldLabel(
      applied.field,
      candidate: candidate,
      name: board._name,
    ),
    receipt: applied.receipt,
    board: board,
    candidate: candidate,
    value: (applied.from, applied.to),
    grade: applied.grade,
    trailingText: scanReconciliationAppliedText(applied),
  );

  factory _ReconciliationLine.proposal({
    required ScanReviewEntry entry,
    required _ScanStudentReviewBoardState board,
    required StudentReconciliationProposal proposal,
  }) {
    final candidate = entry.candidate;
    final field = proposal.field.wireName;
    final Widget action;
    if (!proposal.applicable) {
      // 계산만으로 정확한 값을 정할 수 없는 제안 — 버튼 없이 까닭만.
      action = Tooltip(
        key: ValueKey('scan-reconciliation-noapply-$field'),
        message: scanReconciliationNotApplicableText,
        child: Text(
          '직접 입력',
          maxLines: 1,
          style: _body(AppType.bodySmallSize, color: _muted),
        ),
      );
    } else {
      final editing = board._editing.contains(entry.id);
      final enabled = !board._busy(entry.id) && !editing;
      final button = TonalButton(
        key: ValueKey('scan-reconciliation-apply-$field'),
        label: '적용',
        height: 28,
        horizontalPadding: 12,
        onPressed: enabled
            ? () => board._applyReconciliation(entry, proposal)
            : null,
      );
      action = editing
          ? Tooltip(message: scanReconciliationEditingText, child: button)
          : button;
    }
    return _ReconciliationLine._(
      rowKey: ValueKey('scan-reconciliation-proposal-$field'),
      field: proposal.field,
      label: scanReviewReconciliationFieldLabel(
        proposal.field,
        candidate: candidate,
        name: board._name,
      ),
      receipt: proposal.receipt,
      board: board,
      candidate: candidate,
      value: (proposal.from, proposal.to),
      grade: proposal.grade,
      action: action,
    );
  }

  factory _ReconciliationLine.review({
    required ScanReviewEntry entry,
    required _ScanStudentReviewBoardState board,
    required StudentReconciliationReview review,
    bool multi = false,
    Set<int> picked = const {},
  }) {
    final candidate = entry.candidate;
    final number = review.field.studentNumber;
    // R-88: 다른 복장 인연은 사용자가 답한다 — `미보유`(그 칸만 바꿔 재검증) · `랭크 입력`(고치기의 다른 복장 줄).
    // ㉓ 피드백 6: 줄이 둘 이상([multi])이면 `미보유`는 고르기(고르면 `미보유 ✓`)이고 status 줄 단추로 한 번에 보낸다.
    Widget? action;
    if (review.field.kind == StudentReconciliationFieldKind.relationshipRank &&
        number != null) {
      final enabled =
          !board._busy(entry.id) && !board._editing.contains(entry.id);
      final chosen = multi && picked.contains(number);
      action = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TonalButton(
            key: ValueKey('scan-alternate-unowned-$number'),
            label: chosen ? '미보유 ✓' : '미보유',
            variant: chosen
                ? TonalButtonVariant.primary
                : TonalButtonVariant.normal,
            height: 28,
            horizontalPadding: 12,
            onPressed: !enabled
                ? null
                : multi
                ? () => board._toggleUnownedPick(candidate, number)
                : () => board._markAlternateUnowned(entry, number),
          ),
          const SizedBox(width: 6),
          TonalButton(
            key: ValueKey('scan-alternate-rank-$number'),
            label: '랭크 입력',
            height: 28,
            horizontalPadding: 12,
            onPressed: enabled ? () => board._startEdit(entry) : null,
          ),
        ],
      );
    }
    return _ReconciliationLine._(
      rowKey: ValueKey('scan-reconciliation-review-${review.reason.wireName}'),
      field: review.field,
      label: scanReviewReconciliationFieldLabel(
        review.field,
        candidate: candidate,
        name: board._name,
      ),
      receipt: review.receipt,
      board: board,
      candidate: candidate,
      trailingText: scanReconciliationReviewText(review),
      action: action,
      candidateValues: review.candidateValues,
    );
  }

  final Key rowKey;
  final StudentReconciliationField field;
  final String label;
  final StudentReconciliationReceipt receipt;
  final _ScanStudentReviewBoardState board;
  final ScannerCandidate candidate;

  /// (전, 후). null이면 값 칸 없음(review).
  final (int?, int)? value;
  final StudentReconciliationGrade? grade;
  final String? trailingText;
  final Widget? action;
  final List<int>? candidateValues;

  @override
  Widget build(BuildContext context) {
    final value = this.value;
    final grade = this.grade;
    final trailing = trailingText;
    final action = this.action;
    return Row(
      key: rowKey,
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _body(AppType.popoverBodySize, color: _muted),
            ),
          ),
        ),
        if (value != null) ...[
          const SizedBox(width: 8),
          Text(
            scanReviewReconciliationValueText(field, value.$1),
            maxLines: 1,
            style: _body(AppType.popoverBodySize, color: _muted),
          ),
          const SizedBox(width: 4),
          Text('→', style: _body(AppType.captionSize, color: _muted)),
          const SizedBox(width: 4),
          Text(
            scanReviewReconciliationValueText(field, value.$2),
            maxLines: 1,
            style: _body(AppType.popoverBodySize, weight: AppType.bold),
          ),
        ],
        if (grade != null) ...[
          const SizedBox(width: 8),
          BaChip(
            key: ValueKey('scan-reconciliation-grade-${field.wireName}'),
            label: grade.wireName,
            tone: grade == StudentReconciliationGrade.a
                ? AppTones.ok
                : AppTones.info,
          ),
        ],
        if (trailing != null) ...[
          const SizedBox(width: 8),
          Flexible(
            flex: 2,
            child: Text(
              trailing,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _body(AppType.popoverBodySize, color: _muted),
            ),
          ),
        ],
        if (action != null) ...[const SizedBox(width: 8), action],
        const SizedBox(width: 6),
        InfoPopover(
          key: ValueKey('scan-reconciliation-receipt-${field.wireName}'),
          label: '$label 근거',
          title: '$label 근거',
          children: [
            InfoPopoverList(
              scanReviewReceiptLines(
                receipt,
                candidate: candidate,
                name: board._name,
                candidateValues: candidateValues,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// R-88 애장품 직접 고르기 줄: `<학생> · 애장품 — 게임 화면에서 확인해 주세요` + `없음 / T1 / T2`(누르면 바로 재검증).
class _FavoritePickLine extends StatelessWidget {
  const _FavoritePickLine({required this.entry, required this.board});

  final ScanReviewEntry entry;
  final _ScanStudentReviewBoardState board;

  @override
  Widget build(BuildContext context) {
    final enabled =
        !board._busy(entry.id) && !board._editing.contains(entry.id);
    return Row(
      key: const ValueKey('scan-favorite-pick'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            '${board._entryName(entry)} · ${scanReviewFieldLabel('equip4')} — $scanReviewFavoritePickNote',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _body(AppType.popoverBodySize, color: _muted),
          ),
        ),
        for (final (value, label) in scanReviewFavoritePickOptions) ...[
          const SizedBox(width: 6),
          TonalButton(
            key: ValueKey('scan-favorite-pick-$value'),
            label: label,
            height: 28,
            horizontalPadding: 12,
            onPressed: enabled ? () => board._pickFavorite(entry, value) : null,
          ),
        ],
      ],
    );
  }
}

/// R-88: 사용자 답으로 닫힌 애장품 한 줄(`애장품 T1 · 지난번 직접 확인함`).
class _FavoriteAnswerLine extends StatelessWidget {
  const _FavoriteAnswerLine({required this.candidate, required this.text});

  final ScannerCandidate candidate;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    key: const ValueKey('scan-favorite-answer'),
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        scanReviewFieldLabel('equip4'),
        maxLines: 1,
        style: _body(AppType.popoverBodySize, color: _muted),
      ),
      const SizedBox(width: 8),
      Text(
        scanReviewFavoriteValueText(scanStudentValues(candidate)['equip4']),
        maxLines: 1,
        style: _body(AppType.popoverBodySize, weight: AppType.bold),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _body(AppType.popoverBodySize, color: _muted),
        ),
      ),
    ],
  );
}
