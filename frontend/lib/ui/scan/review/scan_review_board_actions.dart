import 'dart:async' show TimeoutException;

import '../../../services/planning_protocol_client.dart'
    show BackendDisconnectedException, BackendRemoteException;
import '../../../services/scanner_service.dart';

/// 학생 결과 검토 보드가 바깥(스캔 세션 컨트롤러, FE8-g4b)에 맡기는 일(FE8-g4a).
///
/// 보드는 이 인터페이스만 부르고 서비스 · 세션 · idempotency key를 모른다. 형식은 FB-10 고정 선언(backend 로그
/// 2026-10-18 01:30)의 candidate review · revalidate · commit 그대로다.
/// - [approve]: `scanner.candidate.review`(approve = true). 새 candidate revision을 돌려준다. 실패하면 던진다.
/// - [commit]: `scanner.candidate.commit`. [expectedRepositoryRevision]은 보드가 앞 commit 응답 revision으로 잇는다
///   (FD-144 프론트 순차 일괄 적용). 응답의 repository revision을 돌려준다. 실패하면 던진다 — 보드는 그 학생에서
///   멈추고 나머지 후보를 그대로 둔다. 같은 의도의 재전송(같은 요청 · 같은 key)은 구현이 정한다.
/// - [revalidate]: `scanner.candidate.review`(approve = false, 학생 계산 재검증). 새 revision 후보를 돌려주고, 실패하면
///   null(오류 글자는 구현이 `ScanStudentReviewBoard.candidateErrors`로 보인다). X2AC: 다른 복장 인연 답은
///   [relationshipRanks] + `relationshipUnownedIds`를 함께 준다(후보 답 전체 교체, contracts/scanner-relationship-review-v1).
///   둘 다 null이면 보내지 않는다(백엔드가 저장한 답 · 전체 스캔 batch 문맥 그대로).
/// - [hold]: 보류(백엔드 호출 없음 — 지금 컨트롤러와 같다). [ScanStudentReviewDeferActions]도 구현하면 보드의 보류는
///   검토 대기 저장(defer)이다(X2S D1 (b)).
/// - [discard]: 폐기(review approve = false, 폐기 사유).
abstract interface class ScanStudentReviewBoardActions {
  Future<ScannerCandidate> approve(ScannerCandidate candidate);

  Future<int> commit(
    ScannerCandidate approved, {
    required int expectedRepositoryRevision,
  });

  Future<ScannerCandidate?> revalidate(
    ScannerCandidate candidate,
    Map<String, dynamic> candidatePayload,
    Map<int, int>? relationshipRanks,
    Set<String> confirmedFields, {
    Set<int>? relationshipUnownedIds,
  });

  Future<void> hold(ScannerCandidate candidate);

  Future<void> discard(ScannerCandidate candidate);
}

/// X2S 검토 대기 저장(`scanner.candidate.defer`, contracts/student-scan-review-v1). [ScanStudentReviewBoardActions]를
/// 깨지 않게 따로 둔다 — 구현하지 않은 actions면 보드는 지금처럼 보류(호출 없음) · 확인 필요 학생을 건너뛴다.
/// - [defer]: 승인 없이 검토 대기로 저장하고 응답 repository revision을 돌려준다. [expectedRepositoryRevision]은 보드가 앞
///   commit · defer 응답 revision으로 잇는다. 실패하면 던진다(보드가 그 학생에서 멈춘다). 같은 의도의 재전송은 구현이 정한다.
abstract interface class ScanStudentReviewDeferActions {
  Future<int> defer(
    ScannerCandidate candidate, {
    required int expectedRepositoryRevision,
  });
}

/// ㉕-c S6(CM 12-07 20:10 · CF 권장안): '그대로'(확정값과 같은 값) 학생을 저장 없이 다룬 것으로 닫는다. 백엔드 쓰기 0 —
/// 폐기(`discarded_in_scan_page`)와 달리 화면 기록에 '그대로 둠'으로 남는다. [ScanStudentReviewBoardActions]를 깨지 않게
/// 따로 둔다 — 구현하지 않은 actions면 보드는 지금처럼 '그대로' 행에 할 일이 없다.
abstract interface class ScanStudentReviewKeepActions {
  Future<void> keepUnchanged(ScannerCandidate candidate);
}

/// W1(㉖ · CM 12-10 00:40): '검토 마침' — 남은 할 일이 없는 학생 결과 검토를 닫고 스캔 고르기로 돌아간다(최근 스캔 기록은
/// 남는다). [ScanStudentReviewBoardActions]를 깨지 않게 따로 둔다 — 구현하지 않은 actions면 보드에 '검토 마침' 줄이 없다.
abstract interface class ScanStudentReviewFinishActions {
  void finishReview();
}

