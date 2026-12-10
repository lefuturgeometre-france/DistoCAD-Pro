import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../src/rust/db/models.dart';
import '../../src/rust/math/helmert.dart';
import '../hardware/disto_hardware_service.dart';
import '../projects/topo_project_controller.dart';

class _RefRowState {
  String label;
  final TextEditingController xCtrl;
  final TextEditingController yCtrl;
  final TextEditingController zCtrl;
  final TextEditingController hzCtrl;
  final TextEditingController vCtrl;
  final TextEditingController diCtrl;
  final TextEditingController htCtrl;
  bool measured = false;

  _RefRowState({
    required this.label,
    double x = 1000.0,
    double y = 1000.0,
    double z = 100.0,
    double hz = 0.0,
    double v = 90.0,
    double di = 5.0,
  })  : xCtrl = TextEditingController(text: x.toStringAsFixed(3)),
        yCtrl = TextEditingController(text: y.toStringAsFixed(3)),
        zCtrl = TextEditingController(text: z.toStringAsFixed(3)),
        hzCtrl = TextEditingController(text: hz.toStringAsFixed(2)),
        vCtrl = TextEditingController(text: v.toStringAsFixed(2)),
        diCtrl = TextEditingController(text: di.toStringAsFixed(4)),
        htCtrl = TextEditingController(
          text: AppConstants.defaultTargetHeight.toStringAsFixed(2),
        );

  void dispose() {
    xCtrl.dispose();
    yCtrl.dispose();
    zCtrl.dispose();
    hzCtrl.dispose();
    vCtrl.dispose();
    diCtrl.dispose();
    htCtrl.dispose();
  }
}

class HelmertResectionDialog extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;

  const HelmertResectionDialog({
    super.key,
    required this.controller,
    required this.hardware,
  });

  @override
  State<HelmertResectionDialog> createState() => _HelmertResectionDialogState();
}

class _HelmertResectionDialogState extends State<HelmertResectionDialog> {
  late final TextEditingController _stationNameCtrl;
  final _hiCtrl = TextEditingController(
    text: AppConstants.defaultInstrumentHeight.toStringAsFixed(2),
  );
  bool _useScale = false;
  final List<_RefRowState> _refs = [];
  HelmertResult? _result;
  String? _calcError;

  @override
  void initState() {
    super.initState();
    final nextIdx = widget.controller.stations.length + 1;
    _stationNameCtrl = TextEditingController(text: 'S$nextIdx');

    final pts = widget.controller.points;
    if (pts.length >= 2) {
      for (var i = 0; i < math.min(pts.length, 3); i++) {
        _refs.add(
          _RefRowState(
            label: pts[i].pointNumber,
            x: pts[i].x,
            y: pts[i].y,
            z: pts[i].z,
          ),
        );
      }
    } else {
      _refs.add(_RefRowState(label: 'Ref1', x: 1003.0, y: 1002.0, z: 100.0));
      _refs.add(_RefRowState(label: 'Ref2', x: 1003.0, y: 998.0, z: 100.0));
    }
  }

  @override
  void dispose() {
    _stationNameCtrl.dispose();
    _hiCtrl.dispose();
    for (final r in _refs) {
      r.dispose();
    }
    super.dispose();
  }

  double _parse(TextEditingController c, double fallback) =>
      double.tryParse(c.text.replaceAll(',', '.')) ?? fallback;

