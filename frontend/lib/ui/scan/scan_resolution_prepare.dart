// R-28-UI(XB 2차 초안 `debug/xb_r28_resolution_20261123/`, 11-24 01:20 — overlay, 계약 자리 확정 전): 스캔 시작이 게임 창 크기
// 때문에 멈췄을 때 안내 → 그 크기의 인벤토리 제목 4파일 준비 → 같은 대상 · 옵션으로 다시 스캔.
//
// - 시작 오류 두 종(`recognition_resolution_not_prepared` · `unsupported_window_aspect_ratio`)과 details `{width, height}`만
//   읽는다. 문구는 코드와 크기로 CF가 만든다(`error.message` 원문은 보이지 않는다 — CF 회신 조건 3).
// - 준비는 [AssetInventoryTitlesPreparation]으로 시작하고 기존 `assets.prepare.event` 중 이 작업(같은 cursor · scope
//   inventory_titles)만 따라간다. 진행은 catalog 0~4/4. 자동 재시도는 없다 — 성공하면 '다시 스캔' 단추를 켠다.
// - 첫 실행 · 설정의 전체 준비 진행에는 이 작업을 넣지 않는다(`asset_preparation_controller.dart`가 거른다).
// - R-46(CM 11-26): 1.0은 게임 창 1280×720에서만 스캔한다. 새 종류 [ScanResolutionBlockKind.unsupportedSize]는 안내와
//   '다시 스캔'만 둔다(준비 길은 1.0에서 닫지만 코드는 그대로 둔다). 새 사유의 wire 해석은 [ScanResolutionBlock.fromError].
//   R-99(CM 12-04 00:50): 그 코드가 프런트 허용 목록에 없어 외부 테스터 ㉑에서 엔진이 끊겼다 — 목록에 넣었고
//   (`scanner_error_codes.dart`) 목록 밖 코드도 이제 끊지 않는다(`test/r99_scanner_error_codes_test.dart`).
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../services/asset_preparation_service.dart';
import '../../services/planning_protocol_client.dart'
    show BackendRemoteException;
import '../../services/scanner_error_codes.dart'
    show scanWindowSizeHint, scannerDisplayScaleText;

/// 창 크기 때문의 시작 차단 종류.
enum ScanResolutionBlockKind {
  /// 이 크기의 제목 자료가 없다 — 준비하면 된다.
  notPrepared,

  /// 16:9가 아니다 — 창 크기를 바꿔야 한다(준비 단추 없음).
  unsupportedRatio,

  /// R-46(CM 11-26): 1.0은 게임 창 1280×720에서만 스캔한다 — 다른 크기 · 전체 화면이면 시작하지 않고 안내한다(준비 단추 ·
  /// 진행 줄 없음, '다시 스캔'은 늘 켠다).
  unsupportedSize,

  /// R-101(CM 12-04 19:15): 게임 창 모니터의 배율이 100%가 아니다(`unsupported_display_scale` · 창 크기 검사보다 먼저).
  /// [unsupportedSize]처럼 준비 없이 안내와 '다시 스캔'만 둔다.
  unsupportedScale,
}

/// 스캔 시작 오류에서 읽은 차단(코드 · 크기 · 전체 화면 여부).
@immutable
class ScanResolutionBlock {
  const ScanResolutionBlock(
    this.kind,
    this.size, {
    this.fullscreen = false,
    this.scalePercent,
  });

  final ScanResolutionBlockKind kind;

  /// 실제 게임 창 크기.
  final AssetPrepareResolution size;

  /// R-46: 게임이 전체 화면인가([ScanResolutionBlockKind.unsupportedSize] 문구만 가른다).
  final bool fullscreen;

  /// R-101: 게임 창 모니터의 배율(%) — [ScanResolutionBlockKind.unsupportedScale]만.
  final int? scalePercent;

