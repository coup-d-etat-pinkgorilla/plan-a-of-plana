// 빈 상태 · 계산 엔진 연결 전(F3c-2, 시안 Empty-Backend — F3d에서 넘어온 7번째 빈 상태).
//
// 셸이 백엔드 연결 전 · 끊김이 [emptyBackendGrace] 넘게 이어질 때 본문 위에 반투명 막 + 안내 패널을 띄우고, 머리글 연결
// 칩을 [EmptyBackendHeaderChip](빨강 "계산 엔진 연결 안 됨")으로 바꾼다. 시작 직후 잠깐 연결 중인 것은 띄우지 않는다.
// "다시 연결"은 기존 재연결 경로(`AppService.reconnect`, 설정 · 복구 배너와 같음)다. 시안의 "자동으로 다시 연결하는 중 ·
// 3번째 시도"는 앱에 자동 재시도 · 시도 횟수가 없어 지금 연결 상태 문구로 바꿨다.
// SU1: 사용자 데이터 이관 실패(contracts/startup-user-data-v1)도 같은 자리에 띄운다 — 대기 시간 없이 바로, 풀리지 않는다.
// 문구는 워커 문구(reason별 한 줄 + 공통 안내, 경로 · 파일명 · 예외 원문 없음). "다시 연결" 대신 "재시작 필요" 안내만
// 둔다. SU2: 원인을 해결한 뒤 설정의 'Backend 재시작'(또는 앱 재시작)으로 다시 시도한다 — 덮개 자체에는 재시작 동작이 없다.
// X4E: 시작 임시 계정 정리 실패(contracts/startup-practice-v1)도 같은 자리 · 같은 규칙(바로 · 재연결 없음 · 재시작 필요).
// X3BD: 첫 시작 이관 진행(`user_data_migrating`)도 같은 자리에 바로 띄운다 — 단계(4) · 지금 단계의 파일 · 바이트 수. 합계를
// 모르면 분모 · % · 막대를 숨기고, 모르는 값을 0%나 완료로 보이지 않는다. 끝나면(정상 전환) 덮개가 저절로 걷힌다. 도는
// 표시는 없다(진행 줄이 0.5초마다 바뀐다). 실패가 오면 실패 문구가 먼저다.
import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../services/app_service.dart';
import '../geometry/diagonal_geometry.dart';
import '../kit/buttons.dart';
import '../kit/kit_pressable.dart';
import '../kit/titles.dart';
import 'lifted_path_shadow.dart';
import 'section_template_surface.dart' show buildRoundedSectionPolygon;

/// 연결 전 · 끊김이 이만큼 이어지면 덮개를 띄운다(시작 직후 연결 중 깜빡임 방지).
const emptyBackendGrace = Duration(milliseconds: 1500);

/// 시안 패널 1040×300, 모서리 18, 본문(머리글 아래 1208) 위에서 376.
const emptyBackendPanelSize = Size(1040, 300);
const _panelRadius = 18.0;

/// 패널 세로 자리: 본문 높이 1208에서 패널 위 376(시안 y560 − 184). 바깥 여백 [_panelMargin] 안에서의 정렬 값이다.
const _panelMargin = 24.0;
const _panelAlignmentY =
    (376 - _panelMargin) / (1208 - 2 * _panelMargin - 300) * 2 - 1;

const _scrim = Color.fromRGBO(6, 10, 16, 0.55);
const _panelFill = Color.fromRGBO(29, 42, 58, 0.98);

const emptyBackendTitle = '계산 엔진을 기다리는 중입니다';
const emptyBackendLead = '계산 엔진이 아직 켜지지 않았습니다. 대개 5초 안에 켜집니다.';
const emptyBackendNote = '켜지면 이 화면이 저절로 채워집니다. 오래 걸리면 다시 연결합니다.';
const emptyBackendSettingsLink = '설정 · 계산 엔진 연결 보기';
const emptyBackendReconnect = '다시 연결';

/// SU1 사용자 데이터 이관 실패 문구(워커 문구).
const userDataBlockedTitle = '사용자 데이터를 옮기지 못했습니다';

