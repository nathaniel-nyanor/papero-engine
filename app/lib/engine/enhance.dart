import 'dart:math' as math;
import 'dart:typed_data';

import 'tone.dart';
import 'types.dart';

/// Processing mode for a scanned page.
///
/// [paperoAuto] runs the original Papero Engine archival restoration pipeline.
/// The other modes add local illumination flattening specifically built for
/// real phone photos with creases, folds, uneven lighting, or tight crops.
enum EnhanceMode {
  paperoAuto,
  enhancedColor,
  blackAndWhite,
  grayscale;

  String get label => switch (this) {
        EnhanceMode.paperoAuto => 'Auto',
        EnhanceMode.enhancedColor => 'Color',
        EnhanceMode.blackAndWhite => 'B&W',
        EnhanceMode.grayscale => 'Gray',
      };

  String get description => switch (this) {
        EnhanceMode.paperoAuto =>
          'Original Papero archival pipeline. Best on flat, upright pages with clear margins.',
        EnhanceMode.enhancedColor =>
          'Flattens folds & uneven lighting into clean white while keeping stamps, colors, and ink crisp.',
        EnhanceMode.blackAndWhite =>
          'High-contrast document scan. Removes shadows and creases completely for sharp printable text.',
        EnhanceMode.grayscale =>
          'Clean shadow-flattened monochrome that preserves subtle watermarks and shading.',
      };
}

/// Solves a projective homography from unit square [0,0],[1,0],[1,1],[0,1]
/// to 4 pixel-space corners [tl, tr, br, bl] and warps the image via bilinear
/// sampling.
Raster warpQuad(Raster src, List<Point> normalizedCorners, {int maxEdge = 2048}) {
  assert(normalizedCorners.length == 4);
  final sw = src.width;
  final sh = src.height;
  final pts = [
    for (final p in normalizedCorners) Point(p.x * (sw - 1), p.y * (sh - 1)),
  ];
  final tl = pts[0];
  final tr = pts[1];
  final br = pts[2];
  final bl = pts[3];

  double dist(Point a, Point b) {
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    return math.sqrt(dx * dx + dy * dy);
  }

  var outW = math.max(dist(tl, tr), dist(bl, br)).round();
  var outH = math.max(dist(tl, bl), dist(tr, br)).round();
  outW = math.max(16, outW);
  outH = math.max(16, outH);

  final longest = math.max(outW, outH);
  if (longest > maxEdge) {
    final s = maxEdge / longest;
    outW = math.max(16, (outW * s).round());
    outH = math.max(16, (outH * s).round());
  }

  // Unit square -> quadrilateral projective matrix
  final ex = tr.x - br.x;
  final ey = tr.y - br.y;
  final fx = bl.x - br.x;
  final fy = bl.y - br.y;
  final gx = tl.x - tr.x + br.x - bl.x;
  final gy = tl.y - tr.y + br.y - bl.y;
  final det = ex * fy - fx * ey;
  if (det.abs() < 1e-6) return src.clone();

  final p = (gx * fy - fx * gy) / det;
  final q = (ex * gy - gx * ey) / det;
  final a = (1 + p) * tr.x - tl.x;
  final b = (1 + q) * bl.x - tl.x;
  final c = tl.x;
  final d = (1 + p) * tr.y - tl.y;
  final e = (1 + q) * bl.y - tl.y;
  final f = tl.y;

  final srcData = src.data;
  final out = Uint8ClampedList(outW * outH * 4);
  final srcRow = sw * 4;
  final invW = outW > 1 ? 1.0 / (outW - 1) : 0.0;
  final invH = outH > 1 ? 1.0 / (outH - 1) : 0.0;

  for (var y = 0; y < outH; y++) {
    final v = y * invH;
    var rx = b * v + c;
    var ry = e * v + f;
    var s = 1 + q * v;
    final stepX = a * invW;
    final stepY = d * invW;
    final stepS = p * invW;
    for (var x = 0; x < outW; x++, rx += stepX, ry += stepY, s += stepS) {
      final col = (rx / s).clamp(0.0, (sw - 1.001).toDouble());
      final row = (ry / s).clamp(0.0, (sh - 1.001).toDouble());
      final ix = col.toInt();
      final iy = row.toInt();
      final u = col - ix;
      final t = row - iy;
      final pos = iy * srcRow + ix * 4;
      final o = (y * outW + x) * 4;
      for (var k = 0; k < 3; k++) {
        final j = pos + k;
        final top = srcData[j] + u * (srcData[j + 4] - srcData[j]);
        final bot = srcData[j + srcRow] +
            u * (srcData[j + srcRow + 4] - srcData[j + srcRow]);
        out[o + k] = (top + t * (bot - top)).round();
      }
      out[o + 3] = 255;
    }
  }
  return Raster(width: outW, height: outH, data: out);
}

