import 'dart:math' as math;
import 'dart:typed_data';

import 'types.dart';

double clamp01(double x) => x < 0 ? 0 : (x > 1 ? 1 : x);

double light(num r, num g, num b) => (r * 3 + g * 6 + b) / 10;

/// Characterize the front ink separately from the light substrate. On warm
/// stock, impressions showing through the sheet are often cool, low-density
/// marks. A high proportion of real pigments vetoes that interpretation.
Ink inkProfile(Raster raster, RGB paper, Bounds frame) {
  final w = raster.width;
  final h = raster.height;
  final data = raster.data;
  final red = paper[0];
  final green = paper[1];
  final blue = paper[2];
  final white = math.max(1.0, light(red, green, blue));
  final dark = Uint32List(256);
  var samples = 0;
  var ink = 0;
  var ghost = 0;
  var color = 0;
  final padX = (frame.right - frame.left) * 0.16;
  final padY = (frame.bottom - frame.top) * 0.2;
  final yEnd = (frame.bottom - padY) * h;
  final xEnd = (frame.right - padX) * w;
  for (var y = ((frame.top + padY) * h).ceil(); y < yEnd; y += 3) {
    for (var x = ((frame.left + padX) * w).ceil(); x < xEnd; x += 3) {
      final p = (y * w + x) * 4;
      final r = data[p];
      final g = data[p + 1];
      final b = data[p + 2];
      final v = light(r, g, b);
      final rel = v / white;
      if (rel < 0.81) {
        dark[v.round().clamp(0, 255)]++;
        ink++;
      }
      final cool = (red - blue) * rel - (r - b);
      if (rel > 0.73 && rel < 0.965 && cool > 10 && b > blue - 10) ghost++;
      if ((r - g - (red - green) * rel).abs() > 34 ||
          (g - b - (green - blue) * rel).abs() > 34) {
        color++;
      }
      samples++;
    }
  }
  var black = 0;
  var rank = ink * 0.085;
  while (black < 255 && (rank -= dark[black]) > 0) {
    black++;
  }
  final total = samples == 0 ? 1 : samples;
  final pigment = clamp01((color / total - 0.003) / 0.025);
  final bleed = clamp01((ghost / total - 0.004) / 0.021) *
      clamp01((red - blue - 10) / 16) *
      clamp01((ink / total - 0.007) / 0.032) *
      clamp01((0.51 - black / white) / 0.22) *
      (1 - pigment);
  return Ink(
    black: math.min(white * 0.57, black.toDouble()),
    bleed: bleed,
    pigment: pigment,
  );
}

void finishScan(Raster raster, RGB paper, Ink? ink, Tone options) {
  final w = raster.width;
  final h = raster.height;
  final data = raster.data;
  final red = paper[0];
  final green = paper[1];
  final blue = paper[2];
  final white = math.max(1.0, light(red, green, blue));
  final strength = clamp01(options.contrast / 100);
  final sharpness = ink != null ? clamp01(options.sharpen / 100) : 0.0;
  final bleed = options.showThrough && ink != null ? ink.bleed : 0.0;

  final brightest = math.max(red, math.max(green, blue));
  final cast = ink != null
      ? brightest - math.min(red, math.min(green, blue))
      : math.min(red, green) - blue;
  final neutral = clamp01(options.deyellow / 100) * clamp01(cast / 5);
  if (strength == 0 && neutral == 0 && bleed == 0 && sharpness == 0) return;

  final floor = (ink?.black ?? 0) * 0.79;
  final gain = Float32List(256);
  final lift = Float32List(256);
  final balance = Float32List(256);
  for (var v = 0; v < 256; v++) {
    final x = clamp01((v - floor) / math.max(1.0, white - floor));
    final s = clamp01((x - 0.085) / 0.86);
    final t = s * s * (3 - 2 * s);
    final target = white * (0.16 * x + 0.84 * t);
    final delta = strength * (target - math.min(v.toDouble(), white));
    gain[v] = 1 + math.min(0.0, delta) / math.max(1, v);
    lift[v] = math.max(0.0, delta) + strength * t * (255 - brightest) * 0.92;
    final rel = clamp01(v / white);
    balance[v] = neutral * rel * clamp01((rel - 0.07) / 0.38);
  }

  final addR = brightest - red;
  final addG = brightest - green;
  final addB = brightest - blue;
  final radius = math.max(1, (math.max(w, h) / 1550).round());
  final luma =
      sharpness > 0 && math.max(w, h) > 500 ? Uint8List(w * h) : null;
  if (luma != null) {
    for (var i = 0; i < luma.length; i++) {
      final idx = i * 4;
      luma[i] = light(data[idx], data[idx + 1], data[idx + 2]).round();
    }
  }
  final dy = radius * w;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = y * w + x;
      final i = 4 * p;
      var r = data[i].toDouble();
      var g = data[i + 1].toDouble();
      var b = data[i + 2].toDouble();
      var v = luma != null ? luma[p] : light(r, g, b).round();
      final rel = v / white;
      final diff = math.max(
        (r - g - (red - green) * rel).abs(),
        (g - b - (green - blue) * rel).abs(),
      );
      if (bleed > 0 && rel > 0.69 && rel < 1) {
        final cool = (red - blue) * rel - (r - b);
        final mix = bleed *
            clamp01((cool - 4) / 10) *
            clamp01((b - blue + 16) / 11) *
            clamp01((rel - 0.69) / 0.12) *
            clamp01((1 - rel) * 27) *
            clamp01((46 - diff) / 16);
        if (mix > 0) {
          r += (red - r) * mix;
          g += (green - g) * mix;
          b += (blue - b) * mix;
          v = light(r, g, b).round();
        }
      }
      final vc = v.clamp(0, 255);
      final chroma = clamp01((diff - 14) / 36);
      final neutralize = balance[vc] * (1 - chroma);
      final k = gain[vc] + (1 - gain[vc]) * chroma * 0.74;
      var offset = lift[vc] * (1 - 0.86 * chroma);
      if (luma != null &&
          rel < 0.985 &&
          x >= radius &&
          x < w - radius &&
          y >= radius &&
          y < h - radius) {
        final nearby = 2 *
                (luma[p - radius] +
                    luma[p + radius] +
                    luma[p - dy] +
                    luma[p + dy]) +
            luma[p - dy - radius] +
            luma[p - dy + radius] +
            luma[p + dy - radius] +
            luma[p + dy + radius];
        final detail = (12 * luma[p] - nearby) / 16;
        final edge =
            clamp01((detail.abs() - 3.5) / 9) * clamp01((1 - rel) * 6);
        offset += math.max(-52.0, math.min(27.0, detail)) *
            edge *
            sharpness *
            1.42 *
            (1 - 0.7 * chroma);
      }
      data[i] = ((r + neutralize * addR) * k + offset).round();
      data[i + 1] = ((g + neutralize * addG) * k + offset).round();
      data[i + 2] = ((b + neutralize * addB) * k + offset).round();
    }
  }
}
