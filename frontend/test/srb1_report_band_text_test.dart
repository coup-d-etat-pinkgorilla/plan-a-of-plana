// SRB1: 스캔 신고 띠 문구를 칸 종류별로 나눠 쓴다(사용자 결정 2026-11-07). XB IFG3 실기(2026-11-07 20:33)에서 83칸을
// 모두 보조 방식으로 읽었는데 띠가 "83칸을 읽지 못했습니다"로 나왔다 — 띠 숫자가 문제 칸 합이었기 때문이다. 이제 못 읽은
// 칸 → 확정 못 한 칸 → 보조 방식으로 읽은 칸 순서로 0이 아닌 부분만 잇는다. 띠가 뜨는 조건(문제 칸 합 > 0)은 그대로다.
// 넘침: 학생 · 아이템 결과 보드를 1280×720 · 2560×1392에서 띄워 띠 폭을 재고, 가장 좁은 폭에 가장 긴 문구(세 부분, 각 세
// 자리 수)를 그린다(사용자 결정). 시험 글꼴은 실제 글꼴과 폭이 다르다 — 실기 화면은 따로 본다.
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/scanner_service.dart';
import 'package:ba_planner_v7/services/window_dock_service.dart';
import 'package:ba_planner_v7/ui/scan/report/scan_report_band.dart';
import 'package:ba_planner_v7/ui/scan/scan_tab_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';

const _head = '이번 스캔에서 ';
const _tail = ' — 신고하면 다음 버전 개선에 씁니다.';

Map<String, dynamic> _summaryWire({
  required int failed,
  required int unconfirmed,
  required int fallback,
}) => {
  'fallback_cells': fallback,
  'unconfirmed_cells': unconfirmed,
  'failed_slots': failed,
  'candidate_count': 1,
  'review_required_count': 1,
  'evidence_status_counts': {'uncertain': 1},
  'unlock_recaptures': 0,
  'limits': {
    'fallback_cells': null,
    'unconfirmed_cells': null,
    'failed_slots': null,
  },
  'limit_exceeded': null,
  'limit_calibration': 'pending',
};

/// 신고 요약만 정한 값으로 답하는 Mock(스캔 흐름은 기본 Mock 그대로).
class _SummaryMock extends F3dScannedMockAppService {
  _SummaryMock({
    required this.failed,
    required this.unconfirmed,
    required this.fallback,
  }) : super(scannerScenario: MockScannerScenario.reviewRequired);

  final int failed;
  final int unconfirmed;
  final int fallback;

  @override
  Future<ScannerReportSummary> scannerReportSummary(
    ScannerSession session,
  ) async => ScannerReportSummary.fromWire(
    _summaryWire(failed: failed, unconfirmed: unconfirmed, fallback: fallback),
  );
}

/// 네이티브 창 붙이기가 없는 시험 대역(아이템 큐는 붙이기 실패에도 그대로 진행한다).
class _NoDock implements WindowDockService {
  @override
  Future<ScanDockPlacement> dockBeside(String targetId) =>
      Future.error(StateError('no native dock in this test'));

  @override
  Future<void> restore() async {}
}

const _target = ScannerTarget(
  id: 'mock-window',
  title: 'Mock Blue Archive',
  status: ScannerTargetStatus.ready,
  foreground: true,
  clientWidth: 2560,
  clientHeight: 1440,
  game: ScannerTargetGame.blueArchive,
);

Finder _key(String key) => find.byKey(ValueKey(key));

String? _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data;

Future<ScanTabPage> _openScanTab(
  WidgetTester tester,
  MockAppService service,
  Size size,
) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
  final page = tester.widget<ScanTabPage>(
    find.byType(ScanTabPage, skipOffstage: false),
  );
  page.connectedTarget!.connect(_target);
  await tester.pumpAndSettle();
  await tester.tap(_key('top-tab-scan'));
  await tester.pumpAndSettle();
  return page;
}

