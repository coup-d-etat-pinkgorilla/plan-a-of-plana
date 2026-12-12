part of 'scan_student_review_board.dart';

// 오른쪽 학생 상세(S3): 머리 · seg · 값 카드(또는 편집 칸) · 폴백 캡처 카드 · 각주 · 상태 줄 · `보류 · 폐기 · 다음` · 주 버튼.
//
// 값 카드는 SC1 C5(이전 #37)부터 학생 탭 S3 인디케이터(공개 위젯 `StudentStatusIndicators` · 바탕 · 초상 카드)를 그대로
// 쓴다 — 예전 FE8-g4b 축소 배치(칸마다 값 · 주석)를 바꿨다. 주석은 인디케이터 칸 오른쪽 위 배지다.
// SC1: 주 버튼 왼쪽 사선 `/`(C6, 키트 우측 트림), 편집 칸 평행사변형 틀(C8) · 평행사변형 줄(C9), 아래 버튼 평행사변형(C10:
// 보류 · 재검증 · 취소)과 우측 트림(C11: 폐기 · 다음).

class _DetailSection extends StatelessWidget {
  const _DetailSection({
    required this.size,
    required this.board,
    required this.view,
  });

  final Size size;
  final _ScanStudentReviewBoardState board;
  final _BoardView view;

