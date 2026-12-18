import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    as frb;
import 'package:path_provider/path_provider.dart';

import '../../core/constants.dart';
import '../../src/rust/api/topo_api.dart' as rust_api;
import '../../src/rust/coding/geometry.dart';
import '../../src/rust/coding/parser.dart';
import '../../src/rust/db/models.dart';
import '../../src/rust/db/sqlite.dart';
import '../../src/rust/importers/dxf_importer.dart';
import '../../src/rust/importers/points_importer.dart';
import '../../src/rust/math/auto_match.dart';
import '../../src/rust/math/cogo.dart';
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

class _UndoAction {
  final Future<void> Function() undo;
  final Future<void> Function() redo;
  _UndoAction({required this.undo, required this.redo});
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
  ({double x, double y, double z})? _liveLaserPoint;

  ({double x, double y, double z})? get liveLaserPoint => _liveLaserPoint;

  String suggestNextPointNumber() => 'P${_points.length + 1}';

  void setLiveLaserPoint(({double x, double y, double z})? pt) {
    final prev = _liveLaserPoint;
    if (pt == null && prev == null) return;
    // Tilt-only frames arrive much faster than distances: do not rebuild the
    // whole workspace when the laser point did not move.
    if (pt != null &&
        prev != null &&
        (pt.x - prev.x).abs() < 0.0005 &&
        (pt.y - prev.y).abs() < 0.0005 &&
        (pt.z - prev.z).abs() < 0.0005) {
      return;
    }
    _liveLaserPoint = pt;
    notifyListeners();
  }

  ({double x, double y, double z})? computeLivePoint(
    DistoLiveTelemetry t, {
    double targetHeight = AppConstants.defaultTargetHeight,
  }) {
    final st = _activeStation;
    if (st == null || t.distanceM <= 0) return null;
    final g = st.g0Orientation + t.hzRad;
    final dh = t.distanceM * math.sin(t.vRad);
    final x = st.x + dh * math.sin(g);
    final y = st.y + dh * math.cos(g);
    final z =
        st.z + st.instrumentHeight + t.distanceM * math.cos(t.vRad) - targetHeight;
    return (x: x, y: y, z: z);
  }
  List<UnderlayDto> _underlays = [];
  CadSceneDto _cadScene = const CadSceneDto(
    polylines: [],
    arcs: [],
    symbols: [],
    layers: [],
  );
  List<CodingRuleDto> _codingRules = [];
  List<CodingProfileDto> _codingProfiles = [];
  int _activeProfileId = 0;
  final Set<String> _hiddenLayers = {};

  double _underlayOpacity = 0.55;
  bool _underlayGreyscale = false;
  bool _osnapEnabled = true;

  int? _selectedPointId;
  WorkspaceViewMode _viewMode = WorkspaceViewMode.plan2d;
  ManualEditTool _manualTool = ManualEditTool.none;
  final List<int> _manualConnectIds = [];
  String _manualColor = '#FFB300';

  ({double area, double perimeter, double cx, double cy})? _areaBadge;
  FacadePlaneDto? _facadePlane;
  List<FacadeProjectedPointDto> _facadePoints = [];
  List<FacadeRecordDto> _facades = [];
  FacadeRecordDto? _activeFacade;
  bool _facadeDepthFilter = true;
  bool _pinMiniBanner = false;

  final List<_UndoAction> _undoStack = [];
  final List<_UndoAction> _redoStack = [];

  String _nextPointNumber = 'P1';
  String _mode = 'plan';
  String? _lastUsedCode;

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
  List<UnderlayDto> get underlays => _underlays;
  CadSceneDto get cadScene => _cadScene;
  List<CodingRuleDto> get codingRules => _codingRules;
  List<CodingProfileDto> get codingProfiles => _codingProfiles;
  int get activeProfileId => _activeProfileId;
  Set<String> get hiddenLayers => _hiddenLayers;
  double get underlayOpacity => _underlayOpacity;
  bool get underlayGreyscale => _underlayGreyscale;
  bool get osnapEnabled => _osnapEnabled;
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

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
  List<FacadeRecordDto> get facades => List.unmodifiable(_facades);
  FacadeRecordDto? get activeFacade => _activeFacade;
  bool get facadeDepthFilter => _facadeDepthFilter;
  bool get pinMiniBanner => _pinMiniBanner;
  ({double area, double perimeter, double cx, double cy})? get areaBadge =>
      _areaBadge;

