// 아이템 진행 창(FE8-g3, 시안 Scan-Item-Run, FD-141 (a) · FD-142 (a) · FD-143 (a)).
//
// 아이템 스캔은 포그라운드다: 시작하면 플래너 창이 게임 창 옆 1:2 진행 창으로 줄고(`dockBeside`), 이 위젯이 그 창 전체를
// 덮는다. 끝나면 플래너가 원래 크기로 돌아온다(`restore`). 창이 작아지면 설계 크기 375×750을 같은 비율로 줄인다(시안 각주).
// 상태는 진행 · 일시정지 · 끝 세 가지(+ 종류 사이 시작 중 · 중지 요청 중)이고, 값은 컨트롤러가 FB-10 고정 범위만으로 만든
// [ScanCompanionState]다. 정확한 전체 분모 · % · 남은 시간 · 실시간 아이템 수량은 고정 형식 밖이라 '—' · 숨김이다
// (XB 2026-10-18 01:30 선언: inventory progress current = 인식한 entry 누계, total = null).
// Esc는 이 창에서도 중지다(시안 `Esc 중지`).
//
// ㉓ B1 · B2 · B3(사용자 12-06 · CM 15:05): KPI 타일 셋 · 가운데 카드(NOW READING · 일시정지 · 끝 카드)를 그리지 않는다.
// 그 자리에 읽은 학생 · 품목이 아래에서 쌓이며 위로 올라가는 목록([ScanCompanionState.feed] · 머리 글자 없음)을 두고, 일시정지 · 끝 사유는
// 버튼 위 알림 두 줄([ScanCompanionState.card])로 보인다. ㉓ B4: 게임 입력이 끝난 뒤 분석 중에는 경고 줄이 분석 안내다.
//
// MK 판 7(사용자 12-07 19:55 통과 · CM 20:10 · `debug/mk_mock_20261207/handoff-scan-dock.md`): 설계 크기 375×1000(창과 같은
// 3:8) · 큰 숫자 +30% · 읽은 목록은 평행사변형 카드가 위에서 한 장씩 붙고 나머지는 아래로 밀린다 · 학생 카드 오른쪽 상태 칩 ·
// 머리 표지는 앱 아이콘. 창 붙기 · 글자 · 칩 · 알림 · 닫힘은 지금 그대로(움직임 없음).
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../kit/ba_chip.dart';
import '../kit/buttons.dart';
import '../kit/game_image.dart';
import '../kit/info_popover.dart';
import '../kit/item_icon_tile.dart';
import '../kit/kit_pressable.dart';
import '../kit/skew_bar.dart';
import '../kit/titles.dart';
import '../scan/scan_reasons.dart'
    show scanAutoResumeHoldLabel, scanAutoResumeStatusText;
import '../studio/scan_studio_layout.dart';

part 'scan_companion_student_card.dart';

/// 진행 창 단계. [starting]은 종류 사이(다음 세션 시작 응답 전)도 포함한다.
enum ScanCompanionPhase {
  starting,
  running,
  pauseRequested,
  paused,
  cancelling,
  ended,
}

/// 종류 한 줄(시안 그림 · 이름 · 칩).
@immutable
class ScanCompanionKind {
  const ScanCompanionKind({
    required this.id,
    required this.label,
    required this.chipLabel,
    required this.chipTone,
    this.iconAsset,
    this.fullStudentScan = false,
  });

  /// key에 쓰는 종류 wire 이름.
  final String id;
  final String label;
  final String chipLabel;
  final AppTone chipTone;
  final String? iconAsset;
  final bool fullStudentScan;
}

/// `최근 기록` 한 줄(점 색 + 글자).
@immutable
class ScanCompanionLogLine {
  const ScanCompanionLogLine({required this.text, required this.tone});

  final String text;
  final AppTone tone;
}

/// 판 7: 학생 카드 오른쪽 상태 칩 — 학생 검토 보드 분류(`scanReviewEntryFor`)와 같은 묶음이다(handoff 3절 색).
enum ScanCompanionStudentStatus {
  changed('바뀜', AppTones.pink),
  unchanged('그대로', AppTones.gray),
  newStudent('새 학생', AppTones.ok),
  needsReview('확인 필요', AppTones.warn),

