// FU4 시험(Lane B, 근거: `frontend-redesign-status-lane-b.md` FU3 종료 기록 발견 1 · 3(CF 결정), 사용자 UI 피드백
// 2026-10-26 ㉕(사용자 결정 2026-10-27: 채움 빼고 테두리만)).
//
// - 줄인 칩 글자: 원래 글자에서 주어만 뗀다('활성 계획과 같음' → '같음', '이 시나리오에만' → '시나리오에만', '목표 다름 n' →
//   '다름 n', '활성보다 낮은 목표' → '낮은 목표', 페이즈 제목 '활성 계획과 다른 단계 n' → '다른 단계 n'). 줄인 칩에는 원래
//   글자 툴팁, 원래 글자 칩에는 툴팁이 없다(1280 · 2560, 기본 Mock · design-review Mock).
// - 1280 시나리오 보기 단계 행 둘째 줄 목표 요약: 말줄임된 요약에만 전체 글자 툴팁.
// - 인벤토리 아이템 타일 선택: 키트 선택 채움 없음(상자 안 픽셀이 고르지 않은 타일과 같다), 바깥 테두리(키트 링 색 · 두께).
// golden 비교는 하지 않는다(CF gate).
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_design_review_scenario.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_view_model.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_workspace.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/kit/item_icon_tile.dart';
import 'package:ba_planner_v7/ui/models/planning_models.dart';
import 'package:ba_planner_v7/ui/widgets/plan_scenario_compare.dart';
import 'package:ba_planner_v7/ui/widgets/plan_scenario_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _defaultProfileId = '000000000000000000000001';

const _small = Size(1280, 720);
const _base = Size(2560, 1392);

/// 두 Mock(기본 · design-review).
const _scenarios = ['default', mockDesignReviewScenarioName];

const _prefix = 'plan-scenario-detail';

/// CF 결정 표: 원래 단계 증감 칩 글자 → 줄인 글자(주어만 뗀다).
String _expectedShort(String full) => switch (full) {
  '활성 계획과 같음' => '같음',
  '이 시나리오에만' => '시나리오에만',
  '활성보다 낮은 목표' => '낮은 목표',
  _ => full.replaceFirst(RegExp(r'^목표 '), ''),
};

MockAppService _service(String scenario) => scenario == 'default'
    ? MockAppService(fullStudentCatalog: true)
    : createMockAppService(scenario: scenario);

String _profileOf(String scenario) =>
    scenario == 'default' ? _defaultProfileId : designReviewProfileId;

/// 넘침 예외를 모은다(다른 오류는 그대로 실패). 시험 끝에 비어 있어야 한다.
List<String> _collectOverflows() {
  final overflows = <String>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.toString().contains('A RenderFlex overflowed')) {
      final where = RegExp(
        r'\w+\.dart:\d+',
      ).allMatches(details.toString()).map((match) => match.group(0)).toSet();
      overflows.add('${details.exceptionAsString().split('\n').first} $where');
      return;
    }
    previous?.call(details);
  };
  addTearDown(() => FlutterError.onError = previous);
  return overflows;
}

/// 활성 계획 문서를 [map]으로 바꾼 시나리오 문서(FU3 시험과 같은 셋).
PlanningDocument _copy(
  PlanningDocument active,
  String id,
  List<PlanningDocumentStage> Function(PlanningDocumentStage stage) map,
) => PlanningDocument(
  id: id,
  name: id,
  kind: PlanningDocumentKind.scenario,
  version: active.version,
  goalMetadata: active.goalMetadata,
  phases: [
    for (final phase in active.phases)
      PlanningDocumentPhase(
        id: phase.id,
        name: phase.name,
        stages: [for (final stage in phase.stages) ...map(stage)],
      ),
  ],
);

PlanningDocumentStage _stage(
  PlanningDocumentStage stage,
  Map<String, int?> targets, {
  String? id,
  String? name,
}) => PlanningDocumentStage(
  id: id ?? stage.id,
  studentId: stage.studentId,
  name: name ?? stage.name,
  targets: targets,
);

/// 학생 [students]의 '목표' 단계 하나씩(활성 계획이 빈 기본 Mock — SL2 시험과 같은 문서).
PlanningDocument _plain(String id, List<String> students) {
  final targets = {
    for (final key in planningDocumentTargetKeys)
      key: key == 'bond_rank' ? 1 : 0,
    'level': 2,
    'student_star': 1,
    'ex_skill': 1,
    'skill1': 1,
  };
  return PlanningDocument(
    id: id,
    name: id,
    kind: PlanningDocumentKind.scenario,
    phases: [
      PlanningDocumentPhase(
        id: '$id-phase',
        name: '페이즈 1',
        stages: [
          for (final student in students)
            PlanningDocumentStage(
              id: '$id-$student',
              studentId: student,
              name: '목표',
              targets: targets,
            ),
        ],
      ),
    ],
  );
}

