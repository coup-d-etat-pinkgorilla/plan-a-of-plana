// ㉕-d CF V-series (CM 12-09 09:55 · UA 12-09 B1 · B2 · 01:04): 가짜 서비스 · 가짜 창 붙이기, 게임 0 · 백엔드 0.
// V1 거절 이벤트 진단 줄 · V2 학생 진행 창 목록 · V3 그림 세대 다시 묻기 · V4 끊긴 학생 세션 끝내기 · V6 인벤토리 등급 배경.
import 'dart:async';

import 'package:ba_planner_v7/services/app_service.dart'
    show BackendConnection, InventoryCatalogEntry;
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/game_art_sources.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart'
    show BackendDisconnectedException, rejectedEventShape;
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_view_model.dart';
import 'package:ba_planner_v7/ui/inventory/inventory_workspace.dart';
import 'package:ba_planner_v7/ui/kit/game_assets.dart';
import 'package:ba_planner_v7/ui/kit/item_background_rule.dart';
import 'package:ba_planner_v7/ui/kit/item_icon_tile.dart';
import 'package:ba_planner_v7/ui/scan/scan_reasons.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_student_companion.dart';
import 'package:ba_planner_v7/ui/widgets/scan_companion_dock.dart'
    show ScanCompanionStudentStatus;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

class _Service extends MockAppService with F3dScannedHistory {
  _Service({super.fullStudentCatalog});
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final Map<String, int> _sequence = {};
  final Map<String, ScannerKind> _kinds = {};
  var _starts = 0;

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
    _starts += 1;
    final id = 'v-$_starts';
    _kinds[id] = kind;
    return ScannerSession(
      id: id,
      generation: 1,
      kind: kind,
      studentScanMode: studentScanMode,
    );
  }

  @override
  Future<Map<String, dynamic>> cancelScannerSession(
    ScannerSession session,
  ) async => const {'accepted': true};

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
        kind: _kinds[sessionId]!,
        eventKind: kind,
        payload: payload,
      ),
    );
  }

  void feedback(String sessionId, String studentId) =>
      emit(sessionId, ScannerEventKind.feedback, {
        'student_id': studentId,
        'field': 'student_id',
        'values': <String, dynamic>{},
      });

  void candidate(
    String sessionId,
    String studentId, {
    Map<String, dynamic> values = const {},
    int revision = 1,
    bool review = false,
  }) => emit(sessionId, ScannerEventKind.candidate, {
    'candidate': {
      'candidate_id': 'candidate-$studentId',
      'session_id': sessionId,
      'generation': 1,
      'revision': revision,
      'scan_kind': 'student',
      'payload': {
        'version': 1,
        'student_id': studentId,
        'values': values,
        'provenance': <String, dynamic>{},
      },
      'evidence': const <dynamic>[],
      'review_required': review,
      'approved': false,
      'audit': const <dynamic>[],
    },
  });

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

class _Dock implements WindowDockService {
  @override
  Future<ScanDockPlacement> dockBeside(String targetId) async =>
      const ScanDockPlacement(
        side: 'right',
        width: 375,
        height: 750,
        gameResized: false,
      );

  @override
  Future<void> restore() async {}
}

Future<(ScanSessionController, _Service)> _prepared(
  WidgetTester tester, {
  bool fullCatalog = false,
}) async {
  final service = _Service(fullStudentCatalog: fullCatalog);
  addTearDown(service.dispose);
  final controller = ScanSessionController(service: service)
    ..windowDockService = _Dock();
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
  return (controller, service);
}

Future<void> _settle(WidgetTester tester) async {
  for (var step = 0; step < 5; step += 1) {
    await tester.pump(const Duration(milliseconds: 1));
  }
}

Future<String> _startStudent(
  WidgetTester tester,
  ScanSessionController controller,
  StudentScanMode mode,
) async {
  controller.pickStudent(mode);
  unawaited(controller.startPick());
  await _settle(tester);
  expect(controller.stage, ScanSessionStage.running);
  expect(controller.session!.kind, ScannerKind.student);
  return controller.session!.id;
}

