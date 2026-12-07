import 'section_studio_document.dart';
import 'section_template.dart';

/// 전술대항전 기록 화면 4-Section(FE9-a, 시안 Tactical, G 보고서 §1.1). 분석 화면 3-Section(FE9-e) · 슬롯 통계 화면
/// 3-Section(FE9-g)은 이 파일 아래.
///
/// 기준 viewport 2560×1392(헤더 아래 2560×1208, y=184부터)에서 시안 path 꼭짓점에 맞춘다. 96 grid 한 칸은
/// 가로 26.67px, 세로 12.58px다(`gx = x/2560·96`, `gy = (y−184)/1208·96`).
/// - 왼쪽 기록 목록 `tactical-records` (0, 209.2, 800, 1182.8): 왼쪽 면에 붙은 사다리꼴(오른쪽 변 사선), 0~30칸.
///   윗변 0→800, 아랫변 0→591.4. 시안과 같다(차이 0.1px 미만).
/// - 가운데 위 로비 스캔 `tactical-lobby` (788, 209.2, 1130.5, 204): 위 면(헤더 아래)에 붙은 얕은 평행사변형. 시안 x가
///   grid에 맞지 않아 rect 23~77칸 안에서 위 면 구간을 14+73칸, 깊이를 rect 17칸의 92/96으로 골랐다(통계 가운데 섹션과 같은
///   faceStart · faceSpan · height 방식). 꼭짓점 윗변 823.3→1918.3, 아랫변 787.2→1882.2, 아래 y 414.2.
///   시안(824→1918.5, 788→1882.6, 413.2)과 1px 안. rect 나머지는 path 밖이라 그리지 않는다. FE9-c: 로비 상대 카드 3장.
/// - 가운데 아래 기록 작성 `tactical-editor` (615.4, 437.2, 1262.9, 954.8): 아래 면에 붙은 평행사변형. rect 18~72칸 안에서
///   아래 면 구간을 9+73칸으로 골랐다. 꼭짓점 아랫변 615.0→1710.0, 윗변 783.6→1878.6, 위 y 435.7.
///   시안(615.4→1710.0, 783.8→1878.3, 437.2)과 x는 0.4px 안, 위 y는 grid 한계로 −1.5px.
/// - 오른쪽 족보 `tactical-jokbo` (1734, 209.2, 826, 1182.8): 오른쪽 면에 붙은 사다리꼴(왼쪽 변 사선), 65~96칸.
///   윗변 1941.9→2560, 아랫변 1733.3→2560. 시안(1942.6, 1734)과 −0.7px. FE9-d: 공개 시그니처 족보 카드.
/// 시안 그리기 순서는 기록 작성 → 기록 목록 → 족보 → 로비 스캔이다(서로 겹치지 않는다).
final SectionStudioDocument tacticalStudioDocument = SectionStudioDocument(
  headerRows: 12,
  viewport: 'standard',
  showGrid: false,
  showSafeArea: true,
  selectedElementId: tacticalEditorSectionId,
  placementGap: 0,
  elements: const [
    SectionCanvasElement(
      id: tacticalEditorSectionId,
      label: '기록 작성',
      rect: SectionGridRect(18, 20, 54, 76),
      spec: AttachedSectionSpec(
        mode: SectionShapeMode.parallelogram,
        face: SectionAttachmentFace.bottom,
        faceStart: 9,
        faceSpan: 73,
        height: 96,
      ),
    ),
    SectionCanvasElement(
      id: tacticalRecordsSectionId,
      label: '기록',
      rect: SectionGridRect(0, 2, 30, 94),
      spec: AttachedSectionSpec(
        mode: SectionShapeMode.trapezoid,
        face: SectionAttachmentFace.left,
        faceSpan: 96,
        height: 96,
      ),
    ),
    SectionCanvasElement(
      id: tacticalJokboSectionId,
      label: '이 시그니처의 족보',
      rect: SectionGridRect(65, 2, 31, 94),
      spec: AttachedSectionSpec(
        mode: SectionShapeMode.trapezoid,
        face: SectionAttachmentFace.right,
        faceSpan: 96,
        height: 96,
      ),
    ),
    SectionCanvasElement(
      id: tacticalLobbySectionId,
      label: '로비 스캔',
      rect: SectionGridRect(23, 2, 54, 17),
      spec: AttachedSectionSpec(
        mode: SectionShapeMode.parallelogram,
        face: SectionAttachmentFace.top,
        faceStart: 14,
        faceSpan: 73,
        height: 92,
      ),
    ),
  ],
);

/// 왼쪽 기록 목록(제목 · 하위 seg · 필터 칩 · 사선 스크롤 목록).
const tacticalRecordsSectionId = 'tactical-records';

/// 가운데 위 로비 스캔(FE9-c).
const tacticalLobbySectionId = 'tactical-lobby';

/// 가운데 아래 기록 작성.
const tacticalEditorSectionId = 'tactical-editor';

/// 오른쪽 이 시그니처의 족보(FE9-d).
const tacticalJokboSectionId = 'tactical-jokbo';

SectionCanvasElement tacticalSection(String id) =>
    tacticalStudioDocument.elements.firstWhere((element) => element.id == id);

/// 섹션 안 요소 하나(시안 값). [top]은 섹션 윗변에서, [height]는 시안 높이다.
/// 가로는 섹션 사선에서 잰다: 왼쪽 = 요소 아래 높이의 왼쪽 변 + [leftGap], 오른쪽 = 요소 위 높이의 오른쪽 변 − [rightGap].
/// 왼쪽 변이 수직인 섹션(기록 목록)은 왼쪽 변 + [leftGap]이다.
class TacticalSlotSpec {
  const TacticalSlotSpec({
    required this.top,
    required this.height,
    required this.leftGap,
    required this.rightGap,
  });

  final double top;
  final double height;
  final double leftGap;
  final double rightGap;
}

/// 섹션 안 좌표(시안 Tactical 값, 각 섹션 윗변 기준).
///
/// 창이 기준보다 작으면 [scaleFor] 비율로 세로 위치 · 높이를 함께 줄이고, 요소 내용은 같은 비율로 줄여 그린다(통계 ·
/// 계획 만들기 A 레일과 같은 규칙 — 화면 전체를 한 번에 줄이지 않는다).
abstract final class TacticalMetrics {
  /// 시안 섹션 높이(1208 × 94/96).
  static const referenceHeight = 1208 * 94 / 96;