  @override
  Widget build(BuildContext context) {
    final points = _polygon(size, scanReviewDetailSectionId);
    final top = points[0].dy;
    final bottom = points[1].dy;
    final right = points[0].dx;
    final scale = ScanReviewMetrics.scaleFor(bottom - top);
    double leftEdge(double y) => _edgeX(points[3], points[2], y);

    /// 블록(왼쪽은 블록 가운데 높이의 사선에서 [inset], 오른쪽 [rightInset]).
    Rect block(double offset, double height, double inset, {double? end}) {
      final y = top + offset * scale;
      final h = height * scale;
      final left = leftEdge(y + h / 2) + inset * scale;
      final edge = right - (end ?? inset) * scale;
      return Rect.fromLTRB(left, y, math.max(left, edge), y + h);
    }

    /// 아래 끝에서 [fromBottom]인 줄(왼쪽은 줄 아래 높이의 사선에서 [gap]).
    Rect bottomRow(double fromBottom, double height) {
      final y = bottom - fromBottom * scale;
      final h = height * scale;
      final left = leftEdge(y + h) + ScanReviewMetrics.bottomEdgeGap * scale;
      return Rect.fromLTRB(
        left,
        y,
        math.max(left, right - ScanReviewMetrics.bottomRight * scale),
        y + h,
      );
    }

    Widget placed(Rect rect, Widget child, {Key? key, double minWidth = 260}) =>
        Positioned.fromRect(
          key: key,
          rect: rect,
          child: SectionScaledBox(
            scale: scale,
            child: _MinBox(minWidth: minWidth, child: child),
          ),
        );

    const title = ScanReviewMetrics.detailTitleInset;
    const content = ScanReviewMetrics.detailContentInset;
    final entry = view.selected;
    final children = <Widget>[];
    if (entry == null) {
      children.add(
        placed(
          block(
            ScanReviewMetrics.detailHeaderTop,
            ScanReviewMetrics.detailHeaderHeight,
            title,
          ),
          const _DetailHeader(title: '—', chip: null),
          key: const ValueKey('scan-review-detail-header'),
        ),
      );
    } else {
      final widget = board.widget;
      final id = entry.id;
      final candidate = entry.candidate;
      final name = board._entryName(entry);
      final unidentified = candidate.unidentifiedStudent;
      final editing = board._editing.contains(id);
      final busy = board._busy(id);
      final current = widget.currentStudents[entry.studentId]?.values;
      final fallback = entry.fallbackEvidence;
      final label = scanReviewApplyLabel(name, entry);
      // ㉕-c S6: 그대로 행은 주 버튼 자리가 '그대로 두기'다(keep actions가 있을 때만 — 없으면 지금처럼 꺼진 적용).
      final resolvedLabel = widget.resolvedLabels[id];
      final keepRow =
          board._keepActions != null &&
          entry.category == ScanReviewCategory.unchanged &&
          resolvedLabel == null;
      final keepLabel = scanReviewKeepLabel(name);
      final canApply =
          scanReviewCanApply(
            entry,
            revalidated: board._revalidatedNow(entry),
          ) &&
          !busy &&
          !editing &&
          board._startRevision != null;
      final index = view.rowOrder.indexOf(id);
      final hasNext = index >= 0 && index + 1 < view.rowOrder.length;
      // S6F: reconciliation 영역(꼴이 어긋나면 null — 그 영역만 그리지 않는다).
      final reconciliation = scanReviewReconciliationViewOf(candidate);
      final cardTop = top + ScanReviewMetrics.detailCardTop * scale;
      // 값 카드는 S3 사선 변을 칸 사선과 나란히 두고(㉓ 피드백 1), 편집 칸은 사선 스크롤이라 카드 아래 높이의 사선에서 잰다.
      final valueRect = _ValueCard.placeIn(
        top: cardTop + ScanReviewMetrics.detailCardNoteRoom * scale,
        height:
            (ScanReviewMetrics.detailCardHeight -
                ScanReviewMetrics.detailCardNoteRoom) *
            scale,
        right: right - ScanReviewMetrics.detailCardRight * scale,
        gap: ScanReviewMetrics.detailCardEdgeGap * scale,
        leftEdge: leftEdge,
      );
      final cardRect = Rect.fromLTRB(
        leftEdge(
              top +
                  (ScanReviewMetrics.detailCardTop +
                          ScanReviewMetrics.detailCardHeight) *
                      scale,
            ) +
            ScanReviewMetrics.detailCardEdgeGap * scale,
        top + ScanReviewMetrics.detailCardTop * scale,
        right - ScanReviewMetrics.detailCardRight * scale,
        top +
            (ScanReviewMetrics.detailCardTop +
                    ScanReviewMetrics.detailCardHeight) *
                scale,
      );
      children.addAll([
        placed(
          block(
            ScanReviewMetrics.detailHeaderTop,
            ScanReviewMetrics.detailHeaderHeight,
            title,
          ),
          candidate.selectedIdentity != null
              ? _NamedIdentityHeader(
                  name: name,
                  confirmed: candidate.selectedIdentity!.status == 'verified',
                  onConfirm: busy || editing
                      ? null
                      : () => board._sendDirectAnswer(
                          entry,
                          values: scanStudentValues(candidate),
                          confirmed: const {'student_id'},
                          notice: '',
                        ),
                )
              : _DetailHeader(
                  title: '$name · 학생 정보',
                  chip: resolvedLabel != null
                      ? (resolvedLabel, AppTones.gray)
                      : board._saved(entry) || unidentified
                      ? (
                          scanReviewRowChipLabel(
                            entry,
                            saved: board._saved(entry),
                          ),
                          AppTones.warn,
                        )
                      : _headerChip(entry),
                  // B-5: 계산 일치(`일치` 칩) 옆에 계산이 맞춰 보는 칸 한 줄.
                  note:
                      entry.category == ScanReviewCategory.changed &&
                          !board._saved(entry) &&
                          !unidentified
                      ? scanReviewCalcScopeNote
                      : null,
                ),
          key: const ValueKey('scan-review-detail-header'),
        ),
        placed(
          block(
            ScanReviewMetrics.detailSegTop,
            ScanReviewMetrics.detailSegHeight,
            content,
          ),
          _SegRow(
            view: editing ? ScanReviewDetailView.scanned : board._detailView,
            onChanged: editing ? null : board._setDetailView,
            changed: entry.changes.length,
            flagged: entry.flaggedFields.length,
          ),
        ),
        Positioned.fromRect(
          key: const ValueKey('scan-review-card'),
          rect: editing ? cardRect : valueRect,
          child: SectionScaledBox(
            scale: scale,
            child: editing
                ? _EditPanel(
                    key: ValueKey('scan-review-edit-$id-${candidate.revision}'),
                    entry: entry,
                    board: board,
                    current: current ?? const {},
                  )
                : _ValueCard(
                    key: ValueKey(
                      'scan-review-value-card-${board._detailView.name}',
                    ),
                    entry: entry,
                    catalog: widget.catalog[entry.studentId],
                    values: board._detailView == ScanReviewDetailView.scanned
                        ? scanStudentValues(candidate)
                        : current ?? const {},
                    annotate: board._detailView == ScanReviewDetailView.scanned,
                  ),
          ),
        ),
        if (reconciliation != null && fallback == null)
          placed(
            Rect.fromLTRB(
              leftEdge(
                    top +
                        (ScanReviewMetrics.fallbackNoteTop +
                                ScanReviewMetrics.fallbackNoteHeight) *
                            scale,
                  ) +
                  ScanReviewMetrics.fallbackEdgeGap * scale,
              top + ScanReviewMetrics.fallbackTop * scale,
              right - ScanReviewMetrics.fallbackRight * scale,
              top +
                  (ScanReviewMetrics.fallbackNoteTop +
                          ScanReviewMetrics.fallbackNoteHeight) *
                      scale,
            ),
            Align(
              alignment: Alignment.topLeft,
              child: _ReconciliationPanel(
                entry: entry,
                board: board,
                view: reconciliation,
              ),
            ),
            key: const ValueKey('scan-reconciliation-panel'),
            minWidth: 520,
          ),
        if (fallback != null) ...[
          placed(
            Rect.fromLTRB(
              leftEdge(
                    top +
                        (ScanReviewMetrics.fallbackTop +
                                ScanReviewMetrics.fallbackHeight) *
                            scale,
                  ) +
                  ScanReviewMetrics.fallbackEdgeGap * scale,
              top + ScanReviewMetrics.fallbackTop * scale,
              right - ScanReviewMetrics.fallbackRight * scale,
              top +
                  (ScanReviewMetrics.fallbackTop +
                          ScanReviewMetrics.fallbackHeight) *
                      scale,
            ),
            TutorialTarget(
              id: TutorialTargets.studentReviewFallbackCheck,
              shape: TutorialHighlightShape.roundedRect,
              radius: 6,
              child: _FallbackCard(
                entry: entry,
                evidence: fallback,
                board: board,
                current: current,
                busy: busy,
              ),
            ),
            key: const ValueKey('scan-review-fallback'),
            minWidth: 520,
          ),
          placed(
            block(
              ScanReviewMetrics.fallbackNoteTop,
              ScanReviewMetrics.fallbackNoteHeight,
              ScanReviewMetrics.fallbackNoteEdgeGap,
              end: ScanReviewMetrics.fallbackRight,
            ),
            Align(
              alignment: Alignment.centerLeft,
              // S6F: 폴백 카드와 reconciliation이 함께 있으면 이 줄을 reconciliation 한 줄로 쓴다(폴백이 없을 때와 같은 동작).
              child: reconciliation != null
                  ? _ReconciliationPanel(
                      key: const ValueKey('scan-reconciliation-panel'),
                      entry: entry,
                      board: board,
                      view: reconciliation,
                      compact: true,
                    )
                  : Text(
                      '판독이 폴백으로 넘어갈 때만 그 부분을 잘라 저장합니다. 적용하거나 폐기하면 지웁니다.',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: _body(AppType.captionPlusSize, color: _muted),
                    ),
            ),
          ),
        ],
        placed(
          bottomRow(ScanReviewMetrics.actionRowFromBottom + 50, 44),
          _StatusLine(board: board, entry: entry),
          key: const ValueKey('scan-review-status-slot'),
        ),
        placed(
          bottomRow(
            ScanReviewMetrics.actionRowFromBottom,
            ScanReviewMetrics.actionRowHeight,
          ),
          _ActionRow(
            editing: editing,
            busy: busy,
            hasNext: hasNext,
            onHold: () => board._hold(view, entry),
            onDiscard: () => board._askDiscard(entry),
            onNext: () => board._selectNext(view, id),
            onRevalidate: () => board._revalidate(entry),
            onCancelEdit: () => board._cancelEdit(id),
            discardLockReason: board._discardLockReason(entry),
          ),
        ),
        placed(
          bottomRow(
            ScanReviewMetrics.applyFromBottom,
            ScanReviewMetrics.applyHeight,
          ),
          unidentified && widget.onNamedRead != null
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: _NamedButton(
                    '학생 고르기…',
                    primary: true,
                    onPressed: board._canPick(entry)
                        ? () => board._pickStudent(entry)
                        : null,
                  ),
                )
              : unidentified
              ? Tooltip(
                  key: const ValueKey('scan-review-apply-tip'),
                  message: scanReviewUnidentifiedReason,
                  child: _ApplyButton(
                    title: label.title,
                    subtitle: label.subtitle,
                    onPressed: null,
                  ),
                )
              : keepRow
              ? _ApplyButton(
                  title: keepLabel.title,
                  subtitle: keepLabel.subtitle,
                  onPressed: board._canKeepNow(entry)
                      ? () => board._keepOne(view, entry)
                      : null,
                )
              : _ApplyButton(
                  title: label.title,
                  subtitle: label.subtitle,
                  onPressed: canApply
                      ? () => board._applyEntries([entry], false)
                      : null,
                ),
        ),
      ]);
    }
    return SectionFrame(
      section: scanReviewSection(scanReviewDetailSectionId),
      surfaceKey: const ValueKey('scan-review-detail-surface'),
      children: children,
    );
  }

  /// 머리 칩(시안 `.chip.wn 확인 필요 · 전용무기`).
  (String, AppTone) _headerChip(ScanReviewEntry entry) {
    switch (entry.category) {
      case ScanReviewCategory.needsReview:
        final flagged = scanReviewOrderedFields(entry.flaggedFields);
        return (
          flagged.isEmpty
              ? entry.chipLabel
              : '확인 필요 · ${scanReviewGroupOf(flagged.first)}',
          AppTones.warn,
        );
      case ScanReviewCategory.changed:
        return (entry.chipLabel, AppTones.ok);
      case ScanReviewCategory.newStudent:
        return (entry.chipLabel, AppTones.warn);
      case ScanReviewCategory.unchanged:
        return (entry.chipLabel, AppTones.gray);
    }
  }
}

