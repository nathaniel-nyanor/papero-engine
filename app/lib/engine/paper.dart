import 'dart:math' as math;
import 'dart:typed_data';

import 'surround.dart';
import 'tone.dart';
import 'types.dart';

const double foldWidth = 0.22;
const int _across = 36;
const int _down = 48;
const int _columns = 192;
const int _rows = 72;

class SampleResult {
  final Uint8List luma;
  final RGB color;
  final double grain;
  final bool digital;

  const SampleResult({
    required this.luma,
    required this.color,
    required this.grain,
    required this.digital,
  });
}

int _quantile(Uint32List hist, double rank) {
  var i = 0;
  var rem = rank;
  while (i < 255 && (rem -= hist[i]) > 0) {
    i++;
  }
  return i;
}

Bounds? _rim(Uint8List luma, int w, int h) {
  double side(bool vertical, bool reverse) {
    final depth = vertical ? w : h;
    final span = vertical ? h : w;
    const lines = 72;
    final tones = Uint8List(lines);
    var dark = false;
    var bright = false;
    final limit = depth * 0.055;
    for (var d = 0; d < limit; d++) {
      final pos = reverse ? depth - 1 - d : d;
      for (var i = 0; i < lines; i++) {
        final t = (span * (0.06 + (0.88 * (i + 0.5)) / lines)).floor();
        tones[i] = luma[vertical ? t * w + pos : pos * w + t];
      }
      tones.sort();
      if (d == 0) {
        dark = tones[66] < 58;
        bright = tones[4] == 255;
        if (!dark && !bright) return 0;
      }
      if ((dark && tones[2] < 135) || (bright && tones[4] >= 254)) continue;
      if (d == 0 || (bright && (d < 2 || tones[46] > 250))) return 0;
      return (d + (dark ? 1.4 : 0.8)) / depth;
    }
    return 0;
  }

  final left = side(true, false);
  final right = 1 - side(true, true);
  final top = side(false, false);
  final bottom = 1 - side(false, true);
  if (left != 0 || right < 1 || top != 0 || bottom < 1) {
    return Bounds(left: left, top: top, right: right, bottom: bottom);
  }
  return null;
}

SampleResult samplePaper(Raster raster, [Bounds? bounds]) {
  final w = raster.width;
  final h = raster.height;
  final data = raster.data;
  final luma = Uint8List(w * h);
  final hist = Uint32List(256);

  final dx = bounds != null ? bounds.right - bounds.left : 1.0;
  final dy = bounds != null ? bounds.bottom - bounds.top : 1.0;
  final left = w * ((bounds?.left ?? 0) + dx * 0.1);
  final right = w * ((bounds?.right ?? 1) - dx * 0.1);
  final top = h * ((bounds?.top ?? 0) + dy * 0.15);
  final bottom = h * ((bounds?.bottom ?? 1) - dy * 0.15);
  var count = 0;

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = y * w + x;
      final i = p * 4;
      final value = light(data[i], data[i + 1], data[i + 2]).round();
      luma[p] = value;
      if (x > left && x < right && y > top && y < bottom) {
        hist[value]++;
        count++;
      }
    }
  }

  final peak = _quantile(hist, count * 0.78);
  final color = <int>[0, 0, 0];
  var n = 0;
  var variation = 0;
  var white = 0;
  var solid = 0;
  final yStart = math.max(1, top.ceil());
  final xStart = math.max(1, left.ceil());
  final yEnd = math.min(h - 1, bottom.ceil());
  final xEnd = math.min(w - 1, right.ceil());
  for (var y = yStart; y < yEnd; y += 2) {
    for (var x = xStart; x < xEnd; x += 2) {
      final p = y * w + x;
      final lp = luma[p];
      if (lp == luma[p - 1] &&
          lp == luma[p - w] &&
          lp == luma[p + w] &&
          lp == luma[p + 1]) {
        solid++;
      }
      if ((lp - peak).abs() > 5) continue;
      final i = p * 4;
      color[0] += data[i];
      color[1] += data[i + 1];
      color[2] += data[i + 2];
      if (data[i] == 255 && data[i + 1] == 255 && data[i + 2] == 255) white++;
      variation += math.min(6, (lp - luma[p - 1]).abs());
      n++;
    }
  }
  for (var c = 0; c < 3; c++) {
    color[c] = n > 0 ? (color[c] / n).round() : peak;
  }
  final grain = math.min(3.4, (variation / math.max(1, n)) * 1.25);
  final digital = solid > count * 0.132 ||
      (white > n * 0.84 && white > count * 0.055) ||
      (grain < 0.16 && n > count * 0.025);
  return SampleResult(luma: luma, color: color, grain: grain, digital: digital);
}

