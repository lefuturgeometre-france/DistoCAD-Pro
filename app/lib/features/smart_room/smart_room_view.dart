import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List, PlatformInt64Util;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/topo_api.dart' as rust_api;
import '../../src/rust/math/smart_room.dart';
import '../hardware/disto_hardware_service.dart';
import '../projects/topo_project_controller.dart';
import '../settings/settings_service.dart';
import 'smart_room_models.dart';
import 'smart_room_painter.dart';
import 'wall_elevation_sheet.dart';

enum PlanSimpleTool {
  select,
  moveRoom,
  drawWall,
  addRoom,
  diagonal,
  opening,
  note,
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
  bool _isSketching = false;
  PlanSimpleTool _planTool = PlanSimpleTool.drawWall;
  bool _magneticSnap = true;
  double _defaultWallThicknessM = 0.15;
  final List<Offset> _sketchVertices = [];
  Offset? _hoverSketchWorld;
  List<SnapGuide> _snapGuides = [];
  String? _draggingRoomId;
  int? _draggingVertexIndex;
  List<(double, double, double, double)>? _dragOrigWallCoords;
  Offset _dragAccumDelta = Offset.zero;

  double _pendingCeilingHeightM = 2.50;
  double? _lastGuidedHz;
  final List<_GuidedWallEntry> _guidedEntries = [];
  int? _remeasureGuidedIndex;
  final _hidInputCtrl = TextEditingController();
  final _hidFocusNode = FocusNode();

  bool _showP2P = true;
  bool _showSmartRoom = true;
  bool _showPlanSimple = true;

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
    double ox = 0.0, oy = 0.0;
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
    if ((90.0 - t.vDeg).abs() >= 60.0) return '⭡ Plafond détecté';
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
    if (!mounted || m.slopeDistM <= 0) return;

    // 1. Vertical ceiling shot detection (elevation >= 60° from horizontal)
    final isVertical = (90.0 - m.vDeg).abs() >= 60.0;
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

