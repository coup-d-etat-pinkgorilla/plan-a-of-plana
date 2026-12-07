// MM2 ⑤ 인식 템플릿 · ⑥ 변경 검토 시험(시안 MM-Recognition · MM-Diff).
// ⑤ 분류 막대 · 빠진 목록 · 새 행 강조 · 템플릿 ≠ 화면 그림 구분 · 만들기 꺼짐, ⑥ L1만 일괄 승인 · L3 사유 필수(빈 값 거부) · 보류 · 기준 배포
// 고르기 · 실제 모드 승인 꺼짐 · 예시 자료 0. 실제 시간 대기 0(가짜 전송 · 즉시 끝나는 Future).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/metadata_manager_service.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_preview_mock.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_preview_source.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
import 'package:ba_planner_v7/ui/kit/skew_controls.dart';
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

_FakeTransport _fixtureTransport() => _FakeTransport({
  for (final item in _fixture()['responses'] as List)
    (item as Map)['method'] as String: item['message'],
});

class _NoLegacy implements ToolBackend {
  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async => throw StateError('Unexpected legacy method $method');
}

const _previewStrings = [
  'tpl-2026.11.03',
  '전술대항전 · 덱 스캔',
  'student_name/student_10112.png',
  'group_reisa',
  'item_gift_4410',
  'v7.0.3 · jp-1.72.1 (11-01)',
  '42,018',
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

Future<void> _pump(WidgetTester tester, DeveloperToolServices services) async {
  tester.view.physicalSize = const Size(2560, 1392);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    DeveloperToolApp.services(toolId: 'metadata-manager', services: services),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

double _top(WidgetTester tester, String key) =>
    tester.getTopLeft(find.byKey(ValueKey(key))).dy;

MmFilterChip _chip(WidgetTester tester, String key) =>
    tester.widget<MmFilterChip>(find.byKey(ValueKey(key)));

MmButton _button(WidgetTester tester, String key) =>
    tester.widget<MmButton>(find.byKey(ValueKey(key)));

Finder _inKey(String key, Finder matching) => find.descendant(
  of: find.byKey(ValueKey(key)),
  matching: matching,
  matchRoot: true,
);

DeveloperToolServices _real(_FakeTransport transport) => DeveloperToolServices(
  client: _NoLegacy(),
  metadataManager: ProtocolMetadataManagerService(transport),
);

void main() {
  testWidgets('⑤ 미리보기: 분류 막대 · 빠진 목록 · 새 행 먼저 · 구분 문구 · 만들기 꺼짐', (
    tester,
  ) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    await _tapKey(tester, 'mm-rail-recognition');
    // MMB: ⑤는 "템플릿 목록 · 미리보기"가 먼저 — 커버리지 화면은 전환 뒤(사용자 결정 2026-11-13 3).
    await tester.tap(find.text('커버리지 · 빠진 템플릿'));
    await tester.pumpAndSettle();

    // 분류 7개 막대 · 수.
    for (var index = 0; index < 7; index++) {
      expect(find.byKey(ValueKey('mm-recognition-bar-$index')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('mm-recognition-bar-7')), findsNothing);
    expect(
      _inKey('mm-recognition-bars', find.byType(MmPercentBar)),
      findsNWidgets(7),
    );
    expect(
      _inKey('mm-recognition-bar-4', find.textContaining('97.1%')),
      findsOneWidget,
    );

    // 빠진 것(기본) 8 · 새 학생 · 아이템 4 · 다시 만들기 권장 1 · 전체 11.
    const counts = {'missing': '8', 'added': '4', 'rebuild': '1', 'all': '11'};
    for (final MapEntry(:key, :value) in counts.entries) {
      expect(
        _chip(tester, 'mm-recognition-filter-$key').count,
        value,
        reason: key,
      );
    }
    // 새 학생 · 아이템 행이 먼저, "신규"로 강조.
    expect(
      _top(tester, 'mm-recognition-row-gap-portrait-10113') <
          _top(tester, 'mm-recognition-row-gap-weapon-10161'),
      isTrue,
    );
    expect(
      _inKey('mm-recognition-row-gap-name-10112', find.text('신규')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-recognition-row-gap-weapon-10161', find.text('신규')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('mm-recognition-row-gap-tile-5107')),
      findsNothing,
      reason: '빠진 것 필터: 화면 그림만 없는 줄은 빠진 템플릿이 아니다',
    );

    await _tapKey(tester, 'mm-recognition-filter-added');
    for (final id in [
      'gap-name-10112',
      'gap-portrait-10112',
      'gap-name-10113',
      'gap-portrait-10113',
    ]) {
      expect(find.byKey(ValueKey('mm-recognition-row-$id')), findsOneWidget);
    }
    expect(
      find.byKey(const ValueKey('mm-recognition-row-gap-weapon-10161')),
      findsNothing,
    );
    await _tapKey(tester, 'mm-recognition-filter-rebuild');
    expect(
      find.byKey(const ValueKey('mm-recognition-row-gap-tile-credit')),
      findsOneWidget,
    );
    expect(_inKey('mm-recognition-gaps', find.text('권장')), findsOneWidget);

    // 고른 항목: 템플릿과 화면 그림은 따로.
    await _tapKey(tester, 'mm-recognition-filter-missing');
    expect(
      _inKey('mm-recognition-detail', find.text('레이사(매지컬) · 이름')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-recognition-detail', find.text('템플릿 없음')),
      findsNWidgets(3),
    );
    expect(
      _inKey(
        'mm-recognition-distinction',
        find.textContaining('화면 그림 (UI 자산)', findRichText: true),
      ),
      findsOneWidget,
    );
    for (final key in [
      'mm-recognition-make-missing',
      'mm-recognition-make-one',
      'mm-recognition-capture',
    ]) {
      expect(_button(tester, key).onPressed, isNull, reason: key);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑤ 실제 모드: 백엔드 준비 전 · 구분 문구는 보임 · 호출 0 · 예시 자료 0', (tester) async {
    final transport = _fixtureTransport();
    await _pump(tester, _real(transport));
    await _tapKey(tester, 'mm-rail-recognition');
    expect(transport.requests, hasLength(1));
    await tester.tap(find.text('커버리지 · 빠진 템플릿'));
    await tester.pumpAndSettle();
    expect(
      _inKey('mm-recognition-coverage', find.text('백엔드 준비 전')),
      findsWidgets,
    );
    expect(
      find.byKey(const ValueKey('mm-recognition-distinction')),
      findsOneWidget,
    );
    expect(_chip(tester, 'mm-recognition-filter-missing').onChanged, isNull);
    expect(_button(tester, 'mm-recognition-make-missing').onPressed, isNull);
    _expectNoPreviewStrings();
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑥ 미리보기: L1만 일괄 승인 · L3 사유 필수 · 보류 · 기준 배포 고르기', (tester) async {
    final services = DeveloperToolServices.mockPreview();
    final source = services.preview as MockMetadataPreviewSource;
    await _pump(tester, services);
    await _tapKey(tester, 'mm-rail-diff');

    expect(_chip(tester, 'mm-diff-filter-pending').count, '7');
    // L1 일괄 승인: L1 대기 4개만 승인, L2 · L3 대기는 그대로.
    expect(_button(tester, 'mm-diff-approve-l1').onPressed, isNotNull);
    await _tapKey(tester, 'mm-diff-approve-l1');
    // MMC: 쓰기 전 확인 대화상자 — 취소하면 그대로, 저장하면 승인.
    await _tapKey(tester, 'mm-write-confirm-cancel');
    expect(_chip(tester, 'mm-diff-filter-pending').count, '7');
    await _tapKey(tester, 'mm-diff-approve-l1');
    await _tapKey(tester, 'mm-write-confirm-save');
    expect(_chip(tester, 'mm-diff-filter-pending').count, '3');
    for (final id in [
      'chg-stat-reisa-atk',
      'chg-stat-reisa-hp',
      'chg-stat-hoshino-def',
      'chg-favor-5107',
    ]) {
      expect(_inKey('mm-diff-row-$id', find.text('일괄')), findsOneWidget);
    }
    expect(
      _inKey('mm-diff-row-chg-reisa-group', find.text('승인 대기')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-diff-row-chg-name-weapon-1', find.text('승인 대기')),
      findsOneWidget,
    );
    expect(_button(tester, 'mm-diff-approve-l1').onPressed, isNull);

    // L3: 사유가 비면(공백만이어도) 승인 꺼짐.
    await _tapKey(tester, 'mm-diff-row-chg-reisa-group');
    expect(_button(tester, 'mm-diff-approve').onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('mm-diff-reason')), '   ');
    await tester.pump();
    expect(_button(tester, 'mm-diff-approve').onPressed, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('mm-diff-reason')),
      '저장소 students의 묶음 키가 레이사와 같음',
    );
    await tester.pump();
    expect(_button(tester, 'mm-diff-approve').onPressed, isNotNull);
    await _tapKey(tester, 'mm-diff-approve');
    await _tapKey(tester, 'mm-write-confirm-save');
    expect(
      _inKey(
        'mm-diff-row-chg-reisa-group',
        find.text('저장소 students의 묶음 키가 레이사와 같음'),
      ),
      findsOneWidget,
    );
    expect(_chip(tester, 'mm-diff-filter-pending').count, '2');

    // 보류는 사유 없이도 된다.
    await _tapKey(tester, 'mm-diff-row-chg-gift-4410');
    expect(_button(tester, 'mm-diff-hold').onPressed, isNotNull);
    await _tapKey(tester, 'mm-diff-hold');
    await _tapKey(tester, 'mm-write-confirm-save');
    expect(_chip(tester, 'mm-diff-filter-held').count, '1');
    expect(
      _inKey('mm-diff-row-chg-gift-4410', find.text('보류')),
      findsOneWidget,
    );

    // L2 한 줄 승인은 사유 선택.
    await _tapKey(tester, 'mm-diff-row-chg-name-weapon-1');
    expect(_button(tester, 'mm-diff-approve').onPressed, isNotNull);

    // 기준 배포 고르기: 더 오래된 배포면 변경이 늘어난다.
    expect(find.text('v7.0.3 · jp-1.72.1 (11-01)'), findsOneWidget);
    expect(_chip(tester, 'mm-diff-filter-all').count, '13');
    await tester.tap(_inKey('mm-diff-base', find.text('v7.0.2')));
    await tester.pumpAndSettle();
    expect(find.text('v7.0.2 · jp-1.72.0 (10-24)'), findsOneWidget);
    expect(_chip(tester, 'mm-diff-filter-all').count, '15');
    expect(
      find.byKey(const ValueKey('mm-diff-row-chg-stat-noa-def')),
      findsOneWidget,
    );
    // 메모리 쓰기는 그대로 이어진다.
    expect(
      _inKey('mm-diff-row-chg-gift-4410', find.text('보류')),
      findsOneWidget,
    );
    expect(source.isPreview, isTrue);
    expect(tester.takeException(), isNull);
  });

  test('⑥ Mock 쓰기 규칙: L3 빈 사유 · L1 아닌 일괄 승인은 거부', () async {
    final source = MockMetadataPreviewSource();
    await expectLater(
      source.approveChanges(['chg-gift-4410'], reason: '  '),
      throwsA(isA<MetadataPreviewReadOnly>()),
    );
    await expectLater(
      source.approveChanges(['chg-stat-reisa-atk', 'chg-gift-4410']),
      throwsA(isA<MetadataPreviewReadOnly>()),
    );
    await source.approveChanges(['chg-stat-reisa-atk', 'chg-stat-reisa-hp']);
    final review = await source.diffPage(const MmDiffQuery());
    final states = {
      for (final change in review!.data!.changes) change.id: change.state,
    };
    expect(states['chg-stat-reisa-atk'], MmChangeState.approved);
    expect(states['chg-gift-4410'], MmChangeState.pending);
    // 실제 모드(준비 전)는 쓰기를 모두 거부한다.
    const pending = PendingMetadataPreviewSource();
    await expectLater(
      pending.approveChanges(['chg-stat-reisa-atk']),
      throwsA(isA<MetadataPreviewReadOnly>()),
    );
    await expectLater(
      pending.holdChange('chg-gift-4410'),
      throwsA(isA<MetadataPreviewReadOnly>()),
    );
  });

  testWidgets('⑥ 실제 모드: 승인 · 보류 · 일괄 승인 · 기준 배포 고르기 꺼짐 · 호출 0 · 예시 자료 0', (
    tester,
  ) async {
    final transport = _fixtureTransport();
    await _pump(tester, _real(transport));
    await _tapKey(tester, 'mm-rail-diff');
    expect(transport.requests, hasLength(1));
    expect(_button(tester, 'mm-diff-approve-l1').onPressed, isNull);
    // MMB: 칩은 서버 facet이라 자료가 없으면(준비 전) 그리지 않는다.
    expect(find.byKey(const ValueKey('mm-diff-filter-pending')), findsNothing);
    expect(
      _inKey('mm-diff-base', find.byType(SkewSegmented<String>)),
      findsNothing,
    );
    expect(_inKey('mm-diff-detail', find.text('백엔드 준비 전')), findsOneWidget);
    _expectNoPreviewStrings();
    expect(tester.takeException(), isNull);
  });

  testWidgets('스위치 없는 Mock: ⑤ · ⑥은 빈 상태(예시 자료 0)', (tester) async {
    await _pump(tester, const DeveloperToolServices.mock());
    await _tapKey(tester, 'mm-rail-recognition');
    await _tapKey(tester, 'mm-rail-diff');
    expect(_button(tester, 'mm-diff-approve-l1').onPressed, isNull);
    _expectNoPreviewStrings();
    expect(tester.takeException(), isNull);
  });
}
