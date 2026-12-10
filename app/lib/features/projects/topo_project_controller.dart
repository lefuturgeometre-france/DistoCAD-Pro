import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    as frb;
import 'package:path_provider/path_provider.dart';

import '../../core/constants.dart';
import '../../src/rust/api/topo_api.dart' as rust_api;
import '../../src/rust/coding/parser.dart';
import '../../src/rust/db/models.dart';
import '../../src/rust/math/auto_match.dart';
import '../../src/rust/math/facade.dart';
import '../../src/rust/math/helmert.dart';
import '../hardware/disto_hardware_service.dart';

enum WorkspaceViewMode { plan2d, facade, view3d, split2d3d }

enum ManualEditTool {
  none,
  connect,
  arc3,
  manualPoint,
  freeText,
  siteNote,
  deleteLink,
  measure2Pts,
  areaCalc,
}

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
  List<ManualEntityDto> _manualEntities = [];
  CadSceneDto _cadScene = const CadSceneDto(
    polylines: [],
    arcs: [],
    symbols: [],
    layers: [],
  );
  List<CodingRuleDto> _codingRules = [];
  final Set<String> _hiddenLayers = {};

  int? _selectedPointId;
  WorkspaceViewMode _viewMode = WorkspaceViewMode.plan2d;
  ManualEditTool _manualTool = ManualEditTool.none;
  final List<int> _manualConnectIds = [];
  String _manualColor = '#FFB300';

  FacadePlaneDto? _facadePlane;
  List<FacadeProjectedPointDto> _facadePoints = [];
  ({double area, double perimeter, double cx, double cy})? _areaBadge;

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
  List<ManualEntityDto> get manualEntities => _manualEntities;
  CadSceneDto get cadScene => _cadScene;
  List<CodingRuleDto> get codingRules => _codingRules;
  Set<String> get hiddenLayers => _hiddenLayers;
  int? get selectedPointId => _selectedPointId;
  MeasuredPointDto? get selectedPoint => _selectedPointId == null
      ? null
      : _points
          .where((p) => p.observationId.toInt() == _selectedPointId)
          .firstOrNull;
  WorkspaceViewMode get viewMode => _viewMode;
  ManualEditTool get manualTool => _manualTool;
  List<int> get manualConnectIds => List.unmodifiable(_manualConnectIds);
  String get manualColor => _manualColor;
  FacadePlaneDto? get facadePlane => _facadePlane;
  List<FacadeProjectedPointDto> get facadePoints => _facadePoints;
  ({double area, double perimeter, double cx, double cy})? get areaBadge =>
      _areaBadge;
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

  void setViewMode(WorkspaceViewMode mode) {
    _viewMode = mode;
    if (mode == WorkspaceViewMode.facade) {
      _mode = 'facade';
    } else if (mode == WorkspaceViewMode.view3d) {
      _mode = '3d';
    } else if (mode == WorkspaceViewMode.plan2d) {
      _mode = 'plan';
    }
    notifyListeners();
  }

  void setMode(String mode) {
    _mode = mode;
    if (mode == 'facade') {
      _viewMode = WorkspaceViewMode.facade;
    } else if (mode == '3d') {
      _viewMode = WorkspaceViewMode.view3d;
    } else {
      _viewMode = WorkspaceViewMode.plan2d;
    }
    notifyListeners();
  }

  void selectPoint(int? observationId) {
    _selectedPointId = observationId;
    notifyListeners();
  }

  void setManualTool(ManualEditTool tool) {
    _manualTool = tool;
    _manualConnectIds.clear();
    _areaBadge = null;
    notifyListeners();
  }

  void toggleMeasurePoint(int obsId) {
    if (_manualConnectIds.length >= 2) {
      _manualConnectIds.clear();
    }
    if (!_manualConnectIds.contains(obsId)) {
      _manualConnectIds.add(obsId);
    }
    notifyListeners();
  }

  void computeAreaForClosedPolylineAt(double wx, double wy) {
    for (final poly in _cadScene.polylines.where((p) => p.closed)) {
      if (_pointInPolygon(wx, wy, poly.points)) {
        final area = _shoelaceArea(poly.points);
        final perim = _polyPerimeter(poly.points);
        final cx =
            poly.points.map((p) => p.x).reduce((a, b) => a + b) / poly.points.length;
        final cy =
            poly.points.map((p) => p.y).reduce((a, b) => a + b) / poly.points.length;
        _areaBadge = (area: area, perimeter: perim, cx: cx, cy: cy);
        notifyListeners();
        return;
      }
    }
  }

  bool _pointInPolygon(double x, double y, List<CadPoint2D> pts) {
    var inside = false;
    for (var i = 0, j = pts.length - 1; i < pts.length; j = i++) {
      final xi = pts[i].x;
      final yi = pts[i].y;
      final xj = pts[j].x;
      final yj = pts[j].y;
      final intersect = ((yi > y) != (yj > y)) &&
          (x < (xj - xi) * (y - yi) / ((yj - yi) == 0 ? 1e-9 : (yj - yi)) + xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  double _shoelaceArea(List<CadPoint2D> pts) {
    if (pts.length < 3) return 0.0;
    double sum = 0.0;
    for (var i = 0; i < pts.length; i++) {
      final j = (i + 1) % pts.length;
      sum += pts[i].x * pts[j].y - pts[j].x * pts[i].y;
    }
    return sum.abs() * 0.5;
  }

  double _polyPerimeter(List<CadPoint2D> pts) {
    if (pts.length < 2) return 0.0;
    double len = 0.0;
    for (var i = 0; i < pts.length; i++) {
      final j = (i + 1) % pts.length;
      len += math.sqrt(
        math.pow(pts[j].x - pts[i].x, 2) + math.pow(pts[j].y - pts[i].y, 2),
      );
    }
    return len;
  }

  void setManualColor(String hex) {
    _manualColor = hex;
    notifyListeners();
  }

  void toggleManualConnectPoint(int obsId) {
    if (!_manualConnectIds.contains(obsId)) {
      _manualConnectIds.add(obsId);
      notifyListeners();
    }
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
      _activeProject =
          _projects.where((p) => p.id == _activeProject!.id).firstOrNull;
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
    _selectedPointId = null;
    _facadePlane = null;
    _facadePoints = [];
    _manualTool = ManualEditTool.none;
    _manualConnectIds.clear();
    switch (survey.mode.toUpperCase()) {
      case 'FACADE':
        _mode = 'facade';
        _viewMode = WorkspaceViewMode.facade;
      case '3D':
        _mode = '3d';
        _viewMode = WorkspaceViewMode.view3d;
      default:
        _mode = 'plan';
        _viewMode = WorkspaceViewMode.plan2d;
    }
    await _refreshSurveyWorkspace();
  }

  Future<void> _refreshSurveyWorkspace() async {
    final survey = _activeSurvey;
    if (survey == null) return;

    _stations = await rust_api.listSurveyStations(surveyId: survey.id);
    _activeStation = _stations.where((s) => s.isActive).firstOrNull ??
        (_stations.isNotEmpty ? _stations.first : null);
    _points = await rust_api.listSurveyPoints(surveyId: survey.id);
    _manualEntities = await rust_api.listManualEntities(surveyId: survey.id);
    _cadScene = await rust_api.buildSurveyCadScene(surveyId: survey.id);
    _nextPointNumber = await rust_api.getNextPointNumber(surveyId: survey.id);

    if (_facadePlane != null) {
      _facadePoints = await rust_api.projectSurveyToFacade(
        surveyId: survey.id,
        plane: _facadePlane!,
      );
    }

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

  Future<void> updateStationOrientation({
    required StationDto station,
    required double newG0Rad,
  }) async {
    final survey = _activeSurvey;
    if (survey == null) return;
    await rust_api.setActiveStation(
      surveyId: survey.id,
      stationId: station.id,
    );
    await rust_api.updateStationOrientation(
      stationId: station.id,
      g0Orientation: newG0Rad,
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

  Future<AutoMatchResult> autoMatchReferences({
    required List<AutoMatchSighting> sightings,
    required double instrumentHeight,
    double toleranceM = 0.02,
  }) {
    final survey = _activeSurvey;
    if (survey == null) {
      throw StateError('Aucun relevé actif.');
    }
    return rust_api.autoMatchSurveyReferences(
      surveyId: survey.id,
      sightings: sightings,
      instrumentHeight: instrumentHeight,
      toleranceM: toleranceM,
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

  /// Measure-first: captures the raw point immediately and highlights it for coding.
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

    _selectedPointId = pt.observationId.toInt();
    await _refreshSurveyWorkspace();
    return pt;
  }

  Future<void> updateObservationCoding({
    required int observationId,
    required String code,
    required String label,
    required bool isReferencePoint,
  }) async {
    await rust_api.updateObservationCoding(
      observationId: observationId,
      code: code,
      label: label,
      isReferencePoint: isReferencePoint,
    );
    await _refreshSurveyWorkspace();
  }

  Future<void> deleteObservation(int observationId) async {
    await rust_api.deleteObservation(observationId: observationId);
    if (_selectedPointId == observationId) {
      _selectedPointId = null;
    }
    await _refreshSurveyWorkspace();
  }

  Future<void> commitManualConnectPolyline() async {
    final survey = _activeSurvey;
    if (survey == null || _manualConnectIds.length < 2) return;
    final entityType = _manualConnectIds.length == 2 ? 'LINE' : 'POLYLINE';
    await rust_api.addManualEntity(
      surveyId: survey.id,
      entityType: entityType,
      pointIdsJson: jsonEncode(_manualConnectIds),
      layerName: AppConstants.sysLayerManual,
      textContent: '',
      color: _manualColor,
      x: 0.0,
      y: 0.0,
      z: 0.0,
      angleDeg: 0.0,
      fontSize: 12.0,
    );
    _manualConnectIds.clear();
    await _refreshSurveyWorkspace();
  }

  Future<void> commitManualArc3() async {
    final survey = _activeSurvey;
    if (survey == null || _manualConnectIds.length != 3) return;
    await rust_api.addManualEntity(
      surveyId: survey.id,
      entityType: 'ARC_3PTS',
      pointIdsJson: jsonEncode(_manualConnectIds),
      layerName: AppConstants.sysLayerManual,
      textContent: '',
      color: _manualColor,
      x: 0.0,
      y: 0.0,
      z: 0.0,
      angleDeg: 0.0,
      fontSize: 12.0,
    );
    _manualConnectIds.clear();
    await _refreshSurveyWorkspace();
  }

  Future<MeasuredPointDto?> addManualPoint({
    required double x,
    required double y,
    required double z,
    required String pointNumber,
    required String code,
    required String label,
  }) async {
    final project = _activeProject;
    final survey = _activeSurvey;
    final station = _activeStation;
    if (project == null || survey == null || station == null) return null;

    final pt = await rust_api.addManualPoint(
      projectId: project.id,
      surveyId: survey.id,
      stationId: station.id,
      pointNumber: pointNumber.trim().isEmpty ? _nextPointNumber : pointNumber.trim(),
      x: x,
      y: y,
      z: z,
      code: code.trim(),
      label: label.trim(),
    );
    _selectedPointId = pt.observationId.toInt();
    await _refreshSurveyWorkspace();
    return pt;
  }

  Future<void> addManualFreeText({
    required String text,
    required double x,
    required double y,
    required double z,
    required double angleDeg,
    required double fontSize,
  }) async {
    final survey = _activeSurvey;
    if (survey == null || text.trim().isEmpty) return;
    await rust_api.addManualEntity(
      surveyId: survey.id,
      entityType: 'TEXT_FREE',
      pointIdsJson: '[]',
      layerName: AppConstants.sysLayerManual,
      textContent: text.trim(),
      color: _manualColor,
      x: x,
      y: y,
      z: z,
      angleDeg: angleDeg,
      fontSize: fontSize,
    );
    await _refreshSurveyWorkspace();
  }

  Future<void> addSiteNote({
    required String text,
    required double x,
    required double y,
    required double z,
  }) async {
    final survey = _activeSurvey;
    if (survey == null || text.trim().isEmpty) return;
    await rust_api.addManualEntity(
      surveyId: survey.id,
      entityType: 'SITE_NOTE',
      pointIdsJson: '[]',
      layerName: AppConstants.sysLayerManual,
      textContent: text.trim(),
      color: '#FF7043',
      x: x,
      y: y,
      z: z,
      angleDeg: 0.0,
      fontSize: 12.0,
    );
    await _refreshSurveyWorkspace();
  }

  Future<void> deleteManualEntity(int entityId) async {
    await rust_api.deleteManualEntity(entityId: entityId);
    await _refreshSurveyWorkspace();
  }

  Future<void> defineFacadePlane(List<int> pointIds) async {
    final survey = _activeSurvey;
    if (survey == null || pointIds.length < 2) return;
    final plane = await rust_api.fitFacadePlaneFromPoints(
      surveyId: survey.id,
      pointIds: frb.Int64List.fromList(pointIds),
    );
    _facadePlane = plane;
    _facadePoints = await rust_api.projectSurveyToFacade(
      surveyId: survey.id,
      plane: plane,
    );
    _viewMode = WorkspaceViewMode.facade;
    _mode = 'facade';
    notifyListeners();
  }

  void clearFacadePlane() {
    _facadePlane = null;
    _facadePoints = [];
    notifyListeners();
  }
}
