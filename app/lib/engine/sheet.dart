import 'dart:math' as math;
import 'dart:typed_data';

import 'distant.dart';
import 'rules.dart';
import 'types.dart';

LineEq? _edge(
    Raster image, Uint8List luma, double white, bool vertical, bool reverse) {
  final w = image.width;
  final h = image.height;
  final data = image.data;
  final span = vertical ? h : w;
  final depth = vertical ? w : h;
  final step = (vertical ? 1 : w) * (reverse ? -1 : 1);
  final points = <Point>[];
  final radius = math.max(1, (depth * 0.002).round());
  const n = 64;
  final maxIdx = w * h - 1;

  for (var i = 0; i < n; i++) {
    final t = (span * (0.215 + (0.57 * (i + 0.5)) / n)).floor();
    final start =
        (vertical ? t * w : t) + (reverse ? (depth - 1) * step.abs() : 0);
    final base = start + step * (depth * 0.008).floor();
    if (base < 0 || base > maxIdx) continue;
    final desk = luma[base];
    var best = 0.0;
    var where = 0;
    final dLimit = depth * 0.405;
    for (var d = radius * 3; d < dLimit; d++) {
      final p = start + step * d;
      final l = p - step * radius;
      final r = p + step * radius;
      final farLIdx = p - step * radius * 3;
      final farRIdx = p + step * radius * 3;
      final r2 = r + step * radius * 2;
      final l2 = l - step * radius * 2;
      if (l < 0 ||
          r < 0 ||
          l > maxIdx ||
          r > maxIdx ||
          farLIdx < 0 ||
          farLIdx > maxIdx ||
          farRIdx < 0 ||
          farRIdx > maxIdx ||
          r2 < 0 ||
          r2 > maxIdx ||
          l2 < 0 ||
          l2 > maxIdx) {
        continue;
      }
      final inside = luma[r];
      final outside = luma[l];
      if (inside < math.max(125.0, 0.74 * white) ||
          outside - desk > 48 ||
          desk - outside > 106) {
        continue;
      }
      final noise = (luma[r2] - inside).abs();
      if (noise > 24 || (luma[l2] - outside).abs() > 65) continue;
      final a = 4 * l;
      final b = 4 * r;
      final contrast = (data[b] - data[a]).abs() +
          (data[b + 1] - data[a + 1]).abs() +
          (data[b + 2] - data[a + 2]).abs();
      if (contrast < 24 || (data[b] - data[b + 2]).abs() > 72) continue;
      final farL = 4 * farLIdx;
      final farR = 4 * farRIdx;
      var stable = 0;
      for (var k = 0; k < 3; k++) {
        final rise = data[b + k] - data[a + k];
        final farRise = data[farR + k] - data[farL + k];
        if (rise * farRise > 0) {
          stable += math.min(rise.abs(), farRise.abs());
        }
      }
      if (stable < 14) continue;
      final gradient = (luma[p] - luma[p - step]).abs();
      final bias = math.max(data[b], math.max(data[b + 1], data[b + 2])) -
          math.min(data[b], math.min(data[b + 1], data[b + 2]));
      final score = stable -
          math.min(bias, 32) * 1.5 -
          noise * 1.5 +
          math.min(gradient * 1.6, stable * 0.7) -
          (outside - desk).abs() * 0.62 -
          (60 * d) / depth;
      if (score > best) {
        best = score;
        where = d;
      }
    }
    if (where != 0) {
      points.add(Point(t + 0.5, (reverse ? depth - where : where).toDouble()));
    }
  }
  if (points.length < n * 0.37) return null;

  final tol = math.max(1.65, depth * 0.0026);
  var support = 0;
  var m = 0.0;
  var b = 0.0;
  for (var i = 0; i < points.length; i += 2) {
    final a = points[i];
    for (var j = i + 10; j < points.length; j += 2) {
      final z = points[j];
      final dx = z.x - a.x;
      if (dx == 0) continue;
      final slope = (z.y - a.y) / dx;
      if (slope.abs() > 0.58) continue;
      final intercept = a.y - slope * a.x;
      var hits = 0;
      for (final p in points) {
        if ((p.y - slope * p.x - intercept).abs() < tol) hits++;
      }
      if (hits > support) {
        support = hits;
        m = slope;
        b = intercept;
      }
    }
  }
  if (support < n * 0.34) return null;

  for (final range in [tol, math.max(1.25, tol * 0.55)]) {
    var k = 0;
    var xx = 0.0;
    var xy = 0.0;
    var sx = 0.0;
    var sy = 0.0;
    for (final p in points) {
      if ((p.y - m * p.x - b).abs() > range) continue;
      k++;
      xx += p.x * p.x;
      xy += p.x * p.y;
      sx += p.x;
      sy += p.y;
    }
    if (k < n * 0.31) return null;
    final denom = k * xx - sx * sx;
    if (denom == 0) return null;
    m = (k * xy - sx * sy) / denom;
    b = (sy - m * sx) / k;
  }
  return LineEq(m, b);
}

