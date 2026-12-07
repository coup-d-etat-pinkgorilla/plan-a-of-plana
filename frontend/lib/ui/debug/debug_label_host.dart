// DBG0: 화면 요소 이름표 디버그 표시(사용자 요청 2026-11-01).
//
// - Ctrl+Shift+D로 켜고 끈다(창 어디서든, 텍스트 칸에 초점이 있어도 — [HardwareKeyboard] 전역 처리기). 기본은 꺼짐, 저장하지
//   않는다. 배포본(release 빌드)에서는 단축키를 받지 않는다(사용자 결정 2026-11-24 R-DEV-UI-HIDE ① —
//   [developmentUiAvailable]).
// - 켜면 앱 전체(튜토리얼 · 모달 · kit overlay) 위에 입력을 받지 않는 층을 그린다: 이름 있는 요소 테두리 + 이름표, 마우스 올린 가장
//   안쪽 요소 강조 + 전체 이름, 구석 안내. 포인터 위치는 반투명 [Listener]로 읽기만 한다.
// - 수집은 켜져 있을 때만 프레임 뒤에 하고, 결과가 바뀔 때만 다시 그린다. 꺼져 있으면 키 처리기 하나 외에 비용이 없다.
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import '../development_ui.dart';
import 'debug_label_collector.dart';

/// 앱 루트(MaterialApp `builder`의 가장 바깥)에 둔다.
class DebugLabelHost extends StatefulWidget {
  const DebugLabelHost({super.key, required this.child});

  final Widget child;

  /// 구석 안내 문구.
  static const notice = '디버그 표시 · Ctrl+Shift+D로 끄기';

  @override
  State<DebugLabelHost> createState() => _DebugLabelHostState();
}

