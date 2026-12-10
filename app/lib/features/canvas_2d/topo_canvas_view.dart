import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../src/rust/db/models.dart';
import '../projects/topo_project_controller.dart';
import 'topo_canvas_painter.dart';

class TopoCanvasView extends StatefulWidget {
  final TopoProjectController controller;
  final bool isFacadeMode;

  const TopoCanvasView({
    super.key,
    required this.controller,
    this.isFacadeMode = false,
  });

  @override
  State<TopoCanvasView> createState() => _TopoCanvasViewState();
}

class _TopoCanvasViewState extends State<TopoCanvasView> {
  Offset _worldCenter = const Offset(
    AppConstants.defaultStationX,
    AppConstants.defaultStationY,
  );
  double _pixelsPerMeter = 45.0;
  double _scaleStartPpm = 45.0;
  Offset? _cursorWorld;
  bool _hasCentered = false;
  bool _showFacadeDepth = true;
  Size _viewportSize = const Size(600, 500);

  @override
  void didUpdateWidget(covariant TopoCanvasView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_hasCentered &&
        !widget.isFacadeMode &&
        widget.controller.activeStation != null) {
      _worldCenter = Offset(
        widget.controller.activeStation!.x,
        widget.controller.activeStation!.y,
      );
      _hasCentered = true;
    }
    if (widget.isFacadeMode && !oldWidget.isFacadeMode) {
      _zoomExtents();
    }
  }

  Offset _screenToWorld(Offset localPos, Size size) {
    final wx =
        _worldCenter.dx + (localPos.dx - size.width / 2) / _pixelsPerMeter;
    final wy =
        _worldCenter.dy - (localPos.dy - size.height / 2) / _pixelsPerMeter;
    return Offset(wx, wy);
  }

  Offset _worldToScreen(double wx, double wy, Size size) {
    final sx = size.width / 2 + (wx - _worldCenter.dx) * _pixelsPerMeter;
    final sy = size.height / 2 - (wy - _worldCenter.dy) * _pixelsPerMeter;
    return Offset(sx, sy);
  }

  void _zoomExtents() {
    if (widget.isFacadeMode) {
      final fps = widget.controller.facadePoints;
      if (fps.isEmpty) {
        setState(() {
          _worldCenter = const Offset(5, 100);
          _pixelsPerMeter = 45.0;
        });
        return;
      }
      final minU = fps.map((p) => p.u).reduce(math.min);
      final maxU = fps.map((p) => p.u).reduce(math.max);
      final minV = fps.map((p) => p.v).reduce(math.min);
      final maxV = fps.map((p) => p.v).reduce(math.max);
      final spanU = math.max(maxU - minU, 4.0);
      final spanV = math.max(maxV - minV, 3.0);
      final ppm = math.min(
        (_viewportSize.width * 0.78) / spanU,
        (_viewportSize.height * 0.78) / spanV,
      ).clamp(2.0, 400.0);
      setState(() {
        _worldCenter = Offset((minU + maxU) / 2, (minV + maxV) / 2);
        _pixelsPerMeter = ppm;
      });
      return;
    }

    final xs = <double>[
      ...widget.controller.stations.map((s) => s.x),
      ...widget.controller.points.map((p) => p.x),
    ];
    final ys = <double>[
      ...widget.controller.stations.map((s) => s.y),
      ...widget.controller.points.map((p) => p.y),
    ];

    if (xs.isEmpty || ys.isEmpty) {
      setState(() {
        _worldCenter = const Offset(
          AppConstants.defaultStationX,
          AppConstants.defaultStationY,
        );
        _pixelsPerMeter = 45.0;
      });
      return;
    }

    final minX = xs.reduce(math.min);
    final maxX = xs.reduce(math.max);
    final minY = ys.reduce(math.min);
    final maxY = ys.reduce(math.max);

    final spanX = math.max(maxX - minX, 4.0);
    final spanY = math.max(maxY - minY, 4.0);

    final ppmX = (_viewportSize.width * 0.78) / spanX;
    final ppmY = (_viewportSize.height * 0.78) / spanY;
    final nextPpm = math.min(ppmX, ppmY).clamp(2.0, 400.0);

    setState(() {
      _worldCenter = Offset((minX + maxX) / 2, (minY + maxY) / 2);
      _pixelsPerMeter = nextPpm;
    });
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is PointerScrollEvent) {
      final zoomFactor = event.scrollDelta.dy < 0 ? 1.15 : (1.0 / 1.15);
      final before = _screenToWorld(event.localPosition, _viewportSize);
      final nextPpm = (_pixelsPerMeter * zoomFactor).clamp(2.0, 600.0);
      setState(() {
        _pixelsPerMeter = nextPpm;
        final after = _screenToWorld(event.localPosition, _viewportSize);
        _worldCenter += before - after;
      });
    }
  }

  MeasuredPointDto? _findNearestPoint(Offset tapPos) {
    MeasuredPointDto? best;
    double bestDist = 18.0;
    for (final pt in widget.controller.points) {
      final s = _worldToScreen(pt.x, pt.y, _viewportSize);
      final d = (s - tapPos).distance;
      if (d < bestDist) {
        bestDist = d;
        best = pt;
      }
    }
    return best;
  }

  double _distToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final lenSq = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lenSq < 1e-6) return (p - a).distance;
    final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lenSq)
        .clamp(0.0, 1.0);
    final proj = Offset(a.dx + t * ab.dx, a.dy + t * ab.dy);
    return (p - proj).distance;
  }

  ManualEntityDto? _findNearestManualEntity(Offset tapPos) {
    final ptMap = {
      for (final p in widget.controller.points) p.observationId.toInt(): p,
    };
    ManualEntityDto? best;
    double bestDist = 18.0;
    for (final ent in widget.controller.manualEntities) {
      if (ent.entityType == 'TEXT_NOTE') {
        final s = _worldToScreen(ent.x, ent.y, _viewportSize);
        final d = (s - tapPos).distance;
        if (d < bestDist) {
          bestDist = d;
          best = ent;
        }
      } else {
        final ids = (jsonDecode(ent.pointIdsJson) as List)
            .map((e) => (e as num).toInt())
            .toList();
        for (var i = 0; i + 1 < ids.length; i++) {
          final p1 = ptMap[ids[i]];
          final p2 = ptMap[ids[i + 1]];
          if (p1 == null || p2 == null) continue;
          final d = _distToSegment(
            tapPos,
            _worldToScreen(p1.x, p1.y, _viewportSize),
            _worldToScreen(p2.x, p2.y, _viewportSize),
          );
          if (d < bestDist) {
            bestDist = d;
            best = ent;
          }
        }
      }
    }
    return best;
  }

  Future<void> _handleTapUp(TapUpDetails details) async {
    if (widget.isFacadeMode) return;
    final tool = widget.controller.manualTool;
    final tappedPt = _findNearestPoint(details.localPosition);

    if (tool == ManualEditTool.connect) {
      if (tappedPt != null) {
        widget.controller.toggleManualConnectPoint(tappedPt.observationId.toInt());
      }
      return;
    }

    if (tool == ManualEditTool.deleteLink) {
      final ent = _findNearestManualEntity(details.localPosition);
      if (ent != null) {
        await widget.controller.deleteManualEntity(ent.id.toInt());
      }
      return;
    }

    if (tool == ManualEditTool.annotate) {
      final world = _screenToWorld(details.localPosition, _viewportSize);
      final x = tappedPt?.x ?? world.dx;
      final y = tappedPt?.y ?? world.dy;
      final z = tappedPt?.z ??
          (widget.controller.activeStation?.z ?? AppConstants.defaultStationZ);
      final text = await _askAnnotationText();
      if (text != null && text.trim().isNotEmpty) {
        await widget.controller.addManualTextNote(text: text, x: x, y: y, z: z);
      }
      return;
    }

    if (tappedPt != null) {
      widget.controller.selectPoint(tappedPt.observationId.toInt());
    }
  }

  Future<String?> _askAnnotationText() async {
    final ctrl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ajouter une annotation'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Texte visible sur le plan',
            hintText: 'Ex: Hauteur sous plafond 2.50m',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Ajouter'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  Future<void> _showFacadeSetupDialog() async {
    final pts = widget.controller.points;
    if (pts.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Mesurez au moins 2 points pour définir la façade.'),
        ),
      );
      return;
    }

    final selectedIds = <int>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Définir le Plan Vertical de Façade'),
          content: SizedBox(
            width: 380,
            height: 320,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Sélectionnez 2 points (axe exact) ou N points (ajustement moindres carrés) :',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView(
                    children: pts.map((p) {
                      final id = p.observationId.toInt();
                      return CheckboxListTile(
                        dense: true,
                        title: Text(
                            '${p.pointNumber} ${p.code.isNotEmpty ? "[${p.code}]" : ""}'),
                        subtitle: Text(
                            'X:${p.x.toStringAsFixed(2)} Y:${p.y.toStringAsFixed(2)} Z:${p.z.toStringAsFixed(2)}'),
                        value: selectedIds.contains(id),
                        onChanged: (v) {
                          setDialogState(() {
                            if (v == true) {
                              selectedIds.add(id);
                            } else {
                              selectedIds.remove(id);
                            }
                          });
                        },
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: selectedIds.length >= 2
                  ? () => Navigator.pop(ctx, true)
                  : null,
              child: const Text('Projeter la façade'),
            ),
          ],
        ),
      ),
    );

    if (ok == true) {
      await widget.controller.defineFacadePlane(selectedIds.toList());
      _zoomExtents();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tool = widget.controller.manualTool;

    return LayoutBuilder(
      builder: (context, constraints) {
        _viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
        return Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0E1218) : const Color(0xFFFAFBFC),
            border: Border.all(
              color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.1),
            ),
            borderRadius: BorderRadius.circular(10),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Listener(
                onPointerSignal: _onPointerSignal,
                child: MouseRegion(
                  onHover: (event) {
                    setState(() {
                      _cursorWorld =
                          _screenToWorld(event.localPosition, _viewportSize);
                    });
                  },
                  onExit: (_) => setState(() => _cursorWorld = null),
                  child: GestureDetector(
                    onTapUp: _handleTapUp,
                    onScaleStart: (_) => _scaleStartPpm = _pixelsPerMeter,
                    onScaleUpdate: (details) {
                      setState(() {
                        if ((details.scale - 1.0).abs() > 0.001) {
                          _pixelsPerMeter =
                              (_scaleStartPpm * details.scale).clamp(2.0, 600.0);
                        }
                        _worldCenter -= Offset(
                          details.focalPointDelta.dx / _pixelsPerMeter,
                          -details.focalPointDelta.dy / _pixelsPerMeter,
                        );
                      });
                    },
                    child: CustomPaint(
                      size: _viewportSize,
                      painter: TopoCanvasPainter(
                        stations: widget.controller.stations,
                        activeStation: widget.controller.activeStation,
                        points: widget.controller.points,
                        manualEntities: widget.controller.manualEntities,
                        cadScene: widget.controller.cadScene,
                        hiddenLayers: Set.of(widget.controller.hiddenLayers),
                        selectedPointId: widget.controller.selectedPointId,
                        manualConnectIds: widget.controller.manualConnectIds,
                        isFacadeMode: widget.isFacadeMode,
                        facadePoints: widget.controller.facadePoints,
                        showFacadeDepth: _showFacadeDepth,
                        worldCenter: _worldCenter,
                        pixelsPerMeter: _pixelsPerMeter,
                        isDark: isDark,
                      ),
                    ),
                  ),
                ),
              ),

              // Top-left toolbar: Manual editing (Plan 2D) OR Facade setup (Facade)
              Positioned(
                top: 10,
                left: 10,
                child: widget.isFacadeMode
                    ? Card(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          child: Wrap(
                            spacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: _showFacadeSetupDialog,
                                icon: const Icon(Icons.straighten, size: 16),
                                label: Text(
                                  widget.controller.facadePlane == null
                                      ? 'Définir plan de façade'
                                      : 'Redéfinir façade',
                                ),
                              ),
                              FilterChip(
                                label: const Text('Profondeur W',
                                    style: TextStyle(fontSize: 11)),
                                selected: _showFacadeDepth,
                                onSelected: (v) =>
                                    setState(() => _showFacadeDepth = v),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                        ),
                      )
                    : Card(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 4),
                          child: Wrap(
                            spacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ChoiceChip(
                                label: const Text('Relier',
                                    style: TextStyle(fontSize: 11)),
                                selected: tool == ManualEditTool.connect,
                                visualDensity: VisualDensity.compact,
                                onSelected: (v) => widget.controller.setManualTool(
                                  v ? ManualEditTool.connect : ManualEditTool.none,
                                ),
                              ),
                              if (tool == ManualEditTool.connect &&
                                  widget.controller.manualConnectIds.length >= 2)
                                FilledButton(
                                  onPressed: () => widget.controller
                                      .commitManualConnectPolyline(),
                                  child: Text(
                                    'Tracer (${widget.controller.manualConnectIds.length})',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                ),
                              ChoiceChip(
                                label: const Text('Suppr. lien',
                                    style: TextStyle(fontSize: 11)),
                                selected: tool == ManualEditTool.deleteLink,
                                visualDensity: VisualDensity.compact,
                                onSelected: (v) => widget.controller.setManualTool(
                                  v
                                      ? ManualEditTool.deleteLink
                                      : ManualEditTool.none,
                                ),
                              ),
                              ChoiceChip(
                                label: const Text('Annotation',
                                    style: TextStyle(fontSize: 11)),
                                selected: tool == ManualEditTool.annotate,
                                visualDensity: VisualDensity.compact,
                                onSelected: (v) => widget.controller.setManualTool(
                                  v
                                      ? ManualEditTool.annotate
                                      : ManualEditTool.none,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),

              if (widget.isFacadeMode && widget.controller.facadePlane == null)
                Center(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            'Aucun plan de façade défini.',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            onPressed: _showFacadeSetupDialog,
                            icon: const Icon(Icons.straighten),
                            label: const Text('Sélectionner 2+ points de façade'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              Positioned(
                top: 10,
                right: 10,
                child: FilledButton.tonalIcon(
                  onPressed: _zoomExtents,
                  icon: const Icon(Icons.fit_screen, size: 18),
                  label: const Text('Zoom étendu'),
                ),
              ),
              Positioned(
                bottom: 10,
                left: 10,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: (isDark ? Colors.black : Colors.white)
                        .withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: (isDark ? Colors.white : Colors.black)
                          .withValues(alpha: 0.12),
                    ),
                  ),
                  child: Text(
                    _cursorWorld == null
                        ? (widget.isFacadeMode ? 'U: —   Z: —' : 'X: —   Y: —')
                        : (widget.isFacadeMode
                            ? 'U: ${_cursorWorld!.dx.toStringAsFixed(2)} m   Z: ${_cursorWorld!.dy.toStringAsFixed(2)} m'
                            : 'X: ${_cursorWorld!.dx.toStringAsFixed(2)} m   Y: ${_cursorWorld!.dy.toStringAsFixed(2)} m'),
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