  /// 1.0.1 A4(CF 10:05 '미식별 학생 진행 줄'): 알아보지 못한 학생 후보(검토 보드의 '미식별' 묶음과 같은 갈래).
  unidentified('미식별', AppTones.gray);

  const ScanCompanionStudentStatus(this.label, this.tone);

  final String label;
  final AppTone tone;
}

/// ㉓ B3 · 판 7: 읽은 목록 카드 한 장(학생 이름 · 품목 이름과 읽은 수량 · 종류 끝 카드). [id]는 같은 카드를 알아보는
/// 값이다(붙음 연출 · 값이 바뀐 카드는 자리 그대로 새 값).
@immutable
class ScanCompanionFeedRow {
  const ScanCompanionFeedRow({
    required this.id,
    required this.text,
    required this.tone,
    this.value,
    this.iconAsset,
    this.status,
    this.student,
  });

  final String id;
  final String text;

  /// [AppTones.warn]이면 카드 안쪽 호박 테두리 · 오른쪽 값이 호박 14다.
  final AppTone tone;

  /// 오른쪽 값(읽은 수량 `x112` · `수량 미판독` · 종류 끝 `20칸`). 없으면 null.
  final String? value;

  /// 품목 · 종류 아이콘 또는 학생 초상.
  final String? iconAsset;

  /// 판 7 학생 상태 칩. 있으면 [value] 대신 그린다. 모르는 상태는 null — 칩을 그리지 않는다(지어내지 않는다).
  final ScanCompanionStudentStatus? status;
  final ScanCompanionStudentPreview? student;
}

/// 방문만 관측했으면 [detail]은 null, 후보가 도착했지만 세 수치가 모두 없으면 빈 문자열이다.
@immutable
class ScanCompanionStudentPreview {
  const ScanCompanionStudentPreview({this.detail});

  final String? detail;
}

/// 일시정지 · 끝 사유(㉓ B2부터 카드가 아니라 버튼 위 알림 두 줄).
@immutable
class ScanCompanionCard {
  const ScanCompanionCard({
    required this.title,
    required this.body,
    required this.tone,
  });

  final String title;
  final String body;
  final AppTone tone;
}

/// 진행 창 머리글 제목(아이템 · 학생). CM 12-05 02:15 ②: 학생 스캔 진행 창도 아이템 제목으로 나왔다.
const scanCompanionItemTitle = 'Plan A · 아이템 스캔';
const scanCompanionStudentTitle = 'Plan A · 학생 스캔';

/// 진행 창이 그리는 값 한 벌. 글자 · 색은 컨트롤러 쪽 규칙(`scanCompanionStateFor`)이 정한다.
@immutable
class ScanCompanionState {
  const ScanCompanionState({
    required this.phase,
    this.title = scanCompanionItemTitle,
    this.autoResume = false,
    this.autoResumeFocus = false,
    this.analyzing = false,
    required this.names,
    required this.chipLabel,
    required this.chipTone,
    required this.countText,
    required this.countCaption,
    required this.fraction,
    required this.barColor,
    required this.kinds,
    this.reading,
    this.card,
    this.log = const [],
    this.feed = const [],
    this.onPause,
    this.onResume,
    this.onCancel,
    this.onOpenReview,
    this.onReturn,
  });

  final ScanCompanionPhase phase;

  /// 머리글 제목. 아이템 진행 창은 [scanCompanionItemTitle](기본), 학생 진행 창은 [scanCompanionStudentTitle].
  final String title;

  /// R-42: [phase]가 [ScanCompanionPhase.paused]인데 게임 창 입력 대기(자동 재개)다. '이어서' 대신 '일시정지'(사용자
  /// 일시정지로 바꾼다)를 보인다.
  final bool autoResume;

  /// ⑥-b: [autoResume]이 게임 창 초점 대기(`input_focus_changed`, `session_input_v1`)다.
  final bool autoResumeFocus;

  /// ㉓ B4: 게임 입력은 끝났고(`input_finished`) 분석이 끝나기 전이다 — 경고 줄이 [scanDockAnalyzingText]다.
  final bool analyzing;

  /// 고른 종류 이름(`기술 노트 · 전술 교육 BD`).
  final String names;
  final String chipLabel;
  final AppTone chipTone;

