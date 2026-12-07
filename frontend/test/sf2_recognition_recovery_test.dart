// SF2: XB SF2 인식 진단 계약 CF 짝(contracts/recognition-diagnostics-v1, schema `recognitionFailure.recovery` ·
// `error_code` `panel_restore_failed` · `allOf`, fixture `scanner_recovery_sf2_v1.json` valid 6 · invalid 7). 계약 fixture를
// 직접 읽어 `ScannerRecognitionFailure.fromWire` · `ScannerDiagnostics.fromWire`(필수 4키로 감쌈) ·
// `ScannerReportSummary.fromWire`(summary 10키 + diagnostics) · `ScannerReportExport.fromWire`(신고 응답의 summary) 경로로
// 통과 · 거부, recovery 키 없는 예전 실패 그대로, 추가 경계. 실제 시간 대기 0.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/mock_scan_report.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/sha256.dart';
import 'package:flutter_test/flutter_test.dart';

const _fixturePath = '../contracts/fixtures/scanner_recovery_sf2_v1.json';
const _dg1FixturePath =
    '../contracts/fixtures/scanner_recognition_diagnostics_v1.json';
const _schemaPath = '../contracts/scanner-protocol-v1.schema.json';

Map<String, dynamic> _fixture() =>
    jsonDecode(File(_fixturePath).readAsStringSync()) as Map<String, dynamic>;

List<Map<String, dynamic>> _rows(String group) =>
    (_fixture()[group] as List).cast<Map<String, dynamic>>();

