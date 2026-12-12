import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, immutable;

import 'app_service.dart';
import 'planning_protocol_client.dart';
import 'sha256.dart';

enum ScannerTargetStatus { ready, minimized, closed, unsupported }

enum ScannerKind { student, inventory, tacticalLobby }

enum StudentScanMode { single, full }

enum InventoryScanProfile {
  studentElephs('student_elephs'),
  techNotes('tech_notes'),
  tacticalBd('tactical_bd'),
  ooparts('ooparts'),
  activityReports('activity_reports'),
  presents('presents'),
  equipment('equipment');

  const InventoryScanProfile(this.wireName);
  final String wireName;

  static InventoryScanProfile fromWire(String value) =>
      values.firstWhere((item) => item.wireName == value);
}

extension ScannerKindWire on ScannerKind {
  String get wireName => switch (this) {
    ScannerKind.student => 'student',
    ScannerKind.inventory => 'inventory',
    ScannerKind.tacticalLobby => 'tactical_lobby',
  };

  static ScannerKind fromWire(String value) => switch (value) {
    'student' => ScannerKind.student,
    'inventory' => ScannerKind.inventory,
    'tactical_lobby' => ScannerKind.tacticalLobby,
    _ => throw FormatException('Unknown scanner kind: $value'),
  };
}

enum ScannerEventKind {
  phase,
  progress,
  feedback,
  candidate,
  diagnostic,
  terminal,

  /// FB-10a: 안전 지점에서 실제로 멈췄다(`reason` = user·input_detected·target_minimized).
  paused,

  /// FB-10a: 이어서가 받아들여져 다시 진행한다(`reason` = null).
  resumed,

  /// CP1b(C안 wire v1 §3): 입력 전용 구간 승인 요청(`input_section.state` = requested). opt-in 세션에만 온다.
  inputSectionRequired,

  /// CP1b: 승인한 구간이 실제로 시작했다(state = active).
  inputSectionActive,

  /// CP1b: 구간이 끝났다(state = ended, lease당 한 번).
  inputSectionEnded,

  /// R-89(계약 r89 3절): 마지막 게임 입력 뒤 한 번(`inventory_events_version` 아이템 세션만).
  inputFinished,

  /// R-89(계약 r89 4절): 칸 하나의 판독(보여 주기용 · 승인은 최종 후보로만).
  slotRead;

  /// wire `event_kind`. 예전 종류는 이름 그대로다.
  String get wireName => switch (this) {
    inputSectionRequired => 'input_section_required',
    inputSectionActive => 'input_section_active',
    inputSectionEnded => 'input_section_ended',
    inputFinished => 'input_finished',
    slotRead => 'slot_read',
    _ => name,
  };

  /// R-89: 아이템 결과 이벤트(신청한 아이템 세션에만 온다)인가.
  bool get isInventoryEvent => this == inputFinished || this == slotRead;

  /// 입력 전용 구간 event(새 세 종류)인가.
  bool get isInputSection =>
      this == inputSectionRequired ||
      this == inputSectionActive ||
      this == inputSectionEnded;

  static ScannerEventKind fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown scanner event kind: $value'),
  );
}

/// CP1b: `scanner.session.start`의 선택 `input_policy`(C안 wire v1 §1). 실제 백엔드의 학생 스캔만 싣는다.
const scannerCooperativeInputPolicy = 'cooperative_sections_v1';

/// R-42(XB 계약안 `debug/g526/r42-wire.md`, 11-26 15:55): `scanner.session.start`의 새 `input_policy`. 학생 · 인벤토리가
/// 협상하고, 응답에서 같은 값이 돌아와야 진행한다. 시작할 때 세션 권한을 한 번 주고 구간 승인이 없다 — 게임 창 입력에만
/// 멈추고(`paused.reason = game_input_detected`) 입력이 그치면 백엔드가 스스로 이어 간다(`resumed.reason = game_input_idle`).
/// `cooperative_sections_v1`로 시작한 세션 · 협상하지 않은 세션은 지금 규칙 그대로다. 앱이 이 값을 보낼지는
/// [ScannerProtocolClient.proposeSessionInput]가 정한다(기본은 보내지 않는다 — XB 제품 송신 전).
const scannerSessionInputPolicy = 'session_input_v1';

/// CP1b: 학생 스캔 시작이 협상(`input_policy` echo)에 실패했다. 세션은 이미 취소를 요청했다 — 옵션을 빼고 다시 시작하지 않는다.
class ScannerInputPolicyException implements Exception {
  const ScannerInputPolicyException(this.message);
  final String message;

  @override
  String toString() => message;
}

enum ScannerEventDecision {
  accepted,
  stale,
  duplicateOrOutOfOrder,
  snapshotRequired,
  afterTerminal,
}

/// FB-10a 세션 제어 상태(`scanner.session.pause`·`resume` 응답과 snapshot의 `control_state`).
///
/// [pauseRequested]는 요청을 받아들였다는 뜻일 뿐이다. 실제 멈춤은 sequence가 붙은 `paused` 이벤트다.
enum ScannerControlState {
  running('running'),
  pauseRequested('pause_requested'),
  paused('paused'),
  terminal('terminal');

  const ScannerControlState(this.wireName);
  final String wireName;

  static ScannerControlState fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () =>
        throw FormatException('Unknown scanner control state: $value'),
  );
}

/// FB-10a 일시정지 사유. R-42 [gameInputDetected] 말고는 어떤 사유든 자동으로 이어 가지 않는다(사용자가 이어서를 눌러야
/// 한다).
enum ScannerPauseReason {
  user('user'),
  inputDetected('input_detected'),
  targetMinimized('target_minimized'),

  /// CP1b(C안 wire v1 §3, opt-in 세션만): 구간 승인을 거절했다.
  inputSectionDeclined('input_section_declined'),

  /// CP1b: 승인 요청 60초 또는 입력 전용 구간 30초가 지났다.
  inputSectionExpired('input_section_expired'),

  /// CP1b: 승인 뒤 안전 조건 · 권한 상태를 확인하지 못했다.
  inputSectionUnavailable('input_section_unavailable'),

  /// SF1 (a)(opt-in 세션만): pause 요청 전 입력 경계에서 다른 창이 앞에 오거나 입력 위치를 가린 것을 확인했다.
  /// terminal `error.code`의 같은 문자열과는 별개 enum이다.
  inputFocusChanged('input_focus_changed'),

  /// SF1 (a)(opt-in 세션만): pause 요청 전 게임 창 크기 · 위치가 바뀐 것을 확인했다(승인 대기 중 포함).
  /// terminal `error.code`의 같은 문자열과는 별개 enum이다.
  inputGeometryChanged('input_geometry_changed'),

  /// R-42(`session_input_v1` 세션만): 게임 창에 사용자 입력이 있어 잠시 멈췄다. 입력이 그치면 백엔드가 스스로 이어 간다
  /// (`resumed.reason = game_input_idle`). 이 대기 중 사용자가 일시정지를 누르면 사유가 [user]로 바뀐다(수동 우선).
  gameInputDetected('game_input_detected');

  const ScannerPauseReason(this.wireName);
  final String wireName;

  /// R-42: `session_input_v1` 세션에서만 오는 사유인가. 그 밖 세션(옛 · C안)의 control · paused · snapshot은 거절한다.
  bool get isSessionInput => this == gameInputDetected;

  /// ⑥-b(R-42-G6B-WIRE, XB 후보 11-27 16:38): `session_input_v1` 세션이 받는 pause 사유(없음 포함). 그 세션의
  /// `input_focus_changed`는 C안의 '이어서' 일시정지가 아니라 게임 창이 앞으로 돌아오면 스스로 이어 가는 자동 대기다
  /// (`resumed.reason = game_focus_restored`). 같은 문자열의 C안 사유 · terminal `error.code`와는 정책 · 사건으로 가린다.
  static bool sessionInputAllows(ScannerPauseReason? reason) =>
      reason == null ||
      reason == user ||
      reason == gameInputDetected ||
      reason == inputFocusChanged ||
      reason == targetMinimized;

  /// opt-in(C안) 세션에서만 오는 사유인가(입력 전용 구간 셋 + SF1 (a) 둘). 기본 세션의 control 응답 · paused event ·
  /// snapshot(최상위 reason과 events 안)은 이 사유를 거절한다.
  bool get isInputSection =>
      this == inputSectionDeclined ||
      this == inputSectionExpired ||
      this == inputSectionUnavailable ||
      this == inputFocusChanged ||
      this == inputGeometryChanged;

  static ScannerPauseReason fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown scanner pause reason: $value'),
  );
}

/// R-42: `resumed` 사건의 사유. 사용자가 누른 이어서는 지금처럼 `reason: null`이고, 이 값은 `session_input_v1` 세션에서
/// 게임 창 입력이 그쳐(`game_input_idle`) 또는 게임 창이 다시 앞으로 와(`game_focus_restored`, ⑥-b) 백엔드가 스스로
/// 이어 갈 때만 온다.
enum ScannerResumeReason {
  gameInputIdle('game_input_idle'),

  /// ⑥-b: `input_focus_changed` 자동 대기 뒤 게임 창이 앞으로 돌아와 스스로 이어 갔다.
  gameFocusRestored('game_focus_restored');

  const ScannerResumeReason(this.wireName);
  final String wireName;

  static ScannerResumeReason fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () =>
        throw FormatException('Unknown scanner resume reason: $value'),
  );
}

/// SF1R: `scanner.session.start`의 선택 `resume_effect_version`(계약 scanner-resume-effect-sf1r-v1). 협상한 학생 스캔만 싣는다.
const scannerResumeEffectVersion = 1;

/// SF1R: 이어서를 눌렀을 때 일어날 일(`resume_effect`). 백엔드가 그 일시정지 경계에서 정한 값이다 — 사유 · 구간 이력으로
/// 추측하지 않는다. 닫힌 4값이고 null은 없다.
enum ScannerResumeEffect {
  /// 입력 없는 경계에서 정상으로 돌아간다(뒤따르는 다른 오류 · 승인 · 취소는 있을 수 있다).
  continues('continue'),

  /// 동작 전에 새 입력 전용 구간 승인을 요청한다(옛 승인을 다시 쓰지 않는다).
  reapprove('reapprove'),

  /// 끊긴 입력을 다시 하지 않고 이 스캔을 끝낸다.
  terminal('terminal'),

  /// 이어서 뒤 경로가 정해지지 않았다.
  unknown('unknown');

  const ScannerResumeEffect(this.wireName);
  final String wireName;

  static ScannerResumeEffect fromWire(Object? value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () =>
        throw FormatException('Unknown scanner resume effect: $value'),
  );
}

bool _isScannerPausing(ScannerControlState state) =>
    state == ScannerControlState.pauseRequested ||
    state == ScannerControlState.paused;

/// SF1R: `resume_effect`는 pause_requested · paused에만, pause_requested는 `unknown`만(schema `allOf`).
void _checkScannerResumeEffect(
  ScannerControlState state,
  ScannerResumeEffect? effect,
) {
  if (effect == null) return;
  if (!_isScannerPausing(state) ||
      (state == ScannerControlState.pauseRequested &&
          effect != ScannerResumeEffect.unknown)) {
    throw FormatException(
      'Invalid scanner resume effect: ${state.wireName} / ${effect.wireName}',
    );
  }
}

const _scannerTerminalOutcomes = {'completed', 'cancelled', 'failed'};

/// control_state·reason·terminal의 짝(schema `allOf`)을 확인한다. running·terminal이면 reason이 null이고,
/// 그 밖에는 사유가 있다. terminal 값은 terminal 상태에서만 있다.
void _checkScannerControlFields(
  ScannerControlState state,
  ScannerPauseReason? reason,
  Object? terminal,
) {
  final reasonOk =
      state == ScannerControlState.running ||
          state == ScannerControlState.terminal
      ? reason == null
      : reason != null;
  final terminalOk = state == ScannerControlState.terminal
      ? _scannerTerminalOutcomes.contains(terminal)
      : terminal == null;
  if (!reasonOk || !terminalOk) {
    throw FormatException(
      'Invalid scanner control fields: ${state.wireName} / ${reason?.wireName} / $terminal',
    );
  }
}

/// `scanner.session.pause`·`scanner.session.resume` 응답(FB-10a). 네 키를 정확히 받고 모르는 키는 거부한다.
/// SF1R: opt-in 세션의 pause_requested · paused에는 `resume_effect`가 더 온다(세션 기준 검사는 서비스 쪽).
///
/// - pause가 받아들여지면 [controlState]는 `pauseRequested`다. 멈춤은 뒤따르는 `paused` 이벤트로 안다.
/// - resume이 대상 창 미준비로 거절되면 `paused`에 남고 [reason]이 `targetMinimized`로 바뀐다(이벤트 없음).
/// - 끝난 세션은 `terminal`이고 [accepted]는 항상 false다.
class ScannerSessionControl {
  const ScannerSessionControl({
    required this.accepted,
    required this.controlState,
    this.reason,
    this.terminal,
    this.resumeEffect,
  });

  final bool accepted;
  final ScannerControlState controlState;
  final ScannerPauseReason? reason;

  /// `completed`·`cancelled`·`failed`. 끝나지 않았으면 null.
  final String? terminal;

  /// SF1R: 이어서 뒤 결과. opt-in 안 한 세션 · running · terminal이면 null.
  final ScannerResumeEffect? resumeEffect;

  static const wireKeys = {'accepted', 'control_state', 'reason', 'terminal'};

  factory ScannerSessionControl.fromWire(Map<String, dynamic> wire) {
    final keys = wire.keys.toSet()..remove('resume_effect');
    if (keys.length != wireKeys.length || !keys.containsAll(wireKeys)) {
      throw FormatException(
        'Invalid scanner session control keys: ${wire.keys.toList()..sort()}',
      );
    }
    final accepted = wire['accepted'];
    if (accepted is! bool) {
      throw const FormatException(
        'Scanner session control accepted must be bool',
      );
    }
    final state = ScannerControlState.fromWire(wire['control_state']);
    final rawReason = wire['reason'];
    final reason = rawReason == null
        ? null
        : ScannerPauseReason.fromWire(rawReason);
    final terminal = wire['terminal'];
    _checkScannerControlFields(state, reason, terminal);
    if (state == ScannerControlState.terminal && accepted) {
      throw const FormatException('A terminal scanner session never accepts');
    }
    final resumeEffect = wire.containsKey('resume_effect')
        ? ScannerResumeEffect.fromWire(wire['resume_effect'])
        : null;
    _checkScannerResumeEffect(state, resumeEffect);
    return ScannerSessionControl(
      accepted: accepted,
      controlState: state,
      reason: reason,
      terminal: terminal as String?,
      resumeEffect: resumeEffect,
    );
  }
}

// ---- CP1b 입력 전용 구간(C안 wire v1 §2 · §4, schema `inputSection` · `scanner.session.input.answer`) ----

T _inputSectionEnum<T extends Enum>(
  List<T> values,
  String Function(T) wireName,
  Object? value,
) {
  for (final item in values) {
    if (wireName(item) == value) return item;
  }
  throw FormatException('Invalid scanner input section enum: $value');
}

/// 구간 상태. arming은 answer receipt · snapshot에서만 보인다(네 번째 event는 없다).
enum ScannerInputSectionState {
  requested('requested'),
  arming('arming'),
  active('active'),
  ended('ended');

  const ScannerInputSectionState(this.wireName);
  final String wireName;
}

/// 구간에서 하려는 물리 동작.
enum ScannerInputSectionOperation {
  keyFallback('key_fallback'),
  panelTransaction('panel_transaction'),
  scroll('scroll'),
  drag('drag'),
  captureForeground('capture_foreground'),
  recovery('recovery');

  const ScannerInputSectionOperation(this.wireName);
  final String wireName;
}

/// 구간이 필요한 까닭.
enum ScannerInputSectionReason {
  backgroundUnavailable('background_unavailable'),
  detailRequired('detail_required'),
  navigationRequired('navigation_required'),
  recoveryRequired('recovery_required');

  const ScannerInputSectionReason(this.wireName);
  final String wireName;
}

/// 끝난 구간의 결과(state = ended에서만).
enum ScannerInputSectionOutcome {
  completed('completed'),
  declined('declined'),
  expired('expired'),
  interrupted('interrupted'),
  cancelled('cancelled'),
  targetChanged('target_changed'),
  failed('failed');

  const ScannerInputSectionOutcome(this.wireName);
  final String wireName;
}

/// lease_id: UUID v4 소문자 canonical(schema pattern).
final _scannerLeaseId = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

/// `input_section`(version 1). 공통 5필드 + state별 필수 필드만 받는다(그 밖 키 · float · bool · null 거부).
/// 시간 값은 전체 제한(고정값)이지 남은 시간이 아니다 — 화면 countdown은 참고 표시다.
@immutable
class ScannerInputSection {
  const ScannerInputSection({
    required this.leaseId,
    required this.state,
    required this.operation,
    required this.reason,
    this.outcome,
  });

  final String leaseId;
  final ScannerInputSectionState state;
  final ScannerInputSectionOperation operation;
  final ScannerInputSectionReason reason;

  /// ended에서만 있다.
  final ScannerInputSectionOutcome? outcome;

  static const requestTimeoutMs = 60000;
  static const maxActiveMs = 30000;
  static const idleMs = 500;
  static const armingTimeoutMs = 5000;

  static const _commonKeys = {
    'version',
    'lease_id',
    'state',
    'operation',
    'reason',
  };

  /// state별 추가 필수 필드와 고정값(ended의 outcome은 따로 본다).
  static const _stateFields = <ScannerInputSectionState, Map<String, int>>{
    ScannerInputSectionState.requested: {
      'request_timeout_ms': requestTimeoutMs,
      'max_active_ms': maxActiveMs,
      'idle_ms': idleMs,
      'arming_timeout_ms': armingTimeoutMs,
    },
    ScannerInputSectionState.arming: {
      'max_active_ms': maxActiveMs,
      'idle_ms': idleMs,
      'arming_timeout_ms': armingTimeoutMs,
    },
    ScannerInputSectionState.active: {'max_active_ms': maxActiveMs},
    ScannerInputSectionState.ended: {},
  };

  factory ScannerInputSection.fromWire(Object? value) {
    if (value is! Map ||
        value['version'] is! int ||
        value['version'] != 1 ||
        value['lease_id'] is! String ||
        !_scannerLeaseId.hasMatch(value['lease_id'] as String)) {
      throw FormatException('Invalid scanner input section: $value');
    }
    final state = _inputSectionEnum(
      ScannerInputSectionState.values,
      (item) => item.wireName,
      value['state'],
    );
    final fields = _stateFields[state]!;
    final ended = state == ScannerInputSectionState.ended;
    final keys = {..._commonKeys, ...fields.keys, if (ended) 'outcome'};
    if (value.length != keys.length || !value.keys.toSet().containsAll(keys)) {
      throw FormatException('Invalid scanner input section keys: $value');
    }
    for (final MapEntry(:key, value: expected) in fields.entries) {
      final actual = value[key];
      if (actual is! int || actual != expected) {
        throw FormatException('Invalid scanner input section $key: $actual');
      }
    }
    return ScannerInputSection(
      leaseId: value['lease_id'] as String,
      state: state,
      operation: _inputSectionEnum(
        ScannerInputSectionOperation.values,
        (item) => item.wireName,
        value['operation'],
      ),
      reason: _inputSectionEnum(
        ScannerInputSectionReason.values,
        (item) => item.wireName,
        value['reason'],
      ),
      outcome: ended
          ? _inputSectionEnum(
              ScannerInputSectionOutcome.values,
              (item) => item.wireName,
              value['outcome'],
            )
          : null,
    );
  }

  /// 꼴이 schema `inputSection`에 맞는가.
  static bool isValidWire(Object? value) {
    try {
      ScannerInputSection.fromWire(value);
      return true;
    } on FormatException {
      return false;
    }
  }
}

/// answer의 결정.
enum ScannerInputDecision {
  approve('approve'),
  decline('decline');

  const ScannerInputDecision(this.wireName);
  final String wireName;
}

/// receipt `reason`.
enum ScannerInputReceiptReason {
  approved('approved'),
  declined('declined'),
  policyNotEnabled('policy_not_enabled'),
  unknownSession('unknown_session'),
  staleGeneration('stale_generation'),
  unknownLease('unknown_lease'),
  expired('expired'),
  cancelled('cancelled'),
  ended('ended'),
  decisionConflict('decision_conflict');

  const ScannerInputReceiptReason(this.wireName);
  final String wireName;
}

/// `scanner.session.input.answer` 응답(정확 3필드). [accepted]는 결정을 접수했다는 뜻일 뿐 지금 입력 권한 · 작업 완료가
/// 아니다. 같은 결정을 다시 보내면 같은 receipt가 오므로(중복), 화면은 receipt만으로 arming · active를 되살리지 않는다.
@immutable
class ScannerInputReceipt {
  const ScannerInputReceipt({
    required this.accepted,
    required this.state,
    required this.reason,
  });

  final bool accepted;

  /// 확인할 수 있는 그 lease 상태. 다른 세대 · 모르는 lease면 null.
  final ScannerInputSectionState? state;
  final ScannerInputReceiptReason reason;

  static const wireKeys = {'accepted', 'state', 'reason'};

  factory ScannerInputReceipt.fromWire(Object? value) {
    if (value is! Map ||
        value.length != wireKeys.length ||
        !value.keys.toSet().containsAll(wireKeys) ||
        value['accepted'] is! bool) {
      throw FormatException('Invalid scanner input receipt: $value');
    }
    final state = value['state'];
    return ScannerInputReceipt(
      accepted: value['accepted'] as bool,
      state: state == null
          ? null
          : _inputSectionEnum(
              ScannerInputSectionState.values,
              (item) => item.wireName,
              state,
            ),
      reason: _inputSectionEnum(
        ScannerInputReceiptReason.values,
        (item) => item.wireName,
        value['reason'],
      ),
    );
  }

  static bool isValidWire(Object? value) {
    try {
      ScannerInputReceipt.fromWire(value);
      return true;
    } on FormatException {
      return false;
    }
  }
}

/// CP1b: 입력 전용 구간 승인 · 거절(`scanner.session.input.answer`). 실제 백엔드 클라이언트만 구현한다 — Mock · 튜토리얼은
/// 구간을 만들지 않는다. 구현하지 않는 서비스면 화면은 승인 버튼을 끈다.
abstract interface class ScannerInputSectionService {
  Future<ScannerInputReceipt> answerScannerInputSection(
    ScannerSession session, {
    required String leaseId,
    required ScannerInputDecision decision,
  });
}

/// `scanner.target.list` 행의 `game` 판별값(FB-4, `blue_archive` 또는 null).
///
/// 값이 없으면(null) "모름"이다. 게임 창이 아니라는 뜻이 아니며, 서버·지역·스캔 지원 여부도
/// 담지 않는다(계약 README "FB-4 target metadata").
enum ScannerTargetGame {
  blueArchive('blue_archive');

  const ScannerTargetGame(this.wireName);
  final String wireName;

  static ScannerTargetGame fromWire(String value) => values.firstWhere(
    (item) => item.wireName == value,
    orElse: () => throw FormatException('Unknown scanner target game: $value'),
  );
}

class ScannerTarget {
  const ScannerTarget({
    required this.id,
    required this.title,
    required this.status,
    this.foreground = false,
    this.clientWidth,
    this.clientHeight,
    this.game,
    this.dpi,
  });
  final String id;
  final String title;
  final ScannerTargetStatus status;
  final bool foreground;

  /// X2V: 창 DPI 측정값(48~960). null = 모름(생략 · 측정 없음) — 96으로 채우지 않는다. 지금 화면에는 쓰지 않는다.
  final int? dpi;

  /// 게임 창 client 영역의 물리 픽셀 폭·높이(FB-4). 제목 표시줄·테두리 제외.
  /// null = 모름: 구 provider가 키를 생략했거나(legacy) 최소화·닫힘·측정 실패로 null을 보냈다.
  /// 0이나 다른 기본값으로 채우지 않는다.
  final int? clientWidth;
  final int? clientHeight;

  /// 게임 판별(FB-4). null = 모름(생략 또는 null). 게임 아님으로 단정하지 않는다.
  final ScannerTargetGame? game;

  /// 폭·높이가 둘 다 알려져 있을 때만 참이다.
  bool get hasClientSize => clientWidth != null && clientHeight != null;

  factory ScannerTarget.fromWire(Map<String, dynamic> wire) => ScannerTarget(
    id: wire['target_id'] as String,
    title: wire['title'] as String,
    status: ScannerTargetStatus.values.byName(wire['status'] as String),
    foreground: wire['foreground'] == true,
    clientWidth: _optionalClientExtent(wire, 'client_width'),
    clientHeight: _optionalClientExtent(wire, 'client_height'),
    game: switch (wire['game']) {
      null => null,
      final String value => ScannerTargetGame.fromWire(value),
      final Object value => throw FormatException(
        'Invalid scanner target game: $value',
      ),
    },
    dpi: switch (wire['dpi']) {
      null => null,
      final Object value =>
        scannerMeasuredDpi(value) ??
            (throw FormatException('Invalid scanner target dpi: $value')),
    },
  );

  static int? _optionalClientExtent(Map<String, dynamic> wire, String key) {
    final value = wire[key];
    if (value == null) return null;
    if (value is int && value > 0) return value;
    throw FormatException('Invalid scanner target $key: $value');
  }
}

/// R-89(계약 debug/mmc_g21_20261202/r89-contract.md 1절): `scanner.session.start`의 선택 `inventory_events_version`. 아이템
/// 시작만 싣고, 같은 값이 돌아온 세션만 칸을 누르지 않고 `input_finished` · `slot_read`를 보낸다.
const scannerInventoryEventsVersion = 1;

/// R-89 3절: `input_finished` 본문 — 그 세션의 마지막 게임 입력(복원 포함) 뒤 한 번. 이 뒤 같은 세션은 게임 입력이 없다.
@immutable
class ScannerInventoryInputFinished {
  const ScannerInventoryInputFinished({
    required this.profile,
    required this.pages,
    required this.slots,
    required this.readSlots,
  });

  /// 스캔한 분류(wire 글자).
  final String profile;

  /// 거친 쪽 수.
  final int pages;

  /// 내용이 보인 칸 수(빈 칸 제외) — '분석 중' 띠의 분모.
  final int slots;

  /// 이 이벤트 전에 이미 보낸 `slot_read` 수.
  final int readSlots;

  static const _keys = {
    'inventory_scan_profile',
    'pages',
    'slots',
    'read_slots',
  };

  static bool _count(Object? value) => value is int && value >= 0;

