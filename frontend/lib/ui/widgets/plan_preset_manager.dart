// 프리셋 관리 창(FE5-c2, FU1 ㉒). K2(알파-1.1 사진 피드백 2026-10-31 #16, 사용자 확정): 다른 섹션 스타일로 다시 디자인 —
// - 왼쪽 '돌아가기 · 생성 · 수정 · 삭제'는 계획 탭 레일 버튼(키트 [RailButton] 기본 rail = 좌측 트림) 모양이다.
// - 편집 칸의 단계 카드는 계획 만들기 2단계 목표 정하기 단계 카드 구조(LEVEL · STAR · WEAPON + 인연, 성급 9칸, SKILL
//   SUMMARY, EQUIPMENT, ABILITY + 더 보기)를 그대로 쓴다([planGoalCardBlocks], `plan_goal_stage_card.dart`). COST 자리는
//   심상개화 칸이고 학생 탭과 같은 준비 중 표시([StudentPotentialStatus])다.
// - 아래 글자 버튼 '단계 추가 · 단계 삭제 · 되돌리기 · 저장'(키트 [TonalButton], 저장만 분홍 주 버튼).
// 저장 · 삭제의 데이터 동작(프리셋 저장 형식 · 저장소 호출)은 그대로다.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../services/repository_presets_service.dart'
    show RepositoryPresetStage, RepositoryStagePreset;
import '../geometry/diagonal_geometry.dart';
import '../kit/ba_chip.dart';
import '../kit/buttons.dart';
import '../models/plan_flow_order_editor.dart' show planFlowGoalChanges;
import '../models/planning_growth_rules.dart';
import '../models/planning_models.dart';
import '../models/repository_presets_controller.dart';
import '../studio/preset_management_studio_layout.dart';
import '../studio/section_template.dart';
import 'animated_section_stack.dart';
import 'ba_triangle_background.dart';
import 'lifted_path_shadow.dart';
import 'plan_element_builder.dart';
import 'plan_flow_order_step.dart' show planFlowOrderGoalSummary;
import 'plan_goal_stage_card.dart';
import 'section_template_surface.dart';
import 'student_section_layout.dart' show StudentPotentialStatus;
import '../kit/ime_caret.dart';

const planPresetManagerMotionDuration = AppMotion.section;
const planPresetManagerListMotion = SectionMotionSpec(intro: 0, outro: 180);
const planPresetManagerEditorMotion = SectionMotionSpec(intro: 80, outro: 260);
const planPresetManagerConfirmMotion = SectionMotionSpec(intro: 80, outro: 260);
const planPresetManagerPanelGap = 24.0;

SectionCanvasElement _presetManagerElement(String id) =>
    presetManagementStudioDocument.elements.firstWhere(
      (element) => element.id == id,
    );

Path _presetManagerBaseSectionPath(Size size, String id) =>
    buildSectionCanvasElementPath(size, _presetManagerElement(id));

double _presetManagerEditorShift(Size size) {
  final listRect = sectionCanvasElementRect(
    size,
    _presetManagerElement('element-1'),
  );
  final editorRect = sectionCanvasElementRect(
    size,
    _presetManagerElement('element-2'),
  );
  final diagonalDepth =
      diagonalCutDepth(editorRect.bottom - listRect.top);
  final currentHorizontalGap = editorRect.left - listRect.right + diagonalDepth;
  final targetHorizontalGap =
      diagonalNormalInset(planPresetManagerPanelGap);
  return targetHorizontalGap - currentHorizontalGap;
}

Path planPresetManagerSectionPath(Size size, String id) {
  final path = _presetManagerBaseSectionPath(size, id);
  return id == 'element-2'
      ? path.shift(Offset(_presetManagerEditorShift(size), 0))
      : path;
}

Rect planPresetManagerSectionRect(Size size, String id) {
  final rect = sectionCanvasElementRect(size, _presetManagerElement(id));
  return id == 'element-2'
      ? rect.shift(Offset(_presetManagerEditorShift(size), 0))
      : rect;
}

double planPresetManagerFacingSeamDistance(Size size) {
  final listRect = planPresetManagerSectionRect(size, 'element-1');
  final editorRect = planPresetManagerSectionRect(size, 'element-2');
  final diagonalDepth =
      diagonalCutDepth(editorRect.bottom - listRect.top);
  final horizontalGap = editorRect.left - listRect.right + diagonalDepth;
  return horizontalGap * diagonalSin80;
}

class PlanPresetManager extends StatefulWidget {
  const PlanPresetManager({
    super.key,
    required this.presets,
    required this.onPresetsChanged,
    required this.onExit,
    this.active = true,
    this.store,
  });

  /// 메모리 프리셋(계정 저장소가 없을 때 · 시험 주입). 저장소가 있으면 저장된 프리셋 뒤에 보인다.
  final List<PlanElementPreset> presets;
  final ValueChanged<List<PlanElementPreset>> onPresetsChanged;
  final VoidCallback onExit;
  final bool active;

  /// 선택 계정의 단계 프리셋 저장소(FB-14, FU1 ㉒). 목표 정하기의 "지금 구성을 프리셋으로"와 같은 목록이다. 있으면
  /// 저장된 프리셋을 먼저 보이고, 새로 만들기 · 고친 저장 · 지우기를 저장소에 한다.
  final RepositoryPresetsController? store;

  @override
  State<PlanPresetManager> createState() => _PlanPresetManagerState();
}

