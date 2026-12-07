// 목표 정하기 단계 카드 부품(K2, 알파-1.1 사진 피드백 2026-10-31 #16).
//
// 계획 만들기 2단계 목표 정하기(`plan_flow_goal_step.dart`)의 지금 상태 · 단계 카드 안 부품(카드 바탕 · 블록 ·
// LEVEL · STAR · WEAPON + 인연, 성급 9칸, SKILL SUMMARY, EQUIPMENT, ABILITY + 더 보기, 단계 이름 칸)을 그 파일에서 그대로
// 옮겨 공개했다. 프리셋 관리 창(`plan_preset_manager.dart`)이 같은 카드 구조를 쓴다(사용자 확정 #16). 값 · 그리기 · 키는
// 옮기기 전과 같고, 편집은 [PlanGoalCardEditing]으로 받는다 — 목표 정하기는 편집기([PlanFlowGoalEditor])를, 프리셋 관리는
// 자기 초안을 이 인터페이스로 넘긴다. 키 접두어([PlanGoalCardEditing.keyPrefix])도 호출자가 정한다(목표 정하기
// `plan-flow-goal`).
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../geometry/diagonal_geometry.dart';
import '../kit/buttons.dart';
import '../kit/game_assets.dart';
import '../kit/item_background_rule.dart';
import '../kit/item_icon_tile.dart';
import '../kit/kit_pressable.dart';
import '../kit/skew_box.dart';
import '../kit/stepper.dart';
import '../kit/titles.dart';
import '../models/planning_growth_rules.dart';
import 'diagonal_media_list_item.dart' show relationshipRankHeartPath;
import '../tutorial_targets/tutorial_hooks.dart';
import '../kit/ime_caret.dart';

/// 단계 카드 바탕(지금 상태 카드는 [planGoalCurrentCardFill]).
const planGoalCardFill = Color.fromRGBO(27, 42, 58, 0.92);
const planGoalCurrentCardFill = Color.fromRGBO(27, 42, 58, 0.6);
const _blockStroke = Color.fromRGBO(56, 81, 107, 0.75);
const _changedFill = Color.fromRGBO(242, 179, 239, 0.13);
const _starOn = Color.fromRGBO(243, 201, 107, 0.86);
const _weaponStarOn = Color.fromRGBO(113, 199, 244, 0.86);
const _starOff = Color.fromRGBO(56, 81, 107, 0.48);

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

TextStyle _valueStyle(double size, {Color color = AppColors.text}) => TextStyle(
  fontFamily: AppFonts.display,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: size,
  height: 1.05,
  fontWeight: FontWeight.w800,
  color: color,
);

TextStyle _labelStyle(Color color, {FontWeight weight = FontWeight.w800}) =>
    TextStyle(
      fontFamily: AppFonts.body,
      fontFamilyFallback: AppFonts.fallback,
      fontSize: AppType.indicatorLabelSize,
      height: 1.2,
      fontWeight: weight,
      color: color,
    );

/// 카드 편집(K2). 단계 [stageId]의 목표 [key]를 고치고 범위를 알려 준다. 카드는 이 값으로 스테퍼 · 입력 · 성급 칸 ·
/// 더 보기를 만들고, 키는 `<keyPrefix>-<stageId>-<key>` 꼴이다.
abstract interface class PlanGoalCardEditing {
  /// 편집 칸 키 접두어(목표 정하기 `plan-flow-goal`).
  String get keyPrefix;

  /// 단계 [stageId]의 순서(0부터). 없으면 -1.
  int stageIndexOf(String stageId);

  /// [stageIndex]번째 단계에서 [key]가 내려갈 수 있는 가장 낮은 값(앞 단계 · 지금 값).
  int minimumOf(int stageIndex, String key);

  /// [key]의 가장 높은 값.
  int maximumOf(String key);

  /// 앞 단계를 올려서 따라 올라간 칸(파란 바탕).
  bool isPropagated(String stageId, String key);

  void setTarget(String stageId, String key, int value);

  /// "더 보기"를 열고 닫는다.
  void toggleExpanded(String stageId);

  /// 애장품 칸을 "더 보기"에 둘지.
  bool get hasFavoriteItem;
}

/// 사선 블록·카드 path(윗변이 `diagonalCutDepth(h)`만큼 오른쪽으로 밀린 평행사변형, Q 곡선 모서리).
Path planFlowGoalSkewPath(Size size, {double radius = 8}) {
  final depth = math.min(size.width * 0.45, diagonalCutDepth(size.height));
  return diagonalRoundedPolygon(
    [
      Offset(depth, 0),
      Offset(size.width, 0),
      Offset(size.width - depth, size.height),
      Offset(0, size.height),
    ],
    radius: radius,
    corner: DiagonalCornerStyle.quadratic,
  );
}

