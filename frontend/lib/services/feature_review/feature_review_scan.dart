// SM1(CM 2026-12-05 12:55 ②): 기능 검수 Mock(`feature-review`)의 스캔 목업 — 게임 없이 스캔의 처음부터 끝까지 모든 상태를
// 눌러 본다.
//
// - 상태는 '게임 창 연결' 목록의 가짜 대상 창으로 고른다([featureReviewScanTargets]) — 제품 화면에 목업 전용 단추를 넣지
//   않는다. 고른 대상마다 시작 결과가 다르다(정상 · 자동 대기 · 학생 목록 아님 · 창 크기 · 배율 · 관리자 권한 · 게임 꺼짐 ·
//   오류 뒤 계속 · 엔진 다시 시작). 맨 앞 `mock-window`(Mock Blue Archive)는 지금 기본 Mock 재생 그대로다.
// - 재생은 Mock의 SM1 hook(`MockScannerReplayPlan`)이 하고, 시작 거절은 시나리오가 `startScannerSession` 앞에서 낸다.
// - 진행 창: [FeatureReviewScanDock]이 목업 대상에만 '붙었다'고 답해 셸이 진행 창을 그린다(실제 창은 움직이지 않는다).
// - 학생 · 수량 · 이름은 검수 계정 상태와 번들 카탈로그에서 만든 합성 값이다(실제 스캔 결과가 아니다).
import 'dart:convert';

import 'package:flutter/services.dart' show PlatformException;

import '../app_service.dart';
import '../mock_app_service.dart'
    show MockScannerReplayHost, MockScannerReplayStep, mockQuantityCropPngBase64;
import '../planning_protocol_client.dart' show BackendRemoteException;
import '../repository_service.dart';
import '../scanner_service.dart';
import '../window_dock_service.dart';

// ---- 대상 창 ----

/// 기본 Mock의 대상 창(맨 앞 — 연결 패널의 기본 선택과 기존 시험이 그대로다).
const featureReviewMockWindowTarget = ScannerTarget(
  id: 'mock-window',
  title: 'Mock Blue Archive',
  status: ScannerTargetStatus.ready,
  foreground: true,
  clientWidth: 2560,
  clientHeight: 1440,
  game: ScannerTargetGame.blueArchive,
);

/// 정상: 학생 전체 · 1명 · 아이템 모든 종류가 끝까지 간다(장비는 순서 제안 포함).
const featureReviewScanNormal = 'fr-normal';

/// R-86 자동 대기: 정상과 같고, 중간에 게임 창 입력 감지로 멈췄다가 4초 뒤 스스로 이어 간다.
const featureReviewScanAutoWait = 'fr-auto-wait';

/// R-87: 학생 전체 스캔이 첫 화면 판정에서 `student_list_required`로 끝난다(1명 · 아이템은 정상).
const featureReviewScanListRequired = 'fr-list-required';

/// 창 크기가 1280×720이 아니다(`unsupported_scan_resolution`).
const featureReviewScanWindowSize = 'fr-window-size';

/// Windows 배율 150%(`unsupported_display_scale`).
const featureReviewScanDisplayScale = 'fr-display-scale';

/// 관리자 권한으로 켠 게임(`target_elevated`).
const featureReviewScanElevated = 'fr-elevated';

/// 게임이 꺼졌다(`target_not_found`) — 거절 뒤 잠시 목록에서 '닫힘'이 되어 연결이 풀린다.
const featureReviewScanGameGone = 'fr-game-gone';

/// R-99: 홀수 번째 시작은 목록 밖 오류 코드로 거절되고(엔진은 끊기지 않는다), 다음 시작은 정상이다.
const featureReviewScanErrorThenOk = 'fr-error-then-ok';

/// R-102: 정상 학생 스캔이 끝나고 1.5초 뒤 엔진을 다시 시작한다 — 검토 보드의 후보가 잠기고 만료 안내가 나온다.
const featureReviewScanEngineRestart = 'fr-engine-restart';

