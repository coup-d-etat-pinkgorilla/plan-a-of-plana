// R-100(CM 2026-12-04 00:50 · 외부 테스터 ㉑): 다른 PC의 첫 실행에서 백엔드의 첫 답이 10초를 넘겨
// `repository.profile.list` 시간 초과로 고른 계정이 비고, `assets.prepare.status`가 한 번도 안 읽혀 게임 폴더 입력이
// 잠겼다(읽힌 뒤에야 열린다 · 실패 뒤 다시 묻지 않았다).
// ① 셸 · 설정의 계정 읽기([listProfilesAfterSlowStart])는 시간 초과면 한 번만, 더 긴 첫 읽기 제한으로 다시 묻는다
//    (F1R2와 같은 규칙 — 클라이언트 공통 재시도는 두지 않는다). 다른 오류 · 두 번째 시간 초과는 그대로 넘긴다.
// ② 준비 컨트롤러는 읽힌 적 없는 status가 시간 초과면 잠시 뒤 저절로 다시 읽어 폴더 입력을 연다. 계약 오류는 저절로
//    다시 읽지 않는다.
import 'dart:async';

import 'package:ba_planner_v7/services/app_service.dart';
import 'package:ba_planner_v7/services/asset_preparation_service.dart';
import 'package:ba_planner_v7/services/mock_asset_preparation.dart';
import 'package:ba_planner_v7/services/planning_protocol_client.dart';
import 'package:ba_planner_v7/services/repository_service.dart';
import 'package:ba_planner_v7/services/slow_start_read.dart';
import 'package:ba_planner_v7/ui/first_run/asset_preparation_controller.dart';
import 'package:flutter_test/flutter_test.dart';

const _profile = RepositoryProfile(
  id: 'p1',
  displayName: 'test',
  revision: 1,
  selected: true,
);

/// 계정 읽기만 하는 가짜 저장소. [outcomes]를 앞에서부터: Object면 던지고 null이면 계정 하나.
class _Repository implements RepositoryService {
  _Repository(this.outcomes);

  final List<Object?> outcomes;
  final List<String> calls = [];

  List<RepositoryProfile> _next(String call) {
    final outcome = calls.length < outcomes.length ? outcomes[calls.length] : null;
    calls.add(call);
    if (outcome != null) throw outcome;
    return const [_profile];
  }

  @override
  Future<List<RepositoryProfile>> listProfiles() async => _next('list');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FirstReadRepository extends _Repository
    implements RepositoryFirstReadService {
  _FirstReadRepository(super.outcomes);

  @override
  Future<List<RepositoryProfile>> listProfilesWithin(Duration timeout) async =>
      _next('within ${timeout.inSeconds}s');
}

/// status 결과를 차례로 돌려주는 가짜 준비 서비스(이벤트 없음).
class _StatusService implements AssetPreparationService {
  _StatusService(this.outcomes);

  /// 앞에서부터 하나씩: Object(던짐) 또는 null(정상 status).
  final List<Object?> outcomes;
  final MockAssetPreparation _mock = MockAssetPreparation(
    step: const Duration(hours: 1),
  );
  int calls = 0;

  @override
  Stream<AssetPrepareEvent> get assetPrepareEvents => const Stream.empty();

  @override
  Future<AssetPrepareStatus> assetPrepareStatus() async {
    final outcome = calls < outcomes.length ? outcomes[calls] : null;
    calls += 1;
    if (outcome != null) throw outcome;
    return _mock.assetPrepareStatus();
  }

  @override
  Future<AssetPrepareStatus> setAssetGameDir(String? path) =>
      throw UnimplementedError();

  @override
  Future<AssetPrepareJobRef> startAssetPreparation({
    AssetPrepareScope scope = AssetPrepareScope.full,
  }) => throw UnimplementedError();

  @override
  Future<AssetPrepareCancelResult> cancelAssetPreparation(
    AssetPrepareJobRef job,
  ) => throw UnimplementedError();

  @override
  Future<AssetPrepareJob> assetPrepareSnapshot(AssetPrepareJobRef job) =>
      throw UnimplementedError();
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('condition not reached');
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

void main() {
  test('a timed-out account read is asked once more with the 30 s first-read limit', () async {
    final repository = _FirstReadRepository([TimeoutException('slow start')]);
    expect(await listProfilesAfterSlowStart(repository), [_profile]);
    expect(repository.calls, ['list', 'within 30s']);
    expect(slowStartRetryLimit, const Duration(seconds: 30));
  });

  test('a second timeout reaches the caller and other errors are not asked again', () async {
    final slow = _FirstReadRepository([
      TimeoutException('slow'),
      TimeoutException('still slow'),
    ]);
    await expectLater(
      listProfilesAfterSlowStart(slow),
      throwsA(isA<TimeoutException>()),
    );
    expect(slow.calls, ['list', 'within 30s']);

    final failing = _FirstReadRepository([
      BackendRemoteException(code: 'storage_error', message: 'disk'),
    ]);
    await expectLater(
      listProfilesAfterSlowStart(failing),
      throwsA(isA<BackendRemoteException>()),
    );
    expect(failing.calls, ['list']);

    final fast = _FirstReadRepository(const []);
    expect(await listProfilesAfterSlowStart(fast), [_profile]);
    expect(fast.calls, ['list']);
  });

  test('a service without the first-read limit is asked once more as usual', () async {
    final repository = _Repository([TimeoutException('slow')]);
    expect(await listProfilesAfterSlowStart(repository), [_profile]);
    expect(repository.calls, ['list', 'list']);
  });

  test(
    'a status that timed out before it was ever read is read again and opens the folder field',
    () async {
      final service = _StatusService([
        TimeoutException('slow first start'),
        TimeoutException('still slow'),
      ]);
      final controller = AssetPreparationController(
        service,
        statusRetryDelay: const Duration(milliseconds: 20),
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      expect(controller.value.loaded, isFalse);
      expect(controller.value.canChangeFolder, isFalse);
      await _until(() => controller.value.loaded);
      expect(service.calls, 3);
      expect(controller.value.canChangeFolder, isTrue);
      // 읽힌 뒤에는 저절로 다시 읽지 않는다.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(service.calls, 3);
    },
  );

  test(
    'a contract error or a disposed controller is not read again by itself',
    () async {
      final service = _StatusService([
        BackendRemoteException(code: 'asset_prepare_unavailable', message: 'x'),
      ]);
      final controller = AssetPreparationController(
        service,
        statusRetryDelay: const Duration(milliseconds: 10),
      );
      await controller.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(service.calls, 1);
      expect(controller.value.loaded, isFalse);

      final slow = _StatusService([TimeoutException('slow')]);
      final closing = AssetPreparationController(
        slow,
        statusRetryDelay: const Duration(milliseconds: 10),
      );
      await closing.refresh();
      closing.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(slow.calls, 1);
      controller.dispose();
    },
  );
}
