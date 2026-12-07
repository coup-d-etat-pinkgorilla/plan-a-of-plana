// SF1 ③(XB 실기 2026-11-04 01:57) · IFG1 · IFG2(사용자 결정 2026-11-07): 플래너(지금 전경 프로세스)가 **현재 backend 자식
// 프로세스 하나에만** Windows `AllowSetForegroundWindow` 권한을 넘긴다. 공개 scanner wire는 바꾸지 않는다. 부르는 자리는
// `ScanSessionController._grantForeground` 하나이고, 그것을 부르는 때는 넷이다(11-24 주석 정리):
//   1. 입력 전용 구간 '승인'을 보내기 직전(SF1).
//   2. 아이템 세션을 시작할 때 — 큐 첫 종류는 창 붙이기보다 먼저(IFG1 · IFG2).
//   3. 아이템 세션 '이어서' 직전(RFG1, 사용자 결정 2026-11-09).
//   4. 검토 화면의 아이템 상세 확인을 시작하기 직전(R-25b).
//
// - 호출은 runner(`windows/runner/flutter_window.cpp`)의 `ba_planner/window_dock` 채널 `allow_backend_foreground`({pid})다.
//   runner가 확인한다(IFG4: 전경 판정은 runner 하나): 플래너가 전경인지, pid가 플래너의 직계 자식인지, 그 자식이 Python launcher(`py.exe` ·
//   venv 리다이렉터 `python.exe`)면 그 직계 자식 interpreter가 정확히 하나인지(사용자 결정 1). PID는 늘 하나이고 `ASFW_ANY`는
//   보내지도 부르지도 않는다. 시스템 설정 변경 · 키 입력 같은 전경 제한 우회는 없다.
// - 결과(성공/실패 · GetLastError)는 진단 기록에 남기고(승인 경로는 화면 진단 줄에도), 실패해도 승인 · 세션 시작 · 이어서 ·
//   상세 확인은 그대로 한다.
//   승인 경로는 백엔드가 안전 중단한다.
// - PID 값은 화면 · 진단 기록에 쓰지 않는다(결과 코드 · 대상 종류 · 오류 번호만).
// - IFG3(XB IFG2 실기 2026-11-07 18:44): 진단 줄에 거부 위치(`check`) · 그 순간 앱 상태(`lifecycle`) · 앞 창 분류(`owner`)를
//   덧붙인다. 앞 창 분류는 runner 응답의 `foreground_owner`다. PID · 창 제목 · 클래스 · 프로세스 이름은 쓰지 않는다.
// - IFG4(XB IFG3 스캔 탭 실기 2026-11-07 21:57 — 앞 창은 플래너였는데 앱 상태 inactive로 앱 사전 검사가 거부, 사용자 결정
//   2026-11-07): 플래너가 앞 창인지는 runner의 확인(앞 창 소유 프로세스 == 플래너) **하나로** 정한다. 앱 상태는 진단 줄에
//   기록만 하고 판정에 쓰지 않는다 — 현재 PID가 있고 꼴이 맞으면 언제나 runner를 한 번 부른다.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'backend_process.dart';

/// `ASFW_ANY`(모든 프로세스) — 절대 보내지 않는다.
const foregroundGrantAnyProcess = 0xFFFFFFFF;

/// runner 응답을 기다리는 최대 시간. 넘으면 권한 없이 승인을 보내거나 세션을 시작한다.
const foregroundGrantTimeout = Duration(seconds: 1);

/// 권한을 넘길 수 있는 PID 꼴(양수 · DWORD 범위 · `ASFW_ANY` 아님).
bool isValidForegroundGrantPid(int pid) =>
    pid > 0 && pid < foregroundGrantAnyProcess;

/// 권한 전달 결과. runner가 답하는 코드 8개와 앱이 runner에 가기 전 · 응답 문제로 정하는 코드 4개.
enum ForegroundGrantCode {
  /// runner: `AllowSetForegroundWindow` 성공.
  granted('granted', runner: true),

  /// runner: 불렀지만 실패(GetLastError).
  allowFailed('allow_failed', runner: true),

  /// runner: 플래너가 전경이 아니다(앞 창 소유 프로세스가 플래너가 아님 — 호출 0).
  notForeground('not_foreground', runner: true),

  /// runner: pid 꼴이 맞지 않다(호출 0).
  invalidPid('invalid_pid', runner: true),

