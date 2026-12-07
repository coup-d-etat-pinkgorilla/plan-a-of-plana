// X3BD golden: 첫 시작 이관 진행 덮개(contracts/startup-user-data-v1 `user_data_migrating`).
//
// - `startup-migrating`: 앱 셸 → 학생 탭. Mock 이관 진행(복사 중 · 파일 1,840/5,721 · 700.0 MB / 2.1 GB · 32%)을 얹은
//   모습. Empty-Backend와 같은 자리 · 같은 1040×300 사선 패널에 제목 "이전 자료를 옮기는 중입니다", 두 줄 안내, 진행 막대(32%),
//   아래 줄 진행 한 줄 · 분홍 링크 "설정 · 계산 엔진 연결 보기" · 누를 수 없는 분홍 안내 "자동으로 넘어감". 머리글 칩은 분홍
//   "이전 자료 옮기는 중". 도는 표시는 없다(장면이 정착한다).
// 공용 도구는 golden_harness.dart의 공개 함수만 쓴다(harness는 고치지 않는다).
//
// PNG 생성(사용자 PC, Windows):  .\frontend\tool\fe_gate.ps1 -UpdateGoldens
// 비교:                          .\frontend\tool\fe_gate.ps1
@Tags(['golden'])
library;

import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/ui/widgets/empty_backend_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'golden_harness.dart';

void main() {
  setUpAll(loadGoldenFonts);

  testWidgets('startup-migrating', (tester) async {
    setGoldenViewport(tester);
    final service = GoldenMockAppService();
    addTearDown(service.dispose);

    await tester.pumpWidget(goldenBoundary(BAPlannerApp(service: service)));
    await tester.pumpAndSettle();
    final tab = find.byKey(const ValueKey('top-tab-students'));
    expect(
      tab,
      findsOneWidget,
      reason: 'golden navigation key top-tab-students',
    );
    await tester.tap(tab);
    await tester.pumpAndSettle();
    service.setUserDataMigrationProgress(
      const UserDataMigrationProgress(
        phase: UserDataMigrationPhase.copying,
        message: 'Mock: 이전 자료를 옮기는 중입니다.',
        completedFiles: 1840,
        totalFiles: 5721,
        completedBytes: 734003200,
        totalBytes: 2259693964,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(EmptyBackendOverlay.panelKey), findsOneWidget);
    expect(find.byKey(EmptyBackendOverlay.migrationBarKey), findsOneWidget);
    expect(find.byKey(EmptyBackendHeaderChip.chipKey), findsOneWidget);
    await expectGoldenScene(tester, 'startup-migrating');
  }, variant: goldenPlatform);
}
