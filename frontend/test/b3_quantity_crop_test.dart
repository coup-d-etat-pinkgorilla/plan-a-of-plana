// B-3①(R-32, XB 확정 2026-11-25) 식별된 줄의 수량 조각 그림 `scanner.review.quantity_crop`.
// - 엄격 해석기: 정상 · 상한(65,536바이트 · 512×128) 초과 · 어긋난 candidate_id/revision/observed_slot · 꼴 어긋남.
// - 프로토콜: 요청 5키, 오류 6종은 코드별 짧은 문구(원문 코드 없음), 꼴 위반은 프로토콜 오류 · 계약 밖 코드는 일반 문구(R-99), 응답 대조
//   실패는 그 요청만 실패.
// - 화면: 검사기 `자동 판독` 줄 옆에 고른 식별된 칸만 지연 요청(불러오는 중 · 그림 · 오류 · 그림 없음), 어긋난 응답은
//   버림, revision이 바뀌면 이전 응답을 쓰지 않음, 미관측 줄은 요청하지 않음, 요청 함수가 없으면 자리 없음.
// - Mock: 합성 단색 PNG로 답하고 계약 오류 코드로 거절.
// 그림은 모두 합성 PNG(게임 그림 아님)이고 후보 · 수량은 합성 값이다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/backend_process.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/item_review/scan_item_review_board.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/scan_item_review_board_fixture.dart';

List<int> _u32(int value) => [
  (value >> 24) & 0xff,
  (value >> 16) & 0xff,
  (value >> 8) & 0xff,
  value & 0xff,
];

/// PNG 서명 + IHDR(크기만 의미 있음, CRC 0) + [length]까지 0 채움. 해석기는 서명 · IHDR 크기만 본다.
Uint8List _png(int width, int height, {int length = 0}) {
  final bytes = <int>[
    137, 80, 78, 71, 13, 10, 26, 10, //
    ..._u32(13), ...'IHDR'.codeUnits, ..._u32(width), ..._u32(height),
    8, 2, 0, 0, 0, ..._u32(0),
  ];
  if (length > bytes.length) {
    bytes.addAll(List.filled(length - bytes.length, 0));
  }
  return Uint8List.fromList(bytes);
}

Map<String, dynamic> _wire({
  String id = 'c1',
  int revision = 2,
  int slot = 3,
  int width = 96,
  int height = 24,
  String? png,
}) => {
  'candidate_id': id,
  'candidate_revision': revision,
  'observed_slot': slot,
  'resolution': {'width': width, 'height': height},
  'crop_png_base64': png ?? base64Encode(_png(width, height)),
};

ScannerQuantityCrop _decode(Map<String, dynamic> wire) =>
    ScannerQuantityCrop.fromWire(
      wire,
      candidateId: 'c1',
      candidateRevision: 2,
      observedSlot: 3,
    );

/// [candidate]의 [slot] 조각(합성 PNG 96×24).
ScannerQuantityCrop _crop(ScannerCandidate candidate, int slot) =>
    ScannerQuantityCrop.fromWire(
      {
        'candidate_id': candidate.id,
        'candidate_revision': candidate.revision,
        'observed_slot': slot,
        'resolution': {'width': 96, 'height': 24},
        'crop_png_base64': mockQuantityCropPngBase64,
      },
      candidateId: candidate.id,
      candidateRevision: candidate.revision,
      observedSlot: slot,
    );

const _session = ScannerSession(
  id: 's1',
  generation: 1,
  kind: ScannerKind.inventory,
);

ScannerCandidate _protocolCandidate({int revision = 2}) => ScannerCandidate(
  id: 'c1',
  sessionId: 's1',
  generation: 1,
  revision: revision,
  kind: ScannerKind.inventory,
  payload: const {
    'version': 1,
    'entries': [
      {
        'key': 'Item_Icon_SkillBook_Abydos_0',
        'quantity': '7',
        'observed_slot': 3,
      },
    ],
  },
  evidence: const [],
  reviewRequired: true,
  approved: false,
);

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

  Map<String, dynamic> get last =>
      jsonDecode(writes.last) as Map<String, dynamic>;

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

  void fail(Map<String, dynamic> request, String code) => respond(request, {
    'error': {'code': code, 'message': 'synthetic $code'},
  });
}

