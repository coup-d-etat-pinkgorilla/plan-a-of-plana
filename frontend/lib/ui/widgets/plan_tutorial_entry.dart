// F3c-5: 계획 탭의 튜토리얼 진입점(FD-182, 대본 장면 `context`의 "바탕 계획 만들기 …").
//
// 튜토리얼 세션(`tutorial_host`)이 계획 대사 장면에 들어가면 [PlanTutorialEntry.open]으로 계획 탭 안 모드를 요청한다.
// - 08 계획 만들기 1(학생 고르기): 새 시나리오 흐름을 대본 7명(7-1 카드 `why`)을 고른 채 연다. 계획 화면이 이미 가진
//   이동 의도(`PlanNavigationIntent.students`)로 넘긴다([PlanTutorialNavigation]).
// - 08c 계획 만들기 2 · 08g 마키 탭(7-2b 카드의 학생) · 08d~08f 계획 만들기 3 · 09 계획 만들기 4: 열린 흐름의 단계를
//   옮긴다(`PlanFlowWorkspace`가 [planTutorialFlowStep] · [planTutorialFocusName]을 읽는다). 09에서 저장 이름 칸을 대본
//   이름(7-6 `why`의 따옴표, [planTutorialScenarioName])으로 채운다.
// - 09c 시나리오 목록 · 09d 나란히 비교: 7-6 저장(시나리오 보기로 이동)과 8단계(사용자의 '나란히 비교')가 연다 — 요청은
//   기록만 한다.
// - 08d 계획 만들기 3(F3c-6, 사용자 결정 2026-10-21 — FD-182 보충 ⑥): 순서 보드를 칸 3개(1 · 2 · 3순위)로 시작한다
//   ([planTutorialEnsureOrderSlots]).
// - 08 흐름 열기 재시도(X2T, X2 PC방 1차 실기 — 사용자 결정 2026-10-29 "재시도 + 안내"): 학생 목록 읽기나 흐름 열기가
//   실패하거나 [planTutorialOpenTimeout] 안에 끝나지 않으면 자동으로 한 번 더 연다. 그래도 안 되면
//   [PlanTutorialEntry.openFailed] — 7-1 카드가 안내와 '다시 시도'(강조 대상 [planTutorialRetryTarget])를 보이고, 누르면
//   같은 요청을 다시 보낸다.
// - 08 기다림(X2U, 알파-1.1 X2-4 — 사용자 결정 2026-10-31 "기다리는 동안 진행 줄 · 10초에 '다시 시도'"): 08 요청부터
//   흐름이 열릴 때까지 [PlanTutorialEntry.opening] — 7-1 카드가 진행 줄을 보인다. [planTutorialSlowAfter]가 지나도 안
//   열리면 [PlanTutorialEntry.openSlow] — 카드가 이유 한 줄과 '다시 시도'를 보인다(자동 재시도는 그대로 돈다). 늦게라도
//   열리면 둘 다 풀린다.
// 튜토리얼이 꺼져 있으면(세션 없음 · 요청 없음) 계획 탭은 예전과 같다.
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../services/app_service.dart';
import '../app_section.dart';
import '../models/plan_flow_draft.dart' show PlanFlowStep;
import '../models/plan_flow_order_editor.dart' show PlanFlowOrderEditor;
import '../navigation/app_navigation_intent.dart';
import '../tutorial/tutorial_script.dart';
import '../tutorial_host/tutorial_session.dart' show TutorialHostScope;
import 'plan_flow_tutorial_watch.dart' show PlanFlowTutorialScript;

/// 계획 탭 안 모드(대본 장면 바탕).
enum PlanTutorialMode {
  /// 계획 만들기 1 · 학생 고르기(대본 7명을 고른 채).
  students,

  /// 계획 만들기 2 · 목표 정하기.
  goals,

  /// 계획 만들기 2 · 마키 탭.
  goalsMaki,

  /// 계획 만들기 3 · 단계 순서.
  order,

  /// 계획 만들기 4 · 저장(이름 칸 = 대본 시나리오 이름).
  save,

  /// 시나리오 목록(저장 뒤 '시나리오 보기로 이동').
  scenarioList,

  /// 나란히 비교(8단계 뒤).
  compare,
}

/// 대사 장면 → 계획 탭 모드(대본 `context`의 "바탕 …").
const planTutorialSceneModes = <String, PlanTutorialMode>{
  'plana-08': PlanTutorialMode.students,
  'plana-08c': PlanTutorialMode.goals,
  'plana-08g': PlanTutorialMode.goalsMaki,
  'plana-08d': PlanTutorialMode.order,
  'plana-08e': PlanTutorialMode.order,
  'plana-08f': PlanTutorialMode.order,
  'plana-09': PlanTutorialMode.save,
  'plana-09c': PlanTutorialMode.scenarioList,
  'plana-09d': PlanTutorialMode.compare,
};