  /// 시안 콘텐츠 캔버스(헤더 아래).
  static const referenceWidth = 2560.0;
  static const referenceCanvasHeight = 1208.0;

  // --- 왼쪽 기록 목록 -------------------------------------------------------

  /// 제목 줄(시안 (20, 229.2, 736×36)): "기록" · 하위 seg · 버튼. 오른쪽은 윗변 높이 사선(796.5)에서 40.5.
  static const recordsTitle = TacticalSlotSpec(
    top: 20,
    height: 36,
    leftGap: 20,
    rightGap: 40.5,
  );

  /// 필터(SA1 A8, 사용자 선택 시안 A 2026-11-02): 옛 칩 줄(시안 (20, 279.2), 칩 24)을 지우고 목록 평행사변형 왼쪽 위
  /// 삼각형에 한 줄씩 쌓는다(전체 → 공격 · 방어 → 승 · 패 → 이번 시즌 → 상대). 줄 높이 24 · 간격 6, 왼쪽은 섹션 왼쪽 변
  /// + 20(옛 칩 줄과 같음), 위는 목록 위, 오른쪽 끝은 그 줄 아래 높이의 목록 왼쪽 사선 − 8.
  static const filterLineHeight = 24.0;
  static const filterLineGap = 6.0;
  static const filterLeftGap = 20.0;
  static const filterSlantGap = 8.0;
  static const filterChipGap = 6.0;

  /// 이관 안내 띠(시안에 없음 — FE6-a 후보 띠 문법, 목록 위). 있으면 목록이 그만큼 내려간다. A8부터 옛 칩 줄 자리(70)에서
  /// 시작한다.
  static const migrationBandTop = 70.0;
  static const migrationBandHeight = 92.0;
  static const migrationBandGap = 10.0;

  /// 목록 viewport(시안 `.rsw-rec` (14, 323.2, 761.9×1050.8)): 아래 18, 오른쪽은 viewport 윗변 높이의 사선에서 4. 위는
  /// A8에서 옛 칩 줄 자리 70(시안 114 − 칩 줄 24 − 간격 20)으로 올렸다. 모양은 오른쪽 변과 나란한 평행사변형이다(왼쪽 변도
  /// 80° `/`, viewport 아래 왼쪽 = 왼쪽 변 + 14).
  static const listTop = 70.0;
  static const listBottomGap = 18.0;
  static const listLeft = 14.0;
  static const listRailGap = 4.0;

  /// 기록 행(시안 `.rsr-rec`): 높이 128, 간격 8. A8부터 translate(폭 일정 = viewport 바닥 행 폭, 위 행일수록 오른쪽으로
  /// 밀림) · 평행사변형 행이다.
  static const rowHeight = 128.0;
  static const rowGap = 8.0;
  static const rowScrollbarReserve = 18.0;

  /// 행 내용(시안 `.rc`): 왼쪽 16(A8부터 행 왼쪽 사선 위끝에서), 오른쪽 35.
  static const rowContentLeft = 16.0;
  static const rowContentRight = 35.0;

  // --- 가운데 아래 기록 작성 --------------------------------------------------

  /// 머리 줄(시안 (797.9, 457.2, 1052.9×36)): 종류 · 시각, 시즌 칩, 공격/방어 칩.
  static const editorHeader = TacticalSlotSpec(
    top: 20,
    height: 36,
    leftGap: 24,
    rightGap: 24,
  );

  /// "상대 방어 덱 · 공개 슬롯 + 지난 기록" + (i)(시안 (795.3, 507.2, 1042.6×24)).
  static const opponentCaption = TacticalSlotSpec(
    top: 70,
    height: 24,
    leftGap: 28,
    rightGap: 28,
  );

  /// 상대 유저 · 상대 덱 · 출처 범례(시안 `.srow` (766.2, 537.2, 1070.5×136), 안쪽 34).
  static const opponentRow = TacticalSlotSpec(
    top: 100,
    height: 136,
    leftGap: 24,
    rightGap: 24,
  );

  /// "내 공격 덱 · 위치 포함"(시안 (762.2, 683.2, 1046.8×24), 안쪽 14.2).
  static const myCaption = TacticalSlotSpec(
    top: 246,
    height: 24,
    leftGap: 26,
    rightGap: 26,
  );

  /// 내 덱 + "지난 기록 덱 복사" · "족보에서 가져오기"(시안 `.srow` (733.4, 713.2, 1072.3×146), 안쪽 35.7).
  static const myRow = TacticalSlotSpec(
    top: 276,
    height: 146,
    leftGap: 24,
    rightGap: 24,
  );

  /// 결과 seg · 시도 횟수(시안 (717.5, 869.2, 1060.7×80), 안쪽 24.1).
  static const resultRow = TacticalSlotSpec(
    top: 432,
    height: 80,
    leftGap: 24,
    rightGap: 24,
  );

  /// 메모(시안 `.srow` (704.5, 959.2, 1057.9×64), 안쪽 21.3).
  static const memoRow = TacticalSlotSpec(
    top: 522,
    height: 64,
    leftGap: 24,
    rightGap: 24,
  );

  /// 저장 · 복제 · (삭제) · 연결 안내(시안 (692.5, 1039.2, 1055.7×52), 안쪽 19.2).
  static const actionRow = TacticalSlotSpec(
    top: 602,
    height: 52,
    leftGap: 24,
    rightGap: 24,
  );

  /// 기록 작성 덱 칸 배수(TA1 A2, 사용자 피드백 2026-11-02 — 시안 값의 1.2배). 칸 폭 · 초상 · 라벨 · 이름 · 간격을 함께 키운다.
  static const editorDeckScale = 1.2;

  /// 상대 덱 칸 73×59, 내 덱 칸 83×67(시안 `.deck` 폭 92)의 [editorDeckScale]배.
  static const opponentSlotPortrait = (
    width: 73.0 * editorDeckScale,
    height: 59.0 * editorDeckScale,
  );
  static const mySlotPortrait = (
    width: 83.0 * editorDeckScale,
    height: 67.0 * editorDeckScale,
  );
  static const deckSlotWidth = 92.0 * editorDeckScale;