/// 시나리오 셋을 저장하고 id를 돌려준다. 활성 계획에 단계가 있으면 같음 · 낮은 목표(레벨 −1) · 목표 다름(첫 목표 +1)
/// + 단계마다 이 시나리오에만 단계 하나, 없으면 SL2 문서 셋(모두 이 시나리오에만).
Future<List<String>> _seed(MockAppService service, String profileId) async {
  final state = await service.loadRepositoryState(profileId);
  final active = (await service.loadRepositoryPlan(profileId)).document;
  final documents = active.stages.isEmpty
      ? [
          _plain('fu4-0', ['aru']),
          _plain('fu4-1', ['ayane', 'aru']),
          _plain('fu4-2', ['aru', 'ayane']),
        ]
      : [
          _copy(active, 'fu4-same', (stage) => [stage]),
          _copy(active, 'fu4-lower', (stage) {
            final targets = Map<String, int?>.of(stage.nullableTargets);
            final level = targets['level'];
            if (level != null && level >= 2) targets['level'] = level - 1;
            return [_stage(stage, targets)];
          }),
          _copy(active, 'fu4-differs', (stage) {
            final targets = Map<String, int?>.of(stage.nullableTargets);
            for (final MapEntry(:key, :value) in targets.entries.toList()) {
              final maximum = planningDocumentTargetMaximums[key];
              if (value != null && maximum != null && value < maximum) {
                targets[key] = value + 1;
                break;
              }
            }
            return [
              _stage(stage, targets),
              _stage(
                stage,
                stage.nullableTargets,
                id: '${stage.id}-fu4',
                name: '${stage.name} 추가',
              ),
            ];
          }),
        ];
  final ids = <String>[];
  for (final (index, document) in documents.indexed) {
    final list = await service.listScenarios(profileId);
    final created = await service.createScenario(
      profileId: profileId,
      expectedRevision: list.revision,
      idempotencyKey: 'fu4-test-$index',
      name: '시나리오 $index',
      description: '설명 $index',
      baseProfileRevision: state.revision,
      document: document,
    );
    ids.add(created.scenarioId);
  }
  return ids;
}

/// 앱 셸을 [size]로 띄워 [tab] 탭을 연다.
Future<void> _openTab(
  WidgetTester tester,
  MockAppService service,
  Size size,
  String tab,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('top-tab-$tab')));
  await tester.pumpAndSettle();
}

/// 시나리오 [ids]를 모두 담아 4열 비교를 열고 [target]의 '열기'로 시나리오 보기를 연다.
Future<void> _openFromCompare(
  WidgetTester tester,
  List<String> ids,
  String target,
) async {
  await tester.tap(find.byKey(const ValueKey('plan-scenario-list-launch')));
  await tester.pumpAndSettle();
  for (final id in ids) {
    // 1280×720 목록 S1 안내 글이 셋째 행 체크 왼쪽을 덮는다(SL2 발견 1) — 체크 오른쪽 끝을 누른다.
    final check = tester.getRect(
      find.byKey(ValueKey('plan-scenario-compare-$id')),
    );
    await tester.tapAt(Offset(check.right - 3, check.center.dy));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(const ValueKey('plan-scenario-compare-run')));
  await tester.pumpAndSettle();
  expect(find.byType(PlanScenarioCompareView), findsOneWidget);
  await tester.tap(find.byKey(ValueKey('plan-compare-open-$target')));
  await tester.pumpAndSettle();
  final list = tester.widget<PlanScenarioListSection>(
    find.byType(PlanScenarioListSection),
  );
  expect(list.viewingScenarioId, target);
}

/// 키가 [test]를 만족하는 위젯.
Finder _keyed(bool Function(String key) test) => find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      test((widget.key! as ValueKey<String>).value),
);

/// [widget]을 감싼 툴팁 글자(없으면 null).
String? _tooltipOf(WidgetTester tester, Widget widget) {
  final tooltip = find.ancestor(
    of: find.byWidget(widget),
    matching: find.byType(Tooltip),
  );
  if (tooltip.evaluate().isEmpty) return null;
  return tester.widget<Tooltip>(tooltip.first).message;
}

/// 픽셀 하나(RGBA).
List<int> _pixel(ByteData bytes, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  return [for (var i = 0; i < 4; i++) bytes.getUint8(offset + i)];
}

