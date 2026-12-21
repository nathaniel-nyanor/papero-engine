import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image/image.dart' as img;

import '../engine/engine.dart';
import '../theme/papero_theme.dart';
import '../widgets/minimal_controls.dart';

/// Interactive 4-corner perspective crop & dewarp screen.
/// Returns normalized [tl, tr, br, bl] corners on Apply, or null on cancel.
class CropScreen extends StatefulWidget {
  final String imagePath;
  final int rotationQuarterTurns;
  final List<Point>? initialCorners;

  const CropScreen({
    super.key,
    required this.imagePath,
    required this.rotationQuarterTurns,
    this.initialCorners,
  });

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  late List<Point> _corners;
  double? _aspect;
  int? _activeHandle;

  static const _fullFrame = [
    Point(0.04, 0.04),
    Point(0.96, 0.04),
    Point(0.96, 0.96),
    Point(0.04, 0.96),
  ];

  @override
  void initState() {
    super.initState();
    _corners = widget.initialCorners != null && widget.initialCorners!.length == 4
        ? List<Point>.from(widget.initialCorners!)
        : List<Point>.from(_fullFrame);
    _measureAspect();
  }

  Future<void> _measureAspect() async {
    final bytes = await File(widget.imagePath).readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null || !mounted) return;
    final rotated = widget.rotationQuarterTurns % 2 == 1;
    final w = rotated ? decoded.height : decoded.width;
    final h = rotated ? decoded.width : decoded.height;
    setState(() => _aspect = w / math.max(1, h));
  }

  Rect _imageRect(Size box) {
    final aspect = _aspect ?? (3 / 4);
    final boxAspect = box.width / math.max(1, box.height);
    double w;
    double h;
    if (aspect > boxAspect) {
      w = box.width;
      h = w / aspect;
    } else {
      h = box.height;
      w = h * aspect;
    }
    return Rect.fromLTWH((box.width - w) / 2, (box.height - h) / 2, w, h);
  }

  void _onPanStart(DragStartDetails details, Rect rect) {
    final pos = details.localPosition;
    var bestIdx = -1;
    var bestDist = 48.0;
    for (var i = 0; i < 4; i++) {
      final p = Offset(
        rect.left + _corners[i].x * rect.width,
        rect.top + _corners[i].y * rect.height,
      );
      final d = (pos - p).distance;
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    if (bestIdx >= 0) {
      setState(() => _activeHandle = bestIdx);
    }
  }

  void _onPanUpdate(DragUpdateDetails details, Rect rect) {
    final idx = _activeHandle;
    if (idx == null) return;
    final nx = ((details.localPosition.dx - rect.left) / rect.width)
        .clamp(0.0, 1.0);
    final ny = ((details.localPosition.dy - rect.top) / rect.height)
        .clamp(0.0, 1.0);
    setState(() {
      _corners[idx] = Point(nx, ny);
    });
  }

  void _onPanEnd(DragEndDetails _) {
    setState(() => _activeHandle = null);
  }

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);
    final quarterTurns = widget.rotationQuarterTurns % 4;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedCancel01,
            size: 20,
            color: c.ink,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('Crop & dewarp'),
        actions: [
          TextButton(
            onPressed: () => setState(() => _corners = List.from(_fullFrame)),
            child: Text(
              'Reset',
              style: TextStyle(color: c.inkSecondary, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
            child: Text(
              'Drag the four corners onto the page edges to straighten perspective and crop out the background.',
              style: TextStyle(color: c.inkSecondary, fontSize: 12.5, height: 1.4),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final box = Size(constraints.maxWidth, constraints.maxHeight);
                  final rect = _imageRect(box);
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (d) => _onPanStart(d, rect),
                    onPanUpdate: (d) => _onPanUpdate(d, rect),
                    onPanEnd: _onPanEnd,
                    child: Stack(
                      children: [
                        Positioned.fromRect(
                          rect: rect,
                          child: Container(
                            decoration: BoxDecoration(
                              color: c.surface,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: RotatedBox(
                              quarterTurns: quarterTurns,
                              child: Image.file(
                                File(widget.imagePath),
                                fit: BoxFit.fill,
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _QuadPainter(
                              corners: _corners,
                              rect: rect,
                              strokeColor: c.ink,
                              handleFill: c.ink,
                              handleRing: c.bg,
                              activeIndex: _activeHandle,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
              child: Row(
                children: [
                  Expanded(
                    child: MinimalPrimaryButton(
                      label: 'No crop',
                      secondary: true,
                      onPressed: () => Navigator.of(context).pop(const <Point>[]),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: MinimalPrimaryButton(
                      label: 'Apply crop',
                      icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                      onPressed: () => Navigator.of(context).pop(_corners),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuadPainter extends CustomPainter {
  final List<Point> corners;
  final Rect rect;
  final Color strokeColor;
  final Color handleFill;
  final Color handleRing;
  final int? activeIndex;

  _QuadPainter({
    required this.corners,
    required this.rect,
    required this.strokeColor,
    required this.handleFill,
    required this.handleRing,
    required this.activeIndex,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final pts = corners
        .map((p) => Offset(
              rect.left + p.x * rect.width,
              rect.top + p.y * rect.height,
            ))
        .toList();

    final quad = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    // Dim area outside the crop quad
    final outside = Path()
      ..addRect(rect)
      ..addPath(quad, Offset.zero);
    outside.fillType = PathFillType.evenOdd;
    canvas.drawPath(
      outside,
      Paint()..color = Colors.black.withValues(alpha: 0.45),
    );

    // Crisp quad outline
    canvas.drawPath(
      quad,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.92)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );

    // Corner handles
    for (var i = 0; i < 4; i++) {
      final isActive = i == activeIndex;
      final r = isActive ? 15.0 : 12.0;
      canvas.drawCircle(pts[i], r, Paint()..color = handleRing);
      canvas.drawCircle(pts[i], r - 3, Paint()..color = handleFill);
    }
  }

  @override
  bool shouldRepaint(covariant _QuadPainter oldDelegate) => true;
}
