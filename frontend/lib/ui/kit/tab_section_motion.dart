// 탭 섹션 입장 · 퇴장(R-41 F8). 스캔 탭 SC1 C1(`scan/scan_section_motion.dart`)과 같은 시간표 · 규칙을 키트로 둔다.
//
// 셸은 `AnimatedSectionStack.independentMotionIndices`에 든 탭을 통째로 옮기지 않는다. 그런 탭은 섹션마다 부착면 방향
// (§1.4 표: 왼쪽 0° · 180°, 오른쪽 180° · 0°, 아래 80° · 260°, 위 260° · 80°)으로 직접 들어오고 나간다.
// - [TabSectionMotionHost]: 탭 하나에 하나. `active`가 바뀌면 연출을 시작하고 [TabSectionMotionScope]로 내려 준다.
// - [TabSectionMotion]: 섹션 하나를 제 방향으로 옮긴다. 이미 섹션마다 민 거리를 받는 화면(전술대항전 하위 화면)은
//   [TabSectionMotionScope.offsetFor]를 더해 쓴다.
// - 들어올 때: 셸이 앞 탭을 당기고 내보내는 동안(`tabBodyPull + tabBodyExit`) 섹션은 화면 밖에서 기다리고, 그 뒤
//   `AppMotion.section` 동안 들어온다. 나갈 때: `AppMotion.section` 동안 반대 방향으로 빠진다.
// - 애니메이션 끄기면 들어올 때 · 나갈 때 모두 바로다. 스코프가 없으면(페이지만 띄운 시험 · golden) 섹션은 제자리다.
import 'package:flutter/widgets.dart';

import '../../app/theme.dart';
import 'section_morph.dart' show sectionEntryOffset, sectionExitOffset;

/// 섹션 하나의 방향(intro · outro, 도). `statisticsWidgetsMotion` · `tacticalSectionMotion`과 같은 모양이다.
typedef TabSectionDirection = ({double intro, double outro});

/// 섹션 연출 단계.
enum TabSectionMotionPhase {
  /// 제자리.
  settled,

  /// 들어오는 중(진행은 [TabSectionMotionTimeline.entryProgress]).
  entering,

  /// 나가는 중 · 나간 뒤(진행은 [TabSectionMotionTimeline.exitProgress]).
  exiting,
}

/// 입장 · 퇴장 시간표. 한 [AnimationController] 값(0~1)을 단계별 진행으로 바꾼다(스캔 탭과 같다).
abstract final class TabSectionMotionTimeline {
  /// 들어오기 전 기다림(셸이 앞 탭을 당기고 내보내는 시간).
  static Duration get entryDelay =>
      AppMotion.tabBodyPull + AppMotion.tabBodyExit;

  /// 들어오는 컨트롤러 길이(기다림 + 이동).
  static Duration get entryTotal => entryDelay + AppMotion.section;

  /// 나가는 컨트롤러 길이.
  static const exit = AppMotion.section;

  /// 들어오는 진행(곡선 전). 기다림 동안 0이다.
  static double entryProgress(double value) {
    final total = entryTotal.inMicroseconds;
    final delay = entryDelay.inMicroseconds;
    return ((value * total - delay) / (total - delay)).clamp(0.0, 1.0);
  }

  /// 나가는 진행(곡선 전).
  static double exitProgress(double value) => value.clamp(0.0, 1.0);
}

/// [direction] 섹션의 지금 이동량. [phase]의 진행 [value]에 곡선을 적용한다.
Offset tabSectionMotionOffset({
  required Size size,
  required TabSectionDirection direction,
  required TabSectionMotionPhase phase,
  required double value,
}) {
  const curve = AppMotion.sectionCurve;
  return switch (phase) {
    TabSectionMotionPhase.settled => Offset.zero,
    TabSectionMotionPhase.entering => sectionEntryOffset(
      size,
      direction.intro,
      curve.transform(TabSectionMotionTimeline.entryProgress(value)),
    ),
    TabSectionMotionPhase.exiting => sectionExitOffset(
      size,
      direction.outro,
      curve.transform(TabSectionMotionTimeline.exitProgress(value)),
    ),
  };
}