/// 상세 머리: 6×18 막대 + `.dsp` 19 + 칩 / 룰.
class _DetailHeader extends StatelessWidget {
  const _DetailHeader({required this.title, required this.chip, this.note});

  final String title;
  final (String, AppTone)? chip;

  /// 칩 옆 흐린 한 줄(B-5). null이면 없다.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final chip = this.chip;
    final note = this.note;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const TitleBar(width: 6, height: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                title,
                key: const ValueKey('scan-review-detail-title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: kitDisplayStyle(AppType.panelTitleSize),
              ),
            ),
            if (chip != null) ...[
              const SizedBox(width: 10),
              BaChip(
                key: const ValueKey('scan-review-detail-chip'),
                label: chip.$1,
                tone: chip.$2,
              ),
            ],
            if (note != null) ...[
              const SizedBox(width: 10),
              Expanded(
                child: Tooltip(
                  message: note,
                  child: Text(
                    note,
                    key: const ValueKey('scan-review-calc-scope-detail'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _body(AppType.captionPlusSize, color: _muted),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 7),
        const TitleRule(),
      ],
    );
  }
}

/// seg `스캔 결과 / 현재 확정값` + 범례 `바뀐 값 n` · `확인 필요 m`.
class _SegRow extends StatelessWidget {
  const _SegRow({
    required this.view,
    required this.onChanged,
    required this.changed,
    required this.flagged,
  });

  final ScanReviewDetailView view;
  final ValueChanged<ScanReviewDetailView>? onChanged;
  final int changed;
  final int flagged;

  @override
  Widget build(BuildContext context) {
    Widget legend(Color color, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.square(
          dimension: 14,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              borderRadius: const BorderRadius.all(Radius.circular(3)),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          text,
          maxLines: 1,
          style: _body(AppType.bodySmallSize, color: _muted),
        ),
      ],
    );
    return Row(
      children: [
        SkewSegmented<ScanReviewDetailView>(
          key: const ValueKey('scan-review-detail-seg'),
          segments: const [
            SkewSegment(value: ScanReviewDetailView.scanned, label: '스캔 결과'),
            SkewSegment(value: ScanReviewDetailView.current, label: '현재 확정값'),
          ],
          selected: view,
          onChanged: onChanged,
          height: 26,
          fontSize: AppType.bodySmallSize,
          horizontalPadding: 12,
        ),
        const Spacer(),
        const SizedBox(width: 12),
        legend(_notePink, '바뀐 값 $changed'),
        const SizedBox(width: 14),
        legend(_noteWarn, '확인 필요 $flagged'),
      ],
    );
  }
}

/// 값 주석(시안 `이전 85` 분홍 · `확인 필요` 호박색, 글자 `#2a1330` 13/800).
class _Note extends StatelessWidget {
  const _Note({super.key, required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    height: 22,
    padding: const EdgeInsets.symmetric(horizontal: 7),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: color,
      borderRadius: const BorderRadius.all(Radius.circular(4)),
    ),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: _body(13, weight: FontWeight.w800, color: AppColors.onAccent),
    ),
  );
}

/// C5 값 카드 주석 묶음: 학생 탭 S3 인디케이터 칸 하나([pathId], container 또는 feature)와 그 칸이 보이는 필드.
class _NoteGroup {
  const _NoteGroup(this.key, this.pathId, this.fields, {this.feature = false});

  final String key;
  final String pathId;
  final List<String> fields;
  final bool feature;
}

/// 학생 탭 S3 칸 ↔ 스캔 필드(주석 배지 자리). 칸 이름은 학생 탭 `StudentStatusIndicators` 배치 그대로다.
const _noteGroups = [
  _NoteGroup('level', 'feature-2', ['level'], feature: true),
  _NoteGroup('weapon', 'feature-5', [
    'weapon_level',
    'weapon_state',
  ], feature: true),
  _NoteGroup('star', 'container-3', ['student_star', 'weapon_star']),
  _NoteGroup('skill', 'container-5', [
    'ex_skill',
    'skill1',
    'skill2',
    'skill3',
  ]),
  _NoteGroup('equipment', 'container-6', [
    'equip1',
    'equip1_level',
    'equip2',
    'equip2_level',
    'equip3',
    'equip3_level',
    'equip4',
  ]),
  _NoteGroup('ability', 'container-7', ['stat_hp', 'stat_atk', 'stat_heal']),
  _NoteGroup('stats', 'container-4', [
    'combat_hp',
    'combat_atk',
    'combat_def',
    'combat_heal',
  ]),
  _NoteGroup('bond', 'container-10', ['bond_rank']),
];

