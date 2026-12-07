// MM2 ⑦ 출처 · ⑧ 업데이트 · ⑨ 배포 시험(시안 MM-Sources-Update · MM-Release).
// ⑦ 실제 모드의 `store.status` · `store.versions` · `store.diff`(from · to · report) 호출 · 표시가 MM1 전과 같음, 미리보기 저장소 요약 · 키 가림,
// ⑧ 앞 단계가 초록일 때만 다음 버튼 · 실제 모드 단계 실행 꺼짐, ⑨ ① 막힘 · 경고 미확인이면 만들기 꺼짐 → ①에서 확인함 뒤 켜짐,
// ⑥ 승인 → 릴리스 노트 초안, 동봉물 체크, 만든 뒤 상태, 실제 모드 만들기 꺼짐 · 예시 자료 0. 실제 시간 대기 0.
import 'dart:convert';
import 'dart:io';

import 'package:ba_planner_v7/developer_tools/metadata_manager_service.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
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
  r'D:\ba-client-data',
  '1단계 뒤',
  'kr_manual',
  'sha256 7c1e',
  '추출 2,604 파일',
  'snap-jp-1.74.0-01',
  'first-run-extract.json',
  'BAPlanner-example',
  '새 학생 — 레이사(매지컬)',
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

/// ① 경고 확인함(MM1 ① 화면 그대로).
Future<void> _acknowledge(WidgetTester tester, String id, String reason) async {
  await _tapKey(tester, 'mm-ack-open-$id');
  await tester.enterText(find.byKey(ValueKey('mm-ack-reason-$id')), reason);
  await tester.pump();
  await _tapKey(tester, 'mm-ack-$id');
  // MMC: 쓰기 전 확인 대화상자 → 저장.
  await _tapKey(tester, 'mm-write-confirm-save');
}

