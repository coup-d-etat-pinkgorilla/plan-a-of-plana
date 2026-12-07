// R-13 계약 대조: XB F5b 제안(`debug/xb_f5_contract_20261119/` — 화면 그림 세대 준비)의 응답 · 이벤트 6건과 세대 manifest를
// Dart 엄격 DTO로 읽는다. 입력은 `test/fixtures/r13_ui_images.json`(XB 원본을 그대로 옮기고, manifest · PNG는 줄끝 변환이
// 바이트를 바꾸지 못하게 base64로 담았다).
// - 6건은 통과하고 DTO → wire가 원문과 같다. status `ui_images`가 없는 예전 응답은 계약 fixture 시험이 본다.
// - XB 거부 사례(단위 · 프라나 범위 · 이른 이유 · 성공에 이유 · 모르는 키 · 세대/수/revision 꼴 · 경로 5종)와 그 밖 꼴을 거부한다.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/sha256.dart';
import 'package:ba_planner_v7/services/ui_asset_generation.dart';
import 'package:flutter_test/flutter_test.dart';

final _fixture =
    jsonDecode(File('test/fixtures/r13_ui_images.json').readAsStringSync())
        as Map<String, dynamic>;

Map<String, dynamic> _copy(Object? value) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);

Map<String, dynamic> _message(String name) =>
    _copy((_fixture['wire'] as Map<String, dynamic>)[name]);

List<int> _manifest(String name) =>
    base64Decode((_fixture['manifests'] as Map<String, dynamic>)[name]);

List<int> get _mika => base64Decode(
  (_fixture['png']
      as Map<String, dynamic>)['assets/student_portraits/mika.png'],
);

Matcher get _rejects => throwsA(isA<FormatException>());

AssetPrepareStatus _status(Map<String, dynamic> message) =>
    parseAssetPrepareSuccessPayload(
          assetPrepareStatusMethod,
          message['payload'],
        )
        as AssetPrepareStatus;

/// [manifest]를 바꾼 뒤 그 바이트의 SHA를 세대 이름으로 읽는다(원본 SHA 대조는 통과시키고 내용만 본다).
AssetUiManifest _parseEdited(String text) {
  final bytes = utf8.encode(text);
  return AssetUiManifest.parse(bytes, generationSha256: sha256Hex(bytes));
}

