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
  final List<Offset> _sketchVertices = [];

  // Smart Room guided shots: (lengthM, azimuthDeg)
  final List<(double, double)> _guidedShots = [];
  bool _orthogonalize = true;

  // Layer mixing visibility
  bool _showP2P = true;
  bool _showSmartRoom = true;
  bool _showPlanSimple = true;

  String? _selectedRoomId;
  int? _selectedWallIndex;

  double _scale = 50.0; // px per meter
  Offset _pan = Offset.zero;

  StreamSubscription<RawDistoMeasurement>? _measSub;
  bool _waitingDistoForWall = false;

  @override
  void initState() {
    super.initState();
    _loadRooms();
    _measSub = widget.hardware.measurementStream.listen(_onDistoShot);
    widget.hardware.startSmartRoomMode().catchError((_) {});
  }

  @override
  void dispose() {
    _measSub?.cancel();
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

  Future<void> _onDistoShot(RawDistoMeasurement m) async {
    if (!mounted || m.slopeDistM <= 0) return;
    final dh = m.slopeDistM * math.sin(m.vDeg * math.pi / 180.0);
    if (_waitingDistoForWall &&
        _selectedRoom != null &&
        _selectedWallIndex != null) {
      _waitingDistoForWall = false;
      await _rescaleSelectedWall(dh > 0.01 ? dh : m.slopeDistM);
      return;
    }
    if (!_isPlanSimpleMode) {
      setState(() {
        _guidedShots.add((dh > 0.01 ? dh : m.slopeDistM, m.hzDeg));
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
    if (survey == null || _guidedShots.length < 3) return;
    double ox = 0.0, oy = 0.0;
    if (_selectedRoom != null &&
        _selectedWallIndex != null &&
        _selectedWallIndex! < _selectedRoom!.walls.length) {
      // Snap new room adjacent to selected wall with default 0.15m offset
      final w = _selectedRoom!.walls[_selectedWallIndex!];
      final len = w.lengthM;
      if (len > 1e-4) {
        final nx = -(w.y2 - w.y1) / len;
        final ny = (w.x2 - w.x1) / len;
        ox = w.x1 + nx * (w.thicknessM + 0.02);
        oy = w.y1 + ny * (w.thicknessM + 0.02);
      }
    }
    final resJson = await rust_api.buildSmartRoomFromShots(
      shotsJson: jsonEncode(_guidedShots.map((s) => [s.$1, s.$2]).toList()),
      originX: ox,
      originY: oy,
      orthogonalize: _orthogonalize,
    );
    final decoded = jsonDecode(resJson) as Map<String, dynamic>;
    final walls = (decoded['walls'] as List<dynamic>)
        .whereType<Map<String, dynamic>>()
        .map(SmartRoomWallModel.fromJson)
        .toList();
    final errMm = (decoded['closure_error_mm'] as num?)?.toDouble() ?? 0.0;
    final room = SmartRoomModel(
      id: 'SR_${DateTime.now().millisecondsSinceEpoch}',
      surveyId: survey.id.toInt(),
      name: 'Pièce ${_rooms.length + 1}',
      layerType: 'smart_room',
      ceilingHeightM: 2.50,
      walls: walls,
      closureErrorMm: errMm,
    );
    _rooms.add(room);
    _selectedRoomId = room.id;
    _selectedWallIndex = 0;
    _guidedShots.clear();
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

  void _handleCanvasTap(Offset localPos, Size size) {
    final w = _screenToWorld(localPos, size);
    if (_isPlanSimpleMode && _isSketching) {
      Offset snapped = w;
      // Magnetic snap to existing vertices (0.35m)
      for (final v in _sketchVertices) {
        if ((v - w).distance < 0.35) {
          snapped = v;
          break;
        }
      }
      // Snap angle 45°/90° from previous vertex
      if (_sketchVertices.isNotEmpty && snapped == w) {
        final prev = _sketchVertices.last;
        final dx = w.dx - prev.dx;
        final dy = w.dy - prev.dy;
        final len = math.sqrt(dx * dx + dy * dy);
        if (len > 0.1) {
          final a = snapAngle45Deg(dx, dy);
          snapped = Offset(prev.dx + len * math.cos(a), prev.dy + len * math.sin(a));
        }
      }
      setState(() => _sketchVertices.add(snapped));
      return;
    }

    // Hit-test nearest wall across visible rooms
    double bestDist = 0.45;
    String? bestRoom;
    int? bestWall;
    for (final room in _rooms) {
      for (int i = 0; i < room.walls.length; i++) {
        final wall = room.walls[i];
        final d = _distPointToSeg(w, Offset(wall.x1, wall.y1), Offset(wall.x2, wall.y2));
        if (d < bestDist) {
          bestDist = d;
          bestRoom = room.id;
          bestWall = i;
        }
      }
    }
    if (bestRoom != null) {
      setState(() {
        _selectedRoomId = bestRoom;
        _selectedWallIndex = bestWall;
      });
    }
  }

  double _distPointToSeg(Offset p, Offset a, Offset b) {
    final vx = b.dx - a.dx;
    final vy = b.dy - a.dy;
    final l2 = vx * vx + vy * vy;
    if (l2 < 1e-9) return (p - a).distance;
    final t = (((p.dx - a.dx) * vx + (p.dy - a.dy) * vy) / l2).clamp(0.0, 1.0);
    final proj = Offset(a.dx + t * vx, a.dy + t * vy);
    return (p - proj).distance;
  }

  Future<void> _showAddShotDialog() async {
    final lenCtrl = TextEditingController(text: '4.00');
    final azCtrl = TextEditingController(
        text: '${(_guidedShots.length * 90) % 360}');
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ajouter un mur mesuré'),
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
              controller: azCtrl,
              decoration: const InputDecoration(labelText: 'Direction / Azimut (°)'),
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(
            onPressed: () {
              final l = double.tryParse(lenCtrl.text.replaceAll(',', '.')) ?? 0;
              final a = double.tryParse(azCtrl.text.replaceAll(',', '.')) ?? 0;
              if (l > 0) {
                setState(() => _guidedShots.add((l, a)));
              }
              Navigator.pop(ctx);
            },
            child: const Text('Ajouter'),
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
    final offCtrl = TextEditingController(
        text: (wall.lengthM * 0.3).toStringAsFixed(2));
    final wCtrl = TextEditingController(
        text: kind == 'bay_window'
            ? '2.40'
            : (kind == 'door_double'
                ? '1.60'
                : (kind == 'remark' ? '0.20' : '0.90')));
    final hCtrl = TextEditingController(
        text: kind.startsWith('door') ? '2.04' : (kind == 'remark' ? '0.00' : '1.20'));
    final sillCtrl = TextEditingController(
        text: kind == 'window' ? '0.90' : '0.00');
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
                      double.tryParse(offCtrl.text.replaceAll(',', '.')) ?? 0.5,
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
                      double.tryParse(hLowCtrl.text.replaceAll(',', '.')) ?? 1.0,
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
                    setS(() => src = others.firstWhere((e) => e.id.toInt() == v));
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
    final room = _selectedRoom;
    final metrics = room != null ? _metrics[room.id] : null;
    final settings = SettingsService.instance;

    return Column(
      children: [
        // Top toolbar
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
              // Interactive Canvas
              Expanded(
                flex: 6,
                child: LayoutBuilder(
                  builder: (ctx, box) => GestureDetector(
                    onTapUp: (d) =>
                        _handleCanvasTap(d.localPosition, box.biggest),
                    onPanUpdate: (d) => setState(() => _pan += d.delta),
                    child: Container(
                      color: dark ? const Color(0xFF0B131E) : Colors.grey.shade100,
                      child: CustomPaint(
                        size: Size.infinite,
                        painter: SmartRoomPainter(
                          rooms: _rooms,
                          metricsByRoom: _metrics,
                          activeSketchVertices: _sketchVertices,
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
              const VerticalDivider(width: 1),
              // Side controls
              SizedBox(
                width: 310,
                child: ListView(
                  padding: const EdgeInsets.all(10),
                  children: [
                    if (!_isPlanSimpleMode) ...[
                      Text('Mesure guidée Smart Room',
                          style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 6),
                      Text(
                        'Murs saisis : ${_guidedShots.length}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      SwitchListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Redresser à 90° (Orthogonal)'),
                        value: _orthogonalize,
                        onChanged: (v) => setState(() => _orthogonalize = v),
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _showAddShotDialog,
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Ajouter mur'),
                          ),
                          FilledButton.icon(
                            onPressed: _guidedShots.length >= 3
                                ? _finalizeGuidedRoom
                                : null,
                            icon: const Icon(Icons.check, size: 16),
                            label: const Text('Fermer pièce'),
                          ),
                        ],
                      ),
                    ] else ...[
                      Text('Croquis Plan Simple',
                          style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 6),
                      Text(
                        _isSketching
                            ? 'Touchez le plan pour placer les angles (${_sketchVertices.length} pts).'
                            : 'Sélectionnez un mur pour affecter une mesure DISTO.',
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
                            onPressed: () =>
                                setState(() => _sketchVertices.clear()),
                            child: const Text('Effacer'),
                          ),
                        ],
                      ),
                    ],
                    const Divider(height: 18),
                    Row(
                      children: [
                        IconButton(
                          tooltip: 'Zoom +',
                          onPressed: () =>
                              setState(() => _scale = (_scale * 1.2).clamp(15, 250)),
                          icon: const Icon(Icons.zoom_in),
                        ),
                        IconButton(
                          tooltip: 'Zoom -',
                          onPressed: () =>
                              setState(() => _scale = (_scale / 1.2).clamp(15, 250)),
                          icon: const Icon(Icons.zoom_out),
                        ),
                      ],
                    ),
                    if (room != null) ...[
                      const Divider(),
                      Text('Pièce : ${room.name}',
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
                      if (_selectedWallIndex != null &&
                          _selectedWallIndex! < room.walls.length) ...[
                        Text(
                          'Mur W${_selectedWallIndex! + 1} (${settings.formatLength(room.walls[_selectedWallIndex!].lengthM)})',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        FilledButton.tonalIcon(
                          onPressed: () async {
                            setState(() => _waitingDistoForWall = true);
                            try {
                              await widget.hardware.triggerSingleMeasurement();
                            } catch (_) {}
                          },
                          icon: const Icon(Icons.radar, size: 16),
                          label: const Text('Affecter mesure DISTO au mur'),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ActionChip(
                              avatar: const Icon(Icons.door_front_door, size: 15),
                              label: const Text('Porte'),
                              onPressed: () =>
                                  _showAddOpeningDialog('door_single'),
                            ),
                            ActionChip(
                              avatar: const Icon(Icons.window, size: 15),
                              label: const Text('Fenêtre'),
                              onPressed: () => _showAddOpeningDialog('window'),
                            ),
                            ActionChip(
                              avatar: const Icon(Icons.push_pin, size: 15),
                              label: const Text('Remarque'),
                              onPressed: () => _showAddOpeningDialog('remark'),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _showCeilingZoneDialog,
                        icon: const Icon(Icons.roofing, size: 16),
                        label: const Text('Faux plafond / Sous-pente'),
                      ),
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
      ],
    );
  }
}
