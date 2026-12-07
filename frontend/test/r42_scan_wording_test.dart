// R-42 화면 문구 1단계: 학생 스캔은 게임 창이 앞에 와야 하는 구간이 있으므로 '백그라운드'라고 부르지 않는다.
// 학생 스캔 고르기 부제 · 진행 화면 칩 · 블록 제목이 새 문구를 쓰고, lib/ui 문자열 리터럴에 '백그라운드'가 없다.
// 자동 재개 대기와 사용자 일시정지의 구분(2단계)은 여기서 보지 않는다.
import 'dart:async';
import 'dart:io';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/kit/ba_chip.dart';
import 'package:ba_planner_v7/ui/scan/scan_pick_logic.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixtures/f3d_seeded_account.dart';

const _old = '백그라운드';
const _chip = '게임 창 사용';

const _ready = ScannerTarget(
  id: 'mock-window',
  title: 'Mock Blue Archive',
  status: ScannerTargetStatus.ready,
  foreground: true,
  clientWidth: 2560,
  clientHeight: 1440,
  game: ScannerTargetGame.blueArchive,
);

/// 세션 시작 · 중지는 받기만 한다(이벤트를 내지 않아 진행 화면에 머문다).
class _HeldScanService extends MockAppService with F3dScannedHistory {
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  var _sessions = 0;

  @override
  Stream<ScannerEvent> get scannerEvents => events.stream;

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async {
    _sessions += 1;
    return ScannerSession(
      id: 'r42w-session-$_sessions',
      generation: _sessions,
      kind: kind,
      studentScanMode: studentScanMode,
    );
  }

  @override
  Future<Map<String, dynamic>> cancelScannerSession(
    ScannerSession session,
  ) async => const {'accepted': true};

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

Finder _key(String key) => find.byKey(ValueKey(key));

ScanTabPage _tab(WidgetTester tester) =>
    tester.widget<ScanTabPage>(find.byType(ScanTabPage, skipOffstage: false));

/// [of] 아래 글자를 모두 모은다.
List<String> _texts(WidgetTester tester, Finder of) => [
  for (final widget in tester.widgetList<Text>(
    find.descendant(of: of, matching: find.byType(Text)),
  ))
    ?widget.data,
];

/// 화면 전체의 BaChip 글자.
List<String> _chipLabels(WidgetTester tester) => [
  for (final chip in tester.widgetList<BaChip>(find.byType(BaChip))) chip.label,
];

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}

void _expectNoOldWord(WidgetTester tester, String reason) {
  expect(find.textContaining(_old), findsNothing, reason: reason);
  for (final label in _chipLabels(tester)) {
    expect(label, isNot(contains(_old)), reason: '$reason chip');
  }
}

/// `'...'` · `"..."` 한 줄 문자열 리터럴(주석 줄은 뺀다). 줄 끝 주석 속 따옴표도 잡을 수 있어 더 엄격한 쪽이다.
final _literal = RegExp(
  r"'(?:[^'\\\n]|\\.)*'"
  '|'
  r'"(?:[^"\\\n]|\\.)*"',
);

void main() {
  test('student start subtitles say the game window is used', () {
    final full = scanStartLabel(const ScanPick.student(StudentScanMode.full));
    final single = scanStartLabel(
      const ScanPick.student(StudentScanMode.single),
    );
    expect(full.subtitle, '$_chip · 약 8분');
    expect(single.subtitle, '$_chip · 약 10초');
    for (final label in [full, single]) {
      expect(label.subtitle, isNot(contains(_old)));
    }
  });

  test('lib/ui string literals no longer call the scan background', () {
    final root = Directory('lib/ui');
    expect(root.existsSync(), isTrue, reason: 'run from frontend/');
    final hits = <String>[];
    var files = 0;
    for (final entity in root.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (path.contains('/developer_tools/')) continue;
      files += 1;
      final lines = entity.readAsLinesSync();
      for (final (index, line) in lines.indexed) {
        if (line.trimLeft().startsWith('//')) continue;
        for (final match in _literal.allMatches(line)) {
          if (match.group(0)!.contains(_old)) {
            hits.add('$path:${index + 1}: ${match.group(0)}');
          }
        }
      }
    }
    expect(files, greaterThan(0));
    expect(hits, isEmpty, reason: hits.join('\n'));
  });

  testWidgets('pick and run screens use the new game-window wording', (
    tester,
  ) async {
    final service = _HeldScanService();
    addTearDown(service.dispose);
    await tester.binding.setSurfaceSize(const Size(2560, 1392));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(BAPlannerApp(service: service));
    await tester.pumpAndSettle();
    _tab(tester).connectedTarget!.connect(_ready);
    await tester.pumpAndSettle();
    await tester.tap(_key('top-tab-scan'));
    await tester.pumpAndSettle();

    // 고르기(기본 `전체 학생`): 주 버튼 부제 · 학생 행 칩 · 오른쪽 상세 칩.
    expect(_key('scan-pick'), findsOneWidget);
    expect(
      _texts(tester, _key('scan-pick-start')),
      containsAll(['학생 전체 스캔 시작', '$_chip · 약 8분']),
    );
    expect(
      _chipLabels(tester).where((label) => label == _chip).length,
      greaterThanOrEqualTo(2),
      reason: '학생 행 칩 + 상세 칩',
    );
    expect(_texts(tester, _key('scan-pick')), contains('게임 창이 앞으로 나옵니다'));
    _expectNoOldWord(tester, 'pick');

    // 진행 화면: 제목 줄 칩 · 블록 제목 · 블록 3줄.
    await tester.tap(_key('scan-pick-start'));
    await _settle(tester);
    final controller = _tab(tester).controller;
    expect(controller.stage, ScanSessionStage.running);
    expect(_key('scan-run'), findsOneWidget);
    expect(tester.widget<BaChip>(_key('scan-run-mode-chip')).label, _chip);
    final run = _texts(tester, _key('scan-run'));
    expect(run, contains('스캔 중 게임 창'));
    expect(run, isNot(contains('$_old 스캔')));
    expect(run, contains('앞으로 나옴 · 읽는 중'));
    expect(
      _texts(tester, _key('scan-run-background-1')),
      containsAll(['입력', '게임 창에 하면 멈춤']),
    );
    expect(run, isNot(contains('게임 창 밖에서 사용')));
    expect(
      tester.widget<Text>(_key('scan-run-note')).data,
      isNot(contains('플래너를 쓸 수')),
    );
    // 레일 첫 행(지금 실행) 칩도 같은 글자.
    expect(
      find.descendant(
        of: _key('scan-recent-row-live'),
        matching: find.byWidgetPredicate(
          (widget) => widget is BaChip && widget.label == _chip,
        ),
      ),
      findsOneWidget,
    );
    _expectNoOldWord(tester, 'run');
    expect(tester.takeException(), isNull);
  });
}