/// V3: status만 차례로 던지는 가짜 준비 서비스.
class _Prep implements AssetPreparationService {
  _Prep(this.script);

  final List<Object> script;
  var calls = 0;

  @override
  Stream<AssetPrepareEvent> get assetPrepareEvents => const Stream.empty();

  @override
  Future<AssetPrepareStatus> assetPrepareStatus() async {
    calls += 1;
    throw script[(calls - 1).clamp(0, script.length - 1)];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('V1 거절 이벤트 진단', () {
    test('모양 줄은 메서드 · 이벤트 종류 · 후보 payload 키 이름만', () {
      final shape = rejectedEventShape({
        'protocol': 1,
        'type': 'event',
        'method': 'scanner.session.event',
        'payload': {
          'session_id': 'session-secret-1',
          'event_kind': 'candidate',
          'candidate': {
            'candidate_id': 'candidate-secret-2',
            'payload': {
              'version': 1,
              'student_id': null,
              'values': <String, dynamic>{},
              'provenance': <String, dynamic>{},
              'reconciliation': {'status': 'not_applicable'},
            },
          },
        },
      });
      expect(
        shape,
        'scanner.session.event candidate '
        'payload keys provenance,reconciliation,student_id,values,version',
      );
      expect(shape, isNot(contains('secret')));
      expect(
        rejectedEventShape({
          'method': 'Bad Name',
          'payload': {'event_kind': 'x y'},
        }),
        '? ?',
      );
    });

    test('미식별 학생 payload는 계약대로 네 키 정확히 — reconciliation이 붙으면 거절(백엔드 고침 몫)', () {
      final exact = {
        'version': 1,
        'student_id': null,
        'values': <String, dynamic>{},
        'provenance': <String, dynamic>{},
      };
      expect(isUnidentifiedStudentPayload(exact), isTrue);
      expect(
        isUnidentifiedStudentPayload({
          ...exact,
          'reconciliation': {
            'version': 1,
            'status': 'not_applicable',
            'proposals': <Object>[],
            'reviews': <Object>[],
          },
        }),
        isFalse,
      );
    });
  });

  group('V4 끊긴 학생 세션', () {
    testWidgets('전체 스캔 중 끊기면 실패로 끝나고, 다시 붙어도 진행 중으로 돌아가지 않는다', (tester) async {
      final (controller, service) = await _prepared(tester);
      final id = await _startStudent(tester, controller, StudentScanMode.full);
      service.emit(id, ScannerEventKind.progress, {
        'current': 35,
        'total': null,
        'message_key': 'scanner.student.identify',
      });
      service.feedback(id, 'noa');
      await _settle(tester);

      service.setConnection(BackendConnection.disconnected);
      await _settle(tester);
      expect(controller.stage, ScanSessionStage.terminal);
      expect(controller.outcome, 'failed');
      expect(controller.terminalError?['code'], scanBackendLostCode);
      expect(controller.sessionError, scanBackendLostText);
      expect(controller.sessionError, contains('Backend disconnected'));
      expect(controller.recent.first.outcome, 'failed');
      expect(controller.companionActive, isFalse);

      service.setConnection(BackendConnection.connected);
      await _settle(tester);
      expect(controller.stage, ScanSessionStage.terminal);
      expect(
        scanEndReasonFor(controller)?.line,
        allOf(contains('학생 스캔이 실패로 끝났습니다'), contains('계산 엔진 연결이 끊겨')),
      );
    });

    test('끝 코드 문구', () {
      expect(scanEndCodeText(scanBackendLostCode), contains('계산 엔진 연결이 끊겨'));
    });
  });

  group('V2 학생 진행 창 읽은 목록', () {
    testWidgets('전체 스캔: 방문 feedback으로 줄을 먼저 쌓고, 후보가 오면 같은 줄이 된다', (
      tester,
    ) async {
      final (controller, service) = await _prepared(tester);
      final id = await _startStudent(tester, controller, StudentScanMode.full);
      service
        ..feedback(id, 'noa')
        ..feedback(id, 'hina')
        ..feedback(id, 'noa'); // 한 바퀴 끝의 다시 봄 — 자리를 옮기지 않는다.
      await _settle(tester);
      var rows = scanStudentFeed(controller);
      expect([for (final row in rows) row.id], ['visit-noa', 'visit-hina']);
      expect([for (final row in rows) row.status], [null, null]);
      expect(rows.map((row) => row.student!.detail), [null, null]);
      expect(
        scanStudentCompanionStateFor(controller)!.kinds.single.fullStudentScan,
        isTrue,
      );
      expect(controller.visitedStudentIds, ['noa', 'hina']);
      expect(controller.observedStudentIds, ['noa', 'hina']);

      service
        ..candidate(
          id,
          'hina',
          values: {'student_star': 5, 'level': 90, 'bond_rank': 30},
        )
        ..candidate(
          id,
          'mika',
          values: {'level': 78, 'weapon_star': 3},
        ); // 방문 feedback 없이 온 후보는 뒤에 붙는다.
      await _settle(tester);
      rows = scanStudentFeed(controller);
      expect(
        [for (final row in rows) row.id],
        ['visit-noa', 'visit-hina', 'candidate-mika'],
      );
      expect(rows.map((row) => row.student!.detail), [
        null,
        '★5 · Lv 90 · 인연 30',
        'Lv 78',
      ]);
      expect(rows[1].iconAsset, GameAssets.studentPortrait('hina'));
    });

    testWidgets('W2-B 같은 방문에서 복장 초상을 유지하고 수정된 후보의 값만 보입니다', (tester) async {
      final (controller, service) = await _prepared(tester, fullCatalog: true);
      final id = await _startStudent(tester, controller, StudentScanMode.full);
      const form = 'hoshino_battle#2';
      service.feedback(id, form);
      await _settle(tester);
      final visit = scanStudentFeed(controller).single;
      expect(visit.iconAsset, 'assets/student_portraits/hoshino_battle_1.png');
      expect(visit.student!.detail, isNull);
      service.candidate(id, form, values: {'level': 77, 'bond_rank': 12});
      await _settle(tester);
      expect(
        scanStudentFeed(controller).single.student!.detail,
        'Lv 77 · 인연 12',
      );
      service.candidate(
        id,
        form,
        revision: 2,
        review: true,
        values: {'level': 78},
      );
      await _settle(tester);
      final updated = scanStudentFeed(controller).single;
      expect(updated.id, visit.id);
      expect(updated.iconAsset, visit.iconAsset);
      expect(updated.status, ScanCompanionStudentStatus.needsReview);
      expect(updated.student!.detail, 'Lv 78');
    });

    testWidgets('한 명 스캔(feedback 없음)은 예전처럼 후보 순서', (tester) async {
      final (controller, service) = await _prepared(tester);
      final id = await _startStudent(
        tester,
        controller,
        StudentScanMode.single,
      );
      expect(
        scanStudentCompanionStateFor(controller)!.kinds.single.fullStudentScan,
        isFalse,
      );
      service.candidate(id, 'noa');
      await _settle(tester);
      expect(
        [for (final row in scanStudentFeed(controller)) row.id],
        ['candidate-noa'],
      );
    });

    // 1.0.1 A4(CF 10:05 · CM 12:00): 알아보지 못한 학생 후보는 `student_id`가 없어 줄이 없었다. 이제 끝에 '미식별' 줄이 붙는다.
    testWidgets('알아보지 못한 학생 후보는 끝에 미식별 줄로 보인다', (tester) async {
      final (controller, service) = await _prepared(tester);
      final id = await _startStudent(tester, controller, StudentScanMode.full);
      service
        ..feedback(id, 'noa')
        ..candidate(id, 'noa')
        ..emit(id, ScannerEventKind.candidate, {
          'candidate': {
            'candidate_id': 'candidate-unknown-1',
            'session_id': id,
            'generation': 1,
            'revision': 1,
            'scan_kind': 'student',
            'payload': {
              'version': 1,
              'student_id': null,
              'values': <String, dynamic>{},
              'provenance': <String, dynamic>{},
            },
            'evidence': const <dynamic>[],
            'review_required': true,
            'approved': false,
            'audit': const <dynamic>[],
          },
        });
      await _settle(tester);
      final rows = scanStudentFeed(controller);
      expect(
        [for (final row in rows) row.id],
        ['visit-noa', 'candidate-unknown-1'],
      );
      expect(rows.last.text, scanStudentFeedUnidentifiedName);
      expect(rows.last.iconAsset, isNull);
      expect(rows.last.student!.detail, isEmpty);
      expect(rows.last.status, ScanCompanionStudentStatus.unidentified);
      expect(rows.last.status!.label, '미식별');
    });
  });

  group('V3 그림 세대 다시 묻기', () {
    testWidgets('시간 초과 · 끊김이면 2초 · 5초 뒤 다시 묻고, 다른 실패면 멈춘다', (tester) async {
      final prep = _Prep([
        TimeoutException('status'),
        BackendDisconnectedException('gone'),
        StateError('no generation'),
      ]);
      final art = GameArtController(
        preparation: prep,
        userRoot: 'user-root',
        readFile: (_) async => throw StateError('no file'),
      );
      addTearDown(art.dispose);
      await art.refresh();
      expect(prep.calls, 1);
      await tester.pump(const Duration(milliseconds: 1999));
      expect(prep.calls, 1);
      await tester.pump(const Duration(milliseconds: 1));
      expect(prep.calls, 2);
      await tester.pump(const Duration(seconds: 5));
      expect(prep.calls, 3);
      await tester.pump(const Duration(minutes: 2));
      expect(prep.calls, 3, reason: '다른 실패 뒤에는 다시 묻지 않는다');
      expect(art.generationSha256, isNull);
    });

    testWidgets('dispose하면 기다리던 다시 묻기가 없다', (tester) async {
      final prep = _Prep([TimeoutException('status')]);
      final art = GameArtController(preparation: prep, userRoot: 'user-root');
      await art.refresh();
      expect(prep.calls, 1);
      art.dispose();
      await tester.pump(const Duration(minutes: 1));
      expect(prep.calls, 1);
    });

    testWidgets('간격은 2 · 5 · 10 · 20 · 30초, 그 뒤 30초를 되풀이', (tester) async {
      final prep = _Prep([TimeoutException('status')]);
      final art = GameArtController(preparation: prep, userRoot: 'user-root');
      await art.refresh();
      for (final (index, seconds) in [2, 5, 10, 20, 30, 30].indexed) {
        await tester.pump(Duration(seconds: seconds));
        expect(prep.calls, index + 2, reason: 'after $seconds s');
      }
      // 시간 초과가 끝없이 되풀이되므로 다음 다시 묻기가 늘 남는다 — 타이머 검사(본문 끝) 전에 지운다.
      art.dispose();
    });
  });

  group('V6 인벤토리 등급 배경', () {
    testWidgets('전체 아이템 타일은 계획 화면과 같은 itemBackgroundFor', (tester) async {
      for (final (itemId, expected) in [
        ('Item_Icon_Material_ExSkill_Gehenna_3', ItemBackground.purple),
        ('Item_Icon_SkillBook_Gehenna_2', ItemBackground.yellow),
        ('Item_Icon_SkillBook_Gehenna_1', ItemBackground.blue),
        ('Item_Icon_SkillBook_Ultimate', ItemBackground.purple),
        ('Item_Icon_ExpItem_0', ItemBackground.basic),
      ]) {
        expect(itemBackgroundFor(itemId), expected, reason: itemId);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: InventoryItemTile(
                  view: InventoryItemView(
                    item: InventoryCatalogEntry(
                      resourceKey: itemId,
                      itemId: itemId,
                      displayName: itemId,
                      category: 'tactical_bd',
                      profileId: 'tactical_bd',
                      orderIndex: 0,
                      zeroFillAllowed: true,
                      school: null,
                      family: null,
                      tier: null,
                    ),
                    order: 0,
                    present: true,
                    quantity: '12',
                  ),
                  selected: false,
                  onTap: () {},
                ),
              ),
            ),
          ),
        );
        expect(
          tester.widget<ItemIconTile>(find.byType(ItemIconTile)).background,
          expected,
          reason: itemId,
        );
      }
    });
  });
}