  /// 큰 수치(지금까지 인식한 칸 누계, 모르면 '—'). 시안의 `69%` 자리 — 전체 분모를 몰라 비율 대신 누계다.
  final String countText;

  /// 큰 수치 옆 글자(`칸 · 1번째 / 2종류`).
  final String countCaption;

  /// 막대 비율. 모르면 null(빗금).
  final double? fraction;
  final Color barColor;
  final List<ScanCompanionKind> kinds;

  /// 지금 읽는 종류(끝이면 null). ㉓ B2부터 NOW READING 카드를 그리지 않는다 — 값만 남는다.
  final ScanCompanionKind? reading;

  /// 일시정지 · 끝 사유. 버튼 위 알림 두 줄(제목 · 설명)로 그린다.
  final ScanCompanionCard? card;

  /// 종류마다 끝난 줄(최근 먼저). ㉓ B3부터 진행 창은 [feed]를 그린다(이 줄들도 [feed]에 들어간다).
  final List<ScanCompanionLogLine> log;

  /// ㉓ B3 · 판 7 읽은 목록: 읽은 순서(오래된 것 먼저). 진행 창은 뒤집어 그린다 — 새 카드가 맨 위에 붙고 아래로 민다.
  final List<ScanCompanionFeedRow> feed;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onCancel;

  /// 끝 카드의 `결과 검토 열기`.
  final VoidCallback? onOpenReview;

  /// EV 12-06 16:56 1-1 · CM 18:20(㉔): 분석 중 첫 버튼 [scanDockReturnLabel] — 분석이 끝나기 전에 진행 창을 닫고 플래너를
  /// 되돌린다(스캔 탭의 '분석 중' 보드가 이어서 보이고, 끝나면 결과 검토가 열린다). null이면 첫 버튼은 그대로다.
  final VoidCallback? onReturn;

  bool get paused => phase == ScanCompanionPhase.paused;
  bool get ended => phase == ScanCompanionPhase.ended;

  /// 첫 버튼이 `이어서`인가(사용자 · 그 밖 사유 일시정지). 자동 재개 대기는 아니다.
  bool get resumes => paused && !autoResume;

  /// 첫 버튼 글자(시안 `일시정지` / `이어서`, 요청을 받은 뒤 `멈추는 중…`). R-42 자동 재개 대기는 R-86부터
  /// [scanAutoResumeHoldLabel](`멈춘 채 두기` — 이미 멈춘 상태에 `일시정지`를 쓰지 않는다).
  String get pauseLabel => switch (phase) {
    ScanCompanionPhase.paused when autoResume => scanAutoResumeHoldLabel,
    ScanCompanionPhase.paused => '이어서',
    ScanCompanionPhase.pauseRequested => '멈추는 중…',
    _ => '일시정지',
  };

  String get cancelLabel =>
      phase == ScanCompanionPhase.cancelling ? '중지하는 중…' : '중지';
}

const _windowTop = Color(0xff152232);
const _windowBottom = Color(0xff101a26);
const _windowBorder = Color.fromRGBO(56, 81, 107, 0.9);
const _headerFill = Color(0xff0d151f);
const _headerLine = Color.fromRGBO(56, 81, 107, 0.8);
const _barTrack = Color.fromRGBO(255, 255, 255, 0.06);
const _muted = AppColors.textMuted;

/// ㉓ B4: 게임 입력이 끝나고 분석을 기다리는 동안의 경고 줄(마우스 · 키보드를 써도 된다).
const scanDockAnalyzingText = '게임 입력은 끝났습니다 · 분석이 끝나면 결과 검토가 열립니다';

/// EV 12-06 16:56 1-1 · CM 18:20(㉔): 분석 중 진행 창의 나가는 길.
const scanDockReturnLabel = '플래너로 돌아가기';

TextStyle _body(
  double size, {
  FontWeight weight = AppType.regular,
  Color color = AppColors.text,
}) => TextStyle(
  fontFamily: AppFonts.body,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: size,
  height: 1.25,
  fontWeight: weight,
  color: color,
);

/// 진행 창. 부모(셸 전체 덮개 · 시험 상자)가 정한 크기 안에 설계 크기를 같은 비율로 맞춰 가운데 둔다.
class ScanCompanionDock extends StatelessWidget {
  const ScanCompanionDock({super.key, required this.state});

  final ScanCompanionState state;