  static bool isValidWire(Object? value) =>
      value is Map &&
      value.length == _keys.length &&
      value.keys.toSet().containsAll(_keys) &&
      value['inventory_scan_profile'] is String &&
      (value['inventory_scan_profile'] as String).isNotEmpty &&
      _count(value['pages']) &&
      _count(value['slots']) &&
      _count(value['read_slots']);

  factory ScannerInventoryInputFinished.fromWire(Object? value) {
    if (!isValidWire(value)) {
      throw const FormatException('Invalid scanner input_finished');
    }
    final wire = value as Map;
    return ScannerInventoryInputFinished(
      profile: wire['inventory_scan_profile'] as String,
      pages: wire['pages'] as int,
      slots: wire['slots'] as int,
      readSlots: wire['read_slots'] as int,
    );
  }
}

/// R-89 4절: `slot_read` 본문 — 칸 하나의 판독. [index]는 최종 후보 `entries[].observed_slot` · 미식별 검토 행 `slot`과
/// 같은 번호다. 같은 칸은 [revision]이 큰 쪽이 이긴다. 보여 주기용이라 승인 · 적용은 최종 후보로만 한다.
@immutable
class ScannerInventorySlotRead {
  const ScannerInventorySlotRead({
    required this.index,
    required this.revision,
    required this.identified,
    required this.itemId,
    required this.candidates,
    required this.quantity,
  });

  final int index;
  final int revision;

  /// `state: identified`(품목이 정해짐). false면 `review`(품목 검토 필요 · [itemId] null).
  final bool identified;
  final String? itemId;

  /// `review`일 때 후보(점수 큰 순 · 최대 3).
  final List<({String itemId, double score})> candidates;

  /// QPV1 꼴 `{quantity_kind, recognized_text, quantity, thousands_quantity}`. 수량을 못 읽었으면 null.
  final Map<String, dynamic>? quantity;

  /// `quantity_kind`(`numeric_candidate` · `abbreviated` · `unreadable`). 수량이 없으면 null.
  String? get quantityKind => quantity?['quantity_kind'] as String?;

  /// 1만 이상(K) 칸 — 정확한 값은 사용자가 넣는다(R-89 ④-A).
  bool get abbreviated => quantityKind == 'abbreviated';

  static const _keys = {
    'index',
    'revision',
    'state',
    'item_id',
    'candidates',
    'quantity',
  };
  static const _quantityKeys = {
    'quantity_kind',
    'recognized_text',
    'quantity',
    'thousands_quantity',
  };
  static const _quantityKinds = {
    'numeric_candidate',
    'abbreviated',
    'unreadable',
  };

  static bool _text(Object? value) => value is String && value.isNotEmpty;

  static bool _validQuantity(Object? value) =>
      value == null ||
      (value is Map &&
          value.length == _quantityKeys.length &&
          value.keys.toSet().containsAll(_quantityKeys) &&
          _quantityKinds.contains(value['quantity_kind']) &&
          (value['recognized_text'] == null ||
              value['recognized_text'] is String) &&
          (value['quantity'] == null || _text(value['quantity'])) &&
          (value['thousands_quantity'] == null ||
              _text(value['thousands_quantity'])));

  static bool _validCandidate(Object? value) =>
      value is Map &&
      value.length == 2 &&
      _text(value['item_id']) &&
      value['score'] is num;

  static bool isValidWire(Object? value) {
    if (value is! Map ||
        value.length != _keys.length ||
        !value.keys.toSet().containsAll(_keys)) {
      return false;
    }
    final index = value['index'];
    final revision = value['revision'];
    final candidates = value['candidates'];
    if (index is! int || index < 0 || revision is! int || revision < 1) {
      return false;
    }
    if (candidates is! List ||
        candidates.length > 3 ||
        !candidates.every(_validCandidate)) {
      return false;
    }
    final shape = switch (value['state']) {
      'identified' => _text(value['item_id']) && candidates.isEmpty,
      'review' => value['item_id'] == null,
      _ => false,
    };
    return shape && _validQuantity(value['quantity']);
  }

  factory ScannerInventorySlotRead.fromWire(Object? value) {
    if (!isValidWire(value)) {
      throw const FormatException('Invalid scanner slot_read');
    }
    final wire = value as Map;
    final quantity = wire['quantity'];
    return ScannerInventorySlotRead(
      index: wire['index'] as int,
      revision: wire['revision'] as int,
      identified: wire['state'] == 'identified',
      itemId: wire['item_id'] as String?,
      candidates: List.unmodifiable([
        for (final row in wire['candidates'] as List)
          (
            itemId: (row as Map)['item_id'] as String,
            score: (row['score'] as num).toDouble(),
          ),
      ]),
      quantity: quantity == null
          ? null
          : Map<String, dynamic>.unmodifiable(
              Map<String, dynamic>.from(quantity as Map),
            ),
    );
  }
}

class ScannerSession {
  const ScannerSession({
    required this.id,
    required this.generation,
    required this.kind,
    this.studentScanMode = StudentScanMode.single,
    this.inputPolicy,
    this.resumeEffectVersion,
    this.inventoryEventsVersion,
  });
  final String id;
  final int generation;
  final ScannerKind kind;
  final StudentScanMode studentScanMode;

  /// R-89: 협상한 아이템 결과 이벤트 버전(시작 응답 echo를 확인한 값). 신청하지 않았으면 null — 칸을 누르는 지금 동작이고
  /// `input_finished` · `slot_read`를 받지 않는다.
  final int? inventoryEventsVersion;

  /// R-89: 칸을 누르지 않고 `input_finished` · `slot_read`를 보내는 아이템 세션인가.
  bool get reportsInventoryEvents =>
      inventoryEventsVersion == scannerInventoryEventsVersion;

  /// CP1b: 협상한 입력 정책(시작 응답 echo를 확인한 값). opt-in이 아니면 null — 새 event · pause reason을 받지 않는다.
  final String? inputPolicy;

  /// CP1b: 입력 전용 구간(C안) opt-in 세션인가.
  bool get cooperativeInput => inputPolicy == scannerCooperativeInputPolicy;

  /// R-42: `session_input_v1` 세션인가(게임 창 입력 대기 · 자동 재개 사유를 받는다, 구간 event · 사유는 받지 않는다).
  bool get sessionInput => inputPolicy == scannerSessionInputPolicy;

  /// SF1R: 협상한 재개 결과 버전(시작 응답 echo를 확인한 값). opt-in이 아니면 null — `resume_effect`를 받지 않는다.
  final int? resumeEffectVersion;

  /// SF1R: `resume_effect` opt-in 세션인가(일시정지 자리마다 값이 꼭 있다).
  bool get reportsResumeEffect =>
      resumeEffectVersion == scannerResumeEffectVersion;

  factory ScannerSession.fromWire(Map<String, dynamic> wire) => ScannerSession(
    id: wire['session_id'] as String,
    generation: wire['generation'] as int,
    kind: ScannerKindWire.fromWire(wire['scan_kind'] as String),
    studentScanMode: StudentScanMode.values.byName(
      wire['student_scan_mode'] as String? ?? 'single',
    ),
  );
}

/// Immutable, app-run-only projection of a terminal scanner session.
///
/// This is deliberately not a repository history record. It gives other UI
/// sections a typed view of ScanPage's bounded recent-session projection
/// without exposing ScanPage state or raw protocol maps.
class ScannerRecentSummary {
  ScannerRecentSummary({
    required this.session,
    required this.targetId,
    required this.targetTitle,
    required this.outcome,
    required this.phase,
    required this.diagnostic,
    required this.candidateCount,
    required this.reviewRequired,
    required this.progressCurrent,
    required this.progressTotal,
    required this.messageKey,
    required Map<String, dynamic>? terminalError,
    required List<ScannerCandidate> candidates,
  }) : terminalError = terminalError == null
           ? null
           : Map<String, dynamic>.unmodifiable(terminalError),
       candidates = List<ScannerCandidate>.unmodifiable(candidates);

  final ScannerSession session;
  final String targetId;
  final String targetTitle;
  final String outcome;
  final String? phase;
  final String? diagnostic;
  final int candidateCount;
  final bool reviewRequired;
  final int? progressCurrent;
  final int? progressTotal;
  final String? messageKey;
  final Map<String, dynamic>? terminalError;
  final List<ScannerCandidate> candidates;

  String get sessionId => session.id;
  int get generation => session.generation;
  ScannerKind get kind => session.kind;
}

class ScannerFieldEvidence {
  const ScannerFieldEvidence({
    required this.field,
    required this.status,
    required this.source,
    this.confidence,
    this.note = '',
    this.details,
  });
  final String field;
  final String status;
  final String source;
  final double? confidence;
  final String note;
  final Map<String, dynamic>? details;

  factory ScannerFieldEvidence.fromWire(Map<String, dynamic> wire) =>
      ScannerFieldEvidence(
        field: wire['field'] as String,
        status: wire['status'] as String,
        source: wire['source'] as String,
        confidence: (wire['confidence'] as num?)?.toDouble(),
        note: wire['note'] as String? ?? '',
        details: wire['details'] == null
            ? null
            : Map<String, dynamic>.unmodifiable(
                Map<String, dynamic>.from(wire['details'] as Map),
              ),
      );
}

class ScannerCandidate {
  ScannerCandidate({
    required this.id,
    required this.sessionId,
    required this.generation,
    required this.revision,
    required this.kind,
    required Map<String, dynamic> payload,
    required List<ScannerFieldEvidence> evidence,
    required this.reviewRequired,
    required this.approved,
    List<Map<String, dynamic>> audit = const [],
  }) : payload = Map.unmodifiable(payload),
       evidence = List.unmodifiable(evidence),
       audit = List.unmodifiable(
         audit.map((item) => Map<String, dynamic>.unmodifiable(item)),
       );
  final String id;
  final String sessionId;
  final int generation;
  final int revision;
  final ScannerKind kind;
  final Map<String, dynamic> payload;
  final List<ScannerFieldEvidence> evidence;
  final bool reviewRequired;
  final bool approved;
  final List<Map<String, dynamic>> audit;

  factory ScannerCandidate.fromWire(Map<String, dynamic> wire) =>
      ScannerCandidate(
        id: wire['candidate_id'] as String,
        sessionId: wire['session_id'] as String,
        generation: wire['generation'] as int,
        revision: wire['revision'] as int,
        kind: ScannerKindWire.fromWire(wire['scan_kind'] as String),
        payload: Map<String, dynamic>.from(wire['payload'] as Map),
        evidence: (wire['evidence'] as List)
            .map(
              (item) => ScannerFieldEvidence.fromWire(
                Map<String, dynamic>.from(item as Map),
              ),
            )
            .toList(),
        reviewRequired: wire['review_required'] as bool,
        approved: wire['approved'] as bool,
        audit: (wire['audit'] as List? ?? const [])
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList(growable: false),
      );

  /// X2S 미식별 학생(contracts/student-scan-review-v1): 학생 후보이고 payload가 정확히
  /// `{version:1, student_id:null, values:{}, provenance:{}}`다. 승인 · 적용 · 재검증할 수 없고 검토 대기 저장만 된다.
  bool get unidentifiedStudent =>
      kind == ScannerKind.student && isUnidentifiedStudentPayload(payload);

  ScannerFieldEvidence? get selectedIdentity => evidence
      .where(
        (row) =>
            kind == ScannerKind.student &&
            row.field == 'student_id' &&
            row.source == 'user_selected_student' &&
            row.details?['selected_student_id'] == payload['student_id'] &&
            payload['student_id'] is String,
      )
      .firstOrNull;

  /// R-30: 인벤토리 후보의 QPV1 짝이 계약대로다([scannerInventoryQuantityReviewValid]). 다른 종류는 늘 true.
  bool get quantityReviewValid =>
      kind != ScannerKind.inventory ||
      scannerInventoryQuantityReviewValid(payload);
}

/// X2S: 미식별 학생 후보 payload의 정확한 꼴(네 키, `version`은 정수 1, `student_id` null, 빈 `values` · `provenance`).
/// 확정 · 현재 학생 · 기록 DTO는 여전히 null을 거부한다 — 이 꼴은 스캔 후보에서만 받는다.
bool isUnidentifiedStudentPayload(Object? payload) =>
    payload is Map &&
    payload.length == 4 &&
    payload.containsKey('student_id') &&
    payload['student_id'] == null &&
    payload['version'] is int &&
    payload['version'] == 1 &&
    payload['values'] is Map &&
    (payload['values'] as Map).isEmpty &&
    payload['provenance'] is Map &&
    (payload['provenance'] as Map).isEmpty;

/// R-30 QPV1 `quantity_kind` 닫힌 값(`contracts/inventory-quantity-review-v1`). 밖의 값이 오면 후보 전체를 거절한다.
const scannerQuantityKinds = {
  'numeric_candidate',
  'abbreviated',
  'unreadable',
  'unseen_saved',
};

/// R-30 QPV1 `quantity_provenance` 닫힌 값. `user_confirmed_absence`는 `unseen_saved` 줄에만 붙는다.
const scannerQuantityProvenances = {
  'user_confirmed_candidate',
  'user_selected_thousands',
  'user_entered_quantity',
  'user_confirmed_absence',
};

final _scannerPositiveDecimal = RegExp(r'^[1-9][0-9]*$');

/// R-30 엄격 해석: 인벤토리 후보 payload `entries`의 QPV1 짝이 계약대로인가. 어긋나면 false(보드는 그 후보 전체를
/// 표시하지 않고 확인 필요로 둔다).
/// - `quantity_kind`가 있으면 닫힌 4값([scannerQuantityKinds]) 중 하나다.
/// - `unseen_saved`만 `previous_quantity`(양의 십진 글자)를 싣는다. 이 종류는 `observed_slot` null · `recognized_text` "" ·
///   `thousands_quantity` null(키 있음) · `quantity` null이고, 정규 `item_id`(비지 않은 글자)가 있으며 `key`가 있으면 같다.
///   승인한 판(`quantity` "0" + `quantity_provenance` `user_confirmed_absence`)도 받는다. 같은 품목 줄은 하나다.
/// - 다른 종류나 `quantity_kind`가 없는 줄에 `previous_quantity` · `user_confirmed_absence`가 오면 거절한다.
/// 기존 세 종류의 나머지 규칙(QPV1F)은 그대로 보드가 줄 단위로 다룬다.
bool scannerInventoryQuantityReviewValid(Map<String, dynamic> payload) {
  final entries = payload['entries'];
  if (entries is! List) return true;
  final absent = <String>{};
  for (final raw in entries) {
    if (raw is! Map) continue;
    final provenance = raw['quantity_provenance'];
    if (!raw.containsKey('quantity_kind')) {
      if (raw.containsKey('previous_quantity') ||
          provenance == 'user_confirmed_absence') {
        return false;
      }
      continue;
    }
    final kind = raw['quantity_kind'];
    if (kind is! String || !scannerQuantityKinds.contains(kind)) return false;
    if (raw.containsKey('quantity_provenance') &&
        (provenance is! String ||
            !scannerQuantityProvenances.contains(provenance))) {
      return false;
    }
    if (kind != 'unseen_saved') {
      if (raw.containsKey('previous_quantity') ||
          provenance == 'user_confirmed_absence') {
        return false;
      }
      continue;
    }
    final previous = raw['previous_quantity'];
    final itemId = raw['item_id'];
    final key = raw['key'];
    final approved = raw.containsKey('quantity_provenance');
    if (previous is! String ||
        !_scannerPositiveDecimal.hasMatch(previous) ||
        raw['observed_slot'] != null ||
        raw['recognized_text'] != '' ||
        !raw.containsKey('thousands_quantity') ||
        raw['thousands_quantity'] != null ||
        itemId is! String ||
        itemId.isEmpty ||
        (raw.containsKey('key') && key != itemId) ||
        (approved
            ? provenance != 'user_confirmed_absence' || raw['quantity'] != '0'
            : raw['quantity'] != null) ||
        !absent.add(itemId)) {
      return false;
    }
  }
  // 미관측 줄 품목은 관측 줄과 겹치지 않는다(한 품목 한 줄).
  final observed = [
    for (final raw in entries)
      if (raw is Map && raw['quantity_kind'] != 'unseen_saved')
        raw['item_id'] ?? raw['key'],
  ];
  return !observed.any(absent.contains);
}

class ScannerIdentitySuggestion {
  const ScannerIdentitySuggestion({
    required this.identity,
    required this.score,
  });

  final String identity;
  final double score;

  factory ScannerIdentitySuggestion.fromWire(Map<String, dynamic> wire) {
    final identity = wire['identity'];
    final score = wire['score'];
    if (identity is! String || identity.isEmpty || score is! num) {
      throw const FormatException('Invalid scanner identity suggestion');
    }
    return ScannerIdentitySuggestion(
      identity: identity,
      score: score.toDouble(),
    );
  }
}

/// R-45(나) 장비 미식별 칸의 순서 제안(`order_proposal`, contracts/scanner-protocol-v1 `unresolvedSlot`).
///
/// 백엔드는 장비 칸의 순서 후보(`order_choices`)가 정확히 하나일 때만 붙인다. 제안은 **확정이 아니다** — 사용자가 명시적으로
/// 승인하기 전까지 칸은 미식별이고(품목 확정 수 · 저장량에 들지 않는다), 승인하면 기존 품목 지정 경로를 탄다.
@immutable
class ScannerOrderProposal {
  const ScannerOrderProposal({required this.itemId})
    : source = scannerOrderProposalSource;

  /// 제안 품목 id(비지 않은 글자).
  final String itemId;

  /// 제안 출처. 계약은 `catalog_order` 하나만 둔다.
  final String source;

  /// 계약 꼴을 엄격히 읽는다: 키는 정확히 `item_id` · `source`, `item_id`는 비지 않은 글자, `source`는 `catalog_order`.
  /// 그 밖은 [FormatException].
  factory ScannerOrderProposal.fromWire(Object? wire) {
    if (!isValidWire(wire)) {
      throw const FormatException('Invalid scanner order proposal');
    }
    return ScannerOrderProposal(itemId: (wire as Map)['item_id'] as String);
  }

  /// [fromWire]와 같은 꼴 규칙(프로토콜 검사가 쓴다).
  static bool isValidWire(Object? wire) =>
      wire is Map &&
      wire.length == 2 &&
      wire.keys.toSet().containsAll(const {'item_id', 'source'}) &&
      wire['item_id'] is String &&
      (wire['item_id'] as String).isNotEmpty &&
      wire['source'] == scannerOrderProposalSource;
}

/// R-45 `order_proposal.source`의 유일한 값.
const scannerOrderProposalSource = 'catalog_order';

/// R-45: 미식별 칸 한 줄의 `order_proposal`이 계약에 맞는가(꼴 · 줄 조건). 키가 없으면 맞다.
/// - 꼴: [ScannerOrderProposal.isValidWire].
/// - 줄 조건(schema `allOf` if/then): 장비 줄(`profile` = `equipment`)이고 `order_choices`가 정확히 하나다.
/// - CF 추가 조건(XB 확인 필요): 제안 품목은 그 하나뿐인 `order_choices`와 같다.
bool scannerOrderProposalLineValid(Map<dynamic, dynamic> line) {
  if (!line.containsKey('order_proposal')) return true;
  final proposal = line['order_proposal'];
  final choices = line['order_choices'];
  return ScannerOrderProposal.isValidWire(proposal) &&
      line['profile'] == InventoryScanProfile.equipment.wireName &&
      choices is List &&
      choices.length == 1 &&
      choices.first == (proposal as Map)['item_id'];
}

class ScannerUnresolvedSlot {
  ScannerUnresolvedSlot({
    required this.slot,
    required this.profile,
    required this.width,
    required this.height,
    required Uint8List cropPng,
    required List<ScannerIdentitySuggestion> candidates,
    List<String> orderChoices = const [],
    this.detailAvailable = false,
    this.orderProposal,
  }) : cropPng = Uint8List.fromList(cropPng),
       orderChoices = List.unmodifiable(orderChoices),
       candidates = List.unmodifiable(candidates);

  final int slot;
  final InventoryScanProfile profile;
  final int width;
  final int height;
  final Uint8List cropPng;
  final List<ScannerIdentitySuggestion> candidates;
  final List<String> orderChoices;
  final bool detailAvailable;

  /// R-45(나): 순서로 채운 제안(장비 칸 · 순서 후보 하나일 때만). 제안은 확정이 아니다 — null이 아니어도 칸은 미식별이다.
  final ScannerOrderProposal? orderProposal;

  factory ScannerUnresolvedSlot.fromWire(Map<String, dynamic> wire) {
    final resolution = wire['resolution'];
    final encoded = wire['crop_png_base64'];
    final candidates = wire['candidates'];
    if (wire['slot'] is! int ||
        resolution is! Map ||
        resolution['width'] is! int ||
        resolution['height'] is! int ||
        encoded is! String ||
        encoded.isEmpty ||
        candidates is! List ||
        !scannerOrderProposalLineValid(wire)) {
      throw const FormatException('Invalid unresolved scanner slot');
    }
    try {
      return ScannerUnresolvedSlot(
        slot: wire['slot'] as int,
        profile: InventoryScanProfile.fromWire(wire['profile'] as String),
        width: resolution['width'] as int,
        height: resolution['height'] as int,
        cropPng: base64Decode(encoded),
        orderChoices: List<String>.from(
          wire['order_choices'] as List? ?? const [],
        ),
        detailAvailable: wire['detail_available'] == true,
        orderProposal: wire.containsKey('order_proposal')
            ? ScannerOrderProposal.fromWire(wire['order_proposal'])
            : null,
        candidates: candidates
            .map(
              (item) => ScannerIdentitySuggestion.fromWire(
                Map<String, dynamic>.from(item as Map),
              ),
            )
            .toList(growable: false),
      );
    } on ArgumentError catch (error) {
      throw FormatException('Invalid unresolved scanner slot: $error');
    }
  }
}

class ScannerUnresolvedSlots {
  ScannerUnresolvedSlots({
    required this.candidateId,
    required this.candidateRevision,
    required List<ScannerUnresolvedSlot> slots,
  }) : slots = List.unmodifiable(slots);

  final String candidateId;
  final int candidateRevision;
  final List<ScannerUnresolvedSlot> slots;

  factory ScannerUnresolvedSlots.fromWire(Map<String, dynamic> wire) {
    final slots = wire['slots'];
    if (wire['candidate_id'] is! String ||
        wire['candidate_revision'] is! int ||
        slots is! List) {
      throw const FormatException('Invalid unresolved scanner slots response');
    }
    return ScannerUnresolvedSlots(
      candidateId: wire['candidate_id'] as String,
      candidateRevision: wire['candidate_revision'] as int,
      slots: slots
          .map(
            (item) => ScannerUnresolvedSlot.fromWire(
              Map<String, dynamic>.from(item as Map),
            ),
          )
          .toList(growable: false),
    );
  }
}

/// B-3①(R-32, XB 확정 2026-11-25) `scanner.review.quantity_crop`: 식별된 줄의 수량 조각 그림 상한(디코드한 PNG 바이트 ·
/// 픽셀). 넘으면 백엔드는 `quantity_crop_too_large`로 거절하고, 넘는 응답이 와도 앱은 버린다.
const scannerQuantityCropMaxBytes = 65536;
const scannerQuantityCropMaxWidth = 512;
const scannerQuantityCropMaxHeight = 128;

/// 계약 오류 6종 → 검사기 조각 자리의 짧은 문구(원문 코드는 보이지 않는다).
const scannerQuantityCropErrorTexts = <String, String>{
  'quantity_crop_unavailable': '보관된 조각 없음',
  'candidate_not_found': '후보를 찾지 못함',
  'candidate_revision_conflict': '후보가 바뀜',
  'stale_generation': '지난 스캔 결과',
  'slot_not_found': '칸을 찾지 못함',
  'quantity_crop_too_large': '조각이 너무 큼',
};

/// 계약 6종 밖이지만 모든 scanner 요청이 낼 수 있는 오류(세션 없음 · 요청 꼴 · 이 요청을 모르는 옛 백엔드). 연결을 끊지
/// 않고 일반 문구([scannerQuantityCropFailedText])로 보인다.
const scannerQuantityCropCommonErrorCodes = {
  'session_not_found',
  'invalid_payload',
  'unknown_method',
};

/// 응답을 받지 못함(일반 오류 · 시간 초과 · 연결 끊김).
const scannerQuantityCropFailedText = '조각을 불러오지 못함';

/// 응답이 요청과 어긋나거나 상한을 넘어 버렸다.
const scannerQuantityCropRejectedText = '조각을 쓸 수 없음';

/// 조각 요청 실패 [error]의 짧은 문구.
String scannerQuantityCropErrorText(Object error) {
  if (error is BackendRemoteException) {
    return scannerQuantityCropErrorTexts[error.code] ??
        scannerQuantityCropFailedText;
  }
  if (error is FormatException) return scannerQuantityCropRejectedText;
  return scannerQuantityCropFailedText;
}

const _pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];

/// PNG 서명과 첫 chunk `IHDR`(길이 13)의 너비 · 높이. PNG가 아니면 null.
(int, int)? scannerPngSize(Uint8List bytes) {
  if (bytes.length < 33) return null;
  for (var i = 0; i < _pngSignature.length; i += 1) {
    if (bytes[i] != _pngSignature[i]) return null;
  }
  final data = ByteData.sublistView(bytes);
  if (data.getUint32(8) != 13 ||
      String.fromCharCodes(bytes.sublist(12, 16)) != 'IHDR') {
    return null;
  }
  return (data.getUint32(16), data.getUint32(20));
}

/// `scanner.review.quantity_crop` 응답(식별된 줄 하나의 수량 띠 조각).
class ScannerQuantityCrop {
  ScannerQuantityCrop._({
    required this.candidateId,
    required this.candidateRevision,
    required this.observedSlot,
    required this.width,
    required this.height,
    required Uint8List png,
  }) : png = Uint8List.fromList(png);

  final String candidateId;
  final int candidateRevision;
  final int observedSlot;
  final int width;
  final int height;
  final Uint8List png;

  static const _keys = {
    'candidate_id',
    'candidate_revision',
    'observed_slot',
    'resolution',
    'crop_png_base64',
  };

  /// base64 글자 수 상한(디코드 [scannerQuantityCropMaxBytes]바이트의 정규 base64 길이).
  static const _maxEncodedLength = (scannerQuantityCropMaxBytes + 2) ~/ 3 * 4;

