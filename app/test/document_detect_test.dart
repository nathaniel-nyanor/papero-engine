import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:papero_scan/engine/engine.dart';
import 'package:papero_scan/models/scan_document.dart';

/// Renders a synthetic white document page with text rows and blue ink onto
/// a background, optionally casting a hand shadow across part of the sheet.
Raster _makeScene({
  int w = 480,
  int h = 640,
  required List<Point> quad,
  required List<int> Function(int x, int y) bgColor,
  double Function(int x, int y)? shadowFactor,
  List<int> paperRgb = const [245, 244, 239],
  bool warmLeft = false,
  List<double> shadowTint = const [1.0, 1.0, 1.0],
}) {
  // Inverse bilinear check via bounding edges (quad is convex clockwise).
  bool inside(double px, double py) {
    for (var i = 0; i < 4; i++) {
      final a = quad[i];
      final b = quad[(i + 1) % 4];
      final ax = a.x * (w - 1), ay = a.y * (h - 1);
      final bx = b.x * (w - 1), by = b.y * (h - 1);
      if ((bx - ax) * (py - ay) - (by - ay) * (px - ax) < 0) return false;
    }
    return true;
  }

  final minX = quad.map((p) => p.x).reduce(math.min) * (w - 1);
  final maxX = quad.map((p) => p.x).reduce(math.max) * (w - 1);
  final minY = quad.map((p) => p.y).reduce(math.min) * (h - 1);
  final maxY = quad.map((p) => p.y).reduce(math.max) * (h - 1);

  final data = Uint8ClampedList(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      double r, g, b;
      if (inside(x.toDouble(), y.toDouble())) {
        r = paperRgb[0].toDouble();
        g = paperRgb[1].toDouble();
        b = paperRgb[2].toDouble();
        final u = (x - minX) / math.max(1.0, maxX - minX);
        final v = (y - minY) / math.max(1.0, maxY - minY);
        // Synthetic printed text rows + blue handwriting strokes.
        if (u > 0.08 && u < 0.88 && v > 0.08 && v < 0.92) {
          final row = (v * 18);
          final frac = row - row.floor();
          if (frac > 0.25 && frac < 0.42 && ((x ~/ 4) % 5 != 0)) {
            if (u < 0.35) {
              r = 40; g = 40; b = 40;
            } else if (u < 0.82 && row.floor().isEven) {
              r = 42; g = 68; b = 175;
            }
          }
        }
      } else {
        final bg = bgColor(x, y);
        r = bg[0].toDouble();
        g = bg[1].toDouble();
        b = bg[2].toDouble();
      }
      if (warmLeft) {
        final t = 1.0 - x / w;
        r *= 1.0 + 0.08 * t;
        b *= 1.0 - 0.25 * t;
      }
      if (shadowFactor != null) {
        final s = shadowFactor(x, y).clamp(0.0, 1.0);
        r *= 1.0 - s * (1.0 - shadowTint[0]);
        g *= 1.0 - s * (1.0 - shadowTint[1]);
        b *= 1.0 - s * (1.0 - shadowTint[2]);
      }
      final i = (y * w + x) * 4;
      data[i] = r.round();
      data[i + 1] = g.round();
      data[i + 2] = b.round();
      data[i + 3] = 255;
    }
  }
  return Raster(width: w, height: h, data: data);
}

double _maxCornerErr(List<Point> got, List<Point> want) {
  var worst = 0.0;
  for (var i = 0; i < 4; i++) {
    final dx = got[i].x - want[i].x.clamp(0.0, 1.0);
    final dy = got[i].y - want[i].y.clamp(0.0, 1.0);
    worst = math.max(worst, math.sqrt(dx * dx + dy * dy));
  }
  return worst;
}

