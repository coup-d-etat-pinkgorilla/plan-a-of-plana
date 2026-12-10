// 아이템 결과 검토 보드(FE8-g5a, 시안 Scan-Item-Review, I-scan §7, FD-146 · FD-153 · FD-147).
//
// - 가운데 칸 목록(S2): 제목 `아이템 스캔 결과 검토` + (i) + 종류 탭(2종 이상, FE8-g3 칩과 같은 말) + 범위 칩, 분류 버튼 4개
//   (전체 / 확인 필요 / 바뀐 수량 / 그대로), 종류 · 티어별 소제목 + 칸 타일(바뀜 `96 → 112 +16` · 흐린 그대로 · 호박 테두리
//   확인 필요 · 빗금 읽지 못함 · `?` 미식별), 범례, 주 버튼 `승인한 n칸 인벤토리에 적용`(FD-146 부분 적용 — 종류 순차
//   review(승인 칸 subset) → commit, 반환 revision으로 다음을 잇고 실패하면 그 종류에서 멈춰 나머지를 둔다). SEV1: 완료가
//   아닌 종류는 적용 대상에서 빠진다([scanItemKindApplicable] — 부제에 알리고, 범위 안에 완료 종류 칸이 없으면 꺼진 버튼의
//   부제가 이유 한 줄이다). R-41 F9: 주 버튼 옆 `읽힌 줄 모두 승인`은 목록 자리에 확인 단계(`n줄을 승인합니다 — 달라진 m줄`,
//   저장값과 달라진 줄을 위에 이전 → 이번 값 · 수량 조각 그림으로)를 열고, 확인하면 읽힌 줄을 승인만 한다(저장은 주 버튼).
// - 오른쪽 검사기(S3): 머리 `기술 노트 · 밀레니엄 (최상급)` + 칸 칩, 아이콘 · 위치, `이전 확정값` · `자동 판독`(근거의 신뢰도 ·
//   note만), `승인할 수량`(직접 입력 + −/+), `이 아이템을 쓰는 곳`(넘겨받은 계획 필요량이 있을 때만), 근거 줄, `이 칸 건너뛰기 ·
//   다음 확인 필요`, 주 버튼 `n로 승인`. 미식별 칸은 기존 `ScanInventoryIdentityReview`를 그 자리에 그대로 마운트한다(FD-153).
// 보드는 서비스를 모른다. 바깥 일은 [ScanItemReviewBoardActions]로 받고(연결은 FE8-g5b), 종류 · 후보 · 인벤토리 · revision은
// 위젯 인자로 받는다. 배치는 [scanItemReviewStudioDocument] 섹션 path와 [ScanItemReviewMetrics](시안 좌표)에서 계산한다.
// 보드는 스캔 탭 콘텐츠 영역 전체(헤더 아래, 기준 2560×1208)를 받는다. 왼쪽 레일은 스캔 탭이 그린다.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme.dart';
import '../../../services/app_service.dart';
import '../../../services/repository_service.dart';
import '../../../services/scanner_service.dart';
import '../../geometry/diagonal_geometry.dart';
import '../../kit/ba_chip.dart';
import '../../kit/buttons.dart';
import '../../kit/diagonal_row.dart';
import '../../kit/diagonal_scroll_viewport.dart';
import '../../kit/diagonal_scrollbar.dart' show DiagonalScrollbar;
import '../../kit/hatch.dart';
import '../../kit/info_popover.dart';
import '../../kit/item_icon_tile.dart';
import '../../kit/kit_pressable.dart';
import '../../kit/section_frame.dart';
import '../../kit/section_morph.dart' show sectionCanvasElementPolygon;
import '../../kit/titles.dart';
import '../../models/planning_resource_assets.dart';
import '../../studio/scan_item_review_studio_layout.dart';
import '../../widgets/scan_inventory_identity_review.dart';
import '../report/scan_report_band.dart';
import '../scan_header_progress.dart' show scanCandidateKey;
import '../scan_section_motion.dart';
import '../../tutorial/tutorial_script.dart';
import '../../tutorial_targets/tutorial_hooks.dart';
import 'scan_item_review_actions.dart';
import 'scan_item_review_bulk_logic.dart';
import 'scan_item_review_logic.dart';

export 'scan_item_review_actions.dart';
export 'scan_item_review_bulk_logic.dart';
export 'scan_item_review_logic.dart';

part 'scan_item_review_analyzing_section.dart';
part 'scan_item_review_bulk_section.dart';
part 'scan_item_review_inspector_section.dart';
part 'scan_item_review_list_section.dart';

const _muted = AppColors.textMuted;

/// ㉖(CM 12-10 01:30 · 사용자 0.99.3 실기): 보드 제목. 장비만 검토하면 `장비 스캔 결과 검토`, 그 밖(다른 종류 · 섞임)은
/// `아이템 스캔 결과 검토`다.
String scanItemReviewTitle(List<ScanItemReviewKind> kinds) =>
    kinds.isNotEmpty &&
        kinds.every((kind) => kind.profile == InventoryScanProfile.equipment)
    ? '장비 스캔 결과 검토'
    : '아이템 스캔 결과 검토';

/// 시안 글자색: `+n` `#7fe3bd`, 확인 필요 숫자 · `읽지 못함` `#ffd08a`.
const _plus = Color(0xff7fe3bd);
const _warnText = Color(0xffffd08a);

/// 칸 타일 바탕(시안 `rgba(16,24,35,.6)`, 고르면 `rgba(242,179,239,.14)`).
const _tileFill = Color.fromRGBO(16, 24, 35, 0.6);
const _tileSelectedFill = Color.fromRGBO(242, 179, 239, 0.14);

/// 확인 필요 테두리(시안 inset 1.5px `rgba(255,198,109,.8)`).
const _reviewBorder = Color.fromRGBO(255, 198, 109, 0.8);

/// 검사기 수량 상자 바탕(시안 `rgba(14,21,31,.8)`).
const _valueFill = Color.fromRGBO(14, 21, 31, 0.8);

/// 읽지 못한 칸 빗금(시안 `repeating-linear-gradient(135deg, rgba(158,176,194,.22) 0 3px …)`).
const _unreadHatch = HatchStyle(
  background: Color.fromRGBO(158, 176, 194, 0.06),
  line: Color.fromRGBO(158, 176, 194, 0.22),
  lineWidth: 3,
  spacing: 6,
  angleDegrees: 45,
);

TextStyle _body(
  double size, {
  FontWeight weight = AppType.regular,
  Color color = AppColors.text,
  double height = 1.25,
}) => TextStyle(
  fontFamily: AppFonts.body,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: size,
  height: height,
  fontWeight: weight,
  color: color,
);

/// 두 꼭짓점 [a] → [b] 변 위 [y]의 x.
double _edgeX(Offset a, Offset b, double y) {
  final span = b.dy - a.dy;
  if (span == 0) return a.dx;
  final t = ((y - a.dy) / span).clamp(0.0, 1.0).toDouble();
  return a.dx + (b.dx - a.dx) * t;
}

List<Offset> _polygon(Size size, String id) =>
    sectionCanvasElementPolygon(size, scanItemReviewSection(id));

/// 미식별 슬롯 열쇠(`<후보 열쇠>:<slot>`). [ScanItemReviewBoard.identityBusy] · `identityErrors` · `identitySkipped`가 쓴다.
String scanItemSlotKey(ScannerCandidate candidate, int slot) =>
    '${scanCandidateKey(candidate)}:$slot';

/// 아이템 결과 검토 보드.
class ScanItemReviewBoard extends StatefulWidget {
  const ScanItemReviewBoard({
    super.key,
    required this.kinds,
    required this.currentInventory,
    required this.catalog,
    required this.repositoryRevision,
    required this.actions,
    this.onReadDetail,
    this.onLoadQuantityCrop,
    this.unresolvedSlots = const {},
    this.identityBusy = const {},
    this.identityErrors = const {},
    this.identitySkipped = const {},
    this.candidateErrors = const {},
    this.planRequired = const {},
    this.lastScanLabels = const {},
    this.timeLabel,
    this.initialFilter = ScanItemFilter.all,
    this.initialKind,
    this.reportBand,
    this.reportAction,
  });

