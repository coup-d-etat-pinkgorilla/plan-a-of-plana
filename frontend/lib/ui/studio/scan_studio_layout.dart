import 'section_studio_document.dart';
import 'section_template.dart';

/// 스캔 탭 3-Section(FE8-g1, 시안 Scan · Scan-Items, I 보고서 §1.1 — 통계 탭과 같은 배치).
///
/// 기준 viewport 2560×1392(헤더 아래 2560×1208, y=184부터)에서 시안 path 꼭짓점에 맞춘다(`gx = x/2560·96`,
/// `gy = (y−184)/1208·96`).
/// - 왼쪽 "스캔" 레일 `scan-rail` (0, 209.2, 586.7, 1182.8): 왼쪽 면에 붙은 사다리꼴, 0~22칸. 윗변 0→586.7, 아랫변 0→378.1.
/// - 가운데 고르기 `scan-pick` (400, 209.2, 1701.9, 1182.8): 아래 면에 붙은 평행사변형(양쪽 80°), 15~79칸, 아래 면 구간 0+84칸.
///   꼭짓점 윗변 608.6→2101.9, 아랫변 400→1893.3(통계 가운데와 같은 path 생성 값).
/// - 오른쪽 시작 전 안내 `scan-detail` (1920, 209.2, 640, 1182.8): 오른쪽 면에 붙은 사다리꼴(왼쪽 변 사선), 72~96칸.
///   윗변 2128.6→2560, 아랫변 1920→2560.
final SectionStudioDocument scanStudioDocument = SectionStudioDocument(
  headerRows: 12,
  viewport: 'standard',
  showGrid: false,
  showSafeArea: true,
  selectedElementId: scanPickSectionId,
  placementGap: 0,
  elements: const [
    SectionCanvasElement(
      id: scanRailSectionId,
      label: '스캔 · 준비 상태',
      rect: SectionGridRect(0, 2, 22, 94),
      spec: AttachedSectionSpec(
        mode: SectionShapeMode.trapezoid,
        face: SectionAttachmentFace.left,
        faceSpan: 96,
        height: 96,
      ),
    ),
    SectionCanvasElement(
      id: scanPickSectionId,
      label: '무엇을 스캔합니까',
      rect: SectionGridRect(15, 2, 64, 94),
      spec: AttachedSectionSpec(
        mode: SectionShapeMode.parallelogram,
        face: SectionAttachmentFace.bottom,
        faceSpan: 84,
        height: 96,
      ),
    ),
    SectionCanvasElement(
      id: scanDetailSectionId,
      label: '시작 전 안내',
      rect: SectionGridRect(72, 2, 24, 94),
      spec: AttachedSectionSpec(
        mode: SectionShapeMode.trapezoid,
        face: SectionAttachmentFace.right,
        faceSpan: 96,
        height: 96,
      ),
    ),
  ],
);

/// 왼쪽 레일(제목, 준비 상태 3행, 최근 스캔, 게임 창 다시 선택).
const scanRailSectionId = 'scan-rail';

/// 가운데 고르기(학생 · 아이템 칸, 시작 버튼, 종류별 마지막 스캔).
const scanPickSectionId = 'scan-pick';

/// 오른쪽 시작 전 안내(미연결이면 이 자리에 창 선택 패널).
const scanDetailSectionId = 'scan-detail';

SectionCanvasElement scanSection(String id) =>
    scanStudioDocument.elements.firstWhere((element) => element.id == id);

/// 섹션 안 좌표(시안 값, 섹션 위 y=209.2 기준). 창이 낮으면 세로 값만 [scaleFor] 비율로 줄인다(통계 탭과 같은 규칙).
///
/// 가로 규칙(시안에서 잰 값):
/// - 레일 행: 왼쪽 14, 오른쪽은 행 윗변 높이의 레일 사선에서 22(통계 왼쪽과 같다).
/// - 가운데 줄: 왼쪽은 줄 아래 높이의 섹션 왼쪽 사선에서 30, 오른쪽은 줄 위 높이의 오른쪽 사선에서 30.
/// - 오른쪽 블록: 제목은 블록 가운데 높이의 사선에서 40 · 섹션 오른쪽에서 40, 내용은 44 · 44.
abstract final class ScanMetrics {
  /// 시안 섹션 높이(1208 × 94/96).
  static const referenceHeight = 1208 * 94 / 96;

