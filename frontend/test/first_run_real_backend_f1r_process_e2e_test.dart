// F1R: 실제 앱이 실제 Python 백엔드로 처음 시작할 때 사용자가 보는 길을 `main.dart`와 같은 조합으로 한 번에 본다 —
// 연결을 먼저 시작하고(기다리지 않음) `BAPlannerApp(showTitle: true, firstRun: 규칙대로, tutorial: true,
// firstMigrationNotice: 켬)`을 띄운다. 세 경우:
// (a) 새 설치(계정 · 옛 자료 없음): 타이틀 → 첫 실행 ① → (게임 폴더 없이) 건너뛰기 → ③(②는 건너뜀) → 튜토리얼 첫 대사 →
//     그만두기 → 첫 계정 홈. MN1 없음(F1R2, 사용자 결정 2026-10-27: ① 건너뛰기 → ③).
// (b) 옛 v7 자료가 있는 PC: 이관 진행 덮개 → 정상 전환 → MN1 안내 1회 → 확인 → 타이틀(계정 있음). 다시 시작하면 안내 없음.
// (c) 계정 있음 + 그림 준비 필요: ②만.
//
// 격리(PX2 · X3BD와 같은 원칙): 백엔드는 사용자 폴더 덮어쓰기(BA_PLANNER_USER_DIR · BA_PLANNER_STORAGE_ROOT)를 빈 값으로
// 받아 실제 앱처럼 `%LOCALAPPDATA%\BA Planner\v7`을 스스로 고르고(옛 자료가 있으면 이관하고), LOCALAPPDATA는 시험이 만든
// 시스템 임시 폴더 아래 합성 폴더다. v6은 없는 경로, 게임 자동 탐색은 끈다. 게임 폴더는 임시 폴더의 합성 가짜 BA 폴더(CCDB
// 머리 + BundleRevision 셋 — `asset_preparation_process_e2e_test`와 같음)뿐이다((c)가 합성 폴더를 미리 지정해 cache missing을
// 만든다. (a)는 없는 폴더 · BA 아닌 폴더 거절을 본 뒤 폴더 없이 ①을 건너뛴다).
// 실제 사용자 폴더 · 게임 폴더는 열지 않는다 — 시작 검사 [_requireSyntheticRoot]가 막고, MN1 안내도 같은 합성 환경 맵으로
// 만든다(`Platform.environment`를 읽지 않음).
//
// 실제 프로세스 입출력은 가짜 시간 밖에서 온다: [_settle]이 짧은 실제 대기(`runAsync`)와 프레임(`pump`)을 번갈아 돌리고,
// 프레임마다 [_Layers]가 타이틀 위 층(첫 실행 모달 · MN1 안내 · 이관/시작 차단 덮개)이 겹치지 않는지와 나온 순서를 적는다.
// fe_gate는 이 파일을 process 시험으로 나눈다(`ProcessAppService`, 한 파일씩 직렬).
import 'dart:async';
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/first_migration_notice.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/ui/first_run/asset_preparation_controller.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_modal.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_flow.dart';
import 'package:ba_planner_v7/ui/tutorial/tutorial_script.dart';
import 'package:ba_planner_v7/ui/tutorial_host/tutorial_session.dart';
import 'package:ba_planner_v7/ui/widgets/account_section_cluster.dart'
    show titleAccountReloadText;
import 'package:ba_planner_v7/ui/widgets/empty_backend_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_env.dart';

const _viewport = Size(1280, 720);
const _step = Duration(milliseconds: 25);

String _join(List<String> parts) => parts.join(Platform.pathSeparator);

