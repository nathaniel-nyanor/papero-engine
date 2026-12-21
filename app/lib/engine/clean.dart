import 'dart:math' as math;
import 'dart:typed_data';

import 'paper.dart';
import 'tone.dart';
import 'types.dart';

int _imul(int a, int b) {
  final ah = (a >> 16) & 0xffff;
  final al = a & 0xffff;
  final bh = (b >> 16) & 0xffff;
  final bl = b & 0xffff;
  return (al * bl + (((ah * bl + al * bh) << 16) & 0xffffffff)).toSigned(32);
}

void cleanPhoto(
    Raster image, Analysis analysis, Geometry geometry, double strength) {
  final w = geometry.width;
  final h = geometry.height;
  final sx = geometry.sx;
  final sy = geometry.sy;
  final region = Region(
    x: (w * (sx - 1)) / 2,
    y: (h * (sy - 1)) / 2,
    pageWidth: w * sx,
    pageHeight: h * sy,
  );
  cleanScan(image, analysis, region, strength);
}

double _smooth(double x) {
  final t = clamp01(x);
  return t * t * (3 - 2 * t);
}

/// Deterministic, monochromatic grain for newly exposed paper.
double texture(int x, int y, double grain) {
  var n = _imul(x + 317, 0x71a17b) ^ _imul(y + 173, 0x4f35b1d);
  final u = (n & 0xFFFFFFFF) >> 16;
  n = _imul(n ^ u, 0x45d9f3b);
  final a = n & 255;
  final b = ((n & 0xFFFFFFFF) >> 8) & 255;
  return ((a + b - 255) / 128) * grain;
}

