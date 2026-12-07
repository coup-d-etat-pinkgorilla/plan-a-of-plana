// X4D: XB X4 runtime 짝 라운드의 Dart strict 해독(contracts/startup-practice-v1 · tutorial-practice-v1).
// - 전역 `practice_cleanup_failed`: method별 허용 목록보다 먼저(SU1 `user_data_migration_failed`와 같은 자리), error는 정확히
//   code · message · retryable:true(details 없음). 다른 키 · 값이면 프로토콜 오류(연결 끊김). 상관 id · method 보존.
// - 허용 목록: repository · scanner에 `practice_profile_required` · `practice_session_active`, practice 메서드는 계약 9개
//   (+ 옛 백엔드의 unknown_method = 미지원).
// - 화면 안내 문구([practiceErrorNotice]).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'planning_protocol_client_test.dart' show FakeBackendProcess;

const _message = '임시 계정 정리를 완료하지 못했습니다. 원래 계정은 보존되었습니다. 문제를 해결한 뒤 다시 시작해 주세요.';

Map<String, dynamic> _cleanup({
  Map<String, Object?> extra = const {},
  Set<String> drop = const {},
  Object? message = _message,
  Object? retryable = true,
}) => <String, dynamic>{
  'code': practiceCleanupFailedCode,
  'message': message,
  'retryable': retryable,
  ...extra,
}..removeWhere((key, _) => drop.contains(key));

Map<String, dynamic> _decode(String line) =>
    Map<String, dynamic>.from(jsonDecode(line) as Map);

/// 대표 method(백엔드는 모든 신뢰된 요청에 같은 오류로 답한다).
const _globalMethods = [
  'repository.profile.list',
  'repository.practice.current',
  'repository.practice.end',
  'scanner.target.list',
  'scanner.session.start',
  'planning.student.get',
  'assets.prepare.status',
  'tactical.state.get',
];

Future<(PlanningProtocolClient, FakeBackendProcess)> _client() async {
  final process = FakeBackendProcess();
  final client = PlanningProtocolClient(() async => process);
  addTearDown(client.dispose);
  await client.start();
  return (client, process);
}

