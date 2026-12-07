// 스캔 탭 섹션 입장 · 퇴장(SC1 C1, 사용자 피드백 2026-11-02).
//
// 셸은 스캔 탭을 학생 · 계획 탭처럼 `AnimatedSectionStack.independentMotionIndices`로 두고(통째로 옮기지 않는다), 스캔 탭이
// 섹션마다 방향을 준다: 왼쪽 레일 = 왼쪽에서(intro 0° · outro 180°), 가운데 = 아래에서(90° · 270°), 오른쪽 = 오른쪽에서
// (180° · 0°). 이동 거리는 공용 `sectionEntryOffset` · `sectionExitOffset`(§1.4 부착면 각도), 곡선은 `AppMotion.sectionCurve`다.
// - 들어올 때: 셸이 앞 탭을 당기고 내보내는 동안(`tabBodyPull + tabBodyExit`) 섹션은 화면 밖에서 기다리고, 그 뒤
//   `AppMotion.section` 동안 들어온다(학생 탭이 `onIncomingReady` 뒤에 들어오는 것과 같은 때).
// - 나갈 때: `AppMotion.section` 동안 반대 방향으로 빠진다(셸이 다음 탭을 들이기 전에 끝난다).
// - 애니메이션 끄기면 들어올 때 · 나갈 때 모두 바로다.
// [ScanSectionMotionScope]가 없으면(스캔 화면만 띄운 시험 · 갤러리) 섹션은 제자리다.
import 'package:flutter/widgets.dart';

import '../../app/theme.dart';
import '../kit/section_morph.dart' show sectionEntryOffset, sectionExitOffset;

/// 스캔 탭 섹션 자리.
enum ScanSectionSlot {
  /// 왼쪽 레일.
  left(intro: 0, outro: 180),

  /// 가운데(고르기 · 진행 · 결과 목록, 예전 스캔 화면).
  center(intro: 90, outro: 270),

  /// 오른쪽(안내 · 진행 상세 · 학생 상세 · 아이템 상세 · 창 선택 패널).
  right(intro: 180, outro: 0);

  const ScanSectionSlot({required this.intro, required this.outro});

  final double intro;
  final double outro;
}

/// 섹션 연출 단계.
enum ScanSectionMotionPhase {
  /// 제자리.
  settled,

  /// 들어오는 중(진행은 [ScanSectionMotionTimeline.entryProgress]).
  entering,

  /// 나가는 중 · 나간 뒤(진행은 [ScanSectionMotionTimeline.exitProgress]).
  exiting,
}

/// 입장 · 퇴장 시간표. 한 [AnimationController] 값(0~1)을 단계별 진행으로 바꾼다.
abstract final class ScanSectionMotionTimeline {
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

/// [slot] 섹션의 지금 이동량. [phase]의 진행 [value]에 곡선을 적용한다.
Offset scanSectionMotionOffset({
  required Size size,
  required ScanSectionSlot slot,
  required ScanSectionMotionPhase phase,
  required double value,
}) {
  final curve = AppMotion.sectionCurve;
  return switch (phase) {
    ScanSectionMotionPhase.settled => Offset.zero,
    ScanSectionMotionPhase.entering => sectionEntryOffset(
      size,
      slot.intro,
      curve.transform(ScanSectionMotionTimeline.entryProgress(value)),
    ),
    ScanSectionMotionPhase.exiting => sectionExitOffset(
      size,
      slot.outro,
      curve.transform(ScanSectionMotionTimeline.exitProgress(value)),
    ),
  };
}

/// 스캔 탭이 섹션들에 연출 상태를 내려 준다.
class ScanSectionMotionScope extends InheritedWidget {
  const ScanSectionMotionScope({
    super.key,
    required this.animation,
    required this.phase,
    required super.child,
  });

  final Animation<double> animation;
  final ScanSectionMotionPhase phase;

  static ScanSectionMotionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ScanSectionMotionScope>();

  @override
  bool updateShouldNotify(ScanSectionMotionScope oldWidget) =>
      oldWidget.animation != animation || oldWidget.phase != phase;
}

/// 섹션 한 개를 [slot] 방향으로 들이고 뺀다. 크기는 부모(스캔 캔버스 전체)다. 움직이는 동안은 누르기를 받지 않는다.
class ScanSectionMotion extends StatelessWidget {
  const ScanSectionMotion({super.key, required this.slot, required this.child});

  final ScanSectionSlot slot;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = ScanSectionMotionScope.maybeOf(context);
    // 단계가 바뀌어도 트리 모양은 같다(섹션 안 스크롤 · 입력 칸 상태를 지킨다).
    return LayoutBuilder(
      builder: (context, constraints) => AnimatedBuilder(
        animation: scope?.animation ?? kAlwaysCompleteAnimation,
        child: child,
        builder: (context, child) {
          final phase = scope?.phase ?? ScanSectionMotionPhase.settled;
          return Transform.translate(
            key: ValueKey('scan-section-motion-${slot.name}'),
            offset: scope == null
                ? Offset.zero
                : scanSectionMotionOffset(
                    size: constraints.biggest,
                    slot: slot,
                    phase: phase,
                    value: scope.animation.value,
                  ),
            child: IgnorePointer(
              ignoring: phase != ScanSectionMotionPhase.settled,
              child: child,
            ),
          );
        },
      ),
    );
  }
}
