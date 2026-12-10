import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../src/rust/coding/parser.dart';
import '../../src/rust/db/models.dart';
import 'topo_canvas_painter.dart';

class TopoCanvasView extends StatefulWidget {
  final List<StationDto> stations;
  final StationDto? activeStation;
  final List<MeasuredPointDto> points;
  final CadSceneDto cadScene;
  final Set<String> hiddenLayers;

  const TopoCanvasView({
    super.key,
    required this.stations,
    required this.activeStation,
    required this.points,
    required this.cadScene,
    required this.hiddenLayers,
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
  Size _viewportSize = const Size(600, 500);

  @override
  void didUpdateWidget(covariant TopoCanvasView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_hasCentered && widget.activeStation != null) {
      _worldCenter = Offset(
        widget.activeStation!.x,
        widget.activeStation!.y,
      );
      _hasCentered = true;
    }
  }

  Offset _screenToWorld(Offset localPos, Size size) {
    final wx = _worldCenter.dx + (localPos.dx - size.width / 2) / _pixelsPerMeter;
    final wy = _worldCenter.dy - (localPos.dy - size.height / 2) / _pixelsPerMeter;
    return Offset(wx, wy);
  }

  void _zoomExtents() {
    final xs = <double>[
      ...widget.stations.map((s) => s.x),
      ...widget.points.map((p) => p.x),
    ];
    final ys = <double>[
      ...widget.stations.map((s) => s.y),
      ...widget.points.map((p) => p.y),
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

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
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
                        stations: widget.stations,
                        activeStation: widget.activeStation,
                        points: widget.points,
                        cadScene: widget.cadScene,
                        hiddenLayers: Set.of(widget.hiddenLayers),
                        worldCenter: _worldCenter,
                        pixelsPerMeter: _pixelsPerMeter,
                        isDark: isDark,
                      ),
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
                        ? 'X: —   Y: —   (${_pixelsPerMeter.toStringAsFixed(0)} px/m)'
                        : 'X: ${_cursorWorld!.dx.toStringAsFixed(2)} m   Y: ${_cursorWorld!.dy.toStringAsFixed(2)} m',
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