/// Estimates a smooth local paper illumination field (RGB) using a
/// morphological max filter (to erase dark ink) followed by separable box blurs.
({int gw, int gh, Float32List r, Float32List g, Float32List b}) _estimateBackground(
  Raster src,
) {
  final w = src.width;
  final h = src.height;
  final data = src.data;
  const targetEdge = 160;
  final scale = math.min(1.0, targetEdge / math.max(w, h));
  final gw = math.max(8, (w * scale).round());
  final gh = math.max(8, (h * scale).round());

  final rGrid = Float32List(gw * gh);
  final gGrid = Float32List(gw * gh);
  final bGrid = Float32List(gw * gh);

  // Use the bright 85th-percentile-like maximum per cell to ignore text ink
  // while tracking local crease/lighting shadows tightly.
  final xRatio = w / gw;
  final yRatio = h / gh;
  for (var gy = 0; gy < gh; gy++) {
    final y0 = (gy * yRatio).floor();
    final y1 = math.min(h, ((gy + 1) * yRatio).ceil());
    for (var gx = 0; gx < gw; gx++) {
      final x0 = (gx * xRatio).floor();
      final x1 = math.min(w, ((gx + 1) * xRatio).ceil());
      var bestL = -1.0;
      var br = 240.0;
      var bg = 240.0;
      var bb = 240.0;
      // Sample evenly inside cell
      final stepY = math.max(1, (y1 - y0) ~/ 4);
      final stepX = math.max(1, (x1 - x0) ~/ 4);
      for (var y = y0; y < y1; y += stepY) {
        for (var x = x0; x < x1; x += stepX) {
          final i = (y * w + x) * 4;
          final r = data[i].toDouble();
          final g = data[i + 1].toDouble();
          final b = data[i + 2].toDouble();
          final l = light(r, g, b);
          if (l > bestL) {
            bestL = l;
            br = r;
            bg = g;
            bb = b;
          }
        }
      }
      final k = gy * gw + gx;
      rGrid[k] = br;
      gGrid[k] = bg;
      bGrid[k] = bb;
    }
  }

  // Dilate (local max) over a small window so bold lines/logos/table headers
  // never darken the estimated paper surface.
  final dilR = math.max(2, (math.min(gw, gh) * 0.04).round());
  Float32List dilate(Float32List input) {
    final horiz = Float32List(gw * gh);
    for (var y = 0; y < gh; y++) {
      final row = y * gw;
      for (var x = 0; x < gw; x++) {
        var m = 0.0;
        final x0 = math.max(0, x - dilR);
        final x1 = math.min(gw - 1, x + dilR);
        for (var i = x0; i <= x1; i++) {
          final v = input[row + i];
          if (v > m) m = v;
        }
        horiz[row + x] = m;
      }
    }
    final out = Float32List(gw * gh);
    for (var y = 0; y < gh; y++) {
      final y0 = math.max(0, y - dilR);
      final y1 = math.min(gh - 1, y + dilR);
      for (var x = 0; x < gw; x++) {
        var m = 0.0;
        for (var j = y0; j <= y1; j++) {
          final v = horiz[j * gw + x];
          if (v > m) m = v;
        }
        out[y * gw + x] = m;
      }
    }
    return out;
  }

  Float32List boxBlur(Float32List input, int radius) {
    final horiz = Float32List(gw * gh);
    for (var y = 0; y < gh; y++) {
      final row = y * gw;
      for (var x = 0; x < gw; x++) {
        final x0 = math.max(0, x - radius);
        final x1 = math.min(gw - 1, x + radius);
        var sum = 0.0;
        for (var i = x0; i <= x1; i++) {
          sum += input[row + i];
        }
        horiz[row + x] = sum / (x1 - x0 + 1);
      }
    }
    final out = Float32List(gw * gh);
    for (var y = 0; y < gh; y++) {
      final y0 = math.max(0, y - radius);
      final y1 = math.min(gh - 1, y + radius);
      final count = y1 - y0 + 1;
      for (var x = 0; x < gw; x++) {
        var sum = 0.0;
        for (var j = y0; j <= y1; j++) {
          sum += horiz[j * gw + x];
        }
        out[y * gw + x] = sum / count;
      }
    }
    return out;
  }

  final blurR = math.max(2, (math.min(gw, gh) * 0.035).round());
  final bgR = boxBlur(dilate(rGrid), blurR);
  final bgG = boxBlur(dilate(gGrid), blurR);
  final bgB = boxBlur(dilate(bGrid), blurR);
  return (gw: gw, gh: gh, r: bgR, g: bgG, b: bgB);
}

