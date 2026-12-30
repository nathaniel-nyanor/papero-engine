import 'dart:math' as math;
import 'dart:typed_data';

import 'defaults.dart';
import 'restoration.dart';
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

/// Estimates a smooth local paper illumination field (RGB).
///
/// Each grid cell takes a robust 85th-percentile paper sample, then a
/// morphological *closing* (O(N) monotonic-deque max followed by equal min)
/// erases ink, stamps, and signatures while preserving shadow boundaries.
/// Finally, two passes of edge-preserving bilateral smoothing clean up grid
/// blockiness and noise without bleeding bright paper across sharp hand or
/// phone shadows (which caused dark silhouette halos under box blurring).
({
  int gw,
  int gh,
  Float32List r,
  Float32List g,
  Float32List b,
  double pr,
  double pg,
  double pb,
}) _estimateBackground(Raster src) {
  final w = src.width;
  final h = src.height;
  final data = src.data;
  const targetEdge = 288;
  final scale = math.min(1.0, targetEdge / math.max(w, h));
  final gw = math.max(8, (w * scale).round());
  final gh = math.max(8, (h * scale).round());
  final gn = gw * gh;

  final rGrid = Float32List(gn);
  final gGrid = Float32List(gn);
  final bGrid = Float32List(gn);

  final xRatio = w / gw;
  final yRatio = h / gh;
  final lumHist = Uint32List(256);
  var histTotal = 0;
  final cellL = Float32List(64);
  final cellI = Int32List(64);

  for (var gy = 0; gy < gh; gy++) {
    final y0 = (gy * yRatio).floor();
    final y1 = math.max(y0 + 1, math.min(h, ((gy + 1) * yRatio).ceil()));
    final stepY = math.max(1, (y1 - y0) ~/ 5);
    for (var gx = 0; gx < gw; gx++) {
      final x0 = (gx * xRatio).floor();
      final x1 = math.max(x0 + 1, math.min(w, ((gx + 1) * xRatio).ceil()));
      final stepX = math.max(1, (x1 - x0) ~/ 5);
      var count = 0;
      for (var y = y0; y < y1; y += stepY) {
        final row = y * w;
        for (var x = x0; x < x1; x += stepX) {
          final i = (row + x) * 4;
          final l = light(data[i], data[i + 1], data[i + 2]);
          lumHist[l.round().clamp(0, 255)]++;
          histTotal++;
          if (count < 64) {
            cellL[count] = l;
            cellI[count] = i;
            count++;
          }
        }
      }
      // Small insertion sort (zero allocations) for 85th-percentile sample.
      for (var a = 1; a < count; a++) {
        final kl = cellL[a];
        final ki = cellI[a];
        var j = a - 1;
        while (j >= 0 && cellL[j] > kl) {
          cellL[j + 1] = cellL[j];
          cellI[j + 1] = cellI[j];
          j--;
        }
        cellL[j + 1] = kl;
        cellI[j + 1] = ki;
      }
      final pick = cellI[((count - 1) * 0.85).round()];
      final k = gy * gw + gx;
      rGrid[k] = data[pick].toDouble();
      gGrid[k] = data[pick + 1].toDouble();
      bGrid[k] = data[pick + 2].toDouble();
    }
  }

  // Global 90th-percentile paper color so turning off local shadow flattening
  // preserves natural room lighting while still anchoring tone curves.
  var rem = histTotal * 0.90;
  var p90 = 0;
  while (p90 < 255 && (rem -= lumHist[p90]) > 0) {
    p90++;
  }
  var prSum = 0.0;
  var pgSum = 0.0;
  var pbSum = 0.0;
  var pCount = 0;
  for (var i = 0; i < gn; i++) {
    final l = light(rGrid[i], gGrid[i], bGrid[i]);
    if ((l - p90).abs() <= 16) {
      prSum += rGrid[i];
      pgSum += gGrid[i];
      pbSum += bGrid[i];
      pCount++;
    }
  }
  final pr = pCount > 0 ? prSum / pCount : p90.toDouble();
  final pg = pCount > 0 ? pgSum / pCount : p90.toDouble();
  final pb = pCount > 0 ? pbSum / pCount : p90.toDouble();

  final dilR = math.max(2, (math.min(gw, gh) * 0.032).round());
  final tmp = Float32List(gn);
  final deque = Int32List(math.max(gw, gh) + 1);

  void morph(Float32List ch, bool takeMax) {
    for (var y = 0; y < gh; y++) {
      final row = y * gw;
      var head = 0, tail = 0;
      for (var x = 0; x < gw + dilR; x++) {
        if (x < gw) {
          final v = ch[row + x];
          while (tail > head &&
              (takeMax
                  ? ch[row + deque[tail - 1]] <= v
                  : ch[row + deque[tail - 1]] >= v)) {
            tail--;
          }
          deque[tail++] = x;
        }
        final outX = x - dilR;
        if (outX >= 0) {
          while (tail > head && deque[head] < outX - dilR) {
            head++;
          }
          tmp[row + outX] = ch[row + deque[head]];
        }
      }
    }
    for (var x = 0; x < gw; x++) {
      var head = 0, tail = 0;
      for (var y = 0; y < gh + dilR; y++) {
        if (y < gh) {
          final v = tmp[y * gw + x];
          while (tail > head &&
              (takeMax
                  ? tmp[deque[tail - 1] * gw + x] <= v
                  : tmp[deque[tail - 1] * gw + x] >= v)) {
            tail--;
          }
          deque[tail++] = y;
        }
        final outY = y - dilR;
        if (outY >= 0) {
          while (tail > head && deque[head] < outY - dilR) {
            head++;
          }
          ch[outY * gw + x] = tmp[deque[head] * gw + x];
        }
      }
    }
  }

  // Closing = dilate then erode: erases dark ink without shifting large-scale
  // shadow edges.
  morph(rGrid, true);
  morph(rGrid, false);
  morph(gGrid, true);
  morph(gGrid, false);
  morph(bGrid, true);
  morph(bGrid, false);

  // Two-pass separable joint bilateral filter guided by closed luma: smooths
  // cell noise and gentle gradients while stopping cleanly at sharp hand
  // shadow boundaries so no dark/bright halo appears.
  const bRad = 2;
  const invTwoSigmaR2 = 1.0 / (2.0 * 18.0 * 18.0);
  const spatial = [0.61, 0.88, 1.0, 0.88, 0.61];
  final guide = Float32List(gn);
  final outR = Float32List(gn);
  final outG = Float32List(gn);
  final outB = Float32List(gn);
  final midR = Float32List(gn);
  final midG = Float32List(gn);
  final midB = Float32List(gn);

  var curR = rGrid;
  var curG = gGrid;
  var curB = bGrid;
  for (var pass = 0; pass < 2; pass++) {
    for (var i = 0; i < gn; i++) {
      guide[i] = light(curR[i], curG[i], curB[i]);
    }
    for (var y = 0; y < gh; y++) {
      final row = y * gw;
      for (var x = 0; x < gw; x++) {
        final idx = row + x;
        final g0 = guide[idx];
        var sr = 0.0, sg = 0.0, sb = 0.0, ws = 0.0;
        for (var dx = -bRad; dx <= bRad; dx++) {
          final nx = x + dx;
          if (nx < 0 || nx >= gw) continue;
          final ni = row + nx;
          final d = guide[ni] - g0;
          final wgt = spatial[dx + bRad] * math.exp(-d * d * invTwoSigmaR2);
          sr += curR[ni] * wgt;
          sg += curG[ni] * wgt;
          sb += curB[ni] * wgt;
          ws += wgt;
        }
        midR[idx] = sr / ws;
        midG[idx] = sg / ws;
        midB[idx] = sb / ws;
      }
    }
    for (var y = 0; y < gh; y++) {
      final row = y * gw;
      for (var x = 0; x < gw; x++) {
        final idx = row + x;
        final g0 = guide[idx];
        var sr = 0.0, sg = 0.0, sb = 0.0, ws = 0.0;
        for (var dy = -bRad; dy <= bRad; dy++) {
          final ny = y + dy;
          if (ny < 0 || ny >= gh) continue;
          final ni = ny * gw + x;
          final d = light(midR[ni], midG[ni], midB[ni]) - g0;
          final wgt = spatial[dy + bRad] * math.exp(-d * d * invTwoSigmaR2);
          sr += midR[ni] * wgt;
          sg += midG[ni] * wgt;
          sb += midB[ni] * wgt;
          ws += wgt;
        }
        outR[idx] = sr / ws;
        outG[idx] = sg / ws;
        outB[idx] = sb / ws;
      }
    }
    curR = Float32List.fromList(outR);
    curG = Float32List.fromList(outG);
    curB = Float32List.fromList(outB);
  }

  return (gw: gw, gh: gh, r: outR, g: outG, b: outB, pr: pr, pg: pg, pb: pb);
}

