// PA1: 자동 준비를 시작할 때 앱 오른쪽 아래 구석에 잠깐(약 4초) 띄우는 한 줄(사용자 결정 2026-11-01). 누르기는 받지 않는다.
// 앱 셸에 알림 부품이 없어 최소 위젯으로 둔다(kit 부품 추가 0). 실패 · 맞는 자료 없음은 띄우지 않는다(조용히).
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../kit/kit_spinner.dart';
import 'plana_auto_controller.dart';

/// 구석 알림 문구(사용자 결정 그대로).
const planaAutoNoticeText = '프라나가 나올 준비를 하는 중';

/// 구석 알림을 띄워 두는 시간.
const planaAutoNoticeDuration = Duration(seconds: 4);

class PlanaAutoNotice extends StatefulWidget {
  const PlanaAutoNotice({
    super.key,
    required this.controller,
    this.duration = planaAutoNoticeDuration,
  });

  final PlanaAutoController controller;
  final Duration duration;

  static const noticeKey = ValueKey<String>('plana-auto-notice');

  @override
  State<PlanaAutoNotice> createState() => _PlanaAutoNoticeState();
}

class _PlanaAutoNoticeState extends State<PlanaAutoNotice> {
  late int _seen;
  Timer? _timer;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _seen = widget.controller.autoStarts.value;
    widget.controller.autoStarts.addListener(_started);
  }

  @override
  void didUpdateWidget(PlanaAutoNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.controller, widget.controller)) return;
    oldWidget.controller.autoStarts.removeListener(_started);
    _seen = widget.controller.autoStarts.value;
    widget.controller.autoStarts.addListener(_started);
  }

  @override
  void dispose() {
    widget.controller.autoStarts.removeListener(_started);
    _timer?.cancel();
    super.dispose();
  }

  void _started() {
    final count = widget.controller.autoStarts.value;
    if (count == _seen || !mounted) return;
    _seen = count;
    _timer?.cancel();
    _timer = Timer(widget.duration, () {
      if (mounted) setState(() => _visible = false);
    });
    setState(() => _visible = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    return Positioned(
      right: 24,
      bottom: 24,
      child: IgnorePointer(
        child: DecoratedBox(
          key: PlanaAutoNotice.noticeKey,
          decoration: BoxDecoration(
            color: AppColors.popover.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(AppRadii.control),
            border: Border.all(color: AppColors.outline.withValues(alpha: 0.6)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const KitSpinner(),
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: Text(
                    planaAutoNoticeText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AppFonts.body,
                      fontFamilyFallback: AppFonts.fallback,
                      fontSize: AppType.bodySmallSize,
                      color: AppColors.text,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