  /// 상대 줄 · 내 덱 줄 안쪽(시안 34 · 35.7)과 상대 유저 상자 폭 150. 내 덱은 상대 덱과 같은 x 열에 놓고(TA1 A1), 그 왼쪽 빈자리
  /// (상대 유저 상자 아래 열)에 "지난 기록 덱 복사" · "족보에서 가져오기"를 둔다(사용자 결정 2026-11-02).
  static const opponentRowInset = 34.0;
  static const myRowInset = 35.7;
  static const opponentBoxWidth = 150.0;

  /// 상대 유저 상자 뒤 간격 14 · 구분선 1 · 간격 14.
  static const opponentDeckLead = opponentBoxWidth + 14 + 1 + 14;

  /// 내 덱 왼쪽 버튼 열 폭(상대 유저 상자 열 왼쪽 ~ 내 덱 첫 칸 앞 14).
  static const myDeckActionsWidth = opponentDeckLead - 14;

  // --- 가운데 위 로비 스캔(FE9-c) · 오른쪽 족보 제목 ----------------------

  /// 로비 스캔 제목 줄(시안 (838.1, 229.2, 1052.9×36), 안쪽 16.3).
  static const lobbyTitle = TacticalSlotSpec(
    top: 20,
    height: 36,
    leftGap: 24,
    rightGap: 24,
  );

  /// 로비 카드 줄 자리(시안 첫 카드 (817.0, 281.2, 356.5×104)의 왼쪽 아래 사선 간격 24 ~ 셋째 카드 오른쪽). FE9-c: 카드 3장 ·
  /// 빈 상태 문구.
  static const lobbyBody = TacticalSlotSpec(
    top: 72,
    height: 104,
    leftGap: 24,
    rightGap: 24,
  );

  /// 로비 카드(시안 x 817.0 · 1171.2 · 1525.3, 폭 356.5 — 이웃 카드와 사선 2.35px가 겹친다). 작은 창에서는 [lobbyBody] 폭에
  /// 맞춰 같은 비율로 줄인다.
  static const lobbyCardWidth = 356.5;
  static const lobbyCardStep = 354.15;

  /// 세 카드가 차지하는 폭(시안 1064.8).
  static const lobbyCardsSpan = lobbyCardStep * 2 + lobbyCardWidth;

  /// 카드 안쪽 여백(시안 28.3)과 공개 칸 초상(44×36).
  static const lobbyCardPadding = 28.3;
  static const lobbyCardPortrait = (width: 44.0, height: 36.0);

  /// 방어 이력 플라이아웃(시안 `.fly.dl`): 카드 왼쪽에 맞춰 카드 아래 12, 폭 540, 꼬리(11×11 45°)는 왼쪽 36 · 위 −6.
  /// 안쪽 14/16/12, 줄 간격 8, 머리 17, 줄 42.8(현재 구간 53.4 — "현재" 칩), 아래 줄 18.4, 초상 36×29.
  static const lobbyFlyoutGap = 12.0;
  static const lobbyFlyoutWidth = 540.0;
  static const lobbyFlyoutArrowLeft = 36.0;
  static const lobbyFlyoutPaddingTop = 14.0;
  static const lobbyFlyoutPaddingX = 16.0;
  static const lobbyFlyoutPaddingBottom = 12.0;
  static const lobbyFlyoutSpacing = 8.0;
  static const lobbyFlyoutHeaderHeight = 17.0;
  static const lobbyFlyoutRowHeight = 42.8;
  static const lobbyFlyoutCurrentRowHeight = 53.4;
  static const lobbyFlyoutFooterHeight = 18.4;
  static const lobbyFlyoutPortrait = (width: 36.0, height: 29.0);

  /// 플라이아웃이 창 가장자리에서 떨어지는 최소 거리.
  static const lobbyFlyoutMargin = 8.0;

  /// 줄 [rows]개(첫 줄이 [current]면 "현재" 칩 높이)인 플라이아웃의 설계 높이.
  static double lobbyFlyoutHeight(int rows, {required bool current}) {
    final body = rows == 0
        ? 0.0
        : (current ? lobbyFlyoutCurrentRowHeight : lobbyFlyoutRowHeight) +
              (rows - 1) * lobbyFlyoutRowHeight +
              rows * lobbyFlyoutSpacing;
    return lobbyFlyoutPaddingTop +
        lobbyFlyoutHeaderHeight +
        body +
        lobbyFlyoutSpacing +
        lobbyFlyoutFooterHeight +
        lobbyFlyoutPaddingBottom;
  }

  /// 창 선택 패널(FD-155, 홈과 같은 설계 크기 719.5)은 S4(족보) 섹션 rect 폭의 719.5 / 826.7배 자리에 오른쪽 위로 붙는다.
  static const connectPanelWidthFactor = 719.5 / (31 * 2560 / 96);

  /// 족보 제목 줄(시안 `.plain` (1956.7, 229.2, 581.3×36), 안쪽 18.3).
  static const jokboTitle = TacticalSlotSpec(
    top: 20,
    height: 36,
    leftGap: 24,
    rightGap: 22,
  );

  /// 족보 첫 행 자리(시안 `.row` (1944.3, 271.2, 593.7×64)). 이관 전에는 여기에 "준비 중"(FE9-a 모습 그대로), 그 밖에는
  /// "대상 방어 덱" 줄(FE9-d: 상대 이름 · 덱 6칸 40×32 · 빈칸 안내, 안쪽 23.3).
  static const jokboBody = TacticalSlotSpec(
    top: 62,
    height: 64,
    leftGap: 24,
    rightGap: 22,
  );

  // --- 오른쪽 족보 (FE9-d) ----------------------------------------------------

  /// KPI 4칸(시안 `.row` (1927.8, 345.2, 610.2×84), 안쪽 26.8): 방어 유저 · 연결 족보 · 최신 검증 · 숨은 편성 다양성.
  static const jokboKpi = TacticalSlotSpec(
    top: 136,
    height: 84,
    leftGap: 24,
    rightGap: 22,
  );

  /// 끌기 안내(시안 `.plain` (1922.5, 437.2, 615.5×22), 안쪽 15.9).
  static const jokboHint = TacticalSlotSpec(
    top: 228,
    height: 22,
    leftGap: 24,
    rightGap: 22,
  );