/// 목업 대상 목록(연결 패널 · 머리글 칩이 읽는다). 제목은 지어낸 이름이다.
/// ㉓ 14: 고르면 옆에 붙는 진행 창이 열린다는 것을 이름 앞머리 `목업 진행 창 · `로 알린다(맨 앞 Mock Blue Archive는 진행 창 없음).
const featureReviewScanTargets = <ScannerTarget>[
  featureReviewMockWindowTarget,
  ScannerTarget(
    id: featureReviewScanNormal,
    title: '목업 진행 창 · 정상',
    status: ScannerTargetStatus.ready,
    clientWidth: 1280,
    clientHeight: 720,
    game: ScannerTargetGame.blueArchive,
    dpi: 96,
  ),
  ScannerTarget(
    id: featureReviewScanAutoWait,
    title: '목업 진행 창 · 입력 감지(자동 대기)',
    status: ScannerTargetStatus.ready,
    clientWidth: 1280,
    clientHeight: 720,
    game: ScannerTargetGame.blueArchive,
    dpi: 96,
  ),
  ScannerTarget(
    id: featureReviewScanListRequired,
    title: '목업 진행 창 · 학생 목록 아님',
    status: ScannerTargetStatus.ready,
    clientWidth: 1280,
    clientHeight: 720,
    game: ScannerTargetGame.blueArchive,
    dpi: 96,
  ),
  ScannerTarget(
    id: featureReviewScanWindowSize,
    title: '목업 진행 창 · 창 1256×693',
    status: ScannerTargetStatus.ready,
    clientWidth: 1256,
    clientHeight: 693,
    game: ScannerTargetGame.blueArchive,
    dpi: 96,
  ),
  ScannerTarget(
    id: featureReviewScanDisplayScale,
    title: '목업 진행 창 · 배율 150%',
    status: ScannerTargetStatus.ready,
    clientWidth: 1256,
    clientHeight: 693,
    game: ScannerTargetGame.blueArchive,
    dpi: 144,
  ),
  ScannerTarget(
    id: featureReviewScanElevated,
    title: '목업 진행 창 · 관리자 권한',
    status: ScannerTargetStatus.ready,
    clientWidth: 1280,
    clientHeight: 720,
    game: ScannerTargetGame.blueArchive,
    dpi: 96,
  ),
  ScannerTarget(
    id: featureReviewScanGameGone,
    title: '목업 진행 창 · 게임 꺼짐',
    status: ScannerTargetStatus.ready,
    clientWidth: 1280,
    clientHeight: 720,
    game: ScannerTargetGame.blueArchive,
    dpi: 96,
  ),
  ScannerTarget(
    id: featureReviewScanErrorThenOk,
    title: '목업 진행 창 · 오류 뒤 계속',
    status: ScannerTargetStatus.ready,
    clientWidth: 1280,
    clientHeight: 720,
    game: ScannerTargetGame.blueArchive,
    dpi: 96,
  ),
  ScannerTarget(
    id: featureReviewScanEngineRestart,
    title: '목업 진행 창 · 엔진 다시 시작(세션 만료)',
    status: ScannerTargetStatus.ready,
    clientWidth: 1280,
    clientHeight: 720,
    game: ScannerTargetGame.blueArchive,
    dpi: 96,
  ),
];

/// 목업 대상 id(`mock-window` 제외).
final Set<String> featureReviewScanTargetIds = {
  for (final target in featureReviewScanTargets)
    if (target.id != featureReviewMockWindowTarget.id) target.id,
};

/// '게임 꺼짐' 대상이 거절 뒤 목록에서 '닫힘'으로 보이는 시간(연결 확인 주기 5초보다 길다).
const featureReviewScanGoneFor = Duration(seconds: 12);

/// [target]을 닫힌 창으로 바꾼 값('게임 꺼짐' 거절 뒤).
ScannerTarget featureReviewClosedTarget(ScannerTarget target) => ScannerTarget(
  id: target.id,
  title: target.title,
  status: ScannerTargetStatus.closed,
  game: target.game,
);

