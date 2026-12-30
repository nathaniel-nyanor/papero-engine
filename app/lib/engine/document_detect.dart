import 'dart:math' as math;
import 'dart:typed_data';

import 'types.dart';

/// True when [corners] is essentially the whole image rectangle (used as the
/// explicit "No crop" sentinel so automatic page detection is skipped).
bool isFullFrameQuad(List<Point> c) {
  if (c.length != 4) return false;
  const eps = 1e-3;
  return c[0].x < eps &&
      c[0].y < eps &&
      c[1].x > 1 - eps &&
      c[1].y < eps &&
      c[2].x > 1 - eps &&
      c[2].y > 1 - eps &&
      c[3].x < eps &&
      c[3].y > 1 - eps;
}

/// Detects the four corners of a sheet of paper in a handheld phone photo.
///
/// Unlike the archival `findSheet` measurement (built for flatbed scans and
/// book plates with strict margin assumptions), this detector handles typical
/// phone photos: pages on wood, gray, cloth, or light-colored desks, tight
/// framing where edges touch the frame, fingers holding the sides, warm/cool
/// lighting mixes, and sharp or deep hand shadows crossing the document.
///
/// Pipeline (on a ~384px working copy):
///  1. Morphological closing per channel (O(N) monotonic deque) erases ink and
///     stamps so only paper and background structures remain. The difference
///     `closedLuma - rawLuma` gives an ink/text map that stays strong even in
///     deep shadows, preventing false crops along shadow edges.
///  2. Three complementary candidate generators propose quadrilaterals:
///     - Multi-threshold edge-stopping flood fill from bright flat seeds.
///     - Shadow-tolerant paper/saturation threshold masks.
///     - Straight-edge RANSAC line fitting (handles low-contrast light desks).
///  3. Every candidate is snapped onto local edge ridges and scored jointly on
///     ink capture, perimeter edge contrast, fill ratio, and geometry.
///
/// Returns normalized `[tl, tr, br, bl]` corners in `0..1`, or `null` when no
/// confident page boundary is found (e.g. the page already fills the frame).
List<Point>? detectDocumentCorners(Raster source) {
  final sw = source.width;
  final sh = source.height;
  if (sw < 32 || sh < 32) return null;

  const targetEdge = 320;
  final scale = math.min(1.0, targetEdge / math.max(sw, sh));
  final w = math.max(16, (sw * scale).round());
  final h = math.max(16, (sh * scale).round());
  final n = w * h;

  // --- 1. Downscale into float RGB + raw luma --------------------------------
  final r = Float32List(n);
  final g = Float32List(n);
  final b = Float32List(n);
  final rawLuma = Float32List(n);
  {
    final src = source.data;
    final xr = sw / w;
    final yr = sh / h;
    for (var y = 0; y < h; y++) {
      final y0 = (y * yr).floor();
      final y1 = math.max(y0 + 1, math.min(sh, ((y + 1) * yr).floor()));
      final stepY = math.max(1, (y1 - y0) ~/ 3);
      for (var x = 0; x < w; x++) {
        final x0 = (x * xr).floor();
        final x1 = math.max(x0 + 1, math.min(sw, ((x + 1) * xr).floor()));
        final stepX = math.max(1, (x1 - x0) ~/ 3);
        var sr = 0.0, sg = 0.0, sb = 0.0;
        var c = 0;
        for (var yy = y0; yy < y1; yy += stepY) {
          for (var xx = x0; xx < x1; xx += stepX) {
            final i = (yy * sw + xx) * 4;
            sr += src[i];
            sg += src[i + 1];
            sb += src[i + 2];
            c++;
          }
        }
        final k = y * w + x;
        final rv = sr / c;
        final gv = sg / c;
        final bv = sb / c;
        r[k] = rv;
        g[k] = gv;
        b[k] = bv;
        rawLuma[k] = (rv * 3 + gv * 6 + bv) / 10;
      }
    }
  }

  // --- 2. Closing removes ink/lines without blurring paper-to-desk edges -----
  final close = math.max(2, (math.max(w, h) * 0.013).round());
  final morphBuf = Float32List(n);
  final deque = Int32List(math.max(w, h) + 1);
  for (final ch in [r, g, b]) {
    _morphFast(ch, morphBuf, deque, w, h, close, true);
    _morphFast(ch, morphBuf, deque, w, h, close, false);
  }

  final luma = Float32List(n);
  final sat = Float32List(n);
  for (var i = 0; i < n; i++) {
    final rv = r[i], gv = g[i], bv = b[i];
    luma[i] = (rv * 3 + gv * 6 + bv) / 10;
    final mx = rv > gv ? (rv > bv ? rv : bv) : (gv > bv ? gv : bv);
    final mn = rv < gv ? (rv < bv ? rv : bv) : (gv < bv ? gv : bv);
    sat[i] = mx - mn;
  }

  // Compute sharp Sobel gradient on the unblurred closed RGB so subtle
  // paper-to-light-desk steps stay crisp instead of getting smeared out.
  final grad = Float32List(n);
  final gxL = Float32List(n);
  final gyL = Float32List(n);
  for (var y = 1; y < h - 1; y++) {
    final row = y * w;
    for (var x = 1; x < w - 1; x++) {
      final k = row + x;
      var m = 0.0;
      for (final ch in [r, g, b]) {
        final gx = (ch[k - w + 1] + 2 * ch[k + 1] + ch[k + w + 1]) -
            (ch[k - w - 1] + 2 * ch[k - 1] + ch[k + w - 1]);
        final gy = (ch[k + w - 1] + 2 * ch[k + w] + ch[k + w + 1]) -
            (ch[k - w - 1] + 2 * ch[k - w] + ch[k - w + 1]);
        m += math.sqrt(gx * gx + gy * gy) / 8;
      }
      grad[k] = m;
      final lx = (luma[k - w + 1] + 2 * luma[k + 1] + luma[k + w + 1]) -
          (luma[k - w - 1] + 2 * luma[k - 1] + luma[k + w - 1]);
      final ly = (luma[k + w - 1] + 2 * luma[k + w] + luma[k + w + 1]) -
          (luma[k - w - 1] + 2 * luma[k - w] + luma[k - w + 1]);
      gxL[k] = lx / 8;
      gyL[k] = ly / 8;
    }
  }

  // Lightly smoothed RGB for flood-fill noise stability only.
  final rs = Float32List.fromList(r);
  final gs = Float32List.fromList(g);
  final bs = Float32List.fromList(b);
  final blurBuf = Float32List(n);
  _boxBlurFast(rs, blurBuf, w, h, 1);
  _boxBlurFast(gs, blurBuf, w, h, 1);
  _boxBlurFast(bs, blurBuf, w, h, 1);

  final gradFill = Float32List(n);
  for (var y = 1; y < h - 1; y++) {
    final row = y * w;
    for (var x = 1; x < w - 1; x++) {
      final k = row + x;
      var m = 0.0;
      for (final ch in [rs, gs, bs]) {
        final gx = (ch[k - w + 1] + 2 * ch[k + 1] + ch[k + w + 1]) -
            (ch[k - w - 1] + 2 * ch[k - 1] + ch[k + w - 1]);
        final gy = (ch[k + w - 1] + 2 * ch[k + w] + ch[k + w + 1]) -
            (ch[k - w - 1] + 2 * ch[k - w] + ch[k - w + 1]);
        m += math.sqrt(gx * gx + gy * gy) / 8;
      }
      gradFill[k] = m;
    }
  }

  // --- 3. Paper seeds: bright flat pixels in the middle 60% of the frame -----
  final cx0 = (w * 0.2).floor(), cx1 = (w * 0.8).ceil();
  final cy0 = (h * 0.2).floor(), cy1 = (h * 0.8).ceil();
  final centralLuma = <double>[];
  for (var y = cy0; y < cy1; y += 2) {
    for (var x = cx0; x < cx1; x += 2) {
      centralLuma.add(luma[y * w + x]);
    }
  }
  centralLuma.sort();
  if (centralLuma.isEmpty) return null;
  final brightCut = centralLuma[(centralLuma.length * 0.72).floor()];
  final seeds = <int>[];
  var seedR = 0.0, seedG = 0.0, seedB = 0.0;
  for (var y = cy0; y < cy1; y += 2) {
    for (var x = cx0; x < cx1; x += 2) {
      final k = y * w + x;
      if (luma[k] >= brightCut && grad[k] < 9) {
        seeds.add(k);
        seedR += r[k];
        seedG += g[k];
        seedB += b[k];
      }
    }
  }
  if (seeds.length < 10) return null;
  seedR /= seeds.length;
  seedG /= seeds.length;
  seedB /= seeds.length;
  final seedL = (seedR * 3 + seedG * 6 + seedB) / 10;
  final seedSum = math.max(1.0, seedR + seedG + seedB);
  final seedCr = seedR / seedSum;
  final seedCg = seedG / seedSum;
  final seedSat = math.max(seedR, math.max(seedG, seedB)) -
      math.min(seedR, math.min(seedG, seedB));

  // Ink mask: only pixels whose closed background is low-saturation paper,
  // preventing wood grain or patterned fabric from counting as document text.
  final ink = Uint8List(n);
  var totalInk = 0;
  final inkMaxSat = seedSat + 34.0;
  for (var i = 0; i < n; i++) {
    if (sat[i] > inkMaxSat) continue;
    final lv = luma[i];
    if (lv < seedL * 0.25) continue;
    final drop = lv - rawLuma[i];
    final relDrop = drop / math.max(25.0, lv);
    if (drop > 20 && relDrop > 0.22) {
      ink[i] = 1;
      totalInk++;
    }
  }
  // Blur-tolerant fallback when camera shake smears thin handwriting strokes.
  if (totalInk < 80) {
    for (var i = 0; i < n; i++) {
      if (ink[i] == 1 || sat[i] > inkMaxSat) continue;
      final lv = luma[i];
      if (lv < seedL * 0.25) continue;
      final drop = lv - rawLuma[i];
      final relDrop = drop / math.max(25.0, lv);
      if (drop > 11 && relDrop > 0.12) {
        ink[i] = 1;
        totalInk++;
      }
    }
  }

  final queue = Int32List(n);
  final openBuf = Float32List(n);
  final seenMasks = <Uint8List>[];
  final openRadius = math.max(2, (math.max(w, h) * 0.008).round());
  final ctx = _DetectContext(
    w: w,
    h: h,
    r: r,
    g: g,
    b: b,
    luma: luma,
    sat: sat,
    grad: grad,
    gxL: gxL,
    gyL: gyL,
    ink: ink,
    totalInk: totalInk,
    seedL: seedL,
    seedSat: seedSat,
    seedCr: seedCr,
    seedCg: seedCg,
  );

  _Candidate? best;
  void consider(List<Point>? rawQuad, double maskFill, {bool snap = true}) {
    if (rawQuad == null) return;
    final q = snap ? _snapEdges(rawQuad, ctx) : rawQuad;
    final cand = _scoreCandidate(q, maskFill, ctx);
    if (cand == null) return;
    if (best == null || cand.score > best!.score) best = cand;
  }

  // --- Family A: Multi-threshold edge-stopping flood fill --------------------
  for (final cfg in const [
    (thr: 8.5, chroma: 0.045),
    (thr: 13.0, chroma: 0.065),
    (thr: 20.0, chroma: 0.11),
    (thr: 34.0, chroma: 0.22),
  ]) {
    final mask = _grow(
      w: w,
      h: h,
      seeds: seeds,
      queue: queue,
      grad: gradFill,
      luma: luma,
      r: rs,
      g: gs,
      b: bs,
      threshold: cfg.thr,
      minLuma: math.max(36.0, seedL * 0.28),
      seedCr: seedCr,
      seedCg: seedCg,
      seedSat: seedSat,
      chromaTol: cfg.chroma,
    );
    final extracted = _quadFromMask(
      mask,
      seeds,
      w,
      h,
      openRadius,
      openBuf,
      morphBuf,
      deque,
      seenMasks,
    );
    if (extracted != null) consider(extracted.corners, extracted.fill);
  }

  // --- Family B: Shadow-tolerant luminance & low-saturation paper masks ------
  // Crosses sharp or strongly tinted hand shadows that block gradient flood
  // fill (e.g. sharp hand shadow, warm lamp + cool shadow, dark-desk receipt).
  final paperMask1 = Uint8List(n);
  final paperMask2 = Uint8List(n);
  final paperMask3 = Uint8List(n);
  final minL1 = math.max(38.0, seedL * 0.28);
  final minL2 = math.max(45.0, seedL * 0.42);
  final minL3 = math.max(38.0, seedL * 0.34);
  final maxSat1 = seedSat + 34.0;
  final maxSat2 = math.max(36.0, seedSat + 18.0);
  for (var i = 0; i < n; i++) {
    final lv = luma[i];
    final sv = sat[i];
    // Reject saturated desks (wood, fabric, skin) while accepting neutral
    // shadowed paper as well as warm-lamp lit paper.
    if (lv >= minL1 && sv <= maxSat1) paperMask1[i] = 1;
    if (lv >= minL2 && sv <= maxSat1 + 24.0) paperMask2[i] = 1;
    // Stricter chroma check separates cream/shadowed paper from beige wood.
    if (lv >= minL3 && sv <= maxSat2) {
      final sum = math.max(1.0, r[i] + g[i] + b[i]);
      final warmDesk = (r[i] - b[i]) > 14 && lv < seedL * 0.80;
      final dcr = r[i] / sum - seedCr;
      final dcg = g[i] / sum - seedCg;
      if (!warmDesk || math.sqrt(dcr * dcr + dcg * dcg) < 0.04) {
        paperMask3[i] = 1;
      }
    }
  }
  for (final pm in [paperMask1, paperMask2, paperMask3]) {
    final extracted = _quadFromMask(
      pm,
      seeds,
      w,
      h,
      openRadius,
      openBuf,
      morphBuf,
      deque,
      seenMasks,
    );
    if (extracted != null) consider(extracted.corners, extracted.fill);
  }

  // --- Family C: Straight-edge RANSAC quad finder ----------------------------
  // Finds low-contrast paper boundaries (such as white paper on a light gray
  // table) where luminance flood fill leaks or stops early on a soft shadow.
  final lineQuad = _detectByStraightEdges(ctx);
  if (lineQuad != null) {
    consider(lineQuad, 0.96, snap: true);
  }

  if (best == null) return null;
  final q = best!.corners;
  return [
    for (final p in q)
      Point(
        (p.x / (w - 1)).clamp(0.0, 1.0),
        (p.y / (h - 1)).clamp(0.0, 1.0),
      ),
  ];
}

