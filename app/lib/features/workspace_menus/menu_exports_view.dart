import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/topo_api.dart' as rust_api;
import '../../src/rust/coding/parser.dart';
import '../../src/rust/db/models.dart';
import '../../src/rust/db/sqlite.dart';
import '../../src/rust/math/facade.dart';
import '../../src/rust/math/smart_room.dart';
import '../exports/export_dialog.dart';
import '../exports/pdf_report_generator.dart';
import '../photo_measure/photo_measure_view.dart';
import '../projects/topo_project_controller.dart';
import '../smart_room/smart_room_models.dart';
import '../stations/station_report_dialog.dart';

class MenuExportsView extends StatefulWidget {
  final TopoProjectController controller;

  const MenuExportsView({super.key, required this.controller});

  @override
  State<MenuExportsView> createState() => _MenuExportsViewState();
}

class _MenuExportsViewState extends State<MenuExportsView> {
  int? _selectedFacadeId; // null = active facade; -1 = all facades batch
  String? _statusMsg;

  Future<void> _exportAllFacadesDxf() async {
    final survey = widget.controller.activeSurvey;
    final facades = widget.controller.facades;
    if (survey == null || facades.isEmpty) return;
    final dirUri = await FilePicker.pickDirectory(
      dialogTitle: 'Dossier d\'export de toutes les façades (.dxf)',
    );
    final dirPath = dirUri?.toFilePath();
    if (dirPath == null || dirPath.isEmpty) return;

    var count = 0;
    for (final FacadeRecordDto f in facades) {
      final safe = f.name.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final out = '$dirPath${Platform.pathSeparator}${survey.name}_$safe.dxf';
      await rust_api.exportSurveyDxf(
        surveyId: survey.id,
        outputPath: out,
        mode: 'FACADE',
        decimals: 3,
        facadePlane: FacadePlaneDto(
          originX: f.originX,
          originY: f.originY,
          dirX: f.axisUX,
          dirY: f.axisUY,
          normalX: f.normalX,
          normalY: f.normalY,
        ),
      );
      count++;
    }
    if (mounted) {
      setState(() => _statusMsg = '$count façades exportées en DXF dans $dirPath');
    }
  }