  /// 큐 종류(칸 순서). 종류마다 후보는 (session, generation, candidate) 열쇠로 따로 둔다.
  final List<ScanItemReviewKind> kinds;

  /// 지금 저장된 인벤토리(이전값). 없으면 이전값은 모두 '—'.
  final RepositoryInventoryState? currentInventory;
  final List<InventoryCatalogEntry> catalog;
  final Future<String> Function(
    ScannerCandidate,
    ScannerUnresolvedSlot,
    ScannerDetailReadToken,
  )?
  onReadDetail;

  /// B-3①(R-32, XB 확정 2026-11-25): 식별된 줄의 수량 조각 그림(`scanner.review.quantity_crop`). 검사기에서 고른 식별된
  /// 칸(`observed_slot`이 있는 줄)만 지연 요청해 `자동 판독` 줄 옆에 보인다. null이면 조각 자리가 없다.
  final Future<ScannerQuantityCrop> Function(
    ScannerCandidate candidate,
    int observedSlot,
  )?
  onLoadQuantityCrop;

  /// 지금 repository revision. null이면 적용할 수 없다(버튼 꺼짐).
  final int? repositoryRevision;
  final ScanItemReviewBoardActions actions;

  /// 후보 열쇠([scanCandidateKey]) → 미식별 슬롯(`scanner.review.unresolved_slots`).
  final Map<String, List<ScannerUnresolvedSlot>> unresolvedSlots;

  /// 슬롯 열쇠([scanItemSlotKey]) 단위의 지정 중 · 오류 · 건너뜀(지금 컨트롤러 값 그대로).
  final Set<String> identityBusy;
  final Map<String, String> identityErrors;
  final Set<String> identitySkipped;

  /// 후보 열쇠 → 바깥이 기록한 오류(미식별 슬롯 읽기 실패 등).
  final Map<String, String> candidateErrors;

  /// resource key → 활성 계획 필요량(검사기 `이 아이템을 쓰는 곳`). 없으면 '—'.
  final Map<String, int> planRequired;

  /// resource key → 마지막 스캔 글자(`3일 전 스캔`, FD-147 — 바깥이 이력에서 만든다). 없으면 '—'.
  final Map<String, String> lastScanLabels;

  /// 범위 칩 시각(`방금`). 모르면 '—'.
  final String? timeLabel;
  final ScanItemFilter initialFilter;

  /// 처음 고른 종류. null이면 모든 종류.
  final InventoryScanProfile? initialKind;

  /// X5U 신고 띠(시안 Scan-Report-Band). 있으면 가운데 목록 위에 두고 제목 · 분류 · 목록을 [scanReportBandShift] 내린다
  /// (목록 아래 끝 · 범례 · 적용 버튼은 그대로). null이면 배치는 그대로다.
  final Widget? reportBand;

  /// X5U 머리 `스캔 문제 신고` 버튼(제목 줄 범위 칩 앞). null이면 없다.
  final Widget? reportAction;

  @override
  State<ScanItemReviewBoard> createState() => _ScanItemReviewBoardState();
}

/// 순차 적용 진행.
class _ApplyProgress {
  const _ApplyProgress({required this.total, required this.done});

  final int total;
  final int done;
}

/// 마지막 부분 적용 결과(주 버튼 옆 글자).
class _ApplyOutcome {
  const _ApplyOutcome({
    required this.applied,
    required this.cells,
    required this.remaining,
    this.failedKind,
    this.error,
  });

  /// 적용한 종류 수 · 칸 수.
  final int applied;
  final int cells;

  /// 남긴 종류 수(멈춘 종류 포함).
  final int remaining;
  final String? failedKind;
  final String? error;

  bool get stopped => failedKind != null;

  String get text => stopped
      ? '$failedKind에서 멈췄습니다: $error · 적용 $applied종류 · 남은 $remaining종류는 그대로 둡니다'
      : '$applied종류 · $cells칸을 적용했습니다';
}

/// 목록 묶음 하나(소제목 + 칸) 또는 결과가 없는 종류.
sealed class _Section {
  const _Section(this.kind);

  final ScanItemReviewKind kind;
}

class _GroupSection extends _Section {
  const _GroupSection(
    super.kind, {
    required this.title,
    required this.cells,
    this.note,
    this.toggles = false,
    this.unidentified = false,
  });

  final String title;
  final List<ScanItemCell> cells;

  /// 소제목 옆 흐린 글자(접은 아래 티어 요약 · `접기`).
  final String? note;

  /// [note]를 누르면 그 종류의 아래 티어를 펼치거나 접는다.
  final bool toggles;

  /// R-89 ③: 품목을 가리지 못한 칸 묶음(종류마다 맨 앞).
  final bool unidentified;
}

class _EmptySection extends _Section {
  const _EmptySection(super.kind, this.chip, {this.note});

  final (String, AppTone) chip;

  /// 소제목 옆 흐린 글자. null이면 `검토할 칸이 없습니다`.
  final String? note;
}

/// R-30 `이번 스캔에서 안 보인 품목` 묶음(종류 그리드 아래, 그리드 칸이 아니다).
class _AbsenceSection extends _Section {
  const _AbsenceSection(
    super.kind, {
    required this.rows,
    required this.collapsed,
    required this.collapsible,
    this.withheld,
  });

  final List<ScanItemAbsence> rows;

  /// 접은 채("n개 품목" 한 줄)다.
  final bool collapsed;

  /// 줄이 많아 접고 펼 수 있다.
  final bool collapsible;

  /// 미관측 0 제안을 하지 않은 이유 한 줄(줄이 없을 때만).
  final String? withheld;
}

/// 한 번 그릴 때의 목록 상태.
class _BoardView {
  _BoardView({
    required this.scopeKinds,
    required this.cellsByKind,
    required this.sections,
    required this.selected,
    required this.chips,
    this.absencesByKind = const {},
  });

  final List<ScanItemReviewKind> scopeKinds;

  /// 종류(wire) → 적용하지 않은 후보의 칸(분류 전).
  final Map<String, List<ScanItemCell>> cellsByKind;

  /// R-30 종류(wire) → 적용하지 않은 후보의 미관측 줄(칸이 아니다 — 분류 숫자 · 기본 승인에 들지 않는다).
  final Map<String, List<ScanItemAbsence>> absencesByKind;
  final List<_Section> sections;
  final ScanItemCell? selected;

  /// 종류(wire) → 칩.
  final Map<String, (String, AppTone)> chips;

  late final List<ScanItemCell> scopeCells = [
    for (final kind in scopeKinds) ...?cellsByKind[kind.profile.wireName],
  ];

  late final Map<ScanItemFilter, int> counts = {
    ...scanItemCounts(scopeCells),
    ScanItemFilter.thousands: scanItemThousandsCount(scopeCells),
  };

  /// 목록에 보이는 칸 순서(`다음 확인 필요`).
  late final List<ScanItemCell> visibleCells = [
    for (final section in sections)
      if (section is _GroupSection) ...section.cells,
  ];
}

/// 보드가 부르는 actions: 부분 승인 review가 만든 revision을 기억한다(그 revision의 줄인 payload로 칸을 다시 만들지 않게).
class _RecordingActions implements ScanItemReviewBoardActions {
  _RecordingActions(this._inner, this._onSubset);

  final ScanItemReviewBoardActions _inner;
  final void Function(ScannerCandidate approved) _onSubset;

  @override
  Future<ScannerCandidate> approveSubset(
    ScannerCandidate candidate,
    Map<String, dynamic> candidatePayload,
  ) async {
    final approved = await _inner.approveSubset(candidate, candidatePayload);
    _onSubset(approved);
    return approved;
  }