  // --- 왼쪽 레일 ----------------------------------------------------------------

  static const railLeft = 14.0;
  static const railTextLeft = 20.0;
  static const railRightMargin = 22.0;

  /// 제목 `스캔` (20, 231.2, 539.8×34).
  static const railTitleTop = 22.0;
  static const railTitleHeight = 34.0;

  /// `.cap` 준비 상태 (20, 283.2).
  static const statusCaptionTop = 74.0;
  static const captionHeight = 18.0;

  /// 준비 상태 버튼 3개 (14, 309.2 / 371.2 / 433.2, h56, 피치 62).
  static const statusTop = 100.0;
  static const statusHeight = 56.0;
  static const statusPitch = 62.0;

  /// `.cap` 최근 스캔 (20, 515.2).
  static const recentCaptionTop = 306.0;

  /// 최근 스캔 행 (14, 541.2 …, h60, 피치 66). 행이 n개면 각주는 그 아래(시안 4행 → 805.2, h34).
  static const recentTop = 332.0;
  static const recentHeight = 60.0;
  static const recentPitch = 66.0;
  static const recentNoteHeight = 34.0;

  /// 아래 `게임 창 다시 선택` (14, 1322, h52): 아래 끝에서 70.
  static const reselectFromBottom = 70.0;
  static const reselectHeight = 52.0;

  // --- 가운데 고르기 --------------------------------------------------------------

  /// 제목 줄 (635.9, 229.2, 1425.3×36): 윗변 왼쪽 꼭짓점에서 27.3, 오른쪽 꼭짓점에서 40.7 안쪽.
  static const titleTop = 20.0;
  static const titleHeight = 36.0;
  static const titleLeftInset = 27.3;
  static const titleRightInset = 40.7;

  /// 칸 · 버튼 · 카드: 줄 아래 높이의 왼쪽 사선에서 30, 줄 위 높이의 오른쪽 사선에서 30.
  static const bandEdgeGap = 30.0;

  /// 줄 라벨 `학생` (632.5, 283.2, 1413.3×34) · `아이템` (583.9, 559.2): 라벨 아래 높이의 왼쪽 사선에서 43,
  /// 라벨 위 높이의 오른쪽 사선에서 43.
  static const labelEdgeGap = 43.0;
  static const labelHeight = 34.0;
  static const studentLabelTop = 74.0;
  static const itemLabelTop = 350.0;

  /// 학생 칸 2개 (582.8, 329.2, 847.6×196) · (1413.9, 329.2, 636.8×196): 칸 사이 18.1(평행사변형 변 사이),
  /// 폭 비율 847.6 : 636.8.
  static const studentTileTop = 120.0;
  static const studentTileHeight = 196.0;
  static const studentTileGap = 18.1;
  static const studentFullWidth = 847.6;
  static const studentSingleWidth = 636.8;

  /// 아이템 칸 (538.4, 605.2, 257.6×172, 피치 241.2): 칸 사이 13.9. 시안 6칸 → 선물(FD-151)까지 7칸으로 폭만 줄인다.
  static const itemTileTop = 396.0;
  static const itemTileHeight = 172.0;
  static const itemTileGap = 13.9;

  /// 주 버튼 `.btn.pri` (520.8, 811.2, 640.7×66)과 옆 `.plain` (1167.8, 811.2, 797.9×66): 버튼 폭은 줄 폭의
  /// 640.7 / 1444.9, `.plain`은 버튼 rect 오른쪽에서 6.3.
  static const startTop = 602.0;
  static const startHeight = 66.0;
  static const startWidthFraction = 640.7 / 1444.9;
  static const startPlainGap = 6.3;

  /// 종류별 마지막 스캔 카드 (434.2, 911.2, 1513.9×456.8).
  static const lastScanTop = 702.0;
  static const lastScanHeight = 456.8;
  static const lastScanRowHeight = 30.0;
  static const lastScanRowGap = 8.0;

  // --- 오른쪽 시작 전 안내 ---------------------------------------------------------

