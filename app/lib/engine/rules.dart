import 'dart:math' as math;
import 'dart:typed_data';

import 'types.dart';

class LineEq {
  final double m;
  final double b;

  const LineEq(this.m, this.b);
}

class RuleFrame {
  final Bounds box;
  final Corners? corners;

  const RuleFrame({required this.box, this.corners});
}

double _middle(List<double> values) {
  values.sort();
  return values[values.length >> 1];
}

LineEq? _fit(List<Point> points, int depth) {
  if (points.length < 30) return null;
  final slopes = <double>[];
  for (var i = 0; i < points.length; i++) {
    for (var j = i + 1; j < points.length; j++) {
      final dx = points[j].x - points[i].x;
      if (dx > 0.22) slopes.add((points[j].y - points[i].y) / dx);
    }
  }
  if (slopes.isEmpty) return null;
  final slope = _middle(slopes);
  final origin = _middle(points.map((p) => p.y - slope * p.x).toList());
  var xx = 0.0;
  var xy = 0.0;
  var sx = 0.0;
  var sy = 0.0;
  var n = 0;
  for (final p in points) {
    if ((p.y - origin - p.x * slope).abs() * depth > 1.65) continue;
    n++;
    sx += p.x;
    sy += p.y;
    xx += p.x * p.x;
    xy += p.x * p.y;
  }
  if (n < 30 || n < points.length * 0.72) return null;
  final denom = xx - (sx * sx) / n;
  if (denom == 0) return null;
  final m = (xy - (sx * sy) / n) / denom;
  if (!m.isFinite || m.abs() > 0.035) return null;
  return LineEq(m, (sy - m * sx) / n);
}

RuleFrame? measureRules(
    Uint8List lightness, int w, int h, double angle, Bounds bounds) {
  final sinA = math.sin(angle);
  final cosA = math.cos(angle);

  LineEq? stroke(bool vertical, double edge, double from, double to) {
    final depth = vertical ? w : h;
    final span = vertical ? h : w;
    final points = <Point>[];
    final band = (depth * 0.018).ceil();
    final center = (edge * depth).floor();
    for (var i = 0; i < 48; i++) {
      final pos = from + ((to - from) * (i + 2)) / 51;
      final t = pos * span - span / 2;
      var weight = 0.0;
      var offset = 0.0;
      var width = 0;
      var closest = double.infinity;
      var hit = 0.0;
      for (var j = center - band; j <= center + band; j++) {
        final normal = j + 0.5 - depth / 2;
        final x = vertical ? normal : t;
        final y = vertical ? t : normal;
        final px = (x * cosA + y * sinA + w / 2).floor();
        final py = (y * cosA - x * sinA + h / 2).floor();
        final value = px < 0 || px >= w || py < 0 || py >= h
            ? 255
            : lightness[py * w + px];
        if (value < 197) {
          final k = 230 - value;
          final u = px + 0.5 - w / 2;
          final v = py + 0.5 - h / 2;
          offset += k * (vertical ? u * cosA - v * sinA : u * sinA + v * cosA);
          weight += k;
          width++;
        } else if (weight > 0) {
          final mean = 0.5 + offset / (weight * depth);
          final distance = (mean - edge).abs();
          if (width <= math.max(4, depth * 0.006) &&
              weight > 85 &&
              distance < closest) {
            hit = mean;
            closest = distance;
          }
          weight = 0;
          width = 0;
          offset = 0;
        }
      }
      if (hit != 0) points.add(Point(pos, hit));
    }
    return _fit(points, depth);
  }

  final a = stroke(true, bounds.left, bounds.top, bounds.bottom);
  final b = stroke(true, bounds.right, bounds.top, bounds.bottom);
  final c = stroke(false, bounds.top, bounds.left, bounds.right);
  final d = stroke(false, bounds.bottom, bounds.left, bounds.right);
  if (a == null || b == null || c == null || d == null) return null;

  Point intersect(LineEq vertical, LineEq horizontal) {
    final x =
        (vertical.b + vertical.m * horizontal.b) / (1 - vertical.m * horizontal.m);
    return Point(x, horizontal.b + x * horizontal.m);
  }

  final corners = <Point>[
    intersect(a, c),
    intersect(b, c),
    intersect(b, d),
    intersect(a, d),
  ];
  final tl = corners[0];
  final tr = corners[1];
  final br = corners[2];
  final bl = corners[3];
  final box = Bounds(
    left: (tl.x + bl.x) / 2,
    right: (tr.x + br.x) / 2,
    top: (tl.y + tr.y) / 2,
    bottom: (bl.y + br.y) / 2,
  );
  final drift = math.max(
    math.max((tl.x - bl.x).abs() * w, (tr.x - br.x).abs() * w),
    math.max((tl.y - tr.y).abs() * h, (bl.y - br.y).abs() * h),
  );
  return RuleFrame(box: box, corners: drift > 0.65 ? corners : null);
}