Future<(_FakeProcess, PlanningProtocolClient, ScannerProtocolClient)>
_client() async {
  final process = _FakeProcess();
  final transport = PlanningProtocolClient(() async => process);
  final scanner = ScannerProtocolClient(transport);
  await transport.start();
  return (process, transport, scanner);
}

/// 보드 대역: [kinds]를 바꾸면 보드가 새 후보로 다시 그려진다.
class _Harness extends StatelessWidget {
  const _Harness({required this.kinds, required this.load});

  final ValueNotifier<List<ScanItemReviewKind>> kinds;
  final Future<ScannerQuantityCrop> Function(ScannerCandidate, int)? load;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: BAPlannerTheme.dark(),
    home: Scaffold(
      body: Column(
        children: [
          const SizedBox(height: 184),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: kinds,
              builder: (context, value, _) => ScanItemReviewBoard(
                kinds: value,
                currentInventory: scanItemFixtureInventory(),
                catalog: scanItemFixtureCatalog(),
                repositoryRevision: scanItemFixtureRevision,
                actions: FakeScanItemReviewActions(),
                onLoadQuantityCrop: load,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// 가짜 요청 함수: 부른 (후보 id, revision, slot)을 적고 시험이 [Completer]로 답한다.
class _Loader {
  final List<(String, int, int)> calls = [];
  final Map<(String, int, int), Completer<ScannerQuantityCrop>> pending = {};

  Future<ScannerQuantityCrop> call(ScannerCandidate candidate, int slot) {
    final key = (candidate.id, candidate.revision, slot);
    calls.add(key);
    return (pending[key] = Completer()).future;
  }
}

Future<ValueNotifier<List<ScanItemReviewKind>>> _pump(
  WidgetTester tester, {
  List<ScanItemReviewKind>? kinds,
  Future<ScannerQuantityCrop> Function(ScannerCandidate, int)? load,
}) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final notifier = ValueNotifier(kinds ?? scanItemFixtureKinds());
  addTearDown(notifier.dispose);
  await tester.pumpWidget(_Harness(kinds: notifier, load: load));
  await tester.pump();
  return notifier;
}

Finder _key(String value) => find.byKey(ValueKey(value));

/// 완료가 microtask로 FutureBuilder에 닿은 뒤 그린다(pump 한 번은 완료 전 프레임만 그린다).
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

String _cell(ScannerCandidate candidate, String key) =>
    'scan-item-cell-${scanItemFixtureCellId(candidate, key)}';

String _text(WidgetTester tester, String key) =>
    (tester.widget(_key(key)) as Text).data ?? '';

ScannerCandidate _revised(ScannerCandidate candidate, int revision) =>
    ScannerCandidate(
      id: candidate.id,
      sessionId: candidate.sessionId,
      generation: candidate.generation,
      revision: revision,
      kind: candidate.kind,
      payload: candidate.payload,
      evidence: candidate.evidence,
      reviewRequired: candidate.reviewRequired,
      approved: candidate.approved,
    );

void main() {
  final millennium = scanItemFixtureTechKey('Millennium', 4); // slot 0(기본 선택)
  final gehenna = scanItemFixtureTechKey('Gehenna', 4); // slot 1

  group('엄격 해석기', () {
    test('정상: 요청과 같은 후보 · revision · 칸, PNG 크기 = resolution', () {
      final crop = _decode(_wire());
      expect(
        (crop.candidateId, crop.candidateRevision, crop.observedSlot),
        ('c1', 2, 3),
      );
      expect((crop.width, crop.height), (96, 24));
      expect(crop.png, _png(96, 24));
      // Mock 합성 PNG는 실제 PNG(96×24, 상한 안)다.
      final mock = base64Decode(mockQuantityCropPngBase64);
      expect(scannerPngSize(mock), (96, 24));
      expect(mock.length, lessThanOrEqualTo(scannerQuantityCropMaxBytes));
    });

    test('상한: 512×128 · 65,536바이트까지 받고 넘으면 거절', () {
      expect(_decode(_wire(width: 512, height: 128)).width, 512);
      expect(
        _decode(
          _wire(png: base64Encode(_png(96, 24, length: 65536))),
        ).png.length,
        65536,
      );
      for (final wire in [
        _wire(width: 513, height: 128),
        _wire(width: 512, height: 129),
        _wire(width: 0, height: 24),
        _wire(png: base64Encode(_png(96, 24, length: 65537))),
      ]) {
        expect(() => _decode(wire), throwsFormatException);
      }
    });

    test('어긋난 candidate_id · candidate_revision · observed_slot은 거절', () {
      for (final wire in [
        _wire(id: 'c2'),
        _wire(revision: 1),
        _wire(revision: 3),
        _wire(slot: 4),
      ]) {
        expect(() => _decode(wire), throwsFormatException);
      }
    });

    test('꼴 어긋남(키 · resolution · PNG · base64)은 거절', () {
      final bad = <Map<String, dynamic>>[
        {..._wire(), 'slot': 3},
        {..._wire()}..remove('resolution'),
        {
          ..._wire(),
          'resolution': {'width': 96, 'height': 24, 'scale': 1},
        },
        {
          ..._wire(),
          'resolution': {'width': 96.0, 'height': 24},
        },
        {..._wire(), 'observed_slot': '3'},
        _wire(png: ''),
        _wire(
          png: base64Encode(utf8.encode('not a png at all, just text...!')),
        ),
        _wire(png: base64Encode(_png(95, 24))),
        // 34바이트 → 정규 base64는 `=` 2개로 끝난다. 덧붙임을 뺀 꼴은 정규가 아니다.
        _wire(png: base64Encode(_png(96, 24, length: 34)).replaceAll('=', '')),
        _wire(png: '${base64Encode(_png(96, 24))}\n'),
      ];
      for (final wire in bad) {
        expect(() => _decode(wire), throwsFormatException, reason: '$wire');
      }
    });
  });

  group('프로토콜', () {
    test('요청은 5키, 정상 응답은 조각', () async {
      final (process, transport, scanner) = await _client();
      final future = scanner.scannerQuantityCrop(
        _session,
        _protocolCandidate(),
        3,
      );
      final request = process.last;
      expect(request['method'], 'scanner.review.quantity_crop');
      expect(request['payload'], {
        'session_id': 's1',
        'generation': 1,
        'candidate_id': 'c1',
        'candidate_revision': 2,
        'observed_slot': 3,
      });
      process.respond(request, _wire());
      expect((await future).png, _png(96, 24));
      await transport.dispose();
    });

    test('미관측 줄(observed_slot 없음 · 음수)은 요청하지 않는다', () async {
      final (process, transport, scanner) = await _client();
      final before = process.writes.length;
      expect(
        () => scanner.scannerQuantityCrop(_session, _protocolCandidate(), -1),
        throwsArgumentError,
      );
      expect(process.writes.length, before);
      await transport.dispose();
    });

    test('오류 6종은 코드별 짧은 문구(원문 코드 없음)', () async {
      const codes = [
        'quantity_crop_unavailable',
        'candidate_not_found',
        'candidate_revision_conflict',
        'stale_generation',
        'slot_not_found',
        'quantity_crop_too_large',
      ];
      expect(scannerQuantityCropErrorTexts.keys.toSet(), codes.toSet());
      final texts = <String>{};
      for (final code in codes) {
        final (process, transport, scanner) = await _client();
        final future = scanner.scannerQuantityCrop(
          _session,
          _protocolCandidate(),
          3,
        );
        process.fail(process.last, code);
        final error = await future.then<Object>(
          (_) => fail('expected $code'),
          onError: (Object error) => error,
        );
        expect(error, isA<BackendRemoteException>());
        expect((error as BackendRemoteException).code, code);
        final text = scannerQuantityCropErrorText(error);
        expect(text, scannerQuantityCropErrorTexts[code]);
        expect(text, isNot(contains('_')));
        texts.add(text);
        await transport.dispose();
      }
      expect(texts, hasLength(6));
    });

    // R-99(CM 12-04 00:50): 계약 밖 코드는 끊지 않고 일반 문구다(전에는 프로토콜 오류). 꼴 위반은 그대로 프로토콜 오류.
    test('공통 오류 · 계약 밖 코드는 일반 문구, 꼴 위반은 프로토콜 오류', () async {
      for (final code in [
        ...scannerQuantityCropCommonErrorCodes,
        'unresolved_slot_not_found',
      ]) {
        final (process, transport, scanner) = await _client();
        final future = scanner.scannerQuantityCrop(
          _session,
          _protocolCandidate(),
          3,
        );
        process.fail(process.last, code);
        final error = await future.then<Object>(
          (_) => fail('expected $code'),
          onError: (Object error) => error,
        );
        expect(error, isA<BackendRemoteException>());
        expect(
          scannerQuantityCropErrorText(error),
          scannerQuantityCropFailedText,
        );
        await transport.dispose();
      }
      final violations = <void Function(_FakeProcess)>[
        (process) => process.respond(
          process.last,
          {..._wire()}..remove('observed_slot'),
        ),
        (process) => process.respond(process.last, {..._wire(), 'extra': 1}),
      ];
      for (final violate in violations) {
        final (process, transport, scanner) = await _client();
        final future = scanner.scannerQuantityCrop(
          _session,
          _protocolCandidate(),
          3,
        );
        violate(process);
        await expectLater(future, throwsA(isA<BackendProtocolException>()));
        await transport.dispose();
      }
    });

    test('응답이 요청과 어긋나면 그 요청만 실패한다(연결 유지)', () async {
      final (process, transport, scanner) = await _client();
      for (final wire in [
        _wire(slot: 4),
        _wire(revision: 1),
        _wire(id: 'c9'),
        _wire(width: 600, png: base64Encode(_png(600, 24))),
      ]) {
        final future = scanner.scannerQuantityCrop(
          _session,
          _protocolCandidate(),
          3,
        );
        process.respond(process.last, wire);
        await expectLater(future, throwsFormatException);
        expect(
          scannerQuantityCropErrorText(const FormatException('x')),
          '조각을 쓸 수 없음',
        );
      }
      final ok = scanner.scannerQuantityCrop(_session, _protocolCandidate(), 3);
      process.respond(process.last, _wire());
      expect((await ok).observedSlot, 3);
      await transport.dispose();
    });
  });

  group('검사기 조각 자리', () {
    final tech = scanItemFixtureTechCandidate();

    testWidgets('고른 식별된 칸만 지연 요청: 불러오는 중 → 그림, 다시 고르면 다시 보내지 않는다', (
      tester,
    ) async {
      final loader = _Loader();
      await _pump(tester, load: loader.call);
      expect(loader.calls, [('cand-tech', 1, 0)]);
      expect(_key('scan-item-quantity-crop'), findsOneWidget);
      expect(_key('scan-item-quantity-crop-loading'), findsOneWidget);
      // `자동 판독` 줄 안에 있다.
      final readingRow = find.ancestor(
        of: _key('scan-item-inspector-reading'),
        matching: find.byType(Row),
      );
      expect(
        find.descendant(
          of: readingRow.first,
          matching: _key('scan-item-quantity-crop'),
        ),
        findsOneWidget,
      );
      loader.pending[('cand-tech', 1, 0)]!.complete(_crop(tech, 0));
      await _settle(tester);
      expect(_key('scan-item-quantity-crop-image'), findsOneWidget);

      await tester.tap(_key(_cell(tech, gehenna)));
      await tester.pump();
      expect(loader.calls.last, ('cand-tech', 1, 1));
      expect(_key('scan-item-quantity-crop-loading'), findsOneWidget);
      expect(_key('scan-item-quantity-crop-image'), findsNothing);

      await tester.tap(_key(_cell(tech, millennium)));
      await tester.pump();
      await tester.pump();
      expect(loader.calls, hasLength(2));
      expect(_key('scan-item-quantity-crop-image'), findsOneWidget);
      loader.pending[('cand-tech', 1, 1)]!.complete(_crop(tech, 1));
      await tester.pumpAndSettle();
    });

    testWidgets('오류는 코드별 짧은 문구(빗금), 그 밖은 일반 문구', (tester) async {
      final cases = <Object, String>{
        for (final MapEntry(:key, :value)
            in scannerQuantityCropErrorTexts.entries)
          BackendRemoteException(code: key, message: key): value,
        BackendRemoteException(code: 'session_not_found', message: 'x'):
            '조각을 불러오지 못함',
        TimeoutException('x'): '조각을 불러오지 못함',
        const FormatException('x'): '조각을 쓸 수 없음',
      };
      for (final MapEntry(key: error, value: text) in cases.entries) {
        await _pump(tester, load: (_, _) => Future.error(error));
        await tester.pump();
        expect(_text(tester, 'scan-item-quantity-crop-error'), text);
        expect(_key('scan-item-quantity-crop-image'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('R-92: 처음 고른 첫 칸(slot 0)의 요청이 실패하면 잠시 뒤 한 번 다시 보내 그림을 받는다', (
      tester,
    ) async {
      final loader = _Loader();
      await _pump(tester, load: loader.call);
      expect(loader.calls, [('cand-tech', 1, 0)]);
      loader.pending[('cand-tech', 1, 0)]!.completeError(
        StateError('검토 중인 후보가 바뀌었습니다.'),
      );
      await _settle(tester);
      expect(_text(tester, 'scan-item-quantity-crop-error'), '조각을 불러오지 못함');
      // 기다리기 전에는 다시 보내지 않는다.
      await tester.pump(const Duration(milliseconds: 700));
      expect(loader.calls, hasLength(1));
      await tester.pump(const Duration(milliseconds: 200));
      // 다시 보내기는 타이머 뒤 그린 프레임의 microtask다.
      await tester.pump();
      expect(loader.calls, [('cand-tech', 1, 0), ('cand-tech', 1, 0)]);
      loader.pending[('cand-tech', 1, 0)]!.complete(_crop(tech, 0));
      await _settle(tester);
      expect(_key('scan-item-quantity-crop-image'), findsOneWidget);
      // 받은 뒤로는 다시 보내지 않는다(다른 칸을 골랐다 돌아와도).
      await tester.tap(_key(_cell(tech, gehenna)));
      await tester.pump();
      await tester.tap(_key(_cell(tech, millennium)));
      await tester.pump();
      expect(
        loader.calls.where((call) => call == ('cand-tech', 1, 0)),
        hasLength(2),
      );
      loader.pending[('cand-tech', 1, 1)]!.complete(_crop(tech, 1));
      await tester.pumpAndSettle();
    });

    testWidgets('R-92: 다시 보내도 실패하면 멈추고, 그 칸을 다시 고르면 다시 보낸다', (tester) async {
      final loader = _Loader();
      await _pump(tester, load: loader.call);
      for (var attempt = 0; attempt < 2; attempt += 1) {
        loader.pending[('cand-tech', 1, 0)]!.completeError(
          BackendRemoteException(
            code: 'quantity_crop_unavailable',
            message: 'x',
          ),
        );
        await _settle(tester);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
      }
      expect(loader.calls, [('cand-tech', 1, 0), ('cand-tech', 1, 0)]);
      expect(_text(tester, 'scan-item-quantity-crop-error'), '보관된 조각 없음');
      await tester.pump(const Duration(seconds: 5));
      expect(loader.calls, hasLength(2));
      await tester.tap(_key(_cell(tech, gehenna)));
      await tester.pump();
      await tester.tap(_key(_cell(tech, millennium)));
      await tester.pump();
      expect(loader.calls.last, ('cand-tech', 1, 0));
      expect(
        loader.calls.where((call) => call == ('cand-tech', 1, 0)),
        hasLength(3),
      );
      loader.pending[('cand-tech', 1, 0)]!.complete(_crop(tech, 0));
      loader.pending[('cand-tech', 1, 1)]!.complete(_crop(tech, 1));
      await _settle(tester);
      expect(_key('scan-item-quantity-crop-image'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('응답이 요청과 다르면 버린다(다른 칸 · 다른 revision)', (tester) async {
      for (final wrong in [_crop(tech, 5), _crop(_revised(tech, 2), 0)]) {
        await _pump(tester, load: (_, _) async => wrong);
        await tester.pump();
        expect(_key('scan-item-quantity-crop-image'), findsNothing);
        expect(_text(tester, 'scan-item-quantity-crop-error'), '조각을 쓸 수 없음');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('revision이 바뀌면 이전 응답을 쓰지 않고 새로 요청한다', (tester) async {
      final loader = _Loader();
      final kinds = await _pump(tester, load: loader.call);
      expect(loader.calls, [('cand-tech', 1, 0)]);
      final revised = _revised(tech, 2);
      kinds.value = [
        scanItemFixtureKind(
          InventoryScanProfile.techNotes,
          scanItemFixtureTechSession,
          [revised],
        ),
        scanItemFixtureKinds().last,
      ];
      await tester.pump();
      expect(loader.calls, [('cand-tech', 1, 0), ('cand-tech', 2, 0)]);
      // 이전 revision 응답이 늦게 와도 그리지 않는다.
      loader.pending[('cand-tech', 1, 0)]!.complete(_crop(tech, 0));
      await _settle(tester);
      expect(_key('scan-item-quantity-crop-image'), findsNothing);
      expect(_key('scan-item-quantity-crop-loading'), findsOneWidget);
      loader.pending[('cand-tech', 2, 0)]!.complete(_crop(revised, 0));
      await _settle(tester);
      expect(_key('scan-item-quantity-crop-image'), findsOneWidget);
    });

    testWidgets('observed_slot 없는 칸 · 미관측 줄은 요청하지 않는다(그림 없음)', (tester) async {
      final valkyrie = scanItemFixtureTechKey('Valkyrie', 3);
      Map<String, dynamic> entry(String key, int? slot, String? quantity) => {
        'key': key,
        'quantity': quantity,
        'item_id': key,
        'name': null,
        'observed_slot': slot,
        'profile_id': 'tech_notes',
        'inventory_scan_profile': 'tech_notes',
      };
      final candidate = ScannerCandidate(
        id: 'cand-b3',
        sessionId: scanItemFixtureTechSession.id,
        generation: scanItemFixtureTechSession.generation,
        revision: 1,
        kind: ScannerKind.inventory,
        payload: {
          'version': 1,
          'catalog_revision': 'b3-test',
          'entries': [
            entry(millennium, 0, '112'),
            entry(gehenna, null, '140'),
            {
              ...entry(valkyrie, null, null),
              'quantity_kind': 'unseen_saved',
              'recognized_text': '',
              'previous_quantity': '37',
              'thousands_quantity': null,
            },
          ],
        },
        evidence: const [
          ScannerFieldEvidence(
            field: 'scan_coverage',
            status: 'ok',
            source: 'inventory_navigation',
            confidence: 1,
            note: 'profile=tech_notes;terminal=True;ordered=True',
          ),
        ],
        reviewRequired: true,
        approved: false,
      );
      expect(candidate.quantityReviewValid, isTrue);
      final loader = _Loader();
      await _pump(
        tester,
        kinds: [
          scanItemFixtureKind(
            InventoryScanProfile.techNotes,
            scanItemFixtureTechSession,
            [candidate],
          ),
        ],
        load: loader.call,
      );
      await tester.tap(_key(_cell(candidate, gehenna)));
      await tester.pump();
      expect(_key('scan-item-quantity-crop-none'), findsOneWidget);
      expect(_text(tester, 'scan-item-quantity-crop-none'), '조각 그림 없음');
      await tester.tap(_key(_cell(candidate, millennium)));
      await tester.pump();
      // 관측 칸 하나(slot 0)만 요청했고 미관측 줄 · observed_slot 없는 칸은 요청하지 않았다.
      expect(loader.calls.every((call) => call == ('cand-b3', 1, 0)), isTrue);
      expect(loader.calls, isNotEmpty);
      for (final pending in loader.pending.values) {
        if (!pending.isCompleted) pending.complete(_crop(candidate, 0));
      }
      await tester.pumpAndSettle();
    });

    testWidgets('요청 함수가 없으면 조각 자리가 없다', (tester) async {
      await _pump(tester);
      expect(_key('scan-item-inspector-reading'), findsOneWidget);
      expect(_key('scan-item-quantity-crop'), findsNothing);
    });
  });

  // XB 계약 fixture(contracts/fixtures/scanner-review-quantity-crop-v1.json) · schema(scanner-protocol-v1)와 대조.
  // fixture는 정상 요청 · 응답 한 쌍뿐이라 거절 꼴은 그 응답에서 한 칸씩 바꿔 만들고, 오류 코드는 XB 백엔드
  // (`ScannerSessionService.quantity_crop`)가 내는 6종이다.
  group('XB fixture · schema', () {
    final fixture =
        jsonDecode(
              File(
                '../contracts/fixtures/scanner-review-quantity-crop-v1.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final request = fixture['request'] as Map<String, dynamic>;
    final response = fixture['response'] as Map<String, dynamic>;
    final requestPayload = request['payload'] as Map<String, dynamic>;
    final responsePayload = response['payload'] as Map<String, dynamic>;
    const xbErrorCodes = {
      'quantity_crop_unavailable',
      'stale_generation',
      'candidate_not_found',
      'candidate_revision_conflict',
      'slot_not_found',
      'quantity_crop_too_large',
    };
    final session = ScannerSession(
      id: requestPayload['session_id'] as String,
      generation: requestPayload['generation'] as int,
      kind: ScannerKind.inventory,
    );
    final candidate = ScannerCandidate(
      id: requestPayload['candidate_id'] as String,
      sessionId: session.id,
      generation: session.generation,
      revision: requestPayload['candidate_revision'] as int,
      kind: ScannerKind.inventory,
      payload: {
        'version': 1,
        'entries': [
          {
            'key': 'observed',
            'item_id': 'observed',
            'quantity': '7',
            'observed_slot': requestPayload['observed_slot'],
          },
        ],
      },
      evidence: const [],
      reviewRequired: true,
      approved: false,
    );
    final slot = requestPayload['observed_slot'] as int;

    ScannerQuantityCrop decodeXb(Map<String, dynamic> wire) =>
        ScannerQuantityCrop.fromWire(
          wire,
          candidateId: candidate.id,
          candidateRevision: candidate.revision,
          observedSlot: slot,
        );

    Map<String, dynamic> schemaBranch(String side) {
      final schema =
          jsonDecode(
                File(
                  '../contracts/scanner-protocol-v1.schema.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final branches =
          ((schema[r'$defs'][side]['allOf'] as List)[1]['oneOf'] as List)
              .cast<Map<String, dynamic>>();
      return branches.singleWhere(
        (item) =>
            item['properties']['method']['const'] ==
            'scanner.review.quantity_crop',
      )['properties']['payload'];
    }

    test('요청: 같은 입력이면 fixture 요청과 같은 method · payload', () async {
      final (process, transport, scanner) = await _client();
      final future = scanner.scannerQuantityCrop(session, candidate, slot);
      final sent = process.last;
      expect(sent['method'], request['method']);
      expect(sent['type'], request['type']);
      expect(sent['protocol'], request['protocol']);
      expect(sent['payload'], requestPayload);
      process.respond(sent, responsePayload);
      final crop = await future;
      expect((crop.width, crop.height), (95, 33));
      expect(
        crop.png,
        base64Decode(responsePayload['crop_png_base64'] as String),
      );
      await transport.dispose();
    });

    test('수용: fixture 응답(95×33 실제 PNG)', () {
      final crop = decodeXb(responsePayload);
      final resolution = responsePayload['resolution'] as Map;
      expect(
        (crop.width, crop.height),
        (resolution['width'], resolution['height']),
      );
      expect(scannerPngSize(crop.png), (95, 33));
      expect(crop.png.length, lessThanOrEqualTo(scannerQuantityCropMaxBytes));
    });

    test('거절: fixture 응답에서 한 칸씩 어긋난 꼴', () {
      final encoded = responsePayload['crop_png_base64'] as String;
      final bad = <String, Map<String, dynamic>>{
        '다른 candidate_id': {...responsePayload, 'candidate_id': 'other'},
        '다른 candidate_revision': {...responsePayload, 'candidate_revision': 2},
        '다른 observed_slot': {...responsePayload, 'observed_slot': 0},
        '가로 513': {
          ...responsePayload,
          'resolution': {'width': 513, 'height': 33},
        },
        '세로 129': {
          ...responsePayload,
          'resolution': {'width': 95, 'height': 129},
        },
        'resolution이 PNG 크기와 다름': {
          ...responsePayload,
          'resolution': {'width': 96, 'height': 33},
        },
        '모르는 키': {...responsePayload, 'note': ''},
        '빈 그림': {...responsePayload, 'crop_png_base64': ''},
        'base64 maxLength 초과': {
          ...responsePayload,
          'crop_png_base64': 'A' * 87388,
        },
        '정규 base64 아님(줄바꿈)': {
          ...responsePayload,
          'crop_png_base64': '$encoded\n',
        },
      };
      for (final MapEntry(key: name, value: wire) in bad.entries) {
        expect(() => decodeXb(wire), throwsFormatException, reason: name);
      }
    });

    test('schema: 요청 · 응답 키, resolution · base64 상한이 해석기와 같다', () {
      final requestSchema = schemaBranch('request');
      expect((requestSchema['required'] as List).toSet(), {
        'session_id',
        'generation',
        'candidate_id',
        'candidate_revision',
        'observed_slot',
      });
      expect(requestSchema['additionalProperties'], isFalse);
      final responseSchema = schemaBranch('response');
      expect((responseSchema['required'] as List).toSet(), {
        'candidate_id',
        'candidate_revision',
        'observed_slot',
        'resolution',
        'crop_png_base64',
      });
      expect(responseSchema['additionalProperties'], isFalse);
      final properties = responseSchema['properties'] as Map<String, dynamic>;
      final resolution =
          properties['resolution']['properties'] as Map<String, dynamic>;
      expect(resolution['width']['maximum'], scannerQuantityCropMaxWidth);
      expect(resolution['height']['maximum'], scannerQuantityCropMaxHeight);
      expect(properties['resolution']['additionalProperties'], isFalse);
      // 65,536바이트의 정규 base64 길이.
      expect(
        properties['crop_png_base64']['maxLength'],
        (scannerQuantityCropMaxBytes + 2) ~/ 3 * 4,
      );
    });

    test('오류: XB가 내는 6종은 계약 6종과 같고 fixture 요청 봉투로 받는다', () async {
      expect(scannerQuantityCropErrorTexts.keys.toSet(), xbErrorCodes);
      for (final code in xbErrorCodes) {
        final (process, transport, scanner) = await _client();
        final future = scanner.scannerQuantityCrop(session, candidate, slot);
        process.fail(process.last, code);
        final error = await future.then<Object>(
          (_) => fail('expected $code'),
          onError: (Object error) => error,
        );
        expect((error as BackendRemoteException).code, code);
        expect(
          scannerQuantityCropErrorText(error),
          scannerQuantityCropErrorTexts[code],
        );
        await transport.dispose();
      }
    });
  });

  group('Mock', () {
    test('식별된 줄에 합성 PNG로 답하고 계약 오류로 거절한다', () async {
      final service = MockAppService();
      final candidate = _protocolCandidate();
      final crop = await service.scannerQuantityCrop(_session, candidate, 3);
      expect((crop.width, crop.height), (96, 24));
      expect(crop.png, base64Decode(mockQuantityCropPngBase64));
      Future<String> code(Future<ScannerQuantityCrop> request) => request.then(
        (_) => 'ok',
        onError: (Object error) => (error as BackendRemoteException).code,
      );
      expect(
        await code(service.scannerQuantityCrop(_session, candidate, 4)),
        'slot_not_found',
      );
      expect(
        await code(
          service.scannerQuantityCrop(
            const ScannerSession(
              id: 's1',
              generation: 2,
              kind: ScannerKind.inventory,
            ),
            candidate,
            3,
          ),
        ),
        'stale_generation',
      );
      await service.dispose();
    });
  });
}