  /// runner: pid가 플래너의 직계 자식이 아니다(호출 0).
  notChild('not_child', runner: true),

  /// runner: launcher인데 직계 자식 interpreter가 없다(호출 0).
  interpreterNotFound('interpreter_not_found', runner: true),

  /// runner: launcher인데 직계 자식이 둘 이상이다(호출 0).
  interpreterAmbiguous('interpreter_ambiguous', runner: true),

  /// runner: 프로세스 목록 · 실행 파일 · 생성 시각을 읽지 못했다(호출 0).
  queryFailed('query_failed', runner: true),

  /// 앱: 지금 연결된 backend PID가 없다(Mock · 연결 전 · 끊김 · 재시작 중 · 끝난 프로세스 — 채널 호출 0).
  noProcess('no_process'),

  /// 앱: 채널이 없거나 오류로 답했다.
  unavailable('unavailable'),

  /// 앱: [foregroundGrantTimeout] 안에 답이 없었다.
  timeout('timeout'),

  /// 앱: runner 응답 꼴이 맞지 않다.
  invalidResponse('invalid_response');

  const ForegroundGrantCode(this.wireName, {this.runner = false});
  final String wireName;

  /// runner가 보낼 수 있는 코드인가.
  final bool runner;
}

/// 권한을 받은 프로세스 종류(runner 응답 `target`).
enum ForegroundGrantTarget {
  /// Dart가 넘긴 PID 자체(launcher가 아닌 interpreter).
  self('self'),

  /// launcher의 직계 자식 interpreter 하나.
  child('child'),

  /// 부르지 않았다.
  none('none');

  const ForegroundGrantTarget(this.wireName);
  final String wireName;
}

/// IFG3: 결과를 정한 곳(진단 줄 `check`). IFG4: 닫힌 값 `runner` · `none`(앱 사전 검사 없음).
enum ForegroundGrantCheck {
  /// runner가 답했다.
  runner('runner'),

  /// 그 밖(`no_process` · `timeout` · `unavailable` · `invalid_response`).
  none('none');

  const ForegroundGrantCheck(this.wireName);
  final String wireName;
}

/// IFG3: 앞 창 소유 프로세스 분류(runner `foreground_owner`). PID · 창 제목 · 클래스 · 프로세스 이름은 담지 않는다.
enum ForegroundOwner {
  /// 플래너 자신.
  planner('planner', runner: true),

  /// 다른 프로세스.
  other('other', runner: true),

  /// 앞 창이 없다.
  none('none', runner: true),

  /// 모른다(runner가 답하지 않은 결과 — `no_process` · `timeout` · `unavailable` · `invalid_response`). runner는 보내지 않는다.
  unknown('unknown');

  const ForegroundOwner(this.wireName, {this.runner = false});
  final String wireName;

  /// runner가 보낼 수 있는 값인가.
  final bool runner;

  /// runner 값 하나(닫힌 집합 planner · other · none). 밖이면 null.
  static ForegroundOwner? fromRunner(Object? value) => ForegroundOwner.values
      .where((item) => item.runner && item.wireName == value)
      .firstOrNull;
}

/// runner 권한 응답의 앞 창 분류 key.
const foregroundOwnerKey = 'foreground_owner';

/// IFG3: 진단 줄의 앱 상태 이름(AppLifecycleState 이름, 모르면 `unknown`). IFG4: 기록만 하고 판정에 쓰지 않는다.
String foregroundLifecycleName(AppLifecycleState? state) =>
    state?.name ?? 'unknown';

const _grantResponseKeys = {
  'code',
  'granted',
  'target',
  'last_error',
  foregroundOwnerKey,
};

/// 권한 전달 한 번의 결과.
@immutable
class ForegroundGrantResult {
  const ForegroundGrantResult(
    this.code, {
    this.target = ForegroundGrantTarget.none,
    this.lastError = 0,
    this.check = ForegroundGrantCheck.none,
    this.lifecycle,
    this.owner = ForegroundOwner.unknown,
  });

