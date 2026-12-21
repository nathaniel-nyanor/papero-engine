import 'dart:math' as math;
import 'dart:typed_data';

import 'clean.dart';
import 'types.dart';

class _Matrix {
  double a;
  double b;
  double c;
  double d;
  double e;
  double f;
  final double p;
  final double q;

  _Matrix({
    required this.a,
    required this.b,
    required this.c,
    required this.d,
    required this.e,
    required this.f,
    required this.p,
    required this.q,
  });
}

_Matrix _transform(Corners corners, double w, double h, double angle) {
  final cosA = math.cos(angle);
  final sinA = math.sin(angle);
  final pts = corners.map((pt) {
    final u = (pt.x - 0.5) * w;
    final v = (pt.y - 0.5) * h;
    return Point(
      u * cosA + v * sinA + (w - 1) / 2,
      v * cosA - u * sinA + (h - 1) / 2,
    );
  }).toList();
  final a = pts[0];
  final b = pts[1];
  final c = pts[2];
  final d = pts[3];
  final ex = b.x - c.x;
  final ey = b.y - c.y;
  final fx = d.x - c.x;
  final fy = d.y - c.y;
  final gx = a.x - b.x + c.x - d.x;
  final gy = a.y - b.y + c.y - d.y;
  final det = ex * fy - fx * ey;
  final p = (gx * fy - fx * gy) / det;
  final q = (ex * gy - gx * ey) / det;
  return _Matrix(
    a: (1 + p) * b.x - a.x,
    b: (1 + q) * d.x - a.x,
    c: a.x,
    d: (1 + p) * b.y - a.y,
    e: (1 + q) * d.y - a.y,
    f: a.y,
    p: p,
    q: q,
  );
}

Raster project(
  Raster source,
  Analysis analysis,
  Geometry geometry, [
  Region? region,
]) {
  final w = source.width;
  final h = source.height;
  final data = source.data;
  final width = geometry.width;
  final height = geometry.height;
  final dx = geometry.dx;
  final dy = geometry.dy;
  final sx = geometry.sx;
  final sy = geometry.sy;
  final angle = geometry.angle;
  final box = analysis.box!;
  final measured = analysis.angle * (math.pi / 180);
  final matrix = _transform(
    analysis.corners!,
    region?.pageWidth ?? w.toDouble(),
    region?.pageHeight ?? h.toDouble(),
    measured,
  );
  if (region != null) {
    matrix.a -= region.x * matrix.p;
    matrix.b -= region.x * matrix.q;
    matrix.c -= region.x;
    matrix.d -= region.y * matrix.p;
    matrix.e -= region.y * matrix.q;
    matrix.f -= region.y;
  }
  final du = 1 / ((box.right - box.left) * sx * width);
  final dv = 1 / ((box.bottom - box.top) * sy * height);
  final sinA = math.sin(angle - measured);
  final cosA = math.cos(angle - measured);
  final first = 0.5 - dx - width / 2;
  final top = 0.5 - dy - height / 2;
  final stepU = du * cosA;
  final stepV = -dv * sinA;
  final stepX = matrix.a * stepU + matrix.b * stepV;
  final stepY = matrix.d * stepU + matrix.e * stepV;
  final stepS = matrix.p * stepU + matrix.q * stepV;
  final out = Uint8ClampedList(width * height * 4);
  final row = w * 4;
  final paper = analysis.paper;
  final stock = analysis.stock;
  final capture = analysis.capture;

  for (var y = 0; y < height; y++) {
    final u0 =
        (first * cosA + (top + y) * sinA - (box.left - 0.5) * sx * width) * du;
    final v0 =
        ((top + y) * cosA - first * sinA - (box.top - 0.5) * sy * height) * dv;
    var rx = matrix.a * u0 + matrix.b * v0 + matrix.c;
    var ry = matrix.d * u0 + matrix.e * v0 + matrix.f;
    var s = 1 + matrix.p * u0 + matrix.q * v0;
    for (var x = 0; x < width; x++, rx += stepX, ry += stepY, s += stepS) {
      final col = rx / s;
      final line = ry / s;
      final i = (y * width + x) * 4;
      final outside = capture != null &&
          ((u0 + x * stepU - 0.5).abs() > 0.4975 ||
              (v0 + x * stepV - 0.5).abs() > 0.4975);
      if (outside || col < 0 || col >= w - 1 || line < 0 || line >= h - 1) {
        final noise = stock != null ? texture(x, y, stock.grain * 0.52) : 0.0;
        out[i] = (paper[0] + noise).round();
        out[i + 1] = (paper[1] + noise).round();
        out[i + 2] = (paper[2] + noise).round();
      } else {
        final ix = col.toInt();
        final iy = line.toInt();
        final u = col - ix;
        final t = line - iy;
        final pos = row * iy + 4 * ix;
        for (var k = 0; k < 3; k++) {
          final j = pos + k;
          final a = data[j] + u * (data[j + 4] - data[j]);
          final b = data[j + row] + u * (data[j + row + 4] - data[j + row]);
          out[i + k] = (a + t * (b - a)).round();
        }
      }
      out[i + 3] = 255;
    }
  }
  return Raster(width: width, height: height, data: out);
}
