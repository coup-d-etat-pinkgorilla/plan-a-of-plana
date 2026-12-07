// F1R2: 타이틀 첫 계정 읽기(F1R 발견 1 · 4 · 5).
// - 연결마다 첫 계정 읽기(목록 · state)만 30초 제한으로 보내고, 시간 초과면 한 번만 자동으로 다시 읽은 뒤 실패 안내(가짜 시간).
// - 실패 띠는 영어 원문 대신 한국어 다시 읽기 안내(알려진 저장소 오류는 그 문구), 그때 주 버튼 라벨은 '다시 읽기'. 손으로 다시
//   읽기 · 다른 오류는 일반 요청(제한 10초 · 재시도 없음).
// - `ProcessAppService`의 요청별 제한: 첫 읽기 메서드는 받은 제한, 일반 메서드는 기본 10초 그대로. 시간 초과는 진단 lifecycle에.
// - ② 준비가 끝난(실패) 뒤 닿지 않은 단계 줄은 '대기' 대신 '진행 안 함'.
// 실제 백엔드 · 사용자 폴더는 쓰지 않는다(Mock · 가짜 프로세스).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_asset_preparation.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/first_run/asset_preparation_controller.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_modal.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:ba_planner_v7/ui/pages/title_page.dart';
import 'package:ba_planner_v7/ui/widgets/account_section_cluster.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _viewport = Size(1280, 720);

/// 첫 읽기 메서드가 받은 제한을 적고, [stateTimeouts]번은 그 제한만큼 기다린 뒤 시간 초과로 끝나는 Mock.
class _SlowFirstReadService extends MockAppService
    implements RepositoryFirstReadService {
  _SlowFirstReadService({this.stateTimeouts = 0, this.firstReadError});

  int stateTimeouts;

  /// 첫 읽기 목록 요청이 바로 내는 오류(재시도 대상 아님 확인).
  final Object? firstReadError;
  final calls = <String>[];

  @override
  Future<List<RepositoryProfile>> listProfilesWithin(Duration timeout) {
    calls.add('list ${timeout.inSeconds}s');
    final error = firstReadError;
    if (error != null) return Future.error(error);
    return listProfiles();
  }

  @override
  Future<RepositoryState> loadRepositoryStateWithin(
    String profileId,
    Duration timeout,
  ) async {
    calls.add('state ${timeout.inSeconds}s');
    if (stateTimeouts > 0) {
      stateTimeouts -= 1;
      await Future<void>.delayed(timeout);
      throw TimeoutException(
        'Backend request timed out: repository.state.get',
        timeout,
      );
    }
    return super.loadRepositoryState(profileId);
  }

  @override
  Future<RepositoryState> loadRepositoryState(String profileId) {
    calls.add('state normal');
    return super.loadRepositoryState(profileId);
  }
}

Future<void> _pumpApp(WidgetTester tester, AppService service) async {
  await tester.binding.setSurfaceSize(_viewport);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(BAPlannerApp(service: service, showTitle: true));
  await tester.pump();
}

String? _primaryLabel(WidgetTester tester) {
  final texts = find.descendant(
    of: find.byKey(const ValueKey('title-primary-action')),
    matching: find.byType(Text),
  );
  if (texts.evaluate().isEmpty) return null;
  return tester.widget<Text>(texts.first).data;
}

String? _banner(WidgetTester tester) {
  final finder = find.byKey(const ValueKey('title-error'));
  if (finder.evaluate().isEmpty) return null;
  return tester.widget<Text>(finder).data;
}

bool _accountShown() => find
    .byKey(const ValueKey('title-account-name-label'))
    .evaluate()
    .isNotEmpty;

/// 가짜 백엔드 프로세스(응답은 시험이 보낸다).
class _FakeProcess implements BackendProcessHandle {
  final stdout = StreamController<String>();
  final stderr = StreamController<String>();
  final _exit = Completer<int>();
  final writes = <Map<String, dynamic>>[];

  @override
  Stream<String> get stdoutLines => stdout.stream;

  @override
  Stream<String> get stderrLines => stderr.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void writeLine(String line) =>
      writes.add(Map<String, dynamic>.from(jsonDecode(line) as Map));

  @override
  Future<void> closeInput() async => _finish(0);

  @override
  bool terminate([ProcessSignal signal = ProcessSignal.sigterm]) {
    _finish(-1);
    return true;
  }

  void _finish(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }
}

