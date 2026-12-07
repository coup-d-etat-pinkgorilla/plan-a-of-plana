// MM1 도구 틀 · ① 배포 점검 시험(시안 MM-Overview · MM-Overview-Ready): 레일 9탭 순서 · 첫 화면 ①, 묶음 6개 · 수 · 가기 버튼,
// 경고 확인함(사유 필수) → 막힘 0 + 경고 모두 확인함일 때만 ⑨ 배포 버튼, Ready 장면, 실제 모드(잠금만 실제 · 나머지 준비 전 ·
// 예시 자료 0), 스위치 없는 Mock = 빈 상태. 실제 시간 대기 0(가짜 전송 · Mock 미리보기는 즉시 끝나는 Future).
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/metadata_manager_page.dart';
import 'package:ba_planner_v7/developer_tools/metadata_manager_service.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_preview_mock.dart';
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

class _LegacyClient implements ToolBackend {
  final calls = <String>[];

  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async {
    calls.add(method);
    throw StateError('Unexpected legacy method $method');
  }
}

/// Mock 예시 자료의 대표 문자열(실제 모드 · 빈 Mock 화면에 있으면 안 된다).
const _previewStrings = [
  '레이사(매지컬)',
  'jp-1.73.0-e2baf70e',
  'jp-1.74.0-91c3d05a',
  '11-03 21:12',
  'v7.0.3',
  'calc-jp-1.73.0',
  '노아(파자마)',
  'r412',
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
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

TonalButton _release(WidgetTester tester) => tester.widget<TonalButton>(
  find.byKey(const ValueKey('mm-overview-release')),
);

Future<void> _acknowledge(WidgetTester tester, String id, String reason) async {
  await _tapKey(tester, 'mm-ack-open-$id');
  // 사유가 비면 확인함을 누를 수 없다.
  expect(
    tester.widget<MmButton>(find.byKey(ValueKey('mm-ack-$id'))).onPressed,
    isNull,
  );
  await tester.enterText(find.byKey(ValueKey('mm-ack-reason-$id')), reason);
  await tester.pump();
  await _tapKey(tester, 'mm-ack-$id');
  // MMC: 쓰기 전 확인 대화상자(Mock은 메모리에만 반영) → 저장.
  expect(find.byKey(const ValueKey('mm-write-confirm')), findsOneWidget);
  expect(find.text('Mock 미리보기 · 메모리에만 반영합니다(파일에 쓰지 않음)'), findsOneWidget);
  await _tapKey(tester, 'mm-write-confirm-save');
}

void main() {
  testWidgets('레일 9탭 순서 · 묶음 · 첫 화면은 ① 배포 점검', (tester) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    expect(MetadataManagerTab.values.map(metadataManagerTabLabel), [
      '① 배포 점검',
      '② 학생',
      '③ 아이템 · 재화',
      '④ 게임 폴더 연결',
      '⑤ 인식 템플릿',
      '⑥ 변경 검토',
      '⑦ 출처',
      '⑧ 업데이트',
      '⑨ 배포',
    ]);
    final tops = [
      for (final tab in MetadataManagerTab.values)
        tester.getTopLeft(find.byKey(ValueKey('mm-rail-${tab.keyName}'))).dy,
    ];
    expect([...tops]..sort(), tops, reason: '위에서 아래로 ① → ⑨');
    for (final group in ['점검', '메타데이터', '연결 · 인식', '갱신 · 배포']) {
      expect(find.text(group), findsOneWidget);
    }
    expect(find.text('배포자 전용 개발 도구'), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-overview')), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-preview-chip')), findsOneWidget);
    // 도구 머리(미리보기 예시): 저장소 · 잠금 · 게임 설치 · 마지막 점검 · 배포 준비.
    expect(find.text('메타데이터 관리 도구'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-head-lock')),
        matching: find.text('jp-1.73.0-e2baf70e'),
      ),
      findsOneWidget,
    );
    expect(find.text('JP 찾음'), findsOneWidget);
    expect(find.text('Steam 찾음'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-head-release')),
        matching: find.text('막힘 2'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('묶음 6개 · 수 · 가장 큰 문제 · 가기 버튼이 해당 탭으로', (tester) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    for (final id in ['a', 'b', 'c', 'd', 'e', 'f']) {
      expect(find.byKey(ValueKey('mm-check-$id')), findsOneWidget, reason: id);
    }
    expect(find.text('a. 누락 · 미연결'), findsOneWidget);
    expect(find.text('b. 출처 · 생성 파일 · 계산 데이터'), findsOneWidget);
    expect(find.text('c. 버전 · 잠금'), findsOneWidget);
    expect(find.text('d. 지난 배포 대비 변경'), findsOneWidget);
    expect(find.text('e. 인식 템플릿 커버리지'), findsOneWidget);
    expect(find.text('f. 배포 동봉물 · 개인정보'), findsOneWidget);
    expect(find.text('막힘 2 · 경고 6 — 배포 전에 막힘을 해결하세요'), findsOneWidget);
    expect(
      find.text(
        '점검 33개 중 통과 24 · 경고 6 · 막힘 2 · 모름 1 · 기준 배포 v7.0.3 (jp-1.72.1) · 점검 11-03 21:12 · 걸린 시간 48초',
      ),
      findsOneWidget,
    );
    Finder inTile(String id, String text) => find.descendant(
      of: find.byKey(ValueKey('mm-check-$id')),
      matching: find.text(text),
    );
    expect(inTile('a', '막힘 1'), findsOneWidget);
    expect(inTile('a', '경고 1'), findsOneWidget);
    expect(inTile('a', '통과 6'), findsOneWidget);
    expect(inTile('c', '경고 1'), findsOneWidget);
    expect(inTile('c', '통과 5'), findsOneWidget);
    expect(inTile('f', '모름 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-check-a-top')), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-check-runs')), findsOneWidget);
    expect(find.text('KR에 없는 그림 1 새로 생김 · 생성 파일 불일치 새로 생김'), findsOneWidget);

    const targets = {
      'a': ('students', 'mm-students'),
      'b': ('sources', 'metadata-manager-sources'),
      'c': ('updates', 'metadata-manager-updates-placeholder'),
      'd': ('diff', 'mm-placeholder-diff'),
      'e': ('recognition', 'mm-placeholder-recognition'),
      'f': ('release', 'metadata-manager-release-placeholder'),
    };
    for (final MapEntry(key: id, value: (_, body)) in targets.entries) {
      await _tapKey(tester, 'mm-rail-overview');
      await _tapKey(tester, 'mm-check-$id-go');
      expect(find.byKey(ValueKey(body)), findsOneWidget, reason: id);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('경고 확인함은 사유가 필요하고, 막힘이 있으면 배포 버튼은 꺼져 있다', (tester) async {
    final services = DeveloperToolServices.mockPreview();
    final source = services.preview as MockMetadataPreviewSource;
    await _pump(tester, services);
    expect(_release(tester).onPressed, isNull);

    await _tapKey(tester, 'mm-ack-open-b-kr-manual');
    await _tapKey(tester, 'mm-ack-cancel-b-kr-manual');
    expect(source.acknowledged, isEmpty);

    await _acknowledge(tester, 'b-kr-manual', 'KR 다음 패치 공지 뒤에 갱신');
    expect(source.acknowledged, {'b-kr-manual': 'KR 다음 패치 공지 뒤에 갱신'});
    expect(find.text('확인함'), findsOneWidget);
    expect(find.textContaining('KR 다음 패치 공지 뒤에 갱신'), findsOneWidget);
    expect(find.textContaining('(확인함 1)'), findsOneWidget);

    for (final id in [
      'a-korean-names',
      'c-lock-latest',
      'd-l3',
      'e-new-templates',
      'e-under-98',
    ]) {
      await _acknowledge(tester, id, '사유 $id');
    }
    expect(source.acknowledged, hasLength(6));
    expect(find.textContaining('(모두 확인함 · 사유 6줄)'), findsOneWidget);
    // 경고를 모두 확인해도 막힘 2가 남아 있으면 배포로 갈 수 없다.
    expect(_release(tester).onPressed, isNull);
    expect(
      find.text("막힘 0 · 경고를 모두 확인해야 ⑨ 배포의 '배포본 만들기'가 켜집니다"),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ready 장면: 막힘 0 + 경고 모두 확인함일 때만 ⑨ 배포로 간다', (tester) async {
    final services = DeveloperToolServices.mockPreview();
    await _pump(tester, services);
    await tester.tap(find.text('점검 통과'));
    await tester.pumpAndSettle();
    expect(find.text('막힘 0 · 경고 2 — 경고를 확인하면 배포할 수 있습니다'), findsOneWidget);
    expect(_release(tester).onPressed, isNull);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-head-lock')),
        matching: find.text('jp-1.74.0-91c3d05a'),
      ),
      findsOneWidget,
    );

    await _acknowledge(
      tester,
      'b-kr-manual',
      'KR 다음 패치 공지 뒤에 갱신 — 이번 배포는 지난 값 유지',
    );
    expect(_release(tester).onPressed, isNull, reason: '경고 하나가 남았다');
    await _acknowledge(tester, 'e-new-templates', '노아(파자마) 템플릿은 다음 배포');
    expect(find.text('막힘 0 · 경고 2 모두 확인함 — 배포할 수 있습니다'), findsOneWidget);
    expect(_release(tester).onPressed, isNotNull);
    expect(_release(tester).variant, TonalButtonVariant.primary);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-head-release')),
        matching: find.text('준비됨'),
      ),
      findsOneWidget,
    );
    expect(find.text('열림'), findsOneWidget, reason: '레일 ⑨ 배지');

    await _tapKey(tester, 'mm-overview-release');
    expect(
      find.byKey(const ValueKey('metadata-manager-release-placeholder')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('실제 모드: 잠금 고정 버전만 실제 값, 나머지 묶음은 준비 전 · 예시 자료 0', (tester) async {
    final fixture = _fixture();
    final transport = _FakeTransport({
      for (final item in fixture['responses'] as List)
        (item as Map)['method'] as String: item['message'],
    });
    final legacy = _LegacyClient();
    await _pump(
      tester,
      DeveloperToolServices(
        client: legacy,
        metadataManager: ProtocolMetadataManagerService(transport),
      ),
    );
    expect(transport.requests.map((request) => request['method']), [
      'store.status',
    ]);
    expect(legacy.calls, isEmpty, reason: '① 배포 점검은 레거시 메서드를 부르지 않는다');
    expect(find.byKey(const ValueKey('mm-preview-chip')), findsNothing);
    expect(find.text('실제 백엔드 — 배포 점검 묶음 대부분이 백엔드 준비 전입니다'), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-check-item-c-store')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('mm-check-item-c-lock-jp')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-check-c')),
        matching: find.text('jp-test-a'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-head-lock')),
        matching: find.text('jp-test-a'),
      ),
      findsOneWidget,
    );
    for (final id in ['a', 'b', 'd', 'e', 'f']) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey('mm-check-$id')),
          matching: find.text('백엔드 준비 전'),
        ),
        findsWidgets,
        reason: id,
      );
    }
    expect(find.byKey(const ValueKey('mm-ack-open-c-store')), findsNothing);
    expect(_release(tester).onPressed, isNull);
    expect(find.text('JP —'), findsOneWidget);
    _expectNoPreviewStrings();
    expect(tester.takeException(), isNull);
  });

  testWidgets('스위치 없는 Mock: 지금처럼 미연결 · 빈 상태 · 예시 자료 0', (tester) async {
    await _pump(tester, const DeveloperToolServices.mock());
    expect(find.text('mock 모드'), findsOneWidget);
    expect(find.byKey(const ValueKey('mm-preview-chip')), findsNothing);
    expect(find.text('mock 모드 — 배포 점검 자료를 읽지 않았습니다'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('mm-head-store')),
        matching: find.text('미연결'),
      ),
      findsOneWidget,
    );
    expect(_release(tester).onPressed, isNull);
    for (final tab in MetadataManagerTab.values) {
      await _tapKey(tester, 'mm-rail-${tab.keyName}');
    }
    _expectNoPreviewStrings();
    expect(tester.takeException(), isNull);
  });
}