  @override
  Future<int> commit(
    ScannerCandidate approved, {
    required int expectedRepositoryRevision,
  }) => _inner.commit(
    approved,
    expectedRepositoryRevision: expectedRepositoryRevision,
  );

  @override
  Future<void> assignIdentity(
    ScannerCandidate candidate,
    ScannerUnresolvedSlot slot,
    String identity,
    bool persist,
  ) => _inner.assignIdentity(candidate, slot, identity, persist);

  @override
  Future<void> skipIdentity(
    ScannerCandidate candidate,
    ScannerUnresolvedSlot slot,
  ) => _inner.skipIdentity(candidate, slot);
}

class _ScanItemReviewBoardState extends State<ScanItemReviewBoard> {
  late ScanItemFilter _filter = widget.initialFilter;
  late InventoryScanProfile? _kind = _validKind(widget.initialKind);
  String? _selectedId;

  /// 칸 id → 직접 고친 수량 · 승인 여부(기본값과 다를 때만).
  final Map<String, int> _drafts = {};
  final Map<String, bool> _approval = {};

  /// 칸 id → K 줄 선택(QPV1F, [_drafts]와 같은 수명). 고르지 않았으면 없다.
  final Map<String, ScanItemThousandsChoice> _choices = {};

  /// 아래 티어를 펼친 종류(wire).
  final Set<String> _expanded = {};

  /// R-30: 확인 상자를 켠 미관측 줄 id(기본 해제 — 켠 줄만 승인 payload에 든다).
  final Set<String> _absenceConfirmed = {};

  /// R-30: 접힌 채 시작한 미관측 묶음 중 펼친 종류(wire).
  final Set<String> _absenceExpanded = {};

  /// 후보 열쇠 → 칸을 만들 후보(부분 승인 review가 줄인 payload가 아닌 마지막 revision).
  final Map<String, ScannerCandidate> _base = {};

  /// 후보 열쇠 → 이 보드의 부분 승인 review가 만든 revision.
  final Map<String, int> _subsetRevision = {};

  /// 이 보드가 적용에 성공한 후보 열쇠(바깥 목록에서 빠질 때까지 숨긴다).
  final Set<String> _applied = {};

  /// 후보 열쇠 → 이 보드가 기록한 적용 실패.
  final Map<String, String> _applyErrors = {};

  /// B-3①: 수량 조각 요청([_cropKey] → 요청, 열쇠마다 한 번만 보낸다). 후보가 빠지거나 revision이 바뀌면 지운다.
  final Map<String, Future<ScannerQuantityCrop>> _crops = {};

  /// R-92(사용자 12-03 22:46 — 첫 칸만 조각 그림이 안 나온다): 실패한 조각 요청 열쇠 → 실패 수. 보드가 처음 그려질 때 저절로
  /// 고른 첫 칸의 요청이 실패하면 그 실패가 [_crops]에 남아 다시 보내지 않았다. 이제 실패하면 한 번은 [_cropRetryDelay] 뒤
  /// 저절로 다시 보내고, 그 뒤로는 칸을 다시 고르면([_select]) 다시 보낸다.
  final Map<String, int> _cropFailures = {};

  /// R-92: 저절로 다시 보내기를 기다리는 타이머(보드가 사라지면 끈다).
  final Set<Timer> _cropRetryTimers = {};

  /// R-92: 실패한 조각 요청을 저절로 다시 보내기까지 기다리는 시간.
  static const _cropRetryDelay = Duration(milliseconds: 800);

  /// R-41 F9: 일괄 승인 확인 단계를 열었다(목록 자리에 그린다).
  bool _bulkConfirming = false;

  /// R-41 F9: 확인 단계를 열면 `n줄 승인` 단추에 초점을 준다(Enter · Space로 확인, Esc로 닫기).
  final FocusNode _bulkConfirmFocus = FocusNode(
    debugLabel: 'scan-item-bulk-confirm',
  );

  /// R-45(나): 일괄 승인으로 순서로 채운 칸을 지정하는 중(진행). 아니면 null.
  _ApplyProgress? _proposalProgress;

  /// 마지막 commit 응답 revision(바깥 revision이 따라오기 전에 다음 적용이 쓴다).
  int? _chainRevision;
  _ApplyProgress? _progress;
  _ApplyOutcome? _outcome;
  String? _notice;

  late final Map<String, InventoryCatalogEntry> _catalogByKey = _indexCatalog(
    widget.catalog,
  );

  @override
  void initState() {
    super.initState();
    _syncBases();
  }

