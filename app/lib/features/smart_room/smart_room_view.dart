import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, LogicalKeyboardKey;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List, PlatformInt64Util;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/topo_api.dart' as rust_api;
import '../../src/rust/math/smart_room.dart';
import '../hardware/disto_hardware_service.dart';
import '../projects/topo_project_controller.dart';
import '../settings/settings_service.dart';
import 'smart_room_3d_painter.dart';
import 'smart_room_models.dart';
import 'smart_room_painter.dart';
import 'wall_elevation_sheet.dart';

enum PlanSimpleTool {
  select,
  drawWall,
  diagonal,
  freeNote,
  eraser,
}

class _GuidedWallEntry {
  double lengthM;
  double angleDeg;
  _GuidedWallEntry({required this.lengthM, required this.angleDeg});
}

class SmartRoomView extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;

  const SmartRoomView({
    super.key,
    required this.controller,
    required this.hardware,
  });

  @override
  State<SmartRoomView> createState() => _SmartRoomViewState();
}

class _SmartRoomViewState extends State<SmartRoomView> {
  final List<SmartRoomModel> _rooms = [];
  final Map<String, RoomMetricsDto> _metrics = {};

  bool _isPlanSimpleMode = false;
  bool _is3DView = false;
  double _orbitYaw = 0.65;
  double _orbitPitch = 0.52;
  double _zoom3D = 42.0;
  bool _isSketching = false;
  bool _modalHandlesDisto = false;
  PlanSimpleTool _planTool = PlanSimpleTool.select;
  bool _magneticSnap = true;
  final double _defaultWallThicknessM = 0.15;
  final List<Offset> _sketchVertices = [];
  Offset? _hoverSketchWorld;
  List<SnapGuide> _snapGuides = [];
  Offset _guidedOrigin = Offset.zero;
  bool _draggingOrigin = false;
  String? _draggingRoomId;
  final Set<String> _selectedRoomIds = {};
  Offset? _marqueeStartScreen;
  Offset? _marqueeCurrentScreen;
  Size _lastCanvasSize = const Size(800, 600);
  int? _draggingVertexIndex;
  int? _selectedOpeningIndex;
  int? _draggingOpeningWallIdx;
  int? _draggingOpeningIdx;
  int? _draggingNoteIdx;
  List<(double, double, double, double)>? _dragOrigWallCoords;
  Offset _dragAccumDelta = Offset.zero;

  double _pendingCeilingHeightM = 2.50;
  double? _lastGuidedHz;
  final List<_GuidedWallEntry> _guidedEntries = [];
  int? _remeasureGuidedIndex;
  final _hidInputCtrl = TextEditingController();
  final _hidFocusNode = FocusNode();

  bool _showP2P = true;
  final bool _showSmartRoom = true;
  final bool _showPlanSimple = true;

  String? _selectedRoomId;
  int? _selectedWallIndex;

  double _scale = 50.0;
  Offset _pan = Offset.zero;

  StreamSubscription<RawDistoMeasurement>? _measSub;
  StreamSubscription<DistoLiveTelemetry>? _telSub;
  DateTime _lastTelPaint = DateTime.fromMillisecondsSinceEpoch(0);
  bool _waitingDistoForWall = false;
  String? _diagFirstRoomId;
  int? _diagFirstCornerIdx;

  @override
  void initState() {
    super.initState();
    _loadRooms();
    _measSub = widget.hardware.measurementStream.listen(_onDistoShot);
    _telSub = widget.hardware.telemetryStream.listen((_) {
      final now = DateTime.now();
      if (mounted && now.difference(_lastTelPaint).inMilliseconds >= 150) {
        _lastTelPaint = now;
        setState(() {});
      }
    });
    widget.hardware.startSmartRoomMode().catchError((_) {});
  }

