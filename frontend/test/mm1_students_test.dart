// MM1 ② 학생 시험(시안 MM-Students · 상세 · 별명 · 선물 · 성장 재화): 검색(이름 · 별명) · 필터 칩 · 행 고름 → 요약 → 상세,
// 상세의 출처 패널(`metadata.source.view`, 미입증 "확인되지 않음"), 편집기로 열기 → 같은 학생 [MetadataEditorPage], 별명 형식 정리 ·
// 같이 씀 · 미리보기(전 → 후) → 적용(Mock 미리보기 메모리만) · 실제 모드에서 적용 꺼짐, 선물 등급 묶음 · 빠진 이름/아이콘,
// 성장 재화 빈 칸 강조 · 합계. 실제 모드(MMA: ② 목록 · 기본 · 폼 · 별명 = A 읽기 9 메서드, 자산 = 기존 `metadata.debug.get`)에서
// 예시 자료 0. 실제 시간 대기 0.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/metadata_manager_service.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_contract_source.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_preview_mock.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_read_client.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
import 'package:ba_planner_v7/ui/kit/buttons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _fixture() =>
    jsonDecode(
          File(
            '../contracts/fixtures/developer_tools_metadata_manager_m1_v1.json',
          ).readAsStringSync(),
        )
        as Map<String, dynamic>;

class _FakeTransport implements ToolEnvelopeTransport {
  _FakeTransport(this.responses);

  final Map<String, Object?> responses;
  final requests = <Map<String, Object?>>[];

  @override
  Future<Object?> send(Map<String, Object?> request) async {
    requests.add(request);
    final response = responses[request['method']];
    if (response == null) throw StateError('Unexpected ${request['method']}');
    return jsonDecode(jsonEncode(response));
  }
}

Map<String, Object?> _assets({required bool portrait, int found = 1}) => {
  'portrait': portrait,
  'portrait_asset': portrait ? 'assets/student_portraits/x.png' : null,
  'eleph': true,
  'eleph_asset': 'assets/student_elephs/x.png',
  'match_found': found,
  'match_total': 1,
};

Map<String, Object?> _row(
  String id,
  String name,
  String server, {
  bool portrait = true,
  int forms = 0,
}) => {
  'student_id': id,
  'display_name': name,
  'server': server,
  'group': name,
  'variant': '—',
  'school': '아비도스',
  'rarity': '—',
  'attack_type': '신비',
  'defense_type': '—',
  'role': '—',
  'position': '—',
  'weapon_type': '—',
  'favorite_item_jp': '—',
  'favorite_item_kr': '—',
  'multi_form_count': forms,
  ..._assets(portrait: portrait),
};

/// 기존 20 메서드 중 ② 학생이 쓰는 것(목록 · 상세 · 편집기). 부른 메서드 · 인자를 남긴다.
class _LegacyClient implements ToolBackend {
  final calls = <(String, Map<String, dynamic>)>[];

  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async {
    calls.add((method, params));
    switch (method) {
      case 'metadata.debug.list':
        return {
          'rows': [
            _row('hoshino', '호시노', 'KR'),
            _row('test_jp', '테스트 학생', 'JP', portrait: false, forms: 2),
          ],
          'counts': {'all': 2, 'kr': 1, 'jp': 1},
          'visible_count': 2,
        };
      case 'metadata.debug.get':
        return {
          'student_id': params['student_id'],
          'display_name': '호시노',
          'template_name': 'hoshino.png',
          'server': 'KR',
          'assets': _assets(portrait: true),
          'forms': <dynamic>[],
          'form_count': 0,
          'fields': <dynamic>[],
        };
      case 'metadata.list':
        return {
          'fields': [
            {'name': 'student_id', 'label': 'Student ID', 'type': 'text'},
            {'name': 'display_name', 'label': 'Display Name', 'type': 'text'},
            {'name': 'template_name', 'label': 'Template File', 'type': 'text'},
            {'name': 'group', 'label': 'Group', 'type': 'text'},
          ],
          'students': [
            {
              'student_id': 'hoshino',
              'display_name': '호시노',
              'group': '호시노',
              'template_name': 'hoshino.png',
              'jp_only': false,
            },
            // MMA: 실제 모드 ② 목록(A fixture)의 학생을 편집기에서도 고를 수 있게.
            {
              'student_id': 'test_a',
              'display_name': '가상 가',
              'group': '가상 가',
              'template_name': 'test_a.png',
              'jp_only': false,
            },
          ],
          'total': 2,
        };
      case 'metadata.get':
        return {
          'student_id': params['student_id'],
          'jp_only': false,
          'metadata': {
            'display_name': '호시노',
            'template_name': 'hoshino.png',
            'group': '호시노',
          },
        };
      case 'metadata.forms.get':
        return {
          'student_id': params['student_id'],
          'forms': <dynamic>[],
          'form_count': 0,
        };
    }
    throw StateError('Unexpected legacy method $method');
  }
}

