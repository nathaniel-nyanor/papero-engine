import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:papero_scan/engine/engine.dart';
import 'package:papero_scan/services/pdf_service.dart';

Raster _makeBlurredDocument({
  int w = 480,
  int h = 640,
  List<int> paper = const [242, 240, 236],
  double tiltDeg = 0,
  int motionKernel = 5,
  bool includeBlueInk = true,
}) {
  final sharp = Float32List(w * h * 3);
  for (var i = 0; i < w * h; i++) {
    final p = i * 3;
    sharp[p] = paper[0].toDouble();
    sharp[p + 1] = paper[1].toDouble();
    sharp[p + 2] = paper[2].toDouble();
  }

  final rad = tiltDeg * math.pi / 180.0;
  final cosA = math.cos(rad);
  final sinA = math.sin(rad);
  final cx = w * 0.5;
  final cy = h * 0.5;

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final dx = x - cx;
      final dy = y - cy;
      final rx = dx * cosA + dy * sinA + cx;
      final ry = -dx * sinA + dy * cosA + cy;
      if (rx < 56 || rx > w - 56 || ry < 64 || ry > h - 64) continue;

      final lineIdx = ((ry - 64) / 30).floor();
      final inLineY = (ry - 64) - lineIdx * 30;
      if (inLineY < 0 || inLineY > 10) continue;
      if (lineIdx % 6 == 5) continue;

      // Pseudo-word gaps along each line so edges match real printed text.
      final wordSlot = ((rx - 56) / 14).floor();
      final wordIn = (rx - 56) - wordSlot * 14;
      final maxLineX = (lineIdx % 4 == 3) ? w - 160 : w - 64;
      if (rx > maxLineX || wordIn > 10.5) continue;
      if ((wordSlot * 7 + lineIdx * 13) % 5 == 0) continue;

      final isBlue = includeBlueInk && lineIdx >= 4 && lineIdx <= 6;
      final p = (y * w + x) * 3;
      if (isBlue) {
        sharp[p] = 28;
        sharp[p + 1] = 74;
        sharp[p + 2] = 178;
      } else {
        sharp[p] = 28;
        sharp[p + 1] = 30;
        sharp[p + 2] = 34;
      }
    }
  }

  final out = Uint8ClampedList(w * h * 4);
  if (motionKernel <= 1) {
    for (var i = 0; i < w * h; i++) {
      final sp = i * 3;
      final dp = i * 4;
      out[dp] = sharp[sp].round();
      out[dp + 1] = sharp[sp + 1].round();
      out[dp + 2] = sharp[sp + 2].round();
      out[dp + 3] = 255;
    }
    return Raster(width: w, height: h, data: out);
  }

  // Apply angled motion blur + slight defocus.
  final half = motionKernel ~/ 2;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var sr = 0.0, sg = 0.0, sb = 0.0, cnt = 0;
      for (var k = -half; k <= half; k++) {
        final sx = (x + k).clamp(0, w - 1);
        final sy = (y + (k * 0.4).round()).clamp(0, h - 1);
        final sp = (sy * w + sx) * 3;
        sr += sharp[sp];
        sg += sharp[sp + 1];
        sb += sharp[sp + 2];
        cnt++;
      }
      // Subtle perpendicular soften to emulate handheld shake.
      final py0 = (y - 1).clamp(0, h - 1);
      final py1 = (y + 1).clamp(0, h - 1);
      final spU = (py0 * w + x) * 3;
      final spD = (py1 * w + x) * 3;
      final dp = (y * w + x) * 4;
      out[dp] = ((sr / cnt) * 0.76 + (sharp[spU] + sharp[spD]) * 0.12).round();
      out[dp + 1] =
          ((sg / cnt) * 0.76 + (sharp[spU + 1] + sharp[spD + 1]) * 0.12).round();
      out[dp + 2] =
          ((sb / cnt) * 0.76 + (sharp[spU + 2] + sharp[spD + 2]) * 0.12).round();
      out[dp + 3] = 255;
    }
  }
  return Raster(width: w, height: h, data: out);
}

double _meanEdgeSlope(Raster r) {
  final w = r.width;
  final h = r.height;
  final d = r.data;
  var sum = 0.0;
  var cnt = 0;
  for (var y = 64; y < h - 64; y += 2) {
    for (var x = 56; x < w - 56; x++) {
      final p0 = (y * w + x) * 4;
      final p1 = p0 + 4;
      final l0 = (d[p0] * 77 + d[p0 + 1] * 150 + d[p0 + 2] * 29) >> 8;
      final l1 = (d[p1] * 77 + d[p1 + 1] * 150 + d[p1 + 2] * 29) >> 8;
      final diff = (l1 - l0).abs();
      if (diff >= 12) {
        sum += diff;
        cnt++;
      }
    }
  }
  return cnt > 0 ? sum / cnt : 0;
}

double _blueInkChroma(Raster r) {
  final w = r.width;
  final h = r.height;
  final d = r.data;
  var bestDiff = 0.0;
  var sumDiff = 0.0;
  var cnt = 0;
  final yEnd = math.min(270, h);
  for (var y = 180; y < yEnd; y++) {
    for (var x = 56; x < w - 56; x++) {
      final p = (y * w + x) * 4;
      final bMinusR = (d[p + 2] - d[p]).toDouble();
      if (bMinusR > 30) {
        sumDiff += bMinusR;
        cnt++;
        if (bMinusR > bestDiff) bestDiff = bMinusR;
      }
    }
  }
  return cnt > 0 ? sumDiff / cnt : bestDiff;
}