void main() {
  group('detectDocumentCorners', () {
    test('detects tilted page on textured wood desk with sharp hand shadow', () {
      const truth = [
        Point(0.11, 0.09),
        Point(0.89, 0.07),
        Point(0.92, 0.91),
        Point(0.08, 0.92),
      ];
      final img = _makeScene(
        quad: truth,
        bgColor: (x, y) {
          final grain = 0.5 + 0.5 * math.sin(x / 3.0 + 3 * math.sin(y / 45.0));
          return [
            (120 + 40 * grain).round(),
            (80 + 25 * grain).round(),
            (45 + 15 * grain).round(),
          ];
        },
        shadowFactor: (x, y) {
          final edge = 210 + (y - 260) * 0.28;
          return ((edge - x) / 3.0).clamp(0.0, 1.0);
        },
        shadowTint: const [0.38, 0.40, 0.44],
      );
      final corners = detectDocumentCorners(img);
      expect(corners, isNotNull);
      expect(_maxCornerErr(corners!, truth), lessThan(0.025));
    });

    test('detects page on low-contrast light gray table with shadow', () {
      const truth = [
        Point(0.10, 0.10),
        Point(0.90, 0.08),
        Point(0.92, 0.91),
        Point(0.08, 0.93),
      ];
      final img = _makeScene(
        quad: truth,
        bgColor: (x, y) => const [196, 196, 200],
        shadowFactor: (x, y) =>
            (x > 300 && y < 280) ? 0.75 : 0.0,
        shadowTint: const [0.55, 0.58, 0.65],
      );
      final corners = detectDocumentCorners(img);
      expect(corners, isNotNull);
      expect(_maxCornerErr(corners!, truth), lessThan(0.025));
    });

    test('does not crop along warm-lamp to cool-shadow boundary', () {
      const truth = [
        Point(0.10, 0.09),
        Point(0.90, 0.10),
        Point(0.91, 0.90),
        Point(0.09, 0.91),
      ];
      final img = _makeScene(
        quad: truth,
        bgColor: (x, y) => const [90, 90, 90],
        warmLeft: true,
        shadowFactor: (x, y) => ((x - 240) / 10.0).clamp(0.0, 1.0),
        shadowTint: const [0.45, 0.50, 0.65],
      );
      final corners = detectDocumentCorners(img);
      expect(corners, isNotNull);
      expect(_maxCornerErr(corners!, truth), lessThan(0.025));
    });

    test('detects tight-framed page with narrow dark side strips', () {
      const truth = [
        Point(0.06, 0.00),
        Point(0.94, 0.04),
        Point(1.00, 1.00),
        Point(0.02, 1.00),
      ];
      final img = _makeScene(
        quad: truth,
        bgColor: (x, y) => const [48, 42, 42],
        shadowFactor: (x, y) =>
            (x < 240 && y > 260) ? 1.0 : 0.0,
        shadowTint: const [0.48, 0.50, 0.54],
      );
      final corners = detectDocumentCorners(img);
      expect(corners, isNotNull);
      expect(_maxCornerErr(corners!, truth), lessThan(0.03));
    });
  });

  group('No-crop sentinel and ScanPage.hasCustomCrop', () {
    test('distinguishes explicit full-frame No crop from custom quads', () {
      const full = [Point(0, 0), Point(1, 0), Point(1, 1), Point(0, 1)];
      const custom = [
        Point(0.08, 0.08),
        Point(0.92, 0.08),
        Point(0.92, 0.92),
        Point(0.08, 0.92),
      ];
      expect(isFullFrameQuad(full), isTrue);
      expect(isFullFrameQuad(custom), isFalse);
      expect(
        const ScanPage(id: '1', originalPath: 'a.jpg', cropCorners: full)
            .hasCustomCrop,
        isFalse,
      );
      expect(
        const ScanPage(id: '2', originalPath: 'a.jpg', cropCorners: custom)
            .hasCustomCrop,
        isTrue,
      );
      expect(
        const ScanPage(id: '3', originalPath: 'a.jpg').hasCustomCrop,
        isFalse,
      );
    });
  });

  group('Shadow removal and post-crop geometry', () {
    test('removes a sharp tinted step shadow without leaving a dark halo seam', () {
      const w = 360;
      const h = 360;
      final data = Uint8ClampedList(w * h * 4);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final s = ((x - 180) / 2.0).clamp(0.0, 1.0);
          var r = 244.0 * (1.0 - s * (1.0 - 0.38));
          var g = 243.0 * (1.0 - s * (1.0 - 0.40));
          var b = 238.0 * (1.0 - s * (1.0 - 0.46));
          // Blue handwritten band crossing the shadow edge.
          if (y >= 170 && y < 176 && x >= 60 && x < 300) {
            r = 45 * (1.0 - s * 0.62);
            g = 70 * (1.0 - s * 0.60);
            b = 175 * (1.0 - s * 0.54);
          }
          final i = (y * w + x) * 4;
          data[i] = r.round();
          data[i + 1] = g.round();
          data[i + 2] = b.round();
          data[i + 3] = 255;
        }
      }
      final out = enhanceDocument(
        Raster(width: w, height: h, data: data),
        mode: EnhanceMode.enhancedColor,
        sharpen: 0,
      );
      // Sample paper row well away from blue ink across the sharp shadow edge.
      var minPaperLuma = 255.0;
      for (var x = 40; x < 320; x++) {
        final i = (80 * w + x) * 4;
        final l = light(out.data[i], out.data[i + 1], out.data[i + 2]);
        if (l < minPaperLuma) minPaperLuma = l;
      }
      expect(minPaperLuma, greaterThan(235),
          reason: 'Sharp shadow edge should flatten cleanly without a dark seam');

      // Blue ink on the shadowed side should stay visibly blue.
      final inkIdx = (173 * w + 240) * 4;
      expect(out.data[inkIdx + 2] - out.data[inkIdx], greaterThan(60));
    });

    test('manualCropApplied suppresses auto horizontal shift while keeping override', () {
      const w = 320;
      const h = 420;
      final data = Uint8ClampedList(w * h * 4);
      for (var i = 0; i < w * h; i++) {
        data[i * 4] = 248;
        data[i * 4 + 1] = 248;
        data[i * 4 + 2] = 248;
        data[i * 4 + 3] = 255;
      }
      // Strongly left-aligned horizontal ink bars (would trigger auto shift).
      for (var row = 100; row < 320; row += 18) {
        for (var y = row; y < row + 6; y++) {
          for (var x = 18; x < 110; x++) {
            final i = (y * w + x) * 4;
            data[i] = 30;
            data[i + 1] = 30;
            data[i + 2] = 30;
          }
        }
      }
      final src = Raster(width: w, height: h, data: data);
      const fakeAnalysis = Analysis(
        angle: 0,
        shift: -14.0,
        unrotatedShift: -14.0,
        review: false,
        paper: [248, 248, 248],
        stock: null,
        aspect: w / h,
      );
      final noShift = runEnginePipeline(
        source: src,
        analysis: fakeAnalysis,
        enhanceMode: EnhanceMode.enhancedColor,
        manualCropApplied: true,
        adjustments: defaultAdjustments.copyWith(sharpen: 0),
      );
      // Left-edge ink at x=24, y=210 (row 208..214) must stay intact (not clipped).
      final checkIdx = (210 * w + 24) * 4;
      expect(noShift.data[checkIdx], lessThan(80));

      // Explicit manual override shift still moves content as requested.
      final shifted = runEnginePipeline(
        source: src,
        analysis: fakeAnalysis,
        override: const PageOverride(shift: 12.0),
        enhanceMode: EnhanceMode.enhancedColor,
        manualCropApplied: true,
        adjustments: defaultAdjustments.copyWith(sharpen: 0),
      );
      expect(shifted.data[checkIdx], greaterThan(200));
    });
  });
}
