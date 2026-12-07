// X5U 스캔 문제 신고 창(시안 Scan-Report-Dialog, F4 · contracts/scan-report-v1).
//
// 요약(폴백으로 읽음 · 확정하지 못함 · 못 읽은 칸) · 신고에 넣을 후보 체크(문제 있는 후보만 미리 고름, 후보가 없는 세션만 빈
// 선택) · `못 읽은 칸 그림 조각 포함`(기본 켜짐) · 한 줄 메모(240자 · 남은 글자) · 들어가는 것 / 안 들어가는 것 한 줄씩 →
// `ZIP 저장`(export → 크기 · SHA-256 확인 → 저장 대화상자). 저장하면 같은 창이 `저장했습니다 — GitHub Issues에 직접 올려
// 주십시오`로 바뀐다. 공개 저장소가 정해져(CM 2026-11-24 20:42) 'GitHub Issues 열기'가 새 글 주소를 기본 브라우저로 연다.
// 파일은 사용자가 끌어다 놓는다 — 자동으로 올리거나 폴더를 열지 않는다.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme.dart';
import '../../../services/external_link.dart';
import '../../../services/scanner_service.dart';
import '../../kit/buttons.dart';
import '../../kit/info_popover.dart';
import '../../kit/kit_pressable.dart';
import '../../kit/kit_spinner.dart';
import '../../kit/titles.dart';
import '../scan_reasons.dart' show scanRecognitionRoiReasonText;
import 'scan_report_controller.dart';
import '../../kit/ime_caret.dart';

/// 창 폭(시안 신고 창).
const scanReportPanelWidth = 640.0;

/// 후보 목록이 보이는 최대 줄 수(넘으면 그 안에서 스크롤).
const _visibleCandidateRows = 5;
const _candidateRowHeight = 34.0;

const scanReportIncludedText =
    '들어가는 것: 이번 스캔 요약(칸 종류 · 개수) · 고른 후보 · 못 읽은 칸 그림 조각 · 플래너 · 스캐너 버전 · 게임 창 해상도 · 배율';
const scanReportPrivacyText =
    '들어가지 않는 것: 계정 이름 · 게임 창 제목 · 파일 경로 · 고르지 않은 후보 · 전체 화면 스크린샷';

/// DG1: 그림 조각 포함 동의가 담는 칸(contracts/recognition-diagnostics-v1 "Images" — 등록된 칸만, 전체 화면 · 이름표 없음).
const scanReportImagesConsentDetailText =
    '켜면 진단 칸도 잘라 넣습니다: 학생 일러스트 · 전용무기 상태 · 성급 · 레벨 · 인연 하트 · 인연 숫자 칸. '
    '끄면 그림을 하나도 넣지 않습니다';

/// DG1: 진단 이미지 수 줄(예상치면 '최대', 저장 뒤면 실제 수). 최근 32번 시도만 보관하고 오래된 시도부터 지운다.
String scanReportDiagnosticImagesText(ScanReportDiagnosticImages images) {
  final count = images.planned
      ? '진단 이미지 최대 ${images.included}개 넣을 예정(고른 학생 · 마지막 시도 ${images.attempts}번)'
      : '진단 이미지 ${images.included}개 넣음(시도 ${images.attempts}번)';
  final discarded = images.discarded > 0 ? ' · 지운 시도 ${images.discarded}번' : '';
  return '$count · 최근 $scannerRecognitionMaxAttempts번 시도만 보관하고 오래된 시도부터 지웁니다$discarded';
}

/// DG1: 빠진 진단 이미지 까닭 줄.
String scanReportDiagnosticOmittedText(ScanReportDiagnosticImages images) {
  if (images.omitted.isEmpty) return '빠진 진단 이미지 · 없음';
  final reasons = [
    for (final MapEntry(key: reason, value: count) in images.omitted.entries)
      '${scanRecognitionRoiReasonText(reason)} $count개',
  ];
  return '빠진 진단 이미지 · ${reasons.join(' · ')}';
}

