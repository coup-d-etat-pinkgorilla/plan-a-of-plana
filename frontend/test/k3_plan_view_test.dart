// K3 계획 보기 시험(사용자 사진 피드백 2026-10-31 알파-1.1, 대응 표 #13 · #14 · #15 · 아이템 배경 #11).
//
// - #13: 메뉴 정보 줄("이 계획" · "이 시나리오" 공용 [PlanDetailInfoRow])이 키트 rail path(왼쪽 수직 · 오른쪽 `/`)다.
// - #14 재현: 페이즈별 탭에서 viewport보다 큰 페이즈 카드를 스크롤하는 동안, 전체 탭에서 여러 줄인 분야 그룹에서 타일이
//   패널의 80° 변과 같은 간격을 지킨다(줄마다 사선 기울기만큼 옮겨진다).
// - #15: 전체 탭 "모든 페이즈를…" 설명은 상시 줄이 아니라 (i) 팝오버 뒤에 있다.
// - 배경: 계획 보기 아이콘 타일이 [itemBackgroundFor] 규칙을 따른다(티어 품목 T1~T4 · 선물 · 일반 장비 기본).
// - 1280×720 · 1920×1080 넘침 0.
// 실제 시간 대기 0(pump만).
import 'package:ba_planner_v7/ui/geometry/diagonal_geometry.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_row.dart';
import 'package:ba_planner_v7/ui/kit/game_assets.dart';
import 'package:ba_planner_v7/ui/kit/info_popover.dart';
import 'package:ba_planner_v7/ui/kit/item_icon_tile.dart';
import 'package:ba_planner_v7/ui/models/plan_scenario_detail.dart';
import 'package:ba_planner_v7/ui/models/planning_models.dart';
import 'package:ba_planner_v7/ui/widgets/plan_scenario_detail.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _overallNote = '모든 페이즈를 합친 요구량과 지금 보유량 기준 · 페이즈 순서는 따지지 않습니다';

/// 기술 노트 16종(4학교 × 끝 번호 0~3).
final _notes = [
  for (final school in ['Gehenna', 'Abydos', 'Millennium', 'Trinity'])
    for (final tier in [0, 1, 2, 3]) 'Item_Icon_SkillBook_${school}_$tier',
];

/// 배경 규칙 표본: 무기 경험치(스프링) T1~T4, T3 선물, 선물, 일반 장비.
const _spring = [
  'Equipment_Icon_WeaponExpGrowthA_0',
  'Equipment_Icon_WeaponExpGrowthA_1',
  'Equipment_Icon_WeaponExpGrowthA_2',
  'Equipment_Icon_WeaponExpGrowthA_3',
];
const _presentT3 = 'Item_Icon_Favor_SSR_1';
const _present = 'Item_Icon_Favor_1';
const _gear = 'Equipment_Icon_Bag_Tier4';

String _category(String id) => switch (id) {
  final value when value.startsWith('Item_Icon_SkillBook_') => 'tech_notes',
  final value when value.startsWith('Item_Icon_Favor_') => 'present',
  final value when value.startsWith('Equipment_Icon_Bag_') => 'equipment',
  _ => 'weapon_exp',
};

Map<String, int?> _targets() => {
  for (final key in planningDocumentTargetKeys) key: null,
  'level': 80,
};

Map<String, dynamic> _row(String key, int required, int? owned) => {
  'resource_key': key,
  'item_id': key == 'credits' ? null : key,
  'display_name': key == 'credits' ? '크레딧' : key,
  'category': key == 'credits' ? 'credits' : _category(key),
  'required': required,
  'owned': owned,
  'shortage': owned == null ? null : (required - owned).clamp(0, required),
  'affected_stage_ids': const ['y1'],
};

Map<String, dynamic> _stageResource(String id) => {
  'resource_key': id,
  'item_id': id,
  'category': _category(id),
  'required': 40,
  'owned_at_entry': 10,
  'shortage_at_entry': 30,
};