/// 탭이 섹션들에 연출 상태를 내려 준다.
class TabSectionMotionScope extends InheritedWidget {
  const TabSectionMotionScope({
    super.key,
    required this.animation,
    required this.phase,
    required super.child,
  });

  final Animation<double> animation;
  final TabSectionMotionPhase phase;

  /// 의존을 건다(단계가 바뀌면 다시 그린다). 값 변화는 [animation]을 들어야 한다.
  static TabSectionMotionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TabSectionMotionScope>();

  /// 제자리인가(누르기를 받는가).
  bool get settled => phase == TabSectionMotionPhase.settled;

  /// [size] 캔버스에서 [direction] 섹션의 지금 이동량.
  Offset offsetFor(Size size, TabSectionDirection direction) =>
      tabSectionMotionOffset(
        size: size,
        direction: direction,
        phase: phase,
        value: animation.value,
      );

  @override
  bool updateShouldNotify(TabSectionMotionScope oldWidget) =>
      oldWidget.animation != animation || oldWidget.phase != phase;
}

/// 탭 하나의 섹션 연출을 몬다. [active]가 켜지면 섹션이 들어오고, 꺼지면 빠진다.
/// 처음부터 보이는 탭이면 제자리, 숨은 채 만들어졌으면 들어올 때까지 화면 밖이다.
class TabSectionMotionHost extends StatefulWidget {
  const TabSectionMotionHost({
    super.key,
    required this.active,
    required this.child,
  });

  final bool active;
  final Widget child;

  @override
  State<TabSectionMotionHost> createState() => _TabSectionMotionHostState();
}

class _TabSectionMotionHostState extends State<TabSectionMotionHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion = AnimationController(
    vsync: this,
    value: 1,
  )..addStatusListener(_statusChanged);
  late var _phase = widget.active
      ? TabSectionMotionPhase.settled
      : TabSectionMotionPhase.exiting;

  @override
  void didUpdateWidget(TabSectionMotionHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) _start(entering: widget.active);
  }

  void _start({required bool entering}) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion) {
      _motion.value = 1;
      _phase = entering
          ? TabSectionMotionPhase.settled
          : TabSectionMotionPhase.exiting;
      return;
    }
    _phase = entering
        ? TabSectionMotionPhase.entering
        : TabSectionMotionPhase.exiting;
    _motion
      ..duration = entering
          ? TabSectionMotionTimeline.entryTotal
          : TabSectionMotionTimeline.exit
      ..forward(from: 0);
  }

  void _statusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    if (_phase == TabSectionMotionPhase.entering) {
      setState(() => _phase = TabSectionMotionPhase.settled);
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TabSectionMotionScope(
    animation: _motion,
    phase: _phase,
    child: widget.child,
  );
}

/// 섹션 한 개를 [direction] 방향으로 들이고 뺀다. 크기는 부모(탭 캔버스 전체)다. 움직이는 동안은 누르기를 받지 않는다.
/// [motionKey]는 이동 층(`Transform`)의 key다(시험이 방향을 읽는다).
class TabSectionMotion extends StatelessWidget {
  const TabSectionMotion({
    super.key,
    required this.direction,
    required this.child,
    this.motionKey,
  });

  final TabSectionDirection direction;
  final Key? motionKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = TabSectionMotionScope.maybeOf(context);
    // 단계가 바뀌어도 트리 모양은 같다(섹션 안 스크롤 · 입력 칸 상태를 지킨다).
    return LayoutBuilder(
      builder: (context, constraints) => AnimatedBuilder(
        animation: scope?.animation ?? kAlwaysCompleteAnimation,
        child: child,
        builder: (context, child) => Transform.translate(
          key: motionKey,
          offset:
              scope?.offsetFor(constraints.biggest, direction) ?? Offset.zero,
          child: IgnorePointer(
            ignoring: !(scope?.settled ?? true),
            child: child,
          ),
        ),
      ),
    );
  }
}
