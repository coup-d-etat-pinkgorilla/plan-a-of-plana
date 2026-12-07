// X4D: 실제 Python 백엔드(XB X4 runtime, `core.backend_process` 그대로)로 튜토리얼 임시 계정 한 바퀴를 돈다.
// F3c-1 때의 "unknown_method → 미지원" 가정은 X4 runtime으로 바뀌었다(지원). 수용 기준은 XB 2026-10-24 23:38:
// create · current → 가상 대상 학생 전체 · tech_notes · tactical_bd(기존 이벤트 모양) → 기존 review · commit → reset(옛 session
// 거부) → end(원래 계정 bytes 보존 · 선택 복원) → process 재시작 뒤 orphan 정리. 실계정 목록 · 통계 분리, native target 분리
// (가상 대상은 임시 계정에서만).
// 격리: [IsolatedBackend](임시 사용자 폴더 위의 실제 ProcessAppService — 실제 사용자 폴더 · 이관 경로를 건드리지 않는다.
// fe_gate.ps1은 이 이름으로 process 시험을 골라 차례로 돌린다). 합성 데이터는 추적 fixture `dataset-v4.json`과 대조한다(A1D: v3 → v4, 노트 · BD 이름 라벨만 다름).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_x4d.dart';

const _datasetPath = '../contracts/fixtures/tutorial_practice/dataset-v4.json';

Map<String, dynamic> _dataset() =>
    jsonDecode(File(_datasetPath).readAsStringSync()) as Map<String, dynamic>;

List<Map<String, dynamic>> _rows(Object? raw) => [
  for (final row in raw as List) Map<String, dynamic>.from(row as Map),
];