  /// runner 응답(정확 5키: code · granted · target · last_error · foreground_owner). 꼴이 어긋나거나 `foreground_owner`가
  /// 닫힌 집합(planner · other · none) 밖이면 [FormatException]. code와의 정합은 보지 않는다(사용자 결정 2026-11-07).
  factory ForegroundGrantResult.fromWire(Map<String, dynamic>? wire) {
    if (wire == null ||
        wire.length != _grantResponseKeys.length ||
        !wire.keys.toSet().containsAll(_grantResponseKeys)) {
      throw const FormatException('Invalid foreground grant response keys');
    }
    final code = ForegroundGrantCode.values
        .where((item) => item.runner && item.wireName == wire['code'])
        .firstOrNull;
    final target = ForegroundGrantTarget.values
        .where((item) => item.wireName == wire['target'])
        .firstOrNull;
    final granted = wire['granted'];
    final lastError = wire['last_error'];
    final owner = ForegroundOwner.fromRunner(wire[foregroundOwnerKey]);
    final called =
        code == ForegroundGrantCode.granted ||
        code == ForegroundGrantCode.allowFailed;
    if (code == null ||
        target == null ||
        owner == null ||
        granted is! bool ||
        granted != (code == ForegroundGrantCode.granted) ||
        lastError is! int ||
        lastError < 0 ||
        lastError > foregroundGrantAnyProcess ||
        (code != ForegroundGrantCode.allowFailed && lastError != 0) ||
        (called != (target != ForegroundGrantTarget.none))) {
      throw const FormatException('Invalid foreground grant response');
    }
    return ForegroundGrantResult(
      code,
      target: target,
      lastError: lastError,
      check: ForegroundGrantCheck.runner,
      owner: owner,
    );
  }

  final ForegroundGrantCode code;
  final ForegroundGrantTarget target;

  /// `allow_failed`의 GetLastError(그 밖은 0).
  final int lastError;

  /// IFG3: 결과를 정한 곳.
  final ForegroundGrantCheck check;

  /// IFG3: 요청 순간 앱 상태(모르면 null = `unknown`). IFG4: 진단 기록만(판정에 쓰지 않는다).
  final AppLifecycleState? lifecycle;

  /// IFG3: 앞 창 분류(runner 응답 값, runner가 답하지 않았으면 `unknown`).
  final ForegroundOwner owner;

  bool get granted => code == ForegroundGrantCode.granted;

  /// runner가 `AllowSetForegroundWindow`를 실제로 불렀는가.
  bool get called =>
      code == ForegroundGrantCode.granted ||
      code == ForegroundGrantCode.allowFailed;

  /// 진단 기록 한 줄(PID 값 없음). 기존 세 필드 뒤에 IFG3 세 필드를 붙인다.
  String get diagnosticLine =>
      'foreground_grant code=${code.wireName} target=${target.wireName}'
      ' last_error=$lastError check=${check.wireName}'
      ' lifecycle=${foregroundLifecycleName(lifecycle)} owner=${owner.wireName}';

  /// 같은 결과에 거부 위치 · 앱 상태를 붙인 사본(앞 창 분류는 그대로).
  ForegroundGrantResult _at(
    ForegroundGrantCheck check,
    AppLifecycleState? lifecycle,
  ) => ForegroundGrantResult(
    code,
    target: target,
    lastError: lastError,
    check: check,
    lifecycle: lifecycle,
    owner: owner,
  );

  @override
  bool operator ==(Object other) =>
      other is ForegroundGrantResult &&
      other.code == code &&
      other.target == target &&
      other.lastError == lastError &&
      other.check == check &&
      other.lifecycle == lifecycle &&
      other.owner == owner;

  @override
  int get hashCode =>
      Object.hash(code, target, lastError, check, lifecycle, owner);

  @override
  String toString() => diagnosticLine;
}

/// 전경 권한을 넘기는 곳(앱 = runner 채널, 시험 = 가짜).
abstract interface class ForegroundGrantService {
  Future<ForegroundGrantResult> allowBackendForeground(int pid);
}

/// runner 채널(`ba_planner/window_dock`, 창 붙이기와 같은 채널의 다른 메서드).
class WindowsForegroundGrantService implements ForegroundGrantService {
  const WindowsForegroundGrantService();

  static const _channel = MethodChannel('ba_planner/window_dock');

  /// runner 메서드 이름(`flutter_window.cpp` `kAllowBackendForeground`).
  static const method = 'allow_backend_foreground';

  @override
  Future<ForegroundGrantResult> allowBackendForeground(int pid) async =>
      ForegroundGrantResult.fromWire(
        await _channel.invokeMapMethod<String, dynamic>(method, {'pid': pid}),
      );
}

