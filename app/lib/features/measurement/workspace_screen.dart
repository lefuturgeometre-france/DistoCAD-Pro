import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../canvas_2d/topo_canvas_view.dart';
import '../hardware/disto_hardware_service.dart';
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

  Color _parseHex(String hex) {
    final clean = hex.replaceAll('#', '');
    if (clean.length == 6) {
      return Color(int.parse('FF$clean', radix: 16));
    }
    return Colors.lightBlueAccent;
  }

  Widget _buildLayersDrawer(BuildContext context) {
    final sysLayers = <(String, String, Color)>[
      (AppConstants.sysLayerPoints, 'Points (Croix)', Colors.lightBlueAccent),
      (AppConstants.sysLayerNumbers, 'Numéros de points', Colors.white70),
      (AppConstants.sysLayerAltitudes, 'Altitudes Z', Colors.amber),
      (AppConstants.sysLayerStations, 'Stations', Colors.red),
      (AppConstants.sysLayerSightlines, 'Lignes de visée', Colors.blueGrey),
    ];

    return Drawer(
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text(
              'Gestionnaire de Calques',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Divider(),
            Text(
              'Calques système',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            ...sysLayers.map((entry) {
              final (id, label, color) = entry;
              return SwitchListTile(
                dense: true,
                secondary: Icon(Icons.circle, size: 14, color: color),
                title: Text(label),
                value: controller.isLayerVisible(id),
                onChanged: (_) => controller.toggleLayerVisibility(id),
              );
            }),
            const Divider(),
            Text(
              'Calques métier (Covadis)',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            if (controller.cadScene.layers.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Aucun calque codé dans ce relevé.',
                  style: TextStyle(fontSize: 12),
                ),
              )
            else
              ...controller.cadScene.layers.map((layer) {
                return SwitchListTile(
                  dense: true,
                  secondary: Icon(
                    Icons.circle,
                    size: 14,
                    color: _parseHex(layer.colorHex),
                  ),
                  title: Text(layer.name),
                  subtitle: Text('${layer.entityCount} entités'),
                  value: controller.isLayerVisible(layer.name),
                  onChanged: (_) =>
                      controller.toggleLayerVisibility(layer.name),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildSidePanel() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StationSelector(controller: controller, hardware: hardware),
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
        final surveyName = controller.activeSurvey?.name ?? 'Relevé';
        final projectName = controller.activeProject?.name ?? 'DistoCAD Pro';
        return Scaffold(
          endDrawer: _buildLayersDrawer(context),
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(surveyName, style: const TextStyle(fontSize: 16)),
                Text(
                  projectName,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            actions: [
              if (controller.activeStation != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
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
              Builder(
                builder: (ctx) => IconButton(
                  tooltip: 'Calques',
                  onPressed: () => Scaffold.of(ctx).openEndDrawer(),
                  icon: const Icon(Icons.layers_outlined),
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
                  cadScene: controller.cadScene,
                  hiddenLayers: controller.hiddenLayers,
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
