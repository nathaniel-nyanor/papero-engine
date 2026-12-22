import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:papero_scan/engine/engine.dart';
import 'package:papero_scan/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

Raster _makeTiltedPage({
  required int w,
  required int h,
  required double tiltDeg,
  required List<int> paperRgb,
  bool addShadow = false,
  bool fullBleedText = false,
}) {
  final data = Uint8ClampedList(w * h * 4);
  final tanA = math.tan(tiltDeg * math.pi / 180);
  final cx = w / 2;

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final shade = addShadow ? (0.58 + 0.42 * (x / w)) : 1.0;
      final idx = (y * w + x) * 4;
      data[idx] = (paperRgb[0] * shade).round();
      data[idx + 1] = (paperRgb[1] * shade).round();
      data[idx + 2] = (paperRgb[2] * shade).round();
      data[idx + 3] = 255;
    }
  }

  final xStart = fullBleedText ? 4 : 52;
  final xEnd = fullBleedText ? w - 4 : w - 52;
  for (var baseRow = 70; baseRow < h - 60; baseRow += 26) {
    for (var x = xStart; x < xEnd; x++) {
      if ((x ~/ 6) % 5 == 0) continue; // word gaps
      final cy = baseRow - (x - cx) * tanA;
      for (var dy = -3; dy <= 3; dy++) {
        final y = (cy + dy).round();
        if (y >= 0 && y < h) {
          final shade = addShadow ? (0.58 + 0.42 * (x / w)) : 1.0;
          final idx = (y * w + x) * 4;
          data[idx] = (28 * shade).round();
          data[idx + 1] = (28 * shade).round();
          data[idx + 2] = (28 * shade).round();
        }
      }
    }
  }

  return Raster(width: w, height: h, data: data);
}

Raster _makeTonePage({
  required List<int> paperRgb,
  int midtone = 128,
}) {
  const w = 240;
  const h = 320;
  final data = Uint8ClampedList(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final idx = (y * w + x) * 4;
      data[idx] = paperRgb[0];
      data[idx + 1] = paperRgb[1];
      data[idx + 2] = paperRgb[2];
      data[idx + 3] = 255;
    }
  }
  // Draw dark ink bars + midtone patch for contrast/sharpen/brightness checks
  for (var y = 100; y < 120; y++) {
    for (var x = 40; x < 200; x++) {
      final idx = (y * w + x) * 4;
      data[idx] = 28;
      data[idx + 1] = 28;
      data[idx + 2] = 28;
    }
  }
  for (var y = 160; y < 220; y++) {
    for (var x = 60; x < 180; x++) {
      final idx = (y * w + x) * 4;
      data[idx] = midtone;
      data[idx + 1] = midtone;
      data[idx + 2] = midtone;
    }
  }
  return Raster(width: w, height: h, data: data);
}