/// 대상 [targetId]의 시작 거절(없으면 null). [attempt]는 그 대상의 시작 횟수(1부터). 코드 · details는 백엔드 계약 그대로다.
BackendRemoteException? featureReviewScanRefusal(String targetId, int attempt) =>
    switch (targetId) {
      featureReviewScanWindowSize => BackendRemoteException(
        code: 'unsupported_scan_resolution',
        message: 'use a 1280x720 game window',
        details: {'width': 1256, 'height': 693, 'fullscreen': false},
      ),
      featureReviewScanDisplayScale => BackendRemoteException(
        code: 'unsupported_display_scale',
        message: "set the game monitor's display scale to 100%",
        details: {
          'dpi': 144,
          'scale_percent': 150,
          'width': 1256,
          'height': 693,
        },
      ),
      featureReviewScanElevated => BackendRemoteException(
        code: 'target_elevated',
        message: 'target runs elevated',
      ),
      featureReviewScanGameGone => BackendRemoteException(
        code: 'target_not_found',
        message: 'capture target was not found',
      ),
      featureReviewScanErrorThenOk when attempt.isOdd => BackendRemoteException(
        code: 'mock_unlisted_scanner_error',
        message: 'mock scanner error outside the known code list',
      ),
      _ => null,
    };

/// 진행 창 붙이기: 목업 대상이면 붙었다고 답하고(창은 움직이지 않는다), 아니면 지금처럼 `dock_failed`(진행 창 없이 진행).
class FeatureReviewScanDock implements WindowDockService {
  const FeatureReviewScanDock();

  @override
  Future<ScanDockPlacement> dockBeside(String targetId) async {
    if (!featureReviewScanTargetIds.contains(targetId)) {
      throw PlatformException(
        code: 'dock_failed',
        message: 'not a feature-review mock target: $targetId',
      );
    }
    return const ScanDockPlacement(
      side: 'right',
      width: 375,
      height: 750,
      gameResized: false,
    );
  }

  @override
  Future<void> restore() async {}
}

// ---- 바탕 값 ----

/// 목업 스캔 하나의 바탕(시작할 때 검수 계정 상태 · 카탈로그에서 읽는다).
class FeatureReviewScanSeed {
  FeatureReviewScanSeed({
    required this.owned,
    required this.newStudentIds,
    required this.inventory,
    required this.items,
  });

  factory FeatureReviewScanSeed.of({
    required RepositoryState state,
    required List<StudentCatalogEntry> students,
    required List<InventoryCatalogEntry> items,
  }) {
    final ownedIds = {for (final student in state.students) student.studentId};
    return FeatureReviewScanSeed(
      owned: state.students,
      newStudentIds: [
        for (final student in students)
          if (!ownedIds.contains(student.studentId) && !student.jpOnly)
            student.studentId,
      ].take(5).toList(),
      inventory: {
        for (final entry in state.inventory.entries)
          if (entry['key'] case final String key)
            if (int.tryParse('${entry['quantity']}') case final int quantity)
              key: quantity,
      },
      items: items,
    );
  }

  /// 지금 확정값이 있는 학생(계정 순서).
  final List<ConfirmedStudentState> owned;

  /// 확정값이 없는 학생(카탈로그 순서, 최대 5).
  final List<String> newStudentIds;

  /// 지금 보유 수량(key → 수).
  final Map<String, int> inventory;

  /// 아이템 카탈로그(백엔드 순서).
  final List<InventoryCatalogEntry> items;
}

// ---- 학생 ----

ScannerFieldEvidence _levelEvidence({bool uncertain = false}) =>
    ScannerFieldEvidence(
      field: 'level',
      status: uncertain ? 'uncertain' : 'ok',
      source: 'feature_review_mock',
      confidence: uncertain ? 0.62 : 0.98,
      note: uncertain ? 'level digits unclear' : '',
    );

ScannerFieldEvidence _statValidation(String status) => ScannerFieldEvidence(
  field: 'student_stat_validation',
  status: status,
  source: 'student_stats_v1',
  confidence: status == 'verified' ? 1 : 0,
  note: status == 'verified'
      ? 'calculated stats match the screen'
      : 'calculated stats differ from the screen',
  details: {'validation_status': status},
);

