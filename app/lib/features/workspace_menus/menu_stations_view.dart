import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../src/rust/db/models.dart';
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
          for (final s in stations) ...[
            Builder(
              builder: (ctx) {
                final isMoved = (s.x - s.calcX).abs() > 1e-4 ||
                    (s.y - s.calcY).abs() > 1e-4 ||
                    (s.z - s.calcZ).abs() > 1e-4 ||
                    (s.g0Orientation - s.calcG0Orientation).abs() > 1e-5;
                return Card(
                  color: active?.id == s.id
                      ? Theme.of(context)
                          .colorScheme
                          .primaryContainer
                          .withValues(alpha: 0.3)
                      : null,
                  child: Column(
                    children: [
                      ListTile(
                        leading: Icon(
                          Icons.change_history,
                          color: active?.id == s.id ? Colors.red : Colors.grey,
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${s.name}${active?.id == s.id ? " (Active)" : ""}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold),
                              ),
                            ),
                            if (isMoved)
                              const Chip(
                                label: Text('Déplacée',
                                    style: TextStyle(fontSize: 10)),
                                visualDensity: VisualDensity.compact,
                              ),
                          ],
                        ),
                        subtitle: Text(
                          'X=${s.x.toStringAsFixed(3)}  Y=${s.y.toStringAsFixed(3)}  Z=${s.z.toStringAsFixed(3)}  |  G0=${(s.g0Orientation * 180 / math.pi).toStringAsFixed(3)}°  hi=${s.instrumentHeight.toStringAsFixed(2)}m',
                          style: const TextStyle(
                              fontFamily: 'monospace', fontSize: 12),
                        ),
                        trailing: Wrap(
                          spacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            IconButton(
                              tooltip: s.isLocked
                                  ? 'Station verrouillée (cliquer pour libérer)'
                                  : 'Station libre (cliquer pour verrouiller)',
                              icon: Icon(
                                s.isLocked ? Icons.lock : Icons.lock_open,
                                color:
                                    s.isLocked ? Colors.orange : Colors.green,
                              ),
                              onPressed: () => controller.setStationLocked(
                                  s, !s.isLocked),
                            ),
                            if (active?.id == s.id)
                              const Chip(label: Text('Active'))
                            else
                              FilledButton.tonal(
                                onPressed: () =>
                                    controller.selectActiveStation(s),
                                child: const Text('Activer'),
                              ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            OutlinedButton.icon(
                              onPressed: s.isLocked
                                  ? null
                                  : () => _showMoveStationDialog(context, s),
                              icon: const Icon(Icons.open_with, size: 16),
                              label: const Text('Déplacer station + points'),
                            ),
                            OutlinedButton.icon(
                              onPressed: isMoved
                                  ? () =>
                                      controller.resetStationToCalculated(s)
                                  : null,
                              icon: const Icon(Icons.restore, size: 16),
                              label: const Text('Remettre position calculée'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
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

  Future<void> _showMoveStationDialog(
      BuildContext context, StationDto s) async {
    final xCtrl = TextEditingController(text: s.x.toStringAsFixed(4));
    final yCtrl = TextEditingController(text: s.y.toStringAsFixed(4));
    final zCtrl = TextEditingController(text: s.z.toStringAsFixed(4));
    final g0Ctrl = TextEditingController(
        text: (s.g0Orientation * 180.0 / math.pi).toStringAsFixed(4));
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Déplacer ${s.name} & ses points'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Tous les points rattachés à cette station seront recalculés automatiquement.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 10),
            TextField(
                controller: xCtrl,
                decoration: const InputDecoration(labelText: 'X (m)')),
            const SizedBox(height: 6),
            TextField(
                controller: yCtrl,
                decoration: const InputDecoration(labelText: 'Y (m)')),
            const SizedBox(height: 6),
            TextField(
                controller: zCtrl,
                decoration: const InputDecoration(labelText: 'Z (m)')),
            const SizedBox(height: 6),
            TextField(
                controller: g0Ctrl,
                decoration: const InputDecoration(labelText: 'G0 (°)')),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
            onPressed: () async {
              final nx =
                  double.tryParse(xCtrl.text.replaceAll(',', '.')) ?? s.x;
              final ny =
                  double.tryParse(yCtrl.text.replaceAll(',', '.')) ?? s.y;
              final nz =
                  double.tryParse(zCtrl.text.replaceAll(',', '.')) ?? s.z;
              final g0Deg =
                  double.tryParse(g0Ctrl.text.replaceAll(',', '.')) ??
                      (s.g0Orientation * 180.0 / math.pi);
              await controller.moveStationAndPoints(
                station: s,
                newX: nx,
                newY: ny,
                newZ: nz,
                newG0Rad: g0Deg * math.pi / 180.0,
              );
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Appliquer'),
          ),
        ],
      ),
    );
  }
}
