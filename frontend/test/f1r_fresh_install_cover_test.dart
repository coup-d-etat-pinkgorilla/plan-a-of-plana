// f1r (a) 흔들림(CM 2026-12-04 14:00 ⑥ · 관문 ㉒-a 1회차 · 관문 부하에서 5번에 1번): 새 설치도 엔진은 빈 옛 폴더를 한
// 번 확인하며 '확인 중 · 파일 0(또는 모름)' 상태를 잠깐 지난다. 엔진은 첫 요청을 25 ms만 기다리고 그 상태로 답하므로, 부하가
// 크면 제목 화면에 '이전 자료를 옮기는 중입니다' 덮개가 번쩍였다(옮길 자료가 없는데도).
// 이제 제목 화면은 옮길 파일이 하나라도 보인 뒤에만 덮개를 띄운다. 그 전에도 계정 · 첫 실행은 열지 않는다(연결 중으로 본다).
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/widgets/empty_backend_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder get _cover => find.descendant(
  of: find.byKey(const ValueKey('title-page')),
  matching: find.byKey(EmptyBackendOverlay.overlayKey),
);

UserDataMigrationProgress _progress(
  UserDataMigrationPhase phase, {
  int? completed,
  int? total,
}) => UserDataMigrationProgress(
  phase: phase,
  message: 'test',
  completedFiles: completed,
  totalFiles: total,
);

void main() {
  test('legacy files are found only when a count is above zero', () {
    expect(_progress(UserDataMigrationPhase.checking).foundLegacyFiles, isFalse);
    expect(
      _progress(UserDataMigrationPhase.checking, completed: 0).foundLegacyFiles,
      isFalse,
    );
    expect(
      _progress(
        UserDataMigrationPhase.copying,
        completed: 0,
        total: 0,
      ).foundLegacyFiles,
      isFalse,
    );
    expect(
      _progress(UserDataMigrationPhase.checking, completed: 1).foundLegacyFiles,
      isTrue,
    );
    expect(
      _progress(
        UserDataMigrationPhase.copying,
        completed: 0,
        total: 26,
      ).foundLegacyFiles,
      isTrue,
    );
  });

  testWidgets(
    'the title shows no migration cover until a legacy file is seen, and no account under it',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final service = MockAppService();
      addTearDown(service.dispose);
      service.setUserDataMigrationProgress(
        _progress(UserDataMigrationPhase.checking),
      );
      await tester.pumpWidget(BAPlannerApp(service: service, showTitle: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('title-page')), findsOneWidget);
      expect(_cover, findsNothing);
      expect(
        find.byKey(const ValueKey('title-account-name-label')),
        findsNothing,
      );

      // 새 설치의 빈 이관이 지나는 다른 순간들.
      for (final empty in [
        _progress(UserDataMigrationPhase.checking, completed: 0),
        _progress(UserDataMigrationPhase.copying, completed: 0, total: 0),
        _progress(UserDataMigrationPhase.verifying, completed: 0, total: 0),
      ]) {
        service.setUserDataMigrationProgress(empty);
        await tester.pump();
        expect(_cover, findsNothing, reason: '${empty.phase}');
      }

      // 진짜 이관: 확인 단계에서 파일이 보이면 덮개가 뜬다.
      service.setUserDataMigrationProgress(
        _progress(UserDataMigrationPhase.checking, completed: 3),
      );
      await tester.pump();
      expect(_cover, findsOneWidget);
      service.setUserDataMigrationProgress(
        _progress(UserDataMigrationPhase.copying, completed: 1, total: 26),
      );
      await tester.pump();
      expect(_cover, findsOneWidget);
      // 마무리 단계는 수가 없다 — 한 번 파일을 봤으면 이관이 끝날 때까지 덮개를 유지한다.
      service.setUserDataMigrationProgress(
        _progress(UserDataMigrationPhase.initializing),
      );
      await tester.pump();
      expect(_cover, findsOneWidget);

      service.setUserDataMigrationProgress(null);
      await tester.pump();
      expect(_cover, findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