class _DebugLabelHostState extends State<DebugLabelHost> {
  bool _enabled = false;
  bool _collectScheduled = false;
  List<DebugLabelEntry> _entries = const [];
  Offset? _pointer;
  bool _hoverChipAtBottom = false;
  String? _copied;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    super.dispose();
  }

  bool _handleKey(KeyEvent event) {
    if (!debugLabelsAvailable) return false;
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.keyD) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    if (!keyboard.isControlPressed ||
        !keyboard.isShiftPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return false;
    }
    if (!mounted) return false;
    setState(() {
      _enabled = !_enabled;
      _entries = const [];
      _pointer = null;
      _hoverChipAtBottom = false;
      _copied = null;
    });
    if (_enabled) _scheduleCollect();
    return true;
  }

  /// 다음 프레임 뒤 한 번 모은다. 프레임이 없으면(화면 변화 없음) 부르지 않는다.
  void _scheduleCollect() {
    if (_collectScheduled) return;
    _collectScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _collectScheduled = false;
      if (!mounted || !_enabled) return;
      _collect();
      _scheduleCollect();
    });
  }

  void _collect() {
    final host = context.findRenderObject();
    if (host is! RenderBox) return;
    final entries = DebugLabelCollector.collect(
      root: context as Element,
      host: host,
      skip: (widget) => widget is _DebugLabelLayerRoot,
    );
    if (listEquals(entries, _entries)) return;
    setState(() => _entries = entries);
  }

  /// 포인터가 화면 위쪽 3분의 1에 있으면 큰 이름 칩을 아래로 내린다(포인터 쪽을 가리지 않게). 강조 대상이나 칩 자리가 바뀔 때만
  /// 다시 그린다.
  void _handlePointer(PointerEvent event) {
    final previous = _pointer;
    final next = event.localPosition;
    final atBottom = next.dy < (context.size?.height ?? 0) / 3;
    final changed =
        previous == null ||
        atBottom != _hoverChipAtBottom ||
        DebugLabelCollector.hitTest(_entries, previous) !=
            DebugLabelCollector.hitTest(_entries, next);
    _pointer = next;
    _hoverChipAtBottom = atBottom;
    if (changed) setState(() {});
  }

  /// 점검 빌드(CM 12-05 12:55): 켜진 동안 오른쪽 클릭이면 그 자리의 가장 안쪽 요소 이름(화면에 보이는 가린 이름)을 클립보드에
  /// 넣는다. 왼쪽 클릭은 앱이 그대로 받는다(이름표를 켠 채 앱을 쓴다).
  void _handlePointerDown(PointerDownEvent event) {
    _handlePointer(event);
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons & kSecondaryMouseButton == 0) {
      return;
    }
    final target = DebugLabelCollector.hitTest(_entries, event.localPosition);
    if (target == null) return;
    Clipboard.setData(ClipboardData(text: target.label));
    setState(() => _copied = target.label);
  }

  @override
  Widget build(BuildContext context) {
    final pointer = _pointer;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_enabled)
          _DebugLabelLayerRoot(
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerHover: _handlePointer,
              onPointerMove: _handlePointer,
              onPointerDown: _handlePointerDown,
              child: IgnorePointer(
                child: DebugLabelLayer(
                  entries: _entries,
                  hovered: pointer == null
                      ? null
                      : DebugLabelCollector.hitTest(_entries, pointer),
                  hoverChipAtBottom: _hoverChipAtBottom,
                  copied: _copied,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 수집이 돌지 않을 디버그 층 자신의 뿌리.
class _DebugLabelLayerRoot extends StatelessWidget {
  const _DebugLabelLayerRoot({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

const _borderColor = Color(0xB300E5FF);
const _hoverColor = Color(0xFFFF3D7F);
const _chipColor = Color(0xD9101418);

TextStyle _labelStyle(double size) => TextStyle(
  fontFamily: AppFonts.body,
  fontFamilyFallback: AppFonts.fallback,
  fontSize: size,
  height: 1.2,
  fontWeight: FontWeight.w600,
  color: const Color(0xFFFFFFFF),
  decoration: TextDecoration.none,
);

/// 이름표 글자(사진으로 읽히는 최소).
final debugLabelChipStyle = _labelStyle(11);
const _chipPadding = EdgeInsets.symmetric(horizontal: 4, vertical: 1);
const _chipMaxTextWidth = 220.0;

/// 켜진 디버그 표시 한 장(입력은 받지 않는다 — 위의 [IgnorePointer]).
class DebugLabelLayer extends StatelessWidget {
  const DebugLabelLayer({
    super.key,
    required this.entries,
    required this.hovered,
    required this.hoverChipAtBottom,
    this.copied,
  });

  final List<DebugLabelEntry> entries;
  final DebugLabelEntry? hovered;
  final bool hoverChipAtBottom;

  /// 마지막으로 오른쪽 클릭해 복사한 이름(없으면 null).
  final String? copied;

  /// 왼쪽 아래 복사 안내.
  static const copyHint = '오른쪽 클릭: 이름 복사';
  static String copiedText(String name) => '복사됨: $name';

  static Size _measure(String label) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: debugLabelChipStyle),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: _chipMaxTextWidth);
    final size = Size(
      painter.width + _chipPadding.horizontal,
      painter.height + _chipPadding.vertical,
    );
    painter.dispose();
    return size;
  }

  @override
  Widget build(BuildContext context) {
    final hovered = this.hovered;
    return LayoutBuilder(
      builder: (context, constraints) {
        final placed = DebugLabelCollector.place(
          entries,
          constraints.biggest,
          _measure,
        );
        return DefaultTextStyle(
          style: debugLabelChipStyle,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(painter: _DebugLabelBorderPainter(entries, hovered)),
              for (final (entry, chip) in placed)
                Positioned.fromRect(
                  rect: chip,
                  child: DebugLabelChip(label: entry.label),
                ),
              if (hovered != null)
                Align(
                  alignment: hoverChipAtBottom
                      ? Alignment.bottomCenter
                      : Alignment.topCenter,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
                    child: DebugHoverNameChip(name: hovered.label),
                  ),
                ),
              const Positioned(right: 8, bottom: 8, child: _DebugNotice()),
              Positioned(
                left: 8,
                bottom: 8,
                child: _DebugNotice(
                  text: copied == null ? copyHint : copiedText(copied!),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 요소 왼쪽 위의 작은 이름표(길면 앞부분 · 말줄임).
class DebugLabelChip extends StatelessWidget {
  const DebugLabelChip({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(color: _chipColor),
    child: Padding(
      padding: _chipPadding,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        softWrap: false,
        textScaler: TextScaler.noScaling,
        style: debugLabelChipStyle,
      ),
    ),
  );
}

/// 마우스 올린 요소의 전체 이름(큰 칩).
class DebugHoverNameChip extends StatelessWidget {
  const DebugHoverNameChip({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xEB101418),
      border: Border.all(color: _hoverColor, width: 2),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Text(
        name,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textScaler: TextScaler.noScaling,
        style: _labelStyle(16),
      ),
    ),
  );
}

class _DebugNotice extends StatelessWidget {
  const _DebugNotice({this.text = DebugLabelHost.notice});

  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: _chipColor,
      border: Border.all(color: _borderColor),
      borderRadius: BorderRadius.circular(3),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textScaler: TextScaler.noScaling,
        style: _labelStyle(12),
      ),
    ),
  );
}

class _DebugLabelBorderPainter extends CustomPainter {
  _DebugLabelBorderPainter(this.entries, this.hovered);

  final List<DebugLabelEntry> entries;
  final DebugLabelEntry? hovered;

  @override
  void paint(Canvas canvas, Size size) {
    final thin = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = _borderColor;
    for (final entry in entries) {
      canvas.drawRect(entry.rect.deflate(0.5), thin);
    }
    final hovered = this.hovered;
    if (hovered != null) {
      canvas.drawRect(
        hovered.rect.deflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = _hoverColor,
      );
    }
  }

  @override
  bool shouldRepaint(_DebugLabelBorderPainter oldDelegate) =>
      !identical(oldDelegate.entries, entries) ||
      oldDelegate.hovered != hovered;
}
