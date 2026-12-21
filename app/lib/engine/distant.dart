import 'dart:math' as math;
import 'dart:typed_data';

import 'types.dart';

class _Hue {
  final double r;
  final double g;
  final double b;

  const _Hue(this.r, this.g, this.b);
}

class _Mark {
  double x;
  double y;
  double weight;

  _Mark(this.x, this.y, this.weight);
}

class DistantEdgeLine {
  final double m;
  final double b;
  final double start;
  final double end;

  const DistantEdgeLine({
    required this.m,
    required this.b,
    required this.start,
    required this.end,
  });
}

class DistantEdges {
  final DistantEdgeLine left;
  final DistantEdgeLine right;
  final DistantEdgeLine top;
  final DistantEdgeLine bottom;

  const DistantEdges({
    required this.left,
    required this.right,
    required this.top,
    required this.bottom,
  });
}

double _median(List<double> a) {
  a.sort();
  return a[a.length >> 1];
}

_Hue? _paperDirection(Raster image) {
  final w = image.width;
  final h = image.height;
  final data = image.data;

  _Hue tone(bool inner) {
    final reds = <double>[];
    final greens = <double>[];
    final blues = <double>[];
    for (var i = 0; i < 64; i++) {
      final angle = (i * math.pi) / 32;
      final radius = (inner ? 0.065 : 0.365) + 0.035 * math.sin(i * 2.13);
      final x = (w * (0.5 + radius * math.cos(angle))).floor().clamp(0, w - 1);
      final y = (h * (0.5 + radius * math.sin(angle))).floor().clamp(0, h - 1);
      final k = 4 * (y * w + x);
      final l = (data[k] + data[k + 1] + data[k + 2]) / 3;
      reds.add(data[k] - l);
      greens.add(data[k + 1] - l);
      blues.add(data[k + 2] - l);
    }
    return _Hue(_median(reds), _median(greens), _median(blues));
  }

  final middle = tone(true);
  final outer = tone(false);
  final r = middle.r - outer.r;
  final g = middle.g - outer.g;
  final b = middle.b - outer.b;
  final length = math.sqrt(r * r + g * g + b * b);
  if (length > 8) return _Hue(r / length, g / length, b / length);
  return null;
}