/// Samples median RGB along the inner border ring of a raster to seamlessly fill
/// corner triangles exposed during affine rotation.
RGB sampleBorderPaperColor(Raster raster) {
  final w = raster.width;
  final h = raster.height;
  final data = raster.data;
  final rs = <int>[];
  final gs = <int>[];
  final bs = <int>[];
  final stepX = math.max(1, w ~/ 40);
  final stepY = math.max(1, h ~/ 40);
  void addPx(int x, int y) {
    final i = (y * w + x) * 4;
    rs.add(data[i]);
    gs.add(data[i + 1]);
    bs.add(data[i + 2]);
  }

  for (var x = 0; x < w; x += stepX) {
    addPx(x, math.min(h - 1, 2));
    addPx(x, math.max(0, h - 3));
  }
  for (var y = 0; y < h; y += stepY) {
    addPx(math.min(w - 1, 2), y);
    addPx(math.max(0, w - 3), y);
  }
  if (rs.isEmpty) return const [255, 255, 255];
  rs.sort();
  gs.sort();
  bs.sort();
  final mid = rs.length >> 1;
  return [rs[mid], gs[mid], bs[mid]];
}

/// Applies real phone-document enhancement with decoupled shadow flattening,
/// white-balance/deyellow control, brightness, contrast, and sharpening.
Raster enhanceDocument(
  Raster source, {
  required EnhanceMode mode,
  bool clean = true,
  double strength = 100,
  double contrast = 0,
  double deyellow = 0,
  double brightness = 0,
  double sharpen = 20,
}) {
  if (mode == EnhanceMode.paperoAuto) return source;
  final w = source.width;
  final h = source.height;
  final src = source.data;
  final out = Uint8ClampedList(w * h * 4);
  final bg = _estimateBackground(source);

  final flattenMix = clean ? clamp01(strength / 100) : 0.0;
  final cBoost = clamp01(contrast / 100);
  final deyellowAmt = clamp01(deyellow / 100);
  final bNorm = (brightness / 100).clamp(-0.5, 0.5);

  final pMax = math.max(40.0, math.max(bg.pr, math.max(bg.pg, bg.pb)));
  final prS = math.max(20.0, bg.pr);
  final pgS = math.max(20.0, bg.pg);
  final pbS = math.max(20.0, bg.pb);
  // At deyellow=0, Color preserves the paper's natural warmth while flattening
  // uneven lighting. At deyellow=100, full per-channel white balance plus
  // cool-paper neutralization produces crisp neutral white paper.
  final wbMix = mode == EnhanceMode.enhancedColor
      ? deyellowAmt
      : clamp01(0.35 * flattenMix + 0.65 * deyellowAmt);

  final sx = (bg.gw - 1) / math.max(1, w - 1);
  final sy = (bg.gh - 1) / math.max(1, h - 1);
  final gw = bg.gw;

  final bgLuma = Float32List(bg.gw * bg.gh);
  for (var i = 0; i < bgLuma.length; i++) {
    bgLuma[i] = light(bg.r[i], bg.g[i], bg.b[i]);
  }
  final rowStride = w * 4;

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

      var br = sampleField(bg.r);
      var bgc = sampleField(bg.g);
      var bb = sampleField(bg.b);

      final p = (y * w + x) * 4;
      final sr = src[p].toDouble();
      final sg = src[p + 1].toDouble();
      final sb = src[p + 2].toDouble();

      // When a grid cell straddles a sharp hand/phone shadow boundary,
      // bilinear upsampling smears the step and leaves a thin dark seam.
      // Refine paper pixels (not colored ink and not thin dark strokes) to
      // their exact illumination along the shadow-to-lit paper line.
      if (flattenMix > 0) {
        var minI = i00, maxI = i00;
        var minL = bgLuma[i00], maxL = minL;
        final l10 = bgLuma[i10];
        if (l10 < minL) { minL = l10; minI = i10; }
        if (l10 > maxL) { maxL = l10; maxI = i10; }
        final l01 = bgLuma[i01];
        if (l01 < minL) { minL = l01; minI = i01; }
        if (l01 > maxL) { maxL = l01; maxI = i01; }
        final l11 = bgLuma[i11];
        if (l11 < minL) { minL = l11; minI = i11; }
        if (l11 > maxL) { maxL = l11; maxI = i11; }
        if (maxL - minL > 20) {
          final pL = light(sr, sg, sb);
          if (pL >= minL * 0.85 && pL <= maxL * 1.15) {
            final t = ((pL - minL) / (maxL - minL)).clamp(0.0, 1.0);
            final er = bg.r[minI] + t * (bg.r[maxI] - bg.r[minI]);
            final eg = bg.g[minI] + t * (bg.g[maxI] - bg.g[minI]);
            final eb = bg.b[minI] + t * (bg.b[maxI] - bg.b[minI]);
            final maxErr = math.max(
              (sr - er).abs(),
              math.max((sg - eg).abs(), (sb - eb).abs()),
            );
            if (maxErr < 16) {
              // Skip narrow dark ink strokes flanked by brighter paper.
              var isStroke = false;
              if (x >= 2 && x < w - 2 && y >= 2 && y < h - 2) {
                final lL = light(src[p - 8], src[p - 7], src[p - 6]);
                final lR = light(src[p + 8], src[p + 9], src[p + 10]);
                final pU = p - 2 * rowStride;
                final pD = p + 2 * rowStride;
                final lU = light(src[pU], src[pU + 1], src[pU + 2]);
                final lD = light(src[pD], src[pD + 1], src[pD + 2]);
                if ((pL < lL - 18 && pL < lR - 18) ||
                    (pL < lU - 18 && pL < lD - 18)) {
                  isStroke = true;
                }
              }
              if (!isStroke) {
                br = math.max(40.0, er);
                bgc = math.max(40.0, eg);
                bb = math.max(40.0, eb);
              }
            }
          }
        }
      }

      // Per-channel illumination divisor. Each channel is divided by its own
      // local paper level and re-anchored to the global paper colour, so a
      // bluish hand shadow or warm lamp patch is neutralised while the page's
      // overall natural tint survives at deyellow=0.
      final illumR = pMax + flattenMix * (br * pMax / prS - pMax);
      final illumG = pMax + flattenMix * (bgc * pMax / pgS - pMax);
      final illumB = pMax + flattenMix * (bb * pMax / pbS - pMax);
      final wbR = bg.pr + flattenMix * (br - bg.pr);
      final wbG = bg.pg + flattenMix * (bgc - bg.pg);
      final wbB = bg.pb + flattenMix * (bb - bg.pb);

      final divR = math.max(40.0, illumR + wbMix * (wbR - illumR));
      final divG = math.max(40.0, illumG + wbMix * (wbG - illumG));
      final divB = math.max(40.0, illumB + wbMix * (wbB - illumB));

      var nr = (sr / divR).clamp(0.0, 1.35);
      var ng = (sg / divG).clamp(0.0, 1.35);
      var nb = (sb / divB).clamp(0.0, 1.35);

      // Apply brightness exposure/offset consistently across all modes
      if (bNorm != 0) {
        final bGain = 1.0 + bNorm * 0.35;
        final bShift = bNorm * 0.22;
        nr = (nr * bGain + bShift).clamp(0.0, 1.35);
        ng = (ng * bGain + bShift).clamp(0.0, 1.35);
        nb = (nb * bGain + bShift).clamp(0.0, 1.35);
      }

      var lum = light(nr, ng, nb);

      // Explicit warm-yellow neutralization on low-chroma paper pixels so
      // sliding Deyellow 0 -> 100 yields unmistakable warm -> neutral white.
      if (deyellowAmt > 0 && mode == EnhanceMode.enhancedColor) {
        final spread = math.max((nr - ng).abs(), (ng - nb).abs());
        final lowChroma = clamp01((0.36 - spread) / 0.24);
        final coolBoost =
            deyellowAmt * lowChroma * clamp01((lum - 0.32) / 0.42);
        nr = nr + (lum - nr) * coolBoost;
        ng = ng + (lum - ng) * coolBoost;
        nb = nb + (lum - nb) * coolBoost;
        final whiten = coolBoost * math.max(0.0, 1.0 - lum) * 0.45;
        nr = (nr + whiten).clamp(0.0, 1.35);
        ng = (ng + whiten).clamp(0.0, 1.35);
        nb = (nb + whiten).clamp(0.0, 1.35);
        lum = light(nr, ng, nb);
      }

      double er;
      double eg;
      double eb;

      switch (mode) {
        case EnhanceMode.enhancedColor:
          // Shape proportionally by the brightest channel so natural paper
          // warmth and colored stamp/ink hues are preserved accurately.
          final maxCh = math.max(nr, math.max(ng, nb));
          if (maxCh < 0.001) {
            er = eg = eb = 0;
          } else {
            final blackPt = 0.08 + 0.16 * cBoost;
            final whitePt = 0.94 - 0.12 * cBoost;
            final t =
                clamp01((maxCh - blackPt) / math.max(0.05, whitePt - blackPt));
            final s = t * t * (3 - 2 * t);
            final target = 0.25 * t + 0.75 * s;
            final scale = (target / maxCh) * 255.0;
            er = nr * scale;
            eg = ng * scale;
            eb = nb * scale;
          }
          break;

        case EnhanceMode.grayscale:
          final blackPt = 0.12 + 0.18 * cBoost;
          final whitePt = 0.90 - 0.10 * cBoost;
          final t = clamp01((lum - blackPt) / math.max(0.05, whitePt - blackPt));
          final gVal = (0.18 * t + 0.82 * (t * t * (3 - 2 * t))) * 255;
          er = eg = eb = gVal;
          break;

        case EnhanceMode.blackAndWhite:
          final threshold = 0.76 - 0.16 * cBoost;
          const knee = 0.12;
          final t = clamp01((lum - (threshold - knee)) / (2 * knee));
          final crisp = t * t * (3 - 2 * t);
          final ink = lum < threshold - knee ? lum * 0.28 : crisp;
          final gVal = (ink * 255).clamp(0.0, 255.0);
          er = eg = eb = gVal;
          break;

        case EnhanceMode.paperoAuto:
          er = sr;
          eg = sg;
          eb = sb;
          break;
      }

      out[p] = er.round();
      out[p + 1] = eg.round();
      out[p + 2] = eb.round();
      out[p + 3] = 255;
    }
  }

  final result = Raster(width: w, height: h, data: out);
  if (sharpen > 0) {
    applySharpen(result, sharpen);
  }
  return result;
}