/// ⑮ AW-56: 사용자 폴더 · 계정 저장 위치가 앱 폴더 안이거나 전체 경로가 아니라 시작하지 않았을 때의 제목.
const userDataLocationUnsafeTitle = '사용자 데이터 위치를 쓸 수 없습니다';
const userDataBlockedNote =
    "기존 사용자 데이터는 그대로 남아 있습니다. 원인을 해결한 뒤 설정에서 'Backend 재시작'을 눌러 주십시오(앱을 다시 시작해도 됩니다).";
const userDataBlockedStatus = '다시 연결로는 풀리지 않습니다 · Backend 재시작 필요';
const userDataRestartRequired = '재시작 필요';

/// X4E 시작 임시 계정 정리 실패 문구(워커 문구). 상태 줄 · 안내 칸은 SU1/SU2와 같다(같은 'Backend 재시작' 길).
const practiceCleanupBlockedTitle = '임시 계정 정리를 끝내지 못했습니다';
const practiceCleanupBlockedLead = '진짜 계정은 그대로입니다. 지난 튜토리얼의 임시 계정만 지우지 못했습니다.';
const practiceCleanupBlockedNote =
    "원인을 해결한 뒤 설정에서 'Backend 재시작'을 눌러 주십시오(앱을 다시 시작해도 됩니다). 계산 엔진이 시작할 때 다시 정리합니다.";

/// X3BD 이관 진행 문구(워커 문구 — MN1 CM 첫 이관 안내 두 문장과 같은 말씨).
const userDataMigratingTitle = '이전 자료를 옮기는 중입니다';
const userDataMigratingLead = '이전 자료는 그대로 두고 복사해서 씁니다(원본 삭제 없음).';
const userDataMigratingNote =
    '처음 시작할 때 한 번만 옮기며, 끝나면 이 화면이 저절로 넘어갑니다. 창을 닫아도 원본은 그대로이고, 다시 시작하면 이어서 옮깁니다.';
const userDataMigratingNotice = '자동으로 넘어감';

/// 단계 이름(계약 phase 4개 순서).
String userDataMigrationPhaseText(UserDataMigrationPhase phase) =>
    switch (phase) {
      UserDataMigrationPhase.checking => '자료 확인 중',
      UserDataMigrationPhase.copying => '복사 중',
      UserDataMigrationPhase.verifying => '복사본 확인 중',
      UserDataMigrationPhase.initializing => '마무리 중',
    };

/// 진행 한 줄: "단계 n/4 이름 · 파일 a/b · x / y MB · p%". 수는 지금 단계의 값이다(단계마다 0부터 — verifying은 원본과
/// 사본을 함께 읽어 합계가 복사의 2배). 합계를 모르면(null · 0 · 완료 수보다 작음) 분모와 %를 숨기고, 완료 수를 모르면 그
/// 항목을 뺀다.
String userDataMigrationProgressText(UserDataMigrationProgress progress) {
  final parts = [
    '단계 ${progress.phase.index + 1}/${UserDataMigrationPhase.values.length} '
        '${userDataMigrationPhaseText(progress.phase)}',
  ];
  final files = progress.completedFiles;
  final totalFiles = progress.totalFiles;
  if (files != null) {
    parts.add(
      progress.fileFraction == null || totalFiles == null
          ? '파일 ${_count(files)}개'
          : '파일 ${_count(files)}/${_count(totalFiles)}',
    );
  }
  final bytes = progress.completedBytes;
  final totalBytes = progress.totalBytes;
  if (bytes != null) {
    parts.add(
      progress.byteFraction == null || totalBytes == null
          ? _bytes(bytes)
          : '${_bytes(bytes)} / ${_bytes(totalBytes)}',
    );
  }
  final fraction = userDataMigrationFraction(progress);
  if (fraction != null) parts.add('${(fraction * 100).floor()}%');
  return parts.join(' · ');
}

/// 막대 · %에 쓰는 비율: 바이트를 알면 바이트, 아니면 파일. 둘 다 모르면 null(막대를 그리지 않는다).
double? userDataMigrationFraction(UserDataMigrationProgress progress) =>
    progress.byteFraction ?? progress.fileFraction;