  /// 족보 카드(시안 `.row` 첫 행 (1898.9, 465.2, 639.1×128), 안쪽 34.6): 간격 8, 아래로 갈수록 왼쪽 사선을 따라 넓어진다.
  /// 높이는 TA1 A5로 키운 덱 칸(88×72)에 맞춰 128 → 140.
  static const jokboCardTop = 256.0;
  static const jokboCardHeight = 140.0;
  static const jokboCardGap = 8.0;
  static const jokboCardPadding = 34.6;

  /// 카드 목록 아래 여백(섹션 아랫변에서). 넘치는 카드는 "족보 n개 중 k개" 한 줄로 알린다.
  static const jokboListBottomGap = 18.0;
  static const jokboMoreHeight = 22.0;

  /// 카드 덱 칸(시안 44×36 → TA1 A5 2배 88×72 — 첫 카드 내용 폭 567을 채운다), 고스트 덱 칸 40×32.
  static const jokboCardPortrait = (width: 88.0, height: 72.0);
  static const jokboSmallPortrait = (width: 40.0, height: 32.0);

  /// 대상 덱 줄 칸(시안 40×32 → TA1 A6 70×56): 빈칸 글자를 지우고 안내를 (i)로 옮긴 폭을 채운다(줄 높이 64 그대로).
  static const jokboTargetPortrait = (width: 70.0, height: 56.0);

  /// 끌기 고스트(시안 (1162, 739, 448×104), rotate −2.5°). 포인터는 고스트 안 (237, 90)에 있다(시안 커서 위치).
  static const jokboGhostWidth = 448.0;
  static const jokboGhostHeight = 104.0;
  static const jokboGhostAnchor = (dx: 237.0, dy: 90.0);
  static const jokboGhostTurns = -2.5 / 360;

  /// 놓기 힌트 알약(시안 (783, 679), 높이 26): 내 덱 줄 자리(733.4, 713.2)에서 (+49.6, −34.2).
  /// 놓을 자리 강조는 내 덱 줄 자리를 6씩 넓힌 사선 행(시안 (727.4, 707.2, 1084.3×158)).
  static const dropPillOffset = (dx: 49.6, dy: -34.2);
  static const dropPillHeight = 26.0;
  static const dropHighlightInflate = 6.0;

  /// 기준보다 작은 창에서 세로 값 · 내용을 줄이는 비율(0.4~1). 가로 · 세로 중 더 줄어든 쪽을 따른다.
  static double scaleFor(double canvasWidth, double canvasHeight) => [
    canvasWidth / referenceWidth,
    canvasHeight / referenceCanvasHeight,
    1.0,
  ].reduce((a, b) => a < b ? a : b).clamp(0.4, 1.0).toDouble();
}

/// 전술대항전 분석 화면 3-Section(FE9-e, 시안 Tactical-Analysis, G 보고서 §2.1).
///
/// - 왼쪽 공개 방어 시그니처 `tactical-analysis-signatures` (0, 209.2, 560, 1182.8): 왼쪽 면 사다리꼴, 0~21칸.
///   윗변 0→560, 아랫변 0→351.4. 시안과 같다.
/// - 가운데 족보 상세 `tactical-analysis-jokbo` (375.4, 209.2, 1569.1, 1182.8): 위 · 아래 모두 닿는 평행사변형. 주 부착면은
///   아래다(FD-130 워커 재량 — intro 80° · outro 260°). rect 7~75칸 안에서 아래 면 구간을 10+72칸으로 골랐다. 꼭짓점 아랫변
///   375.6→1735.6, 윗변 584.1→1944.1. 시안(375.4→1736.0, 584.0→1944.5)과 0.4px 안. rect 나머지는 path 밖이라 그리지 않는다.
/// - 오른쪽 상대 카드 `tactical-analysis-opponent` (1760, 209.2, 800, 1182.8): 오른쪽 면 사다리꼴, 66~96칸. 윗변 1968.6→2560,
///   아랫변 1760→2560. 시안과 같다.
/// 시안 그리기 순서는 족보 상세 → 시그니처 → 상대 카드다(서로 겹치지 않는다).
final SectionStudioDocument tacticalAnalysisStudioDocument =
    SectionStudioDocument(
      headerRows: 12,
      viewport: 'standard',
      showGrid: false,
      showSafeArea: true,
      selectedElementId: tacticalAnalysisJokboSectionId,
      placementGap: 0,
      elements: const [
        SectionCanvasElement(
          id: tacticalAnalysisJokboSectionId,
          label: '족보 상세',
          rect: SectionGridRect(7, 2, 68, 94),
          spec: AttachedSectionSpec(
            mode: SectionShapeMode.parallelogram,
            face: SectionAttachmentFace.bottom,
            faceStart: 10,
            faceSpan: 72,
            height: 96,
          ),
        ),
        SectionCanvasElement(
          id: tacticalAnalysisSignaturesSectionId,
          label: '공개 방어 시그니처',
          rect: SectionGridRect(0, 2, 21, 94),
          spec: AttachedSectionSpec(
            mode: SectionShapeMode.trapezoid,
            face: SectionAttachmentFace.left,
            faceSpan: 96,
            height: 96,
          ),
        ),
        SectionCanvasElement(
          id: tacticalAnalysisOpponentSectionId,
          label: '상대 카드',
          rect: SectionGridRect(66, 2, 30, 94),
          spec: AttachedSectionSpec(
            mode: SectionShapeMode.trapezoid,
            face: SectionAttachmentFace.right,
            faceSpan: 96,
            height: 96,
          ),
        ),
      ],
    );

/// 왼쪽 공개 방어 시그니처 목록.
const tacticalAnalysisSignaturesSectionId = 'tactical-analysis-signatures';

/// 가운데 족보 상세(주 부착면 아래, FD-130).
const tacticalAnalysisJokboSectionId = 'tactical-analysis-jokbo';

/// 오른쪽 상대 카드.
const tacticalAnalysisOpponentSectionId = 'tactical-analysis-opponent';

SectionCanvasElement tacticalAnalysisSection(String id) =>
    tacticalAnalysisStudioDocument.elements.firstWhere(
      (element) => element.id == id,
    );

