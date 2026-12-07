// R-41 F2: 한글 조합 중 커서(사용자 확인 R-41-ASK F2 (1) "커서만 앞"으로 구현).
//
// Windows 엔진은 조합 중 selection을 `composing 시작 + GCS_CURSORPOS`로 보내고, 한국어 IME는 그 값이 0이라 Flutter가 받는
// selection은 조합 중인 글자 앞이다. 규칙(`almanac/design/section-template-studio.md` 계정명 입력): 그 값은 고치지 않고 조합
// 중에만 `showCursor: false`로 커서를 숨긴다. 앱의 한글 입력 칸은 모두 공용 경로(키트 `ImeCaretGuard`)를 쓴다.
// - 공용 도우미: 조합 중 커서 숨김 · 값 보존 · 확정 뒤 커서가 끝에 보임(받은 controller · 스스로 가진 controller).
// - 실제 칸: 첫 실행 ③ 계정 이름(재현 칸), 학생 검색(셸), 설정 글 입력 대화상자(창 크기가 바뀌어 builder가 다시 불려도
//   입력이 남는다 — 예전에는 builder 안에서 controller를 만들었다).
// - 칸 목록 감사: `lib/ui`의 `TextField(` · `TextFormField(`는 숫자 · 개발용 예외를 빼고 모두 `ImeCaretGuard` 안에서
//   `showCursor: showCursor`를 받는다.
// 엔진 값만 흉내 낸다. 실제 Windows 한국어 IME 확인(조합 · Alt+Tab · 확정)은 사용자 PC 몫이다.
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/mock_asset_preparation.dart';
import 'package:ba_planner_v7/ui/first_run/asset_preparation_controller.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_modal.dart';
import 'package:ba_planner_v7/ui/first_run/first_run_rules.dart';
import 'package:ba_planner_v7/ui/kit/ime_caret.dart';
import 'package:ba_planner_v7/ui/pages/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 한국어 IME 조합 중(엔진이 보내는 모양): '선생' 뒤에 '님'을 조합 중, selection은 조합 글자 앞(2).
const _composing = TextEditingValue(
  text: '선생님',
  selection: TextSelection.collapsed(offset: 2),
  composing: TextRange(start: 2, end: 3),
);

/// 확정: composing 비고 selection은 끝.
const _committed = TextEditingValue(
  text: '선생님',
  selection: TextSelection.collapsed(offset: 3),
);

/// [field]에 조합 → 확정을 보내며 규칙을 확인한다.
Future<void> _expectCaretRule(WidgetTester tester, Finder field) async {
  expect(field, findsOneWidget);
  await tester.tap(field);
  await tester.pump();
  tester.testTextInput.updateEditingValue(_composing);
  await tester.pump();
  var widget = tester.widget<TextField>(field);
  // 앱은 IME 값을 바꾸지 않는다.
  expect(widget.controller!.value.text, '선생님');
  expect(widget.controller!.value.selection.baseOffset, 2);
  expect(widget.controller!.value.composing, const TextRange(start: 2, end: 3));
  // 조합 중에는 커서를 숨긴다.
  expect(widget.showCursor, isFalse);

  tester.testTextInput.updateEditingValue(_committed);
  await tester.pump();
  widget = tester.widget<TextField>(field);
  expect(widget.controller!.value.selection.baseOffset, 3);
  expect(widget.controller!.value.composing, TextRange.empty);
  expect(widget.showCursor, isTrue);
}

Widget _host(Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: BAPlannerTheme.dark(),
  home: Scaffold(
    body: Center(child: SizedBox(width: 400, child: child)),
  ),
);

/// `lib/ui` 파일 하나에서 글 입력 칸 호출(`TextField(` · `TextFormField(`)마다 (줄 번호, 호출 글자, 앞 6줄)을 낸다.
Iterable<(int, String, String)> _fieldCalls(String source) sync* {
  final pattern = RegExp(r'\b(TextField|TextFormField)\(');
  for (final match in pattern.allMatches(source)) {
    final open = match.end - 1;
    var depth = 0;
    var index = open;
    String? quote;
    for (; index < source.length; index++) {
      final char = source[index];
      if (quote != null) {
        if (char == r'\') {
          index++;
        } else if (char == quote) {
          quote = null;
        }
        continue;
      }
      if (char == "'" || char == '"') {
        quote = char;
      } else if (char == '(') {
        depth++;
      } else if (char == ')') {
        depth--;
        if (depth == 0) break;
      }
    }
    final line = '\n'.allMatches(source.substring(0, match.start)).length + 1;
    final lineStart = source.lastIndexOf('\n', match.start);
    var before = lineStart;
    for (var count = 0; count < 6 && before > 0; count++) {
      before = source.lastIndexOf('\n', before - 1);
    }
    yield (
      line,
      source.substring(match.start, index + 1),
      source.substring(before < 0 ? 0 : before, match.start),
    );
  }
}