  Future<void> _measureReference(_RefRowState row) async {
    try {
      final m = await widget.hardware.measureManual(
        hzDeg: _parse(row.hzCtrl, 0.0),
        vDeg: _parse(row.vCtrl, 90.0),
        slopeDistM: _parse(row.diCtrl, 5.0),
      );
      row.hzCtrl.text = m.hzDeg.toStringAsFixed(2);
      row.vCtrl.text = m.vDeg.toStringAsFixed(2);
      row.diCtrl.text = m.slopeDistM.toStringAsFixed(4);
      setState(() => row.measured = true);
      await _recalculate();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString()), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _recalculate() async {
    final measuredRefs = _refs.where((r) => r.measured).toList();
    if (measuredRefs.length < 2) {
      setState(() {
        _result = null;
        _calcError = 'Mesurez au moins 2 points de référence.';
      });
      return;
    }

    try {
      final inputs = measuredRefs.map((r) {
        return HelmertReferenceInput(
          label: r.label,
          knownX: _parse(r.xCtrl, 0.0),
          knownY: _parse(r.yCtrl, 0.0),
          knownZ: _parse(r.zCtrl, 0.0),
          hzRad: _parse(r.hzCtrl, 0.0) * math.pi / 180.0,
          vRad: _parse(r.vCtrl, 90.0) * math.pi / 180.0,
          slopeDist: _parse(r.diCtrl, 1.0),
          targetHeight: _parse(r.htCtrl, 1.5),
        );
      }).toList();

      final res = await widget.controller.computeHelmert(
        references: inputs,
        instrumentHeight: _parse(_hiCtrl, 1.5),
        useScale: _useScale,
      );
      if (mounted) {
        setState(() {
          _result = res;
          _calcError = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _result = null;
          _calcError = e.toString();
        });
      }
    }
  }

  Color _residualColor(double meters) {
    final mm = meters.abs() * 1000.0;
    if (mm < 5.0) return Colors.green;
    if (mm <= 10.0) return Colors.orange;
    return Colors.red;
  }

  Future<void> _applyStation() async {
    final res = _result;
    if (res == null) return;
    await widget.controller.applyHelmertStation(
      stationName: _stationNameCtrl.text.isEmpty
          ? 'S_NEW'
          : _stationNameCtrl.text,
      result: res,
      instrumentHeight: _parse(_hiCtrl, 1.5),
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final existingPoints = widget.controller.points;
    return AlertDialog(
      title: const Text('Changement de station / Recalage (Helmert 2D)'),
      content: SizedBox(
        width: 760,
        height: 540,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _stationNameCtrl,
                      decoration:
                          const InputDecoration(labelText: 'Nouvelle station'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _hiCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'hi (m)'),
                      onChanged: (_) => _recalculate(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilterChip(
                    label: const Text('Facteur d\'échelle'),
                    selected: _useScale,
                    onSelected: (v) {
                      setState(() => _useScale = v);
                      _recalculate();
                    },
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () {
                      setState(() {
                        _refs.add(_RefRowState(label: 'Ref${_refs.length + 1}'));
                      });
                    },
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Ajouter réf.'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ..._refs.asMap().entries.map((entry) {
                final idx = entry.key;
                final r = entry.value;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            if (existingPoints.isNotEmpty)
                              SizedBox(
                                width: 150,
                                child: DropdownButtonFormField<int>(
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                      labelText: 'Point connu'),
                                  items: existingPoints
                                      .map(
                                        (MeasuredPointDto p) =>
                                            DropdownMenuItem<int>(
                                          value: p.observationId.toInt(),
                                          child: Text(p.pointNumber),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (id) {
                                    final pt = existingPoints
                                        .where((p) =>
                                            p.observationId.toInt() == id)
                                        .firstOrNull;
                                    if (pt != null) {
                                      setState(() {
                                        r.label = pt.pointNumber;
                                        r.xCtrl.text = pt.x.toStringAsFixed(3);
                                        r.yCtrl.text = pt.y.toStringAsFixed(3);
                                        r.zCtrl.text = pt.z.toStringAsFixed(3);
                                      });
                                      _recalculate();
                                    }
                                  },
                                ),
                              )
                            else
                              SizedBox(
                                width: 90,
                                child: Text(r.label,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold)),
                              ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: TextField(
                                controller: r.xCtrl,
                                decoration:
                                    const InputDecoration(labelText: 'X'),
                                onChanged: (_) => _recalculate(),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: TextField(
                                controller: r.yCtrl,
                                decoration:
                                    const InputDecoration(labelText: 'Y'),
                                onChanged: (_) => _recalculate(),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: TextField(
                                controller: r.zCtrl,
                                decoration:
                                    const InputDecoration(labelText: 'Z'),
                                onChanged: (_) => _recalculate(),
                              ),
                            ),
                            if (_refs.length > 2)
                              IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () {
                                  setState(() => _refs.removeAt(idx).dispose());
                                  _recalculate();
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: r.hzCtrl,
                                decoration:
                                    const InputDecoration(labelText: 'Hz (°)'),
                                onChanged: (_) => _recalculate(),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: TextField(
                                controller: r.vCtrl,
                                decoration:
                                    const InputDecoration(labelText: 'V (°)'),
                                onChanged: (_) => _recalculate(),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: TextField(
                                controller: r.diCtrl,
                                decoration:
                                    const InputDecoration(labelText: 'Di (m)'),
                                onChanged: (_) => _recalculate(),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonalIcon(
                              onPressed: () => _measureReference(r),
                              icon: Icon(
                                r.measured ? Icons.check_circle : Icons.radar,
                                size: 16,
                                color: r.measured ? Colors.green : null,
                              ),
                              label: const Text('Mesurer référence'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
              const SizedBox(height: 8),
              if (_calcError != null)
                Text(_calcError!, style: const TextStyle(color: Colors.orange)),
              if (_result != null) ...[
                Card(
                  color: Theme.of(context)
                      .colorScheme
                      .primaryContainer
                      .withValues(alpha: 0.25),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Station calculée : X=${_result!.stationX.toStringAsFixed(3)} m  '
                          'Y=${_result!.stationY.toStringAsFixed(3)} m  '
                          'Z=${_result!.stationZ.toStringAsFixed(3)} m  '
                          'G0=${(_result!.g0OrientationRad * 180 / math.pi).toStringAsFixed(3)}°',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'RMS XY : ${(_result!.rmsXy * 1000).toStringAsFixed(1)} mm   •   '
                          'RMS Z : ${(_result!.rmsZ * 1000).toStringAsFixed(1)} mm',
                          style: const TextStyle(fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        DataTable(
                          headingRowHeight: 32,
                          dataRowMinHeight: 30,
                          dataRowMaxHeight: 34,
                          columns: const [
                            DataColumn(label: Text('Réf.')),
                            DataColumn(label: Text('ΔX (mm)')),
                            DataColumn(label: Text('ΔY (mm)')),
                            DataColumn(label: Text('ΔXY (mm)')),
                            DataColumn(label: Text('ΔZ (mm)')),
                          ],
                          rows: _result!.residuals.map((res) {
                            final c = _residualColor(res.dxy);
                            return DataRow(
                              cells: [
                                DataCell(Text(res.label)),
                                DataCell(Text(
                                    (res.dx * 1000).toStringAsFixed(1))),
                                DataCell(Text(
                                    (res.dy * 1000).toStringAsFixed(1))),
                                DataCell(
                                  Text(
                                    (res.dxy * 1000).toStringAsFixed(1),
                                    style: TextStyle(
                                      color: c,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                DataCell(Text(
                                    (res.dz * 1000).toStringAsFixed(1))),
                              ],
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _result == null ? null : _applyStation,
          child: const Text('Valider et activer la station'),
        ),
      ],
    );
  }
}
