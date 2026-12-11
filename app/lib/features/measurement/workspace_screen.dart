import 'package:material_ui/material_ui.dart';

import '../../core/app_theme.dart';
import '../../core/constants.dart';
import '../canvas_2d/topo_canvas_view.dart';
import '../coding/coding_manager_screen.dart';
import '../cogo/cogo_dialog.dart';
import '../diagnostics/help_screen.dart';
import '../diagnostics/logs_screen.dart';
import '../exports/export_dialog.dart';
import '../hardware/disto_hardware_service.dart';
import '../hardware/mon_disto_banner.dart';
import '../importers/import_dialog.dart';
import '../projects/topo_project_controller.dart';
import '../stations/station_selector.dart';
import '../viewer_3d/topo_3d_view.dart';
import 'measurement_panel.dart';

class WorkspaceScreen extends StatelessWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;
  final VoidCallback? onToggleHardwareMode;
  final AppThemeStyle themeStyle;
  final VoidCallback onToggleTheme;

  const WorkspaceScreen({
    super.key,
    required this.controller,
    required this.hardware,
    this.onToggleHardwareMode,
    required this.themeStyle,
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
      (AppConstants.sysLayerReferences, 'Points de repère', Colors.amberAccent),
      (AppConstants.sysLayerStations, 'Stations', Colors.red),
      (AppConstants.sysLayerSightlines, 'Lignes de visée', Colors.blueGrey),
      (AppConstants.sysLayerManual, 'Édition manuelle', Colors.orange),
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
            const Divider(),
            Text(
              'Fonds de plan DXF & Accrochage',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            SwitchListTile(
              dense: true,
              secondary: const Icon(Icons.gps_fixed, size: 16),
              title: const Text('Accrochage OSNAP sommets DXF'),
              value: controller.osnapEnabled,
              onChanged: controller.setOsnapEnabled,
            ),
            if (controller.underlays.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Aucun fond de plan DXF importé.',
                  style: TextStyle(fontSize: 12),
                ),
              )
            else
              ...controller.underlays.map((u) {
                final layerKey = 'UNDERLAY_${u.id}';
                return SwitchListTile(
                  dense: true,
                  secondary: IconButton(
                    icon: const Icon(Icons.delete_outline, size: 16),
                    onPressed: () => controller.deleteUnderlay(u.id.toInt()),
                  ),
                  title: Text(u.name, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${u.entities.length} entités DXF'),
                  value: controller.isLayerVisible(layerKey),
                  onChanged: (_) => controller.toggleLayerVisibility(layerKey),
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
          MeasurementPanel(
            controller: controller,
            hardware: hardware,
            onToggleHardwareMode: onToggleHardwareMode,
          ),
        ],
      ),
    );
  }

  Widget _buildViewportArea(bool isWide) {
    final mode = controller.viewMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MonDistoBanner(
          controller: controller,
          hardware: hardware,
          onToggleHardwareMode: onToggleHardwareMode,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<WorkspaceViewMode>(
                segments: [
                  const ButtonSegment(
                    value: WorkspaceViewMode.plan2d,
                    icon: Icon(Icons.map_outlined, size: 16),
                    label: Text('Plan 2D'),
                  ),
                  const ButtonSegment(
                    value: WorkspaceViewMode.facade,
                    icon: Icon(Icons.view_agenda_outlined, size: 16),
                    label: Text('Façade'),
                  ),
                  const ButtonSegment(
                    value: WorkspaceViewMode.view3d,
                    icon: Icon(Icons.view_in_ar, size: 16),
                    label: Text('Vue 3D'),
                  ),
                  if (isWide)
                    const ButtonSegment(
                      value: WorkspaceViewMode.split2d3d,
                      icon: Icon(Icons.vertical_split, size: 16),
                      label: Text('Split 2D / 3D'),
                    ),
                ],
                selected: {
                  (!isWide && mode == WorkspaceViewMode.split2d3d)
                      ? WorkspaceViewMode.plan2d
                      : mode
                },
                onSelectionChanged: (sel) =>
                    controller.setViewMode(sel.first),
              ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: switch (mode) {
              WorkspaceViewMode.plan2d => TopoCanvasView(
                  controller: controller,
                  isFacadeMode: false,
                ),
              WorkspaceViewMode.facade => TopoCanvasView(
                  controller: controller,
                  isFacadeMode: true,
                ),
              WorkspaceViewMode.view3d => Topo3DView(controller: controller),
              WorkspaceViewMode.split2d3d => isWide
                  ? Row(
                      children: [
                        Expanded(
                          child: TopoCanvasView(
                            controller: controller,
                            isFacadeMode: false,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Topo3DView(controller: controller)),
                      ],
                    )
                  : TopoCanvasView(
                      controller: controller,
                      isFacadeMode: false,
                    ),
            },
          ),
        ),
      ],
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
              IconButton(
                tooltip: 'Annuler (Undo)',
                onPressed: controller.canUndo ? controller.undo : null,
                icon: const Icon(Icons.undo),
              ),
              IconButton(
                tooltip: 'Rétablir (Redo)',
                onPressed: controller.canRedo ? controller.redo : null,
                icon: const Icon(Icons.redo),
              ),
              IconButton(
                tooltip: 'Importer (CSV/TXT, Fond de plan DXF)',
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => ImportDialog(controller: controller),
                ),
                icon: const Icon(Icons.file_upload_outlined),
              ),
              IconButton(
                tooltip: 'Calculs COGO',
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => CogoDialog(controller: controller),
                ),
                icon: const Icon(Icons.calculate_outlined),
              ),
              IconButton(
                tooltip: 'Gestionnaire de Codes',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        CodingManagerScreen(controller: controller),
                  ),
                ),
                icon: const Icon(Icons.tune),
              ),
              IconButton(
                tooltip: 'Logs & Diagnostic',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const LogsScreen()),
                ),
                icon: const Icon(Icons.terminal),
              ),
              IconButton(
                tooltip: 'Aide & Documentation',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const HelpScreen()),
                ),
                icon: const Icon(Icons.help_outline),
              ),
              IconButton(
                tooltip: 'Exporter (DXF, DWG, CSV, LandXML, PDF)',
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => ExportDialog(controller: controller),
                ),
                icon: const Icon(Icons.ios_share),
              ),
              Builder(
                builder: (ctx) => IconButton(
                  tooltip: 'Calques',
                  onPressed: () => Scaffold.of(ctx).openEndDrawer(),
                  icon: const Icon(Icons.layers_outlined),
                ),
              ),
              IconButton(
                tooltip: switch (themeStyle) {
                  AppThemeStyle.dark => 'Mode clair',
                  AppThemeStyle.light => 'Mode Plein Soleil (chantier)',
                  AppThemeStyle.sunlight => 'Mode sombre',
                },
                onPressed: onToggleTheme,
                icon: Icon(switch (themeStyle) {
                  AppThemeStyle.dark => Icons.light_mode,
                  AppThemeStyle.light => Icons.wb_sunny,
                  AppThemeStyle.sunlight => Icons.dark_mode,
                }),
              ),
            ],
          ),
          body: LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 900;
              final viewport = _buildViewportArea(isWide);

              if (isWide) {
                return Row(
                  children: [
                    Expanded(flex: 7, child: viewport),
                    const VerticalDivider(width: 1),
                    Expanded(flex: 3, child: _buildSidePanel()),
                  ],
                );
              }

              return Column(
                children: [
                  Expanded(flex: 5, child: viewport),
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