Uint8List _injectExifOrientation(Uint8List jpeg, int orientation) {
  // Minimal APP1 Exif segment with little-endian TIFF header + orientation tag.
  final app1 = BytesBuilder();
  app1.add([0xFF, 0xE1, 0x00, 0x20]); // marker + length (32)
  app1.add([0x45, 0x78, 0x69, 0x66, 0x00, 0x00]); // "Exif\0\0"
  app1.add([0x49, 0x49, 0x2A, 0x00]); // II + 42
  app1.add([0x08, 0x00, 0x00, 0x00]); // IFD0 offset = 8
  app1.add([0x01, 0x00]); // 1 entry
  app1.add([0x12, 0x01]); // tag 0x0112 (Orientation)
  app1.add([0x03, 0x00]); // type SHORT (3)
  app1.add([0x01, 0x00, 0x00, 0x00]); // count = 1
  app1.add([orientation & 0xFF, (orientation >> 8) & 0xFF, 0x00, 0x00]);
  app1.add([0x00, 0x00, 0x00, 0x00]); // next IFD = 0

  final out = BytesBuilder();
  out.add(jpeg.sublist(0, 2)); // SOI
  out.add(app1.toBytes());
  out.add(jpeg.sublist(2));
  return out.toBytes();
}

void main() {
  group('PdfService.formatPdfFileName', () {
    test('preserves exact casing, spaces, and allowed punctuation', () {
      expect(PdfService.formatPdfFileName('GCB Bank Form'), 'GCB Bank Form.pdf');
      expect(PdfService.formatPdfFileName('My File.pdf'), 'My File.pdf');
      expect(PdfService.formatPdfFileName('My File.PDF'), 'My File.pdf');
      expect(
        PdfService.formatPdfFileName('Form 02/12/2026'),
        'Form 02-12-2026.pdf',
      );
      expect(
        PdfService.formatPdfFileName('Scan 1 · 12/30'),
        'Scan 1 · 12-30.pdf',
      );
      expect(
        PdfService.formatPdfFileName('  Invoice (Final) _ v2.1...  '),
        'Invoice (Final) _ v2.1.pdf',
      );
    });

    test('strips illegal characters and falls back on blank or invalid names', () {
      expect(PdfService.formatPdfFileName(''), 'Papero Scan.pdf');
      expect(PdfService.formatPdfFileName('   '), 'Papero Scan.pdf');
      expect(PdfService.formatPdfFileName('..'), 'Papero Scan.pdf');
      expect(PdfService.formatPdfFileName(':*?"<>|'), 'Papero Scan.pdf');
      expect(
        PdfService.formatPdfFileName('Report: Q4* "Final"?'),
        'Report Q4 Final.pdf',
      );
    });
  });

  group('PdfService.tryReadJpegSize', () {
    test('reads dimensions without decoding and handles EXIF orientation swap', () {
      final image = img.Image(width: 320, height: 180);
      final jpg = Uint8List.fromList(img.encodeJpg(image, quality: 75));

      final size = PdfService.tryReadJpegSize(jpg);
      expect(size, (width: 320, height: 180));

      final rotated = _injectExifOrientation(jpg, 6);
      final swapped = PdfService.tryReadJpegSize(rotated);
      expect(swapped, (width: 180, height: 320));

      expect(PdfService.tryReadJpegSize(Uint8List.fromList([1, 2, 3, 4])), isNull);
    });
  });

  group('Camera-shake deblurring & blur-resilient alignment', () {
    test('deblurs shaky text without white halos while keeping blue ink saturated', () {
      const paperRgb = [242, 240, 236];
      final blurred = _makeBlurredDocument(
        paper: paperRgb,
        motionKernel: 7,
        includeBlueInk: true,
      );
      final slopeBefore = _meanEdgeSlope(blurred);
      final blueBefore = _blueInkChroma(blurred);

      final deblurred = applySharpenAndDeblur(
        blurred,
        20,
        paper: paperRgb,
      );
      expect(deblurred, isTrue);

      final slopeAfter = _meanEdgeSlope(blurred);
      final blueAfter = _blueInkChroma(blurred);
      expect(slopeAfter, greaterThan(slopeBefore * 1.15));
      expect(blueAfter, greaterThan(blueBefore * 0.90));

      // Verify clean margin paper shows zero bright halos above paperRgb.
      final d = blurred.data;
      for (var y = 8; y < 40; y++) {
        for (var x = 8; x < 40; x++) {
          final p = (y * blurred.width + x) * 4;
          expect(d[p], lessThanOrEqualTo(paperRgb[0]));
          expect(d[p + 1], lessThanOrEqualTo(paperRgb[1]));
          expect(d[p + 2], lessThanOrEqualTo(paperRgb[2]));
        }
      }
    });

    test('levels a 3.5 degree motion-blurred tilted page without sideways false positive', () {
      final tiltedBlurred = _makeBlurredDocument(
        w: 640,
        h: 840,
        tiltDeg: 3.5,
        motionKernel: 7,
        includeBlueInk: false,
      );
      final uncropped = analyzePhonePage(tiltedBlurred, alreadyCropped: false);
      expect(uncropped.likelySideways, isFalse);
      expect((uncropped.angle.abs() - 3.5).abs(), lessThan(0.9));

      final cropped = analyzePhonePage(tiltedBlurred, alreadyCropped: true);
      expect(cropped.likelySideways, isFalse);
      expect(cropped.angle, 0.0);
    });
  });
}