  static const detailTitleInset = 40.0;
  static const detailContentInset = 44.0;

  /// 머리 (2160.8, 231.2, 359.2×44).
  static const detailHeaderTop = 22.0;
  static const detailHeaderHeight = 44.0;

  /// 선택 요약 (2152.1, 283.2, 363.9×84).
  static const detailSummaryTop = 74.0;
  static const detailSummaryHeight = 84.0;

  /// `시작 전에` (2135.2, 381.2, h34)와 번호 목록 (2119.1, 427.2, h170 — 아이템 h200).
  static const detailStepsTitleTop = 172.0;
  static const detailBlockTitleHeight = 34.0;
  static const detailStepsTop = 218.0;
  static const detailStudentStepsHeight = 170.0;
  static const detailItemStepsHeight = 200.0;

  /// 학생: `읽는 항목` (2094.7, 611.2) · 칩 (2087.9, 657.2, h64) · `끝나면` (2072.8, 735.2) · 글 (2066.4, 781.2, h60).
  static const detailFieldsTitleTop = 402.0;
  static const detailFieldsTop = 448.0;
  static const detailFieldsHeight = 64.0;
  static const detailStudentEndTitleTop = 526.0;
  static const detailStudentEndTop = 572.0;

  /// 아이템: `진행 표시` (2089.4, 641.2) · 글 (2082.6, 687.2, h64) · `끝나면` (2067.5, 765.2) · 글 (2061.1, 811.2, h60).
  static const detailProgressTitleTop = 432.0;
  static const detailProgressTop = 478.0;
  static const detailProgressHeight = 64.0;
  static const detailItemEndTitleTop = 556.0;
  static const detailItemEndTop = 602.0;
  static const detailEndHeight = 60.0;

  /// 아래 ghost 버튼 (1947.2, 1316, 590.8×58): 아래 끝에서 76, 왼쪽은 버튼 아래 높이의 사선에서 24, 오른쪽 22.
  static const detailButtonFromBottom = 76.0;
  static const detailButtonHeight = 58.0;
  static const detailButtonEdgeGap = 24.0;
  static const detailButtonRight = 22.0;

  /// 창 선택 패널(FD-155)은 오른쪽 섹션 rect 폭의 719.5 / 640배 자리에 오른쪽 위로 붙는다(홈 패널과 같은 설계 크기).
  static const connectPanelWidthFactor = 719.5 / 640;

  // --- 학생 진행(FE8-g2, 시안 Scan-Student-Run — 섹션 path는 고르기와 같다) -----------------------------
  // 가운데 줄은 고르기와 같은 규칙(왼쪽은 줄 아래 높이의 사선에서, 오른쪽은 줄 위 높이의 사선에서 같은 간격)이다.

  /// 큰 진행 수치 (628.6, 287.2, 1413.3×70): 사선에서 46.
  static const runNumbersTop = 78.0;
  static const runNumbersHeight = 70.0;
  static const runNumbersEdgeGap = 46.1;

  /// 진행 막대 (619.6, 365.2, 1413.3×16, 막대 h12): 사선에서 41.4.
  static const runBarTop = 156.0;
  static const runBarHeight = 16.0;
  static const runBarTrackHeight = 12.0;
  static const runBarEdgeGap = 41.4;

  /// 타일 2개 `지금 읽는 학생` (563.5, 405.2, 669.6×230) · `지금까지` (1210.5, 405.2, 826.9×230): 줄 간격 30, 평행사변형 변
  /// 사이 18.1(학생 칸과 같다), 폭 비율 669.6 : 826.9.
  static const runTileTop = 196.0;
  static const runTileHeight = 230.0;
  static const runLiveTileWidth = 669.6;
  static const runSoFarTileWidth = 826.9;

  /// `방금 읽은 학생` 머리 (565.2, 665.2, 1413.3×34): 사선에서 43(줄 라벨과 같다).
  static const runRecentHeaderTop = 456.0;

  /// 행 6개 (538.4, 715.2, 1444.3×62, 피치 70): 사선에서 30.
  static const runRecentTop = 506.0;
  static const runRecentHeight = 62.0;
  static const runRecentPitch = 70.0;