class _DetectContext {
  final int w;
  final int h;
  final Float32List r;
  final Float32List g;
  final Float32List b;
  final Float32List luma;
  final Float32List sat;
  final Float32List grad;
  final Float32List gxL;
  final Float32List gyL;
  final Uint8List ink;
  final int totalInk;
  final double seedL;
  final double seedSat;
  final double seedCr;
  final double seedCg;

  const _DetectContext({
    required this.w,
    required this.h,
    required this.r,
    required this.g,
    required this.b,
    required this.luma,
    required this.sat,
    required this.grad,
    required this.gxL,
    required this.gyL,
    required this.ink,
    required this.totalInk,
    required this.seedL,
    required this.seedSat,
    required this.seedCr,
    required this.seedCg,
  });
}

class _Candidate {
  final List<Point> corners;
  final double score;
  const _Candidate(this.corners, this.score);
}

/// O(N) separable running max (dilate) or min (erode) using a monotonic deque.
void _morphFast(
  Float32List ch,
  Float32List tmp,
  Int32List deque,
  int w,
  int h,
  int radius,
  bool dilate,
) {
  for (var y = 0; y < h; y++) {
    final row = y * w;
    var head = 0, tail = 0;
    for (var x = 0; x < w + radius; x++) {
      if (x < w) {
        final v = ch[row + x];
        while (tail > head &&
            (dilate ? ch[row + deque[tail - 1]] <= v : ch[row + deque[tail - 1]] >= v)) {
          tail--;
        }
        deque[tail++] = x;
      }
      final outX = x - radius;
      if (outX >= 0) {
        while (tail > head && deque[head] < outX - radius) {
          head++;
        }
        tmp[row + outX] = ch[row + deque[head]];
      }
    }
  }
  for (var x = 0; x < w; x++) {
    var head = 0, tail = 0;
    for (var y = 0; y < h + radius; y++) {
      if (y < h) {
        final v = tmp[y * w + x];
        while (tail > head &&
            (dilate
                ? tmp[deque[tail - 1] * w + x] <= v
                : tmp[deque[tail - 1] * w + x] >= v)) {
          tail--;
        }
        deque[tail++] = y;
      }
      final outY = y - radius;
      if (outY >= 0) {
        while (tail > head && deque[head] < outY - radius) {
          head++;
        }
        ch[outY * w + x] = tmp[deque[head] * w + x];
      }
    }
  }
}