Point _intersection(LineEq v, LineEq h) {
  final x = (v.b + v.m * h.b) / (1 - v.m * h.m);
  return Point(x, h.m * x + h.b);
}

double? _aspect(
    List<Point> points, int w, int h, double measured, bool distant) {
  final a = Point(points[0].x - w / 2, points[0].y - h / 2);
  final b = Point(points[1].x - w / 2, points[1].y - h / 2);
  final c = Point(points[2].x - w / 2, points[2].y - h / 2);
  final d = Point(points[3].x - w / 2, points[3].y - h / 2);
  final ex = b.x - c.x;
  final ey = b.y - c.y;
  final fx = d.x - c.x;
  final fy = d.y - c.y;
  final gx = a.x - b.x + c.x - d.x;
  final gy = a.y - b.y + c.y - d.y;
  final det = ex * fy - fx * ey;
  if (det == 0) return null;
  final p = (gx * fy - fx * gy) / det;
  final q = (ex * gy - gx * ey) / det;
  final u = (1 + p) * b.x - a.x;
  final v = (1 + p) * b.y - a.y;
  final x = (1 + q) * d.x - a.x;
  final y = (1 + q) * d.y - a.y;
  final maxDim = math.max(w, h).toDouble();
  final area = maxDim * maxDim;
  final f2 = p * q != 0 ? -(u * x + v * y) / (p * q) : double.nan;
  final guess = (distant ? 0.86 : 1.0) * area;
  if (distant) {
    final cosine = (u * x + v * y + guess * p * q) /
        math.sqrt((u * u + v * v + guess * p * p) *
            (x * x + y * y + guess * q * q));
    if (cosine.abs() > 0.085) return null;
  } else if (!(f2 > 0.3 * area && f2 < 4 * area)) {
    return measured;
  }
  final trust = distant
      ? (f2 > 0.4 * area && f2 < 2.25 * area
          ? math.min(0.7, (p * q).abs() * 45)
          : 0.0)
      : math.min(0.85, (p * q).abs() * 100);
  final focal = trust > 0 ? guess + (f2 - guess) * trust : guess;
  final ratio = math.sqrt((u * u + v * v + focal * p * p) /
      (x * x + y * y + focal * q * q));
  return (ratio / measured - 1).abs() < (distant ? 0.48 : 0.095)
      ? ratio
      : measured;
}

class _QuadEdges {
  final LineEq left;
  final LineEq right;
  final LineEq top;
  final LineEq bottom;

  const _QuadEdges(this.left, this.right, this.top, this.bottom);
}

_QuadEdges? _closeEdges(Raster image, Uint8List luma, double white) {
  if (white < 150) return null;
  final left = _edge(image, luma, white, true, false);
  if (left == null) return null;
  final right = _edge(image, luma, white, true, true);
  if (right == null || (left.m - right.m).abs() > 0.46) return null;
  final top = _edge(image, luma, white, false, false);
  if (top == null) return null;
  final bottom = _edge(image, luma, white, false, true);
  if (bottom == null || (top.m - bottom.m).abs() > 0.46) return null;
  if ((left.m + right.m + top.m + bottom.m).abs() > 0.55) return null;
  return _QuadEdges(left, right, top, bottom);
}

bool _consistentDesk(
    Raster image, Uint8List luma, double white, List<Point> pts) {
  final w = image.width;
  final h = image.height;
  final tones = <int>[];
  final tints = <int>[];
  for (var i = 0; i < 4; i++) {
    final tone = <int>[];
    final tint = <int>[];
    final a = pts[i];
    final b = pts[(i + 1) % 4];
    var ok = 0;
    var paper = 0;
    for (var j = 0; j < 50; j++) {
      final t = 0.045 + (0.91 * j) / 49;
      final x = a.x + t * (b.x - a.x);
      final y = a.y + t * (b.y - a.y);
      int at(double s) {
        final col = (x + s * (w / 2 - x)).floor().clamp(0, w - 1);
        final row = (y + s * (h / 2 - y)).floor().clamp(0, h - 1);
        return row * w + col;
      }

      final inner = at(0.018);
      final outer = at(-0.016);
      final margin = math.min(
        math.min(x / w, y / h),
        math.min(1 - x / w, 1 - y / h),
      );
      final beyond = at(-math.min(0.07, 1.8 * margin));
      tone.add(luma[beyond]);
      tint.add(image.data[beyond * 4] - image.data[beyond * 4 + 2]);
      if (luma[inner] < white * 0.73) continue;
      var difference = 0;
      for (var c = 0; c < 3; c++) {
        difference += (image.data[4 * inner + c] - image.data[4 * outer + c]).abs();
      }
      if (difference >= 23) ok++;
      if (luma[outer] > white * 0.9 &&
          (image.data[outer * 4] - image.data[outer * 4 + 2]).abs() < 24) {
        paper++;
      }
    }
    if (ok < 24 || paper > 36) return false;
    tone.sort();
    tint.sort();
    tones.add(tone[25]);
    tints.add(tint[25]);
  }
  final range = tones.reduce(math.max) - tones.reduce(math.min);
  final cast = tints.reduce(math.max) - tints.reduce(math.min);
  if (range > 84 || cast > 48 || (range > 55 && cast > 26)) return false;
  return true;
}

