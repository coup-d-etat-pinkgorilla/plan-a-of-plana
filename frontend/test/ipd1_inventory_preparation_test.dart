// IPD1: 아이템 · 장비 스캔 첫 메뉴 열기 진단 `inventory_preparation`(contracts/scanner-inventory-preparation-v1)의 strict
// 선택 decoder. 공유 fixture를 복사 없이 직접 읽어 positive 11 수용 + 값 대조, negative 40 거부, backend_only 2 수용,
// report_context 4 판정을 본다. 그 밖에 비유한 값 · 숫자 경계 · 원시 식별자 key · 요약과 export 응답 층 · 세션 대조
// (`scannerReportSummary` · `checkRequest`) · 요청 바이트 불변. 백엔드는 아직 이 값을 내지 않는다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ba_planner_v7/services/app_service.dart' show BackendConnection;
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/mock_scan_report.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/sha256.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_modal.dart';
import 'package:flutter_test/flutter_test.dart';

const _fixturePath =
    '../contracts/fixtures/scanner_inventory_preparation_ipd1.json';
const _schemaPath = '../contracts/scanner-inventory-preparation-v1.schema.json';
const _recognitionFixturePath =
    '../contracts/fixtures/scanner_recognition_diagnostics_v1.json';

Map<String, dynamic> _readJson(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

List<Map<String, dynamic>> _fixtureGroup(String name) =>
    (_readJson(_fixturePath)[name] as List).cast<Map<String, dynamic>>();

/// JSON 깊은 사본(변형 시험용).
Map<String, dynamic> _copy(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

/// positive 사례 값의 깊은 사본.
Map<String, dynamic> _positive(String id) => _copy(
  _fixtureGroup('positive').singleWhere((item) => item['id'] == id)['value'],
);

Map<String, dynamic> _attempt(Map<String, dynamic> wire, [int index = 0]) =>
    (wire['attempts'] as List)[index] as Map<String, dynamic>;

Map<String, dynamic> _observation(
  Map<String, dynamic> wire, [
  int attempt = 0,
  int index = 0,
]) =>
    (_attempt(wire, attempt)['observations'] as List)[index]
        as Map<String, dynamic>;

Map<String, dynamic> _scores(Map<String, dynamic> wire) =>
    _observation(wire)['scores'] as Map<String, dynamic>;

Map<String, dynamic> _thresholds(Map<String, dynamic> wire) =>
    _observation(wire)['thresholds'] as Map<String, dynamic>;

void _expectRejected(Object? wire, {String? reason}) => expect(
  () => ScannerInventoryPreparation.fromWire(wire),
  throwsFormatException,
  reason: reason,
);

/// 디코딩 결과가 wire 값과 칸마다 같은가.
void _expectMatchesWire(
  ScannerInventoryPreparation decoded,
  Map<String, dynamic> wire,
) {
  double? number(Object? value) => (value as num?)?.toDouble();
  expect(decoded.generation, wire['generation']);
  expect(decoded.source.wireName, wire['source']);
  expect(decoded.profile.wireName, wire['profile']);
  expect(decoded.status.wireName, wire['status']);
  expect(decoded.errorCode?.wireName, wire['error_code']);
  final attempts = wire['attempts'] as List;
  expect(decoded.attempts, hasLength(attempts.length));
  for (var i = 0; i < attempts.length; i++) {
    final attemptWire = attempts[i] as Map<String, dynamic>;
    final attempt = decoded.attempts[i];
    expect(attempt.attempt, attemptWire['attempt']);
    expect(attempt.button.wireName, attemptWire['button']);
    expect(
      attempt.methodsAttempted.map((item) => item.wireName).toList(),
      attemptWire['methods_attempted'],
    );
    expect(attempt.foregroundAcquired, attemptWire['foreground_acquired']);
    final foregroundWire = attemptWire['foreground'] as Map<String, dynamic>?;
    expect(attempt.foreground?.sameProcess, foregroundWire?['same_process']);
    expect(attempt.foreground?.sameRoot, foregroundWire?['same_root']);
    expect(
      attempt.foreground?.windowClass.wireName,
      foregroundWire?['window_class'],
    );
    expect(attempt.inputCompleted, attemptWire['input_completed']);
    expect(attempt.inputErrorCode?.wireName, attemptWire['input_error_code']);
    final observations = attemptWire['observations'] as List;
    expect(attempt.observations, hasLength(observations.length));
    for (var j = 0; j < observations.length; j++) {
      final observationWire = observations[j] as Map<String, dynamic>;
      final observation = attempt.observations[j];
      final scoresWire = observationWire['scores'] as Map<String, dynamic>;
      final thresholdsWire =
          observationWire['thresholds'] as Map<String, dynamic>;
      expect(observation.observation, observationWire['observation']);
      expect(observation.menuReady, observationWire['menu_ready']);
      expect(
        observation.scores.filterTitle,
        number(scoresWire['filter_title']),
      );
      expect(
        observation.scores.sortRuleCheck,
        number(scoresWire['sort_rule_check']),
      );
      expect(
        observation.scores.sortNameRuleCheck,
        number(scoresWire['sort_name_rule_check']),
      );
      expect(
        observation.scores.eqSortRuleCheck,
        number(scoresWire['eq_sort_rule_check']),
      );
      expect(
        observation.thresholds.filterTitle,
        number(thresholdsWire['filter_title']),
      );
      expect(
        observation.thresholds.sortCheckVisible,
        number(thresholdsWire['sort_check_visible']),
      );
    }
  }
}

/// 필수 4키만 있는 진단(옛 응답).
Map<String, dynamic> _bareDiagnostics() => {
  'version': 1,
  'readiness': null,
  'termination': null,
  'dpi': null,
};

Map<String, dynamic> _diagnostics(Object? preparation) => {
  ..._bareDiagnostics(),
  'inventory_preparation': preparation,
};

/// 인식 fixture 사례 5(generation 2, 실패 + 관측, 그림 0)에 [preparation]을 더한 진단.
Map<String, dynamic> _recognitionDiagnostics([Object? preparation]) => {
  ..._copy((_readJson(_recognitionFixturePath)['cases'] as List)[4]),
  'inventory_preparation': ?preparation,
};

Map<String, dynamic> _summaryWire({Map<String, dynamic>? diagnostics}) => {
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
  'diagnostics': ?diagnostics,
};

final _zip = mockStoredZip({'diagnostic.json': utf8.encode('{"ipd1":true}')});

Map<String, dynamic> _exportWire(Uint8List zip, {Object? summary}) => {
  'filename': scannerReportFilename,
  'zip_base64': base64.encode(zip),
  'bytes': zip.length,
  'sha256': sha256Hex(zip),
  'summary': summary ?? _summaryWire(),
  'recognition_replay': false,
  'images_included': 0,
};

const _inventory7 = ScannerSession(
  id: 's1',
  generation: 7,
  kind: ScannerKind.inventory,
);
const _inventory8 = ScannerSession(
  id: 's1',
  generation: 8,
  kind: ScannerKind.inventory,
);
const _student7 = ScannerSession(
  id: 's1',
  generation: 7,
  kind: ScannerKind.student,
);
const _lobby7 = ScannerSession(
  id: 's1',
  generation: 7,
  kind: ScannerKind.tacticalLobby,
);

ScannerReportRequest _request(ScannerSession session) => ScannerReportRequest(
  session: session,
  candidateIds: const [],
  includeImages: false,
  note: '',
  context: scanReportContextFor(),
);

/// report_context 사례 판정. [ScannerSession.generation]은 int라 bool을 담을 수 없으므로, int 아닌 generation은 세션을
/// 만들기 전에 이 도우미에서 거부로 처리한다.
bool _reportContextAccepted(
  Map<String, dynamic> value,
  Map<String, dynamic> context,
) {
  final generation = context['generation'];
  if (generation is! int) return false;
  final session = ScannerSession(
    id: 's1',
    generation: generation,
    kind: ScannerKindWire.fromWire(context['scan_kind'] as String),
  );
  return ScannerDiagnostics.fromWire(
    _diagnostics(value),
  ).inventoryPreparationMatches(session);
}

void main() {
  group('shared fixture', () {
    test('keeps the contract case counts', () {
      expect(_fixtureGroup('positive'), hasLength(11));
      expect(_fixtureGroup('negative'), hasLength(40));
      expect(_fixtureGroup('backend_only'), hasLength(2));
      expect(_fixtureGroup('report_context'), hasLength(4));
      expect(_readJson(_fixturePath)['synthetic_only'], isTrue);
      for (final name in const [
        'positive',
        'negative',
        'backend_only',
        'report_context',
      ]) {
        final ids = _fixtureGroup(name).map((item) => item['id']).toSet();
        expect(ids, hasLength(_fixtureGroup(name).length), reason: name);
      }
    });

    test('decoder enums are the same as the standalone schema', () {
      final root = _readJson(_schemaPath)['properties'] as Map<String, dynamic>;
      final attempt =
          (root['attempts'] as Map<String, dynamic>)['items']
              as Map<String, dynamic>;
      final attemptKeys = attempt['properties'] as Map<String, dynamic>;
      final observation =
          (attemptKeys['observations'] as Map<String, dynamic>)['items']
              as Map<String, dynamic>;
      final observationKeys = observation['properties'] as Map<String, dynamic>;
      final foreground =
          ((attemptKeys['foreground'] as Map<String, dynamic>)['anyOf']
                  as List)[0]
              as Map<String, dynamic>;
      List<Object?> enumOf(Object? schema) =>
          (schema as Map<String, dynamic>)['enum'] as List<Object?>;
      Set<String> keysOf(Object? schema) =>
          ((schema as Map<String, dynamic>)['properties'] as Map).keys
              .cast<String>()
              .toSet();

      expect(
        enumOf(root['source']),
        ScannerInventoryPreparationSource.values.map((e) => e.wireName),
      );
      expect(
        enumOf(root['profile']),
        InventoryScanProfile.values.map((e) => e.wireName),
      );
      expect(
        enumOf(root['status']),
        ScannerInventoryPreparationStatus.values.map((e) => e.wireName),
      );
      expect(enumOf(root['error_code']), [
        null,
        ...ScannerInventoryPreparationError.values.map((e) => e.wireName),
      ]);
      expect(
        enumOf(attemptKeys['button']),
        ScannerInventoryPreparationButton.values.map((e) => e.wireName),
      );
      expect(
        enumOf(
          (foreground['properties'] as Map<String, dynamic>)['window_class'],
        ),
        ScannerWindowClass.values.map((e) => e.wireName),
      );
      expect(
        keysOf(_readJson(_schemaPath)),
        ScannerInventoryPreparation.wireKeys,
      );
      expect(keysOf(attempt), ScannerInventoryPreparationAttempt.wireKeys);
      expect(
        keysOf(observation),
        ScannerInventoryPreparationObservation.wireKeys,
      );
      expect(
        keysOf(observationKeys['scores']),
        ScannerInventoryPreparationScores.wireKeys,
      );
      expect(
        keysOf(observationKeys['thresholds']),
        ScannerInventoryPreparationThresholds.wireKeys,
      );
    });

    for (final item in _fixtureGroup('positive')) {
      test('positive ${item['id']} decodes with the fixture values', () {
        final wire = item['value'] as Map<String, dynamic>;
        _expectMatchesWire(ScannerInventoryPreparation.fromWire(wire), wire);
      });
    }

    for (final item in _fixtureGroup('negative')) {
      test('negative ${item['id']} is refused', () {
        _expectRejected(item['value']);
        expect(
          () => ScannerDiagnostics.fromWire(_diagnostics(item['value'])),
          throwsFormatException,
        );
      });
    }

    for (final item in _fixtureGroup('backend_only')) {
      test('backend_only ${item['id']} is accepted by the consumer', () {
        expect(item['consumer_accepts'], isTrue);
        expect(item['producer_accepts'], isFalse);
        final wire = item['value'] as Map<String, dynamic>;
        _expectMatchesWire(ScannerInventoryPreparation.fromWire(wire), wire);
      });
    }

    for (final item in _fixtureGroup('report_context')) {
      test('report_context ${item['id']} follows the fixture verdict', () {
        // 값 자체는 모두 유효하다 — 거부는 소유 세션 대조에서만 나온다.
        final wire = item['value'] as Map<String, dynamic>;
        expect(ScannerInventoryPreparation.fromWire(wire), isNotNull);
        expect(
          _reportContextAccepted(wire, item['context'] as Map<String, dynamic>),
          item['accepted'],
        );
      });
    }

    test('a bool generation cannot become a scanner session', () {
      expect(
        () => ScannerSession.fromWire(const {
          'session_id': 's1',
          'generation': true,
          'scan_kind': 'inventory',
        }),
        throwsA(anything),
      );
    });
  });

  group('decoded values', () {
    test('equipment fallback keeps both methods in order', () {
      final decoded = ScannerInventoryPreparation.fromWire(
        _positive('ready-equipment-fallback'),
      );
      expect(decoded.source, ScannerInventoryPreparationSource.equipment);
      expect(decoded.profile, InventoryScanProfile.equipment);
      expect(decoded.status, ScannerInventoryPreparationStatus.ready);
      final attempt = decoded.attempts.single;
      expect(attempt.button, ScannerInventoryPreparationButton.eqFilterMenu);
      expect(attempt.methodsAttempted, [
        ScannerInventoryPreparationMethod.sendInput,
        ScannerInventoryPreparationMethod.postMessage,
      ]);
      expect(attempt.observations.single.scores.eqSortRuleCheck, 0.73);
      expect(attempt.observations.single.thresholds.sortCheckVisible, 0.68);
    });

    test('planner is a known foreground class here', () {
      final decoded = ScannerInventoryPreparation.fromWire(
        _positive('unconfirmed-planner-foreground'),
      );
      expect(
        decoded.errorCode,
        ScannerInventoryPreparationError.inventoryFilterUnconfirmed,
      );
      expect(
        decoded.attempts.map((item) => item.foreground!.windowClass),
        everyElement(ScannerWindowClass.planner),
      );
    });

    test('unknown relationship flags stay null, not false', () {
      final wire = _positive('ready-title');
      _attempt(wire)['foreground'] = {
        'same_process': null,
        'same_root': null,
        'window_class': 'unknown',
      };
      final foreground = ScannerInventoryPreparation.fromWire(
        wire,
      ).attempts.single.foreground!;
      expect(foreground.sameProcess, isNull);
      expect(foreground.sameRoot, isNull);
      expect(foreground.windowClass, ScannerWindowClass.unknown);
    });

    test('a null acquired flag and the not-reached attempt decode', () {
      final attempt = ScannerInventoryPreparation.fromWire(
        _positive('in-progress-click'),
      ).attempts.single;
      expect(attempt.foregroundAcquired, isNull);
      expect(attempt.foreground, isNull);
      expect(attempt.methodsAttempted, isEmpty);
      expect(attempt.inputCompleted, isFalse);
      expect(attempt.observations, isEmpty);
    });

    test('interrupted partial input keeps both error codes', () {
      final decoded = ScannerInventoryPreparation.fromWire(
        _positive('interrupted-partial-input'),
      );
      expect(decoded.errorCode, ScannerInventoryPreparationError.inputPartial);
      expect(
        decoded.attempts.single.inputErrorCode,
        ScannerInventoryPreparationError.inputPartial,
      );
    });

    test('decoded lists are read-only', () {
      final decoded = ScannerInventoryPreparation.fromWire(
        _positive('ready-title'),
      );
      final attempt = decoded.attempts.single;
      expect(() => decoded.attempts.clear(), throwsUnsupportedError);
      expect(() => attempt.methodsAttempted.clear(), throwsUnsupportedError);
      expect(() => attempt.observations.clear(), throwsUnsupportedError);
    });
  });

  group('consumer does not apply producer rules', () {
    test('menu_ready is never recomputed from scores', () {
      final wire = _copy(
        _fixtureGroup('backend_only').singleWhere(
          (item) => item['id'] == 'do-not-recompute-score',
        )['value'],
      );
      final observation = ScannerInventoryPreparation.fromWire(
        wire,
      ).attempts.single.observations.single;
      expect(observation.scores.filterTitle, 0.1);
      expect(observation.thresholds.filterTitle, 0.85);
      expect(observation.menuReady, isTrue);
    });

    test('a high score with menu_ready false is kept as false', () {
      final wire = _positive('unconfirmed-foreground-true');
      (_observation(wire)['scores'] as Map)['filter_title'] = 0.99;
      expect(
        ScannerInventoryPreparation.fromWire(
          wire,
        ).attempts.first.observations.first.menuReady,
        isFalse,
      );
    });

    test('short-circuit null patterns are not enforced', () {
      final wire = _positive('ready-title');
      _scores(wire).addAll({
        'sort_rule_check': 0.2,
        'sort_name_rule_check': 0.3,
        'eq_sort_rule_check': 0.4,
      });
      _thresholds(wire)['sort_check_visible'] = 0.68;
      expect(ScannerInventoryPreparation.fromWire(wire), isNotNull);
    });

    test('a second attempt before three observations is not refused', () {
      final wire = _positive('ready-title');
      final first = _copy(_attempt(wire));
      first['observations'] = <Object?>[];
      final second = _copy(_attempt(wire));
      second['attempt'] = 2;
      wire['attempts'] = [first, second];
      expect(ScannerInventoryPreparation.fromWire(wire).attempts, hasLength(2));
    });
  });

  group('numbers', () {
    const scoreKeys = [
      'filter_title',
      'sort_rule_check',
      'sort_name_rule_check',
      'eq_sort_rule_check',
    ];
    const thresholdKeys = ['filter_title', 'sort_check_visible'];
    const notFinite = [double.nan, double.infinity, double.negativeInfinity];

    test('non-finite scores are refused', () {
      for (final key in scoreKeys) {
        for (final bad in notFinite) {
          final wire = _positive('ready-title');
          _scores(wire)[key] = bad;
          _expectRejected(wire, reason: '$key $bad');
        }
      }
    });

    test('non-finite thresholds are refused', () {
      for (final key in thresholdKeys) {
        for (final bad in notFinite) {
          final wire = _positive('ready-title');
          _thresholds(wire)[key] = bad;
          _expectRejected(wire, reason: '$key $bad');
        }
      }
    });

    test('out of range scores and thresholds are refused', () {
      for (final bad in const [-0.01, 1.01, -1, 2]) {
        for (final key in scoreKeys) {
          final wire = _positive('ready-title');
          _scores(wire)[key] = bad;
          _expectRejected(wire, reason: '$key $bad');
        }
        for (final key in thresholdKeys) {
          final wire = _positive('ready-title');
          _thresholds(wire)[key] = bad;
          _expectRejected(wire, reason: '$key $bad');
        }
      }
    });

    test('integer 0 and 1 are accepted as scores and thresholds', () {
      for (final value in const [0, 1]) {
        final wire = _positive('ready-title');
        for (final key in scoreKeys) {
          _scores(wire)[key] = value;
        }
        for (final key in thresholdKeys) {
          _thresholds(wire)[key] = value;
        }
        final observation = ScannerInventoryPreparation.fromWire(
          wire,
        ).attempts.single.observations.single;
        final expected = value.toDouble();
        expect(observation.scores.filterTitle, expected);
        expect(observation.scores.sortRuleCheck, expected);
        expect(observation.scores.sortNameRuleCheck, expected);
        expect(observation.scores.eqSortRuleCheck, expected);
        expect(observation.thresholds.filterTitle, expected);
        expect(observation.thresholds.sortCheckVisible, expected);
      }
    });

    test('bool and string are not numbers', () {
      for (final bad in const <Object>[true, false, '0.5']) {
        for (final key in scoreKeys) {
          final wire = _positive('ready-title');
          _scores(wire)[key] = bad;
          _expectRejected(wire, reason: 'score $key $bad');
        }
        for (final key in thresholdKeys) {
          final wire = _positive('ready-title');
          _thresholds(wire)[key] = bad;
          _expectRejected(wire, reason: 'threshold $key $bad');
        }
      }
    });

    test('the filter threshold is required, unlike the sort threshold', () {
      final wire = _positive('ready-title');
      _thresholds(wire)['filter_title'] = null;
      _expectRejected(wire);
    });

    test('integer fields refuse bool, double and out of range values', () {
      final cases = <String, void Function(Map<String, dynamic>)>{
        'version bool': (wire) => wire['version'] = true,
        'version double': (wire) => wire['version'] = 1.0,
        'version 2': (wire) => wire['version'] = 2,
        'generation bool': (wire) => wire['generation'] = true,
        'generation double': (wire) => wire['generation'] = 7.0,
        'generation 0': (wire) => wire['generation'] = 0,
        'generation string': (wire) => wire['generation'] = '7',
        'attempt bool': (wire) => _attempt(wire)['attempt'] = true,
        'attempt double': (wire) => _attempt(wire)['attempt'] = 1.0,
        'observation bool': (wire) => _observation(wire)['observation'] = true,
        'observation double': (wire) => _observation(wire)['observation'] = 1.0,
      };
      cases.forEach((name, mutate) {
        final wire = _positive('ready-title');
        mutate(wire);
        _expectRejected(wire, reason: name);
      });
    });

    test('bool fields refuse numbers', () {
      final cases = <String, void Function(Map<String, dynamic>)>{
        'foreground_acquired': (wire) =>
            _attempt(wire)['foreground_acquired'] = 1,
        'input_completed': (wire) => _attempt(wire)['input_completed'] = 1,
        'menu_ready': (wire) => _observation(wire)['menu_ready'] = 1,
        'same_process': (wire) =>
            (_attempt(wire)['foreground'] as Map)['same_process'] = 1,
        'same_root': (wire) =>
            (_attempt(wire)['foreground'] as Map)['same_root'] = 0,
      };
      cases.forEach((name, mutate) {
        final wire = _positive('ready-title');
        mutate(wire);
        _expectRejected(wire, reason: name);
      });
    });
  });

  group('closed shape', () {
    const rawKeys = [
      'pid',
      'hwnd',
      'title',
      'class_name',
      'path',
      'image',
      'nickname',
      'uid',
      'friend_code',
      'message',
    ];

    final layers =
        <String, Map<String, dynamic> Function(Map<String, dynamic>)>{
          'root': (wire) => wire,
          'attempt': _attempt,
          'foreground': (wire) =>
              _attempt(wire)['foreground'] as Map<String, dynamic>,
          'observation': _observation,
          'scores': _scores,
          'thresholds': _thresholds,
        };

    for (final MapEntry(key: layer, value: target) in layers.entries) {
      test('raw identifier keys are refused in $layer', () {
        for (final key in rawKeys) {
          final wire = _positive('ready-title');
          target(wire)[key] = 1;
          _expectRejected(wire, reason: key);
          expect(
            () => ScannerDiagnostics.fromWire(_diagnostics(wire)),
            throwsFormatException,
            reason: key,
          );
        }
      });

      test('every key of $layer is required', () {
        for (final key in target(_positive('ready-title')).keys) {
          final wire = _positive('ready-title');
          target(wire).remove(key);
          _expectRejected(wire, reason: key);
        }
      });
    }

    test('raw identifier keys next to the field are refused too', () {
      for (final key in rawKeys) {
        expect(
          () => ScannerDiagnostics.fromWire({
            ..._diagnostics(_positive('ready-title')),
            key: 1,
          }),
          throwsFormatException,
          reason: key,
        );
      }
    });

    test('wrong container types are refused with FormatException', () {
      for (final bad in const <Object?>[null, 1, 'x', true, <Object?>[]]) {
        _expectRejected(bad, reason: '$bad');
        final wire = _positive('ready-title');
        wire['attempts'] = bad;
        _expectRejected(wire, reason: 'attempts $bad');
      }
      final cases =
          <String, Map<String, dynamic> Function(Map<String, dynamic>)>{
            'methods_attempted': _attempt,
            'observations': _attempt,
            'scores': _observation,
            'thresholds': _observation,
          };
      cases.forEach((key, target) {
        for (final bad in const <Object?>[null, 1, 'x', true]) {
          final wire = _positive('ready-title');
          target(wire)[key] = bad;
          _expectRejected(wire, reason: '$key $bad');
        }
      });
      for (final bad in const <Object?>[1, 'x', true, <Object?>[]]) {
        final wire = _positive('ready-title');
        _attempt(wire)['foreground'] = bad;
        _expectRejected(wire, reason: 'foreground $bad');
      }
    });

    test('enums are closed', () {
      final cases = <String, void Function(Map<String, dynamic>, Object?)>{
        'source': (wire, bad) => wire['source'] = bad,
        'profile': (wire, bad) => wire['profile'] = bad,
        'stage': (wire, bad) => wire['stage'] = bad,
        'status': (wire, bad) => wire['status'] = bad,
        'error_code': (wire, bad) => wire['error_code'] = bad,
        'button': (wire, bad) => _attempt(wire)['button'] = bad,
        'input_error_code': (wire, bad) =>
            _attempt(wire)['input_error_code'] = bad,
        'window_class': (wire, bad) =>
            (_attempt(wire)['foreground'] as Map)['window_class'] = bad,
      };
      cases.forEach((name, mutate) {
        for (final bad in const <Object?>['UnityWndClass', 1, true]) {
          final wire = _positive('ready-title');
          mutate(wire, bad);
          _expectRejected(wire, reason: '$name $bad');
        }
      });
    });

    test('methods_attempted accepts only the four contract lists', () {
      for (final bad in const <List<String>>[
        ['post_message', 'send_input'],
        ['send_input', 'send_input'],
        ['post_message', 'post_message'],
        ['send_input', 'post_message', 'post_message'],
        ['sendinput'],
      ]) {
        final wire = _positive('ready-title');
        _attempt(wire)['methods_attempted'] = bad;
        _expectRejected(wire, reason: '$bad');
      }
      final wire = _positive('ready-title');
      _attempt(wire)['methods_attempted'] = [1];
      _expectRejected(wire);
    });
  });

  group('structural invariants', () {
    Map<String, dynamic> interrupted() {
      final wire = _positive('ready-title');
      _observation(wire)['menu_ready'] = false;
      wire['status'] = 'interrupted';
      wire['error_code'] = 'other';
      return wire;
    }

    test('every profile pairs with its source and button', () {
      for (final profile in InventoryScanProfile.values) {
        final isEquipment = profile == InventoryScanProfile.equipment;
        final wire = _positive('ready-title');
        wire['profile'] = profile.wireName;
        wire['source'] = isEquipment ? 'equipment' : 'item';
        _attempt(wire)['button'] = isEquipment
            ? 'eq_filtermenu_button'
            : 'filtermenu_button';
        expect(
          ScannerInventoryPreparation.fromWire(wire).profile,
          profile,
          reason: profile.wireName,
        );

        final wrongSource = _copy(wire);
        wrongSource['source'] = isEquipment ? 'item' : 'equipment';
        _expectRejected(wrongSource, reason: '${profile.wireName} source');

        final wrongButton = _copy(wire);
        _attempt(wrongButton)['button'] = isEquipment
            ? 'filtermenu_button'
            : 'eq_filtermenu_button';
        _expectRejected(wrongButton, reason: '${profile.wireName} button');
      }
    });

    test('status and error_code pair as the contract says', () {
      final valid = <String, List<String?>>{
        'in_progress': [null],
        'ready': [null],
        'unconfirmed': ['inventory_filter_unconfirmed'],
        'interrupted': [
          'cancelled',
          'input_failed',
          'input_partial',
          'input_busy',
          'input_focus_changed',
          'input_geometry_changed',
          'other',
        ],
      };
      final bases = <String, Map<String, dynamic>>{
        'in_progress': _positive('in-progress-before-click'),
        'ready': _positive('ready-title'),
        'unconfirmed': _positive('unconfirmed-foreground-false'),
        'interrupted': _positive('interrupted-before-click'),
      };
      const allCodes = <String?>[
        null,
        'inventory_filter_unconfirmed',
        'cancelled',
        'input_failed',
        'input_partial',
        'input_busy',
        'input_focus_changed',
        'input_geometry_changed',
        'other',
      ];
      valid.forEach((status, codes) {
        for (final code in allCodes) {
          final wire = _copy(bases[status]);
          wire['error_code'] = code;
          if (codes.contains(code)) {
            expect(
              ScannerInventoryPreparation.fromWire(wire).errorCode?.wireName,
              code,
              reason: '$status $code',
            );
          } else {
            _expectRejected(wire, reason: '$status $code');
          }
        }
      });
    });

    test('ready needs its one true at the very last observation', () {
      final twoObservations = _positive('ready-title');
      final observations =
          _attempt(twoObservations)['observations'] as List<dynamic>;
      observations.insert(0, _copy(observations.single));
      (observations[0] as Map)['menu_ready'] = false;
      (observations[1] as Map)['observation'] = 2;
      expect(ScannerInventoryPreparation.fromWire(twoObservations), isNotNull);

      final twoTrue = _copy(twoObservations);
      _observation(twoTrue)['menu_ready'] = true;
      _expectRejected(twoTrue, reason: 'two true');

      final earlyTrue = _copy(twoObservations);
      _observation(earlyTrue)['menu_ready'] = true;
      _observation(earlyTrue, 0, 1)['menu_ready'] = false;
      _expectRejected(earlyTrue, reason: 'not the last observation');

      final emptyLast = _positive('ready-title');
      final last = _copy(_attempt(emptyLast));
      last['attempt'] = 2;
      last['observations'] = <Object?>[];
      emptyLast['attempts'] = [_attempt(emptyLast), last];
      _expectRejected(emptyLast, reason: 'last attempt has no observation');

      final noAttempts = _positive('ready-title');
      noAttempts['attempts'] = <Object?>[];
      _expectRejected(noAttempts, reason: 'no attempts');
    });

    test('other statuses carry no true observation', () {
      final inProgress = _positive('ready-title');
      inProgress['status'] = 'in_progress';
      _expectRejected(inProgress, reason: 'in_progress');

      final stopped = interrupted();
      expect(ScannerInventoryPreparation.fromWire(stopped), isNotNull);
      _observation(stopped)['menu_ready'] = true;
      _expectRejected(stopped, reason: 'interrupted');

      for (final (attempt, observation) in const [(0, 0), (1, 2)]) {
        final wire = _positive('unconfirmed-foreground-false');
        _observation(wire, attempt, observation)['menu_ready'] = true;
        _expectRejected(wire, reason: 'unconfirmed $attempt $observation');
      }
    });

    test('unconfirmed needs exactly two attempts of three observations', () {
      final one = _positive('unconfirmed-foreground-false');
      (one['attempts'] as List).removeLast();
      _expectRejected(one, reason: 'one attempt');

      for (final index in const [0, 1]) {
        final short = _positive('unconfirmed-foreground-false');
        (_attempt(short, index)['observations'] as List).removeLast();
        _expectRejected(short, reason: 'short attempt $index');
      }
    });

    test('attempts and observations stay in bounds and consecutive', () {
      final threeAttempts = _positive('unconfirmed-foreground-false');
      final third = _copy(_attempt(threeAttempts));
      third['attempt'] = 3;
      (threeAttempts['attempts'] as List).add(third);
      _expectRejected(threeAttempts, reason: 'three attempts');

      final fourObservations = _positive('unconfirmed-foreground-false');
      final observations = _attempt(fourObservations)['observations'] as List;
      observations.add({
        ...(observations.last as Map<String, dynamic>),
        'observation': 4,
      });
      _expectRejected(fourObservations, reason: 'four observations');

      final startsAtTwo = _positive('ready-title');
      _attempt(startsAtTwo)['attempt'] = 2;
      _expectRejected(startsAtTwo, reason: 'attempt starts at 2');

      final observationTwo = _positive('ready-title');
      _observation(observationTwo)['observation'] = 2;
      _expectRejected(observationTwo, reason: 'observation starts at 2');

      final swapped = _positive('unconfirmed-foreground-false');
      _observation(swapped, 1, 1)['observation'] = 3;
      _observation(swapped, 1, 2)['observation'] = 2;
      _expectRejected(swapped, reason: 'observations swapped');
    });

    test('input rules hold per attempt', () {
      Map<String, dynamic> closedAttempt() {
        final wire = interrupted();
        _attempt(wire)['observations'] = <Object?>[];
        return wire;
      }

      expect(ScannerInventoryPreparation.fromWire(closedAttempt()), isNotNull);

      final errorAndCompleted = closedAttempt();
      _attempt(errorAndCompleted)['input_error_code'] = 'input_failed';
      _expectRejected(errorAndCompleted, reason: 'error with completed input');

      final errorAndIncomplete = closedAttempt();
      _attempt(errorAndIncomplete)
        ..['input_completed'] = false
        ..['input_error_code'] = 'input_failed';
      expect(
        ScannerInventoryPreparation.fromWire(errorAndIncomplete),
        isNotNull,
      );

      final filterError = _copy(errorAndIncomplete);
      _attempt(filterError)['input_error_code'] =
          'inventory_filter_unconfirmed';
      _expectRejected(
        filterError,
        reason: 'filter error is not an input error',
      );

      final completedNoMethod = closedAttempt();
      _attempt(completedNoMethod)
        ..['methods_attempted'] = <Object?>[]
        ..['foreground_acquired'] = true;
      _expectRejected(completedNoMethod, reason: 'completed without a method');

      final observedIncomplete = interrupted();
      _attempt(observedIncomplete)['input_completed'] = false;
      _expectRejected(observedIncomplete, reason: 'observed before completion');
    });

    test('send_input and the null acquired flag follow the contract', () {
      final sendInputFalse = _positive('ready-title');
      _attempt(sendInputFalse)['foreground_acquired'] = false;
      _expectRejected(sendInputFalse, reason: 'send_input with false');

      final sendInputNull = _positive('ready-title');
      _attempt(sendInputNull)
        ..['foreground_acquired'] = null
        ..['foreground'] = null;
      _expectRejected(sendInputNull, reason: 'send_input with null');

      final postMessageFalse = _positive('ready-post-message-with-foreground');
      _attempt(postMessageFalse)['foreground_acquired'] = false;
      expect(ScannerInventoryPreparation.fromWire(postMessageFalse), isNotNull);

      final postMessageNull = _copy(postMessageFalse);
      _attempt(postMessageNull)
        ..['foreground_acquired'] = null
        ..['foreground'] = null;
      _expectRejected(postMessageNull, reason: 'post_message with null');

      final relationNull = _positive('in-progress-click');
      _attempt(relationNull)['foreground'] = {
        'same_process': null,
        'same_root': null,
        'window_class': 'unknown',
      };
      _expectRejected(relationNull, reason: 'relation with null acquired');

      final acquiredNoRelation = _positive('ready-title');
      _attempt(acquiredNoRelation)['foreground'] = null;
      expect(
        ScannerInventoryPreparation.fromWire(acquiredNoRelation),
        isNotNull,
      );
    });
  });

  group('ScannerDiagnostics field', () {
    test('the decoder lists the new optional key', () {
      expect(
        ScannerDiagnostics.optionalWireKeys,
        contains('inventory_preparation'),
      );
      expect(
        ScannerDiagnostics.wireKeys,
        isNot(contains('inventory_preparation')),
      );
    });

    test('present is decoded, omitted is null, explicit null is refused', () {
      final wire = _positive('ready-title');
      final decoded = ScannerDiagnostics.fromWire(_diagnostics(wire));
      _expectMatchesWire(decoded.inventoryPreparation!, wire);

      final omitted = ScannerDiagnostics.fromWire(_bareDiagnostics());
      expect(omitted.inventoryPreparation, isNull);
      expect(omitted.readiness, isNull);
      expect(omitted.termination, isNull);
      expect(omitted.dpi, isNull);
      expect(omitted.inputFailure, isNull);
      expect(omitted.recognitionObservations, isNull);
      expect(omitted.recognitionFailure, isNull);

      expect(
        () => ScannerDiagnostics.fromWire(_diagnostics(null)),
        throwsFormatException,
      );
    });

    test('existing fields read the same next to the new key', () {
      final plain = ScannerDiagnostics.fromWire(_recognitionDiagnostics());
      final both = ScannerDiagnostics.fromWire(
        _recognitionDiagnostics(_positive('ready-title')),
      );
      expect(plain.inventoryPreparation, isNull);
      expect(both.inventoryPreparation, isNotNull);
      expect(
        both.recognitionObservations!.generation,
        plain.recognitionObservations!.generation,
      );
      expect(
        both.recognitionFailure!.errorCode,
        plain.recognitionFailure!.errorCode,
      );
      final dpi = ScannerDiagnostics.fromWire({
        ..._diagnostics(_positive('ready-title')),
        'dpi': 96,
      });
      expect(dpi.dpi, 96);
    });
  });

  group('response layers', () {
    final preparation = _positive('ready-title');
    final invalid = (_copy(preparation)..['unexpected'] = true);

    test('summary validator gives the same verdict', () {
      bool valid(Map<String, dynamic> diagnostics) =>
          isValidScannerReportSummaryWire(
            _summaryWire(diagnostics: diagnostics),
          );
      expect(valid(_diagnostics(preparation)), isTrue);
      expect(valid(_bareDiagnostics()), isTrue);
      expect(valid(_diagnostics(null)), isFalse);
      expect(valid(_diagnostics(invalid)), isFalse);
      expect(isValidScannerReportSummaryWire(_summaryWire()), isTrue);
      expect(
        ScannerReportSummary.fromWire(
          _summaryWire(diagnostics: _diagnostics(preparation)),
        ).diagnostics!.inventoryPreparation,
        isNotNull,
      );
    });

    test('export validator gives the same verdict', () {
      bool valid(Map<String, dynamic> diagnostics) =>
          isValidScannerReportExportWire(
            _exportWire(_zip, summary: _summaryWire(diagnostics: diagnostics)),
          );
      expect(valid(_diagnostics(preparation)), isTrue);
      expect(valid(_bareDiagnostics()), isTrue);
      expect(valid(_diagnostics(null)), isFalse);
      expect(valid(_diagnostics(invalid)), isFalse);
      expect(
        () => ScannerReportExport.fromWire(
          _exportWire(
            _zip,
            summary: _summaryWire(diagnostics: _diagnostics(null)),
          ),
        ),
        throwsFormatException,
      );
    });

    test('every negative case is refused at both layers', () {
      for (final item in _fixtureGroup('negative')) {
        final diagnostics = _diagnostics(item['value']);
        expect(
          isValidScannerReportSummaryWire(
            _summaryWire(diagnostics: diagnostics),
          ),
          isFalse,
          reason: 'summary ${item['id']}',
        );
        expect(
          isValidScannerReportExportWire(
            _exportWire(_zip, summary: _summaryWire(diagnostics: diagnostics)),
          ),
          isFalse,
          reason: 'export ${item['id']}',
        );
      }
    });

    test('backend_only cases are accepted at both layers', () {
      for (final item in _fixtureGroup('backend_only')) {
        final diagnostics = _diagnostics(item['value']);
        expect(
          isValidScannerReportSummaryWire(
            _summaryWire(diagnostics: diagnostics),
          ),
          isTrue,
          reason: 'summary ${item['id']}',
        );
        expect(
          isValidScannerReportExportWire(
            _exportWire(_zip, summary: _summaryWire(diagnostics: diagnostics)),
          ),
          isTrue,
          reason: 'export ${item['id']}',
        );
      }
    });
  });

  group('session comparison', () {
    final withField = ScannerDiagnostics.fromWire(
      _diagnostics(_positive('ready-title')),
    );

    test('needs an inventory session of the same generation', () {
      expect(withField.inventoryPreparationMatches(_inventory7), isTrue);
      expect(withField.inventoryPreparationMatches(_inventory8), isFalse);
      expect(withField.inventoryPreparationMatches(_student7), isFalse);
      expect(withField.inventoryPreparationMatches(_lobby7), isFalse);
    });

    test('an omitted field matches any session', () {
      final omitted = ScannerDiagnostics.fromWire(_bareDiagnostics());
      for (final session in const [
        _inventory7,
        _inventory8,
        _student7,
        _lobby7,
      ]) {
        expect(omitted.inventoryPreparationMatches(session), isTrue);
      }
    });

    test('recognitionMatches keeps its meaning', () {
      // 필드가 틀린 세션이어도 recognitionMatches는 인식 generation만 본다.
      expect(withField.recognitionMatches(_student7), isTrue);
      final recognition = ScannerDiagnostics.fromWire(
        _recognitionDiagnostics(),
      );
      expect(
        recognition.recognitionMatches(
          const ScannerSession(
            id: 's1',
            generation: 2,
            kind: ScannerKind.inventory,
          ),
        ),
        isTrue,
      );
      expect(recognition.recognitionMatches(_student7), isFalse);
    });

    group('checkRequest', () {
      ScannerReportExport export(Map<String, dynamic> diagnostics) =>
          ScannerReportExport.fromWire(
            _exportWire(_zip, summary: _summaryWire(diagnostics: diagnostics)),
          );

      test('accepts inventory of the same generation', () {
        export(
          _diagnostics(_positive('ready-title')),
        ).checkRequest(_request(_inventory7));
      });

      test('refuses a student session and another generation', () {
        final value = export(_diagnostics(_positive('ready-title')));
        for (final session in const [_student7, _lobby7, _inventory8]) {
          expect(
            () => value.checkRequest(_request(session)),
            throwsFormatException,
            reason: '${session.kind} ${session.generation}',
          );
        }
      });

      test('an omitted field stays valid for a student session', () {
        export(_bareDiagnostics()).checkRequest(_request(_student7));
      });

      test('recognition generation is still compared on its own', () {
        // 인식은 generation 2, 필드는 generation 2 inventory — 세션 2만 통과한다.
        final preparation = _positive('ready-title')..['generation'] = 2;
        final value = export(_recognitionDiagnostics(preparation));
        value.checkRequest(
          _request(
            const ScannerSession(
              id: 's1',
              generation: 2,
              kind: ScannerKind.inventory,
            ),
          ),
        );
        expect(
          () => value.checkRequest(_request(_inventory7)),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              'Scan report recognition generation mismatch',
            ),
          ),
        );
        // 인식이 맞아도 필드 세션 대조가 틀리면 거부한다.
        final recognitionOnly = export(_recognitionDiagnostics());
        const student2 = ScannerSession(
          id: 's1',
          generation: 2,
          kind: ScannerKind.student,
        );
        recognitionOnly.checkRequest(_request(student2));
        expect(
          () => value.checkRequest(_request(student2)),
          throwsFormatException,
        );
      });
    });

    group('service', () {
      late _FakeProcess process;
      late PlanningProtocolClient transport;
      late ScannerProtocolClient scanner;

      setUp(() async {
        process = _FakeProcess();
        transport = PlanningProtocolClient(() async => process);
        scanner = ScannerProtocolClient(transport);
        await transport.start();
      });

      tearDown(() async {
        await scanner.dispose();
        await transport.dispose();
      });

      Map<String, dynamic> last() =>
          jsonDecode(process.writes.last) as Map<String, dynamic>;

      Future<ScannerReportSummary> summary(
        ScannerSession session,
        Map<String, dynamic> diagnostics,
      ) async {
        final future = scanner.scannerReportSummary(session);
        await Future<void>.delayed(Duration.zero);
        process.respond(last(), _summaryWire(diagnostics: diagnostics));
        return future;
      }

      Future<ScannerReportExport> exportReport(
        ScannerSession session,
        Map<String, dynamic> diagnostics,
      ) async {
        final future = scanner.exportScannerReport(_request(session));
        await Future<void>.delayed(Duration.zero);
        process.respond(
          last(),
          _exportWire(_zip, summary: _summaryWire(diagnostics: diagnostics)),
        );
        return future;
      }

      test('summary accepts inventory of the same generation', () async {
        final result = await summary(
          _inventory7,
          _diagnostics(_positive('ready-title')),
        );
        expect(result.diagnostics!.inventoryPreparation!.generation, 7);
      });

      for (final (name, session) in const [
        ('a student session', _student7),
        ('another generation', _inventory8),
      ]) {
        test('summary refuses $name and stays connected', () async {
          await expectLater(
            summary(session, _diagnostics(_positive('ready-title'))),
            throwsFormatException,
          );
          expect(transport.connection.value, BackendConnection.connected);
        });

        test('export refuses $name and stays connected', () async {
          await expectLater(
            exportReport(session, _diagnostics(_positive('ready-title'))),
            throwsFormatException,
          );
          expect(transport.connection.value, BackendConnection.connected);
        });
      }

      test('export accepts inventory of the same generation', () async {
        final result = await exportReport(
          _inventory7,
          _diagnostics(_positive('ready-title')),
        );
        expect(result.summary.diagnostics!.inventoryPreparation, isNotNull);
        expect(result.zip, _zip);
      });

      test('an omitted field is accepted for a student session', () async {
        final read = await summary(_student7, _bareDiagnostics());
        expect(read.diagnostics!.inventoryPreparation, isNull);
        final saved = await exportReport(_student7, _bareDiagnostics());
        expect(saved.summary.diagnostics!.inventoryPreparation, isNull);
      });

      test('an invalid shape is a protocol error', () async {
        await expectLater(
          summary(_inventory7, _diagnostics(null)),
          throwsA(isA<BackendProtocolException>()),
        );
      });

      test('summary recognition comparison is unchanged', () async {
        await expectLater(
          summary(_student7, _recognitionDiagnostics()),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              'Scan report summary recognition generation mismatch',
            ),
          ),
        );
      });

      test('requests carry no new bytes', () async {
        final read = scanner.scannerReportSummary(_inventory7);
        await Future<void>.delayed(Duration.zero);
        expect(last()['payload'], {
          'session_id': 's1',
          'generation': 7,
          'include_diagnostics': true,
        });
        process.respond(last(), _summaryWire());
        await read;

        final saved = scanner.exportScannerReport(_request(_inventory7));
        await Future<void>.delayed(Duration.zero);
        final payload = last()['payload'] as Map<String, dynamic>;
        expect(payload.keys.toSet(), {
          'session_id',
          'generation',
          'candidate_ids',
          'include_images',
          'note',
          'context',
        });
        expect((payload['context'] as Map)['scanner_diagnostics'], {
          'readiness': null,
        });
        expect(jsonEncode(payload), isNot(contains('inventory_preparation')));
        process.respond(last(), _exportWire(_zip));
        await saved;
      });
    });
  });

  test('client diagnostics stay one key', () {
    expect(const ScannerReportClientDiagnostics().toWire(), {
      'readiness': null,
    });
  });
}

class _FakeProcess implements BackendProcessHandle {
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
}
