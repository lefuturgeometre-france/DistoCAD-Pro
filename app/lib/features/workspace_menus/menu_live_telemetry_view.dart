import 'package:material_ui/material_ui.dart';

import '../hardware/disto_hardware_service.dart';
import '../projects/topo_project_controller.dart';

class MenuLiveTelemetryView extends StatelessWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;

  const MenuLiveTelemetryView({
    super.key,
    required this.controller,
    required this.hardware,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([hardware, controller]),
      builder: (context, _) {
        final t = hardware.latestTelemetry;
        final livePt = controller.computeLivePoint(t);

        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Temps Réel — LCD Virtuel & Pilotage',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  Switch(
                    value: controller.pinMiniBanner,
                    onChanged: controller.setPinMiniBanner,
                  ),
                  const Text('Épingler mini-bandeau sur Levé'),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: const Color(0xFF0E1722),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: Colors.cyanAccent.withValues(alpha: 0.45)),
                ),
                child: Wrap(
                  spacing: 28,
                  runSpacing: 16,
                  children: [
                    _lcdBlock('Distance inclinée (Di)',
                        '${t.distanceM.toStringAsFixed(4)} m'),
                    _lcdBlock('Distance horizontale (Dh)',
                        '${t.horizontalDistM.toStringAsFixed(4)} m'),
                    _lcdBlock(
                        'Angle Horizontal (Hz)', '${t.hzDeg.toStringAsFixed(3)}°'),
                    _lcdBlock(
                        'Angle Vertical (V)', '${t.vDeg.toStringAsFixed(3)}°'),
                    _lcdBlock(
                      'Coordonnées directes (X, Y, Z)',
                      livePt == null
                          ? '--'
                          : 'X=${livePt.x.toStringAsFixed(3)}  Y=${livePt.y.toStringAsFixed(3)}  Z=${livePt.z.toStringAsFixed(3)}',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: () => hardware.setLaser(!t.laserOn),
                        icon: Icon(t.laserOn
                            ? Icons.highlight
                            : Icons.highlight_outlined),
                        label: Text(t.laserOn ? 'Laser ON' : 'Laser OFF'),
                      ),
                      FilledButton.icon(
                        onPressed: hardware.triggerSingleMeasurement,
                        icon: const Icon(Icons.radar),
                        label: const Text('Mesure Classique (1 pt)'),
                      ),
                      FilledButton.tonalIcon(
                        style: t.isTracking
                            ? FilledButton.styleFrom(
                                backgroundColor: Colors.red.shade700,
                                foregroundColor: Colors.white,
                              )
                            : null,
                        onPressed: () => t.isTracking
                            ? hardware.stopContinuousMeasurement()
                            : hardware.startContinuousMeasurement(),
                        icon: Icon(t.isTracking ? Icons.stop : Icons.play_arrow),
                        label: Text(t.isTracking
                            ? 'Arrêter Mesure Continue'
                            : 'Démarrer Mesure Continue'),
                      ),
                      OutlinedButton.icon(
                        onPressed: hardware.clearDevice,
                        icon: const Icon(Icons.clear),
                        label: const Text('Clear DISTO'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _lcdBlock(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(color: Colors.cyanAccent, fontSize: 12)),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontFamily: 'monospace',
            fontWeight: FontWeight.bold,
            fontSize: 22,
          ),
        ),
      ],
    );
  }
}