/// Applies real phone-document enhancement (shadow/crease flattening +
/// contrast/threshold shaping) in pure Dart.
Raster enhanceDocument(
  Raster source, {
  required EnhanceMode mode,
  double strength = 100,
  double contrast = 0,
  double deyellow = 0,
}) {
  if (mode == EnhanceMode.paperoAuto) return source;
  final w = source.width;
  final h = source.height;
  final src = source.data;
  final out = Uint8ClampedList(w * h * 4);
  final bg = _estimateBackground(source);
  final mix = clamp01(strength / 100);
  final cBoost = clamp01(contrast / 100);
  final warmCool = clamp01(deyellow / 100);

  final sx = (bg.gw - 1) / math.max(1, w - 1);
  final sy = (bg.gh - 1) / math.max(1, h - 1);
  final gw = bg.gw;

  for (var y = 0; y < h; y++) {
    final fy = y * sy;
    final y0 = fy.floor().clamp(0, bg.gh - 2);
    final ty = fy - y0;
    final row0 = y0 * gw;
    final row1 = (y0 + 1) * gw;

    for (var x = 0; x < w; x++) {
      final fx = x * sx;
      final x0 = fx.floor().clamp(0, gw - 2);
      final tx = fx - x0;

      final i00 = row0 + x0;
      final i10 = i00 + 1;
      final i01 = row1 + x0;
      final i11 = i01 + 1;

      double sampleField(Float32List f) {
        final top = f[i00] + tx * (f[i10] - f[i00]);
        final bot = f[i01] + tx * (f[i11] - f[i01]);
        return math.max(40.0, top + ty * (bot - top));
      }

      final br = sampleField(bg.r);
      final bgc = sampleField(bg.g);
      final bb = sampleField(bg.b);

      final p = (y * w + x) * 4;
      final sr = src[p].toDouble();
      final sg = src[p + 1].toDouble();
      final sb = src[p + 2].toDouble();

      // Divide out uneven illumination & crease shadows
      var nr = (sr / br).clamp(0.0, 1.3);
      var ng = (sg / bgc).clamp(0.0, 1.3);
      var nb = (sb / bb).clamp(0.0, 1.3);

      // Gentle neutrality option to cool warm casts even in color mode
      final lum = light(nr, ng, nb);
      if (warmCool > 0) {
        final neutralMix = warmCool * clamp01((lum - 0.55) / 0.35);
        nr = nr + (lum - nr) * neutralMix;
        ng = ng + (lum - ng) * neutralMix;
        nb = nb + (lum - nb) * neutralMix;
      }

      double er;
      double eg;
      double eb;

      switch (mode) {
        case EnhanceMode.enhancedColor:
          // Push near-paper pixels cleanly to white while keeping ink/stamps vivid.
          double shape(double v) {
            final blackPt = 0.08 + 0.14 * cBoost;
            final whitePt = 0.90 - 0.08 * cBoost;
            final t = clamp01((v - blackPt) / math.max(0.05, whitePt - blackPt));
            final s = t * t * (3 - 2 * t);
            return 0.25 * t + 0.75 * s;
          }

          er = shape(nr) * 255;
          eg = shape(ng) * 255;
          eb = shape(nb) * 255;
          break;

        case EnhanceMode.grayscale:
          final blackPt = 0.12 + 0.16 * cBoost;
          final whitePt = 0.88 - 0.08 * cBoost;
          final t = clamp01((lum - blackPt) / math.max(0.05, whitePt - blackPt));
          final gVal = (0.18 * t + 0.82 * (t * t * (3 - 2 * t))) * 255;
          er = eg = eb = gVal;
          break;

        case EnhanceMode.blackAndWhite:
          // Crisp adaptive document binarization with anti-aliased edges
          // so letters stay razor sharp instead of jagged.
          final threshold = 0.76 - 0.14 * cBoost;
          const knee = 0.13;
          final t = clamp01((lum - (threshold - knee)) / (2 * knee));
          final crisp = t * t * (3 - 2 * t);
          // Also slightly darken ink below threshold
          final ink = lum < threshold - knee ? lum * 0.3 : crisp;
          final gVal = (ink * 255).clamp(0.0, 255.0);
          er = eg = eb = gVal;
          break;

        case EnhanceMode.paperoAuto:
          er = sr;
          eg = sg;
          eb = sb;
          break;
      }

      out[p] = (sr + mix * (er - sr)).round();
      out[p + 1] = (sg + mix * (eg - sg)).round();
      out[p + 2] = (sb + mix * (eb - sb)).round();
      out[p + 3] = 255;
    }
  }

  return Raster(width: w, height: h, data: out);
}