void cleanScan(
  Raster image,
  Analysis analysis, [
  Region? region,
  double strength = 1,
]) {
  final width = image.width;
  final height = image.height;
  final data = image.data;
  final w = region?.pageWidth ?? width.toDouble();
  final h = region?.pageHeight ?? height.toDouble();
  final x0 = region?.x ?? 0.0;
  final y0 = region?.y ?? 0.0;
  final stock = analysis.stock;
  if (stock == null) return;
  final print = analysis.print;
  final box = analysis.box;
  final capture = analysis.capture;
  final color = stock.color;
  final folds = stock.folds;
  final field = stock.field;
  final frame = stock.frame;
  final rim = stock.rim;
  final safeLeft = math.max(frame.left, rim?.left ?? 0.0);
  final safeRight = math.min(frame.right, rim?.right ?? 1.0);
  final safeTop = math.max(frame.top, rim?.top ?? 0.0);
  final safeBottom = math.min(frame.bottom, rim?.bottom ?? 1.0);
  final grain = stock.grain * 0.52;
  final rad = (analysis.angle * math.pi) / 180;
  final slope = math.sin(rad);
  final cosA = math.cos(rad);
  final red = color[0];
  final green = color[1];
  final blue = color[2];
  final white = light(red, green, blue);
  final row = Float32List(3 * width);
  final left = print?.left ?? 0.0;
  final right = print?.right ?? 1.0;
  final top = print?.top ?? 0.0;
  final bottom = print?.bottom ?? 1.0;
  final framed =
      frame.top > 0 || frame.bottom < 1 || frame.left > 0 || frame.right < 1;

  for (var y = 0; y < height; y++) {
    final fy = (y + y0 + 0.5) / h;
    final rotatedLeft = 0.5 - 0.5 * cosA - (((fy - 0.5) * h) / w) * slope;
    if (fy >= frame.top && fy <= frame.bottom) {
      paperRow(field, fy, row, x0, w);
    }
    final vertical = math.min(fy - safeTop, safeBottom - fy);
    final clearTop = math.min(0.031, top - frame.top - 0.012);
    final clearBottom = math.min(0.025, frame.bottom - bottom - 0.012);
    final offPage = math.max(
      _smooth((clearTop - fy + frame.top) / 0.012),
      _smooth((clearBottom - frame.bottom + fy) / 0.012),
    );
    for (var x = 0; x < width; x++) {
      final fx = (x + x0 + 0.5) / w;
      final p = (y * width + x) * 4;
      final edge = math.min(fx - safeLeft, safeRight - fx);
      final distance = math.min(edge, vertical);
      final noise = distance < 0.07 ||
              (folds[0] != null && fx < foldWidth) ||
              (folds[1] != null && fx > 1 - foldWidth)
          ? texture((x + x0).toInt(), (y + y0).toInt(), grain)
          : 0.0;
      if (distance < 0 || offPage >= 1) {
        data[p] = (data[p] + strength * (red + noise - data[p])).round();
        data[p + 1] =
            (data[p + 1] + strength * (green + noise - data[p + 1])).round();
        data[p + 2] =
            (data[p + 2] + strength * (blue + noise - data[p + 2])).round();
        continue;
      }
      final i = x * 3;
      final r = data[p].toDouble();
      final g = data[p + 1].toDouble();
      final b = data[p + 2].toDouble();
      final lr = row[i];
      final lg = row[i + 1];
      final lb = row[i + 2];
      final v = light(r, g, b);
      final local = light(lr, lg, lb);
      final rel = v / math.max(local, 1.0);
      final saturation = math.max(
        (r - g - rel * (lr - lg)).abs(),
        (g - b - rel * (lg - lb)).abs(),
      );
      final paperLike =
          clamp01((52 - saturation) / 37) * clamp01((rel - 0.48) / 0.4);
      final outside = math.max(left - fx, fx - right);
      final marginDistance = capture != null && box != null
          ? math.min(
              distance,
              math.min(
                math.min(fx - box.left, box.right - fx),
                math.min(fy - box.top, box.bottom - fy),
              ),
            )
          : distance;
      final feather = 1 - _smooth(marginDistance / (framed ? 0.064 : 0.053));
      final margin = outside > 0.011 && edge < 0.095
          ? _smooth((outside - 0.011) / 0.03) *
              (1 - _smooth((edge - 0.047) / 0.048))
          : 0.0;
      var blank = math.max(offPage, math.max(feather * paperLike, margin * paperLike));
      if (framed) {
        blank = math.max(
          blank,
          math.max(margin, feather * _smooth((outside - 0.003) / 0.009)),
        );
      }
      final adjust =
          (framed || capture != null ? 0.88 + 0.12 * feather : 0.72 + 0.28 * feather) *
              paperLike;
      var rr = r + (red - lr) * adjust;
      var gg = g + (green - lg) * adjust;
      var bb = b + (blue - lb) * adjust;

      final side = fx < 0.5 ? 0 : 1;
      final fold = folds[side];
      final d = math.min(fx, 1 - fx);
      if (fold != null && d < foldWidth) {
        final bg = interpolateFold(fold, d, fy);
        final shade = clamp01((white - bg - 1) / (white * 0.18));
        final weight = _smooth((foldWidth - d) / 0.07) * shade;
        final normalized =
            clamp01(v / math.max(1.0, bg - math.min(17.0, bg * 0.22) * shade));
        final value = 1 - (1 - normalized) * _smooth((bg - 26) / 21);
        final pigment =
            _smooth((saturation - 48) / 46) * _smooth((bg / white - 0.52) / 0.31);
        final mix = weight * (1 - pigment);
        rr += (red * value - rr) * mix;
        gg += (green * value - gg) * mix;
        bb += (blue * value - bb) * mix;
        final aligned = rotatedLeft + fx * cosA;
        final clear = box != null
            ? math.max(box.left - aligned, aligned - box.right)
            : outside;
        final buffer = analysis.ruled ? 0.028 : 0.013;
        final beyond = _smooth((clear - buffer) / 0.012);
        final inShadow = 1 - _smooth((d - 0.11) / 0.095);
        final fading =
            clamp01((normalized - 0.52) / 0.28) * (1 - pigment);
        blank = math.max(
          blank,
          math.max(
            inShadow * beyond,
            math.max(
              _smooth((30 - bg) / 14),
              inShadow * fading * clamp01((white - bg + 4) / 20),
            ),
          ),
        );
        if (weight > 0.9 && normalized > 0.54) {
          blank = math.max(
            blank,
            _smooth((normalized - 0.54) / 0.32) * (1 - pigment),
          );
        }
        if (bg < white * 0.5 && normalized > 0.52) {
          blank = math.max(blank, _smooth((normalized - 0.52) / 0.33));
        }
      }
      data[p] = (r + strength * (rr - r + (red + noise - rr) * blank)).round();
      data[p + 1] =
          (g + strength * (gg - g + (green + noise - gg) * blank)).round();
      data[p + 2] =
          (b + strength * (bb - b + (blue + noise - bb) * blank)).round();
    }
  }
}