/// 다음 단계로 한 칸 올린 값(레벨 → EX → 기본 · 강화 · 서브). 모두 끝이면 null.
Map<String, dynamic>? _bumped(Map<String, dynamic> values) {
  const limits = {
    'level': 90,
    'ex_skill': 5,
    'skill1': 10,
    'skill2': 10,
    'skill3': 10,
  };
  for (final MapEntry(:key, value: limit) in limits.entries) {
    final value = values[key];
    if (value is int && value < limit) return {...values, key: value + 1};
  }
  return null;
}

/// 새 학생의 합성 값.
Map<String, dynamic> _newStudentValues(int index) => {
  'level': 72 + index * 4,
  'student_star': 3,
  'ex_skill': 3,
  'skill1': 4,
  'skill2': 4,
  'skill3': 4,
  'equip1': 'T6',
  'equip2': 'T5',
  'equip3': 'T5',
  'bond_rank': 12 + index,
};

typedef _StudentRead = ({
  String studentId,
  Map<String, dynamic> values,
  List<ScannerFieldEvidence> evidence,
  bool reviewRequired,
});

_StudentRead _read(
  String studentId,
  Map<String, dynamic> values, {
  String? validation = 'verified',
  bool uncertainLevel = false,
  bool reviewRequired = false,
}) => (
  studentId: studentId,
  values: values,
  evidence: [
    _levelEvidence(uncertain: uncertainLevel),
    if (validation != null) _statValidation(validation),
  ],
  reviewRequired: reviewRequired,
);

/// 학생 전체 스캔의 읽은 순서: 바뀐 학생 3(검증) · 그대로 2 · 확인 필요 2(흐린 레벨 · 계산 불일치) · 검증된 새 학생 3
/// (R-91 `검증된 3명 모두 저장` 대상) · 계산 검증 없는 새 학생 1(일괄에서 빠짐). 바탕이 모자라면 그만큼 적다.
List<_StudentRead> _fullReads(FeatureReviewScanSeed seed) {
  final bumpable = [
    for (final student in seed.owned)
      if (_bumped(student.values) != null) student,
  ];
  final changed = bumpable.take(3).toList();
  final blurred = bumpable.length > 3 ? bumpable[3] : null;
  final unchanged = [
    for (final student in seed.owned)
      if (!changed.contains(student) && !identical(student, blurred)) student,
  ].take(2).toList();
  final fresh = seed.newStudentIds;
  _StudentRead? fresher(int index, {String? validation = 'verified'}) =>
      index < fresh.length
      ? _read(
          fresh[index],
          _newStudentValues(index),
          validation: validation,
          reviewRequired: validation == 'suspicious',
        )
      : null;
  return [
    for (final student in changed.take(1))
      _read(student.studentId, _bumped(student.values)!),
    ?fresher(0),
    for (final student in unchanged.take(1))
      _read(student.studentId, Map<String, dynamic>.of(student.values)),
    if (blurred != null)
      _read(
        blurred.studentId,
        _bumped(blurred.values)!,
        uncertainLevel: true,
        reviewRequired: true,
      ),
    ?fresher(1),
    for (final student in changed.skip(1).take(1))
      _read(student.studentId, _bumped(student.values)!),
    ?fresher(3, validation: null),
    ?fresher(2),
    for (final student in unchanged.skip(1))
      _read(student.studentId, Map<String, dynamic>.of(student.values)),
    for (final student in changed.skip(2))
      _read(student.studentId, _bumped(student.values)!),
    ?fresher(4, validation: 'suspicious'),
  ];
}

/// 학생 1명 스캔: 바뀐 학생 하나(없으면 새 학생 하나).
List<_StudentRead> _singleReads(FeatureReviewScanSeed seed) {
  for (final student in seed.owned) {
    final bumped = _bumped(student.values);
    if (bumped != null) return [_read(student.studentId, bumped)];
  }
  return [
    if (seed.newStudentIds.isNotEmpty)
      _read(seed.newStudentIds.first, _newStudentValues(0)),
  ];
}

ScannerCandidate _studentCandidate(
  ScannerSession session,
  int number,
  _StudentRead read,
) => ScannerCandidate(
  id: 'fr-${session.generation}-student-$number',
  sessionId: session.id,
  generation: session.generation,
  revision: 1,
  kind: ScannerKind.student,
  payload: {'version': 1, 'student_id': read.studentId, 'values': read.values},
  evidence: read.evidence,
  reviewRequired: read.reviewRequired,
  approved: false,
);