/// X2R: 신고 파일에 들어가는 창 배율(DPI)을 사람이 읽는 꼴로. 이 화면이 받은 측정값이 없으면 확인하는 곳을 안내한다
/// (값을 짐작해 채우지 않는다). 96 DPI = 100%.
String scanReportDpiText(int? dpi) => dpi == null
    ? '창 배율 · 이 화면에서는 모릅니다 — Windows 설정 → 시스템 → 디스플레이 → 배율에서 확인합니다'
    : '창 배율 · ${(dpi * 100 / 96).round()}% ($dpi DPI)';

const scanReportSavedTitle = '저장했습니다 — GitHub Issues에 직접 올려 주십시오';
const scanReportIssuesText =
    'GitHub Issues 새 글에 이 파일을 끌어다 놓아 주십시오 — 앱이 직접 올리지 않습니다';
const scanReportIssuesOpenLabel = 'GitHub Issues 열기';

TextStyle _text(
  double size, {
  FontWeight weight = AppType.regular,
  Color color = AppColors.text,
}) => TextStyle(
  fontFamily: AppFonts.body,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: size,
  height: 1.3,
  fontWeight: weight,
  color: color,
);

/// 후보 줄 이름(바깥이 이름을 모르면 이것). 학생은 학생 id, 아이템은 칸 수.
String scanReportCandidateLabel(ScannerCandidate candidate) {
  if (candidate.kind == ScannerKind.student) {
    final id = candidate.payload['student_id'];
    return id is String && id.isNotEmpty ? id : '학생 후보';
  }
  final entries = candidate.payload['entries'];
  if (entries is! List) return '아이템 후보';
  // R-30: 이번 스캔에서 안 보인 저장 품목(`unseen_saved`)은 관측한 칸으로 세지 않는다('관측 0'으로 보이지 않게).
  final unseen = entries
      .where(
        (entry) => entry is Map && entry['quantity_kind'] == 'unseen_saved',
      )
      .length;
  return unseen == 0
      ? '아이템 · ${entries.length}칸'
      : '아이템 · ${entries.length - unseen}칸 · 안 보인 품목 $unseen개';
}

/// 한 줄 메모 입력: 줄바꿈을 빈칸으로 바꾸고 code point [scannerReportNoteMaxLength]개에서 자른다.
class _NoteFormatter extends TextInputFormatter {
  const _NoteFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var text = newValue.text.replaceAll(RegExp(r'[\r\n]'), ' ');
    final runes = text.runes.toList();
    if (runes.length > scannerReportNoteMaxLength) {
      text = String.fromCharCodes(runes.take(scannerReportNoteMaxLength));
    }
    if (text == newValue.text) return newValue;
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

class ScanReportPanel extends StatefulWidget {
  const ScanReportPanel({
    super.key,
    required this.controller,
    required this.onClose,
    this.scopeLabel,
    this.timeLabel,
    this.labelFor = scanReportCandidateLabel,
  });

  final ScanReportController controller;
  final VoidCallback onClose;

  /// `이번 스캔 · 학생 전체 · 오늘 21:40`의 범위 · 시각. 모르면 '—'.
  final String? scopeLabel;
  final String? timeLabel;
  final String Function(ScannerCandidate candidate) labelFor;

