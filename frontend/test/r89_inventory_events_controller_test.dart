// R-89 계약 v1(debug/mmc_g21_20261202/r89-contract.md 3 · 4절) 컨트롤러: `input_finished`면 큐의 마지막 종류일 때만 진행 창을
// 닫는다 · `slot_read`는 칸마다 revision이 큰 것만 남긴다 · 새 세션에서 비운다 · '분석 중'은 terminal 전까지.
// 이벤트는 시험이 낸다(FE8-g3 큐 시험과 같은 꼴의 가짜 서비스). 값은 합성이다.
import 'dart:async';

import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_item_queue.dart'
    show scanItemDockCloseDelay;
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/widgets/scan_companion_dock.dart';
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
  testWidgets('한 종류: input_finished 뒤에도 진행 창은 분석 중으로 남고 · terminal 뒤 끝 알림을 보인 다음 닫힌다(㉓ B4)', (
    tester,
  ) async {
    final (controller, service, dock, companions) = await _prepared(tester);
    controller.pickInventory(const [InventoryScanProfile.techNotes]);
    unawaited(controller.startPick());
    await _settle(tester);
    expect(dock.calls, ['dock:mock-window']);
    expect(controller.companionActive, isTrue);
    expect(controller.inventoryAnalyzing, isFalse);

    service.inputFinished('q-1');
    await _settle(tester);
    // ㉓ B4(사용자 12-06 14:18): 분석이 끝날 때까지 작은 진행 창을 그대로 둔다.
    expect(dock.calls, ['dock:mock-window']);
    expect(controller.companionActive, isTrue);
    expect(companions.last?.analyzing, isTrue);
    expect(companions.last?.chipLabel, '분석 중');
    expect(controller.inventoryInputFinished?.slots, 83);
    expect(controller.stage, ScanSessionStage.running);
    expect(controller.inventoryAnalyzing, isTrue);

    service.terminal('q-1');
    await _settle(tester);
    expect(controller.inventoryAnalyzing, isFalse);
    expect(companions.last?.card?.title, '스캔을 마쳤습니다');
    await tester.pump(scanItemDockCloseDelay);
    await _settle(tester);
    expect(dock.calls, ['dock:mock-window', 'restore']);
    expect(companions.last, isNull);
  });

  testWidgets('두 종류: 앞 종류의 input_finished에서는 진행 창을 둔다', (tester) async {
    final (controller, service, dock, _) = await _prepared(tester);
    controller.pickInventory(const [
      InventoryScanProfile.techNotes,
      InventoryScanProfile.tacticalBd,
    ]);
    unawaited(controller.startPick());
    await _settle(tester);
    expect(controller.itemQueueRunning, isTrue);
    service.inputFinished('q-1');
    await _settle(tester);
    expect(dock.calls, ['dock:mock-window']);
    expect(controller.companionActive, isTrue);

    service.terminal('q-1');
    await _settle(tester);
    expect(service.starts, hasLength(2));
    // 새 세션(다음 종류)은 칸 결과 · 입력 끝을 비우고 시작한다.
    expect(controller.inventoryInputFinished, isNull);
    expect(controller.inventorySlotReads, isEmpty);
    service.inputFinished('q-2');
    await _settle(tester);
    // ㉓ B4: 마지막 종류의 input_finished에서도 진행 창을 둔다.
    expect(dock.calls, ['dock:mock-window']);
    expect(controller.companionActive, isTrue);
  });

  testWidgets('slot_read: 칸마다 revision이 큰 것 · 칸 번호 순', (tester) async {
    final (controller, service, _, _) = await _prepared(tester);
    controller.pickInventory(const [InventoryScanProfile.techNotes]);
    unawaited(controller.startPick());
    await _settle(tester);
    service
      ..slotRead('q-1', 7, 1, 'a')
      ..slotRead('q-1', 3, 2, 'b')
      ..slotRead('q-1', 7, 3, 'c')
      ..slotRead('q-1', 3, 1, 'stale');
    await _settle(tester);
    expect(
      controller.inventorySlotReads.map((read) => (read.index, read.itemId)),
      [(3, 'b'), (7, 'c')],
    );
  });
}
