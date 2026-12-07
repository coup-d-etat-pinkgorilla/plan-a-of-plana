// X2S: 실제 Python 백엔드(PX2 격리 — 빈 새 사용자 폴더 · 게임 폴더 없음, [IsolatedBackend])로 학생 스캔 검토 대기
// (contracts/student-scan-review-v1)를 돈다: 실제 review_required 후보 → `scanner.candidate.defer` → `scanner.review.pending`이
// 같은 후보를 미승인으로 돌려줌 → 임시 계정 복원 세션의 검토는 거절(앱은 임시 계정에서 대기를 숨김) → 백엔드 재시작 뒤 pending.
// 범위(줄인 판 — status X2S 종료 기록): 게임 없이 실제 학생 후보를 만드는 길은 튜토리얼 가상 대상 재생뿐이고 그 세션은 임시
// 계정에만 묶인다(다른 계정 defer = profile_mismatch). 임시 계정은 백엔드 시작 때 지워지므로 "defer → 재시작 → 같은 후보"는
// 이 길로 확인할 수 없다 — 재시작 뒤에는 진짜 계정의 pending 왕복과 임시 계정 대기가 계정과 함께 사라졌음을 본다(재시작 보존은
// XB Python 시험 몫). 미식별 후보(student_id null)도 가상 자료에 없어 여기서 만들지 않는다.
// fe_gate는 이 파일을 process 시험으로 나눈다(실제 ProcessAppService, `--concurrency=1`, 한 파일씩).
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_x4d.dart';

Matcher _remote(String code) => throwsA(
  isA<BackendRemoteException>().having((error) => error.code, 'code', code),
);

/// 세션의 terminal 이벤트까지 기다린다.
Future<void> _untilTerminal(
  List<ScannerEvent> events,
  ScannerSession session,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 60));
  while (DateTime.now().isBefore(deadline)) {
    if (events.any(
      (event) =>
          event.sessionId == session.id &&
          event.eventKind == ScannerEventKind.terminal,
    )) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('no terminal event for ${session.id}');
}

