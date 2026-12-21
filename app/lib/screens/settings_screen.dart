import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../models/scan_document.dart';
import '../state/app_state.dart';
import '../theme/papero_theme.dart';
import '../widgets/minimal_controls.dart';
import '../widgets/state_banner.dart';

class SettingsScreen extends StatelessWidget {
  final AppState state;

  const SettingsScreen({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);

    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: state,
          builder: (context, _) {
            final defaults = state.defaultOptions;
            return ListView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
              children: [
                Text(
                  'Settings',
                  style: Theme.of(context).textTheme.displaySmall,
                ),
                const SizedBox(height: 4),
                Text(
                  'Defaults for new offline scans and PDFs.',
                  style: TextStyle(color: c.inkMuted, fontSize: 12.5),
                ),
                const SizedBox(height: 24),
                Text('Appearance', style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 8),
                MinimalSegmented<ThemeMode>(
                  selected: state.themeMode,
                  items: const [
                    (ThemeMode.system, 'System'),
                    (ThemeMode.light, 'Light'),
                    (ThemeMode.dark, 'Dark'),
                  ],
                  onChanged: state.setThemeMode,
                ),
                const SizedBox(height: 24),
                Text(
                  'Default restoration',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const SizedBox(height: 8),
                MinimalToggleRow(
                  icon: HugeIcons.strokeRoundedCrop,
                  title: 'Auto straighten',
                  subtitle: 'Measure skew and perspective on import.',
                  value: defaults.straighten,
                  onChanged: (v) =>
                      state.setDefaultOptions(defaults.copyWith(straighten: v)),
                ),
                const SizedBox(height: 8),
                MinimalToggleRow(
                  icon: HugeIcons.strokeRoundedTextAlignCenter,
                  title: 'Auto center',
                  subtitle: 'Balance horizontal margins around page content.',
                  value: defaults.center,
                  onChanged: (v) =>
                      state.setDefaultOptions(defaults.copyWith(center: v)),
                ),
                const SizedBox(height: 8),
                MinimalToggleRow(
                  icon: HugeIcons.strokeRoundedSparkles,
                  title: 'Clean shadows',
                  subtitle: 'Even out paper lighting and book-fold creases.',
                  value: defaults.clean,
                  onChanged: (v) =>
                      state.setDefaultOptions(defaults.copyWith(clean: v)),
                ),
                const SizedBox(height: 8),
                MinimalSliderRow(
                  label: 'Default contrast',
                  description: 'Keep at 0 to preserve original paper character.',
                  value: defaults.contrast,
                  min: 0,
                  max: 100,
                  divisions: 20,
                  valueLabel: defaults.contrast.round().toString(),
                  onChanged: (v) =>
                      state.setDefaultOptions(defaults.copyWith(contrast: v)),
                ),
                const SizedBox(height: 8),
                MinimalSliderRow(
                  label: 'Default deyellow',
                  description: 'Neutralize warm paper tone automatically.',
                  value: defaults.deyellow,
                  min: 0,
                  max: 100,
                  divisions: 20,
                  valueLabel: defaults.deyellow.round().toString(),
                  onChanged: (v) =>
                      state.setDefaultOptions(defaults.copyWith(deyellow: v)),
                ),
                const SizedBox(height: 24),
                Text('Default PDF', style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 8),
                MinimalSegmented<PdfPagePreset>(
                  selected: state.defaultPdfPreset,
                  items: const [
                    (PdfPagePreset.autoMatch, 'Match'),
                    (PdfPagePreset.a4, 'A4'),
                    (PdfPagePreset.letter, 'Letter'),
                  ],
                  onChanged: state.setDefaultPdfPreset,
                ),
                const SizedBox(height: 8),
                MinimalSegmented<PdfQualityPreset>(
                  selected: state.defaultQualityPreset,
                  items: const [
                    (PdfQualityPreset.compact, 'Compact'),
                    (PdfQualityPreset.balanced, 'Balanced'),
                    (PdfQualityPreset.high, 'High'),
                  ],
                  onChanged: state.setDefaultQualityPreset,
                ),
                const SizedBox(height: 24),
                Text('Storage', style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 8),
                StateBanner(
                  icon: HugeIcons.strokeRoundedFolder02,
                  title: 'On-device library',
                  message:
                      '${state.documents.length} document${state.documents.length == 1 ? '' : 's'} using ${AppState.formatBytes(state.storageBytes)}. Originals are never overwritten.',
                  trailing: TextButton(
                    onPressed: state.documents.isEmpty
                        ? null
                        : () async {
                            await state.clearCache();
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Preview cache rebuilt from originals.',
                                ),
                              ),
                            );
                          },
                    child: Text(
                      'Rebuild',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const StateBanner(
                  icon: HugeIcons.strokeRoundedInformationCircle,
                  title: 'Papero Engine (Pure Dart)',
                  message:
                      '100% offline. No analytics, no network calls, no ML models. Ported from papero-engine (MIT License).',
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
