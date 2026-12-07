// 남은 일 2번(CM 11-24 17:30): 배포본(release 빌드)에서는 머리의 개발 상태 패널 단추와 패널을 두지 않는다.
// 시험은 debug 빌드라 [debugDevelopmentPanelOverride]로 배포본을 흉내 낸다.
import 'package:ba_planner_v7/app/app.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/ui/app_shell.dart';
import 'package:ba_planner_v7/ui/widgets/development_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pumpApp(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1600, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final service = MockAppService();
  addTearDown(service.dispose);
  await tester.pumpWidget(BAPlannerApp(service: service));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => debugDevelopmentPanelOverride = null);

  test('the default follows the build kind (tests run in debug)', () {
    expect(developmentPanelAvailable, isTrue);
  });

  testWidgets('release: no header button and no panel', (tester) async {
    debugDevelopmentPanelOverride = false;
    await _pumpApp(tester);
    expect(
      find.byKey(const ValueKey('header-development-panel')),
      findsNothing,
    );
    expect(find.byTooltip('개발 상태 패널'), findsNothing);
    expect(find.byType(DevelopmentPanel), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('development run: the button opens the panel', (tester) async {
    debugDevelopmentPanelOverride = true;
    await _pumpApp(tester);
    final button = find.byKey(const ValueKey('header-development-panel'));
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(DevelopmentPanel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
