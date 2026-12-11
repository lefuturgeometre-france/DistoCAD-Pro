import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../../core/constants.dart';
import '../projects/topo_project_controller.dart';
import 'topo_3d_painter.dart';

class Topo3DView extends StatefulWidget {
  final TopoProjectController controller;

  const Topo3DView({super.key, required this.controller});

  @override
  State<Topo3DView> createState() => _Topo3DViewState();
}

class _Topo3DViewState extends State<Topo3DView> {
  vm.Vector3 _target = vm.Vector3(
    AppConstants.defaultStationX,
    AppConstants.defaultStationY,
    AppConstants.defaultStationZ,
  );
  double _yaw = 0.78;
  double _pitch = 0.55;
  double _distance = 18.0;
  double _scaleStartDist = 18.0;
  bool _hasCentered = false;
  bool _rightDragging = false;

  @override
  void didUpdateWidget(covariant Topo3DView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_hasCentered && widget.controller.activeStation != null) {
      final st = widget.controller.activeStation!;
      _target = vm.Vector3(st.x, st.y, st.z);
      _hasCentered = true;
    }
  }

  void _setPreset(double yaw, double pitch) {
    setState(() {
      _yaw = yaw;
      _pitch = pitch;
    });
  }

  void _fitScene() {
    final pts = widget.controller.points;
    if (pts.isEmpty) {
      final st = widget.controller.activeStation;
      if (st != null) {
        setState(() {
          _target = vm.Vector3(st.x, st.y, st.z);
          _distance = 16.0;
        });
      }
      return;
    }
    final minX = pts.map((p) => p.x).reduce(math.min);
    final maxX = pts.map((p) => p.x).reduce(math.max);
    final minY = pts.map((p) => p.y).reduce(math.min);
    final maxY = pts.map((p) => p.y).reduce(math.max);
    final minZ = pts.map((p) => p.z).reduce(math.min);
    final maxZ = pts.map((p) => p.z).reduce(math.max);
    final span = math.max(
      math.max(maxX - minX, maxY - minY),
      math.max(maxZ - minZ, 4.0),
    );
    setState(() {
      _target = vm.Vector3(
        (minX + maxX) / 2,
        (minY + maxY) / 2,
        (minZ + maxZ) / 2,
      );
      _distance = span * 1.8;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        return Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0A0D12) : const Color(0xFFF5F7FA),
            border: Border.all(
              color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.1),
            ),
            borderRadius: BorderRadius.circular(10),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Listener(
                onPointerDown: (e) {
                  _rightDragging =
                      (e.buttons & kSecondaryMouseButton) != 0 ||
                      (e.buttons & kMiddleMouseButton) != 0;
                },
                onPointerUp: (_) => _rightDragging = false,
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) {
                    final factor = event.scrollDelta.dy > 0 ? 1.12 : 0.89;
                    setState(() {
                      _distance = (_distance * factor).clamp(2.0, 400.0);
                    });
                  }
                },
                child: GestureDetector(
                  onScaleStart: (_) => _scaleStartDist = _distance,
                  onScaleUpdate: (details) {
                    setState(() {
                      if ((details.scale - 1.0).abs() > 0.001) {
                        _distance = (_scaleStartDist / details.scale)
                            .clamp(2.0, 400.0);
                      }
                      if (_rightDragging) {
                        final panScale = _distance * 0.002;
                        final right = vm.Vector3(
                          math.cos(_yaw),
                          -math.sin(_yaw),
                          0,
                        );
                        _target -= right * (details.focalPointDelta.dx * panScale);
                        _target.z += details.focalPointDelta.dy * panScale;
                      } else {
                        _yaw += details.focalPointDelta.dx * 0.008;
                        _pitch = (_pitch + details.focalPointDelta.dy * 0.008)
                            .clamp(-1.55, 1.55);
                      }
                    });
                  },
                  child: CustomPaint(
                    size: size,
                    painter: Topo3DPainter(
                      stations: widget.controller.stations,
                      activeStation: widget.controller.activeStation,
                      points: widget.controller.points,
                      manualEntities: widget.controller.manualEntities,
                      underlays: widget.controller.underlays,
                      underlayOpacity: widget.controller.underlayOpacity,
                      cadScene: widget.controller.cadScene,
                      hiddenLayers: Set.of(widget.controller.hiddenLayers),
                      facadePlane: widget.controller.facadePlane,
                      target: _target,
                      yaw: _yaw,
                      pitch: _pitch,
                      distance: _distance,
                      isDark: isDark,
                      liveLaserPoint: widget.controller.liveLaserPoint,
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 10,
                right: 10,
                child: Card(
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Wrap(
                      spacing: 4,
                      children: [
                        TextButton(
                          onPressed: () => _setPreset(0.0, 1.54),
                          child: const Text('Dessus'),
                        ),
                        TextButton(
                          onPressed: () => _setPreset(0.0, 0.05),
                          child: const Text('Face'),
                        ),
                        TextButton(
                          onPressed: () => _setPreset(math.pi / 2, 0.05),
                          child: const Text('Droite'),
                        ),
                        TextButton(
                          onPressed: () => _setPreset(0.78, 0.55),
                          child: const Text('Iso'),
                        ),
                        IconButton(
                          tooltip: 'Recadrer 3D',
                          onPressed: _fitScene,
                          icon: const Icon(Icons.fit_screen, size: 18),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                bottom: 10,
                left: 10,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: (isDark ? Colors.black : Colors.white)
                        .withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'Vue 3D : Clic gauche = Orbite • Clic droit = Pan • Molette = Zoom',
                    style: TextStyle(fontSize: 11),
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
