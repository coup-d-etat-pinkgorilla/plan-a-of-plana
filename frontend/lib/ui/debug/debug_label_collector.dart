// DBG0: 디버그 표시가 그릴 "이름 있는 요소"를 모은다(사용자 요청 2026-11-01 — 사진 피드백에서 요소를 이름으로 가리킨다).
//
// - 이름 = 위젯 key가 `ValueKey<String>`인 것(`Key('…')`도 같다). 시험 · golden · 피드백이 쓰는 이름 그대로다.
// - 보이는 것만: 크기 0 · 화면 밖 · 투명(opacity 0) · Offstage · 불투명 route 아래 가려진 것은 뺀다. 렌더 부모 사슬을
//   올라가며 부모가 그 자식을 그리는지(`paintsChild`), Overlay가 그 자식을 무대 위에 두는지, 잘림(`describeApproximatePaintClip`)을
//   겹쳐 본다. 완벽하지 않다 — 다른 요소에 덮인 것(같은 route 안의 겹침)은 그대로 보인다.
// - 개인정보: 이름에 사용자 문자열이 들어갈 수 있는 보간 부분은 `…`로 가린다([maskDebugLabelName]).
import 'package:flutter/widgets.dart';

/// 화면에 보이는 이름 있는 요소 하나.
@immutable
class DebugLabelEntry {
  const DebugLabelEntry({
    required this.name,
    required this.label,
    required this.rect,
    required this.order,
  });

  /// key 문자열 그대로(시험용 — 화면에는 [label]만 쓴다).
  final String name;

  /// 화면에 쓰는 이름([maskDebugLabelName]을 거친 것).
  final String label;

  /// 디버그 층 좌표의 보이는 사각형(잘린 뒤).
  final Rect rect;

  /// 트리 순회 순서(뒤일수록 안쪽 · 위).
  final int order;

  double get area => rect.width * rect.height;

  @override
  bool operator ==(Object other) =>
      other is DebugLabelEntry &&
      other.name == name &&
      other.label == label &&
      other.rect == rect &&
      other.order == order;

  @override
  int get hashCode => Object.hash(name, label, rect, order);
}

/// 보간 부분이 사용자 문자열일 수 있는 key 앞부분(DBG0 조사 — status "개인정보 발견" 표). 이 뒤는 통째로 가린다.
const debugLabelPersonalPrefixes = <String>[
  // 전술대항전 상대 이름(다른 사용자의 닉네임).
  'tactical-opponent-option-',
  // 사용자가 고른 엑셀 파일의 시트 이름.
  'tactical-excel-sheet-',
];

final _debugLabelTokens = RegExp(r'[-_.:]|[^-_.:]+');
final _debugLabelSafeSegment = RegExp(r'^[A-Za-z0-9]+$');

/// 화면에 쓸 이름. key 자체는 고치지 않고 표시만 가린다.
///
/// 1. [debugLabelPersonalPrefixes]로 시작하면 그 뒤를 `…` 하나로 바꾼다.
/// 2. 나머지는 `-` `_` `.` `:`로 나눈 조각마다, 영문 · 숫자만이 아닌 조각(한글 · 공백 · 경로 문자 `\` `/` 등)을 `…`로 바꾼다.
///    지금 코드의 고정 key는 모두 영문 · 숫자 · `-_.:`라 가려지는 것은 보간된 사용자 문자열 · 한국어 문구뿐이다.
String maskDebugLabelName(String name) {
  for (final prefix in debugLabelPersonalPrefixes) {
    if (name.startsWith(prefix) && name.length > prefix.length) {
      return '$prefix…';
    }
  }
  final buffer = StringBuffer();
  for (final match in _debugLabelTokens.allMatches(name)) {
    final token = match.group(0)!;
    if (token.length == 1 && '-_.:'.contains(token)) {
      buffer.write(token);
    } else {
      buffer.write(_debugLabelSafeSegment.hasMatch(token) ? token : '…');
    }
  }
  return buffer.toString();
}

/// 렌더 부모 사슬의 보임 정보(디버그 층 좌표로 가는 변환과 지금까지의 잘림).
class _Visibility {
  const _Visibility(this.transform, this.clip);

  final Matrix4 transform;
  final Rect clip;
}

/// 이름 있는 요소를 모은다. 켜져 있을 때 프레임 뒤에만 부른다.
abstract final class DebugLabelCollector {
  /// [collect] 호출 횟수(시험이 "꺼져 있을 때 수집 0"을 본다).
  @visibleForTesting
  static int debugCollectCount = 0;

  /// 마지막 수집에 걸린 시간(µs)과 방문한 element 수(status 성능 기록용).
  static int lastCollectMicros = 0;
  static int lastVisitedElements = 0;

