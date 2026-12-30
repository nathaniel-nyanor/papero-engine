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

/// Fast perceptual edge-width estimator on luminance [luma].
/// Returns average transition width in pixels across ink edges (~1.5–2.0 = crisp,
/// 2.8–8.0 = camera-shake or out-of-focus blur). Runs in ~2 ms on 2M pixels.
double estimateInkBlurWidth(Uint8List luma, int w, int h) {
  var widthSum = 0.0;
  var count = 0;
  final y0 = (h * 0.10).floor();
  final y1 = (h * 0.90).floor();
  final x0 = (w * 0.10).floor();
  final x1 = (w * 0.90).floor();
  if (x1 - x0 < 24 || y1 - y0 < 24) return 1.8;

  for (var y = y0; y < y1; y += 8) {
    final row = y * w;
    for (var x = x0 + 10; x < x1 - 10; x += 3) {
      final p = row + x;
      final g1 = (luma[p + 1] - luma[p - 1]).abs();
      if (g1 < 6) continue;
      if (g1 < (luma[p] - luma[p - 2]).abs() ||
          g1 < (luma[p + 2] - luma[p]).abs()) {
        continue;
      }
      final dir = luma[p + 1] > luma[p - 1] ? 1 : -1;
      var l = x - 1;
      while (l > x - 10 && (luma[row + l + 1] - luma[row + l]) * dir >= 1) {
        l--;
      }
      var r = x + 1;
      while (r < x + 10 && (luma[row + r] - luma[row + r - 1]) * dir >= 1) {
        r++;
      }
      final amp = (luma[row + r] - luma[row + l]).abs();
      if (amp < 26) continue;
      final maxSlope = math.max(
        (luma[p + 1] - luma[p]).abs(),
        (luma[p] - luma[p - 1]).abs(),
      );
      if (maxSlope <= 0) continue;
      widthSum += amp / maxSlope;
      count++;
    }
  }
  for (var y = y0 + 10; y < y1 - 10; y += 3) {
    final row = y * w;
    for (var x = x0; x < x1; x += 8) {
      final p = row + x;
      final g1 = (luma[p + w] - luma[p - w]).abs();
      if (g1 < 6) continue;
      if (g1 < (luma[p] - luma[p - 2 * w]).abs() ||
          g1 < (luma[p + 2 * w] - luma[p]).abs()) {
        continue;
      }
      final dir = luma[p + w] > luma[p - w] ? 1 : -1;
      var u = y - 1;
      while (u > y - 10 && (luma[(u + 1) * w + x] - luma[u * w + x]) * dir >= 1) {
        u--;
      }
      var d = y + 1;
      while (d < y + 10 && (luma[d * w + x] - luma[(d - 1) * w + x]) * dir >= 1) {
        d++;
      }
      final amp = (luma[d * w + x] - luma[u * w + x]).abs();
      if (amp < 26) continue;
      final maxSlope = math.max(
        (luma[p + w] - luma[p]).abs(),
        (luma[p] - luma[p - w]).abs(),
      );
      if (maxSlope <= 0) continue;
      widthSum += amp / maxSlope;
      count++;
    }
  }
  if (count < 20) return 1.8;
  return widthSum / count;
}

void _boxBlurU8(
  Uint8List src,
  Uint16List tmp,
  Uint8List dst,
  int w,
  int h,
  int r,
) {
  final diam = 2 * r + 1;
  final mul = (1 << 16) ~/ diam;
  for (var y = 0; y < h; y++) {
    final row = y * w;
    var sum = src[row] * (r + 1);
    for (var x = 1; x <= r; x++) {
      sum += src[row + (x < w ? x : w - 1)];
    }
    for (var x = 0; x < w; x++) {
      tmp[row + x] = (sum * mul) >> 16;
      final rem = x - r;
      final add = x + r + 1;
      sum += src[row + (add < w ? add : w - 1)] -
          src[row + (rem >= 0 ? rem : 0)];
    }
  }
  for (var x = 0; x < w; x++) {
    var sum = tmp[x] * (r + 1);
    for (var y = 1; y <= r; y++) {
      sum += tmp[(y < h ? y : h - 1) * w + x];
    }
    for (var y = 0; y < h; y++) {
      dst[y * w + x] = (sum * mul) >> 16;
      final rem = y - r;
      final add = y + r + 1;
      sum += tmp[(add < h ? add : h - 1) * w + x] -
          tmp[(rem >= 0 ? rem : 0) * w + x];
    }
  }
}