DistantEdgeLine? _distantEdge(
  Raster image,
  Uint8List luma,
  bool vertical,
  bool reverse,
  double from,
  double to,
  _Hue? hue, [
  double? expected,
]) {
  final w = image.width;
  final h = image.height;
  final data = image.data;
  final depth = vertical ? w : h;
  final span = vertical ? h : w;
  final step = (vertical ? 1 : w) * (reverse ? -1 : 1);
  final radius = math.max(2, (math.max(w, h) / 500).round());
  const n = 80;
  final points = <_Mark>[];
  final maxIdx = w * h - 1;
  final dir = vertical ? w : 1;

  for (var i = 0; i < n; i++) {
    final t = (from + ((to - from) * (i + 0.5)) / n).floor();
    if (t < 0 || t >= span) continue;
    final start =
        (vertical ? t * w : t) + (reverse ? (depth - 1) * step.abs() : 0);
    final samples = <_Mark>[];
    final dLimit = depth * 0.62;
    for (var d = 4 * radius; d < dLimit; d++) {
      final p = start + d * step;
      final a = p - radius * step;
      final b = p + radius * step;
      final bp = b + step * 2 * radius;
      final ap = a - step * 2 * radius;
      if (bp < 0 || bp > maxIdx || ap < 0 || ap > maxIdx) continue;
      if (luma[b] < 130 ||
          luma[a] > luma[b] + (hue != null ? 36 : 16) ||
          (luma[bp] - luma[b]).abs() > 18 ||
          (luma[ap] - luma[a]).abs() > 20) {
        continue;
      }
      var rise = 0.0;
      var drop = 0.0;
      var maxV = -255;
      var minV = 255;
      for (var c = 0; c < 3; c++) {
        final edge = data[4 * b + c] - data[4 * a + c];
        final far = data[4 * bp + c] - data[4 * ap + c];
        maxV = math.max(maxV, math.min(edge, far));
        minV = math.min(minV, math.max(edge, far));
        rise += math.max(0, math.min(edge, far));
        drop += math.max(0, -edge);
      }
      final tint = hue != null
          ? (data[b * 4] - data[a * 4]) * hue.r +
              (data[b * 4 + 1] - data[a * 4 + 1]) * hue.g +
              (data[b * 4 + 2] - data[a * 4 + 2]) * hue.b
          : 0.0;
      if (tint < 5 && (rise < 8 || drop > rise * 1.45)) continue;
      final aPlus = a + dir;
      final aMinus = a - dir;
      if (aPlus > maxIdx || aMinus < 0) continue;
      if ((luma[aPlus] - luma[a]).abs() + (luma[aMinus] - luma[a]).abs() > 14) {
        continue;
      }
      final contrast = (luma[p] - luma[p - step]).abs();
      final lightness = math.min(1.0, math.max(0.3, (luma[b] - 120) / 60));
      final intensity = math.min(1.0, rise / 23);
      final evidence = hue != null
          ? 0.84 * math.min(1.0, math.max(0.0, tint) / 12) + 0.16 * intensity
          : intensity;
      final weight = evidence *
          (0.24 + 0.76 * math.min(1.0, math.max(0, maxV - minV) / 13)) *
          (0.72 + 0.28 * math.min(1.0, contrast / 12)) *
          lightness;
      final last = samples.isNotEmpty ? samples.last : null;
      if (last != null && d - last.y < radius * 4) {
        if (weight > last.weight) {
          last.weight = weight;
          last.y = d.toDouble();
        }
      } else {
        samples.add(_Mark(t + 0.5, d.toDouble(), weight));
      }
    }
    samples.sort((a, b) => b.weight.compareTo(a.weight));
    for (final mark in samples.take(7)) {
      if (reverse) mark.y = depth - mark.y;
      points.add(mark);
    }
  }
  if (points.length < n * 0.148 || (to - from).abs() < 1) return null;

  final tol = math.max(2.0, math.max(w, h) * 0.0035);
  final mid = (from + to) / 2;
  final reach = span * 0.4;
  final hist = Float32List(((depth + 2 * reach) / tol).ceil() + 4);
  final dm = (tol * 1.3) / (to - from);
  var best = 0.0;
  var m = 0.0;
  var b = 0.0;
  for (var slope = -0.65; slope < 0.65; slope += dm) {
    hist.fillRange(0, hist.length, 0);
    for (final p in points) {
      final z = (p.y - slope * (p.x - mid) + reach) / tol;
      final k = z.toInt();
      if (k < 0 || k + 1 >= hist.length) continue;
      hist[k] += (1 - z + k) * p.weight;
      hist[k + 1] += (z - k) * p.weight;
    }
    for (var k = 1; k < hist.length - 1; k++) {
      var score = hist[k] + 0.5 * (hist[k - 1] + hist[k + 1]);
      if (expected != null) {
        score *= math.max(
          0.2,
          1 - ((tol * k - reach - expected).abs() / depth) * 3.75,
        );
      }
      if (!vertical) score *= math.max(0.65, 1 - slope.abs() * 0.66);
      if (score > best) {
        best = score;
        m = slope;
        b = tol * k - reach - m * mid;
      }
    }
  }
  if (best < n * 0.045) return null;

  for (final range in [1.6 * tol, tol, tol * 0.7]) {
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
    if (k < n * (vertical ? 0.135 : 0.24)) return null;
    final denominator = k * xx - sx * sx;
    if (denominator <= 0) return null;
    m = (k * xy - sx * sy) / denominator;
    if (m.abs() > 0.7) return null;
    b = (sy - m * sx) / k;
  }
  final extents = points.where((p) => (p.y - m * p.x - b).abs() < tol).toList();
  if (extents.length < 2 || extents.last.x - extents.first.x < (to - from) * 0.16) {
    return null;
  }
  return DistantEdgeLine(
    m: m,
    b: b,
    start: extents.first.x,
    end: extents.last.x,
  );
}

DistantEdges? distantEdges(Raster image, Uint8List luma) {
  final w = image.width;
  final h = image.height;
  final hue = _paperDirection(image);
  final left = _distantEdge(image, luma, true, false, h * 0.16, h * 0.84, hue);
  if (left == null) return null;
  final right = _distantEdge(image, luma, true, true, h * 0.16, h * 0.84, hue);
  if (right == null || (left.m - right.m).abs() > 0.55) return null;
  final a = left.b + left.m * h * 0.5;
  final z = right.b + right.m * h * 0.5;
  if (z - a < 0.115 * w || a < 0 || z > w) return null;
  final from = a + (z - a) * 0.14;
  final to = z - (z - a) * 0.14;
  final top = _distantEdge(
    image,
    luma,
    false,
    false,
    from,
    to,
    hue,
    math.min(left.start, right.start),
  );
  if (top == null) return null;
  final bottom = _distantEdge(
    image,
    luma,
    false,
    true,
    from,
    to,
    hue,
    math.max(left.end, right.end),
  );
  if (bottom == null || (top.m - bottom.m).abs() > 0.55) return null;
  return DistantEdges(left: left, right: right, top: top, bottom: bottom);
}