  @override
  Widget build(BuildContext context) {
    final onCancel = state.onCancel;
    return Material(
      key: const ValueKey('scan-dock'),
      color: _windowBottom,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              onCancel?.call(),
        },
        child: Focus(
          autofocus: true,
          child: Center(
            // 시안 각주: 게임 창이 작아지면 진행 창도 같은 비율로 줄어든다(설계 크기 통째 비례).
            child: FittedBox(
              child: SizedBox(
                width: ScanDockMetrics.width,
                height: ScanDockMetrics.height,
                child: _DockCanvas(state: state),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DockCanvas extends StatelessWidget {
  const _DockCanvas({required this.state});

  final ScanCompanionState state;

  @override
  Widget build(BuildContext context) {
    final card = state.card;
    final layout = ScanDockLayout.of(state.kinds.length, notice: card != null);
    const left = ScanDockMetrics.inset;
    const width = ScanDockMetrics.contentWidth;
    Widget at(double top, double height, Widget child, {Key? key}) =>
        Positioned(
          key: key,
          left: left,
          top: top,
          width: width,
          height: height,
          child: child,
        );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [_windowTop, _windowBottom],
        ),
        border: Border.all(color: _windowBorder),
      ),
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned(
            left: 0,
            top: 0,
            width: ScanDockMetrics.width,
            height: ScanDockMetrics.headerHeight,
            child: _DockHeader(title: state.title),
          ),
          at(
            ScanDockMetrics.namesTop,
            ScanDockMetrics.namesHeight,
            _NamesRow(state: state),
          ),
          at(
            ScanDockMetrics.numbersTop,
            ScanDockMetrics.numbersHeight,
            _CountRow(state: state),
          ),
          at(
            ScanDockMetrics.barTop,
            ScanDockMetrics.barHeight,
            SkewBar(
              key: const ValueKey('scan-dock-bar'),
              fraction: state.fraction,
              color: state.barColor,
              height: ScanDockMetrics.barHeight,
              style: const SkewBarStyle(trackColor: _barTrack),
            ),
          ),
          for (final (index, kind) in state.kinds.indexed)
            at(
              ScanDockMetrics.kindsTop + layout.kindPitch * index,
              layout.kindIconHeight,
              _KindRow(kind: kind, layout: layout),
              key: ValueKey('scan-dock-kind-${kind.id}'),
            ),
          // ㉓ B3 · 판 7: 읽은 목록(머리 글자 없이 위에서 카드가 쌓인다). 카드가 없으면 비워 둔다.
          if (state.feed.isNotEmpty && layout.feedHeight > 0)
            at(
              layout.feedTop,
              layout.feedHeight,
              _DockFeed(rows: state.feed),
              key: const ValueKey('scan-dock-feed'),
            ),
          if (card != null)
            at(
              ScanDockMetrics.noticeTop,
              ScanDockMetrics.noticeHeight,
              _Notice(card: card),
            ),
          // R-42(CM 결정 11-26 17:45): 자동 재개 대기에도 경고 줄 자리에 `잠시 멈춤 · 입력 대기`를 둔다.
          if (!state.ended && (!state.paused || state.autoResume))
            at(
              ScanDockMetrics.warningTop,
              ScanDockMetrics.warningHeight,
              _Warning(
                text: state.autoResume
                    ? scanAutoResumeStatusText(focus: state.autoResumeFocus)
                    : state.analyzing
                    ? scanDockAnalyzingText
                    : '마우스 · 키보드를 쓰면 일시정지합니다 · Esc 중지',
              ),
            ),
          at(
            ScanDockMetrics.buttonsTop,
            ScanDockMetrics.buttonHeight,
            _Buttons(state: state),
          ),
        ],
      ),
    );
  }
}

/// 머리 띠: 앱 아이콘 표지(판 7) · `Plan A · 아이템 스캔` · 항상 위 표시.
class _DockHeader extends StatelessWidget {
  const _DockHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      color: _headerFill,
      border: Border(bottom: BorderSide(color: _headerLine)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: ScanDockMetrics.headerPadding,
      ),
      child: Row(
        children: [
          // 판 7: 표지는 앱 아이콘(기울이지 않음).
          const SizedBox.square(
            key: ValueKey('scan-dock-app-icon'),
            dimension: ScanDockMetrics.headerMark,
            child: CustomPaint(painter: _AppIconMarkPainter()),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              key: const ValueKey('scan-dock-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _body(AppType.bodySmallSize, weight: AppType.bold),
            ),
          ),
          const SizedBox(width: 8),
          const Icon(
            Icons.flag_outlined,
            size: 13,
            color: AppColors.accent,
            semanticLabel: '항상 위',
          ),
        ],
      ),
    ),
  );
}

