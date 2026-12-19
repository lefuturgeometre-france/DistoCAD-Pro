import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../src/rust/db/models.dart';
import '../../src/rust/api/topo_api.dart' as rust_api;
import '../../src/rust/db/sqlite.dart';
import '../../src/rust/math/auto_match.dart';
import '../../src/rust/math/helmert.dart';
import '../hardware/disto_hardware_service.dart';
import '../projects/topo_project_controller.dart';

class _AutoSightingRow {
  final TextEditingController hzCtrl;
  final TextEditingController vCtrl;
  final TextEditingController diCtrl;
  final TextEditingController htCtrl;
  bool measured = false;
  String? matchedLabel;

  _AutoSightingRow({double hz = 0.0, double v = 90.0, double di = 5.0})
      : hzCtrl = TextEditingController(text: hz.toStringAsFixed(2)),
        vCtrl = TextEditingController(text: v.toStringAsFixed(2)),
        diCtrl = TextEditingController(text: di.toStringAsFixed(4)),
        htCtrl = TextEditingController(
          text: AppConstants.defaultTargetHeight.toStringAsFixed(2),
        );

  void dispose() {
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

class _HelmertResectionDialogState extends State<HelmertResectionDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;

  // Mode A: Return to existing station
  StationDto? _modeAStation;
  MeasuredPointDto? _modeARefPoint;
  final _modeAHzCtrl = TextEditingController(text: '0.00');
  final _modeAVCtrl = TextEditingController(text: '90.00');
  final _modeADiCtrl = TextEditingController(text: '5.0000');
  double? _modeANewG0Rad;
  double? _modeADeltaG0Deg;
  double? _modeADeltaDistMm;

  // Mode B: Free station + Auto-match 3+ references
  late final TextEditingController _stationNameCtrl;
  final _hiCtrl = TextEditingController(
    text: AppConstants.defaultInstrumentHeight.toStringAsFixed(2),
  );
  final _tolCmCtrl = TextEditingController(text: '2.0');
  final List<_AutoSightingRow> _sightings = [
    _AutoSightingRow(),
    _AutoSightingRow(),
    _AutoSightingRow(),
  ];
  HelmertResult? _helmertResult;
  String? _calcError;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
    _modeAStation = widget.controller.activeStation ??
        widget.controller.stations.firstOrNull;
    _modeARefPoint = widget.controller.points
            .where((p) => p.isReferencePoint)
            .firstOrNull ??
        widget.controller.points.firstOrNull;

    final nextIdx = widget.controller.stations.length + 1;
    _stationNameCtrl = TextEditingController(text: 'S$nextIdx');
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _modeAHzCtrl.dispose();
    _modeAVCtrl.dispose();
    _modeADiCtrl.dispose();
    _stationNameCtrl.dispose();
    _hiCtrl.dispose();
    _tolCmCtrl.dispose();
    for (final s in _sightings) {
      s.dispose();
    }
    super.dispose();
  }

  double _parse(TextEditingController c, double fallback) =>
      double.tryParse(c.text.replaceAll(',', '.')) ?? fallback;

