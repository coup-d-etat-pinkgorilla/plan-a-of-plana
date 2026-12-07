// MMB PNG 미리보기 검증 단위 시험: 순수 Dart SHA-256(표준 시험 벡터 + XB가 Python으로 센 fixture PNG SHA), PNG 머리 크기,
// 그리기 전 대조(SHA · 크기 · 한도 · id · snapshot — 하나라도 다르면 차단), Mock 합성 그림(코드로 만든 4 × 4)이 스스로 검증을 통과.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_template_png.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> get _previewCase {
  final fixture =
      jsonDecode(
            File(
              '../contracts/fixtures/developer_tools_metadata_read_b_v1.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  return (fixture['cases'] as List).cast<Map<String, dynamic>>().firstWhere(
    (item) => item['id'] == 'recognition_preview_synthetic_pixel',
  );
}

Map<String, dynamic> get _image =>
    ((_previewCase['response']['result'] as Map)['data']
            as Map)['preview']['image']
        as Map<String, dynamic>;

MmPngCheck _check({
  String? data,
  String? sha256,
  int? width,
  int? height,
  String templateId = 'synthetic_a',
  String snapshot =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  String? pageSnapshot,
}) {
  final image = _image;
  final dimensions = image['dimensions'] as Map;
  const expectedSnapshot =
      'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  return mmCheckTemplatePng(
    responseTemplateId: templateId,
    responseSnapshotId: snapshot,
    expectedTemplateId: 'synthetic_a',
    expectedSnapshotId: expectedSnapshot,
    pageSnapshotId: pageSnapshot ?? expectedSnapshot,
    data: data ?? image['data'] as String,
    sha256: sha256 ?? image['sha256'] as String,
    width: width ?? dimensions['width'] as int,
    height: height ?? dimensions['height'] as int,
  );
}

void main() {
  test('SHA-256: 표준 시험 벡터', () {
    expect(
      mmSha256Hex(const []),
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    );
    expect(
      mmSha256Hex(utf8.encode('abc')),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
    expect(
      mmSha256Hex(
        utf8.encode('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'),
      ),
      '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
    );
    // 블록 경계(55 · 56 · 64바이트)와 큰 입력.
    expect(
      mmSha256Hex(List.filled(1000000, 0x61)),
      'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0',
    );
  });

  test('fixture PNG(XB 합성 1 × 1): 바이트 SHA · 머리 크기가 응답과 같다', () {
    final image = _image;
    final bytes = base64.decode(image['data'] as String);
    expect(mmSha256Hex(bytes), image['sha256']);
    expect(mmPngSize(bytes), (1, 1));
    final check = _check();
    expect(check.ok, isTrue, reason: check.problems.join('\n'));
    expect(check.bytes, bytes);
  });

  test('하나라도 다르면 차단: SHA · 크기 · 한도 · template_id · snapshot · base64', () {
    expect(
      _check(sha256: 'b' * 64).problems,
      contains('파일 SHA-256이 응답 값과 다릅니다'),
    );
    expect(
      _check(width: 2, height: 1).problems.single,
      startsWith('그림 크기 1 × 1가 응답 크기 2 × 1'),
    );
    final big = _check(width: 2048, height: 1024);
    expect(big.ok, isFalse);
    expect(big.problems, contains('응답 크기가 한도(각 변 2048 · 픽셀 1,048,576)를 넘습니다'));
    expect(
      _check(templateId: 'other_template').problems.single,
      contains('고른 템플릿'),
    );
    expect(
      _check(snapshot: 'c' * 64).problems.single,
      '응답 snapshot이 목록 snapshot과 다릅니다',
    );
    expect(
      _check(pageSnapshot: 'd' * 64).problems.single,
      '응답 snapshot이 목록 snapshot과 다릅니다',
    );
    expect(
      _check(data: 'not base64').problems,
      contains('그림 자료(base64)를 풀지 못했습니다'),
    );
    final notPng = base64.encode(utf8.encode('this is not a png file at all'));
    expect(
      _check(data: notPng, sha256: mmSha256Hex(base64.decode(notPng))).problems,
      contains('PNG 머리(IHDR)를 읽지 못했습니다'),
    );
    // 차단이면 그림 바이트를 넘기지 않는다.
    expect(_check(sha256: 'b' * 64).bytes, isNull);
  });

  test('파일 1 MiB 넘음은 차단', () {
    final png = base64.decode(_image['data'] as String);
    final padded = [...png, ...List.filled(mmPngMaxBytes, 0)];
    final data = base64.encode(padded);
    final check = _check(data: data, sha256: mmSha256Hex(padded));
    expect(check.ok, isFalse);
    expect(check.problems.first, contains('한도 1 MiB'));
  });

  test('Mock 합성 그림: 코드로 만든 4 × 4 PNG가 스스로 검증을 통과한다(실제 게임 픽셀 · 파일 0)', () {
    final png = mmMockCheckerPng();
    final bytes = base64.decode(png.base64);
    expect(mmPngSize(bytes), (4, 4));
    expect(mmSha256Hex(bytes), png.sha256);
    final check = mmCheckTemplatePng(
      responseTemplateId: 'mock',
      responseSnapshotId: 'e' * 64,
      expectedTemplateId: 'mock',
      expectedSnapshotId: 'e' * 64,
      pageSnapshotId: 'e' * 64,
      data: png.base64,
      sha256: png.sha256,
      width: png.width,
      height: png.height,
    );
    expect(check.ok, isTrue, reason: check.problems.join('\n'));
  });
}
