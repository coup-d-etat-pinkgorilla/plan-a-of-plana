// S6FL2(XB SF2 짝 빌드 실기 2026-11-05 10:31): 앞선 실패 배너(`RecoveryBanner` 스캐너 실패 상태 — 섹션 위 120px)가 떠 있는
// 작은 창에서 학생 진행 화면 일시정지 각주(`scan-run-note`)가 화면 · 접근성 트리에서 사라지던 문제. 원인은 scale 하한 0.4에서
// 아래 줄이 섹션 밖으로 밀리는 것이다. 고친 뒤(사용자 결정 2026-11-05): 지금 배치로 들어가면 그대로, 아니면 줄 사이 간격만
// 줄이고(요소 · 글자 크기 그대로), 간격 0으로도 넘치면 `방금 읽은 학생` 행을 아래부터 덜 그리거나 확인 패널 · 마지막 스캔
// 카드 높이를 줄인다(줄였을 때만 내용 스크롤). 화면 크기는 Flutter 화면(창 제목 줄 제외) 기준이다. 실제 시간 대기 0.
import 'dart:async';

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/ui/scan/scan_session_controller.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';
import 'fixtures/scan_item_review_board_fixture.dart';
import 'fixtures/scan_review_board_fixture.dart';

const _ready = ScannerTarget(
  id: 'mock-window',
  title: 'Mock Blue Archive',
  status: ScannerTargetStatus.ready,
  foreground: true,
  clientWidth: 2560,
  clientHeight: 1440,
  game: ScannerTargetGame.blueArchive,
);

/// 앞선 실패 배너 높이(MaterialBanner 두 줄 — 시험 측정값). 머리는 창 크기와 무관하게 184.
const _bannerHeight = 120.0;
const _headerHeight = 184.0;

/// 현행 scale 하한(`ScanMetrics.scaleFor`) — 글자는 이보다 작아지지 않는다.
const _minScale = 0.4;

const _observedIds = ['aris', 'mika', 'noa', 'yuuka', 'hina', 'hoshino'];

class _Service extends MockAppService with F3dScannedHistory {
  final StreamController<ScannerEvent> events = StreamController.broadcast();
  ScannerSession? lastSession;
  var _sequence = 0;

  @override
  Stream<ScannerEvent> get scannerEvents => events.stream;

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async => lastSession = ScannerSession(
    id: 's6fl2-session',
    generation: 1,
    kind: kind,
    studentScanMode: studentScanMode,
    inputPolicy: scannerCooperativeInputPolicy,
  );

  void emit(Map<String, dynamic> payload) {
    final session = lastSession!;
    events.add(
      ScannerEvent.fromPayload({
        'session_id': session.id,
        'generation': session.generation,
        'sequence': ++_sequence,
        'scan_kind': 'student',
        ...payload,
      }),
    );
  }

  void identify(String studentId) => emit({
    'event_kind': 'feedback',
    'student_id': studentId,
    'field': 'student_id',
    'values': <String, dynamic>{},
  });

  void progress(int current) => emit({
    'event_kind': 'progress',
    'current': current,
    'total': null,
    'message_key': 'scanner.student.complete',
  });

  void required() => emit({
    'event_kind': 'input_section_required',
    'input_section': {
      'version': 1,
      'lease_id': '00000000-0000-4000-8000-0000000000c2',
      'state': 'requested',
      'operation': 'panel_transaction',
      'reason': 'detail_required',
      'request_timeout_ms': 60000,
      'max_active_ms': 30000,
      'idle_ms': 500,
      'arming_timeout_ms': 5000,
    },
  });

  void paused() => emit({'event_kind': 'paused', 'reason': 'input_detected'});

  @override
  Future<void> dispose() async {
    await events.close();
    await super.dispose();
  }
}

Finder _key(String key) => find.byKey(ValueKey(key));

ScanTabPage _tab(WidgetTester tester) =>
    tester.widget<ScanTabPage>(find.byType(ScanTabPage, skipOffstage: false));

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await tester.pump(const Duration(milliseconds: 600));
}

