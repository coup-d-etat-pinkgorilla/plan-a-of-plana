// EV 12-06 16:56 1-1(㉓ B4 뒤): 분석 중 진행 창이 남아 있을 때 엔진 연결이 끊기면 진행 창을 닫고 플래너를 되돌린다(진행 창은
// 항상 위 · 창 전체라 다시 연결 덮개와 복구 단추를 가린다). 세션 오류 글은 남는다. 가짜 서비스 · 가짜 창 붙이기, 게임 0.
// CM 18:20(㉔): 마지막 종류의 분석 중에는 진행 창 첫 버튼이 '플래너로 돌아가기'다(앞 종류는 다음 게임 입력에 진행 창이 필요).
import 'dart:async';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/app_service.dart' show BackendConnection;
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_item_queue.dart'
    show scanItemDockCloseDelay;
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/widgets/scan_companion_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

class _Service extends MockAppService with F3dScannedHistory {
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<InventoryScanProfile?> starts = [];
  final Map<String, int> _sequence = {};

  @override
  Stream<ScannerEvent> get scannerEvents => events.stream;

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async {
    starts.add(inventoryScanProfile);
    return ScannerSession(
      id: 'q-${starts.length}',
      generation: 1,
      kind: kind,
      studentScanMode: studentScanMode,
      inventoryEventsVersion: scannerInventoryEventsVersion,
    );
  }

  @override
  Future<Map<String, dynamic>> cancelScannerSession(
    ScannerSession session,
  ) async => const {'accepted': true};

  @override
  Future<ScannerUnresolvedSlots> scannerUnresolvedSlots(
    ScannerSession session,
    ScannerCandidate candidate,
  ) async => ScannerUnresolvedSlots(
    candidateId: candidate.id,
    candidateRevision: candidate.revision,
    slots: const [],
  );

  void emit(
    String sessionId,
    ScannerEventKind kind,
    Map<String, dynamic> payload,
  ) {
    final sequence = (_sequence[sessionId] ?? 0) + 1;
    _sequence[sessionId] = sequence;
    events.add(
      ScannerEvent(
        sessionId: sessionId,
        generation: 1,
        sequence: sequence,
        kind: ScannerKind.inventory,
        eventKind: kind,
        payload: payload,
      ),
    );
  }

  void inputFinished(String sessionId, {int slots = 83}) =>
      emit(sessionId, ScannerEventKind.inputFinished, {
        'input_finished': {
          'inventory_scan_profile': 'tech_notes',
          'pages': 2,
          'slots': slots,
          'read_slots': 0,
        },
      });

  void slotRead(String sessionId, int index, int revision, String itemId) =>
      emit(sessionId, ScannerEventKind.slotRead, {
        'slot': {
          'index': index,
          'revision': revision,
          'state': 'identified',
          'item_id': itemId,
          'candidates': <Object>[],
          'quantity': null,
        },
      });

  void terminal(String sessionId) =>
      emit(sessionId, ScannerEventKind.terminal, {'outcome': 'completed'});

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

class _Dock implements WindowDockService {
  final List<String> calls = [];

  @override
  Future<ScanDockPlacement> dockBeside(String targetId) async {
    calls.add('dock:$targetId');
    return const ScanDockPlacement(
      side: 'right',
      width: 375,
      height: 750,
      gameResized: false,
    );
  }