class _LeafProbe {
  final bool matte;
  final double inset;

  const _LeafProbe({required this.matte, required this.inset});
}

Bounds _leaf(Uint8List luma, int w, int h, double white) {
  _LeafProbe probe(bool horizontal, bool reverse) {
    final depth = horizontal ? h : w;
    final span = horizontal ? w : h;
    final samples = Uint8List(80);
    var start = 0;
    var surface = 0;
    var border = 0;
    var lastShadow = 0;
    var gap = 0;
    var transition = 0;
    var previous = 0;
    final spanStart = (depth * 0.003).ceil();
    final run = math.max(3, (depth * 0.005).round());
    final limit = depth * 0.26;
    for (var d = 0; d < limit; d++) {
      final p = reverse ? depth - 1 - d : d;
      for (var i = 0; i < samples.length; i++) {
        final q = (span * (0.21 + (0.58 * i) / samples.length)).floor();
        samples[i] = luma[horizontal ? p * w + q : q * w + p];
      }
      samples.sort();
      final dark = samples[8];
      final mid = samples[40];
      final bright = samples[71];
      if (d >= spanStart &&
          d < spanStart + run &&
          mid < white * 0.88 &&
          (bright < 0.45 * white || bright - dark < 22)) {
        border++;
      }
      if (d < depth * 0.072 && bright < white * 0.885) lastShadow = d + 1;
      if (previous != 0 &&
          mid - previous > white * 0.058 &&
          bright - dark < 60 &&
          mid > white * 0.77 &&
          d < depth * 0.1) {
        transition = d;
      }
      previous = mid;
      if (dark > white * 0.855 &&
          mid > white * 0.896 &&
          bright > white * 0.9) {
        if (surface == 0) start = d;
        surface++;
      } else {
        surface = 0;
      }
      if (surface >= run && (gap == 0 || start <= lastShadow + 2 * run)) {
        gap = start + (run * 0.55).round();
        if (d > depth * 0.072) break;
      }
      if (gap != 0 && d > depth * 0.075) break;
    }
    if (transition != 0 &&
        (gap == 0 || (gap > depth * 0.18 && gap - transition > depth * 0.046))) {
      gap = transition + (run * 0.55).round();
    }
    if (gap == 0 &&
        lastShadow > depth * 0.012 &&
        lastShadow < depth * 0.06 &&
        border >= run * 0.72) {
      gap = lastShadow;
    }
    return _LeafProbe(
      matte: border >= run * 0.72 && gap > depth * 0.008,
      inset: gap / depth,
    );
  }

  final top = probe(true, false);
  final bottom = probe(true, true);
  final left = probe(false, false);
  final right = probe(false, true);
  final framed = (top.matte && bottom.matte) || (left.matte && right.matte);
  double cut(_LeafProbe edge) =>
      framed && (edge.matte || edge.inset < 0.093) ? edge.inset : 0;
  return Bounds(
    left: cut(left),
    top: cut(top),
    right: 1 - cut(right),
    bottom: 1 - cut(bottom),
  );
}

bool _hasPaper(Raster raster, Bounds frame, RGB color) {
  final w = raster.width;
  final h = raster.height;
  final data = raster.data;
  var matches = 0;
  var total = 0;
  var filled = 0;
  for (var y = 0; y < 40; y++) {
    for (var x = 0; x < 40; x++) {
      final row = ((frame.top + ((frame.bottom - frame.top) * (y + 0.5)) / 40) *
              h)
          .floor()
          .clamp(0, h - 1);
      final col = ((frame.left + ((frame.right - frame.left) * (x + 0.5)) / 40) *
              w)
          .floor()
          .clamp(0, w - 1);
      final p = 4 * (row * w + col);
      final dist = (data[p] - color[0]).abs() +
          (data[p + 1] - color[1]).abs() +
          (data[p + 2] - color[2]).abs();
      if (dist < 54) filled++;
      if ((y < 2 || y > 37) && x >= 6 && x <= 33) {
        if (dist < 90) matches++;
        total++;
      }
    }
  }
  return matches >= 0.59 * total && filled > 0.28 * 1600;
}