/// 판 7 머리 표지: 앱 아이콘(`windows/runner/resources/app_icon.ico` — 우리 로고)을 코드로 그린다. 그림 파일을 번들에
/// 더하면 배포 ZIP의 승인 그림 8장 규칙(`contracts/release-package-v1.md` · `package_release.py`)이 바뀌므로 16×16 표지는
/// 같은 모양(어두운 둥근 칸 · 테두리 · 흰 궤도 · 분홍 반짝임 두 획)을 256 기준 좌표로 그린다.
class _AppIconMarkPainter extends CustomPainter {
  const _AppIconMarkPainter();

  static const _fill = Color(0xff0f1620);
  static const _line = Color(0xff2b3b4d);
  static const _orbit = Color(0xfff4f8fb);
  static const _spark = Color(0xffe7a6ef);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 256, size.height / 256);
    final box = RRect.fromRectAndRadius(
      const Rect.fromLTWH(4, 4, 248, 248),
      const Radius.circular(36),
    );
    canvas.drawRRect(box, Paint()..color = _fill);
    canvas.drawRRect(
      box,
      Paint()
        ..color = _line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8,
    );
    canvas
      ..save()
      ..translate(140, 98)
      ..rotate(0.36)
      ..drawArc(
        const Rect.fromLTWH(-98, -34, 196, 68),
        3.5,
        5.4,
        false,
        Paint()
          ..color = _orbit
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5,
      )
      ..restore();
    void spark(Offset from, Offset to, Offset middle, double half) {
      final direction = to - from;
      final normal =
          Offset(-direction.dy, direction.dx) / direction.distance * half;
      canvas.drawPath(
        Path()
          ..moveTo(from.dx, from.dy)
          ..lineTo(middle.dx + normal.dx, middle.dy + normal.dy)
          ..lineTo(to.dx, to.dy)
          ..lineTo(middle.dx - normal.dx, middle.dy - normal.dy)
          ..close(),
        Paint()..color = _spark,
      );
    }

    const cross = Offset(142, 92);
    spark(const Offset(26, 42), const Offset(236, 132), cross, 4);
    spark(const Offset(178, 28), const Offset(70, 226), cross, 4);
  }

  @override
  bool shouldRepaint(_AppIconMarkPainter oldDelegate) => false;
}

/// 종류 이름(`기술 노트 · 전술 교육 BD`) + 상태 칩.
class _NamesRow extends StatelessWidget {
  const _NamesRow({required this.state});

  final ScanCompanionState state;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          state.names,
          key: const ValueKey('scan-dock-names'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _body(
            AppType.captionSize,
            weight: AppType.bold,
            color: _muted,
          ),
        ),
      ),
      const SizedBox(width: 8),
      BaChip(
        key: const ValueKey('scan-dock-chip'),
        label: state.chipLabel,
        tone: state.chipTone,
      ),
    ],
  );
}

/// 큰 수치(누계) + `칸 · 1번째 / 2종류`.
class _CountRow extends StatelessWidget {
  const _CountRow({required this.state});

  final ScanCompanionState state;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.baseline,
    textBaseline: TextBaseline.alphabetic,
    children: [
      Text(
        state.countText,
        key: const ValueKey('scan-dock-count'),
        maxLines: 1,
        style: kitDisplayStyle(
          ScanDockMetrics.numberSize,
        ).copyWith(height: 1, fontWeight: AppType.bold),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          state.countCaption,
          key: const ValueKey('scan-dock-count-caption'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _body(AppType.bodySmallSize, color: _muted),
        ),
      ),
    ],
  );
}

/// 종류 한 줄: 대표 그림 · 이름 · 칩(`완료 · 28칸` · `12칸` · `대기` …).
class _KindRow extends StatelessWidget {
  const _KindRow({required this.kind, required this.layout});