  @override
  Future<void> restore() async => calls.add('restore');
}

Future<(ScanSessionController, _Service, _Dock, List<ScanCompanionState?>)>
_prepared(WidgetTester tester) async {
  final service = _Service();
  addTearDown(service.dispose);
  final dock = _Dock();
  final companions = <ScanCompanionState?>[];
  final controller = ScanSessionController(service: service)
    ..windowDockService = dock
    ..onCompanionChanged = companions.add;
  addTearDown(controller.dispose);
  controller.ensureStarted();
  await tester.pump();
  final profiles = await service.listProfiles();
  unawaited(
    controller.selectProfile(
      profiles.firstWhere(
        (profile) => profile.selected,
        orElse: () => profiles.first,
      ),
    ),
  );
  await tester.pump();
  controller.chooseTarget('mock-window');
  await tester.pump();
  return (controller, service, dock, companions);
}

Future<void> _settle(WidgetTester tester) async {
  for (var step = 0; step < 5; step += 1) {
    await tester.pump(const Duration(milliseconds: 1));
  }
}

void main() {
  testWidgets('분석 중 엔진이 끊기면 진행 창을 닫고 플래너를 되돌린다', (tester) async {
    final (controller, service, dock, companions) = await _prepared(tester);
    controller.pickInventory(const [InventoryScanProfile.techNotes]);
    unawaited(controller.startPick());
    await _settle(tester);
    service.inputFinished('q-1');
    await _settle(tester);
    expect(controller.companionActive, isTrue);
    expect(controller.inventoryAnalyzing, isTrue);

    service.setConnection(BackendConnection.disconnected);
    await _settle(tester);
    expect(controller.companionActive, isFalse);
    expect(dock.calls, ['dock:mock-window', 'restore']);
    expect(companions.last, isNull);
    expect(controller.sessionError, contains('Backend disconnected'));
  });

  testWidgets('입력 중에 끊겨도 진행 창을 닫는다', (tester) async {
    final (controller, service, dock, companions) = await _prepared(tester);
    controller.pickInventory(const [InventoryScanProfile.techNotes]);
    unawaited(controller.startPick());
    await _settle(tester);
    expect(controller.companionActive, isTrue);

    service.setConnection(BackendConnection.disconnected);
    await _settle(tester);
    expect(controller.companionActive, isFalse);
    expect(dock.calls, ['dock:mock-window', 'restore']);
    expect(companions.last, isNull);
  });

  testWidgets('연결된 채 끝나면 전과 같다(끝 알림 뒤 닫힘)', (tester) async {
    final (controller, service, dock, companions) = await _prepared(tester);
    controller.pickInventory(const [InventoryScanProfile.techNotes]);
    unawaited(controller.startPick());
    await _settle(tester);
    service.inputFinished('q-1');
    service.terminal('q-1');
    await _settle(tester);
    expect(controller.companionActive, isTrue);
    await tester.pump(scanItemDockCloseDelay);
    await _settle(tester);
    expect(dock.calls, ['dock:mock-window', 'restore']);
    expect(companions.last, isNull);
  });

  testWidgets('마지막 종류 분석 중 플래너로 돌아가기 — 누르면 닫히고 분석 끝은 그대로', (tester) async {
    final (controller, service, dock, companions) = await _prepared(tester);
    controller.pickInventory(const [InventoryScanProfile.techNotes]);
    unawaited(controller.startPick());
    await _settle(tester);
    expect(controller.companionActive, isTrue);
    expect(companions.last?.onReturn, isNull);
    service.inputFinished('q-1');
    await _settle(tester);
    final onReturn = companions.last?.onReturn;
    expect(onReturn, isNotNull);

    onReturn!();
    await _settle(tester);
    expect(controller.companionActive, isFalse);
    expect(dock.calls, ['dock:mock-window', 'restore']);
    expect(companions.last, isNull);
    expect(controller.inventoryAnalyzing, isTrue);

    service.terminal('q-1');
    await _settle(tester);
    await tester.pump(scanItemDockCloseDelay);
    await _settle(tester);
    expect(controller.inventoryAnalyzing, isFalse);
    expect(dock.calls, ['dock:mock-window', 'restore']);
  });

  testWidgets('여러 종류 큐의 앞 종류 분석 중에는 돌아가기가 없고 마지막 종류에서 생긴다', (tester) async {
    final (controller, service, dock, companions) = await _prepared(tester);
    controller.pickInventory(const [
      InventoryScanProfile.techNotes,
      InventoryScanProfile.tacticalBd,
    ]);
    unawaited(controller.startPick());
    await _settle(tester);
    service.inputFinished('q-1');
    await _settle(tester);
    expect(controller.inventoryAnalyzing, isTrue);
    expect(companions.last?.analyzing, isTrue);
    expect(companions.last?.onReturn, isNull);

    service.terminal('q-1');
    await _settle(tester);
    expect(service.starts, [
      InventoryScanProfile.techNotes,
      InventoryScanProfile.tacticalBd,
    ]);
    service.inputFinished('q-2');
    await _settle(tester);
    expect(companions.last?.onReturn, isNotNull);
    expect(dock.calls, ['dock:mock-window']);
  });

  testWidgets('진행 창은 돌아가기가 있으면 일시정지 자리에 그 버튼을 둔다', (tester) async {
    var returned = 0;
    ScanCompanionState state({VoidCallback? onReturn}) => ScanCompanionState(
      phase: ScanCompanionPhase.running,
      analyzing: true,
      names: '기술 노트',
      chipLabel: '분석 중',
      chipTone: AppTones.pink,
      countText: '28',
      countCaption: '칸',
      fraction: null,
      barColor: AppColors.accent,
      kinds: const [
        ScanCompanionKind(
          id: 'tech_notes',
          label: '기술 노트',
          chipLabel: '28칸',
          chipTone: AppTones.pink,
        ),
      ],
      onPause: () {},
      onCancel: () {},
      onReturn: onReturn,
    );
    Future<void> pump(ScanCompanionState value) async {
      await tester.binding.setSurfaceSize(const Size(375, 750));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: SizedBox(
            width: 375,
            height: 750,
            child: ScanCompanionDock(state: value),
          ),
        ),
      );
      await tester.pump();
    }

    await pump(state());
    expect(find.byKey(const ValueKey('scan-dock-pause')), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-dock-return')), findsNothing);

    await pump(state(onReturn: () => returned += 1));
    expect(find.byKey(const ValueKey('scan-dock-pause')), findsNothing);
    expect(find.text(scanDockReturnLabel), findsOneWidget);
    expect(find.byKey(const ValueKey('scan-dock-cancel')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('scan-dock-return')));
    await tester.pump();
    expect(returned, 1);
    expect(tester.takeException(), isNull);
  });
}