void main() {
  // ProcessAppService가 앱 수명 주기 관찰자를 붙인다(tutorial_session_process_x4d와 같음).
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'real backend: defer a review row, restore it unapproved, practice restore is not reviewable, restart keeps the protocol',
    () async {
      final backend = await IsolatedBackend.start('x2s_');
      final service = backend.service;
      final events = <ScannerEvent>[];
      final subscription = service.scannerEvents.listen(events.add);
      try {
        expect(
          backend.env.environment['BA_PLANNER_DISABLE_GAME_DISCOVERY'],
          '1',
        );
        expect(backend.env.user.listSync(), isEmpty, reason: '빈 새 사용자 폴더');
        await service.reconnect();
        final main = await service.createProfile('Main', 'x2s-main');

        // 새 계정: 대기 0, 새 completed 학생 한 명 세션.
        final empty = await service.pendingScannerReview(main.id);
        expect(empty.profileId, main.id);
        expect(empty.revision, main.revision);
        expect(empty.candidates, isEmpty);
        expect(empty.session.studentScanMode, StudentScanMode.single);
        expect(empty.snapshot.terminal, 'completed');

        // 실제 후보: 튜토리얼 가상 대상 학생 전체 재생(임시 계정).
        final practice = (await service.createPractice(
          PracticeCreateRequest(
            originProfileId: main.id,
            expectedOriginRevision: main.revision,
            idempotencyKey: 'x2s-practice',
          ),
        )).practice!;
        final scan = await service.startScannerSession(
          ScannerKind.student,
          practiceVirtualTargetId,
          profileId: practice.profileId,
          studentScanMode: StudentScanMode.full,
        );
        await _untilTerminal(events, scan);
        final snapshot = await service.scannerSnapshot(scan);
        expect(snapshot.terminal, 'completed');
        final review = [
          for (final candidate in snapshot.candidates)
            if (candidate.reviewRequired && !candidate.approved) candidate,
        ];
        expect(review.length, greaterThanOrEqualTo(2));
        final first = review[0];
        final second = review[1];
        var revision = (await service.loadRepositoryState(
          practice.profileId,
        )).revision;

        // 다른 계정으로는 저장하지 않는다.
        await expectLater(
          service.deferScannerCandidate(
            scan,
            first,
            profileId: main.id,
            expectedRepositoryRevision: main.revision,
            idempotencyKey: 'x2s-cross',
          ),
          throwsA(isA<BackendRemoteException>()),
        );

        // defer: 승인 없이 저장, revision +1, 같은 요청 재전송은 같은 응답.
        final saved = await service.deferScannerCandidate(
          scan,
          first,
          profileId: practice.profileId,
          expectedRepositoryRevision: revision,
          idempotencyKey: 'x2s-defer-1',
        );
        expect(saved.candidateId, first.id);
        expect(saved.candidateRevision, first.revision);
        expect(saved.revision, revision + 1);
        final replay = await service.deferScannerCandidate(
          scan,
          first,
          profileId: practice.profileId,
          expectedRepositoryRevision: revision,
          idempotencyKey: 'x2s-defer-1',
        );
        expect(replay.revision, saved.revision);
        revision = saved.revision;
        await expectLater(
          service.deferScannerCandidate(
            scan,
            second,
            profileId: practice.profileId,
            expectedRepositoryRevision: revision - 1,
            idempotencyKey: 'x2s-defer-stale',
          ),
          _remote('revision_conflict'),
        );
        // 현재 학생은 그대로(검토 대기는 다섯 버킷 밖).
        final before = await service.loadRepositoryState(practice.profileId);
        expect(before.revision, revision);

        // pending: 같은 후보가 미승인 · 검토 필요로 새 세션에 돌아온다.
        final restored = await service.pendingScannerReview(practice.profileId);
        expect(restored.revision, revision);
        expect(restored.session.id, isNot(scan.id));
        final row = restored.candidates.single;
        expect((row.id, row.revision), (first.id, first.revision));
        expect((row.reviewRequired, row.approved), (true, false));
        expect(row.payload, first.payload);

        // 임시 계정의 복원 세션(`tutorial:` id)은 튜토리얼 실행기에 등록되지 않아 검토 · 적용이 거절된다 — 앱은 임시 계정에서
        // `검토 대기 N명`을 숨기므로(D2) 이 길을 쓰지 않는다. 승인 → commit이 대기 행을 지우는 것은 Mock 시험과 XB Python
        // 시험 몫(status X2S 종료 기록 — XB에 넘길 발견).
        await expectLater(
          service.reviewScannerCandidate(
            restored.session,
            row,
            row.payload,
            approve: true,
            reason: 'applied_in_scan_page',
          ),
          _remote('practice_profile_required'),
        );
        expect(
          (await service.pendingScannerReview(
            practice.profileId,
          )).candidates.map((item) => item.id),
          [first.id],
        );

        // 하나 더 저장한 뒤 재시작: 임시 계정은 시작 때 지워져 그 대기 행도 함께 사라지고, 진짜 계정 pending은 그대로 돈다.
        final kept = await service.deferScannerCandidate(
          scan,
          second,
          profileId: practice.profileId,
          expectedRepositoryRevision: revision,
          idempotencyKey: 'x2s-defer-2',
        );
        expect(kept.revision, revision + 1);
        await service.restartBackend();
        final afterRestart = await service.pendingScannerReview(main.id);
        expect(afterRestart.profileId, main.id);
        expect(afterRestart.candidates, isEmpty);
        await expectLater(
          service.pendingScannerReview(practice.profileId),
          throwsA(isA<BackendRemoteException>()),
        );
      } finally {
        await subscription.cancel();
        await backend.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
