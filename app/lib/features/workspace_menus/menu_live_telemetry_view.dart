import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../diagnostics/diagnostics_service.dart';
import '../hardware/disto_hardware_service.dart';
import '../hardware/p2p_bubble.dart';
import '../projects/topo_project_controller.dart';

/// Live menu: **display only**.
///
/// Frames received from the DISTO update the virtual LCD and the map cursor.
/// A point is written to SQLite only when the operator presses
/// "Enregistrer le point".
class MenuLiveTelemetryView extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;

  const MenuLiveTelemetryView({
    super.key,
    required this.controller,
    required this.hardware,
  });

  @override
  State<MenuLiveTelemetryView> createState() => _MenuLiveTelemetryViewState();
}

class _MenuLiveTelemetryViewState extends State<MenuLiveTelemetryView> {
  bool _saving = false;

  Future<void> _saveDisplayedPoint(DistoLiveTelemetry t) async {
    if (_saving || t.distanceM <= 0) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    try {
      final pt = await widget.controller.recordMeasurement(
        measurement: RawDistoMeasurement(
          hzDeg: t.hzDeg,
          vDeg: t.vDeg,
          slopeDistM: t.distanceM,
          fromDeviceButton: false,
        ),
        pointNumber: widget.controller.nextPointNumber,
        code: widget.controller.lastUsedCode ?? '',
        label: '',
        targetHeight: AppConstants.defaultTargetHeight,
      );
      DiagnosticsService.instance.log(
        'DISTO',
        'Point ${pt.pointNumber} enregistré depuis Temps Réel '
        '(Di=${t.distanceM.toStringAsFixed(4)} m, code=${pt.code}).',
      );
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Point ${pt.pointNumber} enregistré'
            '${pt.code.isNotEmpty ? " [${pt.code}]" : ""} — '
            '${t.distanceM.toStringAsFixed(4)} m',
          ),
          backgroundColor: Colors.green.shade800,
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('$e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.hardware, widget.controller]),
      builder: (context, _) {
        final t = widget.hardware.latestTelemetry;
        final hasAngles =
            widget.hardware.isSimulated || widget.hardware.status.dst360Attached;
        final livePt =
            hasAngles ? widget.controller.computeLivePoint(t) : null;
        final canSave = hasAngles && t.distanceM > 0 && !_saving;

        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Temps Réel — LCD Virtuel & Pilotage',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  Switch(
                    value: widget.controller.pinMiniBanner,
                    onChanged: widget.controller.setPinMiniBanner,
                  ),
                  const Text('Épingler mini-bandeau sur Levé'),
                ],
              ),
              const SizedBox(height: 8),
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
                    _lcdBlock(
                      'Distance horizontale (Dh)',
                      hasAngles
                          ? '${t.horizontalDistM.toStringAsFixed(4)} m'
                          : '-- (sans DST 360)',
                    ),
                    _lcdBlock(
                      'Angle Horizontal (Hz)',
                      hasAngles ? '${t.hzDeg.toStringAsFixed(3)}°' : '--',
                    ),
                    _lcdBlock(
                      'Angle Vertical (V)',
                      hasAngles ? '${t.vDeg.toStringAsFixed(3)}°' : '--',
                    ),
                    _lcdBlock(
                      'Coordonnées directes (X, Y, Z)',
                      !hasAngles || livePt == null
                          ? '--'
                          : 'X=${livePt.x.toStringAsFixed(3)}  Y=${livePt.y.toStringAsFixed(3)}  Z=${livePt.z.toStringAsFixed(3)}',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Bulle P2P (valeurs réelles)',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      P2PBubblePanel(telemetry: t, bubbleSize: 140),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.save_outlined, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Enregistrement manuel uniquement',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Les mesures reçues ne sont jamais ajoutées '
                        'automatiquement dans ce menu. Le bouton écrit la '
                        'dernière mesure affichée dans le relevé actif.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).hintColor,
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          onPressed:
                              canSave ? () => _saveDisplayedPoint(t) : null,
                          icon: const Icon(Icons.add_location_alt_outlined),
                          label: Text(
                            'Enregistrer le point  '
                            '(N° ${widget.controller.nextPointNumber}'
                            '${(widget.controller.lastUsedCode ?? '').isEmpty ? '' : ' · ${widget.controller.lastUsedCode}'})',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        t.distanceM > 0
                            ? 'Mesure affichée : ${t.distanceM.toStringAsFixed(4)} m'
                            : 'Aucune mesure affichée : lancez une mesure simple '
                                'ou le suivi continu.',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      FilledButton.icon(
                        onPressed: widget.hardware.triggerSingleMeasurement,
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
                            ? widget.hardware.stopContinuousMeasurement()
                            : widget.hardware.startContinuousMeasurement(),
                        icon: Icon(t.isTracking ? Icons.stop : Icons.play_arrow),
                        label: Text(t.isTracking
                            ? 'Arrêter Mesure Continue'
                            : 'Démarrer Mesure Continue (1 s)'),
                      ),
                      OutlinedButton.icon(
                        onPressed: widget.hardware.clearDevice,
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