  /// 엄격 해석: 키 5개 정확히 · 요청한 [candidateId] · [candidateRevision] · [observedSlot]과 같음 · `resolution`은
  /// `{width, height}` 정수(1~512 × 1~128) · `crop_png_base64`는 비지 않은 정규 base64 → PNG(서명 · IHDR 크기 =
  /// `resolution`) · 디코드 바이트 ≤ 65,536. 어긋나면 [FormatException](그 요청만 실패 — 화면은 버린다).
  factory ScannerQuantityCrop.fromWire(
    Map<String, dynamic> wire, {
    required String candidateId,
    required int candidateRevision,
    required int observedSlot,
  }) {
    Never bad(String why) =>
        throw FormatException('Invalid scanner quantity crop: $why');
    if (wire.length != _keys.length || !_keys.containsAll(wire.keys)) {
      bad('keys');
    }
    if (wire['candidate_id'] != candidateId ||
        wire['candidate_revision'] != candidateRevision ||
        wire['observed_slot'] != observedSlot ||
        wire['candidate_id'] is! String ||
        wire['candidate_revision'] is! int ||
        wire['observed_slot'] is! int) {
      bad('response does not match the request');
    }
    final resolution = wire['resolution'];
    if (resolution is! Map ||
        resolution.length != 2 ||
        resolution['width'] is! int ||
        resolution['height'] is! int) {
      bad('resolution');
    }
    final width = resolution['width'] as int;
    final height = resolution['height'] as int;
    if (width < 1 ||
        height < 1 ||
        width > scannerQuantityCropMaxWidth ||
        height > scannerQuantityCropMaxHeight) {
      bad('resolution out of bounds');
    }
    final encoded = wire['crop_png_base64'];
    if (encoded is! String || encoded.isEmpty) bad('empty image');
    if (encoded.length > _maxEncodedLength) bad('image too large');
    final Uint8List png;
    try {
      png = base64Decode(encoded);
    } on FormatException {
      bad('base64');
    }
    if (base64Encode(png) != encoded) bad('non-canonical base64');
    if (png.length > scannerQuantityCropMaxBytes) bad('image too large');
    final size = scannerPngSize(png);
    if (size == null) bad('not a PNG');
    if (size != (width, height)) bad('PNG size does not match resolution');
    return ScannerQuantityCrop._(
      candidateId: candidateId,
      candidateRevision: candidateRevision,
      observedSlot: observedSlot,
      width: width,
      height: height,
      png: png,
    );
  }
}

class ScannerIdentityAssignmentResult {
  ScannerIdentityAssignmentResult({
    required this.candidate,
    required List<ScannerUnresolvedSlot> slots,
  }) : slots = List.unmodifiable(slots);

  final ScannerCandidate candidate;
  final List<ScannerUnresolvedSlot> slots;

  factory ScannerIdentityAssignmentResult.fromWire(Map<String, dynamic> wire) {
    final candidate = ScannerCandidate.fromWire(
      Map<String, dynamic>.from(wire['candidate'] as Map),
    );
    final remaining = ScannerUnresolvedSlots.fromWire({
      'candidate_id': candidate.id,
      'candidate_revision': wire['candidate_revision'],
      'slots': wire['slots'],
    });
    if (remaining.candidateRevision != candidate.revision) {
      throw const FormatException('Identity assignment revision mismatch');
    }
    return ScannerIdentityAssignmentResult(
      candidate: candidate,
      slots: remaining.slots,
    );
  }
}

class ScannerEvent {
  ScannerEvent({
    required this.sessionId,
    required this.generation,
    required this.sequence,
    required this.kind,
    required this.eventKind,
    required Map<String, dynamic> payload,
  }) : payload = Map.unmodifiable(payload);
  final String sessionId;
  final int generation;
  final int sequence;
  final ScannerKind kind;
  final ScannerEventKind eventKind;
  final Map<String, dynamic> payload;

  factory ScannerEvent.fromEnvelope(Map<String, dynamic> envelope) {
    final wire = Map<String, dynamic>.from(envelope['payload'] as Map);
    return ScannerEvent.fromPayload(wire);
  }

  factory ScannerEvent.fromPayload(Map<String, dynamic> wire) {
    final eventKind = ScannerEventKind.fromWire(wire['event_kind']);
    // CP1b: 구간 event는 공통 5필드 + `input_section` 하나만, state가 종류와 짝이다(opt-in 확인은 세션을 아는 쪽이 한다).
    if (eventKind.isInputSection) {
      const keys = {
        'session_id',
        'generation',
        'sequence',
        'scan_kind',
        'event_kind',
        'input_section',
      };
      if (wire.length != keys.length || !wire.keys.toSet().containsAll(keys)) {
        throw const FormatException('Invalid scanner input section event keys');
      }
      final section = ScannerInputSection.fromWire(wire['input_section']);
      final expected = switch (eventKind) {
        ScannerEventKind.inputSectionRequired =>
          ScannerInputSectionState.requested,
        ScannerEventKind.inputSectionActive => ScannerInputSectionState.active,
        _ => ScannerInputSectionState.ended,
      };
      if (section.state != expected) {
        throw const FormatException(
          'Scanner input section event state mismatch',
        );
      }
    }
    // R-89: 아이템 결과 이벤트는 공통 5필드 + 본문 하나(`input_finished` · `slot`), 아이템 세션만(신청 확인은 세션을 아는 쪽).
    if (eventKind.isInventoryEvent) {
      final body = eventKind == ScannerEventKind.inputFinished
          ? 'input_finished'
          : 'slot';
      final keys = {
        'session_id',
        'generation',
        'sequence',
        'scan_kind',
        'event_kind',
        body,
      };
      final valid =
          wire.length == keys.length &&
          wire.keys.toSet().containsAll(keys) &&
          wire['scan_kind'] == 'inventory' &&
          (eventKind == ScannerEventKind.inputFinished
              ? ScannerInventoryInputFinished.isValidWire(wire[body])
              : ScannerInventorySlotRead.isValidWire(wire[body]));
      if (!valid) {
        throw FormatException('Invalid scanner ${eventKind.wireName} event');
      }
    }
    // FB-10a: paused는 사유가 꼭 있고, resumed는 `reason: null`을 꼭 싣는다.
    // SF1R: `resume_effect`는 paused에만, 값은 닫힌 4값(opt-in 확인은 세션을 아는 쪽이 한다).
    if (wire.containsKey('resume_effect')) {
      if (eventKind != ScannerEventKind.paused) {
        throw const FormatException('Scanner resume effect outside paused');
      }
      ScannerResumeEffect.fromWire(wire['resume_effect']);
    }
    // R-42: resumed 사유는 null(이어서) 또는 `game_input_idle`(자동 재개)뿐이다(세션 정책 확인은 세션을 아는 쪽이 한다).
    if (eventKind == ScannerEventKind.paused) {
      ScannerPauseReason.fromWire(wire['reason']);
    } else if (eventKind == ScannerEventKind.resumed) {
      if (!wire.containsKey('reason')) {
        throw const FormatException('Scanner resumed event needs reason');
      }
      if (wire['reason'] != null) {
        ScannerResumeReason.fromWire(wire['reason']);
      }
    }
    // X2V: `termination`은 학생 terminal 이벤트에만, schema 꼴 그대로.
    if (wire.containsKey('termination') &&
        (eventKind != ScannerEventKind.terminal ||
            wire['scan_kind'] != 'student' ||
            !isValidScannerTerminationWire(wire['termination']))) {
      throw const FormatException('Invalid scanner event termination');
    }
    // X2AD: `input_failure`는 failed · cancelled terminal 이벤트에만(학생 · 인벤토리), schema 꼴 그대로.
    if (wire.containsKey('input_failure')) {
      if (eventKind != ScannerEventKind.terminal ||
          (wire['outcome'] != 'failed' && wire['outcome'] != 'cancelled')) {
        throw const FormatException('Invalid scanner event input failure');
      }
      ScannerInputFailure.fromWire(wire['input_failure']);
    }
    return ScannerEvent(
      sessionId: wire['session_id'] as String,
      generation: wire['generation'] as int,
      sequence: wire['sequence'] as int,
      kind: ScannerKindWire.fromWire(wire['scan_kind'] as String),
      eventKind: eventKind,
      payload: wire,
    );
  }

  /// `paused` 이벤트의 사유(FB-10a). 다른 종류이거나 사유를 읽지 못하면 null.
  ScannerPauseReason? get pauseReason {
    if (eventKind != ScannerEventKind.paused) return null;
    for (final reason in ScannerPauseReason.values) {
      if (reason.wireName == payload['reason']) return reason;
    }
    return null;
  }

  /// R-42: `resumed` 이벤트의 자동 재개 사유. 이어서(사유 null) · 다른 종류 · 읽지 못하면 null.
  ScannerResumeReason? get resumeReason {
    if (eventKind != ScannerEventKind.resumed) return null;
    for (final reason in ScannerResumeReason.values) {
      if (reason.wireName == payload['reason']) return reason;
    }
    return null;
  }

  /// SF1R: `paused` 이벤트의 이어서 뒤 결과. opt-in 안 한 세션 · 다른 종류면 null.
  ScannerResumeEffect? get resumeEffect =>
      eventKind == ScannerEventKind.paused &&
          payload.containsKey('resume_effect')
      ? ScannerResumeEffect.fromWire(payload['resume_effect'])
      : null;

  /// CP1b: 구간 event의 `input_section`. 다른 종류면 null.
  ScannerInputSection? get inputSection => eventKind.isInputSection
      ? ScannerInputSection.fromWire(payload['input_section'])
      : null;

  /// R-89: `input_finished` 본문. 다른 종류면 null.
  ScannerInventoryInputFinished? get inputFinished =>
      eventKind == ScannerEventKind.inputFinished
      ? ScannerInventoryInputFinished.fromWire(payload['input_finished'])
      : null;

  /// R-89: `slot_read` 본문. 다른 종류면 null.
  ScannerInventorySlotRead? get slotRead =>
      eventKind == ScannerEventKind.slotRead
      ? ScannerInventorySlotRead.fromWire(payload['slot'])
      : null;

  /// X2V: 학생 terminal 이벤트의 끝 기록(`include_diagnostics`로 시작한 세션만). 없거나 꼴이 틀리면 null.
  ScannerStudentTermination? get termination =>
      eventKind == ScannerEventKind.terminal
      ? ScannerStudentTermination.tryParse(payload['termination'])
      : null;

  /// X2AD: terminal 이벤트의 입력 실패 관측(`include_diagnostics`로 시작한 세션만). 없거나 꼴이 틀리면 null(관측 없음).
  ScannerInputFailure? get inputFailure =>
      eventKind == ScannerEventKind.terminal
      ? ScannerInputFailure.tryParse(payload['input_failure'])
      : null;
}

class ScannerSessionSnapshot {
  ScannerSessionSnapshot({
    required this.sessionId,
    required this.generation,
    required this.kind,
    required this.lastSequence,
    required this.terminal,
    required List<ScannerEvent> events,
    required List<ScannerCandidate> candidates,
    ScannerControlState? controlState,
    this.reason,
    this.termination,
    this.inputFailure,
    this.inputPolicy,
    this.hasInputSection = false,
    this.inputSection,
    this.resumeEffectVersion,
    this.resumeEffect,
    this.inputControlDiagnostics,
    this.inventoryEventsVersion,
  }) : events = List.unmodifiable(events),
       candidates = List.unmodifiable(candidates),
       controlState =
           controlState ??
           (terminal == null
               ? ScannerControlState.running
               : ScannerControlState.terminal);

  final String sessionId;
  final int generation;
  final ScannerKind kind;
  final int lastSequence;
  final String? terminal;
  final List<ScannerEvent> events;
  final List<ScannerCandidate> candidates;

  /// FB-10a 제어 상태. 이벤트 틈을 메우거나 거절된 이어서의 사유가 바뀌었을 때 이 값이 권위값이다.
  final ScannerControlState controlState;

  /// 일시정지 사유(FB-10a). running·terminal이면 null.
  final ScannerPauseReason? reason;

  /// X2V: 끝난 학생 세션의 끝 기록(`include_diagnostics` snapshot만). 없으면 null.
  final ScannerStudentTermination? termination;

  /// X2AD: failed · cancelled로 끝난 세션의 입력 실패 관측(`include_diagnostics` snapshot만). 없으면 null(관측 없음).
  final ScannerInputFailure? inputFailure;

  /// CP1b: opt-in snapshot의 `input_policy` echo. 옛 세션이면 null.
  final String? inputPolicy;

  /// CP1b: `input_section` 키가 있었다(opt-in snapshot은 반드시 있다 — 값은 null일 수 있다).
  final bool hasInputSection;

  /// CP1b: 지금 또는 가장 최근에 끝난 구간. 한 번도 없으면 null. ended 보관은 권한 보관이 아니다.
  final ScannerInputSection? inputSection;

  /// SF1R: opt-in snapshot의 `resume_effect_version` echo. opt-in이 아니면 null.
  final int? resumeEffectVersion;

  /// SF1R: 지금 이어서 뒤 결과(pause_requested · paused에만). 지나간 값은 [events]의 paused에 그대로 남는다.
  final ScannerResumeEffect? resumeEffect;

  /// R-42: `session_input_v1` snapshot(`include_diagnostics`)의 입력 제어 집계. 그 밖이면 null.
  final ScannerInputControlDiagnostics? inputControlDiagnostics;

  /// R-89: 신청한 아이템 세션 snapshot의 `inventory_events_version` echo. 그 밖이면 null.
  final int? inventoryEventsVersion;

  /// 이 snapshot에서 [events]만 바꾼 사본(학생 완료 진단처럼 구간 event를 빼고 넘길 때).
  ScannerSessionSnapshot withEvents(List<ScannerEvent> events) =>
      ScannerSessionSnapshot(
        sessionId: sessionId,
        generation: generation,
        kind: kind,
        lastSequence: lastSequence,
        terminal: terminal,
        events: events,
        candidates: candidates,
        controlState: controlState,
        reason: reason,
        termination: termination,
        inputFailure: inputFailure,
        inputPolicy: inputPolicy,
        hasInputSection: hasInputSection,
        inputSection: inputSection,
        resumeEffectVersion: resumeEffectVersion,
        resumeEffect: resumeEffect,
        inputControlDiagnostics: inputControlDiagnostics,
        inventoryEventsVersion: inventoryEventsVersion,
      );

  factory ScannerSessionSnapshot.fromWire(Map<String, dynamic> wire) {
    final events = wire['events'];
    final candidates = wire['candidates'];
    final terminal = wire['terminal'];
    // FB-10a: control_state·reason·terminal은 필수 키다(값 null 허용 여부는 짝 규칙이 정한다).
    if (!wire.containsKey('control_state') ||
        !wire.containsKey('reason') ||
        !wire.containsKey('terminal')) {
      throw const FormatException('Scanner snapshot needs control fields');
    }
    final controlState = ScannerControlState.fromWire(wire['control_state']);
    final rawReason = wire['reason'];
    final reason = rawReason == null
        ? null
        : ScannerPauseReason.fromWire(rawReason);
    _checkScannerControlFields(controlState, reason, terminal);
    if (wire['session_id'] is! String ||
        wire['generation'] is! int ||
        wire['scan_kind'] is! String ||
        wire['last_sequence'] is! int ||
        (terminal != null && terminal is! String) ||
        events is! List ||
        candidates is! List) {
      throw const FormatException('Invalid scanner session snapshot');
    }
    final parsedEvents = events
        .map((item) {
          final event = Map<String, dynamic>.from(item as Map);
          return event['payload'] is Map
              ? ScannerEvent.fromEnvelope(event)
              : ScannerEvent.fromPayload(event);
        })
        .toList(growable: false);
    final parsedCandidates = candidates
        .map(
          (item) =>
              ScannerCandidate.fromWire(Map<String, dynamic>.from(item as Map)),
        )
        .toList(growable: false);
    final sessionId = wire['session_id'] as String;
    final generation = wire['generation'] as int;
    final kind = ScannerKindWire.fromWire(wire['scan_kind'] as String);
    final lastSequence = wire['last_sequence'] as int;
    if (lastSequence < 0 ||
        (terminal != null &&
            terminal != 'completed' &&
            terminal != 'cancelled' &&
            terminal != 'failed') ||
        parsedEvents.any(
          (event) =>
              event.sessionId != sessionId ||
              event.generation != generation ||
              event.kind != kind ||
              event.sequence > lastSequence,
        ) ||
        parsedCandidates.any(
          (candidate) =>
              candidate.sessionId != sessionId ||
              candidate.generation != generation ||
              candidate.kind != kind,
        )) {
      throw const FormatException('Scanner snapshot content mismatch');
    }
    // X2V: snapshot `termination`은 끝난 학생 세션에만(schema allOf).
    final hasTermination = wire.containsKey('termination');
    if (hasTermination && (kind != ScannerKind.student || terminal == null)) {
      throw const FormatException('Scanner snapshot termination mismatch');
    }
    // X2AD: snapshot `input_failure`는 failed · cancelled로 끝난 세션에만(schema allOf).
    final hasInputFailure = wire.containsKey('input_failure');
    if (hasInputFailure && terminal != 'failed' && terminal != 'cancelled') {
      throw const FormatException('Scanner snapshot input failure mismatch');
    }
    // CP1b: `input_policy` · `input_section`은 함께만(schema dependentRequired). 정책 값이 다르면 세션 쪽에서 협상
    // 실패로 다룬다(여기서는 문자열만 본다), 구간은 null 또는 schema 꼴 그대로.
    final hasInputPolicy = wire.containsKey('input_policy');
    final hasInputSection = wire.containsKey('input_section');
    final rawPolicy = wire['input_policy'];
    final rawSection = wire['input_section'];
    if (hasInputPolicy != hasInputSection ||
        (hasInputPolicy && rawPolicy is! String)) {
      throw const FormatException('Scanner snapshot input policy mismatch');
    }
    // SF1R: 버전 echo가 있으면 입력 정책과 함께(학생 · 인벤토리), 일시정지 자리 · 지난 paused마다 값이 있고, 없으면 어디에도
    // 값이 없다(schema dependent 규칙 — 세션과 맞는지는 세션 쪽).
    final hasResumeEffectVersion = wire.containsKey('resume_effect_version');
    final rawResumeEffectVersion = wire['resume_effect_version'];
    // R-89: 아이템 결과 이벤트 echo는 아이템 snapshot만, 값은 1(세션과 맞는지는 세션 쪽). 없으면 그 이벤트도 없다.
    final rawInventoryEvents = wire['inventory_events_version'];
    if (wire.containsKey('inventory_events_version') &&
        (rawInventoryEvents != scannerInventoryEventsVersion ||
            wire['scan_kind'] != 'inventory')) {
      throw const FormatException('Invalid scanner inventory events version');
    }
    final inventoryEventsVersion = rawInventoryEvents as int?;
    final resumeEffect = wire.containsKey('resume_effect')
        ? ScannerResumeEffect.fromWire(wire['resume_effect'])
        : null;
    _checkScannerResumeEffect(controlState, resumeEffect);
    // R-42(XB 제안 schema · 회신 #10): `session_input_v1` snapshot은 버전 echo · `input_section: null`이 함께 오고(학생 ·
    // 인벤토리), `game_input_detected` 사유 · `input_control_diagnostics`는 그 정책에만 있다.
    final sessionInput = rawPolicy == scannerSessionInputPolicy;
    final hasControlDiagnostics = wire.containsKey('input_control_diagnostics');
    if ((sessionInput &&
            (!hasResumeEffectVersion ||
                rawSection != null ||
                kind == ScannerKind.tacticalLobby)) ||
        (!sessionInput &&
            (reason == ScannerPauseReason.gameInputDetected ||
                hasControlDiagnostics))) {
      throw const FormatException('Scanner snapshot session input mismatch');
    }
    if (hasResumeEffectVersion
        ? rawResumeEffectVersion is! int ||
              rawResumeEffectVersion != scannerResumeEffectVersion ||
              !hasInputPolicy ||
              kind == ScannerKind.tacticalLobby ||
              (_isScannerPausing(controlState) && resumeEffect == null) ||
              parsedEvents.any(
                (event) =>
                    event.eventKind == ScannerEventKind.paused &&
                    event.resumeEffect == null,
              )
        : resumeEffect != null ||
              parsedEvents.any((event) => event.resumeEffect != null)) {
      throw const FormatException('Scanner snapshot resume effect mismatch');
    }
    return ScannerSessionSnapshot(
      sessionId: sessionId,
      generation: generation,
      kind: kind,
      lastSequence: lastSequence,
      terminal: terminal as String?,
      events: parsedEvents,
      candidates: parsedCandidates,
      controlState: controlState,
      reason: reason,
      termination: hasTermination
          ? ScannerStudentTermination.fromWire(wire['termination'])
          : null,
      inputFailure: hasInputFailure
          ? ScannerInputFailure.fromWire(wire['input_failure'])
          : null,
      inputPolicy: rawPolicy as String?,
      hasInputSection: hasInputSection,
      inputSection: rawSection == null
          ? null
          : ScannerInputSection.fromWire(rawSection),
      resumeEffectVersion: rawResumeEffectVersion as int?,
      resumeEffect: resumeEffect,
      inputControlDiagnostics: hasControlDiagnostics
          ? ScannerInputControlDiagnostics.fromWire(
              wire['input_control_diagnostics'],
            )
          : null,
      inventoryEventsVersion: inventoryEventsVersion,
    );
  }
}

/// R-42(XB 회신 11-26 18:04 #9, 제안 schema `sessionSnapshot.input_control_diagnostics`): `session_input_v1` 세션
/// snapshot(`include_diagnostics`)의 입력 제어 집계. 일반 진행 화면에는 보이지 않는다(진단 기록 줄만, [diagnosticLine]).
/// 승인 요청 · 만료는 새 정책에서 0이다. 사유별 수는 받은 사유만 키로 온다.
@immutable
class ScannerInputControlDiagnostics {
  const ScannerInputControlDiagnostics({
    required this.inputGuardAvailable,
    required this.approvalRequests,
    required this.approvalExpirations,
    required this.pauses,
    required this.resumes,
    required this.pauseReasons,
    required this.resumeReasons,
  });

  final bool inputGuardAvailable;
  final int approvalRequests;
  final int approvalExpirations;
  final int pauses;
  final int resumes;

  /// `user` · `game_input_detected` · `input_focus_changed`(⑥-b) · `target_minimized` → 수.
  final Map<String, int> pauseReasons;

  /// `user` · `game_input_idle` · `game_focus_restored`(⑥-b) → 수.
  final Map<String, int> resumeReasons;

  static const _keys = {
    'input_guard_available',
    'approval_requests',
    'approval_expirations',
    'pauses',
    'resumes',
    'pause_reasons',
    'resume_reasons',
  };
  static const _pauseReasonKeys = {
    'user',
    'game_input_detected',
    'input_focus_changed',
    'target_minimized',
  };
  static const _resumeReasonKeys = {
    'user',
    'game_input_idle',
    'game_focus_restored',
  };

  static bool _count(Object? value) => value is int && value >= 0;

  static bool _counts(Object? value, Set<String> keys) =>
      value is Map &&
      value.keys.every(keys.contains) &&
      value.values.every(_count);

  /// schema 꼴 그대로(일곱 키 정확히, 수는 음이 아닌 정수, 사유 키는 닫힌 셋).
  static bool isValidWire(Object? value) =>
      value is Map &&
      value.length == _keys.length &&
      value.keys.toSet().containsAll(_keys) &&
      value['input_guard_available'] is bool &&
      _count(value['approval_requests']) &&
      _count(value['approval_expirations']) &&
      _count(value['pauses']) &&
      _count(value['resumes']) &&
      _counts(value['pause_reasons'], _pauseReasonKeys) &&
      _counts(value['resume_reasons'], _resumeReasonKeys);

  factory ScannerInputControlDiagnostics.fromWire(Object? value) {
    if (!isValidWire(value)) {
      throw const FormatException('Invalid scanner input control diagnostics');
    }
    final wire = value! as Map;
    Map<String, int> counts(Object? raw) => Map.unmodifiable({
      for (final MapEntry(:key, :value) in (raw! as Map).entries)
        key as String: value as int,
    });
    return ScannerInputControlDiagnostics(
      inputGuardAvailable: wire['input_guard_available'] as bool,
      approvalRequests: wire['approval_requests'] as int,
      approvalExpirations: wire['approval_expirations'] as int,
      pauses: wire['pauses'] as int,
      resumes: wire['resumes'] as int,
      pauseReasons: counts(wire['pause_reasons']),
      resumeReasons: counts(wire['resume_reasons']),
    );
  }

  /// 진단 기록 한 줄(사유 코드와 수만).
  String get diagnosticLine {
    String counts(Map<String, int> map) => map.isEmpty
        ? '-'
        : ([...map.keys]..sort()).map((key) => '$key=${map[key]}').join(',');
    return 'input_control guard_available=$inputGuardAvailable '
        'approval_requests=$approvalRequests '
        'approval_expirations=$approvalExpirations pauses=$pauses '
        'resumes=$resumes pause_reasons=${counts(pauseReasons)} '
        'resume_reasons=${counts(resumeReasons)}';
  }
}

class ScannerEventCursor {
  ScannerEventCursor(this.sessionId, this.generation);
  final String sessionId;
  final int generation;
  int lastSequence = 0;
  bool terminal = false;

  void reconcile({required int sequence, required bool isTerminal}) {
    if (sequence < lastSequence) {
      throw StateError('Scanner snapshot moved the sequence backwards');
    }
    lastSequence = sequence;
    terminal = isTerminal;
  }

  ScannerEventDecision consume(ScannerEvent event) {
    if (event.sessionId != sessionId || event.generation != generation) {
      return ScannerEventDecision.stale;
    }
    if (terminal) {
      return ScannerEventDecision.afterTerminal;
    }
    if (event.sequence <= lastSequence) {
      return ScannerEventDecision.duplicateOrOutOfOrder;
    }
    if (event.sequence != lastSequence + 1) {
      return ScannerEventDecision.snapshotRequired;
    }
    lastSequence = event.sequence;
    if (event.eventKind == ScannerEventKind.terminal) {
      terminal = true;
    }
    return ScannerEventDecision.accepted;
  }
}

// ---- X2V 스캐너 진단 v1(contracts/scanner-diagnostics-v1, schema `studentTermination` · `scannerDiagnostics` ·
// `scannerReadinessDiagnostic` · `reportClientDiagnostics`). 모두 선택 필드다 — 백엔드가 보내지 않으면 예전 모양 그대로다. ----

/// 학생 스캔이 끝난 까닭(schema `studentTermination.reason`).
enum ScannerTerminationReason {
  singleComplete('single_complete'),
  fullComplete('full_complete'),
  identityReviewLimit('identity_review_limit'),
  navigationLimit('navigation_limit'),
  navigationUnconfirmed('navigation_unconfirmed'),
  cancelled('cancelled'),
  failed('failed'),
  restoredReview('restored_review'),
  unknown('unknown');