/// ㉓ 7 D(CM 12-06 06:50): 묶음 저장([runScanReviewVerifiedSave]) 동안 현재값 다시 읽기를 끝에 한 번만 하게 하는 actions.
/// [ScanStudentReviewBoardActions]를 깨지 않게 따로 둔다 — 구현하지 않은 actions면 지금처럼 commit마다 다시 읽는다.
abstract interface class ScanStudentReviewBatchActions {
  Future<T> batch<T>(Future<T> Function() body);
}

/// 쓰기(commit · defer) 오류 코드별 사용자 문구(할 일 + 원 코드). 모르는 오류는 원문 그대로다.
const scanReviewWriteErrorTexts = <String, String>{
  'review_queue_full': '검토 대기 저장 공간이 가득 찼습니다. 검토 대기 학생을 먼저 적용한 뒤 다시 실행해 주십시오',
  'revision_conflict': '그사이 저장소가 바뀌었습니다. 현재값을 다시 읽었으니 다시 실행해 주십시오',
  'candidate_revision_conflict': '그사이 후보가 바뀌었습니다. 결과를 다시 읽은 뒤 다시 실행해 주십시오',
  'session_not_committable': '끝나지 않은 스캔은 저장할 수 없습니다. 스캔이 끝난 뒤 다시 실행해 주십시오',
  'profile_mismatch': '다른 계정의 스캔 결과입니다. 그 계정을 고른 뒤 다시 실행해 주십시오',
  'persistence_deferred': '지금은 저장을 처리할 수 없습니다. 잠시 뒤 다시 실행해 주십시오',
  'idempotency_conflict': '요청 번호가 겹쳤습니다. 다시 실행하면 새 요청으로 보냅니다',
  'scanner_busy': '스캔이 진행 중입니다. 스캔이 끝난 뒤 다시 실행해 주십시오',
  'repository_busy': '저장소가 다른 작업을 하고 있습니다. 잠시 뒤 다시 실행하면 같은 요청을 다시 보냅니다',
  'persistence_failed': '저장에 실패했습니다. 저장 폴더의 쓰기 권한과 디스크 공간을 확인한 뒤 다시 실행해 주십시오',
  'profile_not_found': '저장할 계정을 찾을 수 없습니다. 계정을 고른 뒤 다시 실행해 주십시오',
  'candidate_not_found': '후보를 찾을 수 없습니다. 결과를 다시 읽어 주십시오',
  'session_not_found': '스캔 세션이 사라졌습니다. 다시 스캔하거나 검토 대기를 다시 열어 주십시오',
  'review_required': '먼저 검토해 승인해야 합니다. 고치기 · 재검증 뒤 다시 실행해 주십시오',
  'invalid_candidate': '저장할 수 없는 값이 있습니다. 고치기 · 재검증 뒤 다시 실행해 주십시오',
};

/// [error]의 사용자 문구. 백엔드 오류(`BackendRemoteException`) · Mock 오류(`StateError(code)`)는 코드로 찾고, 응답을 받지
/// 못한 경우(시간 초과 · 연결 끊김)는 같은 요청을 다시 보낸다고 알린다. 그 밖은 원문 그대로다.
String scanReviewWriteErrorText(Object error) {
  final code = switch (error) {
    BackendRemoteException(:final code) => code,
    StateError(:final message) => message,
    _ => null,
  };
  final text = code == null ? null : scanReviewWriteErrorTexts[code];
  if (text != null) return '$text ($code)';
  if (error is TimeoutException || error is BackendDisconnectedException) {
    return '응답을 받지 못했습니다. 다시 실행하면 같은 요청을 다시 보냅니다';
  }
  return '$error';
}

/// 순차 적용 한 번의 결과.
class ScanReviewApplyRun {
  const ScanReviewApplyRun({
    required this.appliedIds,
    required this.remainingIds,
    required this.repositoryRevision,
    this.deferredIds = const [],
    this.rejectedIds = const [],
    this.failed,
    this.error,
  });

  /// R-91: 승인(백엔드 재검증) 뒤 더는 검증된 새 학생이 아니어서 저장하지 않고 넘긴 후보 id(넘긴 순서). 남긴 것으로 세지 않는다.
  final List<String> rejectedIds;

  /// 적용에 성공한 후보 id(적용한 순서).
  final List<String> appliedIds;

  /// 검토 대기로 저장한 후보 id(저장한 순서, X2S).
  final List<String> deferredIds;

  /// 적용하지 않고 남긴 후보 id(멈춘 후보 포함, 원래 순서).
  final List<String> remainingIds;

  /// 마지막으로 알게 된 repository revision(성공이 없으면 시작 revision).
  final int repositoryRevision;

  /// 멈춘 후보. 모두 성공했거나 보드가 사라져 멈췄으면 null.
  final ScannerCandidate? failed;
  final String? error;

  bool get stopped => failed != null;
}