Uint8List _illumination(
    Raster raster, Uint8List luma, RGB color, Bounds frame) {
  final w = raster.width;
  final h = raster.height;
  final data = raster.data;
  final field = Float32List(_across * _down * 3);
  final weights = Float32List(_across * _down);
  final hist = Uint32List(256);
  final white = light(color[0], color[1], color[2]);

  for (var y = 0; y < _down; y++) {
    final start = math.max(
        (((y - 0.6) * h) / (_down - 1)).round(), (frame.top * h).ceil());
    final end = math.min(
        (((y + 0.6) * h) / (_down - 1)).round(), (frame.bottom * h).floor());
    for (var x = 0; x < _across; x++) {
      final left = math.max(
          (((x - 0.6) * w) / (_across - 1)).round(), (frame.left * w).ceil());
      final right = math.min(
          (((x + 0.6) * w) / (_across - 1)).round(), (frame.right * w).floor());
      if (end <= start || right <= left) continue;
      final k = y * _across + x;
      hist.fillRange(0, 256, 0);
      var total = 0;
      for (var row = start; row < end; row += 2) {
        for (var col = left; col < right; col += 2) {
          hist[luma[row * w + col]]++;
          total++;
        }
      }
      if (total == 0) continue;
      final ref = _quantile(hist, total * 0.77);
      if (ref < white * 0.78 || ref > white + 23) continue;
      var n = 0;
      var r = 0.0;
      var g = 0.0;
      var b = 0.0;
      for (var row = start; row < end; row += 2) {
        for (var col = left; col < right; col += 2) {
          final p = row * w + col;
          if ((luma[p] - ref).abs() > 6) continue;
          final i = 4 * p;
          r += data[i];
          g += data[i + 1];
          b += data[i + 2];
          n++;
        }
      }
      if (n < math.max(3, total * 0.17)) continue;
      r /= n;
      g /= n;
      b /= n;
      final tint =
          (r - g - ((color[0] - color[1]) * ref) / white).abs() +
              (g - b - ((color[1] - color[2]) * ref) / white).abs();
      if (tint > 22) continue;
      weights[k] = clamp01(n / (0.52 * total));
      field[k * 3] = r;
      field[k * 3 + 1] = g;
      field[k * 3 + 2] = b;
    }
  }

  final out = Uint8List(field.length);
  for (var y = 0; y < _down; y++) {
    for (var x = 0; x < _across; x++) {
      var r = 0.0;
      var g = 0.0;
      var b = 0.0;
      var sum = 0.0;
      final jStart = math.max(0, y - 4);
      final jEnd = math.min(_down - 1, y + 4);
      final iStart = math.max(0, x - 4);
      final iEnd = math.min(_across - 1, x + 4);
      for (var j = jStart; j <= jEnd; j++) {
        for (var i = iStart; i <= iEnd; i++) {
          final k = j * _across + i;
          final dx = x - i;
          final dy = y - j;
          final d = dx * dx + dy * dy;
          final t = weights[k] / ((1 + d) * (1 + d));
          r += t * field[k * 3];
          g += t * field[k * 3 + 1];
          b += t * field[k * 3 + 2];
          sum += t;
        }
      }
      final at = 3 * (y * _across + x);
      const base = 0.04;
      out[at] = ((r + base * color[0]) / (sum + base)).round();
      out[at + 1] = ((g + base * color[1]) / (sum + base)).round();
      out[at + 2] = ((b + base * color[2]) / (sum + base)).round();
    }
  }
  return out;
}