/// 공용 경로를 쓰지 않아도 되는 칸(파일 → 개수 · 이유). 숫자 칸은 한글 입력 대상이 아니다.
const _exempt = <String, (int, String)>{
  'lib/ui/inventory/inventory_workspace.dart': (1, '수량 숫자 칸'),
  'lib/ui/scan/item_review/scan_item_review_inspector_section.dart': (
    1,
    '수량 숫자 칸(digitsOnly)',
  ),
  'lib/ui/widgets/plan_goal_stage_card.dart': (1, '목표 숫자 칸(digitsOnly)'),
  'lib/ui/scan/review/scan_review_detail_section.dart': (2, '스캔 값 · 순위 숫자 칸'),
  'lib/ui/widgets/scan_student_review_workspace.dart': (3, '스캔 값 숫자 칸'),
  'lib/ui/pages/section_template_studio_page.dart': (1, '개발용 Studio'),
};

void main() {
  group('ImeCaretGuard', () {
    testWidgets('given controller: hides the caret only while composing', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          ImeCaretGuard(
            controller: controller,
            builder: (_, field, showCursor) => TextField(
              key: const ValueKey('field'),
              controller: field,
              showCursor: showCursor,
            ),
          ),
        ),
      );
      await _expectCaretRule(tester, find.byKey(const ValueKey('field')));
      expect(controller.text, '선생님');
    });

    testWidgets('owned controller starts from initialText and keeps input', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          ImeCaretGuard(
            initialText: '처음',
            builder: (_, field, showCursor) => TextField(
              key: const ValueKey('field'),
              controller: field,
              showCursor: showCursor,
            ),
          ),
        ),
      );
      final field = find.byKey(const ValueKey('field'));
      expect(tester.widget<TextField>(field).controller!.text, '처음');
      await _expectCaretRule(tester, field);
      // 부모가 다시 그려도 스스로 가진 controller(입력)는 그대로다.
      await tester.pumpWidget(
        _host(
          ImeCaretGuard(
            initialText: '처음',
            builder: (_, field, showCursor) => TextField(
              key: const ValueKey('field'),
              controller: field,
              showCursor: showCursor,
            ),
          ),
        ),
      );
      expect(tester.widget<TextField>(field).controller!.text, '선생님');
    });

    test('imeComposing', () {
      expect(imeComposing(_composing), isTrue);
      expect(imeComposing(_committed), isFalse);
      expect(
        imeComposing(
          const TextEditingValue(text: 'a', composing: TextRange.collapsed(1)),
        ),
        isFalse,
      );
    });
  });

  group('real fields', () {
    testWidgets('first-run account name (R-41 reproduction field)', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final mock = MockAssetPreparation(step: const Duration(milliseconds: 20));
      addTearDown(mock.dispose);
      final controller = AssetPreparationController(mock);
      addTearDown(controller.dispose);
      await controller.refresh();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: BAPlannerTheme.dark(),
          home: Scaffold(
            body: Center(
              child: FirstRunPanel(
                entry: FirstRunEntry.full,
                initialStep: FirstRunStep.account,
                preparation: controller,
                repository: null,
                onClose: () {},
                onAccountCreated: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await _expectCaretRule(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('first-run-account-name')),
          matching: find.byType(TextField),
        ),
      );
    });

    testWidgets('student search in the shell', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = MockAppService();
      addTearDown(service.dispose);
      await tester.pumpWidget(BAPlannerApp(service: service));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('top-tab-students')));
      await tester.pumpAndSettle();
      await _expectCaretRule(
        tester,
        find.byKey(const ValueKey('student-search')),
      );
      await tester.pumpAndSettle();
    });

    testWidgets('settings text dialog hides the caret and keeps input across '
        'a rebuild', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = MockAppService();
      addTearDown(service.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsPage(
              service: service,
              onOpenScan: () {},
              onOpenDiagnostics: () {},
              onProfileChanged: () {},
              onRecoveryCompleted: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('새 프로필'));
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await _expectCaretRule(tester, field);
      // 창 크기가 바뀌어 대화상자 builder가 다시 불려도 친 글자가 남는다.
      await tester.binding.setSurfaceSize(const Size(1600, 900));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, '선생님');
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });
  });

  test('every text field in lib/ui uses the shared IME caret path', () {
    final unguarded = <String>[];
    final exemptSeen = <String, int>{};
    var guarded = 0;
    final files =
        Directory('lib/ui')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final path = file.path.replaceAll(r'\', '/');
      for (final (line, call, before) in _fieldCalls(file.readAsStringSync())) {
        final ok =
            call.contains('showCursor: showCursor') &&
            before.contains('ImeCaretGuard(');
        if (ok) {
          guarded++;
        } else if (_exempt.containsKey(path)) {
          exemptSeen[path] = (exemptSeen[path] ?? 0) + 1;
        } else {
          unguarded.add('$path:$line');
        }
      }
    }
    expect(unguarded, isEmpty, reason: 'text fields outside ImeCaretGuard');
    expect(exemptSeen, {
      for (final MapEntry(:key, :value) in _exempt.entries) key: value.$1,
    }, reason: 'exempt (numeric · developer) fields changed');
    // R-41 조사 표 F2-1의 한글 칸 20곳 + 계정 편집기(이미 규칙이 있던 칸)를 모두 공용 경로로 옮겼다.
    expect(guarded, greaterThanOrEqualTo(21));
  });
}
