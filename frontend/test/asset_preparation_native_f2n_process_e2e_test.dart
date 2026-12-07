// F2N process E2E: 실제 Python 백엔드(`core.backend_process`)로 빈 임시 사용자 · 무이미지 인식 폴더에서 status `native`의
// 모양과 스캐너 선차단(`asset_manifest_invalid`)을 본다(XB wire-trace와 같은 조건).
//
// 실제 게임 설치 폴더 · 사용자 폴더를 열지 않는다:
// - PX2 [IsolatedBackendEnv]: 사용자 폴더 · 저장소 · v6 · `LOCALAPPDATA`를 새 임시 폴더로, 게임 자동 탐색은 끈다.
// - 인식 자료(`BA_PLANNER_RECOGNITION_ASSET_DIR`)는 같은 임시 폴더 아래의 빈 폴더(무이미지 배포 흉내), 추출 캐시
//   (`BA_PLANNER_EXTRACTED_ASSET_DIR`)도 임시 폴더다. 폴더 지정 · `game_dir.set`은 보내지 않는다(자동 탐색이 꺼져 있어
//   게임 폴더 없음 상태 그대로). start는 폴더 없음 거절만 본다(작업 · 추출 0).
import 'dart:io';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/ui/first_run/asset_preparation_controller.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:ba_planner_v7/ui/scan/scan_pick_logic.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

String _join(List<String> parts) => parts.join(Platform.pathSeparator);

Future<Object> _error(Future<Object?> future) async {
  try {
    await future;
  } catch (error) {
    return error;
  }
  fail('expected a backend error');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real backend: empty user, image-free recognition → native shape and scanner pre-block',
    () async {
      final env = IsolatedBackendEnv.create(label: 'f2n_');
      final recognition = Directory(_join([env.root.path, 'no-recognition']))
        ..createSync();
      final cache = _join([env.user.path, 'recognition-assets']);
      final config = BackendProcessConfig.resolve(
        backendDirectory:
            '${Directory.current.parent.path}${Platform.pathSeparator}backend',
        environment: {
          ...env.environment,
          'BA_PLANNER_RECOGNITION_ASSET_DIR': recognition.path,
          'BA_PLANNER_EXTRACTED_ASSET_DIR': cache,
        },
      );
      final service = ProcessAppService(
        PlanningProtocolClient(
          () => startBackendProcess(config),
          defaultTimeout: const Duration(seconds: 30),
          waitForStartupProbe: true,
        ),
      );
      final events = <AssetPrepareEvent>[];
      final subscription = service.assetPrepareEvents.listen(events.add);
      final preparation = AssetPreparationController(
        service,
        appState: service.state,
      );
      final scan = ScanSessionController(service: service);
      try {
        await service.reconnect();

        // 1) status: 엄격 해독(정확 5필드). 게임 폴더 없음 → native는 수 없는 상태(null 그대로), cache와 따로.
        final status = await service.assetPrepareStatus();
        expect(status.gameDir.source, AssetGameDirSource.none);
        expect(status.gameDir.valid, isFalse);
        expect(status.cache.state, AssetCacheState.unknown);
        expect(status.native.state, AssetNativeState.missing);
        expect(status.native.toWire(), {
          'state': 'missing',
          'required': null,
          'available': null,
          'missing': null,
          'generated': null,
        });
        expect(status.native.ready, isFalse);
        expect(
          AssetPrepareStatus.fromWire(status.toWire()).toWire(),
          status.toWire(),
        );

        // 2) 컨트롤러는 native를 보관하고, 1.0 스위치(R-19-FIRST-RUN-UI)는 '준비 안 됨' 줄을 만든다.
        await preparation.refresh();
        expect(preparation.value.native?.state, AssetNativeState.missing);
        expect(preparation.value.nativeReady, isFalse);
        expect(firstRunShowsNative, isTrue);
        expect(
          firstRunNativeLine(preparation.value.native),
          '스캔 필수 인식 자료 준비 안 됨',
        );

        // 3) 스캐너 선차단: 실제 스캐너를 만들기 전에 기존 오류 코드로 막힌다.
        final blocked = await _error(service.listScannerTargets());
        expect(blocked, isA<BackendRemoteException>());
        expect(
          (blocked as BackendRemoteException).code,
          scannerRecognitionAssetsMissingCode,
        );

        // 4) 스캔 탭 판정: 선차단 안내.
        await scan.refreshPreparation();
        expect(scan.recognitionAssetsMissing, isTrue);
        expect(scanStartBlock(scan), ScanStartBlock.recognitionAssets);
        expect(
          scanStartNote(scanStartBlock(scan), scan),
          scanRecognitionAssetsMissingNote,
        );

        // 5) start: 폴더 없음 거절(작업 · 추출 0).
        final rejected = AssetPrepareFailure.fromError(
          await _error(service.startAssetPreparation()),
        );
        expect(rejected?.code, AssetPrepareErrorCode.invalidGameDir);
        expect(rejected?.reason, AssetGameDirReason.gameDirNotFound);
        expect((await service.assetPrepareStatus()).job, isNull);

        expect(events, isEmpty);
        expect(service.state.value.connection, BackendConnection.connected);
        expect(
          Directory(cache).existsSync(),
          isFalse,
          reason: 'no extraction ran',
        );
        expect(recognition.listSync(), isEmpty);
      } finally {
        scan.dispose();
        preparation.dispose();
        await subscription.cancel();
        await service.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