void _minMaxEnvelope(
  Uint8List src,
  Uint8List tmpMin,
  Uint8List tmpMax,
  Uint8List outMin,
  Uint8List outMax,
  int w,
  int h,
  int r,
) {
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      final x0 = x - r >= 0 ? x - r : 0;
      final x1 = x + r < w ? x + r : w - 1;
      var mn = 255;
      var mx = 0;
      for (var k = x0; k <= x1; k++) {
        final v = src[row + k];
        if (v < mn) mn = v;
        if (v > mx) mx = v;
      }
      tmpMin[row + x] = mn;
      tmpMax[row + x] = mx;
    }
  }
  for (var y = 0; y < h; y++) {
    final y0 = y - r >= 0 ? y - r : 0;
    final y1 = y + r < h ? y + r : h - 1;
    final row = y * w;
    for (var x = 0; x < w; x++) {
      var mn = 255;
      var mx = 0;
      for (var k = y0; k <= y1; k++) {
        final idx = k * w + x;
        final vMin = tmpMin[idx];
        final vMax = tmpMax[idx];
        if (vMin < mn) mn = vMin;
        if (vMax > mx) mx = vMax;
      }
      outMin[row + x] = mn;
      outMax[row + x] = mx;
    }
  }
}

/// Adaptive multi-scale unsharp mask + edge-steepening shock filter tailored
/// for shaky/motion-blurred phone scans.
///
/// Returns `true` when camera-shake blur was detected and deblurring engaged.
/// Clamps brightening strictly to the local paper maximum (zero white ringing
/// halos) and scales RGB proportionally when darkening so colored pen/stamps
/// keep rich saturation.
bool applySharpenAndDeblur(Raster raster, double sharpen, {RGB? paper}) {
  final w = raster.width;
  final h = raster.height;
  final userAmt = clamp01(sharpen / 100);
  if (userAmt <= 0 || math.min(w, h) < 64) return false;

  final n = w * h;
  final data = raster.data;
  final luma = Uint8List(n);
  for (var i = 0; i < n; i++) {
    final p = i * 4;
    luma[i] = (data[p] * 77 + data[p + 1] * 150 + data[p + 2] * 29) >> 8;
  }

  final blurWidth = estimateInkBlurWidth(luma, w, h);
  final shakeLevel = clamp01((blurWidth - 2.15) / 2.75);
  final longEdge = math.max(w, h);
  final rFine = math.max(1, (longEdge / 1050).round());
  final dy = rFine * w;

  // Coarse blur + local envelope on half-resolution grid (4x fewer pixels).
  final hw = math.max(8, w >> 1);
  final hh = math.max(8, h >> 1);
  final hn = hw * hh;
  final halfLuma = Uint8List(hn);
  for (var hy = 0; hy < hh; hy++) {
    final y0 = (hy << 1) * w;
    final y1 = y0 + w;
    final hRow = hy * hw;
    for (var hx = 0; hx < hw; hx++) {
      final x0 = hx << 1;
      halfLuma[hRow + hx] = (luma[y0 + x0] +
              luma[y0 + x0 + 1] +
              luma[y1 + x0] +
              luma[y1 + x0 + 1] +
              2) >>
          2;
    }
  }

  final rHalfBlur = math.max(2, (math.max(hw, hh) / 300).round());
  final tmpHalf = Uint16List(hn);
  final wideHalf = Uint8List(hn);
  _boxBlurU8(halfLuma, tmpHalf, wideHalf, hw, hh, rHalfBlur);
  final rHalf2 = (rHalfBlur + 1) >> 1;
  if (rHalf2 >= 1) {
    _boxBlurU8(wideHalf, tmpHalf, wideHalf, hw, hh, rHalf2);
  }

  final rEnv = shakeLevel > 0.15 ? 3 : 2;
  final tMin = Uint8List(hn);
  final tMax = Uint8List(hn);
  final envMin = Uint8List(hn);
  final envMax = Uint8List(hn);
  _minMaxEnvelope(halfLuma, tMin, tMax, envMin, envMax, hw, hh, rEnv);

  final fineGain = 0.65 + 1.45 * userAmt + 1.50 * shakeLevel;
  final wideGain = 0.70 * userAmt + 2.30 * shakeLevel;
  final shockGain = shakeLevel * (0.58 + 0.38 * userAmt);
  final corePull = 0.32 * shakeLevel + 0.14 * userAmt;

  final paperWhite = paper != null ? light(paper[0], paper[1], paper[2]) : 255.0;
  final skipPaper = (paperWhite - 7).clamp(220.0, 247.0).toInt();

  for (var y = rFine; y < h - rFine; y++) {
    final row = y * w;
    final hy = (y >> 1) < hh ? (y >> 1) : hh - 1;
    final hRow = hy * hw;
    for (var x = rFine; x < w - rFine; x++) {
      final p = row + x;
      final v = luma[p];
      final hx = (x >> 1) < hw ? (x >> 1) : hw - 1;
      final hp = hRow + hx;
      final bWide = wideHalf[hp];
      if (v >= skipPaper && bWide >= skipPaper - 2) continue;

      final bFine = (luma[p - rFine] +
              luma[p + rFine] +
              luma[p - dy] +
              luma[p + dy] +
              (v << 1) +
              3) ~/
          6;
      final dFine = v - bFine;
      final dWide = v - bWide;
      final act =
          (dFine >= 0 ? dFine : -dFine) + ((dWide >= 0 ? dWide : -dWide) * 0.9);
      if (act < 1.8) continue;

      final lo = envMin[hp];
      final hi = envMax[hp];
      final span = hi - lo;
      if (span < 10) continue;

      var gate = (act - 1.8) * (1.0 / 7.0);
      if (gate > 1.0) gate = 1.0;

      var delta = (dFine * fineGain + dWide * wideGain) * gate;
      if (shockGain > 0 && span >= 18) {
        final mid = (lo + hi) * 0.52;
        final target = v <= mid ? lo.toDouble() : hi.toDouble();
        final thinStrokeBoost =
            (bWide - v) > 4 ? -(bWide - v) * 0.55 * shakeLevel : 0.0;
        delta += ((target - v) * shockGain + thinStrokeBoost) * gate;
      }

      final darkFloor = math.max(0.0, lo - span * corePull);
      var newL = v + delta;
      if (newL < darkFloor) newL = darkFloor;
      if (newL > hi) newL = hi.toDouble();

      final diffL = newL - v;
      if (diffL > -0.5 && diffL < 0.5) continue;

      final i = p * 4;
      final r = data[i];
      final g = data[i + 1];
      final b = data[i + 2];
      if (diffL < 0 && hi - v >= 6) {
        var chromaGain = (hi - newL) / (hi - v);
        if (chromaGain > 2.15) chromaGain = 2.15;
        data[i] = (newL + (r - v) * chromaGain).round();
        data[i + 1] = (newL + (g - v) * chromaGain).round();
        data[i + 2] = (newL + (b - v) * chromaGain).round();
      } else {
        final d = diffL.round();
        data[i] = r + d;
        data[i + 1] = g + d;
        data[i + 2] = b + d;
      }
    }
  }
  return shakeLevel >= 0.18;
}