String _count(int value) {
  final digits = '$value';
  final buffer = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) buffer.write(',');
    buffer.write(digits[index]);
  }
  return buffer.toString();
}

String _bytes(int value) {
  const units = ['KB', 'MB', 'GB', 'TB'];
  if (value < 1024) return '$value B';
  var amount = value / 1024;
  var unit = 0;
  while (amount >= 1024 && unit < units.length - 1) {
    amount /= 1024;
    unit += 1;
  }
  return '${amount.toStringAsFixed(1)} ${units[unit]}';
}

/// 계약 reason → 한 줄(경로 · 파일명 없음).
String userDataMigrationReasonText(UserDataMigrationReason reason) =>
    switch (reason) {
      UserDataMigrationReason.userDataBusy =>
        '다른 프로그램(다른 Plan A of Plana 창 등)이 사용자 데이터를 쓰고 있습니다.',
      UserDataMigrationReason.userDataLinkNotMigrated =>
        '사용자 데이터 폴더에 바로 가기(연결) 항목이 있어 옮기지 않았습니다.',
      UserDataMigrationReason.userDataFolderInvalid =>
        '기존 사용자 데이터 폴더의 구성이 올바르지 않습니다.',
      UserDataMigrationReason.v7UserRootInvalid =>
        '새 사용자 데이터 폴더를 만들거나 쓸 수 없습니다.',
      UserDataMigrationReason.v7DestinationUnrecognised =>
        '새 사용자 데이터 자리에 알아볼 수 없는 자료가 이미 있습니다.',
      UserDataMigrationReason.legacyRepositoryRecoveryRequired =>
        '기존 사용자 데이터에 끝나지 않은 저장이 있어 먼저 복구해야 합니다.',
      UserDataMigrationReason.userDataChangedDuringMigration =>
        '옮기는 동안 기존 사용자 데이터가 바뀌었습니다.',
      UserDataMigrationReason.userDataIoError =>
        '사용자 데이터를 읽거나 쓰지 못했습니다(디스크 · 권한 오류).',
      UserDataMigrationReason.userDataMigrationFailed =>
        '알 수 없는 이유로 사용자 데이터를 옮기지 못했습니다.',
      UserDataMigrationReason.migrationStagingUnrecognised =>
        '지난번에 옮기다 만 자료에 알아볼 수 없는 항목이 있어 이어서 옮기지 않았습니다.',
      UserDataMigrationReason.migrationStagingSourceChanged =>
        '지난번에 옮기다 멈춘 뒤 기존 사용자 데이터가 바뀌어 이어서 옮기지 않았습니다.',
      UserDataMigrationReason.migrationStagingConflict =>
        '옮기다 만 자료가 여러 개 있어 어느 것을 이어 쓸지 정하지 못했습니다.',
      UserDataMigrationReason.userDataLocationUnsafe =>
        '사용자 데이터 위치가 앱 폴더 안이거나 전체 경로가 아닙니다.',
    };

/// 덮개 제목: 위치 거절(AW-56)은 옮기다 실패한 것이 아니므로 제목을 따로 둔다.
String userDataBlockedTitleFor(UserDataMigrationReason reason) =>
    reason == UserDataMigrationReason.userDataLocationUnsafe
    ? userDataLocationUnsafeTitle
    : userDataBlockedTitle;

/// 아래 줄 상태 문구(워커 문구 — 시안 "자동으로 다시 연결하는 중 · 3번째 시도"의 자리).
String emptyBackendStatusText(BackendConnection connection, bool reconnecting) {
  if (reconnecting) return '다시 연결하는 중';
  return connection == BackendConnection.connecting
      ? '계산 엔진에 연결하는 중'
      : '연결되지 않았습니다 · 다시 연결을 눌러 주십시오';
}

/// 본문 덮개: 반투명 막(뒤 화면 입력을 막는다) + 가운데 안내 패널. 창이 작으면 패널만 같은 비율로 줄인다.
class EmptyBackendOverlay extends StatelessWidget {
  const EmptyBackendOverlay({
    super.key,
    required this.connection,
    required this.reconnecting,
    required this.onReconnect,
    required this.onOpenSettings,
    this.error,
    this.userDataFailure,
    this.practiceCleanupFailure,
    this.migration,
  });