  const ScannerTerminationReason(this.wireName);
  final String wireName;

  static ScannerTerminationReason? tryWire(Object? value) {
    for (final reason in values) {
      if (reason.wireName == value) return reason;
    }
    return null;
  }
}

/// canonical 학생 · 옷 ref(schema `last_student_id` pattern, 예 `mika` · `mika#2`).
final _scannerStudentRef = RegExp(r'^[a-z0-9_]+(?:#[1-9][0-9]*)?$');

/// 학생 스캔 끝 기록(`termination`, version 1). 백엔드 세션만 만든다 — 클라이언트는 보내지 않는다.
///
/// [lastStudentIndex]는 1부터 센 **방문 순번**이다(카탈로그 순번 아님). 읽지 못한 화면에서 실패하면 [lastStudentId] ·
/// [lastStudentIndex]가 null이다. `completed`만으로는 전체 스캔을 뜻하지 않는다 — [coverageComplete]가 true일 때만이다.
@immutable
class ScannerStudentTermination {
  const ScannerStudentTermination({
    required this.reason,
    required this.lastStudentId,
    required this.lastStudentIndex,
    required this.processedStudents,
    required this.collectedCandidates,
    required this.totalStudents,
    required this.coverageComplete,
  });

  final ScannerTerminationReason reason;
  final String? lastStudentId;
  final int? lastStudentIndex;
  final int processedStudents;
  final int collectedCandidates;

  /// 전체 학생 수(가상 튜토리얼처럼 아는 경우만, 실제 게임은 null).
  final int? totalStudents;

  /// true = 전체를 다 돌았다, false = 일찍 멈췄다, null = 해당 없음(한 명 · 복원 검토).
  final bool? coverageComplete;

  static const wireKeys = {
    'version',
    'reason',
    'last_student_id',
    'last_student_index',
    'processed_students',
    'collected_candidates',
    'total_students',
    'coverage_complete',
  };

  factory ScannerStudentTermination.fromWire(Object? value) {
    if (value is! Map ||
        value.length != wireKeys.length ||
        !value.keys.toSet().containsAll(wireKeys) ||
        value['version'] != 1 ||
        value['version'] is! int) {
      throw FormatException('Invalid scanner termination: $value');
    }
    final reason = ScannerTerminationReason.tryWire(value['reason']);
    final id = value['last_student_id'];
    final index = value['last_student_index'];
    final processed = value['processed_students'];
    final collected = value['collected_candidates'];
    final total = value['total_students'];
    final coverage = value['coverage_complete'];
    if (reason == null ||
        (id != null && (id is! String || !_scannerStudentRef.hasMatch(id))) ||
        (index != null && (index is! int || index < 1)) ||
        processed is! int ||
        processed < 0 ||
        collected is! int ||
        collected < 0 ||
        (total != null && (total is! int || total < 0)) ||
        (coverage != null && coverage is! bool)) {
      throw FormatException('Invalid scanner termination fields: $value');
    }
    // schema allOf: 끝 까닭과 coverage의 짝.
    final coverageValid = switch (reason) {
      ScannerTerminationReason.fullComplete => coverage == true,
      ScannerTerminationReason.singleComplete ||
      ScannerTerminationReason.restoredReview => coverage == null,
      ScannerTerminationReason.unknown => coverage != true,
      _ => coverage == false,
    };
    if (!coverageValid) {
      throw FormatException('Invalid scanner termination coverage: $value');
    }
    return ScannerStudentTermination(
      reason: reason,
      lastStudentId: id as String?,
      lastStudentIndex: index as int?,
      processedStudents: processed,
      collectedCandidates: collected,
      totalStudents: total as int?,
      coverageComplete: coverage as bool?,
    );
  }

  /// 꼴이 맞으면 읽기 모델, 없거나 틀리면 null.
  static ScannerStudentTermination? tryParse(Object? value) {
    if (value == null) return null;
    try {
      return ScannerStudentTermination.fromWire(value);
    } on FormatException {
      return null;
    }
  }
}

/// `termination` 모양이 schema에 맞는가.
bool isValidScannerTerminationWire(Object? value) =>
    value != null && ScannerStudentTermination.tryParse(value) != null;

/// X2AD: 입력이 멈춘 동작(schema `inputFailure.action`).
enum ScannerInputFailureAction {
  click('click'),
  key('key'),
  scroll('scroll'),
  drag('drag');

  const ScannerInputFailureAction(this.wireName);
  final String wireName;
}

/// X2AD: 입력을 막은 검사(schema `inputFailure.stage`) — 다른 창이 앞에 옴 · 다른 창이 가림 · 클릭 위치가 화면 밖.
enum ScannerInputFailureStage {
  focus('focus'),
  occlusion('occlusion'),
  geometry('geometry');

  const ScannerInputFailureStage(this.wireName);
  final String wireName;
}

/// X2AD: 백엔드가 줄인 창 종류(schema `inputFailure` class enum). 원래 class 이름은 받지 않는다.
enum ScannerWindowClass {
  unity('unity'),
  dialog('dialog'),
  chromium('chromium'),
  appFrame('app_frame'),
  shell('shell'),
  other('other'),
  unknown('unknown'),

  /// CP1b(C안 wire v1 §5): 검증된 플래너 창. `input_failure` version 2(opt-in 세션)에만 온다 — version 1이면 거부.
  planner('planner');

  const ScannerWindowClass(this.wireName);
  final String wireName;
}

T _inputFailureEnum<T extends Enum>(
  List<T> values,
  String Function(T) wireName,
  Object? value,
) {
  for (final item in values) {
    if (wireName(item) == value) return item;
  }
  throw FormatException('Invalid scanner input failure enum: $value');
}

/// 창 class. `planner`는 version 2에서만 받는다.
ScannerWindowClass _inputFailureClass(
  Object? value, {
  required bool allowPlanner,
}) {
  final windowClass = _inputFailureEnum(
    ScannerWindowClass.values,
    (item) => item.wireName,
    value,
  );
  if (windowClass == ScannerWindowClass.planner && !allowPlanner) {
    throw const FormatException(
      'Scanner input failure v1 has no planner class',
    );
  }
  return windowClass;
}

/// X2AD: 입력 실패 때 앞 창(`foreground`) · 대상 위치 창(`hit`)과 게임 창의 관계. 플래그 null은 '모름'이다(false 아님).
@immutable
class ScannerInputFailureWindow {
  const ScannerInputFailureWindow({
    required this.sameProcess,
    required this.sameRoot,
    required this.windowClass,
  });

  final bool? sameProcess;
  final bool? sameRoot;
  final ScannerWindowClass windowClass;

  static const wireKeys = {'same_process', 'same_root', 'window_class'};

  /// null은 null(관측 없음), 객체는 정확히 3키. 모르는 키 · 모르는 class · bool 아닌 플래그는 [FormatException].
  /// [allowPlanner]가 아니면(version 1) `planner`도 거부한다.
  static ScannerInputFailureWindow? fromWire(
    Object? value, {
    bool allowPlanner = false,
  }) {
    if (value == null) return null;
    if (value is! Map ||
        value.length != wireKeys.length ||
        !value.keys.toSet().containsAll(wireKeys)) {
      throw FormatException('Invalid scanner input failure window: $value');
    }
    final sameProcess = value['same_process'];
    final sameRoot = value['same_root'];
    if ((sameProcess != null && sameProcess is! bool) ||
        (sameRoot != null && sameRoot is! bool)) {
      throw FormatException('Invalid scanner input failure flags: $value');
    }
    return ScannerInputFailureWindow(
      sameProcess: sameProcess as bool?,
      sameRoot: sameRoot as bool?,
      windowClass: _inputFailureClass(
        value['window_class'],
        allowPlanner: allowPlanner,
      ),
    );
  }
}

/// X2AD: 입력이 멈춘 순간의 관측(`input_failure`, version 1 — contracts/scanner-diagnostics-v1 "Input failure
/// observation"). 백엔드 세션만 만든다 — 클라이언트는 보내지 않는다. 없으면 '관측 없음'이지 '정상'이 아니다.
/// CP1b: opt-in 세션은 version 2(같은 6필드, class에 `planner` 추가)를 쓴다. version 1에 planner면 거부한다.
@immutable
class ScannerInputFailure {
  const ScannerInputFailure({
    this.version = 1,
    required this.action,
    required this.stage,
    required this.targetClass,
    required this.foreground,
    required this.hit,
  });

  /// 1 또는 2.
  final int version;
  final ScannerInputFailureAction action;
  final ScannerInputFailureStage stage;
  final ScannerWindowClass targetClass;
  final ScannerInputFailureWindow? foreground;
  final ScannerInputFailureWindow? hit;

  static const wireKeys = {
    'version',
    'action',
    'stage',
    'target_class',
    'foreground',
    'hit',
  };

  factory ScannerInputFailure.fromWire(Object? value) {
    if (value is! Map ||
        value.length != wireKeys.length ||
        !value.keys.toSet().containsAll(wireKeys) ||
        value['version'] is! int ||
        (value['version'] != 1 && value['version'] != 2)) {
      throw FormatException('Invalid scanner input failure: $value');
    }
    final version = value['version'] as int;
    final allowPlanner = version == 2;
    return ScannerInputFailure(
      version: version,
      action: _inputFailureEnum(
        ScannerInputFailureAction.values,
        (item) => item.wireName,
        value['action'],
      ),
      stage: _inputFailureEnum(
        ScannerInputFailureStage.values,
        (item) => item.wireName,
        value['stage'],
      ),
      targetClass: _inputFailureClass(
        value['target_class'],
        allowPlanner: allowPlanner,
      ),
      foreground: ScannerInputFailureWindow.fromWire(
        value['foreground'],
        allowPlanner: allowPlanner,
      ),
      hit: ScannerInputFailureWindow.fromWire(
        value['hit'],
        allowPlanner: allowPlanner,
      ),
    );
  }

  /// 꼴이 맞으면 읽기 모델, 없거나 틀리면 null.
  static ScannerInputFailure? tryParse(Object? value) {
    if (value == null) return null;
    try {
      return ScannerInputFailure.fromWire(value);
    } on FormatException {
      return null;
    }
  }
}

// ---- DG1 R3/R4 typed 인식 진단 v1(contracts/recognition-diagnostics-v1, schema `recognitionObservations` ·
// `recognitionFailure`). `scannerDiagnostics`의 선택 키로 report.summary(include_diagnostics) · report.export
// (context.scanner_diagnostics) 응답에만 온다. 닫힌 객체다 — 모르는 키 · enum · 범위 밖 수 · NaN · bool을 int로 보내기 ·
// 중복 시도 · ROI 이름 · crop 상태 모순 · generation 불일치는 전부 [FormatException]. 숫자는 관측 후보이지 정답이 아니다 — 앱
// 어디에도 확정값으로 쓰지 않는다. 클라이언트는 신고 요청 context에 이 두 필드를 되돌려 보내지 않는다. ----

/// 시도 · 실패 단계(schema `stage`).
enum ScannerRecognitionStage {
  capture('capture'),
  identity('identity'),
  basic('basic'),
  weaponState('weapon_state'),
  weaponDetail('weapon_detail'),
  equipment('equipment'),
  forms('forms'),
  navigation('navigation'),
  assemble('assemble');

  const ScannerRecognitionStage(this.wireName);
  final String wireName;
}

/// 실패 예외 종류(schema `recognitionFailure.error_kind`). 모르는 종류는 백엔드가 `unknown`으로 줄인다.
enum ScannerRecognitionErrorKind {
  io('io'),
  value('value'),
  type('type'),
  key('key'),
  capture('capture'),
  input('input'),
  unknown('unknown');

  const ScannerRecognitionErrorKind(this.wireName);
  final String wireName;
}

/// 실패 오류 코드 허용 목록(schema `recognitionFailure.error_code`).
enum ScannerRecognitionErrorCode {
  matcherFailed('matcher_failed'),
  identityUnconfirmed('identity_unconfirmed'),
  captureFailed('capture_failed'),
  captureTimeout('capture_timeout'),
  inputFocusChanged('input_focus_changed'),
  inputUnavailable('input_unavailable'),
  userInputDetected('user_input_detected'),
  panelWrongStart('panel_wrong_start'),
  panelOpenFailed('panel_open_failed'),
  panelUnconfirmed('panel_unconfirmed'),
  panelReadFailed('panel_read_failed'),
  navigationLimit('navigation_limit'),
  navigationUnconfirmed('navigation_unconfirmed'),
  cancelled('cancelled'),
  unknown('unknown'),

  /// SF2: 패널을 닫고 기본 화면으로 돌아가지 못함(원인은 [ScannerRecognitionFailure.recovery]).
  panelRestoreFailed('panel_restore_failed');

  const ScannerRecognitionErrorCode(this.wireName);
  final String wireName;
}

/// SF2: 복구 원인 종류(schema `recognitionFailure.recovery.causes[].kind`). `io` · `value` · `type` · `key`는 백엔드 예외
/// 분류 이름표일 뿐이다 — 프론트는 이것으로 분기하지 않는다(CF 07:41 조건 3).
enum ScannerRecognitionRecoveryKind {
  scanner('scanner'),
  control('control'),
  io('io'),
  value('value'),
  type('type'),
  key('key'),
  unknown('unknown');

  const ScannerRecognitionRecoveryKind(this.wireName);
  final String wireName;
}

/// SF2: 복구 원인 코드 닫힌 목록(schema `recognitionFailure.recovery.causes[].code`, 순서 · 이름 그대로).
/// [ScannerRecognitionErrorCode]보다 넓어서 따로 둔다.
enum ScannerRecognitionRecoveryCode {
  matcherFailed('matcher_failed'),
  identityUnconfirmed('identity_unconfirmed'),
  captureFailed('capture_failed'),
  captureTimeout('capture_timeout'),
  inputFocusChanged('input_focus_changed'),
  inputUnavailable('input_unavailable'),
  userInputDetected('user_input_detected'),
  panelWrongStart('panel_wrong_start'),
  panelOpenFailed('panel_open_failed'),
  panelUnconfirmed('panel_unconfirmed'),
  panelReadFailed('panel_read_failed'),
  navigationLimit('navigation_limit'),
  navigationUnconfirmed('navigation_unconfirmed'),
  cancelled('cancelled'),
  unknown('unknown'),
  panelRestoreFailed('panel_restore_failed'),
  panelStudentChanged('panel_student_changed'),
  panelTargetChanged('panel_target_changed'),
  panelTimeout('panel_timeout'),
  panelActive('panel_active'),
  panelNotActive('panel_not_active'),
  inputGeometryChanged('input_geometry_changed'),
  inputSectionUnavailable('input_section_unavailable'),
  inputReleaseFailed('input_release_failed'),
  inputFailed('input_failed'),
  sectionStopped('section_stopped'),
  captureAuthorityNeeded('capture_authority_needed');

  const ScannerRecognitionRecoveryCode(this.wireName);
  final String wireName;

  /// `control` 종류만 쓰는 코드(schema `oneOf` — `scanner`는 이 둘을 못 쓴다).
  bool get isControl =>
      this == sectionStopped || this == captureAuthorityNeeded;
}

/// 등록된 진단 ROI 이름(schema `rois[].name`, v1 등록 영역 11개).
enum ScannerRecognitionRoiName {
  identityIllustration('identity_illustration'),
  weaponState('weapon_state'),
  weaponStar('weapon_star'),
  weaponLevel('weapon_level'),
  bondHeart('bond_heart'),
  bond11('bond_1_1'),
  bond21('bond_2_1'),
  bond22('bond_2_2'),
  bond31('bond_3_1'),
  bond32('bond_3_2'),
  bond33('bond_3_3');

  const ScannerRecognitionRoiName(this.wireName);
  final String wireName;
}

/// 진단 ROI 이미지가 없는 까닭(schema `rois[].unavailable_reason`).
enum ScannerRecognitionRoiReason {
  notCaptured('not_captured'),
  notSupported('not_supported'),
  consentOff('consent_off'),
  limitExceeded('limit_exceeded'),
  unsafeRegion('unsafe_region'),
  expired('expired');

  const ScannerRecognitionRoiReason(this.wireName);
  final String wireName;
}

/// 관측 시도 상한(schema `attempts.maxItems`) — 넘으면 백엔드가 오래된 시도부터 지운다(`discarded_count`).
const scannerRecognitionMaxAttempts = 32;

/// ROI PNG 한 장 상한(schema `rois[].bytes.maximum` · `size` 512px).
const scannerRecognitionRoiMaxBytes = 524288;
const scannerRecognitionRoiMaxSide = 512;

const _recognitionStatuses = {
  'ok',
  'inferred',
  'uncertain',
  'region_missing',
  'skipped',
  'partial',
  'unknown',
};
const _recognitionSources = {
  'student_star_gate',
  'basic_weapon_state_template',
  'basic_weapon_lock_template',
  'weapon_unlock_pending',
  'basic_weapon_star_slots',
  'weapon_menu_star_template',
  'weapon_menu_level_template',
  'panel_value_conflict',
  'relationship_rank_studio_position_bank',
  'relationship_rank_digit_glyph',
  'relationship_rank_whole_bank',
  'relationship_rank_glyph',
  'numeric_reader_conflict',
  'independent_numeric_conflict',
  'relationship_rank_studio_position_bank_user_confirmed',
  'relationship_rank_studio_position_bank_session_calibrated',
  'unknown',
};
final _recognitionSha256 = RegExp(r'^[0-9a-f]{64}$');

Never _invalidRecognition(String what) =>
    throw FormatException('Invalid recognition diagnostic: $what');

/// 정확히 [keys]를 가진 객체(모르는 키 · 빠진 키 거부).
Map<Object?, Object?> _recognitionObject(
  Object? value,
  Set<String> keys,
  String what,
) {
  if (value is! Map ||
      value.length != keys.length ||
      !value.keys.toSet().containsAll(keys)) {
    _invalidRecognition(what);
  }
  return value;
}

/// [low]~[high] 정수. bool · double(1.0 포함)은 거부한다.
int _recognitionInt(Object? value, int low, int high, String what) =>
    value is int && value >= low && value <= high
    ? value
    : _invalidRecognition(what);

int? _recognitionNullableInt(Object? value, int low, int high, String what) =>
    value == null ? null : _recognitionInt(value, low, high, what);

/// 0..1 유한 점수. bool · NaN · 무한은 거부한다.
double _recognitionScore(Object? value, String what) =>
    value is num && value.isFinite && value >= 0 && value <= 1
    ? value.toDouble()
    : _invalidRecognition(what);

double? _recognitionNullableScore(Object? value, String what) =>
    value == null ? null : _recognitionScore(value, what);

bool _recognitionBool(Object? value, String what) =>
    value is bool ? value : _invalidRecognition(what);

/// schema enum 문자열 하나(목록 밖이면 거부).
String _recognitionWord(Object? value, Set<String> allowed, String what) =>
    value is String && allowed.contains(value)
    ? value
    : _invalidRecognition(what);

T _recognitionEnum<T extends Enum>(
  List<T> values,
  String Function(T) wireName,
  Object? value,
  String what,
) {
  for (final item in values) {
    if (wireName(item) == value) return item;
  }
  _invalidRecognition(what);
}

List<Object?> _recognitionList(Object? value, int max, String what) =>
    value is List && value.length <= max ? value : _invalidRecognition(what);

/// canonical 학생 · 옷 ref 꼴(128자 이하). 소속 검사는 백엔드 student_meta 몫이다(DG1 사용자 결정 3).
String? _recognitionStudentRef(Object? value, String what) {
  if (value == null) return null;
  if (value is String &&
      value.length <= 128 &&
      _scannerStudentRef.hasMatch(value)) {
    return value;
  }
  _invalidRecognition(what);
}

/// 크기 두 정수(schema `minItems`·`maxItems` 2).
(int, int)? _recognitionExtent(Object? value, int high, String what) {
  if (value == null) return null;
  final list = _recognitionList(value, 2, what);
  if (list.length != 2) _invalidRecognition(what);
  return (
    _recognitionInt(list[0], 1, high, what),
    _recognitionInt(list[1], 1, high, what),
  );
}

/// 확인한 객체를 바꿀 수 없는 깊은 사본으로(관측 기록 그대로 보관 — 확정값으로 쓰지 않는다).
Object? _recognitionFrozen(Object? value) => switch (value) {
  final Map map => Map<String, Object?>.unmodifiable({
    for (final entry in map.entries)
      entry.key as String: _recognitionFrozen(entry.value),
  }),
  final List list => List<Object?>.unmodifiable(list.map(_recognitionFrozen)),
  _ => value,
};

/// schema `READ`(value · status · source · confidence).
void _recognitionRead(Object? value, String what) {
  final read = _recognitionObject(value, const {
    'value',
    'status',
    'source',
    'confidence',
  }, what);
  _recognitionNullableInt(read['value'], 0, 100, what);
  _recognitionWord(read['status'], _recognitionStatuses, what);
  _recognitionWord(read['source'], _recognitionSources, what);
  _recognitionNullableScore(read['confidence'], what);
}

Map<String, Object?>? _recognitionIdentity(Object? value) {
  if (value == null) return null;
  const what = 'identity';
  final identity = _recognitionObject(value, const {
    'candidates',
    'score',
    'margin',
    'source',
    'scope',
    'basic_verified',
  }, what);
  for (final candidate in _recognitionList(identity['candidates'], 2, what)) {
    final row = _recognitionObject(candidate, const {
      'student_id',
      'score',
    }, what);
    _recognitionStudentRef(row['student_id'], what);
    _recognitionNullableScore(row['score'], what);
  }
  _recognitionNullableScore(identity['score'], what);
  _recognitionNullableScore(identity['margin'], what);
  _recognitionWord(identity['source'], const {
    'student_texture_template',
    'student_texture_attribute_form',
    'unknown',
  }, what);
  _recognitionWord(identity['scope'], const {'full', 'conditional'}, what);
  _recognitionBool(identity['basic_verified'], what);
  return _recognitionFrozen(identity) as Map<String, Object?>;
}

/// WPD1: 무기 상세 진단 `weapon.panel_trace`(version 1)의 닫힌 키 · 값 목록과 상한. schema
/// `recognitionObservations.attempts[].weapon.panel_trace` 순서 · 이름 그대로다. 검사는 [_recognitionWeapon]이 하고, 받은
/// 값은 다른 관측 기록처럼 얼린 wire 꼴로만 둔다(DTO · 화면 표시 없음). `error`는 SF2 [ScannerRecognitionRecoveryCause]
/// 목록 · 쌍 규칙을 그대로 쓴다.
abstract final class ScannerWeaponPanelTrace {
  /// `weapon`의 선택 키(schema 비필수 키). 없으면 예전 신고 · 상세 작업 없음이고, 있으면 null이 아니라 객체여야 한다.
  static const weaponOptionalKeys = {'panel_trace'};

  static const wireKeys = {'version', 'events', 'truncated'};

  static const eventKeys = {
    'phase',
    'stage',
    'outcome',
    'methods',
    'state',
    'scores',
    'thresholds',
    'error',
    'foreground',
    'elapsed_ms',
  };

  static const phases = {'open', 'read', 'restore'};

  static const stages = {
    'transaction',
    'open_input',
    'capture',
    'menu_check',
    'detail_read',
    'restore_input',
  };

  static const outcomes = {'returned', 'raised'};

  /// 시도한 native 입력 경로(전달 · 화면 확인이 아니다).
  static const methods = {'send_input', 'post_message'};

  /// `state`의 null 아닌 값.
  static const states = {
    'basic',
    'level',
    'star',
    'weapon',
    'equipment',
    'skill',
    'stat',
    'unknown',
  };

  static const scoreKeys = {
    'basic',
    'level',
    'star',
    'weapon',
    'equipment',
    'skill',
    'stat',
  };

  /// 점이 든 키 이름 그대로다.
  static const thresholdKeys = {
    'tab.correlation_floor',
    'title.score',
    'title.margin',
    'title.ambiguous',
    'tab.score',
  };

  /// `foreground`의 null 아닌 값.
  static const foregrounds = {'planner', 'game', 'other', 'none'};

  static const maxEvents = 64;
  static const maxMethods = 2;
  static const maxElapsedMs = 600000;

  /// 점수 하한(제목 점수는 음수일 수 있다 — 0으로 자르지 않는다). 상한은 둘 다 1.
  static const scoreLow = -1.0;
  static const thresholdLow = 0.0;
}

Map<String, Object?>? _recognitionWeapon(Object? value) {
  if (value == null) return null;
  const what = 'weapon';
  const keys = {
    'student_star',
    'state',
    'status',
    'source',
    'confidence',
    'slots',
    'detail_needed',
    'detail_opened',
    'detail_attempts',
    'detail_result',
    'restore',
    'level',
    'star',
  };
  // WPD1: 13키 그대로이거나 13키 + 선택 키 `panel_trace`만 받는다.
  final hasTrace = value is Map && value.containsKey('panel_trace');
  final weapon = _recognitionObject(
    value,
    hasTrace ? {...keys, ...ScannerWeaponPanelTrace.weaponOptionalKeys} : keys,
    what,
  );
  _recognitionNullableInt(weapon['student_star'], 1, 5, what);
  if (weapon['state'] != null) {
    _recognitionWord(weapon['state'], const {
      'weapon_equipped',
      'weapon_unlocked_not_equipped',
      'no_weapon_system',
      'weapon_locked',
    }, what);
  }
  _recognitionWord(weapon['status'], _recognitionStatuses, what);
  _recognitionWord(weapon['source'], _recognitionSources, what);
  _recognitionNullableScore(weapon['confidence'], what);
  for (final slot in _recognitionList(weapon['slots'], 4, what)) {
    final row = _recognitionObject(slot, const {
      'occupancy',
      'similarity',
    }, what);
    _recognitionScore(row['occupancy'], what);
    _recognitionScore(row['similarity'], what);
  }
  _recognitionBool(weapon['detail_needed'], what);
  _recognitionBool(weapon['detail_opened'], what);
  _recognitionInt(weapon['detail_attempts'], 0, 3, what);
  _recognitionWord(weapon['detail_result'], const {
    'not_needed',
    'not_supported',
    'pending',
    'confirmed',
    'unresolved',
    'failed',
  }, what);
  _recognitionWord(weapon['restore'], const {
    'not_attempted',
    'basic',
    'failed',
    'unknown',
  }, what);
  for (final key in const ['level', 'star']) {
    if (weapon[key] != null) _recognitionRead(weapon[key], what);
  }
  if (hasTrace) _recognitionPanelTrace(weapon['panel_trace']);
  return _recognitionFrozen(weapon) as Map<String, Object?>;
}