void main() {
  test('XB 제안 6건: 모두 통과하고 DTO → wire가 원문과 같다', () {
    final wire = _fixture['wire'] as Map<String, dynamic>;
    expect(wire.keys, [
      'ready',
      'partial',
      'stale',
      'progress',
      'terminal',
      'snapshot',
    ]);
    for (final name in wire.keys) {
      final message = _message(name);
      expect(
        isValidAssetPreparationProtocolMessage(message),
        isTrue,
        reason: name,
      );
      final payload = message['payload'];
      final back = switch (message['type']) {
        'event' => AssetPrepareEvent.fromWire(payload).toWire(),
        _ => switch (parseAssetPrepareSuccessPayload(
          message['method'] as String,
          payload,
        )) {
          final AssetPrepareStatus value => value.toWire(),
          final AssetPrepareJob value => {'job': value.toWire()},
          final other => throw StateError('unexpected $other'),
        },
      };
      expect(back, payload, reason: name);
    }
  });

  test('status ui_images: ready · partial은 세대 · 수, stale은 모두 null', () {
    final ready = _status(_message('ready')).uiImages!;
    expect(ready.state, AssetUiImagesState.ready);
    expect(ready.generationSha256, sha256Hex(_manifest('ready')));
    expect((ready.total, ready.available, ready.failed), (1, 1, 0));
    final partial = _status(_message('partial')).uiImages!;
    expect(partial.state, AssetUiImagesState.partial);
    expect((partial.total, partial.available, partial.failed), (2, 1, 1));
    final stale = _status(_message('stale')).uiImages!;
    expect(stale.state, AssetUiImagesState.stale);
    expect(stale.state.published, isFalse);
    expect([
      stale.generationSha256,
      stale.catalogSha256,
      stale.bundleRevision,
      stale.recipeSha256,
      stale.total,
      stale.available,
      stale.failed,
    ], everyElement(isNull));
    final legacy = _message('ready');
    (legacy['payload'] as Map).remove('ui_images');
    expect(_status(legacy).uiImages, isNull);
    expect(_status(legacy).toWire().containsKey('ui_images'), isFalse);
  });

  test('ui_images 단계는 files, 이유 ui_assets_missing은 complete partial에만', () {
    final progress = AssetPrepareEvent.fromWire(
      _message('progress')['payload'],
    );
    expect(progress.job.stage, AssetPrepareStage.uiImages);
    expect(progress.job.unit, AssetPrepareUnit.files);
    expect(
      AssetPrepareUnit.forStage(
        AssetPrepareStage.uiImages,
        AssetPrepareUnit.bundles,
      ),
      AssetPrepareUnit.files,
    );
    final terminal = AssetPrepareEvent.fromWire(
      _message('terminal')['payload'],
    );
    expect(terminal.job.state, AssetPrepareJobState.partial);
    expect(terminal.job.reasonCodes, [AssetPrepareReasonCode.uiAssetsMissing]);
  });

  group('거부(XB 사례와 그 밖 꼴)', () {
    final cases = <String, (String, void Function(Map<String, dynamic>))>{
      '진행 단위 bundles': ('progress', (p) => p['unit'] = 'bundles'),
      '프라나 범위의 ui_images 단계': ('progress', (p) => p['scope'] = 'plana'),
      '프라나 범위의 ui_assets_missing': (
        'terminal',
        (p) => p
          ..['scope'] = 'plana'
          ..['total'] = 2
          ..['available'] = 2
          ..['created'] = 2
          ..['reused'] = 0,
      ),
      '진행 중 이유(이른 이유)': (
        'progress',
        (p) => p['reason_codes'] = ['ui_assets_missing'],
      ),
      '성공에 이유': ('terminal', (p) => p['state'] = 'succeeded'),
      '실패에 이유': ('terminal', (p) => p['state'] = 'failed'),
      '모르는 이유': ('terminal', (p) => p['reason_codes'] = ['ui_images_missing']),
      '모르는 status 키': ('ready', (p) => p['ui_images']['path'] = 'C:/x'),
      'ready 세대 null': (
        'ready',
        (p) => p['ui_images']['generation_sha256'] = null,
      ),
      'ready 세대 대문자': (
        'ready',
        (p) => p['ui_images']['generation_sha256'] =
            (p['ui_images']['generation_sha256'] as String).toUpperCase(),
      ),
      'total ≠ available + failed': (
        'partial',
        (p) => p['ui_images']['available'] = 2,
      ),
      'bundle_revision 빈 문자열': (
        'ready',
        (p) => p['ui_images']['bundle_revision'] = '',
      ),
      'ready에 failed 1': (
        'ready',
        (p) => p['ui_images']
          ..['failed'] = 1
          ..['total'] = 2,
      ),
      'partial에 failed 0': (
        'partial',
        (p) => p['ui_images']
          ..['failed'] = 0
          ..['total'] = 1,
      ),
      'ready total 0': (
        'ready',
        (p) => p['ui_images']
          ..['total'] = 0
          ..['available'] = 0,
      ),
      'stale에 세대 값': (
        'stale',
        (p) => p['ui_images']['generation_sha256'] = 'a' * 64,
      ),
      'stale에 수 0': ('stale', (p) => p['ui_images']['total'] = 0),
      '모르는 상태': ('stale', (p) => p['ui_images']['state'] = 'pending'),
    };
    for (final MapEntry(key: name, value: (source, mutate)) in cases.entries) {
      test(name, () {
        final message = _message(source);
        final payload = message['payload'] as Map<String, dynamic>;
        mutate(payload);
        expect(isValidAssetPreparationProtocolMessage(message), isFalse);
        expect(
          () => message['type'] == 'event'
              ? AssetPrepareEvent.fromWire(payload)
              : _status(message),
          _rejects,
        );
      });
    }
  });

  group('세대 manifest', () {
    test('예시 두 세대를 원본 바이트 SHA로 읽고 status와 맞춘다', () {
      final partial = AssetUiManifest.parse(
        _manifest('partial'),
        generationSha256: sha256Hex(_manifest('partial')),
      );
      expect(partial.entries.keys, [
        'assets/student_portraits/mika.png',
        'assets/item_icons/currency/Item_Icon_SecretStone.png',
      ]);
      expect((partial.availableCount, partial.failedCount), (1, 1));
      expect(
        partial
            .entries['assets/item_icons/currency/Item_Icon_SecretStone.png']!
            .reason,
        AssetUiFailureReason.recipeMissing,
      );
      expect(partial.matches(_status(_message('partial')).uiImages!), isTrue);
      expect(partial.matches(_status(_message('ready')).uiImages!), isFalse);
      expect(partial.matches(_status(_message('stale')).uiImages!), isFalse);
      final ready = AssetUiManifest.parse(
        _manifest('ready'),
        generationSha256: _status(
          _message('ready'),
        ).uiImages!.generationSha256!,
      );
      expect(ready.matches(_status(_message('ready')).uiImages!), isTrue);
      expect(
        uiAssetRelativePath(
          ready.generationSha256,
          'assets/student_portraits/mika.png',
        ),
        'ui-assets/v1/${ready.generationSha256}/assets/student_portraits/mika.png',
      );
    });

    test('파일 대조: 길이 · SHA · PNG 시그니처가 맞을 때만, 실패 행은 늘 아님', () {
      final manifest = AssetUiManifest.parse(
        _manifest('partial'),
        generationSha256: sha256Hex(_manifest('partial')),
      );
      final mika = manifest.entries['assets/student_portraits/mika.png']!;
      expect(mika.accepts(_mika), isTrue);
      final changed = [..._mika]..[_mika.length - 1] ^= 1;
      expect(mika.accepts(changed), isFalse);
      expect(mika.accepts(_mika.sublist(1)), isFalse);
      expect(mika.accepts([..._mika, 0]), isFalse);
      final failed = manifest
          .entries['assets/item_icons/currency/Item_Icon_SecretStone.png']!;
      expect(failed.accepts(_mika), isFalse);
    });

    test('원본 바이트가 세대 이름과 다르면 거부(줄끝 하나만 달라도)', () {
      final bytes = _manifest('ready');
      final name = sha256Hex(bytes);
      expect(
        () => AssetUiManifest.parse([...bytes, 0x0a], generationSha256: name),
        _rejects,
      );
      expect(
        () =>
            AssetUiManifest.parse(bytes, generationSha256: name.toUpperCase()),
        _rejects,
      );
    });

    final readyText = utf8.decode(_manifest('ready'));
    const mikaKey = 'assets/student_portraits/mika.png';
    final edits = <String, String Function(String)>{
      '경로 이탈': (t) =>
          t.replaceFirst(mikaKey, 'assets/student_portraits/../bad.png'),
      '화면 그림 밖 폴더': (t) => t.replaceFirst(mikaKey, 'templates/skill/a.png'),
      '대문자 묶음': (t) =>
          t.replaceFirst(mikaKey, 'ASSETS/STUDENT_PORTRAITS/MIKA.PNG'),
      '대소문자만 다른 키': (t) => t.replaceFirst(
        '"$mikaKey": {',
        '"assets/student_portraits/Mika.png": {"status": "failed", "reason": "source_missing"}, "$mikaKey": {',
      ),
      '예약 장치명 파일': (t) =>
          t.replaceFirst(mikaKey, 'assets/student_portraits/CON.png'),
      '예약 장치명 묶음': (t) =>
          t.replaceFirst(mikaKey, 'assets/item_icons/lpt1/a.png'),
      'JSON 중복 키(최상위)': (t) =>
          t.replaceFirst('"version": 1,', '"version": 1, "version": 1,'),
      'JSON 중복 키(entries)': (t) => t.replaceFirst(
        '"$mikaKey": {',
        '"$mikaKey": {"status": "failed", "reason": "source_missing"}, "$mikaKey": {',
      ),
      'version 2': (t) => t.replaceFirst('"version": 1', '"version": 2'),
      '키 더함': (t) => t.replaceFirst('"version": 1,', '"version": 1, "x": 0,'),
      'entries 비어 있음': (t) =>
          '${t.substring(0, t.indexOf('"entries"'))}"entries": {}}',
      'bytes 0': (t) => t.replaceFirst('"bytes": 75', '"bytes": 0'),
      '성공 행에 사유': (t) => t.replaceFirst(
        '"bytes": 75',
        '"bytes": 75, "reason": "source_missing"',
      ),
      '모르는 사유': (t) => t.replaceFirst(
        RegExp(r'\{\s*"status": "available"[^}]*\}'),
        '{"status": "failed", "reason": "missing"}',
      ),
      '실패 행에 SHA': (t) => t.replaceFirst(
        RegExp(r'\{\s*"status": "available"[^}]*\}'),
        '{"status": "failed", "reason": "decode_failed", "sha256": "${'a' * 64}"}',
      ),
    };
    for (final MapEntry(key: name, value: edit) in edits.entries) {
      test('거부: $name', () {
        final text = edit(readyText);
        expect(text, isNot(readyText), reason: 'edit applied');
        expect(() => _parseEdited(text), _rejects);
      });
    }

    test('실패 행만 있는 세대도 읽는다(완전 실패는 partial · available 0)', () {
      final text = readyText.replaceFirst(
        RegExp(r'\{\s*"status": "available"[^}]*\}'),
        '{"status": "failed", "reason": "source_ambiguous"}',
      );
      final manifest = _parseEdited(text);
      expect((manifest.availableCount, manifest.failedCount), (0, 1));
    });
  });
}