/// 흐름을 옮길 단계(흐름 밖 모드는 null).
PlanFlowStep? planTutorialFlowStep(PlanTutorialMode mode) => switch (mode) {
  PlanTutorialMode.goals || PlanTutorialMode.goalsMaki => PlanFlowStep.goals,
  PlanTutorialMode.order => PlanFlowStep.order,
  PlanTutorialMode.save => PlanFlowStep.save,
  PlanTutorialMode.students ||
  PlanTutorialMode.scenarioList ||
  PlanTutorialMode.compare => null,
};

/// 목표 정하기에서 열 학생 이름(대본 7-2b 카드 "마키 1단계 …"의 학생). 없으면 null.
String? planTutorialFocusName(
  PlanTutorialMode mode, [
  Map<String, TutorialStep> steps = tutorialSteps,
]) => mode == PlanTutorialMode.goalsMaki
    ? PlanFlowTutorialScript.parse(
        steps,
      ).stageGoals[TutorialSignals.planMakiStage1Set]?.card.name
    : null;

/// 7-6 저장 이름(카드 `why`의 첫 따옴표 — '총력전 비나 대비'). 읽지 못하면 null.
String? planTutorialScenarioName([
  Map<String, TutorialStep> steps = tutorialSteps,
]) {
  for (final step in steps.values) {
    if (step.completeSignal != TutorialSignals.planSavedAsScenario) continue;
    return RegExp(r"'([^']+)'").firstMatch(step.why ?? '')?.group(1);
  }
  return null;
}

/// 7-3 순서 보드의 처음 칸 수(사용자 결정 2026-10-21 — FD-182 보충 ⑥, 시안 Plana-08 레일 "순서 3칸").
const planTutorialOrderSlots = 3;

/// 튜토리얼이면(세션의 계획 요청이 있음) 3단계 순서 보드를 칸 [planTutorialOrderSlots]개로 시작한다: 칸에 넣은 뒤 칸이
/// 모자라면 빈 칸을 더한다(빈 칸은 저장할 때 빠진다, FD-071). 튜토리얼이 아니면 아무것도 하지 않는다.
void planTutorialEnsureOrderSlots(
  BuildContext context,
  PlanFlowOrderEditor editor,
) {
  if (PlanTutorialEntry.of(context)?.request == null) return;
  for (
    var count = editor.draft.phases.length;
    count < planTutorialOrderSlots;
    count++
  ) {
    editor.addPhase();
  }
}

/// 08 학생 고르기 흐름 열기 한 번을 기다리는 시간(X2T): 새 PC의 첫 요청은 느리다(실제 서비스 요청 시간 제한 10초 ·
/// 학생 목록 → 계정 상태 → 학생 목록). 넘으면 늦은 것으로 보고 다시 연다(늦은 응답은 버린다).
const planTutorialOpenTimeout = Duration(seconds: 30);

/// 자동 재시도 전에 쉬는 시간(X2T).
const planTutorialRetryDelay = Duration(seconds: 2);

/// 자동으로 여는 횟수(처음 + 자동 재시도 1회, X2T).
const planTutorialOpenAttempts = 2;

/// 자동 재시도까지 실패했을 때 7-1 카드의 안내 · 버튼(X2T).
const planTutorialOpenFailedText = '계획 화면을 열지 못했습니다';
const planTutorialRetryLabel = '다시 시도';

/// 7-1 카드 '다시 시도'의 강조 대상 키(X2T).
const planTutorialRetryTarget = 'plan.tutorial.openRetry';

/// 08 요청 뒤 흐름이 이만큼 안 열리면 카드가 '다시 시도'를 보인다(X2U). 타이머는 튜토리얼 덧그림이 건다(위젯이라
/// 내려갈 때 함께 멈춘다).
const planTutorialSlowAfter = Duration(seconds: 10);

/// 흐름을 기다리는 동안 7-1 카드의 진행 줄 · 늦을 때의 이유 줄(X2U).
const planTutorialOpeningText = '계획 화면을 여는 중입니다';
const planTutorialOpenSlowText = '응답이 늦어 아직 열지 못했습니다';

/// 표시 이름 → 학생 id(카탈로그). 모르는 이름은 뺀다.
List<String> planTutorialStudentIds(
  Iterable<String> names,
  Iterable<StudentCatalogEntry> catalog,
) {
  final ids = {for (final entry in catalog) entry.displayName: entry.studentId};
  return [for (final name in names) ?ids[name]];
}

/// 계획 탭 모드 요청 하나. [id]가 오를 때마다 한 번 처리한다.
@immutable
class PlanTutorialRequest {
  const PlanTutorialRequest(this.id, this.mode);