/// [method]에 [error]로 답했을 때의 결과(원격 오류면 그 예외, 프로토콜 오류면 BackendProtocolException).
Future<Object> _answer(String method, Map<String, dynamic> error) async {
  final (client, process) = await _client();
  final result = client.send(method, const {});
  process.respond(_decode(process.writes.single), {'error': error});
  try {
    await result;
  } on Object catch (caught) {
    return caught;
  }
  fail('$method: an error response completed successfully');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('global practice_cleanup_failed', () {
    test('schema mirror: exact code · message · retryable:true', () {
      final schema =
          jsonDecode(
                File(
                  '../contracts/startup-practice-v1.schema.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final payload = (schema['properties'] as Map)['payload'] as Map;
      final error = (payload['properties'] as Map)['error'] as Map;
      expect(payload['required'], ['error']);
      expect(payload['additionalProperties'], isFalse);
      expect(error['required'], ['code', 'message', 'retryable']);
      expect(error['additionalProperties'], isFalse);
      final properties = error['properties'] as Map;
      expect(properties.keys.toSet(), {'code', 'message', 'retryable'});
      expect((properties['code'] as Map)['const'], practiceCleanupFailedCode);
      expect((properties['retryable'] as Map)['const'], isTrue);
      expect((properties['message'] as Map)['minLength'], 1);
      expect(isPracticeCleanupFailedError(_cleanup()), isTrue);
    });

    for (final method in _globalMethods) {
      test('$method: a request-scoped remote error, connection kept', () async {
        final (client, process) = await _client();
        final result = client.send(method, const {});
        process.respond(_decode(process.writes.single), {'error': _cleanup()});
        await expectLater(
          result,
          throwsA(
            isA<BackendRemoteException>()
                .having(
                  (error) => error.code,
                  'code',
                  practiceCleanupFailedCode,
                )
                .having((error) => error.message, 'message', _message)
                .having((error) => error.retryable, 'retryable', isTrue)
                .having((error) => error.details, 'details', isNull),
          ),
        );
        expect(client.connection.value, BackendConnection.connected);
        expect(process.terminated, isFalse);
        // SU1 시작 차단과 섞지 않는다.
        expect(client.startupFailure.value, isNull);
      });
    }

    test('correlation: each id gets its own answer (out of order)', () async {
      final (client, process) = await _client();
      final first = client.send('repository.practice.create', const {});
      final second = client.send('scanner.target.list', const {});
      final requests = process.writes.map(_decode).toList();
      expect(requests.map((item) => item['method']), [
        'repository.practice.create',
        'scanner.target.list',
      ]);
      process.respond(requests[1], {'error': _cleanup(message: '두 번째')});
      process.respond(requests[0], {'error': _cleanup(message: '첫 번째')});
      await expectLater(
        second,
        throwsA(
          isA<BackendRemoteException>().having(
            (error) => error.message,
            'message',
            '두 번째',
          ),
        ),
      );
      await expectLater(
        first,
        throwsA(
          isA<BackendRemoteException>().having(
            (error) => error.message,
            'message',
            '첫 번째',
          ),
        ),
      );
      expect(client.connection.value, BackendConnection.connected);
    });

    test('a different method echo is a fatal protocol error', () async {
      final (client, process) = await _client();
      final result = client.send('repository.practice.end', const {});
      process.respond(_decode(process.writes.single), {
        'error': _cleanup(),
      }, method: 'repository.practice.current');
      await expectLater(result, throwsA(isA<BackendProtocolException>()));
      expect(client.connection.value, BackendConnection.disconnected);
    });

    final rejected = <String, Map<String, dynamic>>{
      'retryable false': _cleanup(retryable: false),
      'retryable missing': _cleanup(drop: {'retryable'}),
      'retryable as string': _cleanup(retryable: 'true'),
      'retryable as 1': _cleanup(retryable: 1),
      'details present (empty)': _cleanup(extra: {'details': {}}),
      'details present': _cleanup(
        extra: {
          'details': {'reason': 'x'},
        },
      ),
      'extra key': _cleanup(extra: {'path': 'C:/x'}),
      'message missing': _cleanup(drop: {'message'}),
      'empty message': _cleanup(message: ''),
      'message not a string': _cleanup(message: 3),
    };
    for (final entry in rejected.entries) {
      test('rejects ${entry.key} (fatal protocol error)', () async {
        expect(isPracticeCleanupFailedError(entry.value), isFalse);
        for (final method in const [
          'repository.practice.end',
          'scanner.target.list',
        ]) {
          final (client, process) = await _client();
          final result = client.send(method, const {});
          process.respond(_decode(process.writes.single), {
            'error': entry.value,
          });
          await expectLater(result, throwsA(isA<BackendProtocolException>()));
          expect(client.connection.value, BackendConnection.disconnected);
          expect(process.terminated, isTrue);
        }
      });
    }

    test('an extra payload key next to the error is rejected', () async {
      final (client, process) = await _client();
      final result = client.send('repository.profile.list', const {});
      process.respond(_decode(process.writes.single), {
        'error': _cleanup(),
        'profiles': <Object?>[],
      });
      await expectLater(result, throwsA(isA<BackendProtocolException>()));
      expect(client.connection.value, BackendConnection.disconnected);
    });

    test('notice text only for the global cleanup error', () {
      expect(
        practiceErrorNotice(
          BackendRemoteException(
            code: practiceCleanupFailedCode,
            message: _message,
            retryable: true,
          ),
        ),
        practiceCleanupFailedNotice,
      );
      expect(practiceCleanupFailedNotice, '임시 계정 정리에 실패했습니다 — 다시 시도해 주세요');
      expect(
        practiceErrorNotice(
          BackendRemoteException(code: 'practice_session_active', message: 'x'),
        ),
        isNull,
      );
      expect(
        practiceErrorNotice(StateError(practiceCleanupFailedCode)),
        isNull,
      );
    });
  });

  group('allowlists', () {
    final accepted = <(String, String)>[
      ('repository.history.summary', 'practice_profile_required'),
      ('repository.profile.delete', 'practice_profile_required'),
      ('repository.state.get', 'practice_session_active'),
      ('scanner.session.start', 'practice_profile_required'),
      ('scanner.candidate.commit', 'practice_profile_required'),
      ('scanner.session.start', 'practice_session_active'),
      for (final code in practiceErrorWireCodes)
        if (code != practiceCleanupFailedCode)
          ('repository.practice.create', code),
      ('repository.practice.end', 'storage_error'),
      ('repository.practice.current', 'unknown_method'),
    ];
    for (final (method, code) in accepted) {
      test('$method accepts $code', () async {
        final error = await _answer(method, {
          'code': code,
          'message': 'x',
          // scanner 오류는 retryable이 없다(ScannerProtocolV1 모양).
          if (!method.startsWith('scanner.')) 'retryable': false,
        });
        expect(
          error,
          isA<BackendRemoteException>().having((e) => e.code, 'code', code),
        );
      });
    }

    final refused = <(String, String)>[
      // practice 메서드는 계약 9개뿐(일반 repository 코드는 안 됨).
      ('repository.practice.create', 'profile_name_conflict'),
      ('repository.practice.end', 'repository_busy'),
      // storage_error는 practice 메서드 전용.
      ('repository.profile.list', 'storage_error'),
      ('scanner.session.start', 'storage_error'),
      // 계획 계산 method에는 practice 코드가 없다.
      ('planning.student.get', 'practice_profile_required'),
    ];
    // R-99(CM 12-04 00:50): 목록에는 없지만 끊지 않는다 — 요청 오류로 받는다(전에는 프로토콜 오류).
    for (final (method, code) in refused) {
      test('$method does not list $code', () async {
        expect(
          PlanningProtocolClient.knownErrorCodes(method),
          isNot(contains(code)),
        );
        final error = await _answer(method, {
          'code': code,
          'message': 'x',
          'retryable': false,
        });
        expect(
          error,
          isA<BackendRemoteException>().having((e) => e.code, 'code', code),
        );
      });
    }

    test(
      'schema mirror: repository enum carries practice_profile_required',
      () {
        expect(
          isValidRepositoryProtocolMessage({
            'protocol': 1,
            'id': 'e',
            'type': 'response',
            'method': 'repository.history.summary',
            'payload': {
              'error': {
                'code': 'practice_profile_required',
                'message': 'x',
                'retryable': false,
              },
            },
          }),
          isTrue,
        );
      },
    );
  });

  group('ProcessAppService', () {
    test(
      'cleanup failure from a practice method: supported, remote error, connected',
      () async {
        final process = FakeBackendProcess();
        final service = ProcessAppService(
          PlanningProtocolClient(() async => process),
        );
        addTearDown(service.dispose);
        await service.reconnect();
        // 연결 직후 스캐너 준비 확인(recognition.status · target.list)에는 답하지 않아도 된다.
        final created = service.createPractice(
          PracticeCreateRequest(
            originProfileId: '000000000000000000000001',
            expectedOriginRevision: 0,
            idempotencyKey: 'x4d-create',
          ),
        );
        final request = process.writes
            .map(_decode)
            .singleWhere(
              (item) => item['method'] == 'repository.practice.create',
            );
        process.respond(request, {'error': _cleanup()});
        Object? caught;
        try {
          await created;
        } on Object catch (error) {
          caught = error;
        }
        expect(
          caught,
          isA<BackendRemoteException>().having(
            (error) => error.code,
            'code',
            practiceCleanupFailedCode,
          ),
        );
        expect(practiceErrorNotice(caught!), practiceCleanupFailedNotice);
        expect(service.practiceSupport, TutorialPracticeSupport.supported);
        expect(service.state.value.connection, BackendConnection.connected);
      },
    );
  });
}