/// 스캔 필드 → 계산기 S3 행(바뀐 칸을 분홍 글자로 칠하는 `StudentStatusIndicators.changedRows`). 전투 능력치는 행이 없다.
GrowthCalculatorRow? _changedRowOf(String field) => switch (field) {
  'level' => GrowthCalculatorRow.level,
  'student_star' => GrowthCalculatorRow.studentStar,
  'weapon_star' || 'weapon_level' => GrowthCalculatorRow.weapon,
  'ex_skill' => GrowthCalculatorRow.exSkill,
  'skill1' => GrowthCalculatorRow.normalSkill,
  'skill2' => GrowthCalculatorRow.enhancedSkill,
  'skill3' => GrowthCalculatorRow.subSkill,
  'equip1' || 'equip1_level' => GrowthCalculatorRow.equipment1,
  'equip2' || 'equip2_level' => GrowthCalculatorRow.equipment2,
  'equip3' || 'equip3_level' => GrowthCalculatorRow.equipment3,
  'equip4' => GrowthCalculatorRow.favoriteItem,
  'bond_rank' => GrowthCalculatorRow.bond,
  'stat_hp' || 'stat_atk' || 'stat_heal' => GrowthCalculatorRow.abilityRelease,
  _ => null,
};

/// 값 카드(SC1 C5, 이전 #37): 학생 탭 S3(`element-3`)를 같은 위젯으로 그려 카드 자리에 맞춘다 — 바탕 · 칸
/// ([StudentSectionFoundationPainter], ★ 줄 포함), 초상 카드 + 상태 표시([StudentGridCardOverlayPainter]), 인디케이터
/// ([StudentStatusIndicators]). 학생 탭과 같은 기준 캔버스([canvas])에서 배치하고 S3 bounds를 카드에 contain으로 줄인다.
/// [annotate](스캔 결과 보기)면 바뀐 칸 글자가 분홍이고(계산기와 같은 `changedRows`), 칸 오른쪽 위에 `이전 …` · `확인 필요`
/// 배지를 올린다(배지는 줄이지 않은 글자 크기).
class _ValueCard extends StatelessWidget {
  const _ValueCard({
    super.key,
    required this.entry,
    required this.catalog,
    required this.values,
    required this.annotate,
  });

  /// 학생 탭 기준 캔버스(2560×1392 viewport의 콘텐츠 영역).
  static const canvas = Size(2560, 1208);

  final ScanReviewEntry entry;
  final StudentCatalogEntry? catalog;
  final Map<String, dynamic> values;
  final bool annotate;

  /// 카드 안 S3 bounds의 배율 · 위치(contain, 가운데).
  static ({double scale, Offset origin, Rect bounds}) layoutIn(Size card) {
    final bounds = studentSectionPath(canvas, 'element-3').getBounds();
    final scale = math.min(
      card.width / bounds.width,
      card.height / bounds.height,
    );
    final origin = Offset(
      (card.width - bounds.width * scale) / 2,
      (card.height - bounds.height * scale) / 2,
    );
    return (scale: scale, origin: origin, bounds: bounds);
  }

  /// 값 카드 자리(㉓ 피드백 1 · `scan-review-value-indicators` 왼쪽 빈 공간). S3는 왼쪽 변이 80° 사선인 평행사변형이라,
  /// 칸 위 높이의 사선에서 잰 직사각형에 contain으로 넣으면 왼쪽에 사선 깊이만큼 빈 띠가 남았다. 이제 S3 사선 변을 칸 사선
  /// [leftEdge]에서 [gap]만큼 띄워 나란히 두고, 오른쪽 [right]까지 차는 배율을 찾는다. 높이 [height]가 먼저 차면 높이에 맞추고
  /// 남는 가로는 양쪽에 나눈다. S3 bounds와 같은 비율의 rect를 돌려줘 [layoutIn]이 빈틈없이 채운다.
  static Rect placeIn({
    required double top,
    required double height,
    required double right,
    required double gap,
    required double Function(double y) leftEdge,
  }) {
    final bounds = studentSectionPath(canvas, 'element-3').getBounds();
    // S3 위 왼쪽 꼭짓점은 bounds 왼쪽에서 높이의 사선 깊이만큼 안쪽이다.
    final slant = diagonalCutDepth(bounds.height) / bounds.height;
    double leftFor(double y, double h) =>
        math.max(leftEdge(y + h), leftEdge(y) - h * slant) + gap;
    final maxScale = height / bounds.height;
    var fit = maxScale;
    // 왼쪽이 배율(높이)에 따라 조금 움직이므로 몇 번 되풀이해 맞춘다(사선 깊이 비 ≈ 0.18이라 금방 모인다).
    for (var step = 0; step < 8; step++) {
      final h = bounds.height * fit;
      fit = math.max(
        0.0,
        math.min(maxScale, (right - leftFor(top, h)) / bounds.width),
      );
    }
    final width = bounds.width * fit;
    final h = bounds.height * fit;
    final left = leftFor(top, h);
    final spare = math.max(0.0, right - left - width);
    return Rect.fromLTWH(left + spare / 2, top, width, h);
  }