  final ScanCompanionKind kind;
  final ScanDockLayout layout;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (kind.fullStudentScan)
        _StudentPlate(
          key: const ValueKey('scan-dock-full-student-plate'),
          size: Size(layout.kindIconWidth, layout.kindIconHeight),
          fullScan: true,
          letter: '?',
        )
      else
        ItemIconTile(
          iconAsset: kind.iconAsset,
          size: Size(layout.kindIconWidth, layout.kindIconHeight),
          label: kind.iconAsset == null ? _short(kind.label) : null,
          semanticLabel: kind.label,
        ),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          kind.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _body(12.5, weight: AppType.bold),
        ),
      ),
      const SizedBox(width: 8),
      BaChip(
        key: ValueKey('scan-dock-kind-chip-${kind.id}'),
        label: kind.chipLabel,
        tone: kind.chipTone,
      ),
    ],
  );
}

String _short(String label) =>
    label.length <= 4 ? label : label.substring(0, 4);

/// 판 7 읽은 목록(handoff 3 · 4절): 새 카드가 맨 위에 붙고 옛 카드는 한 피치(41)씩 아래로 밀린다(240ms · easeOutCubic, 새
/// 카드는 투명 → 불투명 · 왼쪽 14에서 들어옴). 한꺼번에 여러 장이 오면(아이템은 쪽마다 10칸) 대기열에 넣고 140ms마다 한 장씩
/// 붙인다 — 앞 움직임이 안 끝났으면 끝 상태로 맞추고 새로 시작한다. 빠진 카드(다음 종류 시작 → 앞 종류 칸 카드)는 바로 뺀다.
/// 처음 그릴 때는 움직이지 않는다. 넘친 카드는 아래에서 잘리고 아래 14%가 흐려진다 · 스크롤바 없음. 일시정지 중에도 대기열은
/// 이어서 비운다(이미 읽은 칸이라서 — 목업과 같음, CF 판단).
class _DockFeed extends StatefulWidget {
  const _DockFeed({required this.rows});

  final List<ScanCompanionFeedRow> rows;

  @override
  State<_DockFeed> createState() => _DockFeedState();
}

class _DockFeedState extends State<_DockFeed>
    with SingleTickerProviderStateMixin {
  late final AnimationController _push = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: ScanDockMetrics.feedPushMs),
    value: 1,
  )..addListener(_staggerNext);

  /// 보이는 카드(오래된 것 먼저 — 그릴 때 뒤집는다).
  late List<ScanCompanionFeedRow> _shown = widget.rows;

  /// 아직 붙이지 않은 카드(받은 순서).
  final List<ScanCompanionFeedRow> _pending = [];

  @override
  void didUpdateWidget(_DockFeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    final latest = {for (final row in widget.rows) row.id: row};
    // 빠진 카드는 바로 빼고, 남은 카드는 새 값(칩 · 수량)으로 바꾼다.
    _shown = [for (final row in _shown) ?latest[row.id]];
    _pending
      ..retainWhere((row) => latest.containsKey(row.id))
      ..setAll(0, [for (final row in _pending) latest[row.id]!]);
    final known = {
      for (final row in _shown) row.id,
      for (final row in _pending) row.id,
    };
    _pending.addAll(widget.rows.where((row) => !known.contains(row.id)));
    if (_pending.isNotEmpty && !_push.isAnimating) _attachNext();
  }

  /// 앞 카드가 붙기 시작한 지 140ms가 지났으면 다음 카드를 붙인다.
  void _staggerNext() {
    if (_pending.isEmpty) return;
    if (_push.value * ScanDockMetrics.feedPushMs >=
        ScanDockMetrics.feedStaggerMs) {
      setState(_attachNext);
    }
  }

  void _attachNext() {
    _shown = [..._shown, _pending.removeAt(0)];
    _push.forward(from: 0);
  }

  @override
  void dispose() {
    _push.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final students = widget.rows.firstOrNull?.student != null;
      final pitch = students
          ? ScanDockMetrics.studentFeedPitch
          : ScanDockMetrics.feedPitch;
      final fit = (constraints.maxHeight / pitch).ceil() + 1;
      final rows = _shown.reversed.take(fit).toList();
      return ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => const LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0x00000000), Color(0xff000000)],
          stops: [0, ScanDockMetrics.feedFadeBottom],
        ).createShader(bounds),
        child: ClipRect(
          child: AnimatedBuilder(
            animation: _push,
            builder: (context, _) {
              final t = Curves.easeOutCubic.transform(_push.value);
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final (index, row) in rows.indexed)
                    Positioned(
                      key: ValueKey('scan-dock-feed-${row.id}'),
                      left: ScanDockMetrics.feedCardInset,
                      right: students ? 8 : ScanDockMetrics.feedCardInset,
                      top: index * pitch - pitch * (1 - t),
                      height: students
                          ? ScanDockMetrics.studentFeedRowHeight
                          : ScanDockMetrics.feedRowHeight,
                      child: index == 0 && t < 1
                          ? Opacity(
                              opacity: t,
                              child: Transform.translate(
                                offset: Offset(
                                  -ScanDockMetrics.feedEnterX * (1 - t),
                                  0,
                                ),
                                child: _FeedCard(row: row),
                              ),
                            )
                          : _FeedCard(row: row),
                    ),
                ],
              );
            },
          ),
        ),
      );
    },
  );
}

