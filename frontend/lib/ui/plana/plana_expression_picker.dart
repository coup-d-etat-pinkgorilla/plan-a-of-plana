// FD-183 표정 고르기(X2Z, 개발 확인 화면 안 — define이 있을 때만 열린다). 사용자가 `PlanaExpression` 6개 각각에 대사
// 표정 bank(`hold:NN`)를 고르고 선택 깜빡임 bank(`blink:NN`)를 켤지 정한다. 고른 값은 화면 아래 한 줄로 보이고 '로그에 적기'로
// `PLANA_MAPPING` 한 줄을 남긴다 — 코드 상수(`plana_expression_clips.dart`)는 사용자 답을 받아 워커가 고친다.
// - 왼쪽 큰 그림: 고른 표정 bank를 공통 idle phase를 이은 채로 바꿔 보인다(대사 줄이 바뀔 때와 같다). '차례로 바꾸기'를
//   켜면 2.5초마다 다음 표정.
// - 오른쪽 후보: 22개 bank를 나란히(깜빡임을 켜면 blink bank). 누르면 지금 고른 표정에 넣는다.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../tutorial/plana_expression_clips.dart';
import '../tutorial/tutorial_script.dart';
import 'plana_baked.dart';
import 'plana_player.dart';

class PlanaExpressionPicker extends StatefulWidget {
  const PlanaExpressionPicker({
    super.key,
    required this.model,
    required this.texture,
    required this.worldRect,
    this.initial = planaExpressionChoice,
  });

  final PlanaModel model;
  final ui.Image texture;
  final Rect worldRect;
  final PlanaExpressionChoice initial;

  static const previewKey = ValueKey('plana-picker-preview');
  static const summaryKey = ValueKey('plana-picker-summary');
  static const blinkKey = ValueKey('plana-picker-blink');

  static ValueKey<String> tileKey(String source) =>
      ValueKey('plana-picker-tile-$source');
  static ValueKey<String> expressionKey(PlanaExpression expression) =>
      ValueKey('plana-picker-expression-${expression.id}');

  @override
  State<PlanaExpressionPicker> createState() => _PlanaExpressionPickerState();
}

class _PlanaExpressionPickerState extends State<PlanaExpressionPicker> {
  late final Map<PlanaExpression, String> _sources = {
    ...widget.initial.sourceClips,
  };
  late bool _blink = widget.initial.blink;
  PlanaExpression _active = PlanaExpression.neutral;
  bool _cycling = false;
  Timer? _cycle;
  late final List<String> _candidates = [
    for (final id in widget.model.clips.keys)
      if (id.startsWith('hold:')) id.substring('hold:'.length),
  ]..sort();
  late final PlanaPlayback _preview = PlanaPlayback(clip: _clipFor(_active));
  late final Map<String, PlanaPlayback> _tiles = {
    for (final source in _candidates)
      source: PlanaPlayback(clip: _bank(source)),
  };

  /// 얼굴 확대(후보 · 큰 그림 오른쪽). world 칸 위쪽(머리) 가운데.
  static const _faceZoom = 2.6;
  Offset get _face => Offset(
    widget.worldRect.center.dx,
    widget.worldRect.top + widget.worldRect.height * 0.79,
  );

  PlanaExpressionChoice get _choice =>
      PlanaExpressionChoice(sourceClips: _sources, blink: _blink);

  PlanaClip _bank(String source) =>
      widget.model.clips['${_blink ? 'blink' : 'hold'}:$source'] ??
      widget.model.clips['hold:$source']!;

  PlanaClip _clipFor(PlanaExpression expression) =>
      widget.model.clips[_choice.clipIdFor(expression)] ??
      widget.model.clips[planaIdleClipId] ??
      widget.model.clips.values.first;

  @override
  void dispose() {
    _cycle?.cancel();
    _preview.dispose();
    for (final playback in _tiles.values) {
      playback.dispose();
    }
    super.dispose();
  }

