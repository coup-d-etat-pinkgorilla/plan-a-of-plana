// MMP1 화면 배치 점검: 세 모드(가짜 실제 백엔드 = 커밋된 contracts fixture · 빈 Mock · Mock 미리보기) ×
// 2560×1392 · 1920×1080 · 1400×900에서 아홉 탭 · ② 목록(고르기 전 · 고른 뒤) · 상세 · 별명 · 선물 · 성장 재화 ·
// ③ 아이템(행 고름)을 차례로 연다. 장면마다 넘침 · 예외 0을 단언한다(gate에 남는 회귀 시험).
//
// 촬영: 환경 변수 `MMP1_SHOT_DIR`가 있을 때만 장면마다 PNG를 그 폴더에 쓴다(golden 비교 · baseline 아님).
// 없으면 파일 쓰기 0이다. 글꼴은 늘 실제 글꼴(`loadGoldenFonts`)이라 시험과 촬영의 글자 폭이 같다.
// 실제 시간 대기 0(촬영의 PNG 인코딩 · 그림 디코드만 `runAsync`).
//
// MMP2: 장면마다 좁은 칸(폭 480 미만) 스크롤 레일이 세로인지(①), ① 배포 점검에서 도구 머리 배포 준비 배지 · 점검 타일 제목이
// 잘리지 않는지(② · ⑤)도 본다. 실제 모드는 그림 경로가 있는 아이템 행(`credits` · `gift_a`)을 골라 ④ 장면을 더 찍는다.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/tool_backend_client.dart';
import 'package:ba_planner_v7/developer_tools_main.dart';
import 'package:ba_planner_v7/ui/kit/diagonal_scrollbar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'goldens/golden_harness.dart';

Map<String, dynamic> _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

final Map<String, Object?> _responses = {
  for (final item
      in _json(
            '../contracts/fixtures/developer_tools_metadata_read_v1.json',
          )['cases']
          as List)
    ((item as Map)['request'] as Map)['method'] as String: item['response'],
  for (final item
      in _json(
            '../contracts/fixtures/developer_tools_metadata_manager_m1_v1.json',
          )['responses']
          as List)
    (item as Map)['method'] as String: item['message'],
};

/// 실제 백엔드 자리(레거시 + envelope 전송). 응답은 커밋된 fixture 그대로다.
class _Backend implements ToolBackend, ToolEnvelopeTransport {
  @override
  Future<Object?> send(Map<String, Object?> request) async {
    final method = request['method']! as String;
    final response = _responses[method];
    if (response == null) throw StateError('Unexpected $method');
    return jsonDecode(jsonEncode(response));
  }

  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const {},
  ]) async {
    if (method == 'metadata.debug.get') {
      return {
        'student_id': params['student_id'],
        'display_name': '가상 가',
        'template_name': 'test_a.png',
        'server': 'KR',
        'assets': {
          'portrait': true,
          'portrait_asset': null,
          'eleph': false,
          'eleph_asset': null,
          'match_found': 0,
          'match_total': 1,
        },
        'forms': <dynamic>[],
        'form_count': 0,
        'fields': <dynamic>[],
      };
    }
    throw StateError('Unexpected legacy $method');
  }
}

enum _Mode {
  real('real'),
  empty('empty'),
  preview('preview');

  const _Mode(this.file);

  final String file;

  DeveloperToolServices services() => switch (this) {
    _Mode.real => DeveloperToolServices.forClient(_Backend()),
    _Mode.empty => const DeveloperToolServices.mock(),
    _Mode.preview => DeveloperToolServices.mockPreview(),
  };

  /// 학생 상세를 열 때 고르는 학생(빈 Mock은 목록이 비어 있다).
  String? get studentId => switch (this) {
    _Mode.real => 'test_a',
    _Mode.empty => null,
    _Mode.preview => 'student_10112',
  };
}

const _boundaryKey = ValueKey('mmp1-shot-boundary');

final String? _shotDir = Platform.environment['MMP1_SHOT_DIR'];

/// 촬영 때만: id · 버전 칸의 고정폭 글꼴(`mmMonoStyle` Consolas)은 Windows 시스템 글꼴이라 asset에 없다. 있으면 읽어
/// 실제 앱과 같은 폭으로 찍는다(없으면 시험 글꼴 그대로). 시험(촬영 없음)은 이 글꼴을 읽지 않는다.
Future<void> _loadShotMonoFont() async {
  final windows = Platform.environment['WINDIR'];
  if (windows == null) return;
  final loader = FontLoader('Consolas');
  var any = false;
  for (final name in const ['consola.ttf', 'consolab.ttf']) {
    final file = File(
      '$windows${Platform.pathSeparator}Fonts'
      '${Platform.pathSeparator}$name',
    );
    if (!file.existsSync()) continue;
    final bytes = file.readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
    any = true;
  }
  if (any) await loader.load();
}

/// MMP2 ①: 좁은 칸(폭 [mmNarrowPaneWidth] 미만)의 스크롤 레일은 세로다(사선 레일이 수 · 배지 위를 지나지 않게).
void _expectNarrowRailsVertical(WidgetTester tester, String name) {
  for (final element in find.byType(DiagonalScrollbar).evaluate()) {
    final width = element.size!.width;
    final scrollbar = element.widget as DiagonalScrollbar;
    if (width >= mmNarrowPaneWidth && scrollbar.keyPrefix != 'mm-overview') {
      continue;
    }
    expect(
      scrollbar.trackPoint,
      mmVerticalTrackPoint,
      reason: '$name ${scrollbar.keyPrefix} 폭 $width',
    );
  }
}

