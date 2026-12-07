// 계획 만들기 3단계 카드 연결선 통로 배선(PL2, 사용자 피드백 2026-11-02 P23 · P26 — 사용자 선택 시안 A, 세로 구간은
// 수직이 아니라 카드 사선과 같은 기울기).
//
// 카드(칩)는 80° 레일을 따라 놓여서, 카드 사선 좌표 `u = x − 레일 x(y)`에서는 모든 카드가 곧은 상자이고 같은 열 카드끼리
// u가 같다. 이 좌표에서 선을 직각으로 배선하고 화면 좌표로 되돌린다. 그래서 u가 일정한 구간(세로 구간)은 화면에서 카드
// 왼쪽 변과 평행한 사선이 되고, 가로 구간은 그대로 가로다.
// - 선은 카드 줄 사이 가로 통로(트랙 띠)와 카드 사이 사선 틈(채널)으로만 다닌다. 카드 위를 지나는 선은 없다.
// - 한 통로를 여러 선이 겹쳐 지나면 선마다 다른 높이(트랙)를, 한 채널을 여러 선이 같은 높이에서 지나면 선마다 다른
//   u(하위 트랙)를 준다. 카드의 나가는 점 · 들어오는 점도 선마다 따로 둔다(나가는 점은 기준 왼쪽, 들어오는 점은 오른쪽).
// - 같은 열에서 바로 아래(사이에 막는 카드가 없음)로 가는 선은 한 줄 사선이다(같은 학생 같은 열, P26).
// - 같은 줄 옆 카드는 사이 틈을 가로로 곧게 잇는다. 같은 줄에서 사이에 카드가 있으면 줄 아래 통로로 돌아 아래로 들어간다.
// - 통로 안에 "칸 추가" 타일처럼 막힌 곳([PlanFlowCorridor.blockRight])이 있으면 타일 아래 트랙 띠로 내려가 들어간다.
// - 결정적: 같은 입력이면 같은 선이다(모든 정렬은 위치 · 선 키로 한다).
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// 선 하나: [from] 단계가 [to] 단계보다 먼저다. [direct]면 직접 이은 선행 조건(분홍 점선), 아니면 같은 학생 자동.
@immutable
class PlanFlowRouteEdge {
  const PlanFlowRouteEdge(this.from, this.to, {this.direct = false});

  final String from;
  final String to;
  final bool direct;

  /// 정렬 · 구별 키.
  String get key => '${direct ? 'd' : 'a'}:$from>$to';

  @override
  bool operator ==(Object other) =>
      other is PlanFlowRouteEdge &&
      other.from == from &&
      other.to == to &&
      other.direct == direct;

  @override
  int get hashCode => Object.hash(from, to, direct);
}

/// 두 카드 줄 사이 통로에서 가로 구간이 다닐 수 있는 높이 띠.
@immutable
class PlanFlowCorridor {
  const PlanFlowCorridor({
    required this.top,
    required this.bottom,
    this.blockRight,
    this.lowerTop,
    this.lowerBottom,
  });

  /// 위 트랙 띠(보드 y).
  final double top;
  final double bottom;

  /// 통로 안 막힌 곳(u ≤ [blockRight], "칸 추가" 타일). 있으면 [lowerTop] ~ [lowerBottom]이 그 아래 트랙 띠다.
  final double? blockRight;
  final double? lowerTop;
  final double? lowerBottom;
}

/// 세로 구간이 카드 줄을 건너 지나는 사선 틈(카드 사선 좌표 [center] ± [width] / 2).
@immutable
class PlanFlowChannel {
  const PlanFlowChannel(this.center, this.width);

  final double center;
  final double width;
}

/// 배선 결과 선 하나(보드 좌표 점: 시작 · 꺾는 점들 · 끝).
@immutable
class PlanFlowRoute {
  const PlanFlowRoute(this.edge, this.points);

  final PlanFlowRouteEdge edge;
  final List<Offset> points;
}

/// 통로 배선 입력.
@immutable
class PlanFlowRouteSpec {
  const PlanFlowRouteSpec({
    required this.nodes,
    required this.edges,
    required this.slope,
    required this.lineX,
    required this.exitDx,
    required this.entryDx,
    required this.corridorAt,
    required this.channels,
    this.entryX = const {},
    this.portGap = 10,
    this.trackGap = 6,
    this.channelGap = 6,
  });

  /// 단계 id → 카드(칩) 바깥 상자. 카드는 오른쪽 위 · 왼쪽 아래로 기운 80° 평행사변형이다.
  final Map<String, Rect> nodes;
  final List<PlanFlowRouteEdge> edges;

