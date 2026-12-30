import 'dart:math' as math;
import 'dart:typed_data';

import 'paper.dart';
import 'plate.dart';
import 'projection.dart';
import 'rules.dart';
import 'sheet.dart';
import 'tone.dart';
import 'types.dart';

const double radians = math.pi / 180;

class _AxisResult {
  final double angle;
  final double confidence;
  final double gain;
  final double distinct;

  const _AxisResult({
    required this.angle,
    required this.confidence,
    required this.gain,
    required this.distinct,
  });
}

_AxisResult? _axis(
  Uint8List lightness,
  int w,
  int h,
  bool vertical,
  Bounds region, [
  double? checking,
]) {
  final span = vertical ? h : w;
  final depth = vertical ? w : h;
  final step = math.max(1, (span / 480).round());
  final stride = vertical ? 1 : w;
  final start =
      math.max(1, ((vertical ? region.left : region.top) * depth).ceil());
  final end = math.min(
      depth - 1, ((vertical ? region.right : region.bottom) * depth).floor());
  final first = ((vertical ? region.top : region.left) * span).ceil();
  final last = ((vertical ? region.bottom : region.right) * span).floor();
  final pad = (span * (vertical ? 0.065 : 0.17)).ceil() + 4;
  final length = depth + pad * 2;
  final along = <double>[];
  final across = <double>[];

  void collectEdges(double thresh, int minJump, int spanStep) {
    final strideSpan = spanStep * stride;
    for (var j = first; j < last; j += step) {
      var p = vertical ? j * w + start : start * w + j;
      final kStart = math.max(start, spanStep);
      final kEnd = math.min(end, depth - spanStep);
      p = vertical ? j * w + kStart : kStart * w + j;
      for (var k = kStart; k < kEnd; k++, p += stride) {
        final a = lightness[p - stride];
        final b = lightness[p];
        if ((a < thresh) == (b < thresh)) continue;
        final jump = spanStep == 1
            ? (a - b).abs()
            : (lightness[p + strideSpan - stride] - lightness[p - strideSpan])
                .abs();
        if (jump < minJump) continue;
        along.add((j - span / 2) * (vertical ? -1.0 : 1.0));
        across.add(k - 1 + (thresh - a) / (b - a) + pad + (b > a ? length : 0));
      }
    }
  }

  collectEdges(158, 15, 1);
  if (along.length < 450) {
    along.clear();
    across.clear();
    collectEdges(192, 13, 3);
  }
  if (along.length < 150) return null;

  final projection = Float32List(2 * length);
  final xs = Float32List.fromList(along);
  final ys = Float32List.fromList(across);
  final skip = math.max(1.0, xs.length / 21000);

  double score(double degrees) {
    projection.fillRange(0, projection.length, 0);
    final slope = math.tan(degrees * radians);
    for (var i = 0.0; i < xs.length; i += skip) {
      final idx = i.toInt();
      final row = ys[idx] + xs[idx] * slope;
      final k = row.toInt();
      if (k < 0 || k + 1 >= projection.length) continue;
      final frac = row - k;
      projection[k] += 1 - frac;
      projection[k + 1] += frac;
    }
    var sum = 0.0;
    for (var i = 1; i < projection.length; i++) {
      sum += projection[i] * (projection[i] + projection[i - 1]);
    }
    return sum;
  }

  final scores = <double>[];
  var best = 0.0;
  var base = 0.0;
  for (var i = -50; i <= 50; i++) {
    final value = score(i / 10);
    scores.add(value);
    if (value > best) {
      best = value;
      base = i / 10;
    }
  }
  final zero = scores[50];
  final sortedScores = List<double>.from(scores)..sort();
  final typical = sortedScores[50];
  if (zero == 0 || typical == 0) return null;

  final wide = <({double degrees, double value})>[];
  final wideSearch = checking == null || checking.abs() >= 4.7;
  if (!vertical &&
      wideSearch &&
      (base.abs() >= 4.7 || best < typical * 1.32)) {
    for (var k = 26; k <= 90; k++) {
      for (final degrees in [-k / 5, k / 5]) {
        final value = score(degrees);
        wide.add((degrees: degrees, value: value));
        if (value > best) {
          best = value;
          base = degrees;
        }
      }
    }
  }

  var angle = base;
  for (var k = -10; k <= 10; k++) {
    final a = base + k / 100;
    final value = score(a);
    if (value > best) {
      best = value;
      angle = a;
    }
  }

  var runner = 0.0;
  for (var i = 0; i < scores.length; i++) {
    if ((i / 10 - 5 - angle).abs() > 0.45 && scores[i] > runner) {
      runner = scores[i];
    }
  }
  for (final entry in wide) {
    if ((entry.degrees - angle).abs() > 0.45 && entry.value > runner) {
      runner = entry.value;
    }
  }
  if (runner == 0) return null;
  final gain = best / zero;
  final confidence = best / typical;
  final distinct = best / runner;
  if (checking == null &&
      angle.abs() >= 4.99 &&
      (vertical ||
          angle.abs() >= 17.98 ||
          confidence < 1.58 ||
          gain < 1.4 ||
          distinct < 1.18)) {
    return null;
  }
  if (confidence < 1.08 || distinct < 1.018) return null;
  return _AxisResult(
    angle: angle,
    confidence: confidence,
    gain: gain,
    distinct: distinct,
  );
}

