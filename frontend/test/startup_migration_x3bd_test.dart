// X3BD(contracts/startup-user-data-v1 `user_data_migrating`, XB X3B cf-handoff 2026-10-25, CF 19:40/19:55): 첫 시작 이관이
// 오래 걸려도 앱이 백엔드를 끊지 않고 진행을 보여 준다.
// - strict 해독(4필드 · details 7필드 · 새 실패 reason 3), XB 합성 trace 대조.
// - 시작 probe 500ms 재요청: 진행이 30초 넘게 이어진 뒤 같은 프로세스 정상 전환(가짜 시간 · 가짜 프로세스), 진행 → 안전 실패,
//   개별 요청 무응답 · 프로세스 종료 · 닫기, 잘못된 타입 · 추가 필드 거부, 일반 요청은 다시 보내지 않음.
// - 덮개(셸 · 타이틀) · 진행 표시 규칙(null · verifying) · 빈 계정 · 첫 실행 · MN1 비노출, 설정 · 개발 패널(Mock), 1280×720.
// 실제 백엔드는 띄우지 않는다(실제 백엔드 시험은 startup_migration_x3bd_process_e2e_test.dart — PX2 격리).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/first_migration_notice.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/app_shell.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/pages/settings_page.dart';
import 'package:ba_planner_v7/ui/widgets/development_panel.dart';
import 'package:ba_planner_v7/ui/widgets/empty_backend_overlay.dart';
import 'package:ba_planner_v7/ui/widgets/recovery_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'goldens/golden_harness.dart' show loadGoldenFonts;
import 'planning_protocol_client_test.dart' show FakeBackendProcess;

const _message = '이전 자료를 옮기는 중입니다. 다른 프로그램을 닫지 말고 잠시 기다려 주세요.';
const _failedMessage = '사용자 자료 이관을 완료하지 못했습니다. 기존 자료는 보존되어 있습니다.';
const _probeOk = {'profiles': <Object>[], 'selected_profile_id': null};

Map<String, dynamic> _migrating({
  String phase = 'copying',
  Object? completedFiles = 1,
  Object? totalFiles = 3,
  Object? completedBytes = 1024,
  Object? totalBytes = 4096,
  Object? retryable = true,
  Object? sourceKept = true,
  Object? restartRequired = false,
  Set<String> dropError = const {},
  Set<String> dropDetails = const {},
  Map<String, Object?> extraError = const {},
  Map<String, Object?> extraDetails = const {},
  Object? message = _message,
}) => {
  'code': 'user_data_migrating',
  'message': message,
  'retryable': retryable,
  'details': {
    'phase': phase,
    'completed_files': completedFiles,
    'total_files': totalFiles,
    'completed_bytes': completedBytes,
    'total_bytes': totalBytes,
    'source_kept': sourceKept,
    'restart_required': restartRequired,
    ...extraDetails,
  }..removeWhere((key, _) => dropDetails.contains(key)),
  ...extraError,
}..removeWhere((key, _) => dropError.contains(key));

Map<String, dynamic> _failed(String reason) => {
  'code': 'user_data_migration_failed',
  'message': _failedMessage,
  'details': {'reason': reason, 'source_kept': true, 'restart_required': true},
};

Map<String, dynamic> _decode(String line) =>
    Map<String, dynamic>.from(jsonDecode(line) as Map);

/// 받은 요청마다 [answer]가 돌려준 payload로 답하는 가짜 프로세스(null이면 답하지 않는다).
class _AutoProcess extends FakeBackendProcess {
  _AutoProcess(this.answer);

  final Map<String, dynamic>? Function(Map<String, dynamic> request) answer;
  final List<Map<String, dynamic>> requests = [];

  @override
  void writeLine(String line) {
    super.writeLine(line);
    final request = _decode(line);
    requests.add(request);
    final payload = answer(request);
    if (payload != null) scheduleMicrotask(() => respond(request, payload));
  }
}

/// 시작할 때마다 새 [_AutoProcess]. [answer]는 (프로세스 번호, 그 프로세스의 시작 probe 번호, 요청)으로 답을 고른다.
class _Starter {
  _Starter(this.answer);

  final Map<String, dynamic>? Function(
    int process,
    int probe,
    Map<String, dynamic> request,
  )
  answer;
  final List<_AutoProcess> processes = [];

  Future<BackendProcessHandle> call() async {
    final index = processes.length;
    var probes = 0;
    late final _AutoProcess process;
    process = _AutoProcess((request) {
      if (request['method'] == 'repository.profile.list') {
        return answer(index, probes++, request);
      }
      // 연결 뒤 스캐너 준비 조회 등: 계약 안의 오류로 짧게 끝낸다.
      return {
        'error': {'code': 'unknown_method', 'message': 'not in this fake'},
      };
    });
    processes.add(process);
    return process;
  }
}