/// 카드 안 블록 자리(카드 기준, 시안 값). 단계 카드와 지금 상태 카드는 폭만 다르다.
class PlanGoalCardLayout {
  const PlanGoalCardLayout({
    required this.main,
    required this.stars,
    required this.skill,
    required this.equipment,
    required this.ability,
    required this.cost,
  });

  final Rect main;
  final Rect stars;
  final Rect skill;
  final Rect equipment;
  final Rect ability;
  final Rect cost;

  static const stage = PlanGoalCardLayout(
    main: Rect.fromLTWH(108.9, 86, 335.2, 92),
    stars: Rect.fromLTWH(109, 188, 311, 22),
    skill: Rect.fromLTWH(83.1, 220, 337.4, 104),
    equipment: Rect.fromLTWH(57, 334, 343.4, 138),
    ability: Rect.fromLTWH(47.1, 482, 327.1, 46),
    cost: Rect.fromLTWH(20.7, 538, 343.7, 140),
  );

  static const current = PlanGoalCardLayout(
    main: Rect.fromLTWH(108.9, 86, 260.5, 92),
    stars: Rect.fromLTWH(109, 188, 236, 22),
    skill: Rect.fromLTWH(83.1, 220, 262.6, 104),
    equipment: Rect.fromLTWH(57, 334, 268.6, 138),
    ability: Rect.fromLTWH(47.1, 482, 252.4, 46),
    cost: Rect.fromLTWH(20.7, 538, 269, 140),
  );

  /// "더 보기"를 열었을 때 EQUIPMENT·ABILITY·COST 자리 전체.
  Rect get more =>
      Rect.fromLTRB(cost.left, equipment.top, equipment.right, cost.bottom);
}

/// 카드 바탕(사선 평행사변형, 시안 r12 · 테두리 5.2).
class PlanGoalCardPainter extends CustomPainter {
  const PlanGoalCardPainter({
    required this.fill,
    required this.stroke,
    required this.strokeWidth,
  });

  final Color fill;
  final Color stroke;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final path = planFlowGoalSkewPath(size, radius: 12);
    canvas.drawPath(path, Paint()..color = fill);
    canvas.save();
    canvas.clipPath(path);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = strokeWidth
        ..color = stroke,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(PlanGoalCardPainter oldDelegate) =>
      oldDelegate.fill != fill ||
      oldDelegate.stroke != stroke ||
      oldDelegate.strokeWidth != strokeWidth;
}

class PlanGoalCardClipper extends CustomClipper<Path> {
  const PlanGoalCardClipper();

  @override
  Path getClip(Size size) => planFlowGoalSkewPath(size, radius: 12);

  @override
  bool shouldReclip(PlanGoalCardClipper oldClipper) => false;
}

/// 카드 안 사선 블록(시안 #203243 · 테두리 1.8 rgba(56,81,107,.75) · r8).
class PlanGoalBlock extends StatelessWidget {
  const PlanGoalBlock({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final depth = diagonalCutDepth(constraints.maxHeight);
      return CustomPaint(
        painter: const _PlanGoalBlockPainter(),
        child: Padding(
          padding:
              padding ?? EdgeInsets.fromLTRB(depth + 4, 7, depth * 0.5 + 6, 7),
          child: child,
        ),
      );
    },
  );
}

class _PlanGoalBlockPainter extends CustomPainter {
  const _PlanGoalBlockPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path = planFlowGoalSkewPath(size);
    canvas.drawPath(path, Paint()..color = AppColors.indicatorSurface);
    canvas.save();
    canvas.clipPath(path);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..color = _blockStroke,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PlanGoalBlockPainter oldDelegate) => false;
}

/// 블록 소제목 + 선(시안 `.ihdr` 9px + 1px rgba(113,199,244,.42)).
class PlanGoalBlockHeader extends StatelessWidget {
  const PlanGoalBlockHeader(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: SubHeader(text, fontSize: AppType.indicatorLabelSize),
      ),
      const SizedBox(height: 3),
      Container(height: 1, color: AppColors.primary.withValues(alpha: 0.42)),
    ],
  );
}

