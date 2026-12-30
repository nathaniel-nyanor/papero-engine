import 'dart:math' as math;
import 'dart:typed_data';

import 'alignment.dart';
import 'clean.dart';
import 'defaults.dart';
import 'projection.dart';
import 'registration.dart';
import 'tone.dart';
import 'types.dart';

({double angle, double shift, double fit}) position(
  Analysis analysis,
  Adjustments options, [
  PageOverride override = const PageOverride(),
]) {
  final angle = override.angle ?? (options.straighten ? analysis.angle : 0.0);
  final frame = analysis.stock?.frame;
  final paperCenter = frame != null && options.match && analysis.box != null
      ? (1 - frame.left - frame.right) * 50
      : 0.0;
  final shift = override.shift ??
      (options.center
          ? (angle != 0 ? analysis.shift : analysis.unrotatedShift)
          : paperCenter);
  final turn = angle.abs() * radians;
  final fit = analysis.box == null && angle != 0
      ? 1 /
          (math.cos(turn) +
              math.sin(turn) * math.max(analysis.aspect, 1 / analysis.aspect))
      : 1.0;
  return (angle: angle, shift: shift, fit: fit);
}

/// Fast bilinear resize for analysis downscaling.
Raster resizeRaster(Raster source, int targetW, int targetH) {
  final sw = source.width;
  final sh = source.height;
  if (sw == targetW && sh == targetH) return source.clone();
  final src = source.data;
  final out = Uint8ClampedList(targetW * targetH * 4);
  final xRatio = sw / targetW;
  final yRatio = sh / targetH;
  for (var y = 0; y < targetH; y++) {
    final sy = (y + 0.5) * yRatio - 0.5;
    final y0 = sy.floor().clamp(0, sh - 1);
    final y1 = math.min(sh - 1, y0 + 1);
    final fy = (sy - y0).clamp(0.0, 1.0);
    for (var x = 0; x < targetW; x++) {
      final sx = (x + 0.5) * xRatio - 0.5;
      final x0 = sx.floor().clamp(0, sw - 1);
      final x1 = math.min(sw - 1, x0 + 1);
      final fx = (sx - x0).clamp(0.0, 1.0);

      final i00 = (y0 * sw + x0) * 4;
      final i10 = (y0 * sw + x1) * 4;
      final i01 = (y1 * sw + x0) * 4;
      final i11 = (y1 * sw + x1) * 4;
      final o = (y * targetW + x) * 4;

      for (var c = 0; c < 3; c++) {
        final top = src[i00 + c] + (src[i10 + c] - src[i00 + c]) * fx;
        final bot = src[i01 + c] + (src[i11 + c] - src[i01 + c]) * fx;
        out[o + c] = (top + (bot - top) * fy).round();
      }
      out[o + 3] = 255;
    }
  }
  return Raster(width: targetW, height: targetH, data: out);
}

/// Measure a smaller copy (long edge capped at 1440px) while keeping original
/// pixels intact for full-resolution rendering.
Analysis analyzePage(Raster source) {
  final w = source.width;
  final h = source.height;
  if (w <= 0 || h <= 0) {
    throw ArgumentError('Choose a page with nonzero dimensions.');
  }
  final scale = math.min(1.0, 1440 / math.max(w, h));
  final tw = math.max(1, (w * scale).round());
  final th = math.max(1, (h * scale).round());
  final copy = resizeRaster(source, tw, th);
  return measure(copy);
}

/// Fast analysis for phone modes (`Color`, `B&W`, `Gray`). Uses integer
/// downscaling and skips archival sheet/plate estimation.
Analysis analyzePhonePage(Raster source, {required bool alreadyCropped}) {
  final w = source.width;
  final h = source.height;
  if (w <= 0 || h <= 0) {
    throw ArgumentError('Choose a page with nonzero dimensions.');
  }
  final target = alreadyCropped ? 640 : 720;
  final scale = math.min(1.0, target / math.max(w, h));
  final tw = math.max(1, (w * scale).round());
  final th = math.max(1, (h * scale).round());
  Raster copy;
  if (tw == w && th == h) {
    copy = source;
  } else {
    final src = source.data;
    final out = Uint8ClampedList(tw * th * 4);
    for (var y = 0; y < th; y++) {
      final y0 = (y * h) ~/ th;
      final y1 = math.min(h - 1, (y0 + (((y + 1) * h) ~/ th)) >> 1);
      final r0 = y0 * w;
      final r1 = y1 * w;
      for (var x = 0; x < tw; x++) {
        final x0 = (x * w) ~/ tw;
        final x1 = math.min(w - 1, (x0 + (((x + 1) * w) ~/ tw)) >> 1);
        final i00 = (r0 + x0) * 4;
        final i10 = (r0 + x1) * 4;
        final i01 = (r1 + x0) * 4;
        final i11 = (r1 + x1) * 4;
        final o = (y * tw + x) * 4;
        out[o] = (src[i00] + src[i10] + src[i01] + src[i11] + 2) >> 2;
        out[o + 1] =
            (src[i00 + 1] + src[i10 + 1] + src[i01 + 1] + src[i11 + 1] + 2) >> 2;
        out[o + 2] =
            (src[i00 + 2] + src[i10 + 2] + src[i01 + 2] + src[i11 + 2] + 2) >> 2;
        out[o + 3] = 255;
      }
    }
    copy = Raster(width: tw, height: th, data: out);
  }
  return measurePhone(copy, sidewaysOnly: alreadyCropped);
}