/// 셸을 띄우고 창을 연결한 뒤 스캔 탭(고르기 화면)을 연다. [banner]면 앞선 실패 배너(`scanPhase=failed`)를 띄운다.
Future<_Service> _openPick(
  WidgetTester tester, {
  required Size size,
  required bool banner,
}) async {
  final service = _Service();
  addTearDown(service.dispose);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  _tab(tester).connectedTarget!.connect(_ready);
  await tester.pumpAndSettle();
  if (banner) service.setScanPhase(ScanPhase.failed);
  await tester.tap(_key('top-tab-scan'));
  await tester.pumpAndSettle();
  return service;
}

/// 학생 전체 스캔을 시작해 [observed]명을 읽고([panel]이면 입력 구간 요청 패널을 띄운 뒤) `input_detected`로 일시정지한다.
Future<ScanSessionController> _openPausedRun(
  WidgetTester tester, {
  required Size size,
  required bool banner,
  int observed = 0,
  bool panel = false,
}) async {
  final service = await _openPick(tester, size: size, banner: banner);
  await tester.tap(_key('scan-pick-start'));
  await _settle(tester);
  final controller = _tab(tester).controller;
  controller.now = () => DateTime.utc(2026, 11, 5, 10, 31);
  for (final (index, id) in _observedIds.take(observed).indexed) {
    service
      ..identify(id)
      ..progress(index + 1);
  }
  if (panel) service.required();
  service.paused();
  await _settle(tester);
  expect(controller.stage, ScanSessionStage.running);
  expect(controller.control, ScannerControlState.paused);
  expect(
    find.byType(MaterialBanner),
    banner ? findsOneWidget : findsNothing,
    reason: 'banner=$banner',
  );
  if (banner) {
    // R-105 B-1: 머리 띠 배율로 자리 값이 소수가 되어 높이 차에 부동소수 끝자리가 남는다.
    expect(
      tester.getRect(find.byType(MaterialBanner)).height,
      closeTo(_bannerHeight, 1e-6),
    );
  }
  return controller;
}

/// [finder]가 [area]와 창 안에 있는가(오차 0.5px).
void _expectWithin(
  WidgetTester tester,
  Finder finder,
  Rect area, {
  required String reason,
}) {
  expect(finder, findsOneWidget, reason: reason);
  final rect = tester.getRect(finder);
  final window = Offset.zero & tester.view.physicalSize;
  for (final bounds in [area, window]) {
    expect(rect.top, greaterThanOrEqualTo(bounds.top - 0.5), reason: reason);
    expect(
      rect.bottom,
      lessThanOrEqualTo(bounds.bottom + 0.5),
      reason: '$reason bottom ${rect.bottom} > ${bounds.bottom}',
    );
  }
  expect(rect.height, greaterThan(0), reason: reason);
}

/// 글자가 현행 하한(0.4)보다 작게 그려지지 않는가(그린 높이 / 배치 높이).
void _expectReadable(WidgetTester tester, Finder finder, String reason) {
  final scale = tester.getRect(finder).height / tester.getSize(finder).height;
  expect(scale, greaterThanOrEqualTo(_minScale - 1e-6), reason: reason);
}

/// 각주가 접근성 트리에 있고, 그 자리가 섹션 · 창 안이며, 글자가 하한 이상인가.
void _expectNoteShown(WidgetTester tester, String reason) {
  final surface = tester.getRect(_key('scan-run-surface'));
  final handle = tester.ensureSemantics();
  final semantic = find.bySemanticsLabel(RegExp('입력이 감지되어 일시정지했습니다'));
  expect(semantic, findsWidgets, reason: reason);
  _expectWithin(tester, semantic.first, surface, reason: '$reason semantics');
  handle.dispose();
  _expectWithin(tester, _key('scan-run-note'), surface, reason: reason);
  _expectReadable(tester, _key('scan-run-note'), reason);
  expect(tester.takeException(), isNull, reason: reason);
}

