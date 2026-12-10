import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/constants.dart';
import '../../src/rust/api/topo_api.dart' as rust_api;
import '../../src/rust/coding/parser.dart';
import '../../src/rust/db/models.dart';
import '../../src/rust/math/helmert.dart';
import '../hardware/disto_hardware_service.dart';

class TopoProjectController extends ChangeNotifier {
  bool _initialized = false;
  bool _loading = false;
  String? _error;
  String _appSupportPath = '';

  List<ProjectDto> _projects = [];
  ProjectDto? _activeProject;
  List<SurveyDto> _surveys = [];
  SurveyDto? _activeSurvey;
  List<ProjectPhotoDto> _photos = [];
  List<ProjectNoteDto> _notes = [];

  List<StationDto> _stations = [];
  StationDto? _activeStation;
  List<MeasuredPointDto> _points = [];
  CadSceneDto _cadScene = const CadSceneDto(
    polylines: [],
    arcs: [],
    symbols: [],
    layers: [],
  );
  List<CodingRuleDto> _codingRules = [];
  final Set<String> _hiddenLayers = {};

  String _nextPointNumber = 'P1';
  String _mode = 'plan';

  bool get initialized => _initialized;
  bool get loading => _loading;
  String? get error => _error;
  List<ProjectDto> get projects => _projects;
  ProjectDto? get activeProject => _activeProject;
  List<SurveyDto> get surveys => _surveys;
  SurveyDto? get activeSurvey => _activeSurvey;
  List<ProjectPhotoDto> get photos => _photos;
  List<ProjectNoteDto> get notes => _notes;
  List<StationDto> get stations => _stations;
  StationDto? get activeStation => _activeStation;
  List<MeasuredPointDto> get points => _points;
  CadSceneDto get cadScene => _cadScene;
  List<CodingRuleDto> get codingRules => _codingRules;
  Set<String> get hiddenLayers => _hiddenLayers;
  String get nextPointNumber => _nextPointNumber;
  String get mode => _mode;

  bool isLayerVisible(String layerName) => !_hiddenLayers.contains(layerName);

  void toggleLayerVisibility(String layerName) {
    if (_hiddenLayers.contains(layerName)) {
      _hiddenLayers.remove(layerName);
    } else {
      _hiddenLayers.add(layerName);
    }
    notifyListeners();
  }

  void setMode(String mode) {
    _mode = mode;
    notifyListeners();
  }

