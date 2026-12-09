// ㉕-d D1 · D2(CM 12-08 21:20 ② · 23:15): 게임 업데이트 뒤 그림 준비처럼 백엔드가 바쁠 때 학생 목록이 10초를 넘기면
// 학생 탭이 영어 원문을 보였고, 탭에 다시 들어오면 보유 학생 전부가 이름 없는 id 카드로 굳었다(앱을 다시 켜야 풀림).
// D1: 목록 요청은 한 번에 하나(같이 받기) · 기한 30초 · 시간 초과면 한 번 더. D2: 목록을 못 받았으면 id 카드를 만들지 않고,
// 탭에 들어올 때 목록부터 다시 읽고, 시간 초과는 한국어 한 줄로 보인다.
import 'dart:async';
import 'dart:convert';

import 'package:ba_planner_v7/app/theme.dart';
import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/mock_app_service.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/process_app_service.dart';
import 'package:ba_planner_v7/ui/pages/student_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/f3d_seeded_account.dart';
import 'planning_protocol_client_test.dart' show FakeBackendProcess;

const _catalogMethod = 'planning.student.catalog';
const _emptyCatalog = <String, dynamic>{
  'sort': 'display_name_then_id',
  'students': <Object?>[],
};

List<Map<String, dynamic>> _catalogRequests(FakeBackendProcess process) =>
    process.writes
        .map((line) => Map<String, dynamic>.from(jsonDecode(line) as Map))
        .where((message) => message['method'] == _catalogMethod)
        .toList();

Future<(ProcessAppService, FakeBackendProcess)> _service({
  Duration catalogTimeout = const Duration(seconds: 5),
  Duration catalogRetryDelay = const Duration(milliseconds: 10),
}) async {
  final process = FakeBackendProcess();
  final service = ProcessAppService(
    PlanningProtocolClient(
      () async => process,
      defaultTimeout: const Duration(milliseconds: 30),
    ),
    catalogTimeout: catalogTimeout,
    catalogRetryDelay: catalogRetryDelay,
  );
  addTearDown(service.dispose);
  await service.reconnect();
  return (service, process);
}

class _FlakyCatalogService extends MockAppService {
  _FlakyCatalogService({required this.failures, super.repositoryStates});

  /// 앞에서부터 이만큼은 시간 초과로 실패한다.
  int failures;
  int calls = 0;

  @override
  Future<List<StudentCatalogEntry>> listStudents() async {
    calls += 1;
    if (failures > 0) {
      failures -= 1;
      throw TimeoutException(
        'Backend request timed out: $_catalogMethod',
        studentCatalogTimeout,
      );
    }
    return super.listStudents();
  }
}