({double angle, bool likelySideways}) _angleOf(
    Uint8List lightness, int w, int h, Bounds frame) {
  final region = Bounds(
    top: math.max(0.034, frame.top + 0.016),
    bottom: math.min(0.966, frame.bottom - 0.016),
    left: math.max(0.065, frame.left + 0.014),
    right: math.min(0.935, frame.right - 0.014),
  );
  final horizontal = _axis(lightness, w, h, false, region);
  final vertical = _axis(lightness, w, h, true, region);
  final likelySideways = vertical != null &&
      vertical.confidence > 1.72 &&
      vertical.distinct > 1.14 &&
      (horizontal == null || vertical.confidence > horizontal.confidence * 1.55);
  if (horizontal != null &&
      vertical != null &&
      (horizontal.angle - vertical.angle).abs() < 0.24 &&
      vertical.confidence > 1.23 &&
      vertical.distinct > 1.08 &&
      horizontal.gain > 1.025 &&
      horizontal.confidence < 1.2) {
    return (angle: round2(horizontal.angle), likelySideways: likelySideways);
  }
  var chosen = horizontal;
  if (vertical != null &&
      vertical.confidence > 1.32 &&
      vertical.distinct > 1.09 &&
      (horizontal == null ||
          (horizontal.confidence < 1.25 &&
              vertical.confidence > horizontal.confidence * 1.5))) {
    chosen = vertical;
  }
  if (chosen == null ||
      chosen.gain < 1.009 ||
      (chosen.confidence < 1.15 && chosen.distinct < 1.055)) {
    return (angle: 0.0, likelySideways: likelySideways);
  }
  if (chosen.angle.abs() > 1.2 &&
      chosen.confidence < 1.22 &&
      chosen.distinct < 1.1) {
    return (angle: 0.0, likelySideways: likelySideways);
  }
  if (chosen.angle.abs() > 2 && chosen.distinct < 1.42) {
    final range = region.bottom - region.top;
    var agreement = 0;
    var conflict = 0;
    for (var j = 0; j < 3; j++) {
      final band = _axis(
        lightness,
        w,
        h,
        identical(chosen, vertical),
        region.copyWith(
          top: region.top + (range * j) / 3,
          bottom: region.top + (range * (j + 1)) / 3,
        ),
        chosen.angle,
      );
      if (band == null || band.confidence < 1.13) continue;
      if ((band.angle - chosen.angle).abs() < 0.45) {
        agreement++;
      } else if (band.confidence > 1.28 &&
          (band.angle - chosen.angle).abs() > 1.4) {
        conflict++;
      }
    }
    if (agreement < 2 || conflict > 0) {
      return (angle: 0.0, likelySideways: likelySideways);
    }
  }
  return (angle: round2(chosen.angle), likelySideways: likelySideways);
}