/// 진행 시나리오: [migratingProbes]번째 probe 전까지 진행, 그 뒤 정상. 단계는 checking → copying → verifying → initializing.
Map<String, dynamic> _progressFor(int probe, int migratingProbes) {
  final quarter = migratingProbes ~/ 4;
  if (probe < quarter) {
    return {
      'error': _migrating(
        phase: 'checking',
        completedFiles: null,
        totalFiles: null,
        completedBytes: null,
        totalBytes: null,
      ),
    };
  }
  if (probe < quarter * 2) {
    final step = probe - quarter;
    return {
      'error': _migrating(
        completedFiles: step,
        totalFiles: quarter,
        completedBytes: step * 1000,
        totalBytes: quarter * 1000,
      ),
    };
  }
  if (probe < quarter * 3) {
    final step = probe - quarter * 2;
    return {
      'error': _migrating(
        phase: 'verifying',
        completedFiles: step * 2,
        totalFiles: quarter * 2,
        completedBytes: step * 2000,
        totalBytes: quarter * 2000,
      ),
    };
  }
  return {
    'error': _migrating(
      phase: 'initializing',
      completedFiles: null,
      totalFiles: null,
      completedBytes: null,
      totalBytes: null,
    ),
  };
}

/// 가짜 시간을 [total]만큼 [step]씩 민다.
Future<void> _advance(
  WidgetTester tester,
  Duration total, {
  Duration step = const Duration(milliseconds: 100),
}) async {
  var elapsed = Duration.zero;
  while (elapsed < total) {
    await tester.pump(step);
    elapsed += step;
  }
  // 시작 실패 경로의 구독 취소는 root zone 마이크로태스크라 진짜 이벤트 루프를 몇 번 돌린다.
  for (var round = 0; round < 3; round++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
}

/// [future]의 결과를 기다리지 않고 기록한다(가짜 시간 안에서 await하지 않으려고).
class _Outcome {
  _Outcome(Future<void> future) {
    future.then<void>(
      (_) {
        done = true;
      },
      onError: (Object e) {
        error = e;
      },
    );
  }

  bool done = false;
  Object? error;
}

/// 가짜 시간 안에서 [future]가 끝날 때까지 시간을 민다(그냥 await하면 가짜 시간이 흐르지 않는다).
Future<void> _settleFuture(WidgetTester tester, Future<void> future) async {
  final outcome = _Outcome(future);
  for (var round = 0; round < 100 && !outcome.done; round++) {
    if (outcome.error != null) break;
    await tester.pump(const Duration(milliseconds: 100));
    // 구독 취소 등은 root zone 마이크로태스크라 진짜 이벤트 루프도 한 번 돌린다.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  }
  final error = outcome.error;
  if (error != null) throw error;
  expect(outcome.done, isTrue, reason: 'future did not finish in fake time');
  // 정지의 유예 타이머(stopGracePeriod) 같은 남은 타이머를 흘려보낸다.
  await tester.pump(const Duration(seconds: 2));
}

Future<void> _disposeClient(
  WidgetTester tester,
  PlanningProtocolClient client,
) async {
  await _settleFuture(tester, client.dispose());
}

const _progressCopying = UserDataMigrationProgress(
  phase: UserDataMigrationPhase.copying,
  message: _message,
  completedFiles: 1840,
  totalFiles: 5721,
  completedBytes: 734003200,
  totalBytes: 2259693964,
);

/// 계정 읽기 수를 세는 Mock. 실제 client처럼 이관 중(정상 전환 전)에는 요청을 거절한다(연결 중 — 보내지 않음).
class _SpyService extends MockAppService {
  _SpyService({super.profiles});

  /// 정상 전환 뒤 읽힌 수.
  var listProfilesCalls = 0;

  /// 이관 중 시도했다가 거절된 수(셸 뒤 탭들이 스스로 읽으려 한다 — 실제 client는 보내지 않는다).
  var refusedWhileMigrating = 0;

  @override
  Future<List<RepositoryProfile>> listProfiles() {
    if (state.value.userDataMigrationProgress != null) {
      refusedWhileMigrating += 1;
      return Future.error(
        BackendDisconnectedException('Backend process is not connected'),
      );
    }
    listProfilesCalls += 1;
    return super.listProfiles();
  }
}

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _frames(WidgetTester tester, [int count = 10]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
}

Future<void> _pumpUntil(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 200; attempt++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
  fail('Timed out waiting for $finder');
}

Future<void> _pumpShell(WidgetTester tester, AppService service) async {
  _setSize(tester, const Size(1280, 720));
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: AppShell(service: service),
    ),
  );
  await _frames(tester);
}

/// 문구가 주어진 폭 안에서 [lines]줄 안에 들어가는지(ellipsis로 잘리지 않는지).
void _expectFits(WidgetTester tester, Finder finder, int lines) {
  final text = tester.widget<Text>(finder);
  final width = tester.renderObject<RenderBox>(finder).size.width;
  final painter = TextPainter(
    text: TextSpan(text: text.data, style: text.style),
    textDirection: TextDirection.ltr,
    maxLines: lines,
  )..layout(maxWidth: width);
  expect(painter.didExceedMaxLines, isFalse, reason: text.data);
  painter.dispose();
}

final _firstRunWidgets = find.byWidgetPredicate((widget) {
  final key = widget.key;
  return key is ValueKey<String> && key.value.startsWith('first-run-');
});

