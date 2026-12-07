// R-60(⑩ · XB P0 11-29 · CM 08:50): ⑧ 실기에서 학생 전체 스캔이 시작되지 않았던 화면 쪽 세 자리.
// ① 스캔 탭 계정: 숨은 계정 패널이 처음 한 번만 넘기므로 그 읽기가 실패하면 '—'로 남았다 → 계정이 비어 있을 때만 연결 성립 ·
//    게임 창 연결 · 준비 새로고침에서 다시 읽는다(늦은 응답은 버린다).
// ② 학생 전체 스캔 시작: 아이템처럼 grant → dock → 세션 시작(학생 1명은 그대로 요청 0).
// ③ 옆 창 클릭 · 키(`input_focus_changed`)로 멈추면 전경 권한을 다시 넘긴다(게임 안 입력 · 옆 창이 없을 때는 0).
// 실제 시간 대기 0(가짜 runner · 가짜 창 붙이기).
import 'dart:async';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/foreground_grant_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

const _pid = 48213;

class _Service extends MockAppService
    with F3dScannedHistory
    implements BackendProcessIdentityService {
  _Service(this.order);

  final List<String> order;
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  var _sequence = 0;
  var _starts = 0;

  /// 계정 목록 읽기: 차례대로 이 동작을 쓴다(비면 기본 Mock 목록).
  final List<Future<List<RepositoryProfile>> Function()> profileReads = [];
  var profileListCalls = 0;

  @override
  int? currentBackendProcessId = _pid;

  @override
  Stream<ScannerEvent> get scannerEvents => events.stream;

  @override
  Future<List<RepositoryProfile>> listProfiles() {
    profileListCalls += 1;
    if (profileReads.isNotEmpty) return profileReads.removeAt(0)();
    return super.listProfiles();
  }

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async {
    _starts += 1;
    order.add('start:${kind.name}:${studentScanMode.name}');
    return ScannerSession(
      id: 's-$_starts',
      generation: 1,
      kind: kind,
      studentScanMode: studentScanMode,
      inputPolicy: scannerSessionInputPolicy,
      resumeEffectVersion: scannerResumeEffectVersion,
    );
  }

  void paused(String reason) {
    _sequence += 1;
    events.add(
      ScannerEvent(
        sessionId: 's-$_starts',
        generation: 1,
        sequence: _sequence,
        kind: ScannerKind.student,
        eventKind: ScannerEventKind.paused,
        payload: {'reason': reason, 'resume_effect': 'continue'},
      ),
    );
  }

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

class _Grants implements ForegroundGrantService {
  _Grants(this.order);

  final List<String> order;
  final List<int> pids = [];

  @override
  Future<ForegroundGrantResult> allowBackendForeground(int pid) async {
    order.add('grant');
    pids.add(pid);
    return const ForegroundGrantResult(
      ForegroundGrantCode.granted,
      target: ForegroundGrantTarget.child,
    );
  }
}

class _Dock implements WindowDockService {
  _Dock(this.order, {this.fail = false});

  final List<String> order;
  final bool fail;

  @override
  Future<ScanDockPlacement> dockBeside(String targetId) async {
    order.add('dock:$targetId');
    if (fail) throw StateError('no dock');
    return const ScanDockPlacement(
      side: 'right',
      width: 270,
      height: 720,
      gameResized: false,
    );
  }

  @override
  Future<void> restore() async => order.add('restore');
}

class _Rig {
  _Rig({bool dockFails = false}) : order = [] {
    service = _Service(order);
    grants = _Grants(order);
    controller =
        ScanSessionController(service: service, foregroundGrantService: grants)
          ..windowDockService = _Dock(order, fail: dockFails)
          ..onCompanionChanged = (_) {};
  }

  final List<String> order;
  late final _Service service;
  late final _Grants grants;
  late final ScanSessionController controller;
}

Future<void> _settle(WidgetTester tester) async {
  for (var step = 0; step < 6; step += 1) {
    await tester.pump(const Duration(milliseconds: 1));
  }
}

Future<_Rig> _rig(WidgetTester tester, {bool dockFails = false}) async {
  final rig = _Rig(dockFails: dockFails);
  addTearDown(rig.service.dispose);
  addTearDown(rig.controller.dispose);
  rig.controller.ensureStarted();
  await _settle(tester);
  return rig;
}

Future<RepositoryProfile> _selected(_Service service) async =>
    (await service.listProfiles()).firstWhere(
      (profile) => profile.selected,
      orElse: () => throw StateError('no selected profile in the mock'),
    );

Future<void> _startFull(WidgetTester tester, _Rig rig) async {
  rig.controller.chooseTarget('mock-window');
  await tester.pump();
  rig.controller.pickStudent(StudentScanMode.full);
  unawaited(rig.controller.startPick());
  await _settle(tester);
}

void main() {
  group('① 스캔 탭 계정 다시 읽기', () {
    testWidgets('첫 읽기(계정 패널)가 실패해 비어 있으면 준비 새로고침이 고른 계정을 다시 읽고 시작할 수 있다', (
      tester,
    ) async {
      final rig = await _rig(tester);
      final controller = rig.controller;
      final reads = rig.service.profileListCalls;
      expect(
        controller.profile,
        isNull,
        reason: '패널 없이 시작 — 첫 준비 읽기는 계정을 읽지 않는다',
      );
      expect(reads, 0);

      rig.service.profileReads.add(
        () => Future.error(StateError('repository.profile.list timed out')),
      );
      unawaited(controller.refreshPreparation());
      await _settle(tester);
      expect(controller.profile, isNull, reason: '실패는 조용히 두고 다음 기회에 다시 읽는다');

      unawaited(controller.refreshPreparation());
      await _settle(tester);
      final selected = await _selected(rig.service);
      expect(controller.profile?.id, selected.id);
      expect(controller.canStart, isFalse, reason: '게임 창은 아직 고르지 않았다');
      controller.chooseTarget('mock-window');
      await tester.pump();
      expect(controller.canStart, isTrue);
    });

    testWidgets('연결이 성립하면(끊김 → 연결) 비어 있는 계정을 다시 읽는다 · 이미 있으면 읽지 않는다', (
      tester,
    ) async {
      final rig = await _rig(tester);
      final controller = rig.controller;
      rig.service.setConnection(BackendConnection.disconnected);
      await _settle(tester);
      expect(rig.service.profileListCalls, 0);
      rig.service.setConnection(BackendConnection.connected);
      await _settle(tester);
      expect(rig.service.profileListCalls, 1);
      expect(controller.profile, isNotNull);

      final calls = rig.service.profileListCalls;
      rig.service.setConnection(BackendConnection.disconnected);
      await _settle(tester);
      rig.service.setConnection(BackendConnection.connected);
      await _settle(tester);
      unawaited(controller.refreshPreparation());
      await _settle(tester);
      expect(rig.service.profileListCalls, calls, reason: '계정이 있으면 다시 읽지 않는다');
    });

    testWidgets('늦게 온 목록 응답은 그 사이 정해진 계정(튜토리얼 임시 계정 등)을 덮지 않는다', (
      tester,
    ) async {
      final rig = await _rig(tester);
      final controller = rig.controller;
      final pending = Completer<List<RepositoryProfile>>();
      rig.service.profileReads.add(() => pending.future);
      unawaited(controller.refreshPreparation());
      await _settle(tester);

      final profiles = await rig.service.listProfiles();
      final other = profiles.firstWhere(
        (profile) => !profile.selected,
        orElse: () => profiles.first,
      );
      await controller.selectProfile(other);
      await _settle(tester);
      pending.complete(profiles);
      await _settle(tester);
      expect(controller.profile?.id, other.id);
    });
  });

  group('② 학생 전체 스캔 시작 때 전경 전달', () {
    testWidgets('학생 전체: grant → dock → 세션 시작(아이템과 같은 순서)', (tester) async {
      final rig = await _rig(tester);
      await rig.controller.selectProfile(await _selected(rig.service));
      await _startFull(tester, rig);
      expect(rig.order, ['grant', 'dock:mock-window', 'start:student:full']);
      expect(rig.grants.pids, [_pid]);
      expect(rig.controller.stage, ScanSessionStage.running);
    });

    testWidgets('학생 1명은 지금 그대로 요청 0 · 붙이지 않는다', (tester) async {
      final rig = await _rig(tester);
      await rig.controller.selectProfile(await _selected(rig.service));
      rig.controller.chooseTarget('mock-window');
      await tester.pump();
      rig.controller.pickStudent(StudentScanMode.single);
      unawaited(rig.controller.startPick());
      await _settle(tester);
      expect(rig.order, ['start:student:single']);
    });
  });

  group('③ 옆 창 클릭 · 키 뒤 전경 복귀', () {
    testWidgets(
      '옆 창 입력(input_focus_changed)으로 멈추면 전경 권한을 다시 넘긴다 · 게임 안 입력은 0',
      (tester) async {
        final rig = await _rig(tester);
        await rig.controller.selectProfile(await _selected(rig.service));
        await _startFull(tester, rig);
        expect(rig.grants.pids, hasLength(1));

        rig.service.paused('input_focus_changed');
        await _settle(tester);
        expect(rig.grants.pids, hasLength(2));
        expect(rig.order.last, 'grant');

        rig.service.paused('game_input_detected');
        await _settle(tester);
        expect(rig.grants.pids, hasLength(2), reason: '게임 안 입력은 게임이 앞이다');
      },
    );

    testWidgets('옆 창이 없으면(붙이기 실패) 다시 넘기지 않는다', (tester) async {
      final rig = await _rig(tester, dockFails: true);
      await rig.controller.selectProfile(await _selected(rig.service));
      await _startFull(tester, rig);
      expect(rig.controller.companionActive, isFalse);
      final grants = rig.grants.pids.length;
      rig.service.paused('input_focus_changed');
      await _settle(tester);
      expect(rig.grants.pids, hasLength(grants));
    });
  });
}
