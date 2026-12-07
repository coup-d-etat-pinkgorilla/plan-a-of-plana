// DBG0: 화면 요소 이름표 디버그 표시(사용자 요청 2026-11-01 — Ctrl+Shift+D · 이름표 전부 + 마우스 강조 · 표시만).
//
// 작은 시험 화면(MaterialApp `builder`에 앱과 같은 자리로 감싼다)으로 켜고 끄기 · 입력 그대로 · 수집 · 제외 · route · 강조 ·
// 가림 · 꺼짐 비용 0을 보고, 마지막에 실제 앱 루트(BAPlannerApp + Mock)에 붙었는지 본다. 실제 시간 대기는 없다.
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/debug/debug_label_collector.dart';
import 'package:ba_planner_v7/ui/debug/debug_label_host.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _surface(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

/// Ctrl+Shift+D 한 번, 그리고 그 프레임 · 수집 뒤 프레임.
Future<void> _toggle(
  WidgetTester tester, {
  bool control = true,
  bool shift = true,
  bool alt = false,
}) async {
  if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  if (alt) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
  if (alt) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
  await tester.pump();
}

DebugLabelLayer _layer(WidgetTester tester) =>
    tester.widget<DebugLabelLayer>(find.byType(DebugLabelLayer));

Set<String> _names(WidgetTester tester) => {
  for (final entry in _layer(tester).entries) entry.name,
};

List<String> _chipLabels(WidgetTester tester) => [
  for (final chip in tester.widgetList<DebugLabelChip>(
    find.byType(DebugLabelChip),
  ))
    chip.label,
];

Widget _app({required Widget home, GlobalKey<NavigatorState>? navigatorKey}) =>
    MaterialApp(
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      builder: (context, child) =>
          DebugLabelHost(child: child ?? const SizedBox.shrink()),
      home: home,
    );

Widget _box(String? name, {double width = 120, double height = 60}) => SizedBox(
  key: name == null ? null : ValueKey(name),
  width: width,
  height: height,
  child: const ColoredBox(color: Color(0xFF334455)),
);

/// 이름 있는 요소 셋 · 이름 없는 요소 · 다른 종류 key · 버튼 · 텍스트 칸.
class _Page extends StatefulWidget {
  const _Page();

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  int taps = 0;
  final controller = TextEditingController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    child: Stack(
      children: [
        Positioned(left: 20, top: 20, child: _box('dbg0-a')),
        Positioned(left: 300, top: 20, child: _box('dbg0-b')),
        Positioned(left: 600, top: 20, child: _box('dbg0-c')),
        Positioned(left: 20, top: 200, child: _box(null)),
        Positioned(
          left: 300,
          top: 200,
          child: SizedBox(
            key: const ValueKey(7),
            width: 50,
            height: 50,
            child: _box(null),
          ),
        ),
        Positioned(
          left: 20,
          top: 400,
          child: GestureDetector(
            onTap: () => setState(() => taps += 1),
            child: Container(
              width: 160,
              height: 60,
              color: const Color(0xFF225522),
              child: Text('taps $taps'),
            ),
          ),
        ),
        Positioned(
          left: 300,
          top: 400,
          width: 300,
          child: TextField(controller: controller),
        ),
      ],
    ),
  );
}