  /// 각주 (481.6, 1141.2, 1413.3×30): 사선에서 43.
  static const runNoteTop = 932.0;
  static const runNoteHeight = 30.0;

  /// 오른쪽: 머리 `확인 필요` (2160.8, 231.2)는 [detailHeaderTop], 설명 (2156.0, 283.2, 360×40)은 [detailSummaryTop] 자리.
  static const runReviewNoteHeight = 40.0;

  /// `백그라운드 스캔` (2115.5, 493.2, h34) · `.plain` 3줄 (2086.6, 539.2, h44, 피치 48 — 왼쪽은 줄 아래 높이의 사선에서 24,
  /// 오른쪽 22).
  static const runBackgroundTitleTop = 284.0;
  static const runBackgroundTop = 330.0;
  static const runBackgroundHeight = 44.0;
  static const runBackgroundPitch = 48.0;

  /// `다른 탭에서 보이는 모습` (2078.8, 701.2, h34)과 칩 예시 (2071.5, 747.2, 444.5×70).
  static const runOtherTabTitleTop = 492.0;
  static const runOtherTabTop = 538.0;
  static const runOtherTabHeight = 70.0;

  /// 아래 버튼: ghost `학생 탭으로 이동` (1959.2, 1248, h58)은 아래 끝에서 144, pri `미리 검토` (1947.2, 1316)는
  /// [detailButtonFromBottom].
  static const runStudentsButtonFromBottom = 144.0;

  /// 낮은 창에서 세로 값을 줄이는 비율(0.4~1).
  static double scaleFor(double sectionHeight) =>
      (sectionHeight / referenceHeight).clamp(0.4, 1.0).toDouble();
}

/// 아이템 · 학생 진행 창(FE8-g3, 시안 Scan-Item-Run `진행 창`, FD-141 (a)).
///
/// 진행 창은 플래너 창을 줄인 것이라 3-Section 문서가 아니라 한 장짜리 설계 좌표다. 창이 작아지면(시안 각주 "게임 창이
/// 작아지면(예: 높이 540) 같은 비율로 줄어듭니다") 이 설계 크기를 통째로 같은 비율로 줄인다. 종류 줄 수에 따라 읽은 목록이
/// 내려간다([ScanDockLayout]).
///
/// MK 판 7(사용자 12-07 19:55 통과 · CM 20:10 · `debug/mk_mock_20261207/handoff-scan-dock.md` 2절): 설계 크기 375×750 →
/// 375×1000 — 실제 창 270×720(게임 높이 × 3/8, `windows/runner/flutter_window.cpp`)과 같은 3:8이라 위아래 빈 띠가 없다.
/// 위 블록(머리 띠 · 이름 줄)은 그대로, 큰 숫자 +30%(그 아래는 13 내려감), 알림 · 경고 · 단추는 아래 끝을 따라 250 내려간다.
abstract final class ScanDockMetrics {
  static const width = 375.0;
  static const height = 1000.0;

  /// 안쪽 왼쪽 · 오른쪽 여백(내용 폭 347).
  static const inset = 14.0;
  static const contentWidth = 347.0;

  /// 머리 띠(0, 0, 375×34, 바탕 #0d151f, 아래 선 1px): 안쪽 0 10, 간격 8, 표지 16×16 r4, 글자 12 w700. 판 7: 표지는 앱
  /// 아이콘(기울이지 않음 · 그림이 없으면 예전 분홍 사선 표지).
  static const headerHeight = 34.0;
  static const headerPadding = 10.0;
  static const headerMark = 16.0;

  /// 종류 이름 줄(14, 48, 347): 이름 11 w700 + 칩 h24.
  static const namesTop = 48.0;
  static const namesHeight = 24.0;

  /// 큰 수치 줄(14, 78, 347): 경기천년제목 57.04(판 7: 43.88의 +30%) + 설명 12.
  static const numbersTop = 78.0;
  static const numbersHeight = 59.0;
  static const numberSize = 57.04;

  /// 진행 막대(14, 144.6, 347.1×12).
  static const barTop = 144.6;
  static const barHeight = 12.0;