/// 페이즈 하나(단계 y1)에 [ids] 재화 + 크레딧. 병목은 [ids] 첫 재화.
PlanDetailData _data(List<String> ids) => PlanDetailData.fromProjection(
  document: PlanningDocument(
    id: 'scenario',
    name: 'scenario',
    kind: PlanningDocumentKind.scenario,
    phases: [
      PlanningDocumentPhase(
        id: 'p1',
        name: '노트 모으기',
        stages: [
          PlanningDocumentStage(
            id: 'y1',
            studentId: 'ayane',
            name: '1단계',
            targets: _targets(),
          ),
        ],
      ),
    ],
  ),
  projection: {
    'stage_results': [
      {
        'stage_id': 'y1',
        'phase_id': 'p1',
        'student_id': 'ayane',
        'resources': [for (final id in ids) _stageResource(id)],
      },
    ],
    'phase_results': [
      {
        'phase_id': 'p1',
        'name': '노트 모으기',
        'stage_ids': const ['y1'],
        'resources': [
          _row('credits', 1000, 5000),
          for (final id in ids) _row(id, 40, 10),
        ],
      },
    ],
    'overall': {
      'cost': const {'credits': 1000},
      'resources': [
        _row('credits', 1000, 5000),
        for (final id in ids) _row(id, 40, 10),
      ],
    },
    'bottlenecks': [
      {
        'resource_key': ids.first,
        'item_id': ids.first,
        'display_name': ids.first,
        'category': _category(ids.first),
        'remaining_at_entry': 10,
        'required_at_entry': 40,
        'shortage': 30,
        'phase_id': 'p1',
        'phase_number': 1,
        'stage_id': 'y1',
        'student_id': 'ayane',
        'student_step': 1,
        'stage_name': '1단계',
        'affected_stage_ids': const ['y1'],
      },
    ],
  },
  format: (value) => '$value',
);

Widget _menu(PlanDetailMenuFrame frame) => PlanDetailRailMenu(
  frame: frame,
  keyPrefix: 'detail',
  caption: '보는 중 · 활성 계획',
  currentTitle: '활성 계획',
  currentSubtitle: '지금 쓰는 계획',
  actions: [
    (
      key: 'detail-action-list',
      variant: RailButtonVariant.ghost,
      icon: Icons.view_list_rounded,
      label: '시나리오 목록',
      onPressed: () {},
      tooltip: null,
    ),
  ],
  infoCaption: '이 계획',
  info: const [
    ('학생', '12명'),
    ('페이즈', '3개'),
    ('단계', '18개'),
    ('필요 크레딧', '1,234만'),
    ('부족 재화', '7종'),
  ],
);