  @override
  void dispose() {
    for (final timer in _cropRetryTimers) {
      timer.cancel();
    }
    _cropRetryTimers.clear();
    _bulkConfirmFocus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ScanItemReviewBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.catalog, widget.catalog)) {
      _catalogByKey
        ..clear()
        ..addAll(_indexCatalog(widget.catalog));
    }
    if (_kind != null && _validKind(_kind) == null) _kind = null;
    _syncBases();
    final keys = {
      for (final kind in widget.kinds)
        for (final candidate in kind.candidates) scanCandidateKey(candidate),
    };
    for (final state in <Map<String, Object?>>[
      _base,
      _subsetRevision,
      _applyErrors,
    ]) {
      state.removeWhere((key, _) => !keys.contains(key));
    }
    _applied.removeWhere((key) => !keys.contains(key));
    bool live(String cellId) => keys.any((key) => cellId.startsWith('$key#'));
    _drafts.removeWhere((id, _) => !live(id));
    _approval.removeWhere((id, _) => !live(id));
    _choices.removeWhere((id, _) => !live(id));
    _absenceConfirmed.removeWhere((id) => !live(id));
    // B-3①: 지금 후보 · revision의 조각 요청만 남긴다(바뀐 revision의 응답은 쓰지 않는다).
    final cropPrefixes = {
      for (final kind in widget.kinds)
        for (final candidate in kind.candidates) _cropPrefix(candidate),
    };
    _crops.removeWhere(
      (key, _) => !cropPrefixes.any((prefix) => key.startsWith(prefix)),
    );
    _cropFailures.removeWhere(
      (key, _) => !cropPrefixes.any((prefix) => key.startsWith(prefix)),
    );
    final chain = _chainRevision;
    final revision = widget.repositoryRevision;
    if (chain != null && revision != null && revision >= chain) {
      _chainRevision = null;
    }
  }

  static Map<String, InventoryCatalogEntry> _indexCatalog(
    List<InventoryCatalogEntry> catalog,
  ) {
    final index = <String, InventoryCatalogEntry>{};
    for (final entry in catalog) {
      for (final raw in [entry.resourceKey, ?entry.itemId]) {
        index.putIfAbsent(scanItemEntryKey({'key': raw}) ?? raw, () => entry);
      }
    }
    return index;
  }

  InventoryScanProfile? _validKind(InventoryScanProfile? profile) =>
      profile != null && widget.kinds.any((kind) => kind.profile == profile)
      ? profile
      : null;

  /// 칸을 만들 후보를 맞춘다: 부분 승인 review가 만든 revision이거나 적용 중이면 앞 후보를 그대로 둔다.
  void _syncBases() {
    for (final kind in widget.kinds) {
      for (final candidate in kind.candidates) {
        final key = scanCandidateKey(candidate);
        final base = _base[key];
        if (base != null &&
            (_subsetRevision[key] == candidate.revision || _progress != null)) {
          continue;
        }
        if (base == null || base.revision != candidate.revision) {
          _base[key] = candidate;
        }
      }
    }
  }

  int? get _startRevision {
    final revision = widget.repositoryRevision;
    final chain = _chainRevision;
    if (revision == null) return chain;
    if (chain == null) return revision;
    return math.max(revision, chain);
  }

  bool get _applying => _progress != null;

  /// R-45(나): 순서로 채운 칸을 지정하는 중(적용 · 일괄 승인 단추를 끈다).
  bool get _assigningProposals => _proposalProgress != null;

  /// B-3① 조각 요청 열쇠 머리(`<후보 열쇠>@<revision>:`).
  static String _cropPrefix(ScannerCandidate candidate) =>
      '${scanCandidateKey(candidate)}@${candidate.revision}:';

  /// B-3① 조각 요청 열쇠(후보 · revision · `observed_slot`).
  static String _cropKey(ScannerCandidate candidate, int observedSlot) =>
      '${_cropPrefix(candidate)}$observedSlot';

  /// B-3①: 고른 칸의 수량 조각 요청. 조각 자리가 없으면(요청 함수 없음 · 미식별 칸) null, 요청할 칸이 없으면
  /// (`observed_slot` 없음 — 미관측 줄은 칸이 아니다) [_CropRequest.none].
  _CropRequest? _cropRequest(ScanItemCell cell) {
    final load = widget.onLoadQuantityCrop;
    if (load == null || cell.state == ScanItemCellState.unidentified) {
      return null;
    }
    final slot = cell.observedSlot;
    if (slot == null || slot < 0) return const _CropRequest.none();
    final candidate = cell.candidate;
    final key = _cropKey(candidate, slot);
    final future = _crops.putIfAbsent(key, () {
      // 보내기는 이 프레임을 그린 뒤(microtask)로 미룬다 — 요청이 build 중에 다른 알림을 내지 않게.
      final request = Future.microtask(() => load(candidate, slot));
      // 보이기 전에 화면이 바뀌어도 처리되지 않은 오류로 남지 않게 한다(보이면 FutureBuilder가 따로 받는다).
      request.ignore();
      // R-92: 실패는 기억해 두고 다시 보낼 수 있게 한다([_cropFailed]).
      request.then<void>((_) {
        if (identical(_crops[key], request)) _cropFailures.remove(key);
      }, onError: (Object _) => _cropFailed(key, request));
      return request;
    });
    return _CropRequest(
      key: key,
      future: future,
      candidateId: candidate.id,
      candidateRevision: candidate.revision,
      observedSlot: slot,
    );
  }

  /// 칸 값. K 줄은 읽은 수량을 쓰지 않고 선택으로 정한 값만 쓴다(고르기 전에는 값 없음).
  int? _value(ScanItemCell cell) =>
      _drafts[cell.id] ?? (cell.abbreviated ? null : cell.scanned);

  /// 수량 입력 · ± 버튼을 쓸 수 있는가(K 줄은 `정확한 수량 직접 입력`을 골랐을 때만).
  bool _editable(ScanItemCell cell) =>
      !cell.abbreviated || _choices[cell.id] == ScanItemThousandsChoice.manual;

  bool _approvable(ScanItemCell cell) =>
      cell.state != ScanItemCellState.unidentified && _value(cell) != null;

  bool _approved(ScanItemCell cell) =>
      _approvable(cell) && (_approval[cell.id] ?? cell.approvedByDefault);

  /// 기본 승인 칸을 건너뛰었다.
  bool _skipped(ScanItemCell cell) =>
      cell.approvedByDefault && _approvable(cell) && !_approved(cell);

  List<ScanItemCell> _cellsOf(ScanItemReviewKind kind) => [
    for (final candidate in kind.candidates)
      if (!_applied.contains(scanCandidateKey(candidate)))
        ...scanItemCellsFor(
          kind: kind,
          candidate: candidate,
          base: _base[scanCandidateKey(candidate)] ?? candidate,
          stored: _stored,
          catalogByKey: _catalogByKey,
          slots:
              widget.unresolvedSlots[scanCandidateKey(candidate)] ?? const [],
        ),
  ];

  /// R-30: 종류의 미관측 줄(적용하지 않은 후보, 칸을 만든 후보 기준).
  List<ScanItemAbsence> _absencesOf(ScanItemReviewKind kind) => [
    for (final candidate in kind.candidates)
      if (!_applied.contains(scanCandidateKey(candidate)))
        ...scanItemAbsencesFor(
          kind: kind,
          candidate: candidate,
          base: _base[scanCandidateKey(candidate)] ?? candidate,
          catalogByKey: _catalogByKey,
        ),
  ];

  /// R-30: 종류의 거절 후보(QPV1 짝 어긋남 — 칸을 그리지 않는다).
  List<ScannerCandidate> _rejectedOf(ScanItemReviewKind kind) =>
      scanItemRejectedCandidates([
        for (final candidate in kind.candidates)
          if (!_applied.contains(scanCandidateKey(candidate)))
            _base[scanCandidateKey(candidate)] ?? candidate,
      ]);

  late Map<String, int?> _stored = scanItemStoredQuantities(
    widget.currentInventory,
  );
  RepositoryInventoryState? _storedFrom;

  (String, AppTone) _chipOf(ScanItemReviewKind kind) {
    final failed = kind.candidates.any(
      (candidate) => _applyErrors.containsKey(scanCandidateKey(candidate)),
    );
    if (failed) return ('적용 실패', AppTones.danger);
    // R-30: 짝이 어긋난 후보는 표시하지 않고 종류를 확인 필요로 둔다.
    if (_rejectedOf(kind).isNotEmpty) return ('확인 필요', AppTones.warn);
    return scanItemKindChip(
      kind,
      pending: [
        for (final candidate in kind.candidates)
          if (!_applied.contains(scanCandidateKey(candidate))) candidate,
      ],
      appliedHere: kind.candidates.any(
        (candidate) => _applied.contains(scanCandidateKey(candidate)),
      ),
    );
  }

  _BoardView _view() {
    if (!identical(_storedFrom, widget.currentInventory)) {
      _storedFrom = widget.currentInventory;
      _stored = scanItemStoredQuantities(widget.currentInventory);
    }
    final kind = _kind;
    final scopeKinds = kind == null
        ? widget.kinds
        : [
            for (final item in widget.kinds)
              if (item.profile == kind) item,
          ];
    final cellsByKind = {
      for (final item in widget.kinds) item.profile.wireName: _cellsOf(item),
    };
    final chips = {
      for (final item in widget.kinds) item.profile.wireName: _chipOf(item),
    };
    final absencesByKind = {
      for (final item in widget.kinds) item.profile.wireName: _absencesOf(item),
    };
    final sections = <_Section>[];
    for (final item in scopeKinds) {
      final wire = item.profile.wireName;
      final all = cellsByKind[wire] ?? const <ScanItemCell>[];
      final absence = _absenceSection(item, absencesByKind[wire] ?? const []);
      if (all.isEmpty) {
        if (_filter == ScanItemFilter.all && absence == null) {
          sections.add(
            _EmptySection(
              item,
              chips[wire]!,
              note: _rejectedOf(item).isEmpty ? null : scanItemRejectedNote,
            ),
          );
        }
        if (absence != null) sections.add(absence);
        continue;
      }
      final cells = [
        for (final cell in all)
          if (scanItemCellInFilter(cell, _filter)) cell,
      ];
      if (cells.isEmpty) {
        if (absence != null) sections.add(absence);
        continue;
      }
      // R-89 ③: 품목을 가리지 못한 칸은 티어를 몰라 맨 뒤 '그 밖'에 섞였다 — 종류마다 맨 앞 한 묶음으로 모은다.
      final unidentified = [
        for (final cell in cells)
          if (cell.state == ScanItemCellState.unidentified) cell,
      ];
      if (unidentified.isNotEmpty) {
        sections.add(
          _GroupSection(
            item,
            title: scanItemUnidentifiedGroupTitle(item, unidentified.length),
            cells: unidentified,
            note: scanItemUnidentifiedGroupNote,
            unidentified: true,
          ),
        );
      }
      final rest = [
        for (final cell in cells)
          if (cell.state != ScanItemCellState.unidentified) cell,
      ];
      if (rest.isEmpty) {
        if (absence != null) sections.add(absence);
        continue;
      }
      final groups = scanItemTierGroups(rest);
      final top = groups.first;
      // 전체 보기에서만 아래 티어를 접는다(확인 필요 분류 칸이 있는 티어 · 티어를 모르는 칸은 늘 펼친다).
      final collapsible = _filter == ScanItemFilter.all
          ? [
              for (final group in groups.skip(1))
                if (!group.hasReview && group.tier != null) group,
            ]
          : const <ScanItemTierGroup>[];
      final expanded = _expanded.contains(wire);
      for (final group in groups) {
        if (!expanded && collapsible.contains(group)) continue;
        final first = identical(group, top);
        sections.add(
          _GroupSection(
            item,
            title: scanItemGroupTitle(item, group.tier, group.cells.length),
            cells: group.cells,
            note: first && collapsible.isNotEmpty
                ? expanded
                      ? '접기'
                      : scanItemCollapsedNote(item, collapsible)
                : null,
            toggles: first && collapsible.isNotEmpty,
          ),
        );
      }
      if (absence != null) sections.add(absence);
    }
    final visible = [
      for (final section in sections)
        if (section is _GroupSection) ...section.cells,
    ];
    ScanItemCell? selected;
    for (final cell in visible) {
      if (cell.id == _selectedId) selected = cell;
    }
    selected ??=
        visible.where((cell) => cell.reviewGroup).firstOrNull ??
        visible.firstOrNull;
    return _BoardView(
      scopeKinds: scopeKinds,
      cellsByKind: cellsByKind,
      sections: sections,
      selected: selected,
      chips: chips,
      absencesByKind: absencesByKind,
    );
  }

  /// R-30 미관측 묶음(전체 · 확인 필요 분류에서만). 줄이 없고 미충족 근거도 없으면 null.
  _AbsenceSection? _absenceSection(
    ScanItemReviewKind kind,
    List<ScanItemAbsence> rows,
  ) {
    if (_filter != ScanItemFilter.all &&
        _filter != ScanItemFilter.needsReview) {
      return null;
    }
    String? withheld;
    if (rows.isEmpty) {
      for (final candidate in kind.candidates) {
        final key = scanCandidateKey(candidate);
        if (_applied.contains(key)) continue;
        withheld ??= scanItemAbsenceWithheldNote(_base[key] ?? candidate);
      }
      if (withheld == null) return null;
    }
    final collapsible = rows.length > scanItemAbsenceCollapseThreshold;
    return _AbsenceSection(
      kind,
      rows: rows,
      collapsible: collapsible,
      collapsed:
          collapsible && !_absenceExpanded.contains(kind.profile.wireName),
      withheld: withheld,
    );
  }

  // --- 동작 ----------------------------------------------------------------------

  void _setFilter(ScanItemFilter filter) => setState(() => _filter = filter);

  void _setKind(InventoryScanProfile? kind) => setState(() => _kind = kind);

  void _select(String id) => setState(() {
    _selectedId = id;
    _dropFailedCrops();
  });

  /// R-92: 실패한 조각 요청을 잊는다(다음에 그 칸을 그리면 다시 보낸다).
  void _dropFailedCrops() {
    for (final key in _cropFailures.keys) {
      _crops.remove(key);
    }
    _cropFailures.clear();
  }

  /// R-92: 조각 요청 [request]([key])가 실패했다. 처음 실패면 잠시 뒤 한 번 저절로 다시 보낸다(그사이 같은 요청이 그대로일
  /// 때만). 두 번째부터는 남겨 두고 칸을 다시 고를 때 다시 보낸다.
  void _cropFailed(String key, Future<ScannerQuantityCrop> request) {
    if (!mounted || !identical(_crops[key], request)) return;
    final failures = (_cropFailures[key] ?? 0) + 1;
    _cropFailures[key] = failures;
    if (failures > 1) return;
    late final Timer timer;
    timer = Timer(_cropRetryDelay, () {
      _cropRetryTimers.remove(timer);
      if (!mounted || !identical(_crops[key], request)) return;
      setState(() {
        _crops.remove(key);
      });
    });
    _cropRetryTimers.add(timer);
  }

  void _toggleExpanded(String wire) => setState(() {
    if (!_expanded.remove(wire)) _expanded.add(wire);
  });

  /// R-30: 미관측 줄 확인 상자. 켠 줄만 `0`으로 승인한다(모두 승인 · 확인 필요 칸 승인 신호와 무관).
  void _setAbsenceConfirmed(ScanItemAbsence absence, bool confirmed) =>
      setState(() {
        if (confirmed) {
          _absenceConfirmed.add(absence.id);
        } else {
          _absenceConfirmed.remove(absence.id);
        }
      });

  bool _absenceChecked(ScanItemAbsence absence) =>
      _absenceConfirmed.contains(absence.id);

  void _toggleAbsenceExpanded(String wire) => setState(() {
    if (!_absenceExpanded.remove(wire)) _absenceExpanded.add(wire);
  });

  /// 직접 고친 수량. 고치면 그 칸을 승인한다(고친 값은 사용자가 확인한 값이다). null이면 고친 값을 지운다.
  void _setDraft(ScanItemCell cell, int? value) {
    final before = _uncertainAllApproved();
    setState(() {
      if (value == null || value == cell.scanned) {
        _drafts.remove(cell.id);
      } else {
        _drafts[cell.id] = value;
      }
      if (value != null) _approval[cell.id] = true;
    });
    _emitUncertainApproved(before);
  }

  void _nudge(ScanItemCell cell, int delta) {
    final value = _value(cell);
    if (value == null || !_editable(cell)) return;
    _setDraft(cell, math.max(0, value + delta));
  }

  /// K 줄 선택. 바꾸면 이전 값 · 승인(출처)을 지운다. 천 단위 값을 고르면 그 값으로 승인하고, 직접 입력은 빈 칸에서 시작한다.
  void _setThousandsChoice(ScanItemCell cell, ScanItemThousandsChoice choice) {
    if (_choices[cell.id] == choice) return;
    final before = _uncertainAllApproved();
    setState(() {
      _choices[cell.id] = choice;
      _drafts.remove(cell.id);
      _approval.remove(cell.id);
      final thousands = scanItemQuantity(cell.thousandsQuantity);
      if (choice == ScanItemThousandsChoice.thousands && thousands != null) {
        _drafts[cell.id] = thousands;
        _approval[cell.id] = true;
      }
    });
    _emitUncertainApproved(before);
  }

  void _setApproved(ScanItemCell cell, bool approved) {
    final before = _uncertainAllApproved();
    setState(() {
      // R-41 F9: 건너뛰기는 기본값과 같아도 적어 둔다(일괄 승인이 사용자가 건너뛴 줄을 덮지 않게). 승인 여부는 그대로다.
      if (approved && cell.approvedByDefault) {
        _approval.remove(cell.id);
      } else {
        _approval[cell.id] = approved;
      }
    });
    _emitUncertainApproved(before);
  }

  /// R-41 F9: 범위 안 칸의 일괄 승인 계획(단추 · 확인 단계가 같은 값을 쓴다).
  ScanItemBulkPlan _bulkPlan(_BoardView view) => scanItemBulkPlan(
    view.scopeCells,
    value: _value,
    approved: _approved,
    userSkipped: (cell) => _approval[cell.id] == false,
    // R-45(나): 사용자가 건너뛴 미식별 칸(순서로 채운 칸 포함)은 지정하지 않는다.
    proposalSkipped: (cell) => switch (cell.slot) {
      final slot? => widget.identitySkipped.contains(
        scanItemSlotKey(cell.candidate, slot.slot),
      ),
      null => false,
    },
  );

  /// R-41 F9: `읽힌 줄 모두 승인` — 바로 승인하지 않고 확인 단계를 연다.
  void _openBulkConfirm() {
    if (_applying || _assigningProposals || _bulkConfirming) return;
    setState(() => _bulkConfirming = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _bulkConfirming) _bulkConfirmFocus.requestFocus();
    });
  }

  void _closeBulkConfirm() {
    if (!_bulkConfirming) return;
    setState(() => _bulkConfirming = false);
  }

  /// R-41 F9: 확인 단계의 `n줄 승인`. [plan]의 줄을 승인만 한다(직접 고친 값 · K 선택 · 건너뛴 줄 · 미관측 확인 상자는
  /// 그대로, 저장은 주 버튼). 마지막 확인 필요 칸이 승인되면 F3c-2 신호를 한 번 낸다.
  void _confirmBulk(ScanItemBulkPlan plan) {
    if (_applying || _assigningProposals) return;
    final before = _uncertainAllApproved();
    setState(() {
      for (final cell in plan.cells) {
        if (cell.approvedByDefault) {
          _approval.remove(cell.id);
        } else {
          _approval[cell.id] = true;
        }
      }
      _bulkConfirming = false;
    });
    _emitUncertainApproved(before);
    // R-45(나): 순서로 채운 칸은 확인한 뒤에만 기존 명시적 지정 경로로 보낸다(저장은 여전히 주 버튼).
    if (plan.proposals.isNotEmpty) unawaited(_assignProposals(plan.proposals));
  }

  /// R-45(나): 후보 열쇠 [key]의 지금 후보(적용하지 않은 것). 없으면 null.
  ScannerCandidate? _liveCandidate(String key) {
    if (_applied.contains(key)) return null;
    for (final kind in widget.kinds) {
      for (final candidate in kind.candidates) {
        if (scanCandidateKey(candidate) == key) return candidate;
      }
    }
    return null;
  }

  /// R-45(나): 순서로 채운 칸 지정(확인 단계에서 확인한 칸만, 칸 순서대로 하나씩).
  ///
  /// 칸마다 지금 revision의 같은 칸을 다시 읽어, 그 칸의 제안이 확인 단계에서 본 품목과 같을 때만
  /// [ScanItemReviewBoardActions.assignIdentity](이번 세션만, persist false)로 지정한다. 앞 칸이 지정되면 백엔드가 새
  /// revision에서 제안을 다시 만든다 — 바뀌었거나 사라진 칸은 지정하지 않고 다시 확인하도록 남긴다. 지정한 칸은 새 revision의
  /// 식별된 줄(수량은 다시 검토)이 되고 인벤토리 저장은 주 버튼이 한다. 지정이 revision을 바꾸지 못하면(실패) 멈춘다.
  Future<void> _assignProposals(List<ScanItemCell> cells) async {
    final planned = [
      for (final cell in cells)
        if (cell.slot case final slot?)
          if (cell.orderProposal case final proposal?)
            (key: cell.candidateKey, slot: slot.slot, itemId: proposal.itemId),
    ];
    if (planned.isEmpty || !mounted) return;
    setState(() {
      _proposalProgress = _ApplyProgress(total: planned.length, done: 0);
      _outcome = null;
      _notice = '순서로 채운 칸을 지정하는 중 · 0 / ${planned.length}칸';
    });
    var assigned = 0;
    var changed = 0;
    var stopped = false;
    for (final (index, item) in planned.indexed) {
      if (!mounted) return;
      final candidate = _liveCandidate(item.key);
      final slot = (widget.unresolvedSlots[item.key] ?? const [])
          .where((slot) => slot.slot == item.slot)
          .firstOrNull;
      if (candidate == null ||
          slot == null ||
          slot.orderProposal?.itemId != item.itemId) {
        changed += 1;
      } else {
        final before = candidate.revision;
        try {
          await widget.actions.assignIdentity(
            candidate,
            slot,
            item.itemId,
            false,
          );
          if (!mounted) return;
          // 바깥(컨트롤러)이 새 revision 후보 · 슬롯을 위젯 인자로 넘길 때까지 한 프레임 기다린다.
          await WidgetsBinding.instance.endOfFrame;
        } catch (_) {
          // 지정 오류는 바깥이 그 칸에 적는다(identityErrors). 여기서는 멈춘다.
        }
        if (!mounted) return;
        final after = _liveCandidate(item.key);
        if (after == null || after.revision == before) {
          stopped = true;
        } else {
          assigned += 1;
        }
      }
      setState(() {
        _proposalProgress = _ApplyProgress(
          total: planned.length,
          done: index + 1,
        );
        _notice = '순서로 채운 칸을 지정하는 중 · ${index + 1} / ${planned.length}칸';
      });
      if (stopped) break;
    }
    if (!mounted) return;
    setState(() {
      _proposalProgress = null;
      _notice = scanItemProposalOutcomeText(
        assigned: assigned,
        changed: changed,
        stopped: stopped,
      );
    });
  }

  /// F3c-2: 확인 필요 칸(모든 종류)을 모두 승인했는가.
  bool _uncertainAllApproved() {
    final review = [
      for (final cells in _view().cellsByKind.values)
        for (final cell in cells)
          if (cell.reviewGroup) cell,
    ];
    return review.isNotEmpty && review.every(_approved);
  }

  /// F3c-2: 마지막 확인 필요 칸을 승인한 순간 한 번.
  void _emitUncertainApproved(bool before) {
    if (before || !_uncertainAllApproved()) return;
    TutorialHooksScope.emit(
      context,
      TutorialSignals.itemReviewUncertainApproved,
    );
  }

  /// [cell] 다음의 확인 필요 분류 칸(목록 순서, 끝이면 처음부터). 없으면 null.
  ScanItemCell? _nextReview(_BoardView view, ScanItemCell? cell) {
    final cells = view.visibleCells;
    if (cells.isEmpty) return null;
    final start = cell == null ? -1 : cells.indexWhere((c) => c.id == cell.id);
    for (var step = 1; step <= cells.length; step += 1) {
      final next = cells[(start + step) % cells.length];
      if (next.reviewGroup && next.id != cell?.id) return next;
    }
    return null;
  }

  void _selectNextReview(_BoardView view, ScanItemCell cell) {
    final next = _nextReview(view, cell);
    if (next != null) _select(next.id);
  }

  /// 검사기 `n로 승인`: 승인하고 다음 확인 필요 칸으로 간다.
  void _approveAndNext(_BoardView view, ScanItemCell cell) {
    _setApproved(cell, true);
    _selectNextReview(view, cell);
  }

  /// 검사기 `이 칸 건너뛰기`: 승인을 풀고 다음 확인 필요 칸으로 간다.
  void _skipAndNext(_BoardView view, ScanItemCell cell) {
    _setApproved(cell, false);
    _selectNextReview(view, cell);
  }

  /// 범위 안 종류의 부분 적용 대상(종류 순서, 승인 칸이 0인 후보는 뺀다). SEV1: 끝나지 않은 종류(완료가 아닌 세션)는 뺀다.
  List<ScanItemApplyTarget> _targets(_BoardView view) {
    final targets = <ScanItemApplyTarget>[];
    for (final kind in view.scopeKinds) {
      if (!scanItemKindApplicable(kind)) continue;
      final cells = view.cellsByKind[kind.profile.wireName] ?? const [];
      final absences = view.absencesByKind[kind.profile.wireName] ?? const [];
      for (final candidate in kind.candidates) {
        final key = scanCandidateKey(candidate);
        if (_applied.contains(key)) continue;
        final approved = [
          for (final cell in cells)
            if (cell.candidateKey == key && _approved(cell)) cell,
        ];
        // QPV1F2: 적용 칸 수 = 실제로 보낸 줄 수(출처를 정할 수 없어 빠진 칸은 세지 않는다).
        final target = scanItemApplyTarget(
          candidate: candidate,
          payload: (_base[key] ?? candidate).payload,
          approved: approved,
          quantities: _drafts,
          choices: _choices,
          // R-30: 확인 상자를 켠 미관측 줄만.
          absences: [
            for (final absence in absences)
              if (absence.candidateKey == key && _absenceChecked(absence))
                absence,
          ],
        );
        if (target == null) continue;
        targets.add(target);
      }
    }
    return targets;
  }

  Future<void> _apply(_BoardView view) async {
    if (_applying || _assigningProposals) return;
    final targets = _targets(view);
    if (targets.isEmpty) return;
    final start = _startRevision;
    if (start == null) {
      setState(() => _notice = '적용에 필요한 저장소 상태가 없습니다.');
      return;
    }
    final kindNames = {
      for (final kind in widget.kinds)
        for (final candidate in kind.candidates)
          scanCandidateKey(candidate): kind.label,
    };
    // X2X: 마지막 후보가 커밋되면 스캔 탭이 보드를 내린다 — 완료 신호를 낼 자리를 await 앞에서 잡아 둔다(셸 밖이면 null).
    final signals = context
        .getInheritedWidgetOfExactType<TutorialHooksScope>()
        ?.hooks
        .signals;
    setState(() {
      _progress = _ApplyProgress(total: targets.length, done: 0);
      _outcome = null;
      _notice = null;
      for (final target in targets) {
        _applyErrors.remove(target.key);
      }
    });
    final run = await runScanItemPartialApply(
      targets: targets,
      startRevision: start,
      actions: _RecordingActions(widget.actions, (approved) {
        _subsetRevision[scanCandidateKey(approved)] = approved.revision;
      }),
      isActive: () => mounted,
      onStep: (done, _) {
        if (!mounted) return;
        setState(
          () => _progress = _ApplyProgress(total: targets.length, done: done),
        );
      },
    );
    final failed = run.failed;
    // F3c-2: 승인한 칸 적용(6단계)이 실패 없이 끝까지 갔다. 보드가 그 사이 내려가 남은 종류가 있으면 끝나지 않은 것이다.
    final completed =
        failed == null &&
        run.appliedKeys.isNotEmpty &&
        run.remainingKeys.isEmpty;
    if (!mounted) {
      if (completed) signals?.emit(TutorialSignals.itemReviewApplied);
      return;
    }
    final cells = {for (final target in targets) target.key: target.cellCount};
    setState(() {
      _progress = null;
      _applied.addAll(run.appliedKeys);
      if (run.appliedKeys.isNotEmpty) _chainRevision = run.repositoryRevision;
      if (failed != null) {
        _applyErrors[failed.key] = '적용 실패: ${run.error}';
      }
      _outcome = _ApplyOutcome(
        applied: run.appliedKeys.length,
        cells: run.appliedKeys.fold(0, (sum, key) => sum + (cells[key] ?? 0)),
        remaining: run.remainingKeys.length,
        failedKind: failed == null ? null : kindNames[failed.key],
        error: run.error,
      );
    });
    if (completed) signals?.emit(TutorialSignals.itemReviewApplied);
  }

  @override
  Widget build(BuildContext context) {
    final view = _view();
    // F3c-11: 6단계 카드가 이 보드의 칸 수를 쓴다(주 버튼과 같은 범위 · 승인 규칙). 확인 필요 칸은 승인할 수 있는 칸만 센다.
    TutorialHooksScope.factsOf(context)?.reportItemReview(
      TutorialItemReviewCounts(
        approvedAfterReview: view.scopeCells
            .where(
              (cell) =>
                  _approved(cell) || (cell.reviewGroup && _approvable(cell)),
            )
            .length,
        reviewCells: view.scopeCells
            .where((cell) => cell.reviewGroup && _approvable(cell))
            .length,
      ),
    );
    return Semantics(
      container: true,
      label: scanItemReviewTitle(widget.kinds),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          // 시안 그리기 순서: 가운데 → 오른쪽.
          return Stack(
            key: const ValueKey('scan-item-review-board'),
            children: [
              Positioned.fill(
                child: ScanSectionMotion(
                  slot: ScanSectionSlot.center,
                  child: _ListSection(size: size, board: this, view: view),
                ),
              ),
              Positioned.fill(
                child: ScanSectionMotion(
                  slot: ScanSectionSlot.right,
                  child: _InspectorSection(size: size, board: this, view: view),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 자리가 [minWidth]보다 좁으면 그 폭으로 배치하고 넘친 부분을 자른다(학생 보드 `_MinBox`와 같은 규칙).
class _MinBox extends StatelessWidget {
  const _MinBox({required this.minWidth, required this.child});

  final double minWidth;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (!constraints.hasBoundedWidth || constraints.maxWidth >= minWidth) {
        return child;
      }
      return ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: minWidth,
          maxWidth: minWidth,
          child: child,
        ),
      );
    },
  );
}

/// 소제목: 6×18 막대 + `.dsp` + 칩 · 흐린 설명 / 룰. [onNote]가 있으면 설명을 누를 수 있다(`펼치기` · `접기`).
class _SubHeader extends StatelessWidget {
  const _SubHeader({
    super.key,
    required this.title,
    this.size = AppType.titleSize,
    this.note,
    this.onNote,
    this.noteKey,
    this.chip,
    this.chipKey,
    this.titleKey,
  });

  final String title;
  final double size;
  final String? note;
  final VoidCallback? onNote;
  final Key? noteKey;
  final (String, AppTone)? chip;
  final Key? chipKey;
  final Key? titleKey;

  @override
  Widget build(BuildContext context) {
    final note = this.note;
    final chip = this.chip;
    final noteText = note == null
        ? null
        : Text(
            note,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _body(AppType.bodySmallSize, color: _muted),
          );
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
                key: titleKey,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: kitDisplayStyle(size),
              ),
            ),
            if (chip != null) ...[
              const SizedBox(width: 10),
              BaChip(key: chipKey, label: chip.$1, tone: chip.$2),
            ],
            if (noteText != null) ...[
              const SizedBox(width: 12),
              Flexible(
                child: onNote == null
                    ? noteText
                    : KitPressable(
                        key: noteKey,
                        onPressed: onNote,
                        semanticLabel: note,
                        builder: (context, state) => noteText,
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

/// `.plain` 줄(시안 `.plain{background:transparent}`, 테두리 없음): 왼쪽 20.1 · 오른쪽 14 안쪽, 세로 가운데.
class _PlainRow extends StatelessWidget {
  const _PlainRow({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 20.1, right: 14),
    child: Align(alignment: Alignment.centerLeft, child: child),
  );
}

/// kv `.plain` 줄(시안 `이전 확정값` 86 · 값 b15 48 · 흐린 설명).
class _KeyValueRow extends StatelessWidget {
  const _KeyValueRow({
    required this.label,
    required this.value,
    this.note,
    this.valueKey,
    this.noteKey,
    this.valueColor = AppColors.text,
    this.labelWidth = 86,
    this.valueWidth = 48,
    this.trailing,
  });

  final String label;
  final String value;
  final String? note;
  final Key? valueKey;
  final Key? noteKey;
  final Color valueColor;
  final double? labelWidth;
  final double? valueWidth;

  /// 값 바로 뒤에 두는 것(B-3① 수량 조각 그림). null이면 없다. 있으면 설명을 값 · 그림 아래 둘째 줄로 내린다(그림
  /// 112 자리 때문에 한 줄에서는 설명이 잘린다 — 사용자 결정 11-26). 둘째 줄은 그림 28 + 2 + 설명 15 = 45로 46 줄
  /// 높이 안에 든다.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final note = this.note;
    final trailing = this.trailing;
    final labelText = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: _body(AppType.popoverBodySize, color: _muted),
    );
    final valueText = Text(
      value,
      key: valueKey,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: _body(
        AppType.bodyLargeSize,
        weight: AppType.bold,
        color: valueColor,
      ),
    );
    final labelBox = labelWidth == null
        ? Flexible(child: labelText)
        : SizedBox(width: labelWidth, child: labelText);
    final valueBox = valueWidth == null
        ? Flexible(child: valueText)
        : SizedBox(width: valueWidth, child: valueText);
    if (trailing != null) {
      return _PlainRow(
        child: Row(
          children: [
            labelBox,
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [valueBox, const SizedBox(width: 10), trailing],
                  ),
                  if (note != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      note,
                      key: noteKey,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _body(AppType.bodySmallSize, color: _muted),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }
    return _PlainRow(
      child: Row(
        children: [
          labelBox,
          const SizedBox(width: 10),
          valueBox,
          if (note != null) ...[
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                note,
                key: noteKey,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _body(AppType.bodySmallSize, color: _muted),
              ),
            ),
          ] else
            const Spacer(),
        ],
      ),
    );
  }
}

/// 아이템 그림. 카탈로그 그림이 없으면 이름 글자, 미식별 칸은 슬롯 crop(고정 형식 R6e) · 없으면 `?`.
class _ItemIcon extends StatelessWidget {
  const _ItemIcon({required this.cell, required this.size});

  final ScanItemCell cell;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final slot = cell.slot;
    // R-45(나): 순서로 채운 칸은 칸 그림과 제안 품목 그림을 반씩 나란히 둔다. ㉓ B5(사용자 12-06): 두 그림이 칸 테두리
    // 밖으로 튀어나와 보였다 — 둘을 합쳐 그림 자리 폭의 80%만 쓰고 가운데에 둔다(기울어진 칸 변에서 떨어진다).
    if (slot != null && cell.orderFilled) {
      const gap = 4.0;
      final half = math.max(0.0, (size.width * 0.8 - gap) / 2);
      return SizedBox.fromSize(
        size: size,
        child: Center(
          child: _ProposalPair(
            cell: cell,
            itemSize: Size(half, math.min(size.height, half * 0.81)),
            gap: gap,
            arrow: false,
          ),
        ),
      );
    }
    if (slot != null) return _SlotCropBox(slot: slot, size: size);
    final catalog = cell.catalog;
    final icon = catalog == null
        ? null
        : planningResourceIconAsset(
            category: catalog.category,
            itemId: catalog.itemId,
          );
    return ItemIconTile(
      iconAsset: icon,
      size: size,
      label: icon == null ? cell.name : null,
      semanticLabel: cell.name,
    );
  }
}

/// 미식별 칸 그림: 슬롯 crop(고정 형식 R6e) · 없으면 `?`(호박 테두리).
class _SlotCropBox extends StatelessWidget {
  const _SlotCropBox({super.key, required this.slot, required this.size});

  final ScannerUnresolvedSlot slot;
  final Size size;

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
    size: size,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: itemIconPlaceholderColor,
        border: Border.all(color: _reviewBorder, width: 1.5),
        borderRadius: const BorderRadius.all(Radius.circular(4)),
      ),
      child: slot.cropPng.isEmpty
          ? Center(
              child: Text(
                '?',
                style: kitDisplayStyle(size.height * 0.4, color: _warnText),
              ),
            )
          : Image.memory(
              slot.cropPng,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => Center(
                child: Text(
                  '?',
                  style: kitDisplayStyle(size.height * 0.4, color: _warnText),
                ),
              ),
            ),
    ),
  );
}