/// FD-144 프론트 순차 적용: 후보마다 approve(이미 승인된 후보는 건너뜀) → commit. [deferIds]에 든 후보는 승인하지 않고
/// [deferActions]로 검토 대기 저장한다(X2S D1). commit · defer 응답 revision을 다음 후보의 expected로 쓰고, 어느 단계든
/// 실패하면 그 후보에서 멈춰 나머지를 남긴다(D4 — 성공으로 세지 않고 다시 시도하지 않는다). [isActive]가 false가 되면(보드가
/// 사라짐) 다음 후보를 시작하지 않는다. [onStep]은 후보를 시작하기 전에 부른다(앞에서 끝난 수, 지금 후보).
Future<ScanReviewApplyRun> runScanReviewSequentialApply({
  required List<ScannerCandidate> candidates,
  required int startRevision,
  required ScanStudentReviewBoardActions actions,
  Set<String> deferIds = const {},
  ScanStudentReviewDeferActions? deferActions,
  bool Function()? isActive,
  void Function(int done, ScannerCandidate candidate)? onStep,
}) async {
  var revision = startRevision;
  final applied = <String>[];
  final deferred = <String>[];
  for (var index = 0; index < candidates.length; index += 1) {
    final candidate = candidates[index];
    if (isActive != null && !isActive()) {
      return ScanReviewApplyRun(
        appliedIds: applied,
        deferredIds: deferred,
        remainingIds: [for (final item in candidates.skip(index)) item.id],
        repositoryRevision: revision,
      );
    }
    onStep?.call(index, candidate);
    try {
      if (deferIds.contains(candidate.id)) {
        if (deferActions == null) {
          throw StateError('검토 대기 저장을 지원하지 않습니다');
        }
        revision = await deferActions.defer(
          candidate,
          expectedRepositoryRevision: revision,
        );
        deferred.add(candidate.id);
        continue;
      }
      final approved = candidate.approved
          ? candidate
          : await actions.approve(candidate);
      revision = await actions.commit(
        approved,
        expectedRepositoryRevision: revision,
      );
      applied.add(candidate.id);
    } catch (error) {
      return ScanReviewApplyRun(
        appliedIds: applied,
        deferredIds: deferred,
        remainingIds: [for (final item in candidates.skip(index)) item.id],
        repositoryRevision: revision,
        failed: candidate,
        error: scanReviewWriteErrorText(error),
      );
    }
  }
  return ScanReviewApplyRun(
    appliedIds: applied,
    deferredIds: deferred,
    remainingIds: const [],
    repositoryRevision: revision,
  );
}

/// R-91(사용자 12-03 22:46 · CM 23:00 · MMC 23:54 · CM 12-04 00:50): `검증된 n명 모두 저장`. 후보마다 approve(이미 승인된
/// 후보는 건너뜀) → commit 한다. **보드가 따로 재검증하지 않는다** — approve가 백엔드에서 다시 검증하고(값이 안 바뀌면 애용품
/// 증명은 그대로), 따로 부르는 재검증은 R-73 애용품 증명을 거둬 검증된 학생을 '확인 필요'로 뒤집을 수 있다. 승인된 후보가
/// 여전히 [stillVerified]일 때만 commit하고, 아니면 저장하지 않고 [ScanReviewApplyRun.rejectedIds]에 넣고 다음 후보로 간다
/// (확인 필요로 남는다). approve · commit이 실패하면 그 후보에서 멈춰 나머지를 남긴다([runScanReviewSequentialApply]와 같은
/// D4 규칙). [isActive] · [onStep]도 같다.
Future<ScanReviewApplyRun> runScanReviewVerifiedSave({
  required List<ScannerCandidate> candidates,
  required int startRevision,
  required ScanStudentReviewBoardActions actions,
  required bool Function(ScannerCandidate candidate) stillVerified,
  bool Function()? isActive,
  void Function(int done, ScannerCandidate candidate)? onStep,
}) async {
  var revision = startRevision;
  final applied = <String>[];
  final rejected = <String>[];
  for (var index = 0; index < candidates.length; index += 1) {
    final candidate = candidates[index];
    if (isActive != null && !isActive()) {
      return ScanReviewApplyRun(
        appliedIds: applied,
        rejectedIds: rejected,
        remainingIds: [for (final item in candidates.skip(index)) item.id],
        repositoryRevision: revision,
      );
    }
    onStep?.call(index, candidate);
    try {
      final approved = candidate.approved
          ? candidate
          : await actions.approve(candidate);
      if (!stillVerified(approved)) {
        rejected.add(candidate.id);
        continue;
      }
      revision = await actions.commit(
        approved,
        expectedRepositoryRevision: revision,
      );
      applied.add(candidate.id);
    } catch (error) {
      return ScanReviewApplyRun(
        appliedIds: applied,
        rejectedIds: rejected,
        remainingIds: [for (final item in candidates.skip(index)) item.id],
        repositoryRevision: revision,
        failed: candidate,
        error: scanReviewWriteErrorText(error),
      );
    }
  }
  return ScanReviewApplyRun(
    appliedIds: applied,
    rejectedIds: rejected,
    remainingIds: const [],
    repositoryRevision: revision,
  );
}