  @override
  State<ScanReportPanel> createState() => _ScanReportPanelState();
}

class _ScanReportPanelState extends State<ScanReportPanel> {
  late final TextEditingController _note = TextEditingController(
    text: widget.controller.note,
  );

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(covariant ScanReportPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
      _note.text = widget.controller.note;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _note.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final maxHeight = MediaQuery.sizeOf(context).height - 48;
    return Material(
      type: MaterialType.transparency,
      child: Container(
        key: const ValueKey('scan-report-panel'),
        width: scanReportPanelWidth,
        constraints: BoxConstraints(
          maxHeight: maxHeight < 200 ? 200 : maxHeight,
        ),
        decoration: const BoxDecoration(
          color: AppColors.popover,
          borderRadius: BorderRadius.all(Radius.circular(14)),
          boxShadow: [
            BoxShadow(
              color: Color.fromRGBO(0, 0, 0, 0.65),
              offset: Offset(0, 18),
              blurRadius: 40,
            ),
          ],
        ),
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: switch (controller.phase) {
                  ScanReportPhase.loading => _loading(),
                  ScanReportPhase.failed => _failed(controller),
                  ScanReportPhase.saved => _saved(controller),
                  _ => _form(controller),
                },
              ),
            ),
            const SizedBox(height: 14),
            _buttons(controller),
          ],
        ),
      ),
    );
  }

  Widget _header() => Row(
    children: [
      Expanded(
        child: Row(
          children: [
            Flexible(
              child: Text(
                '스캔 문제 신고',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: kitDisplayStyle(AppType.headlineSize),
              ),
            ),
            const SizedBox(width: 8),
            const InfoPopover(
              label: '스캔 문제 신고 도움말',
              title: '스캔 문제 신고',
              children: [
                InfoPopoverText.plain(
                  '자동으로 올리지 않습니다. 신고 파일을 만든 뒤 GitHub에 직접 올립니다.',
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(width: 8),
      KitPressable(
        key: const ValueKey('scan-report-close'),
        semanticLabel: '신고 창 닫기',
        onPressed: widget.controller.busy ? null : widget.onClose,
        builder: (context, state) => SizedBox(
          width: 30,
          height: 30,
          child: Icon(
            Icons.close,
            size: 18,
            color: state.hovered ? AppColors.text : AppColors.textSecondary,
          ),
        ),
      ),
    ],
  );

  Widget _line(
    String text, {
    Key? key,
    Color color = AppColors.textMuted,
    double size = AppType.bodySmallSize,
    FontWeight weight = AppType.regular,
    int maxLines = 1,
  }) => Text(
    text,
    key: key,
    maxLines: maxLines,
    overflow: TextOverflow.ellipsis,
    style: _text(size, color: color, weight: weight),
  );

  Widget _loading() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const KitSpinner(size: 18),
        const SizedBox(width: 10),
        Flexible(
          child: _line(
            '신고 정보를 읽는 중입니다',
            key: const ValueKey('scan-report-loading'),
            size: AppType.bodySize,
          ),
        ),
      ],
    ),
  );

  Widget _failed(ScanReportController controller) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: _line(
      controller.error ?? '신고 정보를 읽지 못했습니다',
      key: const ValueKey('scan-report-error'),
      color: AppColors.danger,
      size: AppType.bodySize,
      maxLines: 2,
    ),
  );

  Widget _saved(ScanReportController controller) {
    final export = controller.export;
    final path = controller.savedPath ?? '';
    final name = path.split(RegExp(r'[\\/]')).last;
    final kb = export == null ? null : (export.bytes / 1024).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _line(
          scanReportSavedTitle,
          key: const ValueKey('scan-report-saved'),
          color: AppColors.text,
          size: AppType.titleSize,
          weight: AppType.bold,
          maxLines: 2,
        ),
        const SizedBox(height: 10),
        _line(
          '${name.isEmpty ? scannerReportFilename : name} · '
          '${kb == null ? '—' : '$kb KB'} · 그림 조각 ${export?.imagesIncluded ?? '—'}개',
          key: const ValueKey('scan-report-saved-file'),
          color: AppColors.textSecondary,
          size: AppType.bodySize,
        ),
        if (export != null && !export.recognitionReplay) ...[
          const SizedBox(height: 4),
          _line(
            // DG1: 진단 칸 그림만 담았으면 다시 읽기 그림이 없는 진단 전용 파일이다.
            export.imagesIncluded == 0
                ? '그림 조각 없이 만든 진단 전용 파일입니다'
                : '진단 칸 그림만 담은 진단 전용 파일입니다 — 인식 다시 읽기 그림은 없습니다',
            key: const ValueKey('scan-report-saved-diagnostic'),
          ),
        ],
        ..._diagnosticImages(controller),
        const SizedBox(height: 10),
        _line(
          scanReportIssuesText,
          key: const ValueKey('scan-report-issues'),
          maxLines: 2,
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TonalButton(
            key: const ValueKey('scan-report-open-issues'),
            label: scanReportIssuesOpenLabel,
            icon: Icons.open_in_new,
            height: 32,
            horizontalPadding: 14,
            fontSize: AppType.bodySmallSize,
            onPressed: () =>
                unawaited(openPublicRepositoryLink(publicIssuesNewUrl)),
          ),
        ),
      ],
    );
  }

  Widget _form(ScanReportController controller) {
    final summary = controller.summary;
    final ready = controller.phase == ScanReportPhase.ready;
    final notice = controller.notice;
    final error = controller.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _line('못 읽은 칸을 모아 신고 파일을 만듭니다.'),
        _line('파일을 GitHub 새 글에 올리면 다음 버전의 인식 개선에 씁니다.'),
        const SizedBox(height: 12),
        _line(
          '이번 스캔 · ${widget.scopeLabel ?? '—'} · ${widget.timeLabel ?? '—'}',
          key: const ValueKey('scan-report-scope'),
          color: AppColors.textSecondary,
          size: AppType.bodySize,
          weight: AppType.semiBold,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _Kpi(
                key: const ValueKey('scan-report-kpi-fallback'),
                label: '폴백으로 읽음',
                value: summary?.fallbackCells,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _Kpi(
                key: const ValueKey('scan-report-kpi-unconfirmed'),
                label: '확정하지 못함',
                value: summary?.unconfirmedCells,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _Kpi(
                key: const ValueKey('scan-report-kpi-failed'),
                label: '못 읽은 칸',
                value: summary?.failedSlots,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        _line(
          _limitsText(summary),
          key: const ValueKey('scan-report-limits'),
          color: AppColors.textDim,
          size: AppType.captionSize,
        ),
        const SizedBox(height: 12),
        _candidates(controller, ready),
        const SizedBox(height: 10),
        _CheckRow(
          key: const ValueKey('scan-report-include-images'),
          value: controller.includeImages,
          onChanged: ready ? controller.setIncludeImages : null,
          title: '못 읽은 칸 그림 조각 포함',
          subtitle: '그 칸만 잘라 넣습니다 · 전체 스크린샷은 넣지 않습니다',
        ),
        Padding(
          padding: const EdgeInsets.only(left: 28, top: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _line(
                scanReportImagesConsentDetailText,
                key: const ValueKey('scan-report-images-consent-detail'),
                maxLines: 2,
              ),
              ..._diagnosticImages(controller),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _line(
                '무엇이 이상했습니까 (한 줄 · 비워도 됩니다)',
                color: AppColors.textSecondary,
                size: AppType.bodySize,
                weight: AppType.semiBold,
              ),
            ),
            const SizedBox(width: 8),
            _line(
              '남은 글자 ${controller.noteRemaining}',
              key: const ValueKey('scan-report-note-remaining'),
              color: AppColors.textDim,
              size: AppType.captionSize,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.centerLeft,
          decoration: const BoxDecoration(
            color: Color.fromRGBO(255, 255, 255, 0.05),
            borderRadius: BorderRadius.all(Radius.circular(AppRadii.control)),
          ),
          child: ImeCaretGuard(
            controller: _note,
            builder: (_, _, showCursor) => TextField(
              key: const ValueKey('scan-report-note'),
              controller: _note,
              enabled: ready,
              maxLines: 1,
              inputFormatters: const [_NoteFormatter()],
              onChanged: controller.setNote,
              style: _text(AppType.bodySize),
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: '예: 노아 전용무기 레벨이 30인데 비어 있었습니다',
                hintMaxLines: 1,
                hintStyle: _text(AppType.bodySize, color: AppColors.textDim),
              ),
              showCursor: showCursor,
            ),
          ),
        ),
        const SizedBox(height: 12),
        _line(
          scanReportIncludedText,
          key: const ValueKey('scan-report-included'),
        ),
        const SizedBox(height: 2),
        _line(
          scanReportDpiText(controller.measuredDpi),
          key: const ValueKey('scan-report-dpi'),
          maxLines: 2,
        ),
        const SizedBox(height: 2),
        _line(
          scanReportPrivacyText,
          key: const ValueKey('scan-report-privacy'),
        ),
        if (error != null) ...[
          const SizedBox(height: 10),
          _line(
            error,
            key: const ValueKey('scan-report-error'),
            color: AppColors.danger,
            size: AppType.bodySize,
            maxLines: 2,
          ),
        ] else if (notice != null) ...[
          const SizedBox(height: 10),
          _line(
            notice,
            key: const ValueKey('scan-report-notice'),
            color: AppColors.textSecondary,
            size: AppType.bodySize,
          ),
        ],
      ],
    );
  }

  /// DG1: 진단 이미지 포함 수 · 빠진 까닭 두 줄(인식 진단이 없으면 없음).
  List<Widget> _diagnosticImages(ScanReportController controller) {
    final images = controller.diagnosticImages;
    if (images == null) return const [];
    return [
      const SizedBox(height: 4),
      _line(
        scanReportDiagnosticImagesText(images),
        key: const ValueKey('scan-report-diagnostic-images-count'),
        color: AppColors.textSecondary,
        maxLines: 2,
      ),
      const SizedBox(height: 2),
      _line(
        scanReportDiagnosticOmittedText(images),
        key: const ValueKey('scan-report-diagnostic-images-omitted'),
        maxLines: 2,
      ),
    ];
  }

  /// N/T 한계: 실측 전(null · pending)이면 정하지 않았다고만 쓴다 — 0이나 "넘음"으로 바꾸지 않는다.
  String _limitsText(ScannerReportSummary? summary) {
    if (summary == null) return '허용 한계 · —';
    if (summary.limitCalibration == ScannerReportLimitCalibration.pending) {
      return '허용 한계 · 실측 전이라 아직 정하지 않았습니다';
    }
    String value(int? limit) => limit == null ? '—' : '$limit';
    final limits = summary.limits;
    final exceeded = switch (summary.limitExceeded) {
      true => ' · 넘음',
      false => ' · 안 넘음',
      null => '',
    };
    return '허용 한계 · 폴백 ${value(limits.fallbackCells)} · 확정 못 함 '
        '${value(limits.unconfirmedCells)} · 못 읽은 칸 ${value(limits.failedSlots)}$exceeded';
  }

  Widget _candidates(ScanReportController controller, bool ready) {
    final candidates = controller.candidates;
    final selected = controller.selected;
    if (candidates.isEmpty) {
      return _line(
        '이 스캔에는 후보가 없습니다 — 진단 정보만 담습니다',
        key: const ValueKey('scan-report-no-candidates'),
        color: AppColors.textSecondary,
        size: AppType.bodySize,
      );
    }
    final rows = candidates.length < _visibleCandidateRows
        ? candidates.length
        : _visibleCandidateRows;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _line(
          '신고에 넣을 후보 · ${selected.length} / ${candidates.length}',
          key: const ValueKey('scan-report-candidate-count'),
          color: AppColors.textSecondary,
          size: AppType.bodySize,
          weight: AppType.semiBold,
        ),
        _line('문제 칸이 있는 후보만 처음에 골라 둡니다'),
        const SizedBox(height: 6),
        SizedBox(
          height: rows * _candidateRowHeight,
          child: ListView.builder(
            key: const ValueKey('scan-report-candidates'),
            itemCount: candidates.length,
            itemExtent: _candidateRowHeight,
            itemBuilder: (context, index) {
              final candidate = candidates[index];
              final problem = scanReportProblemCandidate(candidate);
              return _CheckRow(
                key: ValueKey('scan-report-candidate-${candidate.id}'),
                value: selected.contains(candidate.id),
                onChanged: ready
                    ? (value) => controller.setSelected(candidate.id, value)
                    : null,
                title: '후보 ${index + 1} · ${widget.labelFor(candidate)}',
                trailing: problem ? '문제 칸 있음' : null,
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buttons(ScanReportController controller) {
    final phase = controller.phase;
    if (phase == ScanReportPhase.saved || phase == ScanReportPhase.failed) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (phase == ScanReportPhase.failed) ...[
            TonalButton(
              key: const ValueKey('scan-report-retry'),
              label: '다시 읽기',
              icon: Icons.refresh,
              onPressed: () => unawaited(controller.load()),
            ),
            const SizedBox(width: 8),
          ],
          TonalButton(
            key: const ValueKey('scan-report-done'),
            label: '닫기',
            variant: phase == ScanReportPhase.saved
                ? TonalButtonVariant.primary
                : TonalButtonVariant.normal,
            onPressed: widget.onClose,
          ),
        ],
      );
    }
    final blocked = controller.saveBlockedReason;
    final label = switch (phase) {
      ScanReportPhase.exporting => '만드는 중…',
      ScanReportPhase.saving => '저장하는 중…',
      _ => 'ZIP 저장',
    };
    return Row(
      children: [
        Expanded(
          child: blocked == null
              ? const SizedBox.shrink()
              : _line(
                  blocked,
                  key: const ValueKey('scan-report-blocked'),
                  color: AppColors.warning,
                ),
        ),
        const SizedBox(width: 12),
        // X2V: 백엔드가 진단 요약을 거절했으면 진단 없이 같은 선택으로 다시 만든다.
        if (controller.diagnosticsRejected) ...[
          TonalButton(
            key: const ValueKey('scan-report-retry-without-diagnostics'),
            label: '진단 없이 다시 만들기',
            icon: Icons.refresh,
            onPressed: controller.canSave
                ? () => unawaited(controller.saveWithoutDiagnostics())
                : null,
          ),
          const SizedBox(width: 8),
        ],
        TonalButton(
          key: const ValueKey('scan-report-cancel'),
          label: '취소',
          variant: TonalButtonVariant.ghost,
          onPressed: controller.busy ? null : widget.onClose,
        ),
        const SizedBox(width: 8),
        TonalButton(
          key: const ValueKey('scan-report-save'),
          label: label,
          icon: Icons.download_outlined,
          variant: TonalButtonVariant.primary,
          onPressed: controller.canSave
              ? () => unawaited(controller.save())
              : null,
        ),
      ],
    );
  }
}

class _Kpi extends StatelessWidget {
  const _Kpi({super.key, required this.label, required this.value});

  final String label;
  final int? value;

  @override
  Widget build(BuildContext context) {
    final value = this.value;
    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: const BoxDecoration(
        color: Color.fromRGBO(255, 255, 255, 0.05),
        borderRadius: BorderRadius.all(Radius.circular(AppRadii.row)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _text(AppType.captionSize, color: AppColors.textMuted),
          ),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: value == null ? '—' : '$value',
                  style: kitDisplayStyle(
                    AppType.headlineSize,
                    color: value != null && value > 0
                        ? AppColors.warning
                        : AppColors.text,
                  ),
                ),
                TextSpan(
                  text: ' 칸',
                  style: _text(
                    AppType.bodySmallSize,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// 체크 상자 + 제목(+ 부제 · 오른쪽 표시). [onChanged]가 null이면 꺼진다.
class _CheckRow extends StatelessWidget {
  const _CheckRow({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String title;
  final String? subtitle;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    final subtitle = this.subtitle;
    final trailing = this.trailing;
    return KitPressable(
      semanticLabel: title,
      toggled: value,
      onPressed: onChanged == null ? null : () => onChanged(!value),
      builder: (context, state) => Opacity(
        opacity: onChanged == null ? kitDisabledOpacity : 1,
        child: Row(
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                color: value ? AppColors.accent : Colors.transparent,
                border: Border.all(
                  color: value
                      ? AppColors.accent
                      : state.hovered
                      ? AppColors.textSecondary
                      : AppColors.textMuted,
                  width: 1.5,
                ),
                borderRadius: const BorderRadius.all(Radius.circular(4)),
                boxShadow: state.focused
                    ? const [BoxShadow(color: kitFocusColor, spreadRadius: 1.5)]
                    : null,
              ),
              child: value
                  ? const Icon(Icons.check, size: 14, color: AppColors.onAccent)
                  : null,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _text(AppType.bodySize, weight: AppType.semiBold),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _text(
                        AppType.bodySmallSize,
                        color: AppColors.textMuted,
                      ),
                    ),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              Text(
                trailing,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _text(AppType.captionSize, color: AppColors.warning),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