  /// [group] 칸의 주석(스캔 결과 보기에서만): 이전 값을 아는 첫 바뀐 필드 · 확인 필요.
  List<Widget> _notes(_NoteGroup group) {
    if (!annotate) return const [];
    final changed = [
      for (final item in entry.changes)
        if (group.fields.contains(item.field) &&
            item.before != null &&
            !item.newStudent)
          item,
    ];
    final flagged = group.fields.any(entry.flaggedFields.contains);
    final first = changed.firstOrNull;
    final label = first == null
        ? null
        : group.fields.length == 1
        ? '이전 ${first.beforeText}'
        : '${first.label} 이전 ${first.beforeText}'
              '${changed.length > 1 ? ' 외 ${changed.length - 1}' : ''}';
    return [
      if (label != null)
        _Note(
          key: ValueKey('scan-review-note-${group.key}'),
          text: label,
          color: _notePink,
        ),
      if (label != null && flagged) const SizedBox(width: 4),
      if (flagged)
        _Note(
          key: ValueKey('scan-review-flag-${group.key}'),
          text: '확인 필요',
          color: _noteWarn,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final student = catalog;
    final studentId = entry.studentId;
    final portraitBounds = studentContainerPath(
      canvas,
      'container-1',
    )!.getBounds();
    final changedRows = annotate
        ? {for (final item in entry.changes) ?_changedRowOf(item.field)}
        : const <GrowthCalculatorRow>{};
    final s3 = Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: CustomPaint(
            painter: StudentSectionFoundationPainter(
              selectedValues: values,
              sectionIds: const {'element-3'},
            ),
          ),
        ),
        Positioned.fromRect(
          rect: portraitBounds,
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              StudentFormCycleBuilder(
                active: student?.isMultiForm ?? false,
                builder: (context, formStep) => AssetImageGrid(
                  items: [
                    AssetImageGridItem(
                      asset: bondRankPortraitBackgroundAsset(
                        values['bond_rank'] as int?,
                      ),
                      column: 0,
                      row: 0,
                      edgeCropFraction: 0.11,
                      clipPathBuilder: studentGridCardPath,
                    ),
                    if (!entry.candidate.unidentifiedStudent)
                      AssetImageGridItem(
                        asset: student == null
                            ? 'assets/student_portraits/$studentId.png'
                            : studentPortraitAssetAt(student, formStep),
                        column: 0,
                        row: 0,
                        scale: 0.98,
                        clipRadiusFraction: 0.12,
                        alphaThreshold: 0.04,
                        placeholderLabel: student?.displayName,
                      ),
                  ],
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: StudentGridCardOverlayPainter(
                      students: [?student],
                      ownedIds: {studentId},
                      columns: 1,
                      rows: 1,
                      columnGap: 0,
                      rowGap: 0,
                      rowHorizontalOffsets: const [0],
                      contentPadding: EdgeInsets.zero,
                      showAttributes: false,
                      showNames: false,
                      selectedIndex: null,
                      plannedIds: const {},
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        StudentStatusIndicators(
          key: const ValueKey('scan-review-value-indicators'),
          canvasSize: canvas,
          student: student,
          values: values,
          changedRows: changedRows,
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final card = constraints.biggest;
        final layout = layoutIn(card);
        final bounds = layout.bounds;
        final notes = <Widget>[];
        for (final group in _noteGroups) {
          final chips = _notes(group);
          if (chips.isEmpty) continue;
          final path = group.feature
              ? studentFeaturePath(canvas, group.pathId)
              : studentContainerPath(canvas, group.pathId);
          if (path == null) continue;
          final rect = path.getBounds();
          final right =
              layout.origin.dx + (rect.right - bounds.left) * layout.scale;
          final top = layout.origin.dy + (rect.top - bounds.top) * layout.scale;
          notes.add(
            Positioned(
              key: ValueKey('scan-review-note-slot-${group.key}'),
              right: math.max(0.0, card.width - right),
              top: math.max(0.0, top - 11),
              child: Row(mainAxisSize: MainAxisSize.min, children: chips),
            ),
          );
        }
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: layout.origin.dx,
              top: layout.origin.dy,
              width: bounds.width * layout.scale,
              height: bounds.height * layout.scale,
              child: ClipRect(
                child: FittedBox(
                  fit: BoxFit.fill,
                  alignment: Alignment.topLeft,
                  child: SizedBox.fromSize(
                    size: bounds.size,
                    child: OverflowBox(
                      alignment: Alignment.topLeft,
                      minWidth: canvas.width,
                      maxWidth: canvas.width,
                      minHeight: canvas.height,
                      maxHeight: canvas.height,
                      child: Transform.translate(
                        offset: -bounds.topLeft,
                        child: SizedBox.fromSize(size: canvas, child: s3),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            ...notes,
          ],
        );
      },
    );
  }
}

/// 편집 칸 줄(필드 · 현재 확정값 · 스캔값 입력 · 계산값 · 화면 확인) 또는 다른 의상 인연 랭크 줄.
class _EditLine {
  const _EditLine.field(this.field) : alternate = null;
  const _EditLine.alternate(Map<String, dynamic> this.alternate) : field = null;

  final String? field;
  final Map<String, dynamic>? alternate;
}

/// 고치기(FD-152, 기존 workspace 기능 그대로): 편집 칸 · `화면 확인` 토글 · 다른 의상 인연 랭크 입력. 같은 후보의 새
/// revision이면 key가 바뀌어 칸이 새 값으로 다시 만들어진다(scanwip-func 발견 1).
class _EditPanel extends StatelessWidget {
  const _EditPanel({
    super.key,
    required this.entry,
    required this.board,
    required this.current,
  });

  static const lineHeight = 40.0;

  final ScanReviewEntry entry;
  final _ScanStudentReviewBoardState board;
  final Map<String, dynamic> current;

  @override
  Widget build(BuildContext context) {
    final candidate = entry.candidate;
    final draft = board._draft(candidate);
    final expected = scanStudentExpectedStats(candidate);
    final fields = scanReviewOrderedFields(
      scanStudentComparisonFields(
        current: current,
        scanned: draft,
        expected: expected,
        missing: scanReviewMissingCandidateFields(candidate),
      ),
    );
    final lines = [
      for (final field in fields) _EditLine.field(field),
      for (final row in scanStudentRelationshipContributions(candidate))
        if (scanStudentIsAlternate(row)) _EditLine.alternate(row),
    ];
    final checked = board._checked[candidate.id] ?? const <String>{};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          // 편집 칸 자리는 아래 높이의 사선에서 재므로 위쪽은 사선이 카드 높이만큼 안으로 들어온다.
          padding: EdgeInsets.only(
            left: diagonalCutDepth(ScanReviewMetrics.detailCardHeight) + 10,
            bottom: 6,
          ),
          child: Text(
            '수정한 항목은 자동으로 확인됩니다. 바꾸지 않은 항목은 게임 화면과 대조한 뒤 화면 확인을 선택하세요.',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: _body(AppType.bodySmallSize, color: _muted, height: 1.35),
          ),
        ),
        Expanded(
          child: DiagonalScrollViewport(
            keyPrefix: 'scan-review-edit-${candidate.id}',
            itemCount: lines.length,
            itemHeight: (_) => lineHeight,
            itemGap: 4,
            verticalInset: 4,
            // C8(SC1): 키트 외곽 틀(IV1) — translate 행이라 평행사변형. 안개 · 드래그가 틀 모양으로 잘린다.
            frame: DiagonalScrollViewport.frameFor(
              DiagonalScrollMode.translate,
            ),
            itemBuilder: (context, index) {
              final line = lines[index];
              final field = line.field;
              if (field != null) {
                return _EditFieldLine(
                  field: field,
                  current: current[field],
                  scanned: draft[field],
                  calculated: scanStudentCalculatedValue(field, expected),
                  checked: checked.contains(field),
                  onChanged: (text) => board._edit(candidate, field, text),
                  onChecked: (value) => board._confirm(candidate, field, value),
                );
              }
              final row = line.alternate!;
              final schaledbId = scanStudentAlternateId(row);
              final studentId = row['student_id'] as String? ?? 'unknown';
              return _AlternateRankLine(
                candidateId: candidate.id,
                schaledbId: row['schaledb_id'],
                name:
                    scanStudentAlternateDisplayName(row) ??
                    board._name(studentId),
                value: board._alternateRank(candidate.id, row),
                unowned: board._alternateUnowned(candidate.id, row),
                onChanged: (value) {
                  if (schaledbId != null) {
                    board._rankChanged(candidate.id, schaledbId, value);
                  }
                },
                onUnownedChanged: (value) {
                  if (schaledbId != null) {
                    board._unownedChanged(candidate.id, schaledbId, value);
                  }
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

/// C9(SC1): 편집 칸 줄 바탕 — 키트 평행사변형 행(`.row`). 사선 깊이만큼 안쪽에서 내용을 둔다.
EdgeInsets get _editLinePadding {
  final inset = diagonalCutDepth(_EditPanel.lineHeight) + 8;
  return EdgeInsets.symmetric(horizontal: inset);
}

/// 편집 칸 한 줄.
class _EditFieldLine extends StatelessWidget {
  const _EditFieldLine({
    required this.field,
    required this.current,
    required this.scanned,
    required this.calculated,
    required this.checked,
    required this.onChanged,
    required this.onChecked,
  });

  final String field;
  final Object? current;
  final Object? scanned;
  final Object? calculated;
  final bool checked;
  final ValueChanged<String> onChanged;
  final ValueChanged<bool> onChecked;

  @override
  Widget build(BuildContext context) => DiagonalRow(
    variant: DiagonalRowVariant.row,
    padding: _editLinePadding,
    child: Row(
      children: [
        Expanded(
          flex: 5,
          child: Text(
            scanReviewFieldLabel(field),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _body(AppType.bodySize, weight: AppType.semiBold),
          ),
        ),
        Expanded(
          flex: 4,
          child: Text(
            '이전 ${scanReviewValueText(field, current)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _body(AppType.bodySmallSize, color: _muted),
          ),
        ),
        SizedBox(
          width: 110,
          child: TextFormField(
            key: ValueKey('scan-review-field-$field'),
            initialValue: '${scanned ?? ''}',
            onChanged: onChanged,
            style: _body(AppType.bodySize, weight: AppType.bold),
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          flex: 4,
          child: Text(
            '계산 ${calculated ?? '—'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _body(AppType.bodySmallSize, color: _muted),
          ),
        ),
        SkewToggleChip(
          key: ValueKey('scan-review-confirm-$field'),
          label: '화면 확인',
          selected: checked,
          onChanged: onChecked,
        ),
      ],
    ),
  );
}

/// 다른 복장 인연 랭크 입력 줄(FD-152: 해당 학생 S3에 입력 줄). X2AC: 보유 여부와 무관하게 다른 복장마다 한 줄 — 랭크 칸
/// (1~100) + '보유하지 않음' 토글(`화면 확인`과 같은 kit 토글). 토글을 켜면 칸은 비활성 · 빈 표시다(칸 상태를 새로 만든다).
class _AlternateRankLine extends StatelessWidget {
  const _AlternateRankLine({
    required this.candidateId,
    required this.schaledbId,
    required this.name,
    required this.value,
    required this.unowned,
    required this.onChanged,
    required this.onUnownedChanged,
  });

  final String candidateId;
  final Object? schaledbId;
  final String name;
  final String value;
  final bool unowned;
  final ValueChanged<String> onChanged;
  final ValueChanged<bool> onUnownedChanged;

  @override
  Widget build(BuildContext context) => DiagonalRow(
    variant: DiagonalRowVariant.row,
    padding: _editLinePadding,
    child: Row(
      children: [
        Expanded(
          child: Text(
            '$name · 다른 복장 인연 랭크',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _body(AppType.bodySize, weight: AppType.semiBold),
          ),
        ),
        SizedBox(
          width: 150,
          child: KeyedSubtree(
            key: ValueKey(
              'scan-review-alt-rank-state-$candidateId-$schaledbId-$unowned',
            ),
            child: TextFormField(
              key: ValueKey('scan-review-alt-rank-$candidateId-$schaledbId'),
              initialValue: unowned ? '' : value,
              enabled: !unowned,
              keyboardType: TextInputType.number,
              onChanged: onChanged,
              style: _body(AppType.bodySize, weight: AppType.bold),
              decoration: const InputDecoration(
                isDense: true,
                hintText: '인연 랭크 1~100',
                hintMaxLines: 1,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 6,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SkewToggleChip(
          key: ValueKey('scan-review-alt-unowned-$candidateId-$schaledbId'),
          label: '보유하지 않음',
          selected: unowned,
          onChanged: onUnownedChanged,
        ),
      ],
    ),
  );
}

/// 폴백 캡처 카드(FD-145): crop(있을 때만, 없으면 빗금 '—') · 확정할 값 · 재검증 · 화면 확인 · 계산 줄 · 자동 판독 ·
/// 이전 확정값 · 계산 역산('—' — 공개 역산값 없음, FB-10 고정 선언).
class _FallbackCard extends StatelessWidget {
  const _FallbackCard({
    required this.entry,
    required this.evidence,
    required this.board,
    required this.current,
    required this.busy,
  });

  final ScanReviewEntry entry;
  final ScannerFieldEvidence evidence;
  final _ScanStudentReviewBoardState board;
  final Map<String, dynamic>? current;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final candidate = entry.candidate;
    final field =
        scanReviewEvidenceValueField(evidence.field) ?? evidence.field;
    final label = scanReviewFieldLabel(field);
    final part = field == 'weapon_star' ? '전용무기 성급 부분' : '전용무기 숫자 부분';
    final bytes = _cropBytes(evidence);
    final draft = board._drafts[candidate.id];
    final value = scanReviewValueText(
      field,
      (draft ?? scanStudentValues(candidate))[field],
    );
    final confidence = evidence.confidence;
    final previous = current?[field];
    final attack = scanReviewAttackLine(entry);
    final checked = board._checked[candidate.id]?.contains(field) ?? false;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 256,
          child: ClipRRect(
            borderRadius: const BorderRadius.all(Radius.circular(6)),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (bytes != null)
                  Image.memory(
                    bytes,
                    key: const ValueKey('scan-review-fallback-crop'),
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.none,
                    errorBuilder: (_, _, _) => const HatchBox(),
                  )
                else
                  const HatchBox(key: ValueKey('scan-review-fallback-none')),
                const Positioned(
                  left: 8,
                  top: 8,
                  child: BaChip(label: '폴백 캡처', tone: AppTones.gray),
                ),
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 8,
                  child: Text(
                    bytes == null ? '—' : part,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _body(AppType.bodySmallSize, color: _muted),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$label · 확정할 값',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _body(AppType.bodySmallSize, color: _muted),
              ),
              Row(
                children: [
                  Container(
                    height: 42,
                    constraints: const BoxConstraints(minWidth: 96),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.centerLeft,
                    decoration: const BoxDecoration(
                      color: Color.fromRGBO(14, 21, 31, 0.8),
                      borderRadius: BorderRadius.all(Radius.circular(6)),
                    ),
                    child: Text(
                      value,
                      key: const ValueKey('scan-review-fallback-value'),
                      maxLines: 1,
                      style: _body(
                        AppType.headlineSize,
                        weight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TonalButton(
                    key: const ValueKey('scan-review-fallback-revalidate'),
                    label: '재검증',
                    height: 42,
                    onPressed: busy ? null : () => board._revalidate(entry),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: SkewToggleChip(
                      key: const ValueKey('scan-review-fallback-confirm'),
                      label: '화면 확인',
                      selected: checked,
                      onChanged: busy
                          ? null
                          : (value) => board._confirm(candidate, field, value),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Icon(
                    attack?.matched ?? false
                        ? Icons.check_circle_outline
                        : Icons.help_outline,
                    size: 14,
                    color: attack?.matched ?? false ? _okIcon : _muted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      attack?.text ?? '계산 공격력 —',
                      key: const ValueKey('scan-review-fallback-attack'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _body(AppType.popoverBodySize),
                    ),
                  ),
                ],
              ),
              Text(
                '자동 판독 $value · 신뢰도 '
                '${confidence == null ? '—' : confidence.toStringAsFixed(2)}\n'
                '${previous == null ? '이전 확정값 없음' : '이전 확정값 ${scanReviewValueText(field, previous)}'}'
                ' · 계산 역산 —',
                key: const ValueKey('scan-review-fallback-detail'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: _body(
                  AppType.captionPlusSize,
                  color: _muted,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 상태 줄: 이 학생 오류(빨강) > 이 학생 한 명 적용 결과 > 보드 알림. X2AB: 확인 필요 행이면 아래 줄에 주 버튼이 꺼진 이유.
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.board, required this.entry});

  final _ScanStudentReviewBoardState board;
  final ScanReviewEntry entry;

  @override
  Widget build(BuildContext context) {
    final id = entry.id;
    final error =
        board._localErrors[id] ??
        board._applyErrors[id] ??
        board.widget.candidateErrors[id];
    final outcome = board._outcome;
    final progress = board._progress;
    final String? text;
    var color = _muted;
    if (error != null) {
      text = error;
      color = AppColors.danger;
    } else if (progress != null && !progress.bulk) {
      text = '적용 중 · ${progress.done} / ${progress.total}명';
    } else if (outcome != null && !outcome.bulk) {
      text = outcome.text;
      if (outcome.stopped) color = AppColors.danger;
    } else {
      text = board._notice;
    }
    // X2AB: 확인 필요 행이면 주 버튼이 꺼진 이유를 이 자리 아래 줄(버튼 줄 · 주 버튼 바로 위)에 한 줄로 둔다. 그때 상태 글자는
    // 한 줄이다.
    final revalidated = board._revalidatedNow(entry);
    final reason = scanReviewApplyBlockedReason(
      entry,
      revalidated: revalidated,
    );
    // R-68: 다른 복장 인연으로 막힌 행은 상태 줄이 비어 있으면 '왜' 한 줄을 둔다(오류 · 결과 · 알림이 먼저).
    final shown = (text == null || text.isEmpty)
        ? scanReviewApplyBlockedWhy(entry, revalidated: revalidated)
        : text;
    final status = Text(
      shown ?? '',
      key: const ValueKey('scan-review-status'),
      maxLines: reason == null ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      style: _body(AppType.popoverBodySize, color: color, height: 1.35),
    );
    if (reason == null) {
      return Align(alignment: Alignment.centerLeft, child: status);
    }
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        status,
        Text(
          reason,
          key: const ValueKey('scan-review-apply-reason'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _body(AppType.popoverBodySize, color: _muted, height: 1.35),
        ),
      ],
    );
  }
}

/// `.plain` 버튼 줄: `보류 · 폐기 · 다음`, 고치는 중이면 `재검증 · 취소 · 폐기`. SC1: 보류 · 재검증 · 취소는 평행사변형(C10),
/// 폐기 · 다음은 우측 트림(왼쪽 변 `/` · 오른쪽 변 수직, C11)이다([_ShapedButton]).
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.editing,
    required this.busy,
    required this.hasNext,
    required this.onHold,
    required this.onDiscard,
    required this.onNext,
    required this.onRevalidate,
    required this.onCancelEdit,
    this.discardLockReason,
  });

  final bool editing;
  final bool busy;
  final bool hasNext;
  final VoidCallback onHold;
  final VoidCallback onDiscard;
  final VoidCallback onNext;
  final VoidCallback onRevalidate;
  final VoidCallback onCancelEdit;

  /// X2S: 검토 대기에 저장된 후보면 폐기를 끄고 이 이유를 툴팁으로 보인다.
  final String? discardLockReason;

  @override
  Widget build(BuildContext context) {
    final lockReason = discardLockReason;
    final button = _ShapedButton(
      buttonKey: const ValueKey('scan-review-discard'),
      label: '폐기',
      shape: DiagonalRowVariant.trimRight,
      variant: TonalButtonVariant.danger,
      onPressed: busy || lockReason != null ? null : onDiscard,
    );
    final Widget discard = lockReason == null
        ? button
        : Tooltip(
            key: const ValueKey('scan-review-discard-tip'),
            message: lockReason,
            child: button,
          );
    return Padding(
      padding: const EdgeInsets.only(left: 20.1, right: 14),
      child: Row(
        children: editing
            ? [
                _ShapedButton(
                  buttonKey: const ValueKey('scan-review-revalidate'),
                  label: '재검증',
                  shape: DiagonalRowVariant.row,
                  onPressed: busy ? null : onRevalidate,
                ),
                const SizedBox(width: 8),
                _ShapedButton(
                  buttonKey: const ValueKey('scan-review-edit-cancel'),
                  label: '취소',
                  shape: DiagonalRowVariant.row,
                  variant: TonalButtonVariant.ghost,
                  onPressed: busy ? null : onCancelEdit,
                ),
                const Spacer(),
                discard,
              ]
            : [
                _ShapedButton(
                  buttonKey: const ValueKey('scan-review-detail-hold'),
                  label: '보류',
                  shape: DiagonalRowVariant.row,
                  variant: TonalButtonVariant.ghost,
                  onPressed: busy ? null : onHold,
                ),
                const SizedBox(width: 8),
                discard,
                const Spacer(),
                _ShapedButton(
                  buttonKey: const ValueKey('scan-review-next'),
                  label: '다음',
                  shape: DiagonalRowVariant.trimRight,
                  onPressed: hasNext ? onNext : null,
                ),
              ],
      ),
    );
  }
}

/// SC1 C10 · C11: 상세 아래 버튼. 모양은 키트 사선 행 path([diagonalRowPath]) — 평행사변형([DiagonalRowVariant.row], 두 변
/// `/`) 또는 우측 트림([DiagonalRowVariant.trimRight], 왼쪽 변 `/` · 오른쪽 변 수직). 바탕 · hover · 글자색은 tonal 변형
/// 그대로이고, 누르기 · hover 영역은 그 모양이다(키트 [KitPressable] + [DiagonalRowClipper]). key는 [KitPressable]에 붙는다.
class _ShapedButton extends StatelessWidget {
  const _ShapedButton({
    required this.buttonKey,
    required this.label,
    required this.shape,
    required this.onPressed,
    this.variant = TonalButtonVariant.normal,
  });

  static const height = 34.0;

  final Key buttonKey;
  final String label;
  final DiagonalRowVariant shape;
  final VoidCallback? onPressed;
  final TonalButtonVariant variant;

  @override
  Widget build(BuildContext context) {
    final colors = TonalButtonColors.of(variant);
    final button = SizedBox(
      height: height,
      child: ClipPath(
        clipper: DiagonalRowClipper(shape, radius: AppRadii.skew),
        child: KitPressable(
          key: buttonKey,
          onPressed: onPressed,
          semanticLabel: label,
          builder: (context, state) => CustomPaint(
            painter: _ShapedButtonPainter(
              shape: shape,
              fill: state.hovered ? colors.hoverFill : colors.fill,
              focused: state.focused,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: diagonalCutDepth(height) + 12,
              ),
              child: Align(
                widthFactor: 1,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body(
                    AppType.bodySize,
                    weight: AppType.semiBold,
                    color: colors.foreground,
                    height: 1.2,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return onPressed == null
        ? Opacity(opacity: kitDisabledOpacity, child: button)
        : button;
  }
}

class _ShapedButtonPainter extends CustomPainter {
  const _ShapedButtonPainter({
    required this.shape,
    required this.fill,
    required this.focused,
  });

  final DiagonalRowVariant shape;
  final Color fill;
  final bool focused;

  @override
  void paint(Canvas canvas, Size size) {
    final path = diagonalRowPath(size, shape, radius: AppRadii.skew);
    canvas.drawPath(path, Paint()..color = fill);
    if (focused) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = kitFocusColor,
      );
    }
  }

  @override
  bool? hitTest(Offset position) => false;

  @override
  bool shouldRepaint(_ShapedButtonPainter oldDelegate) =>
      oldDelegate.shape != shape ||
      oldDelegate.fill != fill ||
      oldDelegate.focused != focused;
}

/// 주 버튼(시안 `.btn.pri` 777.5×58: `노아 3건 적용` / 부제). 모양은 왼쪽 변 80° · 오른쪽 변 수직이라 키트 [RailButton] 우측
/// 트림(왼쪽 변 `/`, SC1 C6 — 예전에는 rail을 좌우로 뒤집어 `\`였다)의 바탕만 쓰고 글자는 위에 올린다(스캔 탭 오른쪽 버튼과
/// 같은 방식).
class _ApplyButton extends StatelessWidget {
  const _ApplyButton({
    required this.title,
    required this.subtitle,
    required this.onPressed,
  });

  final String title;
  final String subtitle;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final label = Padding(
      padding: EdgeInsets.only(
        left: diagonalCutDepth(ScanReviewMetrics.applyHeight) + 12,
        right: 14,
      ),
      child: Row(
        children: [
          const Icon(Icons.check_rounded, size: 18, color: AppColors.onAccent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  key: const ValueKey('scan-review-apply-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body(
                    AppType.titleSmallSize,
                    weight: AppType.bold,
                    color: AppColors.onAccent,
                    height: 1.2,
                  ),
                ),
                Text(
                  subtitle,
                  key: const ValueKey('scan-review-apply-subtitle'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body(
                    AppType.captionPlusSize,
                    color: AppColors.onAccent.withValues(alpha: 0.8),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        RailButton(
          key: const ValueKey('scan-review-apply'),
          variant: RailButtonVariant.primary,
          shape: DiagonalRowVariant.trimRight,
          height: ScanReviewMetrics.applyHeight,
          semanticLabel: '$title · $subtitle',
          onPressed: onPressed,
          child: const SizedBox.shrink(),
        ),
        IgnorePointer(
          child: ExcludeSemantics(
            child: onPressed == null
                ? Opacity(opacity: kitDisabledOpacity, child: label)
                : label,
          ),
        ),
      ],
    );
  }
}