  Future<void> initialize() async {
    _loading = true;
    _error = null;
    notifyListeners();

    try {
      final dir = await getApplicationSupportDirectory();
      _appSupportPath = dir.path;
      final dbPath =
          '${dir.path}${Platform.pathSeparator}${AppConstants.dbFileName}';
      await rust_api.initDatabase(dbPath: dbPath);

      _codingRules = await rust_api.listCodingRules();
      _projects = await rust_api.listProjects();
      _initialized = true;
    } catch (e) {
      _error = e.toString();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> refreshProjects() async {
    _projects = await rust_api.listProjects();
    if (_activeProject != null) {
      _activeProject = _projects
          .where((p) => p.id == _activeProject!.id)
          .firstOrNull;
    }
    notifyListeners();
  }

  Future<ProjectDto> createProject(NewProjectInput input) async {
    final created = await rust_api.createProject(input: input);
    await refreshProjects();
    await openProject(created);
    return created;
  }

  Future<void> updateProjectInfo({
    required String name,
    required String projectType,
    required String clientName,
    required String address,
    required String notes,
    required String referenceCode,
  }) async {
    final project = _activeProject;
    if (project == null) return;
    _activeProject = await rust_api.updateProjectInfo(
      projectId: project.id,
      name: name,
      projectType: projectType,
      clientName: clientName,
      address: address,
      notes: notes,
      referenceCode: referenceCode,
    );
    await refreshProjects();
  }

  Future<void> duplicateProject(ProjectDto project) async {
    await rust_api.duplicateProject(
      projectId: project.id,
      newName: '${project.name} (copie)',
    );
    await refreshProjects();
  }

  Future<void> deleteProject(ProjectDto project) async {
    await rust_api.deleteProject(projectId: project.id);
    if (_activeProject?.id == project.id) {
      _activeProject = null;
      _activeSurvey = null;
      _surveys = [];
      _photos = [];
      _notes = [];
    }
    await refreshProjects();
  }

  Future<void> openProject(ProjectDto project) async {
    _activeProject = project;
    await _refreshProjectHub();
  }

  Future<void> _refreshProjectHub() async {
    final project = _activeProject;
    if (project == null) return;

    _surveys = await rust_api.listSurveys(projectId: project.id);
    _photos = await rust_api.listProjectPhotos(projectId: project.id);
    _notes = await rust_api.listProjectNotes(projectId: project.id);
    await refreshProjects();
  }

  Future<SurveyDto> createSurvey(String name, String mode) async {
    final project = _activeProject;
    if (project == null) throw StateError('Aucun projet actif.');
    final created = await rust_api.createSurvey(
      projectId: project.id,
      name: name,
      mode: mode,
    );
    await _refreshProjectHub();
    return created;
  }

  Future<void> deleteSurvey(SurveyDto survey) async {
    await rust_api.deleteSurvey(surveyId: survey.id);
    if (_activeSurvey?.id == survey.id) {
      _activeSurvey = null;
    }
    await _refreshProjectHub();
  }

  Future<void> openSurvey(SurveyDto survey) async {
    _activeSurvey = survey;
    _mode = switch (survey.mode.toUpperCase()) {
      'FACADE' => 'facade',
      '3D' => '3d',
      _ => 'plan',
    };
    await _refreshSurveyWorkspace();
  }

  Future<void> _refreshSurveyWorkspace() async {
    final survey = _activeSurvey;
    if (survey == null) return;

    _stations = await rust_api.listSurveyStations(surveyId: survey.id);
    _activeStation = _stations.where((s) => s.isActive).firstOrNull ??
        (_stations.isNotEmpty ? _stations.first : null);
    _points = await rust_api.listSurveyPoints(surveyId: survey.id);
    _cadScene = await rust_api.buildSurveyCadScene(surveyId: survey.id);
    _nextPointNumber = await rust_api.getNextPointNumber(surveyId: survey.id);
    await refreshProjects();
    notifyListeners();
  }

  Future<void> importPhotoFromPath(String sourcePath, String caption) async {
    final project = _activeProject;
    if (project == null) return;

    final photosDir = Directory(
      '$_appSupportPath${Platform.pathSeparator}project_photos${Platform.pathSeparator}${project.id}',
    );
    if (!await photosDir.exists()) {
      await photosDir.create(recursive: true);
    }

    final srcFile = File(sourcePath);
    final ext = sourcePath.contains('.') ? sourcePath.split('.').last : 'jpg';
    final fileName = 'photo_${DateTime.now().millisecondsSinceEpoch}.$ext';
    final destPath = '${photosDir.path}${Platform.pathSeparator}$fileName';
    await srcFile.copy(destPath);

    await rust_api.addProjectPhoto(
      projectId: project.id,
      surveyId: _activeSurvey?.id,
      filePath: destPath,
      caption: caption,
    );
    await _refreshProjectHub();
  }

  Future<void> deletePhoto(ProjectPhotoDto photo) async {
    await rust_api.deleteProjectPhoto(photoId: photo.id);
    final file = File(photo.filePath);
    if (await file.exists()) {
      await file.delete();
    }
    await _refreshProjectHub();
  }

  Future<void> addNote(String title, String content) async {
    final project = _activeProject;
    if (project == null) return;
    await rust_api.addProjectNote(
      projectId: project.id,
      title: title,
      content: content,
    );
    await _refreshProjectHub();
  }

  Future<void> updateNote(int noteId, String title, String content) async {
    await rust_api.updateProjectNote(
      noteId: noteId,
      title: title,
      content: content,
    );
    await _refreshProjectHub();
  }

  Future<void> deleteNote(int noteId) async {
    await rust_api.deleteProjectNote(noteId: noteId);
    await _refreshProjectHub();
  }

  Future<void> createStation({
    required String name,
    required double x,
    required double y,
    required double z,
    required double g0Deg,
    required double instrumentHeight,
  }) async {
    final project = _activeProject;
    final survey = _activeSurvey;
    if (project == null || survey == null) return;
    await rust_api.createStation(
      projectId: project.id,
      surveyId: survey.id,
      name: name.trim(),
      x: x,
      y: y,
      z: z,
      g0Orientation: g0Deg * math.pi / 180.0,
      instrumentHeight: instrumentHeight,
      setActive: true,
    );
    await _refreshSurveyWorkspace();
  }

  Future<void> selectActiveStation(StationDto station) async {
    final survey = _activeSurvey;
    if (survey == null) return;
    await rust_api.setActiveStation(
      surveyId: survey.id,
      stationId: station.id,
    );
    await _refreshSurveyWorkspace();
  }

  Future<HelmertResult> computeHelmert({
    required List<HelmertReferenceInput> references,
    required double instrumentHeight,
    bool useScale = false,
  }) {
    return rust_api.computeHelmertResection(
      references: references,
      instrumentHeight: instrumentHeight,
      useScale: useScale,
    );
  }

  Future<void> applyHelmertStation({
    required String stationName,
    required HelmertResult result,
    required double instrumentHeight,
  }) async {
    final project = _activeProject;
    final survey = _activeSurvey;
    if (project == null || survey == null) return;
    await rust_api.createStation(
      projectId: project.id,
      surveyId: survey.id,
      name: stationName.trim(),
      x: result.stationX,
      y: result.stationY,
      z: result.stationZ,
      g0Orientation: result.g0OrientationRad,
      instrumentHeight: instrumentHeight,
      setActive: true,
    );
    await _refreshSurveyWorkspace();
  }

  Future<MeasuredPointDto> recordMeasurement({
    required RawDistoMeasurement measurement,
    required String pointNumber,
    required String code,
    required String label,
    required double targetHeight,
  }) async {
    final project = _activeProject;
    final survey = _activeSurvey;
    final station = _activeStation;
    if (project == null || survey == null || station == null) {
      throw StateError('Aucun projet, relevé ou station active.');
    }

    final pt = await rust_api.addObservation(
      input: NewObservationInput(
        projectId: project.id,
        surveyId: survey.id,
        stationId: station.id,
        pointNumber: pointNumber.trim().isEmpty
            ? _nextPointNumber
            : pointNumber.trim(),
        hzRad: measurement.hzDeg * math.pi / 180.0,
        vRad: measurement.vDeg * math.pi / 180.0,
        slopeDist: measurement.slopeDistM,
        targetHeight: targetHeight,
        code: code.trim(),
        label: label.trim(),
        mode: _mode,
      ),
    );

    await _refreshSurveyWorkspace();
    return pt;
  }

  Future<void> deleteObservation(int observationId) async {
    await rust_api.deleteObservation(observationId: observationId);
    await _refreshSurveyWorkspace();
  }
}
