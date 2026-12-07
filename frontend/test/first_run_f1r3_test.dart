// F1R3(F1R2 발견 4 · 5, 사용자 결정 2026-10-27 — 최종 ZIP 전 작은 다듬기): 타이틀 첫 실행 ①을 폴더 저장 없이 건너뛰면
// 단계 표시의 ①도 '건너뜀'(②와 같은 모양), 이전으로 ①에 가면 지움, ①에서 폴더를 지정 · 저장한 뒤 건너뛰면 ①은 체크.
// 옛(v6) 계정 가져오기 실패 띠는 한국어 한 줄(원문은 진단 기록에만), 주 버튼은 '다시 고르기'(계정 데이터 선택을 다시 연다).
// Mock 서비스 · 가짜 폴더 고르기만 쓴다(실제 게임 폴더 · 사용자 폴더 · 백엔드 없음).
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_asset_preparation.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/ui/first_run/asset_preparation_controller.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_folder_picker.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_modal.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:ba_planner_v7/ui/pages/title_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _step = Duration(milliseconds: 20);

Future<void> _pumpUntil(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 120; attempt++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (finder.evaluate().isNotEmpty) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
  fail('Timed out waiting for $finder');
}

Finder _key(String key) => find.byKey(ValueKey(key));

String _skippedText(FirstRunStep step) =>
    '${firstRunStepLabels[step]} · $firstRunStepSkippedLabel';

/// 단계 칩이 번호를 보인다(지금 · 대기 · 건너뜀). 지나간 단계는 번호 대신 체크다.
bool _showsNumber(WidgetTester tester, FirstRunStep step) => find
    .descendant(
      of: _key('first-run-step-${step.name}'),
      matching: find.text('${FirstRunStep.values.indexOf(step) + 1}'),
    )
    .evaluate()
    .isNotEmpty;

class _FakePicker implements FirstRunFolderPicker {
  _FakePicker(this.result);

  final String? result;

  @override
  Future<String?> pick({String? initialDirectory}) async => result;
}

class _V6ImportFailingService extends MockAppService {
  _V6ImportFailingService(this.failure) : super(profiles: const []);

  final Object failure;
  int imports = 0;
  int previews = 0;

  @override
  Future<List<RepositoryV6AccountPreview>> previewV6Accounts() async {
    previews += 1;
    return [
      RepositoryV6AccountPreview.fromWire({
        'source_profile_key': 'profile_deadbeef',
        'display_name': '기존 v6 계정',
        'avatar_student_id': 'ayane',
        'student_count': 1,
        'inventory_count': 1,
        'goal_count': 1,
        'warnings': <String>[],
      }),
    ];
  }

  @override
  Future<RepositoryV6ImportResult> importV6Account(
    String sourceProfileKey,
  ) async {
    imports += 1;
    throw failure;
  }
}