void main() {
  testWidgets(
    '⑦ 실제 모드: store.status · store.versions · store.diff 호출 · 표시가 MM1 전과 같다',
    (tester) async {
      final transport = _fixtureTransport();
      await _pump(tester, _real(transport));
      await _tapKey(tester, 'mm-rail-sources');
      expect(transport.requests, [
        {'version': 1, 'method': 'store.status', 'params': <String, Object?>{}},
        {'version': 1, 'method': 'store.status', 'params': <String, Object?>{}},
        {
          'version': 1,
          'method': 'store.versions',
          'params': <String, Object?>{},
        },
      ]);
      for (final key in [
        'metadata-manager-sources',
        'metadata-manager-store-connected',
        'metadata-manager-missing-addressables-catalog',
        'metadata-manager-pin-jp',
        'metadata-manager-extract-0',
        'metadata-manager-version-jp-jp-test-a',
        'metadata-manager-version-jp-jp-test-b',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      expect(find.text('TEST_ONLY_TEMP_STORE'), findsOneWidget);
      expect(find.text('lock 고정'), findsOneWidget);
      expect(
        _inKey('metadata-manager-pin-jp', find.text('jp-test-a')),
        findsOneWidget,
      );
      expect(
        _inKey('metadata-manager-extract-0', find.text('exceldb-json')),
        findsOneWidget,
      );

      await _tapKey(tester, 'metadata-manager-diff-read');
      expect(transport.requests.last, {
        'version': 1,
        'method': 'store.diff',
        'params': {
          'from': {'server': 'jp', 'version_id': 'jp-test-a'},
          'to': {'server': 'jp', 'version_id': 'jp-test-b'},
        },
      });
      expect(
        find.byKey(const ValueKey('metadata-manager-diff-available')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('metadata-manager-diff-l1-GameAssembly.dll')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey(
            'metadata-manager-diff-l2-exceldb-json-CharacterExcel.json',
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('NOT_COMPUTED'), findsOneWidget);
      expect(
        find.text(
          '범위: existing-report-only; intersection kinds; no stable-ID or L3 inference',
        ),
        findsOneWidget,
      );

      // 기존 메서드에 없는 것은 준비 전 · 키 값 자리 없음.
      expect(
        _inKey('mm-sources-checks', find.text('백엔드 준비 전')),
        findsOneWidget,
      );
      expect(
        _inKey('mm-sources-generated', find.text('백엔드 준비 전')),
        findsOneWidget,
      );
      expect(find.byType(MmMasked), findsNothing);
      expect(transport.requests, hasLength(4));
      _expectNoPreviewStrings();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('⑦ 미리보기: 저장소 연결 · 최신과 차이 · 키 가림 · 자료 종류 · 검증, 기존 메서드 자리는 그대로', (
    tester,
  ) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    await _tapKey(tester, 'mm-rail-sources');
    expect(
      _inKey('mm-sources-store-preview', find.text(r'D:\ba-client-data')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-sources-store-preview', find.text('1단계 뒤')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-sources-store-preview', find.text('설정됨')),
      findsOneWidget,
    );
    expect(find.byType(MmMasked), findsOneWidget);
    for (final kind in [
      'students',
      'items',
      'gifts',
      'growth_cost',
      'equipment',
      'catalog',
      'aliases',
      'kr_manual',
    ]) {
      expect(find.byKey(ValueKey('mm-sources-kind-$kind')), findsOneWidget);
    }
    expect(
      _inKey('mm-sources-kind-kr_manual', find.text('갱신 필요 3')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-sources-checks', find.text('8 · ③에서 채움')),
      findsOneWidget,
    );
    expect(_button(tester, 'mm-sources-regenerate').onPressed, isNull);
    // 등록된 버전 · 차이는 지금 Mock 그대로(예시를 섞지 않음).
    expect(
      find.byKey(const ValueKey('mm-sources-existing-note')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('metadata-manager-versions-error')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('metadata-manager-diff-unavailable')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑧ 미리보기: 앞 단계가 초록일 때만 다음 버튼이 켜진다', (tester) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    await _tapKey(tester, 'mm-rail-updates');
    expect(find.text('진행 4 / 7'), findsOneWidget);
    for (final number in [1, 2, 3, 4]) {
      expect(_inKey('mm-update-step-$number', find.text('완료')), findsOneWidget);
      expect(find.byKey(ValueKey('mm-update-run-$number')), findsNothing);
    }
    expect(_button(tester, 'mm-update-run-5').onPressed, isNotNull);
    expect(_button(tester, 'mm-update-run-6').onPressed, isNull);
    expect(_button(tester, 'mm-update-run-7').onPressed, isNull);
    expect(_inKey('mm-update-step-5', find.text('할 차례')), findsOneWidget);
    expect(_inKey('mm-update-step-6', find.text('잠김')), findsOneWidget);
    expect(
      _inKey('mm-head-lock', find.text('jp-1.73.0-e2baf70e')),
      findsOneWidget,
    );

    await _tapKey(tester, 'mm-update-run-5');
    expect(find.text('진행 5 / 7'), findsOneWidget);
    expect(_inKey('mm-update-step-5', find.text('완료')), findsOneWidget);
    expect(_button(tester, 'mm-update-run-6').onPressed, isNotNull);
    expect(_button(tester, 'mm-update-run-7').onPressed, isNull);
    expect(_inKey('mm-rail-updates', find.text('5/7')), findsOneWidget);
    expect(
      _inKey('mm-head-lock', find.text('jp-1.74.0-91c3d05a')),
      findsOneWidget,
      reason: '잠금 갱신이 끝나면 도구 머리의 잠금 버전도 바뀐다(메모리)',
    );

    await _tapKey(tester, 'mm-update-run-6');
    expect(_button(tester, 'mm-update-run-7').onPressed, isNotNull);
    await _tapKey(tester, 'mm-update-run-7');
    expect(find.text('진행 7 / 7'), findsOneWidget);

    // 끝난 단계의 로그 · 산출물 해시.
    await _tapKey(tester, 'mm-update-log-2');
    expect(_inKey('mm-update-detail', find.text('2단계 · 추출')), findsOneWidget);
    expect(
      _inKey(
        'mm-update-log',
        find.textContaining('sha256 7c1e…a04f', findRichText: true),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑧ 실제 모드: 단계 이름만 · 상태 — · 단계 실행 모두 꺼짐 · 예시 자료 0', (tester) async {
    final transport = _fixtureTransport();
    await _pump(tester, _real(transport));
    await _tapKey(tester, 'mm-rail-updates');
    // MMB: 7단계 자리 표시를 없앴다 — 서버 계획이 없으면 단계도 그리지 않는다(단계 수 · 이름은 서버 plan 그대로).
    expect(find.byKey(const ValueKey('mm-updates-pending')), findsOneWidget);
    for (var number = 1; number <= 7; number++) {
      expect(
        find.byKey(ValueKey('mm-update-run-$number')),
        findsNothing,
        reason: '$number',
      );
    }
    expect(find.text('진행 —'), findsOneWidget);
    expect(_inKey('mm-update-detail', find.text('백엔드 준비 전')), findsOneWidget);
    expect(transport.requests, hasLength(1));
    _expectNoPreviewStrings();
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑨ 미리보기: ① 통과 · 동봉물 확인일 때만 만들기, ⑥ 승인 → 릴리스 노트, 만든 뒤', (
    tester,
  ) async {
    await _pump(tester, DeveloperToolServices.mockPreview());
    await _tapKey(tester, 'mm-rail-release');
    // 점검 막힘 장면: 막힘 2.
    expect(_button(tester, 'mm-release-build').onPressed, isNull);
    expect(
      _inKey('mm-release-gate', find.textContaining('막힘 2')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-release-notes', find.text('· 새 학생 — 레이사(매지컬)')),
      findsOneWidget,
    );
    const groupLine = '· 레이사(매지컬)은 레이사와 같은 폼 묶음 (인연 · 선물 선호 공유)';
    expect(_inKey('mm-release-notes', find.text(groupLine)), findsNothing);

    // ⑥에서 L3 승인 → 릴리스 노트 초안에 들어온다.
    await _tapKey(tester, 'mm-rail-diff');
    await _tapKey(tester, 'mm-diff-row-chg-reisa-group');
    await tester.enterText(
      find.byKey(const ValueKey('mm-diff-reason')),
      '저장소 students의 묶음 키가 레이사와 같음',
    );
    await tester.pump();
    await _tapKey(tester, 'mm-diff-approve');
    await _tapKey(tester, 'mm-write-confirm-save');
    await _tapKey(tester, 'mm-rail-release');
    expect(_inKey('mm-release-notes', find.text(groupLine)), findsOneWidget);

    // 점검 통과 장면: 경고 2를 확인하기 전에는 꺼짐.
    await tester.tap(_inKey('mm-preview-scene', find.text('점검 통과')));
    await tester.pumpAndSettle();
    expect(_button(tester, 'mm-release-build').onPressed, isNull);
    expect(
      _inKey('mm-release-gate', find.textContaining('경고 2개 확인 안 함')),
      findsOneWidget,
    );

    // ①에서 확인함 → 켜짐, 확인한 경고가 노트에 사유와 함께.
    await _tapKey(tester, 'mm-rail-overview');
    await _acknowledge(tester, 'b-kr-manual', 'KR 다음 패치 공지 뒤에 갱신');
    await _tapKey(tester, 'mm-rail-release');
    expect(_button(tester, 'mm-release-build').onPressed, isNull);
    await _tapKey(tester, 'mm-rail-overview');
    await _acknowledge(tester, 'e-new-templates', '노아(파자마) 템플릿은 다음 배포');
    await _tapKey(tester, 'mm-rail-release');
    expect(_button(tester, 'mm-release-build').onPressed, isNotNull);
    expect(
      _inKey('mm-release-gate', find.textContaining('경고 2 모두 확인함')),
      findsOneWidget,
    );
    expect(
      _inKey('mm-release-notes', find.textContaining('KR 다음 패치 공지 뒤에 갱신')),
      findsOneWidget,
    );

    // 동봉물 확인 하나를 끄면 꺼진다(MMC: 체크마다 확인 대화상자 → 저장).
    await _tapKey(tester, 'mm-release-bundle-license');
    await _tapKey(tester, 'mm-write-confirm-save');
    expect(_button(tester, 'mm-release-build').onPressed, isNull);
    await _tapKey(tester, 'mm-release-bundle-license');
    await _tapKey(tester, 'mm-write-confirm-save');
    expect(_button(tester, 'mm-release-build').onPressed, isNotNull);

    // 만든 뒤(메모리 — 파일 쓰기 0).
    expect(find.byKey(const ValueKey('mm-release-built')), findsNothing);
    expect(
      _inKey('mm-release-artifacts', find.text('만들기 전')),
      findsNWidgets(4),
    );
    await _tapKey(tester, 'mm-release-build');
    expect(find.byKey(const ValueKey('mm-release-built')), findsOneWidget);
    expect(_inKey('mm-release-artifacts', find.text('만듦')), findsNWidgets(4));
    expect(
      _inKey('mm-release-artifacts', find.text('84.2 MB')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('⑨ 실제 모드: 만들기 꺼짐 · ① 판정 없음 · 준비 전 · 예시 자료 0', (tester) async {
    final transport = _fixtureTransport();
    await _pump(tester, _real(transport));
    await _tapKey(tester, 'mm-rail-release');
    expect(_button(tester, 'mm-release-build').onPressed, isNull);
    expect(
      _inKey('mm-release-gate', find.textContaining('백엔드 준비 전')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('mm-release-notes')), findsNothing);
    expect(find.byKey(const ValueKey('mm-release-built')), findsNothing);
    expect(transport.requests, hasLength(1));
    _expectNoPreviewStrings();
    expect(tester.takeException(), isNull);
  });

  testWidgets('스위치 없는 Mock: ⑦ · ⑧ · ⑨는 지금 빈 상태(예시 자료 0)', (tester) async {
    await _pump(tester, const DeveloperToolServices.mock());
    await _tapKey(tester, 'mm-rail-sources');
    expect(
      find.byKey(const ValueKey('metadata-manager-status-error')),
      findsOneWidget,
    );
    expect(find.text('저장소 미연결'), findsNWidgets(2));
    await _tapKey(tester, 'mm-rail-updates');
    await _tapKey(tester, 'mm-rail-release');
    expect(_button(tester, 'mm-release-build').onPressed, isNull);
    _expectNoPreviewStrings();
    expect(tester.takeException(), isNull);
  });
}