Uint8List? _binding(Uint8List luma, int w, int h, double white, bool right,
    [double inset = 0]) {
  int at(int d) => right ? w - d - 1 : d;
  final pitch = (w * foldWidth) / (_columns - 1);
  final curves = Uint8List(_columns * _rows);
  final valleys = Int16List(_rows)..fillRange(0, _rows, -1);
  var shaded = 0;
  var valleysFound = 0;

  for (var j = 0; j < _rows; j++) {
    final y = ((j * h) / (_rows - 1)).round();
    final from = math.max(1, y - (h * 0.018).ceil());
    final to = math.min(h - 1, y + (h * 0.018).ceil());
    final rowOff = j * _columns;
    for (var d = 0; d < _columns; d++) {
      final x = at((d * pitch).round()).clamp(0, w - 1);
      var peak = 0;
      for (var p = from * w + x; p < to * w; p += w) {
        peak = math.max(peak, luma[p - w] + 2 * luma[p] + luma[p + w]);
      }
      curves[rowOff + d] = (peak / 4).round();
    }
    final first = ((inset * (_columns - 1)) / foldWidth).floor().clamp(0, _columns - 7);
    final dim =
        curves[rowOff + first + 2] < white * 0.88 &&
        curves[rowOff + first + 6] < white * 0.9;
    if (dim) shaded++;
    var valley = -1;
    var low = white * 0.865;
    final iLimit = _columns * 0.58;
    for (var i = first; i < iLimit; i++) {
      final v = (curves[rowOff + math.max(0, i - 3)] +
              curves[rowOff + math.max(0, i - 1)] +
              curves[rowOff + i] +
              curves[rowOff + i + 1] +
              curves[rowOff + i + 3]) /
          5;
      if (v < low &&
          curves[rowOff + i + 6] < white * 0.94 &&
          (i < first + 5 || curves[rowOff + i - 5] < white * 0.945)) {
        low = v;
        valley = i;
      }
      if (valley >= 0 && (v > low + white * 0.16 || v > white * 0.89)) break;
    }
    if (valley >= 0 &&
        (dim || low < white * 0.84) &&
        curves[rowOff + valley + 60] > low + white * 0.105) {
      valleys[j] = valley;
      valleysFound++;
    }
  }
  if (shaded < _rows * 0.48 && valleysFound < _rows * 0.45) return null;

  final map = Uint8List(_columns * _rows);
  final reliable = valleysFound >= _rows * 0.42;
  final good = valleys.where((d) => d >= 0).toList()..sort();
  final center = good.isEmpty ? 0 : good[good.length ~/ 2];

  for (var j = 0; j < _rows; j++) {
    final rowOff = j * _columns;
    final nearby = <int>[];
    for (var k = math.max(0, j - 4); k < math.min(_rows, j + 5); k++) {
      if (valleys[k] >= 0) nearby.add(valleys[k]);
    }
    nearby.sort();
    var median = nearby.isEmpty ? center : nearby[nearby.length ~/ 2];
    if (nearby.isEmpty) {
      for (var gap = 5; gap < _rows; gap++) {
        final prev = j - gap >= 0 ? valleys[j - gap] : -1;
        final next = j + gap < _rows ? valleys[j + gap] : -1;
        final adjacent = prev >= 0 ? prev : next;
        if (adjacent >= 0) {
          median = adjacent;
          break;
        }
      }
    }
    final observed = valleys[j];
    var trough = reliable
        ? ((observed - median).abs() < 6 && observed >= 0 ? observed : median)
        : ((inset * (_columns - 1)) / foldWidth).floor();
    trough = trough.clamp(0, _columns - 1);
    if (trough > 0 && curves[rowOff + trough] < white * 0.32) {
      trough = math.max(0, trough - 2);
    }
    var bg = 0.0;
    for (var d = trough; d < _columns; d++) {
      bg = math.max(bg - 0.3, curves[rowOff + d].toDouble());
      map[rowOff + d] = bg.round();
    }
  }

  final stable = Uint8List.fromList(map);
  final neighbors = Uint8List(7);
  for (var j = 3; j < _rows - 3; j++) {
    for (var d = 0; d < _columns; d++) {
      final k = j * _columns + d;
      for (var i = 0; i < 7; i++) {
        neighbors[i] = map[k + (i - 3) * _columns];
      }
      neighbors.sort();
      final median = neighbors[3];
      if (map[k] < median - 9 ||
          (map[k] > median + 13 && median < white * 0.46)) {
        stable[k] = median;
      }
    }
  }
  return stable;
}

Paper? photographedPaper(Raster raster, Bounds bounds) {
  final s = samplePaper(raster, bounds);
  final c = s.color;
  if (light(c[0], c[1], c[2]) < 122 ||
      math.max(c[0], math.max(c[1], c[2])) -
              math.min(c[0], math.min(c[1], c[2])) >
          94) {
    return null;
  }
  return Paper(
    color: c,
    grain: s.grain,
    frame: Bounds(left: 0, right: 1, top: 0, bottom: 1),
    folds: const [null, null],
    field: _illumination(raster, s.luma, c, bounds),
  );
}

