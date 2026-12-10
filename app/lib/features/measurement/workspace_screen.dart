import 'package:material_ui/material_ui.dart';

import '../canvas_2d/topo_canvas_view.dart';
import '../hardware/disto_hardware_service.dart';
import '../projects/project_selector.dart';
import '../projects/topo_project_controller.dart';
import '../stations/station_selector.dart';
import 'measurement_panel.dart';

class WorkspaceScreen extends StatelessWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;
  final bool isDark;
  final VoidCallback onToggleTheme;

  const WorkspaceScreen({
    super.key,
    required this.controller,
    required this.hardware,
    required this.isDark,
    required this.onToggleTheme,
  });

  Widget _buildSidePanel() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProjectSelector(controller: controller),
          const SizedBox(height: 8),
          StationSelector(controller: controller),
          const SizedBox(height: 10),
          MeasurementPanel(controller: controller, hardware: hardware),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.loading && !controller.initialized) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        if (controller.error != null && !controller.initialized) {
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Erreur initialisation SQLite/Rust :\n${controller.error}',
                  style: const TextStyle(color: Colors.red),
                ),
              ),
            ),
          );
        }

        return Scaffold(
          appBar: AppBar(
            title: const Row(
              children: [
                Icon(Icons.architecture, size: 22),
                SizedBox(width: 8),
                Text('DistoCAD Pro'),
              ],
            ),
            actions: [
              if (controller.activeStation != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Center(
                    child: Chip(
                      avatar: const Icon(Icons.change_history,
                          size: 16, color: Colors.red),
                      label: Text(
                        '${controller.activeStation!.name} • ${controller.points.length} pts',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ),
              IconButton(
                tooltip: isDark ? 'Mode clair' : 'Mode sombre',
                onPressed: onToggleTheme,
                icon: Icon(isDark ? Icons.light_mode : Icons.dark_mode),
              ),
            ],
          ),
          body: LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 900;
              final canvas = Padding(
                padding: const EdgeInsets.all(8),
                child: TopoCanvasView(
                  stations: controller.stations,
                  activeStation: controller.activeStation,
                  points: controller.points,
                ),
              );

              if (isWide) {
                return Row(
                  children: [
                    Expanded(flex: 7, child: canvas),
                    const VerticalDivider(width: 1),
                    Expanded(flex: 3, child: _buildSidePanel()),
                  ],
                );
              }

              return Column(
                children: [
                  Expanded(flex: 5, child: canvas),
                  const Divider(height: 1),
                  Expanded(flex: 5, child: _buildSidePanel()),
                ],
              );
            },
          ),
        );
      },
    );
  }
}
