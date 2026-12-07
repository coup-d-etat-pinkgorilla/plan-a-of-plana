import 'package:flutter/material.dart';

import '../services/app_service.dart';
import '../services/first_migration_notice.dart';
import '../services/game_art_sources.dart';
import '../services/repository_service.dart';
import '../ui/app_section.dart';
import '../ui/app_shell.dart';
import '../ui/debug/debug_label_host.dart';
import '../ui/first_run/first_run_rules.dart';
import '../ui/kit/game_image.dart';
import '../ui/pages/title_page.dart';
import '../ui/plana_auto/plana_auto_controller.dart';
import '../ui/plana_auto/plana_auto_notice.dart';
import '../ui/plana_auto/plana_auto_record.dart';
import '../ui/tutorial_host/tutorial_overlay.dart';
import '../ui/tutorial_host/tutorial_session.dart';
import 'theme.dart';

/// R-105 B-1: 앱 글자 배율 상한(Windows 접근성 '텍스트 크기'와 배율이 주는 글자 확대).
const appMaxTextScale = 1.0;

class BAPlannerApp extends StatefulWidget {
  const BAPlannerApp({
    super.key,
    required this.service,
    this.showTitle = false,
    this.onExitRequested,
    this.gameArtSource = GameArtScope.fallback,
    this.gameArtController,
    this.firstRun = FirstRunLaunch.off,
    this.onStartTutorial,
    this.tutorial = false,
    this.tutorialSession,
    this.firstMigrationNotice,
    this.planaAuto,
  });

  final AppService service;
  final bool showTitle;
  final VoidCallback? onExitRequested;

  /// 화면의 게임 그림 출처(F5a, FD-181). 기본은 번들 자산이다(R-13 2단계부터 게임 그림은 자리 표시).
  final GameArtSource gameArtSource;

  /// R-13 2단계: 실제 앱의 그림 출처(사용자 PC 세대 → 개발용 사본 → 번들). 있으면 [gameArtSource] 대신 이것을 보고, 출처가
  /// 바뀌면 다시 그린다(앱은 dispose하지 않는다 — 만든 쪽 몫).
  final GameArtController? gameArtController;

  /// 타이틀 위 첫 실행 ①~③(F3b). 기본은 끈다 — 실제 앱은 `main.dart`가 켠다.
  final FirstRunLaunch firstRun;

  /// 첫 실행 ③ 뒤 튜토리얼 시작(F3c 자리). 없으면 [tutorial] 세션이 시작하고, 그것도 없으면 홈으로 간다.
  final FirstRunTutorialStarter? onStartTutorial;

  /// 튜토리얼(F3c-3)을 켠다: 세션 · 덧그림 · 앱 시작 때 남은 임시 계정 정리. 기본은 끈다(시험 · golden) — 실제 앱은
  /// `main.dart`가 켠다.
  final bool tutorial;

  /// 시험이 넘기는 세션(없고 [tutorial]이면 앱이 만든다).
  final TutorialSession? tutorialSession;

  /// 타이틀 위 첫 이관 안내(MN1). 기본은 끈다(시험 · golden) — 실제 백엔드 실행은 `main.dart`가 켠다.
  final FirstMigrationNotice? firstMigrationNotice;

  /// PA1 프라나 그림 자동 준비(시험이 넘긴다 — 앱은 dispose하지 않는다). 없고 [tutorial]이면(실제 앱) 앱이 만든다:
  /// 시도 기록은 사용자 폴더 파일, 그것도 모르면 이번 실행 안에서만.
  final PlanaAutoController? planaAuto;

  @override
  State<BAPlannerApp> createState() => _BAPlannerAppState();
}

