// DG1: R3/R4 typed 인식 진단 v1(contracts/recognition-diagnostics-v1, schema `recognitionObservations` ·
// `recognitionFailure`, fixture `scanner_recognition_diagnostics_v1.json` 6사례). strict decoder(fixture 값 대조 · 거부 목록),
// 옛 응답(두 필드 없음) 해석 불변, 신고 요청 context에 두 필드 미전송(설정 경로 기본 진단 포함 — 사용자 결정 1), 후보 없는
// 마지막 실패 · 정확한 generation, export 동의 · 그림 수 · generation 검사, 신고 ZIP bytes를 그대로 저장. 실제 백엔드는
// dg1_recognition_diagnostics_process_e2e_test.dart.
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
    '../contracts/fixtures/scanner_recognition_diagnostics_v1.json';
const _schemaPath = '../contracts/scanner-protocol-v1.schema.json';

List<Map<String, dynamic>> _cases() =>
    ((jsonDecode(File(_fixturePath).readAsStringSync()) as Map)['cases']
            as List)
        .cast<Map<String, dynamic>>();

/// JSON 깊은 사본(변형 시험용).
Map<String, dynamic> _copy(Map<String, dynamic> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

Map<String, dynamic> _observations(Map<String, dynamic> diagnostics) =>
    diagnostics['recognition_observations'] as Map<String, dynamic>;

Map<String, dynamic> _attempt(Map<String, dynamic> diagnostics, [int i = 0]) =>
    (_observations(diagnostics)['attempts'] as List)[i] as Map<String, dynamic>;

Map<String, dynamic> _roi(Map<String, dynamic> diagnostics, [int i = 0]) =>
    (_attempt(diagnostics)['rois'] as List)[i] as Map<String, dynamic>;

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScL1WQAAAABJRU5ErkJggg==',
);

/// 이미지가 있는(export에 들어간) ROI 한 칸.
Map<String, dynamic> _availableRoi(String name) => {
  'name': name,
  'spec_version': 1,
  'crop_available': true,
  'unavailable_reason': null,
  'source_size': [1280, 720],
  'size': [1, 1],
  'bytes': _png.length,
  'sha256': sha256Hex(_png),
};

/// 사례 5(실패 · 후보 없음)를 바탕으로 [rois]만 바꾼 진단.
Map<String, dynamic> _withRois(List<Map<String, dynamic>> rois) {
  final diagnostics = _copy(_cases()[4]);
  for (final attempt in _observations(diagnostics)['attempts'] as List) {
    (attempt as Map)['rois'] = rois;
  }
  return diagnostics;
}

/// 옛 백엔드 · Mock의 summary 10키(+ 선택 `diagnostics`).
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

Map<String, dynamic> _exportWire({
  required Uint8List zip,
  Map<String, dynamic>? diagnostics,
  int images = 0,
  bool replay = false,
}) => {
  'filename': scannerReportFilename,
  'zip_base64': base64.encode(zip),
  'bytes': zip.length,
  'sha256': sha256Hex(zip),
  'summary': _summaryWire(diagnostics: diagnostics),
  'recognition_replay': replay,
  'images_included': images,
};

final _zip = mockStoredZip({'diagnostic.json': utf8.encode('{"dg1":true}')});

const _session2 = ScannerSession(
  id: 's1',
  generation: 2,
  kind: ScannerKind.student,
);

ScannerReportRequest _request({
  ScannerSession session = _session2,
  bool includeImages = true,
}) => ScannerReportRequest(
  session: session,
  candidateIds: const [],
  includeImages: includeImages,
  note: '',
  context: scanReportContextFor(),
);

