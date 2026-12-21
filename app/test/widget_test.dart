import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:papero_scan/engine/engine.dart';

void main() {
  group('Papero Engine (pure Dart)', () {
    test('restores a synthetic cream page with dark text lines without error', () {
      const w = 360;
      const h = 480;
      final data = Uint8ClampedList(w * h * 4);

      // Fill cream paper background
      for (var i = 0; i < w * h; i++) {
        final idx = i * 4;
        data[idx] = 244;
        data[idx + 1] = 238;
        data[idx + 2] = 224;
        data[idx + 3] = 255;
      }

      // Draw dark horizontal text-like bands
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
      expect(regs, isEmpty); // no stock -> untouched
    });

    test('analyzePage rejects zero-dimension raster', () {
      final empty = Raster(width: 0, height: 100, data: Uint8ClampedList(0));
      expect(() => analyzePage(empty), throwsArgumentError);
    });
  });
}
