import 'dart:math' as math;
import 'dart:typed_data';

import 'types.dart';

class _Profile {
  final Uint8List gray;
  final Int16List tint;

  const _Profile(this.gray, this.tint);
}

_Profile _profile(
    Raster raster, Uint8List luma, bool vertical, double from, double to) {
  final width = raster.width;
  final height = raster.height;
  final data = raster.data;
  final length = vertical ? height : width;
  final gray = Uint8List(length);
  final tint = Int16List(length);
  final lightBuf = Uint8List(48);
  final warmBuf = Int16List(48);
  final samples = Uint32List(48);
  for (var j = 0; j < samples.length; j++) {
    final at = from + ((to - from) * (j + 0.5)) / samples.length;
    samples[j] =
        vertical ? (at * width).floor() : (at * height).floor() * width;
  }
  for (var i = 0; i < length; i++) {
    final start = vertical ? i * width : i;
    for (var j = 0; j < samples.length; j++) {
      final k = start + samples[j];
      lightBuf[j] = luma[k];
      warmBuf[j] = data[4 * k] - data[4 * k + 2];
    }
    lightBuf.sort();
    warmBuf.sort();
    gray[i] = lightBuf[36];
    tint[i] = warmBuf[24];
  }
  return _Profile(gray, tint);
}

double? _cover(_Profile p, bool reverse, double white) {
  final gray = p.gray;
  final tint = p.tint;
  final n = gray.length;
  int at(int i) => reverse ? n - 1 - i : i;
  final run = math.max(3, (n * 0.006).round());
  final black = gray[at(run * 3)] < white * 0.48;
  final minCover = math.max(3, (run * 0.6).round());
  var trough = 0;
  var paperBy = -1;
  var darkest = 255;
  var clear = 0;
  final limit = n * 0.485;
  for (var i = 0; i < limit; i++) {
    final g = gray[at(i)];
    if (g < white * 0.54) {
      if (trough == 0) darkest = 255;
      darkest = math.min(darkest, g);
      if (++trough >= minCover) {
        paperBy = i + run * (darkest < white * 0.4 ? 18 : 8);
      }
      clear = 0;
    } else {
      trough = 0;
      if (i > paperBy) continue;
      if (g > white * 0.875) {
        clear++;
      } else {
        clear = 0;
      }
      if (clear >= run) {
        if (i < n * 0.135) return null;
        final change = tint[at(i + 3 * run)] - tint[at(3 * run)];
        if (black || change.abs() > 15) return i / n;
        return null;
      }
    }
  }
  return null;
}

double _seam(_Profile p, bool reverse, double white) {
  final gray = p.gray;
  final n = gray.length;
  int v(int d) => gray[reverse ? n - 1 - d : d];
  final radius = math.max(2, (n * 0.002).round());
  var darkest = white * 0.89;
  var fold = 0;
  final limit = n * 0.12;
  for (var d = radius; d < limit; d++) {
    final low = (v(d - radius) + v(d) * 2 + v(d + radius)) / 4;
    if (low < darkest && v(d + radius * 7) > low + 8) {
      darkest = low;
      fold = d;
    }
  }
  if (fold == 0) return 0;
  var end = fold + radius;
  while (end < fold + 0.035 * n && v(end) < white * 0.87) {
    end++;
  }
  return (end + radius) / n;
}

double _endOfBed(_Profile p, bool reverse, double white, int warmth) {
  final gray = p.gray;
  final tint = p.tint;
  final n = gray.length;
  int at(int d) => reverse ? n - 1 - d : d;
  final gap = math.max(3, (n * 0.009).round());
  var cut = 0;
  var best = 0.0;
  final limit = n * 0.38;
  for (var d = gap; d < limit; d++) {
    final past = at(d - gap);
    final next = at(d + gap);
    if (gray[next] < white * 0.78 || gray[at(d + gap * 2)] < white * 0.77) {
      continue;
    }
    final color = tint[next] - tint[past];
    final bright = gray[next] - gray[past];
    final score = math.min(55, bright) +
        math.min(65, color * 2) -
        (tint[next] - warmth).abs() * 2;
    if (score > best && (bright > 36 || color > 15)) {
      best = score.toDouble();
      cut = d + gap;
    }
  }
  return cut / n;
}

Bounds surround(Raster raster, Uint8List luma, double white, Bounds fallback) {
  final framed = fallback.top > 0 && fallback.bottom < 1;
  final across = _profile(raster, luma, false, 0.36, 0.675);
  if (!framed) {
    final l = _cover(across, false, white);
    final r = _cover(across, true, white);
    if (l != null || r != null) {
      final left = l ?? _seam(across, false, white);
      final right = 1 - (r ?? _seam(across, true, white));
      final w = right - left;
      if (w > 0.38) {
        final down = _profile(raster, luma, true, left + 0.18 * w, right - 0.18 * w);
        final warmIdx = (raster.width * (l != null ? left + 0.035 : right - 0.035))
            .round()
            .clamp(0, across.tint.length - 1);
        final warm = across.tint[warmIdx];
        final top = _endOfBed(down, false, white, warm);
        final bottom = 1 - _endOfBed(down, true, white, warm);
        if (top > 0 && bottom < 1 && bottom - top > 0.39) {
          return Bounds(left: left, top: top, right: right, bottom: bottom);
        }
      }
    }
  } else {
    final left = fallback.left < 0.05
        ? math.max(fallback.left, _seam(across, false, white))
        : fallback.left;
    final right = fallback.right > 0.95
        ? math.min(fallback.right, 1 - _seam(across, true, white))
        : fallback.right;
    return fallback.copyWith(left: left, right: right);
  }
  return fallback;
}