  final BackendConnection connection;
  final bool reconnecting;
  final VoidCallback onReconnect;

  /// 설정 링크. null이면 링크를 숨긴다(X3BD — 타이틀에는 셸 설정이 없다).
  final VoidCallback? onOpenSettings;

  /// 마지막 다시 연결 실패 문구.
  final String? error;

  /// SU1: 있으면 이관 실패 문구 · "앱 다시 시작 필요" 안내(다시 연결 버튼 없음).
  final UserDataMigrationFailure? userDataFailure;

  /// X4E: 있으면 시작 임시 계정 정리 실패 문구 · "재시작 필요" 안내(다시 연결 버튼 없음). 이관 실패가 먼저다.
  final PracticeCleanupFailure? practiceCleanupFailure;

  /// X3BD: 있으면 이관 진행 문구 · 진행 줄 · 막대(다시 연결 버튼 없음). 두 실패가 먼저다.
  final UserDataMigrationProgress? migration;

  static const overlayKey = ValueKey('empty-backend-overlay');
  static const panelKey = ValueKey('empty-backend-panel');
  static const reconnectKey = ValueKey('empty-backend-reconnect');
  static const settingsKey = ValueKey('empty-backend-settings');
  static const statusKey = ValueKey('empty-backend-status');
  static const restartRequiredKey = ValueKey('empty-backend-restart-required');
  static const migrationBarKey = ValueKey('empty-backend-migration-bar');
  static const migrationNoticeKey = ValueKey('empty-backend-migration-notice');