/// 지금 연결된 backend 자식 프로세스를 아는 서비스(실제 백엔드 [ProcessAppService]만).
abstract interface class BackendProcessIdentityService {
  /// 지금 연결된 backend 자식 프로세스 PID. 연결 전 · 끊김 · 재시작 중 · 끝난 프로세스면 null.
  int? get currentBackendProcessId;
}

/// 실제 프로세스 handle의 PID(시험 가짜 handle은 null).
int? defaultBackendPidOf(BackendProcessHandle handle) =>
    handle is IoBackendProcessHandle ? handle.pid : null;

/// backend starter가 만든 handle을 감싸 가장 최근 프로세스의 PID를 기억한다. 그 프로세스가 끝나면(exitCode) 잊고, 새
/// 프로세스가 시작되면 바꾼다 — 재시작 뒤 옛 PID는 남지 않는다.
class BackendPidTracker {
  BackendPidTracker({int? Function(BackendProcessHandle handle)? pidOf})
    : _pidOf = pidOf ?? defaultBackendPidOf;

  final int? Function(BackendProcessHandle handle) _pidOf;
  BackendProcessHandle? _handle;
  int? _pid;

  /// 가장 최근에 시작해 아직 끝나지 않은 프로세스의 PID. 없으면 null.
  int? get pid => _pid;

  /// [started] handle을 기억하고 그대로 돌려준다(starter 감싸기).
  Future<BackendProcessHandle> track(
    Future<BackendProcessHandle> started,
  ) async {
    final handle = await started;
    final pid = _pidOf(handle);
    _handle = handle;
    _pid = pid != null && isValidForegroundGrantPid(pid) ? pid : null;
    unawaited(
      handle.exitCode.then<void>(
        (_) => _forget(handle),
        onError: (Object _) => _forget(handle),
      ),
    );
    return handle;
  }

  void _forget(BackendProcessHandle handle) {
    if (!identical(_handle, handle)) return;
    _handle = null;
    _pid = null;
  }
}

/// IFG3: 지금 앱 상태(진단 줄의 출처 — IFG4: 판정에 쓰지 않는다). 모르면 null.
AppLifecycleState? defaultPlannerLifecycle() =>
    SchedulerBinding.instance.lifecycleState;

/// 승인 직전 · 아이템 세션 시작 앞(큐 첫 종류는 창 붙이기보다 먼저) 전경 권한 요청 한 번. 현재 PID가 없거나 꼴이 틀리면 권한
/// 채널을 부르지 않는다(`no_process`). IFG4: 그 밖에는 앱 상태와 상관없이 runner를 한 번 부르고, 플래너가 앞 창인지는 runner의
/// 확인 하나로 정한다(아니면 runner가 `not_foreground`). 채널 오류 · 시간 초과 · 응답 꼴 오류는 결과 코드로 바꾼다(던지지 않는다
/// — 승인 · 세션 시작은 그대로 한다). IFG3: [lifecycle]은 요청 순간 앱 상태(진단 줄에만 쓴다).
Future<ForegroundGrantResult> requestBackendForeground({
  required BackendProcessIdentityService? identity,
  required ForegroundGrantService grants,
  AppLifecycleState? lifecycle,
  Duration limit = foregroundGrantTimeout,
}) async {
  final pid = identity?.currentBackendProcessId;
  if (pid == null || !isValidForegroundGrantPid(pid)) {
    return ForegroundGrantResult(
      ForegroundGrantCode.noProcess,
      lifecycle: lifecycle,
    );
  }
  try {
    final result = await grants.allowBackendForeground(pid).timeout(limit);
    return result._at(ForegroundGrantCheck.runner, lifecycle);
  } on TimeoutException {
    return ForegroundGrantResult(
      ForegroundGrantCode.timeout,
      lifecycle: lifecycle,
    );
  } on MissingPluginException {
    return ForegroundGrantResult(
      ForegroundGrantCode.unavailable,
      lifecycle: lifecycle,
    );
  } on PlatformException {
    return ForegroundGrantResult(
      ForegroundGrantCode.unavailable,
      lifecycle: lifecycle,
    );
  } on FormatException {
    return ForegroundGrantResult(
      ForegroundGrantCode.invalidResponse,
      lifecycle: lifecycle,
    );
  }
}
