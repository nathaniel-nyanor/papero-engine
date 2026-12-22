import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import 'screens/exports_screen.dart';
import 'screens/home_screen.dart';
import 'screens/settings_screen.dart';
import 'state/app_state.dart';
import 'theme/papero_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PaperoApp());
}

class PaperoApp extends StatefulWidget {
  const PaperoApp({super.key});

  @override
  State<PaperoApp> createState() => _PaperoAppState();
}

class _PaperoAppState extends State<PaperoApp> {
  final AppState _state = AppState();

  @override
  void initState() {
    super.initState();
    _state.init();
  }

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) {
        return MaterialApp(
          title: 'Papero',
          debugShowCheckedModeBanner: false,
          theme: buildPaperoTheme(Brightness.light),
          darkTheme: buildPaperoTheme(Brightness.dark),
          themeMode: _state.themeMode,
          home: _MainShell(state: _state),
        );
      },
    );
  }
}

class _MainShell extends StatefulWidget {
  final AppState state;

  const _MainShell({required this.state});

  @override
  State<_MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<_MainShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);

    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          HomeScreen(state: widget.state),
          ExportsScreen(state: widget.state),
          SettingsScreen(state: widget.state),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _NavItem(
                    icon: HugeIcons.strokeRoundedFolder01,
                    label: 'Library',
                    active: _index == 0,
                    onTap: () => setState(() => _index = 0),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _NavItem(
                    icon: HugeIcons.strokeRoundedPdf02,
                    label: 'Exports',
                    active: _index == 1,
                    onTap: () => setState(() => _index = 1),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _NavItem(
                    icon: HugeIcons.strokeRoundedSettings02,
                    label: 'Settings',
                    active: _index == 2,
                    onTap: () => setState(() => _index = 2),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final List<List<dynamic>> icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);
    final fg = active ? c.bg : c.inkMuted;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: active ? c.ink : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              HugeIcon(icon: icon, size: 18, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    letterSpacing: -0.1,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
