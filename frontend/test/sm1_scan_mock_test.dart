// SM1(CM 2026-12-05 12:55 ②): 기능 검수 Mock(`feature-review`)의 스캔 목업.
// - 게임 창 연결 목록의 목업 대상 창마다 스캔 상태가 실제 화면에 나온다: 정상 흐름(진행 창 머리글 · 학생 검토 R-91 ·
//   아이템 R-89 '분석 중' · K 수량 · 미식별 · 장비 순서 제안) · R-86 자동 대기 · R-87 학생 목록 아님 · 창 크기 · 배율 150% ·
//   관리자 권한 · 게임 꺼짐 · R-99 오류 뒤 계속 · R-102 엔진 다시 시작 뒤 잠금.
// - CM 02:15 ②: 학생 스캔 진행 창 머리글은 '학생 스캔'이다(아이템은 그대로 '아이템 스캔').
// - 목업 전용 길(재생 hook · 진행 창 붙이기 · 목업 대상)은 기본 Mock과 배포 경로에 없다.
// 가짜 시간(pump)만 쓴다.
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/feature_review/feature_review_scan.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_feature_review_scenario.dart';
import 'package:ba_planner_v7/services/scanner_error_codes.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:ba_planner_v7/ui/scan/scan_resolution_prepare.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:ba_planner_v7/ui/widgets/scan_companion_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

String? _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data;

ScanTabPage _tab(WidgetTester tester) =>
    tester.widget<ScanTabPage>(find.byType(ScanTabPage, skipOffstage: false));

ScannerTarget _target(String id) =>
    featureReviewScanTargets.firstWhere((target) => target.id == id);

/// 가짜 시간을 100ms씩 [total]만큼 흘린다(재생 · 진행 창 · 재연결 타이머).
Future<void> _advance(WidgetTester tester, Duration total) async {
  const step = Duration(milliseconds: 100);
  for (var spent = Duration.zero; spent < total; spent += step) {
    await tester.pump(step);
  }
}

/// 기능 검수 Mock으로 셸을 띄우고 목업 대상 [targetId]를 연결한 뒤 스캔 탭을 연다.
Future<(MockFeatureReviewScenario, ScanSessionController)> _open(
  WidgetTester tester,
  String targetId,
) async {
  await tester.binding.setSurfaceSize(const Size(2560, 1392));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final service = MockFeatureReviewScenario();
  addTearDown(service.dispose);
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  _tab(tester).connectedTarget!.connect(_target(targetId));
  await tester.pumpAndSettle();
  await tester.tap(_key('top-tab-scan'));
  await tester.pumpAndSettle();
  return (service, _tab(tester).controller);
}

/// 고르기 칸 [pickKey]를 누르고 주 버튼으로 시작한다.
Future<void> _start(WidgetTester tester, String pickKey) async {
  await tester.tap(_key(pickKey));
  await tester.pump();
  await tester.tap(_key('scan-pick-start'));
  await _advance(tester, const Duration(milliseconds: 300));
}

String _studentId(ScannerCandidate candidate) =>
    candidate.payload['student_id'] as String;

