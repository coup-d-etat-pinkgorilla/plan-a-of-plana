// X2Z(사용자 결정 2026-10-31 20:19): 첫 실행 결과 줄 · 합계 문구에서 프라나 그림 수를 뺀다. 백엔드 합계는 계약대로(plana
// 2가 더해진 값) 받고 화면에서만 뺀다. 규칙([firstRunOutcomeWithoutPlana]) + ② 화면: plana 없음 · 준비됨 · 실패만 ·
// 다른 실패(assets_missing)와 함께. Mock 합성 값만.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/mock_asset_preparation.dart';
import 'package:ba_planner_v7/ui/first_run/asset_preparation_controller.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_modal.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _step = Duration(milliseconds: 20);

AssetPreparationOutcome _outcome({
  AssetPrepareJobState state = AssetPrepareJobState.succeeded,
  int? created = 18,
  int? reused = 0,
  int? failed = 0,
  int available = 18,
  List<AssetPrepareReasonCode> reasons = const [],
}) => AssetPreparationOutcome(
  state: state,
  created: created,
  reused: reused,
  failed: failed,
  available: available,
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

void main() {
  group('X2Z 규칙', () {
    test('plana 단계가 없으면 그대로', () {
      final outcome = _outcome(created: 16, available: 16);
      expect(
        identical(
          firstRunOutcomeWithoutPlana(
            outcome,
            planaStage: false,
            planaCreated: false,
          ),
          outcome,
        ),
        isTrue,
      );
    });

    test('실패만: failed에서 그림 수를 뺀다(다른 수 그대로)', () {
      final shown = firstRunOutcomeWithoutPlana(
        _outcome(
          state: AssetPrepareJobState.partial,
          created: 16,
          failed: 2,
          available: 16,
          reasons: [AssetPrepareReasonCode.planaPinMismatch],
        ),
        planaStage: true,
        planaCreated: false,
      );
      expect(shown.failed, 0);
      expect(shown.created, 16);
      expect(shown.available, 16);
      expect(shown.state, AssetPrepareJobState.partial);
      expect(shown.reasonCodes, [AssetPrepareReasonCode.planaPinMismatch]);
    });

    test('다른 실패와 함께: 그림 수만 빠진다', () {
      final shown = firstRunOutcomeWithoutPlana(
        _outcome(
          state: AssetPrepareJobState.partial,
          created: 14,
          failed: 4,
          available: 14,
          reasons: [
            AssetPrepareReasonCode.assetsMissing,
            AssetPrepareReasonCode.planaAssetsMissing,
          ],
        ),
        planaStage: false,
        planaCreated: false,
      );
      expect(shown.failed, 2);
      expect(shown.available, 14);
    });

    test('준비됨: available과, 새로 만들었으면 created · 아니면 reused에서 뺀다', () {
      final created = firstRunOutcomeWithoutPlana(
        _outcome(),
        planaStage: true,
        planaCreated: true,
      );
      expect((created.created, created.reused, created.available), (16, 0, 16));
      final reused = firstRunOutcomeWithoutPlana(
        _outcome(created: 0, reused: 18),
        planaStage: true,
        planaCreated: false,
      );
      expect((reused.created, reused.reused, reused.available), (0, 16, 16));
      // 재사용으로 봤지만 reused 칸이 모자라면 created에서.
      final fallback = firstRunOutcomeWithoutPlana(
        _outcome(),
        planaStage: true,
        planaCreated: false,
      );
      expect((fallback.created, fallback.reused), (16, 0));
      // 0 아래로 내려가지 않고 null('—')은 그대로.
      final unknown = firstRunOutcomeWithoutPlana(
        _outcome(created: null, reused: null, failed: null, available: 1),
        planaStage: true,
        planaCreated: true,
      );
      expect(
        (unknown.created, unknown.reused, unknown.failed, unknown.available),
        (null, null, null, 0),
      );
    });
  });

  group('X2Z 첫 실행 ② 합계', () {
    Future<AssetPreparationController> setup(
      WidgetTester tester, {
      MockPlanaAssets plana = MockPlanaAssets.none,
      MockAssetPreparationScenario scenario =
          MockAssetPreparationScenario.firstRun,
    }) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final mock = MockAssetPreparation(
        step: _step,
        scenario: scenario,
        planaAssets: plana,
      );
      addTearDown(mock.dispose);
      final controller = AssetPreparationController(mock);
      addTearDown(controller.dispose);
      await controller.refresh();
      return controller;
    }

    Future<void> runToEnd(
      WidgetTester tester,
      AssetPreparationController controller,
    ) async {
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
      await _pumpWhile(tester, () => !controller.value.preparing);
      await _pumpWhile(tester, () => controller.value.preparing);
      await tester.pump();
    }

    for (final (name, plana, scenario, received, number, caption, lead) in [
      (
        'plana 없음',
        MockPlanaAssets.none,
        MockAssetPreparationScenario.firstRun,
        (16, 0, 0),
        '16',
        '만든 16 · 재사용 0 · 실패 0',
        '스캔용 그림 준비를 마쳤습니다.',
      ),
      (
        '준비됨',
        MockPlanaAssets.ready,
        MockAssetPreparationScenario.firstRun,
        (18, 0, 0),
        '16',
        '만든 16 · 재사용 0 · 실패 0',
        '스캔용 그림 준비를 마쳤습니다.',
      ),
      (
        'plana 실패만',
        MockPlanaAssets.pinMismatch,
        MockAssetPreparationScenario.firstRun,
        (16, 0, 2),
        '16',
        '만든 16 · 재사용 0 · 실패 0',
        '스캔용 그림 준비를 마쳤습니다.',
      ),
      (
        '다른 실패와 함께',
        MockPlanaAssets.missing,
        MockAssetPreparationScenario.extractPartial,
        (14, 0, 4),
        '14',
        '만든 14 · 재사용 0 · 실패 2 · 원본 파일을 찾지 못함',
        '스캔용 그림 2개를 만들지 못했습니다. 그대로 다음 단계로 넘어가도 됩니다.',
      ),
    ]) {
      testWidgets('$name: 받은 합계 그대로, 보이는 수 · 문구에는 그림 수 0', (tester) async {
        final controller = await setup(
          tester,
          plana: plana,
          scenario: scenario,
        );
        await runToEnd(tester, controller);
        final result = controller.value.lastResult!;
        expect((result.created, result.reused, result.failed), received);
        expect(_text(tester, 'first-run-progress-number'), number);
        expect(_text(tester, 'first-run-progress-caption'), caption);
        expect(_text(tester, 'first-run-lead-text'), lead);
        if (name == '다른 실패와 함께') {
          expect(_text(tester, 'first-run-progress-suffix'), '/ 16개 준비함');
        }
        expect(tester.takeException(), isNull);
      });
    }
  });
}
