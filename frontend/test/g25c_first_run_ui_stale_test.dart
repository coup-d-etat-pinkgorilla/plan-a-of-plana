// CM 12-08 01:50 ㉕-c R3 (EV 12-07 18:52): 인식 캐시는 쓸 수 있는데 화면 그림 세대만 `stale`이면(초상 팩이 들어옴 ·
// 그림 규칙이 바뀜) 앱을 시작할 때 ②만이 저절로 열려 '그림 다시 준비'를 한 번 시작한다 — 그동안 게임 그림이 모두
// 이름 판으로 보이는 것을 사용자가 설정에서 손으로 풀게 두지 않는다. 앱 시작 때라 스캔 세션이 없다(R-102).
// missing · invalid · partial은 저절로 열지 않는다. 실제 게임 폴더는 읽지 않는다(Mock 준비 서비스).
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_asset_preparation.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _step = Duration(milliseconds: 20);
const _jobDone = Duration(milliseconds: 400);

/// Mock 준비 서비스 위에 status `ui_images`를 얹는다. [uiState]는 다시 준비가 시작되기 전까지의 상태다.
class _UiImagesService extends MockAppService {
  _UiImagesService(this.uiState)
    : super(
        assetPreparationScenario: MockAssetPreparationScenario.ready,
        assetPreparationStep: _step,
      );

  final AssetUiImagesState uiState;
  int starts = 0;

  @override
  Future<AssetPrepareStatus> assetPrepareStatus() async {
    final status = await super.assetPrepareStatus();
    if (starts > 0) return status;
    final wire = Map<String, dynamic>.from(status.toWire());
    wire['ui_images'] = {
      'state': uiState.wireName,
      'generation_sha256': null,
      'catalog_sha256': null,
      'bundle_revision': null,
      'recipe_sha256': null,
      'total': null,
      'available': null,
      'failed': null,
    };
    return AssetPrepareStatus.fromWire(wire);
  }

  @override
  Future<AssetPrepareJobRef> startAssetPreparation({
    AssetPrepareScope scope = AssetPrepareScope.full,
  }) {
    starts += 1;
    return super.startAssetPreparation(scope: scope);
  }
}

Future<void> _pumpFor(WidgetTester tester, Duration total) async {
  final end = DateTime.now().add(total);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
}

Future<bool> _pumpUntil(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 120; attempt++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (finder.evaluate().isNotEmpty) return true;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
  return false;
}

void main() {
  test('rule: only a stale screen-art generation beside a usable cache', () {
    for (final cache in [null, ...AssetCacheState.values]) {
      for (final ui in [null, ...AssetUiImagesState.values]) {
        final expected =
            cache != null &&
            !firstRunImagesOnlyCacheStates.contains(cache) &&
            ui == AssetUiImagesState.stale;
        expect(
          firstRunUiImagesOnlyStale(cache: cache, uiImages: ui),
          expected,
          reason: '$cache $ui',
        );
        expect(
          decideFirstRun(
            launch: FirstRunLaunch.auto,
            hasAccount: true,
            cache: cache,
            uiImages: ui,
          ),
          (cache != null && firstRunImagesOnlyCacheStates.contains(cache)) ||
                  expected
              ? FirstRunEntry.imagesOnly
              : null,
          reason: '$cache $ui',
        );
        expect(
          decideFirstRun(
            launch: FirstRunLaunch.auto,
            hasAccount: false,
            cache: cache,
            uiImages: ui,
          ),
          FirstRunEntry.full,
        );
        expect(
          decideFirstRun(
            launch: FirstRunLaunch.off,
            hasAccount: true,
            cache: cache,
            uiImages: ui,
          ),
          isNull,
        );
      }
    }
  });

  testWidgets('app start: stale screen art opens ②만 and prepares once', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = _UiImagesService(AssetUiImagesState.stale);
    addTearDown(service.dispose);

    await tester.pumpWidget(
      BAPlannerApp(
        service: service,
        showTitle: true,
        firstRun: FirstRunLaunch.auto,
      ),
    );
    expect(
      await _pumpUntil(
        tester,
        find.byKey(const ValueKey('first-run-images-only')),
      ),
      isTrue,
    );
    final title = find.descendant(
      of: find.byKey(const ValueKey('first-run-title')),
      matching: find.byType(Text),
      matchRoot: true,
    );
    expect(tester.widget<Text>(title.first).data, firstRunUiRefreshTitle);
    // Mock 작업은 20 ms 단계라 여기서 이미 끝났을 수 있다 — 시작 횟수만 본다.
    await tester.pump(_step * 2);
    expect(service.starts, 1);

    await _pumpFor(tester, _jobDone);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('first-run-images-only')), findsNothing);
    expect(service.starts, 1);
    expect(service.assetPreparationMock.busy, isFalse);
  });

  // ready · partial은 세대 · 수가 있어야 하는 상태라 이 가짜 status로 만들지 않는다(규칙 시험이 본다).
  for (final state in [
    AssetUiImagesState.missing,
    AssetUiImagesState.invalid,
    AssetUiImagesState.unknown,
  ]) {
    testWidgets('app start: ${state.wireName} screen art does not open ②', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = _UiImagesService(state);
      addTearDown(service.dispose);
      await tester.pumpWidget(
        BAPlannerApp(
          service: service,
          showTitle: true,
          firstRun: FirstRunLaunch.auto,
        ),
      );
      await _pumpFor(tester, const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('first-run-images-only')), findsNothing);
      expect(service.starts, 0);
    });
  }
}