bool reliableSurround(Raster image, Uint8List luma, List<Point> pts) {
  final data = image.data;
  final w = image.width;
  final h = image.height;
  double side(int i) {
    final a = pts[i];
    final b = pts[(i + 1) % 4];
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    return math.sqrt(dx * dx + dy * dy);
  }

  final s0 = side(0);
  final s1 = side(1);
  final s2 = side(2);
  final s3 = side(3);
  final unit = math.min(math.min(s0, s1), math.min(s2, s3));
  if (s0 * s1 > w * h * 0.55 ||
      unit < math.min(w, h) * 0.195 ||
      s0 / s2 > 1.75 ||
      s2 / s0 > 1.75 ||
      s1 / s3 > 1.75 ||
      s3 / s1 > 1.75) {
    return false;
  }

  final colors = [<int>[], <int>[], <int>[]];
  final deltas = <List<double>>[];
  var dark = 0;
  var total = 0;
  var obscured = 0;
  var variance = 0;

  for (var i = 0; i < 4; i++) {
    final a = pts[i];
    final b = pts[(i + 1) % 4];
    final len = side(i);
    final dx = (a.y - b.y) / len;
    final dy = (b.x - a.x) / len;
    final changes = [<double>[], <double>[], <double>[]];
    var ok = 0;
    final r = math.max(2.0, unit * 0.017);
    for (var j = 0; j < 36; j++) {
      final f = (j + 1) / 37;
      final x = a.x * (1 - f) + b.x * f;
      final y = a.y * (1 - f) + b.y * f;
      int at(double s) {
        final col = (x + dx * s * r).floor();
        final row = (y + dy * s * r).floor();
        return col >= 0 && col < w && row >= 0 && row < h ? row * w + col : -1;
      }

      final inside = at(1);
      final outside = at(-1);
      final away = at(-2.7);
      if (inside < 0 || outside < 0 || away < 0) continue;
      for (var k = 0; k < 3; k++) {
        changes[k].add((data[4 * inside + k] - data[4 * outside + k]).toDouble());
      }
      final inner = luma[inside];
      final outer = luma[outside];
      if (outer < 95) dark++;
      if ((luma[away] - outer).abs() > 30) obscured++;
      variance += math.min(40, (luma[away] - outer).abs());
      if (inner < 125 || inner + 36 < outer || (luma[away] - outer).abs() > 24) {
        continue;
      }
      var rise = 0.0;
      var drop = 0.0;
      var lo = 255;
      var hi = -255;
      for (var k = 0; k < 3; k++) {
        final da = data[4 * inside + k] - data[4 * outside + k];
        final dz = data[4 * inside + k] - data[4 * away + k];
        lo = math.min(lo, math.max(da, dz));
        hi = math.max(hi, math.min(da, dz));
        rise += math.max(0, math.min(da, dz));
        drop += math.max(0, -da);
      }
      if ((rise > 9 && drop < 1.36 * rise) || hi - lo > 12) {
        ok++;
        for (var k = 0; k < 3; k++) {
          colors[k].add(data[4 * outside + k]);
        }
      }
    }
    if (ok < 18) return false;
    final rgb = changes.map((c) => _median(c)).toList();
    final l = (rgb[0] + rgb[1] + rgb[2]) / 3;
    deltas.add([rgb[0] - l, rgb[1] - l, rgb[2] - l]);
    total += ok;
  }

  if (total < 36 * 4 * 0.8 ||
      obscured > 7 ||
      (dark > 7 && dark < 132) ||
      variance > 900) {
    return false;
  }
  final med = List<double>.generate(3, (k) {
    final a = deltas.map((s) => s[k]).toList()..sort();
    return (a[1] + a[2]) * 0.5;
  });
  final energy = med[0] * med[0] + med[1] * med[1] + med[2] * med[2];
  if (energy > 90 &&
      deltas.any((s) => s[0] * med[0] + s[1] * med[1] + s[2] * med[2] < 0.2 * energy)) {
    return false;
  }
  for (final channel in colors) {
    channel.sort();
    if (channel[(total * 0.82).floor()] - channel[(total * 0.18).floor()] > 65) {
      return false;
    }
  }
  return true;
}