/// O(N) separable box blur using a sliding sum.
void _boxBlurFast(
  Float32List ch,
  Float32List tmp,
  int w,
  int h,
  int radius,
) {
  for (var y = 0; y < h; y++) {
    final row = y * w;
    var sum = 0.0;
    var count = 0;
    for (var x = 0; x <= math.min(radius, w - 1); x++) {
      sum += ch[row + x];
      count++;
    }
    for (var x = 0; x < w; x++) {
      tmp[row + x] = sum / count;
      final removeX = x - radius;
      if (removeX >= 0) {
        sum -= ch[row + removeX];
        count--;
      }
      final addX = x + radius + 1;
      if (addX < w) {
        sum += ch[row + addX];
        count++;
      }
    }
  }
  for (var x = 0; x < w; x++) {
    var sum = 0.0;
    var count = 0;
    for (var y = 0; y <= math.min(radius, h - 1); y++) {
      sum += tmp[y * w + x];
      count++;
    }
    for (var y = 0; y < h; y++) {
      ch[y * w + x] = sum / count;
      final removeY = y - radius;
      if (removeY >= 0) {
        sum -= tmp[removeY * w + x];
        count--;
      }
      final addY = y + radius + 1;
      if (addY < h) {
        sum += tmp[addY * w + x];
        count++;
      }
    }
  }
}