  @override
  Widget build(BuildContext context) => Stack(
    key: overlayKey,
    fit: StackFit.expand,
    children: [
      const ModalBarrier(dismissible: false, color: _scrim),
      Align(
        alignment: const Alignment(0, _panelAlignmentY),
        child: Padding(
          padding: const EdgeInsets.all(_panelMargin),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: _Panel(
              connection: connection,
              reconnecting: reconnecting,
              onReconnect: onReconnect,
              onOpenSettings: onOpenSettings,
              error: error,
              userDataFailure: userDataFailure,
              practiceCleanupFailure: practiceCleanupFailure,
              migration: migration,
            ),
          ),
        ),
      ),
    ],
  );
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.connection,
    required this.reconnecting,
    required this.onReconnect,
    required this.onOpenSettings,
    required this.error,
    required this.userDataFailure,
    required this.practiceCleanupFailure,
    required this.migration,
  });

  final BackendConnection connection;
  final bool reconnecting;
  final VoidCallback onReconnect;
  final VoidCallback? onOpenSettings;
  final String? error;
  final UserDataMigrationFailure? userDataFailure;
  final PracticeCleanupFailure? practiceCleanupFailure;
  final UserDataMigrationProgress? migration;

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    final failure = userDataFailure;
    // X4E: 이관 실패가 없을 때만 정리 실패를 본다(둘 다 재시작으로 다시 시도하는 시작 차단).
    final cleanup = failure == null ? practiceCleanupFailure : null;
    final blocked = failure != null || cleanup != null;
    // X3BD: 실패가 없을 때만 이관 진행을 본다.
    final progress = blocked ? null : migration;
    final fraction = progress == null
        ? null
        : userDataMigrationFraction(progress);
    final onOpenSettings = this.onOpenSettings;
    final title = failure != null
        ? userDataBlockedTitleFor(failure.reason)
        : cleanup != null
        ? practiceCleanupBlockedTitle
        : progress != null
        ? userDataMigratingTitle
        : emptyBackendTitle;
    final spinning =
        !blocked &&
        progress == null &&
        (reconnecting || connection == BackendConnection.connecting);
    final cut = diagonalCutDepth(emptyBackendPanelSize.height);
    final path = buildRoundedSectionPolygon([
      Offset(cut, 0),
      Offset(emptyBackendPanelSize.width, 0),
      Offset(emptyBackendPanelSize.width - cut, emptyBackendPanelSize.height),
      Offset(0, emptyBackendPanelSize.height),
    ], radius: _panelRadius);
    return SizedBox.fromSize(
      key: EmptyBackendOverlay.panelKey,
      size: emptyBackendPanelSize,
      child: Semantics(
        container: true,
        label: title,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            LiftedPathShadow(path: path),
            Positioned.fill(child: CustomPaint(painter: _PanelPainter(path))),
            // 제목(시안 82,30): 분홍 막대 7×24 + 경기천년제목 24.
            Positioned(
              left: 82,
              top: 30,
              right: 82,
              child: Row(
                children: [
                  const TitleBar(width: 7, height: 24),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: kitDisplayStyle(24),
                    ),
                  ),
                ],
              ),
            ),
            // 안내(시안 72,92, 폭 860): 굵은 17 + 흐린 13.5, 사이 8.
            Positioned(
              left: 72,
              top: 92,
              width: 860,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    failure != null
                        ? userDataMigrationReasonText(failure.reason)
                        : cleanup != null
                        ? practiceCleanupBlockedLead
                        : progress != null
                        ? userDataMigratingLead
                        : emptyBackendLead,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppFonts.body,
                      fontFamilyFallback: AppFonts.fallback,
                      fontSize: 17,
                      height: 1.45,
                      fontWeight: FontWeight.w700,
                      color: AppColors.text,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    failure != null
                        ? userDataBlockedNote
                        : cleanup != null
                        ? practiceCleanupBlockedNote
                        : progress != null
                        ? userDataMigratingNote
                        : emptyBackendNote,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppFonts.body,
                      fontFamilyFallback: AppFonts.fallback,
                      fontSize: 13.5,
                      height: 1.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            // X3BD: 진행 막대(안내와 아래 줄 사이). 비율을 모르면 그리지 않는다(빈 막대 = 0%로 보이지 않게).
            if (fraction != null)
              Positioned(
                left: 72,
                top: 192,
                width: 860,
                height: 6,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    key: EmptyBackendOverlay.migrationBarKey,
                    value: fraction,
                    minHeight: 6,
                    color: AppColors.accent,
                    backgroundColor: AppColors.text.withValues(alpha: 0.12),
                  ),
                ),
              ),
            // 아래 줄(시안 53,216, 폭 880, 간격 14): 도는 표시 · 상태 · 설정 링크 · 다시 연결.
            Positioned(
              left: 53,
              top: 216,
              width: 880,
              height: 46,
              child: Row(
                children: [
                  if (spinning) ...[
                    const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.accent,
                      ),
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Text(
                      blocked
                          ? userDataBlockedStatus
                          : progress != null
                          ? userDataMigrationProgressText(progress)
                          : error == null
                          ? emptyBackendStatusText(connection, reconnecting)
                          : '다시 연결하지 못했습니다 · $error',
                      key: EmptyBackendOverlay.statusKey,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppFonts.body,
                        fontFamilyFallback: AppFonts.fallback,
                        fontSize: 13,
                        color: progress != null
                            ? AppColors.text
                            : error == null && !blocked
                            ? AppColors.textMuted
                            : AppTones.danger.foreground,
                      ),
                    ),
                  ),
                  if (onOpenSettings != null) ...[
                    const SizedBox(width: 14),
                    KitPressable(
                      key: EmptyBackendOverlay.settingsKey,
                      onPressed: onOpenSettings,
                      semanticLabel: emptyBackendSettingsLink,
                      builder: (context, state) => Text(
                        emptyBackendSettingsLink,
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: AppFonts.body,
                          fontFamilyFallback: AppFonts.fallback,
                          fontSize: 13,
                          color: AppColors.accentText,
                          decoration: state.hovered || state.focused
                              ? TextDecoration.underline
                              : TextDecoration.none,
                          decorationColor: AppColors.accentText,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 14),
                  if (blocked)
                    const _RestartRequiredNotice()
                  else if (progress != null)
                    const _MigratingNotice()
                  else
                    TonalButton(
                      key: EmptyBackendOverlay.reconnectKey,
                      label: emptyBackendReconnect,
                      icon: Icons.sync,
                      variant: TonalButtonVariant.primary,
                      height: 46,
                      horizontalPadding: 20,
                      fontSize: 14,
                      onPressed: reconnecting ? null : onReconnect,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// SU1: "다시 연결" 자리의 안내(누를 수 없다 — SU2: 재시작은 설정의 'Backend 재시작'에서 한다).
class _RestartRequiredNotice extends StatelessWidget {
  const _RestartRequiredNotice();

  @override
  Widget build(BuildContext context) => Container(
    key: EmptyBackendOverlay.restartRequiredKey,
    height: 46,
    padding: const EdgeInsets.symmetric(horizontal: 20),
    decoration: BoxDecoration(
      color: AppColors.danger.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: AppColors.danger.withValues(alpha: 0.65)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.restart_alt, size: 18, color: AppTones.danger.foreground),
        const SizedBox(width: 8),
        Text(
          userDataRestartRequired,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppFonts.body,
            fontFamilyFallback: AppFonts.fallback,
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppTones.danger.foreground,
          ),
        ),
      ],
    ),
  );
}

/// X3BD: 이관 중 "다시 연결" 자리의 안내(누를 수 없다 — 끝나면 저절로 넘어간다).
class _MigratingNotice extends StatelessWidget {
  const _MigratingNotice();

  @override
  Widget build(BuildContext context) => Container(
    key: EmptyBackendOverlay.migrationNoticeKey,
    height: 46,
    padding: const EdgeInsets.symmetric(horizontal: 20),
    decoration: BoxDecoration(
      color: AppColors.accent.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: AppColors.accent.withValues(alpha: 0.65)),
    ),
    child: const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.drive_file_move_outline,
          size: 18,
          color: AppColors.accentText,
        ),
        SizedBox(width: 8),
        Text(
          userDataMigratingNotice,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AppFonts.body,
            fontFamilyFallback: AppFonts.fallback,
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppColors.accentText,
          ),
        ),
      ],
    ),
  );
}