  /// R-101 details(MMC 계약): `dpi` · `scale_percent`(양의 정수) · `width` · `height`(실제 창 크기 · 양의 정수). 꼴이
  /// 다르면 null — 대화상자 없이 시작 거절 각주가 같은 안내를 배율 없이 보인다([scanStartErrorText]).
  static ScanResolutionBlock? _unsupportedScale(Object? details) {
    if (details is! Map) return null;
    final percent = details['scale_percent'];
    final width = details['width'];
    final height = details['height'];
    if (percent is! int || percent < 1) return null;
    if (width is! int || width < 1 || height is! int || height < 1) return null;
    return ScanResolutionBlock(
      ScanResolutionBlockKind.unsupportedScale,
      AssetPrepareResolution(width, height),
      scalePercent: percent,
    );
  }

  /// R-46 details: 정확히 `width`(양의 정수) · `height`(양의 정수) · `fullscreen`(true/false/null — null은 판별 못 함,
  /// 일반 안내). 꼴이 다르면 null(차단 창 없이 오류 문구만 남는다).
  static ScanResolutionBlock? _unsupportedSize(Object? details) {
    if (details is! Map ||
        details.length != 3 ||
        !details.keys.toSet().containsAll(const {
          'width',
          'height',
          'fullscreen',
        })) {
      return null;
    }
    final width = details['width'];
    final height = details['height'];
    final fullscreen = details['fullscreen'];
    if (width is! int || width < 1 || height is! int || height < 1) return null;
    if (fullscreen != null && fullscreen is! bool) return null;
    return ScanResolutionBlock(
      ScanResolutionBlockKind.unsupportedSize,
      AssetPrepareResolution(width, height),
      fullscreen: fullscreen == true,
    );
  }

