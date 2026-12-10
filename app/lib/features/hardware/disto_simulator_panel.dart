import 'package:material_ui/material_ui.dart';

import 'disto_hardware_service.dart';
import 'real_disto_service.dart';

class DistoSimulatorPanel extends StatefulWidget {
  final DistoHardwareService hardware;
  final VoidCallback? onToggleHardwareMode;
  final Future<void> Function(RawDistoMeasurement measurement) onMeasure;
  final Future<void> Function(List<RawDistoMeasurement> measurements)
      onSimulateRoom;

  const DistoSimulatorPanel({
    super.key,
    required this.hardware,
    this.onToggleHardwareMode,
    required this.onMeasure,
    required this.onSimulateRoom,
  });

  @override
  State<DistoSimulatorPanel> createState() => _DistoSimulatorPanelState();
}

class _DistoSimulatorPanelState extends State<DistoSimulatorPanel> {
  final _hzController = TextEditingController(text: '45.0');
  final _vController = TextEditingController(text: '90.0');
  final _diController = TextEditingController(text: '5.00');
  bool _busy = false;

  @override
  void dispose() {
    _hzController.dispose();
    _vController.dispose();
    _diController.dispose();
    super.dispose();
  }

  Future<void> _handleMeasure() async {
    final hz = double.tryParse(_hzController.text.replaceAll(',', '.'));
    final v = double.tryParse(_vController.text.replaceAll(',', '.'));
    final di = double.tryParse(_diController.text.replaceAll(',', '.'));
    if (hz == null || v == null || di == null) {
      _showError('Valeurs Hz, V ou Di invalides.');
      return;
    }

    setState(() => _busy = true);
    try {
      final m = await widget.hardware.measureManual(
        hzDeg: hz,
        vDeg: v,
        slopeDistM: di,
      );
      await widget.onMeasure(m);
    } catch (e) {
      _showError(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleSimulateRoom() async {
    setState(() => _busy = true);
    try {
      final list = await widget.hardware.simulateRectangularRoom();
      await widget.onSimulateRoom(list);
    } catch (e) {
      _showError(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: Colors.red.shade700),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.hardware,
      builder: (context, _) {
        final status = widget.hardware.status;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      status.isConnected
                          ? Icons.bluetooth_connected
                          : Icons.bluetooth_disabled,
                      size: 18,
                      color: status.isConnected ? Colors.green : Colors.grey,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        status.deviceName,
                        style: Theme.of(context).textTheme.titleSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (widget.onToggleHardwareMode != null)
                      TextButton(
                        onPressed: widget.onToggleHardwareMode,
                        child: Text(
                          widget.hardware.isSimulated
                              ? 'Mode Réel'
                              : 'Simulateur',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                    Switch(
                      value: status.isConnected,
                      onChanged: (val) => val
                          ? widget.hardware.connect()
                          : widget.hardware.disconnect(),
                    ),
                  ],
                ),
                if (widget.hardware is RealDistoService) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: () =>
                            (widget.hardware as RealDistoService).startScan(),
                        icon: const Icon(Icons.bluetooth_searching, size: 16),
                        label: const Text('Scanner DISTO'),
                      ),
                    ],
                  ),
                  ...(widget.hardware as RealDistoService)
                      .discoveredDevices
                      .map(
                        (d) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(d.name),
                          subtitle: Text('${d.address} (${d.rssi} dBm)'),
                          trailing: FilledButton(
                            onPressed: () =>
                                (widget.hardware as RealDistoService)
                                    .connectToAddress(d.address),
                            child: const Text('Connecter'),
                          ),
                        ),
                      ),
                ],
                const SizedBox(height: 4),
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.battery_5_bar, size: 16),
                        const SizedBox(width: 4),
                        Text('${status.batteryPercent}%',
                            style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                    FilterChip(
                      label: Text(
                        status.bubbleLevelOk ? 'Bulle OK' : 'Hors niv.',
                        style: const TextStyle(fontSize: 11),
                      ),
                      selected: status.bubbleLevelOk,
                      onSelected: widget.hardware.setBubbleLevelOk,
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _hzController,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(labelText: 'Hz (°)'),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: _vController,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(labelText: 'V (°)'),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: _diController,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(labelText: 'Di (m)'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _busy ? null : _handleMeasure,
                        icon: const Icon(Icons.radar, size: 18),
                        label: const Text('Mesurer'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _handleSimulateRoom,
                  icon: const Icon(Icons.crop_square, size: 18),
                  label: const Text('Simuler une pièce rectangulaire'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
