// X2AA(XB33 `contracts/plana-assets-v1.md` 55~63 · asset-preparation schema, 사용자 결정 2026-10-31): `assets.prepare`의
// `plana` 단계(`unit: files`) · 사유 `plana_assets_missing` · `plana_pin_mismatch` · status 선택 키 `plana`(상태 · 수만, 경로
// 담지 않음) 읽기, 계약 fixture 세 상태를 status `plana`로 감싸 읽기, 모양 틀림 = 형식 오류. 첫 실행 ②: plana가 없으면 줄 0,
// 진행 중 줄 · 진행 설명, 성공, missing · pin_mismatch partial → 완료로 보임 + 그 줄에만 사유, native와 함께, assets_missing과
// 함께(지금 규칙), 앱 진입(②만 닫힘 · 첫 실행 판단) 막힘 0, 1280×720 넘침 0. Mock 합성 값만(실제 게임 · 사용자 폴더 0).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/mock_asset_preparation.dart';
import 'package:ba_planner_v7/ui/first_run/asset_preparation_controller.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_modal.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _step = Duration(milliseconds: 20);

const _missingText = '프라나 그림 원본을 찾지 못함';
const _pinText = '게임 버전과 프라나 자료가 맞지 않음';

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> _copy(Object? value) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);

/// asset-preparation fixture의 status 응답 payload(plana 없음 — 예전 모양).
Map<String, dynamic> _baseStatus() {
  final fixture = _json('../contracts/fixtures/asset_preparation_v1.json');
  final status = (fixture['cases'] as List)
      .cast<Map<String, dynamic>>()
      .firstWhere((item) => item['id'] == 'assets.prepare.status-response');
  return _copy((status['message'] as Map)['payload']);
}

/// plana fixture의 세 상태 payload(id 끝: missing · ready · pin_mismatch).
Map<String, Map<String, dynamic>> _planaPayloads() {
  final fixture = _json('../contracts/fixtures/plana_assets_v1.json');
  return {
    for (final response
        in (fixture['responses'] as List).cast<Map<String, dynamic>>())
      (response['id'] as String).replaceFirst('fixture-', ''): _copy(
        response['payload'],
      ),
  };
}

AssetPreparationOutcome _outcome(
  AssetPrepareJobState state,
  List<AssetPrepareReasonCode> reasons,
) => AssetPreparationOutcome(
  state: state,
  created: 16,
  reused: 0,
  failed: 2,
  available: 16,
  reasonCodes: reasons,
);

Future<void> _pumpWhile(WidgetTester tester, bool Function() waiting) async {
  for (var attempt = 0; attempt < 400 && waiting(); attempt++) {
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

/// 단계 줄의 상태 글자(이름 · 상태 · 수 중 가운데).
String _rowLabel(WidgetTester tester, AssetPrepareStage stage) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byKey(ValueKey('first-run-stage-${stage.wireName}')),
        matching: find.byType(Text),
      ),
    )
    .elementAt(1)
    .data!;

Finder _row(AssetPrepareStage stage) =>
    find.byKey(ValueKey('first-run-stage-${stage.wireName}'));

Widget _panelHost(Widget panel) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: BAPlannerTheme.dark(),
  home: Scaffold(body: Center(child: panel)),
);