void main() {
  // R-19-FIRST-RUN-UI: 1.0 기본은 필수 인식 자료 줄을 켠다. 이 파일은 native 표시와 무관한 규칙을 보므로 끈 상태로
  // 고정한다(켠 상태 · 1.0 기본값은 asset_preparation_native_f2n_test가 본다).
  setUp(() => debugFirstRunShowsNativeOverride = false);
  tearDown(() => debugFirstRunShowsNativeOverride = null);
  group('title first account read', () {
    testWidgets('first read uses 30 s and retries once after a timeout, then '
        'shows the account', (tester) async {
      final service = _SlowFirstReadService(stateTimeouts: 1);
      addTearDown(service.dispose);
      await _pumpApp(tester, service);
      expect(service.calls, ['list 30s', 'state 30s']);

      // 10초(일반 제한)로는 끝나지 않는다 — 아직 읽는 중, 띠 없음.
      await tester.pump(const Duration(seconds: 10));
      expect(_banner(tester), isNull);
      expect(_accountShown(), isFalse);
      await tester.pump(const Duration(seconds: 19));
      expect(service.calls, ['list 30s', 'state 30s']);

      // 30초에 시간 초과 → 자동으로 한 번 다시(같은 30초 제한) → 계정.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(service.calls, ['list 30s', 'state 30s', 'list 30s', 'state 30s']);
      await tester.pump();
      expect(_banner(tester), isNull);
      expect(_accountShown(), isTrue);
      expect(_primaryLabel(tester), '시작');
      expect(tester.takeException(), isNull);
    });

    testWidgets('two timeouts show the Korean reload banner and the 다시 읽기 '
        'label; the reload is a normal request', (tester) async {
      final service = _SlowFirstReadService(stateTimeouts: 2);
      addTearDown(service.dispose);
      await _pumpApp(tester, service);
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(_banner(tester), isNull);
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();

      // 재시도는 한 번뿐: 두 번째 시간 초과 뒤 실패 안내.
      expect(service.calls, ['list 30s', 'state 30s', 'list 30s', 'state 30s']);
      expect(_banner(tester), titleAccountReloadText);
      expect(find.textContaining('TimeoutException'), findsNothing);
      expect(_primaryLabel(tester), '다시 읽기');
      expect(_accountShown(), isFalse);
      // 더 기다려도 저절로 다시 읽지 않는다.
      await tester.pump(const Duration(seconds: 60));
      expect(service.calls, hasLength(4));

      // 다시 읽기 = 일반 요청(첫 읽기 제한 아님).
      await tester.tap(find.byKey(const ValueKey('title-primary-action')));
      await tester.pump();
      await tester.pump();
      expect(service.calls.sublist(4), ['state normal']);
      expect(_banner(tester), isNull);
      expect(_accountShown(), isTrue);
      expect(_primaryLabel(tester), '시작');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a non-timeout failure is not retried; unknown errors show the '
        'reload text, not the raw message', (tester) async {
      final service = _SlowFirstReadService(
        firstReadError: const FormatException('Invalid profile list'),
      );
      addTearDown(service.dispose);
      await _pumpApp(tester, service);
      await tester.pump();
      expect(service.calls, ['list 30s']);
      expect(_banner(tester), titleAccountReloadText);
      expect(find.textContaining('FormatException'), findsNothing);
      expect(find.textContaining('Invalid profile list'), findsNothing);
      expect(_primaryLabel(tester), '다시 읽기');
    });

    testWidgets('known repository errors keep their Korean text', (
      tester,
    ) async {
      final service = _SlowFirstReadService(
        firstReadError: StateError('corrupt_data'),
      );
      addTearDown(service.dispose);
      await _pumpApp(tester, service);
      await tester.pump();
      expect(
        _banner(tester),
        '계정 정보를 불러오지 못했습니다: 저장된 계정 데이터가 손상되어 읽지 못했습니다. 원본은 그대로 두었습니다.',
      );
      expect(_primaryLabel(tester), '다시 읽기');
      expect(
        titleAccountLoadErrorText(TimeoutException('x')),
        titleAccountReloadText,
      );
      expect(
        repositoryLoadErrorText(const FormatException('raw')),
        contains('raw'),
      );
    });

    testWidgets(
      'a failed read with first run on keeps the first run closed and '
      'the primary reads again',
      (tester) async {
        final service = _SlowFirstReadService(stateTimeouts: 2);
        addTearDown(service.dispose);
        await tester.binding.setSurfaceSize(_viewport);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          BAPlannerApp(
            service: service,
            showTitle: true,
            firstRun: FirstRunLaunch.full,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 61));
        await tester.pump();
        expect(_banner(tester), titleAccountReloadText);
        expect(_primaryLabel(tester), '다시 읽기');
        expect(find.byType(FirstRunPanel), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('the banner and title fit 1280x720 without overflow', (
      tester,
    ) async {
      final service = _SlowFirstReadService(
        firstReadError: TimeoutException('late'),
      );
      addTearDown(service.dispose);
      // 첫 읽기 시간 초과 · 재시도도 시간 초과(바로 오류를 내는 Mock).
      await _pumpApp(tester, service);
      await tester.pump();
      expect(service.calls, ['list 30s', 'list 30s']);
      expect(_banner(tester), titleAccountReloadText);
      expect(find.byType(TitlePage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('process service request limits', () {
    test('first read methods carry their limit; normal requests keep the '
        'default (10 s in the product); timeouts go to the diagnostics '
        'lifecycle', () async {
      // 제품 기본값(일반 요청 제한 10초)은 그대로다.
      expect(
        PlanningProtocolClient(() async => _FakeProcess()).defaultTimeout,
        const Duration(seconds: 10),
      );
      // 실제 시간에서 짧은 제한으로 본다: 일반 요청은 기본값, 첫 읽기 메서드는 받은 값.
      const normalLimit = Duration(milliseconds: 150);
      const firstLimit = Duration(milliseconds: 600);
      final process = _FakeProcess();
      final service = ProcessAppService(
        PlanningProtocolClient(
          () async => process,
          defaultTimeout: normalLimit,
        ),
      );
      try {
        await service.reconnect();
        expect(service.state.value.connection, BackendConnection.connected);

        final clock = Stopwatch()..start();
        Duration? normalAt;
        Object? normalError;
        final normal = service.listProfiles().then<void>(
          (_) {},
          onError: (Object error) {
            normalAt = clock.elapsed;
            normalError = error;
          },
        );
        Duration? firstAt;
        Object? firstError;
        final first = service
            .listProfilesWithin(firstLimit)
            .then<void>(
              (_) {},
              onError: (Object error) {
                firstAt = clock.elapsed;
                firstError = error;
              },
            );
        Object? stateError;
        final state = service
            .loadRepositoryStateWithin('p1', firstLimit)
            .then<void>((_) {}, onError: (Object error) => stateError = error);
        // 연결 때 서비스가 스스로 보내는 요청(스캐너 상태 등)은 빼고 본다.
        final repository = [
          for (final item in process.writes)
            if ('${item['method']}'.startsWith('repository.')) item,
        ];
        expect(repository.map((item) => item['method']), [
          'repository.profile.list',
          'repository.profile.list',
          'repository.state.get',
        ]);
        expect(repository.last['payload'], {'profile_id': 'p1'});

        await normal;
        expect(normalError, isA<TimeoutException>());
        expect((normalError! as TimeoutException).duration, normalLimit);
        expect(firstError, isNull);
        expect(stateError, isNull);
        await first;
        await state;
        expect(firstError, isA<TimeoutException>());
        expect((firstError! as TimeoutException).duration, firstLimit);
        expect(stateError, isA<TimeoutException>());
        expect(firstAt!, greaterThan(normalAt!));

        final lifecycle = service.diagnostics.value.lifecycle.join(' | ');
        expect(
          lifecycle,
          contains('request timed out: repository.profile.list after 150ms'),
        );
        expect(
          lifecycle,
          contains('request timed out: repository.profile.list after 600ms'),
        );
        expect(
          lifecycle,
          contains('request timed out: repository.state.get after 600ms'),
        );
      } finally {
        await service.dispose();
      }
    });
  });

  group('first run stage rows', () {
    testWidgets('stages the failed job never reached say 진행 안 함, not 대기', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(_viewport);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final mock = MockAssetPreparation(
        scenario: MockAssetPreparationScenario.extractFails,
        step: const Duration(milliseconds: 20),
      );
      addTearDown(mock.dispose);
      final controller = AssetPreparationController(mock);
      addTearDown(controller.dispose);
      await controller.refresh();
      await tester.pump();

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: BAPlannerTheme.dark(),
          home: Scaffold(
            body: Center(
              child: FirstRunPanel(
                entry: FirstRunEntry.full,
                initialStep: FirstRunStep.images,
                preparation: controller,
                repository: null,
                onClose: () {},
                onAccountCreated: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      // 시작 전 · 진행 중의 뒤 단계는 '대기'.
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.text('대기'), findsWidgets);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      // 아이콘 단계에서 실패: 아이콘 줄 '실패', 닿지 않은 두 줄 '진행 안 함'.
      expect(find.text('실패'), findsOneWidget);
      expect(find.text(firstRunStageNotRunLabel), findsNWidgets(2));
      expect(find.text('대기'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
