// RV1: 학생 검토 보드 고치기의 정수 필드 입력(알파-1.3 R3 — 인식되지 않은 전용무기의 `weapon_star`에 넣은 "4"가 글자로
// 가서 백엔드가 `confirmed_student.values.weapon_star must be an integer or null`로 거절).
// 판정(`scanStudentFieldNeedsInteger`)은 백엔드 필드 종류(`backend/core/repository_dto.py`)를 따른다: 글자 · 사전 필드가
// 아닌 확인 필드는 원래 값과 상관없이 정수다. 보드 바깥 일은 가짜 actions(`fixtures/scan_review_board_fixture.dart`) 또는
// 컨트롤러 + Mock 서비스가 받는다. 가짜 시간만 쓴다.
import 'dart:async';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/review/scan_student_review_board.dart';
import 'package:ba_planner_v7/ui/scan/scan_review_board_adapter.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_student_review_logic.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_review_board_fixture.dart';

/// 판정을 고치기 전에 원래 값이 null이면 글자로 들어가던 정수 필드(백엔드는 정수 또는 null만 받는다).
const _integerFields = [
  'student_star',
  'weapon_star',
  'ex_skill',
  'skill1',
  'skill2',
  'skill3',
  'combat_hp',
  'combat_atk',
  'combat_def',
  'combat_heal',
];

/// 백엔드 `_STRING_FIELDS`에서 고르는 글자 필드.
const _stringFields = {'weapon_state': 'weapon_equipped', 'equip1': 'T9'};

const _candidateId = 'c-rv1';

Finder _key(String value) => find.byKey(ValueKey(value));

String _status(WidgetTester tester) =>
    tester.widget<Text>(_key('scan-review-status')).data ?? '';

