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
  final _odaPathCtrl = TextEditingController(
    text: r'C:\Program Files\ODA\ODAFileConverter\ODAFileConverter.exe',
  );
  String _dwgVersion = 'ACAD2018';
  bool _busy = false;
  String? _statusMsg;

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

  Future<void> _exportDwgViaOda() async {
    final survey = widget.controller.activeSurvey;
    if (survey == null) return;
    final odaExe = _odaPathCtrl.text.trim();
    if (!Platform.isWindows || !File(odaExe).existsSync()) {
      setState(() {
        _statusMsg =
            'ODA File Converter introuvable à "$odaExe". Installez ODA File Converter ou configurez son chemin.';
      });
      return;
    }

    final dwgPath = await _pickSavePath('${survey.name}.dwg');
    if (dwgPath == null) return;

    setState(() {
      _busy = true;
      _statusMsg = null;
    });
    try {
      final tempDir = await Directory.systemTemp.createTemp('distocad_oda_in_');
      final outDir = Directory(dwgPath).parent;
      final dxfTemp =
          '${tempDir.path}${Platform.pathSeparator}${File(dwgPath).uri.pathSegments.last.replaceAll('.dwg', '.dxf')}';

      await rust_api.exportSurveyDxf(
        surveyId: survey.id,
        outputPath: dxfTemp,
        mode: _dxfMode,
        decimals: _dxfDecimals,
        facadePlane: widget.controller.facadePlane,
      );

      final res = await Process.run(odaExe, [
        tempDir.path,
        outDir.path,
        _dwgVersion,
        'DWG',
        '0',
        '1',
      ]);
      await tempDir.delete(recursive: true);

      if (res.exitCode == 0) {
        setState(() => _statusMsg = 'DWG généré via ODA : $dwgPath');
      } else {
        setState(() => _statusMsg = 'Erreur ODA (${res.exitCode}) : ${res.stderr}');
      }
    } catch (e) {
      setState(() => _statusMsg = 'Erreur DWG : $e');
    } finally {
      setState(() => _busy = false);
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
      await PdfReportGenerator.generatePdf(
        project: project,
        survey: survey,
        stations: widget.controller.stations,
        points: widget.controller.points,
        cadScene: widget.controller.cadScene,
        photos: widget.controller.photos,
        outputPath: path,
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
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _odaPathCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Chemin ODAFileConverter.exe',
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
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _dwgVersion = v);
                            },
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: _busy ? null : _exportDwgViaOda,
                            child: const Text('Convertir DWG'),
                          ),
                        ],
                      ),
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