void main() {
  group('FU4 줄인 칩 글자(FU3 발견 3, CF 결정)', () {
    for (final scenario in _scenarios) {
      for (final size in const [_small, _base]) {
        for (final target in const [0, 1, 2]) {
          final label =
              '$scenario ${size.width.toInt()}×${size.height.toInt()} '
              '열기 $target';
          testWidgets('$label: 줄인 칩은 주어만 뗀 글자 + 원래 글자 툴팁', (tester) async {
            final overflows = _collectOverflows();
            final service = _service(scenario);
            addTearDown(service.dispose);
            final ids = await _seed(service, _profileOf(scenario));
            await _openTab(tester, service, size, 'plan');
            await _openFromCompare(tester, ids, ids[target]);
            expect(overflows, isEmpty, reason: overflows.join('\n'));

            final deltas = _keyed(
              (key) =>
                  key.startsWith('$_prefix-stage-') && key.endsWith('-delta'),
            );
            expect(deltas, findsWidgets);
            for (final element in deltas.evaluate()) {
              final chip = element.widget as BaChip;
              final tooltip = _tooltipOf(tester, chip);
              final full = tooltip ?? chip.label;
              expect(chip.label, isNot('시나리오만'));
              if (tooltip == null) continue;
              // 줄인 칩: 결정 표 글자, 툴팁은 원래 글자.
              expect(chip.label, _expectedShort(full), reason: full);
              expect(chip.label, isNot(full));
            }
            final different = find.byKey(
              const ValueKey('$_prefix-phase-different'),
            );
            final phaseChip = tester.widget<BaChip>(different);
            final phaseFull = _tooltipOf(tester, phaseChip) ?? phaseChip.label;
            expect(phaseFull, startsWith('활성 계획과 '));
            if (phaseFull != phaseChip.label) {
              expect(phaseChip.label, phaseFull.replaceFirst('활성 계획과 ', ''));
            }
            if (size == _base) {
              // 2560: 줄인 칩 · 툴팁 없음(전과 같음).
              expect(
                _keyed((key) => key.endsWith('-delta-line')),
                findsNothing,
              );
              for (final element in deltas.evaluate()) {
                expect(_tooltipOf(tester, element.widget), isNull);
              }
              expect(_tooltipOf(tester, phaseChip), isNull);
            }
            expect(tester.takeException(), isNull);
          });
        }
      }
    }
  });

  group('FU4 단계 행 목표 요약 툴팁(FU3 발견 1, CF 결정)', () {
    for (final scenario in _scenarios) {
      for (final size in const [_small, _base]) {
        for (final target in const [0, 1, 2]) {
          final label =
              '$scenario ${size.width.toInt()}×${size.height.toInt()} '
              '열기 $target';
          testWidgets('$label: 말줄임된 요약에만 전체 글자 툴팁', (tester) async {
            final overflows = _collectOverflows();
            final service = _service(scenario);
            addTearDown(service.dispose);
            final ids = await _seed(service, _profileOf(scenario));
            await _openTab(tester, service, size, 'plan');
            await _openFromCompare(tester, ids, ids[target]);
            expect(overflows, isEmpty, reason: overflows.join('\n'));

            // 단계 행 둘째 줄 목표 요약(위젯 `_StageSummary`의 글자).
            final summaries = find.descendant(
              of: find.descendant(
                of: _keyed((key) => key.startsWith('$_prefix-stage-')),
                matching: find.byWidgetPredicate(
                  (widget) => widget.runtimeType.toString() == '_StageSummary',
                ),
              ),
              matching: find.byType(Text),
            );
            expect(summaries, findsWidgets);
            var cut = 0;
            for (final element in summaries.evaluate()) {
              final text = element.widget as Text;
              final paragraph = tester.renderObject<RenderParagraph>(
                find.descendant(
                  of: find.byWidget(text),
                  matching: find.byType(RichText),
                ),
              );
              final tooltip = _tooltipOf(tester, text);
              if (paragraph.didExceedMaxLines) {
                cut++;
                expect(tooltip, text.data, reason: text.data);
              } else {
                expect(tooltip, isNull, reason: text.data);
              }
            }
            // 1280 design-review: 낮은 목표 · 시나리오에만 칩 뒤 요약은 잘린다('같음' 칩 뒤는 다 보인다).
            if (size == _small && scenario != 'default' && target != 0) {
              expect(cut, greaterThan(0));
            }
            expect(tester.takeException(), isNull);
          });
        }
      }
    }
  });

  group('FU4 ㉕ 인벤토리 아이템 타일 선택(채움 빼고 테두리만)', () {
    for (final scenario in _scenarios) {
      for (final size in const [_small, _base]) {
        final label = '$scenario ${size.width.toInt()}×${size.height.toInt()}';
        testWidgets('$label: 고른 타일은 키트 선택 채움 없이 바깥 테두리, 넘침 0', (tester) async {
          final overflows = _collectOverflows();
          final semantics = tester.ensureSemantics();
          final service = _service(scenario);
          addTearDown(service.dispose);
          await _openTab(tester, service, size, 'inventory');
          await tester.tap(find.byKey(const ValueKey('inventory-view-all')));
          await tester.pumpAndSettle();

          final tiles = find.byType(InventoryItemTile);
          expect(tiles, findsWidgets);
          // 둘째 타일을 고른다.
          final second = tester
              .widgetList<InventoryItemTile>(tiles)
              .elementAt(1);
          await tester.tap(find.byWidget(second));
          await tester.pumpAndSettle();
          expect(overflows, isEmpty, reason: overflows.join('\n'));

          final outlines = _keyed(
            (key) => key.startsWith('inventory-tile-outline-'),
          );
          expect(outlines, findsOneWidget);
          expect(
            find.byKey(ValueKey('inventory-tile-outline-${second.view.key}')),
            findsOneWidget,
          );
          for (final tile in tester.widgetList<InventoryItemTile>(tiles)) {
            final item = tester.widget<ItemTile>(
              find.descendant(
                of: find.byWidget(tile),
                matching: find.byType(ItemTile),
              ),
            );
            // 키트 선택(상자 아래 분홍 그림자)은 어느 타일에도 없다.
            expect(item.selected, isFalse, reason: tile.view.key);
          }
          // 테두리는 `.pt` 74×60 외곽을 따른다.
          final outline = tester.getRect(outlines);
          final icon = tester.getRect(
            find
                .descendant(
                  of: find.byKey(ValueKey('inventory-tile-${second.view.key}')),
                  matching: find.byType(ItemIconTile),
                )
                .first,
          );
          expect(outline, icon);
          expect(
            tester.getSemantics(
              find.byKey(ValueKey('inventory-tile-${second.view.key}')),
            ),
            isSemantics(isSelected: true),
          );
          semantics.dispose();
          expect(tester.takeException(), isNull);
        });
      }
    }

    // K0 #29: 테두리는 r6 사각이 아니라 `.pt` 평행사변형을 따라가는 키트 선택 외곽선(학생 탭 카드 선택과 같은 색)이다.
    test('테두리 색 · 두께는 키트 선택 외곽선 값', () {
      expect(InventoryTileSelectionOutline.ringColor, itemIconSelectionColor);
      expect(InventoryTileSelectionOutline.ringWidth, 1.6);
    });

    testWidgets('평행사변형 안쪽 픽셀은 고르지 않은 타일과 같고, 테두리는 칸 path를 따른 분홍 선이다', (
      tester,
    ) async {
      const view = InventoryItemView(
        item: InventoryCatalogEntry(
          resourceKey: 'fu4-tile',
          itemId: null,
          displayName: '시험 아이템',
          category: 'fu4',
          profileId: _defaultProfileId,
          orderIndex: 0,
          zeroFillAllowed: true,
          school: null,
          family: null,
          tier: null,
        ),
        order: 0,
        present: true,
        quantity: '3',
      );
      const pad = 24.0;
      Widget boxed(String key, bool selected) => RepaintBoundary(
        key: ValueKey(key),
        child: Padding(
          padding: const EdgeInsets.all(pad),
          child: InventoryItemTile(
            view: view,
            selected: selected,
            onTap: () {},
          ),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              mainAxisAlignment: MainAxisAlignment.start,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [boxed('plain', false), boxed('picked', true)],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<(ByteData, int)> capture(String key) async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(ValueKey(key)),
        );
        final image = (await tester.runAsync(() => boundary.toImage()))!;
        final bytes = (await tester.runAsync(
          () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
        ))!;
        final width = image.width;
        image.dispose();
        return (bytes, width);
      }

      final (plain, width) = await capture('plain');
      final (picked, _) = await capture('picked');
      // 평행사변형 안쪽(사선 변 · 선 두께에서 충분히 떨어진 곳): 같은 픽셀 — 채움이 없다.
      var differ = 0;
      for (var y = pad.toInt() + 6; y < pad.toInt() + 54; y++) {
        for (var x = pad.toInt() + 14; x < pad.toInt() + 60; x++) {
          if (_pixel(plain, width, x, y).join() !=
              _pixel(picked, width, x, y).join()) {
            differ++;
          }
        }
      }
      expect(differ, 0);
      // 테두리: 칸 path를 분홍으로 stroke한 선 하나.
      final outline = find.descendant(
        of: find.byKey(const ValueKey('inventory-tile-outline-fu4-tile')),
        matching: find.byType(CustomPaint),
      );
      expect(
        tester.renderObject(outline),
        paints
          ..path(style: PaintingStyle.stroke, color: itemIconSelectionColor),
      );
      expect(
        find.byKey(const ValueKey('inventory-tile-outline-fu4-tile')),
        findsOneWidget,
      );
    });
  });
}