void main() {
  // R-19-FIRST-RUN-UI: 1.0 기본은 필수 인식 자료 줄을 켠다. 이 파일은 native 표시와 무관한 규칙을 보므로 끈 상태로
  // 고정한다(켠 상태 · 1.0 기본값은 asset_preparation_native_f2n_test가 본다).
  setUp(() => debugFirstRunShowsNativeOverride = false);
  tearDown(() => debugFirstRunShowsNativeOverride = null);

  group('contract', () {
    test('stage plana · unit files · two reasons', () {
      expect(AssetPrepareStage.fromWire('plana'), AssetPrepareStage.plana);
      expect(
        AssetPrepareUnit.forStage(
          AssetPrepareStage.plana,
          AssetPrepareUnit.bundles,
        ),
        AssetPrepareUnit.files,
      );
      expect(
        AssetPrepareReasonCode.fromWire('plana_assets_missing'),
        AssetPrepareReasonCode.planaAssetsMissing,
      );
      expect(
        AssetPrepareReasonCode.fromWire('plana_pin_mismatch'),
        AssetPrepareReasonCode.planaPinMismatch,
      );
      final event = AssetPrepareEvent.fromWire({
        'event_kind': 'progress',
        'job_id': 'job-1',
        'generation': 1,
        'sequence': 4,
        'state': 'running',
        'stage': 'plana',
        'done': 1,
        'total': 2,
        'unit': 'files',
        'created': null,
        'available': 16,
        'reused': null,
        'failed': null,
        'reason_codes': <String>[],
      });
      expect(event.job.stage, AssetPrepareStage.plana);
      expect(event.job.unit, AssetPrepareUnit.files);
      expect(
        () =>
            AssetPrepareEvent.fromWire({...event.toWire(), 'unit': 'bundles'}),
        throwsFormatException,
      );
      final terminal = AssetPrepareJob.fromWire({
        ...event.job.toWire(),
        'state': 'partial',
        'stage': 'complete',
        'reason_codes': ['assets_missing', 'plana_pin_mismatch'],
      });
      expect(terminal.reasonCodes, [
        AssetPrepareReasonCode.assetsMissing,
        AssetPrepareReasonCode.planaPinMismatch,
      ]);
    });

    test('status without plana keeps the old shape', () {
      final base = _baseStatus();
      expect(base.containsKey('plana'), isFalse);
      final status = AssetPrepareStatus.fromWire(base);
      expect(status.plana, isNull);
      expect(status.toWire(), base);
      expect(
        isValidAssetPrepareSuccessPayload(assetPrepareStatusMethod, base),
        isTrue,
      );
    });

    test('fixture states wrapped as status plana: state and counts only', () {
      final payloads = _planaPayloads();
      expect(payloads.keys.toSet(), {'missing', 'ready', 'pin_mismatch'});
      final expected = {
        'ready': (AssetPlanaState.ready, 2, 0),
        'missing': (AssetPlanaState.missing, 0, null),
        'pin_mismatch': (AssetPlanaState.pinMismatch, 0, 2),
      };
      for (final MapEntry(:key, value: (state, available, failed))
          in expected.entries) {
        final wire = {..._baseStatus(), 'plana': payloads[key]};
        for (final method in [
          assetPrepareStatusMethod,
          assetPrepareGameDirSetMethod,
        ]) {
          expect(
            isValidAssetPrepareSuccessPayload(method, wire),
            isTrue,
            reason: '$method $key',
          );
        }
        final plana = AssetPrepareStatus.fromWire(wire).plana!;
        expect(plana.state, state, reason: key);
        expect(plana.required, 2, reason: key);
        expect(plana.available, available, reason: key);
        expect(plana.failed, failed, reason: key);
        expect(plana.ready, state == AssetPlanaState.ready, reason: key);
        // 경로는 모델에 없다: 예전 모양으로만 다시 쓰고, 어디에도 경로 문자열이 남지 않는다.
        final rewritten = AssetPrepareStatus.fromWire(wire).toWire();
        expect(rewritten.containsKey('plana'), isFalse, reason: key);
        expect(jsonEncode(rewritten), isNot(contains('synthetic-plana')));
        expect('$plana', isNot(contains('synthetic-plana')));
      }
    });

    test('plana shape errors are format errors without the path', () {
      final payloads = _planaPayloads();
      Map<String, dynamic> wire(
        String state,
        void Function(Map<String, dynamic> plana) change,
      ) {
        final plana = _copy(payloads[state]);
        change(plana);
        return {..._baseStatus(), 'plana': plana};
      }

      final bad = <String, Map<String, dynamic>>{
        'extra key': wire('ready', (p) => p['clips'] = 37),
        'missing key': wire('ready', (p) => p.remove('atlas')),
        'format 2': wire('ready', (p) => p['format_version'] = 2),
        'unknown state': wire('ready', (p) => p['state'] = 'partial'),
        'unknown reason': wire('missing', (p) => p['reason'] = 'gone'),
        'required 3': wire('ready', (p) => p['required'] = 3),
        'available 1': wire('missing', (p) => p['available'] = 1),
        'ready failed 2': wire('ready', (p) => p['failed'] = 2),
        'ready no pin': wire('ready', (p) => p['source_pin_id'] = null),
        'ready no texture': wire('ready', (p) => p['texture'] = null),
        'missing texture': wire(
          'missing',
          (p) => p['texture'] = payloads['ready']!['texture'],
        ),
        'pin reason': wire(
          'pin_mismatch',
          (p) => p['reason'] = 'assets_not_prepared',
        ),
        'pin failed 0': wire('pin_mismatch', (p) => p['failed'] = 0),
        'bad hash': wire('ready', (p) => p['source_pin_id'] = 'ABC'),
        'bad source': wire(
          'ready',
          (p) => (p['actual_source'] as Map)['mip_count'] = 0,
        ),
        'control in path': wire(
          'ready',
          (p) => (p['texture'] as Map)['path'] = 'Z:/synthetic-plana/\ntex.png',
        ),
        'not an object': {..._baseStatus(), 'plana': 'ready'},
      };
      for (final MapEntry(:key, :value) in bad.entries) {
        expect(
          isValidAssetPrepareSuccessPayload(assetPrepareStatusMethod, value),
          isFalse,
          reason: key,
        );
        try {
          AssetPrepareStatus.fromWire(value);
          fail('$key must be rejected');
        } on FormatException catch (error) {
          expect('$error', isNot(contains('synthetic-plana')), reason: key);
        }
      }
    });

    test('Mock default has no plana', () async {
      final mock = MockAssetPreparation(step: _step);
      addTearDown(mock.dispose);
      expect((await mock.assetPrepareStatus()).plana, isNull);
    });
  });

  group('rules', () {
    test(
      'plana-only partial is shown as done; other reasons keep the rule',
      () {
        const missing = AssetPrepareReasonCode.planaAssetsMissing;
        const pin = AssetPrepareReasonCode.planaPinMismatch;
        const native = AssetPrepareReasonCode.nativeAssetsMissing;
        const assets = AssetPrepareReasonCode.assetsMissing;
        const partial = AssetPrepareJobState.partial;
        const done = AssetPrepareJobState.succeeded;
        for (final (reasons, shownOff, shownOn) in [
          ([missing], done, done),
          ([pin], done, done),
          ([missing, native], done, partial),
          ([assets, missing], partial, partial),
          ([assets, pin, native], partial, partial),
        ]) {
          debugFirstRunShowsNativeOverride = false;
          expect(
            firstRunShownState(_outcome(partial, reasons)),
            shownOff,
            reason: 'off $reasons',
          );
          debugFirstRunShowsNativeOverride = true;
          expect(
            firstRunShownState(_outcome(partial, reasons)),
            shownOn,
            reason: 'on $reasons',
          );
        }
        debugFirstRunShowsNativeOverride = false;
        expect(firstRunShownReasons([assets, missing, pin]), [assets]);
        expect(firstRunStageNames[AssetPrepareStage.plana], '프라나 그림');
        expect(
          firstRunShownActivity(AssetPrepareStage.plana),
          '프라나가 나올 준비를 하는 중',
        );
        expect(firstRunShowsStageCount(AssetPrepareStage.plana), isTrue);
        expect(
          firstRunPlanaReasonText(_outcome(partial, [missing]), null),
          _missingText,
        );
        expect(
          firstRunPlanaReasonText(_outcome(partial, [pin]), null),
          _pinText,
        );
        expect(
          firstRunPlanaReasonText(
            null,
            const AssetPlanaStatus(
              state: AssetPlanaState.pinMismatch,
              required: 2,
              available: 0,
              failed: 2,
            ),
          ),
          _pinText,
        );
        expect(
          firstRunPlanaReasonText(
            _outcome(done, const []),
            const AssetPlanaStatus(
              state: AssetPlanaState.ready,
              required: 2,
              available: 2,
              failed: 0,
            ),
          ),
          isNull,
        );
        expect(firstRunStageRowsWith(plana: false), firstRunStageRows);
        expect(firstRunStageRowsWith(plana: true), [
          ...firstRunStageRows,
          AssetPrepareStage.plana,
        ]);
      },
    );

    test('app entry is decided by the cache only', () async {
      final mock = MockAssetPreparation(
        step: _step,
        scenario: MockAssetPreparationScenario.ready,
        planaAssets: MockPlanaAssets.missing,
      );
      addTearDown(mock.dispose);
      final controller = AssetPreparationController(mock);
      addTearDown(controller.dispose);
      await controller.refresh();
      final value = controller.value;
      expect(value.plana?.state, AssetPlanaState.missing);
      expect(value.ready, isTrue);
      expect(value.nativeReady, isTrue);
      expect(
        decideFirstRun(
          launch: FirstRunLaunch.auto,
          hasAccount: true,
          cache: value.cache?.state,
        ),
        isNull,
      );
    });
  });

  group('first run ②', () {
    Future<AssetPreparationController> setup(
      WidgetTester tester, {
      MockPlanaAssets plana = MockPlanaAssets.none,
      MockAssetPreparationScenario scenario =
          MockAssetPreparationScenario.firstRun,
      MockNativeCatalog native = MockNativeCatalog.ready,
    }) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final mock = MockAssetPreparation(
        step: _step,
        scenario: scenario,
        nativeCatalog: native,
        planaAssets: plana,
      );
      addTearDown(mock.dispose);
      final controller = AssetPreparationController(mock);
      addTearDown(controller.dispose);
      await controller.refresh();
      return controller;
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

    Future<void> runToEnd(
      WidgetTester tester,
      AssetPreparationController controller,
    ) async {
      await tester.pumpWidget(panel(controller));
      await tester.pump();
      await _pumpWhile(tester, () => !controller.value.preparing);
      await _pumpWhile(tester, () => controller.value.preparing);
      await tester.pump();
    }

    void expectNotAFailure(WidgetTester tester) {
      expect(_text(tester, 'first-run-lead-text'), '스캔용 그림 준비를 마쳤습니다.');
      expect(
        _text(tester, 'first-run-progress-caption'),
        isNot(contains('프라나')),
      );
      expect(
        find.byKey(const ValueKey('first-run-images-retry')),
        findsNothing,
      );
      expect(find.text('일부 실패'), findsNothing);
      expect(find.text('실패'), findsNothing);
    }

    testWidgets('no plana: no row, old totals', (tester) async {
      final controller = await setup(tester);
      final stages = <AssetPrepareStage>{};
      controller.addListener(() {
        final stage = controller.value.job?.stage;
        if (stage != null) stages.add(stage);
      });
      await runToEnd(tester, controller);
      expect(stages, isNot(contains(AssetPrepareStage.plana)));
      expect(controller.value.plana, isNull);
      expect(_row(AssetPrepareStage.plana), findsNothing);
      expect(find.textContaining('프라나'), findsNothing);
      expect(_text(tester, 'first-run-progress-number'), '16');
      expect(
        _text(tester, 'first-run-progress-caption'),
        '만든 16 · 재사용 0 · 실패 0',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('ready: active row with files, then done; rows add up', (
      tester,
    ) async {
      final controller = await setup(tester, plana: MockPlanaAssets.ready);
      await tester.pumpWidget(panel(controller));
      await tester.pump();
      // 시작 전부터 status `plana`가 있어 줄이 '대기'로 보인다.
      expect(_row(AssetPrepareStage.plana), findsOneWidget);
      await _pumpWhile(
        tester,
        () =>
            controller.value.job?.stage != AssetPrepareStage.plana ||
            controller.value.job?.done != 1,
      );
      await tester.pump();
      expect(_rowLabel(tester, AssetPrepareStage.plana), '만드는 중');
      expect(_text(tester, 'first-run-stage-plana-count'), '1 / 2');
      expect(_rowLabel(tester, AssetPrepareStage.fonts), '완료');
      expect(_text(tester, 'first-run-progress-number'), '1');
      expect(_text(tester, 'first-run-progress-suffix'), '/ 2개 파일');
      expect(_text(tester, 'first-run-progress-caption'), '프라나가 나올 준비를 하는 중');
      expect(tester.takeException(), isNull);

      await _pumpWhile(tester, () => controller.value.preparing);
      await tester.pump();
      expect(
        controller.value.lastResult?.state,
        AssetPrepareJobState.succeeded,
      );
      expectNotAFailure(tester);
      expect(_rowLabel(tester, AssetPrepareStage.plana), '완료');
      expect(_text(tester, 'first-run-stage-plana-count'), '2');
      // X2Z(사용자 결정 20:19): 끝 합계는 화면에서 plana 2개를 뺀 값 = 추출 줄 수의 합(프라나 줄은 따로 2).
      final rows = [
        for (final stage in firstRunStageRowsWith(plana: false))
          int.parse(_text(tester, 'first-run-stage-${stage.wireName}-count')),
      ];
      expect(_text(tester, 'first-run-progress-number'), '16');
      expect(rows.fold(0, (sum, count) => sum + count), 16);
      expect(
        _text(tester, 'first-run-progress-caption'),
        '만든 16 · 재사용 0 · 실패 0',
      );
      expect(tester.takeException(), isNull);
    });

    for (final (plana, reason, text) in [
      (
        MockPlanaAssets.missing,
        AssetPrepareReasonCode.planaAssetsMissing,
        _missingText,
      ),
      (
        MockPlanaAssets.pinMismatch,
        AssetPrepareReasonCode.planaPinMismatch,
        _pinText,
      ),
    ]) {
      testWidgets('${plana.name}: partial shown as done, reason on the row', (
        tester,
      ) async {
        final controller = await setup(tester, plana: plana);
        await runToEnd(tester, controller);
        final result = controller.value.lastResult!;
        expect(result.state, AssetPrepareJobState.partial);
        expect(result.reasonCodes, [reason]);
        expect(result.failed, 2);
        expectNotAFailure(tester);
        expect(_rowLabel(tester, AssetPrepareStage.plana), '건너뜀');
        expect(_text(tester, 'first-run-stage-plana-count'), text);
        expect(find.text(text), findsOneWidget);
        // 받은 합계에는 그림 2개가 실패로 있지만(계약), 화면은 plana 수를 빼고 보인다(X2Z, 사용자 결정 20:19).
        expect(result.failed, 2);
        expect(_text(tester, 'first-run-progress-number'), '16');
        expect(
          _text(tester, 'first-run-progress-caption'),
          '만든 16 · 재사용 0 · 실패 0',
        );
        expect(_rowLabel(tester, AssetPrepareStage.icons), '완료');
        expect(tester.takeException(), isNull);
        // 앱 진입: 다음(계정 만들기)으로 넘어갈 수 있다.
        await tester.tap(find.byKey(const ValueKey('first-run-next')));
        await tester.pump();
        expect(find.byKey(const ValueKey('first-run-account')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('with native partial: both reflected', (tester) async {
      for (final show in [false, true]) {
        debugFirstRunShowsNativeOverride = show;
        final controller = await setup(
          tester,
          plana: MockPlanaAssets.missing,
          native: MockNativeCatalog.partial,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await runToEnd(tester, controller);
        expect(controller.value.lastResult?.reasonCodes, [
          AssetPrepareReasonCode.planaAssetsMissing,
          AssetPrepareReasonCode.nativeAssetsMissing,
        ]);
        if (show) {
          expect(
            _text(tester, 'first-run-lead-text'),
            firstRunNativePartialLead(2426),
          );
          expect(
            _text(tester, 'first-run-progress-caption'),
            '만든 16 · 재사용 0 · 실패 0 · 스캔에 필요한 인식 자료 일부가 없음',
          );
          expect(_row(AssetPrepareStage.catalog), findsOneWidget);
        } else {
          expectNotAFailure(tester);
          expect(_row(AssetPrepareStage.catalog), findsNothing);
        }
        expect(_text(tester, 'first-run-stage-plana-count'), _missingText);
        expect(tester.takeException(), isNull, reason: 'show=$show');
      }
    });

    testWidgets('with assets_missing: the current partial rule', (
      tester,
    ) async {
      final controller = await setup(
        tester,
        plana: MockPlanaAssets.missing,
        scenario: MockAssetPreparationScenario.extractPartial,
      );
      await runToEnd(tester, controller);
      final result = controller.value.lastResult!;
      expect(result.reasonCodes, [
        AssetPrepareReasonCode.assetsMissing,
        AssetPrepareReasonCode.planaAssetsMissing,
      ]);
      expect(result.failed, 4);
      // X2Z: 문구 · 결과 줄의 실패 수에서 프라나 그림 2개를 뺀다.
      expect(
        _text(tester, 'first-run-lead-text'),
        '스캔용 그림 2개를 만들지 못했습니다. 그대로 다음 단계로 넘어가도 됩니다.',
      );
      expect(
        _text(tester, 'first-run-progress-caption'),
        '만든 14 · 재사용 0 · 실패 2 · 원본 파일을 찾지 못함',
      );
      expect(
        find.byKey(const ValueKey('first-run-images-retry')),
        findsOneWidget,
      );
      expect(_rowLabel(tester, AssetPrepareStage.icons), '일부 실패');
      expect(_text(tester, 'first-run-stage-plana-count'), _missingText);
      expect(tester.takeException(), isNull);
    });

    testWidgets('②만 closes on plana-only partial, stays with assets_missing', (
      tester,
    ) async {
      for (final (scenario, closes) in [
        (MockAssetPreparationScenario.stale, 1),
        (MockAssetPreparationScenario.extractPartial, 0),
      ]) {
        final controller = await setup(
          tester,
          plana: MockPlanaAssets.pinMismatch,
          scenario: scenario,
        );
        var closed = 0;
        await tester.pumpWidget(
          _panelHost(
            FirstRunPanel(
              key: ValueKey('images-only-${scenario.name}'),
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
        expect(
          controller.value.lastResult?.reasonCodes,
          contains(AssetPrepareReasonCode.planaPinMismatch),
        );
        expect(closed, closes, reason: scenario.name);
        expect(find.textContaining('프라나'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    });
  });
}
