import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/constants.dart';
import '../../src/rust/api/topo_api.dart' as rust_api;
import '../../src/rust/db/models.dart';
import '../hardware/disto_hardware_service.dart';

class TopoProjectController extends ChangeNotifier {
  bool _initialized = false;
  bool _loading = false;
  String? _error;

  List<ProjectDto> _projects = [];
  ProjectDto? _activeProject;
  List<StationDto> _stations = [];
  StationDto? _activeStation;
  List<MeasuredPointDto> _points = [];
  String _nextPointNumber = 'P1';
  String _mode = 'plan';

  bool get initialized => _initialized;
  bool get loading => _loading;
  String? get error => _error;
  List<ProjectDto> get projects => _projects;
  ProjectDto? get activeProject => _activeProject;
  List<StationDto> get stations => _stations;
  StationDto? get activeStation => _activeStation;
  List<MeasuredPointDto> get points => _points;
  String get nextPointNumber => _nextPointNumber;
  String get mode => _mode;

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
      final dbPath =
          '${dir.path}${Platform.pathSeparator}${AppConstants.dbFileName}';
      await rust_api.initDatabase(dbPath: dbPath);

      _projects = await rust_api.listProjects();
      if (_projects.isEmpty) {
        final created = await rust_api.createProject(name: 'Projet Terrain 1');
        _projects = [created];
      }

      await selectProject(_projects.first);
      _initialized = true;
    } catch (e) {
      _error = e.toString();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<void> createProject(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final project = await rust_api.createProject(name: trimmed);
    _projects = await rust_api.listProjects();
    await selectProject(project);
  }

  Future<void> selectProject(ProjectDto project) async {
    _activeProject = project;
    await _refreshProjectData();
  }

  Future<void> _refreshProjectData() async {
    final project = _activeProject;
    if (project == null) return;

    _stations = await rust_api.listStations(projectId: project.id);
    _activeStation = _stations.where((s) => s.isActive).firstOrNull ??
        (_stations.isNotEmpty ? _stations.first : null);
    _points = await rust_api.listProjectPoints(projectId: project.id);
    _nextPointNumber =
        await rust_api.getNextPointNumber(projectId: project.id);
    notifyListeners();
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
    if (project == null) return;
    await rust_api.createStation(
      projectId: project.id,
      name: name.trim(),
      x: x,
      y: y,
      z: z,
      g0Orientation: g0Deg * math.pi / 180.0,
      instrumentHeight: instrumentHeight,
      setActive: true,
    );
    await _refreshProjectData();
  }

  Future<void> selectActiveStation(StationDto station) async {
    final project = _activeProject;
    if (project == null) return;
    await rust_api.setActiveStation(
      projectId: project.id,
      stationId: station.id,
    );
    await _refreshProjectData();
  }

  Future<MeasuredPointDto> recordMeasurement({
    required RawDistoMeasurement measurement,
    required String pointNumber,
    required String code,
    required String label,
    required double targetHeight,
  }) async {
    final project = _activeProject;
    final station = _activeStation;
    if (project == null || station == null) {
      throw StateError('Aucun projet ou aucune station active.');
    }

    final pt = await rust_api.addObservation(
      input: NewObservationInput(
        projectId: project.id,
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

    await _refreshProjectData();
    return pt;
  }

  Future<void> deleteObservation(int observationId) async {
    await rust_api.deleteObservation(observationId: observationId);
    await _refreshProjectData();
  }
}