/// R-45(나) 칸 그림(원래 캡처)과 제안 품목 그림을 나란히: `[칸 그림] → [제안 품목]`. 제안 품목 그림은 기존 품목 아이콘
/// 경로([planningResourceIconAsset])를 쓰고, 그림 파일이 없으면 [ItemIconTile]의 지금 자리 표시(배경판 · 이름 첫 글자)다.
/// 카탈로그에 없는 품목이면 이름 대신 item id를 글자로 둔다.
class _ProposalPair extends StatelessWidget {
  const _ProposalPair({
    super.key,
    required this.cell,
    required this.itemSize,
    this.gap = 8,
    this.arrow = true,
  });

  final ScanItemCell cell;
  final Size itemSize;
  final double gap;

  /// 두 그림 사이 `→`(좁은 칸 타일에서는 뺀다).
  final bool arrow;

  @override
  Widget build(BuildContext context) {
    final slot = cell.slot!;
    final proposal = cell.orderProposal!;
    final catalog = cell.proposalCatalog;
    final name = scanItemProposalName(cell);
    final icon = planningResourceIconAsset(
      category: catalog?.category ?? 'equipment',
      itemId: catalog?.itemId ?? proposal.itemId,
    );
    return Semantics(
      container: true,
      label: '칸 그림 · $scanItemOrderFilledLabel 제안 $name',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SlotCropBox(
            key: const ValueKey('scan-item-proposal-crop'),
            slot: slot,
            size: itemSize,
          ),
          SizedBox(width: gap),
          if (arrow) ...[
            Text('→', style: _body(AppType.bodySize, color: _muted)),
            SizedBox(width: gap),
          ],
          ItemIconTile(
            key: const ValueKey('scan-item-proposal-item'),
            iconAsset: icon,
            size: itemSize,
            label: icon == null ? name : null,
            semanticLabel: name,
          ),
        ],
      ),
    );
  }
}