/// 세션의 terminal 이벤트까지 기다린 뒤 그 세션 이벤트 목록.
Future<List<ScannerEvent>> _untilTerminal(
  List<ScannerEvent> events,
  ScannerSession session,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (DateTime.now().isBefore(deadline)) {
    final mine = [
      for (final event in events)
        if (event.sessionId == session.id) event,
    ];
    if (mine.any((event) => event.eventKind == ScannerEventKind.terminal)) {
      return mine;
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('no terminal event for ${session.id}');
}

/// 기존 이벤트 모양: 1부터 빈틈없는 sequence, phase → progress → candidate → terminal(completed).
void _expectExistingShape(List<ScannerEvent> events, {required int total}) {
  expect(
    events.map((event) => event.sequence),
    orderedEquals(List.generate(events.length, (index) => index + 1)),
  );
  expect(
    events.map((event) => event.eventKind),
    containsAllInOrder([
      ScannerEventKind.phase,
      ScannerEventKind.progress,
      ScannerEventKind.candidate,
      ScannerEventKind.terminal,
    ]),
  );
  expect(events.last.payload['outcome'], 'completed');
  final progress = [
    for (final event in events)
      if (event.eventKind == ScannerEventKind.progress &&
          event.payload['total'] != null)
        event,
  ];
  expect(progress, isNotEmpty);
  expect(progress.map((event) => event.payload['total']).toSet(), {total});
  expect(progress.last.payload['current'], total);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real runtime: create · virtual scans · review/commit · reset · end',
    () async {
      final backend = await IsolatedBackend.start(
        'life_',
        entryScript: tutorialNoGameEntry,
      );
      final service = backend.service;
      final dataset = _dataset();
      final events = <ScannerEvent>[];
      final eventErrors = <Object>[];
      final subscription = service.scannerEvents.listen(
        events.add,
        onError: eventErrors.add,
      );
      try {
        await service.reconnect();
        // 1. 지원(F3c-1의 unsupported 가정 대체) · 아직 임시 계정 없음.
        expect(service.practiceSupport, TutorialPracticeSupport.unknown);
        expect(
          await service.probePracticeSupport(),
          TutorialPracticeSupport.supported,
        );
        expect((await service.currentPractice()).practice, isNull);

        final main = await service.createProfile('Main', 'x4d-main');
        expect(main.isPractice, isFalse);
        final mainHistoryBefore = (await service.loadRepositoryHistorySummary([
          main.id,
        ])).profiles.single.toWire();
        final realBefore = backend.realBytes();
        expect(realBefore, isNotEmpty);

        // 2. create: 임시 계정을 고르고 원래 계정은 그대로.
        final created = await service.createPractice(
          PracticeCreateRequest(
            originProfileId: main.id,
            expectedOriginRevision: main.revision,
            idempotencyKey: 'x4d-create',
          ),
        );
        final practice = created.practice!;
        expect(practice.originProfileId, main.id);
        expect(practice.profileId, isNot(main.id));
        expect(practice.isPractice, isTrue);
        expect(practice.revision, 2); // seed: base 0 + 학생 · 인벤토리 2
        expect(created.selectedProfileId, practice.profileId);
        // 같은 key 재시도 = 같은 결과, 다른 key = practice_session_active.
        final retried = await service.createPractice(
          PracticeCreateRequest(
            originProfileId: main.id,
            expectedOriginRevision: main.revision,
            idempotencyKey: 'x4d-create',
          ),
        );
        expect(retried.toWire(), created.toWire());
        await expectLater(
          service.createPractice(
            PracticeCreateRequest(
              originProfileId: main.id,
              expectedOriginRevision: main.revision,
              idempotencyKey: 'x4d-create-2',
            ),
          ),
          throwsRemote('practice_session_active'),
        );
        final current = await service.currentPractice();
        expect(current.toWire(), created.toWire());
        expect(backend.ownedCount(), 1);

        // 3. 실계정 목록 · 통계 분리.
        final listed = await service.listProfiles();
        expect(listed.map((item) => item.id), [main.id]);
        expect(listed.single.selected, isFalse);
        expect(listed.single.isPractice, isFalse);
        final seeded = await service.loadRepositoryState(practice.profileId);
        expect(seeded.revision, practice.revision);
        expect(
          [for (final student in seeded.students) student.studentId]..sort(),
          [
            for (final row in _rows(dataset['previous_students']))
              row['student_id'] as String,
          ]..sort(),
        );
        final practiceHistory = (await service.loadRepositoryHistorySummary([
          practice.profileId,
        ])).profiles.single;
        expect(practiceHistory.totalScanSessionCount, 1); // 합성 지난 스캔 1회
        expect(practiceHistory.totalEventCount, 2); // 학생 · 인벤토리 bucket 2건
        expect(
          (await service.loadRepositoryHistorySummary([
            main.id,
          ])).profiles.single.toWire(),
          mainHistoryBefore,
        );
        await expectLater(
          service.loadRepositoryHistorySummary([main.id, practice.profileId]),
          throwsRemote('practice_profile_required'),
        );
        await expectLater(
          service.deleteProfile(practice.profileId, practice.revision, 'x4d-d'),
          throwsRemote('practice_profile_required'),
        );

        // 4. native target 분리: 임시 계정이 고른 동안 대상은 가상 하나뿐, 교차 시작은 거부.
        final targets = await service.listScannerTargets();
        expect(targets, hasLength(1));
        final virtual = targets.single;
        expect(virtual.id, practiceVirtualTargetId);
        expect(virtual.title, practiceVirtualTargetTitle);
        expect(virtual.status, ScannerTargetStatus.ready);
        expect(virtual.clientWidth, 1280);
        expect(virtual.clientHeight, 720);
        expect(virtual.game, ScannerTargetGame.blueArchive);
        await expectLater(
          service.startScannerSession(
            ScannerKind.student,
            practiceVirtualTargetId,
            profileId: main.id,
            studentScanMode: StudentScanMode.full,
          ),
          throwsRemote('practice_profile_required'),
        );
        await expectLater(
          service.startScannerSession(
            ScannerKind.student,
            'native-window-1',
            profileId: practice.profileId,
            studentScanMode: StudentScanMode.full,
          ),
          throwsRemote('practice_profile_required'),
        );

        // 5. 학생 전체 가상 스캔 → 기존 review · commit.
        final studentSession = await service.startScannerSession(
          ScannerKind.student,
          practiceVirtualTargetId,
          profileId: practice.profileId,
          studentScanMode: StudentScanMode.full,
        );
        final studentExamples = _rows(dataset['student_examples']);
        _expectExistingShape(
          await _untilTerminal(events, studentSession),
          total: studentExamples.length,
        );
        final studentSnapshot = await service.scannerSnapshot(studentSession);
        expect(studentSnapshot.terminal, 'completed');
        final candidates = studentSnapshot.candidates;
        expect(
          [for (final c in candidates) c.payload['student_id']],
          [
            for (final row in studentExamples)
              (row['student'] as Map)['student_id'],
          ],
        );
        expect(
          [for (final c in candidates) c.reviewRequired],
          [for (final row in studentExamples) row['review_required']],
        );
        final kanna = candidates.first;
        final approvedKanna = await service.reviewScannerCandidate(
          studentSession,
          kanna,
          kanna.payload,
          approve: true,
          reason: 'x4d_apply',
        );
        // 임시 계정 후보를 진짜 계정에 적용할 수 없다.
        await expectLater(
          service.commitScannerCandidate(
            studentSession,
            approvedKanna,
            profileId: main.id,
            expectedRepositoryRevision: main.revision,
            idempotencyKey: 'x4d-cross',
          ),
          throwsRemote('practice_profile_required'),
        );
        var revision = seeded.revision;
        final studentCommit = await service.commitScannerCandidate(
          studentSession,
          approvedKanna,
          profileId: practice.profileId,
          expectedRepositoryRevision: revision,
          idempotencyKey: 'x4d-student',
        );
        expect(studentCommit['revision'], revision + 1);
        revision += 1;
        final afterStudent = await service.loadRepositoryState(
          practice.profileId,
        );
        expect(
          afterStudent.students
              .singleWhere((s) => s.studentId == 'kanna_swimsuit')
              .values['level'],
          (studentExamples.first['student'] as Map)['values']['level'],
        );

        // 6. 아이템 가상 스캔은 차례로(FD-143): tech_notes → tactical_bd, 제안 승인 칸만 부분 승인(FD146).
        final inventory = dataset['inventory_examples'] as Map;
        var approvedTotal = 0;
        for (final profile in [
          InventoryScanProfile.techNotes,
          InventoryScanProfile.tacticalBd,
        ]) {
          final rows = _rows(inventory[profile.wireName]);
          final session = await service.startScannerSession(
            ScannerKind.inventory,
            practiceVirtualTargetId,
            profileId: practice.profileId,
            inventoryScanProfile: profile,
          );
          _expectExistingShape(
            await _untilTerminal(events, session),
            total: rows.length,
          );
          final candidate = (await service.scannerSnapshot(
            session,
          )).candidates.single;
          expect(candidate.reviewRequired, isTrue);
          final entries = [
            for (final entry in candidate.payload['entries'] as List)
              Map<String, dynamic>.from(entry as Map),
          ];
          expect(entries, [for (final row in rows) row['entry']]);
          final approvedKeys = {
            for (final row in rows)
              if (row['suggested_approval'] == true)
                (row['entry'] as Map)['key'] as String,
          };
          approvedTotal += approvedKeys.length;
          final approved = await service.reviewScannerCandidate(
            session,
            candidate,
            {
              ...candidate.payload,
              'entries': [
                for (final entry in entries)
                  if (approvedKeys.contains(entry['key'])) entry,
              ],
            },
            approve: true,
            reason: 'x4d_partial',
          );
          final committed = await service.commitScannerCandidate(
            session,
            approved,
            profileId: practice.profileId,
            expectedRepositoryRevision: revision,
            idempotencyKey: 'x4d-${profile.wireName}',
          );
          expect(committed['revision'], revision + 1);
          revision += 1;
        }
        expect(approvedTotal, 54); // 계약: 60칸 중 기본 승인 54
        expect(
          Directory(
            '${backend.storage.path}${Platform.pathSeparator}recognition_samples',
          ).existsSync(),
          isFalse,
        );
        expect(
          (await service.loadRepositoryHistorySummary([
            main.id,
          ])).profiles.single.toWire(),
          mainHistoryBefore,
        );

        // 7. reset: 같은 임시 계정 id, revision base + 2, 씨앗 상태로, 옛 session 거부.
        final reset = await service.resetPractice(
          PracticeResetRequest(
            profileId: practice.profileId,
            expectedRevision: revision,
            idempotencyKey: 'x4d-reset',
          ),
        );
        final afterReset = reset.practice!;
        expect(afterReset.profileId, practice.profileId);
        expect(afterReset.revision, revision + 2);
        expect(reset.selectedProfileId, practice.profileId);
        expect(backend.ownedCount(), 1);
        final reseeded = await service.loadRepositoryState(practice.profileId);
        expect(
          reseeded.students
              .singleWhere((s) => s.studentId == 'kanna_swimsuit')
              .values['level'],
          (_rows(dataset['previous_students']).first['values'] as Map)['level'],
        );
        await expectLater(
          service.scannerSnapshot(studentSession),
          throwsRemote('practice_profile_required'),
        );
        await expectLater(
          service.commitScannerCandidate(
            studentSession,
            approvedKanna,
            profileId: practice.profileId,
            expectedRepositoryRevision: afterReset.revision,
            idempotencyKey: 'x4d-stale',
          ),
          throwsRemote('practice_profile_required'),
        );

        // 8. end: 소유 상태 삭제, 원래 계정 선택 복원, 원래 계정 bytes 그대로, 같은 key 멱등.
        final endRequest = PracticeEndRequest(
          profileId: practice.profileId,
          expectedRevision: afterReset.revision,
          idempotencyKey: 'x4d-end',
          reason: PracticeEndReason.dismissed,
        );
        final ended = await service.endPractice(endRequest);
        expect(ended.deletedProfileId, practice.profileId);
        expect(ended.selectedProfileId, main.id);
        expect(ended.alreadyDeleted, isFalse);
        expect(
          (await service.endPractice(endRequest)).toWire(),
          ended.toWire(),
        );
        final again = await service.endPractice(
          PracticeEndRequest(
            profileId: practice.profileId,
            expectedRevision: afterReset.revision,
            idempotencyKey: 'x4d-end-2',
            reason: PracticeEndReason.completed,
          ),
        );
        expect(again.alreadyDeleted, isTrue);
        expect(again.selectedProfileId, main.id);
        final afterEnd = await service.currentPractice();
        expect(afterEnd.practice, isNull);
        expect(afterEnd.selectedProfileId, main.id);
        expect(backend.ownedCount(), 0);
        final relisted = await service.listProfiles();
        expect(relisted.map((item) => item.id), [main.id]);
        expect(relisted.single.selected, isTrue);
        expect(backend.realBytes(), realBefore);
        await expectLater(
          service.loadRepositoryState(practice.profileId),
          throwsRemote('practice_profile_required'),
        );
        // 가상 대상은 진짜 계정에서 보이지도 · 쓰이지도 않는다.
        expect(
          (await service.listScannerTargets()).map((item) => item.id),
          isNot(contains(practiceVirtualTargetId)),
        );
        await expectLater(
          service.startScannerSession(
            ScannerKind.student,
            practiceVirtualTargetId,
            profileId: main.id,
            studentScanMode: StudentScanMode.full,
          ),
          throwsRemote('practice_profile_required'),
        );
        expect(eventErrors, isEmpty);
        expect(service.state.value.connection, BackendConnection.connected);
      } finally {
        await subscription.cancel();
        await backend.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test(
    'real runtime: an orphan tutorial is removed at process restart',
    () async {
      final backend = await IsolatedBackend.start(
        'orphan_',
        entryScript: tutorialNoGameEntry,
      );
      final service = backend.service;
      try {
        await service.reconnect();
        final main = await service.createProfile('Main', 'x4d-orphan-main');
        final realBefore = backend.realBytes();
        final practice = (await service.createPractice(
          PracticeCreateRequest(
            originProfileId: main.id,
            expectedOriginRevision: main.revision,
            idempotencyKey: 'x4d-orphan-create',
          ),
        )).practice!;
        expect(backend.ownedCount(), 1);

        // 끝내지 않고 프로세스를 다시 띄운다 → 시작 복구가 노출 전에 지운다.
        await service.restartBackend();
        expect(service.state.value.connection, BackendConnection.connected);
        final current = await service.currentPractice();
        expect(current.practice, isNull);
        expect(current.selectedProfileId, main.id);
        expect(backend.ownedCount(), 0);
        final listed = await service.listProfiles();
        expect(listed.map((item) => item.id), [main.id]);
        expect(listed.single.selected, isTrue);
        expect(backend.realBytes(), realBefore);
        await expectLater(
          service.loadRepositoryState(practice.profileId),
          throwsRemote('practice_profile_required'),
        );
        // 명시 recover는 멱등 재시도 경계(지울 것 없음).
        final recovered = await service.recoverPractice(
          PracticeRecoverRequest(idempotencyKey: 'x4d-recover'),
        );
        expect(recovered.removedProfileIds, isEmpty);
        expect(recovered.selectedProfileId, main.id);
      } finally {
        await backend.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