  void _activate(PlanaExpression expression) {
    setState(() => _active = expression);
    _preview.holdClip(_clipFor(expression));
  }

  void _assign(String source) {
    setState(() => _sources[_active] = source);
    _preview.holdClip(_clipFor(_active));
  }

  void _setBlink(bool value) {
    setState(() => _blink = value);
    for (final entry in _tiles.entries) {
      entry.value.holdClip(_bank(entry.key));
    }
    _preview.holdClip(_clipFor(_active));
  }

  void _setCycling(bool value) {
    _cycle?.cancel();
    _cycle = value
        ? Timer.periodic(const Duration(milliseconds: 2500), (_) {
            if (!mounted) return;
            final next = PlanaExpression
                .values[(_active.index + 1) % PlanaExpression.values.length];
            _activate(next);
          })
        : null;
    setState(() => _cycling = value);
  }

  String get _summary => [
    for (final expression in PlanaExpression.values)
      '${expression.label}=${_sources[expression] == null ? '—' : _choice.clipIdFor(expression)}',
    '깜빡임 ${_blink ? '켬' : '끔'}',
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final hasBlink = widget.model.clips.keys.any(
      (id) => id.startsWith('blink:'),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 560,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ColoredBox(
                    color: const Color(0xff15181d),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: PlanaPlayer(
                            key: PlanaExpressionPicker.previewKey,
                            model: widget.model,
                            texture: widget.texture,
                            playback: _preview,
                            worldRect: widget.worldRect,
                          ),
                        ),
                        Expanded(
                          child: PlanaPlayer(
                            model: widget.model,
                            texture: widget.texture,
                            playback: _preview,
                            worldRect: widget.worldRect,
                            zoom: _faceZoom,
                            focus: _face,
                            drive: false,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final expression in PlanaExpression.values)
                      ChoiceChip(
                        key: PlanaExpressionPicker.expressionKey(expression),
                        label: Text(
                          '${expression.label} · '
                          '${_sources[expression] ?? '—'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        selected: expression == _active,
                        onSelected: (_) => _activate(expression),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilterChip(
                      key: PlanaExpressionPicker.blinkKey,
                      label: const Text('깜빡임 bank 쓰기'),
                      selected: _blink,
                      onSelected: hasBlink ? _setBlink : null,
                    ),
                    FilterChip(
                      label: const Text('차례로 바꾸기'),
                      selected: _cycling,
                      onSelected: _setCycling,
                    ),
                    OutlinedButton(
                      onPressed: () => debugPrint('PLANA_MAPPING $_summary'),
                      child: const Text('로그에 적기'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SelectableText(
                  _summary,
                  key: PlanaExpressionPicker.summaryKey,
                  maxLines: 3,
                ),
              ],
            ),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: GridView.extent(
            maxCrossAxisExtent: 220,
            childAspectRatio: 0.85,
            padding: const EdgeInsets.all(8),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            children: [
              for (final source in _candidates)
                _Tile(
                  key: PlanaExpressionPicker.tileKey(source),
                  label: '${_blink ? 'blink' : 'hold'}:$source',
                  chosenFor: [
                    for (final expression in PlanaExpression.values)
                      if (_sources[expression] == source) expression.label,
                  ],
                  onTap: () => _assign(source),
                  child: PlanaPlayer(
                    model: widget.model,
                    texture: widget.texture,
                    playback: _tiles[source]!,
                    worldRect: widget.worldRect,
                    zoom: _faceZoom,
                    focus: _face,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.label,
    required this.chosenFor,
    required this.onTap,
    required this.child,
  });

  final String label;
  final List<String> chosenFor;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final chosen = chosenFor.isNotEmpty;
    return InkWell(
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xff15181d),
          border: Border.all(
            color: chosen ? const Color(0xff4fc3f7) : const Color(0xff2a2f37),
            width: chosen ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: child),
            Padding(
              padding: const EdgeInsets.all(4),
              child: Text(
                chosen ? '$label · ${chosenFor.join(', ')}' : label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
