import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/topo_api.dart' as rust_api;
import '../projects/topo_project_controller.dart';
import 'pdf_report_generator.dart';

class ExportDialog extends StatefulWidget {
  final TopoProjectController controller;

  const ExportDialog({super.key, required this.controller});

  @override
  State<ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<ExportDialog> {
  String _dxfMode = 'PLAN';
  int _dxfDecimals = 3;
  String _csvSep = ';';
  final Set<String> _csvCols = {
    'Matricule',
    'X',
    'Y',
    'Z',
    'Code',
    'Libelle',
    'Station',
  };
  final _odaPathCtrl = TextEditingController();
  String _dwgVersion = 'ACAD2018';
  String _dwgEngineStatus = 'Vérification LibreDWG...';
  String? _lastExportedFile;
  bool _busy = false;
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    _loadDwgStatus();
  }

  Future<void> _loadDwgStatus() async {
    try {
      final st = await rust_api.getDwgConverterStatus();
      if (mounted) setState(() => _dwgEngineStatus = st);
    } catch (_) {}
  }

  static const _allCols = [
    'Matricule',
    'X',
    'Y',
    'Z',
    'Code',
    'Libelle',
    'Station',
    'Hz',
    'V',
    'Di',
  ];

  @override
  void dispose() {
    _odaPathCtrl.dispose();
    super.dispose();
  }