  final int id;
  final PlanTutorialMode mode;

  @override
  String toString() => 'PlanTutorialRequest($id, ${mode.name})';
}

/// 세션 → 계획 탭 요청 통로. 세션이 가지고 계획 화면 · 흐름 화면이 듣는다.
class PlanTutorialEntry extends ChangeNotifier {
  PlanTutorialRequest? _request;
  int _nextId = 0;
  bool _openFailed = false;
  bool _opening = false;
  bool _openSlow = false;
  bool _disposed = false;

  /// 마지막 요청(튜토리얼이 아니면 null).
  PlanTutorialRequest? get request => _request;

  /// 지금 요청(08 학생 고르기)의 흐름을 자동 재시도까지 열지 못했다(X2T). 다음 요청 · [clear]에서 풀린다.
  bool get openFailed => _openFailed;

  /// 지금 요청(08 학생 고르기)의 흐름을 기다리는 중이다(X2U). 열렸다는 알림 · 실패 · 다음 요청 · [clear]에서 풀린다.
  bool get opening => _opening;

  /// 기다리는 중인데 [planTutorialSlowAfter]가 지났다(X2U) — 카드가 '다시 시도'를 보인다.
  bool get openSlow => _opening && _openSlow;

  /// [mode]로 옮겨 달라고 요청한다.
  void open(PlanTutorialMode mode) {
    if (_disposed) return;
    _request = PlanTutorialRequest(++_nextId, mode);
    _openFailed = false;
    _opening = mode == PlanTutorialMode.students;
    _openSlow = false;
    notifyListeners();
  }

  /// 튜토리얼이 끝났다 — 요청을 지운다.
  void clear() {
    if (_disposed || _request == null) return;
    _request = null;
    _openFailed = false;
    _opening = false;
    _openSlow = false;
    notifyListeners();
  }

  /// 계획 화면이 [requestId] 요청의 흐름을 자동 재시도까지 열지 못했다(X2T). 지금 요청이 아니면 무시한다.
  void reportOpenFailed(int requestId) {
    if (_disposed || _openFailed || _request?.id != requestId) return;
    _openFailed = true;
    _opening = false;
    _openSlow = false;
    notifyListeners();
  }

  /// [requestId] 요청의 흐름이 [planTutorialSlowAfter] 안에 열리지 않았다(X2U, 덧그림 타이머). 지금 기다리는 요청이
  /// 아니면 무시한다.
  void reportOpenSlow(int requestId) {
    if (_disposed || !_opening || _openSlow || _request?.id != requestId) {
      return;
    }
    _openSlow = true;
    notifyListeners();
  }

  /// [requestId] 요청의 흐름이 열렸다(늦게라도) — 기다림 · 안내를 거둔다(X2T · X2U).
  void reportOpened(int requestId) {
    if (_disposed || _request?.id != requestId) return;
    if (!_openFailed && !_opening) return;
    _openFailed = false;
    _opening = false;
    _openSlow = false;
    notifyListeners();
  }

  /// 카드 '다시 시도'(X2T · X2U): 같은 요청을 새 id로 다시 보낸다(앞 요청의 늦은 응답은 감싸개가 버린다). 실패했거나
  /// 늦은 상태가 아니면 아무것도 하지 않는다.
  void retryOpen() {
    final request = _request;
    if (_disposed || !(_openFailed || openSlow) || request == null) return;
    open(request.mode);
  }

  /// 화면이 쓸 통로(튜토리얼 세션이 없으면 null). 의존을 만들지 않는다.
  static PlanTutorialEntry? of(BuildContext context) =>
      TutorialHostScope.sessionOf(context)?.plan;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 계획 화면 감싸개: 08 요청(학생 고르기)을 계획 화면의 이동 의도로 바꿔 [builder]에 넘긴다. 그 밖에는 [navigation]을
/// 그대로 넘긴다(튜토리얼이 없으면 그대로).
///
/// X2T: 이름 → id(학생 목록 읽기)가 실패하거나, 계획 화면이 그 의도로 흐름을 열지 못했다고 알리거나([settled]),
/// [planTutorialOpenTimeout] 안에 흐름이 열리지 않으면 [planTutorialRetryDelay] 뒤 처음부터 다시 연다(모두
/// [planTutorialOpenAttempts]번). 그래도 안 되면 [PlanTutorialEntry.reportOpenFailed]. 늦은 응답은 generation으로, 늦은
/// 알림은 의도 id로 버린다. 타이머는 다른 요청 · 요청 지움(튜토리얼 끝 · 그만두기 확정) · 세션 교체 · dispose에서 멈춘다.
class PlanTutorialNavigation extends StatefulWidget {
  const PlanTutorialNavigation({
    super.key,
    required this.service,
    required this.navigation,
    required this.builder,
  });