Uint8List _grow({
  required int w,
  required int h,
  required List<int> seeds,
  required Int32List queue,
  required Float32List grad,
  required Float32List luma,
  required Float32List r,
  required Float32List g,
  required Float32List b,
  required double threshold,
  required double minLuma,
  required double seedCr,
  required double seedCg,
  required double seedSat,
  required double chromaTol,
}) {
  final n = w * h;
  final mask = Uint8List(n);
  var head = 0, tail = 0;

  bool accept(int k) {
    if (grad[k] > threshold) return false;
    if (luma[k] < minLuma) return false;
    final sum = math.max(1.0, r[k] + g[k] + b[k]);
    final dcr = r[k] / sum - seedCr;
    final dcg = g[k] / sum - seedCg;
    if (math.sqrt(dcr * dcr + dcg * dcg) > chromaTol) return false;
    final sat = math.max(r[k], math.max(g[k], b[k])) -
        math.min(r[k], math.min(g[k], b[k]));
    if (sat > seedSat + 38) return false;
    return true;
  }

  for (final s in seeds) {
    if (mask[s] == 0) {
      mask[s] = 1;
      queue[tail++] = s;
    }
  }
  while (head < tail) {
    final k = queue[head++];
    final x = k % w;
    final y = k ~/ w;
    if (x > 0 && mask[k - 1] == 0 && accept(k - 1)) {
      mask[k - 1] = 1;
      queue[tail++] = k - 1;
    }
    if (x < w - 1 && mask[k + 1] == 0 && accept(k + 1)) {
      mask[k + 1] = 1;
      queue[tail++] = k + 1;
    }
    if (y > 0 && mask[k - w] == 0 && accept(k - w)) {
      mask[k - w] = 1;
      queue[tail++] = k - w;
    }
    if (y < h - 1 && mask[k + w] == 0 && accept(k + w)) {
      mask[k + w] = 1;
      queue[tail++] = k + w;
    }
  }

  // Dilate once to step back to the true edge pixel.
  final grown = Uint8List.fromList(mask);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final k = y * w + x;
      if (mask[k] == 1) continue;
      if ((x > 0 && mask[k - 1] == 1) ||
          (x < w - 1 && mask[k + 1] == 1) ||
          (y > 0 && mask[k - w] == 1) ||
          (y < h - 1 && mask[k + w] == 1)) {
        grown[k] = 1;
      }
    }
  }
  return grown;
}

Uint8List _open(
  Uint8List mask,
  int w,
  int h,
  int radius,
  Float32List openBuf,
  Float32List morphBuf,
  Int32List deque,
) {
  final n = w * h;
  for (var i = 0; i < n; i++) {
    openBuf[i] = mask[i].toDouble();
  }
  _morphFast(openBuf, morphBuf, deque, w, h, radius, false);
  _morphFast(openBuf, morphBuf, deque, w, h, radius, true);
  final out = Uint8List(n);
  for (var i = 0; i < n; i++) {
    out[i] = openBuf[i] > 0.5 ? 1 : 0;
  }
  return out;
}

void _fillHoles(Uint8List mask, int w, int h) {
  final outside = Uint8List(w * h);
  final queue = Int32List(w * h);
  var head = 0, tail = 0;
  void push(int k) {
    if (mask[k] == 0 && outside[k] == 0) {
      outside[k] = 1;
      queue[tail++] = k;
    }
  }

  for (var x = 0; x < w; x++) {
    push(x);
    push((h - 1) * w + x);
  }
  for (var y = 0; y < h; y++) {
    push(y * w);
    push(y * w + w - 1);
  }
  while (head < tail) {
    final k = queue[head++];
    final x = k % w;
    final y = k ~/ w;
    if (x > 0) push(k - 1);
    if (x < w - 1) push(k + 1);
    if (y > 0) push(k - w);
    if (y < h - 1) push(k + w);
  }
  for (var i = 0; i < mask.length; i++) {
    if (mask[i] == 0 && outside[i] == 0) mask[i] = 1;
  }
}

/// Keeps the 4-connected component containing the most bright paper seeds
/// (falling back to largest area).
Uint8List _seedComponent(Uint8List mask, List<int> seeds, int w, int h) {
  final isSeed = Uint8List(w * h);
  for (final s in seeds) {
    isSeed[s] = 1;
  }
  final label = Int32List(w * h);
  final queue = Int32List(w * h);
  var bestLabel = 0, bestSeeds = -1, bestSize = 0, next = 0;
  for (var s = 0; s < mask.length; s++) {
    if (mask[s] == 0 || label[s] != 0) continue;
    next++;
    var head = 0, tail = 0, sCount = 0;
    label[s] = next;
    queue[tail++] = s;
    if (isSeed[s] == 1) sCount++;
    while (head < tail) {
      final k = queue[head++];
      final x = k % w;
      final y = k ~/ w;
      void visit(int j) {
        if (mask[j] == 1 && label[j] == 0) {
          label[j] = next;
          queue[tail++] = j;
          if (isSeed[j] == 1) sCount++;
        }
      }

      if (x > 0) visit(k - 1);
      if (x < w - 1) visit(k + 1);
      if (y > 0) visit(k - w);
      if (y < h - 1) visit(k + w);
    }
    if (sCount > bestSeeds || (sCount == bestSeeds && tail > bestSize)) {
      bestSeeds = sCount;
      bestSize = tail;
      bestLabel = next;
    }
  }
  final out = Uint8List(w * h);
  for (var i = 0; i < out.length; i++) {
    if (label[i] == bestLabel && bestLabel != 0) out[i] = 1;
  }
  return out;
}