/// Unified pure-Dart scan pipeline shared by all modes (`Auto`, `Color`, `B&W`,
/// `Gray`) so auto-straightening, perspective correction, centering, margin
/// matching, illumination flattening, and tone adjustments always work together.
Raster runEnginePipeline({
  required Raster source,
  required Analysis analysis,
  Adjustments adjustments = defaultAdjustments,
  PageOverride override = const PageOverride(),
  Registration? registration,
  EnhanceMode enhanceMode = EnhanceMode.enhancedColor,
  bool manualCropApplied = false,
}) {
  // Once a crop (automatic or manual) has framed the physical paper corners,
  // automatic horizontal text-centering would shove asymmetric forms/receipts
  // off the edge. Manual override.shift sliders still work as expected.
  final effectiveAnalysis = manualCropApplied
      ? Analysis(
          angle: analysis.angle,
          shift: 0,
          unrotatedShift: 0,
          review: analysis.review,
          paper: analysis.paper,
          stock: analysis.stock,
          ink: analysis.ink,
          print: analysis.print,
          box: null,
          ruled: analysis.ruled,
          capture: null,
          corners: null,
          aspect: analysis.aspect,
          likelySideways: analysis.likelySideways,
        )
      : analysis;

  if (enhanceMode == EnhanceMode.paperoAuto) {
    return restore(
      source,
      effectiveAnalysis,
      adjustments,
      override,
      manualCropApplied ? null : registration,
    );
  }

  final canProject = !manualCropApplied &&
      analysis.box != null &&
      analysis.corners != null &&
      adjustments.straighten;

  if (canProject) {
    final projected = rectifyGeometry(
      source,
      analysis,
      options: adjustments,
      override: override,
      registration: registration,
      allowPerspective: true,
    );
    return enhanceDocument(
      projected,
      mode: enhanceMode,
      clean: adjustments.clean,
      strength: adjustments.strength,
      contrast: adjustments.contrast,
      deyellow: adjustments.deyellow,
      brightness: adjustments.brightness,
      sharpen: adjustments.sharpen,
    );
  }

  // Enhance first on unrotated pixels so corner triangles created by affine
  // rotation never pollute background estimation.
  final enhanced = enhanceDocument(
    source,
    mode: enhanceMode,
    clean: adjustments.clean,
    strength: adjustments.strength,
    contrast: adjustments.contrast,
    deyellow: adjustments.deyellow,
    brightness: adjustments.brightness,
    sharpen: adjustments.sharpen,
  );
  final fillRgb = (adjustments.clean && adjustments.strength > 50)
      ? const [255, 255, 255]
      : sampleBorderPaperColor(enhanced);

  return rectifyGeometry(
    enhanced,
    effectiveAnalysis,
    options: adjustments,
    override: override,
    registration: manualCropApplied ? null : registration,
    fillPaperRgb: fillRgb,
    allowPerspective: false,
  );
}
