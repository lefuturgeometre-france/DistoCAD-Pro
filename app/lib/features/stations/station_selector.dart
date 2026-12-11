import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../src/rust/db/models.dart';
import '../hardware/disto_hardware_service.dart';
import '../projects/topo_project_controller.dart';
import 'helmert_resection_dialog.dart';
import 'p2p_leveling_dialog.dart';
import 'station_report_dialog.dart';

class StationSelector extends StatelessWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;

  const StationSelector({
    super.key,
    required this.controller,
    required this.hardware,
  });

  Future<void> _showNewStationDialog(BuildContext context) async {
    final nextIdx = controller.stations.length + 1;
    final nameCtrl = TextEditingController(text: 'S$nextIdx');
    final xCtrl =
        TextEditingController(text: AppConstants.defaultStationX.toStringAsFixed(2));
    final yCtrl =
        TextEditingController(text: AppConstants.defaultStationY.toStringAsFixed(2));
    final zCtrl =
        TextEditingController(text: AppConstants.defaultStationZ.toStringAsFixed(2));
    final g0Ctrl = TextEditingController(text: '0.00');
    final hiCtrl = TextEditingController(
      text: AppConstants.defaultInstrumentHeight.toStringAsFixed(2),
    );

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nouvelle station'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Nom station'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: xCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'X (m)'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: yCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Y (m)'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: zCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Z (m)'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: g0Ctrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'G0 (°)'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: hiCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'hi (m)'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Créer'),
          ),
        ],
      ),
    );

    if (ok == true) {
      final x = double.tryParse(xCtrl.text.replaceAll(',', '.')) ??
          AppConstants.defaultStationX;
      final y = double.tryParse(yCtrl.text.replaceAll(',', '.')) ??
          AppConstants.defaultStationY;
      final z = double.tryParse(zCtrl.text.replaceAll(',', '.')) ??
          AppConstants.defaultStationZ;
      final g0 = double.tryParse(g0Ctrl.text.replaceAll(',', '.')) ?? 0.0;
      final hi = double.tryParse(hiCtrl.text.replaceAll(',', '.')) ??
          AppConstants.defaultInstrumentHeight;

      await controller.createStation(
        name: nameCtrl.text.isEmpty ? 'S$nextIdx' : nameCtrl.text,
        x: x,
        y: y,
        z: z,
        g0Deg: g0,
        instrumentHeight: hi,
      );
    }

    nameCtrl.dispose();
    xCtrl.dispose();
    yCtrl.dispose();
    zCtrl.dispose();
    g0Ctrl.dispose();
    hiCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = controller.activeStation;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                initialValue: active?.id.toInt(),
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Station active',
                  prefixIcon:
                      Icon(Icons.change_history, size: 18, color: Colors.red),
                ),
                items: controller.stations
                    .map(
                      (StationDto s) => DropdownMenuItem<int>(
                        value: s.id.toInt(),
                        child: Text(
                          '${s.name} (${s.x.toStringAsFixed(2)}, ${s.y.toStringAsFixed(2)}, ${s.z.toStringAsFixed(2)})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (id) {
                  if (id == null) return;
                  final found = controller.stations
                      .where((s) => s.id.toInt() == id)
                      .firstOrNull;
                  if (found != null) controller.selectActiveStation(found);
                },
              ),
            ),
            const SizedBox(width: 6),
            IconButton.outlined(
              tooltip: 'Nouvelle station',
              onPressed: () => _showNewStationDialog(context),
              icon: const Icon(Icons.add_location_alt_outlined, size: 20),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => HelmertResectionDialog(
                    controller: controller,
                    hardware: hardware,
                  ),
                ),
                icon: const Icon(Icons.gps_fixed, size: 17),
                label: const Text('Recalage'),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => P2PLevelingDialog(
                    controller: controller,
                    hardware: hardware,
                  ),
                ),
                icon: const Icon(Icons.explore, size: 17),
                label: const Text('Bulle P2P'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          onPressed: () => showDialog(
            context: context,
            builder: (_) => StationReportDialog(controller: controller),
          ),
          icon: const Icon(Icons.assessment_outlined, size: 17),
          label: const Text('Rapport Écarts Stations'),
        ),
      ],
    );
  }
}