/// 하위 화면 전환 모션 방향(§1.4 부착면 표, FE9-a 발견 10): 왼쪽 0/180 · 위 260/80 · 아래 80/260 · 오른쪽 180/0.
/// 분석 가운데 족보 상세 · 슬롯 가운데 슬롯별 통계는 위 · 아래 모두 닿아 주 부착면 아래(FD-130)를 따른다.
({double intro, double outro}) tacticalSectionMotion(String id) => switch (id) {
  tacticalRecordsSectionId ||
  tacticalAnalysisSignaturesSectionId ||
  tacticalSlotsDeckSectionId => (intro: 0, outro: 180),
  tacticalLobbySectionId => (intro: 260, outro: 80),
  tacticalEditorSectionId ||
  tacticalAnalysisJokboSectionId ||
  tacticalSlotsStatsSectionId => (intro: 80, outro: 260),
  _ => (intro: 180, outro: 0),
};

/// 분석 화면 섹션 안 좌표(시안 Tactical-Analysis 값, 각 섹션 윗변 기준). 작은 창 규칙은 [TacticalMetrics.scaleFor]와 같다.
abstract final class TacticalAnalysisMetrics {
  // --- 왼쪽 시그니처 -----------------------------------------------------------

  /// 제목 줄(시안 (20, 229.2)): "공개 방어 시그니처" 18px + 칩 "최근 30일".
  static const signaturesTitle = TacticalSlotSpec(
    top: 20,
    height: 36,
    leftGap: 20,
    rightGap: 24,
  );

  /// 시그니처 목록 viewport: 첫 행 (14, 279.2), 행 오른쪽은 행 윗변 높이 사선에서 22(시안 첫 행 폭 511.7).
  static const listTop = 70.0;
  static const listLeft = 14.0;
  static const listRailGap = 4.0;
  static const listBottomGap = 18.0;

  /// 시그니처 행(시안 `button.btn.ghost` 86, 간격 8): 첫 행 폭 511.7 = viewport − 18(스크롤바 자리). 높이는 TA1 A9로 키운
  /// 공개 칸에 맞춰 86 → 104.
  static const rowHeight = 104.0;
  static const rowGap = 8.0;
  static const rowScrollbarReserve = 18.0;

  /// 행 안쪽(시안 왼쪽 16, 오른쪽 27.2), 공개 칸 초상(시안 42×34 → TA1 A9 1.5배 63×51 — viewport 맨 아래 가장 좁은 행
  /// 내용 폭 약 275에 세 칸 · 구분선 · 관측 시각이 들어간다).
  static const rowContentLeft = 16.0;
  static const rowContentRight = 27.2;
  static const rowPortrait = (width: 63.0, height: 51.0);

  // --- 가운데 족보 상세(평행사변형: 행 왼쪽 = 행 아래 높이의 왼쪽 사선 + 24, 오른쪽 = 행 위 높이의 오른쪽 사선 − 23.6) ---

  static TacticalSlotSpec _jokbo(double top, double height) =>
      TacticalSlotSpec(top: top, height: height, leftGap: 24, rightGap: 23.6);

  static TacticalSlotSpec _jokboCaption(double top) =>
      TacticalSlotSpec(top: top, height: 24, leftGap: 26, rightGap: 25.5);

  /// 제목 줄(시안 (597.4, 229.2, 1319.6×40), 안쪽 17.1): 족보 이름 · 편집 · 칩.
  static final jokboTitle = _jokbo(20, 40);

  /// 상대 방어 덱 `.srow`(시안 (571.7, 279.2, 1336.5×136), 안쪽 34). TA1 A10: 덱 칸을 [defenseDeckScale]배로 키우고 줄 높이를
  /// 136 → 170으로 늘렸다(아래 줄은 모두 [defenseRowGrowth]만큼 내려간다).
  static final defenseRow = _jokbo(70, 170);
  static const defenseRowGrowth = 34.0;

  /// 상대 방어 덱 칸 배수(TA1 A10 — 줄 남는 폭을 고려해 시안 값의 1.5배).
  static const defenseDeckScale = 1.5;

  /// 족보 seg 줄(시안 (566.3, 423.2, 1314.6×34), 안쪽 16): 화살표 · 캡션 · seg 4 · "전체 보기 (n)".
  static final segRow = TacticalSlotSpec(
    top: 214 + defenseRowGrowth,
    height: 34,
    leftGap: 26,
    rightGap: 25.5,
  );

  /// 족보 공격 덱 `.srow`(시안 (538.9, 465.2, 1336.5×136), 안쪽 34).
  static final attackRow = _jokbo(256 + defenseRowGrowth, 136);

  /// KPI 6칸(시안 (523.0, 611.2, 1326.7×80), 안쪽 24.1).
  static final kpiRow = _jokbo(402 + defenseRowGrowth, 80);

  /// "N회 내 누적 돌파율"(시안 (518.7, 703.2), 안쪽 14.2) · 막대 3(시안 (507.8, 733.2, 1320.3×44), 안쪽 17.8).
  static final cumulativeCaption = _jokboCaption(494 + defenseRowGrowth);
  static final cumulativeRow = _jokbo(524 + defenseRowGrowth, 44);

  /// "상대별 결과 · 같은 방어 덱을 쓰는 유저"(시안 (503.9, 787.2)) · 행 42 간격 6(시안 첫 행 (493.4, 817.2)), 4행.
  static final opponentsCaption = _jokboCaption(578 + defenseRowGrowth);
  static const opponentRowTop = 608.0 + defenseRowGrowth;
  static const opponentRowHeight = 42.0;
  static const opponentRowStep = 48.0;
  static const opponentRowCount = 4;
  static TacticalSlotSpec opponentRow(int index) =>
      _jokbo(opponentRowTop + index * opponentRowStep, opponentRowHeight);

  /// "수명 · 신선도"(시안 (431.2, 1199.2)) · 한 줄(시안 (420.4, 1229.2, 1320.3×44), 안쪽 17.8). 그 위 "대체 학생 허용도"
  /// 자리(시안 1017.2~1185.2)는 FD-127로 그리지 않는다.
  static final lifetimeCaption = _jokboCaption(990 + defenseRowGrowth);
  static final lifetimeRow = _jokbo(1020 + defenseRowGrowth, 44);

  /// 덱 칸 초상 73×59(시안 `.deck` 폭 92).
  static const deckPortrait = (width: 73.0, height: 59.0);