void main() {
  testWidgets('기본은 꺼져 있고 Ctrl+Shift+D로만 켜고 끈다', (tester) async {
    await _surface(tester, const Size(1200, 800));
    await tester.pumpWidget(_app(home: const _Page()));
    expect(find.byType(DebugLabelLayer), findsNothing);
    expect(find.text(DebugLabelHost.notice), findsNothing);

    // 다른 조합은 켜지 않는다.
    await _toggle(tester, shift: false);
    await _toggle(tester, control: false);
    await _toggle(tester, alt: true);
    expect(find.byType(DebugLabelLayer), findsNothing);

    await _toggle(tester);
    expect(find.byType(DebugLabelLayer), findsOneWidget);
    expect(find.text('디버그 표시 · Ctrl+Shift+D로 끄기'), findsOneWidget);

    await _toggle(tester);
    expect(find.byType(DebugLabelLayer), findsNothing);
    expect(find.text(DebugLabelHost.notice), findsNothing);
  });

  testWidgets('텍스트 칸에 초점이 있어도 켜지고, 켜진 동안 클릭 · 입력은 그대로다', (tester) async {
    await _surface(tester, const Size(1200, 800));
    await tester.pumpWidget(_app(home: const _Page()));
    final state = tester.state<_PageState>(find.byType(_Page));

    await tester.tap(find.byType(TextField));
    await tester.pump();
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.focusNode.hasFocus, isTrue);

    await _toggle(tester);
    expect(find.byType(DebugLabelLayer), findsOneWidget);
    expect(field.focusNode.hasFocus, isTrue);
    expect(state.controller.text, isEmpty, reason: 'D가 칸에 들어가지 않는다');

    // 층 아래 버튼 클릭이 그대로 닿는다.
    await tester.tap(find.text('taps 0'));
    await tester.pump();
    expect(state.taps, 1);

    // 다시 칸을 눌러 초점 · 입력.
    await tester.tap(find.text('taps 1'));
    await tester.pump();
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(field.focusNode.hasFocus, isTrue);
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump();
    expect(state.controller.text, 'hello');

    // 켜진 층은 hit test에 끼지 않는다: 버튼 자리의 hit 경로에 층의 IgnorePointer 하위가 없다.
    final result = HitTestResult();
    final center = tester.getCenter(find.text('taps 2'));
    tester.binding.hitTestInView(result, center, tester.view.viewId);
    final layerBox = tester.renderObject(find.byType(DebugLabelLayer));
    expect(result.path.any((entry) => entry.target == layerBox), isFalse);
  });

  testWidgets('이름 있는 요소만 테두리 · 이름표가 붙는다', (tester) async {
    await _surface(tester, const Size(1200, 800));
    await tester.pumpWidget(_app(home: const _Page()));
    await _toggle(tester);

    expect(_names(tester), {'dbg0-a', 'dbg0-b', 'dbg0-c'});
    expect(_layer(tester).entries, hasLength(3));
    expect(_chipLabels(tester)..sort(), ['dbg0-a', 'dbg0-b', 'dbg0-c']);
    final a = _layer(tester).entries.firstWhere((e) => e.name == 'dbg0-a');
    expect(a.rect, const Rect.fromLTWH(20, 20, 120, 60));
  });

  testWidgets('크기 0 · 화면 밖 · Offstage · 투명 · 스크롤로 잘린 요소는 뺀다', (tester) async {
    await _surface(tester, const Size(1200, 800));
    await tester.pumpWidget(
      _app(
        home: Material(
          child: Stack(
            children: [
              Positioned(left: 20, top: 20, child: _box('dbg0-visible')),
              Positioned(
                left: 200,
                top: 20,
                child: _box('dbg0-zero', width: 0),
              ),
              Positioned(left: -400, top: 20, child: _box('dbg0-offscreen')),
              Positioned(
                left: 400,
                top: 20,
                child: Offstage(child: _box('dbg0-offstage')),
              ),
              Positioned(
                left: 600,
                top: 20,
                child: Opacity(opacity: 0, child: _box('dbg0-transparent')),
              ),
              Positioned(
                left: 20,
                top: 200,
                width: 200,
                height: 200,
                child: ListView(
                  children: [
                    for (var index = 0; index < 20; index++)
                      _box('dbg0-row-$index', width: 200, height: 100),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await _toggle(tester);

    final names = _names(tester);
    expect(names, containsAll(['dbg0-visible', 'dbg0-row-0', 'dbg0-row-1']));
    // row-2 · row-3은 cacheExtent 때문에 배치되어 있지만 잘려 안 보인다.
    expect(
      find.byKey(const ValueKey('dbg0-row-2'), skipOffstage: false),
      findsOneWidget,
    );
    for (final hidden in [
      'dbg0-zero',
      'dbg0-offscreen',
      'dbg0-offstage',
      'dbg0-transparent',
      'dbg0-row-2',
      'dbg0-row-3',
    ]) {
      expect(names, isNot(contains(hidden)), reason: hidden);
    }
    final row1 = _layer(
      tester,
    ).entries.firstWhere((e) => e.name == 'dbg0-row-1');
    expect(row1.rect, const Rect.fromLTWH(20, 300, 200, 100));

    // 스크롤하면 다시 모은다(프레임 뒤).
    await tester.drag(find.byType(ListView), const Offset(0, -150));
    await tester.pump();
    await tester.pump();
    final scrolled = _names(tester);
    expect(scrolled, containsAll(['dbg0-row-2', 'dbg0-row-3']));
    expect(scrolled, isNot(contains('dbg0-row-0')));
  });

  testWidgets('불투명 route 아래는 빼고, 대화상자 · OverlayPortal 위에서도 보인다', (
    tester,
  ) async {
    await _surface(tester, const Size(1200, 800));
    final navigator = GlobalKey<NavigatorState>();
    final portal = OverlayPortalController();
    await tester.pumpWidget(_app(navigatorKey: navigator, home: const _Page()));
    await _toggle(tester);
    expect(_names(tester), contains('dbg0-a'));

    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: OverlayPortal(
              controller: portal,
              overlayChildBuilder: (_) =>
                  Positioned(left: 700, top: 500, child: _box('dbg0-portal')),
              child: _box('dbg0-second'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    var names = _names(tester);
    expect(names, contains('dbg0-second'));
    expect(names, isNot(contains('dbg0-a')), reason: '가려진 첫 route');
    expect(find.byKey(const ValueKey('dbg0-a'), skipOffstage: false), findsOne);

    portal.show();
    await tester.pump();
    await tester.pump();
    expect(_names(tester), contains('dbg0-portal'));

    showDialog<void>(
      context: navigator.currentContext!,
      builder: (_) => Center(child: _box('dbg0-dialog', width: 300)),
    );
    await tester.pumpAndSettle();
    names = _names(tester);
    expect(names, containsAll(['dbg0-dialog', 'dbg0-second']));
    expect(_chipLabels(tester), contains('dbg0-dialog'));
    // 층은 Navigator 밖(위)에 있다.
    expect(
      find.ancestor(
        of: find.byType(DebugLabelLayer),
        matching: find.byType(Navigator),
      ),
      findsNothing,
    );
    final stack = tester.renderObject<RenderStack>(
      find
          .descendant(
            of: find.byType(DebugLabelHost),
            matching: find.byType(Stack),
          )
          .first,
    );
    final layer = tester.renderObject(find.byType(DebugLabelLayer));
    var node = layer;
    while (node.parent != stack) {
      node = node.parent!;
    }
    expect(stack.lastChild, node, reason: '층이 앱 위에 그려진다');
  });

  testWidgets('마우스 올린 가장 안쪽 요소를 강조하고 전체 이름을 보인다', (tester) async {
    await _surface(tester, const Size(1200, 800));
    const inner = 'dbg0-inner-element-with-a-rather-long-name-0123456789';
    await tester.pumpWidget(
      _app(
        home: Material(
          child: Align(
            alignment: Alignment.center,
            child: Container(
              key: const ValueKey('dbg0-outer'),
              width: 600,
              height: 400,
              color: const Color(0xFF223344),
              alignment: Alignment.center,
              child: _box(inner, width: 200, height: 100),
            ),
          ),
        ),
      ),
    );
    await _toggle(tester);
    expect(_layer(tester).hovered, isNull);
    expect(find.byType(DebugHoverNameChip), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(1, 1));
    await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey(inner))));
    await tester.pump();
    expect(_layer(tester).hovered?.name, inner);
    final chip = tester.widget<DebugHoverNameChip>(
      find.byType(DebugHoverNameChip),
    );
    expect(chip.name, inner);
    // 포인터가 아래쪽이면 큰 칩은 위쪽에, 위쪽이면 아래쪽에.
    expect(_layer(tester).hoverChipAtBottom, isFalse);
    final hoverChipRect = tester.getRect(find.byType(DebugHoverNameChip));
    expect(hoverChipRect.top, lessThan(100));
    expect(hoverChipRect.left, greaterThanOrEqualTo(0));
    expect(hoverChipRect.right, lessThanOrEqualTo(1200));

    // 바깥 요소로.
    await mouse.moveTo(
      tester.getTopLeft(find.byKey(const ValueKey('dbg0-outer'))) +
          const Offset(10, 10),
    );
    await tester.pump();
    expect(_layer(tester).hovered?.name, 'dbg0-outer');
    expect(_layer(tester).hoverChipAtBottom, isTrue);
    expect(
      tester.getRect(find.byType(DebugHoverNameChip)).bottom,
      greaterThan(700),
    );

    // 이름 없는 곳.
    await mouse.moveTo(const Offset(5, 5));
    await tester.pump();
    expect(_layer(tester).hovered, isNull);
    expect(find.byType(DebugHoverNameChip), findsNothing);
  });

  testWidgets('같은 자리에 이름표가 겹치면 작은 요소의 이름표만 둔다', (tester) async {
    await _surface(tester, const Size(1200, 800));
    await tester.pumpWidget(
      _app(
        home: Material(
          child: Stack(
            children: [
              Positioned(
                left: 40,
                top: 40,
                child: Container(
                  key: const ValueKey('dbg0-big'),
                  width: 500,
                  height: 300,
                  color: const Color(0xFF223344),
                  alignment: Alignment.topLeft,
                  child: _box('dbg0-small', width: 100, height: 40),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await _toggle(tester);
    expect(_names(tester), {'dbg0-big', 'dbg0-small'});
    expect(_chipLabels(tester), ['dbg0-small']);
  });

  test('가림 규칙: 사용자 문자열이 섞인 보간 부분은 …로 가린다', () {
    // 영문 · 숫자 id는 그대로.
    expect(
      maskDebugLabelName('scan-review-edit-cand_12'),
      'scan-review-edit-cand_12',
    );
    expect(maskDebugLabelName('top-tab-students'), 'top-tab-students');
    expect(
      maskDebugLabelName('account-profile-name-profile_dd633a06'),
      'account-profile-name-profile_dd633a06',
    );
    // 한글 · 공백 · 괄호가 섞인 조각.
    expect(maskDebugLabelName('account-거모이는존재한다 (v7 UI 테스트)'), 'account-…');
    expect(
      maskDebugLabelName('statistics-evidence-list-학생 성장'),
      'statistics-evidence-list-…',
    );
    // 경로 문자.
    expect(
      maskDebugLabelName(r'file-C:\Users\someone\data.json'),
      'file-C:….json',
    );
    expect(maskDebugLabelName('dir-/home/someone/x'), 'dir-…');
    // 개인 문자열 앞부분은 영문이어도 통째로.
    expect(
      maskDebugLabelName('tactical-opponent-option-SenseiAbc123'),
      'tactical-opponent-option-…',
    );
    expect(
      maskDebugLabelName('tactical-excel-sheet-Sheet1'),
      'tactical-excel-sheet-…',
    );
    expect(
      maskDebugLabelName('tactical-excel-sheet-'),
      'tactical-excel-sheet-',
    );
  });

  testWidgets('화면 이름표 · 강조 칩도 가린 이름을 쓴다', (tester) async {
    await _surface(tester, const Size(1200, 800));
    await tester.pumpWidget(
      _app(
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: _box('tactical-opponent-option-닉네임', width: 300),
          ),
        ),
      ),
    );
    await _toggle(tester);
    final entry = _layer(tester).entries.single;
    expect(entry.name, 'tactical-opponent-option-닉네임');
    expect(entry.label, 'tactical-opponent-option-…');
    expect(_chipLabels(tester), ['tactical-opponent-option-…']);
    expect(find.textContaining('닉네임'), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(40, 30));
    await tester.pump();
    await mouse.moveTo(const Offset(50, 30));
    await tester.pump();
    expect(
      tester.widget<DebugHoverNameChip>(find.byType(DebugHoverNameChip)).name,
      'tactical-opponent-option-…',
    );
  });

  testWidgets('꺼져 있을 때는 한 번도 모으지 않는다', (tester) async {
    await _surface(tester, const Size(1200, 800));
    DebugLabelCollector.debugCollectCount = 0;
    await tester.pumpWidget(_app(home: const _Page()));
    await tester.tap(find.text('taps 0'));
    await tester.pump();
    await tester.drag(find.text('taps 1'), const Offset(0, 10));
    await tester.pump();
    for (var frame = 0; frame < 5; frame++) {
      await tester.pump();
    }
    expect(DebugLabelCollector.debugCollectCount, 0);

    await _toggle(tester);
    final whileOn = DebugLabelCollector.debugCollectCount;
    expect(whileOn, greaterThan(0));
    // 결과가 같으면 다시 그리지 않아 다음 프레임을 부르지 않는다: 화면 변화가 없으면 프레임도 수집도 없다.
    final entries = _layer(tester).entries;
    expect(tester.binding.hasScheduledFrame, isFalse);
    final idle = DebugLabelCollector.debugCollectCount;
    for (var frame = 0; frame < 3; frame++) {
      await tester.pump();
    }
    expect(DebugLabelCollector.debugCollectCount, idle);
    expect(identical(_layer(tester).entries, entries), isTrue);
    // 화면이 바뀌면(버튼 글자) 그 프레임 뒤 다시 모은다.
    await tester.tap(find.textContaining('taps '));
    await tester.pump();
    expect(DebugLabelCollector.debugCollectCount, greaterThan(idle));

    await _toggle(tester);
    final offAt = DebugLabelCollector.debugCollectCount;
    await tester.tap(find.textContaining('taps '));
    for (var frame = 0; frame < 5; frame++) {
      await tester.pump();
    }
    expect(DebugLabelCollector.debugCollectCount, offAt);
  });

  testWidgets('앱 루트(BAPlannerApp)에 붙어 있고 켜진 채로 탭 이동이 된다', (tester) async {
    await _surface(tester, const Size(2560, 1392));
    final service = MockAppService();
    addTearDown(service.dispose);
    await tester.pumpWidget(BAPlannerApp(service: service));
    await tester.pumpAndSettle();
    expect(find.byType(DebugLabelHost), findsOneWidget);
    expect(find.byType(DebugLabelLayer), findsNothing);

    await _toggle(tester);
    final names = _names(tester);
    expect(names, contains('top-tab-students'));
    expect(_layer(tester).entries.length, greaterThan(10));
    expect(find.byType(DebugLabelChip), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('top-tab-students')));
    await tester.pumpAndSettle();
    expect(find.byType(DebugLabelLayer), findsOneWidget);
    expect(_names(tester), contains('top-tab-students'));

    await _toggle(tester);
    expect(find.byType(DebugLabelLayer), findsNothing);
  });
}
