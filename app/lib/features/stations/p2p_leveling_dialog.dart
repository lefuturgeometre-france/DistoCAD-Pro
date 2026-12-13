import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../hardware/disto_hardware_service.dart';
import '../hardware/p2p_bubble.dart';
import '../projects/topo_project_controller.dart';

/// P2P levelling assistant.
///
/// It shows the real inclination of the device (DST 360 quaternion stream, or
/// the last measured X4 inclination) and never records a point by itself.
class P2PLevelingDialog extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;

  const P2PLevelingDialog({
    super.key,
    required this.controller,
    required this.hardware,
  });

  @override
  State<P2PLevelingDialog> createState() => _P2PLevelingDialogState();
}

class _P2PLevelingDialogState extends State<P2PLevelingDialog> {
  late final TextEditingController _hiCtrl;
  bool _busy = false;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    final hi = widget.controller.activeStation?.instrumentHeight ?? 1.50;
    _hiCtrl = TextEditingController(text: hi.toStringAsFixed(2));
    widget.hardware.refreshTilt().catchError((_) {});
    _refreshTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      widget.hardware.refreshTilt().catchError((_) {});
      setState(() {});
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _hiCtrl.dispose();
    super.dispose();
  }

  Future<void> _triggerMeasurement() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.hardware.triggerSingleMeasurement();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Mesure demandée au DISTO.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e'), backgroundColor: Colors.red),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Assistant Mise en Station P2P (DST 360)'),
      content: SizedBox(
        width: 430,
        child: ListenableBuilder(
          listenable: widget.hardware,
          builder: (context, _) {
            final t = widget.hardware.latestTelemetry;
            final connected = widget.hardware.status.isConnected;
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        connected
                            ? Icons.bluetooth_connected
                            : Icons.bluetooth_disabled,
                        size: 16,
                        color: connected ? Colors.green : Colors.red,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          widget.hardware.status.deviceName,
                          style: const TextStyle(fontSize: 12),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (t.dst360Attached)
                        const Chip(
                          label: Text('DST 360', style: TextStyle(fontSize: 10)),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  P2PBubblePanel(telemetry: t, bubbleSize: 150),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _hiCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Hauteur d\'appareil hi (m)',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _busy ? null : _triggerMeasurement,
                        icon: const Icon(Icons.radar, size: 18),
                        label: const Text('Déclencher une mesure'),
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
                        icon: Icon(
                          t.isTracking ? Icons.stop : Icons.play_arrow,
                          size: 18,
                        ),
                        label: Text(t.isTracking
                            ? 'Arrêter le suivi 1 s'
                            : 'Suivi continu 1 s'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    t.distanceM > 0
                        ? 'Dernière distance lue : ${t.distanceM.toStringAsFixed(4)} m'
                        : 'Aucune distance disponible. Lancez une mesure.',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: Theme.of(context).hintColor,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Le niveau ne bloque pas la mesure : il sert à contrôler la '
                    'mise en station. Aucun point n\'est enregistré depuis cet '
                    'assistant.',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).hintColor,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}