String _normalize(String value) {
  final absolute = File(value).absolute.path.replaceAll('/', r'\');
  return Platform.isWindows ? absolute.toLowerCase() : absolute;
}

bool _inside(String path, String root) =>
    _normalize(path).startsWith('${_normalize(root)}${Platform.pathSeparator}');

/// 이 시험의 시작 검사: LOCALAPPDATA는 시스템 임시 폴더 안, 사용자 폴더 덮어쓰기는 빈 값(실제 앱처럼 기본 경로 · 이관)이거나
/// 그 합성 LOCALAPPDATA 안(옛 자료 만들기), 게임 자동 탐색 끔, 어떤 값도 실제 사용자 폴더를 가리키지 않음.
void _requireSyntheticRoot(BackendProcessConfig config) {
  final environment = config.environment;
  final local = environment['LOCALAPPDATA'] ?? '';
  final problems = [
    for (final problem in backendIsolationProblems(environment))
      if (!problem.endsWith(' 없음')) problem,
    if (!_inside(local, Directory.systemTemp.path)) 'LOCALAPPDATA가 시스템 임시 폴더 밖',
    for (final key in const ['BA_PLANNER_USER_DIR', 'BA_PLANNER_STORAGE_ROOT'])
      if (!environment.containsKey(key))
        '$key를 직접 주어야 함(부모 환경 값을 물려받지 않게)'
      else if (environment[key]!.isNotEmpty &&
          !_inside(environment[key]!, local))
        '$key가 합성 LOCALAPPDATA 밖',
    if (environment['BA_PLANNER_DISABLE_GAME_DISCOVERY'] != '1')
      '게임 자동 탐색이 켜져 있음',
  ];
  if (problems.isEmpty) return;
  final message = 'F1R 격리 실패: ${problems.join('; ')}';
  backendIsolationViolations.add(message);
  throw StateError(message);
}

/// 시험 하나의 합성 PC: 임시 폴더 아래 `localappdata`(= %LOCALAPPDATA%)와 가짜 게임 폴더.
class _Sandbox {
  _Sandbox._(this.root, this.local);

  static _Sandbox create(String label) {
    final root = Directory.systemTemp.createTempSync('ba_planner_f1r_$label');
    final local = Directory(_join([root.path, 'localappdata']))..createSync();
    return _Sandbox._(root, local.path);
  }

  final Directory root;
  final String local;

  String get legacyRoot => _join([local, 'BA Planner']);
  String get userRoot => _join([legacyRoot, 'v7']);

  /// 실제 앱(`main.dart`)처럼 덮어쓰기 없는 환경.
  Map<String, String> get appEnvironment => {
    'BA_PLANNER_USER_DIR': '',
    'BA_PLANNER_STORAGE_ROOT': '',
    'BA_PLANNER_V6_DIR': _join([root.path, 'no-v6']),
    'LOCALAPPDATA': local,
    'BA_PLANNER_DISABLE_GAME_DISCOVERY': '1',
  };

  /// 이관 전 옛 v7 배치(사용자 폴더 = `%LOCALAPPDATA%\BA Planner` 자체)로 자료를 만들 때.
  Map<String, String> get legacyEnvironment => {
    ...appEnvironment,
    'BA_PLANNER_USER_DIR': legacyRoot,
    'BA_PLANNER_STORAGE_ROOT': _join([legacyRoot, 'repository']),
  };

  /// 합성 가짜 BA 폴더(내용 없는 catalog 머리 + 같은 BundleRevision 셋). 실제 게임 파일이 아니다.
  String fakeGame() {
    final game = _join([root.path, 'ba_fake_game']);
    final resource = _join([
      game,
      'BlueArchive_Data',
      'StreamingAssets',
      'PUB',
      'Resource',
    ]);
    final catalog = File(
      _join([resource, 'Catalog', 'Windows', 'catalog_Windows.bytes']),
    );
    if (!catalog.existsSync()) {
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
    }
    return game;
  }

  /// 백엔드가 막 끝나 잠금이 남으면 잠시 기다려 다시 지운다.
  Future<void> dispose() async {
    for (var attempt = 0; attempt < 20; attempt++) {
      if (!root.existsSync()) return;
      try {
        await root.delete(recursive: true);
        return;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  }
}

BackendProcessConfig _config(Map<String, String> environment) =>
    BackendProcessConfig.resolve(
      backendDirectory: _join([Directory.current.parent.path, 'backend']),
      environment: environment,
    );

/// 화면 없이 백엔드 하나를 띄워 계정(과 게임 폴더)을 만들어 둔다 — 실제 시간에서 부른다.
Future<void> _seed(
  Map<String, String> environment, {
  required String account,
  String? gameDir,
}) async {
  // 시험 준비 단계라 요청 제한만 넉넉히 둔다(다른 시험과 겹친 PC 부하에서 첫 계정 만들기가 10초를 넘은 적이 있다).
  // 앱 실행([_launch])은 제품 기본값 그대로다.
  final config = _config(environment);
  final service = ProcessAppService(
    PlanningProtocolClient(
      () => startBackendProcess(config),
      waitForStartupProbe: true,
      defaultTimeout: const Duration(seconds: 60),
    ),
  );
  try {
    await service.reconnect();
    expect(service.state.value.connection, BackendConnection.connected);
    final clock = Stopwatch()..start();
    final created = await service.createProfile(account, 'f1r-seed-$account');
    final createdAt = clock.elapsed;
    await service.loadRepositoryState(created.id);
    _log(
      'seed "$account": create ${createdAt.inMilliseconds}ms, '
      'state ${(clock.elapsed - createdAt).inMilliseconds}ms',
    );
    if (gameDir != null) {
      final status = await service.setAssetGameDir(gameDir);
      expect(status.gameDir.valid, isTrue);
    }
  } finally {
    await service.dispose();
  }
}

/// 타이틀 위 층을 프레임마다 본다: 동시에 둘 이상이면 겹침, 바뀔 때마다 순서에 적는다.
class _Layers {
  final order = <String>[];
  final overlaps = <String>[];
  final notes = <String>[];
  var _last = '';

  /// 덮개가 처음 보였을 때의 글(기록용).
  String? coverText;

  /// 층이 바뀐 시각 · 타이틀에 계정이 처음 보인 시각(앱 띄운 때부터, 기록용).
  final _clock = Stopwatch()..start();
  final times = <String>[];
  Duration? account;

  static final _title = find.byKey(const ValueKey('title-page'));
  static const _panels = [
    'first-run-game',
    'first-run-game-missing',
    'first-run-images',
    'first-run-images-only',
    'first-run-account',
  ];

  bool get coverSeen => order.any((state) => state.contains('cover'));
  bool get firstRunSeen => order.any((state) => state.contains('first-run'));
  bool get noticeSeen => order.any((state) => state.contains('mn1'));

  static bool firstRunVisible() =>
      _panels.any((key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty);

  static bool noticeVisible() => find
      .byKey(const ValueKey('first-migration-notice'))
      .evaluate()
      .isNotEmpty;

  static bool coverVisible() => find
      .descendant(
        of: _title,
        matching: find.byKey(EmptyBackendOverlay.overlayKey),
      )
      .evaluate()
      .isNotEmpty;

  static String? titleAccount() {
    final label = find.descendant(
      of: _title,
      matching: find.byKey(const ValueKey('title-account-name-label')),
    );
    if (label.evaluate().isEmpty) return null;
    return (label.evaluate().first.widget as Text).data;
  }

  void frame() {
    final layers = [
      if (firstRunVisible()) 'first-run',
      if (noticeVisible()) 'mn1',
      if (coverVisible()) 'cover',
    ];
    final state = layers.isEmpty ? 'none' : layers.join('+');
    if (layers.length > 1) overlaps.add(state);
    // 빈 계정 노출: 덮개(이관 중 · 시작 차단) 아래에서 계정 카드가 보이면 안 된다.
    if (layers.contains('cover') && titleAccount() != null) {
      notes.add('덮개 아래 계정 카드: ${titleAccount()}');
    }
    if (layers.contains('cover')) {
      coverText ??= _shown(find.byKey(EmptyBackendOverlay.overlayKey));
    }
    if (account == null && titleAccount() != null) {
      account = _clock.elapsed;
    }
    if (state != _last) {
      order.add(state);
      times.add(
        '$state@${(_clock.elapsed.inMilliseconds / 1000).toStringAsFixed(1)}s',
      );
      _last = state;
    }
  }
}

/// [done]이 될 때까지 실제 대기와 프레임을 번갈아 돌린다(프레임마다 [layers] 기록).
Future<void> _settle(
  WidgetTester tester,
  _Layers layers,
  String what,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  final clock = Stopwatch()..start();
  while (true) {
    layers.frame();
    if (done()) return;
    if (clock.elapsed > timeout) {
      fail(
        'F1R: "$what"이(가) ${timeout.inSeconds}초 안에 오지 않음(층 시각 ${layers.times}, '
        '타이틀 계정 ${_Layers.titleAccount()}, '
        '오류 ${_shown(find.byKey(const ValueKey('title-error')))}, '
        '주 버튼 ${_shown(find.byKey(const ValueKey('title-primary-action')))}, '
        '백엔드 lifecycle ${_launched?.diagnostics.value.lifecycle}, '
        'stderr ${_launched?.diagnostics.value.stderr})',
      );
    }
    await tester.runAsync(() => Future<void>.delayed(_step));
    await tester.pump(_step);
  }
}

/// [duration] 동안 프레임을 돌리며 층만 기록한다(뜨지 말아야 할 것이 늦게라도 뜨는지 본다).
Future<void> _watch(
  WidgetTester tester,
  _Layers layers,
  Duration duration,
) async {
  final clock = Stopwatch()..start();
  await _settle(
    tester,
    layers,
    '관찰',
    () => clock.elapsed >= duration,
    timeout: duration + const Duration(seconds: 30),
  );
}

/// 타이틀 계정 읽기가 실패했다(F1R 발견 1: 새 백엔드 프로세스의 첫 무거운 저장소 요청이 PC 부하에 따라 10초 넘게 걸린다).
/// F1R2부터 첫 읽기는 30초 제한 + 시간 초과 때 자동 재시도 1회라 여기까지 오는 일은 드물다 — 오면 한국어 다시 읽기 띠와
/// 주 버튼 '다시 읽기'만 보인다(영어 원문 없음).
bool _accountTimedOut() =>
    _shown(find.byKey(const ValueKey('title-error'))) == titleAccountReloadText;

/// [_settle]과 같지만, 계정 읽기가 시간 제한에 걸리면 사용자처럼 주 버튼으로 다시 읽고 이어 기다린다(그 사실을 [_log]에
/// 남긴다). 시간 초과 상태에서는 첫 실행 모달 · MN1 안내가 열리지 않아야 한다.
Future<void> _settleOrReload(
  WidgetTester tester,
  _Layers layers,
  String what,
  bool Function() done, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  for (var reload = 1; ; reload++) {
    await _settle(
      tester,
      layers,
      what,
      () => done() || _accountTimedOut(),
      timeout: timeout,
    );
    if (done()) return;
    expect(reload, lessThanOrEqualTo(3), reason: '$what: 다시 읽어도 계속 시간 초과');
    expect(_Layers.firstRunVisible(), isFalse);
    expect(_Layers.noticeVisible(), isFalse);
    _log(
      'FINDING $what: account load timed out -> primary reload $reload '
      '(error: ${_shown(find.byKey(const ValueKey('title-error')))}; '
      'primary: ${_shown(find.byKey(const ValueKey('title-primary-action')))})',
    );
    await tester.tap(find.byKey(const ValueKey('title-primary-action')));
    await tester.pump();
  }
}

Future<void> _connect(AppService service) async {
  try {
    await service.reconnect();
  } catch (_) {
    // main.dart와 같다: 시작 실패는 화면(덮개 · 오류)이 보인다.
  }
}

/// 지금 띄운 앱의 서비스(시간 초과 때 백엔드 진단을 남긴다).
ProcessAppService? _launched;

/// `main.dart`와 같은 조합으로 앱을 띄운다(실제 백엔드 + 규칙대로 첫 실행 + 튜토리얼 + 첫 이관 안내).
Future<ProcessAppService> _launch(WidgetTester tester, _Sandbox sandbox) async {
  final environment = sandbox.appEnvironment;
  final service = ProcessAppService.fromConfig(_config(environment));
  _launched = service;
  await tester.runAsync(() async => unawaited(_connect(service)));
  await tester.pumpWidget(
    BAPlannerApp(
      service: service,
      showTitle: true,
      firstRun: FirstRunLaunch.fromDefine(''),
      tutorial: true,
      firstMigrationNotice: FirstMigrationNotice.fromEnvironment(environment),
    ),
  );
  return service;
}

/// 앱을 내리고(타이머 · 리스너 정리) 백엔드를 끝낸다.
Future<void> _close(WidgetTester tester, ProcessAppService service) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 1));
  await tester.runAsync(() => service.dispose());
}

void _setUp(WidgetTester tester) {
  tester.view.physicalSize = _viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // 대사 띠 · 도는 표시의 반복 움직임을 멈춘다(튜토리얼 시험과 같음).
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  final previousCheck = debugBackendStartCheck;
  debugBackendStartCheck = _requireSyntheticRoot;
  addTearDown(() => debugBackendStartCheck = previousCheck);
}

Finder _field(String key) => find.descendant(
  of: find.byKey(ValueKey(key)),
  matching: find.byType(EditableText),
);

bool _has(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;

Finder _rich(String text) => find.textContaining(text, findRichText: true);

/// [root] 아래 보이는 글(기록용, 위에서 아래 순서).
String _shown(Finder root) => find
    .descendant(of: root, matching: find.byType(RichText))
    .evaluate()
    .map((element) => (element.widget as RichText).text.toPlainText().trim())
    .where((text) => text.isNotEmpty)
    .join(' | ');

String _panel(String key) => _shown(find.byKey(ValueKey(key)));

/// 떠 있는 첫 실행 패널의 준비 상태.
AssetPreparationViewState _preparation(WidgetTester tester) =>
    tester.widget<FirstRunPanel>(find.byType(FirstRunPanel)).preparation.value;

/// 이번에 시작한 준비가 끝났다(결과가 있고 요청 · 작업이 없음).
bool _prepared(WidgetTester tester) {
  final value = _preparation(tester);
  return value.lastResult != null && !value.busy;
}

TutorialSession _session(WidgetTester tester) =>
    TutorialHostScope.sessionOf(tester.element(find.byType(Navigator).first))!;

/// 결과 기록(종료 기록 표용).
void _log(String line) {
  // ignore: avoid_print
  print('F1R $line');
}

void main() {
  testWidgets(
    '(a) fresh install: title, first run 1 skip to 3 (no game folder), tutorial first line, quit, home',
    (tester) async {
      _setUp(tester);
      final sandbox = _Sandbox.create('a');
      final layers = _Layers();
      final service = await _launch(tester, sandbox);
      try {
        // 타이틀 → ①(자동 탐색 끔 → 찾지 못함).
        await _settle(
          tester,
          layers,
          '① 게임 폴더',
          () => _has('first-run-game-missing'),
        );
        expect(find.text(firstRunTitle), findsWidgets);
        expect(_has('first-run-step-game'), isTrue);
        expect(_has('first-run-step-images'), isTrue);
        expect(_has('first-run-step-account'), isTrue);
        expect(_has('first-run-game-reason-game_dir_not_found'), isTrue);
        expect(
          _rich(firstRunGameDirLead(AssetGameDirReason.gameDirNotFound)),
          findsOneWidget,
        );
        expect(_has('first-run-game-other'), isTrue);
        expect(_has('first-run-game-pick'), isTrue);
        expect(_has('first-run-skip'), isTrue);
        // F1R2: 타이틀 첫 실행 ①의 건너뛰기는 ③으로 간다는 안내.
        expect(find.text(firstRunGameSkipNote), findsOneWidget);
        _log('a1 title -> first-run game-missing, chip game_dir_not_found');
        _log('a1 text: ${_panel('first-run-game-missing')}');

        // 빈 입력으로 다음: 넘어가지 않는다(경로를 넣어야 켜짐).
        await tester.tap(find.byKey(const ValueKey('first-run-next')));
        await _watch(tester, layers, const Duration(milliseconds: 300));
        expect(_has('first-run-game-missing'), isTrue);

        // 없는 폴더 지정 → 거절 · 이유 칩 그대로 · ①에 남음.
        final missing = _join([sandbox.root.path, 'does-not-exist']);
        await tester.enterText(_field('first-run-game-other'), missing);
        await tester.tap(find.byKey(const ValueKey('first-run-next')));
        await _watch(tester, layers, const Duration(seconds: 2));
        expect(_has('first-run-game-missing'), isTrue);
        expect(_has('first-run-game-reason-game_dir_not_found'), isTrue);
        expect(_has('first-run-images'), isFalse);

        // BA가 아닌 폴더 → 다른 이유 코드 문구(실제 백엔드 이유 코드 → 칩 · 설명).
        final notGame = Directory(_join([sandbox.root.path, 'not-a-game']))
          ..createSync();
        await tester.enterText(_field('first-run-game-other'), notGame.path);
        await tester.tap(find.byKey(const ValueKey('first-run-next')));
        await _settle(
          tester,
          layers,
          '① not_blue_archive',
          () => _has('first-run-game-reason-not_blue_archive'),
        );
        expect(
          _rich(firstRunGameDirLead(AssetGameDirReason.notBlueArchive)),
          findsOneWidget,
        );
        expect(_has('first-run-game-missing'), isTrue);
        _log(
          'a2 missing folder -> stays on 1; not-a-game -> chip not_blue_archive',
        );
        _log('a2 text: ${_panel('first-run-game-missing')}');

        // F1R2: 폴더 없이 건너뛰기 → ③ 계정 만들기(②는 건너뜀 — 준비를 시작하지 않는다).
        await tester.tap(find.byKey(const ValueKey('first-run-skip')));
        await _settle(tester, layers, '③ 계정', () => _has('first-run-account'));
        expect(_has('first-run-images'), isFalse);
        expect(_has('first-run-step-images-skipped'), isTrue);
        final skippedPreparation = _preparation(tester);
        expect(skippedPreparation.busy, isFalse);
        expect(skippedPreparation.lastResult, isNull);
        expect(skippedPreparation.folderValid, isFalse);
        _log('a3 skip on 1 (no game folder) -> 3, stepper 2 skipped, no job');
        final name = tester.widget<EditableText>(
          _field('first-run-account-name'),
        );
        expect(name.controller.text, firstRunDefaultAccountName);
        expect(find.text('만들고 튜토리얼 시작'), findsOneWidget);
        _log('a4 text: ${_panel('first-run-account')}');

        // 만들고 튜토리얼 시작 → 모달 닫힘 → 튜토리얼 첫 대사.
        await tester.tap(find.byKey(const ValueKey('first-run-account-start')));
        await _settle(
          tester,
          layers,
          '튜토리얼 첫 대사',
          () => _has('plana-dialogue-text'),
        );
        expect(_Layers.firstRunVisible(), isFalse);
        final session = _session(tester);
        expect(session.status, TutorialSessionStatus.running);
        expect(session.practice, isNotNull);
        expect(session.flow?.phase, TutorialPhase.dialogue);
        _log('a4 account "$firstRunDefaultAccountName" -> tutorial dialogue');
        _log('a4 dialogue: ${_panel('plana-dialogue')}');

        // 그만두기 → 확인 판 → 그만두기 → 작별 대사 → 첫 계정 홈.
        await tester.tap(find.byKey(const ValueKey('plana-dialogue-quit')));
        await tester.pump();
        expect(_has('tutorial-quit-panel'), isTrue);
        expect(
          find.text(
            '그만두면 임시 계정을 지우고 '
            '${TutorialCopy.accountDestination(firstRunDefaultAccountName)} 돌아갑니다.',
          ),
          findsOneWidget,
        );
        _log('a5 quit panel: ${_panel('tutorial-quit-panel')}');
        await tester.tap(find.byKey(const ValueKey('tutorial-quit-confirm')));
        await tester.pump();
        await _settle(tester, layers, '그만두기 끝', () {
          final flow = session.flow;
          if (flow != null && flow.phase == TutorialPhase.quitDialogue) {
            flow.advanceLine();
          }
          return session.status == TutorialSessionStatus.idle &&
              find
                  .textContaining('현재 프로필 · $firstRunDefaultAccountName')
                  .evaluate()
                  .isNotEmpty;
        });
        expect(session.practice, isNull);
        final profiles = await tester.runAsync(service.listProfiles);
        expect(profiles!.map((profile) => profile.displayName), [
          firstRunDefaultAccountName,
        ]);
        expect(profiles.single.selected, isTrue);
        expect(profiles.single.isPractice, isFalse);
        _log(
          'a5 quit -> home "현재 프로필 · $firstRunDefaultAccountName", practice deleted',
        );

        // 첫 이관 안내는 뜨지 않는다(옛 자료 없음), 겹침 없음.
        await _watch(tester, layers, const Duration(seconds: 1));
        _log('a times ${layers.times} account@${layers.account}');
        expect(layers.noticeSeen, isFalse);
        expect(layers.coverSeen, isFalse);
        expect(layers.overlaps, isEmpty);
        expect(layers.notes, isEmpty);
        expect(
          File(
            _join([sandbox.userRoot, ...firstMigrationSeenMarker]),
          ).existsSync(),
          isFalse,
        );
        _log('a layers ${layers.order}');
      } finally {
        await _close(tester, service);
        await tester.runAsync(sandbox.dispose);
      }
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 6)),
  );

  testWidgets(
    '(b) legacy data: migration cover, notice once, title by rule, no notice again',
    (tester) async {
      _setUp(tester);
      final sandbox = _Sandbox.create('b');
      const account = '옛 계정';
      try {
        // 옛 v7 배치로 계정을 만들고, 이관 진행이 보이게 합성 파일을 더한다(64MiB).
        await tester.runAsync(
          () => _seed(sandbox.legacyEnvironment, account: account),
        );
        final bulk = Directory(
          _join([sandbox.legacyRoot, 'assets', 'opaque-synthetic']),
        )..createSync(recursive: true);
        for (var index = 0; index < 64; index++) {
          File(
            _join([bulk.path, 'opaque-$index.bin']),
          ).writeAsBytesSync(List<int>.filled(1024 * 1024, index));
        }
        expect(Directory(sandbox.userRoot).existsSync(), isFalse);
        final legacyBefore = _legacyTree(sandbox.legacyRoot);

        // 첫 시작: 이관 덮개 → 정상 전환 → 계정 → MN1 안내.
        final layers = _Layers();
        var service = await _launch(tester, sandbox);
        try {
          await _settleOrReload(
            tester,
            layers,
            '이관 뒤 MN1 안내',
            () => _Layers.noticeVisible(),
            timeout: const Duration(minutes: 3),
          );
          expect(layers.coverSeen, isTrue, reason: '이관 진행 덮개가 보여야 함');
          expect(_Layers.titleAccount(), account);
          expect(layers.firstRunSeen, isFalse, reason: '계정 있음 · 준비 상태 unknown');
          for (final line in firstMigrationNoticeLines) {
            expect(find.text(line), findsOneWidget);
          }
          expect(_has('first-migration-notice-confirm'), isTrue);
          _log('b1 migration cover -> title "$account" -> MN1 notice');
          _log('b1 times ${layers.times} account@${layers.account}');
          _log('b1 cover: ${layers.coverText}');
          _log('b1 notice: ${_panel('first-migration-notice')}');

          await tester.tap(
            find.byKey(const ValueKey('first-migration-notice-confirm')),
          );
          await tester.pump();
          await _watch(tester, layers, const Duration(seconds: 2));
          expect(_Layers.noticeVisible(), isFalse);
          expect(_Layers.firstRunVisible(), isFalse);
          expect(_Layers.titleAccount(), account);
          expect(
            File(
              _join([sandbox.userRoot, ...firstMigrationSeenMarker]),
            ).existsSync(),
            isTrue,
          );
          expect(layers.overlaps, isEmpty);
          expect(layers.notes, isEmpty);
          expect(layers.order.first, anyOf('none', 'cover'));
          expect(
            layers.order.where((state) => state != 'none').toList(),
            ['cover', 'mn1'],
            reason: '덮개 → 안내 순서, 한 번씩',
          );
          _log(
            'b2 confirm -> marker written, title stays; layers ${layers.order}',
          );
        } finally {
          await _close(tester, service);
        }

        // 원본은 그대로(이관은 복사), 남은 staging 없음.
        expect(_legacyTree(sandbox.legacyRoot), legacyBefore);
        expect(
          Directory(sandbox.legacyRoot).listSync().where(
            (entity) => entity.path.contains('.v7-migration-'),
          ),
          isEmpty,
        );

        // 다시 시작: 덮개 · 안내 · 첫 실행 없음, 계정 그대로.
        final again = _Layers();
        service = await _launch(tester, sandbox);
        try {
          await _settleOrReload(
            tester,
            again,
            '다시 시작 계정',
            () => _Layers.titleAccount() == account,
          );
          await _watch(tester, again, const Duration(seconds: 3));
          expect(again.noticeSeen, isFalse);
          expect(again.firstRunSeen, isFalse);
          expect(again.coverSeen, isFalse);
          _log(
            'b3 restart -> title "$account", no notice; layers ${again.order}',
          );
        } finally {
          await _close(tester, service);
        }
      } finally {
        await tester.runAsync(sandbox.dispose);
      }
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );

  testWidgets(
    '(c) account exists + images needed: only step 2, skip to title',
    (tester) async {
      _setUp(tester);
      final sandbox = _Sandbox.create('c');
      const account = '메인 계정';
      try {
        // 실제 앱 배치(v7)에 계정과 합성 가짜 BA 폴더 지정을 만들어 둔다 → cache missing.
        await tester.runAsync(
          () => _seed(
            sandbox.appEnvironment,
            account: account,
            gameDir: sandbox.fakeGame(),
          ),
        );
        final layers = _Layers();
        final service = await _launch(tester, sandbox);
        try {
          await _settleOrReload(
            tester,
            layers,
            '②만',
            () => _has('first-run-images-only'),
          );
          expect(_Layers.titleAccount(), account);
          expect(_has('first-run-step-images'), isTrue);
          expect(_has('first-run-step-game'), isFalse);
          expect(_has('first-run-step-account'), isFalse);
          expect(find.text(firstRunTitle), findsWidgets);
          expect(_has('first-run-skip'), isTrue);
          _log('c1 title "$account" -> images-only (stepper: images)');
          _log('c1 text: ${_panel('first-run-images-only')}');
          // 첫 프레임: 자동 시작(프레임 뒤)보다 먼저 그려져 '다시 시도'가 한 프레임 보일 수 있다(발견 사항 기록용).
          _log(
            'c1 first frame retry visible: ${_has('first-run-images-retry')}',
          );

          // 자동 시작 → 끝(합성 폴더라 실패 → 다시 시도 · 건너뛰기, 성공이면 스스로 닫힘).
          await _settle(
            tester,
            layers,
            '②만 끝',
            () => !_has('first-run-images-only') || _prepared(tester),
            timeout: const Duration(seconds: 120),
          );
          // R-19-FIRST-RUN-UI: 1.0은 스캐너 필수 인식 자료 줄을 보인다(합성 폴더라 '준비 안 됨' 등 상태 줄).
          expect(_has('first-run-native-line'), isTrue);
          final stillOpen = _has('first-run-images-only');
          if (stillOpen) _log('c2 text: ${_panel('first-run-images-only')}');
          _log(
            'c2 auto start -> ${stillOpen ? 'failed: retry + skip' : 'closed itself'}',
          );
          if (stillOpen) {
            await tester.tap(find.byKey(const ValueKey('first-run-skip')));
            await _settle(
              tester,
              layers,
              '건너뛰기 뒤 타이틀',
              () => !_Layers.firstRunVisible(),
            );
          }
          await _watch(tester, layers, const Duration(seconds: 1));
          expect(_Layers.titleAccount(), account);
          expect(layers.noticeSeen, isFalse);
          expect(layers.coverSeen, isFalse);
          expect(layers.overlaps, isEmpty);
          expect(layers.order.where((state) => state != 'none').toList(), [
            'first-run',
          ]);
          _log('c3 skip -> title "$account"; layers ${layers.order}');
        } finally {
          await _close(tester, service);
        }
      } finally {
        await tester.runAsync(sandbox.dispose);
      }
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 6)),
  );
}

/// 이관 대상 옛 폴더 4개(`firstMigrationLegacyFolders`) 아래 파일 경로 → 크기(옛 자료 보존 비교).
Map<String, int> _legacyTree(String root) {
  final result = <String, int>{};
  final base = Directory(root);
  for (final entity in base.listSync(recursive: true)) {
    if (entity is! File) continue;
    final relative = entity.path.substring(base.path.length + 1);
    final top = relative.split(Platform.pathSeparator).first;
    if (!firstMigrationLegacyFolders.contains(top)) continue;
    result[relative] = entity.lengthSync();
  }
  return result;
}
