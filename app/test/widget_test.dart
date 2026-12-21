import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:papero_scan/engine/engine.dart';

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

    test('enhanceDocument flattens a deep shadow gradient into clean white paper', () {
      const w = 240;
      const h = 320;
      final data = Uint8ClampedList(w * h * 4);

      // Simulate uneven phone lighting: left half dim grey (130), right half bright (235)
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

      // Draw crisp dark text bar across the shadow region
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

      // Shadowed blank paper at (x=40, y=60) should now be near-white (>240)
      final paperIdx = (60 * w + 40) * 4;
      expect(bw.data[paperIdx], greaterThan(240));
      // Text stroke at (x=40, y=148) should remain dark (<60)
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
}