  Future<void> _rescaleSelectedWall(double newLengthM) async {
    final room = _selectedRoom;
    final idx = _selectedWallIndex;
    if (room == null || idx == null || idx >= room.walls.length) return;
    final resJson = await rust_api.rescaleSmartRoomWall(
      wallsJson: jsonEncode(room.walls.map((w) => w.toJson()).toList()),
      wallIndex: BigInt.from(idx),
      newLengthM: newLengthM,
    );
    final list = (jsonDecode(resJson) as List<dynamic>)
        .whereType<Map<String, dynamic>>()
        .map(SmartRoomWallModel.fromJson)
        .toList();
    room.walls = list;
    await _saveRoom(room);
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

  Future<void> _showAddRectRoomDialog() async {
    final survey = widget.controller.activeSurvey;
    if (survey == null) return;
    final nameCtrl = TextEditingController(text: 'Pièce ${_rooms.length + 1}');
    final wCtrl = TextEditingController(text: '4.00');
    final hCtrl = TextEditingController(text: '3.00');
    final tCtrl = TextEditingController(
        text: (_defaultWallThicknessM * 100).toStringAsFixed(0));
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ajouter une pièce rectangulaire'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Nom')),
            const SizedBox(height: 6),
            TextField(
                controller: wCtrl,
                decoration: const InputDecoration(labelText: 'Largeur (m)')),
            const SizedBox(height: 6),
            TextField(
                controller: hCtrl,
                decoration: const InputDecoration(labelText: 'Profondeur (m)')),
            const SizedBox(height: 6),
            TextField(
                controller: tCtrl,
                decoration:
                    const InputDecoration(labelText: 'Épaisseur mur (cm)')),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
            onPressed: () async {
              final w = double.tryParse(wCtrl.text.replaceAll(',', '.')) ?? 4.0;
              final h = double.tryParse(hCtrl.text.replaceAll(',', '.')) ?? 3.0;
              final tCm =
                  double.tryParse(tCtrl.text.replaceAll(',', '.')) ?? 15.0;
              final tM = (tCm / 100.0).clamp(0.05, 1.0);
              final ox = _rooms.length * 0.8;
              final oy = 0.0;
              final room = SmartRoomModel(
                id: 'PS_${DateTime.now().millisecondsSinceEpoch}',
                surveyId: survey.id.toInt(),
                name: nameCtrl.text.trim().isEmpty
                    ? 'Pièce ${_rooms.length + 1}'
                    : nameCtrl.text.trim(),
                layerType: 'plan_simple',
                ceilingHeightM: _pendingCeilingHeightM,
                walls: [
                  SmartRoomWallModel(
                      id: 'W1',
                      x1: ox,
                      y1: oy,
                      x2: ox + w,
                      y2: oy,
                      thicknessM: tM,
                      isMeasured: false),
                  SmartRoomWallModel(
                      id: 'W2',
                      x1: ox + w,
                      y1: oy,
                      x2: ox + w,
                      y2: oy + h,
                      thicknessM: tM,
                      isMeasured: false),
                  SmartRoomWallModel(
                      id: 'W3',
                      x1: ox + w,
                      y1: oy + h,
                      x2: ox,
                      y2: oy + h,
                      thicknessM: tM,
                      isMeasured: false),
                  SmartRoomWallModel(
                      id: 'W4',
                      x1: ox,
                      y1: oy + h,
                      x2: ox,
                      y2: oy,
                      thicknessM: tM,
                      isMeasured: false),
                ],
              );
              setState(() {
                _rooms.add(room);
                _selectedRoomId = room.id;
                _selectedWallIndex = 0;
                _planTool = PlanSimpleTool.moveRoom;
                _isSketching = false;
              });
              await _saveRoom(room);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Créer'),
          ),
        ],
      ),
    );
  }

  Offset _screenToWorld(Offset localPos, Size size) {
    return Offset(
      (localPos.dx - size.width / 2 - _pan.dx) / _scale,
      -(localPos.dy - size.height / 2 - _pan.dy) / _scale,
    );
  }

  void _openWallElevationSheet(SmartRoomModel room, int wallIdx) {
    if (wallIdx < 0 || wallIdx >= room.walls.length) return;
    showModalBottomSheet(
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
          await _rescaleSelectedWall(newLen);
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
  }

  Future<void> _promptTouchDiagonal(
      SmartRoomModel room, int c1, int c2) async {
    final p1 = Offset(room.walls[c1].x1, room.walls[c1].y1);
    final p2 = Offset(room.walls[c2].x1, room.walls[c2].y1);
    final theo = (p2 - p1).distance;
    final lenCtrl = TextEditingController(text: theo.toStringAsFixed(3));
    StreamSubscription<RawDistoMeasurement>? dSub;
    dSub = widget.hardware.measurementStream.listen((m) {
      if (m.slopeDistM > 0) {
        lenCtrl.text = m.slopeDistM.toStringAsFixed(3);
      }
    });
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Diagonale C${c1 + 1} ↔ C${c2 + 1}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Longueur théorique du plan : ${theo.toStringAsFixed(3)} m\nDéclenchez le DISTO ou saisissez la mesure :',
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
              room.diagonals.add(SmartRoomDiagonalModel(
                id: 'D${room.diagonals.length + 1}',
                fromCorner: c1,
                toCorner: c2,
                measuredLengthM: meas,
                theoreticalLengthM: theo,
                errorMm: (meas - theo) * 1000.0,
              ));
              await _saveRoom(room);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Ajouter'),
          ),
        ],
      ),
    );
    await dSub.cancel();
  }

  void _handleCanvasTap(Offset localPos, Size size) {
    final w = _screenToWorld(localPos, size);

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
        // Snap to existing room corners
        for (final r in _rooms) {
          for (final wl in r.walls) {
            final c = Offset(wl.x1, wl.y1);
            if ((c - w).distance < 0.35) {
              snapped = c;
              break;
            }
          }
        }
        // Snap to sketch vertices
        if (snapped == w) {
          for (final v in _sketchVertices) {
            if ((v - w).distance < 0.35) {
              snapped = v;
              break;
            }
          }
        }
        // Perpendicular / 45° snap from last vertex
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
      });
      final room = _rooms.firstWhere((r) => r.id == bestRoom);
      if (_planTool == PlanSimpleTool.opening) {
        _showAddOpeningDialog('door_single');
      } else if (_planTool == PlanSimpleTool.note || wasAlreadySelected) {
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

    // Also allow clicking inside a room polygon to select it
    for (final room in _rooms) {
      if (room.walls.length < 3) continue;
      if (_pointInRoom(w, room)) {
        setState(() {
          _selectedRoomId = room.id;
          _selectedWallIndex = null;
        });
        return;
      }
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
    _draggingRoomId = null;
    _draggingVertexIndex = null;
    _dragAccumDelta = Offset.zero;

    // 1. Check corner handle drag on selected room (in select mode)
    if (_planTool == PlanSimpleTool.select && _selectedRoom != null) {
      final r = _selectedRoom!;
      for (int i = 0; i < r.walls.length; i++) {
        final corner = Offset(r.walls[i].x1, r.walls[i].y1);
        if ((corner - w).distance < 0.35) {
          _draggingRoomId = r.id;
          _draggingVertexIndex = i;
          return;
        }
      }
    }

    // 2. Check room drag (always in moveRoom tool, or inside selected room in select mode)
    if (_planTool == PlanSimpleTool.moveRoom || _planTool == PlanSimpleTool.select) {
      for (final room in _rooms.reversed) {
        if (room.layerType == 'smart_room' && !_showSmartRoom) continue;
        if (room.layerType == 'plan_simple' && !_showPlanSimple) continue;
        if (room.walls.length < 3) continue;
        final canDrag = _planTool == PlanSimpleTool.moveRoom ||
            room.id == _selectedRoomId;
        if (canDrag && _pointInRoom(w, room)) {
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
    final deltaWorld = Offset(d.delta.dx / _scale, -d.delta.dy / _scale);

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
          // Snap orthogonal X/Y to adjacent vertices
          final adjA = Offset(room.walls[prevIdx].x1, room.walls[prevIdx].y1);
          final adjB = Offset(room.walls[vIdx].x2, room.walls[vIdx].y2);
          for (final adj in [adjA, adjB]) {
            if ((nextPos.dx - adj.dx).abs() < 0.12) {
              nextPos = Offset(adj.dx, nextPos.dy);
              guides.add(SnapGuide(fromWorld: adj, toWorld: nextPos));
            }
            if ((nextPos.dy - adj.dy).abs() < 0.12) {
              nextPos = Offset(nextPos.dx, adj.dy);
              guides.add(SnapGuide(fromWorld: adj, toWorld: nextPos));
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
    final movedRoomId = _draggingRoomId;
    setState(() {
      _draggingRoomId = null;
      _draggingVertexIndex = null;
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

  Future<void> _showAddOrEditGuidedWallDialog({int? editIndex}) async {
    final existing = editIndex != null ? _guidedEntries[editIndex] : null;
    final lenCtrl = TextEditingController(
        text: (existing?.lengthM ?? 4.0).toStringAsFixed(3));
    final angCtrl = TextEditingController(
      text: (existing?.angleDeg ?? (_guidedEntries.isEmpty ? 0.0 : 90.0))
          .toStringAsFixed(1),
    );
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(editIndex == null
            ? 'Ajouter un mur'
            : 'Modifier Mur ${editIndex + 1}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: lenCtrl,
              decoration: const InputDecoration(labelText: 'Longueur (m)'),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: angCtrl,
              decoration: const InputDecoration(
                labelText:
                    'Angle de rotation (+90° droite / -90° rentrant)',
              ),
              keyboardType: const TextInputType.numberWithOptions(
                  decimal: true, signed: true),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
            onPressed: () {
              final l =
                  double.tryParse(lenCtrl.text.replaceAll(',', '.')) ?? 0;
              final a =
                  double.tryParse(angCtrl.text.replaceAll(',', '.')) ?? 0;
              if (l > 0) {
                setState(() {
                  if (editIndex != null) {
                    _guidedEntries[editIndex].lengthM = l;
                    _guidedEntries[editIndex].angleDeg = a;
                  } else {
                    _guidedEntries
                        .add(_GuidedWallEntry(lengthM: l, angleDeg: a));
                  }
                });
              }
              Navigator.pop(ctx);
            },
            child: const Text('Valider'),
          ),
        ],
      ),
    );
  }

  Future<void> _showEditWallDialog(SmartRoomModel room, int idx) async {
    if (idx >= room.walls.length) return;
    final w = room.walls[idx];
    final lenCtrl = TextEditingController(text: w.lengthM.toStringAsFixed(3));
    final thickCtrl =
        TextEditingController(text: w.thicknessM.toStringAsFixed(2));
    final noteCtrl = TextEditingController(text: w.note);
    String wallType = w.wallType;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text('Éditer Mur W${idx + 1}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: lenCtrl,
                  decoration: const InputDecoration(labelText: 'Longueur (m)'),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: thickCtrl,
                  decoration: const InputDecoration(labelText: 'Épaisseur (m)'),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                ),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'porteur', label: Text('Porteur')),
                    ButtonSegment(value: 'cloison', label: Text('Cloison')),
                  ],
                  selected: {wallType},
                  onSelectionChanged: (s) => setS(() => wallType = s.first),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: noteCtrl,
                  maxLines: 2,
                  decoration:
                      const InputDecoration(labelText: 'Note sur le mur'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                Navigator.pop(ctx);
                final mx = (w.x1 + w.x2) / 2;
                final my = (w.y1 + w.y2) / 2;
                final w1 = SmartRoomWallModel(
                  id: '${w.id}a',
                  x1: w.x1,
                  y1: w.y1,
                  x2: mx,
                  y2: my,
                  thicknessM: w.thicknessM,
                  wallType: w.wallType,
                  note: w.note,
                  isMeasured: w.isMeasured,
                );
                final w2 = SmartRoomWallModel(
                  id: '${w.id}b',
                  x1: mx,
                  y1: my,
                  x2: w.x2,
                  y2: w.y2,
                  thicknessM: w.thicknessM,
                  wallType: w.wallType,
                  isMeasured: w.isMeasured,
                );
                room.walls.replaceRange(idx, idx + 1, [w1, w2]);
                await _saveRoom(room);
              },
              child: const Text('Scinder en 2'),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              onPressed: room.walls.length <= 3
                  ? null
                  : () async {
                      Navigator.pop(ctx);
                      room.walls.removeAt(idx);
                      _selectedWallIndex = null;
                      await _saveRoom(room);
                    },
              child: const Text('Supprimer'),
            ),
            FilledButton(
              onPressed: () async {
                w.thicknessM =
                    double.tryParse(thickCtrl.text.replaceAll(',', '.')) ??
                        w.thicknessM;
                w.wallType = wallType;
                w.note = noteCtrl.text.trim();
                final newL =
                    double.tryParse(lenCtrl.text.replaceAll(',', '.'));
                Navigator.pop(ctx);
                if (newL != null &&
                    newL > 0 &&
                    (newL - w.lengthM).abs() > 1e-4) {
                  await _rescaleSelectedWall(newL);
                } else {
                  await _saveRoom(room);
                }
              },
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showManualWallLengthDialog() async {
    final room = _selectedRoom;
    final idx = _selectedWallIndex;
    if (room == null || idx == null || idx >= room.walls.length) return;
    final ctrl = TextEditingController(
        text: room.walls[idx].lengthM.toStringAsFixed(3));
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Longueur Mur W${idx + 1}'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Longueur réelle (m)'),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
            onPressed: () async {
              final v = double.tryParse(ctrl.text.replaceAll(',', '.')) ?? 0;
              Navigator.pop(ctx);
              if (v > 0) await _rescaleSelectedWall(v);
            },
            child: const Text('Appliquer'),
          ),
        ],
      ),
    );
  }

  Future<void> _showAddOpeningDialog(String kind) async {
    final room = _selectedRoom;
    final idx = _selectedWallIndex;
    if (room == null || idx == null || idx >= room.walls.length) return;
    final wall = room.walls[idx];
    final labelCtrl = TextEditingController(
      text: switch (kind) {
        'door_single' => 'Porte simple',
        'door_double' => 'Porte double',
        'door_sliding' => 'Porte coulissante',
        'window' => 'Fenêtre',
        'bay_window' => 'Baie vitrée',
        _ => 'Prise / Remarque',
      },
    );
    final offCtrl =
        TextEditingController(text: (wall.lengthM * 0.3).toStringAsFixed(2));
    final wCtrl = TextEditingController(
        text: kind == 'bay_window'
            ? '2.40'
            : (kind == 'door_double'
                ? '1.60'
                : (kind == 'remark' ? '0.20' : '0.90')));
    final hCtrl = TextEditingController(
        text: kind.startsWith('door')
            ? '2.04'
            : (kind == 'remark' ? '0.00' : '1.20'));
    final sillCtrl =
        TextEditingController(text: kind == 'window' ? '0.90' : '0.00');
    bool swingInward = true;
    bool hingeLeft = true;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text('Ajouter : ${labelCtrl.text}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: labelCtrl,
                  decoration: const InputDecoration(labelText: 'Libellé'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: offCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Distance depuis l\'angle gauche (m)'),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: wCtrl,
                        decoration:
                            const InputDecoration(labelText: 'Largeur (m)'),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: hCtrl,
                        decoration:
                            const InputDecoration(labelText: 'Hauteur (m)'),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                      ),
                    ),
                  ],
                ),
                if (kind == 'window' || kind == 'bay_window') ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: sillCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Hauteur d\'allège (m)'),
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                  ),
                ],
                if (kind.startsWith('door')) ...[
                  SwitchListTile(
                    title: const Text('Ouverture vers l\'intérieur'),
                    value: swingInward,
                    onChanged: (v) => setS(() => swingInward = v),
                  ),
                  SwitchListTile(
                    title: const Text('Charnière à gauche'),
                    value: hingeLeft,
                    onChanged: (v) => setS(() => hingeLeft = v),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Annuler')),
            FilledButton(
              onPressed: () async {
                wall.openings.add(SmartRoomOpeningModel(
                  id: 'OP_${DateTime.now().millisecondsSinceEpoch}',
                  kind: kind,
                  label: labelCtrl.text.trim(),
                  offsetFromStartM:
                      double.tryParse(offCtrl.text.replaceAll(',', '.')) ??
                          0.5,
                  widthM:
                      double.tryParse(wCtrl.text.replaceAll(',', '.')) ?? 0.9,
                  heightM:
                      double.tryParse(hCtrl.text.replaceAll(',', '.')) ?? 2.04,
                  sillHeightM:
                      double.tryParse(sillCtrl.text.replaceAll(',', '.')) ?? 0,
                  swingInward: swingInward,
                  hingeLeft: hingeLeft,
                ));
                Navigator.pop(ctx);
                await _saveRoom(room);
              },
              child: const Text('Valider'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCeilingZoneDialog() async {
    final room = _selectedRoom;
    if (room == null) return;
    String zoneType = 'sloped';
    final labelCtrl = TextEditingController(text: 'Sous-pente');
    final wCtrl = TextEditingController(text: '4.0');
    final dCtrl = TextEditingController(text: '1.8');
    final hLowCtrl = TextEditingController(text: '0.90');
    final hHighCtrl = TextEditingController(text: '2.50');

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Faux plafond / Sous-pente'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'sloped', label: Text('Sous-pente')),
                    ButtonSegment(
                        value: 'false_ceiling', label: Text('Faux plafond')),
                  ],
                  selected: {zoneType},
                  onSelectionChanged: (s) => setS(() => zoneType = s.first),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: labelCtrl,
                  decoration: const InputDecoration(labelText: 'Nom zone'),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: wCtrl,
                        decoration:
                            const InputDecoration(labelText: 'Largeur (m)'),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: dCtrl,
                        decoration:
                            const InputDecoration(labelText: 'Profondeur (m)'),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: hLowCtrl,
                        decoration:
                            const InputDecoration(labelText: 'H. basse (m)'),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                      ),
                    ),
                    if (zoneType == 'sloped') ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: hHighCtrl,
                          decoration:
                              const InputDecoration(labelText: 'H. haute (m)'),
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Annuler')),
            FilledButton(
              onPressed: () async {
                room.ceilingZones.add(SmartRoomCeilingZoneModel(
                  id: 'Z_${DateTime.now().millisecondsSinceEpoch}',
                  label: labelCtrl.text.trim(),
                  zoneType: zoneType,
                  widthM:
                      double.tryParse(wCtrl.text.replaceAll(',', '.')) ?? 2.0,
                  depthM:
                      double.tryParse(dCtrl.text.replaceAll(',', '.')) ?? 1.5,
                  heightLowM:
                      double.tryParse(hLowCtrl.text.replaceAll(',', '.')) ??
                          1.0,
                  heightHighM:
                      double.tryParse(hHighCtrl.text.replaceAll(',', '.')) ??
                          2.5,
                ));
                Navigator.pop(ctx);
                await _saveRoom(room);
              },
              child: const Text('Ajouter'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAddDiagonalDialog() async {
    final room = _selectedRoom;
    if (room == null || room.walls.length < 3) return;
    int c1 = 0;
    int c2 = math.min(2, room.walls.length - 1);
    final lenCtrl = TextEditingController();
    double theoLen(int a, int b) {
      final wa = room.walls[a];
      final wb = room.walls[b];
      return math.sqrt((wb.x1 - wa.x1) * (wb.x1 - wa.x1) +
          (wb.y1 - wa.y1) * (wb.y1 - wa.y1));
    }

    lenCtrl.text = theoLen(c1, c2).toStringAsFixed(3);
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final theo = theoLen(c1, c2);
          final meas =
              double.tryParse(lenCtrl.text.replaceAll(',', '.')) ?? theo;
          final errMm = (meas - theo) * 1000.0;
          return AlertDialog(
            title: const Text('Ajouter une diagonale de contrôle'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: c1,
                        decoration:
                            const InputDecoration(labelText: 'Angle A'),
                        items: List.generate(
                          room.walls.length,
                          (i) => DropdownMenuItem(
                              value: i, child: Text('Angle ${i + 1}')),
                        ),
                        onChanged: (v) {
                          if (v != null) {
                            setS(() {
                              c1 = v;
                              lenCtrl.text = theoLen(c1, c2).toStringAsFixed(3);
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: c2,
                        decoration:
                            const InputDecoration(labelText: 'Angle B'),
                        items: List.generate(
                          room.walls.length,
                          (i) => DropdownMenuItem(
                              value: i, child: Text('Angle ${i + 1}')),
                        ),
                        onChanged: (v) {
                          if (v != null) {
                            setS(() {
                              c2 = v;
                              lenCtrl.text = theoLen(c1, c2).toStringAsFixed(3);
                            });
                          }
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: lenCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Diagonale mesurée (m)'),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setS(() {}),
                ),
                const SizedBox(height: 8),
                Text(
                  'Théorique : ${theo.toStringAsFixed(3)} m  |  Écart : ${errMm >= 0 ? "+" : ""}${errMm.toStringAsFixed(1)} mm',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    color: errMm.abs() <= 10.0 ? Colors.green : Colors.orange,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Annuler')),
              FilledButton(
                onPressed: c1 == c2
                    ? null
                    : () async {
                        final mLen = double.tryParse(
                                lenCtrl.text.replaceAll(',', '.')) ??
                            theo;
                        final tLen = theoLen(c1, c2);
                        room.diagonals.add(SmartRoomDiagonalModel(
                          id: 'D${room.diagonals.length + 1}',
                          fromCorner: c1,
                          toCorner: c2,
                          measuredLengthM: mLen,
                          theoreticalLengthM: tLen,
                          errorMm: (mLen - tLen) * 1000.0,
                        ));
                        Navigator.pop(ctx);
                        await _saveRoom(room);
                      },
                child: const Text('Enregistrer'),
              ),
            ],
          );
        },
      ),
    );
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

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final isMobile = MediaQuery.of(context).size.width < 820;
    final room = _selectedRoom;
    final metrics = room != null ? _metrics[room.id] : null;
    final settings = SettingsService.instance;
    final (guidedWalls, guidedErrMm) = _computeGuidedPreview();

    return Column(
      children: [
        Material(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Smart Room')),
                    ButtonSegment(value: true, label: Text('Plan Simple')),
                  ],
                  selected: {_isPlanSimpleMode},
                  onSelectionChanged: (s) {
                    setState(() {
                      _isPlanSimpleMode = s.first;
                      _isSketching = s.first;
                      if (!s.first) {
                        _planTool = PlanSimpleTool.select;
                      }
                    });
                    if (s.first) {
                      widget.hardware.startBaseMode().catchError((_) {});
                    } else {
                      widget.hardware.startSmartRoomMode().catchError((_) {});
                    }
                  },
                ),
                FilterChip(
                  label: const Text('P2P'),
                  selected: _showP2P,
                  onSelected: (v) => setState(() => _showP2P = v),
                ),
                FilterChip(
                  label: const Text('Smart Room'),
                  selected: _showSmartRoom,
                  onSelected: (v) => setState(() => _showSmartRoom = v),
                ),
                FilterChip(
                  label: const Text('Plan Simple'),
                  selected: _showPlanSimple,
                  onSelected: (v) => setState(() => _showPlanSimple = v),
                ),
                OutlinedButton.icon(
                  onPressed: _showImportFromSurveyDialog,
                  icon: const Icon(Icons.merge_type, size: 16),
                  label: const Text('Importer d\'un autre plan'),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: Row(
            children: [
              Expanded(
                flex: 6,
                child: Column(
                  children: [
                    if (_isPlanSimpleMode)
                      Material(
                        color: Theme.of(context).colorScheme.surfaceContainer,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              SegmentedButton<PlanSimpleTool>(
                                showSelectedIcon: false,
                                segments: const [
                                  ButtonSegment(
                                      value: PlanSimpleTool.select,
                                      label: Text('Sélect.')),
                                  ButtonSegment(
                                      value: PlanSimpleTool.moveRoom,
                                      label: Text('Déplacer')),
                                  ButtonSegment(
                                      value: PlanSimpleTool.drawWall,
                                      label: Text('Tracer Mur')),
                                  ButtonSegment(
                                      value: PlanSimpleTool.addRoom,
                                      label: Text('+ Pièce')),
                                  ButtonSegment(
                                      value: PlanSimpleTool.diagonal,
                                      label: Text('Diag.')),
                                  ButtonSegment(
                                      value: PlanSimpleTool.opening,
                                      label: Text('Porte/Fen.')),
                                  ButtonSegment(
                                      value: PlanSimpleTool.note,
                                      label: Text('Cote/Note')),
                                  ButtonSegment(
                                      value: PlanSimpleTool.eraser,
                                      label: Text('Gomme')),
                                ],
                                selected: {_planTool},
                                onSelectionChanged: (s) => setState(() {
                                  _planTool = s.first;
                                  _isSketching = _planTool ==
                                          PlanSimpleTool.drawWall ||
                                      _planTool == PlanSimpleTool.addRoom;
                                  if (_planTool == PlanSimpleTool.addRoom) {
                                    _sketchVertices.clear();
                                  }
                                }),
                              ),
                              FilterChip(
                                label: const Text('Aimant'),
                                avatar: const Icon(Icons.attractions, size: 15),
                                selected: _magneticSnap,
                                onSelected: (v) =>
                                    setState(() => _magneticSnap = v),
                              ),
                              DropdownButton<double>(
                                value: _defaultWallThicknessM,
                                isDense: true,
                                underline: const SizedBox.shrink(),
                                items: const [
                                  DropdownMenuItem(
                                      value: 0.10, child: Text('Mur 10 cm')),
                                  DropdownMenuItem(
                                      value: 0.15, child: Text('Mur 15 cm')),
                                  DropdownMenuItem(
                                      value: 0.20, child: Text('Mur 20 cm')),
                                  DropdownMenuItem(
                                      value: 0.30, child: Text('Mur 30 cm')),
                                ],
                                onChanged: (v) async {
                                  if (v == null) return;
                                  setState(() => _defaultWallThicknessM = v);
                                  if (room != null &&
                                      _selectedWallIndex != null &&
                                      _selectedWallIndex! < room.walls.length) {
                                    room.walls[_selectedWallIndex!].thicknessM =
                                        v;
                                    await _saveRoom(room);
                                  }
                                },
                              ),
                              FilledButton.tonalIcon(
                                onPressed: _showAddRectRoomDialog,
                                icon: const Icon(Icons.add_box_outlined,
                                    size: 16),
                                label: const Text('+ Pièce rect.'),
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
                                  icon:
                                      const Icon(Icons.rotate_right, size: 18),
                                ),
                              ],
                              OutlinedButton.icon(
                                onPressed: () => setState(() {
                                  _pan = Offset.zero;
                                  _scale = 50.0;
                                }),
                                icon: const Icon(Icons.center_focus_strong,
                                    size: 15),
                                label: const Text('Centrer'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (room != null &&
                        _selectedWallIndex != null &&
                        _selectedWallIndex! < room.walls.length)
                      Material(
                        color: Theme.of(context).colorScheme.secondaryContainer,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Mur W${_selectedWallIndex! + 1} (${settings.formatLength(room.walls[_selectedWallIndex!].lengthM)})',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 12),
                              ),
                              FilledButton.icon(
                                onPressed: () => _openWallElevationSheet(
                                    room, _selectedWallIndex!),
                                icon: const Icon(Icons.view_in_ar, size: 15),
                                label: const Text('Vue Mur (Face A/B)'),
                              ),
                              FilledButton.tonalIcon(
                                onPressed: () async {
                                  setState(() => _waitingDistoForWall = true);
                                  try {
                                    await widget.hardware
                                        .triggerSingleMeasurement();
                                  } catch (_) {}
                                },
                                icon: const Icon(Icons.radar, size: 15),
                                label: const Text('Mesurer au DISTO'),
                              ),
                              OutlinedButton(
                                onPressed: _showManualWallLengthDialog,
                                child: const Text('Saisir longueur'),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => _showEditWallDialog(
                                    room, _selectedWallIndex!),
                                icon: const Icon(Icons.edit, size: 15),
                                label: const Text('Éditer mur'),
                              ),
                              SizedBox(
                                width: 150,
                                child: TextField(
                                  controller: _hidInputCtrl,
                                  focusNode: _hidFocusNode,
                                  autofocus: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Clavier X4 (HID)',
                                    hintText: 'Ex: 4.250 + Entrée',
                                    isDense: true,
                                  ),
                                  onSubmitted: (val) async {
                                    final d = double.tryParse(
                                        val.trim().replaceAll(',', '.'));
                                    _hidInputCtrl.clear();
                                    _hidFocusNode.requestFocus();
                                    if (d != null && d > 0) {
                                      await _rescaleSelectedWall(d);
                                    }
                                  },
                                ),
                              ),
                              ActionChip(
                                label: const Text('+ Porte'),
                                onPressed: () =>
                                    _showAddOpeningDialog('door_single'),
                              ),
                              ActionChip(
                                label: const Text('+ Fenêtre'),
                                onPressed: () =>
                                    _showAddOpeningDialog('window'),
                              ),
                              ActionChip(
                                label: const Text('+ Remarque'),
                                onPressed: () =>
                                    _showAddOpeningDialog('remark'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (ctx, box) => MouseRegion(
                          onHover: (ev) {
                            if (_isPlanSimpleMode && _isSketching) {
                              setState(() => _hoverSketchWorld =
                                  _screenToWorld(ev.localPosition, box.biggest));
                            }
                          },
                          child: GestureDetector(
                            onTapUp: (d) =>
                                _handleCanvasTap(d.localPosition, box.biggest),
                            onPanStart: (d) =>
                                _handlePanStart(d.localPosition, box.biggest),
                            onPanUpdate: _handlePanUpdate,
                            onPanEnd: (_) => _handlePanEnd(),
                            child: Container(
                              color: dark
                                  ? const Color(0xFF0B131E)
                                  : Colors.grey.shade100,
                              child: CustomPaint(
                                size: Size.infinite,
                                painter: SmartRoomPainter(
                                  rooms: _rooms,
                                  metricsByRoom: _metrics,
                                  guidedPreviewWalls: guidedWalls,
                                  guidedClosureErrMm: guidedErrMm,
                                  nextPreviewHeadingDeg: !_isPlanSimpleMode
                                      ? _computeNextPreviewHeading()
                                      : null,
                                  activeSketchVertices: _sketchVertices,
                                  hoverSketchWorld: _hoverSketchWorld,
                                  snapGuides: _snapGuides,
                                  p2pOverlayPoints: widget.controller.points,
                                  showP2PLayer: _showP2P,
                                  showSmartRoomLayer: _showSmartRoom,
                                  showPlanSimpleLayer: _showPlanSimple,
                                  selectedRoomId: _selectedRoomId,
                                  selectedWallIndex: _selectedWallIndex,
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
                  ],
                ),
              ),
              if (!isMobile) const VerticalDivider(width: 1),
              if (!isMobile)
                SizedBox(
                  width: 330,
                  child: ListView(
                  padding: const EdgeInsets.all(10),
                  children: [
                    if (!_isPlanSimpleMode) ...[
                      Text('Smart Room — Détection auto (DISTO)',
                          style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 4),
                      Chip(
                        avatar: const Icon(Icons.explore, size: 16),
                        label: Text(
                          _liveDirectionBadge(),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Plafond : ${_pendingCeilingHeightM.toStringAsFixed(2)} m  •  Hz : ${widget.hardware.latestTelemetry.hzDeg.toStringAsFixed(1)}°  •  V : ${widget.hardware.latestTelemetry.vDeg.toStringAsFixed(1)}°',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          FilledButton.icon(
                            onPressed: () async {
                              try {
                                await widget.hardware
                                    .triggerSingleMeasurement();
                              } catch (_) {}
                            },
                            icon: const Icon(Icons.radar, size: 16),
                            label: const Text('Mesurer mur'),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: () => _showAddOrEditGuidedWallDialog(),
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Saisir mur'),
                          ),
                          FilledButton(
                            onPressed: _guidedEntries.length >= 3
                                ? _finalizeGuidedRoom
                                : null,
                            child: const Text('Fermer la pièce'),
                          ),
                        ],
                      ),
                      const Divider(height: 16),
                      Text(
                        'Détail des mesures (${_guidedEntries.length} murs)',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      if (_guidedEntries.isEmpty)
                        const Text(
                          'Mesurez les murs dans l\'ordre pour construire la pièce.',
                          style: TextStyle(fontSize: 12),
                        )
                      else
                        ...List.generate(_guidedEntries.length, (i) {
                          final e = _guidedEntries[i];
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              'Mur ${i + 1} : ${settings.formatLength(e.lengthM)} (${e.angleDeg.toStringAsFixed(1)}°)',
                              style: const TextStyle(
                                  fontFamily: 'monospace', fontSize: 12),
                            ),
                            trailing: Wrap(
                              spacing: 0,
                              children: [
                                IconButton(
                                  tooltip: 'Re-mesurer au DISTO',
                                  icon: const Icon(Icons.radar, size: 16),
                                  onPressed: () async {
                                    setState(() => _remeasureGuidedIndex = i);
                                    try {
                                      await widget.hardware
                                          .triggerSingleMeasurement();
                                    } catch (_) {}
                                  },
                                ),
                                IconButton(
                                  tooltip: 'Inverser angle (±90°)',
                                  icon: const Icon(Icons.swap_horiz, size: 16),
                                  onPressed: () => setState(
                                      () => e.angleDeg = -e.angleDeg),
                                ),
                                IconButton(
                                  tooltip: 'Modifier',
                                  icon: const Icon(Icons.edit, size: 16),
                                  onPressed: () =>
                                      _showAddOrEditGuidedWallDialog(
                                          editIndex: i),
                                ),
                                IconButton(
                                  tooltip: 'Supprimer',
                                  icon: const Icon(Icons.delete_outline,
                                      size: 16),
                                  onPressed: () => setState(
                                      () => _guidedEntries.removeAt(i)),
                                ),
                              ],
                            ),
                          );
                        }),
                    ] else ...[
                      Text('Croquis Plan Simple',
                          style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 6),
                      Text(
                        _isSketching
                            ? 'Touchez le plan pour placer les angles (${_sketchVertices.length} pts).'
                            : 'Touchez un mur sur le plan pour le mesurer ou ajouter des ouvertures.',
                        style: const TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        children: [
                          FilledButton.icon(
                            onPressed: _sketchVertices.length >= 3
                                ? _finalizeSketchRoom
                                : null,
                            icon: const Icon(Icons.check, size: 16),
                            label: const Text('Fermer croquis'),
                          ),
                          OutlinedButton(
                            onPressed: () => setState(() {
                              _sketchVertices.clear();
                              _isSketching = true;
                            }),
                            child: const Text('Nouveau tracé'),
                          ),
                        ],
                      ),
                    ],
                    const Divider(height: 16),
                    Row(
                      children: [
                        IconButton(
                          tooltip: 'Zoom +',
                          onPressed: () => setState(
                              () => _scale = (_scale * 1.2).clamp(15, 250)),
                          icon: const Icon(Icons.zoom_in),
                        ),
                        IconButton(
                          tooltip: 'Zoom -',
                          onPressed: () => setState(
                              () => _scale = (_scale / 1.2).clamp(15, 250)),
                          icon: const Icon(Icons.zoom_out),
                        ),
                      ],
                    ),
                    if (room != null) ...[
                      const Divider(),
                      Text('Pièce enregistrée : ${room.name}',
                          style: Theme.of(context).textTheme.titleSmall),
                      if (room.closureErrorMm > 0)
                        Text(
                          'Écart de fermeture : ${room.closureErrorMm.toStringAsFixed(1)} mm',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: room.closureErrorMm <= 15
                                ? Colors.green
                                : Colors.orange,
                          ),
                        ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _showCeilingZoneDialog,
                            icon: const Icon(Icons.roofing, size: 16),
                            label: const Text('Faux plafond / Sous-pente'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _showAddDiagonalDialog,
                            icon: const Icon(Icons.linear_scale, size: 16),
                            label: const Text('+ Diagonale'),
                          ),
                        ],
                      ),
                      if (room.diagonals.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        const Text('Diagonales de contrôle',
                            style: TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 12)),
                        ...List.generate(room.diagonals.length, (i) {
                          final d = room.diagonals[i];
                          final sign = d.errorMm >= 0 ? '+' : '';
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              '${d.id} (A${d.fromCorner + 1}↔A${d.toCorner + 1}): ${settings.formatLength(d.measuredLengthM)}',
                              style: const TextStyle(
                                  fontFamily: 'monospace', fontSize: 11.5),
                            ),
                            subtitle: Text(
                              'Théo: ${settings.formatLength(d.theoreticalLengthM)} | Écart: $sign${d.errorMm.toStringAsFixed(1)} mm',
                              style: TextStyle(
                                fontSize: 11,
                                color: d.errorMm.abs() <= 10.0
                                    ? Colors.green
                                    : Colors.orange,
                              ),
                            ),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline, size: 16),
                              onPressed: () async {
                                room.diagonals.removeAt(i);
                                await _saveRoom(room);
                              },
                            ),
                          );
                        }),
                      ],
                      if (metrics != null) ...[
                        const SizedBox(height: 10),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Métrés temps réel',
                                    style:
                                        TextStyle(fontWeight: FontWeight.bold)),
                                const SizedBox(height: 4),
                                Text(
                                    'Surface sol : ${settings.formatArea(metrics.floorAreaM2)}'),
                                Text(
                                    'Loi Carrez (>1.80m) : ${settings.formatArea(metrics.carrezAreaM2)}'),
                                Text(
                                    'Périmètre : ${settings.formatLength(metrics.perimeterM)}'),
                                Text(
                                    'Murs nets : ${settings.formatArea(metrics.netWallAreaM2)}'),
                                Text(
                                    'Ouvertures : ${settings.formatArea(metrics.openingsAreaM2)}'),
                                Text(
                                    'Volume : ${metrics.volumeM3.toStringAsFixed(2)} m³'),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        if (isMobile)
          Material(
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: SafeArea(
              top: false,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
                              ? 'MESURER'
                              : 'MESURER (${_liveDirectionBadge()})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (!_isPlanSimpleMode && _guidedEntries.length >= 3) ...[
                      FilledButton.tonal(
                        onPressed: _finalizeGuidedRoom,
                        child: const Text('Fermer'),
                      ),
                      const SizedBox(width: 8),
                    ],
                    if (room != null && _selectedWallIndex != null)
                      IconButton.filledTonal(
                        tooltip: 'Vue Mur (Face A/B)',
                        onPressed: () =>
                            _openWallElevationSheet(room, _selectedWallIndex!),
                        icon: const Icon(Icons.view_in_ar, size: 20),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
