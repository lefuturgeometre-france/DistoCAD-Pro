import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../diagnostics/diagnostics_service.dart';
import '../hardware/disto_hardware_service.dart';
import '../hardware/disto_simulator_panel.dart';
import '../hardware/transfer_pc_panel.dart';
import '../hardware/transfer_pc_service.dart';
import '../projects/topo_project_controller.dart';
import '../stakeout/stakeout_dialog.dart';
import 'tachymeter_keypad.dart';

class MeasurementPanel extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;
  final VoidCallback? onToggleHardwareMode;

  const MeasurementPanel({
    super.key,
    required this.controller,
    required this.hardware,
    this.onToggleHardwareMode,
  });

  @override
  State<MeasurementPanel> createState() => _MeasurementPanelState();
}

class _MeasurementPanelState extends State<MeasurementPanel> {
  late final TextEditingController _pointCtrl;
  final _labelCtrl = TextEditingController();
  final _htCtrl = TextEditingController(
    text: AppConstants.defaultTargetHeight.toStringAsFixed(2),
  );
  bool _pointsExpanded = true;
  int? _lastSyncedPointId;
  final TransferPcState _transferState = TransferPcState();

  @override
  void initState() {
    super.initState();
    _pointCtrl = TextEditingController(text: widget.controller.nextPointNumber);
    widget.controller.addListener(_syncSelection);
  }

  void _syncSelection() {
    if (_pointCtrl.text != widget.controller.nextPointNumber) {
      _pointCtrl.text = widget.controller.nextPointNumber;
    }
    final sel = widget.controller.selectedPoint;
    if (sel != null && sel.observationId.toInt() != _lastSyncedPointId) {
      _lastSyncedPointId = sel.observationId.toInt();
      _labelCtrl.text = sel.label;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncSelection);
    _pointCtrl.dispose();
    _labelCtrl.dispose();
    _htCtrl.dispose();
    _transferState.dispose();
    super.dispose();
  }

  double get _targetHeight =>
      double.tryParse(_htCtrl.text.replaceAll(',', '.')) ??
      AppConstants.defaultTargetHeight;

  /// Measure-first: captures the point immediately without waiting for coding,
  /// then highlights it so the user can code it on the Tachymeter Keypad.
  Future<void> _onSingleMeasure(RawDistoMeasurement m) async {
    DiagnosticsService.instance.log(
      'DISTO',
      'Trame reçue: Hz=${m.hzDeg.toStringAsFixed(3)}° V=${m.vDeg.toStringAsFixed(3)}° Di=${m.slopeDistM.toStringAsFixed(4)}m',
    );
    final pt = await widget.controller.recordMeasurement(
      measurement: m,
      pointNumber: _pointCtrl.text,
      code: '',
      label: '',
      targetHeight: _targetHeight,
    );
    if (Platform.isWindows &&
        (_transferState.autoClipboard || _transferState.keyboardWedge)) {
      final formatted = TransferPcService.formatPoint(pt, _transferState.format);
      if (_transferState.autoClipboard) {
        await TransferPcService.copyToClipboard(formatted);
      }
      if (_transferState.keyboardWedge) {
        TransferPcService.injectKeyboardText(
          formatted,
          trailingKey: _transferState.trailingKey,
        );
      }
      _transferState.setLastSent(formatted);
    }
  }

  Future<void> _onSimulateRoom(List<RawDistoMeasurement> list) async {
    for (var i = 0; i < list.length; i++) {
      final m = list[i];
      // 2102 = Mur Début Ligne droite, 2112 = Intermédiaire, 2132 = Clôture
      final actionDigit = i == 0 ? '0' : (i == list.length - 1 ? '3' : '1');
      await widget.controller.recordMeasurement(
        measurement: m,
        pointNumber: widget.controller.nextPointNumber,
        code: '21${actionDigit}2',
        label: m.suggestedLabel ?? '',
        targetHeight: _targetHeight,
      );
    }
  }

