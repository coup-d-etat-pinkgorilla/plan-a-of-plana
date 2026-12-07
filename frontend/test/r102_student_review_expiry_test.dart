// R-102(CM 2026-12-04 00:50 · 사용자 12-03 23:51): 스캔 뒤 설정의 '그림 다시 준비'를 하고 학생 검토에서 고치기 /
// 검증을 누르면 `BackendRemoteException(session_not_found): …` 원문이 떴다. 백엔드는 이제 준비 중에도 세션을 남긴다
// (MMC ㉒-b 안 A). 화면 몫:
// ① 재검증 실패 글은 저장 쪽 한국어 문구 표를 쓴다(세션 없음 · 시간 초과 등). 표 밖 코드는 지금처럼 원문.
// ② 학생 보드도 끊긴 엔진의 세션 후보를 잠근다(아이템 보드 R-25b-UI1과 같다) — 고치기 꺼짐 · 만료 안내 · 일괄 대상 밖.
// ③ 저장하지 않은 스캔 결과가 있으면 '그림 다시 준비' 전에 묻는다(취소하면 시작하지 않는다 · 0이면 묻지 않는다).
import 'dart:async';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_asset_preparation.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_folder_picker.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/pages/settings_page.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

Finder _key(String value) => find.byKey(ValueKey(value));

class _NoPicker implements FirstRunFolderPicker {
  @override
  Future<String?> pick({String? initialDirectory}) async => null;
}

List<ScannerCandidate> _candidates() {
  final base = scanReviewFixtureBase();
  return [
    scanReviewCandidate('c-noa', 'noa', base),
    scanReviewCandidate('c-aru', 'aru', base),
    scanReviewCandidate('c-mika', 'mika', base),
  ];
}

Future<void> _pumpBoard(WidgetTester tester, Set<String> expired) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: Column(
          children: [
            const SizedBox(height: 184),
            Expanded(
              child: ScanStudentReviewBoard(
                candidates: _candidates(),
                currentStudents: const {},
                catalog: scanReviewFixtureCatalog(),
                repositoryRevision: scanReviewFixtureRevision,
                actions: FakeScanReviewActions(),
                // 바깥(스캔 탭)은 만료 후보에 만료 안내를 오류로 넘긴다.
                candidateErrors: {for (final id in expired) id: scanSessionExpiredText},
                expiredCandidateIds: expired,
                timeLabel: '방금',
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpSettings(
  WidgetTester tester,
  MockAppService service,
  int Function()? unsaved,
) async {
  tester.view.physicalSize = const Size(1280, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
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
          unsavedScanResults: unsaved,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('① 재검증 실패 글', () {
    test('known codes and lost answers read as Korean guidance', () {
      expect(
        scanReviewRevalidateErrorText(
          BackendRemoteException(
            code: 'session_not_found',
            message: 'scanner session was not found',
          ),
        ),
        '재검증 실패: 스캔 세션이 사라졌습니다. 다시 스캔하거나 검토 대기를 다시 열어 주십시오 (session_not_found)',
      );
      expect(
        scanReviewRevalidateErrorText(TimeoutException('slow')),
        '재검증 실패: 응답을 받지 못했습니다. 다시 실행하면 같은 요청을 다시 보냅니다',
      );
      final unknown = BackendRemoteException(code: 'brand_new', message: 'x');
      expect(scanReviewRevalidateErrorText(unknown), '재검증 실패: $unknown');
    });
  });

  group('② 학생 보드 만료 잠금', () {
    testWidgets('an expired session row is locked, explained and left out of the bulk save', (
      tester,
    ) async {
      await _pumpBoard(tester, const {'c-aru'});
      TonalButton fix(String id) =>
          tester.widget<TonalButton>(_key('scan-review-fix-$id'));
      expect(fix('c-noa').onPressed, isNotNull);
      expect(find.byKey(const ValueKey('scan-review-row-c-aru')), findsOneWidget);
      // 일괄 저장은 만료 후보를 빼고 센다(c-noa · c-mika).
      expect(find.text(scanReviewVerifiedSaveLabel(2)), findsOneWidget);
      await tester.tap(_key('scan-review-row-c-aru'));
      await tester.pumpAndSettle();
      expect(fix('c-aru').onPressed, isNull);
      expect(find.textContaining('계산 엔진이 다시 연결되어'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('without expired sessions every verified new student is counted', (
      tester,
    ) async {
      await _pumpBoard(tester, const {});
      expect(find.text(scanReviewVerifiedSaveLabel(3)), findsOneWidget);
    });
  });

  group('③ 준비 전 확인', () {
    setUp(() => debugFirstRunShowsNativeOverride = false);
    tearDown(() => debugFirstRunShowsNativeOverride = null);

    testWidgets('unsaved results ask first; cancel keeps preparation idle', (
      tester,
    ) async {
      final service = MockAppService(
        assetPreparationScenario: MockAssetPreparationScenario.firstRun,
        assetPreparationStep: const Duration(milliseconds: 20),
      );
      addTearDown(service.dispose);
      await _pumpSettings(tester, service, () => 3);
      await tester.tap(_key('settings-images-button'));
      await tester.pumpAndSettle();
      expect(_key('settings-images-unsaved-confirm'), findsOneWidget);
      expect(find.text(settingsImagesUnsavedText(3)), findsOneWidget);
      await tester.tap(_key('settings-images-unsaved-cancel'));
      await tester.pumpAndSettle();
      expect(_key('first-run-images-only'), findsNothing);
      expect(service.assetPreparationMock.busy, isFalse);

      await tester.tap(_key('settings-images-button'));
      await tester.pumpAndSettle();
      await tester.tap(_key('settings-images-unsaved-proceed'));
      await tester.pump();
      await tester.pump();
      expect(_key('first-run-images-only'), findsOneWidget);
      expect(service.assetPreparationMock.busy, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('no unsaved results opens preparation at once', (tester) async {
      final service = MockAppService(
        assetPreparationScenario: MockAssetPreparationScenario.firstRun,
        assetPreparationStep: const Duration(milliseconds: 20),
      );
      addTearDown(service.dispose);
      await _pumpSettings(tester, service, () => 0);
      await tester.tap(_key('settings-images-button'));
      await tester.pump();
      await tester.pump();
      expect(_key('settings-images-unsaved-confirm'), findsNothing);
      expect(_key('first-run-images-only'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
