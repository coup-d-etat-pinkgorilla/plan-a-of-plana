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
import '../../services/repository_service.dart';
import '../../services/scanner_service.dart';
import '../kit/game_assets.dart';
import '../widgets/scan_companion_dock.dart';
import '../widgets/student_form_cycle.dart' show studentPortraitAssetAt;
import 'review/scan_review_board_logic.dart'
    show ScanReviewCategory, scanReviewEntryFor;
import 'scan_item_queue.dart' show scanQueuePausedCard;
import 'scan_reasons.dart' show scanAutoResumeStatusText;
import 'scan_run_logic.dart';
import 'scan_session_controller.dart';
import 'scan_student_review_logic.dart'
    show scanStudentCandidateHasProblem, scanStudentId, scanStudentValues;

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
    fullStudentScan: mode == StudentScanMode.full,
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

/// ㉓ B3 · 판 7: 학생 진행 창 읽은 목록 — 지금 세션에서 읽은 학생(후보가 온 순서 · 오래된 것 먼저). 이름은 카탈로그에서,
/// 없으면 학생 id다. 초상은 학생 탭과 같은 자산을 쓰고, 후보가 도착한 뒤 그 후보에서 읽은 값만 붙인다.
///
/// ㉕-d V2(UA 12-09 B2): 전체 스캔은 후보가 끝에 한꺼번에 온다(백엔드가 다 돈 뒤 가족 보정을 하고 보낸다). 그래서 도는 동안은
/// 방문마다 오는 `feedback`(field `student_id`, [ScanSessionController.visitedStudentIds] — 처음 본 순서)으로 줄을 먼저 쌓고(칩
/// 없음), 그 학생의 후보가 오면 같은 줄(같은 id)이 상태 칩을 단다. 관측이 없는 스캔(한 명)은 예전 그대로 후보 순서다.
List<ScanCompanionFeedRow> scanStudentFeed(ScanSessionController controller) {
  final session = controller.session;
  if (session == null) return const [];
  final state = controller.repositoryState;
  final current = state == null
      ? null
      : {for (final student in state.students) student.studentId: student};
  final ordered = <(String, ScannerCandidate)>[
    for (final candidate in controller.candidates.values)
      if (candidate.kind == ScannerKind.student &&
          candidate.sessionId == session.id &&
          candidate.generation == session.generation)
        if (candidate.payload['student_id'] case final String studentId)
          (studentId, candidate),
  ];
  final byStudent = <String, List<ScannerCandidate>>{};
  for (final (studentId, candidate) in ordered) {
    byStudent.putIfAbsent(studentId, () => []).add(candidate);
  }
  (String, String?) identityOf(String id) {
    final student = controller.studentCatalog[id.split('#').first];
    if (student == null) {
      return (id, id.contains('#') ? null : GameAssets.studentPortrait(id));
    }
    final form = student.forms.indexWhere((form) => form.formId == id);
    if (id != student.studentId && form < 0) return (id, null);
    return (
      student.displayName,
      studentPortraitAssetAt(student, form < 0 ? 0 : form),
    );
  }

  final visited = <String>{};
  final rows = <ScanCompanionFeedRow>[];
  for (final studentId in controller.visitedStudentIds) {
    if (!visited.add(studentId)) continue;
    final (name, portrait) = identityOf(studentId);
    final matched = byStudent[studentId];
    if (matched == null) {
      rows.add(
        ScanCompanionFeedRow(
          id: _visitFeedRowId(studentId),
          text: name,
          iconAsset: portrait,
          tone: AppTones.ok,
          student: const ScanCompanionStudentPreview(),
        ),
      );
      continue;
    }
    for (final (index, candidate) in matched.indexed) {
      rows.add(
        _studentFeedRow(
          candidate,
          name,
          portrait,
          scanStudentFeedStatus(candidate, current),
          id: index == 0 ? _visitFeedRowId(studentId) : null,
        ),
      );
    }
  }
  for (final (studentId, candidate) in ordered) {
    if (visited.contains(studentId)) continue;
    final (name, portrait) = identityOf(studentId);
    rows.add(
      _studentFeedRow(
        candidate,
        name,
        portrait,
        scanStudentFeedStatus(candidate, current),
      ),
    );
  }
  // 1.0.1 A4(CF 10:05 · CM 12:00 '미식별 학생 진행 줄'): 알아보지 못한 학생 후보는 `student_id`가 없어 위 두 갈래에 들지 않아
  // 진행 창에 줄이 없었다. 후보가 온 순서대로 끝에 '알아보지 못한 학생 · 미식별' 줄을 단다. 전체 스캔은 후보가 끝에
  // 한꺼번에 오므로 이 줄도 그때 생긴다(도는 동안의 방문 알림은 백엔드 몫 — MMC에 물음).
  for (final candidate in controller.candidates.values) {
    if (candidate.sessionId == session.id &&
        candidate.generation == session.generation &&
        candidate.unidentifiedStudent) {
      rows.add(
        _studentFeedRow(
          candidate,
          scanStudentFeedUnidentifiedName,
          null,
          ScanCompanionStudentStatus.unidentified,
        ),
      );
    }
  }
  return rows;
}

