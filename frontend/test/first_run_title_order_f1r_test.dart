// F1R: 타이틀이 계정 목록을 읽은 뒤 첫 실행 판정(준비 status 왕복)이 끝나기 전에 시작(Space · 주 버튼)을 누르면 계정 만들기
// 흐름과 첫 실행 모달이 겹치지 않는지 본다. 실제 PC에서는 status가 게임 폴더 확인(catalog 해시)까지 해서 이 틈이 길 수 있다 —
// 시험은 Mock status를 [Completer]로 붙잡아 그 틈을 만든다.
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:ba_planner_v7/ui/widgets/account_section_cluster.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 준비 status 응답을 시험이 풀 때까지 붙잡는 Mock.
class _HeldStatusService extends MockAppService {
  _HeldStatusService() : super(profiles: const []);

  final held = Completer<void>();
  var statusCalls = 0;

  @override
  Future<AssetPrepareStatus> assetPrepareStatus() async {
    statusCalls += 1;
    await held.future;
    return super.assetPrepareStatus();
  }
}

bool _has(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;

bool _accountFlowOpen() =>
    find.byType(AccountSectionCluster).evaluate().isNotEmpty ||
    _has('title-initial-account-dialog');

bool _firstRunOpen() =>
    _has('first-run-game') || _has('first-run-game-missing');

Future<void> _frames(WidgetTester tester, [int count = 30]) async {
  for (var index = 0; index < count; index++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  for (final press in ['space', 'primary']) {
    testWidgets('$press before the first-run decision does not open the '
        'account flow under the modal', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final service = _HeldStatusService();
      addTearDown(service.dispose);
      await tester.pumpWidget(
        BAPlannerApp(
          service: service,
          showTitle: true,
          firstRun: FirstRunLaunch.auto,
        ),
      );
      // 계정 목록(빈 목록)을 읽고 판정이 status를 기다리는 중.
      await _frames(tester);
      expect(service.statusCalls, 1);
      expect(_firstRunOpen(), isFalse);

      if (press == 'space') {
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
      } else {
        await tester.tap(
          find.byKey(const ValueKey('title-primary-action')),
          warnIfMissed: false,
        );
      }
      await _frames(tester);
      expect(_accountFlowOpen(), isFalse, reason: '판정 전 시작은 기다린다');

      // 판정이 끝나면 첫 실행 ①만 뜬다.
      service.held.complete();
      await _frames(tester);
      expect(_firstRunOpen(), isTrue);
      expect(_accountFlowOpen(), isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('first run off: the primary action works at once (unchanged)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = _HeldStatusService();
    addTearDown(service.dispose);
    await tester.pumpWidget(BAPlannerApp(service: service, showTitle: true));
    await _frames(tester);
    expect(service.statusCalls, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await _frames(tester, 60);
    expect(_accountFlowOpen(), isTrue);
    expect(tester.takeException(), isNull);
  });
}