/// 지금 상태·단계 카드의 LEVEL ~ ABILITY 블록. [editing]이 없으면 읽기 전용이다. [skillTargetId]는 SKILL SUMMARY 블록의
/// 튜토리얼 대상 id다(목표 정하기 마키 1단계, F3c-2). [moreKeyPrefix]는 "더 보기" 키 접두어로, [editing]이 없을 때도
/// [stageId]가 있으면 키를 단다(옮기기 전과 같은 규칙).
Widget planGoalCardBlocks({
  required PlanGoalCardLayout layout,
  required Map<String, int> values,
  required Map<String, int> previous,
  required PlanGoalCardEditing? editing,
  required String? stageId,
  required bool expanded,
  required List<String?> equipmentTypes,
  String? skillTargetId,
  String moreKeyPrefix = 'plan-flow-goal',
}) {
  final editor = editing;
  _ValueControl control(
    String key,
    String label,
    String Function(int) text, {
    bool typed = false,
  }) {
    final value = values[key] ?? 0;
    final stage = stageId;
    final edit = editor;
    if (edit == null || stage == null) {
      return _ValueControl(label: label, value: value, text: text);
    }
    final index = edit.stageIndexOf(stage);
    final minimum = edit.minimumOf(index, key);
    final maximum = math.max(minimum, edit.maximumOf(key));
    return _ValueControl(
      label: label,
      value: value,
      text: text,
      fieldKey: '${edit.keyPrefix}-$stage-$key',
      changed: value != (previous[key] ?? value),
      propagated: edit.isPropagated(stage, key),
      onIncrease: value < maximum
          ? () => edit.setTarget(stage, key, value + 1)
          : null,
      onDecrease: value > minimum
          ? () => edit.setTarget(stage, key, value - 1)
          : null,
      minimum: minimum,
      maximum: maximum,
      // FU1 ⑱: 키보드 입력은 스테퍼와 같은 범위로 고쳐 넣는다.
      onTyped: typed
          ? (typed) => edit.setTarget(
              stage,
              key,
              typed.clamp(minimum, maximum).toInt(),
            )
          : null,
    );
  }

  String plain(int value) => '$value';
  final level = control('level', '레벨', (value) => 'Lv.$value', typed: true);
  final star = control('student_star', '성급', (value) => '★$value');
  final weapon = control(
    'weapon_level',
    '전용무기',
    (value) => value == 0 ? '—' : 'Lv.$value',
    typed: true,
  );
  final bond = control('bond_rank', '인연', plain);
  final skills = [
    for (final (key, label, maximum) in const [
      ('ex_skill', 'EX', 5),
      ('skill1', 'Normal', 10),
      ('skill2', 'Passive', 10),
      ('skill3', 'Sub', 10),
    ])
      (control(key, label, plain), label, maximum),
  ];
  return Positioned.fill(
    child: Stack(
      children: [
        Positioned.fromRect(
          rect: layout.main,
          child: PlanGoalBlock(
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: _LabeledValue(
                    label: 'LEVEL',
                    labelColor: AppColors.accent,
                    control: level,
                    fontSize: AppType.displaySize,
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: _LabeledValue(
                    label: 'STAR',
                    labelColor: AppColors.starDisplay,
                    control: star,
                    fontSize: AppType.titleLargeSize,
                  ),
                ),
                Expanded(
                  flex: 4,
                  child: _LabeledValue(
                    label: 'WEAPON',
                    labelColor: AppColors.primary,
                    control: weapon,
                    fontSize: AppType.titleLargeSize,
                    mutedWhenZero: true,
                  ),
                ),
                Expanded(flex: 3, child: _BondValue(control: bond)),
              ],
            ),
          ),
        ),
        Positioned.fromRect(
          rect: layout.stars,
          child: _StarStrip(
            keyPrefix: editor?.keyPrefix ?? moreKeyPrefix,
            stageId: stageId,
            studentStar: values['student_star'] ?? 1,
            weaponStar: values['weapon_star'] ?? 0,
            onChanged: editor == null || stageId == null
                ? null
                : (key, value) => editor.setTarget(stageId, key, value),
          ),
        ),
        Positioned.fromRect(
          rect: layout.skill,
          child: // F3c-2: 마키 1단계 카드의 스킬 칸(7-2b · 대사 08g-2).
          TutorialTarget(
            id: skillTargetId,
            child: PlanGoalBlock(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const PlanGoalBlockHeader('SKILL SUMMARY'),
                  Expanded(
                    child: Row(
                      children: [
                        for (final (skill, label, maximum) in skills)
                          Expanded(
                            child: _SkillValue(
                              label: label,
                              control: skill,
                              maximum: maximum,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (expanded && editor != null && stageId != null)
          Positioned.fromRect(
            rect: layout.more,
            child: _MoreBlock(editor: editor, stageId: stageId, values: values),
          )
        else ...[
          Positioned.fromRect(
            rect: layout.equipment,
            child: PlanGoalBlock(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // PL1 P12: 장비 칸에는 티어만 있어 레벨을 못 고치는 것처럼 보였다. ABILITY 줄 "더 보기"와 같은
                  // 더보기(장비 레벨 · 애장품 · 능력치 스테퍼)를 장비 머리 오른쪽에도 둔다.
                  if (editor != null && stageId != null)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const Expanded(child: PlanGoalBlockHeader('EQUIPMENT')),
                        const SizedBox(width: 6),
                        _MoreLink(
                          key: ValueKey(
                            '${editor.keyPrefix}-$stageId-equipment-more',
                          ),
                          semanticLabel: '더 보기 · 장비 레벨',
                          onPressed: () => editor.toggleExpanded(stageId),
                        ),
                      ],
                    )
                  else
                    const PlanGoalBlockHeader('EQUIPMENT'),
                  Expanded(
                    child: Row(
                      children: [
                        for (var slot = 1; slot <= 3; slot++)
                          Expanded(
                            child: _EquipmentSlot(
                              slot: slot,
                              type: equipmentTypes.elementAtOrNull(slot - 1),
                              control: control(
                                'equip${slot}_tier',
                                '장비 $slot 티어',
                                (value) => value == 0 ? '-' : 'T$value',
                              ),
                              level: values['equip${slot}_level'] ?? 0,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned.fromRect(
            rect: layout.ability,
            child: PlanGoalBlock(
              child: _AbilityRow(
                values: values,
                onMore: editor == null || stageId == null
                    ? null
                    : () => editor.toggleExpanded(stageId),
                moreKey: stageId == null
                    ? null
                    : '${editor?.keyPrefix ?? moreKeyPrefix}-$stageId-more',
              ),
            ),
          ),
        ],
      ],
    ),
  );
}

/// 값 하나와 미세 조절(▲▼). 읽기 전용이면 [onIncrease]·[onDecrease]가 모두 null이고 버튼을 그리지 않는다.
@immutable
class _ValueControl {
  const _ValueControl({
    required this.label,
    required this.value,
    required this.text,
    this.fieldKey,
    this.changed = false,
    this.propagated = false,
    this.onIncrease,
    this.onDecrease,
    this.minimum = 0,
    this.maximum = 0,
    this.onTyped,
  });

  final String label;
  final int value;
  final String Function(int value) text;

  /// 편집 가능한 칸의 키 접두어(`<keyPrefix>-<stage>-<key>`, 목표 정하기 `plan-flow-goal-<stage>-<key>`).
  final String? fieldKey;
  final bool changed;
  final bool propagated;
  final VoidCallback? onIncrease;
  final VoidCallback? onDecrease;

  /// 스테퍼 범위(편집 가능한 칸만 뜻이 있다).
  final int minimum;
  final int maximum;

  /// 키보드로 넣은 값(FU1 ⑱). null이면 값 글자를 눌러도 입력칸이 열리지 않는다.
  final ValueChanged<int>? onTyped;

  bool get editable => fieldKey != null;

  /// 값 글자 + 의미 노드(Semantics value 3종: value · increasedValue · decreasedValue, 동작과 짝).
  Widget valueText(TextStyle style) {
    final display = Text(
      text(value),
      key: fieldKey == null ? null : ValueKey('$fieldKey-value'),
      maxLines: 1,
      style: style,
    );
    if (!editable) {
      return Semantics(
        container: true,
        label: label,
        value: text(value),
        child: ExcludeSemantics(child: display),
      );
    }
    return Semantics(
      container: true,
      label: '$label 목표',
      value: text(value),
      increasedValue: onIncrease == null ? null : text(value + 1),
      decreasedValue: onDecrease == null ? null : text(value - 1),
      onIncrease: onIncrease,
      onDecrease: onDecrease,
      child: ExcludeSemantics(child: display),
    );
  }

  Widget nudges() => KeyedSubtree(
    key: ValueKey('$fieldKey-nudge'),
    child: NudgeButtons(
      onIncrease: onIncrease,
      onDecrease: onDecrease,
      increaseLabel: '$label 올리기',
      decreaseLabel: '$label 낮추기',
    ),
  );

  /// 바뀐 칸(분홍 사선 바탕)·이어받은 칸(파란 바탕).
  Widget highlight(Widget child) {
    if (!changed && !propagated) return child;
    return SkewBox(
      fill: propagated
          ? AppColors.primary.withValues(alpha: 0.22)
          : _changedFill,
      child: child,
    );
  }
}

class _LabeledValue extends StatelessWidget {
  const _LabeledValue({
    required this.label,
    required this.labelColor,
    required this.control,
    required this.fontSize,
    this.mutedWhenZero = false,
  });

  final String label;
  final Color labelColor;
  final _ValueControl control;
  final double fontSize;
  final bool mutedWhenZero;

  @override
  Widget build(BuildContext context) {
    final muted = mutedWhenZero && control.value == 0;
    return control.highlight(
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, style: _labelStyle(labelColor)),
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (control.onTyped != null)
                    _TypedValue(
                      control: control,
                      style: _valueStyle(
                        fontSize,
                        color: muted ? AppColors.textMuted : AppColors.text,
                      ),
                    )
                  else
                    control.valueText(
                      _valueStyle(
                        fontSize,
                        color: muted ? AppColors.textMuted : AppColors.text,
                      ),
                    ),
                  if (control.editable) ...[
                    const SizedBox(width: 4),
                    control.nudges(),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// FU1 ⑱: 값 글자를 누르면 숫자 입력칸이 된다. 숫자만 받고, Enter를 누르거나 포커스를 벗어나면 확정한다(범위 밖은
/// 스테퍼 범위로 고친다). Esc · 빈 칸은 값을 그대로 둔다. 키: `<fieldKey>-value`(누르는 글자), `<fieldKey>-input`.
class _TypedValue extends StatefulWidget {
  const _TypedValue({required this.control, required this.style});

  final _ValueControl control;
  final TextStyle style;

  @override
  State<_TypedValue> createState() => _TypedValueState();
}

class _TypedValueState extends State<_TypedValue> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  @override
  void dispose() {
    _focus
      ..removeListener(_focusChanged)
      ..dispose();
    _text.dispose();
    super.dispose();
  }

  void _focusChanged() {
    if (!_focus.hasFocus) _finish(commit: true);
  }

  void _start() {
    final text = '${widget.control.value}';
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: 0, extentOffset: text.length),
    );
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _editing) _focus.requestFocus();
    });
  }

  void _finish({required bool commit}) {
    if (!_editing) return;
    final typed = int.tryParse(_text.text);
    final onTyped = widget.control.onTyped;
    setState(() => _editing = false);
    if (commit &&
        typed != null &&
        onTyped != null &&
        typed != widget.control.value) {
      onTyped(typed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final control = widget.control;
    if (!_editing) {
      return MouseRegion(
        cursor: SystemMouseCursors.text,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: _start,
          child: control.valueText(widget.style),
        ),
      );
    }
    // 입력칸 폭: 지금 글자와 가장 큰 값 글자 중 넓은 쪽(입력 중 카드가 흔들리지 않게).
    final scaler = MediaQuery.textScalerOf(context);
    double width(String text) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: widget.style),
        maxLines: 1,
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final size = painter.width;
      painter.dispose();
      return size;
    }

    return SizedBox(
      width:
          math.max(
            width(control.text(control.value)),
            width('${control.maximum}'),
          ) +
          4,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _finish(commit: false),
        },
        child: TextField(
          key: ValueKey('${control.fieldKey}-input'),
          controller: _text,
          focusNode: _focus,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter('${control.maximum}'.length),
          ],
          cursorColor: AppColors.accent,
          style: widget.style,
          maxLines: 1,
          decoration: const InputDecoration.collapsed(hintText: null),
          onSubmitted: (_) => _finish(commit: true),
          // 데스크톱은 바깥을 눌러도 포커스가 남는다. 바깥 누르기도 확정으로 본다.
          onTapOutside: (_) => _finish(commit: true),
        ),
      ),
    );
  }
}

/// 인연 하트(시안 34×31, 숫자 15.75 w900 #27465a).
class _BondValue extends StatelessWidget {
  const _BondValue({required this.control});

  final _ValueControl control;

  @override
  Widget build(BuildContext context) => control.highlight(
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 34,
              height: 31,
              child: CustomPaint(
                painter: const _HeartPainter(),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: control.valueText(
                      const TextStyle(
                        color: Color(0xff27465a),
                        fontSize: 15.75,
                        fontWeight: FontWeight.w900,
                        height: 1,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (control.editable) ...[
              const SizedBox(width: 4),
              control.nudges(),
            ],
          ],
        ),
      ),
    ),
  );
}

class _HeartPainter extends CustomPainter {
  const _HeartPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path = relationshipRankHeartPath(size);
    canvas.drawPath(
      path,
      Paint()..color = const Color(0xff94506f).withValues(alpha: 0.18),
    );
    canvas.drawPath(path, Paint()..color = const Color(0xffffb9e3));
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = math.max(1, size.shortestSide * 0.075)
        ..color = const Color(0xffec70bd),
    );
  }

  @override
  bool shouldRepaint(_HeartPainter oldDelegate) => false;
}

class _SkillValue extends StatelessWidget {
  const _SkillValue({
    required this.label,
    required this.control,
    required this.maximum,
  });

  final String label;
  final _ValueControl control;
  final int maximum;

  @override
  Widget build(BuildContext context) => control.highlight(
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: _labelStyle(AppColors.textMuted, weight: AppType.semiBold),
            ),
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                control.valueText(_valueStyle(AppType.headlineLargeSize)),
                Text(
                  '/$maximum',
                  style: _mutedStyle.copyWith(fontSize: AppType.microSize),
                ),
                if (control.editable) ...[
                  const SizedBox(width: 3),
                  control.nudges(),
                ],
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// 장비 한 칸(시안: 아이콘 48×38 + 티어 배지, `Lv.50/50`, 막대 52×3, 티어 ◀▶).
class _EquipmentSlot extends StatelessWidget {
  const _EquipmentSlot({
    required this.slot,
    required this.type,
    required this.control,
    required this.level,
  });

  final int slot;
  final String? type;
  final _ValueControl control;
  final int level;

  @override
  Widget build(BuildContext context) {
    final tier = control.value;
    final type = this.type;
    final maximum = equipmentTierMaximumLevels[tier] ?? 0;
    final icon = type == null || tier < 1
        ? null
        : GameAssets.equipmentIcon(type, tier);
    return control.highlight(
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  ItemIconTile(
                    iconAsset: icon,
                    // K2 #11: 아이템 배경 규칙 — 일반 장비(`Equipment_Icon_*_TierN`)는 규칙대로 기본이다.
                    background: itemBackgroundForIconAsset(icon),
                    size: const Size(48, 38),
                  ),
                  Positioned(
                    left: -4,
                    top: -6,
                    child: Container(
                      height: 15,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      alignment: Alignment.center,
                      color: const Color.fromRGBO(6, 8, 14, 0.9),
                      child: control.valueText(
                        _labelStyle(const Color(0xffa8e0ff)),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('Lv.$level', style: _valueStyle(AppType.bodySize)),
                  Text(
                    '/$maximum',
                    style: _mutedStyle.copyWith(
                      fontSize: AppType.indicatorLabelSize,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              SizedBox(
                width: 52,
                height: 3,
                child: ColoredBox(
                  color: Colors.white.withValues(alpha: 0.1),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: maximum <= 0
                        ? 0
                        : (level / maximum).clamp(0.0, 1.0).toDouble(),
                    child: const ColoredBox(color: AppColors.primary),
                  ),
                ),
              ),
              if (control.editable) ...[
                const SizedBox(height: 4),
                KeyedSubtree(
                  key: ValueKey('${control.fieldKey}-nudge'),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SideNudge(
                        icon: Icons.chevron_left_rounded,
                        label: '장비 $slot 티어 내리기',
                        onPressed: control.onDecrease,
                      ),
                      const SizedBox(width: 2),
                      _SideNudge(
                        icon: Icons.chevron_right_rounded,
                        label: '장비 $slot 티어 올리기',
                        onPressed: control.onIncrease,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 가로 미세 조절(시안 `.nd` 22 폭, 장비 티어 ◀▶).
class _SideNudge extends StatelessWidget {
  const _SideNudge({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: onPressed == null ? kitDisabledOpacity : 1,
    child: KitPressable(
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, state) {
        final active = state.hovered || state.focused;
        return Container(
          width: 22,
          height: 14,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active
                ? AppColors.accent.withValues(alpha: 0.25)
                : AppColors.primary.withValues(alpha: 0.1),
            borderRadius: const BorderRadius.all(Radius.circular(3)),
          ),
          child: Icon(
            icon,
            size: 14,
            color: active ? AppColors.accent : AppColors.textMuted,
          ),
        );
      },
    ),
  );
}

/// ABILITY 한 줄(시안 `HP 0 | ATK 0 | HEAL 0`) + "더 보기".
class _AbilityRow extends StatelessWidget {
  const _AbilityRow({required this.values, this.onMore, this.moreKey});

  final Map<String, int> values;
  final VoidCallback? onMore;
  final String? moreKey;

  @override
  Widget build(BuildContext context) {
    final style = _mutedStyle.copyWith(fontSize: AppType.microSize);
    final strong = style.copyWith(
      color: AppColors.text,
      fontWeight: AppType.bold,
    );
    final onMore = this.onMore;
    final moreKey = this.moreKey;
    return Row(
      children: [
        const SubHeader('ABILITY'),
        const SizedBox(width: 8),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(
              TextSpan(
                children: [
                  for (final (index, (key, label)) in const [
                    ('stat_hp', 'HP'),
                    ('stat_atk', 'ATK'),
                    ('stat_heal', 'HEAL'),
                  ].indexed) ...[
                    if (index > 0)
                      const TextSpan(
                        text: '  |  ',
                        style: TextStyle(color: AppColors.outline),
                      ),
                    TextSpan(text: '$label '),
                    TextSpan(text: '${values[key] ?? 0}', style: strong),
                  ],
                ],
              ),
              style: style,
            ),
          ),
        ),
        if (onMore != null)
          _MoreLink(
            key: moreKey == null ? null : ValueKey<String>(moreKey),
            semanticLabel: '더 보기 · 장비 레벨 · 애장품 · 능력치',
            onPressed: onMore,
          ),
      ],
    );
  }
}

/// "더 보기 ⌄" 글자 버튼(ABILITY 줄 · PL1 P12 장비 머리가 같이 쓴다).
class _MoreLink extends StatelessWidget {
  const _MoreLink({
    super.key,
    required this.semanticLabel,
    required this.onPressed,
  });

  final String semanticLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => KitPressable(
    onPressed: onPressed,
    semanticLabel: semanticLabel,
    builder: (context, state) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '더 보기',
          style: _mutedStyle.copyWith(
            fontSize: AppType.microSize,
            color: state.hovered || state.focused
                ? AppColors.accent
                : AppColors.textMuted,
          ),
        ),
        const Icon(
          Icons.expand_more_rounded,
          size: 16,
          color: AppColors.textMuted,
        ),
      ],
    ),
  );
}

/// "더 보기" 칸 가로세로 비(옛 GridView `childAspectRatio`).
const _moreCellAspect = 3.2;

/// "더 보기"(FD-072): 카드에 칸이 없는 목표(장비 레벨 · 애장품 · 추가 능력치 · 전용무기 성급)를 스테퍼로 고친다.
class _MoreBlock extends StatelessWidget {
  const _MoreBlock({
    required this.editor,
    required this.stageId,
    required this.values,
  });

  final PlanGoalCardEditing editor;
  final String stageId;
  final Map<String, int> values;

  @override
  Widget build(BuildContext context) {
    final index = editor.stageIndexOf(stageId);
    final fields = <(String, String)>[
      ('equip1_level', '장비 1 Lv'),
      ('equip2_level', '장비 2 Lv'),
      ('equip3_level', '장비 3 Lv'),
      if (editor.hasFavoriteItem) ('equip4_tier', '애장품'),
      ('weapon_star', '무기 ★'),
      ('stat_hp', 'HP'),
      ('stat_atk', 'ATK'),
      ('stat_heal', 'HEAL'),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final depth = diagonalCutDepth(constraints.maxHeight);
        return PlanGoalBlock(
          padding: EdgeInsets.fromLTRB(depth + 4, 8, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: PlanGoalBlockHeader('더 보기 · 카드에 없는 목표'),
                  ),
                  const SizedBox(width: 8),
                  TonalButton(
                    key: ValueKey('${editor.keyPrefix}-$stageId-less'),
                    label: '접기',
                    variant: TonalButtonVariant.ghost,
                    height: 24,
                    horizontalPadding: 10,
                    fontSize: AppType.captionSize,
                    onPressed: () => editor.toggleExpanded(stageId),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Expanded(
                // PL1 P13: 2열 칸 줄마다 블록 왼쪽 사선(80° `/`)만큼 왼쪽으로 민다 — 줄 x 차이 = 줄 y 차이 / tan80
                // ([diagonalCutDepth]). 칸 크기(폭 절반 · 폭/3.2)는 옛 GridView와 같다.
                child: LayoutBuilder(
                  builder: (context, grid) {
                    final cellWidth = grid.maxWidth / 2;
                    final cellHeight = cellWidth / _moreCellAspect;
                    Widget cell((String, String)? field) {
                      if (field == null) return const SizedBox.shrink();
                      final (key, label) = field;
                      final minimum = editor.minimumOf(index, key);
                      final maximum = math.max(minimum, editor.maximumOf(key));
                      return Align(
                        alignment: Alignment.centerLeft,
                        child: BaStepper(
                          key: ValueKey('${editor.keyPrefix}-$stageId-$key'),
                          label: label,
                          value: values[key] ?? 0,
                          minimum: minimum,
                          maximum: maximum,
                          propagated: editor.isPropagated(stageId, key),
                          unsupported: false,
                          valueFontSize: AppType.titleSmallSize,
                          onChanged: (next) =>
                              editor.setTarget(stageId, key, next),
                        ),
                      );
                    }

                    final rows = (fields.length + 1) ~/ 2;
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (var row = 0; row < rows; row++)
                          Positioned(
                            key: ValueKey(
                              '${editor.keyPrefix}-$stageId-more-row-$row',
                            ),
                            left: -diagonalCutDepth(row * cellHeight),
                            top: row * cellHeight,
                            width: grid.maxWidth,
                            height: cellHeight,
                            child: Row(
                              children: [
                                Expanded(child: cell(fields[row * 2])),
                                Expanded(
                                  child: cell(
                                    fields.elementAtOrNull(row * 2 + 1),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 성급 9칸(학생 5 + 전용무기 4, 시안 칸 h22 · 간격 2.5). 누르면 그 칸까지(이미 그 칸이면 한 칸 아래까지).
class _StarStrip extends StatelessWidget {
  const _StarStrip({
    required this.keyPrefix,
    required this.stageId,
    required this.studentStar,
    required this.weaponStar,
    required this.onChanged,
  });

  final String keyPrefix;
  final String? stageId;
  final int studentStar;
  final int weaponStar;
  final void Function(String key, int value)? onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 2.5;
      final width = (constraints.maxWidth - gap * 8) / 9;
      return Row(
        children: [
          for (var index = 0; index < 9; index++) ...[
            if (index > 0) const SizedBox(width: gap),
            SizedBox(width: width, child: _segment(index)),
          ],
        ],
      );
    },
  );

  Widget _segment(int index) {
    final studentSegment = index < 5;
    final value = studentSegment ? index + 1 : index - 4;
    final selectedValue = studentSegment ? studentStar : weaponStar;
    final on = value <= selectedValue;
    final color = on
        ? studentSegment
              ? _starOn
              : _weaponStarOn
        : _starOff;
    final bar = CustomPaint(
      painter: _SkewFillPainter(color),
      child: const SizedBox.expand(),
    );
    final onChanged = this.onChanged;
    if (onChanged == null || stageId == null) return bar;
    final key = studentSegment ? 'student_star' : 'weapon_star';
    final requested = value <= selectedValue ? value - 1 : value;
    return Semantics(
      button: true,
      selected: value == selectedValue,
      label: '${studentSegment ? '학생' : '전용무기'} 성급 $value',
      child: GestureDetector(
        key: ValueKey(
          '$keyPrefix-$stageId-${studentSegment ? 'student' : 'weapon'}-star-$value',
        ),
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(key, requested),
        child: bar,
      ),
    );
  }
}

class _SkewFillPainter extends CustomPainter {
  const _SkewFillPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    planFlowGoalSkewPath(size, radius: 3),
    Paint()..color = color,
  );

  @override
  bool shouldRepaint(_SkewFillPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 카드 머리 단계 이름(인라인 편집, FD-073). 바깥에서 이름이 바뀌면(번호 다시 매기기) 따라간다.
class PlanGoalStageNameField extends StatefulWidget {
  const PlanGoalStageNameField({
    super.key,
    required this.name,
    required this.onSubmitted,
  });

  final String name;
  final ValueChanged<String> onSubmitted;

  @override
  State<PlanGoalStageNameField> createState() => _PlanGoalStageNameFieldState();
}

class _PlanGoalStageNameFieldState extends State<PlanGoalStageNameField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.name,
  );
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(PlanGoalStageNameField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.name != _controller.text && !_focus.hasFocus) {
      _controller.text = widget.name;
    }
  }

  void _focusChanged() {
    if (!_focus.hasFocus && _controller.text != widget.name) {
      widget.onSubmitted(_controller.text);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ImeCaretGuard(
    controller: _controller,
    builder: (_, _, showCursor) => TextField(
      controller: _controller,
      focusNode: _focus,
      maxLines: 1,
      textInputAction: TextInputAction.done,
      onSubmitted: widget.onSubmitted,
      style: _bodyStyle.copyWith(
        fontSize: AppType.bodyLargeSize,
        fontWeight: AppType.bold,
      ),
      decoration: const InputDecoration.collapsed(
        hintText: '단계 이름',
        hintStyle: _mutedStyle,
      ),
      showCursor: showCursor,
    ),
  );
}
