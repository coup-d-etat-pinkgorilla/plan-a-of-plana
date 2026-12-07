// R-41 F4 회귀: 튜토리얼 10단계 '성장 추이'(통계 A6 타일) 강조는 대상과 같은 평행사변형이어야 한다.
// A6 타일은 키트 `WidgetTile`(평행사변형 r8, `DiagonalRowVariant.tile`)이다. 예전 등록은 `statistics_workspace.dart`의
// `TutorialTarget(shape: TutorialHighlightShape.roundedRect, radius: 8)`이어서 강조 테두리가 타일의 빈 사선 귀퉁이까지
// 둥근 사각형으로 감쌌다. 지금은 parallelogram이다. Mock 이력 fixture만(실제 게임 · 사용자 폴더 0). helper는 `tutorial_targets_f3c2_test.dart`와 같다.
import 'package:ba_planner_v7/services/app_clock.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/pages/statistics_page.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_highlight.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart';
import 'package:ba_planner_v7/ui/tutorial_targets/tutorial_hooks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'statistics_history_fixture.dart';
import 'statistics_supply_fixture.dart';

Widget _host(TutorialHooks hooks, Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: BAPlannerTheme.dark(),
  home: Scaffold(
    body: TutorialHooksScope(hooks: hooks, child: child),
  ),
);

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

class _HistoryService extends MockAppService implements AppClockSource {
  final RepositoryCurrentHistory _history = statisticsHistoryFixtureHistory();
  final RepositoryState _state = statisticsHistoryFixtureState();

  @override
  DateTime get clockNow => statisticsHistoryFixtureNow;

  @override
  Future<List<RepositoryProfile>> listProfiles() async => const [
    RepositoryProfile(
      id: '0123456789abcdef01234567',
      displayName: 'Main',
      revision: 1,
      selected: true,
    ),
  ];

  @override
  Future<RepositoryState> loadRepositoryState(String profileId) async => _state;

  @override
  Future<List<StudentCatalogEntry>> listStudents() async =>
      statisticsHistoryFixtureCatalog();

  @override
  Future<InventoryCatalogResult> listInventoryItems() async =>
      InventoryCatalogResult(
        catalogRevision: '0' * 64,
        items: statisticsSupplyFixtureCatalog,
      );

  @override
  Future<InventoryShortageResult> calculateShortages({
    required List<Map<String, dynamic>> currentStudents,
    required Map<String, dynamic> plan,
    required Map<String, dynamic> inventory,
  }) async => statisticsSupplyFixtureShortages();

  @override
  Future<RepositoryHistorySummaryResult> loadRepositoryHistorySummary(
    List<String> profileIds,
  ) async => RepositoryHistorySummaryResult.fromWire({
    'profiles': [
      for (final id in profileIds)
        _history.summarize(id, _state.revision).toWire(),
    ],
  });

  @override
  Future<RepositoryHistoryEventsResult> loadRepositoryHistoryEvents(
    RepositoryHistoryEventsRequest request,
  ) async => repositoryHistoryEvents(_state, _history, request);

  @override
  Future<RepositoryHistoryScanLatestResult> loadRepositoryHistoryScanLatest(
    RepositoryHistoryScanLatestRequest request,
  ) async => repositoryHistoryScanLatest(
    request.profileId,
    _state.revision,
    _history,
    request,
  );
}

void main() {
  testWidgets(
    'F4: growth-trend (A6) highlight follows the parallelogram tile',
    (tester) async {
      _setSize(tester, const Size(2560, 1208));
      final service = _HistoryService();
      addTearDown(service.dispose);
      final hooks = TutorialHooks();
      addTearDown(hooks.dispose);
      await tester.pumpWidget(
        _host(hooks, StatisticsPage(service: service, onOpen: (_) {})),
      );
      await tester.pumpAndSettle();
      final tile = hooks.registry.geometryOf(
        TutorialTargets.statisticsGrowthTrendTile,
      )!;
      final rect = tester.getRect(
        find.byKey(const ValueKey('statistics-tile-A6')),
      );
      expect(tile.rect, rect);
      // 강조 테두리 경로(오버레이가 그리는 것과 같은 함수).
      final ring = tutorialHighlightPath(
        tile.rect,
        shape: tile.shape,
        targetRadius: tile.radius,
      );
      // 평행사변형 타일의 왼쪽 위 사각 귀퉁이(타일 밖 빈 삼각형)는 테두리 안에 들면 안 된다.
      final emptyCorner = rect.topLeft + const Offset(1, 1);
      expect(
        tile.shape,
        TutorialHighlightShape.parallelogram,
        reason:
            'A6 registers ${tile.shape}; ring covers the empty slanted corner: '
            '${ring.contains(emptyCorner)}',
      );
      expect(ring.contains(emptyCorner), isFalse);
    },
  );
}
