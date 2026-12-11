import 'package:material_ui/material_ui.dart';

import '../hardware/disto_hardware_service.dart';
import '../projects/topo_project_controller.dart';
import '../stations/helmert_resection_dialog.dart';
import '../stations/station_selector.dart';

class MenuStationsView extends StatelessWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;

  const MenuStationsView({
    super.key,
    required this.controller,
    required this.hardware,
  });

  @override
  Widget build(BuildContext context) {
    final stations = controller.stations;
    final active = controller.activeStation;
    final refs = controller.points.where((p) => p.isReferencePoint).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Stations & Points de Repère (${stations.length})',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () => showDialog(
                      context: context,
                      builder: (_) => HelmertResectionDialog(
                        controller: controller,
                        hardware: hardware,
                      ),
                    ),
                    icon: const Icon(Icons.gps_fixed),
                    label: const Text('Recalage / Station Libre'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          StationSelector(controller: controller, hardware: hardware),
          const SizedBox(height: 16),
          Text(
            'Stations enregistrées',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final s in stations)
            Card(
              color: active?.id == s.id
                  ? Theme.of(context)
                      .colorScheme
                      .primaryContainer
                      .withValues(alpha: 0.3)
                  : null,
              child: ListTile(
                leading: Icon(
                  Icons.change_history,
                  color: active?.id == s.id ? Colors.red : Colors.grey,
                ),
                title: Text(
                  '${s.name}${active?.id == s.id ? " (Active)" : ""}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  'X=${s.x.toStringAsFixed(3)}  Y=${s.y.toStringAsFixed(3)}  Z=${s.z.toStringAsFixed(3)}  |  G0=${(s.g0Orientation * 180 / 3.14159265).toStringAsFixed(4)}°  hi=${s.instrumentHeight.toStringAsFixed(2)}m',
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
                trailing: active?.id == s.id
                    ? const Chip(label: Text('Active'))
                    : FilledButton.tonal(
                        onPressed: () => controller.selectActiveStation(s),
                        child: const Text('Activer'),
                      ),
              ),
            ),
          const SizedBox(height: 16),
          Text(
            'Points de repère (${refs.length})',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (refs.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(14),
                child: Text(
                  'Aucun point marqué comme repère. Marquez des points dans le menu Points ou Levé pour activer le recalage auto à 3 repères.',
                ),
              ),
            )
          else
            Card(
              child: Column(
                children: refs.map((r) {
                  return ListTile(
                    dense: true,
                    leading: const Icon(Icons.my_location, color: Colors.amber),
                    title: Text(r.pointNumber),
                    subtitle: Text(
                      'X=${r.x.toStringAsFixed(3)}  Y=${r.y.toStringAsFixed(3)}  Z=${r.z.toStringAsFixed(3)}',
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                    ),
                    trailing: IconButton(
                      tooltip: 'Retirer des repères',
                      icon: const Icon(Icons.close),
                      onPressed: () => controller.updateObservationCoding(
                        observationId: r.observationId.toInt(),
                        code: r.code,
                        label: r.label,
                        isReferencePoint: false,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }
}