  void setPinMiniBanner(bool v) {
    _pinMiniBanner = v;
    notifyListeners();
  }

  Future<void> refreshFacades() async {
    final s = _activeSurvey;
    if (s == null) return;
    _facades = await rust_api.listSurveyFacades(surveyId: s.id);
    if (_activeFacade != null) {
      _activeFacade =
          _facades.where((f) => f.id == _activeFacade!.id).firstOrNull;
    }
    if (_activeFacade == null && _facades.isNotEmpty) {
      await selectFacade(_facades.first);
    } else if (_activeFacade != null) {
      await selectFacade(_activeFacade);
    } else {
      notifyListeners();
    }
  }

  Future<void> selectFacade(FacadeRecordDto? fac) async {
    _activeFacade = fac;
    final s = _activeSurvey;
    if (fac == null || s == null) {
      _facadePlane = null;
      _facadePoints = [];
      notifyListeners();
      return;
    }
    _facadePlane = FacadePlaneDto(
      originX: fac.originX,
      originY: fac.originY,
      dirX: fac.axisUX,
      dirY: fac.axisUY,
      normalX: fac.normalX,
      normalY: fac.normalY,
    );
    _facadePoints = await rust_api.projectSurveyToFacadeById(
      surveyId: s.id,
      facadeId: fac.id,
      applyDepthFilter: _facadeDepthFilter,
    );
    notifyListeners();
  }

  Future<void> setFacadeDepthFilter(bool v) async {
    _facadeDepthFilter = v;
    await selectFacade(_activeFacade);
  }

  Future<FacadeRecordDto> createFacade({
    required String name,
    required List<int> pointIds,
    double toleranceM = 1.5,
  }) async {
    final s = _activeSurvey;
    if (s == null) throw StateError('Aucun relevé actif.');
    final created = await rust_api.createSurveyFacade(
      surveyId: s.id,
      name: name,
      pointIds: frb.Int64List.fromList(pointIds),
      thicknessTolerance: toleranceM,
    );
    _facades = await rust_api.listSurveyFacades(surveyId: s.id);
    await selectFacade(created);
    return created;
  }

  Future<void> renameFacade(int facadeId, String name) async {
    await rust_api.renameSurveyFacade(facadeId: facadeId, name: name);
    await refreshFacades();
  }

  Future<void> updateFacadeTolerance(int facadeId, double toleranceM) async {
    await rust_api.updateSurveyFacadeTolerance(
      facadeId: facadeId,
      thicknessTolerance: toleranceM,
    );
    await refreshFacades();
  }

  Future<void> deleteFacade(int facadeId) async {
    await rust_api.deleteSurveyFacade(facadeId: facadeId);
    if (_activeFacade?.id.toInt() == facadeId) {
      _activeFacade = null;
      _facadePlane = null;
      _facadePoints = [];
    }
    await refreshFacades();
  }
  String get nextPointNumber => _nextPointNumber;
  String get mode => _mode;

  /// Last numeric code applied on the keypad. Used by the "Rappel dernier
  /// code" button and by the manual save from the Temps Réel menu.
  String? get lastUsedCode => _lastUsedCode;

  void setLastUsedCode(String code) {
    final clean = code.trim();
    if (clean.isEmpty || clean == _lastUsedCode) return;
    _lastUsedCode = clean;
    notifyListeners();
  }

  List<DxfVertex> get osnapVertices {
    if (!_osnapEnabled || _underlays.isEmpty) return const [];
    final out = <DxfVertex>[];
    for (final u in _underlays) {
      if (!isLayerVisible('UNDERLAY_${u.id}')) continue;
      for (final e in u.entities) {
        if (e.kind == 'ARC' && e.points.isNotEmpty) {
          final c = e.points.first;
          final a1 = e.startAngleDeg * math.pi / 180.0;
          final a2 = e.endAngleDeg * math.pi / 180.0;
          out.add(DxfVertex(
            x: c.x + e.radius * math.cos(a1),
            y: c.y + e.radius * math.sin(a1),
            z: c.z,
          ));
          out.add(DxfVertex(
            x: c.x + e.radius * math.cos(a2),
            y: c.y + e.radius * math.sin(a2),
            z: c.z,
          ));
        } else {
          out.addAll(e.points);
        }
      }
    }
    return out;
  }