void main() {
  group('step 1 skipped marker', () {
    testWidgets('title first run: 1 skip without a saved folder shows 1 and 2 '
        'as skipped; previous clears both', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = MockAppService(
        profiles: const [],
        assetPreparationStep: _step,
      );
      addTearDown(service.dispose);

      await tester.pumpWidget(
        BAPlannerApp(
          service: service,
          showTitle: true,
          firstRun: FirstRunLaunch.auto,
        ),
      );
      // 자동으로 찾은 폴더(저장하지 않은 상태)에서 바로 건너뛴다.
      await _pumpUntil(tester, _key('first-run-game'));
      await tester.tap(_key('first-run-skip'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(_key('first-run-account'), findsOneWidget);

      // ①도 ②와 같은 모양: 흐린 원 · 번호, '… · 건너뜀'.
      expect(_key('first-run-step-game-skipped'), findsOneWidget);
      expect(_key('first-run-step-images-skipped'), findsOneWidget);
      expect(find.text(_skippedText(FirstRunStep.game)), findsOneWidget);
      expect(find.text(_skippedText(FirstRunStep.images)), findsOneWidget);
      expect(_showsNumber(tester, FirstRunStep.game), isTrue);
      expect(_showsNumber(tester, FirstRunStep.images), isTrue);
      expect(_showsNumber(tester, FirstRunStep.account), isTrue);
      // 1280×720: 넘침 0, 단계 표시가 패널 제목과 겹치지 않는다.
      expect(tester.takeException(), isNull);
      final title = tester.getRect(
        find
            .descendant(
              of: _key('first-run-account'),
              matching: find.text(firstRunTitle),
            )
            .first,
      );
      final stepper = tester.getRect(_key('first-run-stepper'));
      expect(stepper.left, greaterThan(title.right));
      final panel = tester.getRect(_key('first-run-account'));
      expect(stepper.right, lessThanOrEqualTo(panel.right));

      // 이전 → ①: 건너뜀 표시를 모두 지운다(F1R2 규칙 그대로).
      await tester.tap(_key('first-run-prev'));
      await tester.pump();
      expect(_key('first-run-game'), findsOneWidget);
      expect(_key('first-run-step-game-skipped'), findsNothing);
      expect(_key('first-run-step-images-skipped'), findsNothing);
      expect(find.text(_skippedText(FirstRunStep.game)), findsNothing);
      expect(service.assetPreparationMock.busy, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('title first run: missing folder then 1 skip also marks 1 '
        'skipped', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = MockAppService(
        profiles: const [],
        assetPreparationStep: _step,
        assetPreparationScenario: MockAssetPreparationScenario.noGameDir,
      );
      addTearDown(service.dispose);

      await tester.pumpWidget(
        BAPlannerApp(
          service: service,
          showTitle: true,
          firstRun: FirstRunLaunch.auto,
        ),
      );
      await _pumpUntil(tester, _key('first-run-game-missing'));
      await tester.tap(_key('first-run-skip'));
      await tester.pump();
      expect(_key('first-run-account'), findsOneWidget);
      expect(_key('first-run-step-game-skipped'), findsOneWidget);
      expect(_key('first-run-step-images-skipped'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('1 skip after saving a folder in 1 keeps 1 checked', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final mock = MockAssetPreparation(
        scenario: MockAssetPreparationScenario.noGameDir,
        step: _step,
      );
      addTearDown(mock.dispose);
      final controller = AssetPreparationController(mock);
      addTearDown(controller.dispose);
      await controller.refresh();

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: BAPlannerTheme.dark(),
          home: Scaffold(
            body: Center(
              child: FirstRunPanel(
                entry: FirstRunEntry.full,
                preparation: controller,
                repository: null,
                folderPicker: _FakePicker(mockAssetUserGameDir),
                skipGameToAccount: true,
                onClose: () {},
                onAccountCreated: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(_key('first-run-game-missing'), findsOneWidget);
      // 폴더 고르기 → `game_dir.set` 성공(저장) → 찾음 화면.
      await tester.tap(_key('first-run-game-pick'));
      await _pumpUntil(tester, _key('first-run-game'));
      expect(controller.value.folderPath, mockAssetUserGameDir);

      await tester.tap(_key('first-run-skip'));
      await tester.pump();
      expect(_key('first-run-account'), findsOneWidget);
      expect(_key('first-run-step-game-skipped'), findsNothing);
      expect(_showsNumber(tester, FirstRunStep.game), isFalse);
      expect(_key('first-run-step-images-skipped'), findsOneWidget);
      expect(mock.busy, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('1 next then 2: 1 is checked, nothing skipped, 2 skip closes '
        'the whole first run (unchanged)', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = MockAppService(
        profiles: const [],
        assetPreparationStep: _step,
      );
      addTearDown(service.dispose);

      await tester.pumpWidget(
        BAPlannerApp(
          service: service,
          showTitle: true,
          firstRun: FirstRunLaunch.auto,
        ),
      );
      await _pumpUntil(tester, _key('first-run-game'));
      await tester.tap(_key('first-run-next'));
      await _pumpUntil(tester, _key('first-run-images'));
      expect(_showsNumber(tester, FirstRunStep.game), isFalse);
      expect(_key('first-run-step-game-skipped'), findsNothing);
      expect(_key('first-run-step-images-skipped'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(_key('first-run-skip'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(_key('first-run-images'), findsNothing);
      expect(_key('first-run-account'), findsNothing);
      expect(_key('title-page'), findsOneWidget);
      // 닫아도 준비는 이어진다(F3b 규칙) — 가짜 시간으로 끝까지 보낸다.
      for (
        var tick = 0;
        tick < 200 && service.assetPreparationMock.busy;
        tick++
      ) {
        await tester.pump(_step);
      }
      expect(service.assetPreparationMock.busy, isFalse);
    });
  });

  group('v6 import failure banner', () {
    Future<List<String>> openAndFailImport(
      WidgetTester tester,
      _V6ImportFailingService service,
    ) async {
      final printed = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) printed.add(message);
      };
      try {
        await tester.pumpWidget(
          BAPlannerApp(service: service, showTitle: true),
        );
        await _pumpUntil(tester, find.text('계정 생성'));
        await tester.tap(_key('title-primary-action'));
        await _pumpUntil(tester, _key('title-initial-account-dialog'));
        await tester.tap(_key('title-import-v6-profile_deadbeef'));
        await _pumpUntil(tester, _key('title-error'));
      } finally {
        debugPrint = original;
      }
      return printed;
    }

    String bannerText(WidgetTester tester) =>
        tester.widget<Text>(_key('title-error')).data ?? '';

    testWidgets('unknown failure shows one Korean line without the raw text; '
        'the raw text goes to the diagnostic log; primary reopens the '
        'choice as 다시 고르기', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = _V6ImportFailingService(
        StateError('raw_import_failure: C:/Synthetic/v6/profile_deadbeef'),
      );
      addTearDown(service.dispose);

      final printed = await openAndFailImport(tester, service);
      expect(service.imports, 1);
      final text = bannerText(tester);
      expect(text, titleV6ImportRetryText);
      expect(text, isNot(contains('raw_import_failure')));
      expect(text, isNot(contains('v6')));
      expect(text, isNot(contains(':')));
      expect(
        printed.where(
          (line) =>
              line.startsWith('[title] v6 import failed:') &&
              line.contains('raw_import_failure'),
        ),
        hasLength(1),
      );
      // 주 버튼 라벨은 동작(계정 데이터 선택을 다시 연다)과 같다.
      expect(
        find.descendant(
          of: _key('title-primary-action'),
          matching: find.text('다시 고르기'),
        ),
        findsOneWidget,
      );
      expect(find.text('계정 생성'), findsNothing);
      expect(find.text('다시 읽기'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(_key('title-primary-action'));
      await _pumpUntil(tester, _key('title-initial-account-dialog'));
      expect(service.previews, 2);
      expect(_key('title-import-v6-profile_deadbeef'), findsOneWidget);
      expect(_key('title-create-new-account'), findsOneWidget);
      // 다시 고르는 동안에는 가져오기를 스스로 다시 보내지 않는다.
      expect(service.imports, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('known repository error keeps its Korean text', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = _V6ImportFailingService(StateError('repository_busy'));
      addTearDown(service.dispose);

      await openAndFailImport(tester, service);
      expect(
        bannerText(tester),
        '옛 계정을 가져오지 못했습니다: 저장소가 다른 작업을 하고 있습니다. 잠시 뒤 다시 시도해 주십시오.',
      );
      expect(
        find.descendant(
          of: _key('title-primary-action'),
          matching: find.text('다시 고르기'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
