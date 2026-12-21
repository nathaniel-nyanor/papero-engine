import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../theme/papero_theme.dart';

/// Interactive split-screen comparator showing Original vs Restored side by side.
class BeforeAfterView extends StatefulWidget {
  final String originalPath;
  final String? restoredPath;
  final bool isProcessing;
  final int cacheBust;
  final int rotationQuarterTurns;
  final String rightLabel;

  const BeforeAfterView({
    super.key,
    required this.originalPath,
    required this.restoredPath,
    required this.isProcessing,
    this.cacheBust = 0,
    this.rotationQuarterTurns = 0,
    this.rightLabel = 'Enhanced',
  });

  @override
  State<BeforeAfterView> createState() => _BeforeAfterViewState();
}

class _BeforeAfterViewState extends State<BeforeAfterView> {
  double _split = 0.5;
  bool _showOriginalOnly = false;

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);
    final hasRestored =
        widget.restoredPath != null && File(widget.restoredPath!).existsSync();
    final turns = widget.rotationQuarterTurns % 4;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        final handleX = (w * _split).clamp(24.0, w - 24.0);

        final originalWidget = RotatedBox(
          quarterTurns: turns,
          child: Image.file(
            File(widget.originalPath),
            fit: BoxFit.contain,
            gaplessPlayback: true,
          ),
        );

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: hasRestored
              ? (details) {
                  setState(() {
                    _showOriginalOnly = false;
                    _split = ((details.localPosition.dx) / w).clamp(0.05, 0.95);
                  });
                }
              : null,
          onLongPressStart: hasRestored
              ? (_) => setState(() => _showOriginalOnly = true)
              : null,
          onLongPressEnd: hasRestored
              ? (_) => setState(() => _showOriginalOnly = false)
              : null,
          child: Container(
            width: w,
            height: h,
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(20),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (hasRestored && !_showOriginalOnly)
                  Image.file(
                    File(widget.restoredPath!),
                    key: ValueKey('restored_${widget.restoredPath}_${widget.cacheBust}'),
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                  )
                else
                  originalWidget,
                if (hasRestored && !_showOriginalOnly)
                  ClipRect(
                    clipper: _LeftClipper(handleX),
                    child: originalWidget,
                  ),
                if (hasRestored && !_showOriginalOnly)
                  Positioned(
                    left: handleX - 0.75,
                    top: 0,
                    bottom: 0,
                    child: Container(
                      width: 1.5,
                      color: c.ink.withValues(alpha: 0.7),
                    ),
                  ),
                if (hasRestored && !_showOriginalOnly)
                  Positioned(
                    left: handleX - 18,
                    top: h / 2 - 18,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: c.ink,
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedArrowLeftRight,
                          size: 16,
                          color: c.bg,
                        ),
                      ),
                    ),
                  ),
                // Minimal floating labels clarifying which side is which
                Positioned(
                  left: 12,
                  top: 12,
                  child: _PillLabel(
                    text: _showOriginalOnly ? 'Original (holding)' : 'Original',
                  ),
                ),
                if (hasRestored && !_showOriginalOnly)
                  Positioned(
                    right: 12,
                    top: 12,
                    child: _PillLabel(text: widget.rightLabel),
                  ),
                if (widget.isProcessing)
                  Positioned(
                    bottom: 12,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: c.ink.withValues(alpha: 0.88),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.6,
                                color: c.bg,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Updating preview…',
                              style: TextStyle(
                                color: c.bg,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PillLabel extends StatelessWidget {
  final String text;

  const _PillLabel({required this.text});

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: c.bg.withValues(alpha: 0.86),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: c.ink,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
        ),
      ),
    );
  }
}

class _LeftClipper extends CustomClipper<Rect> {
  final double width;

  _LeftClipper(this.width);

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, width, size.height);

  @override
  bool shouldReclip(covariant _LeftClipper oldClipper) =>
      oldClipper.width != width;
}