({Uint8List ink, Uint8List lightness}) _findInk(
    Raster raster, Uint8List luma, Paper stock) {
  final w = raster.width;
  final h = raster.height;
  final data = raster.data;
  final field = stock.field;
  final folds = stock.folds;
  final frame = stock.frame;
  final color = stock.color;
  final row = Float32List(w * 3);
  final lightness = Uint8List(w * h)..fillRange(0, w * h, 255);
  final ink = Uint8List(w * h);
  final first =
      math.max(1, (w * math.max(frame.left, stock.rim?.left ?? 0.0)).ceil());
  final last = math.min(
      w - 1, (w * math.min(frame.right, stock.rim?.right ?? 1.0)).floor());
  final guard = math.min(0.016, (frame.bottom - frame.top) * 0.022);
  final start = math.max(1, (h * math.max(0.021, frame.top + guard)).ceil());
  final end =
      math.min(h - 1, (h * math.min(0.979, frame.bottom - guard)).floor());
  final white = light(color[0], color[1], color[2]);

  for (var y = start; y < end; y++) {
    final fy = (y + 0.5) / h;
    paperRow(field, fy, row);
    for (var x = first; x < last; x++) {
      final p = y * w + x;
      final dist = math.min(x, w - 1 - x) / w;
      final map = folds[x < w / 2 ? 0 : 1];
      final k = x * 3;
      var bg = light(row[k], row[k + 1], row[k + 2]);
      if (map != null && dist < foldWidth) {
        bg = math.min(bg, interpolateFold(map, dist, fy));
      }
      if (bg < math.min(34.0, white * 0.17)) continue;
      final v = luma[p] / bg;
      lightness[p] = math.min(255, (255 * v).round());
      final i = p * 4;
      final chroma = math.max(
        (data[i] - data[i + 1] - v * (row[k] - row[k + 1])).abs(),
        (data[i + 1] - data[i + 2] - v * (row[k + 1] - row[k + 2])).abs(),
      );
      if (v < 0.46 + 0.29 * clamp01((bg / white - 0.4) * 2.5) ||
          (chroma > 45 && bg > white * 0.86)) {
        ink[p] = 1;
      }
    }
  }
  return (ink: ink, lightness: lightness);
}

int _components(Uint8List ink, int w, int h, Paper stock) {
  final frame = stock.frame;
  final folds = stock.folds;
  final white = light(stock.color[0], stock.color[1], stock.color[2]);
  final queue = Uint32List(w * h);
  final minSize = math.max(5, (w * h * 0.000006).round());
  final neighbours = [-w - 1, -w, -w + 1, -1, 1, w - 1, w, w + 1];
  var count = 0;

  for (var i = w; i < ink.length - w; i++) {
    if (ink[i] != 1) continue;
    var head = 0;
    var tail = 1;
    var x0 = w;
    var x1 = 0;
    var y0 = h;
    var y1 = 0;
    queue[0] = i;
    ink[i] = 2;
    while (head < tail) {
      final p = queue[head++];
      final y = p ~/ w;
      final x = p - y * w;
      if (x < x0) x0 = x;
      if (x > x1) x1 = x;
      if (y < y0) y0 = y;
      if (y > y1) y1 = y;
      for (var k = 0; k < 8; k++) {
        final q = p + neighbours[k];
        if (q >= 0 && q < ink.length && ink[q] == 1) {
          queue[tail++] = q;
          ink[q] = 2;
        }
      }
    }
    final near = math.min(x0 / w - frame.left, frame.right - x1 / w);
    final edge = near < 0.052;
    final scratch = edge &&
        (y1 - y0 > 0.59 * h ||
            (near < 0.033 && y1 - y0 > math.max(h * 0.024, (x1 - x0) * 6))) &&
        x1 - x0 < 0.026 * w;
    final rim = frame.top > 0.065 &&
        frame.bottom < 0.935 &&
        near < 0.043 &&
        x1 - x0 < 0.022 * w;
    final cx = (x0 + x1 + 1) / (2 * w);
    final fold = folds[cx < 0.5 ? 0 : 1];
    final shadow = fold != null &&
        near < 0.055 &&
        tail < 0.00022 * w * h &&
        interpolateFold(fold, math.min(cx, 1 - cx), (y0 + y1 + 1) / (2 * h)) <
            white * (near < 0.025 && x1 - x0 < w * 0.01 ? 0.88 : 0.7);
    final speck = shadow || (near < 0.009 && tail < 0.00007 * w * h);
    final sliver = (y1 < h * 0.034 || y0 > h * 0.966) && edge;
    if (tail < minSize || scratch || sliver || speck || rim) {
      for (var p = 0; p < tail; p++) {
        ink[queue[p]] = 0;
      }
    } else {
      count += tail;
    }
  }
  return count;
}

