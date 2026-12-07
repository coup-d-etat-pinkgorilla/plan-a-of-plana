// MM1 부품 시험(시안 W-MM-Parts): 상태 배지 5종 · 출처 칩 · 전 → 후 차이 · 완결성 점 · 판정 8종 · 가림 표시 · 표(빈 상태 · 열 줄임) ·
// 별명 형식 정리. 개발자 도구는 golden 범위 밖이라 위젯 시험으로 고정한다.
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_parts.dart';
import 'package:ba_planner_v7/developer_tools/mm/mm_preview_source.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  double width = 1200,
}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: BAPlannerTheme.dark(),
      home: Scaffold(body: Center(child: child)),
    ),
  );
  await tester.pump();
}

/// 화면에 그려진 글자 전부(Text · RichText, 아이콘 글리프 제외).
List<String> _texts(WidgetTester tester) => [
  for (final widget in tester.widgetList<RichText>(find.byType(RichText)))
    if (widget.text.style?.fontFamily != 'MaterialIcons')
      widget.text.toPlainText(),
];

void main() {
  testWidgets('상태 배지 5종: 글자 · 수 붙임 · 작은 배지 · 아이콘만', (tester) async {
    await _pump(
      tester,
      Wrap(
        children: [
          for (final kind in MmBadgeKind.values) MmBadge(kind),
          const MmBadge(MmBadgeKind.blocked, count: 2),
          const MmBadge(MmBadgeKind.warn, label: '경고', count: 6, small: true),
          const MmBadge(MmBadgeKind.unknown, label: '—', small: true),
          for (final kind in MmBadgeKind.values) MmBadgeIcon(kind),
        ],
      ),
    );
    expect(MmBadgeKind.values.map((kind) => kind.label), [
      '정상',
      '경고',
      '막힘',
      '모름',
      '수동',
    ]);
    for (final label in ['정상', '경고', '막힘', '모름', '수동']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('막힘 2'), findsOneWidget);
    expect(find.text('경고 6'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    // 아이콘 배지의 의미 라벨과 글자 배지의 전체 문구 툴팁을 각각 확인한다.
    for (final kind in MmBadgeKind.values) {
      for (final type in [MmBadgeIcon, MmBadge]) {
        expect(
          find.descendant(
            of: find.byType(type),
            matching: find.byTooltip(kind.label),
          ),
          findsOneWidget,
        );
      }
    }
    // 색 · 모양 문법: 다섯 상태의 글자색이 모두 다르다.
    expect(
      MmBadgeKind.values.map((kind) => kind.foreground).toSet(),
      hasLength(5),
    );
    expect(
      MmBadgeKind.worst([
        MmBadgeKind.ok,
        MmBadgeKind.unknown,
        MmBadgeKind.warn,
      ]),
      MmBadgeKind.warn,
    );
    expect(
      MmBadgeKind.worst([MmBadgeKind.ok, MmBadgeKind.manual]),
      MmBadgeKind.manual,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('출처 칩: 저장소 kind · 버전 / 수동 / 생성 / 출처 없음 / 확인되지 않음', (
    tester,
  ) async {
    await _pump(
      tester,
      const Wrap(
        children: [
          MmSourceChip(MmStoreSource('students', 'jp-1.74.0')),
          MmSourceChip(MmManualSource()),
          MmSourceChip(MmGeneratedSource()),
          MmSourceChip(MmGeneratedSource('calc-jp-1.74.0')),
          MmSourceChip(MmNoSource()),
          MmSourceChip(MmUnverifiedSource()),
        ],
      ),
    );
    for (final text in [
      'students · jp-1.74.0',
      '수동',
      '생성',
      '생성 · calc-jp-1.74.0',
      '출처 없음',
      '확인되지 않음',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('전 → 후 차이 · 완결성 점 · 판정 8종', (tester) async {
    await _pump(
      tester,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const MmDiffCell(
            before: 'jp-1.73.0-e2baf70e',
            after: 'jp-1.74.0-91c3d05a',
            mono: true,
          ),
          const MmDiffCell(before: '공통 +20', after: '삭제', deleted: true),
          const MmCompletenessHead(),
          const MmCompletenessDots([
            MmBadgeKind.ok,
            MmBadgeKind.manual,
            MmBadgeKind.unknown,
            MmBadgeKind.ok,
            MmBadgeKind.blocked,
            MmBadgeKind.warn,
          ]),
          Wrap(
            children: [
              for (final verdict in MmVerdict.values) MmVerdictChip(verdict),
            ],
          ),
        ],
      ),
    );
    expect(find.text('jp-1.73.0-e2baf70e'), findsOneWidget);
    expect(find.text('jp-1.74.0-91c3d05a'), findsOneWidget);
    expect(find.text('→'), findsNWidgets(2));
    expect(find.text('삭제'), findsOneWidget);
    for (final head in mmCompletenessHeads) {
      expect(find.text(head), findsOneWidget);
    }
    // 점마다 이름이 툴팁(숨은 글자)으로 붙는다. 순서는 스탯 · 선물 · 성장 재화 · 초상 · 엘레프 · 인식.
    expect(find.byTooltip('스탯 · 정상'), findsOneWidget);
    expect(find.byTooltip('선물 · 수동'), findsOneWidget);
    expect(find.byTooltip('성장 재화 · 모름'), findsOneWidget);
    expect(find.byTooltip('엘레프 · 막힘'), findsOneWidget);
    expect(find.byTooltip('인식 · 경고'), findsOneWidget);
    expect(MmVerdict.values, hasLength(8));
    expect(MmVerdict.values.map((verdict) => verdict.label), [
      '정상',
      '주소 키 없음',
      '번들 이름 바뀜',
      '번들 해시 바뀜',
      '텍스처 없음',
      '수동',
      'KR에 없음',
      'JP 보충 팩',
    ]);
    for (final verdict in MmVerdict.values) {
      expect(find.text(verdict.label), findsWidgets);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('가림 표시는 값 문자열을 그리지 않는다(설정됨 / 없음만)', (tester) async {
    await _pump(
      tester,
      const Column(
        mainAxisSize: MainAxisSize.min,
        children: [MmMasked(present: true), MmMasked(present: false)],
      ),
    );
    expect(find.text('설정됨'), findsOneWidget);
    expect(find.text('없음'), findsOneWidget);
    // 그려진 글자는 고정 문구뿐이다(키 값을 받는 자리가 없다).
    expect(_texts(tester).toSet(), {'●●●●●●●●●●', '설정됨', '없음', '값은 표시하지 않음'});
    expect(find.byType(SelectableText), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('표: 고정 머리 · 행 꼴 · 빈 상태 · 좁으면 열을 뺀다', (tester) async {
    Widget table(double width, int rows) => SizedBox(
      width: width,
      height: 300,
      child: MmTable(
        keyPrefix: 'parts-table',
        columns: const [
          MmColumn('대상'),
          MmColumn('값', width: 220, hideBelow: 600),
          MmColumn('상태', width: 70),
        ],
        rowCount: rows,
        toneOf: (index) => MmRowTone.values[index % MmRowTone.values.length],
        empty: const MmEmptyTable(
          title: '정상 아닌 항목이 없습니다',
          kind: MmBadgeKind.ok,
        ),
        cells: (index) => [
          Text('행 $index'),
          Text('값 $index'),
          const MmBadge(MmBadgeKind.ok, small: true),
        ],
      ),
    );
    await _pump(tester, table(900, 5));
    expect(find.text('대상'), findsOneWidget);
    expect(find.text('값'), findsOneWidget);
    expect(find.text('값 0'), findsOneWidget);
    expect(find.byKey(const ValueKey('parts-table-row-4')), findsOneWidget);

    await _pump(tester, table(500, 5));
    expect(find.text('값'), findsNothing, reason: '600보다 좁으면 값 열을 뺀다');
    expect(find.text('값 0'), findsNothing);
    expect(find.text('행 0'), findsOneWidget);

    await _pump(tester, table(900, 0));
    expect(find.text('정상 아닌 항목이 없습니다'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('별명 형식 정리: 공백 · 같은 학생 안 중복 · 빈 값만 고치고 겹침은 막지 않는다', () {
    final result = mmNormalizeAliases([
      '매지컬 레이사',
      '레이사  매지컬',
      '매지컬 레이사',
      '   ',
      ' 레이사 ',
    ]);
    expect(result.aliases, ['매지컬 레이사', '레이사 매지컬', '레이사']);
    expect(result.fixes.map((fix) => fix.$2), [
      '공백 정리 → "레이사 매지컬"로 저장',
      '같은 학생 안 중복 → 하나만 저장',
      '빈 별명 → 저장하지 않음',
      '공백 정리 → "레이사"로 저장',
    ]);
    final index = MmAliasIndex(
      names: const {'a': '레이사', 'b': '레이사(매지컬)', 'c': '마리(아이돌)'},
      aliases: const {
        'b': ['레이사', '마법소녀'],
        'c': ['마법소녀'],
      },
      rules: const {},
    );
    expect(index.sharing('마법소녀', 'b'), ['c']);
    expect(index.namedExactly('레이사'), ['a']);
  });
}
