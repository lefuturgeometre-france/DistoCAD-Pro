import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../cogo/cogo_dialog.dart';
import '../importers/import_dialog.dart';
import '../projects/topo_project_controller.dart';
import '../stations/station_report_dialog.dart';

class MenuControlView extends StatelessWidget {
  final TopoProjectController controller;
  final VoidCallback onReturnToCanvas;

  const MenuControlView({
    super.key,
    required this.controller,
    required this.onReturnToCanvas,
  });

  @override
  Widget build(BuildContext context) {
    final sysLayers = <(String, String, Color)>[
      (AppConstants.sysLayerPoints, 'Points (Croix)', Colors.lightBlueAccent),
      (AppConstants.sysLayerNumbers, 'Numéros de points', Colors.white70),
      (AppConstants.sysLayerAltitudes, 'Altitudes Z', Colors.amber),
      (AppConstants.sysLayerReferences, 'Points de repère', Colors.amberAccent),
      (AppConstants.sysLayerStations, 'Stations', Colors.red),
      (AppConstants.sysLayerSightlines, 'Lignes de visée', Colors.blueGrey),
      (AppConstants.sysLayerManual, 'Édition manuelle', Colors.orange),
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Contrôle Topographique, COGO & Calques',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _actionCard(
                context,
                icon: Icons.assessment_outlined,
                title: 'Rapport Écarts Stations',
                subtitle: 'Résidus ΔX, ΔY, ΔXY, ΔZ, RMS et statut de tolérance',
                onTap: () => showDialog(
                  context: context,
                  builder: (_) => StationReportDialog(controller: controller),
                ),
              ),
              _actionCard(
                context,
                icon: Icons.calculate_outlined,
                title: 'Calculs COGO',
                subtitle: 'Intersection, projection, décalage parallèle, division',
                onTap: () => showDialog(
                  context: context,
                  builder: (_) => CogoDialog(controller: controller),
                ),
              ),
              _actionCard(
                context,
                icon: Icons.file_upload_outlined,
                title: 'Importer Fond DXF / CSV',
                subtitle: 'Importer un fond de plan DXF (OSNAP) ou semis CSV',
                onTap: () => showDialog(
                  context: context,
                  builder: (_) => ImportDialog(controller: controller),
                ),
              ),
              _actionCard(
                context,
                icon: Icons.straighten,
                title: 'Mesure 2 pts sur plan',
                subtitle: 'Active l\'outil de distance 2D/3D, ΔZ et pente %',
                onTap: () {
                  controller.setManualTool(ManualEditTool.measure2Pts);
                  onReturnToCanvas();
                },
              ),
              _actionCard(
                context,
                icon: Icons.square_foot,
                title: 'Calcul Surface & Périmètre',
                subtitle: 'Cliquez dans une polyligne fermée sur le croquis',
                onTap: () {
                  controller.setManualTool(ManualEditTool.areaCalc);
                  onReturnToCanvas();
                },
              ),
            ],
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Calques & Accrochage OSNAP',
                      style: Theme.of(context).textTheme.titleSmall),
                  SwitchListTile(
                    dense: true,
                    secondary: const Icon(Icons.gps_fixed, size: 18),
                    title: const Text('Accrochage OSNAP aux sommets DXF'),
                    value: controller.osnapEnabled,
                    onChanged: controller.setOsnapEnabled,
                  ),
                  const Divider(),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final (id, label, color) in sysLayers)
                        FilterChip(
                          avatar: Icon(Icons.circle, size: 12, color: color),
                          label: Text(label, style: const TextStyle(fontSize: 12)),
                          selected: controller.isLayerVisible(id),
                          onSelected: (_) => controller.toggleLayerVisibility(id),
                        ),
                      for (final l in controller.cadScene.layers)
                        FilterChip(
                          label: Text('${l.name} (${l.entityCount})',
                              style: const TextStyle(fontSize: 12)),
                          selected: controller.isLayerVisible(l.name),
                          onSelected: (_) =>
                              controller.toggleLayerVisibility(l.name),
                        ),
                      for (final u in controller.underlays)
                        FilterChip(
                          label: Text('DXF: ${u.name}',
                              style: const TextStyle(fontSize: 12)),
                          selected: controller.isLayerVisible('UNDERLAY_${u.id}'),
                          onSelected: (_) =>
                              controller.toggleLayerVisibility('UNDERLAY_${u.id}'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final isCompact = MediaQuery.of(context).size.width < 600;
    return SizedBox(
      width: isCompact ? double.infinity : 260,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 28),
                const SizedBox(height: 8),
                Text(title,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 14)),
                const SizedBox(height: 4),
                Text(subtitle, style: const TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
