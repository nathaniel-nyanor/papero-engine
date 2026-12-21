import 'dart:math' as math;
import 'dart:typed_data';

import 'paper.dart';
import 'rules.dart';
import 'tone.dart';
import 'types.dart';

const int _samples = 60;

class PlateResult {
  final double angle;
  final Corners corners;
  final Bounds box;

  const PlateResult({
    required this.angle,
    required this.corners,
    required this.box,
  });
}

LineEq? _ridge(List<List<Point>> lines, double center, int depth) {
  if (lines.where((row) => row.isNotEmpty).length < _samples * 0.62) return null;
  var best = 0.0;
  var m = 0.0;
  var b = 0.0;
  final votes = Uint8List(depth + 1);
  for (var a = -60; a <= 60; a++) {
    final slope = a / 660;
    votes.fillRange(0, votes.length, 0);
    for (final row in lines) {
      var previous = -1;
      for (final p in row) {
        final bin = (p.y - (p.x - center) * slope).round();
        if (bin == previous || bin <= 0 || bin >= depth) continue;
        votes[bin]++;
        previous = bin;
      }
    }
    for (var i = 1; i < depth; i++) {
      final score = votes[i] + 0.68 * (votes[i - 1] + votes[i + 1]);
      if (score > best) {
        best = score;
        m = slope;
        b = i - slope * center;
      }
    }
  }
  if (best < _samples * 0.52) return null;

  for (final tolerance in [2.2, 1.5, 1.25]) {
    var n = 0;
    var sx = 0.0;
    var sy = 0.0;
    var xy = 0.0;
    var xx = 0.0;
    for (final row in lines) {
      var distance = tolerance;
      Point? match;
      for (final p in row) {
        final d = (p.y - m * p.x - b).abs();
        if (d < distance) {
          distance = d;
          match = p;
        }
      }
      if (match == null) continue;
      n++;
      sx += match.x;
      sy += match.y;
      xx += match.x * match.x;
      xy += match.x * match.y;
    }
    if (n < _samples * 0.62) return null;
    final denom = xx - (sx * sx) / n;
    if (denom == 0) return null;
    m = (xy - (sx * sy) / n) / denom;
    b = (sy - m * sx) / n;
  }
  return LineEq(m, b);
}

PlateResult? detectPlate(
    Uint8List lightness, int w, int h, Bounds print, Paper stock) {
  final sheet = stock.frame;
  final white = light(stock.color[0], stock.color[1], stock.color[2]);
  final pw = (print.right - print.left) * w;
  final ph = (print.bottom - print.top) * h;
  if (pw < 0.38 * w || ph < 0.32 * h) return null;

  LineEq? edge(bool vertical, double target, double inset) {
    final depth = vertical ? w : h;
    final stride = vertical ? 1 : w;
    final span = vertical ? ph : pw;
    final center = vertical
        ? ((print.top + print.bottom) * h) / 2
        : ((print.left + print.right) * w) / 2;
    final origin = target * depth;
    final minJ = math.max(
      4,
      math.max(
        ((vertical ? sheet.left : sheet.top) * depth).ceil() + 4,
        (origin - inset).floor(),
      ),
    );
    final maxJ = math.min(
      depth - 4,
      math.min(
        ((vertical ? sheet.right : sheet.bottom) * depth).floor() - 4,
        (origin + inset).ceil(),
      ),
    );
    final lines = <List<Point>>[];
    for (var i = 0; i < _samples; i++) {
      final pos =
          (center + ((i + 0.5) / _samples - 0.5) * span * 0.79).floor();
      final start = vertical ? pos * w : pos;
      final row = <Point>[];
      for (var j = minJ; j < maxJ; j++) {
        final p = start + j * stride;
        final v = lightness[p];
        if (v >= 239 || v > lightness[p - stride] || v >= lightness[p + stride]) {
          continue;
        }
        final before = lightness[p - 3 * stride];
        final after = lightness[p + 3 * stride];
        final shoulder = math.min(before, after);
        if (shoulder < 191 || shoulder - v < 16) continue;
        if (vertical) {
          final fold = stock.folds[j < w / 2 ? 0 : 1];
          final d = math.min(j, w - j) / w;
          if (fold != null &&
              d < foldWidth &&
              interpolateFold(fold, d, pos / h) < white * 0.71) {
            continue;
          }
        }
        final a = math.max(0, shoulder - lightness[p - stride]);
        final b = math.max(0, shoulder - lightness[p + stride]);
        final denom = a + shoulder - v + b;
        if (denom == 0) continue;
        final y = j + 0.5 + (b - a) / denom;
        row.add(Point(pos + 0.5, y));
      }
      lines.add(row);
    }
    return _ridge(lines, center, depth);
  }

  final a = edge(true, print.left, 0.13 * pw);
  if (a == null) return null;
  final b = edge(true, print.right, 0.13 * pw);
  if (b == null || (a.m - b.m).abs() > 0.035) return null;
  final c = edge(false, print.top, 0.17 * ph);
  if (c == null) return null;
  final d = edge(false, print.bottom, 0.17 * ph);
  if (d == null || (c.m - d.m).abs() > 0.035) return null;
  final slope = (a.m + b.m - c.m - d.m) / 4;
  if (slope.abs() > 0.087 ||
      math.max(
            math.max((a.m - slope).abs(), (b.m - slope).abs()),
            math.max((c.m + slope).abs(), (d.m + slope).abs()),
          ) >
          0.035) {
    return null;
  }
  final rad = math.atan(slope);
  final cosA = math.cos(rad);
  final sinA = math.sin(rad);

  Point cross(LineEq v, LineEq u) {
    final x = (u.b * v.m + v.b) / (1 - u.m * v.m);
    final y = u.m * x + u.b;
    return Point(
      0.5 + ((x - w / 2) * cosA - (y - h / 2) * sinA) / w,
      0.5 + ((y - h / 2) * cosA + (x - w / 2) * sinA) / h,
    );
  }

  final corners = <Point>[
    cross(a, c),
    cross(b, c),
    cross(b, d),
    cross(a, d),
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
  if ((box.right - box.left) * w < 0.78 * pw ||
      (box.bottom - box.top) * h < 0.71 * ph) {
    return null;
  }
  return PlateResult(
    angle: round2((rad * 180) / math.pi),
    corners: corners,
    box: box,
  );
}