  /// [root] 아래 element를 돌며 [host] 좌표의 보이는 요소를 모은다. [skip]이 참인 위젯의 하위는 돌지 않는다(디버그 층 자신).
  static List<DebugLabelEntry> collect({
    required Element root,
    required RenderBox host,
    required bool Function(Widget widget) skip,
  }) {
    debugCollectCount += 1;
    final watch = Stopwatch()..start();
    if (!host.attached || !host.hasSize) return const [];
    final theaters = <RenderObject>{};
    final onstage = <RenderObject, Set<RenderObject>>{};
    final memo = <RenderObject, _Visibility?>{};
    final hostBounds = Offset.zero & host.size;
    final entries = <DebugLabelEntry>[];
    var visited = 0;

    _Visibility? visibilityOf(RenderObject node) {
      if (identical(node, host)) {
        return _Visibility(Matrix4.identity(), hostBounds);
      }
      if (memo.containsKey(node)) return memo[node];
      _Visibility? result;
      final parent = node.parent;
      if (parent != null && node.attached) {
        final parentVisibility = visibilityOf(parent);
        if (parentVisibility != null &&
            parent.paintsChild(node) &&
            (!theaters.contains(parent) ||
                onstage
                    .putIfAbsent(parent, () {
                      final children = <RenderObject>{};
                      parent.visitChildrenForSemantics(children.add);
                      return children;
                    })
                    .contains(node))) {
          final transform = parentVisibility.transform.clone();
          parent.applyPaintTransform(node, transform);
          var clip = parentVisibility.clip;
          final childClip = parent.describeApproximatePaintClip(node);
          if (childClip != null) {
            clip = clip.intersect(
              MatrixUtils.transformRect(transform, childClip),
            );
          }
          if (clip.width > 0 && clip.height > 0) {
            result = _Visibility(transform, clip);
          }
        }
      }
      memo[node] = result;
      return result;
    }

    void visit(Element element) {
      final widget = element.widget;
      if (skip(widget)) return;
      visited += 1;
      if (widget is Overlay) {
        // Overlay의 첫 렌더 객체가 무대(theater)다: 불투명 route 아래 항목은 무대에 있어도 그리지 않는다.
        final theater = element.renderObject;
        if (theater != null) theaters.add(theater);
      }
      final key = widget.key;
      if (key is ValueKey<String>) {
        final box = element.renderObject;
        if (box is RenderBox &&
            box.attached &&
            box.hasSize &&
            !box.size.isEmpty) {
          final visibility = visibilityOf(box);
          if (visibility != null) {
            final rect = MatrixUtils.transformRect(
              visibility.transform,
              Offset.zero & box.size,
            ).intersect(visibility.clip);
            if (rect.width > 0 && rect.height > 0) {
              entries.add(
                DebugLabelEntry(
                  name: key.value,
                  label: maskDebugLabelName(key.value),
                  rect: rect,
                  order: entries.length,
                ),
              );
            }
          }
        }
      }
      element.visitChildElements(visit);
    }

    root.visitChildElements(visit);
    lastCollectMicros = watch.elapsedMicroseconds;
    lastVisitedElements = visited;
    return entries;
  }

  /// [point] 아래 가장 안쪽 요소: 가장 작은 사각형, 같으면 순회 순서가 뒤인 것.
  static DebugLabelEntry? hitTest(List<DebugLabelEntry> entries, Offset point) {
    DebugLabelEntry? best;
    for (final entry in entries) {
      if (!entry.rect.contains(point)) continue;
      if (best == null ||
          entry.area < best.area ||
          (entry.area == best.area && entry.order > best.order)) {
        best = entry;
      }
    }
    return best;
  }

  /// 이름표 자리: 요소 왼쪽 위(층 안으로 당김). 작은 요소부터 놓고, 이미 놓인 이름표와 겹치는 것은 뺀다(테두리는 그대로).
  static List<(DebugLabelEntry, Rect)> place(
    List<DebugLabelEntry> entries,
    Size bounds,
    Size Function(String label) measure,
  ) {
    final sorted = [...entries]
      ..sort((a, b) {
        final byArea = a.area.compareTo(b.area);
        return byArea != 0 ? byArea : b.order.compareTo(a.order);
      });
    final placed = <(DebugLabelEntry, Rect)>[];
    for (final entry in sorted) {
      final size = measure(entry.label);
      final left = entry.rect.left.clamp(
        0.0,
        (bounds.width - size.width).clamp(0.0, double.infinity),
      );
      final top = entry.rect.top.clamp(
        0.0,
        (bounds.height - size.height).clamp(0.0, double.infinity),
      );
      final chip = Offset(left, top) & size;
      if (placed.any((other) => other.$2.overlaps(chip))) continue;
      placed.add((entry, chip));
    }
    return placed;
  }
}