const _previewStrings = [
  '레이사(매지컬)',
  'student_10112',
  '매지컬 레이사',
  '[선물 이름 A]',
  'item_ooparts_118',
  'metadata/aliases/student-aliases.json',
  'group_reisa',
  '51,204,500',
  'calc-jp-1.74.0',
];

void _expectNoPreviewStrings() {
  for (final text in _previewStrings) {
    expect(
      find.textContaining(text, findRichText: true, skipOffstage: false),
      findsNothing,
      reason: text,
    );
  }
}

Future<void> _pump(
  WidgetTester tester,
  DeveloperToolServices services, {
  Size size = const Size(2560, 1392),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    DeveloperToolApp.services(toolId: 'metadata-manager', services: services),
  );
  await tester.pumpAndSettle();
  await _tapKey(tester, 'mm-rail-students');
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _select(WidgetTester tester, String studentId) =>
    _tapKey(tester, 'mm-student-row-$studentId');

Future<void> _enter(WidgetTester tester, String key, String text) async {
  await tester.enterText(
    find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(EditableText),
    ),
    text,
  );
  await tester.pump();
}

Finder _rows() => find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      (widget.key! as ValueKey<String>).value.startsWith('mm-student-row-'),
);

/// MMA: A 읽기 9 메서드 가짜 백엔드(커밋된 `contracts/` fixture를 직접 읽는다). MMB: B 읽기 9 메서드는 B fixture 첫 9 사례.
_FakeTransport _readTransport() => _FakeTransport({
  for (final item
      in (jsonDecode(
                File(
                  '../contracts/fixtures/developer_tools_metadata_read_v1.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>)['cases']
          as List)
    ((item as Map)['request'] as Map)['method'] as String: item['response'],
  for (final item
      in ((jsonDecode(
                    File(
                      '../contracts/fixtures/developer_tools_metadata_read_b_v1.json',
                    ).readAsStringSync(),
                  )
                  as Map<String, dynamic>)['cases']
              as List)
          .take(9))
    ((item as Map)['request'] as Map)['method'] as String: item['response'],
});

DeveloperToolServices _realServices(
  _LegacyClient legacy,
  _FakeTransport transport, [
  _FakeTransport? read,
]) => DeveloperToolServices(
  client: legacy,
  metadataManager: ProtocolMetadataManagerService(transport),
  preview: ContractMetadataPreviewSource(
    MetadataReadClient(read ?? _readTransport()),
  ),
);

_FakeTransport _fixtureTransport() {
  final fixture = _fixture();
  return _FakeTransport({
    for (final item in fixture['responses'] as List)
      (item as Map)['method'] as String: item['message'],
  });
}

void main() {
  testWidgets('목록: 검색(이름 · 별명) · 필터 칩 · 행 고름 → 요약', (tester) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    expect(find.text('표시 37 / 전체 37'), findsOneWidget);
    expect(find.text('메타데이터 37명 · 이번 패치 신규 2 · 변경 3'), findsOneWidget);
    expect(_rows(), findsWidgets);

    await _enter(tester, 'mm-students-search', '레이사');
    expect(find.text('표시 2 / 전체 37'), findsOneWidget);
    await _enter(tester, 'mm-students-search', '마법소녀');
    expect(find.text('표시 3 / 전체 37'), findsOneWidget, reason: '별명으로 찾는다');
    expect(
      find.byKey(const ValueKey('mm-student-row-student_10087')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mm-student-row-student_10094')),
      findsOneWidget,
    );
    await _enter(tester, 'mm-students-search', '');

    await _tapKey(tester, 'mm-students-filter-added');
    expect(find.text('표시 2 / 전체 37'), findsOneWidget);
    await _tapKey(tester, 'mm-students-filter-krUnreleased');
    expect(find.text('표시 2 / 전체 37'), findsOneWidget);
    await _tapKey(tester, 'mm-students-filter-missing');
    expect(find.text('표시 1 / 전체 37'), findsOneWidget);
    await _tapKey(tester, 'mm-students-filter-missing');
    await _tapKey(tester, 'mm-students-filter-added');
    await _tapKey(tester, 'mm-students-filter-krUnreleased');
    await _tapKey(tester, 'mm-students-filter-sharedAlias');
    expect(
      find.byKey(const ValueKey('mm-student-row-student_10112')),
      findsOneWidget,
    );
    await _tapKey(tester, 'mm-students-filter-sharedAlias');

    expect(find.text('학생을 고르세요'), findsOneWidget);
    await _select(tester, 'student_10112');
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('mm-summary-name'))).data,
      '레이사(매지컬)',
    );
    expect(find.text('문제 3'), findsOneWidget);
    expect(find.text('별명 4'), findsOneWidget);
    expect(find.text('엘레프가 KR 설치본에 없고 JP 보충 팩에도 없음'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('상세: 기본 정보 출처 칩 · 폼 묶음 · 자산 상태 · 변경 기록', (tester) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    await _select(tester, 'student_10112');
    await _tapKey(tester, 'mm-summary-detail');
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('mm-detail-name'))).data,
      '레이사(매지컬)',
    );
    expect(find.byKey(const ValueKey('mm-detail-basic-학교')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-detail-basic-학교')),
        matching: find.text('students · jp-1.74.0'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-detail-basic-KR 출시')),
        matching: find.text('수동'),
      ),
      findsOneWidget,
    );
    expect(find.text('묶음 group_reisa · 폼 2'), findsOneWidget);
    expect(find.text('student_10035'), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-detail-asset-엘레프')), findsOneWidget);
    expect(find.text('KR에 없음'), findsWidgets);
    expect(find.text('승인 대기'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('별명: 형식 정리 · 같이 씀 · 미리보기(전 → 후) → 적용은 메모리만', (tester) async {
    final services = DeveloperToolServices.mockPreview();
    final source = services.preview as MockMetadataPreviewSource;
    await _pump(tester, services);
    await _select(tester, 'student_10112');
    await _tapKey(tester, 'mm-summary-aliases');
    expect(find.text('별명 4 · 저장된 값'), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-aliases-diff-idle')), findsOneWidget);
    expect(
      tester
          .widget<TonalButton>(find.byKey(const ValueKey('mm-aliases-apply')))
          .onPressed,
      isNull,
      reason: '미리보기 전에는 적용할 수 없다',
    );

    await _enter(tester, 'mm-aliases-input', '레이사  매지컬');
    await _tapKey(tester, 'mm-aliases-add');
    await _enter(tester, 'mm-aliases-input', '마법소녀');
    await _tapKey(tester, 'mm-aliases-add');
    final chip = tester.widget<MmAliasChip>(
      find.byKey(const ValueKey('mm-alias-chip-4')),
    );
    expect(chip.tone, MmAliasTone.warn, reason: '공백 두 칸 + 같은 학생 안 중복');

    await _tapKey(tester, 'mm-aliases-preview');
    expect(find.byKey(const ValueKey('mm-aliases-diff-table')), findsOneWidget);
    final diff = find.byKey(const ValueKey('mm-aliases-diff-table'));
    expect(
      find.descendant(of: diff, matching: find.text('추가')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: diff, matching: find.text('그대로')),
      findsNWidgets(4),
    );
    expect(find.text('다른 학생 2명과 같이 씀'), findsWidgets);
    expect(find.text('형식 정리 2'), findsOneWidget);
    expect(find.text('공백 정리 → "레이사 매지컬"로 저장'), findsOneWidget);
    expect(find.text('같은 학생 안 중복 → 하나만 저장'), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-alias-shared-마법소녀')), findsOneWidget);

    await _tapKey(tester, 'mm-aliases-apply');
    // MMC: 쓰기 전 확인 대화상자 → 저장.
    await _tapKey(tester, 'mm-write-confirm-save');
    final saved = await source.aliases('student_10112');
    expect(saved!.data!.aliases, [
      '매지컬 레이사',
      '마법소녀 레이사',
      '레이사 매지컬',
      '레이사',
      '마법소녀',
    ]);
    expect(find.text('별명 5 · 저장된 값'), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-aliases-message')), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-aliases-diff-idle')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('선물: 등급 묶음 · 빠진 이름/아이콘 · 필터 · 채우러 가기', (tester) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    await _select(tester, 'student_10112');
    await _tapKey(tester, 'mm-summary-gifts');
    for (final tier in ['최애', '좋아함', '보통']) {
      expect(
        find.byKey(ValueKey('mm-gifts-tier-$tier')),
        findsOneWidget,
        reason: tier,
      );
    }
    expect(find.text('한글명 · 아이콘 없음 3'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-gift-row-item_gift_5107')),
        matching: find.text('· 한글명 없음'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('mm-gifts-selected')), findsOneWidget);
    expect(find.text('이 선물을 좋아하는 학생 6'), findsOneWidget);
    expect(find.text('레이사 묶음과 공유'), findsOneWidget);

    // MMB: 4단은 늘 고정 순서로 보이고(괜찮음 추가), 보통은 접혀 있다. 걸러서 빈 단은 "없음"이다.
    expect(find.byKey(const ValueKey('mm-gifts-tier-괜찮음')), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-gifts-unclassified')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('mm-gift-row-item_gift_5301')),
      findsNothing,
      reason: '보통은 접혀 있다',
    );
    await _tapKey(tester, 'mm-gifts-toggle-보통');
    expect(
      find.byKey(const ValueKey('mm-gift-row-item_gift_5301')),
      findsOneWidget,
    );
    await _tapKey(tester, 'mm-gifts-filter-common');
    expect(
      find.byKey(const ValueKey('mm-gifts-tier-empty-최애')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mm-gift-row-item_gift_5021')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('mm-gift-row-item_gift_5203')),
      findsOneWidget,
    );
    await _tapKey(tester, 'mm-gifts-filter-noName');
    expect(
      find.byKey(const ValueKey('mm-gift-row-item_gift_5302')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mm-gift-row-item_gift_5021')),
      findsNothing,
    );

    await _tapKey(tester, 'mm-gifts-fill');
    expect(find.byKey(const ValueKey('mm-placeholder-items')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('성장 재화: 빈 칸 강조 · 한글명 없음 · 재화별 합계 · 항목 바꾸기', (tester) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    await _select(tester, 'student_10112');
    await _tapKey(tester, 'mm-summary-growth');
    expect(find.text('빈 칸 1'), findsOneWidget);
    expect(find.text('한글명 없음 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-growth-table-EX 스킬')), findsOneWidget);
    // MMB: 빈 칸(missing)은 '—'로 보이고 행은 막힘 색 그대로, 쓰지 않는 칸은 "쓰지 않음".
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-growth-row-일반 9 → 10')),
        matching: find.byKey(const ValueKey('mm-growth-missing')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-growth-row-일반 9 → 10')),
        matching: find.text('쓰지 않음'),
      ),
      findsWidgets,
    );
    expect(
      find.byKey(const ValueKey('mm-growth-sum-일반 · 패시브 · 서브 스킬')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-growth-total-credit')),
        matching: find.text('51,204,500'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mm-growth-total-item_ooparts_118_1~4')),
      findsOneWidget,
    );
    expect(find.text('그림 없음'), findsOneWidget);

    await _tapKey(tester, 'mm-growth-category-레벨');
    expect(find.byKey(const ValueKey('mm-growth-table-레벨')), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-growth-table-EX 스킬')), findsNothing);
    await _tapKey(tester, 'mm-growth-seg-장비');
    expect(find.byKey(const ValueKey('mm-growth-empty')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('실제 모드 목록: A students.list 값만 · 서버 facet 칩 · 없는 칸은 —', (
    tester,
  ) async {
    final legacy = _LegacyClient();
    final read = _readTransport();
    await _pump(tester, _realServices(legacy, _fixtureTransport(), read));
    // MMA: ② 목록은 metadata.debug.list를 더 부르지 않는다.
    expect(legacy.calls, isEmpty);
    expect(
      read.requests
          .where(
            (request) => request['method'] == 'metadata.manager.students.list',
          )
          .single,
      {
        'version': 1,
        'method': 'metadata.manager.students.list',
        'params': {
          'query': '',
          'server': 'all',
          'filter_ids': <String>[],
          'category_ids': <String>[],
          'cursor': null,
          'limit': 200,
        },
      },
    );
    expect(find.text('표시 3 / 전체 3'), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-preview-chip')), findsNothing);
    // 칩은 서버 filters 3개뿐(Mock 칩 0).
    for (final filter in [
      'changed',
      'added',
      'sharedAlias',
      'missing',
      'krUnreleased',
      'hasForms',
    ]) {
      expect(
        find.byKey(ValueKey('mm-students-filter-$filter')),
        findsNothing,
        reason: filter,
      );
    }
    expect(
      tester
          .widget<MmFilterChip>(
            find.byKey(const ValueKey('mm-students-filter-has_alias')),
          )
          .count,
      '2',
    );

    final row = find.byKey(const ValueKey('mm-student-row-test_a'));
    // JP 모름 · 마지막 변경 없음 · 공격/방어 없음은 '—'.
    expect(find.descendant(of: row, matching: find.text('—')), findsWidgets);
    expect(find.descendant(of: row, matching: find.text('출시')), findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.text('TEST')),
      findsOneWidget,
    );

    await _select(tester, 'test_a');
    expect(find.text('UI 자산 파일이 없습니다.'), findsOneWidget);
    expect(find.text('별명 2'), findsOneWidget);
    _expectNoPreviewStrings();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '실제 모드 상세: 기본 = students.basic.get · 폼 = students.forms.get · 자산 = students.detail.get + metadata.debug.get · 별명 적용 꺼짐 · 선물 · 성장 = MMB',
    (tester) async {
      final legacy = _LegacyClient();
      final transport = _fixtureTransport();
      final read = _readTransport();
      await _pump(tester, _realServices(legacy, transport, read));
      await _select(tester, 'test_a');
      await _tapKey(tester, 'mm-summary-detail');
      for (final method in [
        'metadata.manager.students.basic.get',
        'metadata.manager.students.forms.get',
      ]) {
        expect(
          read.requests.where((request) => request['method'] == method).single,
          {
            'version': 1,
            'method': method,
            'params': {'student_id': 'test_a'},
          },
        );
      }
      expect(
        transport.requests.where(
          (request) => request['method'] == 'metadata.source.view',
        ),
        isEmpty,
      );
      expect(
        legacy.calls.where((call) => call.$1 == 'metadata.debug.get').single.$2,
        {'student_id': 'test_a'},
      );
      expect(
        find.byKey(const ValueKey('metadata-manager-source-panel')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('mm-detail-basic-학교')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('mm-partial-detail-basic')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('mm-partial-detail-forms')),
        findsOneWidget,
      );
      expect(find.text('확인되지 않음'), findsWidgets);
      // MMB: 변경 기록 · 자산 판정은 B `students.detail.get`(fixture = 기록 0 · partial) — "변경 없음"이 아니라 기록 없음.
      expect(find.byKey(const ValueKey('mm-detail-history')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('mm-detail-history-empty')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('mm-partial-detail-history')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('mm-detail-record-asset-0')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('mm-detail-legacy')), findsOneWidget);

      await _tapKey(tester, 'mm-detail-aliases');
      expect(
        tester
            .widget<TonalButton>(find.byKey(const ValueKey('mm-aliases-apply')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<MmButton>(find.byKey(const ValueKey('mm-aliases-add')))
            .onPressed,
        isNull,
      );
      // MMA: 별명은 A 값(쓰기 꺼짐), 제한어는 CM 검토 전(verified=false) 그대로.
      expect(find.text('Same NAME'), findsWidgets);
      expect(
        find.byKey(const ValueKey('mm-partial-aliases-index')),
        findsOneWidget,
      );
      expect(find.text('검토 전'), findsOneWidget);

      // MMB: 선물 · 성장은 B `students.gifts.get` · `students.growth.get`(fixture = partial).
      await _tapKey(tester, 'mm-students-back');
      await _tapKey(tester, 'mm-summary-gifts');
      for (final tier in ['최애', '좋아함', '괜찮음', '보통']) {
        expect(
          find.byKey(ValueKey('mm-gifts-tier-$tier')),
          findsOneWidget,
          reason: tier,
        );
      }
      expect(find.byKey(const ValueKey('mm-partial-gifts')), findsOneWidget);
      expect(find.text('공유 여부 확인되지 않음'), findsOneWidget);
      await _tapKey(tester, 'mm-students-back');
      await _tapKey(tester, 'mm-summary-growth');
      expect(find.byKey(const ValueKey('mm-partial-growth')), findsOneWidget);
      _expectNoPreviewStrings();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('편집기로 열기 → 같은 학생의 MetadataEditorPage(기존 메서드 그대로)', (
    tester,
  ) async {
    final legacy = _LegacyClient();
    await _pump(tester, _realServices(legacy, _fixtureTransport()));
    await _select(tester, 'test_a');
    await _tapKey(tester, 'mm-summary-detail');
    await _tapKey(tester, 'mm-detail-editor');
    expect(find.byKey(const ValueKey('mm-student-editor')), findsOneWidget);
    final editor = tester.widget<MetadataEditorPage>(
      find.byType(MetadataEditorPage),
    );
    expect(editor.initialStudentId, 'test_a');
    expect(legacy.calls.where((call) => call.$1 == 'metadata.get').single.$2, {
      'student_id': 'test_a',
    });
    expect(find.text('저장'), findsOneWidget);

    await _tapKey(tester, 'mm-editor-back');
    expect(find.byKey(const ValueKey('mm-detail-head')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