Future<void> _pump(
  WidgetTester tester, {
  required PlanDetailResourceTab tab,
  required PlanDetailData data,
  Size size = const Size(1920, 896),
  int columns = 4,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox.fromSize(
          size: size,
          child: PlanDetailWorkspace(
            keyPrefix: 'detail',
            animation: const AlwaysStoppedAnimation(1),
            data: data,
            studentName: (id) => id,
            menuBuilder: _menu,
            showComparison: false,
            resourceTab: tab,
            onResourceTab: (_) {},
            overallColumns: columns,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// 본문 패널(80° 평행사변형) 사각형.
Rect _panel(WidgetTester tester) =>
    tester.getRect(find.byKey(const ValueKey('detail-body-panel')));

/// 패널 왼쪽 · 오른쪽 80° 변의 x(화면 y에서).
double _railLeft(Rect panel, double y) =>
    panel.left + (panel.bottom - y) / diagonalTan80;
double _railRight(Rect panel, double y) =>
    panel.right - (y - panel.top) / diagonalTan80;

/// 패널 안에 다 보이는 [keys] 타일의 사각형.
List<Rect> _visibleRects(WidgetTester tester, Iterable<String> keys) {
  final panel = _panel(tester);
  return [
    for (final key in keys)
      if (find.byKey(ValueKey(key)).evaluate().isNotEmpty)
        if (tester.getRect(find.byKey(ValueKey(key))) case final rect
            when rect.top >= panel.top && rect.bottom <= panel.bottom)
          rect,
  ];
}

/// 줄(같은 top)마다 맨 왼쪽 타일의 왼쪽 간격 · 맨 오른쪽 타일의 오른쪽 간격(타일 가운데 높이에서 패널 변까지).
({List<double> left, List<double> right}) _edgeGaps(
  Rect panel,
  List<Rect> rects,
) {
  final lines = <double, List<Rect>>{};
  for (final rect in rects) {
    lines.putIfAbsent(rect.top.roundToDouble(), () => []).add(rect);
  }
  final left = <double>[];
  final right = <double>[];
  for (final line in lines.values) {
    line.sort((a, b) => a.left.compareTo(b.left));
    final first = line.first;
    final last = line.last;
    left.add(first.left - _railLeft(panel, first.center.dy));
    right.add(_railRight(panel, last.center.dy) - last.right);
  }
  return (left: left, right: right);
}

double _spread(List<double> values) =>
    values.reduce((a, b) => a > b ? a : b) -
    values.reduce((a, b) => a < b ? a : b);

ScrollPosition _scroll(WidgetTester tester, String key) => tester
    .state<ScrollableState>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(Scrollable),
      ),
    )
    .position;

ItemIconTile _icon(WidgetTester tester, Finder scope, String name) =>
    tester.widget<ItemIconTile>(
      find.descendant(
        of: scope,
        matching: find.byWidgetPredicate(
          (widget) => widget is ItemIconTile && widget.semanticLabel == name,
        ),
      ),
    );

void main() {
  group('#13 메뉴 정보 줄 = rail', () {
    testWidgets('정보 줄 다섯 개가 키트 rail path(왼쪽 수직 · 오른쪽 /)로 그려지고 잘린다', (
      tester,
    ) async {
      await _pump(
        tester,
        tab: PlanDetailResourceTab.bottleneck,
        data: _data(_notes.take(2).toList()),
      );
      for (var index = 0; index < 5; index++) {
        final row = find.byKey(ValueKey('detail-info-$index'));
        expect(row, findsOneWidget);
        final size = tester.getSize(row);
        final clipper = tester
            .widget<ClipPath>(
              find.descendant(of: row, matching: find.byType(ClipPath)),
            )
            .clipper!;
        expect(clipper, isA<DiagonalRowClipper>());
        expect(
          (clipper as DiagonalRowClipper).variant,
          DiagonalRowVariant.rail,
        );
        final painter = tester
            .widgetList<CustomPaint>(
              find.descendant(of: row, matching: find.byType(CustomPaint)),
            )
            .map((paint) => paint.painter)
            .whereType<DiagonalRowPainter>()
            .single;
        expect(painter.variant, DiagonalRowVariant.rail);

        // 잘린 path가 키트 path와 같다(표본점).
        final clip = clipper.getClip(size);
        final kit = diagonalRowPath(size, DiagonalRowVariant.rail);
        for (var x = 0.5; x < size.width; x += size.width / 37) {
          for (var y = 0.5; y < size.height; y += size.height / 9) {
            expect(clip.contains(Offset(x, y)), kit.contains(Offset(x, y)));
          }
        }
        // 왼쪽 변 수직: 위 20% · 아래 80%에서 x=1이 안쪽.
        expect(kit.contains(Offset(1, size.height * 0.2)), isTrue);
        expect(kit.contains(Offset(1, size.height * 0.8)), isTrue);
        // 오른쪽 변 `/`: 높이 t에서 변이 x = 폭 − 사선 깊이 × t를 지난다(아래로 갈수록 왼쪽).
        final cut = diagonalCutDepth(size.height);
        for (final t in [0.3, 0.5, 0.7]) {
          final edge = size.width - cut * t;
          expect(kit.contains(Offset(edge - 1, size.height * t)), isTrue);
          expect(kit.contains(Offset(edge + 1, size.height * t)), isFalse);
        }
      }
      expect(find.text('필요 크레딧'), findsOneWidget);
      expect(find.text('1,234만'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('#14 재현: 타일이 패널 사선을 따른다', () {
    testWidgets('페이즈별: 큰 페이즈 카드를 처음 · 가운데 · 끝까지 스크롤해도 타일 줄이 패널 변과 같은 간격', (
      tester,
    ) async {
      await _pump(
        tester,
        tab: PlanDetailResourceTab.byPhase,
        data: _data(_notes),
      );
      final keys = [
        for (final id in _notes) 'detail-phase-card-1-resource-$id',
      ];
      final position = _scroll(tester, 'detail-phase-card-diagonal-scroll');
      // 카드(타일 8줄)가 viewport보다 크다 — 스크롤 범위가 있다.
      expect(position.maxScrollExtent, greaterThan(100));
      final left = <double>[];
      final right = <double>[];
      for (final offset in [
        0.0,
        position.maxScrollExtent / 2,
        position.maxScrollExtent,
      ]) {
        position.jumpTo(offset);
        await tester.pump();
        final rects = _visibleRects(tester, keys);
        expect(rects.length, greaterThanOrEqualTo(4), reason: 'offset $offset');
        final gaps = _edgeGaps(_panel(tester), rects);
        left.addAll(gaps.left);
        right.addAll(gaps.right);
      }
      // 끝까지 스크롤하면 마지막 타일 줄이 패널 안에 보인다.
      final last = _visibleRects(tester, keys);
      final allBottom = keys
          .map((key) => tester.getRect(find.byKey(ValueKey(key))).bottom)
          .reduce((a, b) => a > b ? a : b);
      expect(last.any((rect) => rect.bottom == allBottom), isTrue);
      expect(_spread(left), lessThanOrEqualTo(1.0), reason: 'left $left');
      expect(_spread(right), lessThanOrEqualTo(1.0), reason: 'right $right');
      expect(tester.takeException(), isNull);
    });

    testWidgets('전체: 여러 줄인 분야 그룹 안 타일 줄이 사선 기울기만큼 옮겨진다', (tester) async {
      await _pump(
        tester,
        tab: PlanDetailResourceTab.overall,
        data: _data(_notes.take(12).toList()),
      );
      final keys = [
        for (final id in _notes.take(12)) 'detail-overall-tile-$id',
      ];
      final rects = _visibleRects(tester, keys);
      expect(rects, hasLength(12));
      final gaps = _edgeGaps(_panel(tester), rects);
      expect(gaps.left, hasLength(3));
      expect(
        _spread(gaps.left),
        lessThanOrEqualTo(1.0),
        reason: '${gaps.left}',
      );
      expect(
        _spread(gaps.right),
        lessThanOrEqualTo(1.0),
        reason: '${gaps.right}',
      );
      // 같은 열의 아래 줄은 위 줄보다 (줄 간격 / tan80)만큼 왼쪽이다.
      final columns = <double, List<Rect>>{};
      final byLine = <double, List<Rect>>{};
      for (final rect in rects) {
        byLine.putIfAbsent(rect.top.roundToDouble(), () => []).add(rect);
      }
      for (final line in byLine.values) {
        line.sort((a, b) => a.left.compareTo(b.left));
        for (final (index, rect) in line.indexed) {
          columns.putIfAbsent(index.toDouble(), () => []).add(rect);
        }
      }
      for (final column in columns.values) {
        column.sort((a, b) => a.top.compareTo(b.top));
        for (var index = 1; index < column.length; index++) {
          final up = column[index - 1];
          final down = column[index];
          expect(
            up.left - down.left,
            moreOrLessEquals((down.top - up.top) / diagonalTan80, epsilon: 0.5),
          );
        }
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('#15 전체 탭 설명 = (i) 팝오버', () {
    testWidgets('설명 줄 대신 (i) 버튼 · 문구 · Esc · 바깥 누르기로 닫힘', (tester) async {
      await _pump(
        tester,
        tab: PlanDetailResourceTab.overall,
        data: _data(_notes.take(4).toList()),
      );
      expect(find.text(_overallNote), findsNothing);
      expect(
        find.byKey(const ValueKey('detail-summary-overall-detail')),
        findsNothing,
      );
      final info = find.byKey(const ValueKey('detail-summary-overall-info'));
      expect(info, findsOneWidget);
      final button = find.descendant(
        of: info,
        matching: find.byType(InfoButton),
      );
      expect(button, findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('detail-summary-overall')),
          matching: info,
        ),
        findsOneWidget,
      );

      await tester.tap(button);
      await tester.pump();
      expect(find.text(_overallNote), findsOneWidget);
      expect(find.text('전체 요구량'), findsNWidgets(2)); // 줄 캡션 + 팝오버 제목.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.text(_overallNote), findsNothing);

      await tester.tap(button);
      await tester.pump();
      expect(find.text(_overallNote), findsOneWidget);
      await tester.tapAt(const Offset(1900, 880));
      await tester.pump();
      expect(find.text(_overallNote), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('페이즈별 · 병목 탭에는 (i)가 없다', (tester) async {
      for (final tab in [
        PlanDetailResourceTab.byPhase,
        PlanDetailResourceTab.bottleneck,
      ]) {
        await _pump(tester, tab: tab, data: _data(_notes.take(4).toList()));
        // PL1 P6: 페이즈 카드 크레딧 줄 (i)(`…-credits-info`)는 따로다. 요약 설명 (i)는 전체 탭에만 있다.
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is InfoPopover &&
                !((widget.key as ValueKey<String>?)?.value.endsWith(
                      '-credits-info',
                    ) ??
                    false),
          ),
          findsNothing,
          reason: tab.name,
        );
      }
    });
  });

  group('배경 규칙 연결(#11 계획 보기)', () {
    final ids = [..._spring, _presentT3, _present, _gear];
    const expected = {
      'Equipment_Icon_WeaponExpGrowthA_0': ItemBackground.basic,
      'Equipment_Icon_WeaponExpGrowthA_1': ItemBackground.blue,
      'Equipment_Icon_WeaponExpGrowthA_2': ItemBackground.yellow,
      'Equipment_Icon_WeaponExpGrowthA_3': ItemBackground.purple,
      _presentT3: ItemBackground.purple,
      _present: ItemBackground.yellow,
      _gear: ItemBackground.basic,
    };

    testWidgets('페이즈별 타일 · 크레딧 · 요약 아이콘', (tester) async {
      await _pump(tester, tab: PlanDetailResourceTab.byPhase, data: _data(ids));
      final card = find.byKey(const ValueKey('detail-phase-card-1'));
      for (final MapEntry(:key, :value) in expected.entries) {
        expect(_icon(tester, card, key).background, value, reason: key);
      }
      expect(_icon(tester, card, '크레딧').background, ItemBackground.basic);
      // 서로 다른 티어는 다른 배경이다(사진 17 "스프링 T4~T1이 같은 배경").
      expect({
        for (final id in _spring) _icon(tester, card, id).background,
      }, hasLength(4));
      final summary = find.byKey(const ValueKey('detail-summary-byPhase'));
      final tile = tester.widget<ItemIconTile>(
        find.descendant(of: summary, matching: find.byType(ItemIconTile)),
      );
      expect(
        tile.background,
        expected[tile.semanticLabel],
        reason: tile.semanticLabel,
      );
    });

    testWidgets('전체 타일 · 크레딧 행', (tester) async {
      await _pump(tester, tab: PlanDetailResourceTab.overall, data: _data(ids));
      final list = find.byKey(const ValueKey('detail-overall-list'));
      for (final MapEntry(:key, :value) in expected.entries) {
        expect(_icon(tester, list, key).background, value, reason: key);
      }
      expect(_icon(tester, list, '크레딧').background, ItemBackground.basic);
    });

    testWidgets('병목 카드 · 요약 아이콘', (tester) async {
      await _pump(
        tester,
        tab: PlanDetailResourceTab.bottleneck,
        data: _data([_spring[3], ..._spring.take(3)]),
      );
      final tiles = tester
          .widgetList<ItemIconTile>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is ItemIconTile && widget.semanticLabel == _spring[3],
            ),
          )
          .toList();
      // 요약 행 + 카드 대표 재화.
      expect(tiles.length, greaterThanOrEqualTo(2));
      for (final tile in tiles) {
        expect(tile.background, ItemBackground.purple);
      }
    });
  });

  group('넘침 0', () {
    for (final size in const [Size(1280, 720), Size(1920, 1080)]) {
      for (final tab in PlanDetailResourceTab.values) {
        testWidgets(
          '${size.width.toInt()}×${size.height.toInt()} ${tab.name}',
          (tester) async {
            await _pump(tester, tab: tab, data: _data(_notes), size: size);
            expect(tester.takeException(), isNull);
            for (final columns in planDetailOverallColumnChoices) {
              if (tab != PlanDetailResourceTab.overall) break;
              await _pump(
                tester,
                tab: tab,
                data: _data(_notes),
                size: size,
                columns: columns,
              );
              expect(tester.takeException(), isNull, reason: '$columns열');
            }
            if (tab == PlanDetailResourceTab.overall) {
              await tester.tap(
                find.descendant(
                  of: find.byKey(const ValueKey('detail-summary-overall-info')),
                  matching: find.byType(InfoButton),
                ),
              );
              await tester.pump();
              expect(find.text(_overallNote), findsOneWidget);
              expect(tester.takeException(), isNull);
            }
          },
        );
      }
    }
  });
}