/// [scope] 안 [finder] 글이 말줄임 없이 다 보인다.
void _expectWhole(WidgetTester tester, Finder finder, String reason) {
  expect(finder, findsWidgets, reason: reason);
  for (final element in finder.evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    expect(paragraph.didExceedMaxLines, isFalse, reason: reason);
  }
}

/// MMP2 ② · ⑤: ① 배포 점검에서 도구 머리의 배포 준비 배지와 점검 타일 제목이 잘리지 않는다
/// (1400 Mock 미리보기에서 "막…" · "b. 출처 · 생성 파일 · 계산 …"이었다).
void _expectOverviewHeads(WidgetTester tester, String name, _Mode mode) {
  // 실제 모드의 배포 준비 배지는 서버 글(긴 문장)이라 말줄임 + 툴팁이 정해진 모양이다 — Mock 미리보기만 본다.
  if (mode == _Mode.preview) {
    _expectWhole(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('mm-head-release')),
        matching: find.byType(Text),
      ),
      '$name 배포 준비 배지',
    );
  }
  for (final id in const ['a', 'b', 'c', 'd']) {
    final tile = find.byKey(ValueKey('mm-check-$id'));
    if (tile.evaluate().isEmpty) continue;
    _expectWhole(
      tester,
      find.descendant(
        of: tile,
        matching: find.byWidgetPredicate(
          (widget) => widget is Text && (widget.data ?? '').startsWith('$id. '),
        ),
      ),
      '$name 점검 타일 $id 제목',
    );
  }
}

/// 장면 하나를 확인하고(넘침 · 예외 0), 촬영 폴더가 있으면 PNG로 쓴다.
Future<void> _scene(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: name);
  _expectNarrowRailsVertical(tester, name);
  final dir = _shotDir;
  if (dir == null) return;
  await settleGoldenScene(tester);
  expect(tester.takeException(), isNull, reason: name);
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_boundaryKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File('$dir${Platform.pathSeparator}$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
  });
}

Future<void> _pump(WidgetTester tester, _Mode mode, Size size) async {
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    debugPrint(details.toString());
    previous?.call(details);
  };
  addTearDown(() => FlutterError.onError = previous);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundaryKey,
      child: DeveloperToolApp.services(
        toolId: 'metadata-manager',
        services: mode.services(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  expect(finder, findsOneWidget, reason: key);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Finder _keysStarting(String prefix) => find.byWidgetPredicate(
  (widget) =>
      widget.key is ValueKey<String> &&
      (widget.key! as ValueKey<String>).value.startsWith(prefix),
);

/// 아홉 탭과 학생 · 아이템 하위 장면을 차례로 연다.
Future<void> _sweep(WidgetTester tester, _Mode mode, String prefix) async {
  Future<void> scene(String name) => _scene(tester, '${prefix}_$name');

  await scene('01-overview');
  _expectOverviewHeads(tester, '${prefix}_01-overview', mode);
  await _tapKey(tester, 'mm-rail-students');
  await scene('02a-students');
  if (mode.studentId case final id?) {
    await _tapKey(tester, 'mm-student-row-$id');
    await scene('02b-students-selected');
    for (final (key, name) in const [
      ('mm-summary-detail', '02c-detail'),
      ('mm-summary-aliases', '02d-aliases'),
      ('mm-summary-gifts', '02e-gifts'),
      ('mm-summary-growth', '02f-growth'),
    ]) {
      await _tapKey(tester, key);
      await scene(name);
      await _tapKey(tester, 'mm-students-back');
    }
  }
  await _tapKey(tester, 'mm-rail-items');
  await scene('03a-items');
  final rows = _keysStarting('mm-items-row-');
  if (rows.evaluate().isNotEmpty) {
    await tester.tap(rows.first);
    await tester.pumpAndSettle();
    await scene('03b-items-selected');
  }
  // MMP2 ④: 실제 모드에서 그림 경로가 있는 행(fixture `credits` = 번들에 있는 그림,
  // `gift_a` = 번들에 없는 그림 → GameImage 실패 표시).
  if (mode == _Mode.real) {
    for (final id in const ['credits', 'gift_a']) {
      await _tapKey(tester, 'mm-items-row-$id');
      await scene('03c-items-art-$id');
    }
  }
  for (final (key, name) in const [
    ('mm-rail-install-links', '04-install-links'),
    ('mm-rail-recognition', '05-recognition'),
    ('mm-rail-diff', '06-diff'),
    ('mm-rail-sources', '07-sources'),
    ('mm-rail-updates', '08-updates'),
    ('mm-rail-release', '09-release'),
  ]) {
    await _tapKey(tester, key);
    await scene(name);
  }
}

void main() {
  setUpAll(() async {
    await loadGoldenFonts();
    if (_shotDir != null) await _loadShotMonoFont();
  });

  const sizes = [Size(2560, 1392), Size(1920, 1080), Size(1400, 900)];
  for (final size in sizes) {
    final sizeName = '${size.width.toInt()}x${size.height.toInt()}';
    for (final mode in _Mode.values) {
      testWidgets(
        '$sizeName ${mode.file}: 아홉 탭 · 학생 · 아이템 장면 넘침 · 예외 0',
        (tester) async {
          await _pump(tester, mode, size);
          await _sweep(tester, mode, '${sizeName}_${mode.file}');
        },
        variant: goldenPlatform,
      );
    }
  }
}
