import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';

import '../diagnostics/diagnostics_service.dart';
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
  bool _showAllBle = false;

  @override
  void dispose() {
    _transferState.dispose();
    super.dispose();
  }

  Future<void> _runScan() async {
    await widget.hardware.startScan(showAllBle: _showAllBle);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.hardware,
      builder: (context, _) {
        final st = widget.hardware.status;
        final tel = widget.hardware.latestTelemetry;
        final devices = widget.hardware.discoveredDevices;
        final isScanning = widget.hardware.isScanning;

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
                          if (!kReleaseMode && widget.onToggleHardwareMode != null)
                            SizedBox(
                              width: 280,
                              child: SwitchListTile.adaptive(
                                title: Text(widget.hardware.isSimulated
                                    ? 'Mode Simulateur (5 Hz)'
                                    : 'Mode DISTO Réel (BLE)'),
                                value: !widget.hardware.isSimulated,
                                onChanged: (_) =>
                                    widget.onToggleHardwareMode!(),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: isScanning ? null : _runScan,
                            icon: isScanning
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  )
                                : const Icon(Icons.bluetooth_searching),
                            label: Text(isScanning
                                ? 'Scan en cours...'
                                : 'Scanner Bluetooth'),
                          ),
                          if (st.isConnected)
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.red.shade700,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: widget.hardware.disconnect,
                              icon: const Icon(Icons.bluetooth_disabled),
                              label: const Text('Déconnecter'),
                            ),
                          if (st.isConnected)
                            FilledButton.tonalIcon(
                              onPressed: widget.hardware.startP2PMode,
                              icon: const Icon(Icons.my_location),
                              label: const Text('Lancer Mode P2P'),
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
                      if (tel.errorCode == 245) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.red.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.red.shade400),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.warning_amber_rounded,
                                  color: Colors.red),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Text(
                                  'Erreur 245 détectée : Vérifiez que le DISTO X4 est bien verrouillé sur le DST 360, nivelé (< ±5°), et que la séquence P2P (raiseEvent 100) est active.',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton(
                                onPressed: () async {
                                  await widget.hardware.clearDevice();
                                  await widget.hardware.startP2PMode();
                                },
                                child: const Text('Clear + Relancer P2P'),
                              ),
                            ],
                          ),
                        ),
                      ],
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
                      Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          Text(
                            'Appareils Bluetooth détectés (${devices.length})',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Checkbox(
                                value: _showAllBle,
                                onChanged: (v) =>
                                    setState(() => _showAllBle = v ?? false),
                              ),
                              const Text(
                                'Afficher tous les appareils Bluetooth',
                                style: TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 180,
                        child: devices.isEmpty
                            ? Center(
                                child: Text(
                                  isScanning
                                      ? 'Recherche Bluetooth LE en cours...'
                                      : 'Aucun appareil listé. Cliquez sur "Scanner Bluetooth".',
                                ),
                              )
                            : ListView.separated(
                                itemCount: devices.length,
                                separatorBuilder: (_, _) =>
                                    const Divider(height: 1),
                                itemBuilder: (_, i) {
                                  final d = devices[i];
                                  final isLeica =
                                      d.name.toUpperCase().contains('DISTO') ||
                                          d.name.toUpperCase().contains('LEICA');
                                  return ListTile(
                                    leading: Icon(
                                      Icons.bluetooth,
                                      color: isLeica ? Colors.amber : null,
                                    ),
                                    title: Row(
                                      children: [
                                        Text(
                                          d.name,
                                          style: TextStyle(
                                            fontWeight: isLeica
                                                ? FontWeight.bold
                                                : FontWeight.normal,
                                          ),
                                        ),
                                        if (isLeica) ...[
                                          const SizedBox(width: 8),
                                          const Chip(
                                            label: Text('Leica DISTO',
                                                style: TextStyle(fontSize: 10)),
                                            visualDensity:
                                                VisualDensity.compact,
                                          ),
                                        ],
                                      ],
                                    ),
                                    subtitle: Text(
                                      'MAC : ${d.id}  •  Signal : ${d.rssi} dBm',
                                      style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 11.5),
                                    ),
                                    trailing: FilledButton.tonal(
                                      onPressed: () =>
                                          widget.hardware.connect(d.id),
                                      child: const Text('Connecter'),
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Journal Connexion BLE',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                        height: 110,
                        child: ListenableBuilder(
                          listenable: DiagnosticsService.instance,
                          builder: (_, _) {
                            final logs = DiagnosticsService.instance.entries
                                .where((e) =>
                                    e.category.startsWith('BLE') ||
                                    e.category.startsWith('DISTO'))
                                .toList()
                                .reversed
                                .take(20)
                                .toList();
                            if (logs.isEmpty) {
                              return const Text(
                                'En attente d\'activité Bluetooth...',
                                style: TextStyle(fontSize: 12),
                              );
                            }
                            return ListView.builder(
                              itemCount: logs.length,
                              itemBuilder: (_, i) => Text(
                                logs[i].formatLine(),
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                ),
                              ),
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