  /// tan 10°(세로 1당 가로 이동).
  final double slope;

  /// 레일 x(y). 카드 사선 좌표 u = x − lineX(y).
  final double Function(double y) lineX;

  /// 나가는 점 기준(카드 아랫변, 상자 왼쪽에서), 들어오는 점 기준(카드 윗변, 상자 왼쪽에서).
  final double exitDx;
  final double entryDx;

  /// 들어오는 점 기준을 바꿀 카드(칸 머리를 피하는 첫 카드 등, 윗변 위 x).
  final Map<String, double> entryX;

  /// [above](위 카드 줄 아래 끝) · [below](아래 카드 줄 위 끝) 사이 통로. 맨 위 · 맨 아래 통로는 한쪽이 null이다(카드가
  /// 하나라도 있을 때만 부르므로 둘 다 null인 적은 없다).
  final PlanFlowCorridor Function(double? above, double? below) corridorAt;
  final List<PlanFlowChannel> channels;

  /// 한 카드 변의 점 간격, 트랙 간격 상한, 채널 하위 트랙 간격 상한.
  final double portGap;
  final double trackGap;
  final double channelGap;
}

class _Band {
  _Band(this.top, this.bottom);

  final double top;
  double bottom;
  final ids = <String>[];
}

enum _Kind { straight, side, down, below, up }

class _Plan {
  _Plan(this.edge, this.kind, this.a, this.b);

  final PlanFlowRouteEdge edge;
  final _Kind kind;
  final int a;
  final int b;
  double uOut = 0;
  double uIn = 0;
  double? channel;
  double? bypass;
  bool lowerIn = false;
}

/// 가로 구간 하나(트랙 배정 단위).
class _Segment {
  _Segment(this.plan, this.slot, this.corridor, this.lower, this.u1, this.u2);

  final _Plan plan;

  /// 그 선의 몇 번째 가로 구간인지(0 = 나간 쪽, 1 = 들어오는 쪽).
  final int slot;
  final int corridor;
  final bool lower;
  final double u1;
  final double u2;
  double y = 0;

  double get start => math.min(u1, u2);
  double get end => math.max(u1, u2);
}

