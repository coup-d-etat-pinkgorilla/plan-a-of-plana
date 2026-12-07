// WPD1F: 무기 상세 진단 `recognition_observations.attempts[].weapon.panel_trace`(contracts/weapon-panel-diagnostics-wpd1-v1,
// fixture `scanner_weapon_panel_wpd1_v1.json` valid 7 · invalid 9). 엄격 decoder가 13키 그대로 또는 13키 + 선택 키
// `panel_trace`만 받고, panel_trace는 schema 그대로 검사한다(null · 모르는 키 · 범위 밖 · SF2 쌍 위반 거부, 점수는 -1..1
// 그대로). 받은 값은 얼린 wire 꼴로 보존된다. schema 대조는 [ScannerWeaponPanelTrace] 상수와 정확히 같은지 본다.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _fixturePath = '../contracts/fixtures/scanner_weapon_panel_wpd1_v1.json';
const _diagnosticsFixturePath =
    '../contracts/fixtures/scanner_recognition_diagnostics_v1.json';
const _schemaPath = '../contracts/scanner-protocol-v1.schema.json';

Map<String, dynamic> _fixture() =>
    jsonDecode(File(_fixturePath).readAsStringSync()) as Map<String, dynamic>;

List<Map<String, dynamic>> _group(String name) =>
    (_fixture()[name] as List).cast<Map<String, dynamic>>();