Paper? describePaper(Raster raster, Uint8List luma, RGB color, double grain) {
  final white = light(color[0], color[1], color[2]);
  final w = raster.width;
  final h = raster.height;
  final minC = math.min(color[0], math.min(color[1], color[2]));
  final maxC = math.max(color[0], math.max(color[1], color[2]));
  if (white < 112 || minC < 65 || maxC - minC > 105) return null;
  final initial = _leaf(luma, w, h, white);
  var frame = surround(raster, luma, white, initial);
  final originalColor = color;
  var currentColor = color;
  if (frame.right - frame.left < 0.78 || frame.bottom - frame.top < 0.7) {
    final x0 = (w * frame.left).ceil();
    final x1 = (w * frame.right).floor();
    final y0 = (h * frame.top).ceil();
    final y1 = (h * frame.bottom).floor();
    final hist = Uint32List(256);
    var count = 0;
    for (var y = y0; y < y1; y += 3) {
      for (var x = x0; x < x1; x += 3) {
        hist[luma[y * w + x]]++;
        count++;
      }
    }
    if (count > 0) {
      final peak = _quantile(hist, count * 0.84);
      var rr = 0;
      var gg = 0;
      var bb = 0;
      var n = 0;
      for (var y = y0; y < y1; y += 3) {
        for (var x = x0; x < x1; x += 3) {
          final k = y * w + x;
          if ((luma[k] - peak).abs() > 4) continue;
          rr += raster.data[4 * k];
          gg += raster.data[4 * k + 1];
          bb += raster.data[4 * k + 2];
          n++;
        }
      }
      if (n > 0) {
        currentColor = [(rr / n).round(), (gg / n).round(), (bb / n).round()];
      }
    }
  }
  for (final y in [(h * 0.008).floor(), (h * 0.992).floor()]) {
    var brightColor = 0;
    for (var j = 0; j < 40; j++) {
      final p = (y * w + (((j + 0.5) * w) / 40).floor()) * 4;
      final r = raster.data[p];
      final g = raster.data[p + 1];
      final b = raster.data[p + 2];
      if (math.max(r, math.max(g, b)) - math.min(r, math.min(g, b)) > 105) {
        brightColor++;
      }
    }
    if (brightColor > 24) return null;
  }
  if (!_hasPaper(raster, frame, currentColor)) {
    if (identical(frame, initial) ||
        !_hasPaper(raster, initial, originalColor)) {
      return null;
    }
    frame = initial;
    currentColor = originalColor;
  }
  final field = _illumination(raster, luma, currentColor, frame);
  final trim = _rim(luma, w, h);
  final folds = <Uint8List?>[
    frame.left != 0 ? null : _binding(luma, w, h, white, false, trim?.left ?? 0),
    frame.right < 1
        ? null
        : _binding(luma, w, h, white, true, 1 - (trim?.right ?? 1)),
  ];
  return Paper(
    color: currentColor,
    grain: grain,
    frame: frame,
    field: field,
    folds: folds,
    rim: trim,
  );
}

double interpolateFold(Uint8List map, double x, double y) {
  final xx = (x / foldWidth) * (_columns - 1);
  final yy = y * (_rows - 1);
  final col = math.min(_columns - 2, math.max(0, xx.toInt()));
  final row = math.min(_rows - 2, math.max(0, yy.toInt()));
  final p = row * _columns + col;
  final a = map[p] + (map[p + 1] - map[p]) * (xx - col);
  final b = map[p + _columns] +
      (map[p + _columns + 1] - map[p + _columns]) * (xx - col);
  return a + (b - a) * (yy - row);
}

void paperRow(
  Uint8List field,
  double y,
  Float32List buffer, [
  double start = 0,
  double? width,
]) {
  final rowWidth = width ?? (buffer.length / 3);
  final yy = y * (_down - 1);
  final j = math.min(math.max(0, yy.toInt()), _down - 2);
  final v = yy - j;
  final step = (_across - 1) / rowWidth;
  var xx = step * (start + 0.5);
  var p = 0;
  while (p < buffer.length) {
    final col = math.min(_across - 2, math.max(0, xx.toInt()));
    final k = (j * _across + col) * 3;
    final l = k + _across * 3;
    final r = field[k] + v * (field[l] - field[k]);
    final g = field[k + 1] + v * (field[l + 1] - field[k + 1]);
    final b = field[k + 2] + v * (field[l + 2] - field[k + 2]);
    final dr = field[k + 3] + v * (field[l + 3] - field[k + 3]) - r;
    final dg = field[k + 4] + v * (field[l + 4] - field[k + 4]) - g;
    final db = field[k + 5] + v * (field[l + 5] - field[k + 5]) - b;
    do {
      buffer[p++] = r + (xx - col) * dr;
      buffer[p++] = g + (xx - col) * dg;
      buffer[p++] = b + (xx - col) * db;
      xx += step;
    } while (p < buffer.length && xx < col + 1);
  }
}