/// 학생 스캔 재생. 전체 스캔은 학생마다 진행 · 알림 · 후보를 내고([autoWait]이면 셋째 학생 뒤 자동 대기 4초), 1명 스캔은
/// 단계 셋 뒤 후보 하나를 낸다. 끝나면 [onEnd]를 부른다.
List<MockScannerReplayStep> featureReviewStudentSteps(
  MockScannerReplayHost host,
  FeatureReviewScanSeed seed, {
  required bool full,
  required bool autoWait,
  void Function()? onEnd,
}) {
  final session = host.session;
  final reads = full ? _fullReads(seed) : _singleReads(seed);
  final steps = <MockScannerReplayStep>[];
  if (full) {
    for (final (index, read) in reads.indexed) {
      steps.add(
        MockScannerReplayStep(delay: const Duration(milliseconds: 500), () {
          host.emit(ScannerEventKind.progress, {
            'current': index + 1,
            'total': reads.length,
            'message_key': 'scanner.student.matched',
          });
          host.emit(ScannerEventKind.feedback, {
            'student_id': read.studentId,
            'field': 'student_id',
            'values': <String, dynamic>{},
          });
          host.candidate(_studentCandidate(session, index + 1, read));
        }),
      );
      if (autoWait && index == 2) {
        steps.add(
          MockScannerReplayStep(
            delay: const Duration(milliseconds: 200),
            () => host.autoPause(const Duration(seconds: 4)),
          ),
        );
      }
    }
  } else {
    for (var step = 1; step <= 3; step += 1) {
      steps.add(
        MockScannerReplayStep(
          delay: const Duration(milliseconds: 400),
          () => host.emit(ScannerEventKind.progress, {
            'current': step,
            'total': 3,
            'message_key': 'scanner.student.single',
          }),
        ),
      );
    }
    for (final (index, read) in reads.indexed) {
      steps.add(
        MockScannerReplayStep(
          () => host.candidate(_studentCandidate(session, index + 1, read)),
        ),
      );
    }
  }
  steps.add(
    MockScannerReplayStep(delay: const Duration(milliseconds: 400), () {
      host.terminal('completed');
      onEnd?.call();
    }),
  );
  return steps;
}

/// R-87: 학생 전체 스캔이 첫 화면 판정에서 학생 목록 · 로비가 아니라 입력 없이 끝난다.
List<MockScannerReplayStep> featureReviewListRequiredSteps(
  MockScannerReplayHost host,
) => [
  MockScannerReplayStep(
    delay: const Duration(milliseconds: 600),
    () => host.terminal(
      'failed',
      error: const {
        'code': 'student_list_required',
        'message': 'start the student scan from the student list or the lobby',
      },
    ),
  ),
];

// ---- 아이템 ----

/// 칸 하나의 판독 종류.
enum FeatureReviewSlotRead {
  /// 품목 · 수량을 읽었다.
  plain,

  /// 수량이 숫자 후보(`numeric_candidate` · 확인 필요 — R-94 일괄 대상).
  numericCandidate,

  /// 1만 이상(K) 수량(`abbreviated`).
  abbreviated,

  /// 수량을 읽지 못했다(`unreadable`).
  unreadable,

  /// 품목을 가리지 못했다(미식별 · 후보 셋).
  unidentified,

  /// 장비: 순서 후보 하나 → 순서 제안(R-45).
  orderFilled,

  /// 장비: 순서 후보 둘(제안 없음).
  orderChoices,
}

/// 칸 하나.
class FeatureReviewItemSlot {
  const FeatureReviewItemSlot({
    required this.index,
    required this.item,
    required this.read,
    required this.quantity,
    this.choices = const [],
  });

  final int index;
  final InventoryCatalogEntry item;
  final FeatureReviewSlotRead read;

  /// 읽은 수(K · 읽지 못함이면 쓰지 않는다).
  final int quantity;

  /// 미식별 후보(점수 큰 순) · 장비 순서 후보.
  final List<InventoryCatalogEntry> choices;

