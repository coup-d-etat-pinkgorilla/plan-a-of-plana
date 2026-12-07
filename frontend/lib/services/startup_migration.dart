// X3BD(contracts/startup-user-data-v1, XB X3B cf-handoff 2026-10-25): 첫 시작의 사용자 데이터 이관이 아직 도는 동안의 전역
// 진행 응답.
//
// 백엔드는 stdio를 먼저 열고 이관이 끝날 때까지 모든 신뢰된 요청에 같은 `user_data_migrating`을 돌려준다(method별 오류
// 집합보다 먼저). error는 정확히 `code` · `message` · `retryable: true` · `details`, details는 정확히 7키 — `phase` · 네 수
// (0 이상 정수 또는 null) · `source_kept: true` · `restart_required: false`다. 모르는 키 · 다른 타입 · 다른 값은 해독하지 않는다
// (프로토콜 오류). 진행은 성공 DTO나 빈 계정이 아니다. 수는 지금 단계의 값이다(단계마다 0부터, verifying은 원본 + 사본을
// 읽어 합계가 copying의 2배). 시작 probe만 약 500ms 뒤 새 요청으로 다시 묻는다 — 일반 요청은 다시 보내지 않는다.
import 'package:flutter/foundation.dart';

const userDataMigratingCode = 'user_data_migrating';

/// 계약 `details.phase`(schema enum 순서).
enum UserDataMigrationPhase {
  checking('checking'),
  copying('copying'),
  verifying('verifying'),
  initializing('initializing');

  const UserDataMigrationPhase(this.wire);

  final String wire;

  static UserDataMigrationPhase? fromWire(Object? value) {
    for (final phase in values) {
      if (phase.wire == value) return phase;
    }
    return null;
  }
}

/// 받은 이관 진행(정상 전환 전). 모르는 수는 null로 둔다 — 0이나 완료로 바꾸지 않는다.
@immutable
class UserDataMigrationProgress {
  const UserDataMigrationProgress({
    required this.phase,
    required this.message,
    this.completedFiles,
    this.totalFiles,
    this.completedBytes,
    this.totalBytes,
  });

  final UserDataMigrationPhase phase;

  /// 백엔드 안내 문구(경로 · 파일명 없음). 화면은 앱 문구를 쓴다 — 진단용.
  final String message;
  final int? completedFiles;
  final int? totalFiles;
  final int? completedBytes;
  final int? totalBytes;

  /// 옮길 옛 파일이 하나라도 보였는가. 새 설치도 엔진이 빈 옛 폴더를 한 번 확인하며 '확인 중 · 파일 0(또는 모름)'
  /// 상태를 잠깐 지난다 — 그때 첫 요청이 걸리면 '이전 자료를 옮기는 중'이 번쩍였다(관문 부하에서 f1r (a)가 5번에 1번 짐).
  /// 진짜 이관은 확인 단계에서 곧바로 파일 수가 는다.
  bool get foundLegacyFiles =>
      (completedFiles ?? 0) > 0 || (totalFiles ?? 0) > 0;

  /// 응답 `payload.error` 전체를 strict 해독한다(아니면 null — 그때는 프로토콜 오류다).
  static UserDataMigrationProgress? fromWireError(Map<String, dynamic> error) {
    const errorKeys = {'code', 'message', 'retryable', 'details'};
    const detailKeys = {
      'phase',
      'completed_files',
      'total_files',
      'completed_bytes',
      'total_bytes',
      'source_kept',
      'restart_required',
    };
    final message = error['message'];
    final details = error['details'];
    if (error.length != errorKeys.length ||
        !error.keys.toSet().containsAll(errorKeys) ||
        error['code'] != userDataMigratingCode ||
        message is! String ||
        message.isEmpty ||
        error['retryable'] != true ||
        details is! Map ||
        details.length != detailKeys.length ||
        !details.keys.toSet().containsAll(detailKeys) ||
        details['source_kept'] != true ||
        details['restart_required'] != false) {
      return null;
    }
    final phase = UserDataMigrationPhase.fromWire(details['phase']);
    if (phase == null) return null;
    const counts = [
      'completed_files',
      'total_files',
      'completed_bytes',
      'total_bytes',
    ];
    for (final key in counts) {
      final value = details[key];
      if (value != null && (value is! int || value < 0)) return null;
    }
    return UserDataMigrationProgress(
      phase: phase,
      message: message,
      completedFiles: details['completed_files'] as int?,
      totalFiles: details['total_files'] as int?,
      completedBytes: details['completed_bytes'] as int?,
      totalBytes: details['total_bytes'] as int?,
    );
  }

  /// [BackendRemoteException.details]로 돌려줄 7키(계약 모양 그대로).
  Map<String, dynamic> toWireDetails() => {
    'phase': phase.wire,
    'completed_files': completedFiles,
    'total_files': totalFiles,
    'completed_bytes': completedBytes,
    'total_bytes': totalBytes,
    'source_kept': true,
    'restart_required': false,
  };

  /// 지금 단계의 바이트 진행 비율(0~1). 합계를 모르거나 0이거나, 완료 수를 모르거나 합계보다 크면 null(알 수 없음 — 0%나
  /// 완료로 보이지 않는다).
  double? get byteFraction => _fraction(completedBytes, totalBytes);

  /// 파일 진행 비율. 규칙은 [byteFraction]과 같다.
  double? get fileFraction => _fraction(completedFiles, totalFiles);

  static double? _fraction(int? completed, int? total) {
    if (completed == null || total == null || total <= 0) return null;
    if (completed > total) return null;
    return completed / total;
  }

  @override
  bool operator ==(Object other) =>
      other is UserDataMigrationProgress &&
      other.phase == phase &&
      other.message == message &&
      other.completedFiles == completedFiles &&
      other.totalFiles == totalFiles &&
      other.completedBytes == completedBytes &&
      other.totalBytes == totalBytes;

  @override
  int get hashCode => Object.hash(
    phase,
    message,
    completedFiles,
    totalFiles,
    completedBytes,
    totalBytes,
  );
}