int _margin(Uint32List counts, bool reverse, double threshold) {
  final length = counts.length;
  final window = math.max(3, (length * 0.012).ceil());
  int at(int i) => reverse ? length - 1 - i : i;
  var sum = 0;
  for (var i = 0; i < length; i++) {
    sum += counts[at(i)];
    if (i >= window) sum -= counts[at(i - window)];
    if (sum >= threshold) {
      var k = math.max(0, i - window + 1);
      while (k < i && counts[at(k)] == 0) {
        k++;
      }
      return at(k);
    }
  }
  return -1;
}

List<double> _block(
    Uint32List counts, double threshold, int amount, bool vertical) {
  final start = _margin(counts, false, threshold);
  final end = _margin(counts, true, threshold);

  int trim(int from, int step) {
    var sum = 0;
    var gap = 0;
    final dLimit = counts.length * (vertical ? 0.12 : 0.17);
    for (var d = 0; d < dLimit; d++) {
      final i = from + d * step;
      if (i < 0 || i >= counts.length) break;
      sum += counts[i];
      if (sum >
          math.min(counts.length * 0.7, amount * (vertical ? 0.009 : 0.006))) {
        break;
      }
      gap = counts[i] != 0 ? 0 : gap + 1;
      if (gap > counts.length * (vertical ? 0.012 : 0.023)) {
        var j = i + step;
        while (j >= 0 && j < counts.length && counts[j] == 0) {
          j += step;
        }
        if (j >= 0 &&
            j < counts.length &&
            (j - from).abs() < counts.length * 0.17) {
          return j;
        }
        break;
      }
    }
    return from;
  }

  final first = trim(start, 1);
  final last = trim(end, -1);
  return [first / counts.length, (last + 1) / counts.length];
}

List<double>? _rules(
    Uint32List counts, int extent, double first, double last) {
  final n = counts.length;
  double? strongest(double from, double to) {
    var peak = 0;
    var position = 0.0;
    final iStart = math.max(2, (n * from).floor());
    final iEnd = math.min(n - 2, (n * to).floor());
    for (var i = iStart; i < iEnd; i++) {
      final value = counts[i - 1] + counts[i] + counts[i + 1];
      if (value > peak) {
        peak = value;
        position = (i + 0.5 + (counts[i + 1] - counts[i - 1]) / value) / n;
      }
    }
    return peak > extent * 0.56 ? position : null;
  }

  final a = strongest(first - 0.004, first + 0.026);
  final b = strongest(last - 0.026, last + 0.004);
  return a != null && b != null && b - a > 0.45 ? [a, b] : null;
}