  bool get identified => switch (read) {
    FeatureReviewSlotRead.unidentified ||
    FeatureReviewSlotRead.orderFilled ||
    FeatureReviewSlotRead.orderChoices => false,
    _ => true,
  };

  String? get _thousands => switch (read) {
    FeatureReviewSlotRead.abbreviated => index == 2 ? '27000' : '12000',
    _ => null,
  };

  String? get _recognized => switch (read) {
    FeatureReviewSlotRead.abbreviated => index == 2 ? 'x27K' : 'x12K',
    FeatureReviewSlotRead.unreadable => null,
    _ => 'x$quantity',
  };

  /// QPV1 꼴 수량.
  Map<String, dynamic> get quantityWire => switch (read) {
    FeatureReviewSlotRead.abbreviated => {
      'quantity_kind': 'abbreviated',
      'recognized_text': _recognized,
      'quantity': null,
      'thousands_quantity': _thousands,
    },
    FeatureReviewSlotRead.unreadable => {
      'quantity_kind': 'unreadable',
      'recognized_text': null,
      'quantity': null,
      'thousands_quantity': null,
    },
    _ => {
      'quantity_kind': 'numeric_candidate',
      'recognized_text': _recognized,
      'quantity': '$quantity',
      'thousands_quantity': null,
    },
  };

  /// R-89 `slot_read` 본문.
  Map<String, dynamic> get slotReadWire => {
    'index': index,
    'revision': 1,
    'state': identified ? 'identified' : 'review',
    'item_id': identified ? item.resourceKey : null,
    'candidates': [
      if (read == FeatureReviewSlotRead.unidentified)
        for (final (rank, choice) in choices.indexed)
          {'item_id': choice.resourceKey, 'score': _scores[rank]},
    ],
    'quantity': quantityWire,
  };

  /// 최종 후보의 줄(식별된 칸만).
  Map<String, dynamic> entryWire(String profile) => {
    'key': item.resourceKey,
    'quantity': switch (read) {
      FeatureReviewSlotRead.plain ||
      FeatureReviewSlotRead.numericCandidate => '$quantity',
      _ => null,
    },
    'item_id': item.resourceKey,
    'name': item.displayName,
    'observed_slot': index,
    'profile_id': profile,
    'inventory_scan_profile': profile,
    if (read != FeatureReviewSlotRead.plain) ...{
      'quantity_kind': quantityWire['quantity_kind'],
      'recognized_text': _recognized ?? '',
      'thousands_quantity': _thousands,
    },
  };
}

const _scores = [0.71, 0.52, 0.38];

/// 아이템 목업 스캔 한 종류(최대 20칸 · 한 쪽 10칸).
class FeatureReviewItemScan {
  FeatureReviewItemScan._(this.profile, this.slots, this._names);

  factory FeatureReviewItemScan.of(
    InventoryScanProfile profile,
    FeatureReviewScanSeed seed,
  ) {
    final items = [
      for (final item in seed.items)
        if (item.profileId == profile.wireName) item,
    ];
    final count = items.length < 20 ? items.length : 20;
    final equipment = profile == InventoryScanProfile.equipment;
    FeatureReviewSlotRead readOf(int index) => switch (index) {
      2 || 11 => FeatureReviewSlotRead.abbreviated,
      4 => FeatureReviewSlotRead.numericCandidate,
      5 => FeatureReviewSlotRead.unreadable,
      7 || 13 => FeatureReviewSlotRead.unidentified,
      9 when equipment => FeatureReviewSlotRead.orderFilled,
      15 when equipment => FeatureReviewSlotRead.orderChoices,
      _ => FeatureReviewSlotRead.plain,
    };
    final slots = [
      for (var index = 0; index < count; index += 1)
        FeatureReviewItemSlot(
          index: index,
          item: items[index],
          read: readOf(index),
          quantity:
              (seed.inventory[items[index].resourceKey] ?? 0) +
              (index % 3 == 0 ? 0 : index % 4 + 1),
          choices: switch (readOf(index)) {
            FeatureReviewSlotRead.unidentified => [
              for (var rank = 0; rank < 3; rank += 1)
                items[(index + rank) % count],
            ],
            FeatureReviewSlotRead.orderFilled => [items[index]],
            FeatureReviewSlotRead.orderChoices => [
              items[index],
              items[(index + 1) % count],
            ],
            _ => const [],
          },
        ),
    ];
    return FeatureReviewItemScan._(profile, slots, {
      for (final item in seed.items) item.resourceKey: item.displayName,
    });
  }

