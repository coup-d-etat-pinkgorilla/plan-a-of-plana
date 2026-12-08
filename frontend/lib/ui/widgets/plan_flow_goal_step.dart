// 계획 만들기 2단계 목표 정하기(FE4-c, 시안 Flow-2-Goals, C 보고서 §2).
//
// - B 본문: 학생 탭 줄(1단계에서 고른 순서, `설정 중`·`완료`·`미설정`), 프리셋 바(인메모리 단계 프리셋 · 한 번에
//   MAX · 직접 입력), 가로 단계 카드(지금 상태 · 단계 카드 · 단계 추가), 현재 → 최종 줄.
// - 단계 카드: 머리(단계 태그 · 이름 인라인 편집 · 상태 칩 · 삭제, 비용 한 줄), LEVEL·STAR·WEAPON·인연 미세 조절,
//   성급 9칸(학생 5 + 전용무기 4), SKILL SUMMARY, EQUIPMENT(티어), ABILITY + "더 보기"(카드에 칸이 없는 목표, FD-072),
//   COST 자리 = 흐린 '심상개화'(PL1 P16, 비용은 머리 한 줄 · 상태 칩만, `stage_results[].cost`·`resources` 디바운스 계산).
// - C 보조: 단계 프리셋 목록, 다른 학생에도 적용(학생별 · 모두), 이 학생 재화 요약.
// - FD-074·FE4-i: 단계 프리셋은 프로필 저장소(FB-14, [RepositoryPresetsController])에 둔다. 프리셋 바 "지금 구성을
//   프리셋으로"가 지금 학생의 단계(이름 + 19키 nullable 원본)를 저장하고, C 행에서 적용·이름 바꾸기·삭제한다. 계획
//   화면 프리셋 관리의 인메모리 프리셋은 저장된 프리셋 뒤에 적용만 할 수 있게 둔다.
// - FD-076: 미보유 학생은 목표 최솟값을 지금 값으로 보고 "모집 필요" 칩만 단다(모집 비용은 FB-9).
// 좌표는 시안(2560×1392, 헤더 184 아래가 캔버스)의 값이다([planFlowProtoRect]). 블록은 시안 크기로 그린 뒤
// 자리에 맞춰 같은 비율로 줄인다(기준 캔버스 2560×1208에서 배율 1).
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../geometry/diagonal_geometry.dart';
import '../kit/ba_chip.dart';
import '../kit/buttons.dart';
import '../kit/diagonal_scrollbar.dart';
import '../kit/diagonal_row.dart';
import '../kit/info_popover.dart';
import '../kit/kit_overlay.dart';
import '../kit/kit_pressable.dart';
import '../kit/portrait_strip.dart';
import '../kit/scroll_viewport_fog.dart';
import '../kit/skew_box.dart';
import '../kit/skew_controls.dart';
import '../kit/titles.dart';
import '../models/plan_flow_draft.dart';
import '../models/plan_flow_goal_editor.dart';
import '../models/planning_models.dart';
import '../models/repository_presets_controller.dart';
import '../studio/plan_flow_studio_layout.dart' show planFlowBodySectionId;
import '../../services/repository_service.dart' show RepositoryPresetStage;
import 'diagonal_media_list_item.dart' show formatDiagonalMediaSkillLevels;
import 'growth_calculator_section.dart' show growthCalculatorCompactNumber;
import 'plan_flow_rail.dart' show planFlowSectionPolygon;
import 'plan_flow_student_step.dart'
    show PlanFlowStoreMessage, planFlowAsideLeftAt, planFlowProtoRect;
import 'plan_goal_stage_card.dart';
import '../tutorial/tutorial_highlight.dart'
    show tutorialHighlightOffset, tutorialHighlightPath;
import '../tutorial/tutorial_script.dart';
import '../tutorial_targets/tutorial_hooks.dart';
import '../kit/ime_caret.dart';
import '../models/planning_warning_text.dart';

// K2: 단계 카드 부품은 `plan_goal_stage_card.dart`로 옮겼다. 사선 path는 그대로 이 파일 이름으로도 쓴다.
export 'plan_goal_stage_card.dart' show planFlowGoalSkewPath;

/// 단계 카드 시안 크기(지금 상태 카드는 폭만 [planFlowGoalCurrentCardWidth]).
const planFlowGoalCardSize = Size(473.3, 716);
const planFlowGoalCurrentCardWidth = 398.5;

/// 단계 카드 사이 간격(시안 x 771.5 → 1134.6 → 1497.7).
const planFlowGoalCardPitch = 363.1;

/// "단계 추가" 세로 버튼 폭.
const planFlowGoalAddWidth = 190.0;

/// C '고른 n명 모두 …' 버튼 높이(줄인 비율 = 그린 높이 / 이 값).
const _applyAllHeight = 44.0;

/// 카드 열 자리(시안 x 483.3 ~ 2051, y 351.2, 높이 716).
const _cardsLeft = 483.3;
const _cardsTop = 351.2;
const _cardsWidth = 2051 - _cardsLeft;
const _stagesLeft = 771.5 - _cardsLeft;

/// PL2 P31: 지금 상태 카드 · 단계 카드를 10% 크게 그린다. 카드 열 자리 높이를 이만큼 늘리고(폭은 그대로라 단계 카드가
/// 보이는 수가 줄면 가로 스크롤), 아래 '현재 → 최종' 제목 · 띠를 늘린 높이만큼 내린다.
const _cardsGrow = 1.1;
const _cardsDesignWidth = _cardsWidth / _cardsGrow;

/// 카드 열이 늘어난 높이(시안 단위).
const _cardsExtra = (716 + _stageBarSpace) * (_cardsGrow - 1);

const _currentCardStroke = Color.fromRGBO(56, 81, 107, 0.6);
const _addFill = Color.fromRGBO(113, 199, 244, 0.06);
const _addStroke = Color.fromRGBO(158, 176, 194, 0.35);

const _mutedStyle = TextStyle(
  fontFamily: AppFonts.body,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: AppType.bodySmallSize,
  fontWeight: AppType.medium,
  color: AppColors.textMuted,
);

const _bodyStyle = TextStyle(
  fontFamily: AppFonts.body,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: AppType.bodySize,
  fontWeight: AppType.semiBold,
  color: AppColors.text,
);

TextStyle _valueStyle(double size, {Color color = AppColors.text}) =>
    TextStyle(
      fontFamily: AppFonts.display,
      fontFamilyFallback: AppFonts.fallback,
      fontSize: size,
      height: 1.05,
      fontWeight: FontWeight.w800,
      color: color,
    );

/// 큰 수(크레딧 18.2M, 재화 1.2K).
String planFlowGoalAmount(int value) => growthCalculatorCompactNumber(value);

/// 단계 카드 비용 한 줄(시안 `크레딧 18.2M · 설계도 170`): 크레딧 + 그다음 많이 드는 재화.
String planFlowGoalCostLine(PlanFlowStageCost cost) {
  final parts = [
    if (cost.credits case final credits?) '크레딧 ${planFlowGoalAmount(credits)}',
  ];
  final others = [
    for (final resource in cost.resources)
      if (!resource.isCredits) resource,
  ]..sort((a, b) => b.required.compareTo(a.required));
  if (others.firstOrNull case final top?) {
    parts.add('${_shortName(top.name)} ${planFlowGoalAmount(top.required)}');
  }
  return parts.isEmpty ? '드는 재화가 없습니다' : parts.join(' · ');
}

String _shortName(String name) {
  final parts = name.split(' · ');
  return parts.length > 1 ? parts.last : name;
}

/// COST 블록 행 순서: 모자라는 재화(많이 모자란 순) → 크레딧 → 나머지(많이 드는 순).
List<PlanFlowStageResource> planFlowGoalCostRows(PlanFlowStageCost cost) {
  final resources = [...cost.resources];
  if (cost.credits case final credits?
      when !resources.any((resource) => resource.isCredits)) {
    resources.add(
      PlanFlowStageResource(
        resourceKey: 'credits',
        name: '크레딧',
        category: 'credits',
        required: credits,
      ),
    );
  }
  int rank(PlanFlowStageResource resource) =>
      (resource.shortageAtEntry ?? 0) > 0
      ? 0
      : resource.isCredits
      ? 1
      : 2;
  return resources..sort((a, b) {
    final byRank = rank(a).compareTo(rank(b));
    if (byRank != 0) return byRank;
    if (rank(a) == 0) {
      return b.shortageAtEntry!.compareTo(a.shortageAtEntry!);
    }
    return b.required.compareTo(a.required);
  });
}

/// 단계 카드 요약 한 줄. 미보유 학생도 백엔드가 최솟값에서 계산한 비용이 오면 `최솟값부터 · …`로 보인다
/// (㉕ · CM 12-07 09:50 — 한국 서버 사용자도 일본 서버 출시 학생을 계획한다). 모집(엘레프) 비용은 아직 계산하지
/// 않는다(FB-9). 칩 문구(`모집 필요`)는 그대로다.
String planFlowGoalStageSummary({
  required bool effective,
  required bool owned,
  required PlanFlowStageCost? cost,
  required bool calculating,
  required bool canCalculate,
}) {
  if (!effective) return '앞 단계보다 올린 목표가 없습니다';
  if (cost != null) {
    final line = planFlowGoalCostLine(cost);
    final shown = owned ? line : '최솟값부터 · $line';
    // ㉕-c 안전망: 재료(오파츠) 자료가 없는 학생은 그 재료만 빠진 비용이다 — 줄 끝에 표지를 단다.
    return planningWarningsMissMaterials(cost.warnings)
        ? '$shown · $planningMaterialDataMissingLabel'
        : shown;
  }
  if (calculating) return '비용을 계산하고 있습니다';
  if (!owned) return '모집 비용은 아직 계산하지 않습니다';
  return canCalculate ? '비용을 기다립니다' : '비용을 계산할 수 없습니다';
}

/// 단계 카드 상태 칩(시안 `지금 가능`·`부족 n종`).
({String label, AppTone tone}) planFlowGoalStageStatus({
  required bool effective,
  required bool owned,
  required PlanFlowStageCost? cost,
  required bool calculating,
}) {
  if (!effective) return (label: '목표 없음', tone: AppTones.gray);
  if (!owned) return (label: '모집 필요', tone: AppTones.warn);
  if (cost == null) {
    return (label: calculating ? '계산 중' : '—', tone: AppTones.gray);
  }
  return switch (cost.shortageKinds) {
    null => (label: '보유 모름', tone: AppTones.gray),
    0 => (label: '지금 가능', tone: AppTones.ok),
    final kinds => (label: '부족 $kinds종', tone: AppTones.warn),
  };
}