  Future<String?> _pickSavePath(String defaultName) async {
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Enregistrer l\'export',
      fileName: defaultName,
      bytes: Uint8List(0),
    );
    return uri?.toFilePath();
  }

  Future<void> _exportDxf() async {
    final survey = widget.controller.activeSurvey;
    if (survey == null) return;
    final path = await _pickSavePath('${survey.name}.dxf');
    if (path == null) return;

    setState(() {
      _busy = true;
      _statusMsg = null;
    });
    try {
      await rust_api.exportSurveyDxf(
        surveyId: survey.id,
        outputPath: path,
        mode: _dxfMode,
        decimals: _dxfDecimals,
        facadePlane: widget.controller.facadePlane,
      );
      setState(() => _statusMsg = 'DXF exporté : $path');
    } catch (e) {
      setState(() => _statusMsg = 'Erreur DXF : $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _exportDwgIntegrated() async {
    final survey = widget.controller.activeSurvey;
    if (survey == null) return;
    final dwgPath = await _pickSavePath('${survey.name}.dwg');
    if (dwgPath == null) return;

    setState(() {
      _busy = true;
      _statusMsg = 'Génération DXF et conversion DWG en cours...';
      _lastExportedFile = null;
    });
    try {
      final oda = _odaPathCtrl.text.trim();
      final res = await rust_api.exportSurveyDwg(
        surveyId: survey.id,
        outputPath: dwgPath,
        mode: _dxfMode,
        decimals: _dxfDecimals,
        facadePlane: widget.controller.facadePlane,
        dwgVersion: _dwgVersion,
        odaOverridePath: oda.isEmpty ? null : oda,
      );
      setState(() {
        _lastExportedFile = res.outputPath;
        _statusMsg =
            'DWG généré (${res.engineUsed}, ${res.headerVersion}, ${res.fileSizeBytes} octets) : ${res.outputPath}';
      });
    } catch (e) {
      setState(() => _statusMsg = 'Erreur DWG : $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _openExportFolder() async {
    final f = _lastExportedFile;
    if (f == null) return;
    final dir = File(f).parent.path;
    if (Platform.isWindows) {
      await Process.run('explorer.exe', [dir]);
    } else if (Platform.isMacOS) {
      await Process.run('open', [dir]);
    }
  }

  Future<void> _exportCsv() async {
    final survey = widget.controller.activeSurvey;
    if (survey == null) return;
    final path = await _pickSavePath('${survey.name}.csv');
    if (path == null) return;

    setState(() {
      _busy = true;
      _statusMsg = null;
    });
    try {
      await rust_api.exportSurveyCsv(
        surveyId: survey.id,
        outputPath: path,
        separator: _csvSep,
        columns: _allCols.where(_csvCols.contains).toList(),
      );
      setState(() => _statusMsg = 'CSV/TXT exporté : $path');
    } catch (e) {
      setState(() => _statusMsg = 'Erreur CSV : $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _exportLandXml() async {
    final project = widget.controller.activeProject;
    final survey = widget.controller.activeSurvey;
    if (project == null || survey == null) return;
    final path = await _pickSavePath('${survey.name}.xml');
    if (path == null) return;

    setState(() {
      _busy = true;
      _statusMsg = null;
    });
    try {
      await rust_api.exportSurveyLandxml(
        projectName: project.name,
        surveyId: survey.id,
        outputPath: path,
      );
      setState(() => _statusMsg = 'LandXML exporté : $path');
    } catch (e) {
      setState(() => _statusMsg = 'Erreur LandXML : $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _exportPdf() async {
    final project = widget.controller.activeProject;
    final survey = widget.controller.activeSurvey;
    if (project == null || survey == null) return;
    final path = await _pickSavePath('${survey.name}_rapport.pdf');
    if (path == null) return;

    setState(() {
      _busy = true;
      _statusMsg = null;
    });
    try {
      final stationReport = await rust_api.getStationDeviationReport(
        surveyId: survey.id,
        warnThresholdMm: 5.0,
        failThresholdMm: 10.0,
      );
      await PdfReportGenerator.generatePdf(
        project: project,
        survey: survey,
        stations: widget.controller.stations,
        points: widget.controller.points,
        cadScene: widget.controller.cadScene,
        photos: widget.controller.photos,
        outputPath: path,
        stationReport: stationReport,
      );
      setState(() => _statusMsg = 'Rapport PDF généré : $path');
    } catch (e) {
      setState(() => _statusMsg = 'Erreur PDF : $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Exports CAO & Rapports'),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // DXF & DWG Section
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Export DXF (AC1015) & Passerelle DWG',
                          style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          DropdownButton<String>(
                            value: _dxfMode,
                            items: const [
                              DropdownMenuItem(
                                  value: 'PLAN', child: Text('Plan 2D')),
                              DropdownMenuItem(
                                  value: 'FACADE', child: Text('Façade (U/V)')),
                              DropdownMenuItem(
                                  value: '3D', child: Text('3D (POLYLINE)')),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _dxfMode = v);
                            },
                          ),
                          DropdownButton<int>(
                            value: _dxfDecimals,
                            items: const [
                              DropdownMenuItem(
                                  value: 2, child: Text('Z : 2 décimales')),
                              DropdownMenuItem(
                                  value: 3, child: Text('Z : 3 décimales')),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _dxfDecimals = v);
                            },
                          ),
                          FilledButton.icon(
                            onPressed: _busy ? null : _exportDxf,
                            icon: const Icon(Icons.architecture, size: 16),
                            label: const Text('Exporter DXF'),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: _busy ? null : _exportDwgIntegrated,
                            icon: const Icon(Icons.save_alt, size: 16),
                            label: const Text('Exporter en DWG (1 clic)'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _dwgEngineStatus,
                        style: const TextStyle(fontSize: 11),
                      ),
                      if (_busy) ...[
                        const SizedBox(height: 6),
                        const LinearProgressIndicator(),
                      ],
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _odaPathCtrl,
                              decoration: const InputDecoration(
                                labelText:
                                    'Moteur externe ODA (optionnel, vide = LibreDWG intégré)',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          DropdownButton<String>(
                            value: _dwgVersion,
                            items: const [
                              DropdownMenuItem(
                                  value: 'ACAD2018', child: Text('DWG 2018')),
                              DropdownMenuItem(
                                  value: 'ACAD2013', child: Text('DWG 2013')),
                              DropdownMenuItem(
                                  value: 'ACAD2010', child: Text('DWG 2010')),
                              DropdownMenuItem(
                                  value: 'ACAD2000', child: Text('DWG 2000')),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _dwgVersion = v);
                            },
                          ),
                        ],
                      ),
                      if (_lastExportedFile != null) ...[
                        const SizedBox(height: 6),
                        TextButton.icon(
                          onPressed: _openExportFolder,
                          icon: const Icon(Icons.folder_open, size: 16),
                          label: const Text('Ouvrir le dossier'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),

              // CSV / TXT Section
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Export CSV / TXT',
                          style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        children: [
                          ChoiceChip(
                            label: const Text('Point-virgule (;)'),
                            selected: _csvSep == ';',
                            onSelected: (_) => setState(() => _csvSep = ';'),
                          ),
                          ChoiceChip(
                            label: const Text('Virgule (,)'),
                            selected: _csvSep == ',',
                            onSelected: (_) => setState(() => _csvSep = ','),
                          ),
                          ChoiceChip(
                            label: const Text('Tabulation'),
                            selected: _csvSep == '\t',
                            onSelected: (_) => setState(() => _csvSep = '\t'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: _allCols.map((c) {
                          return FilterChip(
                            label: Text(c, style: const TextStyle(fontSize: 11)),
                            selected: _csvCols.contains(c),
                            visualDensity: VisualDensity.compact,
                            onSelected: (v) {
                              setState(() {
                                if (v) {
                                  _csvCols.add(c);
                                } else {
                                  _csvCols.remove(c);
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _busy ? null : _exportCsv,
                            icon: const Icon(Icons.table_chart, size: 16),
                            label: const Text('Exporter CSV / TXT'),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: _busy ? null : _exportLandXml,
                            icon: const Icon(Icons.code, size: 16),
                            label: const Text('Exporter LandXML'),
                          ),
                          FilledButton.icon(
                            onPressed: _busy ? null : _exportPdf,
                            icon: const Icon(Icons.picture_as_pdf, size: 16),
                            label: const Text('Rapport PDF'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (_statusMsg != null) ...[
                const SizedBox(height: 8),
                Text(
                  _statusMsg!,
                  style: TextStyle(
                    color: _statusMsg!.startsWith('Erreur') ||
                            _statusMsg!.contains('introuvable')
                        ? Colors.orange
                        : Colors.green,
                    fontWeight: FontWeight.w600,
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
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}