Sheet? _detect(Raster image, Uint8List luma, double white, bool distant) {
  final w = image.width;
  final h = image.height;
  _QuadEdges? edges;
  if (distant) {
    final d = distantEdges(image, luma);
    if (d != null) {
      edges = _QuadEdges(
        LineEq(d.left.m, d.left.b),
        LineEq(d.right.m, d.right.b),
        LineEq(d.top.m, d.top.b),
        LineEq(d.bottom.m, d.bottom.b),
      );
    }
  } else {
    edges = _closeEdges(image, luma, white);
  }
  if (edges == null) return null;
  final pts = [
    _intersection(edges.left, edges.top),
    _intersection(edges.right, edges.top),
    _intersection(edges.right, edges.bottom),
    _intersection(edges.left, edges.bottom),
  ];
  if (pts.any((p) =>
      !(p.x + p.y).isFinite ||
      p.x < 0.01 * w ||
      p.y < 0.01 * h ||
      p.x > 0.99 * w ||
      p.y > 0.99 * h)) {
    return null;
  }
  double length(int i) {
    final a = pts[i];
    final b = pts[(i + 1) % 4];
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    return math.sqrt(dx * dx + dy * dy);
  }

  final width = (length(0) + length(2)) * 0.5;
  final height = (length(1) + length(3)) * 0.5;
  if (pts[0].x >= pts[1].x ||
      pts[0].y >= pts[3].y ||
      pts[3].x >= pts[2].x ||
      pts[1].y >= pts[2].y) {
    return null;
  }
  if (distant) {
    if (width < w * 0.12 ||
        height < h * 0.14 ||
        width * height < w * h * 0.036 ||
        width / height < 0.32 ||
        width / height > 3) {
      return null;
    }
    if (!reliableSurround(image, luma, pts)) return null;
  } else {
    if (width < w * 0.385 || height < h * 0.39 || width * height < w * h * 0.19) {
      return null;
    }
    if (!_consistentDesk(image, luma, white, pts)) return null;
  }
  final angle = round2(
    ((math.atan(edges.left.m) +
                math.atan(edges.right.m) -
                math.atan(edges.top.m) -
                math.atan(edges.bottom.m)) *
            45) /
        math.pi,
  );
  final rad = (angle * math.pi) / 180;
  final cosA = math.cos(rad);
  final sinA = math.sin(rad);
  final corners = pts
      .map((p) => Point(
            0.5 + ((p.x - w / 2) * cosA - (p.y - h / 2) * sinA) / w,
            0.5 + ((p.y - h / 2) * cosA + (p.x - w / 2) * sinA) / h,
          ))
      .toList();
  final projected = _aspect(pts, w, h, width / height, distant);
  if (projected == null || !projected.isFinite) return null;
  final ratio = projected / (w / h);
  final dx = 0.5 * math.min(1.0, ratio);
  final dy = 0.5 * math.min(1.0, 1 / ratio);
  final scale = math.min(
    1.0,
    math.max(math.max(length(0), length(1)), math.max(length(2), length(3))) /
        math.max(w, h),
  );
  final columns = pts.map((p) => p.x / w).toList();
  final rows = pts.map((p) => p.y / h).toList();
  final frame = Bounds(
    left: columns.reduce(math.min),
    right: columns.reduce(math.max),
    top: rows.reduce(math.min),
    bottom: rows.reduce(math.max),
  );
  return Sheet(
    angle: angle,
    corners: corners,
    capture: Capture(aspect: projected, scale: scale, frame: frame),
    box: Bounds(
      left: 0.5 - dx,
      right: 0.5 + dx,
      top: 0.5 - dy,
      bottom: 0.5 + dy,
    ),
  );
}

double _centralPaperWhite(Uint8List luma, int w, int h) {
  final hist = Uint32List(256);
  var total = 0;
  final x0 = (w * 0.25).floor();
  final x1 = (w * 0.75).ceil();
  final y0 = (h * 0.25).floor();
  final y1 = (h * 0.75).ceil();
  for (var y = y0; y < y1; y += 2) {
    final row = y * w;
    for (var x = x0; x < x1; x += 2) {
      hist[luma[row + x]]++;
      total++;
    }
  }
  if (total == 0) return 0;
  var rem = total * 0.82;
  var i = 0;
  while (i < 255 && (rem -= hist[i]) > 0) {
    i++;
  }
  return i.toDouble();
}

Sheet? findSheet(Raster image, Uint8List luma, double white,
    [bool digital = false]) {
  if (math.min(image.width, image.height) < 340) return null;
  final effectiveWhite = math.max(
    white,
    _centralPaperWhite(luma, image.width, image.height),
  );
  final sheet = _detect(image, luma, effectiveWhite, false);
  if (sheet != null || digital) return sheet;
  return _detect(image, luma, effectiveWhite, true);
}
