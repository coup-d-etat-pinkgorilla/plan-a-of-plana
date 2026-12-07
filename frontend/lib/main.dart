import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'app/app.dart';
import 'services/app_service.dart';
import 'services/asset_preparation_service.dart';
import 'services/backend_stderr_log.dart';
import 'services/first_migration_notice.dart';
import 'services/game_art_sources.dart';
import 'services/mock_design_review_scenario.dart';
import 'services/process_app_service.dart';
import 'ui/first_run/first_run_rules.dart';
import 'ui/plana/plana_dev_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // FD-183 개발 확인(X2Y): 구운 프라나 자료 폴더를 주면 백엔드 없이 확인 화면만 띄운다(define이 없으면 길이 없다).
  const planaDevDirectory = String.fromEnvironment('BA_PLANNER_PLANA_DEV_DIR');
  // X2Z: v1 자료에는 텍스처가 없어 설치본에서 준비한 PNG 경로를 따로 준다(비면 폴더 안에서 찾는다).
  const planaDevTexture = String.fromEnvironment(
    'BA_PLANNER_PLANA_DEV_TEXTURE',
  );
  if (planaDevDirectory.isNotEmpty) {
    runApp(
      const PlanaDevApp(directory: planaDevDirectory, texture: planaDevTexture),
    );
    return;
  }
  const useRealBackend = bool.fromEnvironment(
    'BA_PLANNER_USE_REAL_BACKEND',
    defaultValue: true,
  );
  const backendDirectory = String.fromEnvironment('BA_PLANNER_BACKEND_DIR');
  const pythonExecutable = String.fromEnvironment('BA_PLANNER_PYTHON');
  // mock 모드에서만 읽는다(mockdemo): 비어 있으면 기본 Mock, `design-review`면 검수 시나리오.
  const mockScenario = String.fromEnvironment('BA_PLANNER_MOCK_SCENARIO');
  // 첫 실행 ①~③(F3b): 비어 있으면 규칙대로, `full`이면 계정이 있어도 ①부터(검수), `off`면 띄우지 않는다.
  const firstRun = String.fromEnvironment('BA_PLANNER_FIRST_RUN');

  final AppService service;
  // R-13 2단계: 앱 그림은 사용자 PC 세대에서만(개발 실행은 저장소 밖 사본을 `BA_PLANNER_DEV_ART_DIR`로 줄 수 있다).
  final GameArtController gameArt;
  if (useRealBackend) {
    final process = ProcessAppService.fromLaunchOptions(
      pythonExecutable: pythonExecutable,
      backendDirectory: backendDirectory,
    );
    service = process;
    final userRoot = gameArtUserRoot(Platform.environment);
    // R-103: 엔진 stderr 끝부분 · 연결 기록을 사용자 폴더 `logs/`에 남긴다(가린 값만).
    if (userRoot != null) {
      BackendStderrLog(userRoot: userRoot, diagnostics: process.diagnostics)
          .start();
    }
    gameArt = GameArtController(
      preparation: service.assetPreparation,
      userRoot: userRoot,
      devDirectory: Platform.environment[gameArtDevDirectoryVariable],
    );
    unawaited(_connect(service).then((_) => gameArt.refresh()));
  } else {
    service = createMockAppService(scenario: mockScenario);
    gameArt = GameArtController(
      devDirectory: Platform.environment[gameArtDevDirectoryVariable],
    );
  }
  runApp(
    BAPlannerApp(
      service: service,
      showTitle: true,
      gameArtController: gameArt,
      firstRun: FirstRunLaunch.fromDefine(firstRun),
      // F3c-3: 첫 실행 ③ · 설정 다시 하기의 튜토리얼과 앱 시작 때 남은 임시 계정 정리.
      tutorial: true,
      // MN1: 첫 이관 안내는 실제 백엔드(이관하는 쪽) 실행에서만. Mock은 이관하지 않는다.
      firstMigrationNotice: useRealBackend
          ? FirstMigrationNotice.fromEnvironment(Platform.environment)
          : null,
    ),
  );
}

Future<void> _connect(AppService service) async {
  try {
    await service.reconnect();
  } catch (error, stackTrace) {
    debugPrint('Failed to start the BA Planner backend: $error');
    debugPrintStack(stackTrace: stackTrace);
  }
}