  final AppService service;
  final PlanNavigationIntent? navigation;
  final Widget Function(BuildContext context, PlanNavigationIntent? navigation)
  builder;

  @override
  State<PlanTutorialNavigation> createState() => _PlanTutorialNavigationState();

  /// 계획 화면이 이동 의도 [intentId]를 끝냈다 — 흐름이 열렸는지([opened]) 알린다(X2T). 감싸개가 없으면 아무것도 하지
  /// 않는다.
  static void settled(
    BuildContext context,
    int intentId, {
    required bool opened,
  }) => context
      .findAncestorStateOfType<_PlanTutorialNavigationState>()
      ?._settled(intentId, opened: opened);
}

class _PlanTutorialNavigationState extends State<PlanTutorialNavigation> {
  PlanTutorialEntry? _entry;
  PlanNavigationIntent? _tutorialIntent;
  int? _handledId;
  int _generation = 0;

  /// 지금 흐름을 여는 요청 id(X2T). 열렸거나 멈췄으면 null.
  int? _openingId;
  int _attempt = 0;

  /// 한 번 여는 시간 제한 · 재시도 전 쉬는 타이머(X2T).
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final entry = PlanTutorialEntry.of(context);
    if (identical(entry, _entry)) return;
    _entry?.removeListener(_requestChanged);
    _stopOpening();
    _entry = entry?..addListener(_requestChanged);
    _requestChanged();
  }

  void _requestChanged() {
    final request = _entry?.request;
    if (request == null) {
      // 튜토리얼이 끝났다(끝 · 그만두기 확정) — 여는 중이던 것을 버린다.
      _stopOpening();
      return;
    }
    if (request.id == _handledId) return;
    _handledId = request.id;
    if (request.mode != PlanTutorialMode.students) {
      _stopOpening();
      return;
    }
    _openingId = request.id;
    _attempt = 0;
    _startAttempt();
  }

  /// 시도 하나: 시간 제한을 걸고 이름 → id부터 연다.
  void _startAttempt() {
    _timer?.cancel();
    final generation = ++_generation;
    _attempt += 1;
    _timer = Timer(planTutorialOpenTimeout, () => _attemptFailed(generation));
    unawaited(_openStudents(generation));
  }

  Future<void> _openStudents(int generation) async {
    final names = PlanFlowTutorialScript.parse().students;
    final List<StudentCatalogEntry> catalog;
    try {
      catalog = await widget.service.listStudents();
    } on Object {
      _attemptFailed(generation);
      return;
    }
    if (!mounted || generation != _generation) return;
    final ids = planTutorialStudentIds(names, catalog);
    setState(() {
      _tutorialIntent = PlanNavigationIntent.students(
        ids,
        origin: AppSection.plan,
      );
    });
  }

  /// 계획 화면이 의도를 끝냈다. 지금 의도가 아니면(늦은 알림) 버린다. 실패로 끝낸 뒤라도 그 의도의 흐름이 열렸으면
  /// 안내를 거둔다.
  void _settled(int intentId, {required bool opened}) {
    final intent = _tutorialIntent;
    if (!mounted || intent == null || intent.id != intentId) return;
    if (!opened) {
      if (_openingId != null) _attemptFailed(_generation);
      return;
    }
    _stopOpening();
    final requestId = _handledId;
    if (requestId != null) _entry?.reportOpened(requestId);
  }

  /// 시도 [generation]이 실패했거나 늦었다: 남은 시도가 있으면 잠깐 뒤 다시, 없으면 실패를 알린다.
  void _attemptFailed(int generation) {
    final requestId = _openingId;
    if (!mounted || generation != _generation || requestId == null) return;
    _timer?.cancel();
    // 이 시도의 늦은 응답은 버린다.
    _generation += 1;
    if (_attempt < planTutorialOpenAttempts) {
      _timer = Timer(planTutorialRetryDelay, () {
        if (mounted && _openingId == requestId) _startAttempt();
      });
      return;
    }
    _openingId = null;
    _timer = null;
    _entry?.reportOpenFailed(requestId);
  }

  /// 여는 중이던 것(타이머 · 늦은 응답)을 버린다.
  void _stopOpening() {
    _timer?.cancel();
    _timer = null;
    _openingId = null;
    _generation += 1;
  }

  @override
  void dispose() {
    _stopOpening();
    _entry?.removeListener(_requestChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tutorial = _tutorialIntent;
    final outer = widget.navigation;
    // 둘 중 나중 의도(id가 큰 쪽)를 넘긴다.
    final navigation = tutorial == null
        ? outer
        : outer == null || outer.id < tutorial.id
        ? tutorial
        : outer;
    return widget.builder(context, navigation);
  }
}