Future<void> _runToEnd(WidgetTester tester) async {
  await tester.tap(_key('scan-pick-start'));
  for (var step = 0; step < 20; step += 1) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

Future<void> _finishStudentScan(WidgetTester tester, ScanTabPage page) async {
  page.controller.pickStudent(StudentScanMode.full);
  await tester.pump();
  await _runToEnd(tester);
  expect(_key('scan-review'), findsOneWidget);
}

Future<void> _finishItemScan(WidgetTester tester, ScanTabPage page) async {
  page.controller
    ..windowDockService = _NoDock()
    ..pickInventory(const [InventoryScanProfile.techNotes]);
  await tester.pump();
  await _runToEnd(tester);
  expect(_key('scan-item-review'), findsOneWidget);
}

String _longest() => scanReportBandText(
  failedSlots: 999,
  unconfirmedCells: 999,
  fallbackCells: 999,
);

/// 보드 띠가 실제로 받은 폭(띠 위젯의 배치 폭 — 보드가 줄일 때는 줄이기 전 시안 단위).
final _bandWidths = <String, double>{};

void main() {
  group('band text by cell kind', () {
    const cases = <(int, int, int), String>{
      (0, 0, 83): '83칸은 보조 방식으로 읽었습니다',
      (3, 0, 5): '3칸을 읽지 못했고 5칸은 보조 방식으로 읽었습니다',
      (1, 2, 4): '1칸을 읽지 못했고 2칸을 확정하지 못했고 4칸은 보조 방식으로 읽었습니다',
      (1, 0, 0): '1칸을 읽지 못했습니다',
      (0, 2, 0): '2칸을 확정하지 못했습니다',
      (1, 2, 0): '1칸을 읽지 못했고 2칸을 확정하지 못했습니다',
      (0, 2, 4): '2칸을 확정하지 못했고 4칸은 보조 방식으로 읽었습니다',
    };
    for (final MapEntry(key: (failed, unconfirmed, fallback), value: body)
        in cases.entries) {
      test('failed=$failed unconfirmed=$unconfirmed fallback=$fallback', () {
        expect(
          scanReportBandText(
            failedSlots: failed,
            unconfirmedCells: unconfirmed,
            fallbackCells: fallback,
          ),
          '$_head$body$_tail',
        );
      });
    }

    test('the IFG3 sample and a lone unread cell read as the decision', () {
      expect(
        scanReportBandText(
          failedSlots: 0,
          unconfirmedCells: 0,
          fallbackCells: 83,
        ),
        '이번 스캔에서 83칸은 보조 방식으로 읽었습니다 — 신고하면 다음 버전 개선에 씁니다.',
      );
      expect(
        scanReportBandText(
          failedSlots: 1,
          unconfirmedCells: 0,
          fallbackCells: 0,
        ),
        '이번 스캔에서 1칸을 읽지 못했습니다 — 신고하면 다음 버전 개선에 씁니다.',
      );
    });

    test('all zero keeps the old sentence (the tab draws no band then)', () {
      expect(
        scanReportBandText(
          failedSlots: 0,
          unconfirmedCells: 0,
          fallbackCells: 0,
        ),
        '${_head}0칸을 읽지 못했습니다$_tail',
      );
    });

    test('the summary decoder still rejects a negative count', () {
      for (final key in const [
        'failed_slots',
        'unconfirmed_cells',
        'fallback_cells',
      ]) {
        expect(
          () => ScannerReportSummary.fromWire({
            ..._summaryWire(failed: 0, unconfirmed: 0, fallback: 1),
            key: -1,
          }),
          throwsFormatException,
          reason: key,
        );
      }
    });

    testWidgets('the band draws the split sentence by default', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 900,
              height: scanReportBandHeight,
              child: ScanReportBand(
                failedSlots: 0,
                unconfirmedCells: 0,
                fallbackCells: 83,
                onReport: () {},
                onDismiss: () {},
              ),
            ),
          ),
        ),
      );
      expect(
        _text(tester, 'scan-report-band-text'),
        '${_head}83칸은 보조 방식으로 읽었습니다$_tail',
      );
      expect(find.text('신고하기'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('scan tab band', () {
    testWidgets('83 fallback cells show the fallback sentence', (tester) async {
      final service = _SummaryMock(failed: 0, unconfirmed: 0, fallback: 83);
      addTearDown(service.dispose);
      final page = await _openScanTab(tester, service, const Size(2560, 1392));
      await _finishStudentScan(tester, page);
      expect(_key('scan-report-band'), findsOneWidget);
      expect(
        _text(tester, 'scan-report-band-text'),
        '이번 스캔에서 83칸은 보조 방식으로 읽었습니다 — 신고하면 다음 버전 개선에 씁니다.',
      );
      expect(_key('scan-report-header-open'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('all zero draws no band but keeps the header entry', (
      tester,
    ) async {
      final service = _SummaryMock(failed: 0, unconfirmed: 0, fallback: 0);
      addTearDown(service.dispose);
      final page = await _openScanTab(tester, service, const Size(2560, 1392));
      await _finishStudentScan(tester, page);
      expect(_key('scan-report-band'), findsNothing);
      expect(_key('scan-report-header-open'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('longest sentence fits without overflow', () {
    for (final size in const [Size(1280, 720), Size(2560, 1392)]) {
      for (final board in const ['student', 'item']) {
        final label = '$board ${size.width.toInt()}x${size.height.toInt()}';
        testWidgets('$label board', (tester) async {
          final service = _SummaryMock(
            failed: 999,
            unconfirmed: 999,
            fallback: 999,
          );
          addTearDown(service.dispose);
          final page = await _openScanTab(tester, service, size);
          if (board == 'student') {
            await _finishStudentScan(tester, page);
          } else {
            await _finishItemScan(tester, page);
          }
          expect(_key('scan-report-band'), findsOneWidget);
          expect(_text(tester, 'scan-report-band-text'), _longest());
          expect(tester.takeException(), isNull);
          final width = tester.getSize(_key('scan-report-band')).width;
          final paragraph = tester.renderObject<RenderParagraph>(
            _key('scan-report-band-text'),
          );
          _bandWidths[label] = width;
          debugPrint(
            'SRB1 band $label width=${width.toStringAsFixed(1)} '
            'maxLines=${paragraph.maxLines} '
            'ellipsis=${paragraph.didExceedMaxLines}',
          );
        });
      }
    }

    testWidgets('at the narrowest measured band width', (tester) async {
      expect(
        _bandWidths,
        hasLength(4),
        reason: 'the four board tests above measure the widths first',
      );
      final narrowest = _bandWidths.values.reduce((a, b) => a < b ? a : b);
      await tester.binding.setSurfaceSize(const Size(2560, 1392));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: narrowest,
                height: scanReportBandHeight,
                child: ScanReportBand(
                  failedSlots: 999,
                  unconfirmedCells: 999,
                  fallbackCells: 999,
                  onReport: () {},
                  onDismiss: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(_text(tester, 'scan-report-band-text'), _longest());
      final paragraph = tester.renderObject<RenderParagraph>(
        _key('scan-report-band-text'),
      );
      expect(paragraph.maxLines, 1);
      expect(paragraph.overflow, TextOverflow.ellipsis);
      debugPrint(
        'SRB1 band narrowest width=${narrowest.toStringAsFixed(1)} '
        'maxLines=${paragraph.maxLines} '
        'ellipsis=${paragraph.didExceedMaxLines}',
      );
    });
  });
}
