import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../engine/engine.dart';
import '../models/scan_document.dart';
import '../state/app_state.dart';
import '../theme/papero_theme.dart';
import '../widgets/before_after_view.dart';
import '../widgets/minimal_controls.dart';
import '../widgets/state_banner.dart';
import 'crop_screen.dart';

enum _EditorTab { clean, tone, manual }

class PageEditorScreen extends StatefulWidget {
  final AppState state;
  final String docId;
  final String pageId;

  const PageEditorScreen({
    super.key,
    required this.state,
    required this.docId,
    required this.pageId,
  });

  @override
  State<PageEditorScreen> createState() => _PageEditorScreenState();
}

class _PageEditorScreenState extends State<PageEditorScreen> {
  _EditorTab _tab = _EditorTab.clean;
  Adjustments? _draftAdj;
  PageOverride? _draftOverride;
  EnhanceMode? _draftMode;
  int _cacheBust = 0;

  ScanPage? _currentPage() {
    final doc = widget.state.findDocument(widget.docId);
    if (doc == null) return null;
    for (final p in doc.pages) {
      if (p.id == widget.pageId) return p;
    }
    return null;
  }

  Future<void> _commit({
    Adjustments? adjustments,
    PageOverride? override,
    EnhanceMode? enhanceMode,
    List<Point>? cropCorners,
    bool clearCrop = false,
  }) async {
    await widget.state.updatePageSettings(
      widget.docId,
      widget.pageId,
      adjustments: adjustments,
      override: override,
      enhanceMode: enhanceMode,
      cropCorners: cropCorners,
      clearCrop: clearCrop,
    );
    if (mounted) {
      setState(() => _cacheBust++);
    }
  }