  // --- 오른쪽 상대 카드(왼쪽 = 행 아래 높이의 왼쪽 사선 + 24, 오른쪽 22) --------------

  static TacticalSlotSpec _opponent(double top, double height) =>
      TacticalSlotSpec(top: top, height: height, leftGap: 24, rightGap: 22);

  /// 제목(시안 `.plain` (1982.0, 229.2, 556×40), 안쪽 19.1).
  static final opponentTitle = _opponent(20, 40);

  /// "공개 방어 · 이력"(시안 (1976.3, 277.2)) · 이력 행(시안 `.row` (1965.4, 307.2, 572.6×56), 안쪽 21.9).
  static final historyCaption = _opponent(68, 24);
  static final historyRow = _opponent(98, 56);

  /// "추정 숨은 스트라이커 2~4번 (추정값)"(시안 (1959.8, 371.2)) · 행 44 간격 6(시안 첫 행 (1951.0, 401.2)) 4행 · 근거 줄
  /// (시안 (1918.2, 601.2, 619.8×30)).
  static final hiddenCaption = _opponent(162, 24);
  static const hiddenRowTop = 192.0;
  static const hiddenRowHeight = 44.0;
  static const hiddenRowStep = 50.0;
  static const hiddenRowCount = 4;
  static TacticalSlotSpec hiddenRow(int index) =>
      _opponent(hiddenRowTop + index * hiddenRowStep, hiddenRowHeight);
  static final hiddenBasis = _opponent(392, 30);

  /// "변경 감지"(시안 (1912.2, 641.2)) · 행(시안 `.row` (1898.8, 671.2, 639.2×70), 안쪽 24.3).
  static final changeCaption = _opponent(432, 24);
  static final changeRow = _opponent(462, 70);

  /// "이 유저에게 유효한 족보"(시안 (1892.8, 751.2)) · 행 간격 6(시안 첫 행 (1875.5, 781.2), 안쪽 28.2) 2행. TA1 A12(사용자
  /// 결정 2026-11-02 — 기억 카드 위 그리드): 덱 칸 46×37 → 2배 92×74(첫 행 내용 폭 620 안), 행 높이 92 → 118.
  static final effectiveCaption = _opponent(542, 24);
  static const effectiveRowTop = 572.0;
  static const effectiveRowHeight = 118.0;
  static const effectiveRowStep = 124.0;
  static const effectiveRowCount = 2;
  static const effectivePortrait = (width: 92.0, height: 74.0);
  static TacticalSlotSpec effectiveRow(int index) =>
      _opponent(effectiveRowTop + index * effectiveRowStep, effectiveRowHeight);

  /// "기억 카드"(시안 (1852.9, 977.2)) · 행(시안 `.row` (1838.5, 1007.2, 699.5×76), 안쪽 25.4). 유효한 족보 행이 늘어난
  /// 만큼(2행 × 26) 내려간다.
  static final memoryCaption = _opponent(768 + 52, 24);
  static final memoryRow = _opponent(798 + 52, 76);

  // --- 족보 전체 보기 팝업(시안 Tactical-Analysis-All) -------------------------

  /// 패널(시안 left 941 · top 467 · 폭 940): "전체 보기" 버튼 아래 12, 패널 오른쪽 = 버튼 오른쪽 + 16, 꼬리는 패널 오른쪽에서 120.
  static const allPanelWidth = 940.0;
  static const allPanelGap = 12.0;
  static const allPanelOutset = 16.0;
  static const allPanelTailInset = 120.0;

  /// 화면 가장자리 여백(팝업이 화면 밖으로 나가지 않게).
  static const allPanelMargin = 8.0;

  /// 순위 행 덱 칸 40×32.
  static const allRowPortrait = (width: 40.0, height: 32.0);
}

/// 전술대항전 슬롯 통계 화면 3-Section(FE9-g, 시안 Tactical-Slots, G 보고서 §4.1).
///
/// - 왼쪽 내 방어 덱 `tactical-slots-deck` (0, 209.2, 800, 1182.8): 왼쪽 면 사다리꼴, 0~30칸. 윗변 0→800, 아랫변 0→591.4.
///   시안과 같다(기록 목록과 같은 칸).
/// - 가운데 슬롯별 통계 `tactical-slots-stats` (615.4, 209.2, 1329.1, 1182.8): 위 · 아래 모두 닿는 평행사변형. 주 부착면은
///   아래다(FD-130 워커 재량 — intro 80° · outro 260°, 분석 가운데와 같다). rect 19~75칸 안에서 아래 면 구간을 7+72칸으로 골랐다.
///   꼭짓점 아랫변 615.6→1735.6, 윗변 824.1→1944.1. 시안(615.4→1736.0, 824.0→1944.5)과 0.4px 안. rect 나머지는 path 밖이라
///   그리지 않는다.
/// - 오른쪽 궁합 · 카운터 `tactical-slots-counter` (1760, 209.2, 800, 1182.8): 오른쪽 면 사다리꼴, 66~96칸. 분석 상대 카드와 같은 칸.
/// 시안 그리기 순서는 슬롯별 통계 → 내 방어 덱 → 궁합 · 카운터다(서로 겹치지 않는다).
final SectionStudioDocument tacticalSlotsStudioDocument = SectionStudioDocument(
  headerRows: 12,
  viewport: 'standard',
  showGrid: false,
  showSafeArea: true,
  selectedElementId: tacticalSlotsStatsSectionId,
  placementGap: 0,
  elements: const [
    SectionCanvasElement(
      id: tacticalSlotsStatsSectionId,
      label: '슬롯별 통계',
      rect: SectionGridRect(19, 2, 56, 94),
      spec: AttachedSectionSpec(
        mode: SectionShapeMode.parallelogram,
        face: SectionAttachmentFace.bottom,
        faceStart: 7,
        faceSpan: 72,
        height: 96,
      ),
    ),
    SectionCanvasElement(
      id: tacticalSlotsDeckSectionId,
      label: '내 방어 덱',
      rect: SectionGridRect(0, 2, 30, 94),
      spec: AttachedSectionSpec(
        mode: SectionShapeMode.trapezoid,
        face: SectionAttachmentFace.left,
        faceSpan: 96,
        height: 96,
      ),
    ),
    SectionCanvasElement(
      id: tacticalSlotsCounterSectionId,
      label: '궁합 · 카운터',
      rect: SectionGridRect(66, 2, 30, 94),
      spec: AttachedSectionSpec(
        mode: SectionShapeMode.trapezoid,
        face: SectionAttachmentFace.right,
        faceSpan: 96,
        height: 96,
      ),
    ),
  ],
);