const _feedCardFill = Color.fromRGBO(16, 24, 35, 0.72);
const _feedCardWarnLine = Color.fromRGBO(255, 198, 109, 0.45);
const _feedCardShadows = [
  BoxShadow(color: Color.fromRGBO(5, 9, 17, 0.18), offset: Offset(0.5, 0.5)),
  BoxShadow(color: Color.fromRGBO(5, 9, 17, 0.15), offset: Offset(1, 1)),
  BoxShadow(color: Color.fromRGBO(5, 9, 17, 0.11), offset: Offset(1.5, 1.5)),
  BoxShadow(color: Color.fromRGBO(5, 9, 17, 0.08), offset: Offset(2, 2)),
];

/// 판 7 읽은 목록 카드(handoff 3절): 바탕만 기울인 평행사변형(skewX −10° · r8 · 반투명 · 들린 그림자 4층, 확인이 필요한
/// 카드는 그림자 대신 안쪽 호박 1px 테두리) 위에 기울이지 않은 그림 41×33(바탕 없음) · 이름 12 w600 · 오른쪽 값(수량
/// 경기천년제목 17 굵게 · 호박 카드는 14) 또는 학생 상태 칩.
class _FeedCard extends StatelessWidget {
  const _FeedCard({required this.row});

  final ScanCompanionFeedRow row;