/// JSON 깊은 사본(변형 시험용).
Map<String, dynamic> _copy(Map<String, dynamic> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

/// fixture 행 [name]의 failure 사본.
Map<String, dynamic> _failure(String name) => _copy(
  [
        ..._rows('valid'),
        ..._rows('invalid'),
      ].singleWhere((row) => row['name'] == name)['failure']
      as Map<String, dynamic>,
);

Map<String, dynamic> _recovery(Map<String, dynamic> failure) =>
    failure['recovery'] as Map<String, dynamic>;

List<Object?> _causes(Map<String, dynamic> failure) =>
    _recovery(failure)['causes'] as List<Object?>;

/// schema `scannerDiagnostics` 필수 4키로 감싼 진단.
Map<String, dynamic> _diagnostics(Map<String, dynamic> failure) => {
  'version': 1,
  'readiness': null,
  'termination': null,
  'dpi': null,
  'recognition_failure': failure,
};

/// dg1 시험과 같은 summary 10키 + `diagnostics`.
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

final _zip = mockStoredZip({'diagnostic.json': utf8.encode('{"sf2":true}')});

/// 신고 export 응답(그림 0, 재생 없음)의 summary에 진단을 싣는다.
Map<String, dynamic> _exportWire(Map<String, dynamic> diagnostics) => {
  'filename': scannerReportFilename,
  'zip_base64': base64.encode(_zip),
  'bytes': _zip.length,
  'sha256': sha256Hex(_zip),
  'summary': _summaryWire(diagnostics),
  'recognition_replay': false,
  'images_included': 0,
};

/// 한 failure를 네 경로로 읽어 각 경로의 결과를 돌려준다(하나라도 거부하면 그 예외가 난다).
List<ScannerRecognitionFailure> _decodeAll(Map<String, dynamic> failure) => [
  ScannerRecognitionFailure.fromWire(_copy(failure)),
  ScannerDiagnostics.fromWire(_diagnostics(_copy(failure))).recognitionFailure!,
  ScannerReportSummary.fromWire(
    _summaryWire(_diagnostics(_copy(failure))),
  ).diagnostics!.recognitionFailure!,
  ScannerReportExport.fromWire(
    _exportWire(_diagnostics(_copy(failure))),
  ).summary.diagnostics!.recognitionFailure!,
];

/// 네 경로 모두 FormatException으로 거부하는가.
void _expectRejectedEverywhere(Map<String, dynamic> failure) {
  expect(
    () => ScannerRecognitionFailure.fromWire(_copy(failure)),
    throwsFormatException,
    reason: 'ScannerRecognitionFailure.fromWire',
  );
  expect(
    () => ScannerDiagnostics.fromWire(_diagnostics(_copy(failure))),
    throwsFormatException,
    reason: 'ScannerDiagnostics.fromWire',
  );
  expect(
    () => ScannerReportSummary.fromWire(
      _summaryWire(_diagnostics(_copy(failure))),
    ),
    throwsFormatException,
    reason: 'ScannerReportSummary.fromWire',
  );
  expect(
    () =>
        ScannerReportExport.fromWire(_exportWire(_diagnostics(_copy(failure)))),
    throwsFormatException,
    reason: 'ScannerReportExport.fromWire',
  );
}

/// failure 바깥 값이 wire와 같은가(recovery 제외).
void _expectOuter(
  ScannerRecognitionFailure decoded,
  Map<String, dynamic> wire,
) {
  expect(decoded.generation, wire['generation']);
  expect(decoded.visitIndex, wire['visit_index']);
  expect(decoded.completedVisits, wire['completed_visits']);
  expect(decoded.stage.wireName, wire['stage']);
  expect(decoded.attempt, wire['attempt']);
  expect(decoded.studentId, wire['student_id']);
  expect(decoded.errorKind.wireName, wire['error_kind']);
  expect(decoded.errorCode.wireName, wire['error_code']);
}

/// recovery가 wire와 같은가(원인 순서 · truncated 그대로).
void _expectRecovery(
  ScannerRecognitionFailure decoded,
  Map<String, dynamic> wire,
) {
  final expected = wire['recovery'] as Map<String, dynamic>?;
  if (expected == null) {
    expect(decoded.recovery, isNull);
    return;
  }
  final recovery = decoded.recovery!;
  expect(recovery.truncated, expected['truncated']);
  expect([
    for (final cause in recovery.causes)
      {'kind': cause.kind.wireName, 'code': cause.code.wireName},
  ], expected['causes']);
}

void main() {
  group('contract', () {
    test('fixture is present with version 1, six valid and seven invalid', () {
      final fixture = _fixture();
      expect(fixture['version'], 1);
      expect(_rows('valid').map((row) => row['name']), [
        'legacy',
        'student_changed',
        'section_stopped',
        'budget_exhausted',
        'unknown_sanitized',
        'bounded_chain',
      ]);
      expect(_rows('invalid').map((row) => row['name']), [
        'raw_message',
        'unknown_code',
        'wrong_pair',
        'too_many',
        'null',
        'bool_version',
        'unrelated_outer',
      ]);
    });

    test('enums, pair rule and outer codes follow the schema', () {
      final failure =
          ((jsonDecode(File(_schemaPath).readAsStringSync()) as Map)[r'$defs']
                  as Map)['recognitionFailure']
              as Map;
      final properties = failure['properties'] as Map;
      List<String> enumOf(Object? schema) =>
          ((schema as Map)['enum'] as List).cast<String>();
      expect(
        enumOf(properties['error_code']),
        ScannerRecognitionErrorCode.values.map((item) => item.wireName),
      );
      expect(
        ScannerRecognitionErrorCode.values.last,
        ScannerRecognitionErrorCode.panelRestoreFailed,
      );
      final recovery = properties['recovery'] as Map;
      expect(recovery['additionalProperties'], isFalse);
      expect(
        (recovery['required'] as List).toSet(),
        ScannerRecognitionRecovery.wireKeys,
      );
      expect(
        (recovery['properties'] as Map).keys.toSet(),
        ScannerRecognitionRecovery.wireKeys,
      );
      final causes = (recovery['properties'] as Map)['causes'] as Map;
      expect(causes['minItems'], 1);
      expect(causes['maxItems'], ScannerRecognitionRecovery.maxCauses);
      final item = causes['items'] as Map;
      expect(item['additionalProperties'], isFalse);
      expect(
        (item['required'] as List).toSet(),
        ScannerRecognitionRecoveryCause.wireKeys,
      );
      final itemProperties = item['properties'] as Map;
      expect(
        enumOf(itemProperties['kind']),
        ScannerRecognitionRecoveryKind.values.map((kind) => kind.wireName),
      );
      expect(
        enumOf(itemProperties['code']),
        ScannerRecognitionRecoveryCode.values.map((code) => code.wireName),
      );
      // 쌍 규칙: schema oneOf에서 각 (kind, code)가 맞는 가지 수가 정확히 1이면 허용.
      final branches = (item['oneOf'] as List).cast<Map>();
      Set<String> valuesOf(Object? schema) {
        final map = schema as Map;
        return map.containsKey('const')
            ? {map['const'] as String}
            : (map['enum'] as List).cast<String>().toSet();
      }

      for (final kind in ScannerRecognitionRecoveryKind.values) {
        for (final code in ScannerRecognitionRecoveryCode.values) {
          final matches = branches.where((branch) {
            final p = branch['properties'] as Map;
            return valuesOf(p['kind']).contains(kind.wireName) &&
                valuesOf(p['code']).contains(code.wireName);
          }).length;
          expect(
            ScannerRecognitionRecoveryCause.isAllowedPair(kind, code),
            matches == 1,
            reason: '${kind.wireName}/${code.wireName}',
          );
        }
      }
      // allOf: recovery가 있으면 바깥 error_code는 패널 열기 · 복원 실패만.
      final then =
          (((failure['allOf'] as List).single as Map)['then']
                  as Map)['properties']
              as Map;
      expect(
        enumOf(then['error_code']).toSet(),
        ScannerRecognitionRecovery.outerErrorCodes.map((code) => code.wireName),
      );
    });
  });

  group('valid fixture', () {
    for (final row in _rows('valid')) {
      test('${row['name']} decodes on all paths with the fixture values', () {
        final wire = row['failure'] as Map<String, dynamic>;
        final decoded = _decodeAll(wire);
        expect(decoded, hasLength(4));
        for (final failure in decoded) {
          _expectOuter(failure, wire);
          _expectRecovery(failure, wire);
        }
      });
    }

    test('legacy has no recovery key and decodes as before', () {
      final wire = _failure('legacy');
      expect(wire.containsKey('recovery'), isFalse);
      for (final failure in _decodeAll(wire)) {
        expect(failure.recovery, isNull);
        expect(failure.errorCode, ScannerRecognitionErrorCode.unknown);
        expect(failure.studentId, 'aris');
      }
    });

    test('student_changed keeps the inner scanner cause', () {
      final failure = ScannerRecognitionFailure.fromWire(
        _failure('student_changed'),
      );
      expect(failure.errorCode, ScannerRecognitionErrorCode.panelRestoreFailed);
      final cause = failure.recovery!.causes.single;
      expect(cause.kind, ScannerRecognitionRecoveryKind.scanner);
      expect(cause.code, ScannerRecognitionRecoveryCode.panelStudentChanged);
      expect(failure.recovery!.truncated, isFalse);
    });

    test('section_stopped and unknown_sanitized keep their pairs', () {
      final stopped = ScannerRecognitionFailure.fromWire(
        _failure('section_stopped'),
      ).recovery!.causes.single;
      expect(stopped.kind, ScannerRecognitionRecoveryKind.control);
      expect(stopped.code, ScannerRecognitionRecoveryCode.sectionStopped);
      final sanitized = ScannerRecognitionFailure.fromWire(
        _failure('unknown_sanitized'),
      ).recovery!.causes.single;
      expect(sanitized.kind, ScannerRecognitionRecoveryKind.unknown);
      expect(sanitized.code, ScannerRecognitionRecoveryCode.unknown);
    });

    test('bounded_chain keeps four causes in order and truncated', () {
      final recovery = ScannerRecognitionFailure.fromWire(
        _failure('bounded_chain'),
      ).recovery!;
      expect(recovery.truncated, isTrue);
      expect(recovery.causes, hasLength(4));
      expect(
        recovery.causes.map((cause) => cause.code),
        everyElement(ScannerRecognitionRecoveryCode.panelOpenFailed),
      );
      expect(
        () => recovery.causes.add(recovery.causes.first),
        throwsUnsupportedError,
      );
    });

    test('mixed nearest-first order is kept', () {
      final wire = _failure('student_changed');
      _recovery(wire)['causes'] = [
        {'kind': 'control', 'code': 'section_stopped'},
        {'kind': 'scanner', 'code': 'panel_timeout'},
        {'kind': 'io', 'code': 'unknown'},
      ];
      for (final failure in _decodeAll(wire)) {
        expect(
          failure.recovery!.causes.map(
            (cause) => '${cause.kind.wireName}/${cause.code.wireName}',
          ),
          ['control/section_stopped', 'scanner/panel_timeout', 'io/unknown'],
        );
      }
    });

    test('panel_restore_failed decodes without recovery', () {
      final wire = _failure('student_changed')..remove('recovery');
      for (final failure in _decodeAll(wire)) {
        expect(
          failure.errorCode,
          ScannerRecognitionErrorCode.panelRestoreFailed,
        );
        expect(failure.recovery, isNull);
      }
    });

    test('panel_open_failed may carry recovery', () {
      final wire = _failure('section_stopped')
        ..['error_code'] = 'panel_open_failed';
      for (final failure in _decodeAll(wire)) {
        expect(failure.errorCode, ScannerRecognitionErrorCode.panelOpenFailed);
        expect(
          failure.recovery!.causes.single.code,
          ScannerRecognitionRecoveryCode.sectionStopped,
        );
      }
    });

    test('truncated with fewer than four causes follows the schema', () {
      final wire = _failure('student_changed');
      _recovery(wire)['truncated'] = true;
      for (final failure in _decodeAll(wire)) {
        expect(failure.recovery!.truncated, isTrue);
        expect(failure.recovery!.causes, hasLength(1));
      }
    });

    test('earlier dg1 failures without recovery decode as before', () {
      final cases =
          ((jsonDecode(File(_dg1FixturePath).readAsStringSync())
                      as Map)['cases']
                  as List)
              .cast<Map<String, dynamic>>();
      final failures = [
        for (final wire in cases)
          if (wire['recognition_failure'] != null)
            wire['recognition_failure'] as Map<String, dynamic>,
      ];
      expect(failures, isNotEmpty);
      for (final wire in failures) {
        expect(wire.containsKey('recovery'), isFalse);
        for (final failure in _decodeAll(wire)) {
          _expectOuter(failure, wire);
          expect(failure.recovery, isNull);
        }
      }
    });
  });

  group('invalid fixture', () {
    for (final row in _rows('invalid')) {
      test('${row['name']} is rejected on all paths', () {
        _expectRejectedEverywhere(row['failure'] as Map<String, dynamic>);
      });
    }
  });

  group('boundaries', () {
    final mutations = <String, void Function(Map<String, dynamic>)>{
      'zero causes': (f) => _recovery(f)['causes'] = <Object>[],
      'five causes': (f) => _recovery(f)['causes'] = [
        for (var i = 0; i < 5; i += 1)
          {'kind': 'scanner', 'code': 'panel_open_failed'},
      ],
      'causes not a list': (f) => _recovery(f)['causes'] = {
        'kind': 'scanner',
        'code': 'panel_student_changed',
      },
      'cause not an object': (f) => _causes(f)[0] = 'panel_student_changed',
      'cause null': (f) => _causes(f)[0] = null,
      'version 1.0': (f) => _recovery(f)['version'] = 1.0,
      'version true': (f) => _recovery(f)['version'] = true,
      'version 2': (f) => _recovery(f)['version'] = 2,
      'version as string': (f) => _recovery(f)['version'] = '1',
      'missing version': (f) => _recovery(f).remove('version'),
      'missing causes': (f) => _recovery(f).remove('causes'),
      'missing truncated': (f) => _recovery(f).remove('truncated'),
      'unknown recovery key': (f) => _recovery(f)['details'] = <Object>[],
      'unknown cause key': (f) => (_causes(f)[0] as Map)['message'] = 'x',
      'missing cause kind': (f) => (_causes(f)[0] as Map).remove('kind'),
      'missing cause code': (f) => (_causes(f)[0] as Map).remove('code'),
      'truncated as string': (f) => _recovery(f)['truncated'] = 'false',
      'truncated as int': (f) => _recovery(f)['truncated'] = 0,
      'truncated null': (f) => _recovery(f)['truncated'] = null,
      'recovery as list': (f) => f['recovery'] = <Object>[],
      'unknown kind': (f) => (_causes(f)[0] as Map)['kind'] = 'os',
      'kind in upper case': (f) => (_causes(f)[0] as Map)['kind'] = 'Scanner',
      'code from outside the list': (f) =>
          (_causes(f)[0] as Map)['code'] = 'Traceback',
      // kind–code 쌍 위반(각 1건).
      'control with a scanner code': (f) =>
          _causes(f)[0] = {'kind': 'control', 'code': 'panel_timeout'},
      'control with unknown': (f) =>
          _causes(f)[0] = {'kind': 'control', 'code': 'unknown'},
      'scanner with section_stopped': (f) =>
          _causes(f)[0] = {'kind': 'scanner', 'code': 'section_stopped'},
      'scanner with capture_authority_needed': (f) => _causes(f)[0] = {
        'kind': 'scanner',
        'code': 'capture_authority_needed',
      },
      'io with a scanner code': (f) =>
          _causes(f)[0] = {'kind': 'io', 'code': 'panel_open_failed'},
      'value with section_stopped': (f) =>
          _causes(f)[0] = {'kind': 'value', 'code': 'section_stopped'},
      'type with capture_failed': (f) =>
          _causes(f)[0] = {'kind': 'type', 'code': 'capture_failed'},
      'key with panel_student_changed': (f) =>
          _causes(f)[0] = {'kind': 'key', 'code': 'panel_student_changed'},
      'unknown kind with a scanner code': (f) =>
          _causes(f)[0] = {'kind': 'unknown', 'code': 'panel_restore_failed'},
      'a bad pair after a good cause': (f) =>
          _causes(f).add({'kind': 'control', 'code': 'panel_student_changed'}),
      // allOf: 바깥 error_code가 패널 열기 · 복원 실패가 아니면 recovery 금지.
      'recovery with unknown outer code': (f) => f['error_code'] = 'unknown',
      'recovery with panel_read_failed outer code': (f) =>
          f['error_code'] = 'panel_read_failed',
      'recovery with cancelled outer code': (f) =>
          f['error_code'] = 'cancelled',
      'unknown failure key next to recovery': (f) => f['message'] = 'x',
    };

    for (final MapEntry(key: name, value: mutate) in mutations.entries) {
      test('rejects $name on all paths', () {
        final wire = _failure('student_changed');
        mutate(wire);
        _expectRejectedEverywhere(wire);
      });
    }

    test('the base case of the boundaries is accepted', () {
      expect(_decodeAll(_failure('student_changed')), hasLength(4));
    });

    test('every allowed pair decodes and every other pair is rejected', () {
      var allowed = 0;
      for (final kind in ScannerRecognitionRecoveryKind.values) {
        for (final code in ScannerRecognitionRecoveryCode.values) {
          final wire = _failure('student_changed');
          _causes(wire)[0] = {'kind': kind.wireName, 'code': code.wireName};
          if (ScannerRecognitionRecoveryCause.isAllowedPair(kind, code)) {
            allowed += 1;
            final cause = ScannerRecognitionFailure.fromWire(
              wire,
            ).recovery!.causes.single;
            expect(cause.kind, kind);
            expect(cause.code, code);
          } else {
            expect(
              () => ScannerRecognitionFailure.fromWire(wire),
              throwsFormatException,
              reason: '${kind.wireName}/${code.wireName}',
            );
          }
        }
      }
      // scanner 25 + control 2 + io · value · type · key · unknown 각 1.
      expect(allowed, 25 + 2 + 5);
    });
  });
}