/// JSON 깊은 사본(변형 시험용).
Map<String, dynamic> _copy(Map<String, dynamic> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

/// fixture `weapon`을 DG1 main fixture 사례 0(관측 1회)의 첫 시도에 넣은 진단 wire. fixture는 `weapon` 객체만 담으므로
/// 바깥 꼴(진단 · 관측 · 시도)은 이미 받는 DG1 사례를 그대로 쓴다.
Map<String, dynamic> _diagnosticsWith(Object? weapon) {
  final cases =
      (jsonDecode(File(_diagnosticsFixturePath).readAsStringSync())
              as Map)['cases']
          as List;
  final diagnostics = _copy(cases[0] as Map<String, dynamic>);
  final attempts =
      (diagnostics['recognition_observations'] as Map)['attempts'] as List;
  (attempts.first as Map)['weapon'] = weapon;
  return diagnostics;
}

Map<String, Object?> _decodedWeapon(Object? weapon) =>
    ScannerDiagnostics.fromWire(
      _diagnosticsWith(weapon),
    ).recognitionObservations!.attempts.first.weapon!;

void _expectRejected(Object? weapon) => expect(
  () => ScannerDiagnostics.fromWire(_diagnosticsWith(weapon)),
  throwsFormatException,
);

/// panel_trace 검사(event의 SF2 원인 포함)에서 거부되는가 — 예전 13키 검사가 대신 거부한 것이 아님을 본다.
void _expectRejectedInTrace(Object? weapon) => expect(
  () => ScannerDiagnostics.fromWire(_diagnosticsWith(weapon)),
  throwsA(
    isFormatException.having(
      (error) => error.message,
      'message',
      anyOf(contains('panel_trace'), contains('recovery cause')),
    ),
  ),
);

/// valid `success` 사례의 weapon(panel_trace 4 event).
Map<String, dynamic> _successWeapon() => _copy(
  _group('valid').singleWhere((row) => row['name'] == 'success')['weapon']
      as Map<String, dynamic>,
);

Map<String, dynamic> _trace(Map<String, dynamic> weapon) =>
    weapon['panel_trace'] as Map<String, dynamic>;

/// success weapon의 panel_trace를 [change]로 바꾼 weapon.
Map<String, dynamic> _withTrace(void Function(Map<String, dynamic>) change) {
  final weapon = _successWeapon();
  change(_trace(weapon));
  return weapon;
}

/// success weapon의 첫 event를 [change]로 바꾼 weapon.
Map<String, dynamic> _withEvent(void Function(Map<String, dynamic>) change) {
  final weapon = _successWeapon();
  change((_trace(weapon)['events'] as List).first as Map<String, dynamic>);
  return weapon;
}

/// success weapon의 events를 첫 event [count]개로 바꾼 weapon.
Map<String, dynamic> _withEvents(int count) {
  final weapon = _successWeapon();
  final event = (_trace(weapon)['events'] as List).first as Map;
  _trace(weapon)['events'] = [
    for (var i = 0; i < count; i++) jsonDecode(jsonEncode(event)),
  ];
  return weapon;
}

const _scoreKeys = [
  'basic',
  'level',
  'star',
  'weapon',
  'equipment',
  'skill',
  'stat',
];

const _thresholdKeys = [
  'tab.correlation_floor',
  'title.score',
  'title.margin',
  'title.ambiguous',
  'tab.score',
];

Map<String, Object?> _scores(Object? value) => {
  for (final key in _scoreKeys) key: value,
};

Map<String, Object?> _thresholds(Object? value) => {
  for (final key in _thresholdKeys) key: value,
};

/// 옛 백엔드 · Mock의 summary 10키 + `diagnostics`(DG1 시험과 같은 꼴).
Map<String, dynamic> _summaryWire(Map<String, dynamic> diagnostics) => {
  'fallback_cells': 0,
  'unconfirmed_cells': 0,
  'failed_slots': 0,
  'candidate_count': 0,
  'review_required_count': 0,
  'evidence_status_counts': <String, int>{},
  'unlock_recaptures': 0,
  'limits': {
    'fallback_cells': null,
    'unconfirmed_cells': null,
    'failed_slots': null,
  },
  'limit_exceeded': null,
  'limit_calibration': 'pending',
  'diagnostics': diagnostics,
};

void main() {
  group('fixture cases', () {
    test('the fixture is synthetic with seven valid and nine invalid', () {
      final fixture = _fixture();
      expect(fixture['version'], 1);
      expect(fixture['synthetic'], isTrue);
      expect(_group('valid').map((row) => row['name']), [
        'legacy_absent',
        'success',
        'open_unconfirmed',
        'read_failure',
        'restore_failure',
        'interrupted',
        'signed_scores',
      ]);
      expect(_group('invalid').map((row) => row['name']), [
        'invalid_foreground_0',
        'invalid_elapsed_ms_1',
        'invalid_elapsed_ms_2',
        'invalid_stage_3',
        'invalid_error_4',
        'invalid_scores_5',
        'raw_message_forbidden',
        'over_bound',
        'duplicate_method',
      ]);
    });

    for (final row in _group('valid')) {
      test('valid ${row['name']} is accepted and kept as received', () {
        final weapon = _decodedWeapon(
          _copy(row['weapon'] as Map<String, dynamic>),
        );
        expect(weapon, row['weapon']);
        expect(
          weapon.containsKey('panel_trace'),
          (row['weapon'] as Map).containsKey('panel_trace'),
        );
        // 관측 기록은 바꿀 수 없는 사본이다(새 DTO 없음).
        expect(() => weapon['status'] = 'ok', throwsUnsupportedError);
        final trace = weapon['panel_trace'];
        if (trace is Map<String, Object?>) {
          expect(() => trace['truncated'] = true, throwsUnsupportedError);
          expect(
            () => (trace['events'] as List).add(null),
            throwsUnsupportedError,
          );
        }
      });
    }

    for (final row in _group('invalid')) {
      test('invalid ${row['name']} is refused', () {
        _expectRejectedInTrace(_copy(row['weapon'] as Map<String, dynamic>));
      });
    }

    test('the over_bound case carries more than 64 events', () {
      final row = _group(
        'invalid',
      ).singleWhere((row) => row['name'] == 'over_bound');
      expect(
        (((row['weapon'] as Map)['panel_trace'] as Map)['events'] as List)
            .length,
        greaterThan(ScannerWeaponPanelTrace.maxEvents),
      );
    });

    test('a summary with a panel trace keeps the trace', () {
      final weapon = _successWeapon();
      final summary = ScannerReportSummary.fromWire(
        _summaryWire(_diagnosticsWith(_copy(weapon))),
      );
      expect(
        summary.diagnostics!.recognitionObservations!.attempts.first.weapon,
        weapon,
      );
    });
  });

  group('boundaries', () {
    test('64 events are accepted and 65 are refused', () {
      expect(
        (_decodedWeapon(_withEvents(64))['panel_trace'] as Map)['events'],
        hasLength(64),
      );
      _expectRejected(_withEvents(65));
    });

    test('scores -1 and 1 are kept as they are and -1.0001 is refused', () {
      for (final value in [-1, 1, -1.0, 1.0, -0.5]) {
        final weapon = _decodedWeapon(
          _withEvent((event) => event['scores'] = _scores(value)),
        );
        final event =
            ((weapon['panel_trace'] as Map)['events'] as List).first as Map;
        expect(event['scores'], _scores(value));
      }
      for (final value in [-1.0001, 1.0001, double.nan, true, '0.5']) {
        _expectRejected(
          _withEvent((event) => event['scores'] = _scores(value)),
        );
      }
      // 한 칸만 범위 밖이어도 거부한다.
      _expectRejected(
        _withEvent(
          (event) => event['scores'] = {..._scores(null), 'stat': -1.0001},
        ),
      );
    });

    test('scores and thresholds are closed objects or null', () {
      _decodedWeapon(_withEvent((event) => event['scores'] = _scores(null)));
      _decodedWeapon(
        _withEvent((event) => event['thresholds'] = _thresholds(null)),
      );
      _expectRejected(
        _withEvent(
          (event) => event['scores'] = {..._scores(0.1), 'extra': 0.1},
        ),
      );
      _expectRejected(
        _withEvent(
          (event) =>
              event['thresholds'] = Map.of(_thresholds(0.1))
                ..remove('tab.score'),
        ),
      );
      _expectRejected(
        _withEvent(
          (event) => event['thresholds'] = {
            for (final key in _thresholdKeys) key.replaceAll('.', '_'): 0.1,
          },
        ),
      );
    });

    test('thresholds 0 and 1 are accepted and negative is refused', () {
      for (final value in [0, 1, 0.0, 1.0]) {
        _decodedWeapon(
          _withEvent((event) => event['thresholds'] = _thresholds(value)),
        );
      }
      for (final value in [-0.0001, -1, 1.0001, double.infinity, false]) {
        _expectRejected(
          _withEvent((event) => event['thresholds'] = _thresholds(value)),
        );
      }
    });

    test(
      'elapsed_ms 600000 is accepted and 600001, -1 and 1.0 are refused',
      () {
        for (final value in [0, 600000]) {
          _decodedWeapon(_withEvent((event) => event['elapsed_ms'] = value));
        }
        for (final value in [600001, -1, 1.0, 12.5, true, null, '12']) {
          _expectRejected(_withEvent((event) => event['elapsed_ms'] = value));
        }
      },
    );

    test('panel_trace null is refused', () {
      _expectRejected(_successWeapon()..['panel_trace'] = null);
    });

    test('13 keys plus an unknown key and a missing key are refused', () {
      _expectRejected(_successWeapon()..['panel_trace_v2'] = null);
      final legacy = _copy(
        _group(
              'valid',
            ).singleWhere((row) => row['name'] == 'legacy_absent')['weapon']
            as Map<String, dynamic>,
      );
      _expectRejected(_copy(legacy)..['extra'] = 1);
      _expectRejected(_successWeapon()..remove('restore'));
    });

    test('methods: up to two known values without repeats', () {
      for (final methods in [
        <String>[],
        ['post_message'],
        ['send_input', 'post_message'],
        ['post_message', 'send_input'],
      ]) {
        _decodedWeapon(_withEvent((event) => event['methods'] = methods));
      }
      for (final methods in [
        ['send_input', 'post_message', 'send_input'],
        ['post_message', 'post_message'],
        ['click'],
        [null],
        null,
        'send_input',
      ]) {
        _expectRejected(_withEvent((event) => event['methods'] = methods));
      }
    });

    test('error follows the SF2 kind and code pairs', () {
      for (final error in [
        {'kind': 'scanner', 'code': 'panel_open_failed'},
        {'kind': 'control', 'code': 'section_stopped'},
        {'kind': 'io', 'code': 'unknown'},
      ]) {
        _decodedWeapon(_withEvent((event) => event['error'] = error));
      }
      for (final error in [
        {'kind': 'scanner', 'code': 'section_stopped'},
        {'kind': 'control', 'code': 'panel_open_failed'},
        {'kind': 'key', 'code': 'panel_timeout'},
        {'kind': 'scanner', 'code': 'not_a_code'},
        {'kind': 'scanner', 'code': 'unknown', 'message': 'x'},
        'panel_open_failed',
      ]) {
        _expectRejected(_withEvent((event) => event['error'] = error));
      }
    });

    test(
      'version 2, a non-bool truncated and missing event keys are refused',
      () {
        _expectRejected(_withTrace((trace) => trace['version'] = 2));
        _expectRejected(_withTrace((trace) => trace['version'] = 1.0));
        _expectRejected(_withTrace((trace) => trace['truncated'] = 0));
        _expectRejected(_withTrace((trace) => trace['events'] = null));
        _expectRejected(_withTrace((trace) => trace['extra'] = 1));
        for (final key in ['version', 'events', 'truncated']) {
          _expectRejected(
            _withTrace((trace) {
              trace.remove(key);
            }),
          );
        }
        for (final key in ScannerWeaponPanelTrace.eventKeys) {
          _expectRejected(
            _withEvent((event) {
              event.remove(key);
            }),
          );
        }
      },
    );

    test('nullable event fields accept null and refuse unknown words', () {
      _decodedWeapon(
        _withEvent(
          (event) => event
            ..['state'] = null
            ..['foreground'] = null
            ..['error'] = null,
        ),
      );
      for (final (key, word) in [
        ('phase', 'close'),
        ('phase', null),
        ('stage', 'unknown'),
        ('outcome', 'failed'),
        ('state', 'menu'),
        ('foreground', 'PRIVATE_TITLE'),
      ]) {
        _expectRejected(_withEvent((event) => event[key] = word));
      }
    });
  });

  group('schema', () {
    test('the decoder lists match the schema panel_trace definition', () {
      final defs =
          (jsonDecode(File(_schemaPath).readAsStringSync()) as Map)[r'$defs']
              as Map;
      final attempt =
          (((defs['recognitionObservations'] as Map)['properties']
                      as Map)['attempts']
                  as Map)['items']
              as Map;
      final weapon =
          (((attempt['properties'] as Map)['weapon'] as Map)['anyOf'] as List)
              .whereType<Map>()
              .singleWhere((branch) => branch['type'] == 'object');
      final weaponKeys = (weapon['properties'] as Map).keys.toSet();
      // `weapon`의 선택 키 = schema 비필수 키.
      expect(
        weaponKeys.difference((weapon['required'] as List).toSet()),
        ScannerWeaponPanelTrace.weaponOptionalKeys,
      );
      expect(weapon['additionalProperties'], isFalse);

      final trace = (weapon['properties'] as Map)['panel_trace'] as Map;
      expect(trace['type'], 'object');
      expect(trace['additionalProperties'], isFalse);
      // 순서까지 같은지 본다(Set끼리 비교하면 중복 · 순서가 숨는다).
      expect(
        (trace['properties'] as Map).keys.toList(),
        ScannerWeaponPanelTrace.wireKeys.toList(),
      );
      expect(trace['required'], ScannerWeaponPanelTrace.wireKeys.toList());
      final traceProperties = trace['properties'] as Map;
      expect((traceProperties['version'] as Map)['const'], 1);
      expect((traceProperties['truncated'] as Map)['type'], 'boolean');
      final events = traceProperties['events'] as Map;
      expect(events['maxItems'], ScannerWeaponPanelTrace.maxEvents);

      final event = events['items'] as Map;
      expect(event['additionalProperties'], isFalse);
      final properties = event['properties'] as Map;
      expect(
        properties.keys.toList(),
        ScannerWeaponPanelTrace.eventKeys.toList(),
      );
      expect(event['required'], ScannerWeaponPanelTrace.eventKeys.toList());

      List<Object?> enumOf(Object? schema) => (schema as Map)['enum'] as List;
      Map nonNull(Object? schema) => ((schema as Map)['anyOf'] as List)
          .whereType<Map>()
          .singleWhere((branch) => branch['type'] != 'null');

      expect(
        enumOf(properties['phase']),
        ScannerWeaponPanelTrace.phases.toList(),
      );
      expect(
        enumOf(properties['stage']),
        ScannerWeaponPanelTrace.stages.toList(),
      );
      expect(
        enumOf(properties['outcome']),
        ScannerWeaponPanelTrace.outcomes.toList(),
      );
      final methods = properties['methods'] as Map;
      expect(
        enumOf(methods['items']),
        ScannerWeaponPanelTrace.methods.toList(),
      );
      expect(methods['maxItems'], ScannerWeaponPanelTrace.maxMethods);
      expect(methods['uniqueItems'], isTrue);
      expect(
        enumOf(nonNull(properties['state'])),
        ScannerWeaponPanelTrace.states.toList(),
      );
      expect(enumOf(properties['foreground']), [
        null,
        ...ScannerWeaponPanelTrace.foregrounds,
      ]);
      final elapsed = properties['elapsed_ms'] as Map;
      expect(elapsed['type'], 'integer');
      expect(elapsed['minimum'], 0);
      expect(elapsed['maximum'], ScannerWeaponPanelTrace.maxElapsedMs);

      for (final (key, keys, low) in [
        (
          'scores',
          ScannerWeaponPanelTrace.scoreKeys,
          ScannerWeaponPanelTrace.scoreLow,
        ),
        (
          'thresholds',
          ScannerWeaponPanelTrace.thresholdKeys,
          ScannerWeaponPanelTrace.thresholdLow,
        ),
      ]) {
        final object = nonNull(properties[key]);
        expect(object['additionalProperties'], isFalse, reason: key);
        expect(
          (object['properties'] as Map).keys.toList(),
          keys.toList(),
          reason: key,
        );
        expect(object['required'], keys.toList(), reason: key);
        for (final value in (object['properties'] as Map).values) {
          final number = nonNull(value);
          expect(number['type'], 'number', reason: key);
          expect(number['minimum'], low, reason: key);
          expect(number['maximum'], 1, reason: key);
        }
      }

      // error: SF2 원인 목록을 그대로 쓴다(새 목록 없음).
      final error = nonNull(properties['error']);
      expect(error['additionalProperties'], isFalse);
      expect(
        error['required'],
        ScannerRecognitionRecoveryCause.wireKeys.toList(),
      );
      final errorProperties = error['properties'] as Map;
      expect(
        enumOf(errorProperties['kind']),
        ScannerRecognitionRecoveryKind.values.map((item) => item.wireName),
      );
      expect(
        enumOf(errorProperties['code']),
        ScannerRecognitionRecoveryCode.values.map((item) => item.wireName),
      );
    });
  });
}