double _cross(Point o, Point a, Point b) =>
    (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);

List<Point> _convexHull(List<Point> pts) {
  final p = List<Point>.from(pts)
    ..sort((a, b) => a.x != b.x ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
  if (p.length < 3) return p;
  final lower = <Point>[];
  for (final q in p) {
    while (lower.length >= 2 &&
        _cross(lower[lower.length - 2], lower.last, q) <= 0) {
      lower.removeLast();
    }
    lower.add(q);
  }
  final upper = <Point>[];
  for (final q in p.reversed) {
    while (upper.length >= 2 &&
        _cross(upper[upper.length - 2], upper.last, q) <= 0) {
      upper.removeLast();
    }
    upper.add(q);
  }
  lower.removeLast();
  upper.removeLast();
  return [...lower, ...upper];
}

double _polyArea(List<Point> q) {
  var a = 0.0;
  for (var i = 0; i < q.length; i++) {
    final p0 = q[i];
    final p1 = q[(i + 1) % q.length];
    a += p0.x * p1.y - p1.x * p0.y;
  }
  return a.abs() / 2;
}

List<int> _maxQuad(List<Point> hull) {
  final m = hull.length;
  int argBest(double Function(Point) f) {
    var bi = 0;
    var bv = -double.infinity;
    for (var i = 0; i < m; i++) {
      final v = f(hull[i]);
      if (v > bv) {
        bv = v;
        bi = i;
      }
    }
    return bi;
  }

  final idx = [
    argBest((p) => -(p.x + p.y)), // tl
    argBest((p) => p.x - p.y), // tr
    argBest((p) => p.x + p.y), // br
    argBest((p) => p.y - p.x), // bl
  ];
  double quadArea4(List<int> id) {
    final p0 = hull[id[0]];
    final p1 = hull[id[1]];
    final p2 = hull[id[2]];
    final p3 = hull[id[3]];
    final a = (p0.x * p1.y - p1.x * p0.y) +
        (p1.x * p2.y - p2.x * p1.y) +
        (p2.x * p3.y - p3.x * p2.y) +
        (p3.x * p0.y - p0.x * p3.y);
    return a.abs() * 0.5;
  }

  var cur = quadArea4(idx);
  for (var iter = 0; iter < 12; iter++) {
    var improved = false;
    for (var c = 0; c < 4; c++) {
      final saved = idx[c];
      var bestI = saved;
      for (var i = 0; i < m; i++) {
        idx[c] = i;
        final a = quadArea4(idx);
        if (a > cur + 1e-6) {
          cur = a;
          bestI = i;
          improved = true;
        }
      }
      idx[c] = bestI;
    }
    if (!improved) break;
  }
  return idx;
}

({double nx, double ny, double c})? _fitLine(List<Point> pts) {
  if (pts.length < 6) return null;
  var mx = 0.0, my = 0.0;
  for (final p in pts) {
    mx += p.x;
    my += p.y;
  }
  mx /= pts.length;
  my /= pts.length;
  var sxx = 0.0, syy = 0.0, sxy = 0.0;
  for (final p in pts) {
    final dx = p.x - mx;
    final dy = p.y - my;
    sxx += dx * dx;
    syy += dy * dy;
    sxy += dx * dy;
  }
  final theta = 0.5 * math.atan2(2 * sxy, sxx - syy);
  final nx = -math.sin(theta);
  final ny = math.cos(theta);
  return (nx: nx, ny: ny, c: nx * mx + ny * my);
}

Point? _intersect(({double nx, double ny, double c}) a,
    ({double nx, double ny, double c}) b) {
  final det = a.nx * b.ny - a.ny * b.nx;
  if (det.abs() < 1e-9) return null;
  return Point((a.c * b.ny - a.ny * b.c) / det, (a.nx * b.c - a.c * b.nx) / det);
}

({List<Point> corners, double fill})? _quadFromMask(
  Uint8List rawMask,
  List<int> seeds,
  int w,
  int h,
  int openRadius,
  Float32List openBuf,
  Float32List morphBuf,
  Int32List deque,
  List<Uint8List> seenMasks,
) {
  var mask = _seedComponent(rawMask, seeds, w, h);
  _fillHoles(mask, w, h);

  final len = w * h;
  var fgCount = 0;
  for (var i = 0; i < len; i++) {
    fgCount += mask[i];
  }
  if (fgCount < len * 0.12) return null;

  final maxDiff = math.max(8, (len >> 2) ~/ 500);
  for (final prev in seenMasks) {
    var diff = 0;
    for (var i = 0; i < len; i += 4) {
      if (mask[i] != prev[i]) {
        diff++;
        if (diff > maxDiff) break;
      }
    }
    if (diff <= maxDiff) return null;
  }
  seenMasks.add(mask);

  mask = _open(mask, w, h, openRadius, openBuf, morphBuf, deque);
  mask = _seedComponent(mask, seeds, w, h);

  var regionArea = 0;
  final boundary = <Point>[];
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final k = y * w + x;
      if (mask[k] == 0) continue;
      regionArea++;
      final edge = x == 0 ||
          y == 0 ||
          x == w - 1 ||
          y == h - 1 ||
          mask[k - 1] == 0 ||
          mask[k + 1] == 0 ||
          mask[k - w] == 0 ||
          mask[k + w] == 0;
      if (edge) boundary.add(Point(x.toDouble(), y.toDouble()));
    }
  }
  final total = w * h;
  if (regionArea < total * 0.12 || boundary.length < 40) return null;

  final hull = _convexHull(boundary);
  if (hull.length < 4) return null;
  final qi = _maxQuad(hull);
  var quad = [for (final i in qi) hull[i]];

  // Refine each side with a trimmed TLS line fit through boundary points.
  final diag = math.sqrt(w * w + h * h.toDouble());
  final lines = <({double nx, double ny, double c})>[];
  for (var s = 0; s < 4; s++) {
    final a = quad[s];
    final c = quad[(s + 1) % 4];
    final dx = c.x - a.x;
    final dy = c.y - a.y;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 8) return null;
    final ux = dx / len, uy = dy / len;
    var tol = diag * 0.025;
    var line = (nx: -uy, ny: ux, c: -uy * a.x + ux * a.y);
    for (var pass = 0; pass < 3; pass++) {
      final near = <Point>[];
      for (final p in boundary) {
        final t = ((p.x - a.x) * ux + (p.y - a.y) * uy) / len;
        if (t < 0.08 || t > 0.92) continue;
        final d = (line.nx * p.x + line.ny * p.y - line.c).abs();
        if (d <= tol) near.add(p);
      }
      final fit = _fitLine(near);
      if (fit == null) break;
      line = fit.nx * line.nx + fit.ny * line.ny >= 0
          ? fit
          : (nx: -fit.nx, ny: -fit.ny, c: -fit.c);
      tol = math.max(1.5, tol * 0.5);
    }
    lines.add(line);
  }
  final refined = <Point>[];
  for (var i = 0; i < 4; i++) {
    final p = _intersect(lines[(i + 3) % 4], lines[i]);
    if (p == null) return null;
    refined.add(p);
  }
  var ok = true;
  for (var i = 0; i < 4; i++) {
    final dx = refined[i].x - quad[i].x;
    final dy = refined[i].y - quad[i].y;
    if (math.sqrt(dx * dx + dy * dy) > diag * 0.08) ok = false;
    if (refined[i].x < -0.05 * w ||
        refined[i].x > 1.05 * w ||
        refined[i].y < -0.05 * h ||
        refined[i].y > 1.05 * h) {
      ok = false;
    }
  }
  if (ok) {
    quad = [
      for (final p in refined)
        Point(p.x.clamp(0.0, w - 1.0), p.y.clamp(0.0, h - 1.0)),
    ];
  }

  final quadArea = _polyArea(quad);
  if (quadArea < total * 0.12) return null;
  final fill = math.min(1.0, regionArea / quadArea);
  if (fill < 0.78) return null;

  return (corners: quad, fill: fill);
}