/// 왼쪽 내 방어 덱(슬롯 클릭 · 내 방어 기록의 덱 목록).
const tacticalSlotsDeckSectionId = 'tactical-slots-deck';

/// 가운데 슬롯별 통계(주 부착면 아래, FD-130).
const tacticalSlotsStatsSectionId = 'tactical-slots-stats';

/// 오른쪽 궁합 · 카운터.
const tacticalSlotsCounterSectionId = 'tactical-slots-counter';

SectionCanvasElement tacticalSlotsSection(String id) =>
    tacticalSlotsStudioDocument.elements.firstWhere(
      (element) => element.id == id,
    );

/// 슬롯 통계 화면 섹션 안 좌표(시안 Tactical-Slots 값, 각 섹션 윗변 기준). 작은 창 규칙은 [TacticalMetrics.scaleFor]와 같다.
abstract final class TacticalSlotsMetrics {
  // --- 왼쪽 내 방어 덱 ---------------------------------------------------------

  /// 제목 줄(시안 (20, 229.2)): "내 방어 덱 · 슬롯 클릭" 18px.
  static const deckTitle = TacticalSlotSpec(
    top: 20,
    height: 36,
    leftGap: 20,
    rightGap: 24,
  );

  /// 덱 6칸(시안 (20, 279.2), `.deck` 폭 108 · 사이 10 · 초상 108×87.4, 4번과 SP1 사이 구분선 1×97).
  static const deckRow = TacticalSlotSpec(
    top: 70,
    height: 122,
    leftGap: 20,
    rightGap: 24,
  );
  static const deckSlotWidth = 108.0;
  static const deckSlotGap = 10.0;
  static const deckPortrait = (width: 108.0, height: 87.4);
  static const deckDividerHeight = 97.0;

  /// 칩 줄(시안 (20, 426.2), 칩 24).
  static const deckChips = TacticalSlotSpec(
    top: 217,
    height: 24,
    leftGap: 20,
    rightGap: 24,
  );

  /// 목록 캡션(시안 `.cap` (20, 472.2) — 시안 "이 자리의 대체 학생" 자리, FD-133 내 방어 기록의 덱 목록).
  static const deckListCaption = TacticalSlotSpec(
    top: 263,
    height: 20,
    leftGap: 20,
    rightGap: 24,
  );

  /// 덱 목록 viewport: 첫 행 (14, 498.2), 행 오른쪽은 행 윗변 높이 사선에서 22(시안 첫 행 폭 713 = viewport − 18).
  static const listTop = 289.0;
  static const listLeft = 14.0;
  static const listRailGap = 4.0;
  static const listBottomGap = 18.0;

  /// 덱 목록 행(시안 `button.btn.ghost` 56, 간격 6), 안쪽 왼쪽 16 · 오른쪽 21.9. TA1 A13: 덱 칸을 [deckListPortrait](시안 36×29의
  /// 1.5배 — viewport 맨 아래 가장 좁은 행 내용 폭 약 520에 여섯 칸 · 전적 글자가 들어간다)로 키우고 행 높이 56 → 72.
  static const rowHeight = 72.0;
  static const rowGap = 6.0;
  static const rowScrollbarReserve = 18.0;
  static const rowContentLeft = 16.0;
  static const rowContentRight = 21.9;
  static const deckListPortrait = (width: 54.0, height: 43.5);

  /// 작은 초상 36×29(자리별 배치 캡션).
  static const rowPortrait = (width: 36.0, height: 29.0);

  // --- 가운데 슬롯별 통계(평행사변형: 행 왼쪽 = 행 아래 높이의 왼쪽 사선 + 24, 오른쪽 = 행 위 높이의 오른쪽 사선 − 23.5) ---

  static TacticalSlotSpec _stats(double top, double height) =>
      TacticalSlotSpec(top: top, height: height, leftGap: 24, rightGap: 23.5);

  static TacticalSlotSpec _statsCaption(double top, [double height = 24]) =>
      TacticalSlotSpec(top: top, height: height, leftGap: 26, rightGap: 25.5);

  /// 제목 줄(시안 (847.3, 229.2, 1060.6×36)): "슬롯별 통계" 19px · (i) · 칩 자리.
  static const statsTitle = TacticalSlotSpec(
    top: 20,
    height: 36,
    leftGap: 33,
    rightGap: 32.7,
  );

  /// 사용 막대 행(시안 첫 행 (821.9, 281.2, 1086×76), 안쪽 23.4, 간격 4) 5행, 초상 86×70. TA1 A18: 초상 위아래에 10씩 여백이
  /// 남게 행 높이 76 → 90(아래 묶음은 모두 [usageGrowth]만큼 내려간다).
  static const usageRowTop = 72.0;
  static const usageRowHeight = 90.0;
  static const usageRowStep = 94.0;
  static const usageRowCount = 5;
  static const usageRowPadding = 23.4;
  static const usagePortrait = (width: 86.0, height: 70.0);
  static TacticalSlotSpec usageRow(int index) =>
      _stats(usageRowTop + index * usageRowStep, usageRowHeight);
  static const usageGrowth = (94.0 - 80.0) * usageRowCount;

  /// "선택한 캐릭터의 자리별 배치 통계"(시안 (759.4, 689.2, 1074.6×34), 안쪽 16, 초상 36×29) · 자리 막대(시안 (748.6, 729.2,
  /// 1080.3×44), 안쪽 17.8, 묶음 폭 230).
  static final positionCaption = _statsCaption(480 + usageGrowth, 34);
  static final positionRow = _stats(520 + usageGrowth, 44);

  /// "위치별 방어 성공률 · 배치 민감도"(시안 (744.2, 785.2)) · KPI 5칸(시안 (728.8, 815.2, 1084.9×70), 안쪽 22.3).
  static final resultCaption = _statsCaption(576 + usageGrowth);
  static final resultRow = _stats(606 + usageGrowth, 70);

