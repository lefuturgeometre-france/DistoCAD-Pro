import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';

import 'core/app_theme.dart';
import 'core/constants.dart';
import 'features/hardware/real_disto_service.dart';
import 'features/hardware/simulated_disto_service.dart';
import 'features/projects/project_dashboard_screen.dart';
import 'features/projects/topo_project_controller.dart';
import 'features/settings/settings_service.dart';
import 'src/rust/frb_generated.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  await SettingsService.instance.load();
  runApp(const DistoCadApp());
}

class DistoCadApp extends StatefulWidget {
  const DistoCadApp({super.key});

  @override
  State<DistoCadApp> createState() => _DistoCadAppState();
}

class _DistoCadAppState extends State<DistoCadApp> {
  final TopoProjectController _controller = TopoProjectController();
  final SimulatedDistoService _simService = SimulatedDistoService();
  final RealDistoService _realService = RealDistoService();
  final SettingsService _settings = SettingsService.instance;
  bool _useRealHardware = kReleaseMode;

  void _cycleTheme() {
    final next = switch (_settings.themeStyle) {
      AppThemeStyle.dark => AppThemeStyle.light,
      AppThemeStyle.light => AppThemeStyle.sunlight,
      AppThemeStyle.sunlight => AppThemeStyle.dark,
    };
    _settings.setThemeStyle(next);
  }

  @override
  void initState() {
    super.initState();
    _controller.initialize();
    final defaultDev = _settings.defaultDevice ??
        (_settings.savedDevices.isNotEmpty
            ? _settings.savedDevices.first
            : null);
    if (_settings.autoConnectOnStartup && defaultDev != null) {
      _useRealHardware = true;
      Future.microtask(() async {
        try {
          await _realService.connect(defaultDev.mac);
        } catch (_) {}
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _simService.dispose();
    _realService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _settings,
      builder: (context, _) {
        final activeTheme = switch (_settings.themeStyle) {
          AppThemeStyle.dark => AppTheme.dark(),
          AppThemeStyle.light => AppTheme.light(),
          AppThemeStyle.sunlight => AppTheme.sunlight(),
        };
        return MaterialApp(
          title: AppConstants.appName,
          debugShowCheckedModeBanner: false,
          theme: activeTheme,
          home: ProjectDashboardScreen(
            controller: _controller,
            hardware: (kReleaseMode || _useRealHardware) ? _realService : _simService,
            onToggleHardwareMode: kReleaseMode
                ? null
                : () => setState(() => _useRealHardware = !_useRealHardware),
            themeStyle: _settings.themeStyle,
            onToggleTheme: _cycleTheme,
          ),
        );
      },
    );
  }
}
