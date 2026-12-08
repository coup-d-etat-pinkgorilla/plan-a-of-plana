// FE8-g3: 아이템 진행 창(시안 Scan-Item-Run 진행 · 일시정지 · 끝). 예전 학생 dock 시험(STUDENT SCAN · 현재 학생 카드)은
// 학생이 FE8-g2부터 dock을 쓰지 않아 이 진행 창 시험으로 바꿨다.
// ㉓ B1 · B2 · B3 · B4(사용자 12-06 · CM 15:05): KPI 타일 · 가운데 카드가 없고, 읽은 목록이 아래에서 쌓이며 올라가고,
// 일시정지 · 끝 사유는 버튼 위 알림이며, 분석 중에는 경고 줄이 분석 안내다.
// MK 판 7(CM 12-07 20:10 · ㉕-c): 설계 크기 375×1000 · 큰 숫자 +30% · 읽은 목록은 위에서 쌓이는 카드(새 카드가 맨 위)라
// 쌓임 방향 · 좌표 기대를 판 7 값으로 바꿨다(사용자 승인 목록). 카드 · 칩 · 대기열은 `g25c_scan_dock_cards_test.dart`.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/ui/kit/kit_pressable.dart';
import 'package:ba_planner_v7/ui/widgets/scan_companion_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

const _kinds = [
  ScanCompanionKind(
    id: 'tech_notes',
    label: '기술 노트',
    chipLabel: '28칸',
    chipTone: AppTones.pink,
  ),
  ScanCompanionKind(
    id: 'tactical_bd',
    label: '전술 교육 BD',
    chipLabel: '대기',
    chipTone: AppTones.gray,
  ),
];

ScanCompanionState _state({
  ScanCompanionPhase phase = ScanCompanionPhase.running,
  List<ScanCompanionKind> kinds = _kinds,
  ScanCompanionCard? card,
  List<ScanCompanionLogLine> log = const [],
  List<ScanCompanionFeedRow> feed = const [],
  bool analyzing = false,
  VoidCallback? onPause,
  VoidCallback? onResume,
  VoidCallback? onCancel,
  VoidCallback? onOpenReview,
}) => ScanCompanionState(
  phase: phase,
  analyzing: analyzing,
  names: '기술 노트 · 전술 교육 BD',
  chipLabel: '진행 중',
  chipTone: AppTones.pink,
  countText: '28',
  countCaption: '칸 · 1번째 / 2종류',
  fraction: null,
  barColor: AppColors.accent,
  kinds: kinds,
  reading: kinds.first,
  card: card,
  log: log,
  feed: feed,
  onPause: onPause,
  onResume: onResume,
  onCancel: onCancel,
  onOpenReview: onOpenReview,
);

Future<void> _pump(
  WidgetTester tester,
  ScanCompanionState state, {
  Size size = const Size(375, 1000),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: SizedBox.fromSize(
        size: size,
        child: ScanCompanionDock(state: state),
      ),
    ),
  );
  await tester.pump();
}

