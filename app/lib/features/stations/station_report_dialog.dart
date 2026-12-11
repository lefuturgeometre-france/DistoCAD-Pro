import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/topo_api.dart' as rust_api;
import '../../src/rust/db/sqlite.dart';
import '../exports/pdf_report_generator.dart';
import '../projects/topo_project_controller.dart';

class StationReportDialog extends StatefulWidget {
  final TopoProjectController controller;
  final int? surveyIdOverride;
  final String? surveyNameOverride;

  const StationReportDialog({
    super.key,
    required this.controller,
    this.surveyIdOverride,
    this.surveyNameOverride,
  });

  @override
  State<StationReportDialog> createState() => _StationReportDialogState();
}

class _StationReportDialogState extends State<StationReportDialog> {
  final _warnCtrl = TextEditingController(text: '5.0');
  final _failCtrl = TextEditingController(text: '10.0');
  StationDeviationReportDto? _report;
  bool _loading = true;
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _warnCtrl.dispose();
    _failCtrl.dispose();
    super.dispose();
  }

  double get _warnMm =>
      double.tryParse(_warnCtrl.text.replaceAll(',', '.')) ?? 5.0;
  double get _failMm =>
      double.tryParse(_failCtrl.text.replaceAll(',', '.')) ?? 10.0;

  int? get _surveyId =>
      widget.surveyIdOverride ?? widget.controller.activeSurvey?.id.toInt();

  Future<void> _load() async {
    final sid = _surveyId;
    if (sid == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    try {
      final rep = await rust_api.getStationDeviationReport(
        surveyId: sid,
        warnThresholdMm: _warnMm,
        failThresholdMm: _failMm,
      );
      if (mounted) {
        setState(() {
          _report = rep;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusMsg = 'Erreur chargement rapport : $e';
          _loading = false;
        });
      }
    }
  }

  Color _statusColor(String st) {
    return switch (st) {
      'CONFORME' => Colors.green,
      'ALERTE' => Colors.orange,
      _ => Colors.red,
    };
  }

  Future<void> _exportCsv() async {
    final sid = _surveyId;
    if (sid == null) return;
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Exporter Rapport Écarts (.csv)',
      fileName: 'rapport_ecarts_stations.csv',
      bytes: Uint8List(0),
    );
    final path = uri?.toFilePath();
    if (path == null || path.isEmpty) return;
    await rust_api.exportStationReportCsv(
      surveyId: sid,
      outputPath: path,
      warnThresholdMm: _warnMm,
      failThresholdMm: _failMm,
    );
    if (mounted) {
      setState(() => _statusMsg = 'CSV exporté : $path');
    }
  }

  Future<void> _exportPdf() async {
    final rep = _report;
    final proj = widget.controller.activeProject;
    if (rep == null || proj == null) return;
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Exporter Rapport Écarts (.pdf)',
      fileName: 'rapport_ecarts_stations.pdf',
      bytes: Uint8List(0),
    );
    final path = uri?.toFilePath();
    if (path == null || path.isEmpty) return;
    await PdfReportGenerator.generateStationReportPdf(
      projectName: proj.name,
      surveyName: widget.surveyNameOverride ??
          widget.controller.activeSurvey?.name ??
          'Relevé',
      report: rep,
      outputPath: path,
    );
    if (mounted) {
      setState(() => _statusMsg = 'PDF exporté : $path');
    }
  }

  @override
  Widget build(BuildContext context) {
    final rep = _report;
    return AlertDialog(
      title: const Text('Rapport de Stations & Écarts Topographiques'),
      content: SizedBox(
        width: 820,
        height: 540,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 120,
                  child: TextField(
                    controller: _warnCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration:
                        const InputDecoration(labelText: 'Seuil Alerte (mm)'),
                  ),
                ),
                SizedBox(
                  width: 130,
                  child: TextField(
                    controller: _failCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration:
                        const InputDecoration(labelText: 'Seuil Tolérance (mm)'),
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: _load,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Recalculer'),
                ),
                if (rep != null)
                  Chip(
                    backgroundColor:
                        _statusColor(rep.globalStatus).withValues(alpha: 0.18),
                    label: Text(
                      'Global : ${rep.globalStatus} • RMS XY ${rep.globalRmsXyMm.toStringAsFixed(2)} mm • Max ${rep.globalMaxDxyMm.toStringAsFixed(2)} mm',
                      style: TextStyle(
                        color: _statusColor(rep.globalStatus),
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : rep == null || rep.stations.isEmpty
                      ? const Center(
                          child: Text('Aucune station trouvée dans ce relevé.'),
                        )
                      : ListView.separated(
                          itemCount: rep.stations.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (ctx, i) {
                            final st = rep.stations[i];
                            final col = _statusColor(st.status);
                            return Card(
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Icon(Icons.change_history,
                                            color: Colors.red, size: 18),
                                        const SizedBox(width: 6),
                                        Text(
                                          '${st.stationName} [${st.stationType}]',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.bold),
                                        ),
                                        const SizedBox(width: 8),
                                        Chip(
                                          label: Text(st.status,
                                              style: TextStyle(
                                                  color: col, fontSize: 11)),
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        const Spacer(),
                                        Text(
                                          '${st.pointCount} pts levés',
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Xs=${st.x.toStringAsFixed(3)}  Ys=${st.y.toStringAsFixed(3)}  Zs=${st.z.toStringAsFixed(3)}  |  G0=${st.g0Deg.toStringAsFixed(4)}°  hi=${st.instrumentHeight.toStringAsFixed(2)}m',
                                      style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 11.5),
                                    ),
                                    if (st.stationType != 'INITIALE')
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          'RMS XY=${st.rmsXyMm.toStringAsFixed(2)} mm  |  RMS Z=${st.rmsZMm.toStringAsFixed(2)} mm  |  Max dXY=${st.maxDxyMm.toStringAsFixed(2)} mm  |  Échelle=${st.scaleFactor.toStringAsFixed(6)}  |  ΔG0=${st.deltaG0Deg.toStringAsFixed(4)}°  |  Contrôle Dist=${st.controlDistDiffMm.toStringAsFixed(2)} mm',
                                          style: const TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 11),
                                        ),
                                      ),
                                    if (st.residuals.isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      SingleChildScrollView(
                                        scrollDirection: Axis.horizontal,
                                        child: DataTable(
                                          headingRowHeight: 28,
                                          dataRowMinHeight: 24,
                                          dataRowMaxHeight: 28,
                                          columns: const [
                                            DataColumn(label: Text('Repère')),
                                            DataColumn(
                                                label: Text('Connu (X,Y,Z)')),
                                            DataColumn(
                                                label: Text('Mesuré (X,Y,Z)')),
                                            DataColumn(label: Text('ΔX (mm)')),
                                            DataColumn(label: Text('ΔY (mm)')),
                                            DataColumn(label: Text('ΔXY (mm)')),
                                            DataColumn(label: Text('ΔZ (mm)')),
                                          ],
                                          rows: st.residuals.map((r) {
                                            return DataRow(cells: [
                                              DataCell(Text(r.label)),
                                              DataCell(Text(
                                                  '${r.knownX.toStringAsFixed(3)}, ${r.knownY.toStringAsFixed(3)}, ${r.knownZ.toStringAsFixed(3)}')),
                                              DataCell(Text(
                                                  '${r.measuredX.toStringAsFixed(3)}, ${r.measuredY.toStringAsFixed(3)}, ${r.measuredZ.toStringAsFixed(3)}')),
                                              DataCell(Text(
                                                  r.dxMm.toStringAsFixed(2))),
                                              DataCell(Text(
                                                  r.dyMm.toStringAsFixed(2))),
                                              DataCell(Text(
                                                r.dxyMm.toStringAsFixed(2),
                                                style: TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  color: _statusColor(
                                                    r.dxyMm > _failMm
                                                        ? 'HORS_TOLERANCE'
                                                        : (r.dxyMm > _warnMm
                                                            ? 'ALERTE'
                                                            : 'CONFORME'),
                                                  ),
                                                ),
                                              )),
                                              DataCell(Text(
                                                  r.dzMm.toStringAsFixed(2))),
                                            ]);
                                          }).toList(),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
            ),
            if (_statusMsg != null) ...[
              const SizedBox(height: 6),
              Text(_statusMsg!, style: const TextStyle(fontSize: 12)),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton.icon(
          onPressed: rep == null ? null : _exportCsv,
          icon: const Icon(Icons.table_chart_outlined, size: 16),
          label: const Text('Exporter CSV'),
        ),
        FilledButton.tonalIcon(
          onPressed: rep == null ? null : _exportPdf,
          icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
          label: const Text('Exporter PDF'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}
