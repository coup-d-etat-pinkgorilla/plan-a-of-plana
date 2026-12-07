// F2N(CF 몫, XB cf-handoff-v2 2026-10-26 · CM D-ALPHA-RECOG 2026-10-26): status `native` 엄격 해독(정확 5필드 · 상태별
// null/정수 · 합계 · ready/partial의 missing), catalog 단계(`unit: files`) · `native_assets_missing`, 계약 fixture 28 cases,
// 알파-1 표시 스위치(끔: ② · 설정에 native 줄 · catalog 줄 · native 문구 0, native 때문만의 partial은 완료 / 켬: 표시),
// F2 수와 native 수 분리, Mock native(ready · partial · unknown), 스캔 선차단 안내(`asset_manifest_invalid`), 1280×720 넘침 0.
// 실제 게임 설치 폴더 · 사용자 폴더는 읽지 않는다(합성 값 · Mock만).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_asset_preparation.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/first_run/asset_preparation_controller.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_folder_picker.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_modal.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:ba_planner_v7/ui/pages/settings_page.dart';
import 'package:ba_planner_v7/ui/scan/scan_pick_logic.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

const _step = Duration(milliseconds: 20);

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> _copy(Object? value) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);

Set<String> _enum(Object? node) =>
    ((node as Map)['enum'] as List).whereType<String>().toSet();

AssetPreparationOutcome _outcome(
  AssetPrepareJobState state,
  List<AssetPrepareReasonCode> reasons,
) => AssetPreparationOutcome(
  state: state,
  created: 16,
  reused: 0,
  failed: 0,
  available: 16,
  reasonCodes: reasons,
);

AssetNativeStatus _partialNative() => AssetNativeStatus(
  state: AssetNativeState.partial,
  required: 3046,
  available: 620,
  missing: 2426,
  generated: 602,
);

/// 지금 작업이 끝날 때까지 terminal 이벤트를 모은다(Mock 실제 타이머).
Future<List<AssetPrepareEvent>> _runJob(MockAssetPreparation mock) async {
  final events = <AssetPrepareEvent>[];
  final done = Completer<void>();
  final subscription = mock.assetPrepareEvents.listen((event) {
    events.add(event);
    if (event.isTerminal && !done.isCompleted) done.complete();
  });
  try {
    await mock.startAssetPreparation();
    await done.future.timeout(const Duration(seconds: 5));
  } finally {
    await subscription.cancel();
  }
  return events;
}

Future<void> _pumpWhile(WidgetTester tester, bool Function() waiting) async {
  for (var attempt = 0; attempt < 200 && waiting(); attempt++) {
    await tester.pump(const Duration(milliseconds: 5));
  }
  expect(waiting(), isFalse, reason: 'timed out');
}

String _text(WidgetTester tester, String key) {
  final finder = find.byKey(ValueKey(key));
  final widget = tester.widget(finder);
  if (widget is Text) return widget.data ?? '';
  return tester
          .widget<Text>(
            find.descendant(of: finder, matching: find.byType(Text)).first,
          )
          .data ??
      '';
}

Widget _panelHost(Widget panel) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: BAPlannerTheme.dark(),
  home: Scaffold(body: Center(child: panel)),
);

class _NoPicker implements FirstRunFolderPicker {
  @override
  Future<String?> pick({String? initialDirectory}) async => null;
}

BackendRemoteException _blocked() => BackendRemoteException(
  code: scannerRecognitionAssetsMissingCode,
  message: 'required recognition catalog is not prepared',
);

/// XB wire-trace와 같은 선차단: 창 목록이 `asset_manifest_invalid`로 막힌다(스캔 기록 1회 — 고르기 화면).
class _BlockedScanService extends MockAppService with F3dScannedHistory {
  @override
  Future<List<ScannerTarget>> listScannerTargets() async => throw _blocked();
}

