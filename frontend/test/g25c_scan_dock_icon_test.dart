// ㉕-c MK 판 7(handoff 1절 5 · 2절): 진행 창 머리 띠 표지는 분홍 사선 표지 대신 앱 아이콘(16×16 r4 · 기울이지 않음)이다.
// 표지만 따로 뺄 수 있게 이 시험도 따로 둔다(`patch_dock.py --without-icon`이면 이 파일도 들어가지 않는다).
import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/ui/widgets/scan_companion_dock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the header mark is the 16 x 16 app icon', (tester) async {
    const kind = ScanCompanionKind(
      id: 'tech_notes',
      label: '기술 노트',
      chipLabel: '대기',
      chipTone: AppTones.gray,
    );
    await tester.binding.setSurfaceSize(const Size(375, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: SizedBox(
          width: 375,
          height: 1000,
          child: ScanCompanionDock(
            state: ScanCompanionState(
              phase: ScanCompanionPhase.running,
              names: '기술 노트',
              chipLabel: '진행 중',
              chipTone: AppTones.pink,
              countText: '0',
              countCaption: '칸',
              fraction: null,
              barColor: AppColors.accent,
              kinds: [kind],
            ),
          ),
        ),
      ),
    );
    final mark = find.byKey(const ValueKey('scan-dock-app-icon'));
    expect(tester.getSize(mark), const Size(16, 16));
    expect(
      find.descendant(of: mark, matching: find.byType(CustomPaint)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