  void setUnderlayOpacity(double v) {
    _underlayOpacity = v.clamp(0.1, 1.0);
    notifyListeners();
  }

  void setUnderlayGreyscale(bool v) {
    _underlayGreyscale = v;
    notifyListeners();
  }

  void setOsnapEnabled(bool v) {
    _osnapEnabled = v;
    notifyListeners();
  }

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

  void _pushUndo(_UndoAction action) {
    _undoStack.add(action);
    _redoStack.clear();
    if (_undoStack.length > 50) _undoStack.removeAt(0);
  }

  Future<void> undo() async {
    if (_undoStack.isEmpty) return;
    final action = _undoStack.removeLast();
    await action.undo();
    _redoStack.add(action);
    notifyListeners();
  }

  Future<void> redo() async {
    if (_redoStack.isEmpty) return;
    final action = _redoStack.removeLast();
    await action.redo();
    _undoStack.add(action);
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
      _codingProfiles = await rust_api.listCodingProfiles();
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
    _activeProfileId =
        (await rust_api.getProjectCodingProfile(projectId: project.id)).toInt();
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
    _liveLaserPoint = null;
    _facadePlane = null;
    _facadePoints = [];
    _manualTool = ManualEditTool.none;
    _manualConnectIds.clear();
    _undoStack.clear();
    _redoStack.clear();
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
    _underlays = await rust_api.listUnderlays(surveyId: survey.id);
    _cadScene = await rust_api.buildSurveyCadScene(surveyId: survey.id);
    _nextPointNumber = await rust_api.getNextPointNumber(surveyId: survey.id);
    _facades = await rust_api.listSurveyFacades(surveyId: survey.id);
    if (_activeFacade != null) {
      _activeFacade =
          _facades.where((f) => f.id == _activeFacade!.id).firstOrNull;
    }
    if (_activeFacade == null && _facades.isNotEmpty) {
      _activeFacade = _facades.first;
    }
    if (_activeFacade != null) {
      _facadePlane = FacadePlaneDto(
        originX: _activeFacade!.originX,
        originY: _activeFacade!.originY,
        dirX: _activeFacade!.axisUX,
        dirY: _activeFacade!.axisUY,
        normalX: _activeFacade!.normalX,
        normalY: _activeFacade!.normalY,
      );
      _facadePoints = await rust_api.projectSurveyToFacadeById(
        surveyId: survey.id,
        facadeId: _activeFacade!.id,
        applyDepthFilter: _facadeDepthFilter,
      );
    } else if (_facadePlane != null) {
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

  Future<void> renamePhoto(ProjectPhotoDto photo, String newCaption) async {
    await rust_api.updateProjectPhotoCaption(
      photoId: photo.id,
      caption: newCaption.trim(),
    );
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

  Future<void> setStationLocked(StationDto station, bool locked) async {
    await rust_api.setStationLocked(stationId: station.id, isLocked: locked);
    await _refreshSurveyWorkspace();
  }

  Future<void> moveStationAndPoints({
    required StationDto station,
    required double newX,
    required double newY,
    required double newZ,
    required double newG0Rad,
  }) async {
    await rust_api.moveStationAndPoints(
      stationId: station.id,
      newX: newX,
      newY: newY,
      newZ: newZ,
      newG0Orientation: newG0Rad,
    );
    await _refreshSurveyWorkspace();
  }

  Future<void> resetStationToCalculated(StationDto station) async {
    await rust_api.resetStationToCalculated(stationId: station.id);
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

    final ptNum =
        pointNumber.trim().isEmpty ? _nextPointNumber : pointNumber.trim();
    var currentObsId = (await rust_api.addObservation(
      input: NewObservationInput(
        projectId: project.id,
        surveyId: survey.id,
        stationId: station.id,
        pointNumber: ptNum,
        hzRad: measurement.hzDeg * math.pi / 180.0,
        vRad: measurement.vDeg * math.pi / 180.0,
        slopeDist: measurement.slopeDistM,
        targetHeight: targetHeight,
        code: code.trim(),
        label: label.trim(),
        mode: _mode,
      ),
    ))
        .observationId
        .toInt();

    final trimmedCode = code.trim().toUpperCase();
    if (trimmedCode == 'REF' || trimmedCode.startsWith('53')) {
      await rust_api.updateObservationCoding(
        observationId: currentObsId,
        code: code.trim(),
        label: label.trim(),
        isReferencePoint: true,
      );
    }

    _pushUndo(
      _UndoAction(
        undo: () async {
          await rust_api.deleteObservation(observationId: currentObsId);
          await _refreshSurveyWorkspace();
        },
        redo: () async {
          final recreated = await rust_api.addObservation(
            input: NewObservationInput(
              projectId: project.id,
              surveyId: survey.id,
              stationId: station.id,
              pointNumber: ptNum,
              hzRad: measurement.hzDeg * math.pi / 180.0,
              vRad: measurement.vDeg * math.pi / 180.0,
              slopeDist: measurement.slopeDistM,
              targetHeight: targetHeight,
              code: code.trim(),
              label: label.trim(),
              mode: _mode,
            ),
          );
          currentObsId = recreated.observationId.toInt();
          await _refreshSurveyWorkspace();
        },
      ),
    );

    _selectedPointId = currentObsId;
    await _refreshSurveyWorkspace();
    return _points.firstWhere((p) => p.observationId.toInt() == currentObsId);
  }

  Future<void> updateObservationCoding({
    required int observationId,
    required String code,
    required String label,
    required bool isReferencePoint,
  }) async {
    final prev = _points
        .where((p) => p.observationId.toInt() == observationId)
        .firstOrNull;
    await rust_api.updateObservationCoding(
      observationId: observationId,
      code: code,
      label: label,
      isReferencePoint: isReferencePoint,
    );
    if (prev != null) {
      _pushUndo(
        _UndoAction(
          undo: () async {
            await rust_api.updateObservationCoding(
              observationId: observationId,
              code: prev.code,
              label: prev.label,
              isReferencePoint: prev.isReferencePoint,
            );
            await _refreshSurveyWorkspace();
          },
          redo: () async {
            await rust_api.updateObservationCoding(
              observationId: observationId,
              code: code,
              label: label,
              isReferencePoint: isReferencePoint,
            );
            await _refreshSurveyWorkspace();
          },
        ),
      );
    }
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
    final json = jsonEncode(_manualConnectIds);
    final color = _manualColor;
    var entId = (await rust_api.addManualEntity(
      surveyId: survey.id,
      entityType: entityType,
      pointIdsJson: json,
      layerName: AppConstants.sysLayerManual,
      textContent: '',
      color: color,
      x: 0.0,
      y: 0.0,
      z: 0.0,
      angleDeg: 0.0,
      fontSize: 12.0,
    ))
        .id
        .toInt();

    _pushUndo(
      _UndoAction(
        undo: () async {
          await rust_api.deleteManualEntity(entityId: entId);
          await _refreshSurveyWorkspace();
        },
        redo: () async {
          entId = (await rust_api.addManualEntity(
            surveyId: survey.id,
            entityType: entityType,
            pointIdsJson: json,
            layerName: AppConstants.sysLayerManual,
            textContent: '',
            color: color,
            x: 0.0,
            y: 0.0,
            z: 0.0,
            angleDeg: 0.0,
            fontSize: 12.0,
          ))
              .id
              .toInt();
          await _refreshSurveyWorkspace();
        },
      ),
    );

    _manualConnectIds.clear();
    await _refreshSurveyWorkspace();
  }

  Future<void> commitManualArc3() async {
    final survey = _activeSurvey;
    if (survey == null || _manualConnectIds.length != 3) return;
    final json = jsonEncode(_manualConnectIds);
    await rust_api.addManualEntity(
      surveyId: survey.id,
      entityType: 'ARC_3PTS',
      pointIdsJson: json,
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
      pointNumber:
          pointNumber.trim().isEmpty ? _nextPointNumber : pointNumber.trim(),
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

  // --- Phase 5: Importers ---

  Future<int> importCsvPoints({
    required String text,
    required String separator,
    required bool hasHeader,
    required PointColumnMap columnMap,
    required bool markReference,
  }) async {
    final project = _activeProject;
    final survey = _activeSurvey;
    final station = _activeStation;
    if (project == null || survey == null || station == null) return 0;

    final count = await rust_api.importPointsFromText(
      projectId: project.id,
      surveyId: survey.id,
      stationId: station.id,
      text: text,
      separator: separator,
      hasHeader: hasHeader,
      columnMap: columnMap,
      markReference: markReference,
    );
    await _refreshSurveyWorkspace();
    return count;
  }

  Future<UnderlayDto?> importDxfUnderlay(String name, String filePath) async {
    final survey = _activeSurvey;
    if (survey == null) return null;
    final u = await rust_api.importDxfUnderlay(
      surveyId: survey.id,
      name: name,
      filePath: filePath,
    );
    await _refreshSurveyWorkspace();
    return u;
  }

  Future<void> deleteUnderlay(int underlayId) async {
    await rust_api.deleteUnderlay(underlayId: underlayId);
    await _refreshSurveyWorkspace();
  }

  // --- Phase 5: Stakeout & COGO ---

  Future<StakeoutResultDto> computeStakeout({
    required MeasuredPointDto target,
    required double hzDeg,
    required double vDeg,
    required double slopeDistM,
    required double targetHeightM,
    required double toleranceMm,
  }) async {
    final st = _activeStation;
    if (st == null) throw StateError('Aucune station active.');
    return rust_api.computeStakeout(
      stationId: st.id,
      targetX: target.x,
      targetY: target.y,
      targetZ: target.z,
      hzRad: hzDeg * math.pi / 180.0,
      vRad: vDeg * math.pi / 180.0,
      slopeDist: slopeDistM,
      targetHeight: targetHeightM,
      toleranceM: toleranceMm / 1000.0,
    );
  }

  Future<MeasuredPointDto?> cogoIntersect({
    required MeasuredPointDto p1,
    required MeasuredPointDto p2,
    required MeasuredPointDto p3,
    required MeasuredPointDto p4,
  }) async {
    final res = await rust_api.cogoLineIntersection(
      p1: CadPoint3D(x: p1.x, y: p1.y, z: p1.z),
      p2: CadPoint3D(x: p2.x, y: p2.y, z: p2.z),
      p3: CadPoint3D(x: p3.x, y: p3.y, z: p3.z),
      p4: CadPoint3D(x: p4.x, y: p4.y, z: p4.z),
    );
    return addManualPoint(
      x: res.x,
      y: res.y,
      z: res.z,
      pointNumber: _nextPointNumber,
      code: '',
      label: 'COGO Intersect.',
    );
  }

  Future<ProjectionResultDto> cogoProject({
    required MeasuredPointDto p,
    required MeasuredPointDto a,
    required MeasuredPointDto b,
  }) {
    return rust_api.cogoProjectPoint(
      p: CadPoint3D(x: p.x, y: p.y, z: p.z),
      a: CadPoint3D(x: a.x, y: a.y, z: a.z),
      b: CadPoint3D(x: b.x, y: b.y, z: b.z),
    );
  }

  Future<int> cogoDivideSegment({
    required MeasuredPointDto a,
    required MeasuredPointDto b,
    required int parts,
  }) async {
    final pts = await rust_api.cogoDivideSegment(
      a: CadPoint3D(x: a.x, y: a.y, z: a.z),
      b: CadPoint3D(x: b.x, y: b.y, z: b.z),
      parts: parts,
    );
    for (var i = 0; i < pts.length; i++) {
      await addManualPoint(
        x: pts[i].x,
        y: pts[i].y,
        z: pts[i].z,
        pointNumber: _nextPointNumber,
        code: '',
        label: 'Div ${i + 1}/$parts',
      );
    }
    return pts.length;
  }

  Future<int> cogoOffsetPoints({
    required List<MeasuredPointDto> sourcePoints,
    required double distance,
    required bool left,
    required bool closed,
  }) async {
    final res = await rust_api.cogoOffsetPolyline(
      points: sourcePoints.map((p) => CadPoint3D(x: p.x, y: p.y, z: p.z)).toList(),
      distance: distance,
      left: left,
      closed: closed,
    );
    final createdIds = <int>[];
    for (final c in res) {
      final pt = await addManualPoint(
        x: c.x,
        y: c.y,
        z: c.z,
        pointNumber: _nextPointNumber,
        code: '',
        label: 'Offset ${distance.toStringAsFixed(2)}m',
      );
      if (pt != null) createdIds.add(pt.observationId.toInt());
    }
    if (createdIds.length >= 2 && _activeSurvey != null) {
      await rust_api.addManualEntity(
        surveyId: _activeSurvey!.id,
        entityType: 'POLYLINE',
        pointIdsJson: jsonEncode(createdIds),
        layerName: AppConstants.sysLayerManual,
        textContent: '',
        color: '#26C6DA',
        x: 0.0,
        y: 0.0,
        z: 0.0,
        angleDeg: 0.0,
        fontSize: 12.0,
      );
      await _refreshSurveyWorkspace();
    }
    return createdIds.length;
  }

  // --- Phase 5: Coding Profiles ---

  Future<void> refreshCodingProfiles() async {
    _codingRules = await rust_api.listCodingRules();
    _codingProfiles = await rust_api.listCodingProfiles();
    notifyListeners();
  }

  Future<void> upsertCodingProfile(CodingProfileDto profile) async {
    await rust_api.upsertCodingProfile(profile: profile);
    await refreshCodingProfiles();
    await _refreshSurveyWorkspace();
  }

  Future<void> deleteCodingProfile(int profileId) async {
    await rust_api.deleteCodingProfile(profileId: profileId);
    await refreshCodingProfiles();
  }

  Future<void> selectProjectCodingProfile(int profileId) async {
    final p = _activeProject;
    if (p == null) return;
    await rust_api.setProjectCodingProfile(
      projectId: p.id,
      profileId: profileId,
    );
    _activeProfileId = profileId;
    await _refreshSurveyWorkspace();
    notifyListeners();
  }

  // --- Phase 5: Portable .distocad Archive ---

  Future<String> exportDistocadArchive(
    ProjectDto project,
    String outputZipPath,
  ) async {
    final tempDir = await Directory.systemTemp.createTemp('distocad_exp_');
    try {
      final sqlitePath =
          '${tempDir.path}${Platform.pathSeparator}project.sqlite';
      final manifest = await rust_api.exportProjectBundle(
        projectId: project.id,
        outSqlitePath: sqlitePath,
      );

      final archive = Archive();
      final dbBytes = await File(sqlitePath).readAsBytes();
      archive.addFile(ArchiveFile('project.sqlite', dbBytes.length, dbBytes));

      final codeBytes = utf8.encode(manifest.codingRulesJson);
      archive.addFile(
          ArchiveFile('coding_rules.json', codeBytes.length, codeBytes));

      for (final pPath in manifest.photoPaths) {
        final f = File(pPath);
        if (await f.exists()) {
          final bytes = await f.readAsBytes();
          final fname = pPath.split(Platform.pathSeparator).last;
          archive.addFile(ArchiveFile('photos/$fname', bytes.length, bytes));
        }
      }

      final encoded = ZipEncoder().encode(archive);
      await File(outputZipPath).writeAsBytes(encoded);
      return outputZipPath;
    } finally {
      await tempDir.delete(recursive: true);
    }
  }

  Future<ProjectDto> importDistocadArchive(String zipPath) async {
    final tempDir = await Directory.systemTemp.createTemp('distocad_imp_');
    try {
      final bytes = await File(zipPath).readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes);

      String? sqlitePath;
      final photosDestRoot =
          '$_appSupportPath${Platform.pathSeparator}project_photos';

      for (final file in archive) {
        if (!file.isFile) continue;
        final outFile =
            File('${tempDir.path}${Platform.pathSeparator}${file.name}');
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(file.content as List<int>);
        if (file.name == 'project.sqlite') {
          sqlitePath = outFile.path;
        }
      }

      if (sqlitePath == null) {
        throw StateError('Archive .distocad invalide : project.sqlite manquant.');
      }

      final imported = await rust_api.importProjectBundle(
        srcSqlitePath: sqlitePath,
        photosDestDir: photosDestRoot,
      );

      // Copy extracted photos to the new project's photo directory
      final destProjectPhotos = Directory(
        '$photosDestRoot${Platform.pathSeparator}${imported.id}',
      );
      if (!await destProjectPhotos.exists()) {
        await destProjectPhotos.create(recursive: true);
      }
      final extractedPhotos =
          Directory('${tempDir.path}${Platform.pathSeparator}photos');
      if (await extractedPhotos.exists()) {
        await for (final entity in extractedPhotos.list()) {
          if (entity is File) {
            final fname = entity.uri.pathSegments.last;
            await entity.copy(
                '${destProjectPhotos.path}${Platform.pathSeparator}$fname');
          }
        }
      }

      await refreshProjects();
      return imported;
    } finally {
      await tempDir.delete(recursive: true);
    }
  }
}