  Future<void> _measureModeA() async {
    final st = _modeAStation;
    final ref = _modeARefPoint;
    if (st == null || ref == null) return;
    try {
      final m = await widget.hardware.measureManual(
        hzDeg: _parse(_modeAHzCtrl, 0.0),
        vDeg: _parse(_modeAVCtrl, 90.0),
        slopeDistM: _parse(_modeADiCtrl, 5.0),
      );
      _modeAHzCtrl.text = m.hzDeg.toStringAsFixed(2);
      _modeAVCtrl.text = m.vDeg.toStringAsFixed(2);
      _modeADiCtrl.text = m.slopeDistM.toStringAsFixed(4);

      final dx = ref.x - st.x;
      final dy = ref.y - st.y;
      final theoDist = math.sqrt(dx * dx + dy * dy);
      final measDh = m.slopeDistM * math.sin(m.vDeg * math.pi / 180.0);
      final theoBearing = math.atan2(dx, dy);
      var newG0 = theoBearing - (m.hzDeg * math.pi / 180.0);
      while (newG0 < 0) {
        newG0 += 2 * math.pi;
      }
      var deltaDeg = (newG0 - st.g0Orientation) * 180.0 / math.pi;
      while (deltaDeg > 180) {
        deltaDeg -= 360;
      }
      while (deltaDeg < -180) {
        deltaDeg += 360;
      }

      setState(() {
        _modeANewG0Rad = newG0;
        _modeADeltaG0Deg = deltaDeg;
        _modeADeltaDistMm = (measDh - theoDist) * 1000.0;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString()), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _applyModeA() async {
    final st = _modeAStation;
    final g0 = _modeANewG0Rad;
    if (st == null || g0 == null) return;
    await widget.controller.updateStationOrientation(
      station: st,
      newG0Rad: g0,
    );
    final sid = widget.controller.activeSurvey?.id;
    if (sid != null) {
      await rust_api.saveStationResectionReport(
        surveyId: sid,
        stationId: st.id,
        stationType: 'RETOUR',
        rmsXyMm: (_modeADeltaDistMm ?? 0.0).abs(),
        rmsZMm: 0.0,
        maxDxyMm: (_modeADeltaDistMm ?? 0.0).abs(),
        scaleFactor: 1.0,
        deltaG0Deg: _modeADeltaG0Deg ?? 0.0,
        controlDistDiffMm: _modeADeltaDistMm ?? 0.0,
        residuals: const [],
      );
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _measureSighting(_AutoSightingRow row) async {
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
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString()), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _runAutoMatch() async {
    final inputs = <AutoMatchSighting>[];
    for (var i = 0; i < _sightings.length; i++) {
      final r = _sightings[i];
      if (!r.measured) continue;
      inputs.add(
        AutoMatchSighting(
          sightingIndex: i + 1,
          hzRad: _parse(r.hzCtrl, 0.0) * math.pi / 180.0,
          vRad: _parse(r.vCtrl, 90.0) * math.pi / 180.0,
          slopeDist: _parse(r.diCtrl, 1.0),
          targetHeight: _parse(r.htCtrl, 1.5),
        ),
      );
    }

    if (inputs.length < 3) {
      setState(() {
        _calcError = 'Mesurez au moins 3 visées pour la détection automatique.';
        _helmertResult = null;
      });
      return;
    }

    try {
      final tolM = _parse(_tolCmCtrl, 2.0) / 100.0;
      final res = await widget.controller.autoMatchReferences(
        sightings: inputs,
        instrumentHeight: _parse(_hiCtrl, 1.5),
        toleranceM: tolM,
      );

      for (final r in _sightings) {
        r.matchedLabel = null;
      }
      for (final m in res.matches) {
        final idx = m.sightingIndex.toInt() - 1;
        if (idx >= 0 && idx < _sightings.length) {
          _sightings[idx].matchedLabel = m.pointNumber;
        }
      }

      setState(() {
        _helmertResult = res.helmert;
        _calcError = null;
      });
    } catch (e) {
      setState(() {
        _helmertResult = null;
        _calcError = e.toString();
      });
    }
  }

  Color _residualColor(double meters) {
    final mm = meters.abs() * 1000.0;
    if (mm < 5.0) return Colors.green;
    if (mm <= 10.0) return Colors.orange;
    return Colors.red;
  }

  Future<void> _applyModeB() async {
    final res = _helmertResult;
    if (res == null) return;
    await widget.controller.applyHelmertStation(
      stationName: _stationNameCtrl.text.isEmpty
          ? 'S_NEW'
          : _stationNameCtrl.text,
      result: res,
      instrumentHeight: _parse(_hiCtrl, 1.5),
    );
    final sid = widget.controller.activeSurvey?.id;
    final activeSt = widget.controller.activeStation;
    if (sid != null && activeSt != null) {
      double maxDxyMm = 0.0;
      final resDtos = res.residuals.map((r) {
        final dxyMm = r.dxy * 1000.0;
        if (dxyMm > maxDxyMm) maxDxyMm = dxyMm;
        return StationResidualReportDto(
          label: r.label,
          knownX: 0,
          knownY: 0,
          knownZ: 0,
          measuredX: r.dx,
          measuredY: r.dy,
          measuredZ: r.dz,
          dxMm: r.dx * 1000.0,
          dyMm: r.dy * 1000.0,
          dxyMm: dxyMm,
          dzMm: r.dz * 1000.0,
        );
      }).toList();
      await rust_api.saveStationResectionReport(
        surveyId: sid,
        stationId: activeSt.id,
        stationType: 'LIBRE_HELMERT',
        rmsXyMm: res.rmsXy * 1000.0,
        rmsZMm: res.rmsZ * 1000.0,
        maxDxyMm: maxDxyMm,
        scaleFactor: res.scaleFactor,
        deltaG0Deg: 0.0,
        controlDistDiffMm: 0.0,
        residuals: resDtos,
      );
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final stations = widget.controller.stations;
    final points = widget.controller.points;

    return AlertDialog(
      title: const Text('Changement de Station / Recalage'),
      content: SizedBox(
        width: 780,
        height: 560,
        child: Column(
          children: [
            TabBar(
              controller: _tabCtrl,
              tabs: const [
                Tab(text: 'Existante'),
                Tab(text: 'Libre (Auto)'),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: TabBarView(
                controller: _tabCtrl,
                children: [
                  // MODE A
                  SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DropdownButtonFormField<int>(
                          isExpanded: true,
                          initialValue: _modeAStation?.id.toInt(),
                          decoration: const InputDecoration(
                            labelText: 'Station existante',
                          ),
                          items: stations
                              .map(
                                (s) => DropdownMenuItem<int>(
                                  value: s.id.toInt(),
                                  child: Text(
                                    '${s.name} (${s.x.toStringAsFixed(2)}, ${s.y.toStringAsFixed(2)}, ${s.z.toStringAsFixed(2)})',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (id) {
                            setState(() {
                              _modeAStation = stations
                                  .where((s) => s.id.toInt() == id)
                                  .firstOrNull;
                            });
                          },
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<int>(
                          isExpanded: true,
                          initialValue: _modeARefPoint?.observationId.toInt(),
                          decoration: const InputDecoration(
                            labelText: 'Point de référence connu visé',
                          ),
                          items: points
                              .map(
                                (p) => DropdownMenuItem<int>(
                                  value: p.observationId.toInt(),
                                  child: Text(
                                    '${p.pointNumber} ${p.isReferencePoint ? "(Repère)" : ""} • (${p.x.toStringAsFixed(2)}, ${p.y.toStringAsFixed(2)})',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (id) {
                            setState(() {
                              _modeARefPoint = points
                                  .where((p) => p.observationId.toInt() == id)
                                  .firstOrNull;
                            });
                          },
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _modeAHzCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Hz (°)', isDense: true),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _modeAVCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'V (°)', isDense: true),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                controller: _modeADiCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Di (m)', isDense: true),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        FilledButton.tonalIcon(
                          onPressed: _measureModeA,
                          icon: const Icon(Icons.radar, size: 16),
                          label: const Text('Mesurer référence'),
                        ),
                        const SizedBox(height: 14),
                        if (_modeANewG0Rad != null)
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Nouveau G0 : ${(_modeANewG0Rad! * 180 / math.pi).toStringAsFixed(4)}°',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold),
                                  ),
                                  Text(
                                    'Écart angulaire vs précédent G0 : ${_modeADeltaG0Deg!.toStringAsFixed(4)}°',
                                  ),
                                  Text(
                                    'Écart distance Dh : ${_modeADeltaDistMm!.toStringAsFixed(1)} mm',
                                    style: TextStyle(
                                      color: _residualColor(
                                          _modeADeltaDistMm! / 1000.0),
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _modeANewG0Rad == null ? null : _applyModeA,
                          child: const Text('Recalibrer G0 et activer'),
                        ),
                      ],
                    ),
                  ),

                  // MODE B
                  SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SizedBox(
                              width: 120,
                              child: TextField(
                                controller: _stationNameCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Station', isDense: true),
                              ),
                            ),
                            SizedBox(
                              width: 80,
                              child: TextField(
                                controller: _hiCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'hi (m)', isDense: true),
                              ),
                            ),
                            SizedBox(
                              width: 95,
                              child: TextField(
                                controller: _tolCmCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Tol. (cm)', isDense: true),
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () {
                                setState(() {
                                  _sightings.add(_AutoSightingRow());
                                });
                              },
                              icon: const Icon(Icons.add, size: 16),
                              label: const Text('Visée'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ..._sightings.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final r = entry.value;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 6),
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          r.matchedLabel == null
                                              ? 'Visée ${idx + 1}'
                                              : 'Visée ${idx + 1} → ${r.matchedLabel}',
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            color: r.matchedLabel != null
                                                ? Colors.green
                                                : null,
                                          ),
                                        ),
                                      ),
                                      FilledButton.tonalIcon(
                                        style: FilledButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10),
                                        ),
                                        onPressed: () => _measureSighting(r),
                                        icon: Icon(
                                          r.measured
                                              ? Icons.check_circle
                                              : Icons.radar,
                                          size: 16,
                                          color:
                                              r.measured ? Colors.green : null,
                                        ),
                                        label: const Text('Mesurer'),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: r.hzCtrl,
                                          decoration: const InputDecoration(
                                              labelText: 'Hz (°)',
                                              isDense: true),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: TextField(
                                          controller: r.vCtrl,
                                          decoration: const InputDecoration(
                                              labelText: 'V (°)',
                                              isDense: true),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: TextField(
                                          controller: r.diCtrl,
                                          decoration: const InputDecoration(
                                              labelText: 'Di (m)',
                                              isDense: true),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          onPressed: _runAutoMatch,
                          icon: const Icon(Icons.auto_fix_high),
                          label: const Text(
                              'Détecter automatiquement les repères & Calculer'),
                        ),
                        const SizedBox(height: 8),
                        if (_calcError != null)
                          Text(_calcError!,
                              style: const TextStyle(color: Colors.orange)),
                        if (_helmertResult != null)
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
                                    'Station : X=${_helmertResult!.stationX.toStringAsFixed(3)}  '
                                    'Y=${_helmertResult!.stationY.toStringAsFixed(3)}  '
                                    'Z=${_helmertResult!.stationZ.toStringAsFixed(3)}  '
                                    'G0=${(_helmertResult!.g0OrientationRad * 180 / math.pi).toStringAsFixed(3)}°',
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    'RMS XY : ${(_helmertResult!.rmsXy * 1000).toStringAsFixed(1)} mm   •   '
                                    'RMS Z : ${(_helmertResult!.rmsZ * 1000).toStringAsFixed(1)} mm',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  DataTable(
                                    headingRowHeight: 30,
                                    dataRowMinHeight: 28,
                                    dataRowMaxHeight: 32,
                                    columns: const [
                                      DataColumn(label: Text('Repère')),
                                      DataColumn(label: Text('ΔX (mm)')),
                                      DataColumn(label: Text('ΔY (mm)')),
                                      DataColumn(label: Text('ΔXY (mm)')),
                                      DataColumn(label: Text('ΔZ (mm)')),
                                    ],
                                    rows: _helmertResult!.residuals.map((res) {
                                      final c = _residualColor(res.dxy);
                                      return DataRow(
                                        cells: [
                                          DataCell(Text(res.label)),
                                          DataCell(Text((res.dx * 1000)
                                              .toStringAsFixed(1))),
                                          DataCell(Text((res.dy * 1000)
                                              .toStringAsFixed(1))),
                                          DataCell(
                                            Text(
                                              (res.dxy * 1000)
                                                  .toStringAsFixed(1),
                                              style: TextStyle(
                                                color: c,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                          DataCell(Text((res.dz * 1000)
                                              .toStringAsFixed(1))),
                                        ],
                                      );
                                    }).toList(),
                                  ),
                                  const SizedBox(height: 8),
                                  FilledButton(
                                    onPressed: _applyModeB,
                                    child: const Text(
                                        'Valider et activer la station'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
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