Widget _page(MockAppService service, {bool active = true}) => MaterialApp(
  theme: BAPlannerTheme.dark(),
  home: Scaffold(
    body: StudentPage(service: service, onAddToPlan: (_) {}, active: active),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('D1 기한: 학생 목록만 30초 · 다시 묻기 전 2초', () {
    expect(studentCatalogTimeout, const Duration(seconds: 30));
    expect(studentCatalogRetryDelay, const Duration(seconds: 2));
  });

  test('D1: 동시에 부른 학생 목록은 요청 하나를 같이 받는다', () async {
    final (service, process) = await _service();
    final first = service.listStudents();
    final second = service.listStudents();
    await Future<void>.delayed(Duration.zero);
    final requests = _catalogRequests(process);
    expect(requests, hasLength(1));
    process.respond(requests.single, _emptyCatalog);
    expect(await first, isEmpty);
    expect(identical(await first, await second), isTrue);
    // 끝난 뒤 부르면 새로 묻는다(보관하지 않는다).
    final third = service.listStudents();
    await Future<void>.delayed(Duration.zero);
    expect(_catalogRequests(process), hasLength(2));
    process.respond(_catalogRequests(process).last, _emptyCatalog);
    expect(await third, isEmpty);
  });

  test('D1: 학생 목록은 기본 기한보다 늦게 와도 받는다', () async {
    final (service, process) = await _service();
    final pending = service.listStudents();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final requests = _catalogRequests(process);
    expect(requests, hasLength(1));
    process.respond(requests.single, _emptyCatalog);
    expect(await pending, isEmpty);
  });

  test('D1: 시간 초과면 한 번 더 묻고 그 답을 받는다', () async {
    final (service, process) = await _service(
      catalogTimeout: const Duration(milliseconds: 150),
    );
    final pending = service.listStudents();
    // 첫 요청이 시간 초과되고 둘째 요청이 나오는 즉시 답한다(둘째 기한 안).
    for (
      var attempt = 0;
      attempt < 200 && _catalogRequests(process).length < 2;
      attempt += 1
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final requests = _catalogRequests(process);
    expect(requests, hasLength(2));
    // 첫 요청의 늦은 답은 버려지고, 둘째 요청의 답을 받는다.
    process.respond(requests.first, _emptyCatalog);
    process.respond(requests.last, _emptyCatalog);
    expect(await pending, isEmpty);
  });

  test('D1: 두 번 시간 초과면 실패를 올리고, 다음 부름은 새로 묻는다', () async {
    final (service, process) = await _service(
      catalogTimeout: const Duration(milliseconds: 40),
    );
    final failed = expectLater(
      service.listStudents(),
      throwsA(isA<TimeoutException>()),
    );
    await failed;
    expect(_catalogRequests(process), hasLength(2));
    final next = service.listStudents();
    await Future<void>.delayed(Duration.zero);
    expect(_catalogRequests(process), hasLength(3));
    process.respond(_catalogRequests(process).last, _emptyCatalog);
    expect(await next, isEmpty);
  });

  testWidgets('D2: 목록 시간 초과는 한국어 한 줄과 다시 시도 · 원문 없음', (tester) async {
    final service = _FlakyCatalogService(
      failures: 1,
      repositoryStates: f3dOwnedStudentStates(const ['airi']),
    );
    addTearDown(service.dispose);
    await tester.pumpWidget(_page(service));
    await tester.pumpAndSettle();
    expect(find.text(studentCatalogTimeoutMessage), findsOneWidget);
    expect(find.textContaining('TimeoutException'), findsNothing);
    expect(find.text('다시 시도'), findsOneWidget);
    await tester.tap(find.text('다시 시도'));
    await tester.pumpAndSettle();
    expect(service.calls, 2);
    expect(find.text(studentCatalogTimeoutMessage), findsNothing);
    expect(find.byKey(const ValueKey('student-page')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('D2: 목록 실패 뒤 탭에 다시 들어오면 목록부터 다시 읽는다', (tester) async {
    final service = _FlakyCatalogService(
      failures: 1,
      repositoryStates: f3dOwnedStudentStates(const ['airi']),
    );
    addTearDown(service.dispose);
    await tester.pumpWidget(_page(service));
    await tester.pumpAndSettle();
    expect(service.calls, 1);
    await tester.pumpWidget(_page(service, active: false));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_page(service));
    await tester.pumpAndSettle();
    expect(service.calls, 2);
    expect(find.text(studentCatalogTimeoutMessage), findsNothing);
    expect(find.byKey(const ValueKey('student-page')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('D2: 목록을 못 받은 채로는 보유 학생을 id 카드로 만들지 않는다', (tester) async {
    final service = _FlakyCatalogService(
      failures: 2,
      repositoryStates: f3dOwnedStudentStates(const ['airi']),
    );
    addTearDown(service.dispose);
    await tester.pumpWidget(_page(service));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_page(service, active: false));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_page(service));
    await tester.pumpAndSettle();
    expect(service.calls, 2);
    expect(find.byKey(const ValueKey('student-airi')), findsNothing);
    expect(find.text(studentCatalogTimeoutMessage), findsOneWidget);
    // 다시 시도해 목록을 받으면 카탈로그 밖 보유 학생도 그때 카드가 된다(지금과 같음).
    await tester.tap(find.text('다시 시도'));
    await tester.pumpAndSettle();
    expect(service.calls, 3);
    await tester.enterText(
      find.byKey(const ValueKey('student-search')),
      'airi',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('student-airi')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