/// Single-pass affine resampling (rotate, scale, translate) with paper-grain
/// extension, replacing HTML5 Canvas 2D transforms.
Raster _composeAffine({
  required Raster source,
  required Raster? cleaned,
  required double amount,
  required int outW,
  required int outH,
  required double sx,
  required double sy,
  required double dx,
  required double dy,
  required double angleRad,
  required Analysis analysis,
  required bool fillPaper,
  RGB? fillPaperRgb,
}) {
  final w = source.width;
  final h = source.height;
  final srcData = source.data;
  final clnData = cleaned?.data;
  final out = Uint8ClampedList(outW * outH * 4);
  final paper = fillPaperRgb ?? analysis.paper;
  final stock = analysis.stock;
  final hasGrain =
      fillPaperRgb == null && fillPaper && stock != null && stock.grain > 0.3;

  final invSx = 1 / ((outW / w) * sx);
  final invSy = 1 / ((outH / h) * sy);
  final cosA = math.cos(-angleRad);
  final sinA = math.sin(-angleRad);
  final cx = outW / 2 + dx;
  final cy = outH / 2 + dy;
  final halfW = w / 2;
  final halfH = h / 2;
  final srcRow = w * 4;

  for (var y = 0; y < outH; y++) {
    final ty = (y + 0.5 - cy) * invSy;
    for (var x = 0; x < outW; x++) {
      final tx = (x + 0.5 - cx) * invSx;
      final rx = tx * cosA - ty * sinA + halfW - 0.5;
      final ry = tx * sinA + ty * cosA + halfH - 0.5;
      final o = (y * outW + x) * 4;

      if (rx < 0 || rx >= w - 1 || ry < 0 || ry >= h - 1) {
        final noise = hasGrain ? texture(x % 112, y % 112, stock.grain * 0.52) : 0.0;
        out[o] = (paper[0] + noise).round();
        out[o + 1] = (paper[1] + noise).round();
        out[o + 2] = (paper[2] + noise).round();
        out[o + 3] = 255;
        continue;
      }

      final ix = rx.toInt();
      final iy = ry.toInt();
      final fx = rx - ix;
      final fy = ry - iy;
      final pos = iy * srcRow + ix * 4;

      for (var c = 0; c < 3; c++) {
        final j = pos + c;
        double v;
        if (amount >= 1 && clnData != null) {
          final a = clnData[j] + fx * (clnData[j + 4] - clnData[j]);
          final b = clnData[j + srcRow] +
              fx * (clnData[j + srcRow + 4] - clnData[j + srcRow]);
          v = a + fy * (b - a);
        } else if (amount <= 0 || clnData == null) {
          final a = srcData[j] + fx * (srcData[j + 4] - srcData[j]);
          final b = srcData[j + srcRow] +
              fx * (srcData[j + srcRow + 4] - srcData[j + srcRow]);
          v = a + fy * (b - a);
        } else {
          final sa = srcData[j] + fx * (srcData[j + 4] - srcData[j]);
          final sb = srcData[j + srcRow] +
              fx * (srcData[j + srcRow + 4] - srcData[j + srcRow]);
          final sv = sa + fy * (sb - sa);
          final ca = clnData[j] + fx * (clnData[j + 4] - clnData[j]);
          final cb = clnData[j + srcRow] +
              fx * (clnData[j + srcRow + 4] - clnData[j + srcRow]);
          final cv = ca + fy * (cb - ca);
          v = sv + amount * (cv - sv);
        }
        out[o + c] = v.round();
      }
      out[o + 3] = 255;
    }
  }
  return Raster(width: outW, height: outH, data: out);
}

