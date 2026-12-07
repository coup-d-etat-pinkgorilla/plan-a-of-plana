// MTW strict decoder 시험: 커밋된 contracts 4파일(`contracts/developer-tools-metadata-generation-v1.*` — fixture가
// `contracts/fixtures/`가 아니라 `contracts/` 바로 아래)을 직접 읽는다(복사 0).
// - 정상 9 통과(응답 6 · 요청 2 · StaleSnapshot 오류 1), 요청은 fixture 요청과 바이트 단위로 같은 꼴, 거부 21은 모두 거부(응답 18은
//   decoder가, 요청 3은 보내기 전에 요청 꼴이).
// - semantic-reject 6 가운데 클라이언트가 볼 수 있는 5는 거부한다: 행 id 겹침 · compose 캔버스 밖 · 미리보기 snapshot ≠ Page는
//   decoder가, PNG 파일 SHA · IHDR 크기는 그리기 전 대조가. 픽셀 SHA는 MMB와 같이 대조하지 않는다(그 사례는 통과 — 결정 고정).
// - schema의 닫힌 enum과 프론트 enum이 같고, labels.json 한국어 문구가 프론트에 고정된 것과 같다.
// - fixture 밖 거부: 모르는/빠진 키 · resolution_id 값 · snapshot null · state_revision 값 · 사유 겹침 · A/B 사유 · facet 빠짐/겹침 ·
//   coverage 31 · counts 키 더함 · next_cursor 빈 문자열 · 실수 수 · 요청 limit · filter 겹침 · target.other.
// - R-02 전술 순위 생성: XB가 검증한 실제 응답 행 5개(`test/fixtures/mtw_tactical_rank_rows.json` — XB
//   `debug/xb_rank_install_20261119/cf-rank-row-examples.json` SHA-256 `9e36ad2b…`를 들여쓰기만 바꿔 옮김)는 통과하고,
//   잘못된 kind · sample · font.root · target · basis · state와 갈래 섞기는 거부한다. contracts fixture의 정상 응답은 recipe 5종
//   (tactical_rank 없음)이다.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/mm/mm_read_contract.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_template_png.dart';
import 'package:flutter_test/flutter_test.dart';

Object? _decode(String path) => jsonDecode(File(path).readAsStringSync());

const _base = '../contracts/developer-tools-metadata-generation-v1';

final _fixtures = _decode('$_base.fixtures.json')! as Map<String, dynamic>;
final _semantic = _decode('$_base.semantic-reject.fixtures.json')! as List;
final _labels = _decode('$_base.labels.json')! as Map<String, dynamic>;
final _schema = _decode('$_base.schema.json')! as Map<String, dynamic>;