  @override
  void dispose() {
    _measSub?.cancel();
    _telSub?.cancel();
    _hidInputCtrl.dispose();
    _hidFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadRooms() async {
    final survey = widget.controller.activeSurvey;
    if (survey == null) return;
    try {
      final rawList = await rust_api.listSmartRooms(surveyId: survey.id);
      _rooms.clear();
      for (final raw in rawList) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final room = SmartRoomModel.fromJson(m);
        _rooms.add(room);
        await _recomputeRoomMetrics(room);
      }
      if (_rooms.isNotEmpty && _selectedRoomId == null) {
        _selectedRoomId = _rooms.first.id;
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _saveRoom(SmartRoomModel room) async {
    await rust_api.saveSmartRoom(
      roomId: room.id,
      surveyId: PlatformInt64Util.from(room.surveyId),
      name: room.name,
      jsonData: jsonEncode(room.toJson()),
    );
    await _recomputeRoomMetrics(room);
    if (mounted) setState(() {});
  }

  Future<void> _recomputeRoomMetrics(SmartRoomModel room) async {
    final m = await rust_api.computeSmartRoomMetrics(
      roomJson: jsonEncode(room.toJson()),
    );
    _metrics[room.id] = m;
  }

  SmartRoomModel? get _selectedRoom {
    for (final r in _rooms) {
      if (r.id == _selectedRoomId) return r;
    }
    return null;
  }

  (List<SmartRoomWallModel>, double) _computeGuidedPreview() {
    if (_guidedEntries.isEmpty) return (const [], 0.0);
    final double ox = _guidedOrigin.dx, oy = _guidedOrigin.dy;
    final walls = <SmartRoomWallModel>[];
    double cx = ox, cy = oy;
    double headingDeg = 90.0;

    for (int i = 0; i < _guidedEntries.length; i++) {
      final e = _guidedEntries[i];
      if (i > 0) {
        headingDeg += e.angleDeg;
      }
      final rad = headingDeg * math.pi / 180.0;
      final nx = cx + e.lengthM * math.sin(rad);
      final ny = cy + e.lengthM * math.cos(rad);
      walls.add(SmartRoomWallModel(
        id: 'G${i + 1}',
        x1: cx,
        y1: cy,
        x2: nx,
        y2: ny,
        isMeasured: true,
      ));
      cx = nx;
      cy = ny;
    }
    final errMm =
        math.sqrt((cx - ox) * (cx - ox) + (cy - oy) * (cy - oy)) * 1000.0;
    return (walls, errMm);
  }

  double _computeNextPreviewHeading() {
    double headingDeg = 90.0;
    for (int i = 0; i < _guidedEntries.length; i++) {
      if (i > 0) headingDeg += _guidedEntries[i].angleDeg;
    }
    if (_guidedEntries.isNotEmpty && _lastGuidedHz != null) {
      final d = _signedDeltaHz(
          _lastGuidedHz!, widget.hardware.latestTelemetry.hzDeg);
      headingDeg += _classifySmartRoomTurnDeg(d);
    } else if (_guidedEntries.isNotEmpty) {
      headingDeg += 90.0;
    }
    return headingDeg;
  }

  double _classifySmartRoomTurnDeg(double deltaHzDeg) {
    if (widget.hardware.status.dst360Attached) return deltaHzDeg;
    if (deltaHzDeg >= 45.0 && deltaHzDeg <= 135.0) return 90.0;
    if (deltaHzDeg <= -45.0 && deltaHzDeg >= -135.0) return -90.0;
    if (deltaHzDeg.abs() > 135.0) return 180.0;
    return 0.0;
  }

  String _liveDirectionBadge() {
    final t = widget.hardware.latestTelemetry;
    if ((90.0 - t.vDeg).abs() >= 45.0) return '⭡ Plafond détecté';
    if (_guidedEntries.isEmpty || _lastGuidedHz == null) {
      return '→ Premier mur';
    }
    final d = _signedDeltaHz(_lastGuidedHz!, t.hzDeg);
    final cls = _classifySmartRoomTurnDeg(d);
    if (!widget.hardware.status.dst360Attached) {
      if (cls == 90.0) return '↱ Droite (+90°)';
      if (cls == -90.0) return '↰ Gauche (-90°)';
      if (cls == 180.0) return '↺ Demi-tour (180°)';
      return '↑ Tout droit (0°)';
    }
    return 'ΔHz ${d >= 0 ? "+" : ""}${d.toStringAsFixed(1)}°';
  }

  double _signedDeltaHz(double prevHz, double currHz) {
    var d = (currHz - prevHz) % 360.0;
    if (d > 180.0) d -= 360.0;
    if (d <= -180.0) d += 360.0;
    return d;
  }

  Future<void> _applyCeilingHeight(double heightM) async {
    final prevH = _selectedRoom?.ceilingHeightM ?? _pendingCeilingHeightM;
    setState(() {
      _pendingCeilingHeightM = heightM;
      if (_selectedRoom != null) {
        _selectedRoom!.ceilingHeightM = heightM;
      }
    });
    if (_selectedRoom != null) {
      await _saveRoom(_selectedRoom!);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Hauteur sous plafond détectée : ${heightM.toStringAsFixed(2)} m — Appliquée',
        ),
        action: SnackBarAction(
          label: 'Annuler',
          onPressed: () async {
            setState(() {
              _pendingCeilingHeightM = prevH;
              if (_selectedRoom != null) {
                _selectedRoom!.ceilingHeightM = prevH;
              }
            });
            if (_selectedRoom != null) {
              await _saveRoom(_selectedRoom!);
            }
          },
        ),
      ),
    );
  }

  Future<void> _onDistoShot(RawDistoMeasurement m) async {
    if (!mounted || m.slopeDistM <= 0 || _modalHandlesDisto) return;

    // 1. Vertical ceiling shot detection (elevation >= 45° from horizontal)
    final isVertical = (90.0 - m.vDeg).abs() >= 45.0;
    if (isVertical) {
      await _applyCeilingHeight(m.slopeDistM);
      return;
    }

    final dh = m.slopeDistM * math.sin(m.vDeg * math.pi / 180.0);
    final dist = dh > 0.01 ? dh : m.slopeDistM;

    if ((_waitingDistoForWall || _isPlanSimpleMode) &&
        _selectedRoom != null &&
        _selectedWallIndex != null) {
      _waitingDistoForWall = false;
      await _rescaleSelectedWall(dist);
      return;
    }

    if (!_isPlanSimpleMode) {
      setState(() {
        if (_remeasureGuidedIndex != null &&
            _remeasureGuidedIndex! < _guidedEntries.length) {
          _guidedEntries[_remeasureGuidedIndex!].lengthM = dist;
          _remeasureGuidedIndex = null;
        } else {
          double ang;
          if (_guidedEntries.isEmpty) {
            ang = 0.0;
          } else if (_lastGuidedHz != null) {
            ang = _classifySmartRoomTurnDeg(
                _signedDeltaHz(_lastGuidedHz!, m.hzDeg));
          } else {
            ang = 90.0;
          }
          _lastGuidedHz = m.hzDeg;
          _guidedEntries.add(_GuidedWallEntry(lengthM: dist, angleDeg: ang));
        }
      });
    }
  }

  Future<void> _rescaleSelectedWall(double newLengthM,
      {bool forceUnlocked = false}) async {
    final room = _selectedRoom;
    final idx = _selectedWallIndex;
    if (room == null || idx == null || idx >= room.walls.length) return;
    if (room.walls[idx].isLocked && !forceUnlocked) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 2),
            content: Text(
                'Ce mur est déjà mesuré et verrouillé 🔒 (déverrouillez-le dans Vue Mur pour le modifier).'),
          ),
        );
      }
      return;
    }
    final resJson = await rust_api.rescaleSmartRoomWall(
      wallsJson: jsonEncode(room.walls.map((w) => w.toJson()).toList()),
      wallIndex: BigInt.from(idx),
      newLengthM: newLengthM,
    );
    final list = (jsonDecode(resJson) as List<dynamic>)
        .whereType<Map<String, dynamic>>()
        .map(SmartRoomWallModel.fromJson)
        .toList();
    // Preserve exact measured metadata (locks, materials, heights, openings)
    for (int i = 0; i < list.length && i < room.walls.length; i++) {
      list[i].isLocked = room.walls[i].isLocked;
      list[i].isMeasured = room.walls[i].isMeasured;
      list[i].material = room.walls[i].material;
      list[i].heightStartM = room.walls[i].heightStartM;
      list[i].heightEndM = room.walls[i].heightEndM;
      list[i].sideBMaterial = room.walls[i].sideBMaterial;
      list[i].sideBNote = room.walls[i].sideBNote;
      list[i].note = room.walls[i].note;
    }
    room.walls = list;
    if (idx < room.walls.length) {
      room.walls[idx].isMeasured = true;
      room.walls[idx].isLocked = true;
    }
    await _saveRoom(room);
  }

  /// Adjusts a 4-wall room's angles using the exact Law of Cosines from a measured diagonal
  /// WITHOUT altering ANY of the 4 measured wall lengths!
  bool _applyDiagonalToQuadRoom(SmartRoomModel room, int c1, int c2, double diagM) {
    if (room.walls.length != 4) return false;
    final diff = (c2 - c1).abs();
    if (diff != 2) return false; // must be opposite corners (0-2 or 1-3)
    // Shift indices so diagonal is between vertex 0 and vertex 2
    final shift = (c1 == 0 || c2 == 0) ? 0 : 1;
    final a = room.walls[shift % 4].lengthM;
    final b = room.walls[(shift + 1) % 4].lengthM;
    final c = room.walls[(shift + 2) % 4].lengthM;
    final d = room.walls[(shift + 3) % 4].lengthM;
    if (a <= 0.05 || b <= 0.05 || c <= 0.05 || d <= 0.05) return false;
    final cosAlpha = (a * a + diagM * diagM - b * b) / (2 * a * diagM);
    final cosBeta = (diagM * diagM + d * d - c * c) / (2 * diagM * d);
    if (cosAlpha.abs() > 1.0 || cosBeta.abs() > 1.0) return false;
    final alpha = math.acos(cosAlpha);
    final beta = math.acos(cosBeta);

    final ox = room.walls[shift % 4].x1;
    final oy = room.walls[shift % 4].y1;
    final baseAng = math.atan2(
      room.walls[shift % 4].y2 - oy,
      room.walls[shift % 4].x2 - ox,
    );
    Offset rot(double lx, double ly) => Offset(
          ox + lx * math.cos(baseAng) - ly * math.sin(baseAng),
          oy + lx * math.sin(baseAng) + ly * math.cos(baseAng),
        );

    final p0 = rot(0, 0);
    final p1 = rot(a, 0);
    final p2 = rot(diagM * math.cos(alpha), diagM * math.sin(alpha));
    final p3 = rot(d * math.cos(alpha + beta), d * math.sin(alpha + beta));
    final pts = [p0, p1, p2, p3];
    for (int k = 0; k < 4; k++) {
      final w = room.walls[(shift + k) % 4];
      w.x1 = pts[k].dx;
      w.y1 = pts[k].dy;
      w.x2 = pts[(k + 1) % 4].dx;
      w.y2 = pts[(k + 1) % 4].dy;
    }
    return true;
  }

  Future<void> _finalizeGuidedRoom() async {
    final survey = widget.controller.activeSurvey;
    if (survey == null || _guidedEntries.length < 3) return;
    final (previewWalls, errMm) = _computeGuidedPreview();
    if (previewWalls.length < 3) return;

    final closed = [
      for (int i = 0; i < previewWalls.length; i++)
        SmartRoomWallModel(
          id: 'W${i + 1}',
          x1: previewWalls[i].x1,
          y1: previewWalls[i].y1,
          x2: i + 1 == previewWalls.length
              ? previewWalls.first.x1
              : previewWalls[i].x2,
          y2: i + 1 == previewWalls.length
              ? previewWalls.first.y1
              : previewWalls[i].y2,
          isMeasured: true,
        ),
    ];

    final room = SmartRoomModel(
      id: 'SR_${DateTime.now().millisecondsSinceEpoch}',
      surveyId: survey.id.toInt(),
      name: 'Pièce ${_rooms.length + 1}',
      layerType: 'smart_room',
      ceilingHeightM: _pendingCeilingHeightM,
      walls: closed,
      closureErrorMm: errMm,
    );
    _rooms.add(room);
    _selectedRoomId = room.id;
    _selectedWallIndex = 0;
    _guidedEntries.clear();
    await _saveRoom(room);
  }

  Future<void> _finalizeSketchRoom() async {
    final survey = widget.controller.activeSurvey;
    if (survey == null || _sketchVertices.length < 3) return;
    final walls = <SmartRoomWallModel>[];
    for (int i = 0; i < _sketchVertices.length; i++) {
      final a = _sketchVertices[i];
      final b = _sketchVertices[(i + 1) % _sketchVertices.length];
      walls.add(SmartRoomWallModel(
        id: 'W${i + 1}',
        x1: a.dx,
        y1: a.dy,
        x2: b.dx,
        y2: b.dy,
        thicknessM: _defaultWallThicknessM,
        isMeasured: false,
      ));
    }
    final room = SmartRoomModel(
      id: 'PS_${DateTime.now().millisecondsSinceEpoch}',
      surveyId: survey.id.toInt(),
      name: 'Croquis ${_rooms.length + 1}',
      layerType: 'plan_simple',
      ceilingHeightM: 2.50,
      walls: walls,
    );
    _rooms.add(room);
    _selectedRoomId = room.id;
    _selectedWallIndex = 0;
    _sketchVertices.clear();
    _isSketching = false;
    await _saveRoom(room);
  }



  Offset _screenToWorld(Offset localPos, Size size) {
    return Offset(
      (localPos.dx - size.width / 2 - _pan.dx) / _scale,
      -(localPos.dy - size.height / 2 - _pan.dy) / _scale,
    );
  }

  Future<void> _openWallElevationSheet(SmartRoomModel room, int wallIdx) async {
    if (wallIdx < 0 || wallIdx >= room.walls.length) return;
    _modalHandlesDisto = true;
    try {
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => WallElevationSheet(
          room: room,
          wallIndex: wallIdx,
          hardware: widget.hardware,
          onRescaleLength: (newLen) async {
            _selectedRoomId = room.id;
            _selectedWallIndex = wallIdx;
            await _rescaleSelectedWall(newLen, forceUnlocked: true);
          },
        onSave: () => _saveRoom(room),
        onAddOpening: (kind) async {
          _selectedRoomId = room.id;
          _selectedWallIndex = wallIdx;
          await _showAddOpeningDialog(kind);
        },
        onSplitWall: () async {
          final wall = room.walls[wallIdx];
          final mx = (wall.x1 + wall.x2) / 2.0;
          final my = (wall.y1 + wall.y2) / 2.0;
          final wA = SmartRoomWallModel(
            id: wall.id,
            x1: wall.x1,
            y1: wall.y1,
            x2: mx,
            y2: my,
            thicknessM: wall.thicknessM,
            wallType: wall.wallType,
            material: wall.material,
            heightStartM: wall.heightStartM,
            heightEndM: (wall.heightStartM + wall.heightEndM) / 2.0,
            note: wall.note,
            isMeasured: wall.isMeasured,
          );
          final wB = SmartRoomWallModel(
            id: 'W${room.walls.length + 1}',
            x1: mx,
            y1: my,
            x2: wall.x2,
            y2: wall.y2,
            thicknessM: wall.thicknessM,
            wallType: wall.wallType,
            material: wall.material,
            heightStartM: (wall.heightStartM + wall.heightEndM) / 2.0,
            heightEndM: wall.heightEndM,
            note: '',
            isMeasured: wall.isMeasured,
          );
          setState(() {
            room.walls.removeAt(wallIdx);
            room.walls.insertAll(wallIdx, [wA, wB]);
          });
          await _saveRoom(room);
        },
        onDeleteWall: () async {
          setState(() {
            room.walls.removeAt(wallIdx);
            _selectedWallIndex = room.walls.isEmpty
                ? null
                : math.min(wallIdx, room.walls.length - 1);
          });
          await _saveRoom(room);
        },
      ),
    );
    } finally {
      _modalHandlesDisto = false;
    }
  }

  Future<void> _promptTouchDiagonal(
      SmartRoomModel room, int c1, int c2) async {
    final p1 = Offset(room.walls[c1].x1, room.walls[c1].y1);
    final p2 = Offset(room.walls[c2].x1, room.walls[c2].y1);
    final theo = (p2 - p1).distance;
    final lenCtrl = TextEditingController(text: theo.toStringAsFixed(3));
    _modalHandlesDisto = true;
    StreamSubscription<RawDistoMeasurement>? dSub;
    dSub = widget.hardware.measurementStream.listen((m) {
      if (m.slopeDistM > 0) {
        lenCtrl.text = m.slopeDistM.toStringAsFixed(3);
      }
    });
    try {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Diagonale C${c1 + 1} ↔ C${c2 + 1}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Longueur théorique : ${theo.toStringAsFixed(3)} m\nSur une pièce à 4 murs, la diagonale ajuste automatiquement les angles sans jamais modifier les longueurs mesurées.',
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: lenCtrl,
                decoration:
                    const InputDecoration(labelText: 'Diagonale mesurée (m)'),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Annuler')),
            OutlinedButton.icon(
              onPressed: () async {
                try {
                  await widget.hardware.triggerSingleMeasurement();
                } catch (_) {}
              },
              icon: const Icon(Icons.radar, size: 16),
              label: const Text('DISTO'),
            ),
            FilledButton(
              onPressed: () async {
                final meas =
                    double.tryParse(lenCtrl.text.replaceAll(',', '.')) ?? theo;
                final adjusted =
                    _applyDiagonalToQuadRoom(room, c1, c2, meas);
                room.diagonals.add(SmartRoomDiagonalModel(
                  id: 'D${room.diagonals.length + 1}',
                  fromCorner: c1,
                  toCorner: c2,
                  measuredLengthM: meas,
                  theoreticalLengthM: adjusted ? meas : theo,
                  errorMm: adjusted ? 0.0 : (meas - theo) * 1000.0,
                ));
                await _saveRoom(room);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Appliquer'),
            ),
          ],
        ),
      );
    } finally {
      await dSub.cancel();
      _modalHandlesDisto = false;
    }
  }

  Future<void> _promptFreeNoteAt(Offset worldPos) async {
    final survey = widget.controller.activeSurvey;
    if (survey == null) return;
    final ctrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ajouter une note libre sur le plan'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Texte (ex: placard 116x61 ep6)',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
            onPressed: () async {
              final txt = ctrl.text.trim();
              if (txt.isNotEmpty) {
                SmartRoomModel target;
                if (_selectedRoom != null) {
                  target = _selectedRoom!;
                } else if (_rooms.isNotEmpty) {
                  target = _rooms.first;
                } else {
                  target = SmartRoomModel(
                    id: 'NOTES_${DateTime.now().millisecondsSinceEpoch}',
                    surveyId: survey.id.toInt(),
                    name: 'Notes',
                    layerType: 'plan_simple',
                  );
                  _rooms.add(target);
                }
                target.freeNotes.add(SmartRoomFreeNoteModel(
                  id: 'N_${DateTime.now().millisecondsSinceEpoch}',
                  x: worldPos.dx,
                  y: worldPos.dy,
                  text: txt,
                ));
                setState(() => _planTool = PlanSimpleTool.select);
                await _saveRoom(target);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Placer'),
          ),
        ],
      ),
    );
  }

  (String, int, int)? _findOpeningAt(Offset w) {
    for (final r in _rooms) {
      for (int wi = 0; wi < r.walls.length; wi++) {
        final wl = r.walls[wi];
        final len = wl.lengthM;
        if (len < 1e-4) continue;
        final ux = (wl.x2 - wl.x1) / len;
        final uy = (wl.y2 - wl.y1) / len;
        for (int oi = 0; oi < wl.openings.length; oi++) {
          final op = wl.openings[oi];
          final o1 = Offset(wl.x1 + ux * op.offsetFromStartM,
              wl.y1 + uy * op.offsetFromStartM);
          final o2 = Offset(wl.x1 + ux * (op.offsetFromStartM + op.widthM),
              wl.y1 + uy * (op.offsetFromStartM + op.widthM));
          if (_distPointToSeg(w, o1, o2) < 0.35) {
            return (r.id, wi, oi);
          }
        }
      }
    }
    return null;
  }

  void _handleCanvasTap(Offset localPos, Size size) {
    final w = _screenToWorld(localPos, size);

    // Free note placement tool
    if (_planTool == PlanSimpleTool.freeNote) {
      _promptFreeNoteAt(w);
      return;
    }

    // Touch Diagonal tool: tap 2 corners directly on the map!
    if (_planTool == PlanSimpleTool.diagonal) {
      String? hitRoomId;
      int? hitCornerIdx;
      double bestD = 0.48;
      for (final r in _rooms) {
        for (int i = 0; i < r.walls.length; i++) {
          final d = (Offset(r.walls[i].x1, r.walls[i].y1) - w).distance;
          if (d < bestD) {
            bestD = d;
            hitRoomId = r.id;
            hitCornerIdx = i;
          }
        }
      }
      if (hitRoomId != null && hitCornerIdx != null) {
        if (_diagFirstRoomId == null || _diagFirstRoomId != hitRoomId) {
          setState(() {
            _diagFirstRoomId = hitRoomId;
            _diagFirstCornerIdx = hitCornerIdx;
            _selectedRoomId = hitRoomId;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 2),
              content: Text(
                  'Coin C${hitCornerIdx + 1} sélectionné — touchez le 2e coin sur le plan.'),
            ),
          );
        } else if (_diagFirstCornerIdx != hitCornerIdx) {
          final r = _rooms.firstWhere((e) => e.id == hitRoomId);
          final c1 = _diagFirstCornerIdx!;
          final c2 = hitCornerIdx;
          setState(() {
            _diagFirstRoomId = null;
            _diagFirstCornerIdx = null;
          });
          _promptTouchDiagonal(r, c1, c2);
        }
      }
      return;
    }

    if (_isPlanSimpleMode && _isSketching) {
      // Auto-close when tapping back on the first vertex (with >= 3 points)
      if (_sketchVertices.length >= 3 &&
          (_sketchVertices.first - w).distance < 0.42) {
        _finalizeSketchRoom();
        return;
      }
      Offset snapped = w;
      if (_magneticSnap) {
        for (final r in _rooms) {
          for (final wl in r.walls) {
            final c = Offset(wl.x1, wl.y1);
            if ((c - w).distance < 0.35) {
              snapped = c;
              break;
            }
          }
        }
        if (snapped == w) {
          for (final v in _sketchVertices) {
            if ((v - w).distance < 0.35) {
              snapped = v;
              break;
            }
          }
        }
        if (_sketchVertices.isNotEmpty && snapped == w) {
          final prev = _sketchVertices.last;
          final dx = w.dx - prev.dx;
          final dy = w.dy - prev.dy;
          final len = math.sqrt(dx * dx + dy * dy);
          if (len > 0.1) {
            final a = snapAngle45Deg(dx, dy);
            snapped = Offset(
                prev.dx + len * math.cos(a), prev.dy + len * math.sin(a));
          }
        }
      }
      setState(() => _sketchVertices.add(snapped));
      return;
    }

    // Check if tapping a door / window directly on the plan
    final hitOp = _findOpeningAt(w);
    if (hitOp != null) {
      final (rId, wi, oi) = hitOp;
      final r = _rooms.firstWhere((e) => e.id == rId);
      if (_planTool == PlanSimpleTool.eraser) {
        setState(() {
          r.walls[wi].openings.removeAt(oi);
          _selectedOpeningIndex = null;
        });
        _saveRoom(r);
        return;
      }
      setState(() {
        _selectedRoomId = rId;
        _selectedWallIndex = wi;
        _selectedOpeningIndex = oi;
      });
      _showAddOpeningDialog(r.walls[wi].openings[oi].kind, editIndex: oi);
      return;
    }

    // Check if erasing a free note
    if (_planTool == PlanSimpleTool.eraser) {
      for (final r in _rooms) {
        for (int ni = 0; ni < r.freeNotes.length; ni++) {
          if ((Offset(r.freeNotes[ni].x, r.freeNotes[ni].y) - w).distance <
              0.45) {
            setState(() => r.freeNotes.removeAt(ni));
            _saveRoom(r);
            return;
          }
        }
      }
    }

    double bestDist = 0.45;
    String? bestRoom;
    int? bestWall;
    for (final room in _rooms) {
      for (int i = 0; i < room.walls.length; i++) {
        final wall = room.walls[i];
        final d = _distPointToSeg(
            w, Offset(wall.x1, wall.y1), Offset(wall.x2, wall.y2));
        if (d < bestDist) {
          bestDist = d;
          bestRoom = room.id;
          bestWall = i;
        }
      }
    }
    if (bestRoom != null && bestWall != null) {
      final wasAlreadySelected =
          _selectedRoomId == bestRoom && _selectedWallIndex == bestWall;
      setState(() {
        _selectedRoomId = bestRoom;
        _selectedWallIndex = bestWall;
        _selectedOpeningIndex = null;
      });
      final room = _rooms.firstWhere((r) => r.id == bestRoom);
      if (wasAlreadySelected && _planTool == PlanSimpleTool.select) {
        _openWallElevationSheet(room, bestWall);
      } else if (_planTool == PlanSimpleTool.eraser) {
        room.walls.removeAt(bestWall);
        _selectedWallIndex = room.walls.isEmpty
            ? null
            : math.min(bestWall, room.walls.length - 1);
        setState(() {});
        _saveRoom(room);
      }
      return;
    }

    // Click inside a room polygon to select it
    for (final room in _rooms) {
      if (room.walls.length < 3) continue;
      if (_pointInRoom(w, room)) {
        setState(() {
          _selectedRoomId = room.id;
          _selectedWallIndex = null;
          _selectedOpeningIndex = null;
        });
        return;
      }
    }

    // Tap on empty canvas space -> DESELECT everything cleanly!
    setState(() {
      _selectedRoomId = null;
      _selectedRoomIds.clear();
      _selectedWallIndex = null;
      _selectedOpeningIndex = null;
    });
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      final dy = event.scrollDelta.dy;
      if (dy == 0) return;
      final factor = dy < 0 ? 1.12 : 0.89;
      setState(() {
        if (_is3DView) {
          _zoom3D = (_zoom3D * factor).clamp(12.0, 200.0);
        } else {
          _scale = (_scale * factor).clamp(12.0, 300.0);
        }
      });
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      setState(() {
        _planTool = PlanSimpleTool.select;
        _isSketching = false;
        _sketchVertices.clear();
        _selectedRoomId = null;
        _selectedRoomIds.clear();
        _selectedWallIndex = null;
        _selectedOpeningIndex = null;
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      _deleteSelection();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyS) {
      setState(() {
        _planTool = PlanSimpleTool.select;
        _isSketching = false;
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM) {
      setState(() {
        _planTool = PlanSimpleTool.drawWall;
        _isSketching = true;
        _isPlanSimpleMode = true;
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyD) {
      setState(() {
        _planTool = PlanSimpleTool.diagonal;
        _isSketching = false;
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyN) {
      setState(() {
        _planTool = PlanSimpleTool.freeNote;
        _isSketching = false;
      });
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit3) {
      setState(() => _is3DView = !_is3DView);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _deleteSelection() async {
    final room = _selectedRoom;
    if (room != null &&
        _selectedWallIndex != null &&
        _selectedOpeningIndex != null) {
      final w = room.walls[_selectedWallIndex!];
      if (_selectedOpeningIndex! < w.openings.length) {
        setState(() {
          w.openings.removeAt(_selectedOpeningIndex!);
          _selectedOpeningIndex = null;
        });
        await _saveRoom(room);
        return;
      }
    }
    if (room != null &&
        _selectedWallIndex != null &&
        _selectedWallIndex! < room.walls.length) {
      setState(() {
        room.walls.removeAt(_selectedWallIndex!);
        _selectedWallIndex = null;
      });
      await _saveRoom(room);
      return;
    }
    if (_selectedRoomIds.isNotEmpty) {
      setState(() {
        _rooms.removeWhere((r) => _selectedRoomIds.contains(r.id));
        _selectedRoomIds.clear();
        _selectedRoomId = null;
      });
    }
  }

  bool _pointInRoom(Offset p, SmartRoomModel room) {
    bool inside = false;
    for (final wall in room.walls) {
      final xi = wall.x1, yi = wall.y1;
      final xj = wall.x2, yj = wall.y2;
      final intersect = ((yi > p.dy) != (yj > p.dy)) &&
          (p.dx < (xj - xi) * (p.dy - yi) / ((yj - yi) == 0 ? 1e-9 : (yj - yi)) + xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  void _handlePanStart(Offset localPos, Size size) {
    final w = _screenToWorld(localPos, size);
    _dragOrigWallCoords = null;
    _draggingOrigin = false;
    _draggingRoomId = null;
    _draggingVertexIndex = null;
    _draggingOpeningWallIdx = null;
    _draggingOpeningIdx = null;
    _draggingNoteIdx = null;
    _marqueeStartScreen = null;
    _marqueeCurrentScreen = null;
    _dragAccumDelta = Offset.zero;
    _lastCanvasSize = size;

    if (_is3DView) return;

    // Shift + Drag on canvas -> Marquee Multi-Selection Box!
    if (HardwareKeyboard.instance.isShiftPressed &&
        _planTool == PlanSimpleTool.select) {
      setState(() {
        _marqueeStartScreen = localPos;
        _marqueeCurrentScreen = localPos;
      });
      return;
    }

    // 0. Drag Smart Room movable origin crosshair
    if (!_isPlanSimpleMode && (_guidedOrigin - w).distance < 0.42) {
      _draggingOrigin = true;
      return;
    }

    // 1. Slide an opening (door/window) directly along its wall in select mode
    if (_planTool == PlanSimpleTool.select) {
      final hitOp = _findOpeningAt(w);
      if (hitOp != null) {
        final (rId, wi, oi) = hitOp;
        setState(() {
          _selectedRoomId = rId;
          _selectedWallIndex = wi;
          _selectedOpeningIndex = oi;
          _draggingRoomId = rId;
          _draggingOpeningWallIdx = wi;
          _draggingOpeningIdx = oi;
        });
        return;
      }

      // Drag a free note directly on the plan
      for (final r in _rooms) {
        for (int ni = 0; ni < r.freeNotes.length; ni++) {
          if ((Offset(r.freeNotes[ni].x, r.freeNotes[ni].y) - w).distance <
              0.42) {
            setState(() {
              _selectedRoomId = r.id;
              _draggingRoomId = r.id;
              _draggingNoteIdx = ni;
            });
            return;
          }
        }
      }
    }

    // 2. Check corner handle drag on selected room (in select mode)
    if (_planTool == PlanSimpleTool.select && _selectedRoom != null) {
      final r = _selectedRoom!;
      for (int i = 0; i < r.walls.length; i++) {
        final corner = Offset(r.walls[i].x1, r.walls[i].y1);
        if ((corner - w).distance < 0.35) {
          final prevIdx = (i - 1 + r.walls.length) % r.walls.length;
          if (r.walls[i].isLocked || r.walls[prevIdx].isLocked) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                duration: Duration(seconds: 2),
                content: Text(
                    'Mur mesuré verrouillé — déverrouillez-le dans Vue Mur pour modifier ce coin.'),
              ),
            );
            return;
          }
          _draggingRoomId = r.id;
          _draggingVertexIndex = i;
          return;
        }
      }
    }

    // 3. Drag any room directly in select mode
    if (_planTool == PlanSimpleTool.select) {
      for (final room in _rooms.reversed) {
        if (room.layerType == 'smart_room' && !_showSmartRoom) continue;
        if (room.layerType == 'plan_simple' && !_showPlanSimple) continue;
        if (room.walls.length < 3) continue;
        if (_pointInRoom(w, room)) {
          setState(() {
            _selectedRoomId = room.id;
            _draggingRoomId = room.id;
            _dragOrigWallCoords = room.walls
                .map((wl) => (wl.x1, wl.y1, wl.x2, wl.y2))
                .toList();
          });
          return;
        }
      }
    }
  }

  void _handlePanUpdate(DragUpdateDetails d) {
    if (_is3DView) {
      setState(() {
        _orbitYaw += d.delta.dx * 0.01;
        _orbitPitch = (_orbitPitch + d.delta.dy * 0.01).clamp(0.1, 1.45);
      });
      return;
    }

    if (_marqueeStartScreen != null) {
      setState(() => _marqueeCurrentScreen = d.localPosition);
      return;
    }

    final deltaWorld = Offset(d.delta.dx / _scale, -d.delta.dy / _scale);

    // Dragging Smart Room origin
    if (_draggingOrigin) {
      var next = _guidedOrigin + deltaWorld;
      final guides = <SnapGuide>[];
      if (_magneticSnap) {
        for (final r in _rooms) {
          for (final wl in r.walls) {
            final c = Offset(wl.x1, wl.y1);
            if ((c - next).distance < 0.35) {
              next = c;
              guides.add(SnapGuide(fromWorld: c, toWorld: c, snapPointWorld: c));
              break;
            }
          }
        }
      }
      setState(() {
        _guidedOrigin = next;
        _snapGuides = guides;
      });
      return;
    }

    // Sliding a door/window directly along its wall!
    if (_draggingRoomId != null &&
        _draggingOpeningWallIdx != null &&
        _draggingOpeningIdx != null) {
      final rIdx = _rooms.indexWhere((r) => r.id == _draggingRoomId);
      if (rIdx >= 0) {
        final room = _rooms[rIdx];
        final wl = room.walls[_draggingOpeningWallIdx!];
        final op = wl.openings[_draggingOpeningIdx!];
        final len = wl.lengthM;
        if (len > 1e-4) {
          final ux = (wl.x2 - wl.x1) / len;
          final uy = (wl.y2 - wl.y1) / len;
          final projDelta = deltaWorld.dx * ux + deltaWorld.dy * uy;
          setState(() {
            op.offsetFromStartM =
                (op.offsetFromStartM + projDelta).clamp(0.0, math.max(0.0, len - op.widthM));
          });
        }
        return;
      }
    }

    // Dragging a free note on the plan
    if (_draggingRoomId != null && _draggingNoteIdx != null) {
      final rIdx = _rooms.indexWhere((r) => r.id == _draggingRoomId);
      if (rIdx >= 0 && _draggingNoteIdx! < _rooms[rIdx].freeNotes.length) {
        setState(() {
          _rooms[rIdx].freeNotes[_draggingNoteIdx!].x += deltaWorld.dx;
          _rooms[rIdx].freeNotes[_draggingNoteIdx!].y += deltaWorld.dy;
        });
        return;
      }
    }

    // Dragging a vertex corner handle
    if (_draggingRoomId != null && _draggingVertexIndex != null) {
      final rIdx = _rooms.indexWhere((r) => r.id == _draggingRoomId);
      if (rIdx >= 0) {
        final room = _rooms[rIdx];
        final vIdx = _draggingVertexIndex!;
        final prevIdx = (vIdx - 1 + room.walls.length) % room.walls.length;
        var nextPos = Offset(room.walls[vIdx].x1, room.walls[vIdx].y1) + deltaWorld;
        final guides = <SnapGuide>[];

        if (_magneticSnap) {
          // Snap to other corners (within 0.28m)
          for (final other in _rooms) {
            for (int j = 0; j < other.walls.length; j++) {
              if (other.id == room.id && j == vIdx) continue;
              final oc = Offset(other.walls[j].x1, other.walls[j].y1);
              if ((oc - nextPos).distance < 0.28) {
                nextPos = oc;
                guides.add(SnapGuide(fromWorld: oc, toWorld: oc, snapPointWorld: oc));
                break;
              }
            }
          }
          // Distant X/Y alignment snap against ALL walls & corners across the entire plan!
          for (final other in _rooms) {
            for (int j = 0; j < other.walls.length; j++) {
              if (other.id == room.id && j == vIdx) continue;
              final ref = Offset(other.walls[j].x1, other.walls[j].y1);
              if ((nextPos.dx - ref.dx).abs() < 0.16) {
                nextPos = Offset(ref.dx, nextPos.dy);
                guides.add(SnapGuide(fromWorld: ref, toWorld: nextPos));
              }
              if ((nextPos.dy - ref.dy).abs() < 0.16) {
                nextPos = Offset(nextPos.dx, ref.dy);
                guides.add(SnapGuide(fromWorld: ref, toWorld: nextPos));
              }
            }
          }
        }

        setState(() {
          room.walls[vIdx].x1 = nextPos.dx;
          room.walls[vIdx].y1 = nextPos.dy;
          room.walls[prevIdx].x2 = nextPos.dx;
          room.walls[prevIdx].y2 = nextPos.dy;
          _snapGuides = guides;
        });
        return;
      }
    }

    // Dragging an entire room with magnetic snapping
    if (_draggingRoomId != null && _dragOrigWallCoords != null) {
      final rIdx = _rooms.indexWhere((r) => r.id == _draggingRoomId);
      if (rIdx >= 0) {
        final room = _rooms[rIdx];
        _dragAccumDelta += deltaWorld;
        var applied = _dragAccumDelta;
        final guides = <SnapGuide>[];

        if (_magneticSnap) {
          double bestCornerDist = 0.35;
          Offset? cornerSnapDelta;
          Offset? cornerSnapTarget;

          for (final ow in _dragOrigWallCoords!) {
            final c = Offset(ow.$1 + _dragAccumDelta.dx, ow.$2 + _dragAccumDelta.dy);
            for (final other in _rooms) {
              if (other.id == room.id) continue;
              for (final ew in other.walls) {
                final tc = Offset(ew.x1, ew.y1);
                final dist = (tc - c).distance;
                if (dist < bestCornerDist) {
                  bestCornerDist = dist;
                  cornerSnapDelta = tc - Offset(ow.$1, ow.$2);
                  cornerSnapTarget = tc;
                }
              }
            }
          }

          if (cornerSnapDelta != null && cornerSnapTarget != null) {
            applied = cornerSnapDelta;
            guides.add(SnapGuide(
              fromWorld: cornerSnapTarget,
              toWorld: cornerSnapTarget,
              snapPointWorld: cornerSnapTarget,
            ));
          } else {
            // Axis X / Y alignment snap to other rooms
            double? snapDx;
            double? snapDy;
            double bestX = 0.22;
            double bestY = 0.22;
            Offset? gx1, gx2, gy1, gy2;
            for (final ow in _dragOrigWallCoords!) {
              final cx = ow.$1 + _dragAccumDelta.dx;
              final cy = ow.$2 + _dragAccumDelta.dy;
              for (final other in _rooms) {
                if (other.id == room.id) continue;
                for (final ew in other.walls) {
                  if ((ew.x1 - cx).abs() < bestX) {
                    bestX = (ew.x1 - cx).abs();
                    snapDx = ew.x1 - ow.$1;
                    gx1 = Offset(ew.x1, ew.y1);
                    gx2 = Offset(ew.x1, cy);
                  }
                  if ((ew.y1 - cy).abs() < bestY) {
                    bestY = (ew.y1 - cy).abs();
                    snapDy = ew.y1 - ow.$2;
                    gy1 = Offset(ew.x1, ew.y1);
                    gy2 = Offset(cx, ew.y1);
                  }
                }
              }
            }
            if (snapDx != null && gx1 != null && gx2 != null) {
              applied = Offset(snapDx, applied.dy);
              guides.add(SnapGuide(fromWorld: gx1, toWorld: gx2));
            }
            if (snapDy != null && gy1 != null && gy2 != null) {
              applied = Offset(applied.dx, snapDy);
              guides.add(SnapGuide(fromWorld: gy1, toWorld: gy2));
            }
          }
        }

        setState(() {
          for (int i = 0; i < room.walls.length; i++) {
            final ow = _dragOrigWallCoords![i];
            room.walls[i].x1 = ow.$1 + applied.dx;
            room.walls[i].y1 = ow.$2 + applied.dy;
            room.walls[i].x2 = ow.$3 + applied.dx;
            room.walls[i].y2 = ow.$4 + applied.dy;
          }
          _snapGuides = guides;
        });
        return;
      }
    }

    // Default: pan canvas
    setState(() => _pan += d.delta);
  }

  Future<void> _handlePanEnd() async {
    if (_marqueeStartScreen != null && _marqueeCurrentScreen != null) {
      final rect =
          Rect.fromPoints(_marqueeStartScreen!, _marqueeCurrentScreen!);
      final pA = _screenToWorld(rect.topLeft, _lastCanvasSize);
      final pB = _screenToWorld(rect.bottomRight, _lastCanvasSize);
      final minX = math.min(pA.dx, pB.dx);
      final maxX = math.max(pA.dx, pB.dx);
      final minY = math.min(pA.dy, pB.dy);
      final maxY = math.max(pA.dy, pB.dy);
      final picked = <String>{};
      for (final r in _rooms) {
        for (final wl in r.walls) {
          if (wl.x1 >= minX &&
              wl.x1 <= maxX &&
              wl.y1 >= minY &&
              wl.y1 <= maxY) {
            picked.add(r.id);
            break;
          }
        }
      }
      setState(() {
        _selectedRoomIds
          ..clear()
          ..addAll(picked);
        _selectedRoomId = picked.isNotEmpty ? picked.first : null;
        _marqueeStartScreen = null;
        _marqueeCurrentScreen = null;
      });
      return;
    }

    final movedRoomId = _draggingRoomId;
    setState(() {
      _draggingOrigin = false;
      _draggingRoomId = null;
      _draggingVertexIndex = null;
      _draggingOpeningWallIdx = null;
      _draggingOpeningIdx = null;
      _draggingNoteIdx = null;
      _dragOrigWallCoords = null;
      _dragAccumDelta = Offset.zero;
      _snapGuides = [];
    });
    if (movedRoomId != null) {
      final idx = _rooms.indexWhere((r) => r.id == movedRoomId);
      if (idx >= 0) {
        await _saveRoom(_rooms[idx]);
      }
    }
  }

  Future<void> _rotateSelectedRoom(double angleDeg) async {
    final room = _selectedRoom;
    if (room == null || room.walls.isEmpty) return;
    double cx = 0, cy = 0;
    for (final w in room.walls) {
      cx += w.x1;
      cy += w.y1;
    }
    cx /= room.walls.length;
    cy /= room.walls.length;
    final rad = angleDeg * math.pi / 180.0;
    final cosA = math.cos(rad);
    final sinA = math.sin(rad);
    (double, double) rot(double x, double y) {
      final dx = x - cx;
      final dy = y - cy;
      return (cx + dx * cosA - dy * sinA, cy + dx * sinA + dy * cosA);
    }

    setState(() {
      for (final w in room.walls) {
        final p1 = rot(w.x1, w.y1);
        final p2 = rot(w.x2, w.y2);
        w.x1 = p1.$1;
        w.y1 = p1.$2;
        w.x2 = p2.$1;
        w.y2 = p2.$2;
      }
    });
    await _saveRoom(room);
  }

  double _distPointToSeg(Offset p, Offset a, Offset b) {
    final vx = b.dx - a.dx;
    final vy = b.dy - a.dy;
    final l2 = vx * vx + vy * vy;
    if (l2 < 1e-9) return (p - a).distance;
    final t =
        (((p.dx - a.dx) * vx + (p.dy - a.dy) * vy) / l2).clamp(0.0, 1.0);
    final proj = Offset(a.dx + t * vx, a.dy + t * vy);
    return (p - proj).distance;
  }





  Future<void> _showAddOpeningDialog(String kind, {int? editIndex}) async {
    final room = _selectedRoom;
    final idx = _selectedWallIndex;
    if (room == null || idx == null || idx >= room.walls.length) return;
    final wall = room.walls[idx];
    final existing = (editIndex != null && editIndex < wall.openings.length)
        ? wall.openings[editIndex]
        : null;
    final initWidth = existing?.widthM ??
        (kind == 'bay_window'
            ? 2.40
            : (kind == 'door_double' ? 1.60 : 0.90));
    final initLeft = existing?.offsetFromStartM ??
        math.max(0.0, (wall.lengthM - initWidth) / 2.0);
    final initRight = math.max(0.0, wall.lengthM - initLeft - initWidth);

    final labelCtrl = TextEditingController(
      text: existing?.label ??
          switch (kind) {
            'door_single' => 'Porte',
            'door_double' => 'Porte double',
            'door_sliding' => 'Porte coulissante',
            'window' => 'Fenêtre',
            'bay_window' => 'Baie vitrée',
            _ => 'Ouverture',
          },
    );
    final leftCtrl = TextEditingController(text: initLeft.toStringAsFixed(3));
    final rightCtrl = TextEditingController(text: initRight.toStringAsFixed(3));
    final wCtrl = TextEditingController(text: initWidth.toStringAsFixed(3));
    final hCtrl = TextEditingController(
        text: (existing?.heightM ?? (kind.startsWith('door') ? 2.04 : 1.20))
            .toStringAsFixed(2));
    final sillCtrl = TextEditingController(
        text: (existing?.sillHeightM ?? (kind == 'window' ? 0.90 : 0.00))
            .toStringAsFixed(2));
    final noteCtrl = TextEditingController(text: existing?.note ?? '');
    bool swingInward = existing?.swingInward ?? true;
    bool hingeLeft = existing?.hingeLeft ?? true;
    int paneCount = existing?.paneCount ?? (kind == 'window' ? 2 : 1);
    String openingType = existing?.openingType ??
        (kind == 'door_sliding' ? 'coulissante' : 'battante');

    _modalHandlesDisto = true;
    try {
      await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(existing != null
              ? 'Modifier : ${labelCtrl.text}'
              : 'Ajouter : ${labelCtrl.text}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: labelCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Libellé', isDense: true),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: leftCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Depuis angle gauche (m)',
                            isDense: true),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        onChanged: (v) {
                          final l = double.tryParse(v.replaceAll(',', '.'));
                          final w =
                              double.tryParse(wCtrl.text.replaceAll(',', '.')) ??
                                  initWidth;
                          if (l != null) {
                            rightCtrl.text = math
                                .max(0.0, wall.lengthM - l - w)
                                .toStringAsFixed(3);
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: rightCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Depuis angle droit (m)', isDense: true),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        onChanged: (v) {
                          final r = double.tryParse(v.replaceAll(',', '.'));
                          final w =
                              double.tryParse(wCtrl.text.replaceAll(',', '.')) ??
                                  initWidth;
                          if (r != null) {
                            leftCtrl.text = math
                                .max(0.0, wall.lengthM - r - w)
                                .toStringAsFixed(3);
                          }
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: wCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Largeur (m)', isDense: true),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: hCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Hauteur (m)', isDense: true),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: sillCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Allège (m)', isDense: true),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text('Nombre de vitres / vantaux',
                    style: Theme.of(ctx).textTheme.labelMedium),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final p in [1, 2, 3, 4])
                      ChoiceChip(
                        label: Text('$p'),
                        selected: paneCount == p,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setS(() => paneCount = p),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text('Type d\'ouverture',
                    style: Theme.of(ctx).textTheme.labelMedium),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final t in ['battante', 'coulissante', 'oscillo', 'fixe'])
                      ChoiceChip(
                        label: Text(t, style: const TextStyle(fontSize: 11)),
                        selected: openingType == t,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setS(() => openingType = t),
                      ),
                  ],
                ),
                if (openingType == 'battante' || openingType == 'oscillo') ...[
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Ouverture vers l\'intérieur'),
                    value: swingInward,
                    onChanged: (v) => setS(() => swingInward = v),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Charnière à gauche'),
                    value: hingeLeft,
                    onChanged: (v) => setS(() => hingeLeft = v),
                  ),
                ],
                const SizedBox(height: 6),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Note / Remarque (PDF)', isDense: true),
                ),
              ],
            ),
          ),
          actions: [
            if (editIndex != null)
              TextButton(
                onPressed: () async {
                  wall.openings.removeAt(editIndex);
                  _selectedOpeningIndex = null;
                  Navigator.pop(ctx);
                  await _saveRoom(room);
                },
                child: const Text('Supprimer',
                    style: TextStyle(color: Colors.redAccent)),
              ),
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Annuler')),
            FilledButton(
              onPressed: () async {
                final model = SmartRoomOpeningModel(
                  id: existing?.id ??
                      'OP_${DateTime.now().millisecondsSinceEpoch}',
                  kind: kind,
                  label: labelCtrl.text.trim(),
                  offsetFromStartM:
                      double.tryParse(leftCtrl.text.replaceAll(',', '.')) ??
                          initLeft,
                  widthM:
                      double.tryParse(wCtrl.text.replaceAll(',', '.')) ??
                          initWidth,
                  heightM:
                      double.tryParse(hCtrl.text.replaceAll(',', '.')) ?? 2.04,
                  sillHeightM:
                      double.tryParse(sillCtrl.text.replaceAll(',', '.')) ?? 0,
                  swingInward: swingInward,
                  hingeLeft: hingeLeft,
                  paneCount: paneCount,
                  openingType: openingType,
                  note: noteCtrl.text.trim(),
                );
                if (editIndex != null) {
                  wall.openings[editIndex] = model;
                } else {
                  wall.openings.add(model);
                }
                Navigator.pop(ctx);
                await _saveRoom(room);
              },
              child: const Text('Valider'),
            ),
          ],
        ),
      ),
    );
    } finally {
      _modalHandlesDisto = false;
    }
  }





  Future<void> _showImportFromSurveyDialog() async {
    final target = widget.controller.activeSurvey;
    if (target == null) return;
    final others = widget.controller.surveys
        .where((s) => s.id != target.id)
        .toList();
    if (others.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Aucun autre relevé dans ce projet à importer.')),
      );
      return;
    }
    var src = others.first;
    final dxCtrl = TextEditingController(text: '0.0');
    final dyCtrl = TextEditingController(text: '0.0');
    final rotCtrl = TextEditingController(text: '0.0');
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Importer une partie d\'un autre plan'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                initialValue: src.id.toInt(),
                decoration: const InputDecoration(labelText: 'Plan source'),
                items: others
                    .map((s) => DropdownMenuItem(
                        value: s.id.toInt(), child: Text(s.name)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) {
                    setS(
                        () => src = others.firstWhere((e) => e.id.toInt() == v));
                  }
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: dxCtrl,
                      decoration: const InputDecoration(labelText: 'dX (m)'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: dyCtrl,
                      decoration: const InputDecoration(labelText: 'dY (m)'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: rotCtrl,
                      decoration: const InputDecoration(labelText: 'Rot (°)'),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Annuler')),
            FilledButton(
              onPressed: () async {
                final count = await rust_api.importSurveyPointsSubset(
                  sourceSurveyId: src.id,
                  targetSurveyId: target.id,
                  observationIds: Int64List(0),
                  translateX:
                      double.tryParse(dxCtrl.text.replaceAll(',', '.')) ?? 0.0,
                  translateY:
                      double.tryParse(dyCtrl.text.replaceAll(',', '.')) ?? 0.0,
                  rotationDeg:
                      double.tryParse(rotCtrl.text.replaceAll(',', '.')) ?? 0.0,
                );
                await widget.controller.openSurvey(target);
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('$count points importés.')),
                  );
                }
              },
              child: const Text('Importer'),
            ),
          ],
        ),
      ),
    );
  }


  void _showMetricsBottomSheet() {
    final settings = SettingsService.instance;
    final room = _selectedRoom;
    final metrics = room != null ? _metrics[room.id] : null;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  room != null ? 'Métrés — ${room.name}' : 'Métrés & Pièces',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (room != null && metrics != null) ...[
                  Text('Surface sol : ${settings.formatArea(metrics.floorAreaM2)}',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  Text('Loi Carrez (> 1.80m) : ${settings.formatArea(metrics.carrezAreaM2)}'),
                  Text('Périmètre : ${settings.formatLength(metrics.perimeterM)}'),
                  Text('Murs nets : ${settings.formatArea(metrics.netWallAreaM2)}'),
                  Text('Ouvertures : ${settings.formatArea(metrics.openingsAreaM2)}'),
                  Text('Volume : ${metrics.volumeM3.toStringAsFixed(2)} m³'),
                  if (room.closureErrorMm > 0)
                    Text('Écart fermeture : ${room.closureErrorMm.toStringAsFixed(1)} mm'),
                ] else
                  const Text('Sélectionnez une pièce sur le plan pour afficher ses métrés.'),
                if (_rooms.isNotEmpty) ...[
                  const Divider(height: 20),
                  Text('Pièces (${_rooms.length})',
                      style: Theme.of(ctx).textTheme.titleSmall),
                  for (final r in _rooms)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(r.name),
                      subtitle: Text('${r.walls.length} murs • H=${r.ceilingHeightM.toStringAsFixed(2)}m'),
                      trailing: r.id == _selectedRoomId
                          ? const Icon(Icons.check_circle, color: Colors.cyan)
                          : null,
                      onTap: () {
                        setState(() {
                          _selectedRoomId = r.id;
                          _selectedWallIndex = null;
                        });
                        Navigator.pop(ctx);
                      },
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final room = _selectedRoom;
    final settings = SettingsService.instance;
    final (guidedWalls, guidedErrMm) = _computeGuidedPreview();

    return Focus(
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Column(
      children: [
        // Compact Top Bar: Mode + 2D/3D + Layers + On-Demand Metrics (Opaque!)
        Material(
          elevation: 2,
          color: Theme.of(context).colorScheme.surface,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: Text('Smart Room')),
                    ButtonSegment(value: true, label: Text('Plan Simple')),
                  ],
                  selected: {_isPlanSimpleMode},
                  onSelectionChanged: (s) {
                    setState(() {
                      _isPlanSimpleMode = s.first;
                      _planTool = PlanSimpleTool.select;
                      _isSketching = false;
                    });
                    if (s.first) {
                      widget.hardware.startBaseMode().catchError((_) {});
                    } else {
                      widget.hardware.startSmartRoomMode().catchError((_) {});
                    }
                  },
                ),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: Text('2D')),
                    ButtonSegment(value: true, label: Text('3D')),
                  ],
                  selected: {_is3DView},
                  onSelectionChanged: (s) =>
                      setState(() => _is3DView = s.first),
                ),
                FilledButton.tonalIcon(
                  onPressed: _showMetricsBottomSheet,
                  icon: const Icon(Icons.analytics_outlined, size: 16),
                  label: const Text('Métrés'),
                ),
                OutlinedButton.icon(
                  onPressed: _showImportFromSurveyDialog,
                  icon: const Icon(Icons.merge_type, size: 15),
                  label: const Text('Importer'),
                ),
                FilterChip(
                  label: const Text('P2P', style: TextStyle(fontSize: 11)),
                  selected: _showP2P,
                  visualDensity: VisualDensity.compact,
                  onSelected: (v) => setState(() => _showP2P = v),
                ),
              ],
            ),
          ),
        ),

        // Clean Touch Tool Bar (Opaque, zero bleed-through!)
        Material(
          elevation: 2,
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<PlanSimpleTool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                        value: PlanSimpleTool.select, label: Text('Sélect.')),
                    ButtonSegment(
                        value: PlanSimpleTool.drawWall, label: Text('Mur')),
                    ButtonSegment(
                        value: PlanSimpleTool.diagonal, label: Text('Diag.')),
                    ButtonSegment(
                        value: PlanSimpleTool.freeNote, label: Text('Note')),
                    ButtonSegment(
                        value: PlanSimpleTool.eraser, label: Text('Gomme')),
                  ],
                  selected: {_planTool},
                  onSelectionChanged: (s) => setState(() {
                    _planTool = s.first;
                    _isSketching = _planTool == PlanSimpleTool.drawWall;
                    if (_isSketching) {
                      _isPlanSimpleMode = true;
                    } else {
                      _sketchVertices.clear();
                    }
                    _diagFirstRoomId = null;
                    _diagFirstCornerIdx = null;
                  }),
                ),
                if (_planTool != PlanSimpleTool.select)
                  ActionChip(
                    avatar: const Icon(Icons.close, size: 15),
                    label: const Text('Quitter outil'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() {
                      _planTool = PlanSimpleTool.select;
                      _isSketching = false;
                      _sketchVertices.clear();
                      _diagFirstRoomId = null;
                      _diagFirstCornerIdx = null;
                    }),
                  ),
                FilterChip(
                  label: const Text('Aimant', style: TextStyle(fontSize: 11)),
                  avatar: const Icon(Icons.attractions, size: 14),
                  selected: _magneticSnap,
                  visualDensity: VisualDensity.compact,
                  onSelected: (v) => setState(() => _magneticSnap = v),
                ),
                if (room != null) ...[
                  IconButton(
                    tooltip: 'Pivoter pièce -90°',
                    onPressed: () => _rotateSelectedRoom(90),
                    icon: const Icon(Icons.rotate_left, size: 18),
                  ),
                  IconButton(
                    tooltip: 'Pivoter pièce +90°',
                    onPressed: () => _rotateSelectedRoom(-90),
                    icon: const Icon(Icons.rotate_right, size: 18),
                  ),
                ],
                IconButton(
                  tooltip: 'Zoom +',
                  onPressed: () => setState(
                      () => _scale = (_scale * 1.2).clamp(15.0, 250.0)),
                  icon: const Icon(Icons.zoom_in, size: 18),
                ),
                IconButton(
                  tooltip: 'Zoom -',
                  onPressed: () => setState(
                      () => _scale = (_scale / 1.2).clamp(15.0, 250.0)),
                  icon: const Icon(Icons.zoom_out, size: 18),
                ),
                IconButton(
                  tooltip: 'Centrer le plan',
                  onPressed: () => setState(() {
                    _pan = Offset.zero;
                    _scale = 50.0;
                  }),
                  icon: const Icon(Icons.center_focus_strong, size: 18),
                ),
              ],
            ),
          ),
        ),

        // Selected Wall Quick Bar (direct access + 1-tap Lock/Unlock padlock!)
        if (room != null &&
            _selectedWallIndex != null &&
            _selectedWallIndex! < room.walls.length)
          Material(
            elevation: 2,
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Mur ${room.walls[_selectedWallIndex!].id} (${settings.formatLength(room.walls[_selectedWallIndex!].lengthM)})',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                  IconButton.filledTonal(
                    tooltip: room.walls[_selectedWallIndex!].isLocked
                        ? 'Déverrouiller ce mur'
                        : 'Verrouiller ce mur',
                    icon: Icon(
                      room.walls[_selectedWallIndex!].isLocked
                          ? Icons.lock
                          : Icons.lock_open,
                      size: 16,
                      color: room.walls[_selectedWallIndex!].isLocked
                          ? Colors.amber.shade800
                          : Colors.green.shade700,
                    ),
                    onPressed: () async {
                      setState(() {
                        room.walls[_selectedWallIndex!].isLocked =
                            !room.walls[_selectedWallIndex!].isLocked;
                      });
                      await _saveRoom(room);
                    },
                  ),
                  FilledButton.icon(
                    onPressed: () =>
                        _openWallElevationSheet(room, _selectedWallIndex!),
                    icon: const Icon(Icons.view_in_ar, size: 15),
                    label: const Text('Vue Mur'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      setState(() => _waitingDistoForWall = true);
                      try {
                        await widget.hardware.triggerSingleMeasurement();
                      } catch (_) {}
                    },
                    icon: const Icon(Icons.radar, size: 15),
                    label: Text(_waitingDistoForWall ? 'Visez...' : 'DISTO → Mur'),
                  ),
                  ActionChip(
                    label: const Text('+ Porte'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _showAddOpeningDialog('door_single'),
                  ),
                  ActionChip(
                    label: const Text('+ Fenêtre'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _showAddOpeningDialog('window'),
                  ),
                  ActionChip(
                    label: const Text('+ Ouverture'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _showAddOpeningDialog('opening'),
                  ),
                  IconButton(
                    tooltip: 'Désélectionner',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() {
                      _selectedWallIndex = null;
                      _selectedOpeningIndex = null;
                    }),
                  ),
                ],
              ),
            ),
          ),

        // 100% Full-Screen Interactive Floorplan Canvas (ClipRect prevents bleeding over toolbars!)
        Expanded(
          child: ClipRect(
            child: LayoutBuilder(
              builder: (ctx, box) => Listener(
              onPointerSignal: _onPointerSignal,
              child: MouseRegion(
                onHover: (ev) {
                  if (!_is3DView && _isPlanSimpleMode && _isSketching) {
                    setState(() => _hoverSketchWorld =
                        _screenToWorld(ev.localPosition, box.biggest));
                  }
                },
                child: GestureDetector(
                  onTapUp: _is3DView
                      ? null
                      : (d) => _handleCanvasTap(d.localPosition, box.biggest),
                  onPanStart: (d) =>
                      _handlePanStart(d.localPosition, box.biggest),
                  onPanUpdate: _handlePanUpdate,
                  onPanEnd: (_) => _handlePanEnd(),
                  child: Container(
                    color: dark ? const Color(0xFF0B131E) : Colors.grey.shade100,
                    child: _is3DView
                        ? CustomPaint(
                            size: Size.infinite,
                            painter: SmartRoom3DPainter(
                              rooms: _rooms,
                              selectedRoomId: _selectedRoomId,
                              yawRad: _orbitYaw,
                              pitchRad: _orbitPitch,
                              zoom: _zoom3D,
                              dark: dark,
                            ),
                          )
                        : CustomPaint(
                            size: Size.infinite,
                            painter: SmartRoomPainter(
                              rooms: _rooms,
                              metricsByRoom: _metrics,
                              guidedPreviewWalls: guidedWalls,
                              guidedClosureErrMm: guidedErrMm,
                              nextPreviewHeadingDeg: !_isPlanSimpleMode
                                  ? _computeNextPreviewHeading()
                                  : null,
                              guidedOrigin:
                                  !_isPlanSimpleMode ? _guidedOrigin : null,
                              activeSketchVertices: _sketchVertices,
                              hoverSketchWorld: _hoverSketchWorld,
                              snapGuides: _snapGuides,
                              p2pOverlayPoints: widget.controller.points,
                              showP2PLayer: _showP2P,
                              showSmartRoomLayer: _showSmartRoom,
                              showPlanSimpleLayer: _showPlanSimple,
                              selectedRoomId: _selectedRoomId,
                              selectedRoomIds: _selectedRoomIds,
                              selectedWallIndex: _selectedWallIndex,
                              selectedOpeningIndex: _selectedOpeningIndex,
                              marqueeScreenRect: (_marqueeStartScreen != null &&
                                      _marqueeCurrentScreen != null)
                                  ? Rect.fromPoints(_marqueeStartScreen!,
                                      _marqueeCurrentScreen!)
                                  : null,
                              scale: _scale,
                              pan: _pan,
                              dark: dark,
                            ),
                          ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),

        // Bottom Thumb Action Bar (Opaque!)
        Material(
          elevation: 2,
          color: Theme.of(context).colorScheme.surface,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () async {
                        try {
                          await widget.hardware.triggerSingleMeasurement();
                        } catch (_) {}
                      },
                      icon: const Icon(Icons.radar, size: 18),
                      label: Text(
                        _isPlanSimpleMode
                            ? 'MESURER (DISTO)'
                            : 'MESURER (${_liveDirectionBadge()})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  if (!_isPlanSimpleMode && _guidedEntries.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    IconButton.outlined(
                      tooltip: 'Annuler dernier mur',
                      onPressed: () => setState(() => _guidedEntries.removeLast()),
                      icon: const Icon(Icons.undo, size: 18),
                    ),
                  ],
                  if (!_isPlanSimpleMode && _guidedEntries.length >= 3) ...[
                    const SizedBox(width: 6),
                    FilledButton.tonal(
                      onPressed: _finalizeGuidedRoom,
                      child: const Text('Fermer pièce'),
                    ),
                  ],
                  if (_isPlanSimpleMode && _sketchVertices.length >= 3) ...[
                    const SizedBox(width: 6),
                    FilledButton.tonal(
                      onPressed: _finalizeSketchRoom,
                      child: const Text('Fermer tracé'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    ),
    );
  }
}
