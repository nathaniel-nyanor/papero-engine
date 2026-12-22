import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../theme/papero_theme.dart';

/// Tonal, borderless callout that explains implicit engine/app states in plain language.
class StateBanner extends StatelessWidget {
  final List<List<dynamic>> icon;
  final String title;
  final String? message;
  final bool inverted;
  final bool loading;
  final Widget? trailing;

  const StateBanner({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.inverted = false,
    this.loading = false,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);
    final bg = inverted ? c.ink : c.surface;
    final fg = inverted ? c.bg : c.ink;
    final sub = inverted ? c.bg.withValues(alpha: 0.72) : c.inkSecondary;
    final hasMsg = message != null && message!.isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        crossAxisAlignment:
            hasMsg ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          Padding(
            padding: EdgeInsets.only(top: hasMsg ? 1 : 0),
            child: loading
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: fg,
                    ),
                  )
                : HugeIcon(icon: icon, size: 18, color: fg),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.1,
                  ),
                ),
                if (hasMsg) ...[
                  const SizedBox(height: 2),
                  Text(
                    message!,
                    style: TextStyle(color: sub, fontSize: 12.5, height: 1.38),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}