void main() {
  group('목업 전용 길', () {
    test('기본 Mock에는 목업 대상 · 재생 hook · 진행 창 붙이기가 없다', () async {
      final plain = MockAppService();
      addTearDown(plain.dispose);
      expect(plain, isNot(isA<WindowDockServiceSource>()));
      expect([for (final target in await plain.listScannerTargets()) target.id], [
        'mock-window',
      ]);
      // ignore: invalid_use_of_protected_member
      final plan = plain.mockScannerReplayPlan(
        ScannerKind.student,
        featureReviewScanNormal,
        studentScanMode: StudentScanMode.full,
      );
      // 재생 계획이 없으면 아이템 세션은 R-89 사건 판(`inventory_events_version`)을 받지 않는다(기존 Mock 그대로).
      expect(plan, isNull);
    });

    test('기능 검수 Mock만 목업 대상 · 진행 창 붙이기를 준다(기본 대상이 맨 앞)', () async {
      final service = MockFeatureReviewScenario();
      addTearDown(service.dispose);
      expect(service, isA<WindowDockServiceSource>());
      final targets = await service.listScannerTargets();
      expect(targets.first.id, 'mock-window');
      expect(
        {for (final target in targets.skip(1)) target.id},
        featureReviewScanTargetIds,
      );
      final dock = service.windowDockService;
      await expectLater(
        dock.dockBeside(featureReviewScanNormal),
        completion(isA<ScanDockPlacement>()),
      );
      await expectLater(dock.dockBeside('mock-window'), throwsA(anything));
    });

    test('배포 경로(실제 백엔드 서비스 · main)는 목업 길을 쓰지 않는다', () {
      final sources = <String, String>{
        for (final file in Directory('lib').listSync(recursive: true))
          if (file is File && file.path.endsWith('.dart'))
            file.path.replaceAll(r'\', '/'): file.readAsStringSync(),
      };
      List<String> using(String text) =>
          [
            for (final MapEntry(:key, :value) in sources.entries)
              if (value.contains(text)) key,
          ]..sort();
      expect(using('implements AppClockSource, WindowDockServiceSource'), [
        'lib/services/mock_feature_review_scenario.dart',
      ]);
      expect(using('WindowDockServiceSource'), [
        'lib/services/mock_feature_review_scenario.dart',
        'lib/services/window_dock_service.dart',
        'lib/ui/app_shell.dart',
      ]);
      expect(using('feature_review/feature_review_scan.dart'), [
        'lib/services/mock_feature_review_scenario.dart',
      ]);
      expect(using('mockScannerReplayPlan('), [
        'lib/services/mock_app_service.dart',
        'lib/services/mock_feature_review_scenario.dart',
      ]);
      expect(
        sources['lib/services/process_app_service.dart'],
        isNot(contains('feature_review')),
      );
    });
  });

  test('CM 02:15 ②: 진행 창 머리글 — 학생은 학생 스캔, 아이템(기본)은 아이템 스캔', () {
    expect(scanCompanionStudentTitle, 'Plan A · 학생 스캔');
    expect(scanCompanionItemTitle, 'Plan A · 아이템 스캔');
  });

  testWidgets('정상 학생 전체: 진행 창 학생 스캔 → 검토 보드(R-91 일괄 · 확인 필요 · 새 학생)', (
    tester,
  ) async {
    final (_, controller) = await _open(tester, featureReviewScanNormal);
    await _start(tester, 'scan-pick-student-full');
    expect(controller.stage, ScanSessionStage.running);
    expect(_text(tester, 'scan-dock-title'), scanCompanionStudentTitle);
    await _advance(tester, const Duration(seconds: 2));
    expect(controller.progressCurrent, greaterThan(0));
    // ㉓ B3: 읽은 학생이 진행 창 읽은 목록에 쌓인다.
    expect(_key('scan-dock-feed'), findsOneWidget);
    expect(
      find.descendant(
        of: _key('scan-dock-feed'),
        matching: find.byType(Text),
      ),
      findsAtLeastNWidgets(2),
    );
    expect(controller.progressTotal, greaterThan(controller.progressCurrent!));
    await _advance(tester, const Duration(seconds: 6));
    expect(controller.outcome, 'completed');
    expect(_key('scan-dock-title'), findsNothing);
    expect(_key('scan-review'), findsOneWidget);
    final board = tester.widget<ScanStudentReviewBoard>(_key('scan-review'));
    final categories = {
      for (final candidate in board.candidates)
        scanReviewEntryFor(
          candidate,
          current: board.currentStudents[_studentId(candidate)],
        ).category,
    };
    expect(categories, containsAll(ScanReviewCategory.values));
    expect(
      tester.widget<TonalButton>(_key('scan-review-verified-save')).label,
      '검증된 3명 모두 저장',
    );
  });

  testWidgets('R-86 자동 대기: 멈춘 채 두기 → 사용자 일시정지 · 이어서', (tester) async {
    final (_, controller) = await _open(tester, featureReviewScanAutoWait);
    await _start(tester, 'scan-pick-student-full');
    await _advance(tester, const Duration(milliseconds: 2200));
    expect(controller.autoResumeWait, isTrue);
    expect(
      find.descendant(
        of: _key('scan-dock-pause'),
        matching: find.text(scanAutoResumeHoldLabel),
      ),
      findsOneWidget,
    );
    await tester.tap(_key('scan-dock-pause'));
    await _advance(tester, const Duration(milliseconds: 300));
    expect(controller.autoResumeWait, isFalse);
    expect(controller.pauseReason, ScannerPauseReason.user);
    expect(_key('scan-dock-resume'), findsOneWidget);
    // 사용자 일시정지는 자동 재개 시간이 지나도 스스로 이어 가지 않는다.
    await _advance(tester, const Duration(seconds: 5));
    expect(controller.control, ScannerControlState.paused);
    await tester.tap(_key('scan-dock-resume'));
    await _advance(tester, const Duration(seconds: 6));
    expect(controller.outcome, 'completed');
  });

  testWidgets('정상 아이템: 진행 창 아이템 스캔 → R-89 분석 중(㉓ B4: 진행 창 그대로) → 품목 검토(R-94 · K · 미식별 · R-92)', (
    tester,
  ) async {
    final (service, controller) = await _open(tester, featureReviewScanNormal);
    await _start(tester, 'scan-pick-item-tech_notes');
    expect(_text(tester, 'scan-dock-title'), scanCompanionItemTitle);
    expect(controller.session!.reportsInventoryEvents, isTrue);
    await _advance(tester, const Duration(milliseconds: 2400));
    expect(controller.inventoryAnalyzing, isTrue);
    // ㉓ B4(사용자 12-06 14:18): 분석이 끝날 때까지 작은 진행 창이 그대로이고 '분석 중' 보드는 뜨지 않는다.
    expect(_text(tester, 'scan-dock-title'), scanCompanionItemTitle);
    expect(find.text('분석 중'), findsOneWidget);
    expect(find.text(scanDockAnalyzingText), findsOneWidget);
    expect(_key('scan-item-analyzing'), findsNothing);
    // ㉓ B3: 읽은 칸이 진행 창 읽은 목록에 쌓인다(못 가린 칸 포함).
    expect(_key('scan-dock-feed'), findsOneWidget);
    expect(find.textContaining('품목 확인 필요'), findsWidgets);
    final before = controller.inventorySlotReads.length;
    await _advance(tester, const Duration(milliseconds: 900));
    expect(controller.inventorySlotReads.length, greaterThan(before));
    // 분석이 끝나면 진행 창은 끝 알림을 잠시(2초) 보인 뒤 닫히고 품목 검토가 열린다.
    await _advance(tester, const Duration(seconds: 5));
    expect(controller.outcome, 'completed');
    expect(_key('scan-dock-title'), findsNothing);
    expect(_key('scan-item-review'), findsOneWidget);
    expect(
      tester.widget<TonalButton>(_key('scan-item-bulk-approve')).label,
      matches(RegExp(r'^읽힌 \d+줄 모두 승인$')),
    );
    expect(_key('scan-item-filter-thousands'), findsOneWidget);
    final candidate = controller.candidates.values.single;
    final unresolved = controller.unresolvedSlotsOf(candidate)!;
    expect(unresolved.map((slot) => slot.slot), [7, 13]);
    expect(unresolved.every((slot) => slot.candidates.length == 3), isTrue);
    expect(controller.quantityCropAvailable, isTrue);
    final session = controller.session!;
    await expectLater(
      service.scannerQuantityCrop(session, candidate, 0),
      completes,
    );
  });

  testWidgets('장비: 순서 제안이 있으면 읽힌 n줄 · 1칸 모두 승인', (tester) async {
    final (_, controller) = await _open(tester, featureReviewScanNormal);
    await _start(tester, 'scan-pick-item-equipment');
    await _advance(tester, const Duration(seconds: 7));
    expect(controller.outcome, 'completed');
    expect(_key('scan-item-review'), findsOneWidget);
    expect(
      tester.widget<TonalButton>(_key('scan-item-bulk-approve')).label,
      matches(RegExp(r'^읽힌 \d+줄 · 1칸 모두 승인$')),
    );
    final unresolved = controller.unresolvedSlotsOf(
      controller.candidates.values.single,
    )!;
    expect([
      for (final slot in unresolved)
        if (slot.orderProposal != null) slot.slot,
    ], [9]);
  });

  testWidgets('R-87: 학생 목록 아님 — 학생 전체가 student_list_required로 끝나고 안내가 나온다', (
    tester,
  ) async {
    final (_, controller) = await _open(tester, featureReviewScanListRequired);
    await _start(tester, 'scan-pick-student-full');
    await _advance(tester, const Duration(seconds: 1));
    expect(controller.outcome, 'failed');
    expect(controller.terminalError?['code'], 'student_list_required');
    expect(_key('scan-pick'), findsOneWidget);
    expect(
      _text(tester, 'scan-end-reason'),
      contains('학생 목록이나 로비에서 시작하지 않았습니다 (student_list_required)'),
    );
  });

  testWidgets('창 1256×693: 창 크기 안내 대화상자', (tester) async {
    final (_, controller) = await _open(tester, featureReviewScanWindowSize);
    await _start(tester, 'scan-pick-student-single');
    await _advance(tester, const Duration(milliseconds: 600));
    expect(_key('scan-resolution-dialog'), findsOneWidget);
    final block = controller.resolutionBlock!;
    expect(block.kind, ScanResolutionBlockKind.unsupportedSize);
    expect(block.size, const AssetPrepareResolution(1256, 693));
    await tester.tap(_key('scan-resolution-close'));
    await _advance(tester, const Duration(milliseconds: 600));
    expect(_key('scan-resolution-dialog'), findsNothing);
  });

  testWidgets('배율 150%: 배율 안내 대화상자', (tester) async {
    final (_, controller) = await _open(tester, featureReviewScanDisplayScale);
    await _start(tester, 'scan-pick-student-single');
    await _advance(tester, const Duration(milliseconds: 600));
    expect(_key('scan-resolution-dialog'), findsOneWidget);
    expect(controller.resolutionBlock!.scalePercent, 150);
    expect(
      find.descendant(
        of: _key('scan-resolution-dialog'),
        matching: find.text(scannerDisplayScaleText(150)),
      ),
      findsOneWidget,
    );
  });

  testWidgets('관리자 권한 · 게임 꺼짐: 시작 거절 문구 · 엔진은 연결 그대로', (tester) async {
    final (service, controller) = await _open(tester, featureReviewScanElevated);
    await _start(tester, 'scan-pick-student-single');
    expect(controller.stage, ScanSessionStage.idle);
    expect(controller.sessionError, scannerTargetElevatedText);
    expect(service.state.value.connection, BackendConnection.connected);

    _tab(tester).connectedTarget!.connect(_target(featureReviewScanGameGone));
    await _advance(tester, const Duration(milliseconds: 300));
    await tester.tap(_key('scan-pick-start'));
    await _advance(tester, const Duration(milliseconds: 300));
    expect(
      controller.sessionError,
      startsWith('Could not start scan: BackendRemoteException(target_not_found)'),
    );
    final gone = (await service.listScannerTargets()).firstWhere(
      (target) => target.id == featureReviewScanGameGone,
    );
    expect(gone.status, ScannerTargetStatus.closed);
    expect(service.state.value.connection, BackendConnection.connected);
  });

  testWidgets('R-99 오류 뒤 계속: 목록 밖 코드도 끊지 않고 다음 스캔은 된다', (tester) async {
    final (service, controller) = await _open(
      tester,
      featureReviewScanErrorThenOk,
    );
    await _start(tester, 'scan-pick-student-single');
    expect(controller.stage, ScanSessionStage.idle);
    expect(controller.sessionError, contains('mock_unlisted_scanner_error'));
    expect(service.state.value.connection, BackendConnection.connected);
    expect(
      _tab(tester).connectedTarget!.target?.id,
      featureReviewScanErrorThenOk,
    );
    await tester.tap(_key('scan-pick-start'));
    await _advance(tester, const Duration(seconds: 2));
    expect(controller.outcome, 'completed');
    expect(controller.candidates, isNotEmpty);
  });

  testWidgets('R-102 엔진 다시 시작: 학생 검토 후보가 잠기고 만료 안내', (tester) async {
    final (service, controller) = await _open(
      tester,
      featureReviewScanEngineRestart,
    );
    await _start(tester, 'scan-pick-student-single');
    await _advance(tester, const Duration(seconds: 2));
    expect(controller.outcome, 'completed');
    final candidate = controller.candidates.values.single;
    expect(controller.sessionExpiredOf(candidate), isFalse);
    await _advance(tester, const Duration(seconds: 3));
    expect(service.state.value.connection, BackendConnection.connected);
    expect(controller.sessionExpiredOf(candidate), isTrue);
    final board = tester.widget<ScanStudentReviewBoard>(_key('scan-review'));
    expect(board.expiredCandidateIds, {candidate.id});
    expect(board.candidateErrors[candidate.id], scanSessionExpiredText);
    // 다시 시작 뒤의 셸 · Mock 타이머를 다 흘린다(끝에 남은 타이머가 없게).
    await _advance(tester, const Duration(seconds: 3));
    expect(controller.sessionExpiredOf(candidate), isTrue);
  });
}