void main() {
  // 넘침 검사(TextPainter)가 실제 글꼴 폭을 쓰도록 golden과 같은 앱 글꼴을 적재한다(harness는 읽기만).
  setUpAll(loadGoldenFonts);

  group('decode', () {
    test('accepts the exact shape for every phase, with counts or null', () {
      for (final phase in UserDataMigrationPhase.values) {
        final progress = UserDataMigrationProgress.fromWireError(
          _migrating(phase: phase.wire),
        );
        expect(progress?.phase, phase);
        expect(progress?.message, _message);
        expect(progress?.toWireDetails(), {
          'phase': phase.wire,
          'completed_files': 1,
          'total_files': 3,
          'completed_bytes': 1024,
          'total_bytes': 4096,
          'source_kept': true,
          'restart_required': false,
        });
      }
      final unknown = UserDataMigrationProgress.fromWireError(
        _migrating(
          completedFiles: null,
          totalFiles: null,
          completedBytes: 0,
          totalBytes: null,
        ),
      );
      expect(unknown, isNotNull);
      expect(unknown?.completedFiles, isNull);
      expect(unknown?.totalFiles, isNull);
      expect(unknown?.completedBytes, 0);
      expect(unknown?.totalBytes, isNull);
      expect(unknown?.byteFraction, isNull);
      expect(unknown?.fileFraction, isNull);
    });

    final rejected = <String, Map<String, dynamic>>{
      'retryable missing': _migrating(dropError: {'retryable'}),
      'retryable false': _migrating(retryable: false),
      'retryable string': _migrating(retryable: 'true'),
      'extra error key': _migrating(extraError: {'path': 'C:/x'}),
      'details missing': _migrating(dropError: {'details'}),
      'message empty': _migrating(message: ''),
      'message not a string': _migrating(message: 3),
      'extra details key': _migrating(extraDetails: {'path': 'C:/x'}),
      'phase missing': _migrating(dropDetails: {'phase'}),
      'phase unknown': _migrating(phase: 'publishing'),
      'count missing': _migrating(dropDetails: {'total_bytes'}),
      'count negative': _migrating(completedFiles: -1),
      'count double': _migrating(completedBytes: 1.0),
      'count string': _migrating(totalFiles: '3'),
      'count bool': _migrating(totalBytes: true),
      'source_kept false': _migrating(sourceKept: false),
      'source_kept missing': _migrating(dropDetails: {'source_kept'}),
      'restart_required true': _migrating(restartRequired: true),
      'restart_required missing': _migrating(dropDetails: {'restart_required'}),
    };
    for (final entry in rejected.entries) {
      test('rejects ${entry.key}', () {
        expect(UserDataMigrationProgress.fromWireError(entry.value), isNull);
      });
    }
    test('rejects details that are not a map and another code', () {
      expect(
        UserDataMigrationProgress.fromWireError({
          ..._migrating(),
          'details': 'copying',
        }),
        isNull,
      );
      expect(
        UserDataMigrationProgress.fromWireError({
          ..._migrating(),
          'code': 'user_data_migration_failed',
        }),
        isNull,
      );
    });

    test('three new failure reasons decode with the existing shape', () {
      for (final wire in const [
        'migration_staging_unrecognised',
        'migration_staging_source_changed',
        'migration_staging_conflict',
      ]) {
        final failure = UserDataMigrationFailure.fromWireError(_failed(wire));
        expect(failure?.reason.wire, wire);
        // 실패 모양에는 retryable을 넣지 않았다(XB) — 있으면 거부.
        expect(
          UserDataMigrationFailure.fromWireError({
            ..._failed(wire),
            'retryable': true,
          }),
          isNull,
        );
      }
    });

    test('XB synthetic trace decodes (read only, skipped when absent)', () {
      final file = File(
        '../debug/xb_migration_startup_20261025/artifacts/startup-trace.json',
      );
      if (!file.existsSync()) {
        markTestSkipped('XB trace not in this checkout');
        return;
      }
      final trace = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(trace['synthetic_only'], isTrue);
      var progress = 0;
      var failures = 0;
      var ready = 0;
      for (final pair in trace['pairs'] as List) {
        final response = Map<String, dynamic>.from(
          (pair as Map)['response'] as Map,
        );
        final payload = Map<String, dynamic>.from(response['payload'] as Map);
        final error = payload['error'];
        if (error == null) {
          ready += 1;
          continue;
        }
        final wire = Map<String, dynamic>.from(error as Map);
        if (wire['code'] == userDataMigratingCode) {
          expect(UserDataMigrationProgress.fromWireError(wire), isNotNull);
          progress += 1;
        } else {
          expect(UserDataMigrationFailure.fromWireError(wire), isNotNull);
          failures += 1;
        }
      }
      expect((progress, ready, failures), (4, 1, 3));
    });
  });

  group('display rules', () {
    test(
      'null counts hide denominators and percent; verifying starts at 0',
      () {
        String text(
          UserDataMigrationPhase phase, {
          int? files,
          int? totalFiles,
          int? bytes,
          int? totalBytes,
        }) => userDataMigrationProgressText(
          UserDataMigrationProgress(
            phase: phase,
            message: _message,
            completedFiles: files,
            totalFiles: totalFiles,
            completedBytes: bytes,
            totalBytes: totalBytes,
          ),
        );

        expect(text(UserDataMigrationPhase.checking), '단계 1/4 자료 확인 중');
        expect(
          userDataMigrationProgressText(_progressCopying),
          '단계 2/4 복사 중 · 파일 1,840/5,721 · 700.0 MB / 2.1 GB · 32%',
        );
        expect(
          text(UserDataMigrationPhase.copying, files: 12, bytes: 3145728),
          '단계 2/4 복사 중 · 파일 12개 · 3.0 MB',
        );
        expect(
          text(
            UserDataMigrationPhase.verifying,
            files: 0,
            totalFiles: 11442,
            bytes: 0,
            totalBytes: 4519387928,
          ),
          '단계 3/4 복사본 확인 중 · 파일 0/11,442 · 0 B / 4.2 GB · 0%',
        );
        expect(text(UserDataMigrationPhase.initializing), '단계 4/4 마무리 중');
        // 합계 0 · 완료 > 합계는 모름(0%나 100%로 보이지 않는다).
        expect(
          text(
            UserDataMigrationPhase.copying,
            files: 0,
            totalFiles: 0,
            bytes: 9,
            totalBytes: 4,
          ),
          '단계 2/4 복사 중 · 파일 0개 · 9 B',
        );
        // 완료 수만 모르면 그 항목만 빠지고 파일 비율로 %.
        expect(
          text(UserDataMigrationPhase.copying, files: 1, totalFiles: 4),
          '단계 2/4 복사 중 · 파일 1/4 · 25%',
        );
      },
    );

    testWidgets('bar only when the fraction is known', (tester) async {
      Future<void> pump(UserDataMigrationProgress progress) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: BAPlannerTheme.dark(),
            home: Scaffold(
              body: EmptyBackendOverlay(
                connection: BackendConnection.connecting,
                reconnecting: false,
                onReconnect: () {},
                onOpenSettings: null,
                migration: progress,
              ),
            ),
          ),
        );
        await tester.pump();
      }

      await pump(_progressCopying);
      final bar = tester.widget<LinearProgressIndicator>(
        find.byKey(EmptyBackendOverlay.migrationBarKey),
      );
      expect(bar.value, closeTo(734003200 / 2259693964, 1e-9));
      expect(find.byKey(EmptyBackendOverlay.settingsKey), findsNothing);
      expect(find.byKey(EmptyBackendOverlay.reconnectKey), findsNothing);
      expect(
        find.byKey(EmptyBackendOverlay.migrationNoticeKey),
        findsOneWidget,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);

      await pump(
        const UserDataMigrationProgress(
          phase: UserDataMigrationPhase.checking,
          message: _message,
        ),
      );
      expect(find.byKey(EmptyBackendOverlay.migrationBarKey), findsNothing);
      expect(find.text('단계 1/4 자료 확인 중'), findsOneWidget);
    });
  });

  group('client startup wait', () {
    testWidgets('progress for over 30 s, then the same process becomes ready', (
      tester,
    ) async {
      const migratingProbes = 72; // 500ms 간격이면 36초 남짓.
      final starter = _Starter(
        (process, probe, request) => probe < migratingProbes
            ? _progressFor(probe, migratingProbes)
            : _probeOk,
      );
      final client = PlanningProtocolClient(
        starter.call,
        waitForStartupProbe: true,
      );
      final seen = <UserDataMigrationPhase>[];
      client.migrationProgress.addListener(() {
        final phase = client.migrationProgress.value?.phase;
        if (phase != null && (seen.isEmpty || seen.last != phase)) {
          seen.add(phase);
        }
      });
      final start = _Outcome(client.start());

      await _advance(tester, const Duration(seconds: 31));
      expect(start.done, isFalse, reason: '30초가 넘어도 끊지 않는다');
      expect(start.error, isNull);
      expect(client.connection.value, BackendConnection.connecting);
      expect(client.migrationProgress.value, isNotNull);
      expect(starter.processes, hasLength(1));
      expect(starter.processes.single.terminated, isFalse);
      expect(starter.processes.single.inputClosed, isFalse);

      await _advance(tester, const Duration(seconds: 7));
      expect(start.done, isTrue);
      expect(client.connection.value, BackendConnection.connected);
      expect(client.migrationProgress.value, isNull);
      // 같은 프로세스(새로 띄우지 않음), probe마다 새 id.
      expect(starter.processes, hasLength(1));
      final probes = starter.processes.single.requests
          .where((request) => request['method'] == 'repository.profile.list')
          .toList();
      expect(probes, hasLength(migratingProbes + 1));
      expect(
        probes.map((request) => request['id']).toSet(),
        hasLength(probes.length),
      );
      expect(seen, UserDataMigrationPhase.values);
      final lifecycle = client.diagnostics.value.lifecycle.join('\n');
      expect(lifecycle, contains('user data migration in progress: copying'));
      expect(lifecycle, contains('user data migration finished'));
      expect(lifecycle, isNot(contains('start failed')));

      await _disposeClient(tester, client);
    });

    testWidgets('re-asks about every 500 ms, not sooner', (tester) async {
      final starter = _Starter(
        (process, probe, request) =>
            probe < 1000 ? {'error': _migrating()} : _probeOk,
      );
      final client = PlanningProtocolClient(
        starter.call,
        waitForStartupProbe: true,
      );
      final start = _Outcome(client.start());
      await tester.pump(const Duration(milliseconds: 50));
      expect(starter.processes.single.requests, hasLength(1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(starter.processes.single.requests, hasLength(1));
      await tester.pump(const Duration(milliseconds: 100));
      expect(starter.processes.single.requests, hasLength(2));
      await _advance(tester, const Duration(seconds: 5));
      expect(
        starter.processes.single.requests.length,
        inInclusiveRange(11, 12),
      );
      // 재연결(start)은 프로세스가 이미 있으면 새로 띄우지 않는다(기존 동작) — 이관 중인 시작은 그대로 이어진다.
      final again = _Outcome(client.start());
      await tester.pump(const Duration(milliseconds: 600));
      expect(again.error, isNull);
      expect(starter.processes, hasLength(1));
      expect(start.done, isFalse);
      expect(client.migrationProgress.value, isNotNull);

      await _disposeClient(tester, client);
      expect(start.error, isA<BackendDisconnectedException>());
    });

    testWidgets('progress then a real failure: safe blocked state', (
      tester,
    ) async {
      final starter = _Starter(
        (process, probe, request) => probe < 4
            ? {'error': _migrating()}
            : {'error': _failed('migration_staging_conflict')},
      );
      final client = PlanningProtocolClient(
        starter.call,
        waitForStartupProbe: true,
      );
      final start = _Outcome(client.start());
      await _advance(tester, const Duration(seconds: 3));
      expect(
        start.error,
        isA<BackendRemoteException>().having(
          (error) => error.code,
          'code',
          userDataMigrationFailedCode,
        ),
      );
      expect(
        client.startupFailure.value?.reason,
        UserDataMigrationReason.migrationStagingConflict,
      );
      expect(client.migrationProgress.value, isNull);
      expect(client.connection.value, BackendConnection.disconnected);
      expect(starter.processes.single.requests, hasLength(5));
      // 재연결로는 다시 시도하지 않는다(SU1 · SU2 그대로).
      final again = _Outcome(client.start());
      await tester.pump();
      expect(again.error, isA<BackendRemoteException>());
      expect(starter.processes, hasLength(1));

      await _disposeClient(tester, client);
    });

    testWidgets('an unanswered probe still times out after 30 s', (
      tester,
    ) async {
      final starter = _Starter(
        (process, probe, request) =>
            probe == 0 ? {'error': _migrating()} : null,
      );
      final client = PlanningProtocolClient(
        starter.call,
        waitForStartupProbe: true,
      );
      final start = _Outcome(client.start());
      await _advance(tester, const Duration(seconds: 29));
      expect(start.error, isNull);
      expect(starter.processes.single.requests, hasLength(2));
      await _advance(tester, const Duration(seconds: 2));
      expect(start.error, isA<TimeoutException>());
      expect(starter.processes.single.terminated, isTrue);
      expect(client.migrationProgress.value, isNull);
      expect(client.connection.value, BackendConnection.disconnected);

      await _disposeClient(tester, client);
    });

    testWidgets('process exit while waiting ends the start, no re-ask', (
      tester,
    ) async {
      final starter = _Starter(
        (process, probe, request) => {'error': _migrating()},
      );
      final client = PlanningProtocolClient(
        starter.call,
        waitForStartupProbe: true,
      );
      final start = _Outcome(client.start());
      await tester.pump(const Duration(milliseconds: 100));
      expect(client.migrationProgress.value, isNotNull);
      starter.processes.single.exit(1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(start.error, isA<BackendDisconnectedException>());
      expect(client.migrationProgress.value, isNull);
      expect(client.connection.value, BackendConnection.disconnected);
      await _advance(tester, const Duration(seconds: 2));
      expect(starter.processes.single.requests, hasLength(1));
      expect(starter.processes, hasLength(1));

      await _disposeClient(tester, client);
    });

    testWidgets('closing (stop/dispose) during migration stops the process', (
      tester,
    ) async {
      final starter = _Starter(
        (process, probe, request) => {'error': _migrating()},
      );
      final client = PlanningProtocolClient(
        starter.call,
        waitForStartupProbe: true,
      );
      final start = _Outcome(client.start());
      await _advance(tester, const Duration(seconds: 2));
      final process = starter.processes.single;
      final asked = process.requests.length;
      await _settleFuture(tester, client.stop());
      expect(start.error, isA<BackendDisconnectedException>());
      expect(process.terminated || process.inputClosed, isTrue);
      expect(client.migrationProgress.value, isNull);
      expect(client.connection.value, BackendConnection.disconnected);
      await _advance(tester, const Duration(seconds: 2));
      expect(process.requests, hasLength(asked));

      await _disposeClient(tester, client);
    });

    for (final entry in <String, Map<String, dynamic>>{
      'extra details key': _migrating(extraDetails: {'path': 'C:/x'}),
      'wrong count type': _migrating(completedFiles: '1'),
      'retryable false': _migrating(retryable: false),
    }.entries) {
      testWidgets('malformed progress (${entry.key}) is a protocol error', (
        tester,
      ) async {
        final starter = _Starter(
          (process, probe, request) => {'error': entry.value},
        );
        final client = PlanningProtocolClient(
          starter.call,
          waitForStartupProbe: true,
        );
        final protocolErrors = <BackendProtocolException>[];
        final subscription = client.protocolErrors.listen(protocolErrors.add);
        final start = _Outcome(client.start());
        await _advance(tester, const Duration(seconds: 1));
        expect(start.error, isA<BackendProtocolException>());
        expect(protocolErrors, isNotEmpty);
        expect(client.migrationProgress.value, isNull);
        expect(starter.processes.single.terminated, isTrue);
        expect(starter.processes.single.requests, hasLength(1));
        await _settleFuture(tester, subscription.cancel());

        await _disposeClient(tester, client);
      });
    }

    testWidgets('requests before the switch are refused without sending', (
      tester,
    ) async {
      final starter = _Starter(
        (process, probe, request) => {'error': _migrating()},
      );
      final client = PlanningProtocolClient(
        starter.call,
        waitForStartupProbe: true,
      );
      final start = _Outcome(client.start());
      await tester.pump(const Duration(milliseconds: 100));
      expect(client.migrationProgress.value, isNotNull);
      final asked = starter.processes.single.requests.length;
      final read = _Outcome(client.send('repository.profile.list', {}));
      await tester.pump();
      expect(read.error, isA<BackendDisconnectedException>());
      expect(starter.processes.single.requests, hasLength(asked));

      await _disposeClient(tester, client);
      expect(start.error, isA<BackendDisconnectedException>());
    });

    testWidgets('ordinary requests are never re-sent', (tester) async {
      final process = _AutoProcess((request) => {'error': _migrating()});
      final client = PlanningProtocolClient(() async => process);
      final start = _Outcome(client.start());
      await tester.pump();
      expect(start.done, isTrue);
      final send = client.send('repository.profile.create', {
        'display_name': 'A',
      });
      Object? error;
      send.then<void>(
        (_) {},
        onError: (Object e) {
          error = e;
        },
      );
      await _advance(tester, const Duration(seconds: 3));
      expect(
        error,
        isA<BackendRemoteException>()
            .having((e) => e.code, 'code', userDataMigratingCode)
            .having((e) => e.retryable, 'retryable', isTrue)
            .having((e) => e.details?['phase'], 'details.phase', 'copying'),
      );
      expect(process.requests, hasLength(1));
      expect(client.migrationProgress.value, isNull);
      expect(client.connection.value, BackendConnection.connected);

      await _disposeClient(tester, client);
    });

    testWidgets('practice cleanup and SU1 global errors keep their path', (
      tester,
    ) async {
      final starter = _Starter(
        (process, probe, request) => probe == 0
            ? {'error': _migrating()}
            : {
                'error': {
                  'code': 'practice_cleanup_failed',
                  'message': '임시 계정을 정리하지 못했습니다.',
                  'retryable': true,
                },
              },
      );
      final client = PlanningProtocolClient(
        starter.call,
        waitForStartupProbe: true,
      );
      final start = _Outcome(client.start());
      await _advance(tester, const Duration(seconds: 1));
      expect(
        start.error,
        isA<BackendRemoteException>().having(
          (e) => e.code,
          'code',
          'practice_cleanup_failed',
        ),
      );
      expect(client.practiceCleanupFailure.value, isNotNull);
      expect(client.startupFailure.value, isNull);
      expect(client.migrationProgress.value, isNull);

      await _disposeClient(tester, client);
    });
  });

  group('process service', () {
    testWidgets('state mirrors progress and clears on the normal switch', (
      tester,
    ) async {
      final starter = _Starter(
        (process, probe, request) =>
            probe < 3 ? _progressFor(probe + 4, 8) : _probeOk,
      );
      final service = ProcessAppService(
        PlanningProtocolClient(starter.call, waitForStartupProbe: true),
      );
      final reconnect = _Outcome(service.reconnect());
      await tester.pump(const Duration(milliseconds: 100));
      expect(service.state.value.connection, BackendConnection.connecting);
      expect(
        service.state.value.userDataMigrationProgress?.phase,
        UserDataMigrationPhase.verifying,
      );
      await _advance(tester, const Duration(seconds: 2));
      expect(reconnect.done, isTrue);
      expect(service.state.value.connection, BackendConnection.connected);
      expect(service.state.value.userDataMigrationProgress, isNull);
      expect(service.state.value.userDataMigrationFailure, isNull);

      await _settleFuture(tester, service.dispose());
    });
  });

  group('mock', () {
    test(
      'progress → normal switch, progress → failure, reconnect joins',
      () async {
        final service = MockAppService();
        addTearDown(service.dispose);
        service.setUserDataMigrationProgress(_progressCopying);
        expect(service.state.value.connection, BackendConnection.connecting);
        expect(service.state.value.userDataMigrationProgress, _progressCopying);

        await service.reconnect();
        expect(service.state.value.userDataMigrationProgress, _progressCopying);
        expect(service.state.value.connection, BackendConnection.connecting);

        service.setUserDataMigrationProgress(null);
        expect(service.state.value.connection, BackendConnection.connected);
        expect(service.state.value.userDataMigrationProgress, isNull);
        // 이미 꺼져 있으면 아무것도 바꾸지 않는다.
        final before = service.state.value;
        service.setUserDataMigrationProgress(null);
        expect(identical(service.state.value, before), isTrue);

        service.setUserDataMigrationProgress(_progressCopying);
        service.setUserDataMigrationFailure(
          UserDataMigrationReason.migrationStagingSourceChanged,
        );
        expect(service.state.value.userDataMigrationProgress, isNull);
        expect(
          service.state.value.userDataMigrationFailure?.reason,
          UserDataMigrationReason.migrationStagingSourceChanged,
        );
        expect(service.state.value.connection, BackendConnection.disconnected);
        // 진행을 다시 켜면 실패는 비운다(새 시작).
        service.setUserDataMigrationProgress(_progressCopying);
        expect(service.state.value.userDataMigrationFailure, isNull);
      },
    );

    test('restart during migration comes back migrating', () async {
      final service = MockAppService();
      addTearDown(service.dispose);
      service.setUserDataMigrationProgress(_progressCopying);
      await service.restartBackend();
      expect(service.state.value.userDataMigrationProgress, _progressCopying);
      expect(service.state.value.connection, BackendConnection.connecting);
    });
  });

  group('shell', () {
    testWidgets(
      'migrating cover at once, no account read, then the normal switch',
      (tester) async {
        final service = _SpyService();
        addTearDown(service.dispose);
        service.setUserDataMigrationProgress(_progressCopying);
        await _pumpShell(tester, service);

        expect(find.byKey(EmptyBackendOverlay.panelKey), findsOneWidget);
        expect(find.text(userDataMigratingTitle), findsOneWidget);
        expect(find.text(userDataMigratingLead), findsOneWidget);
        expect(
          find.text(userDataMigrationProgressText(_progressCopying)),
          findsOneWidget,
        );
        expect(find.byKey(EmptyBackendOverlay.migrationBarKey), findsOneWidget);
        expect(
          find.byKey(EmptyBackendOverlay.migrationNoticeKey),
          findsOneWidget,
        );
        expect(find.byKey(EmptyBackendOverlay.reconnectKey), findsNothing);
        expect(find.byType(RecoveryBanner), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(EmptyBackendHeaderChip.chipKey),
            matching: find.text(EmptyBackendHeaderChip.migratingLabel),
          ),
          findsOneWidget,
        );
        expect(service.listProfilesCalls, 0);
        _expectFits(tester, find.text(userDataMigratingTitle), 1);
        _expectFits(tester, find.text(userDataMigratingLead), 1);
        _expectFits(tester, find.text(userDataMigratingNote), 2);
        _expectFits(tester, find.byKey(EmptyBackendOverlay.statusKey), 1);
        expect(tester.takeException(), isNull);

        // 가장 긴 진행 줄(검증 단계 · 5자리 파일 · GB · 100%)도 한 줄.
        const longest = UserDataMigrationProgress(
          phase: UserDataMigrationPhase.verifying,
          message: _message,
          completedFiles: 11442,
          totalFiles: 11442,
          completedBytes: 4519387928,
          totalBytes: 4519387928,
        );
        service.setUserDataMigrationProgress(longest);
        await _frames(tester, 3);
        expect(
          find.text(userDataMigrationProgressText(longest)),
          findsOneWidget,
        );
        _expectFits(tester, find.byKey(EmptyBackendOverlay.statusKey), 1);

        // 진행 값이 바뀌면 다시 그린다(같은 덮개).
        const verifying = UserDataMigrationProgress(
          phase: UserDataMigrationPhase.verifying,
          message: _message,
        );
        service.setUserDataMigrationProgress(verifying);
        await _frames(tester, 3);
        expect(find.text('단계 3/4 복사본 확인 중'), findsOneWidget);
        expect(find.byKey(EmptyBackendOverlay.migrationBarKey), findsNothing);
        expect(service.listProfilesCalls, 0);

        service.setUserDataMigrationProgress(null);
        await _frames(tester);
        expect(find.byKey(EmptyBackendOverlay.panelKey), findsNothing);
        expect(service.listProfilesCalls, greaterThan(0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('progress → failure swaps to the SU1 cover', (tester) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      service.setUserDataMigrationProgress(_progressCopying);
      await _pumpShell(tester, service);
      service.setUserDataMigrationFailure(
        UserDataMigrationReason.migrationStagingUnrecognised,
      );
      await _frames(tester, 3);
      expect(find.text(userDataBlockedTitle), findsOneWidget);
      expect(
        find.text(
          userDataMigrationReasonText(
            UserDataMigrationReason.migrationStagingUnrecognised,
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(EmptyBackendOverlay.restartRequiredKey),
        findsOneWidget,
      );
      expect(find.byKey(EmptyBackendOverlay.migrationBarKey), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(EmptyBackendHeaderChip.chipKey),
          matching: find.text(EmptyBackendHeaderChip.userDataLabel),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('new reason lines fit one line at 1280x720', (tester) async {
      for (final reason in const [
        UserDataMigrationReason.migrationStagingUnrecognised,
        UserDataMigrationReason.migrationStagingSourceChanged,
        UserDataMigrationReason.migrationStagingConflict,
      ]) {
        final service = MockAppService();
        service.setUserDataMigrationFailure(reason);
        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpShell(tester, service);
        final line = find.text(userDataMigrationReasonText(reason));
        expect(line, findsOneWidget);
        _expectFits(tester, line, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await service.dispose();
      }
    });

    testWidgets('settings: both recovery buttons off while migrating', (
      tester,
    ) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      service.setUserDataMigrationProgress(_progressCopying);
      await _pumpShell(tester, service);
      await tester.tap(find.byKey(EmptyBackendOverlay.settingsKey));
      await _frames(tester);
      expect(find.byType(SettingsPage), findsOneWidget);
      TonalButton button(String label) =>
          tester.widget<TonalButton>(find.widgetWithText(TonalButton, label));
      expect(button('재연결').onPressed, isNull);
      expect(button('Backend 재시작').onPressed, isNull);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('settings-backend-status')),
          matching: find.text(EmptyBackendHeaderChip.migratingLabel),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      service.setUserDataMigrationProgress(null);
      await _frames(tester);
      expect(button('재연결').onPressed, isNotNull);
      expect(button('Backend 재시작').onPressed, isNotNull);
    });

    testWidgets('development panel picks presets and switches back', (
      tester,
    ) async {
      final service = MockAppService();
      addTearDown(service.dispose);
      _setSize(tester, const Size(400, 1400));
      await tester.pumpWidget(
        MaterialApp(
          theme: BAPlannerTheme.dark(),
          home: Scaffold(
            body: DevelopmentPanel(
              service: service,
              onOpenDiagnostics: () {},
              onOpenSectionTemplateStudio: () {},
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byKey(
        const ValueKey('dev-user-data-migration-progress-null'),
      );
      expect(field, findsOneWidget);
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.text('복사본 확인 중 · 0부터').last);
      await tester.pumpAndSettle();
      expect(
        service.state.value.userDataMigrationProgress?.phase,
        UserDataMigrationPhase.verifying,
      );
      expect(service.state.value.userDataMigrationProgress?.completedBytes, 0);
      expect(service.state.value.connection, BackendConnection.connecting);

      await tester.tap(
        find.byKey(const ValueKey('dev-user-data-migration-progress-3')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('없음(정상 전환)').last);
      await tester.pumpAndSettle();
      expect(service.state.value.userDataMigrationProgress, isNull);
      expect(service.state.value.connection, BackendConnection.connected);
      expect(tester.takeException(), isNull);
    });
  });

  group('title', () {
    testWidgets(
      'no account list, first-run modal or empty account until the switch',
      (tester) async {
        final service = _SpyService(profiles: const []);
        addTearDown(service.dispose);
        service.setUserDataMigrationProgress(_progressCopying);
        _setSize(tester, const Size(1280, 720));
        await tester.pumpWidget(
          BAPlannerApp(
            service: service,
            showTitle: true,
            firstRun: FirstRunLaunch.auto,
          ),
        );
        await _frames(tester, 30);
        expect(find.byKey(EmptyBackendOverlay.panelKey), findsOneWidget);
        expect(find.text(userDataMigratingTitle), findsOneWidget);
        expect(find.byKey(EmptyBackendOverlay.settingsKey), findsNothing);
        expect(service.listProfilesCalls, 0);
        expect(service.refusedWhileMigrating, 0);
        expect(_firstRunWidgets, findsNothing);
        expect(tester.takeException(), isNull);

        // 단계가 바뀌면 타이틀 덮개도 다시 그린다.
        service.setUserDataMigrationProgress(
          const UserDataMigrationProgress(
            phase: UserDataMigrationPhase.initializing,
            message: _message,
          ),
        );
        await _frames(tester, 3);
        expect(find.text('단계 4/4 마무리 중'), findsOneWidget);
        expect(service.listProfilesCalls, 0);

        service.setUserDataMigrationProgress(null);
        await _pumpUntil(tester, _firstRunWidgets);
        expect(find.byKey(EmptyBackendOverlay.panelKey), findsNothing);
        expect(service.listProfilesCalls, greaterThan(0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('MN1 notice waits for the switch', (tester) async {
      final local = Directory.systemTemp.createTempSync('ba_x3bd_');
      addTearDown(() {
        if (local.existsSync()) local.deleteSync(recursive: true);
      });
      final root = Directory('${local.path}${Platform.pathSeparator}BA Planner')
        ..createSync();
      Directory('${root.path}${Platform.pathSeparator}repository').createSync();
      final notice = FirstMigrationNotice.fromEnvironment({
        'LOCALAPPDATA': local.path,
      })!;
      const noticeKey = ValueKey('first-migration-notice');

      final service = _SpyService();
      addTearDown(service.dispose);
      service.setUserDataMigrationProgress(_progressCopying);
      _setSize(tester, const Size(1280, 720));
      await tester.pumpWidget(
        BAPlannerApp(
          service: service,
          showTitle: true,
          firstMigrationNotice: notice,
        ),
      );
      await _frames(tester, 30);
      expect(find.byKey(noticeKey), findsNothing);
      expect(service.listProfilesCalls, 0);
      expect(service.refusedWhileMigrating, 0);

      service.setUserDataMigrationProgress(null);
      await _pumpUntil(tester, find.byKey(noticeKey));
      expect(find.byKey(EmptyBackendOverlay.panelKey), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('progress → failure keeps the title covered', (tester) async {
      final service = _SpyService();
      addTearDown(service.dispose);
      service.setUserDataMigrationProgress(_progressCopying);
      _setSize(tester, const Size(1280, 720));
      await tester.pumpWidget(BAPlannerApp(service: service, showTitle: true));
      await _frames(tester, 10);
      service.setUserDataMigrationFailure(
        UserDataMigrationReason.migrationStagingConflict,
      );
      await _frames(tester, 10);
      expect(find.text(userDataBlockedTitle), findsOneWidget);
      expect(
        find.byKey(EmptyBackendOverlay.restartRequiredKey),
        findsOneWidget,
      );
      expect(service.listProfilesCalls, 0);
      expect(service.refusedWhileMigrating, 0);
      expect(tester.takeException(), isNull);
    });
  });
}