  Future<void> _exportArchive() async {
    final project = widget.controller.activeProject;
    if (project == null) return;
    final safe = project.name.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Exporter Archive Portable (.distocad)',
      fileName: '$safe.distocad',
      bytes: Uint8List(0),
    );
    final path = uri?.toFilePath();
    if (path == null || path.isEmpty) return;
    await widget.controller.exportDistocadArchive(project, path);
    if (mounted) {
      setState(() => _statusMsg = 'Archive .distocad exportée : $path');
    }
  }

  Future<void> _exportFullPdf() async {
    final project = widget.controller.activeProject;
    final survey = widget.controller.activeSurvey;
    if (project == null || survey == null) return;
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Exporter Rapport PDF Complet',
      fileName: '${survey.name}_rapport.pdf',
      bytes: Uint8List(0),
    );
    final path = uri?.toFilePath();
    if (path == null || path.isEmpty) return;
    final rep = await rust_api.getStationDeviationReport(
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
      stationReport: rep,
    );
    if (mounted) {
      setState(() => _statusMsg = 'Rapport PDF complet généré : $path');
    }
  }

  Future<List<SmartRoomModel>> _loadSmartRooms(PlatformInt64 surveyId) async {
    final rawList = await rust_api.listSmartRooms(surveyId: surveyId);
    return rawList
        .map((r) => SmartRoomModel.fromJson(jsonDecode(r) as Map<String, dynamic>))
        .toList();
  }

  Future<void> _exportPlanOnlyPdf() async {
    final project = widget.controller.activeProject;
    final survey = widget.controller.activeSurvey;
    if (project == null || survey == null) return;
    final uri = await FilePicker.saveFile(
      dialogTitle: 'PDF Plan seul',
      fileName: '${survey.name}_plan.pdf',
      bytes: Uint8List(0),
    );
    final path = uri?.toFilePath();
    if (path == null || path.isEmpty) return;
    final rooms = await _loadSmartRooms(survey.id);
    await PdfReportGenerator.generatePlanOnlyPdf(
      project: project,
      survey: survey,
      points: widget.controller.points,
      cadScene: widget.controller.cadScene,
      smartRooms: rooms,
      outputPath: path,
    );
    if (mounted) setState(() => _statusMsg = 'PDF Plan seul généré : $path');
  }

  Future<void> _exportPhotoPdf() async {
    final project = widget.controller.activeProject;
    final photos = widget.controller.photos;
    if (project == null || photos.isEmpty) {
      if (mounted) {
        setState(() => _statusMsg = 'Aucune photo dans le projet.');
      }
      return;
    }
    final photo = photos.first;
    final uri = await FilePicker.saveFile(
      dialogTitle: 'PDF Photo cotée',
      fileName: '${project.name}_photo.pdf',
      bytes: Uint8List(0),
    );
    final path = uri?.toFilePath();
    if (path == null || path.isEmpty) return;
    final rawAnn = await rust_api.loadPhotoAnnotations(photoId: photo.id);
    final anns = rawAnn == null
        ? <PhotoAnnotationItem>[]
        : (jsonDecode(rawAnn) as List<dynamic>)
            .whereType<Map<String, dynamic>>()
            .map(PhotoAnnotationItem.fromJson)
            .toList();
    await PdfReportGenerator.generateAnnotatedPhotoPdf(
      project: project,
      photo: photo,
      annotations: anns,
      outputPath: path,
    );
    if (mounted) setState(() => _statusMsg = 'PDF Photo cotée généré : $path');
  }

  Future<void> _exportTechnicalPdf() async {
    final project = widget.controller.activeProject;
    final survey = widget.controller.activeSurvey;
    if (project == null || survey == null) return;
    final uri = await FilePicker.saveFile(
      dialogTitle: 'PDF Rapport Technique',
      fileName: '${survey.name}_technique.pdf',
      bytes: Uint8List(0),
    );
    final path = uri?.toFilePath();
    if (path == null || path.isEmpty) return;
    final rep = await rust_api.getStationDeviationReport(
      surveyId: survey.id,
      warnThresholdMm: 5.0,
      failThresholdMm: 10.0,
    );
    final rooms = await _loadSmartRooms(survey.id);
    final pairs = <(SmartRoomModel, RoomMetricsDto)>[];
    for (final r in rooms) {
      final m = await rust_api.computeSmartRoomMetrics(
          roomJson: jsonEncode(r.toJson()));
      pairs.add((r, m));
    }
    await PdfReportGenerator.generateTechnicalReportPdf(
      project: project,
      survey: survey,
      stationReport: rep,
      roomsWithMetrics: pairs,
      outputPath: path,
    );
    if (mounted) {
      setState(() => _statusMsg = 'PDF Rapport Technique généré : $path');
    }
  }

  Future<void> _exportEntireProjectPdf() async {
    final project = widget.controller.activeProject;
    if (project == null) return;
    final uri = await FilePicker.saveFile(
      dialogTitle: 'PDF Projet Entier (Dossier Complet)',
      fileName: '${project.name}_dossier_complet.pdf',
      bytes: Uint8List(0),
    );
    final path = uri?.toFilePath();
    if (path == null || path.isEmpty) return;

    final surveysData = <({
      SurveyDto survey,
      List<MeasuredPointDto> points,
      CadSceneDto cadScene,
      List<SmartRoomModel> smartRooms,
      List<RoomMetricsDto> roomMetrics,
      StationDeviationReportDto stationReport,
    })>[];

    for (final s in widget.controller.surveys) {
      final pts = await rust_api.listSurveyPoints(surveyId: s.id);
      final scene = await rust_api.buildSurveyCadScene(surveyId: s.id);
      final rooms = await _loadSmartRooms(s.id);
      final metrics = <RoomMetricsDto>[];
      for (final r in rooms) {
        metrics.add(await rust_api.computeSmartRoomMetrics(
            roomJson: jsonEncode(r.toJson())));
      }
      final rep = await rust_api.getStationDeviationReport(
        surveyId: s.id,
        warnThresholdMm: 5.0,
        failThresholdMm: 10.0,
      );
      surveysData.add((
        survey: s,
        points: pts,
        cadScene: scene,
        smartRooms: rooms,
        roomMetrics: metrics,
        stationReport: rep,
      ));
    }

    final annotatedPhotos = <(ProjectPhotoDto, List<PhotoAnnotationItem>)>[];
    for (final ph in widget.controller.photos) {
      final raw = await rust_api.loadPhotoAnnotations(photoId: ph.id);
      final anns = raw == null
          ? <PhotoAnnotationItem>[]
          : (jsonDecode(raw) as List<dynamic>)
              .whereType<Map<String, dynamic>>()
              .map(PhotoAnnotationItem.fromJson)
              .toList();
      annotatedPhotos.add((ph, anns));
    }

    await PdfReportGenerator.generateFullProjectPdf(
      project: project,
      notes: widget.controller.notes,
      surveysData: surveysData,
      annotatedPhotos: annotatedPhotos,
      outputPath: path,
    );
    if (mounted) {
      setState(() => _statusMsg = 'PDF Projet Entier généré : $path');
    }
  }

  @override
  Widget build(BuildContext context) {
    final facades = widget.controller.facades;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Exports CAO, Rapports & Archive Portable',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          if (facades.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('Export Mode Façade :'),
                    DropdownButton<int?>(
                      value: _selectedFacadeId,
                      hint: const Text('Façade active'),
                      items: [
                        const DropdownMenuItem(
                            value: null, child: Text('Façade active')),
                        ...facades.map(
                          (f) => DropdownMenuItem(
                            value: f.id.toInt(),
                            child: Text(f.name),
                          ),
                        ),
                      ],
                      onChanged: (v) async {
                        setState(() => _selectedFacadeId = v);
                        if (v != null) {
                          final f = facades
                              .where((e) => e.id.toInt() == v)
                              .firstOrNull;
                          if (f != null) {
                            await widget.controller.selectFacade(f);
                          }
                        }
                      },
                    ),
                    FilledButton.tonalIcon(
                      onPressed: _exportAllFacadesDxf,
                      icon: const Icon(Icons.copy_all, size: 16),
                      label: Text('Exporter les ${facades.length} façades (DXF)'),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _exportCard(
                icon: Icons.architecture,
                title: 'DXF / DWG / CSV / LandXML',
                subtitle:
                    'Assistant complet DXF R12, DWG 1-clic (LibreDWG/ODA), CSV/TXT & LandXML',
                buttonLabel: 'Ouvrir Exports CAO',
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => ExportDialog(controller: widget.controller),
                ),
              ),
              _exportCard(
                icon: Icons.map_outlined,
                title: '1. PDF Plan seul',
                subtitle:
                    'Cartouche pro, échelle auto, flèche Nord, plan vectoriel 2D / Smart Room',
                buttonLabel: 'PDF Plan seul',
                onPressed: _exportPlanOnlyPdf,
              ),
              _exportCard(
                icon: Icons.photo_camera_outlined,
                title: '2. PDF Photo cotée',
                subtitle:
                    'Grande photo annotée, tableau des cotes mesurées & remarques',
                buttonLabel: 'PDF Photo cotée',
                onPressed: _exportPhotoPdf,
              ),
              _exportCard(
                icon: Icons.analytics_outlined,
                title: '3. PDF Rapport Technique',
                subtitle:
                    'Stations, résidus mm + tableau des surfaces (Carrez, murs nets, volumes)',
                buttonLabel: 'PDF Technique',
                onPressed: _exportTechnicalPdf,
              ),
              _exportCard(
                icon: Icons.menu_book_outlined,
                title: '4. PDF Projet Entier',
                subtitle:
                    'Dossier complet paginé : couverture, sommaire, plans, pièces, écarts & photos',
                buttonLabel: 'PDF Projet Entier',
                onPressed: _exportEntireProjectPdf,
              ),
              _exportCard(
                icon: Icons.picture_as_pdf,
                title: 'Rapport PDF Relevé Actif',
                subtitle:
                    'Cartouche, croquis, stations, écarts, surfaces, listing & planche photos',
                buttonLabel: 'Générer PDF Relevé',
                onPressed: _exportFullPdf,
              ),
              _exportCard(
                icon: Icons.assessment_outlined,
                title: 'Rapport Écarts Stations',
                subtitle: 'Export PDF/CSV dédié des résidus et tolérances',
                buttonLabel: 'Ouvrir Rapport Écarts',
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) =>
                      StationReportDialog(controller: widget.controller),
                ),
              ),
              _exportCard(
                icon: Icons.archive_outlined,
                title: 'Archive Projet (.distocad)',
                subtitle:
                    'Transfert complet Mobile ↔ PC (SQLite, photos, notes, codes)',
                buttonLabel: 'Exporter .distocad',
                onPressed: _exportArchive,
              ),
            ],
          ),
          if (_statusMsg != null) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Text(_statusMsg!),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _exportCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required String buttonLabel,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      width: 280,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 28),
              const SizedBox(height: 8),
              Text(title,
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 15)),
              const SizedBox(height: 4),
              Text(subtitle, style: const TextStyle(fontSize: 12)),
              const SizedBox(height: 12),
              FilledButton.tonal(
                onPressed: onPressed,
                child: Text(buttonLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
