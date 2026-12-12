import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('inventory scan profiles match the shared scanner schema enum', () {
    final schema =
        jsonDecode(
              File(
                '../contracts/scanner-protocol-v1.schema.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final requests =
        ((schema[r'$defs']['request']['allOf'] as List)[1]['oneOf'] as List)
            .cast<Map<String, dynamic>>();
    final start = requests.firstWhere(
      (item) =>
          item['properties']['method']['const'] == 'scanner.session.start',
    );
    final wire =
        (start['properties']['payload']['properties']['inventory_scan_profile']['enum']
                as List)
            .cast<String>();
    expect(
      InventoryScanProfile.values.map((item) => item.wireName).toSet(),
      wire.toSet(),
    );
  });

  test(
    'typed scanner snapshot parses envelope history and reconciles cursor',
    () {
      final snapshot = ScannerSessionSnapshot.fromWire({
        'session_id': 's1',
        'generation': 1,
        'scan_kind': 'student',
        'last_sequence': 2,
        'terminal': 'completed',
        'control_state': 'terminal',
        'reason': null,
        'events': [
          {
            'protocol': 1,
            'type': 'event',
            'method': 'scanner.session.event',
            'payload': {
              'session_id': 's1',
              'generation': 1,
              'sequence': 1,
              'scan_kind': 'student',
              'event_kind': 'phase',
              'phase': 'capturing',
            },
          },
          {
            'protocol': 1,
            'type': 'event',
            'method': 'scanner.session.event',
            'payload': {
              'session_id': 's1',
              'generation': 1,
              'sequence': 2,
              'scan_kind': 'student',
              'event_kind': 'terminal',
              'outcome': 'completed',
            },
          },
        ],
        'candidates': <dynamic>[],
      });
      expect(snapshot.events.map((event) => event.sequence), [1, 2]);
      final cursor = ScannerEventCursor('s1', 1)
        ..reconcile(sequence: snapshot.lastSequence, isTerminal: true);
      expect(
        cursor.consume(
          ScannerEvent(
            sessionId: 's1',
            generation: 1,
            sequence: 3,
            kind: ScannerKind.student,
            eventKind: ScannerEventKind.progress,
            payload: const {},
          ),
        ),
        ScannerEventDecision.afterTerminal,
      );
    },
  );

  test(
    'typed scanner client buffers start race and filters duplicate stale gap',
    () async {
      final process = _ScannerFakeProcess();
      final transport = PlanningProtocolClient(() async => process);
      final scanner = ScannerProtocolClient(transport);
      final accepted = <ScannerEvent>[];
      final errors = <Object>[];
      final subscription = scanner.scannerEvents.listen(
        accepted.add,
        onError: errors.add,
      );
      await transport.start();

      final started = scanner.startScannerSession(ScannerKind.student, 'w1');
      final request = jsonDecode(process.writes.single) as Map<String, dynamic>;
      process.event({
        'session_id': 's1',
        'generation': 1,
        'sequence': 1,
        'scan_kind': 'student',
        'event_kind': 'phase',
        'phase': 'capturing',
      });
      process.respond(request, {
        'session_id': 's1',
        'generation': 1,
        'scan_kind': 'student',
        // CP1b: 학생 시작은 입력 정책을 협상한다(echo가 없으면 클라이언트가 취소).
        'input_policy': scannerCooperativeInputPolicy,
        // SF1R: 재개 결과 버전도 같이 협상한다.
        'resume_effect_version': 1,
      });
      final session = await started;
      await Future<void>.delayed(Duration.zero);
      expect(session.id, 's1');
      expect(accepted.map((item) => item.sequence), [1]);

      process.event({
        'session_id': 's1',
        'generation': 1,
        'sequence': 1,
        'scan_kind': 'student',
        'event_kind': 'phase',
        'phase': 'duplicate',
      });
      process.event({
        'session_id': 'old',
        'generation': 1,
        'sequence': 1,
        'scan_kind': 'student',
        'event_kind': 'phase',
        'phase': 'stale',
      });
      process.event({
        'session_id': 's1',
        'generation': 1,
        'sequence': 3,
        'scan_kind': 'student',
        'event_kind': 'progress',
        'current': 1,
        'total': 2,
        'message_key': 'gap',
      });
      await Future<void>.delayed(Duration.zero);
      expect(accepted.map((item) => item.sequence), [1]);
      expect(errors.single, isA<StateError>());
      await subscription.cancel();
      await scanner.dispose();
      await transport.dispose();
    },
  );

  test(
    'N1 named read sends a single student and retains input-policy negotiation',
    () async {
      final process = _ScannerFakeProcess();
      final transport = PlanningProtocolClient(() async => process);
      final scanner = ScannerProtocolClient(
        transport,
        proposeSessionInput: true,
      );
      await transport.start();
      final future = scanner.startNamedStudentScan(
        'window',
        'aru',
        profileId: 'profile',
      );
      final request = jsonDecode(process.writes.single) as Map<String, dynamic>;
      expect(request['method'], 'scanner.session.start');
      expect(request['payload'], {
        'scan_kind': 'student',
        'target_id': 'window',
        'profile_id': 'profile',
        'student_scan_mode': 'single',
        'student_identity_override': {'student_id': 'aru'},
        'include_diagnostics': true,
        'input_policy': scannerSessionInputPolicy,
        'resume_effect_version': 1,
      });
      process.respond(request, {
        'session_id': 'named',
        'generation': 2,
        'scan_kind': 'student',
        'input_policy': scannerSessionInputPolicy,
        'resume_effect_version': 1,
      });
      expect((await future).sessionInput, isTrue);
      await scanner.dispose();
      await transport.dispose();
    },
  );

  // ㉘ (MMC 12-11 19:11): N1의 미식별 진행 두 열쇠는 받고, 그 밖의 꼴은 여전히 거절한다.
  test('student full progress accepts the unidentified keys only', () async {
    final process = _ScannerFakeProcess();
    final transport = PlanningProtocolClient(() async => process);
    final scanner = ScannerProtocolClient(transport);
    final accepted = <ScannerEvent>[];
    final errors = <Object>[];
    final subscription = scanner.scannerEvents.listen(
      accepted.add,
      onError: errors.add,
    );
    await transport.start();
    final started = scanner.startScannerSession(ScannerKind.student, 'w1');
    final request = jsonDecode(process.writes.single) as Map<String, dynamic>;
    process.respond(request, {
      'session_id': 's1',
      'generation': 1,
      'scan_kind': 'student',
      'input_policy': scannerCooperativeInputPolicy,
      'resume_effect_version': 1,
    });
    await started;
    Map<String, Object?> progress(int sequence, Map<String, Object?> extra) => {
      'session_id': 's1',
      'generation': 1,
      'sequence': sequence,
      'scan_kind': 'student',
      'event_kind': 'progress',
      'current': sequence,
      'total': null,
      'message_key': 'scanner.student.full.collected',
      ...extra,
    };
    process.event(progress(1, {}));
    process.event(progress(2, {'student_id': null, 'outcome': 'unidentified'}));
    await Future<void>.delayed(Duration.zero);
    expect(accepted.map((item) => item.sequence), [1, 2]);
    expect(errors, isEmpty);
    process.event(progress(3, {'student_id': 'aru', 'outcome': 'unidentified'}));
    await Future<void>.delayed(Duration.zero);
    expect(accepted.map((item) => item.sequence), [1, 2]);
    await subscription.cancel();
    await scanner.dispose();
    await transport.dispose();
  });

  test(
    'target readiness review and commit APIs use strict scanner methods',
    () async {
      final process = _ScannerFakeProcess();
      final transport = PlanningProtocolClient(() async => process);
      final scanner = ScannerProtocolClient(transport);
      await transport.start();
      final targetsFuture = scanner.listScannerTargets();
      var request = jsonDecode(process.writes.last) as Map<String, dynamic>;
      process.respond(request, {
        'targets': [
          {
            'target_id': 'w1',
            'title': 'BA',
            'status': 'ready',
            'foreground': true,
          },
        ],
      });
      final targets = await targetsFuture;
      expect(targets.single.status, ScannerTargetStatus.ready);
      expect(targets.single.foreground, isTrue);
      await scanner.dispose();
      await transport.dispose();
    },
  );

  test(
    'inventory scan profile is explicit and separate from account profile',
    () async {
      final process = _ScannerFakeProcess();
      final transport = PlanningProtocolClient(() async => process);
      final scanner = ScannerProtocolClient(transport);
      await transport.start();

      final started = scanner.startScannerSession(
        ScannerKind.inventory,
        'w1',
        profileId: 'account-profile',
        inventoryScanProfile: InventoryScanProfile.techNotes,
      );
      final request = jsonDecode(process.writes.last) as Map<String, dynamic>;
      expect(request['payload'], {
        'scan_kind': 'inventory',
        'target_id': 'w1',
        'profile_id': 'account-profile',
        'inventory_scan_profile': 'tech_notes',
      });
      process.respond(request, {
        'session_id': 'inventory-session',
        'generation': 1,
        'scan_kind': 'inventory',
      });
      expect((await started).kind, ScannerKind.inventory);
      await scanner.dispose();
      await transport.dispose();
    },
  );

  test(
    'unresolved identity APIs decode crops and carry stale-revision guard',
    () async {
      final process = _ScannerFakeProcess();
      final transport = PlanningProtocolClient(() async => process);
      final scanner = ScannerProtocolClient(transport);
      await transport.start();
      const session = ScannerSession(
        id: 's1',
        generation: 1,
        kind: ScannerKind.inventory,
      );
      final candidate = ScannerCandidate(
        id: 'c1',
        sessionId: 's1',
        generation: 1,
        revision: 1,
        kind: ScannerKind.inventory,
        payload: const {'version': 1, 'entries': <dynamic>[]},
        evidence: const [],
        reviewRequired: true,
        approved: false,
      );
      const png =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScL1WQAAAABJRU5ErkJggg==';

      final listedFuture = scanner.scannerUnresolvedSlots(session, candidate);
      var request = jsonDecode(process.writes.last) as Map<String, dynamic>;
      expect(request['method'], 'scanner.review.unresolved_slots');
      process.respond(request, {
        'candidate_id': 'c1',
        'candidate_revision': 1,
        'slots': [
          {
            'slot': 7,
            'profile': 'tech_notes',
            'resolution': {'width': 1280, 'height': 720},
            'crop_png_base64': png,
            'candidates': [
              {'identity': 'Item_Icon_SkillBook_Abydos_0', 'score': 0.81},
            ],
          },
        ],
      });
      final listed = await listedFuture;
      expect(listed.slots.single.cropPng, isNotEmpty);
      expect(listed.slots.single.profile, InventoryScanProfile.techNotes);

      final assignedFuture = scanner.assignScannerIdentity(
        session,
        candidate,
        slot: 7,
        identity: 'Item_Icon_SkillBook_Abydos_0',
        persist: false,
      );
      request = jsonDecode(process.writes.last) as Map<String, dynamic>;
      expect(request['method'], 'scanner.review.assign_identity');
      expect(request['payload']['expected_candidate_revision'], 1);
      expect(request['payload']['persist'], isFalse);
      process.respond(request, {
        'candidate': {
          'candidate_id': 'c1',
          'session_id': 's1',
          'generation': 1,
          'revision': 2,
          'scan_kind': 'inventory',
          'payload': {
            'version': 1,
            'entries': [
              {'key': 'Item_Icon_SkillBook_Abydos_0', 'quantity': null},
            ],
          },
          'evidence': <dynamic>[],
          'review_required': true,
          'approved': false,
          'audit': <dynamic>[],
        },
        'candidate_revision': 2,
        'slots': <dynamic>[],
      });
      final assigned = await assignedFuture;
      expect(assigned.candidate.revision, 2);
      expect(assigned.slots, isEmpty);
      await scanner.dispose();
      await transport.dispose();
    },
  );
}

class _ScannerFakeProcess implements BackendProcessHandle {
  final StreamController<String> stdout = StreamController();
  final StreamController<String> stderr = StreamController();
  final Completer<int> exited = Completer();
  final List<String> writes = [];
  @override
  Stream<String> get stdoutLines => stdout.stream;
  @override
  Stream<String> get stderrLines => stderr.stream;
  @override
  Future<int> get exitCode => exited.future;
  @override
  void writeLine(String line) => writes.add(line);
  @override
  Future<void> closeInput() async {
    if (!exited.isCompleted) exited.complete(0);
  }

  @override
  bool terminate([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (!exited.isCompleted) exited.complete(-1);
    return true;
  }

  void respond(Map<String, dynamic> request, Map<String, dynamic> payload) =>
      stdout.add(
        jsonEncode({
          'protocol': 1,
          'id': request['id'],
          'type': 'response',
          'method': request['method'],
          'payload': payload,
        }),
      );
  void event(Map<String, dynamic> payload) => stdout.add(
    jsonEncode({
      'protocol': 1,
      'type': 'event',
      'method': 'scanner.session.event',
      'payload': payload,
    }),
  );
}