/// B-3① 고른 칸의 수량 조각 요청. [future]가 null이면 요청할 칸이 없다(`observed_slot` 없음).
class _CropRequest {
  const _CropRequest({
    required this.key,
    required Future<ScannerQuantityCrop> this.future,
    required this.candidateId,
    required this.candidateRevision,
    required this.observedSlot,
  });

  const _CropRequest.none()
    : key = 'none',
      future = null,
      candidateId = '',
      candidateRevision = -1,
      observedSlot = -1;

  final String key;
  final Future<ScannerQuantityCrop>? future;
  final String candidateId;
  final int candidateRevision;
  final int observedSlot;

  /// 응답이 이 요청과 같은 후보 · revision · 칸이고 상한 안인가(아니면 버린다).
  bool accepts(ScannerQuantityCrop crop) =>
      crop.candidateId == candidateId &&
      crop.candidateRevision == candidateRevision &&
      crop.observedSlot == observedSlot &&
      crop.png.isNotEmpty &&
      crop.png.length <= scannerQuantityCropMaxBytes &&
      crop.width <= scannerQuantityCropMaxWidth &&
      crop.height <= scannerQuantityCropMaxHeight;
}

/// B-3① 수량 조각 그림 자리(`자동 판독` 줄 옆, 시안 수량 띠 4:1). 불러오는 중 · 그림 · 오류(코드별 짧은 문구) · 그림
/// 없음. 요청 열쇠가 바뀌면 새 위젯이라 이전 응답을 쓰지 않는다.
class _QuantityCropBox extends StatelessWidget {
  const _QuantityCropBox({super.key, required this.request});

