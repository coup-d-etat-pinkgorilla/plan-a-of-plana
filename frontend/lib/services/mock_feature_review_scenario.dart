// MD2: mock 모드 기능 검수 시나리오(`--dart-define=BA_PLANNER_MOCK_SCENARIO=feature-review`).
//
// 계정 하나(`기능 검수 계정`, 선택됨, 초상 hoshino)에서 인벤토리 · 전술대항전 · 통계 세 탭의 기능이 모두 내용과 함께 보이게
// 한다. `design-review`(시안 숫자 재현)와 달리 시안 숫자를 맞추지 않고, 세 탭이 같은 원천을 쓴다:
// - 학생 · 목표 · 활성 계획 · 인벤토리 · 7주 스캔 이력: `feature_review/feature_review_inventory.dart`.
// - 부족 계산(`calculateShortages`)과 활성 문서 계산(`calculatePlanningDocument`) · 계획 요약(`loadRepositoryPlan`)은 같은
//   비용 규칙(`feature_review/feature_review_plan.dart`)으로 받은 문서 · goals에서 계산한다 — 계획을 바꾸면 세 결과가 같이
//   바뀐다.
// - 카탈로그: 백엔드 순서의 전체 카탈로그(`feature_review/feature_review_catalog.dart`).
// - 보충 방법: 검수용 예시 획득처(이름 끝 "(검수 예시)", 출처 문구로 실제 KR 값이 아님을 밝힌다). 기본 Mock은 획득처를
//   지어내지 않는다 — 이 시나리오만 예외다(status MD2 발견 사항).
// - 확인 필요 표시 3개 · 엑셀 가져오기 원본: Mock의 시험 주입 hook을 쓴다(공개 쓰기 경로가 없다).
// - 전술 v2: 기록 22개를 Mock 쓰기 경로로 저장한다(`feature_review/feature_review_tactical.dart`).
// - 스캔(SM1, CM 12-05 12:55 ②): 게임 창 연결 목록의 목업 대상 창마다 시작 결과 · 재생이 다르다
//   (`feature_review/feature_review_scan.dart`). 진행 창은 이 시나리오만 주는 [FeatureReviewScanDock]으로 그린다.
// `mock_app_service.dart`는 생성자 주입 · 읽기 override · 공개 쓰기만 쓴다. 예외는 SM1 재생 hook 하나다
// (`mockScannerReplayPlan` — 이벤트 · 후보 · 일시정지 상태가 Mock 안에만 있어 밖에서 재생을 만들 수 없다). 쓰기는 Mock
// 그대로 메모리 안에서만 바뀌고, 다시 실행하면 초기값이다.
import 'dart:async';

import 'app_clock.dart';
import 'app_service.dart';
import 'feature_review/feature_review_catalog.dart';
import 'feature_review/feature_review_inventory.dart';
import 'feature_review/feature_review_plan.dart';
import 'feature_review/feature_review_scan.dart';
import 'feature_review/feature_review_tactical.dart';
import 'mock_app_service.dart';
import 'repository_service.dart';
import 'scanner_service.dart';
import 'tactical_v2_service.dart';
import 'window_dock_service.dart';

/// `BA_PLANNER_MOCK_SCENARIO` 값: 기능 검수 시나리오.
const mockFeatureReviewScenarioName = 'feature-review';

/// 기능 검수 계정(design-review `…f1` · 기본 Mock `…01`과 겹치지 않는다).
const featureReviewProfileId = '0000000000000000000000f2';
const featureReviewAccountName = '기능 검수 계정';
const featureReviewAvatarStudentId = 'hoshino';

/// 검수 시나리오의 시작 시각(지역 시각 2026-11-02 12:00). 실행 중에는 흐른 시간만큼 간다.
final featureReviewStartedAt = DateTime(2026, 11, 2, 12);

/// 획득처 표 revision(빈 표 revision과 다른 고정 값).
const featureReviewAcquisitionRevision =
    'fa11fa11fa11fa11fa11fa11fa11fa11fa11fa11fa11fa11fa11fa11fa11fa11';

class _ScenarioClock {
  _ScenarioClock(this.start);

  final DateTime start;
  final Stopwatch _elapsed = Stopwatch()..start();

  DateTime now() => start.add(_elapsed.elapsed);
}