/// 새 학생 후보 하나([values])를 보드에 띄우고 고치기를 연다.
Future<FakeScanReviewActions> _openFix(
  WidgetTester tester,
  Map<String, dynamic> values,
) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final actions = FakeScanReviewActions();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: ScanReviewBoardHarness(
          actions: actions,
          candidates: [
            scanReviewCandidate(_candidateId, 'shun_swimsuit', values),
          ],
          currentStudents: const {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(_key('scan-review-row-$_candidateId'));
  await tester.pumpAndSettle();
  await tester.tap(_key('scan-review-fix-$_candidateId'));
  await tester.pumpAndSettle();
  return actions;
}

Future<void> _type(WidgetTester tester, String field, String text) async {
  await tester.enterText(_key('scan-review-field-$field'), text);
  await tester.pumpAndSettle();
}

Future<void> _revalidate(WidgetTester tester) async {
  await tester.tap(_key('scan-review-revalidate'));
  await tester.pumpAndSettle();
}

Object? _sent(FakeScanReviewActions actions, String field) =>
    (actions.lastRevalidatePayload!['values'] as Map)[field];

/// 세션 시작만 받고 후보 · 끝 이벤트는 시험이 낸다. review는 Mock 그대로 하되 받은 값 · 확인 필드를 적는다.
class _RecordingScanService extends MockAppService {
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  final List<({Map<String, dynamic> values, Set<String>? confirmed})> reviews =
      [];
  ScannerSession? session;
  var _sequence = 0;

  @override
  Stream<ScannerEvent> get scannerEvents => events.stream;

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async => session = ScannerSession(
    id: 'rv1-session',
    generation: 1,
    kind: kind,
    studentScanMode: studentScanMode,
  );

  void emit(ScannerEventKind kind, Map<String, dynamic> payload) {
    final session = this.session!;
    _sequence += 1;
    events.add(
      ScannerEvent(
        sessionId: session.id,
        generation: session.generation,
        sequence: _sequence,
        kind: session.kind,
        eventKind: kind,
        payload: payload,
      ),
    );
  }

  /// 학생 후보 하나를 낸다.
  ScannerCandidate emitCandidate(
    String studentId,
    Map<String, dynamic> values,
    List<ScannerFieldEvidence> evidence, {
    required bool reviewRequired,
  }) {
    final session = this.session!;
    final candidate = ScannerCandidate(
      id: 'candidate-$studentId',
      sessionId: session.id,
      generation: session.generation,
      revision: 1,
      kind: ScannerKind.student,
      payload: {'version': 1, 'student_id': studentId, 'values': values},
      evidence: evidence,
      reviewRequired: reviewRequired,
      approved: false,
    );
    emit(ScannerEventKind.candidate, {
      'candidate': {
        'candidate_id': candidate.id,
        'session_id': candidate.sessionId,
        'generation': candidate.generation,
        'revision': candidate.revision,
        'scan_kind': 'student',
        'payload': candidate.payload,
        'evidence': [
          for (final item in evidence)
            {
              'field': item.field,
              'status': item.status,
              'source': item.source,
              'confidence': item.confidence,
              'note': item.note,
              'details': ?item.details,
            },
        ],
        'review_required': reviewRequired,
        'approved': false,
        'audit': const <dynamic>[],
      },
    });
    return candidate;
  }

  @override
  Future<ScannerCandidate> reviewScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate,
    Map<String, dynamic> payload, {
    required bool approve,
    required String reason,
    Map<int, int>? relationshipRanks,
    Set<String>? confirmedFields,
  }) {
    reviews.add((
      values: Map<String, dynamic>.from(payload['values'] as Map),
      confirmed: confirmedFields,
    ));
    return super.reviewScannerCandidate(
      session,
      candidate,
      payload,
      approve: approve,
      reason: reason,
      relationshipRanks: relationshipRanks,
      confirmedFields: confirmedFields,
    );
  }

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

/// 아리스 자리(카탈로그는 fixture의 노아): 전용무기가 인식되지 않아 `weapon_*`가 값에 없는 후보.
Map<String, dynamic> _unrecognizedWeaponValues() =>
    Map<String, dynamic>.from(scanReviewFixtureBase())
      ..remove('weapon_state')
      ..remove('weapon_star')
      ..remove('weapon_level');

List<ScannerFieldEvidence> _unrecognizedWeaponEvidence() => const [
  ScannerFieldEvidence(
    field: 'weapon_state',
    status: 'uncertain',
    source: 'basic_weapon_state_template',
    confidence: 0.4,
  ),
  ScannerFieldEvidence(
    field: 'student_stat_validation',
    status: 'dependency_missing',
    source: 'student_stats_v1',
    confidence: 0,
    details: {
      'dependencies': [
        {'kind': 'candidate_field', 'key': 'weapon_state'},
      ],
      'suggestion': {'action': 'provide_weapon_values'},
    },
  ),
];

/// 컨트롤러(준비 · 계정 · 창 · 학생 전체 시작) + 후보 하나 + 끝 → 보드를 컨트롤러 actions로 띄우고 고치기를 연다.
Future<(_RecordingScanService, ScanSessionController, ScannerCandidate)>
_openControllerBoard(
  WidgetTester tester, {
  required Map<String, ConfirmedStudentState> current,
}) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final service = _RecordingScanService();
  addTearDown(service.dispose);
  final controller = ScanSessionController(service: service);
  addTearDown(controller.dispose);
  controller.ensureStarted();
  await tester.pump();
  final profiles = await service.listProfiles();
  await controller.selectProfile(
    profiles.firstWhere(
      (profile) => profile.selected,
      orElse: () => profiles.first,
    ),
  );
  await tester.pump();
  controller
    ..chooseTarget('mock-window')
    ..selectKind(ScannerKind.student, studentScanMode: StudentScanMode.full);
  unawaited(controller.start());
  await tester.pump();
  await tester.pump();
  final candidate = service.emitCandidate(
    'noa',
    _unrecognizedWeaponValues(),
    _unrecognizedWeaponEvidence(),
    reviewRequired: true,
  );
  service.emit(ScannerEventKind.terminal, {'outcome': 'completed'});
  await tester.pump();
  final actions = ScanReviewBoardControllerActions(controller);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BAPlannerTheme.dark(),
      home: Scaffold(
        body: Column(
          children: [
            const SizedBox(height: 184),
            Expanded(
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) => ScanStudentReviewBoard(
                  candidates: [
                    for (final item in controller.candidates.values)
                      if (item.kind == ScannerKind.student) item,
                  ],
                  currentStudents: current,
                  catalog: scanReviewFixtureCatalog(),
                  repositoryRevision: scanReviewFixtureRevision,
                  actions: actions,
                  busyCandidateIds: controller.busyCandidateIds,
                  candidateErrors: controller.candidateErrors,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(_key('scan-review-row-${candidate.id}'));
  await tester.pumpAndSettle();
  await tester.tap(_key('scan-review-fix-${candidate.id}'));
  await tester.pumpAndSettle();
  return (service, controller, candidate);
}

/// 아리스 자리의 확정값(전용무기 장착 · ★3 · Lv.40).
Map<String, ConfirmedStudentState> _currentWithWeapon() => {
  'noa': ConfirmedStudentState.fromValues('noa', {
    ...scanReviewFixtureBase(),
    'weapon_state': 'weapon_equipped',
    'weapon_star': 3,
    'weapon_level': 40,
  }),
};

void main() {
  group('재현(알파-1.3 R3)', () {
    testWidgets('원래 값이 null인 weapon_star에 "4"를 넣으면 초안 값은 int 4다', (
      tester,
    ) async {
      final actions = await _openFix(tester, {'weapon_star': null});
      await _type(tester, 'weapon_star', '4');
      await _revalidate(tester);
      expect(actions.calls, ['revalidate:$_candidateId:1']);
      expect(_sent(actions, 'weapon_star'), isA<int>());
      expect(_sent(actions, 'weapon_star'), 4);
      expect(actions.lastConfirmedFields, {'weapon_star'});
      expect(tester.takeException(), isNull);
    });
  });

  group('판정(순수, 백엔드 필드 종류와 대조)', () {
    test('글자 · 사전 필드가 아닌 확인 필드는 원래 값과 상관없이 정수다', () {
      for (final field in scanStudentConfirmedValueFields) {
        final integer =
            !scanStudentStringFields.contains(field) &&
            !scanStudentDictFields.contains(field);
        expect(
          scanStudentFieldNeedsInteger(field, null),
          integer,
          reason: field,
        );
        expect(
          scanStudentIntegerFields.contains(field),
          integer,
          reason: field,
        );
      }
      for (final field in _integerFields) {
        expect(
          scanStudentFieldNeedsInteger(field, null),
          isTrue,
          reason: field,
        );
        expect(scanStudentFieldNeedsInteger(field, 3), isTrue, reason: field);
      }
      expect(scanStudentConfirmedValueFields, hasLength(25));
      expect(scanStudentStringFields, {
        'weapon_state',
        'equip1',
        'equip2',
        'equip3',
        'equip4',
      });
      expect(scanStudentDictFields, {'form_combat_stats'});
    });

    test('기존 공개 이름 · 기존 판정을 지킨다', () {
      expect(scanStudentIntegerFields, containsAll(scanStudentPotentialFields));
      expect(
        scanStudentIntegerFields,
        containsAll(const {
          'level',
          'bond_rank',
          'weapon_level',
          'equip1_level',
          'equip2_level',
          'equip3_level',
        }),
      );
      // 확인 필드가 아닌 필드는 지금처럼 원래 값이 정수일 때만 정수다.
      expect(scanStudentFieldNeedsInteger('memo', 3), isTrue);
      expect(scanStudentFieldNeedsInteger('memo', null), isFalse);
      // 글자 필드는 글자다.
      expect(scanStudentFieldNeedsInteger('equip4', 'T1'), isFalse);
      expect(scanStudentFieldNeedsInteger('weapon_state', null), isFalse);
    });
  });

  group('보드 고치기: 정수 필드', () {
    for (final field in _integerFields) {
      for (final original in const <int?>[null, 3]) {
        testWidgets('$field(원래 값 $original) "4" → int 4', (tester) async {
          final actions = await _openFix(tester, {field: original});
          await _type(tester, field, '4');
          expect(_status(tester), isEmpty);
          await _revalidate(tester);
          expect(actions.calls, ['revalidate:$_candidateId:1']);
          expect(_sent(actions, field), isA<int>());
          expect(_sent(actions, field), 4);
          expect(tester.takeException(), isNull);
        });

        testWidgets('$field(원래 값 $original) "a" · "4.5" → 지역 오류 · 보내지 않음', (
          tester,
        ) async {
          final actions = await _openFix(tester, {field: original});
          final error = '${scanReviewFieldLabel(field)} 값은 정수여야 합니다.';
          for (final text in const ['a', '4.5']) {
            await _type(tester, field, text);
            expect(_status(tester), error, reason: text);
            await _revalidate(tester);
            expect(actions.calls, isEmpty, reason: text);
          }
          // 정수로 고치면 오류가 풀리고 그 정수만 간다(글자는 초안에 들어가지 않았다).
          await _type(tester, field, '5');
          expect(_status(tester), isEmpty);
          await _revalidate(tester);
          expect(actions.calls, ['revalidate:$_candidateId:1']);
          expect(_sent(actions, field), 5);
          expect(tester.takeException(), isNull);
        });

        // R-SCAN-EMPTY-NULL(사용자 결정 2026-11-24 22:16): 비운 정수 칸은 오류가 아니라 null(모름)로 보낸다.
        testWidgets('$field(원래 값 $original) 빈 칸 → null(모름)로 보냄', (
          tester,
        ) async {
          final actions = await _openFix(tester, {field: original});
          await _type(tester, field, '7');
          await _type(tester, field, '');
          expect(_status(tester), isEmpty);
          await _revalidate(tester);
          expect(actions.calls, ['revalidate:$_candidateId:1']);
          final values = actions.lastRevalidatePayload!['values'] as Map;
          expect(values.containsKey(field), isTrue);
          expect(values[field], isNull);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('보드 고치기: 글자 필드', () {
    for (final MapEntry(key: field, value: sample) in _stringFields.entries) {
      for (final text in [sample, '4']) {
        testWidgets('$field(원래 값 null) "$text"는 글자 그대로', (tester) async {
          final actions = await _openFix(tester, {field: null});
          await _type(tester, field, text);
          expect(_status(tester), isEmpty);
          await _revalidate(tester);
          expect(actions.calls, ['revalidate:$_candidateId:1']);
          expect(_sent(actions, field), isA<String>());
          expect(_sent(actions, field), text);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('재검증 요청(컨트롤러 + Mock 서비스)', () {
    testWidgets('인식 안 된 전용무기에 넣은 weapon_star는 Mock이 int로 받는다', (tester) async {
      final (service, controller, candidate) = await _openControllerBoard(
        tester,
        current: _currentWithWeapon(),
      );
      await _type(tester, 'weapon_star', '4');
      await _revalidate(tester);
      expect(service.reviews, hasLength(1));
      final sent = service.reviews.single;
      expect(sent.values['weapon_star'], isA<int>());
      expect(sent.values['weapon_star'], 4);
      expect(sent.confirmed, {'weapon_star'});
      // 다른 정수 값도 int 그대로 간다(읽은 값 복사).
      for (final field in const ['level', 'ex_skill', 'combat_hp']) {
        expect(sent.values[field], isA<int>(), reason: field);
      }
      expect(
        controller.candidates[candidate.id]?.revision,
        candidate.revision + 1,
      );
      expect(tester.takeException(), isNull);
    });
  });

  // 범위 4 조사(고치지 않음 — 지금 동작을 적는다. 다음 slice가 바꾸면 이 시험도 바꾼다).
  group('범위 4 조사: 전용무기가 인식되지 않은 후보', () {
    testWidgets(
      '확정값이 있으면 weapon_state · weapon_star · weapon_level 줄이 빈 칸으로 보이고, '
      'weapon_star만 넣으면 Mock 재검증 뒤에도 확인 필요다',
      (tester) async {
        final (service, controller, candidate) = await _openControllerBoard(
          tester,
          current: _currentWithWeapon(),
        );
        for (final field in const [
          'weapon_state',
          'weapon_star',
          'weapon_level',
        ]) {
          expect(
            _key('scan-review-field-$field'),
            findsOneWidget,
            reason: field,
          );
          expect(
            find.descendant(
              of: _key('scan-review-field-$field'),
              matching: find.byType(EditableText),
            ),
            findsOneWidget,
          );
          expect(
            tester
                .widget<EditableText>(
                  find.descendant(
                    of: _key('scan-review-field-$field'),
                    matching: find.byType(EditableText),
                  ),
                )
                .controller
                .text,
            isEmpty,
            reason: field,
          );
        }
        await _type(tester, 'weapon_star', '4');
        await _revalidate(tester);
        final revised = controller.candidates[candidate.id]!;
        expect(revised.revision, candidate.revision + 1);
        // Mock: 확인 필드가 아닌 weapon_state 근거(uncertain)가 남아 검토 요구가 풀리지 않는다.
        expect(revised.reviewRequired, isTrue);
        expect(
          revised.evidence
              .firstWhere((item) => item.field == 'weapon_state')
              .status,
          'uncertain',
        );
        expect(
          service.reviews.single.values.containsKey('weapon_state'),
          isFalse,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'weapon_state를 글자 코드로 넣고 weapon_star · weapon_level을 넣으면 Mock 재검증을 통과한다',
      (tester) async {
        final (service, controller, candidate) = await _openControllerBoard(
          tester,
          current: _currentWithWeapon(),
        );
        await _type(tester, 'weapon_state', 'weapon_equipped');
        await _type(tester, 'weapon_star', '4');
        await _type(tester, 'weapon_level', '50');
        await _revalidate(tester);
        final sent = service.reviews.single;
        expect(sent.values['weapon_state'], 'weapon_equipped');
        expect(sent.values['weapon_star'], 4);
        expect(sent.values['weapon_level'], 50);
        expect(sent.confirmed, {'weapon_state', 'weapon_star', 'weapon_level'});
        final revised = controller.candidates[candidate.id]!;
        expect(revised.reviewRequired, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    // MFE1: 확정값이 없어도 백엔드가 누락으로 알린 weapon_state는 빈 칸으로 보인다. 알리지 않은 weapon_star ·
    // weapon_level은 지금처럼 없다(`mfe1_missing_field_edit_test.dart`).
    testWidgets('확정값이 없는 새 학생이면 백엔드가 알린 weapon_state 줄만 빈 칸으로 보인다', (
      tester,
    ) async {
      await _openControllerBoard(tester, current: const {});
      expect(_key('scan-review-field-weapon_state'), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: _key('scan-review-field-weapon_state'),
                matching: find.byType(EditableText),
              ),
            )
            .controller
            .text,
        isEmpty,
      );
      for (final field in const ['weapon_star', 'weapon_level']) {
        expect(_key('scan-review-field-$field'), findsNothing, reason: field);
      }
      expect(_key('scan-review-field-level'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