/// Edge-thresholded unsharp mask with automatic camera-shake deblurring.
/// Works on any raster with min(w, h) >= 64.
void applySharpen(Raster raster, double sharpen, {RGB? paper}) {
  applySharpenAndDeblur(raster, sharpen, paper: paper);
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
  final sharpness = clamp01(options.sharpen / 100);
  final bleed = options.showThrough && ink != null ? ink.bleed : 0.0;
  final bNorm = (options.brightness / 100).clamp(-0.5, 0.5);

  final brightest = math.max(red, math.max(green, blue));
  final minCh = math.min(red, math.min(green, blue));
  final cast = brightest - minCh;
  final deyellowAmt = clamp01(options.deyellow / 100);
  final neutral = deyellowAmt * clamp01(cast / 2.0);
  final whiten = deyellowAmt * math.max(0.0, 252.0 - brightest) * 0.85;
  if (strength == 0 &&
      neutral == 0 &&
      whiten == 0 &&
      bleed == 0 &&
      sharpness == 0 &&
      bNorm == 0) {
    return;
  }

  final floor = (ink?.black ?? 0) * 0.79;
  final gain = Float32List(256);
  final lift = Float32List(256);
  final balance = Float32List(256);
  final whitenLift = Float32List(256);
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
    whitenLift[v] = whiten * rel * clamp01((rel - 0.35) / 0.45);
  }

  final bGain = 1.0 + bNorm * 0.35;
  final bShift = bNorm * 42.0;

  final addR = brightest - red;
  final addG = brightest - green;
  final addB = brightest - blue;
  final total = w * h;
  for (var p = 0; p < total; p++) {
    final i = 4 * p;
    var r = data[i].toDouble();
    var g = data[i + 1].toDouble();
    var b = data[i + 2].toDouble();
    var v = light(r, g, b).round();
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
    final protect = 1 - chroma;
    final neutralize = balance[vc] * protect;
    final k = gain[vc] + (1 - gain[vc]) * chroma * 0.74;
    final offset = lift[vc] * (1 - 0.86 * chroma) + whitenLift[vc] * protect;
    var outR = (r + neutralize * addR) * k + offset;
    var outG = (g + neutralize * addG) * k + offset;
    var outB = (b + neutralize * addB) * k + offset;
    if (bNorm != 0) {
      outR = outR * bGain + bShift;
      outG = outG * bGain + bShift;
      outB = outB * bGain + bShift;
    }
    data[i] = outR.round();
    data[i + 1] = outG.round();
    data[i + 2] = outB.round();
  }

  if (options.sharpen > 0) {
    applySharpenAndDeblur(raster, options.sharpen, paper: paper);
  }
}