String _rect(Rect r) =>
    '${r.left.toStringAsFixed(2)},${r.top.toStringAsFixed(2)},'
    '${r.right.toStringAsFixed(2)},${r.bottom.toStringAsFixed(2)}';

/// 배너 없는 지금 배치(고치기 전 코드와 같은 값 — 고치기 전 실행으로 확인한 고정값).
// R-105 B-1(사용자 승인 12-04): 2560×1392보다 작은 창은 머리 띠가 창 크기 배율로 줄어 섹션 자리가 바뀐다 — 그 배치에서
// 다시 잰 값이다(2560×1392는 배율 1이라 그대로).
const _runLock = <String, Map<String, String>>{
  '1266x713': {
    'scan-run-note': '271.29,591.54,715.81,598.80',
    'scan-run-bar': '325.52,216.75,982.59,222.56',
    'scan-run-live-tile': '292.43,235.15,609.68,346.52',
    'scan-run-recent-aris': '250.42,554.74,934.22,584.76',
    'scan-run-recent-hoshino': '280.31,385.26,964.10,415.28',
  },
  '1266x713 panel': {
    'scan-input-section-panel': '250.42,361.05,968.37,584.76',
    'scan-run-note': '271.29,591.54,715.81,598.80',
  },
  '1280x720': {
    'scan-run-note': '273.81,597.20,723.25,604.54',
    'scan-run-bar': '328.66,218.26,993.91,224.13',
    'scan-run-live-tile': '295.33,236.86,616.38,349.47',
    'scan-run-recent-aris': '252.86,559.99,944.88,590.34',
    'scan-run-recent-hoshino': '283.08,388.63,975.10,418.99',
  },
  '1280x720 panel': {
    'scan-input-section-panel': '252.86,364.15,979.41,590.34',
    'scan-run-note': '273.81,597.20,723.25,604.54',
  },
  '1600x640': {
    'scan-run-note': '321.86,525.00,742.74,531.87',
    'scan-run-bar': '373.12,170.13,1224.95,175.64',
    'scan-run-live-tile': '341.18,187.56,744.88,293.01',
    'scan-run-recent-aris': '301.41,490.15,1179.76,518.58',
    'scan-run-recent-hoshino': '329.70,329.68,1208.05,358.11',
  },
  '1600x640 panel': {
    'scan-input-section-panel': '301.41,306.76,1212.09,518.58',
    'scan-run-note': '321.86,525.00,742.74,531.87',
  },
  '2560x1392': {
    'scan-run-note': '505.94,1141.17,1423.94,1156.17',
    'scan-run-bar': '619.64,367.17,2032.99,379.17',
    'scan-run-live-tile': '563.45,405.17,1232.98,635.17',
    'scan-run-recent-aris': '476.70,1065.17,1920.96,1127.17',
    'scan-run-recent-hoshino': '538.41,715.17,1982.68,777.17',
  },
  '2560x1392 panel': {
    'scan-input-section-panel': '476.70,665.17,1991.49,1127.17',
    'scan-run-note': '505.94,1141.17,1423.94,1156.17',
  },
};
const _pickLock = <String, Map<String, String>>{
  '1266x713': {
    'scan-pick-start': '271.77,431.74,575.13,463.70',
    'scan-last-scan-card': '229.86,480.17,947.37,701.36',
    'scan-pick-student-full': '301.82,198.35,703.36,293.25',
  },
  '1280x720': {
    'scan-pick-start': '274.44,435.63,581.45,467.95',
    'scan-last-scan-card': '232.07,484.59,958.18,708.23',
    'scan-pick-student-full': '304.83,199.65,711.18,295.61',
  },
  // 1600x640은 고치기 전에도 배너 없이 카드가 창 밖(카드 아래 657 > 640)이라 맞춤 뒤 값이었다. R-105 B-1부터는 머리 띠가
  // 줄어 카드가 창 안에 든다.
  '1600x640': {
    'scan-pick-start': '321.62,373.70,711.24,403.96',
    'scan-last-scan-card': '281.94,419.55,1192.21,628.98',
    'scan-pick-student-full': '350.08,152.71,862.11,242.57',
  },
  '2560x1392': {
    'scan-pick-start': '520.78,811.17,1161.51,877.17',
    'scan-last-scan-card': '434.24,911.17,1948.12,1367.97',
    'scan-pick-student-full': '582.85,329.17,1430.42,525.17',
  },
};