({
  Bounds print,
  Bounds box,
  bool ruled,
  Corners? corners,
  bool clipped,
  double shift,
  double unrotatedShift,
}) _limits(
  Uint8List ink,
  Uint8List lightness,
  int w,
  int h,
  double angle,
  int amount,
) {
  final sinA = math.sin(angle * radians);
  final cosA = math.cos(angle * radians);
  final columns = Uint32List(w);
  final rows = Uint32List(h);
  final aligned = Uint32List(w);
  final levels = Uint32List(h);
  final midX = (w - 1) / 2;
  final midY = (h - 1) / 2;
  var above = h.toDouble();
  var below = 0.0;

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (ink[y * w + x] == 0) continue;
      final col = ((x - midX) * cosA - (y - midY) * sinA + midX).round();
      final row = (x - midX) * sinA + (y - midY) * cosA + midY;
      columns[x]++;
      rows[y]++;
      if (col >= 0 && col < w) aligned[col]++;
      if (row >= 0 && row < h - 1) levels[row.round()]++;
      if (row < above) above = row;
      if (row > below) below = row;
    }
  }
  final threshold = math.max(10.0, math.min(h * 0.052, amount * 0.00055));
  final ab = _block(columns, threshold, amount, false);
  final lr = _block(aligned, threshold, amount, false);
  final tb = _block(levels, threshold, amount, true);
  final print = Bounds(
    left: ab[0],
    right: ab[1],
    top: _margin(rows, false, threshold) / h,
    bottom: (_margin(rows, true, threshold) + 1) / h,
  );
  final xRules = _rules(aligned, h, lr[0], lr[1]);
  final yRules = _rules(levels, w, tb[0], tb[1]);
  final ruled = xRules != null && yRules != null;
  final edges = ruled
      ? Bounds(
          left: xRules[0],
          right: xRules[1],
          top: yRules[0],
          bottom: yRules[1],
        )
      : Bounds(left: lr[0], right: lr[1], top: tb[0], bottom: tb[1]);
  final frame =
      ruled ? measureRules(lightness, w, h, angle * radians, edges) : null;
  final box = frame?.box ?? edges;
  double center(double l, double r) => round2((1 - l - r) * 50);
  final clipped = above < 0 || below >= h;
  return (
    print: print,
    box: box,
    ruled: ruled,
    corners: frame?.corners,
    clipped: clipped,
    shift: center(box.left, box.right),
    unrotatedShift: center(ab[0], ab[1]),
  );
}

void _protectMargins(Uint8List luma, int w, int h, Paper stock, Bounds print) {
  final white = light(stock.color[0], stock.color[1], stock.color[2]);
  final inset = (w * 0.08).ceil();
  final band = (h * 0.034).ceil();

  double? marks(bool reverse) {
    var start = 0;
    var ink = 0;
    for (var d = 1; d < band; d++) {
      final y = reverse ? h - 1 - d : d;
      var dark = 0;
      var paper = 0;
      for (var i = y * w + inset; i < (y + 1) * w - inset; i++) {
        if (luma[i] < white * 0.67) {
          dark++;
        } else if (luma[i] > white * 0.86) {
          paper++;
        }
      }
      if (dark == 0 || dark > w * 0.18 || paper < w * 0.62) {
        start = 0;
        ink = 0;
        continue;
      }
      if (start == 0) start = d;
      ink += dark;
      if (d - start >= 2 && ink >= math.max(5, w * h * 0.000004)) {
        return math.max(0, start - 2) / h;
      }
    }
    return null;
  }

  if (stock.frame.top == 0) {
    final top = marks(false);
    if (top != null) {
      print.top = math.min(print.top, top);
      if (stock.rim != null) stock.rim!.top = math.min(stock.rim!.top, top);
    }
  }
  if (stock.frame.bottom == 1) {
    final bottom = marks(true);
    if (bottom != null) {
      print.bottom = math.max(print.bottom, 1 - bottom);
      if (stock.rim != null) {
        stock.rim!.bottom = math.max(stock.rim!.bottom, 1 - bottom);
      }
    }
  }
}