  static const pageSize = 10;

  final InventoryScanProfile profile;
  final List<FeatureReviewItemSlot> slots;
  final Map<String, String> _names;

  /// 지정을 마친 미식별 칸.
  final Set<int> assigned = {};

  int get pages => slots.isEmpty ? 0 : (slots.length + pageSize - 1) ~/ pageSize;

  /// 아직 지정하지 않은 미식별 칸(R-45 순서 제안 포함).
  List<ScannerUnresolvedSlot> unresolved() => [
    for (final slot in slots)
      if (!slot.identified && !assigned.contains(slot.index))
        ScannerUnresolvedSlot(
          slot: slot.index,
          profile: profile,
          width: 1280,
          height: 720,
          cropPng: base64Decode(mockQuantityCropPngBase64),
          candidates: [
            if (slot.read == FeatureReviewSlotRead.unidentified)
              for (final (rank, choice) in slot.choices.indexed)
                ScannerIdentitySuggestion(
                  identity: choice.resourceKey,
                  score: _scores[rank],
                ),
          ],
          orderChoices: [
            if (slot.read != FeatureReviewSlotRead.unidentified)
              for (final choice in slot.choices) choice.resourceKey,
          ],
          orderProposal: slot.read == FeatureReviewSlotRead.orderFilled
              ? ScannerOrderProposal(itemId: slot.choices.single.resourceKey)
              : null,
        ),
  ];

  /// 최종 후보(식별된 칸 줄 · 칸마다 품목 · 수량 근거).
  ScannerCandidate candidate(ScannerSession session) {
    final identified = [
      for (final slot in slots)
        if (slot.identified) slot,
    ];
    return ScannerCandidate(
      id: 'fr-${session.generation}-items',
      sessionId: session.id,
      generation: session.generation,
      revision: 1,
      kind: ScannerKind.inventory,
      payload: {
        'version': 1,
        'entries': [
          for (final slot in identified) slot.entryWire(profile.wireName),
        ],
      },
      evidence: [
        for (final slot in identified) ...[
          ScannerFieldEvidence(
            field: 'entries[${slot.index}].item_id',
            status: 'ok',
            source: 'inventory_grid',
            confidence: 0.97,
          ),
          ScannerFieldEvidence(
            field: 'entries[${slot.index}].quantity',
            status: slot.read == FeatureReviewSlotRead.plain
                ? 'ok'
                : 'uncertain',
            source: 'inventory_count',
            confidence: slot.read == FeatureReviewSlotRead.plain ? 0.99 : 0.6,
          ),
        ],
      ],
      reviewRequired: slots.any(
        (slot) => slot.read != FeatureReviewSlotRead.plain,
      ),
      approved: false,
    );
  }

  /// 미식별 칸 [slot]을 [identity]로 지정한 새 revision(그 칸의 읽은 수량은 숫자 후보로 다시 검토한다).
  ScannerCandidate assign(
    ScannerCandidate current, {
    required int slot,
    required String identity,
    required bool persist,
  }) {
    final read = slots.firstWhere((item) => item.index == slot);
    final payload = Map<String, dynamic>.from(current.payload);
    payload['entries'] = [
      ...payload['entries'] as List? ?? const [],
      {
        'key': identity,
        'quantity': '${read.quantity}',
        'item_id': identity,
        'name': _names[identity] ?? identity,
        'observed_slot': slot,
        'profile_id': profile.wireName,
        'inventory_scan_profile': profile.wireName,
        'quantity_kind': 'numeric_candidate',
        'recognized_text': 'x${read.quantity}',
        'thousands_quantity': null,
      },
    ];
    assigned.add(slot);
    return ScannerCandidate(
      id: current.id,
      sessionId: current.sessionId,
      generation: current.generation,
      revision: current.revision + 1,
      kind: current.kind,
      payload: payload,
      evidence: [
        ...current.evidence,
        ScannerFieldEvidence(
          field: 'entries[$slot].item_id',
          status: 'verified',
          source: 'user_label',
          confidence: 1,
        ),
        ScannerFieldEvidence(
          field: 'entries[$slot].quantity',
          status: 'uncertain',
          source: 'inventory_count',
          confidence: 0.6,
        ),
      ],
      reviewRequired: true,
      approved: false,
      audit: [
        ...current.audit,
        {
          'source': 'user_identity_assignment',
          'slot': slot,
          'identity': identity,
          'persistence': persist ? 'user_confirmed' : 'session',
        },
      ],
    );
  }
}

