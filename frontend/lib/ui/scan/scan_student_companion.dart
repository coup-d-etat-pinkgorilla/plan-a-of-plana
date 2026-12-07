// R-56(CM 11-28 17:32 · 19:30, 사용자 17:28): 학생 스캔도 아이템 스캔처럼 게임 창 옆에 진행 창을 붙인다.
//
// - 창 붙이기 · 되돌리기는 아이템과 같은 길이다(`WindowDockService.dockBeside` · `restore`, 러너 `DockBesideTarget` ·
//   `RestoreFromScanDock`). 게임 창은 1280×720 한 크기뿐이라(사용자 17:30) 자리 · 크기도 러너의 한 벌을 쓴다.
// - 옆 창 클릭 · 키는 ⑥-c가 '게임 밖 입력'으로 본다 — 스캔은 손을 뗀 뒤 3초 쉬었다가 스스로 이어 간다(XB R-56 입력 경로).
// - 끝나면(완료 · 실패) 바로 닫는다(사용자 결정 19:3x) — 학생 검토 보드는 원래 창에서 본다. 중지도 바로 닫고, 러너가
//   마지막에 플래너를 앞으로 둔다(게임이 다시 튀어나오지 않는다).
// - 이 파일은 진행 창의 값만 만든다(그리기는 [ScanCompanionDock] 그대로). 머리글 제목은 '학생 스캔'이다(CM 12-05 02:15 ②).
import 'dart:async';

import '../../app/theme.dart';
import '../../services/scanner_service.dart';
import '../widgets/scan_companion_dock.dart';
import 'scan_item_queue.dart' show scanQueuePausedCard;
import 'scan_reasons.dart' show scanAutoResumeStatusText;
import 'scan_run_logic.dart';
import 'scan_session_controller.dart';

/// 학생 스캔 진행 창 단계. 끝(terminal)은 창을 바로 닫으므로 그리지 않는다.
ScanCompanionPhase scanStudentCompanionPhase(
  ScanSessionController controller,
) => switch (controller.stage) {
  ScanSessionStage.running => switch (controller.control) {
    ScannerControlState.paused => ScanCompanionPhase.paused,
    ScannerControlState.pauseRequested => ScanCompanionPhase.pauseRequested,
    _ => ScanCompanionPhase.running,
  },
  ScanSessionStage.cancelling => ScanCompanionPhase.cancelling,
  ScanSessionStage.terminal => ScanCompanionPhase.ended,
  _ => ScanCompanionPhase.starting,
};

/// 학생 스캔 진행 창 값. 학생 스캔이 아니면 null(아이템은 [scanCompanionStateFor]).
ScanCompanionState? scanStudentCompanionStateFor(
  ScanSessionController controller,
) {
  if ((controller.session?.kind ?? controller.kind) != ScannerKind.student) {
    return null;
  }
  final phase = scanStudentCompanionPhase(controller);
  final mode = scanRunMode(controller);
  final numbers = ScanRunNumbers(
    current: controller.progressCurrent,
    total: controller.progressTotal,
    mode: mode,
  );
  final autoResume =
      phase == ScanCompanionPhase.paused && controller.autoResumeWait;
  final (String, AppTone) chip = switch (phase) {
    ScanCompanionPhase.paused => (
      autoResume
          ? scanAutoResumeStatusText(focus: controller.autoResumeFocusWait)
          : '일시정지',
      AppTones.warn,
    ),
    ScanCompanionPhase.pauseRequested => ('멈추는 중', AppTones.warn),
    ScanCompanionPhase.cancelling => ('중지하는 중', AppTones.gray),
    ScanCompanionPhase.ended => ('끝', AppTones.gray),
    ScanCompanionPhase.starting => ('시작하는 중', AppTones.gray),
    ScanCompanionPhase.running => ('진행 중', AppTones.pink),
  };
  final row = ScanCompanionKind(
    id: ScannerKind.student.wireName,
    label: mode == StudentScanMode.full ? '학생 전체' : '학생 1명',
    chipLabel: scanRunCountText(numbers.current, numbers.total, mode),
    chipTone: AppTones.pink,
  );
  final total = numbers.total;
  final canControl =
      (phase == ScanCompanionPhase.running || autoResume) &&
      !controller.controlBusy;
  final canResume =
      phase == ScanCompanionPhase.paused &&
      !autoResume &&
      !controller.controlBusy;
  final canCancel =
      phase == ScanCompanionPhase.running ||
      phase == ScanCompanionPhase.pauseRequested ||
      phase == ScanCompanionPhase.paused;
  return ScanCompanionState(
    phase: phase,
    // CM 12-05 02:15 ②: 학생 진행 창 머리글은 '학생 스캔'이다(기본값은 아이템 제목).
    title: scanCompanionStudentTitle,
    autoResume: autoResume,
    autoResumeFocus: autoResume && controller.autoResumeFocusWait,
    names: scanRunTitle(mode),
    chipLabel: chip.$1,
    chipTone: chip.$2,
    countText: numbers.current?.toString() ?? '—',
    countCaption: total == null ? numbers.unit : '/ $total${numbers.unit}',
    fraction: numbers.fraction,
    barColor: phase == ScanCompanionPhase.paused
        ? AppColors.warning
        : AppColors.accent,
    kinds: [row],
    reading: phase == ScanCompanionPhase.ended ? null : row,
    card: phase == ScanCompanionPhase.paused
        ? scanQueuePausedCard(
            controller.pauseReason,
            null,
            focusWait: controller.autoResumeFocusWait,
            kind: ScannerKind.student,
          )
        : null,
    feed: scanStudentFeed(controller),
    onPause: canControl ? () => unawaited(controller.pause()) : null,
    onResume: canResume ? () => unawaited(controller.resume()) : null,
    onCancel: canCancel ? () => unawaited(controller.cancel()) : null,
  );
}

/// ㉓ B3: 학생 진행 창 읽은 목록 — 지금 세션에서 읽은 학생(후보가 온 순서 · 오래된 것 먼저). 이름은 카탈로그에서, 없으면
/// 학생 id다. 확인이 필요한 학생은 호박 점과 `확인 필요`.
List<ScanCompanionFeedRow> scanStudentFeed(ScanSessionController controller) {
  final session = controller.session;
  if (session == null) return const [];
  return [
    for (final candidate in controller.candidates.values)
      if (candidate.kind == ScannerKind.student &&
          candidate.sessionId == session.id &&
          candidate.generation == session.generation)
        if (candidate.payload['student_id'] case final String studentId)
          ScanCompanionFeedRow(
            id: candidate.id,
            text:
                controller.studentCatalog[studentId]?.displayName ?? studentId,
            value: candidate.reviewRequired ? '확인 필요' : null,
            tone: candidate.reviewRequired ? AppTones.warn : AppTones.ok,
          ),
  ];
}