/// Flattens uneven lighting and crease shadows in a grayscale luma plane so
/// text-row projection crosses the edge threshold cleanly even in dim shadows.
Uint8List normalizeIlluminationLuma(Uint8List luma, int w, int h) {
  const targetEdge = 128;
  final scale = math.min(1.0, targetEdge / math.max(w, h));
  final gw = math.max(8, (w * scale).round());
  final gh = math.max(8, (h * scale).round());
  final grid = Float32List(gw * gh);
  final xRatio = w / gw;
  final yRatio = h / gh;

  for (var gy = 0; gy < gh; gy++) {
    final y0 = (gy * yRatio).floor();
    final y1 = math.min(h, ((gy + 1) * yRatio).ceil());
    for (var gx = 0; gx < gw; gx++) {
      final x0 = (gx * xRatio).floor();
      final x1 = math.min(w, ((gx + 1) * xRatio).ceil());
      var maxV = 0;
      final stepY = math.max(1, (y1 - y0) ~/ 4);
      final stepX = math.max(1, (x1 - x0) ~/ 4);
      for (var y = y0; y < y1; y += stepY) {
        final row = y * w;
        for (var x = x0; x < x1; x += stepX) {
          final v = luma[row + x];
          if (v > maxV) maxV = v;
        }
      }
      grid[gy * gw + gx] = maxV.toDouble();
    }
  }

  // Dilate by radius 2
  const dilR = 2;
  final dilH = Float32List(gw * gh);
  for (var y = 0; y < gh; y++) {
    final row = y * gw;
    for (var x = 0; x < gw; x++) {
      var m = 0.0;
      final x0 = math.max(0, x - dilR);
      final x1 = math.min(gw - 1, x + dilR);
      for (var i = x0; i <= x1; i++) {
        final v = grid[row + i];
        if (v > m) m = v;
      }
      dilH[row + x] = m;
    }
  }
  final dilated = Float32List(gw * gh);
  for (var y = 0; y < gh; y++) {
    final y0 = math.max(0, y - dilR);
    final y1 = math.min(gh - 1, y + dilR);
    for (var x = 0; x < gw; x++) {
      var m = 0.0;
      for (var j = y0; j <= y1; j++) {
        final v = dilH[j * gw + x];
        if (v > m) m = v;
      }
      dilated[y * gw + x] = m;
    }
  }

  // Box blur by radius 3
  const blurR = 3;
  final blurH = Float32List(gw * gh);
  for (var y = 0; y < gh; y++) {
    final row = y * gw;
    for (var x = 0; x < gw; x++) {
      final x0 = math.max(0, x - blurR);
      final x1 = math.min(gw - 1, x + blurR);
      var sum = 0.0;
      for (var i = x0; i <= x1; i++) {
        sum += dilated[row + i];
      }
      blurH[row + x] = sum / (x1 - x0 + 1);
    }
  }
  final bgField = Float32List(gw * gh);
  for (var y = 0; y < gh; y++) {
    final y0 = math.max(0, y - blurR);
    final y1 = math.min(gh - 1, y + blurR);
    final count = y1 - y0 + 1;
    for (var x = 0; x < gw; x++) {
      var sum = 0.0;
      for (var j = y0; j <= y1; j++) {
        sum += blurH[j * gw + x];
      }
      bgField[y * gw + x] = sum / count;
    }
  }

  final out = Uint8List(w * h);
  final sx = (gw - 1) / math.max(1, w - 1);
  final sy = (gh - 1) / math.max(1, h - 1);
  for (var y = 0; y < h; y++) {
    final fy = y * sy;
    final y0 = fy.floor().clamp(0, gh - 2);
    final ty = fy - y0;
    final r0 = y0 * gw;
    final r1 = (y0 + 1) * gw;
    final outRow = y * w;
    for (var x = 0; x < w; x++) {
      final fx = x * sx;
      final x0 = fx.floor().clamp(0, gw - 2);
      final tx = fx - x0;
      final top = bgField[r0 + x0] + tx * (bgField[r0 + x0 + 1] - bgField[r0 + x0]);
      final bot = bgField[r1 + x0] + tx * (bgField[r1 + x0 + 1] - bgField[r1 + x0]);
      final bg = math.max(32.0, top + ty * (bot - top));
      out[outRow + x] = ((255.0 * luma[outRow + x]) / bg).round().clamp(0, 255);
    }
  }
  return out;
}