/// 기능 검수 시나리오 Mock.
class MockFeatureReviewScenario extends MockAppService
    implements AppClockSource, WindowDockServiceSource {
  factory MockFeatureReviewScenario() {
    final seed = featureReviewHistory(
      profileId: featureReviewProfileId,
      now: featureReviewStartedAt,
    );
    return MockFeatureReviewScenario._(
      _ScenarioClock(featureReviewStartedAt),
      seed.history,
      seed.revision,
    );
  }

  MockFeatureReviewScenario._(
    this._clock,
    RepositoryCurrentHistory history,
    int revision,
  ) : super(
        fullStudentCatalog: true,
        profiles: const [
          RepositoryProfile(
            id: featureReviewProfileId,
            displayName: featureReviewAccountName,
            avatarStudentId: featureReviewAvatarStudentId,
            revision: 0,
            selected: true,
          ),
        ],
        repositoryStates: {
          featureReviewProfileId: featureReviewStateWire(
            profileId: featureReviewProfileId,
            revision: revision,
            owned: featureReviewOwned(),
          ),
        },
        historyClock: _clock.now,
        repositoryHistories: {featureReviewProfileId: history},
        // SM1: 기본 Mock 대상(맨 앞) + 상태마다 목업 대상 창.
        scannerTargets: featureReviewScanTargets,
      ) {
    // 활성 계획: Mock 쓰기 경로로 문서(페이즈 4)를 저장한다. 첫 접근에서 goals v1이 Mock 문서로 이관되며 revision이
    // 하나 오르므로 기대 revision은 상태 revision + 1이다(Mock 저장은 await 없이 끝난다 — design-review와 같다).
    unawaited(
      saveRepositoryPlan(
        profileId: featureReviewProfileId,
        document: featureReviewPlanDocument(),
        expectedRevision: revision + 1,
        idempotencyKey: 'feature-review-plan-seed',
      ),
    );
    // 확인 필요 표시: 공개 쓰기 경로가 없어 Mock 주입 hook을 쓴다(시나리오 seed 한 번).
    // ignore: invalid_use_of_visible_for_testing_member
    debugSetInventoryReviewMetadata(featureReviewProfileId, {
      'version': 1,
      'needs_review_keys': featureReviewNeedsReviewKeys,
    });
    for (final (index, match) in featureReviewTacticalMatches().indexed) {
      unawaited(
        upsertTacticalMatchV2(
          profileId: featureReviewProfileId,
          match: match,
          expectedRevision: index,
          idempotencyKey: 'feature-review-tactical-seed-${match.id}',
        ),
      );
    }
  }

  final _ScenarioClock _clock;
  List<InventoryCatalogEntry>? _catalog;
  final Set<String> _excelSources = {};

  /// SM1: 다음 목업 시작이 쓸 바탕(시작 직전에 읽고 재생 hook이 한 번 쓴다).
  FeatureReviewScanSeed? _scanSeed;

  /// SM1: 목업 대상마다 시작 횟수(R-99 대상은 홀수 번째를 거절한다).
  final Map<String, int> _scanAttempts = {};

  /// SM1: '게임 꺼짐' 대상이 목록에서 닫힘으로 보이는 끝 시각.
  DateTime? _goneUntil;

  /// SM1: 목업 세션 id → 재생 host · 아이템 칸.
  final Map<String, MockScannerReplayHost> _scanHosts = {};
  final Map<String, FeatureReviewItemScan> _itemScans = {};
  final List<Timer> _scanTimers = [];

  @override
  DateTime get clockNow => _clock.now();

  Future<List<InventoryCatalogEntry>> _items() async => _catalog ??=
      List.unmodifiable(featureReviewCatalog(await super.listStudents()));

  Future<FeatureReviewResourceMeta> _meta() async {
    final byKey = {for (final item in await _items()) item.resourceKey: item};
    (String, String) lookup(String key) {
      final item = byKey[key];
      return item == null
          ? (key, 'unresolved')
          : (item.displayName, item.category);
    }

    return lookup;
  }

  /// 카탈로그: 백엔드 순서 전체(엘레프는 번들 학생 목록). 튜토리얼 임시 계정을 고른 동안은 기본 Mock 규칙 그대로다.
  @override
  Future<InventoryCatalogResult> listInventoryItems() async =>
      mockPracticeSelected
      ? super.listInventoryItems()
      : InventoryCatalogResult(
          catalogRevision: featureReviewCatalogRevision,
          items: await _items(),
        );

  /// 부족 계산: goals v1 [plan]의 목표까지 비용 규칙으로 센 필요량과 [inventory] 보유.
  @override
  Future<InventoryShortageResult> calculateShortages({
    required List<Map<String, dynamic>> currentStudents,
    required Map<String, dynamic> plan,
    required Map<String, dynamic> inventory,
  }) async {
    if (mockPracticeSelected) {
      return super.calculateShortages(
        currentStudents: currentStudents,
        plan: plan,
        inventory: inventory,
      );
    }
    final meta = await _meta();
    return InventoryShortageResult([
      for (final row in featureReviewShortages(
        currentStudents: currentStudents,
        goals: plan,
        inventory: inventory,
      ))
        InventoryShortageRow(
          resourceKey: row.key,
          itemId: row.key == 'credits' ? null : row.key,
          displayName: meta(row.key).$1,
          category: meta(row.key).$2,
          requiredAmount: row.required,
          owned: row.owned,
          shortage: row.shortage,
          affectedStudentIds: row.students,
          resolved: true,
        ),
    ], const []);
  }

  /// 문서 계산: 받은 문서의 단계마다 비용 규칙으로 센 필요량을 단계 순서대로 차감한다.
  @override
  Future<Map<String, dynamic>> calculatePlanningDocument({
    required List<Map<String, dynamic>> currentStudents,
    required Map<String, dynamic> inventory,
    required Map<String, dynamic> document,
  }) async {
    if (mockPracticeSelected) {
      return super.calculatePlanningDocument(
        currentStudents: currentStudents,
        inventory: inventory,
        document: document,
      );
    }
    return featureReviewProjection(
      currentStudents: currentStudents,
      inventory: inventory,
      document: document,
      meta: await _meta(),
    );
  }

  /// 활성 계획 요약도 같은 문서 계산에서 만든다(크레딧 · 재화 종류 · 부족 종류 · 첫 병목 페이즈).
  @override
  Future<RepositoryPlanState> loadRepositoryPlan(String profileId) async {
    final base = await super.loadRepositoryPlan(profileId);
    if (base.calculation == null || profileId != featureReviewProfileId) {
      return base;
    }
    final state = await loadRepositoryState(profileId);
    final projection = await calculatePlanningDocument(
      currentStudents: [
        for (final student in state.students)
          {'student_id': student.studentId, ...student.values},
      ],
      inventory: state.inventory.toWire(),
      document: base.document.toWire(),
    );
    final overall = [
      for (final row in (projection['overall'] as Map)['resources'] as List)
        if ((row as Map)['resource_key'] != 'credits') row,
    ];
    final bottlenecks = projection['bottlenecks'] as List;
    return RepositoryPlanState.fromWire({
      'profile_id': base.profileId,
      'revision': base.revision,
      'document': base.document.toWire(),
      'calculation': {
        'credits': (projection['overall'] as Map)['cost']['credits'],
        'required_resource_type_count': overall.length,
        'known_shortage_type_count': overall
            .where((row) => (row['shortage'] as int? ?? 0) > 0)
            .length,
        'inventory_complete': overall.every((row) => row['owned'] != null),
        'first_bottleneck_phase_number': bottlenecks.isEmpty
            ? null
            : [
                for (final row in bottlenecks)
                  (row as Map)['phase_number'] as int,
              ].reduce((a, b) => a < b ? a : b),
        'representative_shortage': null,
      },
      if (base.hasAuthoring) 'authoring': base.authoring.toWire(),
    });
  }

  /// 보충 방법: 검수용 예시 획득처(카탈로그에 있는 재화만, 재화 · 엘리그마는 기본 Mock처럼 빈 표).
  @override
  Future<ResourceAcquisitionResult> getResourceAcquisition(
    String resourceKey,
  ) async {
    final base = await super.getResourceAcquisition(resourceKey);
    final methods = _acquisition(base.resourceKey);
    if (methods.isEmpty) return base;
    return ResourceAcquisitionResult.fromWire({
      'resource_key': base.resourceKey,
      'methods': methods,
      'acquisition_revision': featureReviewAcquisitionRevision,
    });
  }

  static List<Map<String, dynamic>> _acquisition(String key) {
    Map<String, dynamic> method(
      String id,
      String kind,
      String label,
      String? weekly, [
      List<String>? selectors,
    ]) => {
      'method_id': id,
      'kind': kind,
      'label': '$label (검수 예시)',
      'weekly_quantity': weekly,
      'selector_resource_keys': selectors,
      'source': const {
        'server': 'KR',
        'reference': '기능 검수 시나리오 예시 값 — 실제 KR 획득처가 아닙니다',
        'reviewed_at': '2026-11-02',
      },
    };
    final tier = int.tryParse(key.substring(key.lastIndexOf('_') + 1));
    if (key.startsWith('Item_Icon_SkillBook_') && tier != null) {
      return [
        method(
          'review-school-exchange',
          'stage',
          '학원 교류회',
          '${(4 - tier) * 6 + 4}',
        ),
        method('review-note-shop', 'shop', '전술 대항전 상점', tier < 2 ? '10' : null),
      ];
    }
    if (key.startsWith('Item_Icon_Material_ExSkill_') && tier != null) {
      return [
        method(
          'review-base-defense',
          'stage',
          '특별 의뢰 · 거점 방어',
          '${(4 - tier) * 5 + 3}',
        ),
        method('review-bd-selector', 'selector', '학교 BD 선택 상자', '1', [key]),
      ];
    }
    if (key.startsWith('Item_Icon_Material_') && tier != null) {
      return [
        method(
          'review-hard-mission',
          'stage',
          '임무 Hard',
          '${(4 - tier) * 3 + 3}',
        ),
        method('review-oopart-convert', 'conversion', '하위 티어 합성', null),
      ];
    }
    if (key.startsWith('Item_Icon_SecretStone_')) {
      return [
        method('review-eleph-shop', 'shop', '엘레프 교환 상점', '20'),
        method('review-eleph-hard', 'stage', '임무 Hard 학생 엘레프', '12'),
      ];
    }
    if (key.startsWith('Equipment_Icon_') && key.contains('_Tier')) {
      return [
        method('review-blueprint-mission', 'stage', '임무 Normal 설계도', '30'),
      ];
    }
    if (key.startsWith('Item_Icon_ExpItem_')) {
      return [method('review-report-bounty', 'stage', '현상 수배', '40')];
    }
    if (key.startsWith('Equipment_Icon_Exp_') ||
        key.startsWith('Equipment_Icon_WeaponExpGrowth')) {
      return [
        method('review-base-defense', 'stage', '특별 의뢰 · 거점 방어', '60'),
        method('review-total-assault-shop', 'shop', '총력전 상점', null),
      ];
    }
    if (key == 'Item_Icon_SkillBook_Ultimate' ||
        key.startsWith('Item_Icon_WorkBook_')) {
      return [method('review-total-assault-shop', 'shop', '총력전 상점', '1')];
    }
    if (key.startsWith('Item_Icon_Favor_')) {
      return [method('review-event-shop', 'shop', '이벤트 상점', null)];
    }
    if (key.endsWith('_Useall_Piece')) {
      return [
        method('review-blueprint-selector', 'selector', '만능 설계도 선택 상자', '1', [
          key,
        ]),
      ];
    }
    return const [];
  }

  /// 엑셀 가져오기: 사용자가 고른 `.csv`마다 검수 행을 그 경로의 원본으로 한 번 넣는다(Mock은 파일을 읽지 않는다).
  @override
  Future<TacticalExcelPreview> previewTacticalExcelImport(
    TacticalExcelImportChoices choices,
  ) {
    final path = choices.sourcePath;
    if (path.toLowerCase().endsWith('.csv') && _excelSources.add(path)) {
      // ignore: invalid_use_of_visible_for_testing_member
      debugSetTacticalExcelSource(path, featureReviewTacticalExcelRows());
    }
    return super.previewTacticalExcelImport(choices);
  }

  // ---- SM1 스캔 목업(CM 12-05 12:55 ②) ----

  /// 진행 창: 목업 대상에만 붙었다고 답한다(그 밖 대상은 지금처럼 진행 창 없이 진행).
  @override
  WindowDockService get windowDockService => const FeatureReviewScanDock();

  /// '게임 꺼짐' 거절 뒤 잠시 그 대상을 닫힌 창으로 보인다(연결 확인이 연결을 푼다).
  @override
  Future<List<ScannerTarget>> listScannerTargets() async {
    final targets = await super.listScannerTargets();
    final gone = _goneUntil;
    if (gone == null || !_clock.now().isBefore(gone)) return targets;
    return [
      for (final target in targets)
        target.id == featureReviewScanGameGone
            ? featureReviewClosedTarget(target)
            : target,
    ];
  }

  /// 목업 대상이면 대상의 거절을 먼저 내고, 아니면 재생 바탕을 읽은 뒤 Mock 시작으로 넘긴다(재생은 [mockScannerReplayPlan]).
  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) async {
    _scanSeed = null;
    if (featureReviewScanTargetIds.contains(targetId)) {
      final attempt = _scanAttempts[targetId] =
          (_scanAttempts[targetId] ?? 0) + 1;
      final refusal = featureReviewScanRefusal(targetId, attempt);
      if (refusal != null) {
        if (targetId == featureReviewScanGameGone) {
          _goneUntil = _clock.now().add(featureReviewScanGoneFor);
        }
        throw refusal;
      }
      final state = await loadRepositoryState(
        profileId ?? featureReviewProfileId,
      );
      final students = await listStudents();
      final items = await _items();
      _scanSeed = FeatureReviewScanSeed.of(
        state: state,
        students: students,
        items: items,
      );
    }
    return super.startScannerSession(
      kind,
      targetId,
      profileId: profileId,
      studentScanMode: studentScanMode,
      inventoryScanProfile: inventoryScanProfile,
    );
  }

  @override
  MockScannerReplayPlan? mockScannerReplayPlan(
    ScannerKind kind,
    String targetId, {
    required StudentScanMode studentScanMode,
    InventoryScanProfile? inventoryScanProfile,
  }) {
    final seed = _scanSeed;
    _scanSeed = null;
    if (seed == null || !featureReviewScanTargetIds.contains(targetId)) {
      return null;
    }
    final autoWait = targetId == featureReviewScanAutoWait;
    if (kind == ScannerKind.inventory && inventoryScanProfile != null) {
      final scan = FeatureReviewItemScan.of(inventoryScanProfile, seed);
      return MockScannerReplayPlan(
        inventoryEvents: true,
        build: (host) {
          _scanHosts[host.session.id] = host;
          _itemScans[host.session.id] = scan;
          return featureReviewItemSteps(host, scan, autoWait: autoWait);
        },
      );
    }
    if (kind != ScannerKind.student) return null;
    final full = studentScanMode == StudentScanMode.full;
    return MockScannerReplayPlan(
      build: (host) {
        _scanHosts[host.session.id] = host;
        if (full && targetId == featureReviewScanListRequired) {
          return featureReviewListRequiredSteps(host);
        }
        return featureReviewStudentSteps(
          host,
          seed,
          full: full,
          autoWait: autoWait,
          onEnd: targetId == featureReviewScanEngineRestart
              ? _restartAfterScan
              : null,
        );
      },
    );
  }

  /// R-102: 학생 스캔이 끝나고 1.5초 뒤 엔진을 다시 시작한다(끊긴 엔진의 세션 후보가 잠긴다).
  void _restartAfterScan() {
    _scanTimers.add(
      Timer(
        const Duration(milliseconds: 1500),
        () => unawaited(_restartQuietly()),
      ),
    );
  }

  Future<void> _restartQuietly() async {
    try {
      await restartBackend();
    } catch (_) {
      // 목업: 재시작 실패는 Mock 진단 기록에 남는다.
    }
  }

  /// R-86: 자동 대기 중 일시정지는 사용자 일시정지로 바뀐다(`멈춘 채 두기`). 그 밖은 Mock 그대로.
  @override
  Future<ScannerSessionControl> pauseScannerSession(
    ScannerSession session,
  ) async =>
      _scanHosts[session.id]?.holdAutoPause() ??
      await super.pauseScannerSession(session);

  /// R-89 미식별 칸 · R-45 장비 순서 제안(목업 아이템 세션만).
  @override
  Future<ScannerUnresolvedSlots> scannerUnresolvedSlots(
    ScannerSession session,
    ScannerCandidate candidate,
  ) async {
    final scan = _itemScans[session.id];
    if (scan == null || candidate.kind != ScannerKind.inventory) {
      return super.scannerUnresolvedSlots(session, candidate);
    }
    return ScannerUnresolvedSlots(
      candidateId: candidate.id,
      candidateRevision: candidate.revision,
      slots: scan.unresolved(),
    );
  }

  @override
  Future<ScannerIdentityAssignmentResult> assignScannerIdentity(
    ScannerSession session,
    ScannerCandidate candidate, {
    required int slot,
    required String identity,
    required bool persist,
  }) async {
    final scan = _itemScans[session.id];
    final host = _scanHosts[session.id];
    if (scan == null || host == null) {
      return super.assignScannerIdentity(
        session,
        candidate,
        slot: slot,
        identity: identity,
        persist: persist,
      );
    }
    final current = host.stored(candidate.id);
    if (current == null) throw StateError('candidate_not_found');
    if (current.revision != candidate.revision) {
      throw StateError('candidate_revision_conflict');
    }
    if (!scan.unresolved().any((item) => item.slot == slot)) {
      throw StateError('unresolved_slot_not_found');
    }
    final revised = scan.assign(
      current,
      slot: slot,
      identity: identity,
      persist: persist,
    );
    host.store(revised);
    return ScannerIdentityAssignmentResult(
      candidate: revised,
      slots: scan.unresolved(),
    );
  }

  @override
  Future<void> dispose() async {
    for (final timer in _scanTimers) {
      timer.cancel();
    }
    await super.dispose();
  }
}