  static const size = Size(112, 28);

  final _CropRequest request;

  @override
  Widget build(BuildContext context) {
    final future = request.future;
    return SizedBox.fromSize(
      key: const ValueKey('scan-item-quantity-crop'),
      size: size,
      child: future == null
          ? _note('조각 그림 없음', 'none', hatch: true)
          : FutureBuilder<ScannerQuantityCrop>(
              future: future,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return _note(
                    scannerQuantityCropErrorText(snapshot.error!),
                    'error',
                    hatch: true,
                  );
                }
                final crop = snapshot.data;
                if (crop == null) return _note('불러오는 중', 'loading');
                if (!request.accepts(crop)) {
                  return _note(
                    scannerQuantityCropRejectedText,
                    'error',
                    hatch: true,
                  );
                }
                return DecoratedBox(
                  decoration: BoxDecoration(
                    color: itemIconPlaceholderColor,
                    border: Border.all(color: AppColors.textMuted, width: 1),
                    borderRadius: const BorderRadius.all(Radius.circular(3)),
                  ),
                  child: Image.memory(
                    crop.png,
                    key: const ValueKey('scan-item-quantity-crop-image'),
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    semanticLabel: '수량 조각 그림',
                    errorBuilder: (_, _, _) => _note(
                      scannerQuantityCropRejectedText,
                      'error',
                      hatch: true,
                    ),
                  ),
                );
              },
            ),
    );
  }

  static Widget _note(String text, String state, {bool hatch = false}) {
    final label = Center(
      child: Text(
        text,
        key: ValueKey('scan-item-quantity-crop-$state'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _body(AppType.captionSize, color: _muted),
      ),
    );
    return hatch
        ? HatchBox(style: _unreadHatch, radius: 3, child: label)
        : label;
  }
}

/// 수량 글자(모르면 '—').
String _quantityText(int? value) => value?.toString() ?? '—';
