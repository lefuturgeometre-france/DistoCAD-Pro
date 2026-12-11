import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../hardware/disto_hardware_service.dart';
import '../hardware/transfer_pc_panel.dart';
import '../projects/topo_project_controller.dart';
import '../stations/p2p_leveling_dialog.dart';

class MenuConnectionView extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;
  final VoidCallback? onToggleHardwareMode;

  const MenuConnectionView({
    super.key,
    required this.controller,
    required this.hardware,
    this.onToggleHardwareMode,
  });

  @override
  State<MenuConnectionView> createState() => _MenuConnectionViewState();
}

class _MenuConnectionViewState extends State<MenuConnectionView> {
  final TransferPcState _transferState = TransferPcState();

  @override
  void dispose() {
    _transferState.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.hardware,
      builder: (context, _) {
        final st = widget.hardware.status;
        final tel = widget.hardware.latestTelemetry;

        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Connexion & Matériel Leica DISTO X4 / DST 360',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Icon(
                            st.isConnected
                                ? Icons.bluetooth_connected
                                : Icons.bluetooth_disabled,
                            color: st.isConnected ? Colors.green : Colors.red,
                            size: 28,
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                st.deviceName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                ),
                              ),
                              Text(
                                'État : ${st.connectionState.name}  •  Batterie : ${st.batteryPercent}%  •  DST 360 : ${st.dst360Attached ? "Détecté" : "Non détecté"}',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                          const SizedBox(width: 12),
                          if (widget.onToggleHardwareMode != null)
                            SwitchListTile.adaptive(
                              title: Text(widget.hardware.isSimulated
                                  ? 'Mode Simulateur (5 Hz)'
                                  : 'Mode DISTO Réel (BLE)'),
                              value: !widget.hardware.isSimulated,
                              onChanged: (_) => widget.onToggleHardwareMode!(),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (!st.isConnected)
                            FilledButton.icon(
                              onPressed: () => widget.hardware.connect(),
                              icon: const Icon(Icons.bluetooth_searching),
                              label: Text(widget.hardware.isSimulated
                                  ? 'Connecter Simulateur'
                                  : 'Scanner & Connecter'),
                            )
                          else
                            OutlinedButton.icon(
                              onPressed: widget.hardware.disconnect,
                              icon: const Icon(Icons.link_off),
                              label: const Text('Déconnecter'),
                            ),
                          FilledButton.tonalIcon(
                            onPressed: () => showDialog(
                              context: context,
                              builder: (_) => P2PLevelingDialog(
                                controller: widget.controller,
                                hardware: widget.hardware,
                              ),
                            ),
                            icon: const Icon(Icons.explore),
                            label: const Text('Assistant Niveau / P2P DST 360'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Niveau à bulle X/Y : X=${tel.tiltXDeg.toStringAsFixed(2)}°  Y=${tel.tiltYDeg.toStringAsFixed(2)}° (${st.bubbleLevelOk ? "OK" : "Hors tolérance"})',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          color: st.bubbleLevelOk ? Colors.green : Colors.red,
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Appareils Leica DISTO détectés (BLE)',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 180,
                        child: StreamBuilder<List<DistoDevice>>(
                          stream: widget.hardware.scanDevices(),
                          builder: (ctx, snap) {
                            final list = snap.data ?? const [];
                            if (list.isEmpty) {
                              return const Center(
                                child: Text(
                                  'Aucun appareil scanné. Cliquez sur "Scanner & Connecter".',
                                ),
                              );
                            }
                            return ListView.separated(
                              itemCount: list.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1),
                              itemBuilder: (_, i) {
                                final d = list[i];
                                return ListTile(
                                  leading: const Icon(Icons.bluetooth),
                                  title: Text(d.name),
                                  subtitle: Text('${d.id} (${d.rssi} dBm)'),
                                  trailing: FilledButton.tonal(
                                    onPressed: () =>
                                        widget.hardware.connect(d.id),
                                    child: const Text('Connecter'),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (Platform.isWindows) ...[
                const SizedBox(height: 12),
                TransferPcPanel(state: _transferState),
              ],
            ],
          ),
        );
      },
    );
  }
}