  @override
  Widget build(BuildContext context) {
    if (row.student case final student?) {
      return _StudentFeedCard(row: row, preview: student);
    }
    final warn = row.tone == AppTones.warn;
    final value = row.value;
    final iconAsset = row.iconAsset;
    return Stack(
      fit: StackFit.expand,
      children: [
        Transform(
          alignment: Alignment.center,
          transform: Matrix4.skewX(-0.17633),
          child: DecoratedBox(
            key: ValueKey('scan-dock-feed-card-${row.id}'),
            decoration: BoxDecoration(
              color: _feedCardFill,
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              border: warn ? Border.all(color: _feedCardWarnLine) : null,
              boxShadow: warn ? null : _feedCardShadows,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 6, right: 14),
          child: Row(
            children: [
              SizedBox(
                width: ScanDockMetrics.kindIconWidth,
                height: ScanDockMetrics.kindIconHeight,
                child: iconAsset != null
                    ? GameImage(
                        iconAsset,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      )
                    : null,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  row.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _body(
                    AppType.captionPlusSize,
                    weight: AppType.semiBold,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: 8),
                Text(
                  value,
                  key: ValueKey('scan-dock-feed-value-${row.id}'),
                  maxLines: 1,
                  style:
                      kitDisplayStyle(
                        warn ? 14 : 17,
                        color: warn ? AppTones.warn.foreground : AppColors.text,
                      ).copyWith(
                        height: 1,
                        fontWeight: AppType.bold,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 일시정지 · 끝 알림(㉓ B2 — 카드 대신 버튼 위 두 줄): 사유 색 점 · 제목(13 굵게) · 설명(12, 두 줄까지).
class _Notice extends StatelessWidget {
  const _Notice({required this.card});

  final ScanCompanionCard card;

  @override
  Widget build(BuildContext context) => Row(
    key: const ValueKey('scan-dock-notice'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: card.tone.foreground,
            shape: BoxShape.circle,
          ),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              card.title,
              key: const ValueKey('scan-dock-notice-title'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _body(
                AppType.bodySize,
                weight: AppType.bold,
                color: card.tone.foreground,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              card.body,
              key: const ValueKey('scan-dock-notice-body'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _body(AppType.captionPlusSize, color: _muted),
            ),
          ],
        ),
      ),
    ],
  );
}

/// 경고 줄(진행 중 · R-42 자동 재개 대기).
class _Warning extends StatelessWidget {
  const _Warning({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Row(
    key: const ValueKey('scan-dock-warning'),
    children: [
      Icon(
        Icons.warning_amber_rounded,
        size: 12,
        color: AppTones.warn.foreground,
      ),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _body(AppType.captionSize, color: AppTones.warn.foreground),
        ),
      ),
    ],
  );
}

/// 버튼 줄: 진행 `일시정지` · `중지`, 일시정지 `이어서` · `중지`, 끝 `결과 검토 열기`.
class _Buttons extends StatelessWidget {
  const _Buttons({required this.state});

  final ScanCompanionState state;

  @override
  Widget build(BuildContext context) {
    if (state.ended) {
      return _DockButton(
        key: const ValueKey('scan-dock-open-review'),
        label: '결과 검토 열기',
        icon: Icons.arrow_forward_rounded,
        variant: TonalButtonVariant.primary,
        onPressed: state.onOpenReview,
      );
    }
    // R-42: 자동 재개 대기는 `이어서` 없이 `멈춘 채 두기`(R-86) · `중지`다.
    final resumes = state.resumes;
    // EV 1-1 · CM 18:20(㉔): 분석 중(게임 입력이 끝남)에는 `일시정지` 자리가 `플래너로 돌아가기`다.
    final onReturn = state.onReturn;
    final returnButton = onReturn == null
        ? null
        : _DockButton(
            key: const ValueKey('scan-dock-return'),
            label: scanDockReturnLabel,
            icon: Icons.open_in_full_rounded,
            variant: TonalButtonVariant.normal,
            onPressed: onReturn,
          );
    return Row(
      children: [
        Expanded(
          child: returnButton ?? _DockButton(
            key: ValueKey(resumes ? 'scan-dock-resume' : 'scan-dock-pause'),
            label: state.pauseLabel,
            icon: resumes
                ? Icons.play_arrow_rounded
                : state.autoResume
                ? Icons.pause_rounded
                : Icons.schedule_rounded,
            variant: resumes
                ? TonalButtonVariant.primary
                : TonalButtonVariant.normal,
            onPressed: resumes ? state.onResume : state.onPause,
          ),
        ),
        const SizedBox(width: ScanDockMetrics.buttonGap),
        Expanded(
          child: _DockButton(
            key: const ValueKey('scan-dock-cancel'),
            label: state.cancelLabel,
            icon: Icons.stop_rounded,
            variant: TonalButtonVariant.danger,
            onPressed: state.onCancel,
          ),
        ),
      ],
    );
  }
}

/// 시안 `.tonal`(flex:1 · 가운데 정렬 · h44 · 13px). 키트 [TonalButton]은 글자를 왼쪽에 두므로 같은 색 · 누름 규칙으로
/// 폭을 채우고 가운데에 둔다.
class _DockButton extends StatelessWidget {
  const _DockButton({
    super.key,
    required this.label,
    required this.icon,
    required this.variant,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final TonalButtonVariant variant;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = TonalButtonColors.of(variant);
    final button = KitPressable(
      onPressed: onPressed,
      semanticLabel: label,
      builder: (context, pressable) => Container(
        height: ScanDockMetrics.buttonHeight,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: pressable.hovered ? colors.hoverFill : colors.fill,
          borderRadius: const BorderRadius.all(
            Radius.circular(AppRadii.control),
          ),
          boxShadow: pressable.focused
              ? const [BoxShadow(color: kitFocusColor, spreadRadius: 1.5)]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 14, color: colors.foreground),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _body(
                  AppType.bodySize,
                  weight: AppType.semiBold,
                  color: colors.foreground,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return onPressed == null
        ? Opacity(opacity: kitDisabledOpacity, child: button)
        : button;
  }
}