Analysis measure(Raster raster) {
  final w = raster.width;
  final h = raster.height;
  final s = samplePaper(raster);
  final luma = s.luma;
  final color = s.color;
  final grain = s.grain;
  final digital = s.digital;

  Analysis untouched() => Analysis(
        angle: 0,
        shift: 0,
        unrotatedShift: 0,
        review: true,
        paper: color,
        stock: null,
        aspect: w / h,
      );

  if (w < 150 || h < 150) return untouched();
  final white = light(color[0], color[1], color[2]);
  final sheet = findSheet(
    raster,
    luma,
    white,
    digital && (white > 240 || grain < 0.18),
  );
  if (sheet != null) {
    final captured = Analysis(
      angle: sheet.angle,
      shift: 0,
      unrotatedShift: 0,
      review: false,
      paper: color,
      stock: null,
      print: sheet.box,
      box: sheet.box,
      capture: sheet.capture,
      corners: sheet.corners,
      aspect: w / h,
    );
    final corrected = project(
      raster,
      captured,
      Geometry(
        width: w,
        height: h,
        dx: 0,
        dy: 0,
        sx: 1,
        sy: 1,
        angle: sheet.angle * radians,
      ),
    );
    final stock = photographedPaper(corrected, sheet.box);
    if (stock != null) {
      return Analysis(
        angle: captured.angle,
        shift: captured.shift,
        unrotatedShift: captured.unrotatedShift,
        review: false,
        paper: stock.color,
        stock: stock,
        ink: inkProfile(corrected, stock.color, sheet.box),
        print: sheet.box,
        box: sheet.box,
        capture: sheet.capture,
        corners: sheet.corners,
        aspect: w / h,
      );
    }
  }

  Analysis levelOnly() {
    final normLuma = normalizeIlluminationLuma(luma, w, h);
    final region = Bounds(left: 0.05, right: 0.95, top: 0.05, bottom: 0.95);
    final horizontal = _axis(normLuma, w, h, false, region);
    final vertical = _axis(normLuma, w, h, true, region);
    final likelySideways = vertical != null &&
        vertical.confidence > 1.72 &&
        vertical.distinct > 1.14 &&
        (horizontal == null ||
            vertical.confidence > horizontal.confidence * 1.55);
    final angleInfo = _angleOf(
      normLuma,
      w,
      h,
      Bounds(left: 0, right: 1, top: 0, bottom: 1),
    );
    final detectedAngle = angleInfo.angle;
    final sideways = likelySideways || angleInfo.likelySideways;
    final fallbackInk = inkProfile(
      raster,
      color,
      Bounds(left: 0.06, top: 0.06, right: 0.94, bottom: 0.94),
    );
    return Analysis(
      angle: detectedAngle,
      shift: 0,
      unrotatedShift: 0,
      review: detectedAngle == 0 || sideways,
      paper: color,
      stock: null,
      ink: fallbackInk,
      likelySideways: sideways,
      aspect: w / h,
    );
  }

  if (digital && grain < 0.06 && w > h) {
    final leveled = levelOnly();
    if (leveled.angle == 0 && !leveled.likelySideways) return leveled;
  }

  final stock = describePaper(raster, luma, color, grain);
  if (stock == null) return levelOnly();
  final found = _findInk(raster, luma, stock);
  final ink = found.ink;
  final lightness = found.lightness;
  final amount = _components(ink, w, h, stock);
  final frame = stock.frame;
  final hasFrame =
      frame.top > 0 || frame.left > 0 || frame.right < 1 || frame.bottom < 1;
  if (amount < w * h * 0.00028) {
    return Analysis(
      angle: 0,
      shift: 0,
      unrotatedShift: 0,
      review: true,
      paper: color,
      stock: hasFrame ? stock : null,
      ink: inkProfile(raster, stock.color, frame),
      aspect: w / h,
    );
  }

  final angleInfo = _angleOf(lightness, w, h, frame);
  var angle = angleInfo.angle;
  final likelySideways = angleInfo.likelySideways;
  final lim = _limits(ink, lightness, w, h, angle, amount);
  var print = lim.print;
  var box = lim.box;
  var ruled = lim.ruled;
  var corners = lim.corners;
  var shift = lim.shift;
  final unrotatedShift = lim.unrotatedShift;
  final clipped = lim.clipped;

  if (corners == null && !clipped) {
    final detected = detectPlate(lightness, w, h, print, stock);
    if (detected != null) {
      angle = detected.angle;
      box = detected.box;
      corners = detected.corners;
      ruled = true;
      shift = round2((1 - box.left - box.right) * 50);
    }
  }
  _protectMargins(luma, w, h, stock, print);
  if (corners != null) {
    final sinA = math.sin(angle * radians);
    final cosA = math.cos(angle * radians);
    for (final point in corners) {
      final x = 0.5 + (point.x - 0.5) * cosA + ((point.y - 0.5) * sinA * h) / w;
      final y = 0.5 + (point.y - 0.5) * cosA - ((point.x - 0.5) * sinA * w) / h;
      print.left = math.min(print.left, x);
      print.right = math.max(print.right, x);
      print.top = math.min(print.top, y);
      print.bottom = math.max(print.bottom, y);
    }
  }
  final span = print.right - print.left;
  final origin = (1 - frame.left - frame.right) * 50;
  if (span > 0.983 &&
      frame.top == 0 &&
      frame.left == 0 &&
      frame.right == 1 &&
      frame.bottom == 1) {
    return levelOnly();
  }
  if (span > 0.983 ||
      span < 0.13 ||
      (shift - origin).abs() > 15 ||
      (unrotatedShift - origin).abs() > 15) {
    return Analysis(
      angle: clipped ? 0 : angle,
      shift: 0,
      unrotatedShift: 0,
      review: true,
      paper: stock.color,
      stock: hasFrame ? stock : null,
      ink: inkProfile(raster, stock.color, frame),
      likelySideways: likelySideways,
      aspect: w / h,
    );
  }
  return Analysis(
    angle: clipped ? 0 : angle,
    shift: clipped ? unrotatedShift : shift,
    unrotatedShift: unrotatedShift,
    review: clipped ||
        likelySideways ||
        (shift - origin).abs() > 12 ||
        angle.abs() > 3 ||
        print.left < 0.006 ||
        print.right > 0.994,
    paper: stock.color,
    stock: stock,
    ink: inkProfile(raster, stock.color, frame),
    print: print,
    box: box,
    ruled: ruled,
    corners: clipped ? null : corners,
    likelySideways: likelySideways,
    aspect: w / h,
  );
}

/// Lightweight analysis for phone modes (`Color`, `B&W`, `Gray`).
/// Measures only paper color, illumination-normalized skew angle, and sideways
/// detection — skipping expensive archival sheet/plate/stock estimation.
Analysis measurePhone(Raster raster, {bool sidewaysOnly = false}) {
  final w = raster.width;
  final h = raster.height;
  final s = samplePaper(raster);
  if (w < 150 || h < 150) {
    return Analysis(
      angle: 0,
      shift: 0,
      unrotatedShift: 0,
      review: false,
      paper: s.color,
      stock: null,
      aspect: w / math.max(1, h),
    );
  }
  final normLuma = normalizeIlluminationLuma(s.luma, w, h);
  final angleInfo = _angleOf(
    normLuma,
    w,
    h,
    Bounds(left: 0, right: 1, top: 0, bottom: 1),
  );
  return Analysis(
    angle: sidewaysOnly ? 0.0 : angleInfo.angle,
    shift: 0,
    unrotatedShift: 0,
    review: angleInfo.likelySideways,
    paper: s.color,
    stock: null,
    likelySideways: angleInfo.likelySideways,
    aspect: w / h,
  );
}