class _PanelPainter extends CustomPainter {
  const _PanelPainter(this.path);

  final Path path;

  @override
  void paint(Canvas canvas, Size size) =>
      canvas.drawPath(path, Paint()..color = _panelFill);

  @override
  bool shouldRepaint(_PanelPainter oldDelegate) => oldDelegate.path != path;
}

/// 덮개가 떠 있는 동안 머리글 연결 칩(시안 `.conn` 빨강: 채움 .14 · 안쪽 1px .65 · 글자 #ffa0a8 · 점 #ff7e8a).
/// SU1: 사용자 데이터 이관 실패면 [userDataLabel]. X4E: 시작 임시 계정 정리 실패면 [practiceCleanupLabel](이관 실패가 먼저).
class EmptyBackendHeaderChip extends StatelessWidget {
  const EmptyBackendHeaderChip({
    super.key,
    this.userDataBlocked = false,
    this.practiceCleanupBlocked = false,
    this.migrating = false,
  });

  final bool userDataBlocked;
  final bool practiceCleanupBlocked;

  /// X3BD: 이관 진행 중(실패가 아니라 분홍 강조색 — 두 실패가 먼저다).
  final bool migrating;

  static const label = '계산 엔진 연결 안 됨';
  static const userDataLabel = '사용자 데이터 이관 실패';
  static const practiceCleanupLabel = '임시 계정 정리 실패';
  static const migratingLabel = '이전 자료 옮기는 중';
  static const chipKey = ValueKey('empty-backend-header-chip');
  static const _foreground = Color(0xffffa0a8);

  bool get _migratingOnly =>
      migrating && !userDataBlocked && !practiceCleanupBlocked;

  String get _text => userDataBlocked
      ? userDataLabel
      : practiceCleanupBlocked
      ? practiceCleanupLabel
      : migrating
      ? migratingLabel
      : label;

  Color get _tone => _migratingOnly ? AppColors.accent : AppColors.danger;

  @override
  Widget build(BuildContext context) => Semantics(
    label: _text,
    child: ExcludeSemantics(
      child: Container(
        key: chipKey,
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: _tone.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: _tone.withValues(alpha: 0.65)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: _tone,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(width: 7),
            Text(
              _text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              softWrap: false,
              style: AppType.bodySmall.copyWith(
                color: _migratingOnly ? AppColors.accentText : _foreground,
                fontWeight: AppType.semiBold,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
