import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show PointerScrollEvent, PointerSignalEvent, kSecondaryMouseButton;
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
  bool isCeiling;
  _GuidedWallEntry({
    required this.lengthM,
    required this.angleDeg,
    this.isCeiling = false,
  });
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
  bool _smartRoomCaptureMode = true;
  String _smartWalkDir = 'auto'; // 'auto' | 'cw' | 'ccw'
  int _viewMode = 0; // 0 = 2D, 1 = 3D, 2 = 2D/3D
  bool get _is3DView => _viewMode == 1;
  bool get _isSplit2D3D => _viewMode == 2;
  double _orbitYaw = 0.65;
  double _orbitPitch = 0.52;
  double _zoom3D = 42.0;
  bool _isSketching = false;
  bool _modalHandlesDisto = false;
  PlanSimpleTool _planTool = PlanSimpleTool.select;
  bool _magneticSnap = true;
  double get _defaultWallThicknessM =>
      SettingsService.instance.defaultWallThicknessCm / 100.0;
  final List<Offset> _sketchVertices = [];
  Offset? _hoverSketchWorld;
  List<SnapGuide> _snapGuides = [];
  Offset _guidedOrigin = Offset.zero;
  double _guidedInitialHeadingDeg = 90.0;
  bool _draggingOrigin = false;
  bool _draggingOriginHeading = false;
  double _scaleStart2D = 50.0;
  double _scaleStart3D = 42.0;
  double _lastScaleRotation = 0.0;
  bool _twoFingerRotating = false;
  String? _twoFingerRotateRoomId;
  bool _rightMouseRotating = false;
  Offset? _rightMouseLastPos;
  String? _rightMouseRotateRoomId;
  bool _rightMouseRotateHeading = false;
  String? _liveRotateBadgeText;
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
        _smartRoomCaptureMode = false;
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

  List<(String title, String subtitle, List<SmartRoomWallModel> walls, double errMm)>
      _buildRoomVariants() {
    final ox = _guidedOrigin.dx;
    final oy = _guidedOrigin.dy;
    final variants =
        <(String, String, List<SmartRoomWallModel>, double)>[];

    List<SmartRoomWallModel> buildFromEntries(
        List<_GuidedWallEntry> entries, bool closeLoop) {
      final out = <SmartRoomWallModel>[];
      double cx = ox, cy = oy;
      double headingDeg = _guidedInitialHeadingDeg;
      for (int i = 0; i < entries.length; i++) {
        if (i > 0) headingDeg += entries[i].angleDeg;
        final rad = headingDeg * math.pi / 180.0;
        final nx = cx + entries[i].lengthM * math.sin(rad);
        final ny = cy + entries[i].lengthM * math.cos(rad);
        out.add(SmartRoomWallModel(
          id: 'W${i + 1}',
          x1: cx,
          y1: cy,
          x2: nx,
          y2: ny,
          thicknessM: _defaultWallThicknessM,
          heightStartM: _pendingCeilingHeightM,
          heightEndM: _pendingCeilingHeightM,
          isMeasured: true,
          isLocked: true,
        ));
        cx = nx;
        cy = ny;
      }
      if (closeLoop && out.length >= 3) {
        out.last.x2 = ox;
        out.last.y2 = oy;
      }
      return out;
    }

    double errOf(List<_GuidedWallEntry> entries) {
      double cx = ox, cy = oy;
      double headingDeg = _guidedInitialHeadingDeg;
      for (int i = 0; i < entries.length; i++) {
        if (i > 0) headingDeg += entries[i].angleDeg;
        final rad = headingDeg * math.pi / 180.0;
        cx += entries[i].lengthM * math.sin(rad);
        cy += entries[i].lengthM * math.cos(rad);
      }
      return math.sqrt((cx - ox) * (cx - ox) + (cy - oy) * (cy - oy)) * 1000.0;
    }

    final wallEntries = _guidedEntries.where((e) => !e.isCeiling).toList();
    final ceilingEntries = _guidedEntries.where((e) => e.isCeiling).toList();
    final ceilingH = ceilingEntries.isNotEmpty
        ? ceilingEntries.last.lengthM
        : _pendingCeilingHeightM;

    if (wallEntries.length == 2) {
      final l1 = wallEntries[0].lengthM;
      final l2 = wallEntries[1].lengthM;
      final sign = wallEntries[1].angleDeg < 0 ? -1.0 : 1.0;
      List<SmartRoomWallModel> makeRect(double s) {
        final e = [
          _GuidedWallEntry(lengthM: l1, angleDeg: 0.0),
          _GuidedWallEntry(lengthM: l2, angleDeg: 90.0 * s),
          _GuidedWallEntry(lengthM: l1, angleDeg: 90.0 * s),
          _GuidedWallEntry(lengthM: l2, angleDeg: 90.0 * s),
        ];
        return buildFromEntries(e, true)
            .map((w) => w
              ..heightStartM = ceilingH
              ..heightEndM = ceilingH)
            .toList();
      }

      variants.add((
        'Rectangle (${sign > 0 ? "Horaire" : "Anti-horaire"})',
        '4 murs calculés à partir de 2 mesures (${l1.toStringAsFixed(2)} × ${l2.toStringAsFixed(2)} m)',
        makeRect(sign),
        0.0,
      ));
      variants.add((
        'Rectangle inversé (${sign > 0 ? "Anti-horaire" : "Horaire"})',
        'Sens opposé (${l1.toStringAsFixed(2)} × ${l2.toStringAsFixed(2)} m)',
        makeRect(-sign),
        0.0,
      ));
    } else if (wallEntries.length >= 3) {
      double snap90(double a) {
        if (a >= 40 && a <= 140) return 90.0;
        if (a <= -40 && a >= -140) return -90.0;
        if (a.abs() > 140) return 180.0;
        return 0.0;
      }

      final ortho = wallEntries
          .asMap()
          .entries
          .map((e) => _GuidedWallEntry(
                lengthM: e.value.lengthM,
                angleDeg: e.key == 0 ? 0.0 : snap90(e.value.angleDeg),
              ))
          .toList();
      variants.add((
        'Variante 1 — Orthogonalisée (90°)',
        'Angles droits détectés et fermeture automatique',
        buildFromEntries(ortho, true),
        errOf(ortho),
      ));

      final inverted = ortho
          .asMap()
          .entries
          .map((e) => _GuidedWallEntry(
                lengthM: e.value.lengthM,
                angleDeg: e.key == 0 ? 0.0 : -e.value.angleDeg,
              ))
          .toList();
      variants.add((
        'Variante 2 — Sens inversé',
        'Symétrie (virages gauche ↔ droite inversés)',
        buildFromEntries(inverted, true),
        errOf(inverted),
      ));

      variants.add((
        'Variante 3 — Angles bruts DISTO',
        'Angles exacts mesurés sans redressement à 90°',
        buildFromEntries(wallEntries, true),
        errOf(wallEntries),
      ));
    }
    return variants;
  }

  Future<void> _commitSmartRoomVariant(
      List<SmartRoomWallModel> walls, double errMm) async {
    final survey = widget.controller.activeSurvey;
    if (survey == null || walls.length < 3) return;
    final room = SmartRoomModel(
      id: 'SR_${DateTime.now().millisecondsSinceEpoch}',
      surveyId: survey.id.toInt(),
      name: 'Pièce ${_rooms.length + 1}',
      layerType: 'smart_room',
      ceilingHeightM: _pendingCeilingHeightM,
      walls: walls,
      closureErrorMm: errMm,
    );
    setState(() {
      _rooms.add(room);
      _selectedRoomId = room.id;
      _selectedWallIndex = 0;
      _smartRoomCaptureMode = false;
    });
    await _saveRoom(room);
  }

  Future<void> _showRoomVariantsSheet() async {
    final variants = _buildRoomVariants();
    if (variants.isEmpty) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Choisir le tracé de la pièce (${variants.length} propositions)',
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: variants.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final (title, sub, walls, errMm) = variants[i];
                    final tmpRoom = SmartRoomModel(
                      id: 'V$i',
                      surveyId: 0,
                      name: title,
                      walls: walls,
                    );
                    return Card(
                      child: InkWell(
                        onTap: () async {
                          Navigator.pop(ctx);
                          await _commitSmartRoomVariant(walls, errMm);
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 88,
                                height: 72,
                                child: CustomPaint(
                                  painter: _VariantMiniPainter(
                                    room: tmpRoom,
                                    dark: Theme.of(ctx).brightness ==
                                        Brightness.dark,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(title,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold)),
                                    Text(sub,
                                        style: const TextStyle(fontSize: 11.5)),
                                    Text(
                                      '${walls.length} murs • Écart: ${errMm.toStringAsFixed(0)} mm',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: errMm <= 50
                                            ? Colors.green
                                            : Colors.orange,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(Icons.check_circle_outline),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSmartRoomCaptureScreen(BuildContext context) {
    final settings = SettingsService.instance;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.vertical_align_top, size: 18),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Hauteur sous plafond : ${_pendingCeilingHeightM.toStringAsFixed(2)} m',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    TextButton(
                      onPressed: () async {
                        final ctrl = TextEditingController(
                            text: _pendingCeilingHeightM.toStringAsFixed(2));
                        await showDialog(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Hauteur sous plafond (m)'),
                            content: TextField(
                              controller: ctrl,
                              autofocus: true,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                            ),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(ctx),
                                  child: const Text('Annuler')),
                              FilledButton(
                                onPressed: () {
                                  final v = double.tryParse(
                                      ctrl.text.replaceAll(',', '.'));
                                  if (v != null && v > 0.5) {
                                    setState(
                                        () => _pendingCeilingHeightM = v);
                                  }
                                  Navigator.pop(ctx);
                                },
                                child: const Text('OK'),
                              ),
                            ],
                          ),
                        );
                      },
                      child: const Text('Modifier'),
                    ),
                  ],
                ),
                const Text(
                  'Visez le plafond à tout moment avec le DISTO pour la mesurer automatiquement.',
                  style: TextStyle(fontSize: 11.5),
                ),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'auto', label: Text('Auto (DISTO)')),
                    ButtonSegment(value: 'cw', label: Text('Horaire ↱')),
                    ButtonSegment(value: 'ccw', label: Text('Anti-hor. ↰')),
                  ],
                  selected: {_smartWalkDir},
                  onSelectionChanged: (s) =>
                      setState(() => _smartWalkDir = s.first),
                ),
                const SizedBox(height: 6),
                Text(
                  'Prochaine visée : ${_liveDirectionBadge()}  •  Hz=${widget.hardware.latestTelemetry.hzDeg.toStringAsFixed(1)}°  V=${widget.hardware.latestTelemetry.vDeg.toStringAsFixed(1)}°',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                'Mesures capturées (${_guidedEntries.length}) — min. 2 pour dessiner',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            if (_rooms.isNotEmpty)
              TextButton.icon(
                onPressed: () =>
                    setState(() => _smartRoomCaptureMode = false),
                icon: const Icon(Icons.map_outlined, size: 16),
                label: const Text('Voir le plan'),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (_guidedEntries.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Prenez vos mesures mur par mur dans le sens horaire ou anti-horaire avec le DISTO (2 mesures minimum suffisent).\n\nLe logiciel liste chaque mesure et le sens détecté avant de calculer les variantes de la pièce.',
                textAlign: TextAlign.center,
              ),
            ),
          )
        else
          for (int i = 0; i < _guidedEntries.length; i++)
            Card(
              color: _remeasureGuidedIndex == i
                  ? Theme.of(context).colorScheme.primaryContainer
                  : null,
              child: ListTile(
                leading: CircleAvatar(
                  radius: 15,
                  child: Text('${i + 1}', style: const TextStyle(fontSize: 12)),
                ),
                title: Text(
                  settings.formatLength(_guidedEntries[i].lengthM),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      _guidedEntries[i].isCeiling
                          ? '⭡ Hauteur plafond'
                          : _turnLabel(i, _guidedEntries[i].angleDeg),
                      style: const TextStyle(fontSize: 11),
                    ),
                    onPressed: () => setState(() {
                      final cur = _guidedEntries[i];
                      if (cur.isCeiling) {
                        cur.isCeiling = false;
                        cur.angleDeg = 90.0;
                      } else if ((cur.angleDeg.abs() - 180.0).abs() < 15.0) {
                        cur.isCeiling = true;
                        _pendingCeilingHeightM = cur.lengthM;
                      } else {
                        cur.angleDeg = _cycleTurnAngle(cur.angleDeg);
                      }
                    }),
                  ),
                ),
                trailing: Wrap(
                  spacing: 0,
                  children: [
                    IconButton(
                      tooltip: 'Re-mesurer au DISTO',
                      icon: const Icon(Icons.radar, size: 18),
                      onPressed: () async {
                        setState(() => _remeasureGuidedIndex = i);
                        try {
                          await widget.hardware.triggerSingleMeasurement();
                        } catch (_) {}
                      },
                    ),
                    IconButton(
                      tooltip: 'Monter',
                      icon: const Icon(Icons.arrow_upward, size: 18),
                      onPressed: i == 0
                          ? null
                          : () => setState(() {
                                final item = _guidedEntries.removeAt(i);
                                _guidedEntries.insert(i - 1, item);
                              }),
                    ),
                    IconButton(
                      tooltip: 'Descendre',
                      icon: const Icon(Icons.arrow_downward, size: 18),
                      onPressed: i == _guidedEntries.length - 1
                          ? null
                          : () => setState(() {
                                final item = _guidedEntries.removeAt(i);
                                _guidedEntries.insert(i + 1, item);
                              }),
                    ),
                    IconButton(
                      tooltip: 'Supprimer',
                      icon: const Icon(Icons.delete_outline,
                          size: 18, color: Colors.redAccent),
                      onPressed: () =>
                          setState(() => _guidedEntries.removeAt(i)),
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }

  (List<SmartRoomWallModel>, double) _computeGuidedPreview() {
    if (_guidedEntries.isEmpty) return (const [], 0.0);
    final double ox = _guidedOrigin.dx, oy = _guidedOrigin.dy;
    final walls = <SmartRoomWallModel>[];
    double cx = ox, cy = oy;
    double headingDeg = _guidedInitialHeadingDeg;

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
    double headingDeg = _guidedInitialHeadingDeg;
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
    if (_smartWalkDir == 'cw') return 90.0;
    if (_smartWalkDir == 'ccw') return -90.0;
    if (widget.hardware.status.dst360Attached) return deltaHzDeg;
    if (deltaHzDeg >= 40.0 && deltaHzDeg <= 140.0) return 90.0;
    if (deltaHzDeg <= -40.0 && deltaHzDeg >= -140.0) return -90.0;
    if (deltaHzDeg.abs() > 140.0) return 180.0;
    return 0.0;
  }

  String _turnLabel(int index, double angleDeg) {
    if (index == 0) return 'Départ';
    if ((angleDeg - 90.0).abs() < 15.0) return '↱ Droite (+90°)';
    if ((angleDeg + 90.0).abs() < 15.0) return '↰ Gauche (-90°)';
    if (angleDeg.abs() < 15.0) return '↑ Tout droit (0°)';
    if ((angleDeg.abs() - 180.0).abs() < 15.0) return '↺ Inversé (180°)';
    return '${angleDeg >= 0 ? "+" : ""}${angleDeg.toStringAsFixed(0)}°';
  }

  double _cycleTurnAngle(double current) {
    if ((current - 90.0).abs() < 15.0) return -90.0;
    if ((current + 90.0).abs() < 15.0) return 0.0;
    if (current.abs() < 15.0) return 180.0;
    return 90.0;
  }

  String _liveDirectionBadge() {
    final t = widget.hardware.latestTelemetry;
    if ((90.0 - t.vDeg).abs() >= 40.0) return '⭡ Plafond détecté';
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
    setState(() {
      _pendingCeilingHeightM = heightM;
      if (_selectedRoom != null) {
        _selectedRoom!.ceilingHeightM = heightM;
      }
    });
    if (_selectedRoom != null) {
      await _saveRoom(_selectedRoom!);
    }
  }

  Future<void> _onDistoShot(RawDistoMeasurement m) async {
    if (!mounted || m.slopeDistM <= 0 || _modalHandlesDisto) return;

    // 1. Vertical ceiling shot detection (elevation >= 40° from horizontal)
    final isVertical = (90.0 - m.vDeg).abs() >= 40.0;
    if (isVertical) {
      if (!_isPlanSimpleMode) {
        setState(() {
          _smartRoomCaptureMode = true;
          _pendingCeilingHeightM = m.slopeDistM;
          if (_remeasureGuidedIndex != null &&
              _remeasureGuidedIndex! < _guidedEntries.length) {
            _guidedEntries[_remeasureGuidedIndex!].lengthM = m.slopeDistM;
            _guidedEntries[_remeasureGuidedIndex!].isCeiling = true;
            _remeasureGuidedIndex = null;
          } else {
            _guidedEntries.add(_GuidedWallEntry(
              lengthM: m.slopeDistM,
              angleDeg: 0.0,
              isCeiling: true,
            ));
          }
        });
      }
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
        _smartRoomCaptureMode = true;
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
    _modalHandlesDisto = true;
    final sub = widget.hardware.measurementStream.listen((m) {
      if (m.slopeDistM > 0) {
        final token = '${m.slopeDistM.toStringAsFixed(3)} m';
        final cur = ctrl.text.trim();
        ctrl.text = cur.isEmpty ? token : '$cur $token';
      }
    });
    try {
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Ajouter une note libre sur le plan'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Texte (ex: placard 116x61) — mesure DISTO acceptée',
            ),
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
    } finally {
      await sub.cancel();
      _modalHandlesDisto = false;
    }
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
      setState(() => _viewMode = (_viewMode + 1) % 3);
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
          if (r.isLocked || r.walls[i].isLocked || r.walls[prevIdx].isLocked) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                duration: const Duration(seconds: 2),
                content: Text(r.isLocked
                    ? 'Pièce verrouillée — déverrouillez-la pour modifier ce coin.'
                    : 'Mur mesuré verrouillé — déverrouillez-le pour modifier ce coin.'),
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
          if (room.isLocked) {
            setState(() => _selectedRoomId = room.id);
            return;
          }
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

  Offset _worldToScreen(double wx, double wy, Size size) {
    return Offset(
      size.width / 2 + _pan.dx + wx * _scale,
      size.height / 2 + _pan.dy - wy * _scale,
    );
  }

  Offset _roomCentroid(SmartRoomModel room) {
    if (room.walls.isEmpty) return Offset.zero;
    double cx = 0, cy = 0;
    for (final w in room.walls) {
      cx += w.x1;
      cy += w.y1;
    }
    return Offset(cx / room.walls.length, cy / room.walls.length);
  }

  void _rotateRoomSync(SmartRoomModel room, double angleDeg) {
    if (room.walls.isEmpty || room.isLocked) return;
    final c = _roomCentroid(room);
    final rad = angleDeg * math.pi / 180.0;
    final cosA = math.cos(rad);
    final sinA = math.sin(rad);
    (double, double) rot(double x, double y) {
      final dx = x - c.dx;
      final dy = y - c.dy;
      return (c.dx + dx * cosA - dy * sinA, c.dy + dx * sinA + dy * cosA);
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
      for (final n in room.freeNotes) {
        final pn = rot(n.x, n.y);
        n.x = pn.$1;
        n.y = pn.$2;
      }
    });
  }

  void _handleScaleStart(ScaleStartDetails details, Size size) {
    _scaleStart2D = _scale;
    _scaleStart3D = _zoom3D;
    _lastScaleRotation = 0.0;
    _twoFingerRotating = false;
    _twoFingerRotateRoomId = null;
    _draggingOriginHeading = false;
    _lastCanvasSize = size;

    if (details.pointerCount >= 2 || _rightMouseRotating) return;

    if (!_is3DView && !_isPlanSimpleMode) {
      final w = _screenToWorld(details.localFocalPoint, size);
      final hRad = _guidedInitialHeadingDeg * math.pi / 180.0;
      final tipLenM = (46.0 / _scale).clamp(0.4, 2.0);
      final tipWorld = _guidedOrigin +
          Offset(math.sin(hRad) * tipLenM, math.cos(hRad) * tipLenM);
      if ((w - tipWorld).distance < 0.45 &&
          (w - _guidedOrigin).distance > 0.22) {
        _draggingOriginHeading = true;
        return;
      }
    }

    _handlePanStart(details.localFocalPoint, size);
  }

  void _handleScaleUpdate(ScaleUpdateDetails details) {
    if (_rightMouseRotating) return;

    if (_is3DView) {
      setState(() {
        if (details.pointerCount >= 2 && (details.scale - 1.0).abs() > 0.001) {
          _zoom3D = (_scaleStart3D * details.scale).clamp(12.0, 200.0);
        }
        _orbitYaw += details.focalPointDelta.dx * 0.01;
        _orbitPitch =
            (_orbitPitch + details.focalPointDelta.dy * 0.01).clamp(0.1, 1.45);
      });
      return;
    }

    if (details.pointerCount >= 2) {
      if ((details.scale - 1.0).abs() > 0.001) {
        setState(() {
          _scale = (_scaleStart2D * details.scale).clamp(12.0, 300.0);
        });
      }
      if (_twoFingerRotating || details.rotation.abs() > 0.04) {
        _twoFingerRotating = true;
        final deltaRad = details.rotation - _lastScaleRotation;
        _lastScaleRotation = details.rotation;
        final deltaDeg = deltaRad * 180.0 / math.pi;

        SmartRoomModel? target = _selectedRoom;
        if (target == null && _isPlanSimpleMode && _rooms.length == 1) {
          target = _rooms.first;
          _selectedRoomId = target.id;
        }
        if (target != null) {
          _twoFingerRotateRoomId = target.id;
          _rotateRoomSync(target, -deltaDeg);
          setState(() => _liveRotateBadgeText = 'Rotation pièce');
        } else if (!_isPlanSimpleMode) {
          setState(() {
            _guidedInitialHeadingDeg =
                (_guidedInitialHeadingDeg + deltaDeg + 360.0) % 360.0;
            _liveRotateBadgeText =
                'Départ mur: ${_guidedInitialHeadingDeg.round()}°';
          });
        }
      }
      setState(() => _pan += details.focalPointDelta);
      return;
    }

    if (_draggingOriginHeading) {
      final w = _screenToWorld(details.localFocalPoint, _lastCanvasSize);
      final dx = w.dx - _guidedOrigin.dx;
      final dy = w.dy - _guidedOrigin.dy;
      if (dx * dx + dy * dy > 1e-4) {
        final h = (math.atan2(dx, dy) * 180.0 / math.pi + 360.0) % 360.0;
        setState(() {
          _guidedInitialHeadingDeg = h;
          _liveRotateBadgeText = 'Départ mur: ${h.round()}°';
        });
      }
      return;
    }

    final hasActiveDrag = _draggingOrigin ||
        _draggingRoomId != null ||
        _draggingVertexIndex != null ||
        _draggingOpeningWallIdx != null ||
        _draggingNoteIdx != null ||
        _marqueeStartScreen != null;
    if (hasActiveDrag) {
      _handlePanUpdate(DragUpdateDetails(
        globalPosition: details.focalPoint,
        localPosition: details.localFocalPoint,
        delta: details.focalPointDelta,
      ));
    } else {
      setState(() => _pan += details.focalPointDelta);
    }
  }

  Future<void> _handleScaleEnd() async {
    final rotRoomId = _twoFingerRotateRoomId;
    setState(() {
      _draggingOriginHeading = false;
      _twoFingerRotating = false;
      _twoFingerRotateRoomId = null;
      _liveRotateBadgeText = null;
    });
    if (rotRoomId != null) {
      final idx = _rooms.indexWhere((r) => r.id == rotRoomId);
      if (idx >= 0) {
        await _saveRoom(_rooms[idx]);
      }
    }
    await _handlePanEnd();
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


  void _showRoomInfoSheet(SmartRoomModel room) {
    final settings = SettingsService.instance;
    final m = _metrics[room.id];
    final nameCtrl = TextEditingController(text: room.name);
    final ceilCtrl =
        TextEditingController(text: room.ceilingHeightM.toStringAsFixed(2));
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => SafeArea(
          child: Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 14,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          room.name,
                          style: Theme.of(ctx).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: room.isLocked
                            ? 'Déverrouiller la pièce'
                            : 'Verrouiller la pièce',
                        icon: Icon(
                          room.isLocked ? Icons.lock : Icons.lock_open,
                          color: room.isLocked
                              ? Colors.amber.shade800
                              : Colors.green.shade700,
                        ),
                        onPressed: () async {
                          setState(() => room.isLocked = !room.isLocked);
                          setS(() {});
                          await _saveRoom(room);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (m != null) ...[
                    Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      children: [
                        Text(
                          'Surface sol : ${settings.formatArea(m.floorAreaM2)}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text('Carrez : ${settings.formatArea(m.carrezAreaM2)}'),
                        Text('Périmètre : ${settings.formatLength(m.perimeterM)}'),
                        Text('Murs nets : ${settings.formatArea(m.netWallAreaM2)}'),
                        Text('Volume : ${m.volumeM3.toStringAsFixed(2)} m³'),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: nameCtrl,
                          enabled: !room.isLocked,
                          decoration: const InputDecoration(
                            labelText: 'Nom de la pièce',
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: ceilCtrl,
                          enabled: !room.isLocked,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration: const InputDecoration(
                            labelText: 'H. plafond (m)',
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (!room.isLocked) ...[
                        OutlinedButton.icon(
                          onPressed: () => _rotateSelectedRoom(90),
                          icon: const Icon(Icons.rotate_left, size: 16),
                          label: const Text('-90°'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _rotateSelectedRoom(-90),
                          icon: const Icon(Icons.rotate_right, size: 16),
                          label: const Text('+90°'),
                        ),
                      ],
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.redAccent),
                        onPressed: () async {
                          setState(() {
                            _rooms.removeWhere((r) => r.id == room.id);
                            _selectedRoomId = null;
                            _selectedRoomIds.remove(room.id);
                            _selectedWallIndex = null;
                          });
                          Navigator.pop(ctx);
                          final survey = widget.controller.activeSurvey;
                          if (survey != null) {
                            await rust_api.deleteSmartRoom(roomId: room.id);
                          }
                        },
                        icon: const Icon(Icons.delete_outline, size: 16),
                        label: const Text('Supprimer'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () async {
                      if (!room.isLocked) {
                        final newName = nameCtrl.text.trim();
                        if (newName.isNotEmpty) room.name = newName;
                        final newH = double.tryParse(
                            ceilCtrl.text.replaceAll(',', '.'));
                        if (newH != null && newH >= 0.5 && newH <= 10.0) {
                          room.ceilingHeightM = newH;
                          for (final wl in room.walls) {
                            wl.heightStartM = newH;
                            wl.heightEndM = newH;
                          }
                        }
                        await _saveRoom(room);
                      }
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
                    child: const Text('Enregistrer'),
                  ),
                ],
              ),
            ),
          ),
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
    final isCompact = MediaQuery.of(context).size.width < 700;

    final viewModeLabel = _viewMode == 0
        ? '2D'
        : _viewMode == 1
            ? '3D'
            : '2D/3D';
    final viewModeIcon = _viewMode == 0
        ? Icons.map_outlined
        : _viewMode == 1
            ? Icons.view_in_ar
            : Icons.splitscreen;

    Widget buildCompactTopBar() {
      return Material(
        elevation: 2,
        color: Theme.of(context).colorScheme.surface,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: [
              SegmentedButton<bool>(
                showSelectedIcon: false,
                style: ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: WidgetStateProperty.all(
                      const EdgeInsets.symmetric(horizontal: 8)),
                ),
                segments: const [
                  ButtonSegment(
                      value: false,
                      label: Text('Smart', style: TextStyle(fontSize: 12))),
                  ButtonSegment(
                      value: true,
                      label: Text('Plan', style: TextStyle(fontSize: 12))),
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
              const SizedBox(width: 4),
              // Cycle 2D -> 3D -> 2D/3D
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                ),
                onPressed: () =>
                    setState(() => _viewMode = (_viewMode + 1) % 3),
                icon: Icon(viewModeIcon, size: 16),
                label: Text(viewModeLabel,
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 4),
              // Grouped Tools menu
              PopupMenuButton<String>(
                tooltip: 'Outils & Options',
                onSelected: (v) {
                  switch (v) {
                    case 'select':
                    case 'drawWall':
                    case 'diagonal':
                    case 'freeNote':
                    case 'eraser':
                      setState(() {
                        _planTool = PlanSimpleTool.values
                            .firstWhere((e) => e.name == v);
                        _isSketching = _planTool == PlanSimpleTool.drawWall;
                        if (_isSketching) {
                          _isPlanSimpleMode = true;
                        } else {
                          _sketchVertices.clear();
                        }
                        _diagFirstRoomId = null;
                        _diagFirstCornerIdx = null;
                      });
                      break;
                    case 'magnet':
                      setState(() => _magneticSnap = !_magneticSnap);
                      break;
                    case 'p2p':
                      setState(() => _showP2P = !_showP2P);
                      break;
                    case 'metrics':
                      _showMetricsBottomSheet();
                      break;
                    case 'import':
                      _showImportFromSurveyDialog();
                      break;
                    case 'captures':
                      setState(() =>
                          _smartRoomCaptureMode = !_smartRoomCaptureMode);
                      break;
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'select',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.near_me,
                          color: _planTool == PlanSimpleTool.select
                              ? Colors.cyan
                              : null),
                      title: const Text('Sélectionner / Déplacer'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'drawWall',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.edit_road,
                          color: _planTool == PlanSimpleTool.drawWall
                              ? Colors.cyan
                              : null),
                      title: const Text('Tracer Mur'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'diagonal',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.square_foot,
                          color: _planTool == PlanSimpleTool.diagonal
                              ? Colors.cyan
                              : null),
                      title: const Text('Diagonale'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'freeNote',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.sticky_note_2_outlined,
                          color: _planTool == PlanSimpleTool.freeNote
                              ? Colors.cyan
                              : null),
                      title: const Text('Note libre'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'eraser',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.cleaning_services_outlined,
                          color: _planTool == PlanSimpleTool.eraser
                              ? Colors.redAccent
                              : null),
                      title: const Text('Gomme'),
                    ),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'magnet',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.attractions,
                          color: _magneticSnap ? Colors.orange : null),
                      title: Text(_magneticSnap
                          ? 'Aimant : Activé'
                          : 'Aimant : Désactivé'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'p2p',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.layers,
                          color: _showP2P ? Colors.cyan : null),
                      title: Text(_showP2P
                          ? 'Calque P2P : Affiché'
                          : 'Calque P2P : Masqué'),
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'metrics',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.analytics_outlined),
                      title: Text('Métrés & Pièces'),
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'import',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.merge_type),
                      title: Text('Importer d\'un autre plan'),
                    ),
                  ),
                  if (!_isPlanSimpleMode)
                    PopupMenuItem(
                      value: 'captures',
                      child: ListTile(
                        dense: true,
                        leading: Icon(_smartRoomCaptureMode
                            ? Icons.map_outlined
                            : Icons.straighten),
                        title: Text(_smartRoomCaptureMode
                            ? 'Voir le plan'
                            : 'Mesures (${_guidedEntries.length})'),
                      ),
                    ),
                ],
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  decoration: BoxDecoration(
                    color: _planTool != PlanSimpleTool.select
                        ? Colors.orange.withValues(alpha: 0.2)
                        : Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.construction, size: 16),
                      const SizedBox(width: 4),
                      Text(
                        _planTool == PlanSimpleTool.select
                            ? 'Outils'
                            : _planTool.name,
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      const Icon(Icons.arrow_drop_down, size: 16),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              if (_planTool != PlanSimpleTool.select)
                IconButton(
                  tooltip: 'Quitter outil',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() {
                    _planTool = PlanSimpleTool.select;
                    _isSketching = false;
                    _sketchVertices.clear();
                    _diagFirstRoomId = null;
                    _diagFirstCornerIdx = null;
                  }),
                  icon: const Icon(Icons.close, size: 18, color: Colors.redAccent),
                ),
              IconButton(
                tooltip: 'Centrer le plan',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() {
                  _pan = Offset.zero;
                  _scale = 50.0;
                }),
                icon: const Icon(Icons.center_focus_strong, size: 18),
              ),
            ],
          ),
        ),
      );
    }

    return Focus(
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Column(
      children: [
        if (isCompact)
          buildCompactTopBar()
        else ...[
        // Compact Top Bar: Mode + 2D/3D/Split + Layers + On-Demand Metrics (Opaque!)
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
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 0, label: Text('2D')),
                    ButtonSegment(value: 1, label: Text('3D')),
                    ButtonSegment(value: 2, label: Text('2D/3D')),
                  ],
                  selected: {_viewMode},
                  onSelectionChanged: (s) =>
                      setState(() => _viewMode = s.first),
                ),
                FilledButton.tonalIcon(
                  onPressed: _showMetricsBottomSheet,
                  icon: const Icon(Icons.analytics_outlined, size: 16),
                  label: const Text('Métrés'),
                ),
                if (!_isPlanSimpleMode)
                  FilledButton.tonalIcon(
                    onPressed: () => setState(
                        () => _smartRoomCaptureMode = !_smartRoomCaptureMode),
                    icon: Icon(
                        _smartRoomCaptureMode
                            ? Icons.map_outlined
                            : Icons.straighten,
                        size: 16),
                    label: Text(_smartRoomCaptureMode
                        ? 'Plan'
                        : 'Mesures (${_guidedEntries.length})'),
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
        ],

        // Selected Room Quick Bar (when a room is selected without a wall selected)
        if (room != null &&
            (_selectedWallIndex == null ||
                _selectedWallIndex! >= room.walls.length))
          Material(
            elevation: 2,
            color: Theme.of(context).colorScheme.primaryContainer,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Row(
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: room.isLocked
                        ? 'Déverrouiller la pièce'
                        : 'Verrouiller la pièce',
                    icon: Icon(
                      room.isLocked ? Icons.lock : Icons.lock_open,
                      size: 17,
                      color: room.isLocked
                          ? Colors.amber.shade800
                          : Colors.green.shade700,
                    ),
                    onPressed: () async {
                      setState(() => room.isLocked = !room.isLocked);
                      await _saveRoom(room);
                    },
                  ),
                  Text(
                    '${room.name} (${settings.formatArea(_metrics[room.id]?.floorAreaM2 ?? 0.0)})',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: () => _showRoomInfoSheet(room),
                    icon: const Icon(Icons.info_outline, size: 15),
                    label: const Text('Pièce / Infos',
                        style: TextStyle(fontSize: 12)),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Désélectionner la pièce',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() {
                      _selectedRoomId = null;
                      _selectedRoomIds.clear();
                    }),
                  ),
                ],
              ),
            ),
          ),

        // Selected Wall Quick Bar (single-row compact on mobile, full on desktop)
        if (room != null &&
            _selectedWallIndex != null &&
            _selectedWallIndex! < room.walls.length)
          Material(
            elevation: 2,
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Row(
                children: [
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: room.walls[_selectedWallIndex!].isLocked
                        ? 'Déverrouiller ce mur'
                        : 'Verrouiller ce mur',
                    icon: Icon(
                      room.walls[_selectedWallIndex!].isLocked
                          ? Icons.lock
                          : Icons.lock_open,
                      size: 17,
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
                  Text(
                    '${room.walls[_selectedWallIndex!].id} (${settings.formatLength(room.walls[_selectedWallIndex!].lengthM)})',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                  const SizedBox(width: 6),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: () =>
                        _openWallElevationSheet(room, _selectedWallIndex!),
                    icon: const Icon(Icons.view_in_ar, size: 15),
                    label: const Text('Mur', style: TextStyle(fontSize: 12)),
                  ),
                  const SizedBox(width: 4),
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: () async {
                      setState(() => _waitingDistoForWall = true);
                      try {
                        await widget.hardware.triggerSingleMeasurement();
                      } catch (_) {}
                    },
                    icon: const Icon(Icons.radar, size: 15),
                    label: Text(
                      _waitingDistoForWall ? 'Visez...' : 'DISTO',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 4),
                  PopupMenuButton<String>(
                    tooltip: 'Ajouter porte, fenêtre ou ouverture',
                    onSelected: (kind) => _showAddOpeningDialog(kind),
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'door_single',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.door_front_door_outlined),
                          title: Text('+ Porte'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'window',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.window_outlined),
                          title: Text('+ Fenêtre'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'opening',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.crop_free),
                          title: Text('+ Ouverture'),
                        ),
                      ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add,
                              size: 16,
                              color: Theme.of(context).colorScheme.onPrimary),
                          const SizedBox(width: 2),
                          Text(
                            'Ajouter',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Theme.of(context).colorScheme.onPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Désélectionner',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => setState(() {
                      _selectedWallIndex = null;
                      _selectedOpeningIndex = null;
                      _waitingDistoForWall = false;
                    }),
                  ),
                ],
              ),
            ),
          ),

        // Capture List Mode (Smart Room) OR Full-Screen 2D/3D Canvas
        Expanded(
          child: (!_isPlanSimpleMode && _smartRoomCaptureMode)
              ? _buildSmartRoomCaptureScreen(context)
              : ClipRect(
            child: LayoutBuilder(
              builder: (ctx, box) => Listener(
              onPointerSignal: _onPointerSignal,
              onPointerDown: (ev) {
                if (!_is3DView && (ev.buttons & kSecondaryMouseButton) != 0) {
                  _lastCanvasSize = box.biggest;
                  final w = _screenToWorld(ev.localPosition, box.biggest);
                  SmartRoomModel? hitRoom;
                  for (final r in _rooms.reversed) {
                    if (r.walls.length >= 3 && _pointInRoom(w, r)) {
                      hitRoom = r;
                      break;
                    }
                  }
                  final targetRoom = hitRoom ?? _selectedRoom;
                  if (targetRoom != null) {
                    setState(() {
                      _selectedRoomId = targetRoom.id;
                      _rightMouseRotating = true;
                      _rightMouseLastPos = ev.localPosition;
                      _rightMouseRotateRoomId = targetRoom.id;
                      _rightMouseRotateHeading = false;
                    });
                  } else if (!_isPlanSimpleMode) {
                    setState(() {
                      _rightMouseRotating = true;
                      _rightMouseLastPos = ev.localPosition;
                      _rightMouseRotateRoomId = null;
                      _rightMouseRotateHeading = true;
                    });
                  }
                }
              },
              onPointerMove: (ev) {
                if (!_rightMouseRotating || _rightMouseLastPos == null) return;
                final prev = _rightMouseLastPos!;
                final curr = ev.localPosition;
                _rightMouseLastPos = curr;

                double angleDeltaRad(Offset centerScreen) {
                  if ((curr - centerScreen).distance > 12.0 &&
                      (prev - centerScreen).distance > 12.0) {
                    final a1 = math.atan2(
                        prev.dy - centerScreen.dy, prev.dx - centerScreen.dx);
                    final a2 = math.atan2(
                        curr.dy - centerScreen.dy, curr.dx - centerScreen.dx);
                    double d = a2 - a1;
                    while (d > math.pi) {
                      d -= 2 * math.pi;
                    }
                    while (d < -math.pi) {
                      d += 2 * math.pi;
                    }
                    return d;
                  }
                  return (curr.dx - prev.dx) * 0.008;
                }

                if (_rightMouseRotateRoomId != null) {
                  final idx =
                      _rooms.indexWhere((r) => r.id == _rightMouseRotateRoomId);
                  if (idx >= 0) {
                    final room = _rooms[idx];
                    final c = _roomCentroid(room);
                    final cScreen = _worldToScreen(c.dx, c.dy, _lastCanvasSize);
                    final d = angleDeltaRad(cScreen);
                    _rotateRoomSync(room, -d * 180.0 / math.pi);
                    setState(() => _liveRotateBadgeText = 'Rotation pièce');
                  }
                } else if (_rightMouseRotateHeading) {
                  final oScreen = _worldToScreen(
                      _guidedOrigin.dx, _guidedOrigin.dy, _lastCanvasSize);
                  final d = angleDeltaRad(oScreen);
                  setState(() {
                    _guidedInitialHeadingDeg =
                        (_guidedInitialHeadingDeg + d * 180.0 / math.pi + 360.0) %
                            360.0;
                    _liveRotateBadgeText =
                        'Départ mur: ${_guidedInitialHeadingDeg.round()}°';
                  });
                }
              },
              onPointerUp: (_) async {
                if (_rightMouseRotating) {
                  final rotId = _rightMouseRotateRoomId;
                  setState(() {
                    _rightMouseRotating = false;
                    _rightMouseLastPos = null;
                    _rightMouseRotateRoomId = null;
                    _rightMouseRotateHeading = false;
                    _liveRotateBadgeText = null;
                  });
                  if (rotId != null) {
                    final idx = _rooms.indexWhere((r) => r.id == rotId);
                    if (idx >= 0) await _saveRoom(_rooms[idx]);
                  }
                }
              },
              onPointerCancel: (_) {
                if (_rightMouseRotating) {
                  setState(() {
                    _rightMouseRotating = false;
                    _rightMouseLastPos = null;
                    _rightMouseRotateRoomId = null;
                    _rightMouseRotateHeading = false;
                    _liveRotateBadgeText = null;
                  });
                }
              },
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
                  onScaleStart: (d) => _handleScaleStart(d, box.biggest),
                  onScaleUpdate: _handleScaleUpdate,
                  onScaleEnd: (_) => _handleScaleEnd(),
                  child: Stack(
                    children: [
                      Container(
                        color: dark ? const Color(0xFF0B131E) : Colors.grey.shade100,
                        child: _isSplit2D3D
                            ? Flex(
                                direction: isCompact ? Axis.vertical : Axis.horizontal,
                                children: [
                                  Expanded(
                                    child: CustomPaint(
                                      size: Size.infinite,
                                      painter: SmartRoomPainter(
                                        rooms: _rooms,
                                        metricsByRoom: _metrics,
                                        guidedPreviewWalls: (!_isPlanSimpleMode && !_smartRoomCaptureMode)
                                            ? const []
                                            : guidedWalls,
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
                                  isCompact
                                      ? const Divider(height: 1)
                                      : const VerticalDivider(width: 1),
                                  Expanded(
                                    child: GestureDetector(
                                      onPanUpdate: (d) => setState(() {
                                        _orbitYaw += d.delta.dx * 0.01;
                                        _orbitPitch = (_orbitPitch + d.delta.dy * 0.01).clamp(0.1, 1.45);
                                      }),
                                      child: CustomPaint(
                                        size: Size.infinite,
                                        painter: SmartRoom3DPainter(
                                          rooms: _rooms,
                                          selectedRoomId: _selectedRoomId,
                                          yawRad: _orbitYaw,
                                          pitchRad: _orbitPitch,
                                          zoom: _zoom3D,
                                          dark: dark,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              )
                            : _is3DView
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
                                  guidedPreviewWalls: (!_isPlanSimpleMode && !_smartRoomCaptureMode)
                                      ? const []
                                      : guidedWalls,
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
                      if (_liveRotateBadgeText != null)
                        Positioned(
                          top: 12,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.black87,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                _liveRotateBadgeText!,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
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
                  if (!_isPlanSimpleMode &&
                      _guidedEntries.where((e) => !e.isCeiling).length >= 2) ...[
                    const SizedBox(width: 6),
                    FilledButton.tonalIcon(
                      onPressed: _showRoomVariantsSheet,
                      icon: const Icon(Icons.auto_fix_high, size: 17),
                      label: Text(_smartRoomCaptureMode
                          ? 'Dessiner (${_guidedEntries.where((e) => !e.isCeiling).length})'
                          : 'Redessiner'),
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

class _VariantMiniPainter extends CustomPainter {
  final SmartRoomModel room;
  final bool dark;

  _VariantMiniPainter({required this.room, required this.dark});

  @override
  void paint(Canvas canvas, Size size) {
    if (room.walls.isEmpty) return;
    double minX = double.infinity,
        maxX = -double.infinity,
        minY = double.infinity,
        maxY = -double.infinity;
    for (final w in room.walls) {
      minX = math.min(minX, math.min(w.x1, w.x2));
      maxX = math.max(maxX, math.max(w.x1, w.x2));
      minY = math.min(minY, math.min(w.y1, w.y2));
      maxY = math.max(maxY, math.max(w.y1, w.y2));
    }
    final spanX = math.max(0.5, maxX - minX);
    final spanY = math.max(0.5, maxY - minY);
    final sc = math.min((size.width - 12) / spanX, (size.height - 12) / spanY);
    final cx = (minX + maxX) / 2;
    final cy = (minY + maxY) / 2;
    Offset pt(double x, double y) => Offset(
          size.width / 2 + (x - cx) * sc,
          size.height / 2 - (y - cy) * sc,
        );

    final path = Path();
    for (int i = 0; i < room.walls.length; i++) {
      final p1 = pt(room.walls[i].x1, room.walls[i].y1);
      if (i == 0) path.moveTo(p1.dx, p1.dy);
      final p2 = pt(room.walls[i].x2, room.walls[i].y2);
      path.lineTo(p2.dx, p2.dy);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()..color = Colors.cyan.withValues(alpha: 0.20),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = dark ? Colors.cyanAccent : Colors.blue.shade800
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _VariantMiniPainter old) => false;
}