/// [spec]의 선을 배선한다. 끝점 카드가 없는 선은 빠진다. 결과는 [PlanFlowRouteSpec.edges] 순서다.
List<PlanFlowRoute> planFlowRouteEdges(PlanFlowRouteSpec spec) {
  final nodes = spec.nodes;
  double cutOf(Rect rect) => rect.height * spec.slope;
  double uLeft(Rect rect) => rect.left - spec.lineX(rect.bottom);
  double uRight(Rect rect) => rect.right - spec.lineX(rect.top);
  Offset at(double u, double y) => Offset(spec.lineX(y) + u, y);

  // 1) 카드 줄(같은 윗변 높이) 묶음.
  final ordered = nodes.keys.toList()
    ..sort((x, y) {
      final byTop = nodes[x]!.top.compareTo(nodes[y]!.top);
      return byTop != 0 ? byTop : uLeft(nodes[x]!).compareTo(uLeft(nodes[y]!));
    });
  final bands = <_Band>[];
  final bandOf = <String, int>{};
  for (final id in ordered) {
    final rect = nodes[id]!;
    final last = bands.lastOrNull;
    if (last == null || (rect.top - last.top).abs() > 1) {
      bands.add(_Band(rect.top, rect.bottom));
    } else {
      bands.last.bottom = math.max(last.bottom, rect.bottom);
    }
    bands.last.ids.add(id);
    bandOf[id] = bands.length - 1;
  }
  if (bands.isEmpty) return const [];
  final corridors = [
    for (var k = 0; k <= bands.length; k++)
      spec.corridorAt(
        k == 0 ? null : bands[k - 1].bottom,
        k == bands.length ? null : bands[k].top,
      ),
  ];

  double outBase(String id) {
    final rect = nodes[id]!;
    return rect.left + spec.exitDx - spec.lineX(rect.bottom);
  }

  double inBase(String id) {
    final rect = nodes[id]!;
    return (spec.entryX[id] ?? rect.left + spec.entryDx) - spec.lineX(rect.top);
  }

  bool blocksU(String id, double u, {double margin = 3}) {
    final rect = nodes[id]!;
    return u > uLeft(rect) - margin && u < uRight(rect) + margin;
  }

  // 2) 선마다 모양.
  final plans = <_Plan>[];
  for (final edge in spec.edges) {
    final a = bandOf[edge.from];
    final b = bandOf[edge.to];
    if (a == null || b == null || edge.from == edge.to) continue;
    final _Kind kind;
    if (a == b) {
      final from = nodes[edge.from]!;
      final to = nodes[edge.to]!;
      final lo = math.min(uRight(from), uRight(to));
      final hi = math.max(uLeft(from), uLeft(to));
      final between = bands[a].ids.any((id) {
        if (id == edge.from || id == edge.to) return false;
        final rect = nodes[id]!;
        return uLeft(rect) < hi && uRight(rect) > lo;
      });
      kind = between ? _Kind.below : _Kind.side;
    } else if (b > a) {
      final u = outBase(edge.from);
      var straight = (u - inBase(edge.to)).abs() < 1;
      if (straight) {
        for (var k = a + 1; k < b && straight; k++) {
          straight = !bands[k].ids.any((id) => blocksU(id, u));
        }
        for (var k = a + 1; k <= b && straight; k++) {
          final block = corridors[k].blockRight;
          straight = block == null || u > block + spec.portGap;
        }
      }
      kind = straight ? _Kind.straight : _Kind.down;
    } else {
      kind = _Kind.up;
    }
    plans.add(_Plan(edge, kind, a, b));
  }

  // 3) 나가는 점 · 들어오는 점. 나가는 점은 기준 왼쪽(기준 − 간격 × n), 들어오는 점은 오른쪽이다. 아랫변으로 들어오는
  //    점 · 윗변으로 나가는 점은 반 간격 비켜 같은 열 위아래 카드의 점과 겹치지 않는다. 곧은 선은 기준 그대로다.
  final g = spec.portGap;
  final bottomOut = <String, List<_Plan>>{};
  final topIn = <String, List<_Plan>>{};
  final bottomIn = <String, List<_Plan>>{};
  final topOut = <String, List<_Plan>>{};
  for (final plan in plans) {
    switch (plan.kind) {
      case _Kind.straight:
        plan
          ..uOut = outBase(plan.edge.from)
          ..uIn = outBase(plan.edge.from);
      case _Kind.side:
        break;
      case _Kind.down:
        bottomOut.putIfAbsent(plan.edge.from, () => []).add(plan);
        topIn.putIfAbsent(plan.edge.to, () => []).add(plan);
      case _Kind.below:
        bottomOut.putIfAbsent(plan.edge.from, () => []).add(plan);
        bottomIn.putIfAbsent(plan.edge.to, () => []).add(plan);
      case _Kind.up:
        topOut.putIfAbsent(plan.edge.from, () => []).add(plan);
        bottomIn.putIfAbsent(plan.edge.to, () => []).add(plan);
    }
  }
  int byOther(double a, double b, _Plan x, _Plan y) {
    final order = a.compareTo(b);
    return order != 0 ? order : x.edge.key.compareTo(y.edge.key);
  }

  for (final MapEntry(key: id, value: list) in bottomOut.entries) {
    list.sort((x, y) => byOther(inBase(x.edge.to), inBase(y.edge.to), x, y));
    for (final (index, plan) in list.indexed) {
      plan.uOut = outBase(id) - g * (list.length - index);
    }
  }
  for (final MapEntry(key: id, value: list) in topOut.entries) {
    list.sort((x, y) => byOther(inBase(x.edge.to), inBase(y.edge.to), x, y));
    for (final (index, plan) in list.indexed) {
      plan.uOut = inBase(id) - g * (list.length - index) - g / 2;
    }
  }
  for (final MapEntry(key: id, value: list) in topIn.entries) {
    list.sort(
      (x, y) => byOther(outBase(x.edge.from), outBase(y.edge.from), x, y),
    );
    final override = spec.entryX.containsKey(id);
    for (final (index, plan) in list.indexed) {
      plan.uIn = inBase(id) + g * (override ? index : index + 1);
    }
  }
  for (final MapEntry(key: id, value: list) in bottomIn.entries) {
    list.sort(
      (x, y) => byOther(outBase(x.edge.from), outBase(y.edge.from), x, y),
    );
    for (final (index, plan) in list.indexed) {
      plan.uIn = outBase(id) + g * (index + 1) + g / 2;
    }
  }

  // 4) 둘 이상 줄을 건너는 선의 채널(나가는 점 · 들어오는 점에서 가장 가까운 틈)과 채널 안 하위 트랙.
  final crossings = <PlanFlowChannel, List<_Plan>>{};
  for (final plan in plans) {
    final far = switch (plan.kind) {
      _Kind.down => plan.b - plan.a >= 2,
      _Kind.up => plan.a - plan.b >= 2,
      _ => false,
    };
    if (!far || spec.channels.isEmpty) continue;
    double cost(PlanFlowChannel channel) =>
        (channel.center - plan.uOut).abs() + (channel.center - plan.uIn).abs();
    final channel = spec.channels.reduce(
      (x, y) => cost(y) < cost(x) - 1e-6 ? y : x,
    );
    crossings.putIfAbsent(channel, () => []).add(plan);
  }
  for (final MapEntry(key: channel, value: list) in crossings.entries) {
    // 통로 번호 구간(나간 통로 ~ 들어오는 통로)이 겹치면 다른 하위 트랙.
    (int, int) span(_Plan plan) =>
        plan.kind == _Kind.down ? (plan.a + 1, plan.b) : (plan.b + 1, plan.a);
    list.sort((x, y) {
      final (x1, x2) = span(x);
      final (y1, y2) = span(y);
      if (x1 != y1) return x1.compareTo(y1);
      if (x2 != y2) return x2.compareTo(y2);
      return x.edge.key.compareTo(y.edge.key);
    });
    final ends = <int>[];
    final lanes = <_Plan, int>{};
    for (final plan in list) {
      final (start, end) = span(plan);
      var lane = ends.indexWhere((last) => last < start);
      if (lane < 0) {
        ends.add(end);
        lane = ends.length - 1;
      } else {
        ends[lane] = end;
      }
      lanes[plan] = lane;
    }
    final count = ends.length;
    final step = count < 2
        ? 0.0
        : math.min(spec.channelGap, (channel.width - 6) / (count - 1));
    for (final plan in list) {
      plan.channel = channel.center + (lanes[plan]! - (count - 1) / 2) * step;
    }
  }

  // 5) 막힌 통로로 들어가는 선: 들어오는 점이 막힌 곳 위면 아래 띠로 들어간다. 나가는 점도 막힌 곳 위면 막힌 곳 오른쪽
  //    (비켜 내려가는 u)으로 옆으로 간 뒤 내려간다.
  final bypasses = <int, List<_Plan>>{};
  for (final plan in plans) {
    if (plan.kind != _Kind.down) continue;
    final corridor = corridors[plan.b];
    final block = corridor.blockRight;
    if (block == null || corridor.lowerTop == null) continue;
    if (plan.uIn > block + g) continue;
    plan.lowerIn = true;
    if (plan.b == plan.a + 1 && plan.uOut <= block + g) {
      bypasses.putIfAbsent(plan.b, () => []).add(plan);
    }
  }
  for (final MapEntry(key: k, value: list) in bypasses.entries) {
    list.sort((x, y) => x.edge.key.compareTo(y.edge.key));
    final block = corridors[k].blockRight!;
    for (final (index, plan) in list.indexed) {
      plan.bypass = block + g * (index + 1);
    }
  }

  // 6) 가로 구간과 트랙.
  final segments = <_Segment>[];
  for (final plan in plans) {
    switch (plan.kind) {
      case _Kind.straight || _Kind.side:
        break;
      case _Kind.below:
        segments.add(_Segment(plan, 0, plan.a + 1, false, plan.uOut, plan.uIn));
      case _Kind.down:
        final channel = plan.channel;
        final bypass = plan.bypass;
        if (channel != null) {
          segments
            ..add(_Segment(plan, 0, plan.a + 1, false, plan.uOut, channel))
            ..add(_Segment(plan, 1, plan.b, plan.lowerIn, channel, plan.uIn));
        } else if (bypass != null) {
          segments
            ..add(_Segment(plan, 0, plan.b, false, plan.uOut, bypass))
            ..add(_Segment(plan, 1, plan.b, true, bypass, plan.uIn));
        } else {
          segments.add(
            _Segment(plan, 0, plan.b, plan.lowerIn, plan.uOut, plan.uIn),
          );
        }
      case _Kind.up:
        final channel = plan.channel;
        if (channel != null) {
          segments
            ..add(_Segment(plan, 0, plan.a, false, plan.uOut, channel))
            ..add(_Segment(plan, 1, plan.b + 1, false, channel, plan.uIn));
        } else {
          segments.add(_Segment(plan, 0, plan.a, false, plan.uOut, plan.uIn));
        }
    }
  }
  final groups = <(int, bool), List<_Segment>>{};
  for (final segment in segments) {
    groups
        .putIfAbsent((segment.corridor, segment.lower), () => [])
        .add(segment);
  }
  for (final MapEntry(key: (k, lower), value: list) in groups.entries) {
    list.sort((x, y) {
      if (x.start != y.start) return x.start.compareTo(y.start);
      if (x.end != y.end) return x.end.compareTo(y.end);
      final byKey = x.plan.edge.key.compareTo(y.plan.edge.key);
      return byKey != 0 ? byKey : x.slot.compareTo(y.slot);
    });
    final ends = <double>[];
    final tracks = <_Segment, int>{};
    for (final segment in list) {
      var track = ends.indexWhere((last) => last < segment.start - 4);
      if (track < 0) {
        ends.add(segment.end);
        track = ends.length - 1;
      } else {
        ends[track] = segment.end;
      }
      tracks[segment] = track;
    }
    final corridor = corridors[k];
    final top = lower ? corridor.lowerTop ?? corridor.top : corridor.top;
    final bottom = lower
        ? corridor.lowerBottom ?? corridor.bottom
        : corridor.bottom;
    final count = ends.length;
    final step = count < 2
        ? 0.0
        : math.min(spec.trackGap, math.max(0.0, bottom - top) / (count - 1));
    final middle = (top + bottom) / 2;
    for (final segment in list) {
      segment.y = middle + (tracks[segment]! - (count - 1) / 2) * step;
    }
  }
  final segmentsOf = <_Plan, List<_Segment>>{};
  for (final segment in segments) {
    segmentsOf.putIfAbsent(segment.plan, () => []).add(segment);
  }

  // 7) 점.
  final routes = <PlanFlowRoute>[];
  for (final plan in plans) {
    final from = nodes[plan.edge.from]!;
    final to = nodes[plan.edge.to]!;
    final own = [...?segmentsOf[plan]]
      ..sort((x, y) => x.slot.compareTo(y.slot));
    final List<Offset> points;
    switch (plan.kind) {
      case _Kind.straight:
        points = [at(plan.uOut, from.bottom), at(plan.uIn, to.top - 6)];
      case _Kind.side:
        final forward = uLeft(to) >= uLeft(from);
        final y = from.center.dy;
        points = forward
            ? [
                Offset(from.right - cutOf(from) / 2 + 2, y),
                Offset(to.left + cutOf(to) / 2 - 3, y),
              ]
            : [
                Offset(from.left + cutOf(from) / 2 - 2, y),
                Offset(to.right - cutOf(to) / 2 + 3, y),
              ];
      case _Kind.below:
        final y = own.single.y;
        points = [
          at(plan.uOut, from.bottom),
          at(plan.uOut, y),
          at(plan.uIn, y),
          at(plan.uIn, to.bottom + 5),
        ];
      case _Kind.down:
        final channel = plan.channel;
        final bypass = plan.bypass;
        if (channel != null) {
          points = [
            at(plan.uOut, from.bottom),
            at(plan.uOut, own[0].y),
            at(channel, own[0].y),
            at(channel, own[1].y),
            at(plan.uIn, own[1].y),
            at(plan.uIn, to.top - 6),
          ];
        } else if (bypass != null) {
          points = [
            at(plan.uOut, from.bottom),
            at(plan.uOut, own[0].y),
            at(bypass, own[0].y),
            at(bypass, own[1].y),
            at(plan.uIn, own[1].y),
            at(plan.uIn, to.top - 6),
          ];
        } else {
          points = [
            at(plan.uOut, from.bottom),
            at(plan.uOut, own.single.y),
            at(plan.uIn, own.single.y),
            at(plan.uIn, to.top - 6),
          ];
        }
      case _Kind.up:
        final channel = plan.channel;
        points = channel != null
            ? [
                at(plan.uOut, from.top),
                at(plan.uOut, own[0].y),
                at(channel, own[0].y),
                at(channel, own[1].y),
                at(plan.uIn, own[1].y),
                at(plan.uIn, to.bottom + 5),
              ]
            : [
                at(plan.uOut, from.top),
                at(plan.uOut, own.single.y),
                at(plan.uIn, own.single.y),
                at(plan.uIn, to.bottom + 5),
              ];
    }
    routes.add(PlanFlowRoute(plan.edge, _dropRepeats(points)));
  }
  return routes;
}

/// 거의 같은 점(0.01 안)이 이어지면 하나만 남긴다(길이 0 가로 구간).
List<Offset> _dropRepeats(List<Offset> points) {
  final result = <Offset>[];
  for (final point in points) {
    if (result.isEmpty || (result.last - point).distance > 0.01) {
      result.add(point);
    }
  }
  return result;
}