/// WPD1: `weapon.panel_trace` 검사(schema 그대로 — null · 모르는 키 · 빠진 키 · 범위 밖은 거부).
void _recognitionPanelTrace(Object? value) {
  const what = 'weapon panel_trace';
  final trace = _recognitionObject(
    value,
    ScannerWeaponPanelTrace.wireKeys,
    what,
  );
  _recognitionInt(trace['version'], 1, 1, what);
  for (final event in _recognitionList(
    trace['events'],
    ScannerWeaponPanelTrace.maxEvents,
    what,
  )) {
    _recognitionPanelEvent(event);
  }
  _recognitionBool(trace['truncated'], what);
}

/// panel_trace event 하나(닫힌 10키, 모두 필수).
void _recognitionPanelEvent(Object? value) {
  const what = 'weapon panel_trace event';
  final event = _recognitionObject(
    value,
    ScannerWeaponPanelTrace.eventKeys,
    what,
  );
  _recognitionWord(event['phase'], ScannerWeaponPanelTrace.phases, what);
  _recognitionWord(event['stage'], ScannerWeaponPanelTrace.stages, what);
  _recognitionWord(event['outcome'], ScannerWeaponPanelTrace.outcomes, what);
  final methods = _recognitionList(
    event['methods'],
    ScannerWeaponPanelTrace.maxMethods,
    what,
  );
  for (final method in methods) {
    _recognitionWord(method, ScannerWeaponPanelTrace.methods, what);
  }
  if (methods.toSet().length != methods.length) _invalidRecognition(what);
  if (event['state'] != null) {
    _recognitionWord(event['state'], ScannerWeaponPanelTrace.states, what);
  }
  _recognitionPanelNumbers(
    event['scores'],
    ScannerWeaponPanelTrace.scoreKeys,
    ScannerWeaponPanelTrace.scoreLow,
    what,
  );
  _recognitionPanelNumbers(
    event['thresholds'],
    ScannerWeaponPanelTrace.thresholdKeys,
    ScannerWeaponPanelTrace.thresholdLow,
    what,
  );
  // SF2 원인 `{kind, code}`와 쌍 규칙을 그대로 쓴다.
  if (event['error'] != null) {
    ScannerRecognitionRecoveryCause.fromWire(event['error']);
  }
  if (event['foreground'] != null) {
    _recognitionWord(
      event['foreground'],
      ScannerWeaponPanelTrace.foregrounds,
      what,
    );
  }
  _recognitionInt(
    event['elapsed_ms'],
    0,
    ScannerWeaponPanelTrace.maxElapsedMs,
    what,
  );
}

/// null 또는 닫힌 [keys] 객체. 값은 null 또는 [low]..1 유한 수(bool · NaN · 무한 거부, 값을 자르지 않는다).
void _recognitionPanelNumbers(
  Object? value,
  Set<String> keys,
  double low,
  String what,
) {
  if (value == null) return;
  final row = _recognitionObject(value, keys, what);
  for (final key in keys) {
    final number = row[key];
    if (number == null) continue;
    if (number is! num || !number.isFinite || number < low || number > 1) {
      _invalidRecognition(what);
    }
  }
}

Map<String, Object?>? _recognitionBond(Object? value) {
  if (value == null) return null;
  const what = 'bond';
  final bond = _recognitionObject(value, const {
    'layouts',
    'heart_ratio',
    'independent_rank',
    'conflict',
    'result',
  }, what);
  for (final layout in _recognitionList(bond['layouts'], 3, what)) {
    final row = _recognitionObject(layout, const {
      'layout',
      'digits',
      'rank',
      'score',
      'margin',
      'sample_kind',
      'bundled_conflict',
    }, what);
    _recognitionInt(row['layout'], 1, 3, what);
    for (final digit in _recognitionList(row['digits'], 3, what)) {
      final cell = _recognitionObject(digit, const {
        'value',
        'score',
        'margin',
      }, what);
      _recognitionNullableInt(cell['value'], 0, 9, what);
      _recognitionNullableScore(cell['score'], what);
      _recognitionNullableScore(cell['margin'], what);
    }
    _recognitionNullableInt(row['rank'], 1, 100, what);
    _recognitionNullableScore(row['score'], what);
    _recognitionNullableScore(row['margin'], what);
    _recognitionWord(row['sample_kind'], const {
      'bundled',
      'user_confirmed',
      'session_calibrated',
    }, what);
    _recognitionBool(row['bundled_conflict'], what);
  }
  _recognitionNullableScore(bond['heart_ratio'], what);
  _recognitionNullableInt(bond['independent_rank'], 1, 100, what);
  _recognitionBool(bond['conflict'], what);
  _recognitionRead(bond['result'], what);
  return _recognitionFrozen(bond) as Map<String, Object?>;
}

/// 진단 ROI 한 칸의 상태. [cropAvailable]이면 크기 · bytes · SHA-256이 모두 있고 [unavailableReason]이 null, 아니면
/// 까닭이 있고 크기 · bytes · SHA-256이 null이다(모순이면 거부). 이미지 bytes 자체는 신고 ZIP에만 있다.
@immutable
class ScannerRecognitionRoi {
  const ScannerRecognitionRoi({
    required this.name,
    required this.cropAvailable,
    required this.unavailableReason,
    required this.sourceSize,
    required this.size,
    required this.bytes,
    required this.sha256,
  });

  final ScannerRecognitionRoiName name;
  final bool cropAvailable;
  final ScannerRecognitionRoiReason? unavailableReason;

  /// 잘라 낸 원본 화면 크기(전체 화면 이미지가 아니라 크기 수만).
  final (int, int)? sourceSize;
  final (int, int)? size;
  final int? bytes;
  final String? sha256;

  static const wireKeys = {
    'name',
    'spec_version',
    'crop_available',
    'unavailable_reason',
    'source_size',
    'size',
    'bytes',
    'sha256',
  };

  factory ScannerRecognitionRoi.fromWire(Object? value) {
    const what = 'roi';
    final roi = _recognitionObject(value, wireKeys, what);
    if (roi['spec_version'] is! int || roi['spec_version'] != 1) {
      _invalidRecognition(what);
    }
    final available = _recognitionBool(roi['crop_available'], what);
    final reason = roi['unavailable_reason'] == null
        ? null
        : _recognitionEnum(
            ScannerRecognitionRoiReason.values,
            (item) => item.wireName,
            roi['unavailable_reason'],
            what,
          );
    final digest = roi['sha256'];
    if (digest != null &&
        (digest is! String || !_recognitionSha256.hasMatch(digest))) {
      _invalidRecognition(what);
    }
    final sourceSize = _recognitionExtent(roi['source_size'], 16384, what);
    final size = _recognitionExtent(
      roi['size'],
      scannerRecognitionRoiMaxSide,
      what,
    );
    final bytes = _recognitionNullableInt(
      roi['bytes'],
      1,
      scannerRecognitionRoiMaxBytes,
      what,
    );
    // crop 상태 짝(백엔드 recognition_diagnostics.validate와 같은 규칙).
    final consistent = available
        ? reason == null &&
              sourceSize != null &&
              size != null &&
              bytes != null &&
              digest != null
        : reason != null && size == null && bytes == null && digest == null;
    if (!consistent) _invalidRecognition('roi crop state');
    return ScannerRecognitionRoi(
      name: _recognitionEnum(
        ScannerRecognitionRoiName.values,
        (item) => item.wireName,
        roi['name'],
        what,
      ),
      cropAvailable: available,
      unavailableReason: reason,
      sourceSize: sourceSize,
      size: size,
      bytes: bytes,
      sha256: digest as String?,
    );
  }
}

/// 기본 정보 화면 한 번의 시도(같은 학생을 다시 방문해도 따로 센다 — 명단 수가 아니다). [visitIndex]는 1부터 센 시도
/// 순번, [completedVisits]는 이 시도 전에 끝난 수(항상 [visitIndex]보다 작다), [attempt]는 같은 화면의 캡처 재시도
/// 1..3이다. [studentId]는 확정된 canonical ref 또는 null(앞 학생 ID로 채우지 않는다). [identity] · [weapon] · [bond]는
/// 확인을 마친 관측 기록 그대로(바꿀 수 없는 wire 꼴)이며 관측 후보다 — 정답 · 확정값으로 쓰지 않는다.
@immutable
class ScannerRecognitionAttempt {
  ScannerRecognitionAttempt._({
    required this.generation,
    required this.visitIndex,
    required this.completedVisits,
    required this.stage,
    required this.attempt,
    required this.studentId,
    required this.identity,
    required this.weapon,
    required this.bond,
    required List<ScannerRecognitionRoi> rois,
  }) : rois = List.unmodifiable(rois);

  final int generation;
  final int visitIndex;
  final int completedVisits;
  final ScannerRecognitionStage stage;
  final int attempt;
  final String? studentId;
  final Map<String, Object?>? identity;
  final Map<String, Object?>? weapon;
  final Map<String, Object?>? bond;
  final List<ScannerRecognitionRoi> rois;

  static const wireKeys = {
    'version',
    'generation',
    'visit_index',
    'completed_visits',
    'stage',
    'attempt',
    'student_id',
    'identity',
    'weapon',
    'bond',
    'rois',
  };

  factory ScannerRecognitionAttempt.fromWire(Object? value) {
    const what = 'attempt';
    final row = _recognitionObject(value, wireKeys, what);
    if (row['version'] is! int || row['version'] != 1) {
      _invalidRecognition(what);
    }
    final visitIndex = _recognitionInt(row['visit_index'], 1, 1500, what);
    final completed = _recognitionInt(row['completed_visits'], 0, 1500, what);
    if (completed >= visitIndex) _invalidRecognition('attempt visits');
    final rois = [
      for (final roi in _recognitionList(
        row['rois'],
        ScannerRecognitionRoiName.values.length,
        what,
      ))
        ScannerRecognitionRoi.fromWire(roi),
    ];
    if (rois.map((roi) => roi.name).toSet().length != rois.length) {
      _invalidRecognition('duplicate roi name');
    }
    return ScannerRecognitionAttempt._(
      generation: _recognitionInt(row['generation'], 1, 2147483647, what),
      visitIndex: visitIndex,
      completedVisits: completed,
      stage: _recognitionEnum(
        ScannerRecognitionStage.values,
        (item) => item.wireName,
        row['stage'],
        what,
      ),
      attempt: _recognitionInt(row['attempt'], 1, 3, what),
      studentId: _recognitionStudentRef(row['student_id'], what),
      identity: _recognitionIdentity(row['identity']),
      weapon: _recognitionWeapon(row['weapon']),
      bond: _recognitionBond(row['bond']),
      rois: rois,
    );
  }
}

/// `recognition_observations`(version 1): 최근 [scannerRecognitionMaxAttempts]번 시도까지, 넘은 오래된 시도는
/// [discardedCount]로만 남는다. 모든 시도의 generation은 [generation]과 같다.
@immutable
class ScannerRecognitionObservations {
  ScannerRecognitionObservations._({
    required this.generation,
    required this.discardedCount,
    required List<ScannerRecognitionAttempt> attempts,
  }) : attempts = List.unmodifiable(attempts);

  final int generation;
  final int discardedCount;
  final List<ScannerRecognitionAttempt> attempts;

  static const wireKeys = {
    'version',
    'generation',
    'discarded_count',
    'attempts',
  };

  /// 이미지가 있는(신고 ZIP에 PNG로 들어간) ROI 수. summary는 동의를 모르므로 언제나 0이다.
  int get includedImages => [
    for (final attempt in attempts)
      for (final roi in attempt.rois)
        if (roi.cropAvailable) roi,
  ].length;

  /// 이미지가 없는 ROI 수를 까닭별로(받은 enum 순서).
  Map<ScannerRecognitionRoiReason, int> get omittedReasons {
    final counts = <ScannerRecognitionRoiReason, int>{};
    for (final attempt in attempts) {
      for (final roi in attempt.rois) {
        final reason = roi.unavailableReason;
        if (reason != null) counts[reason] = (counts[reason] ?? 0) + 1;
      }
    }
    return {
      for (final reason in ScannerRecognitionRoiReason.values)
        reason: ?counts[reason],
    };
  }

  factory ScannerRecognitionObservations.fromWire(Object? value) {
    const what = 'observations';
    final wire = _recognitionObject(value, wireKeys, what);
    if (wire['version'] is! int || wire['version'] != 1) {
      _invalidRecognition(what);
    }
    final generation = _recognitionInt(wire['generation'], 1, 2147483647, what);
    final attempts = [
      for (final row in _recognitionList(
        wire['attempts'],
        scannerRecognitionMaxAttempts,
        what,
      ))
        ScannerRecognitionAttempt.fromWire(row),
    ];
    if (attempts.any((attempt) => attempt.generation != generation)) {
      _invalidRecognition('attempt generation');
    }
    if (attempts.map((attempt) => attempt.visitIndex).toSet().length !=
        attempts.length) {
      _invalidRecognition('duplicate attempt');
    }
    return ScannerRecognitionObservations._(
      generation: generation,
      discardedCount: _recognitionInt(wire['discarded_count'], 0, 1500, what),
      attempts: attempts,
    );
  }
}

/// SF2: 복구 원인 하나(정확히 `{kind, code}` — 원문 메시지 없음). 쌍 규칙은 schema `oneOf` 그대로다: `control`은
/// `section_stopped` · `capture_authority_needed`만, `io` · `value` · `type` · `key` · `unknown`은 `unknown`만, `scanner`는
/// 그 control 코드 2개를 뺀 나머지.
@immutable
class ScannerRecognitionRecoveryCause {
  const ScannerRecognitionRecoveryCause({
    required this.kind,
    required this.code,
  });

  final ScannerRecognitionRecoveryKind kind;
  final ScannerRecognitionRecoveryCode code;

  static const wireKeys = {'kind', 'code'};

  /// [kind]와 [code]가 schema 쌍 규칙에 맞는가.
  static bool isAllowedPair(
    ScannerRecognitionRecoveryKind kind,
    ScannerRecognitionRecoveryCode code,
  ) => switch (kind) {
    ScannerRecognitionRecoveryKind.scanner => !code.isControl,
    ScannerRecognitionRecoveryKind.control => code.isControl,
    _ => code == ScannerRecognitionRecoveryCode.unknown,
  };

  factory ScannerRecognitionRecoveryCause.fromWire(Object? value) {
    const what = 'recovery cause';
    final wire = _recognitionObject(value, wireKeys, what);
    final kind = _recognitionEnum(
      ScannerRecognitionRecoveryKind.values,
      (item) => item.wireName,
      wire['kind'],
      what,
    );
    final code = _recognitionEnum(
      ScannerRecognitionRecoveryCode.values,
      (item) => item.wireName,
      wire['code'],
      what,
    );
    if (!isAllowedPair(kind, code)) _invalidRecognition(what);
    return ScannerRecognitionRecoveryCause(kind: kind, code: code);
  }
}

/// SF2: `recognition_failure.recovery`(version 1) — 바깥 `error_code`가 `panel_open_failed` · `panel_restore_failed`일 때만
/// 올 수 있다. [causes]는 가까운 원인부터 1~4개, [truncated]는 더 긴(또는 순환) 원인 사슬을 잘랐는지다. 신고 패널은 이것을
/// 그리지 않는다(export JSON에만 실림).
@immutable
class ScannerRecognitionRecovery {
  ScannerRecognitionRecovery({
    required List<ScannerRecognitionRecoveryCause> causes,
    required this.truncated,
  }) : causes = List.unmodifiable(causes);

  final List<ScannerRecognitionRecoveryCause> causes;
  final bool truncated;

  static const wireKeys = {'version', 'causes', 'truncated'};

  /// 원인 수 상한(schema `causes.maxItems`).
  static const maxCauses = 4;

  /// recovery를 실을 수 있는 바깥 오류 코드(schema `recognitionFailure.allOf`).
  static const outerErrorCodes = {
    ScannerRecognitionErrorCode.panelOpenFailed,
    ScannerRecognitionErrorCode.panelRestoreFailed,
  };

  factory ScannerRecognitionRecovery.fromWire(Object? value) {
    const what = 'recovery';
    final wire = _recognitionObject(value, wireKeys, what);
    _recognitionInt(wire['version'], 1, 1, what);
    final rows = _recognitionList(wire['causes'], maxCauses, what);
    if (rows.isEmpty) _invalidRecognition(what);
    return ScannerRecognitionRecovery(
      causes: [
        for (final row in rows) ScannerRecognitionRecoveryCause.fromWire(row),
      ],
      truncated: _recognitionBool(wire['truncated'], what),
    );
  }
}

/// `recognition_failure`(version 1): 실패한 단계 · 예외 종류 · 오류 코드만(원문 예외 · 경로 없음). [completedVisits]는
/// 실패 때 실제로 끝난 수다(그 화면을 마친 뒤 다음 단계에서 실패할 수 있어 [visitIndex]와 같을 수 있다). SF2: 선택 키
/// `recovery`를 더 받는다(키 없는 예전 신고는 [recovery] null).
@immutable
class ScannerRecognitionFailure {
  const ScannerRecognitionFailure({
    required this.generation,
    required this.visitIndex,
    required this.completedVisits,
    required this.stage,
    required this.attempt,
    required this.studentId,
    required this.errorKind,
    required this.errorCode,
    this.recovery,
  });

  final int generation;
  final int visitIndex;
  final int completedVisits;
  final ScannerRecognitionStage stage;
  final int attempt;

  /// 그 visit의 마지막 확정 신원(실패 때 지금 게임 화면의 학생이라는 보장은 없다). 확정 전이면 null — 앞 학생 ID로 채우지
  /// 않는다.
  final String? studentId;
  final ScannerRecognitionErrorKind errorKind;
  final ScannerRecognitionErrorCode errorCode;

  /// SF2: 패널 열기 · 복원 실패의 명시적 원인(닫힌 kind · code만). 키가 없으면 null.
  final ScannerRecognitionRecovery? recovery;

  /// SF2: 선택 키(schema `recognitionFailure.properties.recovery`).
  static const optionalWireKeys = {'recovery'};

  static const wireKeys = {
    'version',
    'generation',
    'visit_index',
    'completed_visits',
    'stage',
    'attempt',
    'student_id',
    'error_kind',
    'error_code',
  };

  factory ScannerRecognitionFailure.fromWire(Object? value) {
    const what = 'failure';
    final hasRecovery = value is Map && value.containsKey('recovery');
    final wire = _recognitionObject(
      value,
      hasRecovery ? {...wireKeys, ...optionalWireKeys} : wireKeys,
      what,
    );
    if (wire['version'] is! int || wire['version'] != 1) {
      _invalidRecognition(what);
    }
    final errorCode = _recognitionEnum(
      ScannerRecognitionErrorCode.values,
      (item) => item.wireName,
      wire['error_code'],
      what,
    );
    // schema `allOf`: recovery는 패널 열기 · 복원 실패에만. null은 객체가 아니라 거부한다.
    if (hasRecovery &&
        !ScannerRecognitionRecovery.outerErrorCodes.contains(errorCode)) {
      _invalidRecognition(what);
    }
    return ScannerRecognitionFailure(
      generation: _recognitionInt(wire['generation'], 1, 2147483647, what),
      visitIndex: _recognitionInt(wire['visit_index'], 1, 1500, what),
      completedVisits: _recognitionInt(wire['completed_visits'], 0, 1500, what),
      stage: _recognitionEnum(
        ScannerRecognitionStage.values,
        (item) => item.wireName,
        wire['stage'],
        what,
      ),
      attempt: _recognitionInt(wire['attempt'], 1, 3, what),
      studentId: _recognitionStudentRef(wire['student_id'], what),
      errorKind: _recognitionEnum(
        ScannerRecognitionErrorKind.values,
        (item) => item.wireName,
        wire['error_kind'],
        what,
      ),
      errorCode: errorCode,
      recovery: hasRecovery
          ? ScannerRecognitionRecovery.fromWire(wire['recovery'])
          : null,
    );
  }
}

/// 측정 DPI(schema 48~960 정수). 그 밖은 null — 96으로 채우지 않는다.
int? scannerMeasuredDpi(Object? value) =>
    value is int && value >= 48 && value <= 960 ? value : null;

/// 신고 context의 인식 준비 요약 상태(schema `scannerReadinessDiagnostic.state`).
enum ScannerReadinessDiagnosticState {
  ready('ready'),
  notReady('not_ready'),
  requestFailed('request_failed'),
  unknown('unknown');

  const ScannerReadinessDiagnosticState(this.wireName);
  final String wireName;
}

/// 인식 준비 요약 `error_code` 허용 목록(schema enum, null 제외).
const scannerReadinessDiagnosticErrorCodes = {
  'asset_catalog_failed',
  'asset_manifest_invalid',
  'asset_version_mismatch',
  'backend_disconnected',
  'invalid_response',
  'recognition_assets_missing',
  'request_failed',
  'request_timeout',
  'unknown',
};

/// 목록당 이름 상한(schema `maxItems`).
const scannerReadinessDiagnosticNameLimit = 32;

final _readinessDiagnosticName = RegExp(r'^[^/\\:\x00-\x1f\x7f]+$');

/// 자료 목록 파일 이름 조각 하나가 schema 이름 꼴인가(1~120자, 경로 구분자 · `:` · 제어 문자 없음, `.` · `..` 아님).
bool isValidScannerReadinessDiagnosticName(Object? name) =>
    name is String &&
    name.runes.isNotEmpty &&
    name.runes.length <= 120 &&
    name != '.' &&
    name != '..' &&
    _readinessDiagnosticName.hasMatch(name);

/// 신고 context `scanner_diagnostics.readiness`(그리고 요약 diagnostics의 readiness). ready · not_ready는 센 수와
/// 맞는 ready를, request_failed · unknown은 ready · 수 null과 빈 이름을 갖는다. 이름은 자료 목록이 밝힌 파일 이름 조각만 —
/// 확실하지 않으면 수만 두고 이름은 비운다. 경로 · 원문 오류 글은 담지 않는다.
@immutable
class ScannerReadinessDiagnostic {
  ScannerReadinessDiagnostic._({
    required this.state,
    required this.ready,
    required this.missingCount,
    required this.corruptCount,
    required List<String> missingNames,
    required List<String> corruptNames,
    required this.errorCode,
  }) : missingNames = List.unmodifiable(missingNames),
       corruptNames = List.unmodifiable(corruptNames);

  ScannerReadinessDiagnostic.ready({String? errorCode})
    : this._(
        state: ScannerReadinessDiagnosticState.ready,
        ready: true,
        missingCount: 0,
        corruptCount: 0,
        missingNames: const [],
        corruptNames: const [],
        errorCode: errorCode,
      );

  ScannerReadinessDiagnostic.notReady({
    required int missingCount,
    required int corruptCount,
    List<String> missingNames = const [],
    List<String> corruptNames = const [],
    String? errorCode,
  }) : this._(
         state: ScannerReadinessDiagnosticState.notReady,
         ready: false,
         missingCount: missingCount,
         corruptCount: corruptCount,
         missingNames: missingNames,
         corruptNames: corruptNames,
         errorCode: errorCode,
       );

  ScannerReadinessDiagnostic.requestFailed({String? errorCode})
    : this._(
        state: ScannerReadinessDiagnosticState.requestFailed,
        ready: null,
        missingCount: null,
        corruptCount: null,
        missingNames: const [],
        corruptNames: const [],
        errorCode: errorCode,
      );

  ScannerReadinessDiagnostic.unknown({String? errorCode})
    : this._(
        state: ScannerReadinessDiagnosticState.unknown,
        ready: null,
        missingCount: null,
        corruptCount: null,
        missingNames: const [],
        corruptNames: const [],
        errorCode: errorCode,
      );

  final ScannerReadinessDiagnosticState state;
  final bool? ready;
  final int? missingCount;
  final int? corruptCount;
  final List<String> missingNames;
  final List<String> corruptNames;
  final String? errorCode;

  static const wireKeys = {
    'state',
    'ready',
    'missing_count',
    'corrupt_count',
    'missing_names',
    'corrupt_names',
    'error_code',
  };

  factory ScannerReadinessDiagnostic.fromWire(Object? value) {
    if (value is! Map ||
        value.length != wireKeys.length ||
        !value.keys.toSet().containsAll(wireKeys)) {
      throw FormatException('Invalid scanner readiness diagnostic: $value');
    }
    List<String> names(Object? raw) {
      if (raw is! List ||
          raw.length > scannerReadinessDiagnosticNameLimit ||
          !raw.every(isValidScannerReadinessDiagnosticName)) {
        throw const FormatException('Invalid scanner readiness names');
      }
      return raw.cast<String>();
    }

    int? count(Object? raw) {
      if (raw == null) return null;
      if (raw is int && raw >= 0) return raw;
      throw const FormatException('Invalid scanner readiness count');
    }

    final code = value['error_code'];
    if (code != null && !scannerReadinessDiagnosticErrorCodes.contains(code)) {
      throw const FormatException('Invalid scanner readiness error_code');
    }
    final missingNames = names(value['missing_names']);
    final corruptNames = names(value['corrupt_names']);
    final result = switch (value['state']) {
      'ready' => ScannerReadinessDiagnostic.ready(errorCode: code as String?),
      'not_ready' => ScannerReadinessDiagnostic.notReady(
        missingCount:
            count(value['missing_count']) ??
            (throw const FormatException('not_ready needs counts')),
        corruptCount:
            count(value['corrupt_count']) ??
            (throw const FormatException('not_ready needs counts')),
        missingNames: missingNames,
        corruptNames: corruptNames,
        errorCode: code as String?,
      ),
      'request_failed' => ScannerReadinessDiagnostic.requestFailed(
        errorCode: code as String?,
      ),
      'unknown' => ScannerReadinessDiagnostic.unknown(
        errorCode: code as String?,
      ),
      final Object? other => throw FormatException(
        'Invalid scanner readiness state: $other',
      ),
    };
    // 상태가 정한 값과 받은 값이 같아야 한다(ready · 수 · 빈 이름).
    final wire = result.toWire();
    for (final key in const ['ready', 'missing_count', 'corrupt_count']) {
      if (wire[key] != value[key]) {
        throw FormatException('Invalid scanner readiness $key: $value');
      }
    }
    if (result.missingNames.length != missingNames.length ||
        result.corruptNames.length != corruptNames.length) {
      throw FormatException('Invalid scanner readiness names: $value');
    }
    return result;
  }

