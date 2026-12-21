import 'dart:math' as math;

import 'types.dart';

Registration? activeLayout(Adjustments options, Registration? layout) {
  return options.match && (layout == null || !layout.photo || options.straighten)
      ? layout
      : null;
}

double _median(List<double> values) {
  final copy = List<double>.from(values)..sort();
  final i = copy.length >> 1;
  return copy.length.isOdd ? copy[i] : (copy[i - 1] + copy[i]) / 2;
}

class _Metrics {
  final double width;
  final double height;
  final double fit;
  final double aspect;
  final bool ruled;
  final Bounds box;
  final Bounds print;

  const _Metrics({
    required this.width,
    required this.height,
    required this.fit,
    required this.aspect,
    required this.ruled,
    required this.box,
    required this.print,
  });
}

_Metrics? _dimensions(Analysis a) {
  final stock = a.stock;
  final box = a.box;
  final print = a.print;
  if (a.capture != null || stock == null || box == null || print == null) {
    return null;
  }
  final frame = stock.frame;
  final fit = math.min(
    2.3,
    1 / math.max(frame.right - frame.left, frame.bottom - frame.top),
  );
  final width = box.right - box.left;
  final height = box.bottom - box.top;
  if (width < 0.12 || height < 0.12) return null;
  return _Metrics(
    width: width,
    height: height,
    fit: fit,
    aspect: a.aspect,
    ruled: a.ruled,
    box: box,
    print: print,
  );
}

Map<int, Registration> register(
  Map<int, Analysis> pages, [
  List<PageSize> sizes = const [],
]) {
  final metrics = pages.values
      .map(_dimensions)
      .whereType<_Metrics>()
      .toList();
  final formats = sizes.toList();
  final photos = pages.values
      .where((p) => p.capture != null)
      .map((p) => p.capture!.aspect)
      .toList();
  final result = <int, Registration>{};

  for (final entry in pages.entries) {
    final index = entry.key;
    final a = entry.value;
    final size = index >= 0 && index < sizes.length ? sizes[index] : null;
    if (a.capture != null && a.box != null) {
      final peers = photos
          .where((r) => math.log(r / a.capture!.aspect).abs() < 0.042)
          .toList();
      final ratio = peers.isEmpty ? a.capture!.aspect : _median(peers);
      final edge = size != null ? math.max(size.width, size.height) : 792.0;
      result[index] = Registration(
        photo: true,
        width: 1 / (a.box!.right - a.box!.left),
        height: 1 / (a.box!.bottom - a.box!.top),
        offset: 0,
        size: PageSize(
          edge * math.min(1.0, ratio),
          edge * math.min(1.0, 1 / ratio),
        ),
      );
      continue;
    }

    final m = _dimensions(a);
    if (m == null) continue;
    final width = m.width;
    final height = m.height;
    final aspect = m.aspect;
    final box = m.box;
    final print = m.print;
    final fit = m.fit;

    final peers = metrics.where((other) {
      return (other.aspect / aspect - 1).abs() < 0.075 &&
          other.ruled == m.ruled &&
          ((other.width * other.fit) / (width * fit) - 1).abs() < 0.092 &&
          ((other.height * other.fit) / (height * fit) - 1).abs() < 0.115;
    }).toList();

    final similar = size != null
        ? formats.where((s) {
            return (s.width / size.width - 1).abs() < 0.055 &&
                (s.height / size.height - 1).abs() < 0.055 &&
                (s.width / s.height / aspect - 1).abs() < 0.05;
          }).toList()
        : <PageSize>[];

    final format = similar.length > 1
        ? PageSize(
            _median(similar.map((s) => s.width).toList()),
            _median(similar.map((s) => s.height).toList()),
          )
        : size;

    final targetAspect = format != null ? format.width / format.height : aspect;
    final ratio = targetAspect / aspect;
    var sx = fit / math.max(1.0, ratio);
    var sy = sx * ratio;
    final repeated = peers.length >= 2 && width < 0.95 && aspect < 1.14;
    if (repeated) {
      final target = _median(peers.map((p) => p.width * p.fit).toList());
      sx = target / width;
      sy = sx * ratio;
      if (m.ruled) {
        final exact =
            _median(peers.map((p) => p.height * p.fit).toList()) / height;
        if ((exact / sy - 1).abs() < 0.032) sy = exact;
      }
    }
    final sameLayout = repeated && (height * fit > 0.48 || peers.length >= 3);
    final from = sameLayout
        ? (box.top + box.bottom) / 2
        : (a.stock!.frame.top + a.stock!.frame.bottom) / 2;
    final dy = (0.5 - from).clamp(-0.12, 0.12);
    final safety = math.max(
      1.0,
      math.max(
        (sx * (math.max(box.right, print.right) - math.min(box.left, print.left))) /
            0.978,
        (sy * (math.max(box.bottom, print.bottom) - math.min(box.top, print.top))) /
            0.978,
      ),
    );
    sx /= safety;
    sy /= safety;
    final offset = math.min(
      0.49 / sy - math.max(print.bottom, box.bottom) + 0.5,
      math.max(dy, -0.49 / sy - math.min(print.top, box.top) + 0.5),
    );
    result[index] = Registration(
      width: sx,
      height: sy,
      offset: offset,
      size: format,
    );
  }
  return result;
}