/// Family C: casts inward rays from all four borders looking for a sharp
/// step from darker background onto brighter paper, then fits each side with
/// RANSAC + TLS. Excels on low-contrast light desks where flood fills leak.
List<Point>? _detectByStraightEdges(_DetectContext ctx) {
  final w = ctx.w;
  final h = ctx.h;
  final luma = ctx.luma;
  final gxL = ctx.gxL;
  final gyL = ctx.gyL;
  final grad = ctx.grad;
  final seedL = ctx.seedL;

  ({double nx, double ny, double c})? findSide({
    required bool vertical,
    required bool reverse,
  }) {
    final span = vertical ? h : w;
    final depth = vertical ? w : h;
    const rays = 56;
    final maxD = (depth * 0.42).floor();
    final step = math.max(2, (depth * 0.008).round());
    final pts = <Point>[];

    for (var i = 0; i < rays; i++) {
      final t = (span * (0.10 + 0.80 * (i + 0.5) / rays)).floor();
      // Directional derivative pointing inward (desk -> paper should be > 0).
      var bestScore = 0.0;
      var bestD = -1;
      final borderIdx = vertical
          ? t * w + (reverse ? w - 2 : 1)
          : (reverse ? h - 2 : 1) * w + t;
      final borderL = luma[borderIdx];
      // Skip rays whose border already sits on bright paper (cut-off edge).
      if (borderL > seedL * 0.90) continue;

      for (var d = 2; d < maxD; d++) {
        final pos = reverse ? depth - 1 - d : d;
        final x = vertical ? pos : t;
        final y = vertical ? t : pos;
        if (x < step || x >= w - step || y < step || y >= h - step) continue;
        final k = y * w + x;
        final dirG = vertical ? (reverse ? -gxL[k] : gxL[k]) : (reverse ? -gyL[k] : gyL[k]);
        if (dirG < 3.0) continue;
        final inX = vertical ? (reverse ? x - step : x + step) : x;
        final inY = vertical ? y : (reverse ? y - step : y + step);
        final outX = vertical ? (reverse ? x + step : x - step) : x;
        final outY = vertical ? y : (reverse ? y + step : y - step);
        final inL = luma[inY * w + inX];
        final outL = luma[outY * w + outX];
        final rise = inL - outL;
        if (rise < 14) continue;
        // Prefer sharp transitions whose outside matches the local border and
        // whose inside reaches paper brightness (or shadowed paper).
        final borderMatch = (outL - borderL).abs();
        if (borderMatch > 55) continue;
        final score = grad[k] + rise * 0.45 - borderMatch * 0.35 - (d / depth) * 14;
        if (score > bestScore) {
          bestScore = score;
          bestD = pos;
        }
      }
      if (bestD >= 0) {
        pts.add(vertical
            ? Point(bestD.toDouble(), t.toDouble())
            : Point(t.toDouble(), bestD.toDouble()));
      }
    }
    if (pts.length < rays * 0.35) return null;

    // RANSAC line fit (rejects thumb notches and shadow segments).
    final tol = math.max(1.8, depth * 0.008);
    var bestHits = 0;
    ({double nx, double ny, double c})? bestLine;
    for (var i = 0; i < pts.length; i += 2) {
      for (var j = i + 6; j < pts.length; j += 2) {
        final dx = pts[j].x - pts[i].x;
        final dy = pts[j].y - pts[i].y;
        final len = math.sqrt(dx * dx + dy * dy);
        if (len < span * 0.12) continue;
        final nx = -dy / len;
        final ny = dx / len;
        // Keep side roughly aligned with the expected horizontal/vertical axis.
        if (vertical && ny.abs() > 0.42) continue;
        if (!vertical && nx.abs() > 0.42) continue;
        final c = nx * pts[i].x + ny * pts[i].y;
        var hits = 0;
        for (final p in pts) {
          if ((nx * p.x + ny * p.y - c).abs() <= tol) hits++;
        }
        if (hits > bestHits) {
          bestHits = hits;
          bestLine = (nx: nx, ny: ny, c: c);
        }
      }
    }
    if (bestLine == null || bestHits < rays * 0.30) return null;
    final inliers = [
      for (final p in pts)
        if ((bestLine.nx * p.x + bestLine.ny * p.y - bestLine.c).abs() <= tol) p,
    ];
    return _fitLine(inliers) ?? bestLine;
  }

  final left = findSide(vertical: true, reverse: false);
  final right = findSide(vertical: true, reverse: true);
  final top = findSide(vertical: false, reverse: false);
  final bottom = findSide(vertical: false, reverse: true);
  if (left == null || right == null || top == null || bottom == null) return null;

  final pts = [
    _intersect(left, top),
    _intersect(right, top),
    _intersect(right, bottom),
    _intersect(left, bottom),
  ];
  if (pts.any((p) => p == null)) return null;
  final out = [for (final p in pts) p!];
  for (final p in out) {
    if (p.x < -0.05 * w ||
        p.x > 1.05 * w ||
        p.y < -0.05 * h ||
        p.y > 1.05 * h) {
      return null;
    }
  }
  return [
    for (final p in out)
      Point(p.x.clamp(0.0, w - 1.0), p.y.clamp(0.0, h - 1.0)),
  ];
}