  /// 보내기 전 확인(틀리면 [FormatException]).
  Map<String, dynamic> toWire() {
    final code = errorCode;
    if (code != null && !scannerReadinessDiagnosticErrorCodes.contains(code)) {
      throw const FormatException('Invalid scanner readiness error_code');
    }
    for (final (count, names) in [
      (missingCount, missingNames),
      (corruptCount, corruptNames),
    ]) {
      if (names.length > scannerReadinessDiagnosticNameLimit ||
          !names.every(isValidScannerReadinessDiagnosticName) ||
          (count != null && (count < 0 || count < names.length))) {
        throw const FormatException('Invalid scanner readiness names');
      }
    }
    return {
      'state': state.wireName,
      'ready': ready,
      'missing_count': missingCount,
      'corrupt_count': corruptCount,
      'missing_names': missingNames,
      'corrupt_names': corruptNames,
      'error_code': code,
    };
  }
}

/// 신고 export context의 선택 키 `scanner_diagnostics`(schema `reportClientDiagnostics`). 넣으면 응답 요약 · ZIP에 진단이
/// 들어간다. [readiness]가 null이면 `readiness: null`로 보낸다.
@immutable
class ScannerReportClientDiagnostics {
  const ScannerReportClientDiagnostics({this.readiness});

  final ScannerReadinessDiagnostic? readiness;

  Map<String, dynamic> toWire() => {'readiness': readiness?.toWire()};
}

// ---- IPD1 첫 메뉴 열기 진단(contracts/scanner-inventory-preparation-v1) ----

/// `inventory_preparation.source`.
enum ScannerInventoryPreparationSource {
  item('item'),
  equipment('equipment');

  const ScannerInventoryPreparationSource(this.wireName);
  final String wireName;
}

/// `inventory_preparation.status`. 신고는 끝난 세션에만 있으므로 [inProgress]는 '진행 중'이 아니라 '기록이 닫히지
/// 않았다'는 뜻이다.
enum ScannerInventoryPreparationStatus {
  inProgress('in_progress'),
  ready('ready'),
  unconfirmed('unconfirmed'),
  interrupted('interrupted');

  const ScannerInventoryPreparationStatus(this.wireName);
  final String wireName;
}

/// `error_code` · `input_error_code`의 닫힌 값. [inventoryFilterUnconfirmed]는 `input_error_code`에 오지 않는다.
enum ScannerInventoryPreparationError {
  inventoryFilterUnconfirmed('inventory_filter_unconfirmed'),
  cancelled('cancelled'),
  inputFailed('input_failed'),
  inputPartial('input_partial'),
  inputBusy('input_busy'),
  inputFocusChanged('input_focus_changed'),
  inputGeometryChanged('input_geometry_changed'),
  other('other');

  const ScannerInventoryPreparationError(this.wireName);
  final String wireName;
}

/// 시도에서 누른 버튼. source와 짝이 정해져 있다.
enum ScannerInventoryPreparationButton {
  filterMenu('filtermenu_button'),
  eqFilterMenu('eq_filtermenu_button');

  const ScannerInventoryPreparationButton(this.wireName);
  final String wireName;
}

/// 실제로 시도한 입력 경로.
enum ScannerInventoryPreparationMethod {
  sendInput('send_input'),
  postMessage('post_message');

  const ScannerInventoryPreparationMethod(this.wireName);
  final String wireName;
}

/// 측정 점수 4칸. null은 측정하지 않은 값이다(0이 아니다). 소비자는 어느 칸이 null인지 검사하지 않는다(계약 C2).
@immutable
class ScannerInventoryPreparationScores {
  const ScannerInventoryPreparationScores._({
    required this.filterTitle,
    required this.sortRuleCheck,
    required this.sortNameRuleCheck,
    required this.eqSortRuleCheck,
  });

  final double? filterTitle;
  final double? sortRuleCheck;
  final double? sortNameRuleCheck;
  final double? eqSortRuleCheck;

  static const wireKeys = {
    'filter_title',
    'sort_rule_check',
    'sort_name_rule_check',
    'eq_sort_rule_check',
  };

  factory ScannerInventoryPreparationScores._fromWire(Object? value) {
    const what = 'inventory_preparation scores';
    final wire = _recognitionObject(value, wireKeys, what);
    return ScannerInventoryPreparationScores._(
      filterTitle: _recognitionNullableScore(wire['filter_title'], what),
      sortRuleCheck: _recognitionNullableScore(wire['sort_rule_check'], what),
      sortNameRuleCheck: _recognitionNullableScore(
        wire['sort_name_rule_check'],
        what,
      ),
      eqSortRuleCheck: _recognitionNullableScore(
        wire['eq_sort_rule_check'],
        what,
      ),
    );
  }
}

/// 그 관측에 실제로 쓴 임계값. [sortCheckVisible] null은 정렬 임계값을 쓰지 않았다는 뜻이다.
@immutable
class ScannerInventoryPreparationThresholds {
  const ScannerInventoryPreparationThresholds._({
    required this.filterTitle,
    required this.sortCheckVisible,
  });

  final double filterTitle;
  final double? sortCheckVisible;

  static const wireKeys = {'filter_title', 'sort_check_visible'};

  factory ScannerInventoryPreparationThresholds._fromWire(Object? value) {
    const what = 'inventory_preparation thresholds';
    final wire = _recognitionObject(value, wireKeys, what);
    return ScannerInventoryPreparationThresholds._(
      filterTitle: _recognitionScore(wire['filter_title'], what),
      sortCheckVisible: _recognitionNullableScore(
        wire['sort_check_visible'],
        what,
      ),
    );
  }
}

/// 끝까지 수행한 메뉴 판정 하나. [menuReady]는 백엔드 판정 그대로다 — 점수와 임계값으로 다시 계산하지 않는다(계약 C2).
@immutable
class ScannerInventoryPreparationObservation {
  const ScannerInventoryPreparationObservation._({
    required this.observation,
    required this.scores,
    required this.thresholds,
    required this.menuReady,
  });

  final int observation;
  final ScannerInventoryPreparationScores scores;
  final ScannerInventoryPreparationThresholds thresholds;
  final bool menuReady;

  static const wireKeys = {'observation', 'scores', 'thresholds', 'menu_ready'};

  /// [number]: 시도 안에서 1부터 연속인 순번(시도당 3개 상한은 목록이 먼저 막는다).
  factory ScannerInventoryPreparationObservation._fromWire(
    Object? value,
    int number,
  ) {
    const what = 'inventory_preparation observation';
    final wire = _recognitionObject(value, wireKeys, what);
    if (wire['observation'] is! int || wire['observation'] != number) {
      _invalidRecognition(what);
    }
    return ScannerInventoryPreparationObservation._(
      observation: number,
      scores: ScannerInventoryPreparationScores._fromWire(wire['scores']),
      thresholds: ScannerInventoryPreparationThresholds._fromWire(
        wire['thresholds'],
      ),
      menuReady: _recognitionBool(wire['menu_ready'], what),
    );
  }
}

/// 메뉴 열기 시도 하나. [inputCompleted]는 클릭 호출이 정상으로 돌아왔다는 뜻이고 게임이 받았다는 증거가 아니다.
/// [foreground]는 입력 실패 관측과 같은 관계 객체이고, 이 진단에서는 `planner`도 알려진 class다.
@immutable
class ScannerInventoryPreparationAttempt {
  ScannerInventoryPreparationAttempt._({
    required this.attempt,
    required this.button,
    required List<ScannerInventoryPreparationMethod> methodsAttempted,
    required this.foregroundAcquired,
    required this.foreground,
    required this.inputCompleted,
    required this.inputErrorCode,
    required List<ScannerInventoryPreparationObservation> observations,
  }) : methodsAttempted = List.unmodifiable(methodsAttempted),
       observations = List.unmodifiable(observations);

  final int attempt;
  final ScannerInventoryPreparationButton button;
  final List<ScannerInventoryPreparationMethod> methodsAttempted;
  final bool? foregroundAcquired;
  final ScannerInputFailureWindow? foreground;
  final bool inputCompleted;
  final ScannerInventoryPreparationError? inputErrorCode;
  final List<ScannerInventoryPreparationObservation> observations;

  static const wireKeys = {
    'attempt',
    'button',
    'methods_attempted',
    'foreground_acquired',
    'foreground',
    'input_completed',
    'input_error_code',
    'observations',
  };

  /// 정확히 `[]` · `[send_input]` · `[post_message]` · `[send_input, post_message]`만 받는다.
  static List<ScannerInventoryPreparationMethod> _methods(Object? value) {
    const what = 'inventory_preparation methods_attempted';
    final methods = [
      for (final item in _recognitionList(value, 2, what))
        _recognitionEnum(
          ScannerInventoryPreparationMethod.values,
          (method) => method.wireName,
          item,
          what,
        ),
    ];
    if (methods.length == 2 &&
        (methods[0] != ScannerInventoryPreparationMethod.sendInput ||
            methods[1] != ScannerInventoryPreparationMethod.postMessage)) {
      _invalidRecognition(what);
    }
    return methods;
  }

  /// [number]: 1부터 연속인 시도 순번. [expectedButton]: source가 정한 버튼.
  factory ScannerInventoryPreparationAttempt._fromWire(
    Object? value,
    int number,
    ScannerInventoryPreparationButton expectedButton,
  ) {
    const what = 'inventory_preparation attempt';
    final wire = _recognitionObject(value, wireKeys, what);
    if (wire['attempt'] is! int || wire['attempt'] != number) {
      _invalidRecognition(what);
    }
    final button = _recognitionEnum(
      ScannerInventoryPreparationButton.values,
      (item) => item.wireName,
      wire['button'],
      what,
    );
    if (button != expectedButton) _invalidRecognition(what);
    final methods = _methods(wire['methods_attempted']);
    final acquired = wire['foreground_acquired'];
    if (acquired != null && acquired is! bool) _invalidRecognition(what);
    final foreground = ScannerInputFailureWindow.fromWire(
      wire['foreground'],
      allowPlanner: true,
    );
    final completed = _recognitionBool(wire['input_completed'], what);
    final rawInputError = wire['input_error_code'];
    final inputError = rawInputError == null
        ? null
        : _recognitionEnum(
            ScannerInventoryPreparationError.values,
            (item) => item.wireName,
            rawInputError,
            what,
          );
    if (inputError ==
        ScannerInventoryPreparationError.inventoryFilterUnconfirmed) {
      _invalidRecognition(what);
    }
    final rawObservations = _recognitionList(wire['observations'], 3, what);
    final observations = [
      for (var i = 0; i < rawObservations.length; i++)
        ScannerInventoryPreparationObservation._fromWire(
          rawObservations[i],
          i + 1,
        ),
    ];
    // 계약 C2 4: 입력 오류면 미완료, 완료면 method 1개 이상 + 오류 없음, 관측은 완료 뒤에만.
    if ((inputError != null && completed) ||
        (completed && methods.isEmpty) ||
        (observations.isNotEmpty && !completed)) {
      _invalidRecognition(what);
    }
    // 계약 C2 5: send_input은 전경 획득 뒤에만, 전경 결과가 없으면(null) 관계 · method도 없다.
    if (methods.contains(ScannerInventoryPreparationMethod.sendInput) &&
        acquired != true) {
      _invalidRecognition(what);
    }
    if (acquired == null && (foreground != null || methods.isNotEmpty)) {
      _invalidRecognition(what);
    }
    return ScannerInventoryPreparationAttempt._(
      attempt: number,
      button: button,
      methodsAttempted: methods,
      foregroundAcquired: acquired as bool?,
      foreground: foreground,
      inputCompleted: completed,
      inputErrorCode: inputError,
      observations: observations,
    );
  }
}

/// `scannerDiagnostics.inventory_preparation`(version 1): 아이템 · 장비 세션의 첫 `prepare` → `open_menu` 한 번만 담은
/// 서버 증거. 계약 C2 소비자 규칙 1~5를 [ScannerInventoryPreparation.fromWire]가 검사하고(위반은 [FormatException]),
/// 규칙 6(소유 세션 대조)은 [ScannerDiagnostics.inventoryPreparationMatches]가 본다.
///
/// 점수 · 임계값으로 `menu_ready`를 다시 계산하거나 단락 평가의 null 모양을 강제하지 않는다 — 생산자 쪽 검사다.
/// [ScannerInventoryPreparationStatus.ready]는 첫 메뉴 관측 성공이지 준비 전체나 스캔의 성공이 아니다.
@immutable
class ScannerInventoryPreparation {
  ScannerInventoryPreparation._({
    required this.generation,
    required this.source,
    required this.profile,
    required this.status,
    required this.errorCode,
    required List<ScannerInventoryPreparationAttempt> attempts,
  }) : attempts = List.unmodifiable(attempts);

  final int generation;
  final ScannerInventoryPreparationSource source;
  final InventoryScanProfile profile;
  final ScannerInventoryPreparationStatus status;
  final ScannerInventoryPreparationError? errorCode;
  final List<ScannerInventoryPreparationAttempt> attempts;

  static const wireKeys = {
    'version',
    'generation',
    'source',
    'profile',
    'stage',
    'status',
    'error_code',
    'attempts',
  };

  factory ScannerInventoryPreparation.fromWire(Object? value) {
    const what = 'inventory_preparation';
    final wire = _recognitionObject(value, wireKeys, what);
    final generation = wire['generation'];
    if (wire['version'] is! int ||
        wire['version'] != 1 ||
        generation is! int ||
        generation < 1 ||
        wire['stage'] != 'open_menu') {
      _invalidRecognition(what);
    }
    final source = _recognitionEnum(
      ScannerInventoryPreparationSource.values,
      (item) => item.wireName,
      wire['source'],
      what,
    );
    final profile = _recognitionEnum(
      InventoryScanProfile.values,
      (item) => item.wireName,
      wire['profile'],
      what,
    );
    final isEquipment = source == ScannerInventoryPreparationSource.equipment;
    if (isEquipment != (profile == InventoryScanProfile.equipment)) {
      _invalidRecognition(what);
    }
    final status = _recognitionEnum(
      ScannerInventoryPreparationStatus.values,
      (item) => item.wireName,
      wire['status'],
      what,
    );
    final rawError = wire['error_code'];
    final errorCode = rawError == null
        ? null
        : _recognitionEnum(
            ScannerInventoryPreparationError.values,
            (item) => item.wireName,
            rawError,
            what,
          );
    final errorMatchesStatus = switch (status) {
      ScannerInventoryPreparationStatus.inProgress ||
      ScannerInventoryPreparationStatus.ready => errorCode == null,
      ScannerInventoryPreparationStatus.unconfirmed =>
        errorCode ==
            ScannerInventoryPreparationError.inventoryFilterUnconfirmed,
      ScannerInventoryPreparationStatus.interrupted =>
        errorCode != null &&
            errorCode !=
                ScannerInventoryPreparationError.inventoryFilterUnconfirmed,
    };
    if (!errorMatchesStatus) _invalidRecognition(what);
    final button = isEquipment
        ? ScannerInventoryPreparationButton.eqFilterMenu
        : ScannerInventoryPreparationButton.filterMenu;
    final rawAttempts = _recognitionList(wire['attempts'], 2, what);
    final attempts = [
      for (var i = 0; i < rawAttempts.length; i++)
        ScannerInventoryPreparationAttempt._fromWire(
          rawAttempts[i],
          i + 1,
          button,
        ),
    ];
    final readyCount = attempts
        .expand((attempt) => attempt.observations)
        .where((observation) => observation.menuReady)
        .length;
    final attemptsMatchStatus = switch (status) {
      // 참은 마지막 시도의 마지막 관측 하나뿐이다.
      ScannerInventoryPreparationStatus.ready =>
        readyCount == 1 &&
            attempts.isNotEmpty &&
            attempts.last.observations.isNotEmpty &&
            attempts.last.observations.last.menuReady,
      ScannerInventoryPreparationStatus.unconfirmed =>
        readyCount == 0 &&
            attempts.length == 2 &&
            attempts.every((attempt) => attempt.observations.length == 3),
      ScannerInventoryPreparationStatus.inProgress ||
      ScannerInventoryPreparationStatus.interrupted => readyCount == 0,
    };
    if (!attemptsMatchStatus) _invalidRecognition(what);
    return ScannerInventoryPreparation._(
      generation: generation,
      source: source,
      profile: profile,
      status: status,
      errorCode: errorCode,
      attempts: attempts,
    );
  }
}

/// 요약 · export 응답 summary의 선택 키 `diagnostics`(schema `scannerDiagnostics`, version 1). [termination]은 백엔드
/// 세션 기록, [dpi]는 실제 측정값(48~960) 또는 null(모름 — 100%가 아니다). X2AD: 필수 4키 + 선택 키
/// `input_failure`. DG1: 선택 키 `recognition_observations` · `recognition_failure`를 더 받는다(둘 다 있으면 generation이
/// 같아야 한다). IPD1: 선택 키 `inventory_preparation`을 더 받는다(명시 null은 거부). 선택 키가 없는 옛 응답은 예전과
/// 같게 읽는다.
@immutable
class ScannerDiagnostics {
  const ScannerDiagnostics({
    this.readiness,
    this.termination,
    this.dpi,
    this.inputFailure,
    this.recognitionObservations,
    this.recognitionFailure,
    this.inventoryPreparation,
  });

  final ScannerReadinessDiagnostic? readiness;
  final ScannerStudentTermination? termination;
  final int? dpi;

  /// X2AD: 백엔드 세션이 남긴 입력 실패 관측. 없으면 null(관측 없음).
  final ScannerInputFailure? inputFailure;

  /// DG1: 인식 시도 관측(관측 후보 — 정답 아님). 없으면 null.
  final ScannerRecognitionObservations? recognitionObservations;

  /// DG1: 인식 실패 단계 · 종류 · 코드. 없으면 null.
  final ScannerRecognitionFailure? recognitionFailure;

  /// IPD1: 아이템 · 장비 세션의 첫 메뉴 열기 기록. 없으면 null.
  final ScannerInventoryPreparation? inventoryPreparation;

  static const wireKeys = {'version', 'readiness', 'termination', 'dpi'};

  /// 선택 키(schema `scannerDiagnostics.properties`).
  static const optionalWireKeys = {
    'input_failure',
    'recognition_observations',
    'recognition_failure',
    'inventory_preparation',
  };

  factory ScannerDiagnostics.fromWire(Object? value) {
    if (value is! Map ||
        !value.keys.toSet().containsAll(wireKeys) ||
        value.length !=
            wireKeys.length +
                optionalWireKeys.where(value.containsKey).length ||
        value['version'] != 1 ||
        value['version'] is! int) {
      throw FormatException('Invalid scanner diagnostics: $value');
    }
    final hasInputFailure = value.containsKey('input_failure');
    final observations = value.containsKey('recognition_observations')
        ? ScannerRecognitionObservations.fromWire(
            value['recognition_observations'],
          )
        : null;
    final failure = value.containsKey('recognition_failure')
        ? ScannerRecognitionFailure.fromWire(value['recognition_failure'])
        : null;
    if (observations != null &&
        failure != null &&
        observations.generation != failure.generation) {
      throw const FormatException('Recognition failure generation mismatch');
    }
    final dpi = value['dpi'];
    if (dpi != null && scannerMeasuredDpi(dpi) == null) {
      throw FormatException('Invalid scanner diagnostics dpi: $dpi');
    }
    final readiness = value['readiness'];
    final termination = value['termination'];
    return ScannerDiagnostics(
      readiness: readiness == null
          ? null
          : ScannerReadinessDiagnostic.fromWire(readiness),
      termination: termination == null
          ? null
          : ScannerStudentTermination.fromWire(termination),
      dpi: dpi as int?,
      inputFailure: hasInputFailure
          ? ScannerInputFailure.fromWire(value['input_failure'])
          : null,
      recognitionObservations: observations,
      recognitionFailure: failure,
      inventoryPreparation: value.containsKey('inventory_preparation')
          ? ScannerInventoryPreparation.fromWire(value['inventory_preparation'])
          : null,
    );
  }

  /// DG1: 인식 진단 generation이 [session]과 같은가(백엔드 trace는 세션 generation을 쓴다). 진단이 없으면 true.
  bool recognitionMatches(ScannerSession session) =>
      (recognitionObservations?.generation ?? session.generation) ==
          session.generation &&
      (recognitionFailure?.generation ?? session.generation) ==
          session.generation;

  /// IPD1: 첫 메뉴 열기 기록이 [session]의 것인가(인벤토리 세션 + 같은 generation). 기록이 없으면 true.
  bool inventoryPreparationMatches(ScannerSession session) {
    final preparation = inventoryPreparation;
    return preparation == null ||
        (session.kind == ScannerKind.inventory &&
            preparation.generation == session.generation);
  }
}

// ---- X5 스캔 신고(contracts/scan-report-v1, schema `reportSummary` · `reportExportRequest` · `reportExportResponse`) ----

/// 신고 ZIP 응답의 고정 파일 이름(schema `filename` const). 저장 대화상자 기본 이름이다.
const scannerReportFilename = 'ba-planner-scan-report.zip';

/// 한 줄 메모 상한(schema `note.maxLength` — JSON 문자 = 유니코드 code point 수).
const scannerReportNoteMaxLength = 240;

/// 고른 후보 상한(schema `candidate_ids.maxItems`).
const scannerReportMaxCandidates = 256;

/// ZIP 상한 8 MiB(schema `bytes.maximum`) · 그림 조각 상한 128(`images_included.maximum`).
const scannerReportMaxBytes = 8388608;
const scannerReportMaxImages = 128;

/// 새 scanner 오류 4종(contracts/scan-report-v1 "New errors"). 세션 · 후보 · 검증 오류는 기존 코드 그대로다.
const scannerReportErrorCodes = {
  'report_not_ready',
  'report_unsupported',
  'report_too_large',
  'invalid_report_image',
};

/// context 문자열 식별자(schema `^[A-Za-z0-9_.:\[\]-]{1,128}$`).
final _reportToken = RegExp(r'^[A-Za-z0-9_.:\[\]-]{1,128}$');
final _reportSha256 = RegExp(r'^[a-f0-9]{64}$');
const _reportMetrics = {'fallback_cells', 'unconfirmed_cells', 'failed_slots'};

int _reportCount(Map<String, dynamic> wire, String key) {
  final value = wire[key];
  if (value is! int || value < 0) {
    throw FormatException('Invalid scan report $key: $value');
  }
  return value;
}

/// 한 줄 메모가 계약에 맞는가(줄바꿈 없음 · code point 240 이하).
bool isValidScannerReportNote(String note) =>
    note.runes.length <= scannerReportNoteMaxLength &&
    !note.contains('\n') &&
    !note.contains('\r');

/// N/T 한계(X5: 실측 전이라 모두 null). null은 0이나 "넘음"이 아니라 아직 정하지 않은 값이다.
@immutable
class ScannerReportLimits {
  const ScannerReportLimits({
    this.fallbackCells,
    this.unconfirmedCells,
    this.failedSlots,
  });

  final int? fallbackCells;
  final int? unconfirmedCells;
  final int? failedSlots;

  factory ScannerReportLimits.fromWire(Object? value) {
    if (value is! Map ||
        value.length != _reportMetrics.length ||
        !value.keys.toSet().containsAll(_reportMetrics)) {
      throw FormatException('Invalid scan report limits: $value');
    }
    int? limit(String key) {
      final raw = value[key];
      if (raw == null) return null;
      if (raw is int && raw >= 0) return raw;
      throw FormatException('Invalid scan report limit $key: $raw');
    }

    return ScannerReportLimits(
      fallbackCells: limit('fallback_cells'),
      unconfirmedCells: limit('unconfirmed_cells'),
      failedSlots: limit('failed_slots'),
    );
  }
}

/// 한계 보정 상태(`pending` = 실측 전).
enum ScannerReportLimitCalibration { pending, configured }

/// `scanner.report.summary` 응답(응답 payload가 곧 이 객체) · export 응답의 `summary`. 10키를 정확히 받는다(X2V: 선택
/// 키 `diagnostics` 하나만 더 받는다).
///
/// 칸은 후보 · 필드 단위로 서로 다르다(같은 이벤트가 되풀이돼도 한 번). [limits]가 null이면 [limitExceeded]도 null일 수
/// 있다 — UI는 null을 0이나 넘음으로 바꾸지 않는다.
@immutable
class ScannerReportSummary {
  ScannerReportSummary({
    required this.fallbackCells,
    required this.unconfirmedCells,
    required this.failedSlots,
    required this.candidateCount,
    required this.reviewRequiredCount,
    required Map<String, int> evidenceStatusCounts,
    required this.unlockRecaptures,
    required this.limits,
    required this.limitExceeded,
    required this.limitCalibration,
    this.diagnostics,
  }) : evidenceStatusCounts = Map.unmodifiable(evidenceStatusCounts);

  final int fallbackCells;
  final int unconfirmedCells;
  final int failedSlots;
  final int candidateCount;
  final int reviewRequiredCount;
  final Map<String, int> evidenceStatusCounts;
  final int unlockRecaptures;
  final ScannerReportLimits limits;
  final bool? limitExceeded;
  final ScannerReportLimitCalibration limitCalibration;

  /// X2V: `include_diagnostics` · `scanner_diagnostics`로 받은 진단(예전 백엔드 · Mock 기본은 null).
  final ScannerDiagnostics? diagnostics;

  /// 띠 · 패널의 "문제 칸" 합(폴백 · 확정 못 함 · 못 읽은 칸, 시안 4 + 2 + 1 = 7칸).
  int get problemCells => fallbackCells + unconfirmedCells + failedSlots;

  static const wireKeys = {
    'fallback_cells',
    'unconfirmed_cells',
    'failed_slots',
    'candidate_count',
    'review_required_count',
    'evidence_status_counts',
    'unlock_recaptures',
    'limits',
    'limit_exceeded',
    'limit_calibration',
  };