/// 현재 → 최종 한 항목 글자.
String planFlowGoalGroupText(PlanFlowGoalGroup group, Map<String, int> values) {
  int v(String key) => values[key] ?? 0;
  switch (group) {
    case PlanFlowGoalGroup.level:
      return '${v('level')}';
    case PlanFlowGoalGroup.star:
      return '★${v('student_star')}';
    case PlanFlowGoalGroup.weapon:
      return v('weapon_level') == 0 ? '—' : 'Lv.${v('weapon_level')}';
    case PlanFlowGoalGroup.skill:
      return formatDiagonalMediaSkillLevels(
        '${v('ex_skill')}/${v('skill1')}/${v('skill2')}/${v('skill3')}',
      );
    case PlanFlowGoalGroup.equipment:
      final tiers = [for (var slot = 1; slot <= 3; slot++) v('equip${slot}_tier')];
      String tier(int value) => value == 0 ? '-' : 'T$value';
      return tiers.toSet().length == 1 && tiers.first > 0
          ? '${tier(tiers.first)} ×3'
          : tiers.map(tier).join('/');
    case PlanFlowGoalGroup.bond:
      return '${v('bond_rank')}';
    case PlanFlowGoalGroup.ability:
      return '${v('stat_hp')}/${v('stat_atk')}/${v('stat_heal')}';
  }
}

/// 현재 → 최종 막대: 지금 값이 최종의 어디쯤인지(0~1).
double planFlowGoalGroupProgress(
  PlanFlowGoalGroup group,
  Map<String, int> current,
  Map<String, int> target,
) {
  final keys = group == PlanFlowGoalGroup.equipment
      ? const {'equip1_tier', 'equip2_tier', 'equip3_tier'}
      : group == PlanFlowGoalGroup.weapon
      ? const {'weapon_level'}
      : group.keys;
  final now = keys.fold<int>(0, (sum, key) => sum + (current[key] ?? 0));
  final goal = keys.fold<int>(0, (sum, key) => sum + (target[key] ?? 0));
  if (goal <= 0) return now > 0 ? 1.0 : 0.0;
  return (now / goal).clamp(0.0, 1.0).toDouble();
}

/// 시안 크기 [design]로 그린 [child]를 [rect]에 같은 비율로 맞춘다.
Widget _designBox(
  Rect rect,
  Size design,
  Widget child, {
  Alignment alignment = Alignment.topLeft,
}) => Positioned.fromRect(
  rect: rect,
  child: FittedBox(
    fit: BoxFit.contain,
    alignment: alignment,
    child: SizedBox.fromSize(size: design, child: child),
  ),
);

// ---------------------------------------------------------------------------
// B 본문

/// 2단계 B 본문. 콘텐츠 캔버스 전체를 받는다.
class PlanFlowGoalBody extends StatelessWidget {
  const PlanFlowGoalBody({
    super.key,
    required this.flow,
    required this.editor,
    this.presets,
  });

  final PlanFlowController flow;
  final PlanFlowGoalEditor editor;

  /// 단계 프리셋 저장소(FE4-i). 없으면 "지금 구성을 프리셋으로"를 그리지 않는다.
  final RepositoryPresetsController? presets;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([flow, editor, ?presets]),
    builder: (context, _) => LayoutBuilder(
      builder: (context, constraints) => _build(constraints.biggest),
    ),
  );

  Widget _build(Size size) {
    final studentId = editor.studentId;
    if (studentId == null) {
      return Stack(
        key: const ValueKey('plan-flow-goal-body'),
        children: [
          Positioned.fromRect(
            rect: planFlowProtoRect(size, 622.2, 229.2, 1450.1, 120),
            child: const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '1단계에서 학생을 고르면 여기서 학생마다 목표 단계를 정합니다.',
                key: ValueKey('plan-flow-goal-empty'),
                style: _bodyStyle,
              ),
            ),
          ),
        ],
      );
    }
    final name = editor.displayName(studentId);
    final cardsRect = planFlowProtoRect(
      size,
      _cardsLeft,
      _cardsTop,
      _cardsWidth,
      (716 + _stageBarSpace) * _cardsGrow,
    );
    const cardsDesign = Size(_cardsDesignWidth, 716 + _stageBarSpace);
    final cardsScale = math.min(
      cardsRect.width / cardsDesign.width,
      cardsRect.height / cardsDesign.height,
    );
    // K2 #24: 가로 막대 오른쪽 끝 = B 본문 오른쪽 사선의 막대 아래 높이 자리에서 [_stageBarSectionMargin] 안쪽(시안
    // 단위). 전에는 카드 열 끝(시안 x 2051)까지 그려 B 밖(사이 틈 · C 쪽)으로 튀어나왔다.
    final barBottom = cardsRect.top + cardsDesign.height * cardsScale;
    final stageBarRight =
        ((planFlowSectionRightAt(size, planFlowBodySectionId, barBottom) -
                        cardsRect.left) /
                    cardsScale -
                _stageBarSectionMargin)
            .clamp(0.0, cardsDesign.width)
            .toDouble();
    return Stack(
      key: const ValueKey('plan-flow-goal-body'),
      children: [
        // K2 #23: 학생 띠 아래 [_tabsBarSpace]에 가로 스크롤 막대를 둔다(띠 자리 · 배율은 그대로).
        _designBox(
          planFlowProtoRect(size, 622.2, 229.2, 1450.1, 50 + _tabsBarSpace),
          const Size(1450.1, 50 + _tabsBarSpace),
          _StudentTabs(editor: editor),
          alignment: Alignment.centerLeft,
        ),
        _designBox(
          planFlowProtoRect(size, 624.2, 291.2, 1425.3, 44),
          const Size(1425.3, 44),
          _PresetBar(editor: editor, studentId: studentId, store: presets),
          alignment: Alignment.centerLeft,
        ),
        // FU1 ⑲: 카드 열 아래 [_stageBarSpace]에 가로 스크롤 막대를 둔다(카드 자리 · 배율은 그대로).
        _designBox(
          cardsRect,
          cardsDesign,
          _StageCards(
            flow: flow,
            editor: editor,
            studentId: studentId,
            scale: cardsScale,
            barRight: stageBarRight,
          ),
        ),
        _designBox(
          planFlowProtoRect(size, 491.1, 1087.2 + _cardsExtra, 1413.3, 30),
          const Size(1413.3, 30),
          Row(
            children: [
              Flexible(
                child: Text(
                  '$name · 현재 → 최종',
                  key: const ValueKey('plan-flow-goal-final-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: kitDisplayStyle(AppType.titleSize),
                ),
              ),
              const SizedBox(width: 10),
              const InfoPopover(
                key: ValueKey('plan-flow-goal-final-info'),
                label: '현재 → 최종',
                title: '현재 → 최종',
                width: 280,
                children: [
                  InfoPopoverText.plain(
                    '마지막 단계까지 끝났을 때의 모습입니다. 막대는 지금 값이 최종 목표의 어디쯤인지 보여 줍니다. '
                    '× 를 누르면 그 목표를 모든 단계에서 지웁니다.',
                  ),
                ],
              ),
            ],
          ),
          alignment: Alignment.centerLeft,
        ),
        _designBox(
          planFlowProtoRect(size, 478.9, 1125.2 + _cardsExtra, 1413.3, 92),
          const Size(1413.3, 92),
          _FinalStrip(editor: editor, studentId: studentId),
        ),
      ],
    );
  }
}

/// 학생 탭 줄(시안 1450×50, 탭 `.seg` h44: 초상 37×30 · 이름 13 · 상태 칩).
///
/// K2 #23(사진 10): 넘치면 잘린 끝 대신 좌우 흐림(키트 [ScrollViewportFog]를 90° 돌려 왼쪽 · 오른쪽에 쓴다 — 키
/// `plan-flow-goal-tabs-fog-viewport-top`이 왼쪽, `-bottom`이 오른쪽)과 띠 아래 가로 스크롤 막대(단계 카드 막대와 같은
/// 모양, 키 `plan-flow-goal-tabs-scrollbar`)를 둔다. 세로 휠도 가로로 넘긴다.
class _StudentTabs extends StatefulWidget {
  const _StudentTabs({required this.editor});

  final PlanFlowGoalEditor editor;

  @override
  State<_StudentTabs> createState() => _StudentTabsState();
}

class _StudentTabsState extends State<_StudentTabs> {
  final _scroll = ScrollController();

  /// 스크롤 범위가 바뀐 횟수(학생 수 · 창 크기가 바뀌면 흐림 · 막대를 다시 그린다).
  final _metrics = ValueNotifier<int>(0);