class _PlanPresetManagerState extends State<PlanPresetManager>
    with TickerProviderStateMixin {
  late final AnimationController _listController = AnimationController(
    vsync: this,
    duration: planPresetManagerMotionDuration,
    reverseDuration: planPresetManagerMotionDuration,
  );
  late final AnimationController _editorController = AnimationController(
    vsync: this,
    duration: planPresetManagerMotionDuration,
    reverseDuration: planPresetManagerMotionDuration,
  );
  late final AnimationController _confirmController = AnimationController(
    vsync: this,
    duration: planPresetManagerMotionDuration,
    reverseDuration: planPresetManagerMotionDuration,
  );
  final TextEditingController _nameController = TextEditingController();

  late List<PlanElementStageDraft> _stages;
  String? _selectedPresetId;
  String? _editingPresetId;
  String? _selectedStageId;

  /// "더 보기"를 연 단계(K2 #16, 목표 정하기 카드와 같은 동작).
  String? _expandedStageId;
  bool _dirty = false;
  bool _leaving = false;
  int _nextStageId = 1;

  @override
  void initState() {
    super.initState();
    widget.store?.addListener(_storeChanged);
    _startNewDraft(markDirty: false);
    if (widget.active) _setActive(true);
  }

  @override
  void didUpdateWidget(PlanPresetManager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.store, widget.store)) {
      oldWidget.store?.removeListener(_storeChanged);
      widget.store?.addListener(_storeChanged);
    }
    if (oldWidget.active != widget.active && !_leaving) {
      _setActive(widget.active);
    }
  }

  @override
  void dispose() {
    widget.store?.removeListener(_storeChanged);
    _nameController
      ..removeListener(_handleNameChanged)
      ..dispose();
    _listController.dispose();
    _editorController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  void _setActive(bool active) {
    if (active) {
      _listController.forward(from: 0);
      _editorController.forward(from: 0);
    } else {
      _listController.reverse(from: 1);
      _editorController.reverse(from: 1);
      _confirmController.reverse(from: _confirmController.value);
    }
  }

  Map<String, int> get _baseline =>
      Map<String, int>.from(planElementTargetMinimums);

  /// 목록: 계정에 저장된 프리셋(저장소를 읽은 뒤) → 메모리 프리셋(FU1 ㉒).
  List<PlanElementPreset> get _presets => [
    for (final preset
        in widget.store?.stagePresets ?? const <RepositoryStagePreset>[])
      planElementPresetFromRepository(preset),
    ...widget.presets,
  ];

  /// 저장소가 다시 읽혔다(저장 · 지우기 뒤 포함). 고른 프리셋이 목록에서 사라졌으면 고름을 푼다.
  void _storeChanged() {
    if (!mounted) return;
    setState(() {
      final selected = _selectedPresetId;
      if (selected != null && !_presets.any((item) => item.id == selected)) {
        _selectedPresetId = null;
      }
    });
  }

  /// 저장소 편집이 실패하면 저장소 안내를 알린다.
  void _afterStore(Future<bool> result, {VoidCallback? onFailed}) {
    result.then((ok) {
      if (ok || !mounted) return;
      onFailed?.call();
      final text = widget.store?.message?.text ?? '프리셋을 저장하지 못했습니다.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    });
  }

  /// 저장소 단계 목표: 계약 최솟값과 같은 칸은 목표 없음(null). 단계는 앞 단계 이상으로 맞춰져 있어 뒤 단계가 null로
  /// 돌아가지 않는다.
  static Map<String, int?> _repositoryTargets(Map<String, int> targets) => {
    for (final key in planningDocumentTargetKeys)
      key: switch (targets[key]) {
        final value? when value > (planElementTargetMinimums[key] ?? 0) =>
          value,
        _ => null,
      },
  };

  int get _selectedStageIndex =>
      _stages.indexWhere((stage) => stage.id == _selectedStageId);

  String _newStageId() => 'preset-stage-${_nextStageId++}';

  void _handleNameChanged() {
    if (!mounted || _leaving) return;
    _markDirty();
  }

  void _markDirty() {
    if (_confirmController.value > 0) {
      _confirmController.reverse();
    }
    if (!_dirty) setState(() => _dirty = true);
  }

  void _setNameWithoutDirty(String value) {
    _nameController.removeListener(_handleNameChanged);
    _nameController.text = value;
    _nameController.selection = TextSelection.collapsed(offset: value.length);
    _nameController.addListener(_handleNameChanged);
  }

  void _startNewDraft({bool markDirty = true}) {
    _nextStageId = 1;
    final first = PlanElementStageDraft(
      id: _newStageId(),
      name: '1단계',
      targets: _baseline,
    );
    _setNameWithoutDirty('새 프리셋');
    setState(() {
      _editingPresetId = null;
      _selectedPresetId = null;
      _stages = [first];
      _selectedStageId = first.id;
      _dirty = markDirty;
    });
  }

  void _loadSelectedPreset() {
    final id = _selectedPresetId;
    if (id == null) return;
    final preset = _presets.where((item) => item.id == id).firstOrNull;
    if (preset == null) return;
    var previous = _baseline;
    final stages = <PlanElementStageDraft>[];
    for (var index = 0; index < preset.stages.length; index++) {
      final targets = normalizePlanningGrowthTargets(
        {...previous, ...preset.stages[index]},
        changedKeys: preset.stages[index].keys.toSet(),
        hasFavoriteItem: false,
      );
      stages.add(
        PlanElementStageDraft(
          id: _newStageId(),
          name: preset.stageNameAt(index) ?? '${index + 1}단계',
          targets: targets,
        ),
      );
      previous = targets;
    }
    if (stages.isEmpty) {
      stages.add(
        PlanElementStageDraft(
          id: _newStageId(),
          name: '1단계',
          targets: _baseline,
        ),
      );
    }
    _setNameWithoutDirty(preset.name);
    setState(() {
      _editingPresetId = preset.id;
      _stages = stages;
      _selectedStageId = stages.first.id;
      _dirty = false;
    });
  }

  void _deleteSelectedPreset() {
    final id = _selectedPresetId;
    if (id == null) return;
    final storedId = _presets
        .where((item) => item.id == id)
        .firstOrNull
        ?.repositoryPresetId;
    final store = widget.store;
    if (storedId != null && store != null) {
      _afterStore(store.deleteStagePreset(storedId));
    } else {
      final next = [
        for (final item in widget.presets)
          if (item.id != id) item,
      ];
      widget.onPresetsChanged(List.unmodifiable(next));
    }
    if (_editingPresetId == id) {
      _startNewDraft(markDirty: false);
    } else {
      setState(() => _selectedPresetId = null);
    }
  }

  void _addStage() {
    final index = _selectedStageIndex;
    final insertIndex = index < 0 ? _stages.length : index + 1;
    final source = index < 0 ? _stages.last : _stages[index];
    final stage = PlanElementStageDraft(
      id: _newStageId(),
      name: '${insertIndex + 1}단계',
      targets: source.targets,
    );
    setState(() {
      _stages.insert(insertIndex, stage);
      _selectedStageId = stage.id;
      _dirty = true;
    });
    _confirmController.reverse();
  }

  void _removeStage() {
    final index = _selectedStageIndex;
    if (index < 0 || _stages.length <= 1) return;
    setState(() {
      _stages.removeAt(index);
      _selectedStageId = _stages[math.max(0, index - 1)].id;
      _dirty = true;
    });
    _confirmController.reverse();
  }

  /// 단계 이름(카드 머리 칸, K2 #16). 빈 이름은 그 자리 번호 이름으로 둔다.
  void _renameStage(String stageId, String name) {
    final index = _stages.indexWhere((stage) => stage.id == stageId);
    if (index < 0) return;
    final trimmed = name.trim();
    final next = trimmed.isEmpty ? '${index + 1}단계' : trimmed;
    if (next == _stages[index].name) return;
    setState(() {
      _stages[index] = _stages[index].copyWith(name: next);
      _dirty = true;
    });
    _confirmController.reverse();
  }

  /// 단계 [stageIndex]에서 [key]가 내려갈 수 있는 가장 낮은 값([_setTarget]의 아래 한계와 같다).
  int _minimumOf(int stageIndex, String key) {
    final contractMinimum = planElementTargetMinimums[key] ?? 0;
    final previous = stageIndex <= 0
        ? _baseline[key] ?? contractMinimum
        : _stages[stageIndex - 1].targets[key] ?? contractMinimum;
    return math.max(contractMinimum, previous);
  }

  void _toggleExpanded(String stageId) => setState(
    () => _expandedStageId = _expandedStageId == stageId ? null : stageId,
  );

  void _setTarget(int stageIndex, String key, int requested) {
    final contractMinimum = planElementTargetMinimums[key] ?? 0;
    final previous = stageIndex == 0
        ? _baseline[key] ?? contractMinimum
        : _stages[stageIndex - 1].targets[key] ?? contractMinimum;
    final maximum = planElementTargetMaximums[key] ?? requested;
    final value = requested
        .clamp(math.max(contractMinimum, previous), maximum)
        .toInt();
    setState(() {
      final before = _stages[stageIndex].targets;
      final selected = normalizePlanningGrowthTargets(
        Map<String, int>.from(before)..[key] = value,
        changedKeys: {key},
        hasFavoriteItem: false,
      );
      final affectedKeys = {
        for (final entry in selected.entries)
          if (entry.value != before[entry.key]) entry.key,
      };
      _stages[stageIndex] = _stages[stageIndex].copyWith(targets: selected);
      for (var index = stageIndex + 1; index < _stages.length; index++) {
        final targets = Map<String, int>.from(_stages[index].targets);
        var changed = false;
        for (final affectedKey in affectedKeys) {
          final required = selected[affectedKey]!;
          if ((targets[affectedKey] ?? required) >= required) continue;
          targets[affectedKey] = required;
          changed = true;
        }
        if (!changed) continue;
        _stages[index] = _stages[index].copyWith(
          targets: normalizePlanningGrowthTargets(
            targets,
            changedKeys: affectedKeys,
            hasFavoriteItem: false,
          ),
        );
      }
      _dirty = true;
    });
    _confirmController.reverse();
  }

  void _resetDraft() {
    final editingId = _editingPresetId;
    if (editingId != null) {
      _selectedPresetId = editingId;
      _loadSelectedPreset();
    } else {
      _startNewDraft(markDirty: false);
    }
  }

  void _save() {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('프리셋 이름을 입력하세요.')));
      return;
    }
    if (_saveToStore(name)) return;
    final id =
        _editingPresetId ?? 'preset-${DateTime.now().microsecondsSinceEpoch}';
    final saved = PlanElementPreset(
      id: id,
      name: name,
      isDefault: false,
      stages: [
        for (final stage in _stages)
          normalizePlanningGrowthTargets(stage.targets, hasFavoriteItem: false),
      ],
    );
    final next = <PlanElementPreset>[];
    var replaced = false;
    for (final item in widget.presets) {
      if (item.id == id) {
        next.add(saved);
        replaced = true;
      } else {
        next.add(item);
      }
    }
    if (!replaced) next.add(saved);
    widget.onPresetsChanged(List.unmodifiable(next));
    setState(() {
      _editingPresetId = id;
      _selectedPresetId = id;
      _dirty = false;
    });
    _confirmController.reverse();
  }

  /// 계정 저장소에 저장한다(새 프리셋, 또는 저장된 프리셋을 고친 것). 메모리 프리셋을 고친 것이거나 저장소가 없으면
  /// false(메모리에 저장한다).
  bool _saveToStore(String name) {
    final store = widget.store;
    if (store == null || !store.available) return false;
    final editingId = _editingPresetId;
    final editing = editingId == null
        ? null
        : _presets.where((item) => item.id == editingId).firstOrNull;
    final storedId = editing?.repositoryPresetId;
    if (editing != null && storedId == null) return false;
    if (!store.canEdit) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('프리셋 목록을 읽는 중입니다. 잠시 뒤 다시 저장하세요.')),
      );
      return true;
    }
    final List<RepositoryPresetStage> stages;
    try {
      stages = [
        for (final (index, stage) in _stages.indexed)
          RepositoryPresetStage(
            name: stage.name.trim().isEmpty ? '${index + 1}단계' : stage.name,
            targets: _repositoryTargets(
              normalizePlanningGrowthTargets(
                stage.targets,
                hasFavoriteItem: false,
              ),
            ),
          ),
      ];
    } on FormatException catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('저장할 수 없는 내용입니다(${error.message}).')),
      );
      return true;
    }
    final presetId = storedId ?? store.newStagePresetId();
    final result = storedId == null
        ? store.addStagePreset(name: name, stages: stages, presetId: presetId)
        : store.replaceStagePreset(presetId, name: name, stages: stages);
    final id = planElementRepositoryPresetId(presetId);
    setState(() {
      _editingPresetId = id;
      _selectedPresetId = id;
      _dirty = false;
    });
    _confirmController.reverse();
    _afterStore(
      result,
      onFailed: () {
        if (mounted) setState(() => _dirty = true);
      },
    );
    return true;
  }

  Future<void> _requestExit() async {
    if (_leaving) return;
    if (_dirty) {
      await _confirmController.forward(from: 0);
      return;
    }
    await _exit();
  }

  Future<void> _exit() async {
    if (_leaving) return;
    _leaving = true;
    await Future.wait([
      _listController.reverse(from: _listController.value),
      _editorController.reverse(from: _editorController.value),
      _confirmController.reverse(from: _confirmController.value),
    ]);
    if (mounted) widget.onExit();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      final listPath = planPresetManagerSectionPath(size, 'element-1');
      final editorPath = planPresetManagerSectionPath(size, 'element-2');
      final editorBounds = editorPath.getBounds();
      final confirmPath = planPresetManagerSectionPath(size, 'element-3');
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: _PresetManagerMotion(
              key: const ValueKey('plan-preset-manager-list-motion'),
              animation: _listController,
              motion: planPresetManagerListMotion,
              child: _sectionSurface(
                key: const ValueKey('plan-preset-manager-list-section'),
                path: listPath,
                child: _buildListSection(size, listPath),
              ),
            ),
          ),
          Positioned.fill(
            child: _PresetManagerMotion(
              key: const ValueKey('plan-preset-manager-editor-motion'),
              animation: _editorController,
              motion: planPresetManagerEditorMotion,
              child: _sectionSurface(
                key: const ValueKey('plan-preset-manager-editor-section'),
                path: editorPath,
                child: _buildEditorSection(
                  size,
                  editorBounds,
                  editorPath.shift(-editorBounds.topLeft),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _confirmController,
              builder: (context, _) => IgnorePointer(
                ignoring: _confirmController.value == 0,
                child: _PresetManagerMotion(
                  key: const ValueKey('plan-preset-manager-confirm-motion'),
                  animation: _confirmController,
                  motion: planPresetManagerConfirmMotion,
                  child: _sectionSurface(
                    key: const ValueKey('plan-preset-manager-confirm-section'),
                    path: confirmPath,
                    child: _buildConfirmSection(),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _sectionSurface({
    required Key key,
    required Path path,
    required Widget child,
  }) {
    final bounds = path.getBounds();
    final local = path.shift(-bounds.topLeft);
    return Stack(
      children: [
        Positioned.fromRect(
          rect: bounds,
          child: CustomPaint(
            key: key,
            painter: _PresetManagerSurfacePainter(local),
            child: ClipPath(
              clipper: _PresetManagerPathClipper(local),
              child: child,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildListSection(Size canvasSize, Path sectionPath) {
    final sectionBounds = sectionPath.getBounds();
    final sectionRect = planPresetManagerSectionRect(canvasSize, 'element-1');
    final listRect = _planPresetCenteredTrapezoidListRect(
      canvasSize,
      _presetManagerElement('element-1'),
    );
    final listPath = Path.combine(
      PathOperation.intersect,
      _planPresetParallelogramPath(listRect),
      sectionPath,
    );
    final localListPath = listPath.shift(-sectionBounds.topLeft);
    final buttonHeight = _planPresetControlHeight(sectionRect);
    final horizontalGap = diagonalNormalInset(_planPresetControlGap);
    // K2 #16: 버튼 자리 = 왼쪽 섹션 세로 변에서 목록 왼쪽 사선까지. 오른쪽 사선 깊이가 버튼 높이의 80° 깊이와 같아 키트
    // 레일 버튼(왼쪽 수직 · 오른쪽 `/`)이 옛 path 버튼 자리에 그대로 들어간다.
    final buttons = <String, Rect>{};
    for (var index = 0; index < 4; index++) {
      final top =
          sectionRect.top +
          _planPresetControlGap +
          index * (buttonHeight + _planPresetControlGap);
      final rightTop = _presetListLeftBoundary(listRect, top) - horizontalGap;
      final id = const ['back', 'create', 'edit', 'delete'][index];
      buttons[id] = Rect.fromLTRB(
        sectionRect.left + _planPresetControlGap,
        top,
        math.max(sectionRect.left + _planPresetControlGap, rightTop),
        top + buttonHeight,
      ).shift(-sectionBounds.topLeft);
    }
    return Stack(
      children: [
        _positionedListSurface(
          key: const ValueKey('plan-preset-manager-list-container'),
          path: localListPath,
          child: _presets.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '생성된 프리셋이 없습니다.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textMuted),
                    ),
                  ),
                )
              : _PresetManagerDiagonalList(
                  presets: _presets,
                  selectedPresetId: _selectedPresetId,
                  onSelected: (id) => setState(() => _selectedPresetId = id),
                ),
        ),
        _positionedListButton(
          key: const ValueKey('plan-preset-manager-back'),
          rect: buttons['back']!,
          onPressed: _requestExit,
          icon: Icons.arrow_back_rounded,
          label: '돌아가기',
          variant: RailButtonVariant.ghost,
        ),
        _positionedListButton(
          key: const ValueKey('plan-preset-manager-create'),
          rect: buttons['create']!,
          onPressed: _startNewDraft,
          icon: Icons.add_rounded,
          label: '생성',
        ),
        _positionedListButton(
          key: const ValueKey('plan-preset-manager-edit'),
          rect: buttons['edit']!,
          onPressed: _selectedPresetId == null ? null : _loadSelectedPreset,
          icon: Icons.edit_rounded,
          label: '수정',
          disabledMessage: '수정할 프리셋을 선택하세요.',
        ),
        _positionedListButton(
          key: const ValueKey('plan-preset-manager-delete'),
          rect: buttons['delete']!,
          onPressed: _selectedPresetId == null ? null : _deleteSelectedPreset,
          icon: Icons.delete_outline_rounded,
          label: '삭제',
          disabledMessage: '삭제할 프리셋을 선택하세요.',
        ),
      ],
    );
  }

  double _presetListLeftBoundary(Rect rect, double y) =>
      rect.left +
      diagonalCutDepth((rect.bottom - y).clamp(0.0, rect.height));

  Widget _positionedListSurface({
    required Key key,
    required Path path,
    required Widget child,
  }) {
    final bounds = path.getBounds();
    return Positioned.fromRect(
      rect: bounds,
      child: CustomPaint(
        key: key,
        painter: _PresetManagerSurfacePainter(path.shift(-bounds.topLeft)),
        child: ClipPath(
          clipper: _PresetManagerPathClipper(path.shift(-bounds.topLeft)),
          child: child,
        ),
      ),
    );
  }

  /// 왼쪽 레일 버튼(K2 #16: 키트 [RailButton] 기본 rail 모양 — 계획 탭 레일 버튼과 같다). 누를 수 없으면 키트 비활성
  /// 표시(불투명도 .45)이고 [disabledMessage]를 풍선 도움말로 보인다.
  Widget _positionedListButton({
    required Key key,
    required Rect rect,
    required VoidCallback? onPressed,
    required IconData icon,
    required String label,
    String? disabledMessage,
    RailButtonVariant variant = RailButtonVariant.base,
  }) {
    final button = RailButton(
      key: key,
      variant: variant,
      height: rect.height,
      semanticLabel: label,
      onPressed: onPressed,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon),
            const SizedBox(width: 8),
            Text(label, maxLines: 1),
          ],
        ),
      ),
    );
    return Positioned.fromRect(
      rect: rect,
      child: onPressed == null && disabledMessage != null
          ? Tooltip(message: disabledMessage, child: button)
          : button,
    );
  }

  Widget _buildEditorSection(
    Size canvasSize,
    Rect pathBounds,
    Path sectionPath,
  ) {
    final size = pathBounds.size;
    final element = presetManagementStudioDocument.elements.firstWhere(
      (item) => item.id == 'element-2',
    );
    final sectionRect = planPresetManagerSectionRect(
      canvasSize,
      element.id,
    ).shift(-pathBounds.topLeft);
    final sectionBounds = sectionPath.getBounds();
    const searchTop = 10.0;
    const searchBottom = 50.0;
    final searchInterval = _pathHorizontalInterval(
      sectionPath,
      size.width,
      (searchTop + searchBottom) / 2,
    );
    final searchRect = Rect.fromLTRB(
      searchInterval.$1 + 12,
      searchTop,
      searchInterval.$2 - 12,
      searchBottom,
    );
    final tangent = diagonalTan80;
    final railInset = diagonalNormalInset(planElementBuilderGap);
    final containerTop =
        searchRect.bottom + _planPresetFilterControlGap;
    final containerBottom =
        sectionBounds.bottom -
        planStarterStageControlHeight -
        planStarterStageControlBottomInset -
        planElementBuilderGap;
    final leftRail = sectionBounds.left + sectionBounds.bottom / tangent;
    final rightRail = sectionBounds.right + sectionBounds.top / tangent;
    final innerPath = Path.combine(
      PathOperation.intersect,
      buildRoundedSectionPolygon([
        Offset(leftRail + railInset - containerTop / tangent, containerTop),
        Offset(rightRail - railInset - containerTop / tangent, containerTop),
        Offset(
          rightRail - railInset - containerBottom / tangent,
          containerBottom,
        ),
        Offset(
          leftRail + railInset - containerBottom / tangent,
          containerBottom,
        ),
      ], radius: 10),
      sectionPath,
    );
    final innerBounds = innerPath.getBounds();
    final localInnerPath = innerPath.shift(-innerBounds.topLeft);
    final cardWidth = planPresetManagerStageCardWidth(innerBounds.size);
    final cardHeight = cardWidth * planPresetManagerStageCardAspect;
    return Stack(
      children: [
        Positioned.fromRect(
          rect: searchRect,
          child: ImeCaretGuard(
            controller: _nameController,
            builder: (_, _, showCursor) => TextField(
              key: const ValueKey('plan-preset-manager-name'),
              controller: _nameController,
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.edit_outlined, size: 19),
                hintText: '프리셋 이름',
              ),
              showCursor: showCursor,
            ),
          ),
        ),
        Positioned.fromRect(
          rect: innerBounds,
          child: CustomPaint(
            key: const ValueKey('plan-preset-manager-stage-container'),
            painter: _PresetManagerSurfacePainter(localInnerPath),
            child: ClipPath(
              clipper: _PresetManagerPathClipper(localInnerPath),
              child: PlanPresetDiagonalList(
                keyPrefix: 'plan-preset-manager-stage',
                itemCount: _stages.length,
                cardWidth: cardWidth,
                itemHeight: cardHeight,
                itemBuilder: (context, index) {
                  final stage = _stages[index];
                  return FittedBox(
                    fit: BoxFit.contain,
                    child: SizedBox.fromSize(
                      size: planPresetManagerStageCardSize,
                      child: PlanPresetManagerStageCard(
                        key: ValueKey('plan-preset-manager-stage-${stage.id}'),
                        stage: stage,
                        index: index,
                        startTargets: index == 0
                            ? _baseline
                            : _stages[index - 1].targets,
                        selected: stage.id == _selectedStageId,
                        expanded: stage.id == _expandedStageId,
                        editing: _PresetCardEditing(this),
                        onSelected: () =>
                            setState(() => _selectedStageId = stage.id),
                        onRenamed: (name) => _renameStage(stage.id, name),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        // K2 #16: 아래 글자 버튼 '단계 추가 · 단계 삭제 · 되돌리기 · 저장'(저장만 분홍 주 버튼). 키는 옛 아이콘 버튼 그대로다.
        Positioned(
          key: const ValueKey<String>('plan-preset-manager-controls'),
          left: sectionRect.left + 14,
          right: size.width - sectionRect.right + 14,
          bottom: planStarterStageControlBottomInset,
          height: planStarterStageControlHeight,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TonalButton(
                    key: const ValueKey('plan-preset-manager-add-stage'),
                    label: '단계 추가',
                    icon: Icons.add_rounded,
                    onPressed: _addStage,
                  ),
                  const SizedBox(width: 8),
                  TonalButton(
                    key: const ValueKey('plan-preset-manager-remove-stage'),
                    label: '단계 삭제',
                    icon: Icons.remove_rounded,
                    onPressed: _stages.length > 1 ? _removeStage : null,
                  ),
                  const SizedBox(width: 8),
                  TonalButton(
                    key: const ValueKey('plan-preset-manager-reset'),
                    label: '되돌리기',
                    icon: Icons.restart_alt_rounded,
                    onPressed: _resetDraft,
                  ),
                  const SizedBox(width: 8),
                  TonalButton(
                    key: const ValueKey('plan-preset-manager-save'),
                    label: '저장',
                    icon: Icons.check_rounded,
                    variant: TonalButtonVariant.primary,
                    onPressed: _save,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  (double, double) _pathHorizontalInterval(Path path, double width, double y) {
    var left = 0.0;
    while (left < width && !path.contains(Offset(left, y))) {
      left += 1;
    }
    var right = width;
    while (right > left && !path.contains(Offset(right, y))) {
      right -= 1;
    }
    return (left, right);
  }

  Widget _buildConfirmSection() => Padding(
    padding: const EdgeInsets.fromLTRB(28, 14, 24, 14),
    child: Row(
      children: [
        const Expanded(
          child: Text(
            '저장하지 않은 변경사항을 버리고\n돌아갈까요?',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(width: 10),
        FilledButton.icon(
          key: const ValueKey('plan-preset-manager-confirm-exit'),
          onPressed: _exit,
          icon: const Icon(Icons.check_rounded),
          label: const Text('확인'),
        ),
      ],
    ),
  );
}

class _PresetManagerDiagonalList extends StatefulWidget {
  const _PresetManagerDiagonalList({
    required this.presets,
    required this.selectedPresetId,
    required this.onSelected,
  });

  final List<PlanElementPreset> presets;
  final String? selectedPresetId;
  final ValueChanged<String> onSelected;

  @override
  State<_PresetManagerDiagonalList> createState() =>
      _PresetManagerDiagonalListState();
}

class _PresetManagerDiagonalListState
    extends State<_PresetManagerDiagonalList> {
  static const _inset = 10.0;
  static const _rowHeight = 52.0;
  static const _rowGap = 8.0;
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final contentHeight =
          _inset * 2 +
          widget.presets.length * _rowHeight +
          math.max(0, widget.presets.length - 1) * _rowGap;
      return AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final scroll = _controller.hasClients ? _controller.offset : 0.0;
          final tangent = diagonalTan80;
          final cards = <Widget>[];
          var top = _inset;
          for (final preset in widget.presets) {
            final viewportTop = top - scroll;
            final left =
                (constraints.maxHeight - viewportTop) / tangent + _inset;
            final right =
                constraints.maxWidth -
                (viewportTop + _rowHeight) / tangent -
                _inset;
            cards.add(
              Positioned(
                left: left,
                top: top,
                width: math.max(1, right - left),
                height: _rowHeight,
                child: _PresetManagerPresetRow(
                  key: ValueKey('plan-preset-manager-item-${preset.id}'),
                  label: '${preset.name} · ${preset.stages.length}단계',
                  selected: widget.selectedPresetId == preset.id,
                  onPressed: () => widget.onSelected(preset.id),
                ),
              ),
            );
            top += _rowHeight + _rowGap;
          }
          return ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: SingleChildScrollView(
              key: const ValueKey('plan-preset-manager-list'),
              controller: _controller,
              child: SizedBox(
                width: constraints.maxWidth,
                height: contentHeight,
                child: Stack(clipBehavior: Clip.none, children: cards),
              ),
            ),
          );
        },
      );
    },
  );
}

class _PresetManagerPresetRow extends StatelessWidget {
  const _PresetManagerPresetRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final path = _planPresetParallelogramPath(
        Offset.zero & constraints.biggest,
        radius: 8,
      );
      return Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            painter: _PresetManagerRowPainter(path, selected: selected),
          ),
          ClipPath(
            clipper: _PresetManagerPathClipper(path),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onPressed,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected ? AppColors.primary : AppColors.text,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _PresetManagerRowPainter extends CustomPainter {
  const _PresetManagerRowPainter(this.path, {required this.selected});

  final Path path;
  final bool selected;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      path,
      Paint()
        ..color = selected
            ? AppColors.primaryMuted.withValues(alpha: 0.76)
            : AppColors.surfaceRaised.withValues(alpha: 0.76),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = selected ? AppColors.primary : AppColors.outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected ? 1.5 : 1,
    );
  }

  @override
  bool shouldRepaint(_PresetManagerRowPainter oldDelegate) =>
      oldDelegate.path != path || oldDelegate.selected != selected;
}

class _PresetManagerMotion extends StatelessWidget {
  const _PresetManagerMotion({
    super.key,
    required this.animation,
    required this.motion,
    required this.child,
  });

  final Animation<double> animation;
  final SectionMotionSpec motion;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final progress = AppMotion.sectionCurve.transform(animation.value);
        final exiting = animation.status == AnimationStatus.reverse;
        final full = sectionMotionOffset(
          constraints.biggest,
          exiting ? motion.outro : motion.intro,
        );
        return Transform.translate(
          key: ValueKey('$key-transform'),
          offset: full * (exiting ? 1 - progress : progress - 1),
          child: child,
        );
      },
    ),
  );
}

class _PresetManagerPathClipper extends CustomClipper<Path> {
  const _PresetManagerPathClipper(this.path);

  final Path path;

  @override
  Path getClip(Size size) => path;

  @override
  bool shouldReclip(_PresetManagerPathClipper oldClipper) =>
      oldClipper.path != path;
}

class _PresetManagerSurfacePainter extends CustomPainter {
  const _PresetManagerSurfacePainter(this.path);

  final Path path;

  @override
  void paint(Canvas canvas, Size size) {
    paintLiftedPathShadow(canvas, path, defaultLiftedSectionShadow);
    canvas
      ..save()
      ..clipPath(path);
    BATriangleTexturePainter(planPresetListTexture).paint(canvas, size);
    canvas.restore();
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = AppColors.outline,
    );
  }

  @override
  bool shouldRepaint(_PresetManagerSurfacePainter oldDelegate) =>
      oldDelegate.path != path;

  @override
  bool? hitTest(Offset position) => path.contains(position);
}

// FE5-f2: 옛 페이즈 편집기(`plan_phase_editor.dart`, 삭제)에서 옮긴 프리셋 관리 전용 기하 · 버튼이다. 값 · 그리기는
// 그대로다(이름만 이 파일 private으로 바꿨다).

const _planPresetContainerInset = 10.0;
const _planPresetCompactListNormalGap = 12.0;
const _planPresetFilterControlGap = 8.0;
const _planPresetControlGap = 12.0;
const _planPresetControlMinimumHeight = 44.0;
const _planPresetControlMaximumHeight = 72.0;
const _planPresetControlHeightRatio = 0.065;
final planPresetButtonHoverColor = AppColors.accent.withValues(
  alpha: 0x33 / 255,
);
final planPresetButtonPressedColor = AppColors.accent.withValues(
  alpha: 0x4d / 255,
);

double _planPresetControlHeight(Rect sectionRect) =>
    (sectionRect.height * _planPresetControlHeightRatio)
        .clamp(_planPresetControlMinimumHeight, _planPresetControlMaximumHeight)
        .toDouble();

double _planPresetShortTrapezoidEdgeLength(
  Size size,
  SectionCanvasElement element,
) {
  final rect = sectionCanvasElementRect(size, element);
  final points = buildAttachedSectionPolygon(
    rect.size,
    element.spec,
    gridSize: sectionTemplateDetailGridSize,
  );
  final horizontalEdges = <double>[];
  for (var index = 0; index < points.length; index++) {
    final start = points[index];
    final end = points[(index + 1) % points.length];
    if ((start.dy - end.dy).abs() <= 0.01) {
      horizontalEdges.add((start.dx - end.dx).abs());
    }
  }
  if (horizontalEdges.isEmpty) return rect.width;
  return horizontalEdges.reduce(math.min);
}

Rect _planPresetCenteredTrapezoidListRect(
  Size size,
  SectionCanvasElement element,
) {
  final bounds = buildSectionCanvasElementPath(size, element).getBounds();
  final top = bounds.top + _planPresetContainerInset;
  final bottom = bounds.bottom - _planPresetContainerInset;
  final height = math.max(1.0, bottom - top);
  final horizontalGap = diagonalNormalInset(_planPresetCompactListNormalGap);
  final targetBottomEdge = math.max(
    1.0,
    _planPresetShortTrapezoidEdgeLength(size, element) - horizontalGap * 2,
  );
  final diagonalDepth = diagonalCutDepth(height);
  final width = math.min(bounds.width, targetBottomEdge + diagonalDepth);
  return Rect.fromLTWH(bounds.center.dx - width / 2, top, width, height);
}

Path _planPresetParallelogramPath(Rect rect, {double radius = 9}) {
  final maximumDepth = math.max(0.0, (rect.width - radius * 2) / 2);
  final depth = math.min(diagonalCutDepth(rect.height), maximumDepth);
  return buildRoundedSectionPolygon([
    Offset(rect.left + depth, rect.top),
    rect.topRight,
    Offset(rect.right - depth, rect.bottom),
    rect.bottomLeft,
  ], radius: radius);
}

// ---------------------------------------------------------------------------
// K2 #16: 단계 카드(목표 정하기 단계 카드 구조)

/// 프리셋 관리 단계 카드 시안 크기(목표 정하기 단계 카드와 같은 473.3×716).
const planPresetManagerStageCardSize = Size(473.3, 716);

/// 카드 높이 / 폭.
const planPresetManagerStageCardAspect = 716 / 473.3;

/// 편집 칸 사선 목록([PlanPresetDiagonalList]) 안 카드 폭. 목록 칸은 왼쪽 · 오른쪽 변이 80° 사선이고 카드는 아래 끝을
/// 왼쪽 사선에 맞춰 놓이므로, 카드 오른쪽 위가 오른쪽 사선 안에 들도록 폭을 정한다(아래쪽 여백 · 스크롤바 자리 포함).
/// 목록이 카드 폭의 [planPresetElementWidthScale] 몫을 가운데에 두는 규칙이라 그 비율을 곱한다.
double planPresetManagerStageCardWidth(Size viewport) {
  const scrollbarReserve = 14.0;
  final inset = diagonalNormalInset(planElementBuilderGap);
  final room =
      viewport.width -
      viewport.height / diagonalTan80 -
      inset * 2 -
      scrollbarReserve;
  final fit = room / (1 - planPresetManagerStageCardAspect / diagonalTan80);
  final limit = math.max(1.0, viewport.width - inset * 2);
  return fit.clamp(1.0, limit).toDouble() * planPresetElementWidthScale;
}

const _presetMutedStyle = TextStyle(
  fontFamily: AppFonts.body,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: AppType.bodySmallSize,
  fontWeight: AppType.medium,
  color: AppColors.textMuted,
);

/// 프리셋 단계 카드(K2 #16). 목표 정하기 단계 카드와 같은 바탕 · 머리(단계 태그 · 이름 칸 · 올린 목표 한 줄) · 블록이고,
/// COST 자리에는 심상개화 준비 중 칸([PlanPresetManagerPotentialBlock])을 둔다. 학생이 없어 장비 그림은 비고 상태 칩 ·
/// 비용은 없다. 키: 카드 `plan-preset-manager-stage-<id>`, 칸 `plan-preset-manager-stage-<id>-<key>`(목표 정하기와 같은 꼴).
class PlanPresetManagerStageCard extends StatelessWidget {
  const PlanPresetManagerStageCard({
    super.key,
    required this.stage,
    required this.index,
    required this.startTargets,
    required this.selected,
    required this.expanded,
    required this.editing,
    required this.onSelected,
    required this.onRenamed,
  });

  final PlanElementStageDraft stage;
  final int index;

  /// 앞 단계 목표(첫 단계는 계약 최솟값). 바뀐 칸 표시 · 올린 목표 한 줄의 기준이다.
  final Map<String, int> startTargets;
  final bool selected;
  final bool expanded;
  final PlanGoalCardEditing editing;
  final VoidCallback onSelected;
  final ValueChanged<String> onRenamed;

  @override
  Widget build(BuildContext context) {
    const layout = PlanGoalCardLayout.stage;
    final color = StageTag.colorOf(index + 1);
    final changes = planFlowGoalChanges(startTargets, stage.targets);
    return ClipPath(
      clipper: const PlanGoalCardClipper(),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: onSelected,
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: PlanGoalCardPainter(
                  fill: changes.isEmpty
                      ? planGoalCurrentCardFill
                      : planGoalCardFill,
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
                          key: ValueKey(
                            'plan-preset-manager-stage-${stage.id}-name',
                          ),
                          name: stage.name,
                          onSubmitted: onRenamed,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    planFlowOrderGoalSummary(changes, owned: true),
                    key: ValueKey(
                      'plan-preset-manager-stage-${stage.id}-summary',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _presetMutedStyle,
                  ),
                ],
              ),
            ),
            planGoalCardBlocks(
              layout: layout,
              values: stage.targets,
              previous: startTargets,
              editing: editing,
              stageId: stage.id,
              expanded: expanded,
              equipmentTypes: const [null, null, null],
              moreKeyPrefix: editing.keyPrefix,
            ),
            if (!expanded)
              Positioned.fromRect(
                rect: layout.cost,
                child: PlanPresetManagerPotentialBlock(
                  key: ValueKey(
                    'plan-preset-manager-stage-${stage.id}-potential',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 심상개화 칸(K2 #16): 데이터가 없어 준비 중이다. 학생 탭 심상개화 자리와 같은 표시([StudentPotentialStatus] — 어두운
/// 덮개 + 자물쇠 + '심상개화')를 카드 블록 모양 안에 둔다. 누를 곳이 없다.
class PlanPresetManagerPotentialBlock extends StatelessWidget {
  const PlanPresetManagerPotentialBlock({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: '심상개화',
    value: '준비 중',
    child: ExcludeSemantics(
      child: PlanGoalBlock(
        padding: EdgeInsets.zero,
        child: ClipPath(
          clipper: const _PresetBlockClipper(),
          child: const StudentPotentialStatus(),
        ),
      ),
    ),
  );
}

class _PresetBlockClipper extends CustomClipper<Path> {
  const _PresetBlockClipper();

  @override
  Path getClip(Size size) => planFlowGoalSkewPath(size);

  @override
  bool shouldReclip(_PresetBlockClipper oldClipper) => false;
}

/// 카드 편집(K2 #16): 프리셋 관리 초안([_PlanPresetManagerState])을 카드 인터페이스로 넘긴다. 범위 · 고치기는 옛 카드와
/// 같은 [_PlanPresetManagerState._setTarget] 규칙(앞 단계 이상 · 계약 최댓값 이하)이다.
class _PresetCardEditing implements PlanGoalCardEditing {
  const _PresetCardEditing(this._state);

  final _PlanPresetManagerState _state;

  @override
  String get keyPrefix => 'plan-preset-manager-stage';

  @override
  int stageIndexOf(String stageId) =>
      _state._stages.indexWhere((stage) => stage.id == stageId);

  @override
  int minimumOf(int stageIndex, String key) =>
      _state._minimumOf(stageIndex, key);

  @override
  int maximumOf(String key) => planElementTargetMaximums[key] ?? 0;

  @override
  bool isPropagated(String stageId, String key) => false;

  @override
  void setTarget(String stageId, String key, int value) {
    final index = stageIndexOf(stageId);
    if (index >= 0) _state._setTarget(index, key, value);
  }

  @override
  void toggleExpanded(String stageId) => _state._toggleExpanded(stageId);

  @override
  bool get hasFavoriteItem => false;
}