/// Snaps each non-border side of [quad] onto the strongest nearby RGB gradient
/// ridge where the inside is brighter/paper-like compared to the outside.
List<Point> _snapEdges(List<Point> quad, _DetectContext ctx) {
  final w = ctx.w;
  final h = ctx.h;
  final grad = ctx.grad;
  final luma = ctx.luma;
  final diag = math.sqrt(w * w + h * h.toDouble());
  final maxSearch = math.max(4, (math.min(w, h) * 0.032).round());
  final lines = <({double nx, double ny, double c})>[];
  final cx = (quad[0].x + quad[1].x + quad[2].x + quad[3].x) * 0.25;
  final cy = (quad[0].y + quad[1].y + quad[2].y + quad[3].y) * 0.25;

  for (var s = 0; s < 4; s++) {
    final a = quad[s];
    final b = quad[(s + 1) % 4];
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 12) return quad;
    var nx = -dy / len;
    var ny = dx / len;
    // Point normal inward toward the quad centroid.
    if (nx * (cx - a.x) + ny * (cy - a.y) < 0) {
      nx = -nx;
      ny = -ny;
    }
    final fallback = (nx: nx, ny: ny, c: nx * a.x + ny * a.y);

    // Keep sides pinned directly to the frame edge as-is.
    if (_isBorderSide(a, b, w, h)) {
      lines.add(fallback);
      continue;
    }

    final samples = <Point>[];
    for (var i = 0; i < 32; i++) {
      final t = 0.12 + 0.76 * i / 31;
      final bx = a.x + t * dx;
      final by = a.y + t * dy;
      var bestG = 4.0;
      Point? bestPt;
      for (var d = -maxSearch; d <= maxSearch; d++) {
        final px = (bx + d * nx).round();
        final py = (by + d * ny).round();
        if (px < 2 || px >= w - 2 || py < 2 || py >= h - 2) continue;
        final k = py * w + px;
        final g = grad[k] - d.abs() * 0.35;
        if (g <= bestG) continue;
        final ix = (px + 3 * nx).round().clamp(0, w - 1);
        final iy = (py + 3 * ny).round().clamp(0, h - 1);
        final ox = (px - 3 * nx).round().clamp(0, w - 1);
        final oy = (py - 3 * ny).round().clamp(0, h - 1);
        if (luma[iy * w + ix] >= luma[oy * w + ox] + 4) {
          bestG = g;
          bestPt = Point(px.toDouble(), py.toDouble());
        }
      }
      if (bestPt != null) samples.add(bestPt);
    }

    if (samples.length < 10) {
      lines.add(fallback);
      continue;
    }
    var line = fallback;
    var tol = math.max(2.0, maxSearch * 0.45);
    for (var pass = 0; pass < 3; pass++) {
      final near = [
        for (final p in samples)
          if ((line.nx * p.x + line.ny * p.y - line.c).abs() <= tol) p,
      ];
      final fit = _fitLine(near);
      if (fit == null) break;
      line = fit.nx * line.nx + fit.ny * line.ny >= 0
          ? fit
          : (nx: -fit.nx, ny: -fit.ny, c: -fit.c);
      tol = math.max(1.2, tol * 0.5);
    }
    lines.add(line);
  }

  final out = <Point>[];
  for (var i = 0; i < 4; i++) {
    final p = _intersect(lines[(i + 3) % 4], lines[i]);
    if (p == null) return quad;
    final dx = p.x - quad[i].x;
    final dy = p.y - quad[i].y;
    if (math.sqrt(dx * dx + dy * dy) > diag * 0.05) return quad;
    out.add(Point(p.x.clamp(0.0, w - 1.0), p.y.clamp(0.0, h - 1.0)));
  }
  return out;
}

bool _isBorderSide(Point a, Point b, int w, int h) {
  final epsX = w * 0.015;
  final epsY = h * 0.015;
  return (a.x <= epsX && b.x <= epsX) ||
      (a.x >= w - 1 - epsX && b.x >= w - 1 - epsX) ||
      (a.y <= epsY && b.y <= epsY) ||
      (a.y >= h - 1 - epsY && b.y >= h - 1 - epsY);
}

bool _pointInQuad(double x, double y, List<Point> q) {
  for (var i = 0; i < 4; i++) {
    if (_cross(q[i], q[(i + 1) % 4], Point(x, y)) < 0) return false;
  }
  return true;
}

