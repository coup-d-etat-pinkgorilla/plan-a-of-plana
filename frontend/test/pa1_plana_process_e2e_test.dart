// PA1 process E2E (R-44 개정 후보, OW-K 격리 2026-11-26): 실제 Python 백엔드(`core.backend_process`)에
// `assets.prepare.start {"scope":"plana"}`를 보낸다(PX2 격리).
//
// - 사용자 폴더 · 저장소 · 인식 캐시 · `LOCALAPPDATA`는 임시 폴더, 게임 자동 탐색은 끈다([IsolatedBackendEnv]). 게임 폴더는 임시
//   폴더의 합성 가짜 BA 폴더(CCDB 머리 + BundleRevision 셋)다 — 실제 게임 파일 0, NP0035 원천 없음.
// - R-44: 구운 묶음은 싣지 않고 준비가 설치본에서 만든다. 그래서 status에는 늘 `plana`가 있다(missing · assets_not_prepared ·
//   검증된 pin). 프라나 범위 start는 받아들여지고, 원천이 없으므로 failed(`plana_assets_missing`)로 끝나며 공유 실행 권한을
//   푼다. `plana.assets.status`는 그림 없음(대사만)이다.
// - 앱 동작: 기본 인식 준비가 안 끝났으므로 자동 판단은 `base_not_ready`로 시작하지 않고, 기록 파일을 만들지 않는다.
import 'dart:async';
import 'dart:io';

import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/ui/plana_auto/plana_auto_controller.dart';
import 'package:ba_planner_v7/ui/plana_auto/plana_auto_record.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

String _join(List<String> parts) => parts.join(Platform.pathSeparator);

/// 합성 가짜 BA 폴더(내용 없는 catalog 머리 + 같은 BundleRevision 셋). 실제 게임 파일이 아니다.
Directory _fakeGame(Directory root) {
  final game = Directory(_join([root.path, 'ba_fake_game']));
  final resource = _join([
    game.path,
    'BlueArchive_Data',
    'StreamingAssets',
    'PUB',
    'Resource',
  ]);
  final catalog = File(
    _join([resource, 'Catalog', 'Windows', 'catalog_Windows.bytes']),
  );
  catalog.parent.createSync(recursive: true);
  catalog.writeAsBytesSync([
    0x43,
    0x43,
    0x44,
    0x42,
    0x01,
    ...'synthetic'.codeUnits,
  ]);
  for (final section in ['Catalog', 'Preload', 'GameData']) {
    final revision = File(_join([resource, section, 'BundleRevision']));
    revision.parent.createSync(recursive: true);
    revision.writeAsStringSync('123');
  }
  return game;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real backend: scope plana without an installed source ends failed; dialogue only; auto stays quiet',
    () async {
      final env = IsolatedBackendEnv.create(label: 'pa1');
      final cache = _join([env.user.path, 'recognition-assets']);
      final environment = {
        ...env.environment,
        'BA_PLANNER_EXTRACTED_ASSET_DIR': cache,
      };
      expect(backendIsolationProblems(environment), isEmpty);
      final game = _fakeGame(env.root);
      final config = BackendProcessConfig.resolve(
        backendDirectory:
            '${Directory.current.parent.path}${Platform.pathSeparator}backend',
        environment: environment,
      );
      final service = ProcessAppService(
        PlanningProtocolClient(
          () => startBackendProcess(config),
          defaultTimeout: const Duration(seconds: 30),
          waitForStartupProbe: true,
        ),
      );
      final events = <AssetPrepareEvent>[];
      final terminal = Completer<AssetPrepareEvent>();
      final subscription = service.assetPrepareEvents.listen((event) {
        events.add(event);
        if (event.isTerminal && !terminal.isCompleted) terminal.complete(event);
      });
      final record = PlanaAutoAttemptFile.resolve(environment)!;
      final logs = <String>[];
      PlanaAutoController? controller;
      try {
        await service.reconnect();
        final user = await service.setAssetGameDir(game.path);
        expect(user.gameDir.valid, isTrue);
        final plana = user.plana;
        expect(plana, isNotNull, reason: 'R-44: 프라나 서비스는 늘 켜져 있다');
        expect(plana!.state, AssetPlanaState.missing);
        expect(plana.reason, 'assets_not_prepared');
        expect(plana.sourcePinId, isNotNull, reason: '검증된 pin은 코드 상수');

        // 1) 프라나 범위 start: 받아들여지고, 원천이 없어 failed로 끝난다 — 전체 준비로 바뀌지 않는다.
        await service.startAssetPreparation(scope: AssetPrepareScope.plana);
        final done = await terminal.future.timeout(const Duration(minutes: 1));
        expect(done.job.state, AssetPrepareJobState.failed);
        expect(done.job.reasonCodes, [AssetPrepareReasonCode.planaAssetsMissing]);
        expect(
          events.every((e) => e.job.stage == AssetPrepareStage.plana || e.isTerminal),
          isTrue,
        );
        final after = await service.assetPrepareStatus();
        expect(after.busy, isFalse, reason: '공유 실행 권한 해제');
        expect(after.cache.state, AssetCacheState.missing);
        expect(after.plana?.state, AssetPlanaState.missing);

        // 2) 튜토리얼이 읽는 status: 그림 없음(대사만), 경로 0.
        final figure = await service.planaAssetsStatus();
        expect(figure.ready, isFalse);
        expect(figure.bundle, isNull);
        expect(figure.texture, isNull);

        // 3) 앱 동작: 기본 인식 준비 전이므로 자동 시작 0, 기록 파일 0.
        controller = PlanaAutoController(
          service,
          planaAssets: service,
          appState: service.state,
          scannerEvents: service.scannerEvents,
          store: record,
          log: logs.add,
        );
        await controller.refresh();
        expect(controller.lastSkip, PlanaAutoSkip.baseNotReady);
        expect(logs, contains('PLANA_AUTO skip=base_not_ready'));
        expect(controller.busy, isFalse);
        expect(File(record.path).existsSync(), isFalse);
        for (final line in logs) {
          expect(line, isNot(contains('ba_fake_game')));
        }
      } finally {
        controller?.dispose();
        await subscription.cancel();
        await service.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
