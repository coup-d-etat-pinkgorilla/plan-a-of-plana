// 학생 결과 검토 보드(FE8-g4a)의 바깥 일을 셸 소유 스캔 세션 컨트롤러로 잇는 어댑터(FE8-g4b, FD-144).
//
// - approve · commit: 컨트롤러 공개 2단계([ScanSessionController.approveStudentCandidate] ·
//   [ScanSessionController.commitApprovedStudentCandidate]) 그대로. 실패하면 던진다(보드가 그 학생에서 멈춘다).
// - revalidate: 지금 재검증(`revalidateStudentCandidate`, void) 뒤 그 후보의 revision이 올랐으면 새 후보, 아니면 null
//   (실패 글자는 컨트롤러 `candidateErrors`가 보드에 보인다. X2AB: 실패 글자가 없으면 '재검증 결과가 바뀌지 않았습니다').
// - hold · discard: 지금 공개 메서드 그대로.
// - defer(X2S): 검토 대기를 쓸 수 있는 계정이면 [ScanReviewBoardControllerDeferActions] — 보드의 보류 · 일괄 실행이 저장한다.
// - batch(㉓ 7 D): [ScanSessionController.deferringStateReload] — 묶음 저장 동안 현재값 다시 읽기를 끝에 한 번만.
// - keepUnchanged(㉕-c S6): [ScanSessionController.keepStudentCandidateUnchanged] — 그대로 학생을 저장 없이 닫는다.
// - finishReview(W1 · ㉖): [ScanSessionController.finishStudentReview] — 할 일이 남지 않은 검토를 닫고 고르기로 돌아간다.
import '../../services/scanner_service.dart';
import 'review/scan_student_review_board.dart';
import 'scan_session_controller.dart';

class ScanReviewBoardControllerActions
    implements
        ScanStudentReviewBoardActions,
        ScanStudentReviewBatchActions,
        ScanStudentReviewKeepActions,
        ScanStudentReviewFinishActions {
  const ScanReviewBoardControllerActions(this.controller);

  final ScanSessionController controller;

  @override
  Future<ScannerCandidate> approve(ScannerCandidate candidate) =>
      controller.approveStudentCandidate(candidate);

  @override
  Future<int> commit(
    ScannerCandidate approved, {
    required int expectedRepositoryRevision,
  }) => controller.commitApprovedStudentCandidate(
    approved,
    expectedRepositoryRevision: expectedRepositoryRevision,
  );

  @override
  Future<ScannerCandidate?> revalidate(
    ScannerCandidate candidate,
    Map<String, dynamic> candidatePayload,
    Map<int, int>? relationshipRanks,
    Set<String> confirmedFields, {
    Set<int>? relationshipUnownedIds,
  }) async {
    await controller.revalidateStudentCandidate(
      candidate,
      candidatePayload,
      relationshipRanks,
      confirmedFields,
      relationshipUnownedIds: relationshipUnownedIds,
    );
    final revised = controller.candidates[candidate.id];
    if (revised == null ||
        revised.sessionId != candidate.sessionId ||
        revised.generation != candidate.generation ||
        revised.revision == candidate.revision) {
      // X2AB: 조용히 끝내지 않는다 — 실패 이유가 없으면 '재검증 결과가 바뀌지 않았습니다'를 그 행에 둔다.
      controller.noteStudentRevalidateUnchanged(candidate);
      return null;
    }
    return revised;
  }

  @override
  Future<void> hold(ScannerCandidate candidate) =>
      controller.holdStudentCandidate(candidate);

  @override
  Future<T> batch<T>(Future<T> Function() body) =>
      controller.deferringStateReload(body);

  @override
  Future<void> discard(ScannerCandidate candidate) =>
      controller.discardStudentCandidate(candidate);

  @override
  Future<void> keepUnchanged(ScannerCandidate candidate) =>
      controller.keepStudentCandidateUnchanged(candidate);

  @override
  void finishReview() => controller.finishStudentReview();
}

/// X2S: 검토 대기 저장을 쓸 수 있는 계정(튜토리얼 임시 계정 아님)의 보드 actions. 보류 · 일괄 실행의 확인 필요 학생은
/// [ScanSessionController.deferStudentCandidate](`scanner.candidate.defer`)로 간다.
class ScanReviewBoardControllerDeferActions
    extends ScanReviewBoardControllerActions
    implements ScanStudentReviewDeferActions {
  const ScanReviewBoardControllerDeferActions(super.controller);

  @override
  Future<int> defer(
    ScannerCandidate candidate, {
    required int expectedRepositoryRevision,
  }) => controller.deferStudentCandidate(
    candidate,
    expectedRepositoryRevision: expectedRepositoryRevision,
  );
}