  /// 종류 줄(14, 175 · 216, 347): 그림 41×33 · 이름 12.5 w700 · 칩. 줄 피치 41. 4종 이상이면 피치 34 · 그림 34×27.5로 줄인다.
  static const kindsTop = 175.0;
  static const kindPitch = 41.0;
  static const kindIconWidth = 41.0;
  static const kindIconHeight = 33.0;
  static const compactKindFrom = 4;
  static const compactKindPitch = 34.0;
  static const compactKindIconWidth = 34.0;
  static const compactKindIconHeight = 27.5;

  /// ㉓ B3 · 판 7 읽은 목록: 마지막 종류 줄 아래 16부터(머리 글자 없음). 아래 끝은 알림이 없으면 경고 줄 위 10(898), 알림이
  /// 있으면 알림 위 10(848). 판 7: 줄 대신 평행사변형 카드(높이 33 · 피치 41 · 카드 사이 8)가 **위에서** 쌓인다(새 카드가 맨 위).
  static const feedGap = 16.0;
  static const feedPitch = 41.0;
  static const feedRowHeight = 33.0;
  static const studentFeedRowHeight = 44.0;
  static const studentFeedPitch = studentFeedRowHeight + 8;
  static const feedBottom = 898.0;
  static const feedBottomWithNotice = 848.0;

  /// 판 7 카드 바깥 좌우 여백(안쪽 왼쪽 6 · 오른쪽 14는 카드가 정한다).
  static const feedCardInset = 6.0;

  /// 판 7 움직임(handoff 4절): 카드 한 장이 붙을 때 목록 전체가 한 피치 아래로 밀리는 시간(easeOutCubic) · 여러 장이 한꺼번에
  /// 오면 한 장씩 붙이는 간격 · 새 카드가 왼쪽에서 들어오는 거리 · 아래에서 흐려지는 높이 비율.
  static const feedPushMs = 240;
  static const feedStaggerMs = 140;
  static const feedEnterX = 14.0;
  static const feedFadeBottom = 0.14;

  /// ㉓ B2 일시정지 · 끝 알림(14, 858, 347×72): 제목 한 줄 · 설명 두 줄. 버튼 줄 위 12.
  static const noticeTop = 858.0;
  static const noticeHeight = 72.0;

  /// 경고 줄(14, 908, 347)과 버튼 줄(14, 942, 347×44, 두 버튼 같은 폭 · 간격 8).
  static const warningTop = 908.0;
  static const warningHeight = 18.0;
  static const buttonsTop = 942.0;
  static const buttonHeight = 44.0;
  static const buttonGap = 8.0;
}

/// 종류 [kinds]줄일 때 진행 창 아래 블록의 세로 자리. [notice]면 읽은 목록이 알림 위에서 끝난다.
class ScanDockLayout {
  factory ScanDockLayout.of(int kinds, {bool notice = false}) {
    final compact = kinds >= ScanDockMetrics.compactKindFrom;
    final pitch = compact
        ? ScanDockMetrics.compactKindPitch
        : ScanDockMetrics.kindPitch;
    final feedTop =
        ScanDockMetrics.kindsTop + pitch * kinds + ScanDockMetrics.feedGap;
    final bottom = notice
        ? ScanDockMetrics.feedBottomWithNotice
        : ScanDockMetrics.feedBottom;
    final height = bottom - feedTop;
    return ScanDockLayout._(
      kindPitch: pitch,
      kindIconWidth: compact
          ? ScanDockMetrics.compactKindIconWidth
          : ScanDockMetrics.kindIconWidth,
      kindIconHeight: compact
          ? ScanDockMetrics.compactKindIconHeight
          : ScanDockMetrics.kindIconHeight,
      feedTop: feedTop,
      feedHeight: height < ScanDockMetrics.feedPitch ? 0 : height,
    );
  }

  const ScanDockLayout._({
    required this.kindPitch,
    required this.kindIconWidth,
    required this.kindIconHeight,
    required this.feedTop,
    required this.feedHeight,
  });

  final double kindPitch;
  final double kindIconWidth;
  final double kindIconHeight;
  final double feedTop;

  /// 읽은 목록 높이(한 줄도 못 들어가면 0 — 머리도 그리지 않는다).
  final double feedHeight;
}