String? _text(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data;

VoidCallback? _pressed(WidgetTester tester, String key) => tester
    .widget<KitPressable>(
      find.descendant(of: _key(key), matching: find.byType(KitPressable)),
    )
    .onPressed;

void main() {
  testWidgets('running window: names, count, kinds, feed, buttons', (
    tester,
  ) async {
    var cancelled = 0;
    var paused = 0;
    await _pump(
      tester,
      _state(
        onPause: () => paused += 1,
        onCancel: () => cancelled += 1,
        feed: const [
          ScanCompanionFeedRow(
            id: 'ooparts-end',
            text: '오파츠 12칸 완료',
            tone: AppTones.ok,
          ),
          ScanCompanionFeedRow(
            id: 'tech_notes-slot-0',
            text: '밀레니엄 최상급',
            value: 'x112',
            tone: AppTones.ok,
          ),
        ],
      ),
    );
    expect(_text(tester, 'scan-dock-title'), 'Plan A · 아이템 스캔');
    expect(_text(tester, 'scan-dock-names'), '기술 노트 · 전술 교육 BD');
    expect(find.text('진행 중'), findsOneWidget);
    expect(_text(tester, 'scan-dock-count'), '28');
    expect(_text(tester, 'scan-dock-count-caption'), '칸 · 1번째 / 2종류');
    // 전체 분모 · % · 남은 시간은 고정 형식 밖이라 그리지 않는다.
    expect(find.textContaining('%'), findsNothing);
    expect(find.textContaining('남은 시간'), findsNothing);
    expect(_key('scan-dock-kind-tech_notes'), findsOneWidget);
    expect(_key('scan-dock-kind-tactical_bd'), findsOneWidget);
    expect(find.text('28칸'), findsOneWidget);
    expect(find.text('대기'), findsOneWidget);
    // ㉓ B1 · B2: KPI 타일 셋 · NOW READING · 카드가 없다.
    expect(find.text('NOW READING'), findsNothing);
    expect(_key('scan-dock-reading'), findsNothing);
    expect(_key('scan-dock-card'), findsNothing);
    for (final label in ['바뀐 수량', '확인 필요', '그대로']) {
      expect(find.text(label), findsNothing);
    }
    for (var index = 0; index < 3; index += 1) {
      expect(_key('scan-dock-kpi-$index'), findsNothing);
    }
    // ㉓ B3 · 판 7: 읽은 목록(새 카드 위 · 오래된 카드 아래).
    expect(find.text('최근 기록'), findsNothing);
    expect(_key('scan-dock-feed'), findsOneWidget);
    expect(_key('scan-dock-feed-ooparts-end'), findsOneWidget);
    expect(find.text('오파츠 12칸 완료'), findsOneWidget);
    expect(find.text('x112'), findsOneWidget);
    expect(
      tester.getRect(_key('scan-dock-feed-ooparts-end')).top,
      greaterThan(tester.getRect(_key('scan-dock-feed-tech_notes-slot-0')).top),
    );
    expect(_key('scan-dock-notice'), findsNothing);
    expect(_key('scan-dock-warning'), findsOneWidget);
    expect(find.text('마우스 · 키보드를 쓰면 일시정지합니다 · Esc 중지'), findsOneWidget);
    expect(_key('scan-dock-open-review'), findsNothing);

    await tester.tap(_key('scan-dock-pause'));
    await tester.tap(_key('scan-dock-cancel'));
    expect(paused, 1);
    expect(cancelled, 1);
    // Esc도 중지다(시안 `Esc 중지`).
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(cancelled, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('paused window shows the notice, resume and no warning', (
    tester,
  ) async {
    var resumed = 0;
    await _pump(
      tester,
      _state(
        phase: ScanCompanionPhase.paused,
        onResume: () => resumed += 1,
        onCancel: () {},
        card: const ScanCompanionCard(
          title: '마우스 입력이 감지되어 멈췄습니다',
          body: "게임 화면을 처음 위치로 되돌린 뒤 '이어서'를 누르십시오. 읽은 28칸은 그대로 남습니다.",
          tone: AppTones.warn,
        ),
      ),
    );
    expect(_text(tester, 'scan-dock-notice-title'), '마우스 입력이 감지되어 멈췄습니다');
    expect(
      _text(tester, 'scan-dock-notice-body'),
      "게임 화면을 처음 위치로 되돌린 뒤 '이어서'를 누르십시오. 읽은 28칸은 그대로 남습니다.",
    );
    expect(_key('scan-dock-card'), findsNothing);
    // 알림은 버튼 줄 위에 있다.
    expect(
      tester.getRect(_key('scan-dock-notice')).bottom,
      lessThanOrEqualTo(tester.getRect(_key('scan-dock-resume')).top),
    );
    expect(_key('scan-dock-warning'), findsNothing);
    expect(_key('scan-dock-pause'), findsNothing);
    expect(find.text('이어서'), findsOneWidget);
    await tester.tap(_key('scan-dock-resume'));
    expect(resumed, 1);
  });

  testWidgets('ended window offers only the review button', (tester) async {
    var opened = 0;
    await _pump(
      tester,
      _state(
        phase: ScanCompanionPhase.ended,
        onOpenReview: () => opened += 1,
        card: const ScanCompanionCard(
          title: '스캔을 마쳤습니다',
          body: '곧 플래너가 앞으로 오고 결과 검토가 열립니다. 이 창은 함께 닫힙니다.',
          tone: AppTones.ok,
        ),
      ),
    );
    expect(_text(tester, 'scan-dock-notice-title'), '스캔을 마쳤습니다');
    expect(_key('scan-dock-pause'), findsNothing);
    expect(_key('scan-dock-cancel'), findsNothing);
    expect(_key('scan-dock-warning'), findsNothing);
    await tester.tap(_key('scan-dock-open-review'));
    expect(opened, 1);
  });

  testWidgets('disabled buttons while starting or cancelling', (tester) async {
    await _pump(tester, _state(phase: ScanCompanionPhase.cancelling));
    expect(find.text('중지하는 중…'), findsOneWidget);
    expect(_pressed(tester, 'scan-dock-pause'), isNull);
    expect(_pressed(tester, 'scan-dock-cancel'), isNull);
  });

  testWidgets('the design size scales evenly and seven kinds fit', (
    tester,
  ) async {
    final seven = [
      for (final (index, id) in [
        'ooparts',
        'tech_notes',
        'tactical_bd',
        'activity_reports',
        'student_elephs',
        'equipment',
        'presents',
      ].indexed)
        ScanCompanionKind(
          id: id,
          label: '종류 $index',
          chipLabel: index == 0 ? '완료 · 120칸' : '대기',
          chipTone: index == 0 ? AppTones.ok : AppTones.gray,
        ),
    ];
    final feed = [
      for (var index = 0; index < 30; index += 1)
        ScanCompanionFeedRow(
          id: 'row-$index',
          text: '줄 $index',
          tone: AppTones.ok,
        ),
    ];
    // 높이 540(시안 각주 예) · 1280×720 덮개 · 아주 좁은 창.
    for (final size in const [
      Size(270, 540),
      Size(1280, 720),
      Size(200, 300),
    ]) {
      await _pump(
        tester,
        _state(kinds: seven, feed: feed),
        size: size,
      );
      expect(tester.takeException(), isNull, reason: '$size');
      for (final kind in seven) {
        expect(_key('scan-dock-kind-${kind.id}'), findsOneWidget);
      }
      // 7종이어도 읽은 목록은 종류 줄 아래 · 경고 줄 위에 들어간다(판 7: 새 카드가 맨 위 · 넘친 옛 카드는 아래에서 잘림).
      final newest = tester.getRect(_key('scan-dock-feed-row-29'));
      final warning = tester.getRect(_key('scan-dock-warning'));
      final kind = tester.getRect(_key('scan-dock-kind-presents'));
      expect(newest.bottom, lessThanOrEqualTo(warning.top), reason: '$size');
      expect(newest.top, greaterThan(kind.bottom), reason: '$size');
      expect(_key('scan-dock-feed-row-0'), findsNothing, reason: '$size');
    }
    await _pump(tester, _state(feed: feed));
    // 설계 크기와 같은 창에서 막대 · 버튼 자리(시안 rect ±2px).
    final bar = tester.getRect(_key('scan-dock-bar'));
    expect((bar.left - 14).abs(), lessThanOrEqualTo(2));
    expect((bar.top - 144.6).abs(), lessThanOrEqualTo(2));
    expect((bar.width - 347).abs(), lessThanOrEqualTo(2));
    final kind = tester.getRect(_key('scan-dock-kind-tactical_bd'));
    expect((kind.top - 216).abs(), lessThanOrEqualTo(2));
    final cancel = tester.getRect(_key('scan-dock-cancel'));
    expect((cancel.top - 942).abs(), lessThanOrEqualTo(2));
    expect((cancel.right - 361).abs(), lessThanOrEqualTo(2));
    expect((cancel.height - 44).abs(), lessThanOrEqualTo(2));
    expect(tester.takeException(), isNull);
  });
  testWidgets('a new card joins at the top and pushes the list down', (
    tester,
  ) async {
    List<ScanCompanionFeedRow> rows(int count) => [
      for (var index = 0; index < count; index += 1)
        ScanCompanionFeedRow(id: 'r$index', text: '학생 $index', tone: AppTones.ok),
    ];
    await _pump(tester, _state(feed: rows(3)));
    final before = tester.getRect(_key('scan-dock-feed-r2')).top;
    await _pump(tester, _state(feed: rows(4)));
    // 붙은 직후: 새 카드는 아직 맨 위 자리보다 위에 있다(내려오는 중).
    final entering = tester.getRect(_key('scan-dock-feed-r3')).top;
    expect(entering, lessThan(before));
    await tester.pumpAndSettle();
    // 끝나면 새 카드가 맨 위 자리에, 옛 카드는 한 피치(41) 아래에 있다.
    expect(tester.getRect(_key('scan-dock-feed-r3')).top, closeTo(before, 0.5));
    expect(
      tester.getRect(_key('scan-dock-feed-r2')).top,
      closeTo(before + 41, 0.5),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('analysis keeps the window with the analysis line', (
    tester,
  ) async {
    await _pump(tester, _state(analyzing: true, onCancel: () {}));
    expect(find.text(scanDockAnalyzingText), findsOneWidget);
    expect(find.text('마우스 · 키보드를 쓰면 일시정지합니다 · Esc 중지'), findsNothing);
    expect(_key('scan-dock-cancel'), findsOneWidget);
  });
}