  Future<void> _applyCodeToSelected(String code) async {
    widget.controller.setLastUsedCode(code);
    final sel = widget.controller.selectedPoint;
    if (sel == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Mesurez ou sélectionnez un point d\'abord.'),
        ),
      );
      return;
    }
    await widget.controller.updateObservationCoding(
      observationId: sel.observationId.toInt(),
      code: code,
      label: _labelCtrl.text,
      isReferencePoint: sel.isReferencePoint,
    );
    widget.controller.setLastUsedCode(code);
  }

  @override
  Widget build(BuildContext context) {
    final points = widget.controller.points;
    final selected = widget.controller.selectedPoint;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DistoSimulatorPanel(
          hardware: widget.hardware,
          onToggleHardwareMode: widget.onToggleHardwareMode,
          onMeasure: _onSingleMeasure,
          onSimulateRoom: _onSimulateRoom,
        ),
        if (Platform.isWindows) ...[
          const SizedBox(height: 8),
          TransferPcPanel(state: _transferState),
        ],
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      selected != null ? Icons.edit_location_alt : Icons.dialpad,
                      size: 18,
                      color: selected != null ? Colors.amber : null,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        selected != null
                            ? 'Codifier : ${selected.pointNumber}'
                            : 'Codification Tachéomètre',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    if (selected != null) ...[
                      IconButton(
                        tooltip: 'Implanter ce point',
                        icon: const Icon(Icons.navigation_outlined,
                            size: 18, color: Colors.greenAccent),
                        onPressed: () => showDialog(
                          context: context,
                          builder: (_) => StakeoutDialog(
                            controller: widget.controller,
                            hardware: widget.hardware,
                            initialTarget: selected,
                          ),
                        ),
                      ),
                      FilterChip(
                        label: const Text('Repère',
                            style: TextStyle(fontSize: 11)),
                        selected: selected.isReferencePoint,
                        visualDensity: VisualDensity.compact,
                        onSelected: (v) {
                          widget.controller.updateObservationCoding(
                            observationId: selected.observationId.toInt(),
                            code: selected.code,
                            label: _labelCtrl.text,
                            isReferencePoint: v,
                          );
                        },
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _pointCtrl,
                        decoration:
                            const InputDecoration(labelText: 'Prochain N°'),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _htCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(labelText: 'ht (m)'),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _labelCtrl,
                        decoration: const InputDecoration(labelText: 'Libellé'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TachymeterKeypad(
                  currentCode: selected?.code ?? '',
                  lastUsedCode: widget.controller.lastUsedCode,
                  onApplyCode: _applyCodeToSelected,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: ExpansionTile(
            initiallyExpanded: _pointsExpanded,
            onExpansionChanged: (v) => setState(() => _pointsExpanded = v),
            title: Text(
              'Points enregistrés (${points.length})',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            children: [
              if (points.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'Aucun point mesuré pour le moment.',
                    style: TextStyle(fontSize: 12),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: points.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final pt = points[points.length - 1 - index];
                      final isSel =
                          selected?.observationId == pt.observationId;
                      return ListTile(
                        dense: true,
                        selected: isSel,
                        leading: pt.isReferencePoint
                            ? const Icon(Icons.my_location,
                                size: 16, color: Colors.amber)
                            : null,
                        title: Text(
                          '${pt.pointNumber} ${pt.code.isNotEmpty ? "[${pt.code}]" : "(à codifier)"} ${pt.label}',
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          'X: ${pt.x.toStringAsFixed(2)}  Y: ${pt.y.toStringAsFixed(2)}  Z: ${pt.z.toStringAsFixed(2)}',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                        ),
                        onTap: () => widget.controller
                            .selectPoint(pt.observationId.toInt()),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.navigation_outlined,
                                  size: 18),
                              tooltip: 'Implanter ce point',
                              onPressed: () => showDialog(
                                context: context,
                                builder: (_) => StakeoutDialog(
                                  controller: widget.controller,
                                  hardware: widget.hardware,
                                  initialTarget: pt,
                                ),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, size: 18),
                              tooltip: 'Supprimer',
                              onPressed: () => widget.controller
                                  .deleteObservation(pt.observationId.toInt()),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