  @override
  void dispose() {
    _scroll.dispose();
    _metrics.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final editor = widget.editor;
    return Stack(
      children: [
        Positioned(
          left: 0,
          top: 0,
          right: 0,
          height: 50,
          child: DiagonalRow(
            key: const ValueKey('plan-flow-goal-tabs'),
            variant: DiagonalRowVariant.row,
            padding: const EdgeInsets.symmetric(horizontal: 18.8),
            child: Listener(
              onPointerSignal: (event) => _horizontalWheel(_scroll, event),
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (_) {
                  _metrics.value += 1;
                  return false;
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ScrollConfiguration(
                      behavior: ScrollConfiguration.of(
                        context,
                      ).copyWith(scrollbars: false),
                      child: SingleChildScrollView(
                        key: const ValueKey('plan-flow-goal-tabs-scroll'),
                        controller: _scroll,
                        scrollDirection: Axis.horizontal,
                        // PL1 P10: 탭 사선 바탕은 상자 밖으로 높이/tan80/2씩 삐져나간다(키트 SkewBox). 흐림이 없는
                        // 맨 왼쪽 · 오른쪽 탭 끝이 스크롤 뷰 가장자리에서 잘리지 않게 그만큼 띄운다.
                        padding: EdgeInsets.symmetric(
                          horizontal: planFlowGoalTabOverhang,
                        ),
                        child: Row(
                          children: [
                            for (final (index, studentId)
                                in editor.studentIds.indexed) ...[
                              if (index > 0) const SizedBox(width: 10),
                              _StudentTab(
                                key: ValueKey('plan-flow-goal-tab-$studentId'),
                                studentId: studentId,
                                name: editor.displayName(studentId),
                                state: editor.tabStateOf(studentId),
                                owned: editor.isOwned(studentId),
                                onPressed: () =>
                                    editor.selectStudent(studentId),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    // PL1 P9: 흐림은 탭 높이([planFlowGoalTabHeight]) 안에만 그린다. 전에는 띠(50) 전체를 덮어 띠 위아래
                    // 테두리까지 가려 탭 줄보다 크게 삐져나와 보였다.
                    Positioned(
                      left: 0,
                      right: 0,
                      top: (50 - planFlowGoalTabHeight) / 2,
                      height: planFlowGoalTabHeight,
                      child: AnimatedBuilder(
                        animation: Listenable.merge([_scroll, _metrics]),
                        builder: (context, _) {
                          final position =
                              _scroll.hasClients &&
                                  _scroll.position.hasContentDimensions
                              ? _scroll.position
                              : null;
                          return RotatedBox(
                            // 위 → 왼쪽, 아래 → 오른쪽.
                            quarterTurns: 3,
                            child: ScrollViewportFog.fromScroll(
                              key: const ValueKey('plan-flow-goal-tabs-fog'),
                              keyPrefix: 'plan-flow-goal-tabs-fog-viewport',
                              spec: planFlowGoalTabsFog,
                              minScrollExtent: position?.minScrollExtent ?? 0,
                              maxScrollExtent: position?.maxScrollExtent ?? 0,
                              pixels: position?.pixels ?? 0,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 18.8,
          right: 18.8 + diagonalCutDepth(50),
          top: 50 + 2,
          height: _tabsBarSpace - 2,
          child: _StageScrollBar(
            controller: _scroll,
            metrics: _metrics,
            keyPrefix: 'plan-flow-goal-tabs-scrollbar',
          ),
        ),
      ],
    );
  }
}

/// 학생 띠 아래 가로 막대 자리(시안 단위, K2 #23).
const _tabsBarSpace = 10.0;

/// 학생 탭 높이(시안 `.seg` h44). PL1 P9: 띠 흐림 높이.
const planFlowGoalTabHeight = 44.0;

/// PL1 P10: 탭 사선 바탕이 상자 밖으로 삐져나가는 폭(키트 SkewBox, 높이/tan80/2).
final double planFlowGoalTabOverhang =
    diagonalCutDepth(planFlowGoalTabHeight) / 2;

/// 학생 띠 좌우 흐림(K2 #23): 띠 바탕(`.row` rowSurface)과 같은 색, 44px · 페이드 60px(키트 포그 B 규칙).
const planFlowGoalTabsFog = ScrollFogSpec(
  extent: 44,
  color: AppColors.rowSurface,
  fadeRange: 60,
);

class _StudentTab extends StatelessWidget {
  const _StudentTab({
    super.key,
    required this.studentId,
    required this.name,
    required this.state,
    required this.owned,
    required this.onPressed,
  });

  final String studentId;
  final String name;
  final PlanFlowGoalTabState state;
  final bool owned;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final selected = state == PlanFlowGoalTabState.editing;
    final (label, tone) = switch (state) {
      PlanFlowGoalTabState.editing => ('설정 중', AppTones.pink),
      PlanFlowGoalTabState.done => ('완료', AppTones.ok),
      PlanFlowGoalTabState.unset => ('미설정', AppTones.gray),
    };
    return KitPressable(
      onPressed: onPressed,
      selected: selected,
      semanticLabel: '$name, $label${owned ? '' : ', 미보유'}',
      builder: (context, pressState) => SizedBox(
        height: planFlowGoalTabHeight,
        child: SkewBox(
          fill: selected
              ? SkewSegmented.selectedFill
              : SkewSegmented.idleFill,
          border: pressState.focused
              ? kitFocusColor
              : selected
              ? AppColors.accent
              : SkewSegmented.idleBorder,
          borderWidth: selected ? 1.5 : 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: ExcludeSemantics(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PortraitStrip(
                    studentIds: [studentId],
                    maxVisible: 1,
                    portraitSize: const Size(37, 30),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _bodyStyle.copyWith(
                        fontWeight: AppType.bold,
                        color: selected
                            ? AppColors.accentText
                            : AppColors.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  BaChip(label: label, tone: tone),
                  if (!owned) ...[
                    const SizedBox(width: 4),
                    const BaChip(label: '미보유', tone: AppTones.warn),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "지금 구성을 프리셋으로"의 기본 이름(이름은 C 행에서 바꾼다).
String planFlowGoalNewPresetName(String studentName, int stageCount) =>
    '$studentName 목표 $stageCount단계';

/// 프리셋 바(시안 1425×44: `단계 프리셋` + 세그먼트 h32 12px + "지금 구성을 프리셋으로" + (i)).
class _PresetBar extends StatelessWidget {
  const _PresetBar({
    required this.editor,
    required this.studentId,
    required this.store,
  });

  final PlanFlowGoalEditor editor;
  final String studentId;
  final RepositoryPresetsController? store;

  /// 지금 학생의 단계(이름 + 19키 nullable 원본)를 새 프리셋으로 저장한다.
  void _save(RepositoryPresetsController store) {
    final stages = editor.presetStagesOf(studentId);
    if (stages.isEmpty) return;
    store.addStagePreset(
      name: planFlowGoalNewPresetName(
        editor.displayName(studentId),
        stages.length,
      ),
      stages: [
        for (final stage in stages)
          RepositoryPresetStage(name: stage.name, targets: stage.targets),
      ],
    );
  }

  Widget _segment(
    String key,
    String mode,
    String label, {
    VoidCallback? onPicked,
  }) {
    final selected = editor.modeOf(studentId) == mode;
    return SkewSegmented<String>(
      key: ValueKey(key),
      segments: [SkewSegment(value: mode, label: label)],
      selected: selected ? mode : null,
      onChanged: (value) {
        editor.applyMode(value);
        if (editor.modeOf(studentId) == mode) onPicked?.call();
      },
      height: _segmentHeight,
      fontSize: AppType.bodySmallSize,
      horizontalPadding: 14,
    );
  }

  @override
  Widget build(BuildContext context) => Row(
    key: const ValueKey('plan-flow-goal-preset-bar'),
    children: [
      const Text('단계 프리셋', style: KV.labelStyle),
      const SizedBox(width: 10),
      Flexible(
        // FU2: 데스크톱 세로 휠로도 가로로 넘긴다(FU1 발견 2).
        child: _WheelHorizontalScroll(
          key: const ValueKey('plan-flow-goal-preset-bar-scroll'),
          keyPrefix: 'plan-flow-goal-preset-bar',
          child: Row(
            children: [
              for (final preset in editor.presets) ...[
                _segment(
                  'plan-flow-goal-preset-${preset.id}',
                  planFlowGoalPresetMode(preset.id),
                  preset.name,
                ),
                const SizedBox(width: 10),
              ],
              // F3c-10: 지금 학생의 '한 번에 MAX'(7-2 ① 강조 · 고르면 신호).
              TutorialTarget(
                id: TutorialTargets.planStudentMaxPreset,
                child: _segment(
                  'plan-flow-goal-mode-max',
                  planFlowGoalModeMax,
                  '한 번에 MAX',
                  onPicked: () => TutorialHooksScope.emit(
                    context,
                    TutorialSignals.planStudentMaxPresetPicked,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _segment(
                'plan-flow-goal-mode-direct',
                planFlowGoalModeDirect,
                '직접 입력',
              ),
            ],
          ),
        ),
      ),
      if (store case final store? when store.available) ...[
        const SizedBox(width: 10),
        TonalButton(
          key: const ValueKey('plan-flow-goal-preset-save'),
          label: '지금 구성을 프리셋으로',
          icon: Icons.bookmark_add_outlined,
          height: 32,
          horizontalPadding: 12,
          fontSize: AppType.bodySmallSize,
          onPressed:
              store.canEdit && editor.presetStagesOf(studentId).isNotEmpty
              ? () => _save(store)
              : null,
        ),
      ],
      const SizedBox(width: 10),
      const InfoPopover(
        key: ValueKey('plan-flow-goal-preset-info'),
        label: '단계 프리셋',
        title: '단계 프리셋',
        width: 300,
        align: KitOverlayAlign.end,
        children: [
          InfoPopoverText.plain(
            '단계 여러 개를 한 묶음으로 저장해 두고 불러옵니다. 불러온 뒤 칸마다 값을 고칠 수 있고, 목표가 현재보다 '
            '낮은 항목은 자동으로 현재 값에 맞춰집니다. 한 번에 MAX는 1단계에 모든 목표를 최대로, 직접 입력은 빈 '
            '1단계로 시작합니다.',
          ),
        ],
      ),
    ],
  );
}

// ---------------------------------------------------------------------------
// 카드 열

/// 지금 상태 카드 + 단계 카드(가로 스크롤) + 단계 추가. 시안 1567.7×716.
class _StageCards extends StatefulWidget {
  const _StageCards({
    required this.flow,
    required this.editor,
    required this.studentId,
    required this.scale,
    required this.barRight,
  });

  final PlanFlowController flow;
  final PlanFlowGoalEditor editor;
  final String studentId;

  /// 시안 단위 → 화면 배율(FittedBox contain). 강조 테두리 간격을 화면 5px로 맞출 때 쓴다(FU2).
  final double scale;

  /// 가로 막대 오른쪽 끝(시안 단위, 카드 열 왼쪽 기준, K2 #24). B 본문 오른쪽 사선 안쪽이다.
  final double barRight;

  @override
  State<_StageCards> createState() => _StageCardsState();
}

class _StageCardsState extends State<_StageCards> {
  final _scroll = ScrollController();

  /// 스크롤 범위가 바뀐 횟수(단계를 더하거나 빼면 막대를 다시 그린다).
  final _metrics = ValueNotifier<int>(0);
  String? _shownSelection;

  @override
  void dispose() {
    _scroll.dispose();
    _metrics.dispose();
    super.dispose();
  }

  /// 고른 단계가 바뀌면 그 카드가 보이게 스크롤한다(애니메이션 없이).
  void _revealSelected(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final left = index * planFlowGoalCardPitch;
      final right = left + planFlowGoalCardSize.width;
      var offset = position.pixels;
      if (left < offset) offset = left;
      if (right > offset + position.viewportDimension) {
        offset = right - position.viewportDimension;
      }
      final clamped = offset.clamp(0.0, position.maxScrollExtent).toDouble();
      if ((clamped - position.pixels).abs() > 0.5) _scroll.jumpTo(clamped);
    });
  }

  @override
  Widget build(BuildContext context) {
    final editor = widget.editor;
    final studentId = widget.studentId;
    final stages = editor.stagesOf(studentId);
    final selectedId = editor.selectedStageIdOf(studentId);
    final selectedIndex = stages.indexWhere((stage) => stage.id == selectedId);
    final selectionKey = '$studentId:$selectedId:${stages.length}';
    if (_shownSelection != selectionKey) {
      _shownSelection = selectionKey;
      if (selectedIndex >= 0) _revealSelected(selectedIndex);
    }
    final calculation = widget.flow.calculation;
    final contentWidth = math.max(
      _cardsDesignWidth - _stagesLeft,
      stages.length * planFlowGoalCardPitch + planFlowGoalAddWidth,
    );
    final cards = Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          top: 0,
          width: planFlowGoalCurrentCardWidth,
          height: planFlowGoalCardSize.height,
          child: _CurrentCard(editor: editor, studentId: studentId),
        ),
        Positioned(
          left: _stagesLeft,
          top: 0,
          right: 0,
          bottom: 0,
          child: ClipPath(
            clipper: const _StageViewportClipper(),
            child: SingleChildScrollView(
              key: const ValueKey('plan-flow-goal-stage-scroll'),
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: contentWidth,
                height: planFlowGoalCardSize.height,
                child: Stack(
                  children: [
                    for (final (index, stage) in stages.indexed)
                      Positioned(
                        left: index * planFlowGoalCardPitch,
                        top: 0,
                        width: planFlowGoalCardSize.width,
                        height: planFlowGoalCardSize.height,
                        // F3c-10: 마키 단계 카드(조각마다 — 7-2c 카드가 2단계 카드를 가리지 않게).
                        child: TutorialTarget(
                          id: studentId == 'maki'
                              ? TutorialTargets.planMakiStageCards
                              : null,
                          group: true,
                          child: _StageCard(
                            key: ValueKey('plan-flow-goal-card-${stage.id}'),
                            editor: editor,
                            studentId: studentId,
                            index: index,
                            stage: stage,
                            stageCount: stages.length,
                            selected: stage.id == selectedId,
                            cost: calculation?.stageCosts[stage.id],
                            calculating: widget.flow.calculating,
                            canCalculate: widget.flow.canCalculate,
                          ),
                        ),
                      ),
                    Positioned(
                      left: stages.length * planFlowGoalCardPitch,
                      top: 0,
                      width: planFlowGoalAddWidth,
                      height: planFlowGoalCardSize.height,
                      child: TutorialTarget(
                        id: studentId == 'maki'
                            ? TutorialTargets.planMakiAddStage
                            : null,
                        // FU2: 사선 판(모서리 각진 평행사변형) 외곽을 화면 5px 바깥으로(F3c-12 발견 4).
                        outline: (size) =>
                            planFlowGoalAddRingPath(size, scale: widget.scale),
                        child: _AddStageColumn(onPressed: editor.addStage),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          top: 0,
          right: 0,
          height: planFlowGoalCardSize.height,
          child: TutorialTarget(
            id: TutorialTargets.planGoalStageCells,
            // F3c-10: 사다리꼴 군집(지금 상태 카드의 왼쪽 사선 · 단계 자리 오른쪽 세로 변) 외곽.
            outline: const _StageViewportClipper().getClip,
            // FU1 ⑲: 세로 휠 · 마우스 끌기로도 가로로 넘긴다(Shift+휠 · 가로 휠은 스크롤 뷰가 받는다).
            child: Listener(
              onPointerSignal: _wheel,
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(
                  scrollbars: false,
                  dragDevices: {
                    ...ScrollConfiguration.of(context).dragDevices,
                    PointerDeviceKind.mouse,
                  },
                ),
                child: NotificationListener<ScrollMetricsNotification>(
                  onNotification: (_) {
                    _metrics.value += 1;
                    return false;
                  },
                  child: cards,
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: _stagesLeft + diagonalCutDepth(planFlowGoalCardSize.height),
          width: math.max(
            0.0,
            widget.barRight -
                _stagesLeft -
                diagonalCutDepth(planFlowGoalCardSize.height),
          ),
          top: planFlowGoalCardSize.height + 4,
          height: _stageBarSpace - 4,
          child: _StageScrollBar(controller: _scroll, metrics: _metrics),
        ),
      ],
    );
  }

  void _wheel(PointerSignalEvent event) => _horizontalWheel(_scroll, event);
}

/// 세로 휠을 [scroll](가로)의 이동으로 바꾼다. 가로 성분이 있는 휠은 스크롤 뷰가 먼저 받는다.
void _horizontalWheel(ScrollController scroll, PointerSignalEvent event) {
  if (event is! PointerScrollEvent || !scroll.hasClients) return;
  if (event.scrollDelta.dx != 0 || event.scrollDelta.dy == 0) return;
  final position = scroll.position;
  if (position.maxScrollExtent <= 0) return;
  GestureBinding.instance.pointerSignalResolver.register(event, (event) {
    if (event is! PointerScrollEvent || !scroll.hasClients) return;
    final position = scroll.position;
    final target = (position.pixels + event.scrollDelta.dy)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (target != position.pixels) scroll.jumpTo(target);
  });
}

/// FU2: 가로 스크롤 뷰 + 세로 휠 → 가로 이동([_horizontalWheel]). 위 프리셋 바가 쓴다.
///
/// PL1 P14: 넘치는 내용이 스크롤 뷰 오른쪽 끝에서 수직으로 딱 잘려 튀어나와 보였다. 이제 오른쪽 끝을 80° `/` 사선으로
/// 자르고(`<keyPrefix>-clip`), 넘친 쪽 끝을 흐림(키트 [ScrollViewportFog]를 90° 돌림, `<keyPrefix>-fog`, 왼쪽
/// `-fog-viewport-top` · 오른쪽 `-fog-viewport-bottom`)으로 사라지게 한다. 사선 칸 바탕이 상자 밖으로 삐져나가는 폭
/// ([_segmentOverhang])만큼 내용 양쪽을 띄워 넘치지 않을 때는 잘리는 칸이 없다.
class _WheelHorizontalScroll extends StatefulWidget {
  const _WheelHorizontalScroll({
    super.key,
    required this.keyPrefix,
    required this.child,
  });

  final String keyPrefix;
  final Widget child;

  @override
  State<_WheelHorizontalScroll> createState() => _WheelHorizontalScrollState();
}

/// 프리셋 바 흐림(K2 #23 학생 띠와 같은 포그 B 규칙, 색은 섹션 표면 위 목록과 같은 surface@.96 — 연결 패널 선례).
final planFlowGoalPresetBarFog = ScrollFogSpec.panel(
  color: AppColors.surface.withValues(alpha: 0.96),
);

/// 프리셋 바 칸 높이(시안 h32)와 그 사선 바탕이 상자 밖으로 삐져나가는 폭.
const _segmentHeight = 32.0;
final double _segmentOverhang = diagonalCutDepth(_segmentHeight) / 2;

class _WheelHorizontalScrollState extends State<_WheelHorizontalScroll> {
  final _scroll = ScrollController();

  /// 스크롤 범위가 바뀐 횟수(프리셋 수 · 창 크기가 바뀌면 흐림을 다시 그린다).
  final _metrics = ValueNotifier<int>(0);

  @override
  void dispose() {
    _scroll.dispose();
    _metrics.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerSignal: (event) => _horizontalWheel(_scroll, event),
    child: NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _metrics.value += 1;
        return false;
      },
      child: ClipPath(
        key: ValueKey('${widget.keyPrefix}-clip'),
        clipper: const PlanFlowGoalRightSlantClipper(),
        child: Stack(
          children: [
            SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: _segmentOverhang),
              child: widget.child,
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: Listenable.merge([_scroll, _metrics]),
                  builder: (context, _) {
                    final position =
                        _scroll.hasClients &&
                            _scroll.position.hasContentDimensions
                        ? _scroll.position
                        : null;
                    return RotatedBox(
                      // 위 → 왼쪽, 아래 → 오른쪽.
                      quarterTurns: 3,
                      child: ScrollViewportFog.fromScroll(
                        key: ValueKey('${widget.keyPrefix}-fog'),
                        keyPrefix: '${widget.keyPrefix}-fog-viewport',
                        spec: planFlowGoalPresetBarFog,
                        minScrollExtent: position?.minScrollExtent ?? 0,
                        maxScrollExtent: position?.maxScrollExtent ?? 0,
                        pixels: position?.pixels ?? 0,
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// PL1 P14: 오른쪽 끝만 80° `/` 사선인 자르기(왼쪽 · 위 · 아래는 상자 그대로). 오른쪽 변은 위 = 상자 오른쪽, 아래 = 그보다
/// 높이/tan80 왼쪽이다(키트 사선 행 오른쪽 변과 같은 방향).
class PlanFlowGoalRightSlantClipper extends CustomClipper<Path> {
  const PlanFlowGoalRightSlantClipper();

  @override
  Path getClip(Size size) => Path()
    ..addPolygon([
      Offset.zero,
      Offset(size.width, 0),
      Offset(size.width - diagonalCutDepth(size.height), size.height),
      Offset(0, size.height),
    ], true);

  @override
  bool shouldReclip(PlanFlowGoalRightSlantClipper oldClipper) => false;
}

/// 카드 열 아래 가로 막대 자리(시안 단위).
const _stageBarSpace = 16.0;

/// 가로 막대 오른쪽 끝과 B 본문 오른쪽 사선 사이(시안 단위, K2 #24).
const _stageBarSectionMargin = 24.0;

/// 섹션 [sectionId](둥글리기 전 꼭짓점)의 높이 [y]에서 오른쪽 변 x(K2 #24). [y]가 섹션 밖이면 가장 가까운 끝 높이로 본다.
double planFlowSectionRightAt(Size size, String sectionId, double y) {
  final points = planFlowSectionPolygon(size, sectionId);
  final top = points.map((point) => point.dy).reduce(math.min);
  final bottom = points.map((point) => point.dy).reduce(math.max);
  final at = y.clamp(top, bottom).toDouble();
  double? right;
  for (var index = 0; index < points.length; index++) {
    final a = points[index];
    final b = points[(index + 1) % points.length];
    if ((a.dy - b.dy).abs() < 1e-9) {
      if ((a.dy - at).abs() < 1e-9) {
        right = math.max(right ?? a.dx, math.max(a.dx, b.dx));
      }
      continue;
    }
    final low = math.min(a.dy, b.dy);
    final high = math.max(a.dy, b.dy);
    if (at < low || at > high) continue;
    final x = a.dx + (b.dx - a.dx) * (at - a.dy) / (b.dy - a.dy);
    right = math.max(right ?? x, x);
  }
  return right ?? points.map((point) => point.dx).reduce(math.max);
}

/// FU1 ⑲: 단계 카드 가로 스크롤 막대. 넘칠 때만 그린다. 키트 사선 스크롤바와 같은 색 · 두께(트랙 3, 썸 8 —
/// [DiagonalScrollbarStyle.standard])이고, 썸을 끌거나 트랙을 누르면 그 자리로 넘긴다. 키:
/// `plan-flow-goal-stage-scrollbar`(그림) · `plan-flow-goal-stage-scrollbar-drag`(끌기).
class _StageScrollBar extends StatelessWidget {
  const _StageScrollBar({
    required this.controller,
    required this.metrics,
    this.keyPrefix = 'plan-flow-goal-stage-scrollbar',
  });

  final ScrollController controller;
  final Listenable metrics;

  /// 키 접두어(K2 #23: 학생 띠 막대는 `plan-flow-goal-tabs-scrollbar`).
  final String keyPrefix;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => AnimatedBuilder(
      animation: Listenable.merge([controller, metrics]),
      builder: (context, _) {
        if (!controller.hasClients ||
            !controller.position.hasContentDimensions ||
            controller.position.maxScrollExtent <= 0) {
          return const SizedBox.shrink();
        }
        final position = controller.position;
        final width = constraints.maxWidth;
        final viewport = position.viewportDimension;
        final content = viewport + position.maxScrollExtent;
        final thumb = math.max(40.0, width * viewport / content);
        void jumpTo(double x) {
          final ratio = ((x - thumb / 2) / math.max(1.0, width - thumb))
              .clamp(0.0, 1.0)
              .toDouble();
          controller.jumpTo(ratio * position.maxScrollExtent);
        }

        return GestureDetector(
          key: ValueKey('$keyPrefix-drag'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => jumpTo(details.localPosition.dx),
          onHorizontalDragUpdate: (details) => jumpTo(details.localPosition.dx),
          child: CustomPaint(
            key: ValueKey(keyPrefix),
            size: Size(width, constraints.maxHeight),
            painter: _StageScrollBarPainter(
              fraction: (position.pixels / position.maxScrollExtent)
                  .clamp(0.0, 1.0)
                  .toDouble(),
              thumb: thumb,
              style: DiagonalScrollbarStyle.standard,
            ),
          ),
        );
      },
    ),
  );
}

class _StageScrollBarPainter extends CustomPainter {
  const _StageScrollBarPainter({
    required this.fraction,
    required this.thumb,
    required this.style,
  });

  final double fraction;
  final double thumb;
  final DiagonalScrollbarStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    canvas.drawLine(
      Offset(0, y),
      Offset(size.width, y),
      Paint()
        ..color = style.trackColor
        ..strokeWidth = style.trackWidth
        ..strokeCap = StrokeCap.round,
    );
    final left = (size.width - thumb) * fraction;
    canvas.drawLine(
      Offset(left + style.thumbWidth / 2, y),
      Offset(left + thumb - style.thumbWidth / 2, y),
      Paint()
        ..color = style.thumbColor
        ..strokeWidth = style.thumbWidth
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_StageScrollBarPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.thumb != thumb ||
      oldDelegate.style != style;
}

/// 단계 카드 스크롤 자리: 왼쪽 변은 첫 단계 카드의 사선을 따른다(지금 상태 카드와 겹치지 않는다).
class _StageViewportClipper extends CustomClipper<Path> {
  const _StageViewportClipper();

  @override
  Path getClip(Size size) {
    final depth = diagonalCutDepth(size.height);
    return Path()
      ..moveTo(depth, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
  }

  @override
  bool shouldReclip(_StageViewportClipper oldClipper) => false;
}

/// 지금 상태 카드(읽기 전용).
class _CurrentCard extends StatelessWidget {
  const _CurrentCard({required this.editor, required this.studentId});

  final PlanFlowGoalEditor editor;
  final String studentId;

  @override
  Widget build(BuildContext context) {
    final current = editor.currentOf(studentId);
    final owned = editor.isOwned(studentId);
    const layout = PlanGoalCardLayout.current;
    return Semantics(
      container: true,
      label: '지금 상태',
      value: owned ? '스캔 기준' : '미보유',
      child: Stack(
        key: const ValueKey('plan-flow-goal-current-card'),
        children: [
          const Positioned.fill(
            child: CustomPaint(
              painter: PlanGoalCardPainter(
                fill: planGoalCurrentCardFill,
                stroke: _currentCardStroke,
                strokeWidth: 2.8,
              ),
            ),
          ),
          // K2 #21(사용자 답: 테두리와의 간격): 머리 두 줄을 카드 왼쪽 위 사선 테두리에서 더 띄운다(전 128 — 윗줄이
          // 테두리에서 약 4 떨어져 붙어 보였다).
          Positioned(
            key: const ValueKey<String>('plan-flow-goal-current-header'),
            left: planFlowGoalCurrentHeaderLeft,
            top: 12,
            right: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      '지금 상태',
                      style: KV.labelStyle.copyWith(
                        fontSize: AppType.bodySize,
                      ),
                    ),
                    if (!owned) ...[
                      const SizedBox(width: 8),
                      const BaChip(
                        key: ValueKey('plan-flow-goal-recruit'),
                        label: '모집 필요',
                        tone: AppTones.warn,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  owned ? '스캔 기준 · 고칠 수 없습니다' : '미보유 · 최솟값에서 시작합니다',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _mutedStyle,
                ),
              ],
            ),
          ),
          planGoalCardBlocks(
            layout: layout,
            values: current,
            previous: current,
            editing: null,
            stageId: null,
            expanded: false,
            equipmentTypes: planFlowGoalEquipmentTypes(editor, studentId),
          ),
          // PL1 P16: 단계 카드 COST 자리가 심상개화 자리가 되어 옛 안내("오른쪽에 단계마다 드는 재화가 나옵니다")가 맞지
          // 않는다. 지금 상태 카드도 같은 흐린 '심상개화' 자리다.
          Positioned.fromRect(
            rect: layout.cost,
            child: const _PotentialPlaceholder(
              key: ValueKey('plan-flow-goal-current-cost'),
            ),
          ),
        ],
      ),
    );
  }
}

/// 학생 장비 칸 종류(카탈로그 metadata `equipment_slot_1~3`, 예: `Hat`).
List<String?> planFlowGoalEquipmentTypes(
  PlanFlowGoalEditor editor,
  String studentId,
) {
  final metadata = editor.seedOf(studentId).metadata;
  return [
    for (var slot = 1; slot <= 3; slot++)
      metadata['equipment_slot_$slot']?.toString(),
  ];
}

/// 목표 정하기 단계 카드 편집(K2): 편집기의 학생 [studentId] 몫을 카드 인터페이스로 넘긴다. 키 접두어 `plan-flow-goal`.
class PlanFlowGoalCardEditing implements PlanGoalCardEditing {
  const PlanFlowGoalCardEditing(this.editor, this.studentId);

  final PlanFlowGoalEditor editor;
  final String studentId;

  @override
  String get keyPrefix => 'plan-flow-goal';

  @override
  int stageIndexOf(String stageId) =>
      editor.stagesOf(studentId).indexWhere((item) => item.id == stageId);

  @override
  int minimumOf(int stageIndex, String key) =>
      editor.minimumOf(studentId, stageIndex, key);

  @override
  int maximumOf(String key) => editor.maximumOf(studentId, key);

  @override
  bool isPropagated(String stageId, String key) =>
      editor.isPropagated(stageId, key);

  @override
  void setTarget(String stageId, String key, int value) =>
      editor.setTarget(stageId, key, value);

  @override
  void toggleExpanded(String stageId) => editor.toggleExpanded(stageId);

  @override
  bool get hasFavoriteItem => editor.hasFavoriteItem(studentId);
}

/// 단계 카드.
class _StageCard extends StatelessWidget {
  const _StageCard({
    super.key,
    required this.editor,
    required this.studentId,
    required this.index,
    required this.stage,
    required this.stageCount,
    required this.selected,
    required this.cost,
    required this.calculating,
    required this.canCalculate,
  });

  final PlanFlowGoalEditor editor;
  final String studentId;
  final int index;
  final PlanElementStageDraft stage;
  final int stageCount;
  final bool selected;
  final PlanFlowStageCost? cost;
  final bool calculating;
  final bool canCalculate;

  @override
  Widget build(BuildContext context) {
    final effective = editor.isEffective(studentId, stage.id);
    final owned = editor.isOwned(studentId);
    final color = StageTag.colorOf(index + 1);
    final status = planFlowGoalStageStatus(
      effective: effective,
      owned: owned,
      cost: cost,
      calculating: calculating,
    );
    final summary = planFlowGoalStageSummary(
      effective: effective,
      owned: owned,
      cost: cost,
      calculating: calculating,
      canCalculate: canCalculate,
    );
    const layout = PlanGoalCardLayout.stage;
    // 카드는 겹쳐 놓인다(간격 363 < 폭 473). 누르기는 평행사변형 안에서만 받도록 자르기 안쪽에 둔다.
    return ClipPath(
      clipper: const PlanGoalCardClipper(),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => editor.selectStage(stage.id),
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: PlanGoalCardPainter(
                  fill: effective ? planGoalCardFill : planGoalCurrentCardFill,
                  stroke: color.withValues(alpha: selected ? 1 : 0.7),
                  strokeWidth: selected ? 6.4 : 5.2,
                ),
              ),
            ),
            Positioned(
              left: 128,
              top: 12,
              right: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Semantics(
                        selected: selected,
                        label: '${index + 1}단계',
                        child: ExcludeSemantics(
                          child: StageTag(stage: index + 1, selected: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: PlanGoalStageNameField(
                          key: ValueKey('plan-flow-goal-${stage.id}-name'),
                          name: stage.name,
                          onSubmitted: (name) =>
                              editor.renameStage(stage.id, name),
                        ),
                      ),
                      const SizedBox(width: 6),
                      BaChip(
                        key: ValueKey('plan-flow-goal-${stage.id}-status'),
                        label: status.label,
                        tone: status.tone,
                      ),
                      SizedBox(
                        width: 26,
                        height: 26,
                        child: IconButton(
                          key: ValueKey('plan-flow-goal-${stage.id}-remove'),
                          tooltip: '${index + 1}단계 지우기',
                          onPressed: stageCount > 1
                              ? () => editor.removeStage(stage.id)
                              : null,
                          padding: EdgeInsets.zero,
                          iconSize: 16,
                          icon: const Icon(
                            Icons.close_rounded,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    summary,
                    key: ValueKey('plan-flow-goal-${stage.id}-summary'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _mutedStyle,
                  ),
                ],
              ),
            ),
            planGoalCardBlocks(
              layout: layout,
              values: stage.targets,
              previous: editor.previousTargetsOf(studentId, index),
              editing: PlanFlowGoalCardEditing(editor, studentId),
              stageId: stage.id,
              expanded: editor.expandedStageId == stage.id,
              equipmentTypes: planFlowGoalEquipmentTypes(editor, studentId),
              // F3c-2: 마키 1단계 카드의 스킬 칸(7-2b · 대사 08g-2).
              skillTargetId:
                  studentId == 'maki' &&
                      editor.stagesOf(studentId).firstOrNull?.id == stage.id
                  ? TutorialTargets.planMakiStage1Skills
                  : null,
            ),
            // PL1 P16(사용자 답 2026-11-02): COST 칸은 나중 심상개화 자리 — 흐린 '심상개화' 글자만 둔다(누를 수
            // 없다). 단계 비용 한 줄은 머리 [summary]에 그대로 있다.
            if (editor.expandedStageId != stage.id)
              Positioned.fromRect(
                rect: layout.cost,
                child: _PotentialPlaceholder(
                  key: ValueKey('plan-flow-goal-${stage.id}-cost'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// PL1 P16(사용자 답 2026-11-02): 단계 카드 COST 자리 = 나중 심상개화 자리. 카드 블록 바탕에 흐린 '심상개화' 글자만
/// 둔다(누르기 · 포커스 없음, 글자색 [AppColors.textDim]). 옛 COST 재화 행(`_CostBlock`)은 지웠다 — 단계 비용 한 줄은
/// 카드 머리 요약(`-summary`, [planFlowGoalCostLine])에 그대로 있다.
class _PotentialPlaceholder extends StatelessWidget {
  const _PotentialPlaceholder({super.key});

  @override
  Widget build(BuildContext context) => PlanGoalBlock(
    child: Center(
      child: Text(
        '심상개화',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: kitDisplayStyle(AppType.titleSize, color: AppColors.textDim),
      ),
    ),
  );
}

/// "단계 추가" 세로 버튼(시안 190×716, 사선 · 점선 테두리 · 세로 글자).
class _AddStageColumn extends StatelessWidget {
  const _AddStageColumn({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ClipPath(
    clipper: const _AddClipper(),
    child: KitPressable(
      key: const ValueKey('plan-flow-goal-add-stage'),
      onPressed: onPressed,
      semanticLabel: '단계 추가',
      builder: (context, state) {
        final active = state.hovered || state.focused;
        return CustomPaint(
          painter: _AddPainter(active: active),
          // FU1 ⑯: 사선 판(평행사변형)의 가운데 = 상자 가운데. 세로 가운데 높이에서 판의 폭 가운데가 x 95/190이다.
          // PL1 P15: 세로 글자 '단계 추가'를 지우고 '+'만 둔다(접근성 이름 · 풍선 도움말은 '단계 추가').
          child: Align(
            alignment: Alignment.center,
            child: Tooltip(
              message: '단계 추가',
              child: Icon(
                Icons.add_rounded,
                key: const ValueKey('plan-flow-goal-add-stage-icon'),
                size: 20,
                color: active ? AppColors.accent : AppColors.textMuted,
              ),
            ),
          ),
        );
      },
    ),
  );
}

/// 지금 상태 카드 머리 두 줄의 왼쪽(카드 기준 시안 단위, K2 #21). 윗줄 자리에서 카드 사선 테두리와 약 24 떨어진다.
const planFlowGoalCurrentHeaderLeft = 148.0;

/// '단계 추가' 판 모서리 둥글기(K2 #22, 카드와 같은 r12).
const planFlowGoalAddRadius = 12.0;

/// '단계 추가' 판 모양(K2 #22): [_addPolygon]을 카드와 같은 Q 곡선 r12로 둥글린다. 그리기 · 자르기 · 누르기가 같이 쓴다.
Path planFlowGoalAddPath(Size size) => diagonalRoundedPolygon(
  _addPolygon(size),
  radius: planFlowGoalAddRadius,
  corner: DiagonalCornerStyle.quadratic,
);

/// 시안 `clip-path: polygon(126px 0, 100% 0, 64px 100%, 0 100%)`.
List<Offset> _addPolygon(Size size) => [
  Offset(size.width * 126 / 190, 0),
  Offset(size.width, 0),
  Offset(size.width * 64 / 190, size.height),
  Offset(0, size.height),
];

/// FU2: 크기 [size]의 '단계 추가' 판([_addPolygon])을 [scale]배로 그릴 때, 강조 테두리 경로(판 좌표). 위아래 변과 두
/// 사선 변을 법선 방향으로 화면 [tutorialHighlightOffset](5px) 바깥으로 옮긴다. 테두리 모서리는 각진 그대로다(K2 #22에서
/// 판 모서리만 r12로 둥글렸고, 둥근 판은 이 테두리 안에 들어간다).
Path planFlowGoalAddRingPath(Size size, {double scale = 1}) {
  final d = tutorialHighlightOffset / (scale > 0 ? scale : 1);
  final points = _addPolygon(size);
  // 사선 변 x = 윗변 x − slope · y를 법선 방향으로 d 옮긴 선.
  final slope = size.height <= 0
      ? 0.0
      : (points[0].dx - points[3].dx) / size.height;
  final shift = d * math.sqrt(1 + slope * slope);
  double leftAt(double y) => points[0].dx - slope * y - shift;
  double rightAt(double y) => points[1].dx - slope * y + shift;
  final top = -d;
  final bottom = size.height + d;
  return Path()..addPolygon([
    Offset(leftAt(top), top),
    Offset(rightAt(top), top),
    Offset(rightAt(bottom), bottom),
    Offset(leftAt(bottom), bottom),
  ], true);
}

class _AddClipper extends CustomClipper<Path> {
  const _AddClipper();

  @override
  Path getClip(Size size) => planFlowGoalAddPath(size);

  @override
  bool shouldReclip(_AddClipper oldClipper) => false;
}

class _AddPainter extends CustomPainter {
  const _AddPainter({required this.active});

  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final path = planFlowGoalAddPath(size);
    canvas.drawPath(
      path,
      Paint()
        ..color = active ? AppColors.accent.withValues(alpha: 0.1) : _addFill,
    );
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..color = active ? AppColors.accent.withValues(alpha: 0.6) : _addStroke;
    canvas.save();
    canvas.clipPath(path);
    for (final metric in path.computeMetrics()) {
      for (var distance = 0.0; distance < metric.length; distance += 10) {
        canvas.drawPath(
          metric.extractPath(distance, math.min(distance + 5, metric.length)),
          stroke,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AddPainter oldDelegate) => oldDelegate.active != active;
}

// ---------------------------------------------------------------------------
// 현재 → 최종

class _FinalStrip extends StatelessWidget {
  const _FinalStrip({required this.editor, required this.studentId});

  final PlanFlowGoalEditor editor;
  final String studentId;

  @override
  Widget build(BuildContext context) {
    final current = editor.currentOf(studentId);
    final target = editor.finalTargetsOf(studentId);
    return Row(
      key: const ValueKey('plan-flow-goal-final'),
      children: [
        for (final (index, group) in PlanFlowGoalGroup.values.indexed) ...[
          if (index > 0) const SizedBox(width: 10),
          Expanded(
            child: _FinalItem(
              key: ValueKey('plan-flow-goal-final-${group.name}'),
              group: group,
              current: current,
              target: target,
              hasGoal: editor.hasGoal(studentId, group.keys),
              onClear: () => editor.clearGoal(group.keys),
            ),
          ),
        ],
      ],
    );
  }
}

class _FinalItem extends StatelessWidget {
  const _FinalItem({
    super.key,
    required this.group,
    required this.current,
    required this.target,
    required this.hasGoal,
    required this.onClear,
  });

  final PlanFlowGoalGroup group;
  final Map<String, int> current;
  final Map<String, int> target;
  final bool hasGoal;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final now = planFlowGoalGroupText(group, current);
    final goal = planFlowGoalGroupText(group, target);
    final progress = planFlowGoalGroupProgress(group, current, target);
    final long = group == PlanFlowGoalGroup.skill ||
        group == PlanFlowGoalGroup.equipment ||
        group == PlanFlowGoalGroup.ability;
    return SkewBox(
      fill: AppColors.indicatorSurface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SubHeader(group.label, fontSize: AppType.indicatorLabelSize),
                const Spacer(),
                if (hasGoal)
                  SizedBox(
                    width: 20,
                    height: 18,
                    child: IconButton(
                      key: ValueKey('plan-flow-goal-clear-${group.name}'),
                      tooltip: '${group.label} 목표 지우기',
                      onPressed: onClear,
                      padding: EdgeInsets.zero,
                      iconSize: 14,
                      icon: const Icon(
                        Icons.close_rounded,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
              ],
            ),
            Expanded(
              child: Semantics(
                container: true,
                label: '${group.label} 현재 → 최종',
                value: '$now에서 $goal',
                child: ExcludeSemantics(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(
                          now,
                          style: _valueStyle(
                            AppType.bodyLargeSize,
                            color: AppColors.textMuted,
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          child: Icon(
                            Icons.arrow_forward_rounded,
                            size: 16,
                            color: AppColors.accent,
                          ),
                        ),
                        Text(
                          goal,
                          style: _valueStyle(
                            long
                                ? AppType.headlineMediumSize
                                : AppType.displaySmallSize,
                            color: hasGoal ? AppColors.text : AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 4,
              child: ColoredBox(
                color: Colors.white.withValues(alpha: 0.08),
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: progress,
                  child: const ColoredBox(color: AppColors.primary),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// C 보조

/// 프리셋 행 부제(단계마다 바꾸는 값, `Lv.30 → EX 5`).
String planFlowGoalPresetSummary(PlanElementPreset preset) {
  String stage(Map<String, int> values) {
    final parts = [
      if (values['level'] case final level?) 'Lv.$level',
      if (values['student_star'] case final star?) '★$star',
      if (values['ex_skill'] case final ex?) 'EX $ex',
      if (values.keys.any((key) => key.startsWith('skill'))) '스킬',
      if (values.keys.any((key) => key.endsWith('_tier'))) '장비',
      if (values['weapon_level'] case final weapon?) '무기 Lv.$weapon',
      if (values['bond_rank'] case final bond?) '인연 $bond',
    ];
    return parts.isEmpty ? '목표 없음' : parts.join('·');
  }

  return preset.stages.isEmpty
      ? '단계가 없습니다'
      : preset.stages.map(stage).join(' → ');
}

/// 2단계 C 보조(단계 프리셋 · 다른 학생에도 적용 · 이 학생 재화). 캔버스 전체를 받는다.
class PlanFlowGoalAside extends StatelessWidget {
  const PlanFlowGoalAside({
    super.key,
    required this.flow,
    required this.editor,
    this.presets,
  });

  final PlanFlowController flow;
  final PlanFlowGoalEditor editor;

  /// 단계 프리셋 저장소(FE4-i). 저장된 프리셋 행에 이름 바꾸기·삭제와 저장 안내를 단다.
  final RepositoryPresetsController? presets;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([flow, editor, ?presets]),
    builder: (context, _) => LayoutBuilder(
      builder: (context, constraints) => _build(context, constraints.biggest),
    ),
  );

  Widget _build(BuildContext context, Size size) {
    final studentId = editor.studentId;
    final sy = size.height / 1208;
    final right = planFlowProtoRect(size, 2538, 0, 0, 0).left;
    double y(double protoTop) => (protoTop - 184) * sy;
    Rect row(double top, double height, double inset) {
      final left = planFlowAsideLeftAt(size, top) + inset * size.width / 2560;
      return Rect.fromLTRB(left, top, math.max(left, right), top + height);
    }

    final children = <Widget>[];
    final header = row(y(231.2), 34, 36.8);
    children.add(
      Positioned.fromRect(
        rect: header,
        child: Row(
          children: [
            Text('단계 프리셋', style: kitDisplayStyle(AppType.panelTitleSize)),
            const SizedBox(width: 8),
            const InfoPopover(
              key: ValueKey('plan-flow-goal-aside-info'),
              label: '단계 프리셋',
              title: '단계 프리셋',
              width: 300,
              children: [
                InfoPopoverText.plain(
                  '프리셋은 학생과 상관없이 단계 구성만 담습니다. 학생에게 적용하면 그 학생의 현재 값에서 시작해 목표만 '
                  '채웁니다. 위 바의 "지금 구성을 프리셋으로"가 지금 학생의 단계를 이 계정에 저장하고, 저장한 프리셋은 '
                  '여기서 이름을 바꾸거나 지웁니다.',
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (studentId == null) {
      return Stack(
        key: const ValueKey('plan-flow-goal-aside'),
        children: children,
      );
    }
    final mode = editor.modeOf(studentId);
    var top = y(277.2);
    if (editor.presets.isEmpty) {
      final rect = row(top, 64, 16);
      children.add(
        Positioned.fromRect(
          rect: rect,
          child: const DiagonalRow(
            key: ValueKey('plan-flow-goal-aside-presets-empty'),
            variant: DiagonalRowVariant.row,
            padding: EdgeInsets.symmetric(horizontal: 24),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '만든 단계 프리셋이 없습니다. 한 번에 MAX나 직접 입력으로 시작한 뒤 "지금 구성을 프리셋으로"로 저장합니다.',
                maxLines: 2,
                style: _mutedStyle,
              ),
            ),
          ),
        ),
      );
      top = rect.bottom + 8 * sy;
    }
    final store = presets;
    Widget presetRow(PlanElementPreset preset) {
      final presetMode = planFlowGoalPresetMode(preset.id);
      final applied = mode == presetMode;
      return Semantics(
        selected: applied,
        child: DiagonalRow(
          key: ValueKey('plan-flow-goal-aside-preset-${preset.id}'),
          variant: DiagonalRowVariant.srow,
          mark: applied ? DiagonalRowMark.selected : DiagonalRowMark.none,
          onTap: () => editor.applyMode(presetMode),
          padding: const EdgeInsets.only(left: 23.3, right: 14),
          child: _PresetRowContent(
            key: ValueKey('plan-flow-goal-aside-preset-${preset.id}-content'),
            preset: preset,
            applied: applied,
            store: preset.repositoryPresetId == null || store == null
                ? null
                : store,
          ),
        ),
      );
    }

    final others = [
      for (final id in editor.studentIds)
        if (id != studentId) id,
    ];
    // FU2: 4개까지이고 들어가면 행 그대로. 4개를 넘거나(FU1 발견 2 — 전에는 5번째부터 안 보였다) 창이 낮아 들어가지
    // 않으면 세로 스크롤 목록으로 모두 보인다(FU1 ⑳과 같은 목록). 목록 높이는 옛 4행 자리까지, 아래(저장 안내 ·
    // 다른 학생 안내 · 학생 한 행 · 아래 버튼 · 재화 요약)를 남긴 높이까지다.
    const presetLimit = 4;
    const presetExtent = 64.0;
    final presetGap = 8 * sy;
    final messageShown =
        store?.message?.shownIn(RepositoryPresetsScope.presets) ?? false;
    final reserved =
        (messageShown ? 44 + 6 * sy : 0) +
        (others.isEmpty ? 0 : 18 * sy + 24 + 62 + 8 * sy + 50 + 14 * sy) +
        92 +
        8;
    final presetRoom = size.height - top - reserved - presetGap;
    final presetCount = editor.presets.length;
    double rowsHeight(int count) =>
        count * presetExtent + math.max(0, count - 1) * presetGap;
    if (presetCount <= presetLimit && rowsHeight(presetCount) <= presetRoom) {
      for (final preset in editor.presets) {
        final rect = row(top, presetExtent, 9.3);
        children.add(Positioned.fromRect(rect: rect, child: presetRow(preset)));
        top = rect.bottom + presetGap;
      }
    } else {
      final height = math.min(
        rowsHeight(math.min(presetCount, presetLimit)),
        math.max(presetExtent, presetRoom),
      );
      final listTop = top;
      // PL1 P11: 다른 학생 목록과 같이 상자 왼쪽 아래 = 행 왼쪽 사선의 아래 끝(우측 트림 틀 사선 = 행 사선).
      final listLeft =
          planFlowAsideLeftAt(size, listTop + height) + 9.3 * size.width / 2560;
      final byId = {for (final preset in editor.presets) preset.id: preset};
      children.add(
        Positioned(
          key: const ValueKey('plan-flow-goal-aside-presets-list'),
          left: listLeft,
          top: listTop,
          width: math.max(0.0, right - listLeft),
          height: height,
          child: _AsideRowList(
            keyPrefix: 'plan-flow-goal-aside-presets',
            ids: [for (final preset in editor.presets) preset.id],
            rowExtent: presetExtent,
            rowGap: presetGap,
            leftAt: (y) =>
                planFlowAsideLeftAt(size, listTop + y) +
                9.3 * size.width / 2560 -
                listLeft,
            rowBuilder: (id) => presetRow(byId[id]!),
          ),
        ),
      );
      top = listTop + height + presetGap;
    }
    // 저장 안내(저장 결과 · 실패 · 다시 읽음) + 다시 저장.
    if (store != null) {
      if (store.message case final message?
          when message.shownIn(RepositoryPresetsScope.presets)) {
        final rect = row(top, 44, 16.2);
        children.add(
          Positioned.fromRect(
            rect: rect,
            child: PlanFlowStoreMessage(
              key: const ValueKey('plan-flow-goal-presets-message'),
              message: message,
              retryKey: const ValueKey('plan-flow-goal-presets-retry'),
              onRetry: store.canRetry ? store.retry : null,
            ),
          ),
        );
        top = rect.bottom + 6 * sy;
      }
    }

    final applicable = mode != null && mode != planFlowGoalModeDirect;
    if (others.isNotEmpty) {
      final caption = row(top + 12 * sy, 24, 16.2);
      children.add(
        Positioned.fromRect(
          rect: caption,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              applicable
                  ? '다른 학생에도 적용 · ${editor.modeLabel(mode)}'
                  : '다른 학생에도 적용 · 프리셋이나 MAX를 고르면 씁니다',
              key: const ValueKey('plan-flow-goal-apply-caption'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KV.labelStyle,
            ),
          ),
        ),
      );
      top = caption.bottom + 6 * sy;
      const shownLimit = 4;
      Widget otherRow(String other) {
        final otherMode = editor.modeOf(other);
        final stages = flow.draft.stagesByStudent[other]?.length ?? 0;
        final sub = stages == 0
            ? '목표 없음'
            : otherMode == null
            ? '$stages단계 · 완료'
            : '${editor.modeLabel(otherMode)} $stages단계 · 완료';
        return DiagonalRow(
          key: ValueKey('plan-flow-goal-other-$other'),
          variant: DiagonalRowVariant.row,
          padding: const EdgeInsets.only(left: 22.9, right: 14),
          child: Row(
            children: [
              PortraitStrip(
                studentIds: [other],
                maxVisible: 1,
                portraitSize: const Size(49, 40),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      editor.displayName(other),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _bodyStyle.copyWith(fontWeight: AppType.bold),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _mutedStyle,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: TonalButton(
                    key: ValueKey('plan-flow-goal-apply-$other'),
                    label: !applicable
                        ? '적용'
                        : stages == 0
                        ? '${editor.modeLabel(mode)} 적용'
                        : '바꾸기',
                    height: 28,
                    horizontalPadding: 12,
                    fontSize: AppType.bodySmallSize,
                    onPressed: applicable && otherMode != mode
                        ? () => editor.applyCurrentModeTo([other])
                        : null,
                  ),
                ),
              ),
            ],
          ),
        );
      }

      // FU1 ⑳: 칸에 다 들어가면 행을 그대로 두고, 4명을 넘거나 창이 낮아 들어가지 않으면 세로 스크롤 목록으로 모두
      // 보인다(키트 사선 스크롤바 · 포그). 목록 높이는 넘칠 때 옛 "4명 + 외 n명 안내" 자리와 같아 아래 버튼 ·
      // 재화 요약 자리가 그대로다. 남는 높이 = 캔버스 바닥까지에서 아래 버튼(50) · 재화 요약(92)을 뺀 값.
      const rowExtent = 62.0;
      final rowGap = 8 * sy;
      final needed = others.length * rowExtent + (others.length - 1) * rowGap;
      final room = size.height - top - (50 + 14 * sy) - 92 - 8 - rowGap;
      if (others.length <= shownLimit && needed <= room) {
        for (final other in others) {
          final rect = row(top, rowExtent, 22.9);
          children.add(Positioned.fromRect(rect: rect, child: otherRow(other)));
          top = rect.bottom + rowGap;
        }
      } else {
        final height = others.length > shownLimit
            ? math.min(
                shownLimit * rowExtent +
                    22 +
                    (shownLimit * 8 + 6) * sy -
                    rowGap,
                math.max(rowExtent, room),
              )
            : math.max(rowExtent, room);
        final listTop = top;
        // PL1 P11: 목록 상자 왼쪽 아래 = 행 왼쪽 사선(C 사선 + 행 들여쓰기)의 아래 끝. 그래야 키트 우측 트림 틀의 왼쪽
        // 사선이 행이 따르는 사선과 겹친다(전에는 C 사선 자리라 틀을 켜면 자르기에 왼쪽 변이 가려졌다).
        final listLeft =
            planFlowAsideLeftAt(size, listTop + height) +
            22.9 * size.width / 2560;
        children.add(
          Positioned(
            key: const ValueKey('plan-flow-goal-others-list'),
            left: listLeft,
            top: listTop,
            width: math.max(0.0, right - listLeft),
            height: height,
            child: _AsideRowList(
              keyPrefix: 'plan-flow-goal-others',
              ids: others,
              rowExtent: rowExtent,
              rowGap: rowGap,
              leftAt: (y) =>
                  planFlowAsideLeftAt(size, listTop + y) +
                  22.9 * size.width / 2560 -
                  listLeft,
              rowBuilder: otherRow,
            ),
          ),
        );
        top = listTop + height + rowGap;
      }
      final all = row(top, 50, 10.2);
      children.add(
        Positioned.fromRect(
          rect: all,
          // FU2: 강조는 둥근 사각형 버튼 외곽을 따른다(F3c-12 발견 4 — 전에는 줄 전체 451×50에 평행사변형).
          // 대상은 줄인 버튼 상자(FittedBox)이고, 모서리 둥글기는 줄인 비율만큼 줄인다.
          child: Align(
            alignment: Alignment.centerLeft,
            child: TutorialTarget(
              id: TutorialTargets.planAllMaxPreset,
              shape: TutorialHighlightShape.roundedRect,
              radius: AppRadii.control,
              outline: (size) => tutorialHighlightPath(
                Offset.zero & size,
                shape: TutorialHighlightShape.roundedRect,
                targetRadius: AppRadii.control * size.height / _applyAllHeight,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: TonalButton(
                  key: const ValueKey('plan-flow-goal-apply-all'),
                  label: applicable
                      ? '고른 ${editor.studentIds.length}명 모두 ${editor.modeLabel(mode)}로'
                      : '고른 ${editor.studentIds.length}명 모두 같은 목표로',
                  icon: Icons.groups_rounded,
                  variant: TonalButtonVariant.ghost,
                  height: _applyAllHeight,
                  fontSize: AppType.bodySize,
                  onPressed: applicable
                      ? () {
                          editor.applyCurrentModeTo(others);
                          if (editor.studentIds.every(
                            (id) => editor.modeOf(id) == planFlowGoalModeMax,
                          )) {
                            TutorialHooksScope.emit(
                              context,
                              TutorialSignals.planAllMaxApplied,
                            );
                          }
                        }
                      : null,
                ),
              ),
            ),
          ),
        ),
      );
      top = all.bottom + 14 * sy;
    }

    // 이 학생 재화 요약.
    final calculation = flow.calculation;
    final stageIds = {
      for (final stage
          in flow.draft.stagesByStudent[studentId] ??
              const <PlanFlowStageDraft>[])
        stage.id,
    };
    final costs = [
      for (final id in stageIds) ?calculation?.stageCosts[id],
    ];
    final resourceKeys = {
      for (final cost in costs)
        for (final resource in cost.resources) resource.resourceKey,
    };
    final shortKeys = {
      for (final cost in costs)
        for (final resource in cost.resources)
          if ((resource.shortageAtEntry ?? 0) > 0) resource.resourceKey,
    };
    final known = costs.isNotEmpty && costs.length == stageIds.length;
    final summary = row(top, 92, 4.9);
    children.add(
      Positioned.fromRect(
        rect: summary,
        child: DiagonalRow(
          key: const ValueKey('plan-flow-goal-aside-summary'),
          variant: DiagonalRowVariant.row,
          padding: const EdgeInsets.only(left: 28.2, right: 14),
          child: Row(
            children: [
              Expanded(
                child: KV(
                  label: '이 학생 재화',
                  value: Text(
                    known ? '${resourceKeys.length}종' : '—',
                    key: const ValueKey('plan-flow-goal-aside-resources'),
                    style: kitDisplayStyle(AppType.displaySmallSize),
                  ),
                ),
              ),
              Expanded(
                child: KV(
                  label: '부족',
                  value: Text(
                    known && costs.any((cost) => cost.shortageKnown)
                        ? '${shortKeys.length}종'
                        : '—',
                    key: const ValueKey('plan-flow-goal-aside-shortage'),
                    style: kitDisplayStyle(
                      AppType.displaySmallSize,
                      color: AppColors.accent,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Stack(
      key: const ValueKey('plan-flow-goal-aside'),
      children: children,
    );
  }
}

/// FU1 ⑳: '다른 학생에도 적용' 학생 행 세로 스크롤 목록(키트 [DiagonalScrollbar] · 포그). 행 왼쪽은 그 행이 지금
/// 보이는 높이의 C 사선을 따른다([leftAt], 목록 기준 y). 키: `<keyPrefix>-scroll`, 스크롤바 `<keyPrefix>-*`, 행은
/// [rowBuilder]가 단 키(`plan-flow-goal-other-<id>`). FU2: C 단계 프리셋 행(5개 이상)도 같은 목록을 쓴다
/// ([keyPrefix] `plan-flow-goal-aside-presets`).
class _AsideRowList extends StatefulWidget {
  const _AsideRowList({
    required this.keyPrefix,
    required this.ids,
    required this.rowExtent,
    required this.rowGap,
    required this.leftAt,
    required this.rowBuilder,
  });

  final String keyPrefix;
  final List<String> ids;
  final double rowExtent;
  final double rowGap;
  final double Function(double y) leftAt;
  final Widget Function(String id) rowBuilder;

  @override
  State<_AsideRowList> createState() => _AsideRowListState();
}

class _AsideRowListState extends State<_AsideRowList> {
  /// 행 오른쪽 끝과 세로 스크롤바 사이.
  static const _scrollbarReserve = 16.0;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final count = widget.ids.length;
      final pitch = widget.rowExtent + widget.rowGap;
      final contentHeight = count == 0
          ? 0.0
          : pitch * (count - 1) + widget.rowExtent;
      final width = constraints.maxWidth;
      // K2 #25(사진 8): 포그 · 행 · 막대를 목록 상자(왼쪽 = 행이 따르는 C 사선, [leftAt])로 자른다. 전에는 포그가 목록
      // 사각형 전체(왼쪽 = 목록 아래 끝 사선 자리)에 그려져 위쪽에서 C 사선 밖으로 튀어나왔다.
      return ClipPath(
        key: ValueKey('${widget.keyPrefix}-clip'),
        clipper: PlanFlowGoalAsideListClipper(
          topLeft: widget.leftAt(0),
          bottomLeft: widget.leftAt(constraints.maxHeight),
        ),
        child: DiagonalScrollbar(
          keyPrefix: widget.keyPrefix,
          controller: _scroll,
          contentExtent: contentHeight,
          trackPoint: _othersTrackPoint,
          // PL1 P11: IV1 키트 외곽 틀(우측 트림 = 왼쪽 `/` · 오른쪽 수직, 목록 상자 모양과 같다). 포그 · 드래그도 틀
          // 모양으로 잘린다. 같은 자리의 판은 없고 자르기([PlanFlowGoalAsideListClipper])는 틀 바깥 변과 겹친다.
          frame: DiagonalScrollbarFrame.trimRight,
          child: SingleChildScrollView(
            key: ValueKey('${widget.keyPrefix}-scroll'),
            controller: _scroll,
            child: AnimatedBuilder(
              animation: _scroll,
              builder: (context, _) {
                final scroll = _scroll.hasClients ? _scroll.offset : 0.0;
                final rows = <Widget>[];
                for (final (index, id) in widget.ids.indexed) {
                  final top = pitch * index;
                  final left = widget.leftAt(top - scroll);
                  rows.add(
                    Positioned(
                      left: left,
                      top: top,
                      width: math.max(0.0, width - _scrollbarReserve - left),
                      height: widget.rowExtent,
                      child: widget.rowBuilder(id),
                    ),
                  );
                }
                return SizedBox(
                  width: width,
                  height: contentHeight,
                  child: Stack(children: rows),
                );
              },
            ),
          ),
        ),
      );
    },
  );
}

/// '다른 학생에도 적용' · 단계 프리셋 세로 목록 상자(K2 #25): 왼쪽 변은 위 [topLeft] → 아래 [bottomLeft]의 사선, 오른쪽은
/// 목록 끝 세로선이다.
class PlanFlowGoalAsideListClipper extends CustomClipper<Path> {
  const PlanFlowGoalAsideListClipper({
    required this.topLeft,
    required this.bottomLeft,
  });

  final double topLeft;
  final double bottomLeft;

  @override
  Path getClip(Size size) => Path()
    ..addPolygon([
      Offset(topLeft, 0),
      Offset(size.width, 0),
      Offset(size.width, size.height),
      Offset(bottomLeft, size.height),
    ], true);

  @override
  bool shouldReclip(PlanFlowGoalAsideListClipper oldClipper) =>
      oldClipper.topLeft != topLeft || oldClipper.bottomLeft != bottomLeft;
}

/// 학생 행 목록 스크롤바: 오른쪽 끝에서 6px 안쪽 세로선(행 오른쪽 끝이 세로라서).
Offset _othersTrackPoint(Size size, double y, {double trackInset = 10}) =>
    Offset(size.width - 6, y.clamp(0.0, size.height).toDouble());

/// C 프리셋 행 내용: 이름(저장된 프리셋은 인라인으로 바꾼다) · 적용 중 칩 · 단계 요약 · 이름 바꾸기/지우기.
class _PresetRowContent extends StatefulWidget {
  const _PresetRowContent({
    super.key,
    required this.preset,
    required this.applied,
    required this.store,
  });

  final PlanElementPreset preset;
  final bool applied;

  /// 저장된 프리셋이면 그 저장소. 인메모리 프리셋(계획 화면 프리셋 관리)이면 null이다.
  final RepositoryPresetsController? store;

  @override
  State<_PresetRowContent> createState() => _PresetRowContentState();
}

class _PresetRowContentState extends State<_PresetRowContent> {
  bool _renaming = false;

  void _rename(String value) {
    final store = widget.store;
    final presetId = widget.preset.repositoryPresetId;
    setState(() => _renaming = false);
    if (store == null || presetId == null) return;
    if (value.trim().isEmpty || value.trim() == widget.preset.name) return;
    store.renameStagePreset(presetId, value);
  }

  @override
  Widget build(BuildContext context) {
    final preset = widget.preset;
    final store = widget.store;
    final presetId = preset.repositoryPresetId;
    final nameStyle = _bodyStyle.copyWith(
      fontSize: AppType.titleSmallSize,
      fontWeight: AppType.bold,
    );
    return Row(
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: _renaming
                        ? ImeCaretGuard(
                            initialText: preset.name,
                            builder: (_, controller, showCursor) => TextFormField(
                              key: ValueKey(
                                'plan-flow-goal-aside-preset-${preset.id}-name-field',
                              ),
                              controller: controller,
                              autofocus: true,
                              maxLines: 1,
                              textInputAction: TextInputAction.done,
                              style: nameStyle,
                              decoration: const InputDecoration.collapsed(
                                hintText: '프리셋 이름',
                                hintStyle: _mutedStyle,
                              ),
                              onFieldSubmitted: _rename,
                              showCursor: showCursor,
                            ),
                          )
                        : Text(
                            preset.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: nameStyle,
                          ),
                  ),
                  if (widget.applied) ...[
                    const SizedBox(width: 8),
                    const BaChip(label: '적용 중', tone: AppTones.pink),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                planFlowGoalPresetSummary(preset),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _mutedStyle,
              ),
            ],
          ),
        ),
        if (store != null && presetId != null) ...[
          IconButton(
            key: ValueKey('plan-flow-goal-aside-preset-${preset.id}-rename'),
            tooltip: '프리셋 이름 바꾸기',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            color: AppColors.textMuted,
            onPressed: store.canEdit
                ? () => setState(() => _renaming = !_renaming)
                : null,
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            key: ValueKey('plan-flow-goal-aside-preset-${preset.id}-delete'),
            tooltip: '프리셋 지우기',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            color: AppColors.textMuted,
            onPressed: store.canEdit
                ? () => store.deleteStagePreset(presetId)
                : null,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ] else
          const Icon(
            Icons.chevron_right_rounded,
            size: 18,
            color: AppColors.textMuted,
          ),
      ],
    );
  }
}