/// Applies geometric straightening, perspective projection, centering, and
/// batch registration ONLY (no illumination cleanup or tone filtering).
Raster rectifyGeometry(
  Raster source,
  Analysis analysis, {
  Adjustments options = defaultAdjustments,
  PageOverride override = const PageOverride(),
  Registration? registration,
  RGB? fillPaperRgb,
  bool allowPerspective = true,
}) {
  final w = source.width;
  final h = source.height;
  final pos = position(analysis, options, override);
  final angle = pos.angle;
  final shift = pos.shift;
  final fit = pos.fit;
  final layout = activeLayout(options, registration);
  final factor = layout?.size != null
      ? layout!.size!.width / layout.size!.height
      : w / h;
  final edge = math.max(w, h);
  final width = math.max(1, (edge * math.min(factor, 1.0)).round());
  final height = math.max(1, (edge * math.min(1.0 / factor, 1.0)).round());
  final rectify = allowPerspective &&
      analysis.box != null &&
      analysis.corners != null &&
      options.straighten;
  final sx = layout?.width ?? fit;
  final sy = layout?.height ?? fit;
  final dx = (shift / 100) * width * (analysis.capture != null ? 1 : sx);
  final dy = (layout?.offset ?? 0) * height * sy;

  if (rectify) {
    final effectiveAnalysis = fillPaperRgb != null
        ? Analysis(
            angle: analysis.angle,
            shift: analysis.shift,
            unrotatedShift: analysis.unrotatedShift,
            review: analysis.review,
            paper: fillPaperRgb,
            stock: null,
            ink: analysis.ink,
            print: analysis.print,
            box: analysis.box,
            ruled: analysis.ruled,
            capture: analysis.capture,
            corners: analysis.corners,
            aspect: analysis.aspect,
            likelySideways: analysis.likelySideways,
          )
        : analysis;
    final geometry = Geometry(
      width: width,
      height: height,
      sx: sx,
      sy: sy,
      dx: dx,
      dy: dy,
      angle: angle * radians,
    );
    return project(source, effectiveAnalysis, geometry);
  }

  final needsTransform = angle != 0 ||
      dx != 0 ||
      dy != 0 ||
      sx != 1 ||
      sy != 1 ||
      width != w ||
      height != h;
  if (!needsTransform) return source.clone();

  final fillPaper = angle != 0 || dx != 0 || dy != 0 || sx < 1 || sy < 1;
  return _composeAffine(
    source: source,
    cleaned: null,
    amount: 0,
    outW: width,
    outH: height,
    sx: sx,
    sy: sy,
    dx: dx,
    dy: dy,
    angleRad: angle * radians,
    analysis: analysis,
    fillPaper: fillPaper,
    fillPaperRgb: fillPaperRgb,
  );
}

/// Restore a page using precomputed [analysis] and optional batch [registration].
Raster restore(
  Raster source,
  Analysis analysis, [
  Adjustments options = defaultAdjustments,
  PageOverride override = const PageOverride(),
  Registration? registration,
]) {
  final w = source.width;
  final h = source.height;
  final pos = position(analysis, options, override);
  final angle = pos.angle;
  final shift = pos.shift;
  final fit = pos.fit;
  final layout = activeLayout(options, registration);
  final factor = layout?.size != null
      ? layout!.size!.width / layout.size!.height
      : w / h;
  final edge = math.max(w, h);
  final width = math.max(1, (edge * math.min(factor, 1.0)).round());
  final height = math.max(1, (edge * math.min(1.0 / factor, 1.0)).round());
  final rectify = analysis.box != null &&
      analysis.corners != null &&
      options.straighten;
  final strength =
      options.clean && analysis.stock != null ? clamp01(options.strength / 100) : 0.0;
  final amount = analysis.capture != null ? 0.0 : strength;
  final cleanup = analysis.capture != null && rectify ? strength : 0.0;

  final sx = layout?.width ?? fit;
  final sy = layout?.height ?? fit;
  final dx = (shift / 100) * width * (analysis.capture != null ? 1 : sx);
  final dy = (layout?.offset ?? 0) * height * sy;

  Raster output;
  if (rectify) {
    Raster projectInput = source;
    if (amount > 0) {
      final cleaned = source.clone();
      cleanScan(cleaned, analysis, null, amount);
      projectInput = cleaned;
    }
    final geometry = Geometry(
      width: width,
      height: height,
      sx: sx,
      sy: sy,
      dx: dx,
      dy: dy,
      angle: angle * radians,
    );
    output = project(projectInput, analysis, geometry);
    if (cleanup > 0) cleanPhoto(output, analysis, geometry, cleanup);
  } else {
    Raster? cleaned;
    if (amount > 0) {
      cleaned = source.clone();
      cleanScan(cleaned, analysis);
    }
    final fillPaper = angle != 0 || dx != 0 || dy != 0 || sx < 1 || sy < 1;
    output = _composeAffine(
      source: source,
      cleaned: cleaned,
      amount: amount,
      outW: width,
      outH: height,
      sx: sx,
      sy: sy,
      dx: dx,
      dy: dy,
      angleRad: angle * radians,
      analysis: analysis,
      fillPaper: fillPaper,
    );
  }

  final needsTone = options.contrast > 0 ||
      options.deyellow > 0 ||
      options.brightness != 0 ||
      options.sharpen > 0 ||
      (analysis.ink != null && options.showThrough && analysis.ink!.bleed > 0);
  if (needsTone) {
    finishScan(output, analysis.paper, analysis.ink, options);
  }
  return output;
}

/// Convenience entry point matching `restorePage` in `src/index.ts`.
({Raster raster, Analysis analysis}) restorePage(
  Raster source, {
  Adjustments options = defaultAdjustments,
  PageOverride override = const PageOverride(),
}) {
  final analysis = analyzePage(source);
  final regs = register({0: analysis});
  final raster = restore(source, analysis, options, override, regs[0]);
  return (raster: raster, analysis: analysis);
}