/// 같은 선차단, 스캔 기록 0회(빈 상태 안내 화면).
class _BlockedFirstScanService extends MockAppService {
  @override
  Future<List<ScannerTarget>> listScannerTargets() async => throw _blocked();
}

void main() {
  tearDown(() => debugFirstRunShowsNativeOverride = null);

  group('contract', () {
    final fixture = _json('../contracts/fixtures/asset_preparation_v1.json');
    final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();
    final defs =
        _json('../contracts/asset-preparation-v1.schema.json')[r'$defs']
            as Map<String, dynamic>;
    Map<String, dynamic> message(String id) =>
        _copy(cases.firstWhere((item) => item['id'] == id)['message']);
    void rejects(String label, Map<String, dynamic> value) => expect(
      isValidAssetPreparationProtocolMessage(value),
      isFalse,
      reason: label,
    );
    void accepts(String label, Map<String, dynamic> value) => expect(
      isValidAssetPreparationProtocolMessage(value),
      isTrue,
      reason: label,
    );

    test('28 fixture cases: validity agrees and valid payloads round-trip', () {
      expect(cases, hasLength(28));
      var valid = 0;
      for (final item in cases) {
        final id = item['id'] as String;
        expect(
          isValidAssetPreparationProtocolMessage(item['message']),
          item['valid'],
          reason: id,
        );
        final value = _copy(item['message']);
        if (item['valid'] != true || value['type'] != 'response') continue;
        final payload = value['payload'];
        if (isValidAssetPrepareErrorPayload(payload)) continue;
        final parsed = parseAssetPrepareSuccessPayload(
          value['method'] as String,
          payload,
        );
        final wire = switch (parsed) {
          AssetPrepareStatus status => status.toWire(),
          AssetPrepareJobRef ref => ref.toWire(),
          AssetPrepareCancelResult cancel => cancel.toWire(),
          AssetPrepareJob job => {'job': job.toWire()},
          _ => throw StateError('unexpected $parsed'),
        };
        expect(wire, payload, reason: id);
        valid += 1;
      }
      expect(valid, greaterThan(0));
      expect(cases.where((item) => item['valid'] == false), hasLength(7));
    });

    test('native fixture values decode exactly; nulls stay null', () {
      final partial = AssetPrepareStatus.fromWire(
        message('native-partial')['payload'],
      );
      expect(partial.native.state, AssetNativeState.partial);
      expect(
        [
          partial.native.required,
          partial.native.available,
          partial.native.missing,
          partial.native.generated,
        ],
        [3046, 620, 2426, 602],
      );
      expect(partial.native.ready, isFalse);
      // cache(F2 보조 추출)와 native는 따로다.
      expect(partial.cache.state, AssetCacheState.missing);
      final ready = AssetPrepareStatus.fromWire(
        message('native-ready')['payload'],
      );
      expect(ready.native.ready, isTrue);
      expect(ready.native.missing, 0);
      final unknown = AssetPrepareStatus.fromWire(
        message('assets.prepare.status-response')['payload'],
      );
      expect(unknown.native.state, AssetNativeState.unknown);
      expect(unknown.native.toWire(), {
        'state': 'unknown',
        'required': null,
        'available': null,
        'missing': null,
        'generated': null,
      });
      for (final id in ['native-false-ready', 'native-unknown-zero']) {
        expect(
          () => AssetPrepareStatus.fromWire(message(id)['payload']),
          throwsFormatException,
          reason: id,
        );
      }
    });

    test('Dart native/unit/stage/reason enums match the schema', () {
      final native = defs['native']['properties'] as Map<String, dynamic>;
      expect(
        AssetNativeState.values.map((item) => item.wireName).toSet(),
        _enum(native['state']),
      );
      expect((defs['native']['required'] as List).toSet(), {
        'state',
        'required',
        'available',
        'missing',
        'generated',
      });
      final job = defs['job']['properties'] as Map<String, dynamic>;
      expect(
        AssetPrepareUnit.values.map((item) => item.wireName).toSet(),
        _enum(job['unit']),
      );
      expect(_enum(job['stage']), contains('catalog'));
      expect(
        AssetPrepareStage.values.map((item) => item.wireName).toSet(),
        _enum(job['stage']),
      );
      expect(
        AssetPrepareReasonCode.values.map((item) => item.wireName).toSet(),
        _enum(job['reason_codes']['items']),
      );
      expect((defs['status']['required'] as List), contains('native'));
    });

    test('native strict rejection', () {
      Map<String, dynamic> with_(Map<String, Object?> native) =>
          message('native-partial')
            ..['payload']['native'] = {
              'state': 'partial',
              'required': 3046,
              'available': 620,
              'missing': 2426,
              'generated': 602,
              ...native,
            };
      accepts('partial', with_(const {}));
      rejects('sum mismatch', with_(const {'available': 621}));
      rejects(
        'ready with missing',
        with_(const {'state': 'ready', 'available': 3045, 'missing': 1}),
      );
      rejects(
        'partial without missing',
        with_(const {'available': 3046, 'missing': 0}),
      );
      rejects(
        'required 0',
        with_(const {'required': 0, 'available': 0, 'missing': 0}),
      );
      rejects(
        'unknown with counts',
        with_(const {
          'state': 'unknown',
          'available': null,
          'missing': null,
          'generated': null,
        }),
      );
      rejects(
        'missing with generated 0',
        with_(const {
          'state': 'missing',
          'required': null,
          'available': null,
          'missing': null,
          'generated': 0,
        }),
      );
      rejects('partial null counts', with_(const {'generated': null}));
      rejects('unknown state', with_(const {'state': 'complete'}));
      rejects('boolean count', with_(const {'missing': true}));
      rejects('double count', with_(const {'missing': 2426.0}));
      rejects('negative generated', with_(const {'generated': -1}));
      rejects('extra key', with_(const {'optional': 3}));
      rejects(
        'missing key',
        message('native-partial')..['payload']['native'].remove('generated'),
      );
      rejects(
        'status without native',
        message('native-partial')..['payload'].remove('native'),
      );
      rejects(
        'native not an object',
        message('native-partial')..['payload']['native'] = 'ready',
      );
      expect(
        () => AssetNativeStatus(
          state: AssetNativeState.ready,
          required: 3046,
          available: 3000,
          missing: 46,
          generated: 0,
        ),
        throwsFormatException,
      );
      expect(const AssetNativeStatus.unknown().required, isNull);
    });

    test('catalog stage uses files; extraction stages keep bundles', () {
      Map<String, dynamic> event(Map<String, Object?> changes) =>
          message('event-1')..['payload'].addAll(changes);
      accepts(
        'catalog files',
        event(const {
          'stage': 'catalog',
          'unit': 'files',
          'done': 0,
          'total': 4309,
        }),
      );
      rejects(
        'catalog bundles',
        event(const {'stage': 'catalog', 'unit': 'bundles'}),
      );
      rejects('icons files', event(const {'unit': 'files'}));
      rejects('unknown unit', event(const {'unit': 'images'}));
      accepts(
        'terminal keeps last unit',
        message('event-5')
          ..['payload']['unit'] = 'files'
          ..['payload']['state'] = 'partial'
          ..['payload']['reason_codes'] = ['native_assets_missing'],
      );
      rejects(
        'unknown reason',
        message('event-5')
          ..['payload']['state'] = 'partial'
          ..['payload']['reason_codes'] = ['native_missing'],
      );
      final catalog = AssetPrepareEvent.fromWire(
        event(const {
          'stage': 'catalog',
          'unit': 'files',
          'done': 12,
          'total': 4309,
        })['payload'],
      );
      expect(catalog.job.unit, AssetPrepareUnit.files);
      expect(catalog.toWire()['unit'], 'files');
      expect(
        () => AssetPrepareJob(
          jobId: 'a',
          generation: 1,
          sequence: 1,
          state: AssetPrepareJobState.running,
          stage: AssetPrepareStage.catalog,
          done: 0,
          total: null,
          created: null,
          available: 0,
          reused: null,
          failed: null,
          reasonCodes: const [],
        ),
        throwsFormatException,
        reason: 'catalog stage defaults to bundles → rejected',
      );
    });
  });

  group('mock', () {
    test(
      'default native is ready (alpha-1 bundle) and the job has no catalog stage',
      () async {
        final mock = MockAssetPreparation(
          step: const Duration(milliseconds: 1),
        );
        addTearDown(mock.dispose);
        final status = await mock.assetPrepareStatus();
        expect(status.native.state, AssetNativeState.ready);
        expect(status.native.missing, 0);
        final events = await _runJob(mock);
        expect(
          events.map((event) => event.job.stage),
          isNot(contains(AssetPrepareStage.catalog)),
        );
        expect(
          events.every((event) => event.job.unit == AssetPrepareUnit.bundles),
          isTrue,
        );
        expect(events.last.job.state, AssetPrepareJobState.succeeded);
        expect(events.last.job.reasonCodes, isEmpty);
      },
    );

    test(
      'partial native: catalog files stage, F2 counts unchanged, retry stays partial',
      () async {
        final mock = MockAssetPreparation(
          step: const Duration(milliseconds: 1),
          nativeCatalog: MockNativeCatalog.partial,
        );
        addTearDown(mock.dispose);
        for (var attempt = 0; attempt < 2; attempt++) {
          final events = await _runJob(mock);
          final catalog = [
            for (final event in events)
              if (event.job.stage == AssetPrepareStage.catalog) event.job,
          ];
          expect(catalog, hasLength(2), reason: 'attempt $attempt');
          expect(
            catalog.every((job) => job.unit == AssetPrepareUnit.files),
            isTrue,
          );
          expect(catalog.last.done, mockNativeCatalogEntries);
          expect(catalog.last.total, mockNativeCatalogEntries);
          final terminal = events.last.job;
          expect(terminal.state, AssetPrepareJobState.partial);
          expect(terminal.unit, AssetPrepareUnit.files);
          expect(terminal.reasonCodes, [
            AssetPrepareReasonCode.nativeAssetsMissing,
          ]);
          // F2 수(보조 추출)는 native 수와 섞이지 않는다.
          expect(terminal.available, 16);
          expect(terminal.failed, 0);
          final status = await mock.assetPrepareStatus();
          expect(status.cache.state, AssetCacheState.ready);
          expect(status.native.toWire(), _partialNative().toWire());
          expect(status.native.available, isNot(terminal.available));
        }
      },
    );

    test('partial extraction and partial native keep both reasons', () async {
      final mock = MockAssetPreparation(
        scenario: MockAssetPreparationScenario.extractPartial,
        step: const Duration(milliseconds: 1),
        nativeCatalog: MockNativeCatalog.partial,
      );
      addTearDown(mock.dispose);
      final events = await _runJob(mock);
      expect(events.last.job.reasonCodes, [
        AssetPrepareReasonCode.assetsMissing,
        AssetPrepareReasonCode.nativeAssetsMissing,
      ]);
      expect(events.last.job.failed, 2);
    });

    test('unknown native keeps all counts null', () async {
      final mock = MockAssetPreparation(
        nativeCatalog: MockNativeCatalog.unknown,
      );
      addTearDown(mock.dispose);
      final status = await mock.assetPrepareStatus();
      expect(status.native.state, AssetNativeState.unknown);
      expect(status.native.required, isNull);
      expect(status.native.generated, isNull);
      // 엄격 해독과 왕복한다.
      expect(
        AssetPrepareStatus.fromWire(status.toWire()).toWire(),
        status.toWire(),
      );
    });

    test('controller keeps native next to cache without merging', () async {
      final mock = MockAssetPreparation(
        scenario: MockAssetPreparationScenario.ready,
        nativeCatalog: MockNativeCatalog.partial,
      );
      addTearDown(mock.dispose);
      final controller = AssetPreparationController(mock);
      addTearDown(controller.dispose);
      await controller.refresh();
      expect(controller.value.ready, isTrue, reason: 'cache.ready (F2)');
      expect(controller.value.nativeReady, isFalse);
      expect(controller.value.native?.missing, 2426);
      expect(controller.value.cache?.icons, 12);
    });
  });

  group('display switch rules', () {
    test('1.0 default shows the native catalog row (R-19-FIRST-RUN-UI)', () {
      expect(firstRunNativeDisplayDefault, isTrue);
      expect(firstRunShowsNative, isTrue);
      expect(firstRunVisibleStageRows, [
        AssetPrepareStage.icons,
        AssetPrepareStage.sprites,
        AssetPrepareStage.fonts,
        AssetPrepareStage.catalog,
      ]);
      expect(firstRunStageNames[AssetPrepareStage.catalog], '필수 인식 자료');
      expect(firstRunStageRowsWith(plana: true), [
        AssetPrepareStage.icons,
        AssetPrepareStage.sprites,
        AssetPrepareStage.fonts,
        AssetPrepareStage.plana,
        AssetPrepareStage.catalog,
      ]);
    });

    test('switch off (alpha-1) hides native everywhere', () {
      debugFirstRunShowsNativeOverride = false;
      expect(firstRunShowsNative, isFalse);
      expect(firstRunVisibleStageRows, firstRunStageRows);
      expect(firstRunNativeLine(_partialNative()), isNull);
      expect(firstRunNativeLine(const AssetNativeStatus.unknown()), isNull);
      expect(
        firstRunShownReasons(const [
          AssetPrepareReasonCode.assetsMissing,
          AssetPrepareReasonCode.nativeAssetsMissing,
        ]),
        [AssetPrepareReasonCode.assetsMissing],
      );
      expect(
        firstRunShownState(
          _outcome(AssetPrepareJobState.partial, const [
            AssetPrepareReasonCode.nativeAssetsMissing,
          ]),
        ),
        AssetPrepareJobState.succeeded,
      );
      expect(
        firstRunShownState(
          _outcome(AssetPrepareJobState.partial, const [
            AssetPrepareReasonCode.assetsMissing,
            AssetPrepareReasonCode.nativeAssetsMissing,
          ]),
        ),
        AssetPrepareJobState.partial,
      );
      expect(firstRunShownActivity(AssetPrepareStage.catalog), '마무리하는 중');
      expect(firstRunShowsStageCount(AssetPrepareStage.catalog), isFalse);
      expect(firstRunShowsStageCount(AssetPrepareStage.icons), isTrue);
    });

    test('alpha-2 switch shows native lines, rows and reasons', () {
      debugFirstRunShowsNativeOverride = true;
      expect(firstRunVisibleStageRows, [
        ...firstRunStageRows,
        AssetPrepareStage.catalog,
      ]);
      expect(
        firstRunNativeLine(_partialNative()),
        '스캔 필수 인식 자료 620 / 3,046 · 없음 2,426 · 이 PC에서 만듦 602',
      );
      expect(
        firstRunNativeLine(const AssetNativeStatus.unknown()),
        '스캔 필수 인식 자료 —',
      );
      expect(
        firstRunShownState(
          _outcome(AssetPrepareJobState.partial, const [
            AssetPrepareReasonCode.nativeAssetsMissing,
          ]),
        ),
        AssetPrepareJobState.partial,
      );
      expect(
        firstRunShownActivity(AssetPrepareStage.catalog),
        '스캔 인식 자료를 확인하는 중',
      );
      expect(
        firstRunProgressSuffix(4309, unit: AssetPrepareUnit.files),
        '/ 4,309개 파일',
      );
      expect(firstRunProgressSuffix(null), '개 번들');
      expect(
        firstRunNativePartialLead(2426),
        '스캔에 필요한 인식 자료 2,426개가 아직 없어 스캔을 시작할 수 없습니다.',
      );
    });
  });

  group('first run ②', () {
    Future<(MockAssetPreparation, AssetPreparationController)> setup(
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final mock = MockAssetPreparation(
        step: _step,
        nativeCatalog: MockNativeCatalog.partial,
      );
      addTearDown(mock.dispose);
      final controller = AssetPreparationController(mock);
      addTearDown(controller.dispose);
      await controller.refresh();
      return (mock, controller);
    }

    Widget panel(AssetPreparationController controller) => _panelHost(
      FirstRunPanel(
        entry: FirstRunEntry.full,
        initialStep: FirstRunStep.images,
        preparation: controller,
        repository: null,
        onClose: () {},
        onAccountCreated: (_) {},
      ),
    );

    bool inCatalog(AssetPreparationController controller) =>
        controller.value.job?.stage == AssetPrepareStage.catalog;

    testWidgets('alpha-1: native partial shows only supplemental done', (
      tester,
    ) async {
      debugFirstRunShowsNativeOverride = false;
      final (_, controller) = await setup(tester);
      await tester.pumpWidget(panel(controller));
      await tester.pump();
      await _pumpWhile(tester, () => !inCatalog(controller));
      expect(
        find.byKey(const ValueKey('first-run-stage-catalog')),
        findsNothing,
      );
      expect(find.textContaining('인식 자료'), findsNothing);
      expect(_text(tester, 'first-run-progress-caption'), contains('마무리하는 중'));
      expect(find.textContaining('파일'), findsNothing);
      expect(_text(tester, 'first-run-stage-fonts-count'), '1 / 1');
      expect(tester.takeException(), isNull);

      await _pumpWhile(tester, () => controller.value.preparing);
      await tester.pump();
      expect(controller.value.lastResult?.state, AssetPrepareJobState.partial);
      expect(_text(tester, 'first-run-lead-text'), '스캔용 그림 준비를 마쳤습니다.');
      expect(
        _text(tester, 'first-run-progress-caption'),
        '만든 16 · 재사용 0 · 실패 0',
      );
      expect(find.byKey(const ValueKey('first-run-native-line')), findsNothing);
      expect(
        find.byKey(const ValueKey('first-run-images-retry')),
        findsNothing,
      );
      expect(find.textContaining('인식 자료'), findsNothing);
      expect(find.text('일부 실패'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('alpha-2 switch: catalog row, files unit, native line', (
      tester,
    ) async {
      debugFirstRunShowsNativeOverride = true;
      final (_, controller) = await setup(tester);
      await tester.pumpWidget(panel(controller));
      await tester.pump();
      await _pumpWhile(tester, () => !inCatalog(controller));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('first-run-stage-catalog')),
        findsOneWidget,
      );
      expect(
        _text(tester, 'first-run-progress-suffix'),
        '/ ${firstRunGrouped(mockNativeCatalogEntries)}개 파일',
      );
      expect(
        _text(tester, 'first-run-progress-caption'),
        contains('스캔 인식 자료를 확인하는 중'),
      );
      expect(tester.takeException(), isNull);

      await _pumpWhile(tester, () => controller.value.preparing);
      await tester.pump();
      expect(
        _text(tester, 'first-run-lead-text'),
        firstRunNativePartialLead(2426),
      );
      expect(
        _text(tester, 'first-run-progress-caption'),
        '만든 16 · 재사용 0 · 실패 0 · 스캔에 필요한 인식 자료 일부가 없음',
      );
      expect(
        _text(tester, 'first-run-native-line'),
        '스캔 필수 인식 자료 620 / 3,046 · 없음 2,426 · 이 PC에서 만듦 602',
      );
      expect(_text(tester, 'first-run-stage-catalog-count'), '620 · 2,426개 없음');
      expect(_text(tester, 'first-run-stage-icons-count'), '12');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      '②만: alpha-1 closes on native-only partial; switch on keeps it',
      (tester) async {
        for (final show in [false, true]) {
          debugFirstRunShowsNativeOverride = show;
          final (_, controller) = await setup(tester);
          var closed = 0;
          await tester.pumpWidget(
            _panelHost(
              FirstRunPanel(
                key: ValueKey('images-only-$show'),
                entry: FirstRunEntry.imagesOnly,
                preparation: controller,
                repository: null,
                onClose: () => closed += 1,
                onAccountCreated: (_) {},
              ),
            ),
          );
          await tester.pump();
          await tester.pump();
          await _pumpWhile(tester, () => controller.value.preparing);
          await tester.pump();
          expect(closed, show ? 0 : 1, reason: 'show=$show');
          expect(
            find.byKey(const ValueKey('first-run-native-line')),
            show ? findsOneWidget : findsNothing,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('settings', () {
    Future<void> pump(WidgetTester tester, MockAppService service) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: BAPlannerTheme.dark(),
          home: Scaffold(
            body: SettingsPage(
              service: service,
              onOpenScan: () {},
              onOpenDiagnostics: () {},
              onProfileChanged: () {},
              onRecoveryCompleted: () {},
              folderPicker: _NoPicker(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('images row shows native only with the switch on', (
      tester,
    ) async {
      for (final show in [false, true]) {
        debugFirstRunShowsNativeOverride = show;
        final service = MockAppService(
          assetPreparationScenario: MockAssetPreparationScenario.ready,
          assetPreparationStep: _step,
        );
        addTearDown(service.dispose);
        service.assetPreparationMock.nativeCatalog = MockNativeCatalog.partial;
        await pump(tester, service);
        final text = _text(tester, 'settings-images-description');
        expect(text, contains('준비됨'), reason: 'show=$show');
        if (show) {
          expect(
            text,
            endsWith(
              '준비됨 · 스캔 필수 인식 자료 620 / 3,046 · 없음 2,426 · 이 PC에서 만듦 602',
            ),
          );
        } else {
          expect(text, isNot(contains('인식 자료')));
          expect(text, isNot(contains('3,046')));
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  group('scan pre-block', () {
    test('asset_manifest_invalid marks recognition assets missing', () async {
      final service = _BlockedScanService();
      addTearDown(service.dispose);
      final controller = ScanSessionController(service: service);
      addTearDown(controller.dispose);
      await controller.refreshPreparation();
      expect(controller.recognitionAssetsMissing, isTrue);
      expect(controller.targets, isEmpty);
      expect(scanStartBlock(controller), ScanStartBlock.recognitionAssets);
      expect(
        scanStartNote(ScanStartBlock.recognitionAssets, controller),
        scanRecognitionAssetsMissingNote,
      );
      expect(
        scanRecognitionAssetsMissingNote,
        startsWith('스캔에 필요한 인식 자료가 준비되지 않았습니다'),
      );

      // 다른 오류는 선차단이 아니다.
      final plain = MockAppService();
      addTearDown(plain.dispose);
      final other = ScanSessionController(service: plain);
      addTearDown(other.dispose);
      await other.refreshPreparation();
      expect(other.recognitionAssetsMissing, isFalse);
      expect(scanStartBlock(other), isNot(ScanStartBlock.recognitionAssets));
    });

    final views = <(String, MockAppService Function())>[
      ('pick view', _BlockedScanService.new),
      ('first scan view', _BlockedFirstScanService.new),
    ];
    for (final (label, factory) in views) {
      testWidgets('scan tab shows the notice ($label, 1280×720)', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final service = factory();
        addTearDown(service.dispose);
        await tester.pumpWidget(BAPlannerApp(service: service));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('top-tab-scan')));
        await tester.pumpAndSettle();
        expect(find.text(scanRecognitionAssetsMissingNote), findsWidgets);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