/// 1.0.1 A4: 진행 창의 알아보지 못한 학생 줄 이름.
const scanStudentFeedUnidentifiedName = '알아보지 못한 학생';

/// ㉕-d V2: 방문 줄 id — 그 학생의 첫 후보 줄도 이 id를 써서 카드가 제자리에서 칩만 단다.
String _visitFeedRowId(String studentId) => 'visit-$studentId';

ScanCompanionFeedRow _studentFeedRow(
  ScannerCandidate candidate,
  String name,
  String? portrait,
  ScanCompanionStudentStatus? status, {
  String? id,
}) {
  final values = scanStudentValues(candidate);
  final detail = [
    if (values['student_star'] case final int stars) '★$stars',
    if (values['level'] case final int level) 'Lv $level',
    if (values['bond_rank'] case final int bond) '인연 $bond',
  ].join(' · ');
  return ScanCompanionFeedRow(
    id: id ?? candidate.id,
    text: name,
    status: status,
    tone: status == ScanCompanionStudentStatus.needsReview
        ? AppTones.warn
        : AppTones.ok,
    iconAsset: portrait,
    student: ScanCompanionStudentPreview(detail: detail),
  );
}

/// 판 7(CM 12-07 20:10 물음 — 학생 상태를 스캔 중에 아는가): 학생 검토 보드와 **같은 분류**(`scanReviewEntryFor`)를 후보가 올
/// 때마다 한다. 쓰는 것은 후보의 값 · 근거(이미 받은 것)와 저장된 확정값(`repositoryState` — 스캔 탭이 검토 보드에 넘기는 것과
/// 같은 값)뿐이라 스캔 중에도 안다. 검토에서만 생기는 적용 실패 · 잘못 고친 값은 스캔 중에 없다. 확정값을 아직 읽지 못했으면
/// [current]가 null — 새 학생 · 그대로 · 바뀜을 가를 수 없으므로 문제가 있는 후보만 `확인 필요`, 나머지는 칩 없음(null)이다.
/// 가족 보정으로 후보 revision이 바뀌면 칩도 그 자리에서 바뀐다(검토 보드가 그때 보일 분류와 같다).
ScanCompanionStudentStatus? scanStudentFeedStatus(
  ScannerCandidate candidate,
  Map<String, ConfirmedStudentState>? current,
) {
  if (current == null) {
    return scanStudentCandidateHasProblem(
          candidate,
          applyFailed: false,
          invalidEdit: false,
        )
        ? ScanCompanionStudentStatus.needsReview
        : null;
  }
  final entry = scanReviewEntryFor(
    candidate,
    current: current[scanStudentId(candidate)],
  );
  return switch (entry.category) {
    ScanReviewCategory.needsReview => ScanCompanionStudentStatus.needsReview,
    ScanReviewCategory.changed => ScanCompanionStudentStatus.changed,
    ScanReviewCategory.newStudent => ScanCompanionStudentStatus.newStudent,
    ScanReviewCategory.unchanged => ScanCompanionStudentStatus.unchanged,
  };
}
