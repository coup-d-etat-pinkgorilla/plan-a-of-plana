// S6F: 실제 Python 백엔드(PX2 격리 — 빈 새 사용자 폴더 · 합성 LOCALAPPDATA · 게임 폴더 탐색 꺼짐, [IsolatedBackend])에
// `reconciliation`이 든 candidate_payload로 review(approve:false)를 보내도 거부되지 않고 서버가 버리는지 본다(CF 대조
// 2026-11-04 09:40 조건 1 — 프론트는 보내지 않지만 소유 밖 workspace는 아직 payload를 통째로 보낸다).
// 범위(줄인 판): 게임 없이 실제 학생 후보를 만드는 길은 튜토리얼 가상 대상 재생뿐이고, XB S6-F는 카탈로그 없는 고정 합성
// 튜토리얼 검증기를 S6 emit에서 뺐다(backend 로그 20:05). 그래서 서버가 만든 제안을 적용하는 왕복은 여기서 만들 수 없다 —
// 계약 fixture reconciliation을 위조해 넣은 요청이 그대로 처리되고 응답 payload에 그 키가 없음을 본다(제안 적용 왕복은
// Mock · 위젯 시험과 XB Python 시험 몫, 실제 전체 스캔은 XB 실기).
// fe_gate는 이 파일을 process 시험으로 나눈다(실제 ProcessAppService, `--concurrency=1`, 한 파일씩).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/student_reconciliation_wire.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/isolated_backend_x4d.dart';

const _fixturePath = '../contracts/fixtures/student-reconciliation-v1.json';

/// 세션의 terminal 이벤트까지 기다린다(실제 백엔드 — x2s process 시험과 같은 방식).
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
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'real backend: a review whose candidate_payload carries reconciliation is accepted and the key is discarded',
    () async {
      final backend = await IsolatedBackend.start('s6f_');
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
        final main = await service.createProfile('Main', 's6f-main');
        final practice = (await service.createPractice(
          PracticeCreateRequest(
            originProfileId: main.id,
            expectedOriginRevision: main.revision,
            idempotencyKey: 's6f-practice',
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
        final candidate = snapshot.candidates.firstWhere(
          (item) =>
              item.kind == ScannerKind.student &&
              !item.approved &&
              item.payload['student_id'] is String,
        );
        // 튜토리얼 합성 검증기는 S6 emit 밖이다(XB 20:05) — 서버가 만든 reconciliation은 없다.
        expect(candidate.payload.containsKey('reconciliation'), isFalse);

        final forged =
            (jsonDecode(File(_fixturePath).readAsStringSync()) as List)
                    .cast<Map<String, dynamic>>()
                    .firstWhere(
                      (item) => item['case'] == 'unique-missing-sibling-rank17',
                    )['reconciliation']
                as Map<String, dynamic>;
        final payload = Map<String, dynamic>.from(candidate.payload)
          ..[studentReconciliationPayloadKey] = forged;
        final revised = await service.reviewScannerCandidate(
          scan,
          candidate,
          payload,
          approve: false,
          reason: 'edited_and_revalidated_in_scan_page',
          confirmedFields: const <String>{},
        );
        expect(revised.id, candidate.id);
        expect(revised.revision, candidate.revision + 1);
        expect(revised.approved, isFalse);
        expect(revised.payload.containsKey('reconciliation'), isFalse);
        expect(revised.payload['values'], candidate.payload['values']);
        // 위조한 제안은 적용 evidence가 되지 않는다(표지도 없다).
        expect(studentReconciliationAppliedOf(revised), isEmpty);

        // 프론트 요청 helper로 뺀 payload도 같은 결과(다음 revision).
        final next = await service.reviewScannerCandidate(
          scan,
          revised,
          studentReviewRequestPayload(revised.payload),
          approve: false,
          reason: 'edited_and_revalidated_in_scan_page',
          confirmedFields: const <String>{},
        );
        expect(next.revision, revised.revision + 1);
        expect(next.payload.containsKey('reconciliation'), isFalse);
      } finally {
        await subscription.cancel();
        await backend.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