const _lockKeysRun = [
  'scan-run-note',
  'scan-run-bar',
  'scan-run-live-tile',
  'scan-run-recent-aris',
  'scan-run-recent-hoshino',
];
const _lockKeysPanel = ['scan-input-section-panel', 'scan-run-note'];
const _lockKeysPick = [
  'scan-pick-start',
  'scan-last-scan-card',
  'scan-pick-student-full',
];

const _sizes = [
  Size(1266, 713),
  Size(1280, 720),
  Size(1600, 640),
  Size(1266, 697),
  Size(1266, 680),
  Size(1266, 660),
];

String _sizeName(Size size) => '${size.width.toInt()}x${size.height.toInt()}';

void main() {
  group('재현: 진행 화면 일시정지 각주(배너 있음 · 없음)', () {
    for (final size in _sizes) {
      for (final banner in [false, true]) {
        testWidgets('${_sizeName(size)} 배너 ${banner ? '있음' : '없음'}', (
          tester,
        ) async {
          await _openPausedRun(tester, size: size, banner: banner);
          _expectNoteShown(tester, '${_sizeName(size)} banner=$banner');
        });
      }
    }
  });

  group('진행 화면 아래 줄(행 6개 · 확인 패널)', () {
    for (final size in const [
      Size(1266, 713),
      Size(1266, 680),
      Size(1266, 640),
    ]) {
      testWidgets('${_sizeName(size)} 배너 + 6명 읽음: 행 · 각주가 섹션 안, 겹치지 않음', (
        tester,
      ) async {
        await _openPausedRun(tester, size: size, banner: true, observed: 6);
        final surface = tester.getRect(_key('scan-run-surface'));
        _expectNoteShown(tester, _sizeName(size));
        final note = tester.getRect(_key('scan-run-note'));
        for (final id in _observedIds) {
          final row = _key('scan-run-recent-$id');
          _expectWithin(tester, row, surface, reason: id);
          expect(
            tester.getRect(row).bottom,
            lessThanOrEqualTo(note.top + 0.5),
            reason: '$id above the note',
          );
        }
        _expectWithin(
          tester,
          _key('scan-run-cancel'),
          surface,
          reason: 'cancel',
        );
        _expectWithin(
          tester,
          _key('scan-run-resume'),
          surface,
          reason: 'resume',
        );
      });
    }

    // R-105 B-1(사용자 승인 12-04): 1266x560은 머리 띠가 줄어 6명 · 확인 패널이 넘치지 않는다 — 넘침 길을 보려고 넘침이
    // 생기는 높이(500 · 520은 6명이 다 든다)로 옮겼다.
    testWidgets('1266x500 배너 + 6명: 간격 0으로도 넘쳐 아래 행부터 덜 그리고 각주는 안', (
      tester,
    ) async {
      await _openPausedRun(
        tester,
        size: const Size(1266, 500),
        banner: true,
        observed: 6,
      );
      final surface = tester.getRect(_key('scan-run-surface'));
      _expectNoteShown(tester, '1266x500');
      final shown = [
        for (final id in _observedIds)
          if (_key('scan-run-recent-$id').evaluate().isNotEmpty) id,
      ];
      // 최근 것(위)부터 남고 아래(오래된 것)부터 빠진다.
      expect(shown.reversed, _observedIds.reversed.take(shown.length));
      expect(shown.length, lessThan(_observedIds.length));
      final note = tester.getRect(_key('scan-run-note'));
      for (final id in shown) {
        _expectWithin(tester, _key('scan-run-recent-$id'), surface, reason: id);
        expect(
          tester.getRect(_key('scan-run-recent-$id')).bottom,
          lessThanOrEqualTo(note.top + 0.5),
        );
        _expectReadable(
          tester,
          find
              .descendant(
                of: _key('scan-run-recent-$id'),
                matching: find.byType(Text),
              )
              .first,
          id,
        );
      }
    });

    for (final size in const [Size(1266, 713), Size(1266, 680)]) {
      testWidgets('${_sizeName(size)} 배너 + 확인 패널: 패널 · 승인 버튼 · 각주가 섹션 안', (
        tester,
      ) async {
        await _openPausedRun(tester, size: size, banner: true, panel: true);
        final surface = tester.getRect(_key('scan-run-surface'));
        _expectNoteShown(tester, _sizeName(size));
        _expectWithin(
          tester,
          _key('scan-input-section-panel'),
          surface,
          reason: 'panel',
        );
        _expectWithin(
          tester,
          _key('scan-input-section-approve'),
          surface,
          reason: 'approve',
        );
        expect(
          tester.getRect(_key('scan-input-section-panel')).bottom,
          lessThanOrEqualTo(tester.getRect(_key('scan-run-note')).top + 0.5),
        );
        expect(_key('scan-input-section-panel-scroll'), findsNothing);
        _expectReadable(tester, _key('scan-input-section-status'), 'status');
      });
    }

    testWidgets('1266x500 배너 + 확인 패널: 패널 높이만 줄고 내용은 스크롤, 승인 버튼에 닿는다', (
      tester,
    ) async {
      await _openPausedRun(
        tester,
        size: const Size(1266, 500),
        banner: true,
        panel: true,
      );
      final surface = tester.getRect(_key('scan-run-surface'));
      _expectNoteShown(tester, '1266x500 panel');
      _expectWithin(
        tester,
        _key('scan-input-section-panel'),
        surface,
        reason: 'panel',
      );
      expect(_key('scan-input-section-panel-scroll'), findsOneWidget);
      _expectReadable(tester, _key('scan-input-section-status'), 'status');
      await tester.ensureVisible(_key('scan-input-section-approve'));
      await tester.pump();
      final panel = tester.getRect(_key('scan-input-section-panel'));
      final approve = tester.getRect(_key('scan-input-section-approve'));
      expect(approve.bottom, lessThanOrEqualTo(panel.bottom + 0.5));
      expect(approve.top, greaterThanOrEqualTo(panel.top - 0.5));
      expect(tester.takeException(), isNull);
    });
  });

  group('고르기 화면 아래 줄(시작 버튼 · 마지막 스캔 카드)', () {
    for (final size in [..._sizes, const Size(1266, 600)]) {
      testWidgets('${_sizeName(size)} 배너: 섹션 안', (tester) async {
        await _openPick(tester, size: size, banner: true);
        final surface = tester.getRect(_key('scan-pick-surface'));
        _expectWithin(
          tester,
          _key('scan-pick-start'),
          surface,
          reason: 'start',
        );
        _expectWithin(
          tester,
          _key('scan-last-scan-card'),
          surface,
          reason: 'card',
        );
        _expectReadable(tester, find.text('종류별 마지막 스캔'), 'card title');
        expect(
          tester.getRect(_key('scan-pick-start')).bottom,
          lessThanOrEqualTo(
            tester.getRect(_key('scan-last-scan-card')).top + 0.5,
          ),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('1266x560 배너: 카드 높이만 줄고 내용은 스크롤', (tester) async {
      await _openPick(tester, size: const Size(1266, 560), banner: true);
      final surface = tester.getRect(_key('scan-pick-surface'));
      _expectWithin(tester, _key('scan-pick-start'), surface, reason: 'start');
      _expectWithin(
        tester,
        _key('scan-last-scan-card'),
        surface,
        reason: 'card',
      );
      expect(_key('scan-last-scan-scroll'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('오른쪽 · 왼쪽 아래 버튼(이상 없음 확인)', () {
    for (final size in const [Size(1266, 713), Size(1266, 640)]) {
      testWidgets('${_sizeName(size)} 배너: 진행 · 고르기 오른쪽 버튼 · 레일 다시 선택', (
        tester,
      ) async {
        await _openPausedRun(tester, size: size, banner: true);
        final detail = tester.getRect(_key('scan-run-detail-surface'));
        for (final key in ['scan-run-preview', 'scan-run-open-students']) {
          _expectWithin(tester, _key(key), detail, reason: key);
        }
        final rail = tester.getRect(_key('scan-rail-surface'));
        _expectWithin(
          tester,
          _key('scan-recent-row-live'),
          rail,
          reason: 'live row',
        );
      });
    }
  });

  group('배너 없음: 지금 배치 그대로(고정값)', () {
    for (final size in const [
      Size(1266, 713),
      Size(1280, 720),
      Size(1600, 640),
      Size(2560, 1392),
    ]) {
      final name = _sizeName(size);
      testWidgets('$name 진행 화면(6명)', (tester) async {
        await _openPausedRun(tester, size: size, banner: false, observed: 6);
        _expectLocked(tester, '$name run', _lockKeysRun, _runLock[name]);
      });
      testWidgets('$name 진행 화면(확인 패널)', (tester) async {
        await _openPausedRun(tester, size: size, banner: false, panel: true);
        expect(_key('scan-input-section-panel-scroll'), findsNothing);
        _expectLocked(
          tester,
          '$name panel',
          _lockKeysPanel,
          _runLock['$name panel'],
        );
      });
      testWidgets('$name 고르기 화면', (tester) async {
        await _openPick(tester, size: size, banner: false);
        expect(_key('scan-last-scan-scroll'), findsNothing);
        _expectLocked(tester, '$name pick', _lockKeysPick, _pickLock[name]);
      });
    }
  });

  group('소유 밖 화면 측정(검토 보드 — 기록만)', () {
    for (final size in const [Size(1266, 713), Size(1266, 680)]) {
      testWidgets('${_sizeName(size)} 배너 자리 + 학생 · 아이템 검토 보드', (tester) async {
        for (final item in [false, true]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: BAPlannerTheme.dark(),
              home: Scaffold(
                body: Column(
                  children: [
                    const SizedBox(height: _bannerHeight),
                    Expanded(
                      child: item
                          ? ScanItemReviewBoardHarness(
                              key: UniqueKey(),
                              actions: FakeScanItemReviewActions(),
                            )
                          : ScanReviewBoardHarness(
                              key: UniqueKey(),
                              actions: FakeScanReviewActions(),
                              candidates: scanReviewFixtureCandidates(),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final outside = [
            for (final element
                in find
                    .byWidgetPredicate(
                      (widget) => widget.key is ValueKey<String>,
                    )
                    .evaluate())
              if (element.renderObject case final RenderBox box
                  when box.hasSize && box.size.height > 0)
                if (box.localToGlobal(Offset(0, box.size.height)).dy >
                        size.height + 0.5 &&
                    element.findAncestorWidgetOfExactType<Scrollable>() == null)
                  (element.widget.key! as ValueKey<String>).value,
          ];
          // ignore: avoid_print
          print(
            'S6FL2 board ${item ? 'item' : 'student'} ${_sizeName(size)} '
            'header=$_headerHeight banner=$_bannerHeight outside=$outside',
          );
          expect(tester.takeException(), isNull);
        }
      });
    }
  });
}

void _expectLocked(
  WidgetTester tester,
  String name,
  List<String> keys,
  Map<String, String>? lock,
) {
  final actual = {
    for (final key in keys)
      if (_key(key).evaluate().isNotEmpty)
        key: _rect(tester.getRect(_key(key))),
  };
  if (lock == null) {
    // ignore: avoid_print
    print("S6FL2 lock '$name': $actual,");
    fail('no lock for $name');
  }
  expect(actual, lock, reason: name);
}