/// 아이템 스캔 재생(R-89 · R-93): 쪽마다 진행(누계 칸) → 그 쪽 칸 결과. 마지막 쪽을 읽은 뒤 `input_finished`(㉓ B4: 진행 창은
/// 그대로 '분석 중'이 된다) → 마지막 쪽 칸 결과가 천천히 들어온다 → 최종 후보 → 끝. [autoWait]이면 첫 쪽 뒤 자동 대기
/// 4초(진행 창의 `멈춘 채 두기`).
List<MockScannerReplayStep> featureReviewItemSteps(
  MockScannerReplayHost host,
  FeatureReviewItemScan scan, {
  required bool autoWait,
}) {
  final steps = <MockScannerReplayStep>[];
  void reads(List<FeatureReviewItemSlot> batch, Duration delay) => steps.add(
    MockScannerReplayStep(delay: delay, () {
      for (final slot in batch) {
        host.emit(ScannerEventKind.slotRead, {'slot': slot.slotReadWire});
      }
    }),
  );
  List<List<FeatureReviewItemSlot>> batches(
    Iterable<FeatureReviewItemSlot> slots,
    int size,
  ) {
    final list = slots.toList();
    return [
      for (var start = 0; start < list.length; start += size)
        list.sublist(
          start,
          start + size < list.length ? start + size : list.length,
        ),
    ];
  }

  final pages = scan.pages;
  var sent = 0;
  for (var page = 0; page < pages; page += 1) {
    final pageSlots = scan.slots
        .skip(page * FeatureReviewItemScan.pageSize)
        .take(FeatureReviewItemScan.pageSize)
        .toList();
    final through = page * FeatureReviewItemScan.pageSize + pageSlots.length;
    steps.add(
      MockScannerReplayStep(
        delay: const Duration(milliseconds: 700),
        () => host.emit(ScannerEventKind.progress, {
          'current': through,
          'total': null,
          'message_key': 'scanner.inventory.page',
        }),
      ),
    );
    if (autoWait && page == 0) {
      steps.add(
        MockScannerReplayStep(
          delay: const Duration(milliseconds: 300),
          () => host.autoPause(const Duration(seconds: 4)),
        ),
      );
    }
    if (page < pages - 1) {
      // 앞 쪽은 다음 쪽을 넘기는 동안 읽힌다(입력 끝 전에 보낸 칸 — `read_slots`).
      for (final batch in batches(pageSlots, 5)) {
        reads(batch, const Duration(milliseconds: 200));
      }
      sent += pageSlots.length;
    }
  }
  final readBefore = sent;
  steps.add(
    MockScannerReplayStep(
      delay: const Duration(milliseconds: 400),
      () => host.emit(ScannerEventKind.inputFinished, {
        'input_finished': {
          'inventory_scan_profile': scan.profile.wireName,
          'pages': pages,
          'slots': scan.slots.length,
          'read_slots': readBefore,
        },
      }),
    ),
  );
  for (final batch in batches(scan.slots.skip(readBefore), 2)) {
    reads(batch, const Duration(milliseconds: 450));
  }
  steps.add(
    MockScannerReplayStep(
      delay: const Duration(milliseconds: 600),
      () => host.candidate(scan.candidate(host.session)),
    ),
  );
  steps.add(MockScannerReplayStep(() => host.terminal('completed')));
  return steps;
}