  /// "n번 메타 집중도"(시안 (724.5, 897.2)) · 쌓은 막대(시안 (716.1, 927.2, 1077.9×30), 안쪽 15.3).
  static final metaCaption = _statsCaption(688 + usageGrowth);
  static final metaRow = _stats(718 + usageGrowth, 30);

  // --- 오른쪽 궁합 · 카운터(왼쪽 = 행 아래 높이의 왼쪽 사선 + 24, 오른쪽 22) ---------------

  static TacticalSlotSpec _counter(double top, double height) =>
      TacticalSlotSpec(top: top, height: height, leftGap: 24, rightGap: 22);

  /// 제목(시안 `.plain` (1982.7, 229.2, 555.3×36), 안쪽 18.3).
  static final counterTitle = _counter(20, 36);

  /// "…와 자주 같이 쓰이는 학생 (리프트)"(시안 (1976.7, 275.2)) · 행 44 간격 6(시안 첫 행 (1967.9, 305.2)) 4행.
  static final liftCaption = _counter(66, 24);
  static TacticalSlotSpec liftRow(int index) => _counter(96 + index * 50, 44);

  /// "이 방어 덱을 가장 자주 뚫은 공격 학생"(시안 (1934.7, 513.2)) · 행 간격 6(시안 첫 행 (1925.9, 543.2)) 3행. TA1 A15: 초상
  /// 36×29의 1.4배([breakerPortrait]), 행 높이 44 → 56(아래 묶음은 모두 [breakerGrowth]만큼 내려간다).
  static final breakerCaption = _counter(304, 24);
  static const breakerRowCount = 3;
  static const breakerPortrait = (width: 36.0 * 1.4, height: 29.0 * 1.4);
  static TacticalSlotSpec breakerRow(int index) =>
      _counter(334 + index * 62, 56);
  static const breakerGrowth = (62.0 - 50.0) * breakerRowCount;

  /// "공개 슬롯이 유도하는 상대 공격 덱 · Top 3"(시안 (1901.6, 701.2)) · 행 78 간격 6(시안 첫 행 (1886.8, 731.2), 안쪽 25.8) 3행.
  /// 덱 초상 시안 42×34 → TA1 A16 4/3배 56×45.3(첫 행 내용 폭 611에 순위 · 여섯 칸 · 글자 · 칩이 들어간다).
  static final inducedCaption = _counter(492 + breakerGrowth, 24);
  static const inducedRowCount = 3;
  static const inducedPortrait = (width: 56.0, height: 45.3);
  static TacticalSlotSpec inducedRow(int index) =>
      _counter(522 + breakerGrowth + index * 84, 78);

  /// "덱 안정성 · 방어 결과 기준"(시안 (1850.4, 991.2)) · KPI 4칸(시안 (1837.0, 1021.2, 701×70), 안쪽 24.3).
  static final stabilityCaption = _counter(782 + breakerGrowth, 24);
  static final stabilityRow = _counter(812 + breakerGrowth, 70);
}

/// 엑셀 가져오기 · 해석 결과 확인 모달(FE9-f, 시안 Tactical-Import-Excel, G 보고서 §5.1).
///
/// 기준 viewport에서 패널 (500, 348, 1560, 880)은 헤더 아래 작업 영역(y 184~1392)의 가운데다(가운데 (1280, 788)). 작은 창에서는
/// 작업 영역 가장자리 [margin] 안으로 줄이고(가운데 그대로), 안쪽 문자열 표 · 미리보기가 줄어든 높이를 나눠 스크롤한다.
/// 직사각 패널(FD-019 예외), 스크림 rgba(5,9,14,.62)(`BaScrim.excel`), 패널 `BaModalPanel.sheet`(#0f1822 r14, 안쪽 24 28).
abstract final class TacticalExcelImportMetrics {
  static const panelWidth = 1560.0;
  static const panelHeight = 880.0;

  /// 작은 창에서 작업 영역 가장자리와 패널 사이.
  static const margin = 16.0;

  /// 패널 안 묶음 사이. 시안 gap은 18이지만 그대로면 기준 창에서 문자열 표 5줄(시안 상태)이 다 보이지 않아(17px 모자람) 14로
  /// 줄였다(FE9-f 발견). 패널 높이가 [compactHeight]보다 낮으면 [compactGap].
  static const sectionGap = 14.0;
  static const compactGap = 10.0;
  static const compactHeight = 800.0;

  /// 머리 줄 닫기 버튼(32×32).
  static const closeSize = 32.0;

  /// 요약 KPI 칸 안쪽(시안 10 16 10 20, 사선 −10°).
  static const kpiGap = 14.0;

  /// 열 연결 칸(시안 안쪽 8 10, r7, 사이 8) · "열 바꾸기" 28.
  static const columnTileGap = 8.0;
  static const columnButtonHeight = 28.0;

  /// 문자열 표 6열(시안 grid 150 / 150 / 1fr / 266 / 190 / 120, 사이 12, 좌우 안쪽 12).
  static const rawWidth = 150.0;
  static const placeWidth = 150.0;
  static const treatmentWidth = 266.0;
  static const evidenceWidth = 190.0;
  static const applyAllWidth = 120.0;
  static const gridGap = 12.0;
  static const gridPadding = 12.0;

  /// 처리 방법 상자(시안 250×34, 분홍 테두리 .7) · 초상 28×23.
  static const treatmentBoxWidth = 250.0;
  static const treatmentBoxHeight = 34.0;
  static const treatmentPortrait = (width: 28.0, height: 23.0);

  /// 표 한 줄(안쪽 위아래 8 + 34) · 줄 사이 8.
  static const groupRowHeight = 50.0;
  static const groupRowGap = 8.0;

  /// 처리 방법 메뉴 한 줄 · 폭.
  static const menuRowHeight = 32.0;
  static const menuWidth = 300.0;

  /// 미리보기 한 줄(안쪽 6 12, 사이 14, 초상 32×26) · 줄 사이 8 · 보이는 가져올 기록 줄 수(시안 3).
  static const previewRowHeight = 38.0;
  static const previewRowGap = 8.0;
  static const previewPortrait = (width: 32.0, height: 26.0);
  static const previewSampleRows = 3;

  /// 아래 버튼(시안 높이 42, 안쪽 18 · 22) · 체크 상자 16.
  static const footerButtonHeight = 42.0;
  static const checkSize = 16.0;
}