void main() {
  group('Papero Engine (pure Dart)', () {
    test('restores a synthetic cream page with dark text lines without error', () {
      const w = 360;
      const h = 480;
      final data = Uint8ClampedList(w * h * 4);

      for (var i = 0; i < w * h; i++) {
        final idx = i * 4;
        data[idx] = 244;
        data[idx + 1] = 238;
        data[idx + 2] = 224;
        data[idx + 3] = 255;
      }

      for (var row = 80; row < 400; row += 28) {
        for (var y = row; y < row + 8; y++) {
          for (var x = 60; x < 300; x++) {
            if ((x ~/ 6).isEven) {
              final idx = (y * w + x) * 4;
              data[idx] = 25;
              data[idx + 1] = 25;
              data[idx + 2] = 25;
            }
          }
        }
      }

      final raster = Raster(width: w, height: h, data: data);
      final result = restorePage(
        raster,
        options: defaultAdjustments.copyWith(contrast: 30, deyellow: 45),
      );

      expect(result.raster.width, w);
      expect(result.raster.height, h);
      expect(result.analysis.angle.abs(), lessThan(5));
      expect(result.analysis.paper[0], greaterThan(200));
    });

    test('auto-straightens a 3.5° tilted page in both Auto and Color modes', () {
      final tilted = _makeTiltedPage(
        w: 400,
        h: 560,
        tiltDeg: 3.5,
        paperRgb: const [242, 238, 228],
      );
      final analysis = analyzePage(tilted);
      expect((analysis.angle - 3.5).abs(), lessThan(0.7),
          reason: 'Expected ~3.5° skew, got ${analysis.angle}');

      for (final mode in [EnhanceMode.paperoAuto, EnhanceMode.enhancedColor]) {
        final straightened = runEnginePipeline(
          source: tilted,
          analysis: analysis,
          adjustments: defaultAdjustments,
          enhanceMode: mode,
        );
        final after = analyzePage(straightened);
        expect(after.angle.abs(), lessThan(0.7),
            reason: 'Expected level output in $mode, got ${after.angle}');
      }
    });

    test('auto-straightens shadowed full-bleed tilted page via levelOnly normalization', () {
      final shadowed = _makeTiltedPage(
        w: 400,
        h: 560,
        tiltDeg: 3.5,
        paperRgb: const [240, 235, 225],
        addShadow: true,
        fullBleedText: true,
      );
      final analysis = analyzePage(shadowed);
      expect((analysis.angle - 3.5).abs(), lessThan(0.8),
          reason: 'Expected ~3.5° skew on shadowed page, got ${analysis.angle}');

      final colorOut = runEnginePipeline(
        source: shadowed,
        analysis: analysis,
        adjustments: defaultAdjustments,
        enhanceMode: EnhanceMode.enhancedColor,
      );
      final after = analyzePage(colorOut);
      expect(after.angle.abs(), lessThan(0.8),
          reason: 'Expected level Color output, got ${after.angle}');
    });

    test('deyellow 0 vs 100 neutralizes warm paper in both Color and Auto modes', () {
      final yellowPage = _makeTonePage(paperRgb: const [242, 230, 192]);
      final analysis = analyzePage(yellowPage);
      final sampleIdx = (30 * yellowPage.width + 120) * 4;

      for (final mode in [EnhanceMode.enhancedColor, EnhanceMode.paperoAuto]) {
        final out0 = runEnginePipeline(
          source: yellowPage,
          analysis: analysis,
          adjustments: defaultAdjustments.copyWith(deyellow: 0, sharpen: 0),
          enhanceMode: mode,
        );
        final out100 = runEnginePipeline(
          source: yellowPage,
          analysis: analysis,
          adjustments: defaultAdjustments.copyWith(deyellow: 100, sharpen: 0),
          enhanceMode: mode,
        );
        final r100 = out100.data[sampleIdx];
        final b0 = out0.data[sampleIdx + 2];
        final b100 = out100.data[sampleIdx + 2];
        expect(b100 - b0, greaterThan(20),
            reason: 'Expected blue lift in $mode: b0=$b0 b100=$b100');
        expect((r100 - b100).abs(), lessThan(6),
            reason: 'Expected neutralized cast in $mode: r=$r100 b=$b100');
      }
    });

    test('contrast, brightness, and sharpen apply even with clean=false (strength=0)', () {
      final page = _makeTonePage(paperRgb: const [230, 228, 222], midtone: 120);
      final base = enhanceDocument(
        page,
        mode: EnhanceMode.enhancedColor,
        clean: false,
        strength: 0,
        contrast: 0,
        brightness: 0,
        sharpen: 0,
      );
      final highContrast = enhanceDocument(
        page,
        mode: EnhanceMode.enhancedColor,
        clean: false,
        strength: 0,
        contrast: 80,
        brightness: 0,
        sharpen: 0,
      );
      final dark = enhanceDocument(
        page,
        mode: EnhanceMode.enhancedColor,
        clean: false,
        strength: 0,
        contrast: 0,
        brightness: -30,
        sharpen: 0,
      );
      final bright = enhanceDocument(
        page,
        mode: EnhanceMode.enhancedColor,
        clean: false,
        strength: 0,
        contrast: 0,
        brightness: 30,
        sharpen: 0,
      );
      final sharp = enhanceDocument(
        page,
        mode: EnhanceMode.enhancedColor,
        clean: false,
        strength: 0,
        contrast: 0,
        brightness: 0,
        sharpen: 80,
      );

      final midIdx = (190 * page.width + 120) * 4;
      expect(highContrast.data[midIdx], isNot(equals(base.data[midIdx])));
      expect(bright.data[midIdx] - dark.data[midIdx], greaterThan(15));

      // Check pixel right next to dark ink edge at y=100
      final edgeIdx = (100 * page.width + 100) * 4;
      expect(sharp.data[edgeIdx], isNot(equals(base.data[edgeIdx])));
    });

    test('enhanceDocument flattens a deep shadow gradient into clean white paper', () {
      const w = 240;
      const h = 320;
      final data = Uint8ClampedList(w * h * 4);

      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final bg = (130 + (x / w) * 105).round();
          final idx = (y * w + x) * 4;
          data[idx] = bg;
          data[idx + 1] = bg;
          data[idx + 2] = bg;
          data[idx + 3] = 255;
        }
      }

      for (var y = 140; y < 156; y++) {
        for (var x = 30; x < 210; x++) {
          final idx = (y * w + x) * 4;
          data[idx] = 25;
          data[idx + 1] = 25;
          data[idx + 2] = 25;
        }
      }

      final raster = Raster(width: w, height: h, data: data);
      final bw = enhanceDocument(raster, mode: EnhanceMode.blackAndWhite);

      final paperIdx = (60 * w + 40) * 4;
      expect(bw.data[paperIdx], greaterThan(240));
      final inkIdx = (148 * w + 40) * 4;
      expect(bw.data[inkIdx], lessThan(60));
    });

    test('warpQuad rectifies a 4-corner region to expected dimensions', () {
      const w = 200;
      const h = 300;
      final data = Uint8ClampedList(w * h * 4)..fillRange(0, w * h * 4, 220);
      final src = Raster(width: w, height: h, data: data);
      final warped = warpQuad(
        src,
        const [
          Point(0.1, 0.1),
          Point(0.9, 0.15),
          Point(0.95, 0.9),
          Point(0.05, 0.85),
        ],
      );
      expect(warped.width, greaterThan(140));
      expect(warped.height, greaterThan(190));
      expect(warped.data[3], 255);
    });

    test('register groups similar pages consistently', () {
      const a1 = Analysis(
        angle: 0.4,
        shift: 1.0,
        unrotatedShift: 1.0,
        review: false,
        paper: [248, 245, 240],
        stock: null,
        aspect: 0.75,
      );
      final regs = register({0: a1}, const [PageSize(600, 800)]);
      expect(regs, isEmpty);
    });

    test('analyzePage rejects zero-dimension raster', () {
      final empty = Raster(width: 0, height: 100, data: Uint8ClampedList(0));
      expect(() => analyzePage(empty), throwsArgumentError);
    });
  });

  group('PaperoApp navigation UI', () {
    testWidgets('renders Library, Exports, and Settings tabs and switches cleanly',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(const PaperoApp());
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Library'), findsOneWidget);
      expect(find.text('Exports'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);

      await tester.tap(find.text('Exports'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Where your PDFs live'), findsOneWidget);

      await tester.tap(find.text('Settings'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Default restoration'), findsOneWidget);

      await tester.tap(find.text('Library'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Papero'), findsOneWidget);
    });
  });
}