  factory ScannerReportSummary.fromWire(Object? value) {
    if (value is! Map) {
      throw const FormatException('Scan report summary must be an object');
    }
    final wire = Map<String, dynamic>.from(value);
    final hasDiagnostics = wire.containsKey('diagnostics');
    if (wire.length != wireKeys.length + (hasDiagnostics ? 1 : 0) ||
        !wire.keys.toSet().containsAll(wireKeys)) {
      throw FormatException(
        'Invalid scan report summary keys: ${wire.keys.toList()..sort()}',
      );
    }
    final statuses = wire['evidence_status_counts'];
    if (statuses is! Map) {
      throw const FormatException('Invalid scan report evidence_status_counts');
    }
    final counts = <String, int>{};
    for (final entry in statuses.entries) {
      final key = entry.key;
      final count = entry.value;
      if (key is! String || key.isEmpty || count is! int || count < 1) {
        throw FormatException('Invalid scan report status count: $entry');
      }
      counts[key] = count;
    }
    final exceeded = wire['limit_exceeded'];
    if (exceeded != null && exceeded is! bool) {
      throw FormatException('Invalid scan report limit_exceeded: $exceeded');
    }
    final calibration = switch (wire['limit_calibration']) {
      'pending' => ScannerReportLimitCalibration.pending,
      'configured' => ScannerReportLimitCalibration.configured,
      final Object? other => throw FormatException(
        'Invalid scan report limit_calibration: $other',
      ),
    };
    return ScannerReportSummary(
      fallbackCells: _reportCount(wire, 'fallback_cells'),
      unconfirmedCells: _reportCount(wire, 'unconfirmed_cells'),
      failedSlots: _reportCount(wire, 'failed_slots'),
      candidateCount: _reportCount(wire, 'candidate_count'),
      reviewRequiredCount: _reportCount(wire, 'review_required_count'),
      evidenceStatusCounts: counts,
      unlockRecaptures: _reportCount(wire, 'unlock_recaptures'),
      limits: ScannerReportLimits.fromWire(wire['limits']),
      limitExceeded: exceeded as bool?,
      limitCalibration: calibration,
      diagnostics: hasDiagnostics
          ? ScannerDiagnostics.fromWire(wire['diagnostics'])
          : null,
    );
  }
}

/// export 요청 `context`(6키 모두 필수 — 모르는 값은 null). 문자열은 schema 식별자 문법만, [windowSize]는 1~16384 두 개,
/// [dpi]는 48~960. 백엔드는 scan_profile을 세션의 실제 값으로 바꾸고 보관한 원본 크기를 [windowSize]보다 먼저 쓴다.
/// X2V: [scannerDiagnostics]가 있으면 선택 키 `scanner_diagnostics`를 더한다(없으면 6키 그대로).
@immutable
class ScannerReportContext {
  const ScannerReportContext({
    this.appVersion,
    this.dataVersionId,
    this.assetVersion,
    this.windowSize,
    this.dpi,
    this.scanProfile,
    this.scannerDiagnostics,
  });

  final String? appVersion;
  final String? dataVersionId;
  final String? assetVersion;
  final (int, int)? windowSize;
  final int? dpi;
  final String? scanProfile;
  final ScannerReportClientDiagnostics? scannerDiagnostics;

  /// 같은 context에서 `scanner_diagnostics`만 뺀 것(백엔드가 진단을 거절했을 때 다시 보내기).
  ScannerReportContext withoutScannerDiagnostics() => ScannerReportContext(
    appVersion: appVersion,
    dataVersionId: dataVersionId,
    assetVersion: assetVersion,
    windowSize: windowSize,
    dpi: dpi,
    scanProfile: scanProfile,
  );

  /// 문법에 맞지 않는 식별자는 null(모름)로 둔다 — 보내기 전 [toWire]가 다시 확인한다.
  static String? token(String? value) =>
      value != null && _reportToken.hasMatch(value) ? value : null;

  Map<String, dynamic> toWire() {
    for (final (key, value) in [
      ('app_version', appVersion),
      ('data_version_id', dataVersionId),
      ('asset_version', assetVersion),
      ('scan_profile', scanProfile),
    ]) {
      if (value != null && !_reportToken.hasMatch(value)) {
        throw FormatException('Invalid scan report context $key');
      }
    }
    final size = windowSize;
    if (size != null &&
        (size.$1 < 1 || size.$1 > 16384 || size.$2 < 1 || size.$2 > 16384)) {
      throw const FormatException('Invalid scan report context window_size');
    }
    final dpi = this.dpi;
    if (dpi != null && (dpi < 48 || dpi > 960)) {
      throw const FormatException('Invalid scan report context dpi');
    }
    return {
      'app_version': appVersion,
      'data_version_id': dataVersionId,
      'asset_version': assetVersion,
      'window_size': size == null ? null : [size.$1, size.$2],
      'dpi': dpi,
      'scan_profile': scanProfile,
      if (scannerDiagnostics case final diagnostics?)
        'scanner_diagnostics': diagnostics.toWire(),
    };
  }
}

/// `scanner.report.export` 요청(6키 모두 필수). 고른 후보만 묶음에 들어간다. 빈 선택은 후보가 없던 세션에서만 백엔드가
/// 받는다(이른 캡처 실패 진단). 그림은 이미 남아 있는 문제 칸 조각만 쓰고 다시 캡처하지 않는다.
@immutable
class ScannerReportRequest {
  ScannerReportRequest({
    required this.session,
    required List<String> candidateIds,
    required this.includeImages,
    required this.note,
    required this.context,
  }) : candidateIds = List.unmodifiable(candidateIds);

  final ScannerSession session;
  final List<String> candidateIds;
  final bool includeImages;
  final String note;
  final ScannerReportContext context;

  /// 보내기 전 확인(형식이 틀리면 [FormatException] — 요청을 보내지 않는다).
  Map<String, dynamic> toWire() {
    if (session.id.isEmpty || session.generation < 1) {
      throw const FormatException('Invalid scan report session');
    }
    if (candidateIds.length > scannerReportMaxCandidates ||
        candidateIds.any((id) => id.isEmpty) ||
        candidateIds.toSet().length != candidateIds.length) {
      throw const FormatException('Invalid scan report candidate_ids');
    }
    if (!isValidScannerReportNote(note)) {
      throw const FormatException('Scan report note must be one short line');
    }
    return {
      'session_id': session.id,
      'generation': session.generation,
      'candidate_ids': candidateIds,
      'include_images': includeImages,
      'note': note,
      'context': context.toWire(),
    };
  }
}

/// `scanner.report.export` 응답의 모양(7키 · 타입 · 범위)이 schema에 맞는가. 다이제스트는 보지 않는다 — 그것은
/// [ScannerReportExport.fromWire]가 해독 뒤 따로 확인한다(맞지 않으면 그 요청만 실패).
bool isValidScannerReportExportWire(Map<String, dynamic> wire) {
  const keys = {
    'filename',
    'zip_base64',
    'bytes',
    'sha256',
    'summary',
    'recognition_replay',
    'images_included',
  };
  final bytes = wire['bytes'];
  final images = wire['images_included'];
  final zip = wire['zip_base64'];
  final digest = wire['sha256'];
  if (wire.length != keys.length ||
      !wire.keys.toSet().containsAll(keys) ||
      wire['filename'] != scannerReportFilename ||
      zip is! String ||
      zip.isEmpty ||
      bytes is! int ||
      bytes < 1 ||
      bytes > scannerReportMaxBytes ||
      digest is! String ||
      !_reportSha256.hasMatch(digest) ||
      wire['recognition_replay'] is! bool ||
      images is! int ||
      images < 0 ||
      images > scannerReportMaxImages) {
    return false;
  }
  return isValidScannerReportSummaryWire(wire['summary']);
}

/// `scanner.report.summary` 응답(또는 export `summary`)의 모양이 schema에 맞는가.
bool isValidScannerReportSummaryWire(Object? wire) {
  try {
    ScannerReportSummary.fromWire(wire);
    return true;
  } on FormatException {
    return false;
  }
}

/// `scanner.report.export` 응답. [zip]은 base64를 해독한 bytes이고, 크기 · SHA-256이 응답 값과 같을 때만 만든다
/// (다르면 [FormatException] — 저장하지 않는다).
@immutable
class ScannerReportExport {
  const ScannerReportExport._({
    required this.filename,
    required this.zip,
    required this.sha256,
    required this.summary,
    required this.recognitionReplay,
    required this.imagesIncluded,
  });

  final String filename;
  final Uint8List zip;
  final String sha256;

  /// 고른 후보만의 요약.
  final ScannerReportSummary summary;

  /// 그림 조각으로 다시 읽기를 담았는가. 그림이 없으면 false(진단 전용 — 인식 성공 주장이 아니다).
  final bool recognitionReplay;
  final int imagesIncluded;

  int get bytes => zip.length;

  factory ScannerReportExport.fromWire(Map<String, dynamic> wire) {
    if (!isValidScannerReportExportWire(wire)) {
      throw FormatException(
        'Invalid scan report export keys: ${wire.keys.toList()..sort()}',
      );
    }
    final Uint8List zip;
    try {
      zip = base64.decode(wire['zip_base64'] as String);
    } on FormatException {
      throw const FormatException('Scan report zip_base64 is not base64');
    }
    final digest = wire['sha256'] as String;
    if (zip.length != wire['bytes'] || sha256Hex(zip) != digest) {
      throw const FormatException('Scan report size or SHA-256 mismatch');
    }
    if (zip.length < 4 ||
        zip[0] != 0x50 ||
        zip[1] != 0x4b ||
        zip[2] != 0x03 ||
        zip[3] != 0x04) {
      throw const FormatException('Scan report is not a ZIP file');
    }
    final images = wire['images_included'] as int;
    final replay = wire['recognition_replay'] as bool;
    if (images == 0 && replay) {
      throw const FormatException('A report without images is diagnostic-only');
    }
    final summary = ScannerReportSummary.fromWire(wire['summary']);
    // DG1: 진단 ROI(reader recognition_diagnostic)는 다시 읽기 그림이 아니다 — 재생이 없으면 담긴 그림이 모두 진단 ROI다.
    final diagnosticImages =
        summary.diagnostics?.recognitionObservations?.includedImages ?? 0;
    if (replay ? diagnosticImages >= images : diagnosticImages != images) {
      throw const FormatException('Scan report image count mismatch');
    }
    return ScannerReportExport._(
      filename: wire['filename'] as String,
      zip: zip,
      sha256: digest,
      summary: summary,
      recognitionReplay: replay,
      imagesIncluded: images,
    );
  }

  /// DG1: 진단 ROI PNG 수(신고 ZIP의 `recognition_diagnostic` 줄).
  int get diagnosticImagesIncluded =>
      summary.diagnostics?.recognitionObservations?.includedImages ?? 0;

  /// DG1: [request]에 맞는 응답인가 — 인식 진단 generation이 세션과 같고, 그림 조각 동의가 꺼졌으면 그림 0개 ·
  /// 이미지 있는 진단 ROI 0개. IPD1: 첫 메뉴 열기 기록이 있으면 세션 종류 · generation도 맞아야 한다. 틀리면
  /// [FormatException](저장하지 않는다).
  void checkRequest(ScannerReportRequest request) {
    final diagnostics = summary.diagnostics;
    if (diagnostics != null &&
        !diagnostics.recognitionMatches(request.session)) {
      throw const FormatException(
        'Scan report recognition generation mismatch',
      );
    }
    if (diagnostics != null &&
        !diagnostics.inventoryPreparationMatches(request.session)) {
      throw const FormatException(
        'Scan report inventory preparation session mismatch',
      );
    }
    if (!request.includeImages &&
        (imagesIncluded != 0 || diagnosticImagesIncluded != 0)) {
      throw const FormatException('Scan report has images without consent');
    }
  }
}

/// X5 스캔 신고(끝난 학생 · 인벤토리 세션). 기존 [ScannerService] 대역을 깨지 않게 따로 둔다 — 지원하지 않는 서비스는
/// 신고 진입을 끈다.
abstract interface class ScannerReportService {
  /// 이 실행에서 가장 최근에 끝난 학생 · 인벤토리 세션(null = 없음 · 연결이 끊겨 세션이 사라짐). 설정의 '스캔 문제 신고'가 쓴다.
  ValueListenable<ScannerSession?> get lastTerminalScannerSession;

  /// `scanner.report.summary` `{session_id, generation}`.
  Future<ScannerReportSummary> scannerReportSummary(ScannerSession session);

  /// `scanner.report.export`. 응답의 크기 · SHA-256이 맞지 않으면 [FormatException].
  Future<ScannerReportExport> exportScannerReport(ScannerReportRequest request);
}

/// X2S `scanner.candidate.defer` 응답 모양: 다섯 키 정확히, disposition은 `pending_review`만.
bool isValidScannerDeferWire(Object? wire) =>
    wire is Map &&
    wire.length == 5 &&
    wire['candidate_id'] is String &&
    (wire['candidate_id'] as String).isNotEmpty &&
    wire['candidate_revision'] is int &&
    (wire['candidate_revision'] as int) >= 1 &&
    wire['profile_id'] is String &&
    (wire['profile_id'] as String).isNotEmpty &&
    wire['revision'] is int &&
    (wire['revision'] as int) >= 0 &&
    wire['disposition'] == 'pending_review';

/// X2S `scanner.review.pending` 응답 모양(snapshot 안은 [ScannerSessionSnapshot.fromWire]가 본다): 네 키 정확히, session은
/// 네 키 정확히 · 학생 · 한 명 방식.
bool isValidScannerPendingReviewWire(Object? wire) {
  if (wire is! Map ||
      wire.length != 4 ||
      wire['profile_id'] is! String ||
      (wire['profile_id'] as String).isEmpty ||
      wire['revision'] is! int ||
      (wire['revision'] as int) < 0 ||
      wire['snapshot'] is! Map) {
    return false;
  }
  final session = wire['session'];
  final snapshot = wire['snapshot'] as Map;
  return session is Map &&
      session.length == 4 &&
      session['session_id'] is String &&
      (session['session_id'] as String).isNotEmpty &&
      session['generation'] is int &&
      (session['generation'] as int) >= 1 &&
      session['scan_kind'] == 'student' &&
      session['student_scan_mode'] == 'single' &&
      snapshot['session_id'] == session['session_id'] &&
      snapshot['generation'] == session['generation'] &&
      snapshot['scan_kind'] == 'student' &&
      snapshot['candidates'] is List;
}

/// X2S `scanner.candidate.defer` 결과(검토 대기 저장). 승인 · 학습 · 현재값 적용 · 스캔 기록이 없고 profile revision만 오른다.
@immutable
class ScannerDeferResult {
  const ScannerDeferResult({
    required this.candidateId,
    required this.candidateRevision,
    required this.profileId,
    required this.revision,
  });

  final String candidateId;
  final int candidateRevision;
  final String profileId;

  /// 저장 뒤 repository revision(다음 쓰기의 expected).
  final int revision;

  factory ScannerDeferResult.fromWire(Map<String, dynamic> wire) {
    if (!isValidScannerDeferWire(wire)) {
      throw const FormatException('Invalid scanner defer response');
    }
    return ScannerDeferResult(
      candidateId: wire['candidate_id'] as String,
      candidateRevision: wire['candidate_revision'] as int,
      profileId: wire['profile_id'] as String,
      revision: wire['revision'] as int,
    );
  }
}

/// X2S `scanner.review.pending` 결과: 저장된 검토 대기 후보를 담은 새 completed 학생 세션(캡처 없음). 후보는 id · revision ·
/// payload · evidence · audit을 그대로 갖고 모두 검토 필요 · 미승인이다. 백엔드는 부를 때마다 새 generation 세션을 만든다.
class ScannerPendingReview {
  ScannerPendingReview({
    required this.profileId,
    required this.revision,
    required this.session,
    required this.snapshot,
  });

  final String profileId;

  /// 지금 repository revision.
  final int revision;
  final ScannerSession session;
  final ScannerSessionSnapshot snapshot;

  List<ScannerCandidate> get candidates => snapshot.candidates;

  factory ScannerPendingReview.fromWire(Map<String, dynamic> wire) {
    if (!isValidScannerPendingReviewWire(wire)) {
      throw const FormatException('Invalid scanner pending review response');
    }
    final session = ScannerSession.fromWire(
      Map<String, dynamic>.from(wire['session'] as Map),
    );
    final snapshot = ScannerSessionSnapshot.fromWire(
      Map<String, dynamic>.from(wire['snapshot'] as Map),
    );
    if (snapshot.sessionId != session.id ||
        snapshot.generation != session.generation ||
        snapshot.kind != ScannerKind.student ||
        snapshot.terminal != 'completed' ||
        snapshot.candidates.any(
          (candidate) => !candidate.reviewRequired || candidate.approved,
        )) {
      throw const FormatException('Scanner pending review content mismatch');
    }
    return ScannerPendingReview(
      profileId: wire['profile_id'] as String,
      revision: wire['revision'] as int,
      session: session,
      snapshot: snapshot,
    );
  }
}

/// X2S 학생 스캔 검토 대기(contracts/student-scan-review-v1). 기존 [ScannerService] 대역을 깨지 않게 따로 둔다 —
/// 지원하지 않는 서비스는 검토 대기 저장 · 복원을 끈다.
abstract interface class ScannerReviewQueueService {
  /// `scanner.candidate.defer`: commit과 같은 일곱 필드. 후보 · 행동마다 새 [idempotencyKey], 쓰기 오류 뒤 같은 의도의
  /// 재시도는 같은 요청을 그대로 보낸다. 응답이 요청 후보 · 계정과 다르면 [FormatException].
  Future<ScannerDeferResult> deferScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    required String profileId,
    required int expectedRepositoryRevision,
    required String idempotencyKey,
  });

  /// `scanner.review.pending {profile_id}`. 실행 중인 스캔이 있으면 `scanner_busy`다.
  Future<ScannerPendingReview> pendingScannerReview(String profileId);
}

/// X2AC 다른 복장 인연 답(contracts/scanner-relationship-review-v1). `reviewScannerCandidate`를 override하는 기존 대역을
/// 깨지 않게 [ScannerService]와 따로 둔다 — 지원하지 않는 서비스는 '보유하지 않음'을 보낼 수 없다.
/// 두 메서드 모두 `relationship_ranks` + `relationship_unowned_ids`를 **함께** 보낸다(후보 답 전체 교체 — `{}` · `[]`는 확정
/// 프로필 문맥으로 되돌림). 답을 보내지 않으려면 [ScannerService]의 원래 메서드를 쓴다.
abstract interface class ScannerRelationshipReviewService {
  Future<ScannerCandidate> reviewScannerCandidateRelationships(
    ScannerSession session,
    ScannerCandidate candidate,
    Map<String, dynamic> payload, {
    required bool approve,
    required String reason,
    required Map<int, int> relationshipRanks,
    required Set<int> relationshipUnownedIds,
    Set<String>? confirmedFields,
  });

  Future<ScannerCandidate> revalidateScannerCandidateRelationships(
    ScannerSession session,
    ScannerCandidate candidate, {
    required Map<int, int> relationshipRanks,
    required Set<int> relationshipUnownedIds,
  });
}

/// review · revalidate 요청의 인연 답 칸: [relationshipRanks]가 있으면 `relationship_ranks`(10진 문자열 키, 빈 맵도),
/// [relationshipUnownedIds]가 있으면 `relationship_unowned_ids`(오름차순).
Map<String, dynamic> scannerRelationshipAnswerWire(
  Map<int, int>? relationshipRanks,
  Set<int>? relationshipUnownedIds,
) => {
  if (relationshipRanks != null)
    'relationship_ranks': {
      for (final entry in relationshipRanks.entries)
        '${entry.key}': entry.value,
    },
  if (relationshipUnownedIds != null)
    'relationship_unowned_ids': relationshipUnownedIds.toList()..sort(),
};

/// ⑫(XB ⑪ 11-29 13:31 · 14:39): 첫 인식 확인과 첫 게임 창 목록은 백엔드가 준비 자료 3,379개를 검증하고 판독기를 만드느라
/// 8 ~ 16초 걸린다(같은 표준입출력에서 앞 요청이 있으면 그 뒤에 줄을 선다). 앱의 기본 10초 기한을 넘겨 설정 첫 화면에
/// '10초 만료'가 떴다(자료는 준비 완료). 이 두 읽기만 기한을 늘린다 — 다른 요청은 10초 그대로.
const scannerPreparationReadTimeout = Duration(seconds: 60);

abstract interface class NamedStudentScanner {
  Future<ScannerSession> startNamedStudentScan(
    String targetId,
    String studentId, {
    required String profileId,
  });
}

abstract interface class ScannerService {
  Stream<ScannerEvent> get scannerEvents;
  Future<List<ScannerTarget>> listScannerTargets();
  Future<Map<String, dynamic>> scannerReadiness();
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  });
  Future<Map<String, dynamic>> cancelScannerSession(ScannerSession session);

  /// FB-10a 일시정지 요청. `pauseRequested` 응답은 수락일 뿐이고, 실제 멈춤은 `paused` 이벤트다.
  Future<ScannerSessionControl> pauseScannerSession(ScannerSession session);

  /// FB-10a 이어서. 받아들여지면 `resumed` 이벤트가 따른다. 대상 창이 준비되지 않으면 거절되어 `paused`에
  /// 남는다(사유 `targetMinimized`). 중지는 [cancelScannerSession]이다.
  Future<ScannerSessionControl> resumeScannerSession(ScannerSession session);
  Future<ScannerSessionSnapshot> scannerSnapshot(ScannerSession session);
  Future<ScannerCandidate> getScannerCandidate(
    ScannerSession session,
    String candidateId,
  );
  Future<ScannerCandidate> reviewScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate,
    Map<String, dynamic> payload, {
    required bool approve,
    required String reason,
    Map<int, int>? relationshipRanks,
    Set<String>? confirmedFields,
  });
  Future<ScannerCandidate> revalidateScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    Map<int, int>? relationshipRanks,
  });
  Future<ScannerUnresolvedSlots> scannerUnresolvedSlots(
    ScannerSession session,
    ScannerCandidate candidate,
  );
  Future<ScannerIdentityAssignmentResult> assignScannerIdentity(
    ScannerSession session,
    ScannerCandidate candidate, {
    required int slot,
    required String identity,
    required bool persist,
  });
  Future<Map<String, dynamic>> commitScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    required String profileId,
    required int expectedRepositoryRevision,
    required String idempotencyKey,
  });
}

/// R-25b-UI4: 상세 확인 기다림을 앱 쪽에서 그만두는 표지(카드가 화면에서 빠지거나 컨트롤러가 닫힐 때).
/// R-25b-UI4-XB(a97de2dc9): 백엔드가 상세 확인 작업(`check_id`)을 만든 뒤라면 그만둘 때 `scanner.review.cancel_detail`로 그 작업만
/// 멈추게 한다(한 번만, 결과를 기다리지 않음 — 실패해도 백엔드 타이머 최대 90초가 끝낸다).
class ScannerDetailReadToken {
  bool _cancelled = false;
  void Function()? _onCancel;

  bool get cancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final hook = _onCancel;
    _onCancel = null;
    hook?.call();
  }

  /// 백엔드 작업이 생겼다: 이미 그만뒀으면 바로, 아니면 그만둘 때 [hook]을 부른다.
  void _attach(void Function() hook) {
    if (_cancelled) {
      hook();
    } else {
      _onCancel = hook;
    }
  }

  /// 작업이 끝났다(결과 · 시간 초과): 그 뒤 그만둬도 보낼 것이 없다.
  void _detach() => _onCancel = null;
}

/// R-25b-UI4: [ScannerDetailReadToken]으로 기다림을 그만뒀다(사용자 오류가 아니다 — 보이지 않는다).
class ScannerDetailReadCancelled implements Exception {
  const ScannerDetailReadCancelled();

  @override
  String toString() => 'ScannerDetailReadCancelled';
}

/// B-3①(R-32, XB 확정 2026-11-25): 식별된 줄의 수량 조각 그림(지연 요청). 기존 [ScannerService] 대역을 깨지 않게 따로
/// 둔다 — 지원하지 않는 서비스는 검사기에 조각 자리를 그리지 않는다.
abstract interface class ScannerQuantityCropService {
  /// `scanner.review.quantity_crop {session_id, generation, candidate_id, candidate_revision, observed_slot}`. 정상 후보의
  /// 현재 revision에서 식별된 칸([observedSlot] ≥ 0)만 요청한다. 응답이 요청과 어긋나거나 상한을 넘으면
  /// [FormatException], 계약 오류는 [BackendRemoteException]이다.
  Future<ScannerQuantityCrop> scannerQuantityCrop(
    ScannerSession session,
    ScannerCandidate candidate,
    int observedSlot,
  );
}

abstract interface class ScannerInventoryDetailService {
  Future<String> readInventoryDetail(
    ScannerSession session,
    ScannerCandidate candidate,
    int slot, {
    ScannerDetailReadToken? token,
  });
}