  /// 계약 밖 오류 · details 꼴이 다르면 null.
  static ScanResolutionBlock? fromError(Object error) {
    if (error is! BackendRemoteException) return null;
    final kind = switch (error.code) {
      'recognition_resolution_not_prepared' =>
        ScanResolutionBlockKind.notPrepared,
      'unsupported_window_aspect_ratio' =>
        ScanResolutionBlockKind.unsupportedRatio,
      // R-46(XB 계약안 11-26 15:55, `debug/g526/r46.md`): 1.0은 1280×720만 — 다른 크기는 이 사유 하나로 끝난다.
      'unsupported_scan_resolution' => ScanResolutionBlockKind.unsupportedSize,
      'unsupported_display_scale' => ScanResolutionBlockKind.unsupportedScale,
      _ => null,
    };
    if (kind == null) return null;
    if (kind == ScanResolutionBlockKind.unsupportedScale) {
      return _unsupportedScale(error.details);
    }
    if (kind == ScanResolutionBlockKind.unsupportedSize) {
      return _unsupportedSize(error.details);
    }
    try {
      return ScanResolutionBlock(
        kind,
        AssetPrepareResolution.fromWire(error.details, 'error.details'),
      );
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is ScanResolutionBlock &&
      other.kind == kind &&
      other.size == size &&
      other.fullscreen == fullscreen &&
      other.scalePercent == scalePercent;

  @override
  int get hashCode => Object.hash(kind, size, fullscreen, scalePercent);
}

/// 차단 안내 문구(CF 회신 조건 3의 문구 · R-46 미지원 크기 문구 — 사용자 11-28 17:30: 1280×720만, 다른 해상도는 하지 않는다).
String scanResolutionBlockText(
  ScanResolutionBlock block,
) => switch (block.kind) {
  ScanResolutionBlockKind.notPrepared =>
    '이 창 크기(${block.size})에 맞는 인식 자료를 먼저 준비해야 합니다',
  ScanResolutionBlockKind.unsupportedRatio =>
    '게임 창이 16:9가 아닙니다(${block.size}). $scanWindowSizeHint. 16:9로 맞춘 뒤 다시 시작하세요',
  ScanResolutionBlockKind.unsupportedSize when block.fullscreen =>
    '게임 창 1280×720에서만 스캔합니다. 전체 화면에서는 스캔할 수 없습니다. 게임 설정에서 창 모드 1280×720으로 바꾼 뒤 다시 스캔하세요. $scanWindowSizeHint',
  ScanResolutionBlockKind.unsupportedSize =>
    '게임 창 1280×720에서만 스캔합니다. 지금 게임 창은 ${block.size}입니다. 게임 설정에서 창 모드 1280×720으로 맞춘 뒤 다시 스캔하세요. $scanWindowSizeHint',
  ScanResolutionBlockKind.unsupportedScale => scannerDisplayScaleText(
    block.scalePercent,
  ),
};

/// 준비 실패 사유 문구(XB 2차 초안의 사유 5종).
const scanResolutionReasonTexts = {
  AssetPrepareReasonCode.assetsMissing:
      '기본 인식 자료가 아직 없습니다 — 설정 → 그림 다시 준비를 먼저 마치세요',
  AssetPrepareReasonCode.assetCacheInvalid: '준비한 자료를 확인하지 못했습니다',
  AssetPrepareReasonCode.assetExtractFailed: '제목 그림을 만들지 못했습니다',
  AssetPrepareReasonCode.resultNotSaved: '결과를 저장하지 못했습니다',
  AssetPrepareReasonCode.cancelled: '준비를 취소했습니다',
};

/// 준비 시작이 거절된 까닭.
String scanResolutionStartErrorText(Object error) {
  final failure = AssetPrepareFailure.fromError(error);
  return switch (failure?.code) {
    AssetPrepareErrorCode.busy => '다른 준비가 진행 중입니다. 끝난 뒤 다시 시도하세요',
    AssetPrepareErrorCode.scannerBusy => '스캔이 끝난 뒤 다시 시도하세요',
    AssetPrepareErrorCode.unsupportedAspectRatio =>
      '게임 창이 16:9가 아닙니다${failure!.resolution == null ? '' : '(${failure.resolution})'}. 창 크기를 맞춘 뒤 다시 시작하세요',
    AssetPrepareErrorCode.invalidGameDir => '게임 설치 폴더를 쓸 수 없습니다(설정에서 확인)',
    _ => '준비를 시작하지 못했습니다',
  };
}

enum ScanResolutionPrepareState { idle, preparing, succeeded, failed }

/// 한 창 크기의 제목 준비를 시작하고 그 작업의 이벤트만 따라간다.
class ScanResolutionPrepareController extends ChangeNotifier {
  ScanResolutionPrepareController(this._events, this._titles);

  final AssetPreparationService _events;
  final AssetInventoryTitlesPreparation _titles;
  StreamSubscription<AssetPrepareEvent>? _subscription;
  AssetPrepareJobRef? _ref;
  AssetPrepareResolution? _size;
  bool _disposed = false;

  ScanResolutionPrepareState state = ScanResolutionPrepareState.idle;
  int done = 0;
  int total = 4;

  /// 끝난 실패 · 시작 거절 문구(없으면 null).
  String? failureText;

  AssetPrepareResolution? get size => _size;

  Future<void> prepare(AssetPrepareResolution size) async {
    if (state == ScanResolutionPrepareState.preparing) return;
    _size = size;
    _ref = null;
    state = ScanResolutionPrepareState.preparing;
    done = 0;
    total = 4;
    failureText = null;
    _notify();
    _subscription ??= _events.assetPrepareEvents.listen(
      _onEvent,
      onError: (Object _) {},
    );
    try {
      _ref = await _titles.startInventoryTitlesPreparation(size);
    } catch (error) {
      if (_disposed) return;
      state = ScanResolutionPrepareState.failed;
      failureText = scanResolutionStartErrorText(error);
      _notify();
    }
  }

  void _onEvent(AssetPrepareEvent event) {
    final ref = _ref;
    final job = event.job;
    if (ref == null ||
        !ref.matches(job) ||
        !job.inventoryTitlesScope ||
        job.resolution != _size) {
      return;
    }
    done = job.done;
    total = job.total ?? 4;
    if (event.isTerminal) {
      if (job.state == AssetPrepareJobState.succeeded) {
        state = ScanResolutionPrepareState.succeeded;
      } else {
        state = ScanResolutionPrepareState.failed;
        failureText = [
          for (final reason in job.reasonCodes)
            scanResolutionReasonTexts[reason] ?? reason.wireName,
        ].join(' · ');
      }
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}

/// 차단 안내 · 준비 진행 · 다시 스캔(스캔 화면이 시작 실패 자리에 둔다).
class ScanResolutionPreparePanel extends StatelessWidget {
  const ScanResolutionPreparePanel({
    super.key,
    required this.block,
    required this.controller,
    required this.onRetryScan,
  });

  final ScanResolutionBlock block;

  /// null이면 이 연결은 해상도 준비를 모른다(안내만).
  final ScanResolutionPrepareController? controller;
  final VoidCallback onRetryScan;

  @override
  Widget build(BuildContext context) {
    final prepare = controller;
    return ListenableBuilder(
      listenable: prepare ?? const AlwaysStoppedAnimation<double>(0),
      builder: (context, _) {
        final state = prepare?.state ?? ScanResolutionPrepareState.idle;
        final preparing = state == ScanResolutionPrepareState.preparing;
        final text = AppType.popoverBodySize;
        return Column(
          key: const ValueKey('scan-resolution-panel'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              scanResolutionBlockText(block),
              key: const ValueKey('scan-resolution-text'),
              style: TextStyle(fontSize: text, color: AppColors.text),
            ),
            // R-46: 1.0 미지원 크기 — 준비 단추 · 진행 줄 없이 '다시 스캔'만(사용자가 크기를 맞춘 뒤 누른다, 늘 켬 · 자동
            // 재시도 없음).
            if (block.kind == ScanResolutionBlockKind.unsupportedSize ||
                block.kind == ScanResolutionBlockKind.unsupportedScale) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton(
                    key: const ValueKey('scan-resolution-retry'),
                    onPressed: onRetryScan,
                    child: const Text('다시 스캔'),
                  ),
                ],
              ),
            ],
            if (block.kind == ScanResolutionBlockKind.notPrepared) ...[
              const SizedBox(height: 8),
              if (prepare == null)
                Text(
                  '이 연결은 창 크기별 준비를 지원하지 않습니다',
                  key: const ValueKey('scan-resolution-unsupported'),
                  style: TextStyle(fontSize: text, color: AppColors.textMuted),
                )
              else ...[
                if (preparing || state == ScanResolutionPrepareState.succeeded)
                  Text(
                    '제목 자료 ${prepare.done} / ${prepare.total}',
                    key: const ValueKey('scan-resolution-progress'),
                    style: TextStyle(fontSize: text, color: AppColors.text),
                  ),
                if (prepare.failureText case final failure?)
                  Text(
                    failure,
                    key: const ValueKey('scan-resolution-failure'),
                    style: TextStyle(fontSize: text, color: AppColors.danger),
                  ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonal(
                      key: const ValueKey('scan-resolution-prepare'),
                      onPressed:
                          preparing ||
                              state == ScanResolutionPrepareState.succeeded
                          ? null
                          : () => prepare.prepare(block.size),
                      child: Text(
                        state == ScanResolutionPrepareState.failed
                            ? '다시 준비'
                            : '준비',
                      ),
                    ),
                    FilledButton(
                      key: const ValueKey('scan-resolution-retry'),
                      onPressed: state == ScanResolutionPrepareState.succeeded
                          ? onRetryScan
                          : null,
                      child: const Text('다시 스캔'),
                    ),
                  ],
                ),
              ],
            ],
          ],
        );
      },
    );
  }
}
