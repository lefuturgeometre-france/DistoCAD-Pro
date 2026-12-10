import 'package:material_ui/material_ui.dart';

import 'core/app_theme.dart';
import 'core/constants.dart';
import 'features/hardware/real_disto_service.dart';
import 'features/hardware/simulated_disto_service.dart';
import 'features/projects/project_dashboard_screen.dart';
import 'features/projects/topo_project_controller.dart';
import 'src/rust/frb_generated.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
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
  bool _useRealHardware = false;
  bool _isDark = true;

  @override
  void initState() {
    super.initState();
    _controller.initialize();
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
    return MaterialApp(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: _isDark ? ThemeMode.dark : ThemeMode.light,
      home: ProjectDashboardScreen(
        controller: _controller,
        hardware: _useRealHardware ? _realService : _simService,
        onToggleHardwareMode: () =>
            setState(() => _useRealHardware = !_useRealHardware),
        isDark: _isDark,
        onToggleTheme: () => setState(() => _isDark = !_isDark),
      ),
    );
  }
}
