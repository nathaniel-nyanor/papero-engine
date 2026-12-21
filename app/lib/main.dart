import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';

import 'screens/document_screen.dart';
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
  final _picker = ImagePicker();

  Future<void> _quickScan() async {
    try {
      final photo = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 96,
      );
      if (photo == null || !mounted) return;
      final doc = await widget.state.createDocumentFromFiles([photo.path]);
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DocumentScreen(state: widget.state, docId: doc.id),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Camera is unavailable here. Use Import in Library.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);

    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          HomeScreen(state: widget.state),
          SettingsScreen(state: widget.state),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 6, 24, 12),
          child: Container(
            height: 60,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _NavItem(
                  icon: HugeIcons.strokeRoundedFolder01,
                  label: 'Library',
                  active: _index == 0,
                  onTap: () => setState(() => _index = 0),
                ),
                GestureDetector(
                  onTap: _quickScan,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: c.ink,
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedCamera01,
                        size: 20,
                        color: c.bg,
                      ),
                    ),
                  ),
                ),
                _NavItem(
                  icon: HugeIcons.strokeRoundedSettings02,
                  label: 'Settings',
                  active: _index == 1,
                  onTap: () => setState(() => _index = 1),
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(
              icon: icon,
              size: 20,
              color: active ? c.ink : c.inkMuted,
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: active ? c.ink : c.inkMuted,
                fontSize: 10.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