class ScannerProtocolClient
    implements
        ScannerInventoryDetailService,
        ScannerQuantityCropService,
        ScannerService,
        NamedStudentScanner,
        ScannerReportService,
        ScannerReviewQueueService,
        ScannerRelationshipReviewService,
        ScannerInputSectionService {
  ScannerProtocolClient(
    this._client, {
    this.proposeSessionInput = false,
    this.proposeInventoryEvents = false,
  }) {
    _subscription = _client.events.listen(
      _handleEnvelope,
      onError: _events.addError,
    );
    _client.connection.addListener(_handleConnection);
  }
  final PlanningProtocolClient _client;

  /// R-42: 학생 · 인벤토리 시작에 `input_policy = session_input_v1`(+ `resume_effect_version`)을 싣는다. false(기본)면 지금
  /// 요청 그대로다(학생 `cooperative_sections_v1`, 인벤토리 옵션 없음). XB가 새 wire를 제품에서 보내기 전까지 켜지 않는다.
  final bool proposeSessionInput;

  /// R-89: 아이템 시작에 `inventory_events_version: 1`을 싣는다(칸을 누르지 않고 `input_finished` · `slot_read`를 받는다).
  /// false(기본)면 지금 요청 그대로다. 같은 값이 돌아와야 진행한다(SF1R `resume_effect_version`과 같은 협상).
  final bool proposeInventoryEvents;
  final StreamController<ScannerEvent> _events = StreamController.broadcast();
  final Map<String, ScannerEventCursor> _cursors = {};
  final Map<String, List<ScannerEvent>> _raceBuffer = {};
  bool _startPending = false;
  late final StreamSubscription<Map<String, dynamic>> _subscription;

  /// X5U: 시작한 세션(학생 스캔 방식 포함) · 가장 최근에 끝난 학생 · 인벤토리 세션.
  final Map<String, ScannerSession> _startedSessions = {};
  final ValueNotifier<ScannerSession?> _lastTerminal = ValueNotifier(null);

  @override
  Stream<ScannerEvent> get scannerEvents => _events.stream;

  @override
  ValueListenable<ScannerSession?> get lastTerminalScannerSession =>
      _lastTerminal;

  void _handleConnection() {
    if (_client.connection.value != BackendConnection.connected) {
      _cursors.clear();
      _raceBuffer.clear();
      _startPending = false;
      // 백엔드 process가 바뀌면 그 세션은 없다(신고할 수 없음).
      _startedSessions.clear();
      _lastTerminal.value = null;
    }
  }

  /// CP1b: opt-in 세션에만 오는 event인가(구간 event · 새 pause reason · `input_failure` version 2).
  static bool _needsInputPolicy(ScannerEvent event) =>
      event.eventKind.isInputSection ||
      (event.pauseReason?.isInputSection ?? false) ||
      event.resumeEffect != null ||
      event.inputFailure?.version == 2;

  /// R-42(XB 회신 #3 · #7 · #11): `session_input_v1` 세션이 받지 않는 값 — 구간 event, `user` · `game_input_detected` ·
  /// `target_minimized` 밖의 pause 사유(`input_detected` · 구간 사유 · SF1 (a) 사유), `reapprove`(재승인 상태 없음).
  /// `input_failure` version 2는 받는다.
  static bool _sessionInputMismatch(ScannerEvent event) =>
      event.eventKind.isInputSection ||
      !_sessionInputPauseReason(event.pauseReason) ||
      event.resumeEffect == ScannerResumeEffect.reapprove;

  /// `session_input_v1` 세션이 받는 pause 사유(없음 포함).
  static bool _sessionInputPauseReason(ScannerPauseReason? reason) =>
      ScannerPauseReason.sessionInputAllows(reason);

  /// R-42: `session_input_v1` 세션만 받는 값(게임 창 입력 대기 사유 · 자동 재개 사유).
  static bool _needsSessionInput(ScannerEvent event) =>
      (event.pauseReason?.isSessionInput ?? false) ||
      event.resumeReason != null;

  /// 이 세션이 받을 수 없는 정책 전용 값인가. C안(`cooperative_sections_v1`) 세션은 지금 규칙 그대로(새 값은 거절),
  /// `session_input_v1` 세션은 [_sessionInputMismatch]를 본다(`resume_effect` 유무는 [_resumeEffectMismatch]). 협상하지
  /// 않은 세션은 둘 다 거절한다.
  static bool _policyMismatch(ScannerSession? session, ScannerEvent event) {
    if (session?.sessionInput == true) return _sessionInputMismatch(event);
    return _needsSessionInput(event) ||
        (_needsInputPolicy(event) && session?.cooperativeInput != true);
  }

  /// SF1R: `resume_effect` opt-in 세션의 paused에는 값이 꼭 있고, 그 밖 세션의 event에는 없다(세션 기준 — schema만으로 못 막는다).
  static bool _resumeEffectMismatch(
    ScannerSession? session,
    ScannerEvent event,
  ) => session?.reportsResumeEffect == true
      ? event.eventKind == ScannerEventKind.paused && event.resumeEffect == null
      : event.resumeEffect != null;

  void _consume(ScannerEventCursor cursor, ScannerEvent event) {
    // CP1b: 협상하지 않은 세션의 새 event는 받지 않는다(protocol 층과 같은 규칙 — 여기서는 echo 확인까지 본다).
    // R-42: 정책마다 받는 값이 다르다([_policyMismatch]).
    if (_policyMismatch(_startedSessions[event.sessionId], event)) {
      _events.addError(
        FormatException(
          'Scanner input section event without input policy: '
          '${event.eventKind.wireName}',
        ),
      );
      return;
    }
    if (_resumeEffectMismatch(_startedSessions[event.sessionId], event)) {
      _events.addError(
        const FormatException('Scanner paused resume effect mismatch'),
      );
      return;
    }
    // R-89: 아이템 결과 이벤트는 신청 echo를 확인한 세션만 받는다.
    if (event.eventKind.isInventoryEvent &&
        _startedSessions[event.sessionId]?.reportsInventoryEvents != true) {
      _events.addError(
        FormatException(
          'Scanner inventory event without inventory events version: '
          '${event.eventKind.wireName}',
        ),
      );
      return;
    }
    final decision = cursor.consume(event);
    if (decision == ScannerEventDecision.accepted &&
        event.eventKind == ScannerEventKind.terminal &&
        event.kind != ScannerKind.tacticalLobby) {
      _lastTerminal.value =
          _startedSessions[event.sessionId] ??
          ScannerSession(
            id: event.sessionId,
            generation: event.generation,
            kind: event.kind,
          );
    }
    if (decision == ScannerEventDecision.accepted) _events.add(event);
    if (decision == ScannerEventDecision.snapshotRequired) {
      _events.addError(
        StateError('Scanner event sequence gap for ${event.sessionId}'),
      );
    }
  }

  void _handleEnvelope(Map<String, dynamic> envelope) {
    final event = ScannerEvent.fromEnvelope(envelope);
    final cursor = _cursors[event.sessionId];
    if (cursor == null) {
      if (_startPending) {
        _raceBuffer.putIfAbsent(event.sessionId, () => []).add(event);
      }
      return;
    }
    _consume(cursor, event);
  }

  @override
  Future<List<ScannerTarget>> listScannerTargets() async {
    final payload = await _client.send(
      'scanner.target.list',
      {},
      timeout: scannerPreparationReadTimeout,
    );
    return (payload['targets'] as List)
        .map(
          (item) =>
              ScannerTarget.fromWire(Map<String, dynamic>.from(item as Map)),
        )
        .toList();
  }

  @override
  Future<Map<String, dynamic>> scannerReadiness() => _client.send(
    'scanner.recognition.status',
    {},
    timeout: scannerPreparationReadTimeout,
  );

  @override
  Future<ScannerSession> startScannerSession(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    StudentScanMode studentScanMode = StudentScanMode.single,
    InventoryScanProfile? inventoryScanProfile,
  }) => _start(
    kind,
    targetId,
    profileId: profileId,
    studentScanMode: studentScanMode,
    inventoryScanProfile: inventoryScanProfile,
  );

  @override
  Future<ScannerSession> startNamedStudentScan(
    String targetId,
    String studentId, {
    required String profileId,
  }) => _start(
    ScannerKind.student,
    targetId,
    profileId: profileId,
    studentScanMode: StudentScanMode.single,
    namedStudent: studentId,
  );

  Future<ScannerSession> _start(
    ScannerKind kind,
    String targetId, {
    String? profileId,
    required StudentScanMode studentScanMode,
    InventoryScanProfile? inventoryScanProfile,
    String? namedStudent,
  }) async {
    // CP1b(사용자 결정 11-03): 실제 백엔드의 학생 스캔만 입력 전용 구간을 협상한다. 아이템 · 전술 로비는 옵션 없이
    // 지금과 같은 요청이다. 옛 서버가 옵션을 거부하면 오류 그대로 — 옵션을 빼고 다시 시작하지 않는다.
    // SF1R: 같은 학생 시작만 재개 결과 버전도 협상한다(그 밖 시작 요청은 바이트 그대로).
    // R-42: [proposeSessionInput]면 학생 · 인벤토리가 `session_input_v1`을 협상한다(C안 대신). 같은 값이 돌아와야 진행한다.
    final sessionInput =
        proposeSessionInput &&
        (kind == ScannerKind.student || kind == ScannerKind.inventory);
    final optIn = sessionInput || kind == ScannerKind.student;
    // R-89: 아이템만 결과 이벤트를 신청한다(정책 협상과 따로 — 같이 써도 된다).
    final inventoryEvents =
        proposeInventoryEvents && kind == ScannerKind.inventory;
    final policy = sessionInput
        ? scannerSessionInputPolicy
        : scannerCooperativeInputPolicy;
    _startPending = true;
    late final Map<String, dynamic> wire;
    try {
      wire = await _client.send('scanner.session.start', {
        'scan_kind': kind.wireName,
        'target_id': targetId,
        'profile_id': ?profileId,
        if (kind == ScannerKind.student)
          'student_scan_mode': studentScanMode.name,
        if (namedStudent != null)
          'student_identity_override': {'student_id': namedStudent},
        if (kind == ScannerKind.inventory && inventoryScanProfile != null)
          'inventory_scan_profile': inventoryScanProfile.wireName,
        // X2V: 학생 terminal 이벤트에 `termination`을 받는다(scanner-diagnostics-v1 — 학생 스캔에만 있다).
        if (kind == ScannerKind.student) 'include_diagnostics': true,
        if (optIn) 'input_policy': policy,
        if (optIn) 'resume_effect_version': scannerResumeEffectVersion,
        if (inventoryEvents)
          'inventory_events_version': scannerInventoryEventsVersion,
      });
    } finally {
      _startPending = false;
    }
    final started = ScannerSession.fromWire(wire);
    final echoedVersion = wire['resume_effect_version'];
    final negotiated = optIn
        ? wire['input_policy'] == policy &&
              echoedVersion is int &&
              echoedVersion == scannerResumeEffectVersion
        : !wire.containsKey('resume_effect_version');
    final echoedEvents = wire['inventory_events_version'];
    final eventsNegotiated = inventoryEvents
        ? echoedEvents is int && echoedEvents == scannerInventoryEventsVersion
        : !wire.containsKey('inventory_events_version');
    if (!negotiated || !eventsNegotiated) {
      // 협상 실패: 이 세션은 이어 가지 않는다. 취소를 요청하고(실패해도 오류는 협상 실패로 보인다) 오류를 낸다.
      _raceBuffer.remove(started.id);
      try {
        await _client.send('scanner.session.cancel', {
          'session_id': started.id,
          'generation': started.generation,
        });
      } on Object {
        // 취소 응답을 받지 못해도 협상 실패를 보인다.
      }
      throw ScannerInputPolicyException(
        !negotiated
            ? sessionInput
                  ? '입력 정책 협상에 실패해 스캔을 취소했습니다. 백엔드가 입력 정책을 확인해 주지 않았습니다.'
                  : '입력 전용 구간 협상에 실패해 스캔을 취소했습니다. 백엔드가 입력 정책을 확인해 주지 않았습니다.'
            : '아이템 결과 이벤트 협상에 실패해 스캔을 취소했습니다. 백엔드가 이벤트 버전을 확인해 주지 않았습니다.',
      );
    }
    final session = optIn || inventoryEvents
        ? ScannerSession(
            id: started.id,
            generation: started.generation,
            kind: started.kind,
            studentScanMode: started.studentScanMode,
            inputPolicy: optIn ? policy : null,
            resumeEffectVersion: optIn ? scannerResumeEffectVersion : null,
            inventoryEventsVersion: inventoryEvents
                ? scannerInventoryEventsVersion
                : null,
          )
        : started;
    final cursor = ScannerEventCursor(session.id, session.generation);
    _cursors[session.id] = cursor;
    _startedSessions[session.id] = session;
    final buffered = List<ScannerEvent>.from(
      _raceBuffer.remove(session.id) ?? const <ScannerEvent>[],
    )..sort((a, b) => a.sequence.compareTo(b.sequence));
    for (final event in buffered) {
      _consume(cursor, event);
    }
    return session;
  }

  @override
  Future<Map<String, dynamic>> cancelScannerSession(ScannerSession session) =>
      _client.send('scanner.session.cancel', {
        'session_id': session.id,
        'generation': session.generation,
      });
  @override
  Future<ScannerSessionControl> pauseScannerSession(
    ScannerSession session,
  ) async => _checkControlPolicy(
    session,
    ScannerSessionControl.fromWire(
      await _client.send('scanner.session.pause', {
        'session_id': session.id,
        'generation': session.generation,
      }),
    ),
  );
  @override
  Future<ScannerSessionControl> resumeScannerSession(
    ScannerSession session,
  ) async => _checkControlPolicy(
    session,
    ScannerSessionControl.fromWire(
      await _client.send('scanner.session.resume', {
        'session_id': session.id,
        'generation': session.generation,
      }),
    ),
  );

  /// CP1b · SF1 (a): opt-in 전용 pause reason은 opt-in 세션 응답에만 온다. SF1R: `resume_effect`도 세션 기준으로 본다 —
  /// opt-in 세션의 pause_requested · paused에는 꼭 있고, 그 밖 세션에는 없다.
  ScannerSessionControl _checkControlPolicy(
    ScannerSession session,
    ScannerSessionControl control,
  ) {
    // ⑥-b: `session_input_v1` 세션의 `input_focus_changed`는 자동 대기 사유다(아래 세션 사유 셋에서 본다).
    if ((control.reason?.isInputSection ?? false) &&
        !session.cooperativeInput &&
        !(session.sessionInput &&
            ScannerPauseReason.sessionInputAllows(control.reason))) {
      throw const FormatException(
        'Scanner input section pause reason without input policy',
      );
    }
    // R-42: 게임 창 입력 대기 사유는 `session_input_v1` 세션 응답에만 온다. 그 세션은 사유 셋(user · game_input_detected ·
    // target_minimized)과 재승인 없음(XB 회신 #3 · #7)을 지킨다.
    if ((control.reason?.isSessionInput ?? false) && !session.sessionInput) {
      throw const FormatException(
        'Scanner game input pause reason without session input policy',
      );
    }
    if (session.sessionInput &&
        (!_sessionInputPauseReason(control.reason) ||
            control.resumeEffect == ScannerResumeEffect.reapprove)) {
      throw const FormatException(
        'Scanner control value outside the session input policy',
      );
    }
    if (session.reportsResumeEffect
        ? _isScannerPausing(control.controlState) &&
              control.resumeEffect == null
        : control.resumeEffect != null) {
      throw const FormatException('Scanner control resume effect mismatch');
    }
    return control;
  }

  @override
  Future<ScannerInputReceipt> answerScannerInputSection(
    ScannerSession session, {
    required String leaseId,
    required ScannerInputDecision decision,
  }) async {
    if (!session.cooperativeInput) {
      throw StateError('Scanner session did not negotiate an input policy');
    }
    return ScannerInputReceipt.fromWire(
      await _client.send('scanner.session.input.answer', {
        'session_id': session.id,
        'generation': session.generation,
        'lease_id': leaseId,
        'decision': decision.wireName,
      }),
    );
  }

  @override
  Future<ScannerSessionSnapshot> scannerSnapshot(ScannerSession session) async {
    final snapshot = ScannerSessionSnapshot.fromWire(
      await _client.send('scanner.session.snapshot', {
        'session_id': session.id,
        'generation': session.generation,
        'include_diagnostics': true,
      }),
    );
    if (snapshot.sessionId != session.id ||
        snapshot.generation != session.generation ||
        snapshot.kind != session.kind) {
      throw const FormatException('Scanner snapshot session mismatch');
    }
    if (session.cooperativeInput) {
      // CP1b: opt-in snapshot은 같은 정책 echo와 `input_section` 키를 반드시 싣는다. 없거나 다르면 협상 실패 — 취소한다.
      // SF1R: 재개 결과 버전 echo도 세션이 협상한 값과 같아야 한다.
      if (snapshot.inputPolicy != scannerCooperativeInputPolicy ||
          !snapshot.hasInputSection ||
          snapshot.resumeEffectVersion != session.resumeEffectVersion) {
        try {
          await cancelScannerSession(session);
        } on Object {
          // 취소 응답을 받지 못해도 협상 실패를 보인다.
        }
        throw const ScannerInputPolicyException(
          '입력 전용 구간 협상이 어긋나 스캔을 취소했습니다. 진행 정보에 입력 정책이 없습니다.',
        );
      }
      // R-42: C안 세션은 새 정책 값을 받지 않는다(지금 규칙 그대로).
      if ((snapshot.reason?.isSessionInput ?? false) ||
          snapshot.events.any(_needsSessionInput)) {
        throw const FormatException(
          'Scanner snapshot session input fields without session input policy',
        );
      }
    } else if (session.sessionInput) {
      // R-42: 새 정책 snapshot도 같은 정책 echo · 재개 결과 버전을 싣고(없거나 다르면 협상 실패 — 취소), 구간은 없다(C안
      // `input_section`은 schema 짝 규칙대로 키만 null로 온다고 본다 — XB 확인 필요 목록).
      if (snapshot.inputPolicy != scannerSessionInputPolicy ||
          !snapshot.hasInputSection ||
          snapshot.resumeEffectVersion != session.resumeEffectVersion) {
        try {
          await cancelScannerSession(session);
        } on Object {
          // 취소 응답을 받지 못해도 협상 실패를 보인다.
        }
        throw const ScannerInputPolicyException(
          '입력 정책 협상이 어긋나 스캔을 취소했습니다. 진행 정보에 입력 정책이 없습니다.',
        );
      }
      // R-42(XB 회신 #3 · #7 · #11): 사유 셋 · 재승인 없음 · 구간 없음. `input_failure` version 2는 받는다.
      if (snapshot.inputSection != null ||
          !_sessionInputPauseReason(snapshot.reason) ||
          snapshot.resumeEffect == ScannerResumeEffect.reapprove ||
          snapshot.events.any(_sessionInputMismatch)) {
        throw const FormatException(
          'Scanner snapshot input section fields with session input policy',
        );
      }
    } else if (snapshot.inputPolicy != null ||
        snapshot.resumeEffectVersion != null ||
        snapshot.hasInputSection ||
        (snapshot.reason?.isInputSection ?? false) ||
        (snapshot.reason?.isSessionInput ?? false) ||
        snapshot.inputFailure?.version == 2 ||
        snapshot.events.any(_needsInputPolicy) ||
        snapshot.events.any(_needsSessionInput)) {
      throw const FormatException(
        'Scanner snapshot input section fields without input policy',
      );
    }
    // R-89: 신청한 아이템 세션 snapshot은 같은 버전 echo를 싣고, 그 밖 세션 snapshot에는 버전 · 결과 이벤트가 없다.
    if (session.reportsInventoryEvents
        ? snapshot.inventoryEventsVersion != scannerInventoryEventsVersion
        : snapshot.inventoryEventsVersion != null ||
              snapshot.events.any(
                (event) => event.eventKind.isInventoryEvent,
              )) {
      throw const FormatException(
        'Scanner snapshot inventory events version mismatch',
      );
    }
    _cursors[session.id]?.reconcile(
      sequence: snapshot.lastSequence,
      isTerminal: snapshot.terminal != null,
    );
    return snapshot;
  }

  @override
  Future<ScannerCandidate> getScannerCandidate(
    ScannerSession session,
    String candidateId,
  ) async => ScannerCandidate.fromWire(
    Map<String, dynamic>.from(
      (await _client.send('scanner.candidate.get', {
            'session_id': session.id,
            'generation': session.generation,
            'candidate_id': candidateId,
          }))['candidate']
          as Map,
    ),
  );
  @override
  Future<ScannerCandidate> reviewScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate,
    Map<String, dynamic> payload, {
    required bool approve,
    required String reason,
    Map<int, int>? relationshipRanks,
    Set<String>? confirmedFields,
    Set<int>? relationshipUnownedIds,
  }) async => ScannerCandidate.fromWire(
    Map<String, dynamic>.from(
      (await _client.send('scanner.candidate.review', {
            'session_id': session.id,
            'generation': session.generation,
            'candidate_id': candidate.id,
            'expected_candidate_revision': candidate.revision,
            'candidate_payload': payload,
            'approve': approve,
            'reason': reason,
            if (confirmedFields != null)
              'confirmed_fields': confirmedFields.toList()..sort(),
            ...scannerRelationshipAnswerWire(
              relationshipRanks,
              relationshipUnownedIds,
            ),
          }))['candidate']
          as Map,
    ),
  );
  @override
  Future<ScannerCandidate> revalidateScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    Map<int, int>? relationshipRanks,
    Set<int>? relationshipUnownedIds,
  }) async => ScannerCandidate.fromWire(
    Map<String, dynamic>.from(
      (await _client.send('scanner.candidate.revalidate', {
            'session_id': session.id,
            'generation': session.generation,
            'candidate_id': candidate.id,
            'expected_candidate_revision': candidate.revision,
            ...scannerRelationshipAnswerWire(
              relationshipRanks,
              relationshipUnownedIds,
            ),
          }))['candidate']
          as Map,
    ),
  );
  @override
  Future<ScannerCandidate> reviewScannerCandidateRelationships(
    ScannerSession session,
    ScannerCandidate candidate,
    Map<String, dynamic> payload, {
    required bool approve,
    required String reason,
    required Map<int, int> relationshipRanks,
    required Set<int> relationshipUnownedIds,
    Set<String>? confirmedFields,
  }) => reviewScannerCandidate(
    session,
    candidate,
    payload,
    approve: approve,
    reason: reason,
    relationshipRanks: relationshipRanks,
    confirmedFields: confirmedFields,
    relationshipUnownedIds: relationshipUnownedIds,
  );
  @override
  Future<ScannerCandidate> revalidateScannerCandidateRelationships(
    ScannerSession session,
    ScannerCandidate candidate, {
    required Map<int, int> relationshipRanks,
    required Set<int> relationshipUnownedIds,
  }) => revalidateScannerCandidate(
    session,
    candidate,
    relationshipRanks: relationshipRanks,
    relationshipUnownedIds: relationshipUnownedIds,
  );
  @override
  Future<ScannerUnresolvedSlots> scannerUnresolvedSlots(
    ScannerSession session,
    ScannerCandidate candidate,
  ) async => ScannerUnresolvedSlots.fromWire(
    await _client.send('scanner.review.unresolved_slots', {
      'session_id': session.id,
      'generation': session.generation,
      'candidate_id': candidate.id,
    }),
  );
  @override
  Future<ScannerQuantityCrop> scannerQuantityCrop(
    ScannerSession session,
    ScannerCandidate candidate,
    int observedSlot,
  ) async {
    if (observedSlot < 0) {
      throw ArgumentError.value(observedSlot, 'observedSlot');
    }
    return ScannerQuantityCrop.fromWire(
      await _client.send('scanner.review.quantity_crop', {
        'session_id': session.id,
        'generation': session.generation,
        'candidate_id': candidate.id,
        'candidate_revision': candidate.revision,
        'observed_slot': observedSlot,
      }),
      candidateId: candidate.id,
      candidateRevision: candidate.revision,
      observedSlot: observedSlot,
    );
  }

  @override
  Future<String> readInventoryDetail(
    ScannerSession session,
    ScannerCandidate candidate,
    int slot, {
    ScannerDetailReadToken? token,
  }) async {
    final request = <String, dynamic>{
      'session_id': session.id,
      'generation': session.generation,
      'candidate_id': candidate.id,
      'expected_candidate_revision': candidate.revision,
      'slot': slot,
    };
    final deadline = Stopwatch()..start();
    while (deadline.elapsed < const Duration(seconds: 100)) {
      if (token?.cancelled ?? false) throw const ScannerDetailReadCancelled();
      final result = await _client.send('scanner.review.read_detail', request);
      if (result['identity'] case final String identity) {
        token?._detach();
        if (token?.cancelled ?? false) throw const ScannerDetailReadCancelled();
        return identity;
      }
      final checkId = result['check_id'] as String;
      if (request['check_id'] == null) {
        token?._attach(() => _cancelDetail(session, checkId));
      }
      if (token?.cancelled ?? false) throw const ScannerDetailReadCancelled();
      request['check_id'] = checkId;
      await Future<void>.delayed(const Duration(milliseconds: 450));
    }
    token?._detach();
    throw TimeoutException('게임 상세 확인 시간이 초과됐습니다.');
  }

  /// R-25b-UI4-XB: 상세 확인 한 건만 멈추라고 알린다(응답 · 오류를 기다리거나 보이지 않는다).
  void _cancelDetail(ScannerSession session, String checkId) {
    unawaited(
      _client
          .send('scanner.review.cancel_detail', {
            'session_id': session.id,
            'generation': session.generation,
            'check_id': checkId,
          })
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  @override
  Future<ScannerIdentityAssignmentResult> assignScannerIdentity(
    ScannerSession session,
    ScannerCandidate candidate, {
    required int slot,
    required String identity,
    required bool persist,
  }) async => ScannerIdentityAssignmentResult.fromWire(
    await _client.send('scanner.review.assign_identity', {
      'session_id': session.id,
      'generation': session.generation,
      'candidate_id': candidate.id,
      'expected_candidate_revision': candidate.revision,
      'slot': slot,
      'identity': identity,
      'persist': persist,
    }),
  );
  @override
  Future<Map<String, dynamic>> commitScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    required String profileId,
    required int expectedRepositoryRevision,
    required String idempotencyKey,
  }) => _client.send('scanner.candidate.commit', {
    'session_id': session.id,
    'generation': session.generation,
    'candidate_id': candidate.id,
    'candidate_revision': candidate.revision,
    'profile_id': profileId,
    'expected_repository_revision': expectedRepositoryRevision,
    'idempotency_key': idempotencyKey,
  });

  @override
  Future<ScannerDeferResult> deferScannerCandidate(
    ScannerSession session,
    ScannerCandidate candidate, {
    required String profileId,
    required int expectedRepositoryRevision,
    required String idempotencyKey,
  }) async {
    final result = ScannerDeferResult.fromWire(
      await _client.send('scanner.candidate.defer', {
        'session_id': session.id,
        'generation': session.generation,
        'candidate_id': candidate.id,
        'candidate_revision': candidate.revision,
        'profile_id': profileId,
        'expected_repository_revision': expectedRepositoryRevision,
        'idempotency_key': idempotencyKey,
      }),
    );
    if (result.candidateId != candidate.id ||
        result.candidateRevision != candidate.revision ||
        result.profileId != profileId) {
      throw const FormatException('Scanner defer response mismatch');
    }
    return result;
  }

  @override
  Future<ScannerPendingReview> pendingScannerReview(String profileId) async {
    final result = ScannerPendingReview.fromWire(
      await _client.send('scanner.review.pending', {'profile_id': profileId}),
    );
    if (result.profileId != profileId) {
      throw const FormatException('Scanner pending review profile mismatch');
    }
    return result;
  }

  @override
  Future<ScannerReportSummary> scannerReportSummary(
    ScannerSession session,
  ) async {
    final summary = ScannerReportSummary.fromWire(
      await _client.send('scanner.report.summary', {
        'session_id': session.id,
        'generation': session.generation,
        'include_diagnostics': true,
      }),
    );
    // DG1: 인식 진단은 이 세션 generation의 것만 받는다.
    if (!(summary.diagnostics?.recognitionMatches(session) ?? true)) {
      throw const FormatException(
        'Scan report summary recognition generation mismatch',
      );
    }
    // IPD1: 첫 메뉴 열기 기록은 이 인벤토리 세션 generation의 것만 받는다.
    if (!(summary.diagnostics?.inventoryPreparationMatches(session) ?? true)) {
      throw const FormatException(
        'Scan report summary inventory preparation session mismatch',
      );
    }
    return summary;
  }

  @override
  Future<ScannerReportExport> exportScannerReport(
    ScannerReportRequest request,
  ) async {
    final payload = request.toWire();
    return ScannerReportExport.fromWire(
      await _client.send('scanner.report.export', payload),
    )..checkRequest(request);
  }

  Future<void> dispose() async {
    _client.connection.removeListener(_handleConnection);
    await _subscription.cancel();
    _cursors.clear();
    _raceBuffer.clear();
    _startedSessions.clear();
    _lastTerminal.dispose();
    await _events.close();
  }
}