Map<String, dynamic> _copy(Object? value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

List<Map<String, dynamic>> _cases(String key) => [
  for (final item in _fixtures[key] as List) item as Map<String, dynamic>,
];

/// fixture 사례 하나의 사본.
Map<String, dynamic> _case(String key, String name) =>
    _copy(_cases(key).firstWhere((item) => item['name'] == name)['instance']);

Map<String, dynamic> _semanticCase(String name) => _copy(
  _semantic.cast<Map>().firstWhere((item) => item['name'] == name)['instance'],
);

/// schema `$defs.<name>`.
Map<String, dynamic> _def(String name) =>
    (_schema[r'$defs'] as Map<String, dynamic>)[name] as Map<String, dynamic>;

Set<String> _enum(Object? node) => {
  for (final value in node! as List) '$value',
};

/// fixture 요청을 우리 요청 꼴로 다시 만든다(어긋나면 [MmReadFormatException]).
Map<String, Object?> _rebuild(Map<String, dynamic> request) {
  final params = (request['params'] as Map).cast<String, Object?>();
  return MmReadRequestGeneration(
    query: params['query']! as String,
    filterIds: (params['filter_ids']! as List).cast<String>(),
    targetIds: (params['target_ids']! as List).cast<String>(),
    cursor: params['cursor'] as String?,
    limit: params['limit']! as int,
    previewId: params['preview_id'] as String?,
    snapshotId: params['snapshot_id'] as String?,
  ).toJson();
}

/// 정상 응답(recipe 5종 — tactical_rank 빼고 모두) 사본.
Map<String, dynamic> _valid() => _case('valid', 'all_five_recipe_kinds');

Map<String, dynamic> _data(Map<String, dynamic> response) =>
    (response['result'] as Map<String, dynamic>)['data']
        as Map<String, dynamic>;

Matcher get _rejects => throwsA(isA<MmReadFormatException>());

/// 미리보기 그리기 전 대조(화면과 같은 함수 — 요청 preview_id `fixture.0` · snapshot `a…`).
MmPngCheck _checkPreview(MmReadPage<MmReadGeneration> page) {
  final preview = page.data!.preview!;
  final image = preview.image!;
  return mmCheckTemplatePng(
    responseTemplateId: preview.templateId,
    responseSnapshotId: preview.snapshotId,
    expectedTemplateId: 'fixture.0',
    expectedSnapshotId: 'a' * 64,
    pageSnapshotId: page.snapshotId,
    data: image.data,
    sha256: image.sha256,
    width: image.dimensions.width,
    height: image.dimensions.height,
  );
}

void main() {
  test(
    'fixture: 정상 9 · 거부 21 · semantic-reject 6 · labels 4표를 contracts에서 직접 읽는다(복사 0)',
    () {
      expect(_cases('valid'), hasLength(9));
      expect(_cases('invalid'), hasLength(21));
      expect(_semantic, hasLength(6));
      expect(_labels.keys.toSet(), {
        'basis',
        'coverage_reasons',
        'page_reasons',
        'preview_reasons',
      });
      expect(
        Directory(
          '../contracts/fixtures',
        ).listSync().where((file) => file.path.contains('generation')).toList(),
        isEmpty,
      );
    },
  );

  test('정상 9: 응답은 모두 통과 · 요청은 fixture 요청과 같은 꼴 · StaleSnapshot은 오류 종류로만', () {
    for (final item in _cases('valid')) {
      final name = item['name'] as String;
      final instance = item['instance'] as Map<String, dynamic>;
      if (instance.containsKey('method')) {
        expect(
          jsonEncode(_rebuild(instance)),
          jsonEncode(instance),
          reason: name,
        );
        continue;
      }
      if (instance['ok'] == false) {
        expect(
          () => parseMmReadGenerationResponse(instance),
          throwsA(
            isA<MmReadRemoteError>().having(
              (error) => error.type,
              'type',
              MmReadErrorType.staleSnapshot,
            ),
          ),
          reason: name,
        );
        continue;
      }
      final page = parseMmReadGenerationResponse(instance);
      final result = instance['result'] as Map<String, dynamic>;
      expect(page.availability.wire, result['availability'], reason: name);
      expect(page.snapshotId, result['snapshot_id'], reason: name);
      expect(
        [for (final reason in page.reasons) reason.wire],
        result['unavailable_reasons'],
        reason: name,
      );
      final data = page.data!;
      final wire = result['data'] as Map<String, dynamic>;
      expect(data.rows, hasLength((wire['rows'] as List).length), reason: name);
      expect(data.total, wire['total'], reason: name);
      expect(data.nextCursor, wire['next_cursor'], reason: name);
      expect(data.coverage, hasLength(32), reason: name);
      expect(data.categories, hasLength(32), reason: name);
      expect(
        [for (final facet in data.filters) facet.id],
        [for (final facet in wire['filters'] as List) facet['id']],
        reason: name,
      );
    }
  });

  test('정상 응답: recipe 5종 · 상태 3종 · parity · 미리보기 성공/실패를 받은 그대로 담는다', () {
    final page = parseMmReadGenerationResponse(_valid());
    final rows = page.data!.rows;
    expect(
      {for (final row in rows) row.recipe.kind},
      {
        ...MmReadGenerationRecipeKind.values.where(
          (kind) => kind != MmReadGenerationRecipeKind.tacticalRank,
        ),
      },
    );
    expect(
      {for (final row in rows) row.state},
      {...MmReadGenerationState.values},
    );
    final runtime = rows.firstWhere((row) => row.id == 'fixture.0');
    expect(runtime.state, MmReadGenerationState.runtimeRenderer);
    expect(runtime.parity, MmReadGenerationParity.equal);
    expect(runtime.basis.text, '현재 실행 숫자 생성기와 동일한 생성 경로');
    expect(runtime.pngSha256, isNull);
    expect(runtime.dimensions, isNull);
    expect(runtime.recipe.entries, contains(('entry.digit', '7')));
    expect([for (final (key, _) in runtime.recipe.pins) key], ['font', 'spec']);
    final text = rows.firstWhere((row) => row.id == 'fixture.2');
    expect(text.recipe.entries, contains(('text', '검수표본')));
    expect(text.recipe.entries, contains(('fill', '[255, 255, 255, 255]')));
    final compose = rows.firstWhere((row) => row.id == 'fixture.4');
    expect(compose.recipe.kind, MmReadGenerationRecipeKind.compose);
    expect(
      compose.recipe.pins.map((pin) => pin.$1),
      everyElement(startsWith('layers[')),
    );
    final pin = compose.recipe.pins.first.$2;
    expect(pin.root, MmReadGenerationPinRoot.registered);
    expect(pin.path, 'synthetic/star.png');

    final different = parseMmReadGenerationResponse(
      _case('valid', 'runtime_parity_different'),
    );
    expect(different.data!.rows.first.parity, MmReadGenerationParity.different);

    final success = parseMmReadGenerationResponse(
      _case('valid', 'preview_success'),
    );
    final preview = success.data!.preview!;
    expect(preview.templateId, 'fixture.0');
    expect(preview.image, isNotNull);
    expect(preview.reasons, isEmpty);
    expect(_checkPreview(success).ok, isTrue);

    final failed = parseMmReadGenerationResponse(
      _case('valid', 'preview_failure_list_preserved'),
    );
    expect(failed.data!.preview!.image, isNull);
    expect(failed.data!.preview!.reasons, [
      MmReadGenerationPreviewReason.templatePreviewUnavailable,
    ]);
    // 미리보기 실패는 Page를 낮추지 않는다(목록 그대로).
    expect(failed.availability, MmReadAvailability.partial);
    expect(failed.data!.rows, hasLength(26));

    final coverage = page.data!.coverage;
    final portrait = coverage.firstWhere(
      (item) => item.target == 'target.student_portrait',
    );
    expect(portrait.state, MmReadGenerationCoverageState.missingSource);
    expect(portrait.reason, MmReadGenerationCoverageReason.portraitMissing);
    expect(portrait.counts.keys.toSet(), {...MmReadGenerationState.values});
    final inventory = coverage.firstWhere(
      (item) => item.target == 'target.inventory_grid',
    );
    expect(
      inventory.state,
      MmReadGenerationCoverageState.existingRecognitionGenerator,
    );
  });

  test('거부 21: 응답 18은 decoder가, 요청 3은 보내기 전에 요청 꼴이 거부한다', () {
    var requests = 0;
    for (final item in _cases('invalid')) {
      final name = item['name'] as String;
      final instance = item['instance'] as Map<String, dynamic>;
      if (instance.containsKey('method')) {
        requests += 1;
        expect(() => _rebuild(instance), _rejects, reason: name);
      } else {
        expect(
          () => parseMmReadGenerationResponse(instance),
          _rejects,
          reason: name,
        );
      }
    }
    expect(requests, 3);
  });

  test(
    'semantic-reject: 클라이언트가 볼 수 있는 5개는 거부 · 픽셀 SHA는 대조 안 함(MMB와 같음 — 결정 고정)',
    () {
      // decoder(응답 하나만으로 보이는 것).
      for (final name in [
        'duplicate_row_id',
        'compose_outside_canvas',
        'preview_snapshot_mismatch',
      ]) {
        expect(
          () => parseMmReadGenerationResponse(_semanticCase(name)),
          _rejects,
          reason: name,
        );
      }
      // 그리기 전 대조(파일 SHA · IHDR 크기).
      final sha = _checkPreview(
        parseMmReadGenerationResponse(_semanticCase('png_sha_mismatch')),
      );
      expect(sha.ok, isFalse);
      expect(sha.problems, contains('파일 SHA-256이 응답 값과 다릅니다'));
      final size = _checkPreview(
        parseMmReadGenerationResponse(_semanticCase('png_dimensions_mismatch')),
      );
      expect(size.ok, isFalse);
      expect(size.problems.join('\n'), contains('그림 크기 1 × 1'));
      // 픽셀 SHA: 대조하지 않는다(화면은 "대조 안 함" 꼬리표 — 디코더 색 변환 차이로 맞는 그림을 막지 않게).
      final pixel = _checkPreview(
        parseMmReadGenerationResponse(_semanticCase('png_pixel_mismatch')),
      );
      expect(pixel.ok, isTrue);
    },
  );

  test(
    '닫힌 enum: schema 값과 프론트 enum · 목록이 같다(target 32 · 상태 3 · parity 3 · coverage · 사유 · basis 6 · recipe 6 · root 2)',
    () {
      expect(_enum(_def('target')['enum']), mmGenerationTargets.toSet());
      expect(mmGenerationTargets, hasLength(32));
      expect(mmGenerationIsTarget('target.other'), isFalse);
      final row = _def('row')['properties'] as Map<String, dynamic>;
      expect(_enum((row['state'] as Map)['enum']), {
        for (final value in MmReadGenerationState.values) value.wire,
      });
      expect(_enum((row['runtime_parity'] as Map)['enum']), {
        for (final value in MmReadGenerationParity.values) value.wire,
      });
      expect(_enum((row['basis'] as Map)['enum']), {
        for (final value in MmReadGenerationBasis.values) value.wire,
      });
      final coverage = _def('coverage_item')['properties'] as Map;
      expect(_enum((coverage['state'] as Map)['enum']), {
        for (final value in MmReadGenerationCoverageState.values) value.wire,
      });
      expect(_enum((coverage['reason'] as Map)['enum']), {
        for (final value in MmReadGenerationCoverageReason.values) value.wire,
      });
      expect(((coverage['counts'] as Map)['required'] as List).toSet(), {
        for (final value in MmReadGenerationState.values) value.wire,
      });
      final page = _def('page')['properties'] as Map;
      expect(
        _enum(((page['unavailable_reasons'] as Map)['items'] as Map)['enum']),
        {for (final reason in MmUnavailableReason.generationPage) reason.wire},
      );
      final preview = _def('b_template_preview')['properties'] as Map;
      expect(
        _enum(
          ((preview['unavailable_reasons'] as Map)['items'] as Map)['enum'],
        ),
        {for (final value in MmReadGenerationPreviewReason.values) value.wire},
      );
      expect(
        {
          for (final ref in _def('recipe')['oneOf'] as List)
            ((_def(
                      ((ref as Map)[r'$ref'] as String).split('/').last,
                    )['properties']
                    as Map)['kind']
                as Map)['const'],
        },
        {for (final value in MmReadGenerationRecipeKind.values) value.wire},
      );
      expect(
        _enum(((_def('pin')['properties'] as Map)['root'] as Map)['enum']),
        {for (final value in MmReadGenerationPinRoot.values) value.wire},
      );
      final error =
          (((_def('error')['properties'] as Map)['error'] as Map)['properties']
                  as Map)['type']
              as Map;
      expect(_enum(error['enum']), {
        for (final value in MmReadErrorType.values) value.wire,
      });
      final request =
          (_def('request')['properties'] as Map)['params']
              as Map<String, dynamic>;
      expect((request['required'] as List).toList(), [
        'query',
        'filter_ids',
        'target_ids',
        'cursor',
        'limit',
        'preview_id',
        'snapshot_id',
      ]);
    },
  );

  test(
    'labels.json 한국어 문구가 프론트에 그대로 고정되어 있다(basis 6 · coverage 사유 5 · Page 사유 3 · 미리보기 사유 1)',
    () {
      final basis = _labels['basis'] as Map<String, dynamic>;
      expect(basis.keys.toSet(), {
        for (final value in MmReadGenerationBasis.values) value.wire,
      });
      for (final value in MmReadGenerationBasis.values) {
        expect(value.text, basis[value.wire], reason: value.wire);
      }
      final coverage = _labels['coverage_reasons'] as Map<String, dynamic>;
      expect(coverage.keys.toSet(), {
        for (final value in MmReadGenerationCoverageReason.values) value.wire,
      });
      for (final value in MmReadGenerationCoverageReason.values) {
        expect(value.text, coverage[value.wire], reason: value.wire);
      }
      final page = _labels['page_reasons'] as Map<String, dynamic>;
      expect(page.keys.toSet(), {
        for (final reason in MmUnavailableReason.generationPage) reason.wire,
      });
      for (final reason in MmUnavailableReason.generationPage) {
        expect(reason.text, page[reason.wire], reason: reason.wire);
      }
      final preview = _labels['preview_reasons'] as Map<String, dynamic>;
      expect(preview.keys.toSet(), {
        for (final value in MmReadGenerationPreviewReason.values) value.wire,
      });
      for (final value in MmReadGenerationPreviewReason.values) {
        expect(value.text, preview[value.wire], reason: value.wire);
      }
    },
  );

  test('Page 사유 자리: 생성 검수는 3종만, A · B Page는 그 3종을 받지 않는다', () {
    for (final reason in MmUnavailableReason.values) {
      final response = _valid();
      (response['result'] as Map)['unavailable_reasons'] = [reason.wire];
      if (MmUnavailableReason.generationPage.contains(reason)) {
        expect(parseMmReadGenerationResponse(response).reasons, [
          reason,
        ], reason: reason.wire);
      } else {
        expect(
          () => parseMmReadGenerationResponse(response),
          _rejects,
          reason: reason.wire,
        );
      }
    }
    final b = {
      'version': 1,
      'ok': true,
      'result': {
        'schema_version': 1,
        'availability': 'unavailable',
        'snapshot_id': null,
        'state_revision': null,
        'data': null,
        'unavailable_reasons': ['generation_inputs_unavailable'],
      },
    };
    expect(
      () => parseMmReadResponse(
        b,
        MmReadBOverview.fromJson,
        allowed: MmUnavailableReason.bPage,
      ),
      _rejects,
    );
    expect(() => parseMmReadResponse(b, MmReadBOverview.fromJson), _rejects);
  });

  test(
    'fixture 밖 거부: 키 · null 위치 · Page 규칙 · facet · coverage · 수 꼴 · cursor',
    () {
      void rejects(
        String why,
        void Function(Map<String, dynamic> response) edit,
      ) {
        final response = _valid();
        edit(response);
        expect(
          () => parseMmReadGenerationResponse(response),
          _rejects,
          reason: why,
        );
      }

      Map<String, dynamic> row(Map<String, dynamic> response, int index) =>
          (_data(response)['rows'] as List)[index] as Map<String, dynamic>;
      rejects('행 키 더함', (r) => row(r, 0)['extra'] = 1);
      rejects('행 키 빠짐', (r) => row(r, 0).remove('status'));
      rejects(
        'resolution_id 값',
        (r) => row(r, 0)['resolution_id'] = '1920x1080',
      );
      rejects('target.other', (r) => row(r, 2)['target'] = 'target.other');
      rejects('id 대문자', (r) => row(r, 2)['id'] = 'Fixture.2');
      rejects('bank + runtime basis', (r) {
        row(r, 1)['basis'] = 'core.student_numeric_renderer';
      });
      rejects('draft + bank recipe', (r) {
        row(r, 2)['recipe'] = (row(r, 1)['recipe'] as Map)
            .cast<String, Object?>();
      });
      rejects('label 4097자', (r) => row(r, 2)['label'] = '가' * 4097);
      rejects('text 제어 문자', (r) {
        (row(r, 2)['recipe'] as Map)['text'] = '검수\n표본';
      });
      rejects('shear 범위', (r) => (row(r, 2)['recipe'] as Map)['shear'] = 1.5);
      rejects('fill 3개', (r) {
        (row(r, 2)['recipe'] as Map)['fill'] = [1, 2, 3];
      });
      rejects('경로 ./', (r) {
        ((row(r, 3)['recipe'] as Map)['source'] as Map)['path'] = './star.png';
      });
      rejects('root 모름', (r) {
        ((row(r, 3)['recipe'] as Map)['source'] as Map)['root'] = 'user';
      });
      rejects(
        'compose 층 0',
        (r) => (row(r, 4)['recipe'] as Map)['layers'] = [],
      );
      rejects(
        'snapshot null',
        (r) => (r['result'] as Map)['snapshot_id'] = null,
      );
      rejects(
        'state_revision 값',
        (r) => (r['result'] as Map)['state_revision'] = 0,
      );
      rejects('사유 겹침', (r) {
        (r['result'] as Map)['unavailable_reasons'] = [
          'draft_layout_unverified',
          'draft_layout_unverified',
        ];
      });
      rejects(
        'available + 사유',
        (r) => (r['result'] as Map)['availability'] = 'available',
      );
      rejects('filters 빠짐', (r) => (_data(r)['filters'] as List).removeLast());
      rejects('filters 겹침', (r) {
        final filters = _data(r)['filters'] as List;
        filters[2] = _copy(filters[0]);
      });
      rejects('filters count null', (r) {
        ((_data(r)['filters'] as List).first as Map)['count'] = null;
      });
      rejects(
        'categories 31',
        (r) => (_data(r)['categories'] as List).removeLast(),
      );
      rejects(
        'coverage 31',
        (r) => (_data(r)['coverage'] as List).removeLast(),
      );
      rejects('coverage counts에 prepared_local(revision 2 꼴)', (r) {
        (((_data(r)['coverage'] as List).first as Map)['counts']
                as Map)['prepared_local'] =
            0;
      });
      rejects('coverage generated + 수 0', (r) {
        final item =
            (_data(r)['coverage'] as List).firstWhere(
                  (item) => (item as Map)['state'] == 'generated',
                )
                as Map;
        item['counts'] = {'runtime_renderer': 0, 'bank_decode': 0, 'draft': 0};
      });
      rejects('기존 ⑤ 생성기 위치 밖', (r) {
        final item =
            (_data(r)['coverage'] as List).firstWhere(
                  (item) => (item as Map)['target'] == 'target.inventory_grid',
                )
                as Map;
        item['target'] = 'target.inventory_page';
      });
      rejects('next_cursor 빈 문자열', (r) => _data(r)['next_cursor'] = '');
      rejects('total 실수', (r) => _data(r)['total'] = 26.0);
      rejects('rows 201', (r) {
        final rows = _data(r)['rows'] as List;
        final first = rows.first as Map;
        _data(r)['rows'] = [
          for (var index = 0; index < 201; index++)
            {...first, 'id': 'fixture.many.$index'},
        ];
      });
    },
  );

  test(
    '요청 꼴: params 7개 · limit 1 ~ 200 · cursor · preview에는 snapshot · 닫힌 id만 보낸다',
    () {
      final snapshot = 'a' * 64;
      MmReadRequestGeneration build({
        String query = '',
        List<String> filterIds = const [],
        List<String> targetIds = const [],
        String? cursor,
        int limit = 100,
        String? previewId,
        String? snapshotId,
      }) => MmReadRequestGeneration(
        query: query,
        filterIds: filterIds,
        targetIds: targetIds,
        cursor: cursor,
        limit: limit,
        previewId: previewId,
        snapshotId: snapshotId,
      );

      final request = build(
        filterIds: ['draft'],
        targetIds: ['target.star'],
        previewId: 'fixture.4',
        snapshotId: snapshot,
      ).toJson();
      expect(request.keys.toList(), ['version', 'method', 'params']);
      expect((request['params']! as Map).keys.toList(), [
        'query',
        'filter_ids',
        'target_ids',
        'cursor',
        'limit',
        'preview_id',
        'snapshot_id',
      ]);
      for (final (why, make) in <(String, MmReadRequestGeneration Function())>[
        ('limit 0', () => build(limit: 0)),
        ('limit 201', () => build(limit: 201)),
        ('검색 201자', () => build(query: '가' * 201)),
        ('cursor 빈 문자열', () => build(cursor: '', snapshotId: snapshot)),
        ('cursor에 snapshot 없음', () => build(cursor: 'c')),
        ('preview에 snapshot 없음', () => build(previewId: 'fixture.0')),
        ('snapshot 모양', () => build(previewId: 'fixture.0', snapshotId: 'x')),
        (
          'preview id 모양',
          () => build(previewId: 'Fixture', snapshotId: snapshot),
        ),
        ('상태 겹침', () => build(filterIds: ['draft', 'draft'])),
        ('상태 모름', () => build(filterIds: ['prepared_local'])),
        ('target.other', () => build(targetIds: ['target.other'])),
        ('target 겹침', () => build(targetIds: ['target.star', 'target.star'])),
      ]) {
        expect(make, _rejects, reason: why);
      }
      expect(build(query: '가' * 200).params['query'], hasLength(200));
    },
  );

  group('R-02 전술 순위 생성(tactical_rank)', () {
    final rankRows = [
      for (final row
          in _decode('test/fixtures/mtw_tactical_rank_rows.json')! as List)
        row as Map<String, dynamic>,
    ];

    /// 정상 응답에 [rows]를 더한 응답(total도 같이 늘린다).
    Map<String, dynamic> withRows(List<Map<String, dynamic>> rows) {
      final response = _valid();
      final data = _data(response);
      (data['rows'] as List).addAll(rows.map(_copy));
      data['total'] = (data['total'] as int) + rows.length;
      return response;
    }

    /// 5위 행 하나를 [mutate]로 바꿔 더한 응답.
    Map<String, dynamic> mutated(
      void Function(Map<String, dynamic> row) mutate,
    ) {
      final row = _copy(rankRows.first);
      mutate(row);
      return withRows([row]);
    }

    /// 정상 응답과 그 안의 runtime_numeric 행(fixture.0).
    (Map<String, dynamic>, Map<String, dynamic>) withRuntimeRow() {
      final response = _valid();
      final runtime = (_data(response)['rows'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((row) => row['id'] == 'fixture.0');
      return (response, runtime);
    }

    test('XB 실제 응답 행 5개(5 ~ 8위 · 글자 시트)를 받은 그대로 담는다', () {
      expect(rankRows, hasLength(5));
      final page = parseMmReadGenerationResponse(withRows(rankRows));
      final rows = [
        for (final row in page.data!.rows)
          if (row.id.startsWith('rank.')) row,
      ];
      expect(
        [for (final row in rows) row.id],
        ['rank.5', 'rank.6', 'rank.7', 'rank.8', 'rank.glyph_sheet'],
      );
      for (final row in rows) {
        expect(row.target, 'target.tactical_rank');
        expect(row.state, MmReadGenerationState.runtimeRenderer);
        expect(row.parity, MmReadGenerationParity.equal);
        expect(row.basis, MmReadGenerationBasis.tacticalRank);
        expect(row.basis.text, '전술 순위 배포 생성기 · 등록된 그림과 픽셀 대조');
        final recipe = row.recipe as MmReadGenerationTacticalRank;
        expect(recipe.kind, MmReadGenerationRecipeKind.tacticalRank);
        expect(recipe.entries, [('sample', recipe.sample)]);
        expect([for (final (key, _) in recipe.pins) key], ['font']);
        expect(recipe.font.root, MmReadGenerationPinRoot.extracted);
        expect(recipe.font.path, 'fonts/GyeonggiTitle-Bold.ttf');
      }
      expect(
        [
          for (final row in rows)
            (row.recipe as MmReadGenerationTacticalRank).sample,
        ],
        ['5', '6', '7', '8', 'glyph_sheet'],
      );
      expect(
        [for (final row in rows) row.label],
        ['5위', '6위', '7위', '8위', '순위 판독 글자 · 숫자, 쉼표, 위'],
      );
    });

    test('runtime_numeric 갈래는 그대로다(target.tactical_rank 행이어도 통과)', () {
      final (response, runtime) = withRuntimeRow();
      runtime['target'] = 'target.tactical_rank';
      final row = parseMmReadGenerationResponse(
        response,
      ).data!.rows.firstWhere((row) => row.id == 'fixture.0');
      expect(row.recipe.kind, MmReadGenerationRecipeKind.runtimeNumeric);
      expect(row.basis, MmReadGenerationBasis.runtimeRenderer);
    });

    final rejects = <String, void Function(Map<String, dynamic>)>{
      'kind 모름': (row) => (row['recipe'] as Map)['kind'] = 'tactical_rank_v2',
      'recipe 키 더함': (row) => (row['recipe'] as Map)['size'] = [140, 100],
      'recipe font 빠짐': (row) => (row['recipe'] as Map).remove('font'),
      'sample 4': (row) => (row['recipe'] as Map)['sample'] = '4',
      'sample 숫자 타입': (row) => (row['recipe'] as Map)['sample'] = 5,
      'sample glyph': (row) => (row['recipe'] as Map)['sample'] = 'glyph',
      'font.root registered': (row) =>
          ((row['recipe'] as Map)['font'] as Map)['root'] = 'registered',
      'font.path 이탈': (row) =>
          ((row['recipe'] as Map)['font'] as Map)['path'] = '../fonts/a.ttf',
      'target 다른 위치': (row) => row['target'] = 'target.tactical_student',
      'basis 실행 숫자 생성기': (row) =>
          row['basis'] = 'core.student_numeric_renderer',
      'basis 초안': (row) =>
          row['basis'] = 'extracted_sprite_draft96x80_not_runtime_roi',
      'state draft': (row) => row
        ..['state'] = 'draft'
        ..['runtime_parity'] = 'not_checked',
      'state bank_decode': (row) => row
        ..['state'] = 'bank_decode'
        ..['runtime_parity'] = 'not_checked',
      'runtime_parity not_checked': (row) =>
          row['runtime_parity'] = 'not_checked',
    };
    for (final MapEntry(key: name, value: mutate) in rejects.entries) {
      test('거부: $name', () {
        expect(() => parseMmReadGenerationResponse(mutated(mutate)), _rejects);
      });
    }

    test('거부: runtime_numeric recipe에 전술 순위 근거(갈래 섞기)', () {
      final (response, runtime) = withRuntimeRow();
      runtime['basis'] = 'tools.export_tactical_rank_assets';
      expect(() => parseMmReadGenerationResponse(response), _rejects);
      runtime['target'] = 'target.tactical_rank';
      expect(() => parseMmReadGenerationResponse(response), _rejects);
    });
  });
}