void main() {
  group('fixture', () {
    test('main fixture and schema are present with six cases', () {
      expect(File(_fixturePath).existsSync(), isTrue);
      expect(_cases(), hasLength(6));
      final defs =
          (jsonDecode(File(_schemaPath).readAsStringSync()) as Map)[r'$defs']
              as Map;
      final properties =
          (defs['scannerDiagnostics'] as Map)['properties'] as Map;
      // decoder의 선택 키 = schema `scannerDiagnostics`의 비필수 키.
      expect(
        properties.keys.toSet().difference(ScannerDiagnostics.wireKeys),
        ScannerDiagnostics.optionalWireKeys,
      );
      List<String> enumOf(Map schema) =>
          (schema['enum'] as List).cast<String>();
      final observations = defs['recognitionObservations'] as Map;
      final attempt =
          ((observations['properties'] as Map)['attempts'] as Map)['items']
              as Map;
      final roi =
          (((attempt['properties'] as Map)['rois'] as Map)['items']
                  as Map)['properties']
              as Map;
      expect(
        enumOf(roi['name'] as Map),
        ScannerRecognitionRoiName.values.map((item) => item.wireName),
      );
      expect(
        enumOf(((roi['unavailable_reason'] as Map)['anyOf'] as List)[1] as Map),
        ScannerRecognitionRoiReason.values.map((item) => item.wireName),
      );
      final failure = (defs['recognitionFailure'] as Map)['properties'] as Map;
      expect(
        enumOf(failure['stage'] as Map),
        ScannerRecognitionStage.values.map((item) => item.wireName),
      );
      expect(
        enumOf(failure['error_kind'] as Map),
        ScannerRecognitionErrorKind.values.map((item) => item.wireName),
      );
      expect(
        enumOf(failure['error_code'] as Map),
        ScannerRecognitionErrorCode.values.map((item) => item.wireName),
      );
      expect(
        (observations['properties'] as Map)['attempts']['maxItems'],
        scannerRecognitionMaxAttempts,
      );
    });

    for (final (index, wire) in _cases().indexed) {
      test('case $index decodes with the fixture values', () {
        final diagnostics = ScannerDiagnostics.fromWire(wire);
        expect(diagnostics.dpi, wire['dpi']);
        expect(diagnostics.readiness, isNull);
        expect(diagnostics.termination, isNull);
        expect(diagnostics.inputFailure, isNull);
        final expected = _observations(wire);
        final observations = diagnostics.recognitionObservations!;
        expect(observations.generation, expected['generation']);
        expect(observations.discardedCount, expected['discarded_count']);
        final rows = (expected['attempts'] as List).cast<Map>();
        expect(observations.attempts, hasLength(rows.length));
        for (final (i, attempt) in observations.attempts.indexed) {
          final row = rows[i];
          expect(attempt.generation, row['generation']);
          expect(attempt.visitIndex, row['visit_index']);
          expect(attempt.completedVisits, row['completed_visits']);
          expect(attempt.stage.wireName, row['stage']);
          expect(attempt.attempt, row['attempt']);
          expect(attempt.studentId, row['student_id']);
          // 관측 기록은 받은 그대로(바꿀 수 없는 사본).
          expect(attempt.identity, row['identity']);
          expect(attempt.weapon, row['weapon']);
          expect(attempt.bond, row['bond']);
          final rois = (row['rois'] as List).cast<Map>();
          expect(attempt.rois, hasLength(rois.length));
          for (final (j, roi) in attempt.rois.indexed) {
            expect(roi.name.wireName, rois[j]['name']);
            expect(roi.cropAvailable, rois[j]['crop_available']);
            expect(
              roi.unavailableReason?.wireName,
              rois[j]['unavailable_reason'],
            );
            expect(roi.sha256, rois[j]['sha256']);
            expect(roi.bytes, rois[j]['bytes']);
          }
        }
        final failure = wire['recognition_failure'] as Map?;
        if (failure == null) {
          expect(diagnostics.recognitionFailure, isNull);
        } else {
          final decoded = diagnostics.recognitionFailure!;
          expect(decoded.generation, failure['generation']);
          expect(decoded.visitIndex, failure['visit_index']);
          expect(decoded.completedVisits, failure['completed_visits']);
          expect(decoded.stage.wireName, failure['stage']);
          expect(decoded.attempt, failure['attempt']);
          expect(decoded.studentId, failure['student_id']);
          expect(decoded.errorKind.wireName, failure['error_kind']);
          expect(decoded.errorCode.wireName, failure['error_code']);
        }
        // fixture는 이미지 없는 관측이다(not_captured).
        expect(observations.includedImages, 0);
        expect(observations.omittedReasons, {
          ScannerRecognitionRoiReason.notCaptured: 11 * rows.length,
        });
      });
    }

    test('the cases cover bond 36 / 49 / 50 / null / independent conflict', () {
      final bonds = [
        for (final index in const [0, 1, 2, 3, 5])
          ScannerDiagnostics.fromWire(
            _cases()[index],
          ).recognitionObservations!.attempts.single.bond!,
      ];
      // 값은 관측 후보로만 보관한다 — 정답으로 쓰지 않는다.
      expect(bonds.map((bond) => (bond['result'] as Map)['value']), [
        36,
        49,
        50,
        null,
        null,
      ]);
      expect(bonds.map((bond) => bond['conflict']), [
        false,
        false,
        false,
        false,
        true,
      ]);
      expect(bonds.last['independent_rank'], 36);
      expect(
        ((bonds.last['layouts'] as List).single as Map)['sample_kind'],
        'user_confirmed',
      );
    });

    test('observed maps are read-only copies', () {
      final attempt = ScannerDiagnostics.fromWire(
        _cases().first,
      ).recognitionObservations!.attempts.single;
      expect(() => attempt.bond!['conflict'] = true, throwsUnsupportedError);
      expect(
        () => (attempt.bond!['layouts'] as List).clear(),
        throwsUnsupportedError,
      );
      expect(() => attempt.rois.clear(), throwsUnsupportedError);
    });
  });

  group('last failed attempt without a candidate', () {
    test('keeps the exact generation and no earlier student', () {
      final diagnostics = ScannerDiagnostics.fromWire(_cases()[4]);
      final observations = diagnostics.recognitionObservations!;
      final failure = diagnostics.recognitionFailure!;
      expect(observations.generation, 2);
      expect(failure.generation, 2);
      expect(observations.attempts.last.visitIndex, 3);
      expect(observations.attempts.last.studentId, isNull);
      expect(failure.visitIndex, 3);
      expect(failure.completedVisits, 2);
      expect(failure.studentId, isNull);
      expect(failure.stage, ScannerRecognitionStage.identity);
      expect(failure.errorKind, ScannerRecognitionErrorKind.value);
      expect(failure.errorCode, ScannerRecognitionErrorCode.matcherFailed);
      expect(diagnostics.recognitionMatches(_session2), isTrue);
      expect(
        diagnostics.recognitionMatches(
          const ScannerSession(
            id: 's1',
            generation: 1,
            kind: ScannerKind.student,
          ),
        ),
        isFalse,
      );
    });

    test(
      'a failure after earlier students stays null, not the previous id',
      () {
        final wire = _copy(_cases()[4]);
        _attempt(wire)['student_id'] = 'hina_dress';
        _attempt(wire, 1)['student_id'] = 'himari';
        final diagnostics = ScannerDiagnostics.fromWire(wire);
        expect(
          diagnostics.recognitionObservations!.attempts.map((a) => a.studentId),
          ['hina_dress', 'himari', null],
        );
        expect(diagnostics.recognitionFailure!.studentId, isNull);
      },
    );

    test('a failure may count the failed screen as completed', () {
      final wire = _copy(_cases()[4]);
      (wire['recognition_failure'] as Map)['completed_visits'] = 3;
      expect(
        ScannerDiagnostics.fromWire(wire).recognitionFailure!.completedVisits,
        3,
      );
    });

    test('a failure without observations follows the schema', () {
      final wire = _copy(_cases()[4])..remove('recognition_observations');
      final diagnostics = ScannerDiagnostics.fromWire(wire);
      expect(diagnostics.recognitionObservations, isNull);
      expect(diagnostics.recognitionFailure!.generation, 2);
    });
  });

  group('strict rejection', () {
    final mutations = <String, void Function(Map<String, dynamic>)>{
      'unknown diagnostics key': (d) => d['recognition_extra'] = 1,
      'unknown observations key': (d) => _observations(d)['note'] = 'x',
      'missing observations key': (d) =>
          _observations(d).remove('discarded_count'),
      'unknown attempt key': (d) => _attempt(d)['details'] = <String, Object>{},
      'missing attempt key': (d) => _attempt(d).remove('rois'),
      'unknown roi key': (d) => _roi(d)['path'] = 'roi/0000.png',
      'unknown failure key': (d) =>
          (d['recognition_failure'] as Map)['message'] = 'x',
      'unknown bond key': (d) => (_attempt(d)['bond'] as Map)['note'] = 'x',
      'unknown bond layout key': (d) =>
          (((_attempt(d)['bond'] as Map)['layouts'] as List)[0] as Map)['x'] =
              1,
      'unknown bond result key': (d) =>
          ((_attempt(d)['bond'] as Map)['result'] as Map)['details'] = 1,
      'unknown identity key': (d) => _attempt(d)['identity'] = {
        'candidates': <Object>[],
        'score': null,
        'margin': null,
        'source': 'unknown',
        'scope': 'full',
        'basic_verified': false,
        'title': 'x',
      },
      'observations version 2': (d) => _observations(d)['version'] = 2,
      'attempt version as bool': (d) => _attempt(d)['version'] = true,
      'failure version 2': (d) =>
          (d['recognition_failure'] as Map)['version'] = 2,
      'unknown stage': (d) => _attempt(d)['stage'] = 'ocr',
      'unknown failure stage': (d) =>
          (d['recognition_failure'] as Map)['stage'] = 'Identity',
      'unknown error kind': (d) =>
          (d['recognition_failure'] as Map)['error_kind'] = 'os',
      'unknown error code': (d) =>
          (d['recognition_failure'] as Map)['error_code'] = 'Traceback',
      'unknown roi name': (d) => _roi(d)['name'] = 'nameplate',
      'unknown unavailable reason': (d) =>
          _roi(d)['unavailable_reason'] = 'too_big',
      'unknown bond sample kind': (d) =>
          (((_attempt(d)['bond'] as Map)['layouts'] as List)[0]
                  as Map)['sample_kind'] =
              'learned',
      'unknown bond result source': (d) =>
          ((_attempt(d)['bond'] as Map)['result'] as Map)['source'] = 'ocr',
      'unknown bond result status': (d) =>
          ((_attempt(d)['bond'] as Map)['result'] as Map)['status'] = 'fine',
      'uppercase student id': (d) => _attempt(d)['student_id'] = 'Nagisa',
      'student id with a path': (d) =>
          _attempt(d)['student_id'] = r'C:\Users\x',
      'student form #0': (d) => _attempt(d)['student_id'] = 'mika#0',
      'student id over 128': (d) => _attempt(d)['student_id'] = 'a' * 129,
      'failure student id as int': (d) =>
          (d['recognition_failure'] as Map)['student_id'] = 1,
      'unknown identity candidate id': (d) => _attempt(d)['identity'] = {
        'candidates': [
          {'student_id': 'Aris', 'score': 0.9},
        ],
        'score': 0.9,
        'margin': 0.1,
        'source': 'student_texture_template',
        'scope': 'full',
        'basic_verified': true,
      },
      '33 attempts': (d) {
        final rows = _observations(d)['attempts'] as List;
        final base = rows.first as Map<String, dynamic>;
        rows
          ..clear()
          ..addAll([
            for (var i = 1; i <= 33; i += 1)
              {..._copy(base), 'visit_index': i, 'completed_visits': i - 1},
          ]);
      },
      '12 rois': (d) => (_attempt(d)['rois'] as List).add(_roi(d)),
      '3 identity candidates': (d) => _attempt(d)['identity'] = {
        'candidates': [
          for (var i = 0; i < 3; i += 1) {'student_id': 'aris', 'score': 0.5},
        ],
        'score': null,
        'margin': null,
        'source': 'unknown',
        'scope': 'full',
        'basic_verified': false,
      },
      '4 bond layouts': (d) {
        final layouts = (_attempt(d)['bond'] as Map)['layouts'] as List;
        layouts.addAll([layouts.first, layouts.first, layouts.first]);
      },
      '4 bond digits': (d) =>
          (((_attempt(d)['bond'] as Map)['layouts'] as List)[0]
              as Map)['digits'] = [
            for (var i = 0; i < 4; i += 1)
              {'value': 1, 'score': 0.5, 'margin': 0.1},
          ],
      'source_size of three': (d) {
        _roi(d)['source_size'] = [1280, 720, 1];
      },
      'source_size of one': (d) => _roi(d)['source_size'] = [1280],
      'attempt generation mismatch': (d) => _attempt(d)['generation'] = 3,
      'failure generation mismatch': (d) =>
          (d['recognition_failure'] as Map)['generation'] = 1,
      'generation zero': (d) {
        _observations(d)['generation'] = 0;
        for (final row in _observations(d)['attempts'] as List) {
          (row as Map)['generation'] = 0;
        }
      },
      'generation as double': (d) => _observations(d)['generation'] = 2.0,
      'duplicate attempt': (d) => _attempt(d, 1)['visit_index'] = 1,
      'duplicate roi name': (d) => _roi(d, 1)['name'] = _roi(d)['name'],
      'completed visits not before the attempt': (d) =>
          _attempt(d)['completed_visits'] = 1,
      'attempt 4': (d) => _attempt(d)['attempt'] = 4,
      'discarded over 1500': (d) => _observations(d)['discarded_count'] = 1501,
      'crop available with a reason': (d) =>
          (_attempt(d)['rois'] as List)[0] = {
            ..._availableRoi('identity_illustration'),
            'unavailable_reason': 'consent_off',
          },
      'crop available without sha': (d) => (_attempt(d)['rois'] as List)[0] = {
        ..._availableRoi('identity_illustration'),
        'sha256': null,
      },
      'crop available without source size': (d) =>
          (_attempt(d)['rois'] as List)[0] = {
            ..._availableRoi('identity_illustration'),
            'source_size': null,
          },
      'crop missing with bytes': (d) => _roi(d)['bytes'] = 10,
      'crop missing with size': (d) => _roi(d)['size'] = [1, 1],
      'crop missing without a reason': (d) =>
          _roi(d)['unavailable_reason'] = null,
      'crop_available as int': (d) => _roi(d)['crop_available'] = 0,
      'png over 512 KiB': (d) => (_attempt(d)['rois'] as List)[0] = {
        ..._availableRoi('identity_illustration'),
        'bytes': scannerRecognitionRoiMaxBytes + 1,
      },
      'png over 512 px': (d) => (_attempt(d)['rois'] as List)[0] = {
        ..._availableRoi('identity_illustration'),
        'size': [513, 10],
      },
      'uppercase sha': (d) => (_attempt(d)['rois'] as List)[0] = {
        ..._availableRoi('identity_illustration'),
        'sha256': 'A' * 64,
      },
      'spec_version 2': (d) => _roi(d)['spec_version'] = 2,
    };
    for (final MapEntry(key: name, value: mutate) in mutations.entries) {
      test(name, () {
        final wire = _copy(_cases()[4]);
        // bond가 있는 시도로 바꿔 bond 변형도 같은 바탕에서 본다.
        _attempt(wire)['bond'] = _copy({
          'x': _attempt(_cases().first)['bond'],
        })['x'];
        expect(ScannerDiagnostics.fromWire(wire), isA<ScannerDiagnostics>());
        mutate(wire);
        expect(() => ScannerDiagnostics.fromWire(wire), throwsFormatException);
      });
    }

    // JSON으로 보낼 수 없는 값(NaN · 무한) · bool 점수는 Map으로 직접 넣는다.
    for (final (name, score) in <(String, Object)>[
      ('NaN score', double.nan),
      ('infinite score', double.infinity),
      ('score above 1', 1.5),
      ('negative score', -0.1),
      ('bool score', true),
      ('string score', '0.5'),
    ]) {
      test('$name in bond, identity and weapon', () {
        for (final place in ['bond', 'heart', 'identity', 'slot', 'weapon']) {
          final wire = _copy(_cases().first);
          final attempt = _attempt(wire);
          switch (place) {
            case 'bond':
              ((attempt['bond'] as Map)['layouts'] as List)[0]['score'] = score;
            case 'heart':
              (attempt['bond'] as Map)['heart_ratio'] = score;
            case 'identity':
              attempt['identity'] = {
                'candidates': [
                  {'student_id': 'aris', 'score': score},
                ],
                'score': null,
                'margin': null,
                'source': 'unknown',
                'scope': 'full',
                'basic_verified': false,
              };
            case 'slot':
              attempt['weapon'] = _weapon(
                slots: [
                  {'occupancy': score, 'similarity': 0.5},
                ],
              );
            case 'weapon':
              attempt['weapon'] = _weapon(confidence: score);
          }
          expect(
            () => ScannerDiagnostics.fromWire(wire),
            throwsFormatException,
            reason: place,
          );
        }
      });
    }

    test('a valid weapon observation is accepted', () {
      final wire = _copy(_cases().first);
      _attempt(wire)['weapon'] = _weapon(
        slots: [
          for (var i = 0; i < 4; i += 1) {'occupancy': 1, 'similarity': 0.25},
        ],
      );
      final weapon = ScannerDiagnostics.fromWire(
        wire,
      ).recognitionObservations!.attempts.single.weapon!;
      expect(weapon['state'], 'weapon_equipped');
      expect((weapon['slots'] as List), hasLength(4));
    });

    test('weapon bool-as-int and over-limit fields are refused', () {
      for (final change in <void Function(Map<String, dynamic>)>[
        (w) => w['detail_needed'] = 1,
        (w) => w['detail_attempts'] = 4,
        (w) => w['detail_attempts'] = true,
        (w) => w['student_star'] = 6,
        (w) => w['state'] = 'weapon_broken',
        (w) => w['restore'] = 'home',
        (w) => w['detail_result'] = 'ok',
        (w) => (w['level'] as Map)['value'] = 101,
        (w) => w['slots'] = [
          for (var i = 0; i < 5; i += 1) {'occupancy': 1, 'similarity': 1},
        ],
      ]) {
        final wire = _copy(_cases().first);
        final weapon = _weapon();
        change(weapon);
        _attempt(wire)['weapon'] = weapon;
        expect(() => ScannerDiagnostics.fromWire(wire), throwsFormatException);
      }
    });
  });

  group('legacy responses', () {
    final legacy = <String, dynamic>{
      'version': 1,
      'readiness': ScannerReadinessDiagnostic.ready().toWire(),
      'termination': null,
      'dpi': 144,
      'input_failure': {
        'version': 1,
        'action': 'click',
        'stage': 'focus',
        'target_class': 'unity',
        'foreground': null,
        'hit': null,
      },
    };

    test('diagnostics without the two fields read the same as before', () {
      for (final wire in [
        legacy,
        {...legacy}..remove('input_failure'),
      ]) {
        final diagnostics = ScannerDiagnostics.fromWire(wire);
        expect(diagnostics.recognitionObservations, isNull);
        expect(diagnostics.recognitionFailure, isNull);
        expect(diagnostics.dpi, 144);
        expect(
          diagnostics.readiness!.state,
          ScannerReadinessDiagnosticState.ready,
        );
        expect(
          diagnostics.inputFailure != null,
          wire.containsKey('input_failure'),
        );
        expect(diagnostics.recognitionMatches(_session2), isTrue);
      }
    });

    test('a summary without diagnostics keeps its ten keys', () {
      final summary = ScannerReportSummary.fromWire(_summaryWire());
      expect(summary.diagnostics, isNull);
      expect(isValidScannerReportSummaryWire(_summaryWire()), isTrue);
    });

    test('an old export (no recognition fields) decodes as before', () {
      final export = ScannerReportExport.fromWire(_exportWire(zip: _zip));
      expect(export.zip, _zip);
      expect(export.recognitionReplay, isFalse);
      expect(export.diagnosticImagesIncluded, 0);
      export.checkRequest(_request(includeImages: false));
      final replay = ScannerReportExport.fromWire(
        _exportWire(zip: _zip, images: 2, replay: true),
      );
      expect(replay.imagesIncluded, 2);
      replay.checkRequest(_request());
    });
  });

  group('request context', () {
    test('the client never sends the recognition fields back', () {
      final wire = _request().toWire();
      final context = wire['context'] as Map;
      expect(context['scanner_diagnostics'], {'readiness': null});
      final encoded = jsonEncode(wire);
      expect(encoded, isNot(contains('recognition')));
      expect((context['scanner_diagnostics'] as Map).keys, ['readiness']);
    });

    test(
      'the default report context carries scanner_diagnostics (user decision 1)',
      () {
        expect(scanReportContextFor().scannerDiagnostics, isNotNull);
        expect(scanReportContextFor().toWire().keys, hasLength(7));
        final readiness = ScannerReadinessDiagnostic.ready();
        expect(
          scanReportContextFor(
            scannerDiagnostics: ScannerReportClientDiagnostics(
              readiness: readiness,
            ),
          ).toWire()['scanner_diagnostics'],
          {'readiness': readiness.toWire()},
        );
        // '진단 없이 다시 만들기'는 지금처럼 6키로 돌아간다.
        expect(
          scanReportContextFor().withoutScannerDiagnostics().toWire().keys,
          hasLength(6),
        );
      },
    );
  });

  group('export DTO', () {
    test('diagnostic-only ROI images count as images without replay', () {
      final diagnostics = _withRois([
        _availableRoi('identity_illustration'),
        _availableRoi('weapon_state'),
      ]);
      // 시도 3개 × 2칸.
      final export = ScannerReportExport.fromWire(
        _exportWire(zip: _zip, diagnostics: diagnostics, images: 6),
      );
      expect(export.diagnosticImagesIncluded, 6);
      expect(export.recognitionReplay, isFalse);
      export.checkRequest(_request());
      // 재생 그림이 하나 더 있으면 replay true.
      final replay = ScannerReportExport.fromWire(
        _exportWire(
          zip: _zip,
          diagnostics: diagnostics,
          images: 7,
          replay: true,
        ),
      );
      expect(replay.diagnosticImagesIncluded, 6);
    });

    test('image counts that disagree with the ROI rows are refused', () {
      final diagnostics = _withRois([_availableRoi('identity_illustration')]);
      for (final (images, replay) in [(2, false), (4, false), (3, true)]) {
        expect(
          () => ScannerReportExport.fromWire(
            _exportWire(
              zip: _zip,
              diagnostics: diagnostics,
              images: images,
              replay: replay,
            ),
          ),
          throwsFormatException,
          reason: '$images $replay',
        );
      }
    });

    test('consent off allows no PNG at all', () {
      final consentOff = ScannerReportExport.fromWire(
        _exportWire(
          zip: _zip,
          diagnostics: _withRois([
            {
              ..._roi(_cases()[4]),
              'unavailable_reason': 'consent_off',
              'source_size': [1280, 720],
            },
          ]),
        ),
      );
      consentOff.checkRequest(_request(includeImages: false));
      expect(
        consentOff.summary.diagnostics!.recognitionObservations!.omittedReasons,
        {ScannerRecognitionRoiReason.consentOff: 3},
      );
      final withImages = ScannerReportExport.fromWire(
        _exportWire(
          zip: _zip,
          diagnostics: _withRois([_availableRoi('bond_heart')]),
          images: 3,
        ),
      );
      expect(
        () => withImages.checkRequest(_request(includeImages: false)),
        throwsFormatException,
      );
      final replay = ScannerReportExport.fromWire(
        _exportWire(zip: _zip, images: 1, replay: true),
      );
      expect(
        () => replay.checkRequest(_request(includeImages: false)),
        throwsFormatException,
      );
    });

    test('a different session generation is refused', () {
      final export = ScannerReportExport.fromWire(
        _exportWire(zip: _zip, diagnostics: _copy(_cases()[4])),
      );
      export.checkRequest(_request());
      expect(
        () => export.checkRequest(
          _request(
            session: const ScannerSession(
              id: 's1',
              generation: 3,
              kind: ScannerKind.student,
            ),
          ),
        ),
        throwsFormatException,
      );
    });
  });

  group('protocol client', () {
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

    test(
      'summary with recognition diagnostics of the same generation',
      () async {
        final future = scanner.scannerReportSummary(_session2);
        await Future<void>.delayed(Duration.zero);
        expect(last()['payload'], {
          'session_id': 's1',
          'generation': 2,
          'include_diagnostics': true,
        });
        process.respond(last(), _summaryWire(diagnostics: _cases()[4]));
        final summary = await future;
        expect(summary.diagnostics!.recognitionFailure!.visitIndex, 3);
        expect(summary.diagnostics!.recognitionObservations!.generation, 2);
      },
    );

    test(
      'summary recognition of another generation fails that request',
      () async {
        final future = scanner.scannerReportSummary(
          const ScannerSession(
            id: 's1',
            generation: 1,
            kind: ScannerKind.student,
          ),
        );
        await Future<void>.delayed(Duration.zero);
        process.respond(last(), _summaryWire(diagnostics: _cases()[4]));
        await expectLater(future, throwsFormatException);
        expect(transport.connection.value, BackendConnection.connected);
      },
    );

    test('an invalid recognition shape is a protocol error', () async {
      final wire = _copy(_cases()[4]);
      _attempt(wire)['note'] = 'x';
      final future = scanner.scannerReportSummary(_session2);
      await Future<void>.delayed(Duration.zero);
      process.respond(last(), _summaryWire(diagnostics: wire));
      await expectLater(future, throwsA(isA<BackendProtocolException>()));
    });

    test('export sends no recognition fields and checks consent', () async {
      final future = scanner.exportScannerReport(
        _request(includeImages: false),
      );
      await Future<void>.delayed(Duration.zero);
      final payload = last()['payload'] as Map;
      expect(payload['include_images'], isFalse);
      expect((payload['context'] as Map)['scanner_diagnostics'], {
        'readiness': null,
      });
      expect(jsonEncode(payload), isNot(contains('recognition')));
      process.respond(last(), _exportWire(zip: _zip, images: 1, replay: true));
      await expectLater(future, throwsFormatException);
      expect(transport.connection.value, BackendConnection.connected);
    });

    test(
      'export with consented ROI images round trips the ZIP bytes',
      () async {
        final png = _png;
        final diagnostics = _withRois([_availableRoi('identity_illustration')]);
        final zip = mockStoredZip({
          'diagnostic.json': utf8.encode(
            jsonEncode({'scanner_diagnostics': diagnostics}),
          ),
          'roi/0000.png': png,
          'roi/0001.png': png,
          'roi/0002.png': png,
        });
        final future = scanner.exportScannerReport(_request());
        await Future<void>.delayed(Duration.zero);
        process.respond(
          last(),
          _exportWire(zip: zip, diagnostics: diagnostics, images: 3),
        );
        final export = await future;
        expect(export.zip, zip);
        expect(export.diagnosticImagesIncluded, 3);
        expect(export.recognitionReplay, isFalse);
      },
    );
  });
}

Map<String, dynamic> _weapon({
  Object? confidence = 0.9,
  List<Map<String, Object?>> slots = const [],
}) => {
  'student_star': 5,
  'state': 'weapon_equipped',
  'status': 'ok',
  'source': 'basic_weapon_state_template',
  'confidence': confidence,
  'slots': slots,
  'detail_needed': false,
  'detail_opened': false,
  'detail_attempts': 0,
  'detail_result': 'not_needed',
  'restore': 'not_attempted',
  'level': {
    'value': 60,
    'status': 'ok',
    'source': 'weapon_menu_level_template',
    'confidence': 0.8,
  },
  'star': null,
};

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