class _BAPlannerAppState extends State<BAPlannerApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  TutorialSession? _ownedSession;
  PlanaAutoController? _ownedPlanaAuto;
  bool _planaAutoActivated = false;

  /// PA1: 앱에 하나(튜토리얼 · 설정이 [PlanaAutoScope]로 같은 것을 본다).
  PlanaAutoController? get _planaAuto =>
      widget.planaAuto ??
      (widget.tutorial
          ? _ownedPlanaAuto ??= PlanaAutoController.forService(
              widget.service,
              store: PlanaAutoAttemptFile.resolve(),
              firstRunLaunch: widget.showTitle
                  ? widget.firstRun
                  : FirstRunLaunch.off,
              hasAccount: _hasAccount,
            )
          : null);

  /// 첫 실행 안내가 앱 시작 때 뜰지 볼 계정 유무(읽지 못하면 null — 뜰 것으로 본다).
  Future<bool?> _hasAccount() async {
    final service = widget.service;
    if (service is! RepositoryService) return null;
    final profiles = await (service as RepositoryService).listProfiles();
    return profiles.isNotEmpty;
  }

  TutorialSession? get _session =>
      widget.tutorialSession ??
      (widget.tutorial
          ? _ownedSession ??= TutorialSession(service: widget.service)
          : null);

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(covariant BAPlannerApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.service, widget.service)) {
      oldWidget.service.state.removeListener(_connectionChanged);
      _ownedSession?.dispose();
      _ownedSession = null;
      _ownedPlanaAuto?.dispose();
      _ownedPlanaAuto = null;
      _planaAutoActivated = false;
    }
    if (!identical(oldWidget.planaAuto, widget.planaAuto)) {
      _planaAutoActivated = false;
    }
    _attach();
  }

  @override
  void dispose() {
    widget.service.state.removeListener(_connectionChanged);
    _ownedSession?.dispose();
    _ownedPlanaAuto?.dispose();
    super.dispose();
  }

  void _attach() {
    // PA1: 앱 시작 때 한 번 판단한다(연결돼 있지 않으면 연결될 때 컨트롤러가 status를 읽는다).
    final planaAuto = _planaAuto;
    if (planaAuto != null && !_planaAutoActivated) {
      _planaAutoActivated = true;
      planaAuto.activate();
    }
    final session = _session;
    if (session == null) return;
    session.openShell = _openShell;
    widget.service.state.removeListener(_connectionChanged);
    widget.service.state.addListener(_connectionChanged);
    _connectionChanged();
  }

  /// 연결되면 한 번 남은 임시 계정을 정리한다(F3c-3, 세션이 한 번만 한다).
  void _connectionChanged() {
    final session = _session;
    if (session == null) return;
    if (widget.service.state.value.connection != BackendConnection.connected) {
      return;
    }
    widget.service.state.removeListener(_connectionChanged);
    session.recover();
  }

  /// 타이틀 위에서 시작한 튜토리얼이 다른 탭을 바탕으로 쓸 때 셸을 연다(타이틀의 `_openShell`과 같은 경로).
  void _openShell(AppSection section) {
    _navigatorKey.currentState?.pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, _, _) => AppShell(
          service: widget.service,
          initialSection: section,
          animateHomeEntrance: section == AppSection.home,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final planaAuto = _planaAuto;
    final onStartTutorial =
        widget.onStartTutorial ??
        (session == null
            ? null
            : (BuildContext context, account) => session.start(account));
    final artController = widget.gameArtController;
    if (artController != null) {
      return ListenableBuilder(
        listenable: artController,
        builder: (context, _) => _scoped(
          context,
          artController.source,
          session,
          planaAuto,
          onStartTutorial,
        ),
      );
    }
    return _scoped(
      context,
      widget.gameArtSource,
      session,
      planaAuto,
      onStartTutorial,
    );
  }

  Widget _scoped(
    BuildContext context,
    GameArtSource artSource,
    TutorialSession? session,
    PlanaAutoController? planaAuto,
    FirstRunTutorialStarter? onStartTutorial,
  ) {
    return GameArtScope(
      source: artSource,
      child: MaterialApp(
        navigatorKey: _navigatorKey,
        debugShowCheckedModeBanner: false,
        title: 'Plan A of Plana',
        theme: BAPlannerTheme.dark(),
        // DBG0: 요소 이름표 디버그 표시(Ctrl+Shift+D)가 튜토리얼 · 모달 · kit overlay 위 가장 바깥에 선다. 꺼져 있으면 child만 그린다.
        builder: (context, child) {
          final content = session == null
              ? child ?? const SizedBox.shrink()
              : TutorialHost(
                  session: session,
                  child: child ?? const SizedBox.shrink(),
                );
          // R-105 B-1(CM 12-04 14:00): Windows '텍스트 크기'를 키워도 글자는 1배까지만 — 화면은 창 높이 비율로 줄고 늘지
          // 않으므로, 더 큰 글자는 고정 폭 칸을 넘친다.
          // PA1: 자동 준비가 있으면 튜토리얼 · 설정이 같은 컨트롤러를 보고, 자동 시작 때 구석 알림이 튜토리얼 위에 뜬다.
          return MediaQuery.withClampedTextScaling(
            maxScaleFactor: appMaxTextScale,
            child: DebugLabelHost(
            child: planaAuto == null
                ? content
                : PlanaAutoScope(
                    notifier: planaAuto,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        content,
                        PlanaAutoNotice(controller: planaAuto),
                      ],
                    ),
                  ),
            ),
          );
        },
        home: widget.showTitle
            ? TitlePage(
                service: widget.service,
                onExitRequested: widget.onExitRequested,
                firstRun: widget.firstRun,
                onStartTutorial: onStartTutorial,
                firstMigrationNotice: widget.firstMigrationNotice,
              )
            : AppShell(service: widget.service),
      ),
    );
  }
}