  Future<void> _openCrop(ScanPage page) async {
    final result = await Navigator.of(context).push<List<Point>>(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          imagePath: page.originalPath,
          rotationQuarterTurns: page.rotationQuarterTurns,
          initialCorners: page.cropCorners,
        ),
      ),
    );
    if (result == null) return;
    if (result.isEmpty) {
      await _commit(clearCrop: true);
    } else if (result.length == 4) {
      await _commit(cropCorners: result);
    }
  }

  void _resetToDefaults(ScanPage page) {
    final nextAdj = defaultAdjustments;
    const nextOv = PageOverride();
    const nextMode = EnhanceMode.enhancedColor;
    setState(() {
      _draftAdj = nextAdj;
      _draftOverride = nextOv;
      _draftMode = nextMode;
    });
    _commit(
      adjustments: nextAdj,
      override: nextOv,
      enhanceMode: nextMode,
      clearCrop: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);

    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final page = _currentPage();
        if (page == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: Text('Page removed.')),
          );
        }

        final adj = _draftAdj ?? page.adjustments;
        final ov = _draftOverride ?? page.override;
        final mode = _draftMode ?? page.enhanceMode;
        final isProcessing = page.status == PageStatus.analyzing ||
            page.status == PageStatus.restoring ||
            page.status == PageStatus.queued;
        final diag = page.diagnostics;
        final effectiveAngle =
            ov.angle ?? (adj.straighten ? (diag?.angle ?? 0) : 0);
        final effectiveShift =
            ov.shift ?? (adj.center ? (diag?.shift ?? 0) : 0);
        final autoSkipped =
            mode == EnhanceMode.paperoAuto && (diag?.autoSkipped ?? false);
        final rightLabel = switch (mode) {
          EnhanceMode.paperoAuto => autoSkipped ? 'Unchanged' : 'Restored',
          EnhanceMode.enhancedColor => 'Color',
          EnhanceMode.blackAndWhite => 'B&W',
          EnhanceMode.grayscale => 'Gray',
        };

        return Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: HugeIcon(
                icon: HugeIcons.strokeRoundedArrowLeft01,
                size: 22,
                color: c.ink,
              ),
              onPressed: () => Navigator.of(context).pop(),
            ),
            title: const Text('Inspect & adjust'),
            actions: [
              IconButton(
                tooltip: 'Crop & dewarp corners',
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedCrop,
                  size: 20,
                  color: page.cropCorners != null ? c.ink : c.inkSecondary,
                ),
                onPressed: isProcessing ? null : () => _openCrop(page),
              ),
              IconButton(
                tooltip: 'Rotate 90° clockwise',
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedRotateClockwise,
                  size: 20,
                  color: c.ink,
                ),
                onPressed: isProcessing
                    ? null
                    : () => widget.state
                        .rotatePage(widget.docId, widget.pageId, 1),
              ),
              IconButton(
                tooltip: 'Reset adjustments',
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedRefresh,
                  size: 19,
                  color: c.inkSecondary,
                ),
                onPressed: isProcessing ? null : () => _resetToDefaults(page),
              ),
            ],
          ),
          body: Column(
            children: [
              // Interactive Before / After Preview
              Expanded(
                flex: 5,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: BeforeAfterView(
                    originalPath: page.originalPath,
                    restoredPath: page.restoredPath,
                    isProcessing: isProcessing,
                    cacheBust: _cacheBust,
                    rotationQuarterTurns: page.rotationQuarterTurns,
                    rightLabel: rightLabel,
                  ),
                ),
              ),
              // Controls sheet area
              Expanded(
                flex: 5,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                  children: [
                    // Primary 4-mode scan selector right at the top
                    MinimalSegmented<EnhanceMode>(
                      selected: mode,
                      items: const [
                        (EnhanceMode.enhancedColor, 'Color'),
                        (EnhanceMode.blackAndWhite, 'B&W'),
                        (EnhanceMode.grayscale, 'Gray'),
                        (EnhanceMode.paperoAuto, 'Auto'),
                      ],
                      onChanged: (next) {
                        setState(() => _draftMode = next);
                        _commit(enhanceMode: next);
                      },
                    ),
                    const SizedBox(height: 6),
                    Text(
                      mode.description,
                      style: TextStyle(color: c.inkMuted, fontSize: 11.5),
                    ),
                    const SizedBox(height: 12),
                    // Honest implicit state callout
                    if (autoSkipped) ...[
                      StateBanner(
                        icon: HugeIcons.strokeRoundedAlertCircle,
                        title: 'Auto skipped this photo',
                        message:
                            'No clean flat edges were detected (it may be rotated, folded, or cropped). Tap Color or B&W to flatten shadows, or Crop to drag the 4 corners.',
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: MinimalPrimaryButton(
                              label: 'Use Color',
                              icon: HugeIcons.strokeRoundedSparkles,
                              onPressed: isProcessing
                                  ? null
                                  : () {
                                      setState(() =>
                                          _draftMode = EnhanceMode.enhancedColor);
                                      _commit(
                                          enhanceMode: EnhanceMode.enhancedColor);
                                    },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: MinimalPrimaryButton(
                              label: 'Crop corners',
                              icon: HugeIcons.strokeRoundedCrop,
                              secondary: true,
                              onPressed: isProcessing ? null : () => _openCrop(page),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ] else if (diag != null &&
                        diag.review &&
                        diag.reviewReason != null) ...[
                      StateBanner(
                        icon: HugeIcons.strokeRoundedAlertCircle,
                        title: 'Review recommended',
                        message: diag.reviewReason!,
                      ),
                      const SizedBox(height: 12),
                    ] else if (diag != null) ...[
                      Text(
                        diag.summary,
                        style: TextStyle(color: c.inkSecondary, fontSize: 12.5),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Drag the ←→ divider to compare · Press and hold to view original.',
                        style: TextStyle(color: c.inkMuted, fontSize: 11.5),
                      ),
                      const SizedBox(height: 12),
                    ],
                    MinimalSegmented<_EditorTab>(
                      selected: _tab,
                      items: const [
                        (_EditorTab.clean, 'Cleanup'),
                        (_EditorTab.tone, 'Tone'),
                        (_EditorTab.manual, 'Manual'),
                      ],
                      onChanged: (t) => setState(() => _tab = t),
                    ),
                    const SizedBox(height: 12),
                    if (_tab == _EditorTab.clean) ...[
                      MinimalToggleRow(
                        icon: HugeIcons.strokeRoundedSparkles,
                        title: mode == EnhanceMode.paperoAuto
                            ? 'Clean shadows & edges'
                            : 'Flatten lighting & folds',
                        subtitle: mode == EnhanceMode.paperoAuto
                            ? 'Softens uneven lighting, scanner edges, and book-fold shadows.'
                            : 'Removes shadows, creases, and dim room lighting into clean white paper.',
                        value: adj.clean,
                        onChanged: (v) {
                          final next = adj.copyWith(clean: v);
                          setState(() => _draftAdj = next);
                          _commit(adjustments: next);
                        },
                      ),
                      if (adj.clean) ...[
                        const SizedBox(height: 8),
                        MinimalSliderRow(
                          label: 'Strength',
                          description:
                              'Controls how strongly the enhanced scan blends over the original.',
                          value: adj.strength,
                          min: 0,
                          max: 100,
                          divisions: 20,
                          valueLabel: '${adj.strength.round()}%',
                          onChanged: (v) => setState(
                            () => _draftAdj = adj.copyWith(strength: v),
                          ),
                          onChangeEnd: (v) => _commit(
                            adjustments: adj.copyWith(strength: v),
                          ),
                        ),
                      ],
                      if (mode == EnhanceMode.paperoAuto) ...[
                        const SizedBox(height: 8),
                        MinimalToggleRow(
                          icon: HugeIcons.strokeRoundedCrop,
                          title: 'Straighten page',
                          subtitle:
                              'Levels tilted text lines or rectifies desk perspective.',
                          value: adj.straighten,
                          onChanged: (v) {
                            final next = adj.copyWith(straighten: v);
                            setState(() => _draftAdj = next);
                            _commit(adjustments: next);
                          },
                        ),
                        const SizedBox(height: 8),
                        MinimalToggleRow(
                          icon: HugeIcons.strokeRoundedTextAlignCenter,
                          title: 'Center content',
                          subtitle:
                              'Balances left and right margins around the main print block.',
                          value: adj.center,
                          onChanged: (v) {
                            final next = adj.copyWith(center: v);
                            setState(() => _draftAdj = next);
                            _commit(adjustments: next);
                          },
                        ),
                      ],
                    ] else if (_tab == _EditorTab.tone) ...[
                      MinimalSliderRow(
                        label: 'Contrast',
                        description: mode == EnhanceMode.blackAndWhite
                            ? 'Tightens threshold so faint text pops darker against pure white.'
                            : 'Deepens ink and brightens paper without losing stamps or color.',
                        value: adj.contrast,
                        min: 0,
                        max: 100,
                        divisions: 20,
                        valueLabel: adj.contrast.round().toString(),
                        onChanged: (v) => setState(
                          () => _draftAdj = adj.copyWith(contrast: v),
                        ),
                        onChangeEnd: (v) => _commit(
                          adjustments: adj.copyWith(contrast: v),
                        ),
                      ),
                      const SizedBox(height: 8),
                      MinimalSliderRow(
                        label: 'Deyellow',
                        description:
                            'Neutralizes warm aging or yellow/blue phone white balance.',
                        value: adj.deyellow,
                        min: 0,
                        max: 100,
                        divisions: 20,
                        valueLabel: adj.deyellow.round().toString(),
                        onChanged: (v) => setState(
                          () => _draftAdj = adj.copyWith(deyellow: v),
                        ),
                        onChangeEnd: (v) => _commit(
                          adjustments: adj.copyWith(deyellow: v),
                        ),
                      ),
                      if (mode == EnhanceMode.paperoAuto) ...[
                        const SizedBox(height: 8),
                        MinimalSliderRow(
                          label: 'Sharpen ink',
                          description:
                              'Crisps letter edges while leaving blank paper grain smooth.',
                          value: adj.sharpen,
                          min: 0,
                          max: 100,
                          divisions: 20,
                          valueLabel: adj.sharpen.round().toString(),
                          onChanged: (v) => setState(
                            () => _draftAdj = adj.copyWith(sharpen: v),
                          ),
                          onChangeEnd: (v) => _commit(
                            adjustments: adj.copyWith(sharpen: v),
                          ),
                        ),
                        const SizedBox(height: 8),
                        MinimalToggleRow(
                          icon: HugeIcons.strokeRoundedMagicWand01,
                          title: 'Reduce show-through',
                          subtitle:
                              'Suppresses faint reverse-side ink bleeding through thin paper.',
                          value: adj.showThrough,
                          onChanged: (v) {
                            final next = adj.copyWith(showThrough: v);
                            setState(() => _draftAdj = next);
                            _commit(adjustments: next);
                          },
                        ),
                      ],
                    ] else ...[
                      MinimalPrimaryButton(
                        label: page.cropCorners != null
                            ? 'Adjust 4-corner crop'
                            : 'Crop & dewarp 4 corners',
                        icon: HugeIcons.strokeRoundedCrop,
                        secondary: true,
                        onPressed: isProcessing ? null : () => _openCrop(page),
                      ),
                      const SizedBox(height: 10),
                      MinimalSliderRow(
                        label: 'Manual angle',
                        description:
                            'Positive values rotate clockwise. Fine-tunes tilt.',
                        value: effectiveAngle,
                        min: -12,
                        max: 12,
                        divisions: 240,
                        valueLabel: '${effectiveAngle.toStringAsFixed(2)}°',
                        onChanged: (v) => setState(
                          () => _draftOverride = ov.copyWith(angle: v),
                        ),
                        onChangeEnd: (v) => _commit(
                          override: ov.copyWith(angle: v),
                        ),
                      ),
                      if (mode == EnhanceMode.paperoAuto) ...[
                        const SizedBox(height: 8),
                        MinimalSliderRow(
                          label: 'Horizontal shift',
                          description:
                              'Moves print block left or right (% of page width).',
                          value: effectiveShift,
                          min: -18,
                          max: 18,
                          divisions: 144,
                          valueLabel: '${effectiveShift.toStringAsFixed(1)}%',
                          onChanged: (v) => setState(
                            () => _draftOverride = ov.copyWith(shift: v),
                          ),
                          onChangeEnd: (v) => _commit(
                            override: ov.copyWith(shift: v),
                          ),
                        ),
                      ],
                      if (!ov.isEmpty || page.cropCorners != null) ...[
                        const SizedBox(height: 10),
                        MinimalPrimaryButton(
                          label: 'Clear manual overrides',
                          icon: HugeIcons.strokeRoundedRefresh,
                          secondary: true,
                          onPressed: () {
                            const cleared = PageOverride();
                            setState(() => _draftOverride = cleared);
                            _commit(override: cleared, clearCrop: true);
                          },
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
