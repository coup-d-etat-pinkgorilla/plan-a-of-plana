// X4E(contracts/startup-practice-v1): 남은 튜토리얼 임시 계정을 안전하게 정리하지 못해 백엔드가 일반 계정 노출을 막은
// 상태. 백엔드는 모든 신뢰된 요청에 같은 전역 `practice_cleanup_failed`(code · message · retryable:true, details 없음)로
// 답한다 — 해독 규칙은 X4D [isPracticeCleanupFailedError].
//
// SU1 `user_data_migration_failed`와 같은 방식이다: 일반(practice 아닌) 요청이 이 오류를 받으면 client가 첫 실패를 잡고,
// 재연결로는 풀리지 않는다. 원인을 해결한 뒤 'Backend 재시작'(SU2와 같은 길)만 비우고 새 프로세스로 다시 시도한다(시작
// 복구가 다시 돈다). practice 메서드(튜토리얼 시작 · 끝 · 정리)의 같은 오류는 튜토리얼 화면이 '다시 시도'로 다룬다.
import 'package:flutter/foundation.dart';

import 'repository_service.dart' show isPracticeCleanupFailedError;

/// 받은 시작 정리 실패(진짜 계정은 백엔드가 그대로 둔다).
@immutable
class PracticeCleanupFailure {
  const PracticeCleanupFailure({required this.message});

  /// 백엔드의 안전한 안내 문구(화면은 앱 문구를 쓴다 — 진단용).
  final String message;

  /// strict 모양이 아니면 null(그때는 프로토콜 오류다).
  static PracticeCleanupFailure? fromWireError(Map<String, dynamic> error) =>
      isPracticeCleanupFailedError(error)
      ? PracticeCleanupFailure(message: error['message'] as String)
      : null;

  @override
  bool operator ==(Object other) =>
      other is PracticeCleanupFailure && other.message == message;

  @override
  int get hashCode => message.hashCode;
}
