import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../hardware/disto_hardware_service.dart';
import '../hardware/disto_simulator_panel.dart';
import '../projects/topo_project_controller.dart';

class MeasurementPanel extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;

  const MeasurementPanel({
    super.key,
    required this.controller,
    required this.hardware,
  });

  @override
  State<MeasurementPanel> createState() => _MeasurementPanelState();
}

class _MeasurementPanelState extends State<MeasurementPanel> {
  late final TextEditingController _pointCtrl;
  final _codeCtrl = TextEditingController(text: 'MUR');
  final _labelCtrl = TextEditingController();
  final _htCtrl = TextEditingController(
    text: AppConstants.defaultTargetHeight.toStringAsFixed(2),
  );
  bool _pointsExpanded = true;

  @override
  void initState() {
    super.initState();
    _pointCtrl = TextEditingController(text: widget.controller.nextPointNumber);
    widget.controller.addListener(_syncNextPoint);
  }

  void _syncNextPoint() {
    if (_pointCtrl.text != widget.controller.nextPointNumber) {
      _pointCtrl.text = widget.controller.nextPointNumber;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncNextPoint);
    _pointCtrl.dispose();
    _codeCtrl.dispose();
    _labelCtrl.dispose();
    _htCtrl.dispose();
    super.dispose();
  }

  double get _targetHeight =>
      double.tryParse(_htCtrl.text.replaceAll(',', '.')) ??
      AppConstants.defaultTargetHeight;

  void _applyModifier(String mod) {
    final parts = _codeCtrl.text.trim().split(RegExp(r'\s+'));
    final base = parts.isEmpty || parts.first.isEmpty ? 'MUR' : parts.first;
    _codeCtrl.text = '$base $mod';
  }

  Future<void> _onSingleMeasure(RawDistoMeasurement m) async {
    await widget.controller.recordMeasurement(
      measurement: m,
      pointNumber: _pointCtrl.text,
      code: m.suggestedCode ?? _codeCtrl.text,
      label: m.suggestedLabel ?? _labelCtrl.text,
      targetHeight: _targetHeight,
    );
  }

  Future<void> _onSimulateRoom(List<RawDistoMeasurement> list) async {
    for (var i = 0; i < list.length; i++) {
      final m = list[i];
      final mod = i == 0 ? 'D' : (i == list.length - 1 ? 'C' : 'I');
      await widget.controller.recordMeasurement(
        measurement: m,
        pointNumber: widget.controller.nextPointNumber,
        code: 'MUR $mod',
        label: m.suggestedLabel ?? _labelCtrl.text,
        targetHeight: _targetHeight,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final points = widget.controller.points;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'plan', label: Text('Plan')),
            ButtonSegment(value: 'facade', label: Text('Façade')),
            ButtonSegment(value: '3d', label: Text('3D')),
          ],
          selected: {widget.controller.mode},
          onSelectionChanged: (sel) => widget.controller.setMode(sel.first),
        ),
        const SizedBox(height: 10),
        DistoSimulatorPanel(
          hardware: widget.hardware,
          onMeasure: _onSingleMeasure,
          onSimulateRoom: _onSimulateRoom,
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Codification Covadis',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _pointCtrl,
                        decoration: const InputDecoration(labelText: 'N° Point'),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _codeCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Code (ex: MUR D)',
                        ),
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
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _labelCtrl,
                  decoration: const InputDecoration(labelText: 'Libellé'),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: AppConstants.commonCodes
                      .map(
                        (c) => ActionChip(
                          label: Text(c, style: const TextStyle(fontSize: 11)),
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _codeCtrl.text = c,
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: AppConstants.codingModifiers.map((entry) {
                    final (mod, desc) = entry;
                    return ActionChip(
                      label: Text('$mod ($desc)',
                          style: const TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _applyModifier(mod),
                    );
                  }).toList(),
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
                      return ListTile(
                        dense: true,
                        title: Text(
                          '${pt.pointNumber} ${pt.code.isNotEmpty ? "[${pt.code}]" : ""} ${pt.label}',
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          'X: ${pt.x.toStringAsFixed(2)}  Y: ${pt.y.toStringAsFixed(2)}  Z: ${pt.z.toStringAsFixed(2)}',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18),
                          tooltip: 'Supprimer',
                          onPressed: () => widget.controller
                              .deleteObservation(pt.observationId.toInt()),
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