/// Unified document-aware scorer shared across all candidate families.
_Candidate? _scoreCandidate(List<Point> quad, double maskFill, _DetectContext ctx) {
  final w = ctx.w;
  final h = ctx.h;
  final total = w * h;

  // Ignore leaked full-frame candidates so real inner quads always win.
  final cornersRef = [
    const Point(0, 0),
    Point(w - 1.0, 0),
    Point(w - 1.0, h - 1.0),
    Point(0, h - 1.0),
  ];
  var maxOff = 0.0;
  for (var i = 0; i < 4; i++) {
    final d = math.max((quad[i].x - cornersRef[i].x).abs() / w,
        (quad[i].y - cornersRef[i].y).abs() / h);
    maxOff = math.max(maxOff, d);
  }
  if (maxOff < 0.015) return null;

  // Validate convexity and interior angles.
  for (var i = 0; i < 4; i++) {
    final p0 = quad[(i + 3) % 4];
    final p1 = quad[i];
    final p2 = quad[(i + 1) % 4];
    if (_cross(p0, p1, p2) <= 0) return null;
    final ax = p0.x - p1.x, ay = p0.y - p1.y;
    final bx = p2.x - p1.x, by = p2.y - p1.y;
    final cosA = (ax * bx + ay * by) /
        math.max(1e-9, math.sqrt(ax * ax + ay * ay) * math.sqrt(bx * bx + by * by));
    if (cosA.abs() > 0.64) return null; // outside ~50°..130°
  }

  final quadArea = _polyArea(quad);
  if (quadArea < total * 0.12) return null;

  double len(int i) {
    final a = quad[i], b = quad[(i + 1) % 4];
    return math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
  }

  final r1 = math.min(len(0), len(2)) / math.max(len(0), len(2));
  final r2 = math.min(len(1), len(3)) / math.max(len(1), len(3));
  if (r1 < 0.48 || r2 < 0.48) return null;

  // 1. Fraction of document ink strokes contained inside the quad.
  //    Crushes candidates that accidentally crop along a shadow edge!
  var inkCapture = 1.0;
  if (ctx.totalInk >= 40) {
    var inside = 0;
    var step = 2;
    for (var y = 0; y < h; y += step) {
      final row = y * w;
      for (var x = 0; x < w; x += step) {
        if (ctx.ink[row + x] == 1 && _pointInQuad(x.toDouble(), y.toDouble(), quad)) {
          inside++;
        }
      }
    }
    final approxTotal = ctx.totalInk / (step * step);
    inkCapture = (inside / math.max(1.0, approxTotal)).clamp(0.0, 1.0);
  }
  if (inkCapture < 0.72) return null;

  // 2. Perimeter edge contrast & sharpness (skipping clipped frame sides).
  //    Crushes leaked quads whose edges cut across flat background!
  final cx = (quad[0].x + quad[1].x + quad[2].x + quad[3].x) * 0.25;
  final cy = (quad[0].y + quad[1].y + quad[2].y + quad[3].y) * 0.25;
  var sideScores = 0.0;
  var nonBorder = 0;
  for (var s = 0; s < 4; s++) {
    final a = quad[s];
    final b = quad[(s + 1) % 4];
    if (_isBorderSide(a, b, w, h)) continue;
    nonBorder++;
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final l = math.sqrt(dx * dx + dy * dy);
    var nx = -dy / l;
    var ny = dx / l;
    if (nx * (cx - a.x) + ny * (cy - a.y) < 0) {
      nx = -nx;
      ny = -ny;
    }
    var supported = 0;
    var totalPts = 0;
    var gradSum = 0.0;
    for (var i = 0; i < 28; i++) {
      final t = 0.08 + 0.84 * i / 27;
      final px = a.x + t * dx;
      final py = a.y + t * dy;
      final ix = (px + 4 * nx).round();
      final iy = (py + 4 * ny).round();
      final ox = (px - 4 * nx).round();
      final oy = (py - 4 * ny).round();
      if (ix < 0 || ix >= w || iy < 0 || iy >= h) {
        continue;
      }
      final cox = ox.clamp(0, w - 1);
      final coy = oy.clamp(0, h - 1);
      if ((cox - ix).abs() + (coy - iy).abs() < 2) {
        continue;
      }
      totalPts++;
      final ik = iy * w + ix;
      final ok = coy * w + cox;
      final diff = (ctx.r[ik] - ctx.r[ok]).abs() +
          (ctx.g[ik] - ctx.g[ok]).abs() +
          (ctx.b[ik] - ctx.b[ok]).abs();
      final inL = ctx.luma[ik];
      final outL = ctx.luma[ok];
      if (diff >= 22 && inL >= outL - 12) supported++;
      // Local peak gradient within ±2px along normal.
      var pk = 0.0;
      for (var d = -2; d <= 2; d++) {
        final gx = (px + d * nx).round().clamp(1, w - 2);
        final gy = (py + d * ny).round().clamp(1, h - 2);
        final gv = ctx.grad[gy * w + gx];
        if (gv > pk) pk = gv;
      }
      gradSum += pk;
    }
    if (totalPts > 0) {
      final frac = supported / totalPts;
      final avgGrad = (gradSum / totalPts).clamp(0.0, 60.0) / 60.0;
      sideScores += 0.65 * frac + 0.35 * avgGrad;
    }
  }
  final edgeQuality = nonBorder > 0 ? sideScores / nonBorder : 0.0;
  if (nonBorder > 0 && edgeQuality < 0.30) return null;

  // Favor: capturing all ink > tight real edges > clean mask fill > right shape.
  // Slightly prefer tighter area only when inkCapture and edgeQuality match.
  final areaFrac = quadArea / total;
  final score = math.pow(inkCapture, 5) *
      math.pow(edgeQuality + 0.15, 2) *
      math.pow(maskFill, 3) *
      (0.75 + 0.25 * r1 * r2) *
      (0.65 + 0.35 * math.sqrt(areaFrac));
  return _Candidate(quad, score.toDouble());
}
