import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/db/models.dart';

/// Live 2D map used by the Implantation menu.
///
/// It shows the active station, the target to stake out (with its tolerance
/// circle) and the point currently sighted by the DISTO. A guidance vector
/// links the live sighting to the target and turns green inside tolerance.
class StakeoutMapView extends StatefulWidget {
  final StationDto station;
  final MeasuredPointDto target;
  final ({double x, double y, double z})? livePoint;
  final double toleranceM;
  final bool inTolerance;
  final bool tracking;

  const StakeoutMapView({
    super.key,
    required this.station,
    required this.target,
    required this.livePoint,
    required this.toleranceM,
    required this.inTolerance,
    required this.tracking,
  });

  @override
  State<StakeoutMapView> createState() => _StakeoutMapViewState();
}

class _StakeoutMapViewState extends State<StakeoutMapView> {
  Offset? _center;
  double? _ppm;
  bool _autoFit = true;
  double _startPpm = 45.0;

  (Offset, double) _computeFit(Size size) {
    final xs = <double>[
      widget.station.x,
      widget.target.x,
      if (widget.livePoint != null) widget.livePoint!.x,
    ];
    final ys = <double>[
      widget.station.y,
      widget.target.y,
      if (widget.livePoint != null) widget.livePoint!.y,
    ];
    final minX = xs.reduce(math.min);
    final maxX = xs.reduce(math.max);
    final minY = ys.reduce(math.min);
    final maxY = ys.reduce(math.max);
    final spanX = math.max(maxX - minX, 3.0);
    final spanY = math.max(maxY - minY, 3.0);
    final ppm = math
        .min(size.width * 0.7 / spanX, size.height * 0.7 / spanY)
        .clamp(3.0, 300.0);
    return (Offset((minX + maxX) / 2, (minY + maxY) / 2), ppm);
  }

  void _resetView() {
    setState(() {
      _autoFit = true;
      _center = null;
      _ppm = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        if (_autoFit || _center == null || _ppm == null) {
          final (c, p) = _computeFit(size);
          _center = c;
          _ppm = p;
        }

        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(
            children: [
              Positioned.fill(
                child: Listener(
                  onPointerSignal: (event) {
                    if (event is! PointerScrollEvent) return;
                    final before =
                        _screenToWorld(event.localPosition, size);
                    final factor =
                        event.scrollDelta.dy < 0 ? 1.15 : (1.0 / 1.15);
                    setState(() {
                      _autoFit = false;
                      _ppm = (_ppm! * factor).clamp(2.0, 500.0);
                      final after = _screenToWorld(event.localPosition, size);
                      _center = _center! + (before - after);
                    });
                  },
                  child: GestureDetector(
                    onScaleStart: (d) {
                      _startPpm = _ppm!;
                      setState(() => _autoFit = false);
                    },
                    onScaleUpdate: (d) {
                      setState(() {
                        if ((d.scale - 1.0).abs() > 0.02) {
                          _ppm = (_startPpm * d.scale).clamp(2.0, 500.0);
                        }
                        _center = _center! -
                            Offset(
                              d.focalPointDelta.dx / _ppm!,
                              -d.focalPointDelta.dy / _ppm!,
                            );
                      });
                    },
                    child: CustomPaint(
                      size: size,
                      painter: _StakeoutPainter(
                        station: widget.station,
                        target: widget.target,
                        live: widget.livePoint,
                        toleranceM: widget.toleranceM,
                        inTolerance: widget.inTolerance,
                        tracking: widget.tracking,
                        worldCenter: _center!,
                        ppm: _ppm!,
                        isDark: isDark,
                        targetLabel:
                            '${widget.target.pointNumber}${widget.target.code.isNotEmpty ? " [${widget.target.code}]" : ""}',
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: FilledButton.tonalIcon(
                  onPressed: _resetView,
                  icon: const Icon(Icons.center_focus_weak, size: 16),
                  label: const Text('Recadrer', style: TextStyle(fontSize: 11)),
                ),
              ),
              Positioned(
                left: 8,
                top: 8,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: (isDark ? Colors.black : Colors.white)
                        .withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    widget.livePoint == null
                        ? 'Lancez une mesure pour voir la visée'
                        : widget.tracking
                            ? 'Visée en direct — suivi 1 s'
                            : 'Dernière visée',
                    style: TextStyle(
                      fontSize: 10.5,
                      color: widget.tracking
                          ? const Color(0xFF2ECC71)
                          : (isDark ? Colors.white70 : Colors.black87),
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

  Offset _screenToWorld(Offset localPos, Size size) {
    final center = _center!;
    final ppm = _ppm!;
    return Offset(
      center.dx + (localPos.dx - size.width / 2) / ppm,
      center.dy - (localPos.dy - size.height / 2) / ppm,
    );
  }
}

class _StakeoutPainter extends CustomPainter {
  final StationDto station;
  final MeasuredPointDto target;
  final ({double x, double y, double z})? live;
  final double toleranceM;
  final bool inTolerance;
  final bool tracking;
  final Offset worldCenter;
  final double ppm;
  final bool isDark;
  final String targetLabel;

  _StakeoutPainter({
    required this.station,
    required this.target,
    required this.live,
    required this.toleranceM,
    required this.inTolerance,
    required this.tracking,
    required this.worldCenter,
    required this.ppm,
    required this.isDark,
    required this.targetLabel,
  });

  Offset _toScreen(double wx, double wy, Size size) => Offset(
        size.width / 2 + (wx - worldCenter.dx) * ppm,
        size.height / 2 - (wy - worldCenter.dy) * ppm,
      );

  Size _canvasSize = Size.zero;

  @override
  void paint(Canvas canvas, Size size) {
    _canvasSize = size;
    final bg = Paint()
      ..color = isDark ? const Color(0xFF0C1319) : const Color(0xFFFAFBFC);
    canvas.drawRect(Offset.zero & size, bg);

    _drawGrid(canvas, size);

    final pStation = _toScreen(station.x, station.y, size);
    final pTarget = _toScreen(target.x, target.y, size);
    final pLive = live == null ? null : _toScreen(live!.x, live!.y, size);

    // Tolerance circle (kept visible on screen for very small tolerances).
    final tolRadius = math.max(toleranceM * ppm, 10.0);
    canvas.drawCircle(
      pTarget,
      tolRadius,
      Paint()
        ..color = const Color(0xFF2ECC71)
            .withValues(alpha: inTolerance ? 0.16 : 0.08),
    );
    _drawDashedCircle(
      canvas,
      pTarget,
      tolRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xFF2ECC71).withValues(alpha: 0.9),
    );

    // Design bearing: station -> target.
    _drawDashedLine(
      canvas,
      pStation,
      pTarget,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: 0.22),
      dash: 6,
      gap: 5,
    );

    // Sighting line: station -> live.
    if (pLive != null) {
      canvas.drawLine(
        pStation,
        pLive,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = tracking ? 2.0 : 1.2
          ..color = const Color(0xFF29B6F6).withValues(alpha: 0.85),
      );
    }

    // Guidance vector: live -> target.
    if (pLive != null) {
      final guideColor = inTolerance
          ? const Color(0xFF2ECC71)
          : const Color(0xFFFF9800);
      _drawArrow(
        canvas,
        pLive,
        pTarget,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round
          ..color = guideColor,
      );

      final deltaM = _distance2D(live!.x, live!.y, target.x, target.y);
      final mid = Offset(
        (pLive.dx + pTarget.dx) / 2,
        (pLive.dy + pTarget.dy) / 2,
      );
      _label(
        canvas,
        inTolerance
            ? 'EN TOLÉRANCE'
            : 'Δ ${deltaM < 1 ? "${(deltaM * 1000).toStringAsFixed(0)} mm" : "${deltaM.toStringAsFixed(2)} m"}',
        mid + const Offset(0, -16),
        guideColor,
        align: TextAlign.center,
        background: isDark ? const Color(0xE60C1319) : const Color(0xE6FFFFFF),
        bold: true,
      );

      // Live cursor.
      canvas.drawCircle(
        pLive,
        13,
        Paint()..color = const Color(0xFF29B6F6).withValues(alpha: 0.18),
      );
      canvas.drawCircle(pLive, 4.5, Paint()..color = const Color(0xFF29B6F6));
      final laserPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xFF29B6F6);
      canvas.drawLine(
          pLive + const Offset(-9, 0), pLive + const Offset(9, 0), laserPaint);
      canvas.drawLine(
          pLive + const Offset(0, -9), pLive + const Offset(0, 9), laserPaint);
      _label(
        canvas,
        'Visée',
        pLive + const Offset(12, 6),
        const Color(0xFF29B6F6),
        background: isDark ? const Color(0xE60C1319) : const Color(0xE6FFFFFF),
      );
    }

    // Target: ring + cross + label.
    canvas.drawCircle(
      pTarget,
      9,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = const Color(0xFF2ECC71),
    );
    canvas.drawCircle(
      pTarget,
      3,
      Paint()..color = const Color(0xFF2ECC71),
    );
    final crossPaint = Paint()
      ..strokeWidth = 1.4
      ..color = const Color(0xFF2ECC71);
    canvas.drawLine(
        pTarget + const Offset(-15, 0), pTarget + const Offset(-11, 0), crossPaint);
    canvas.drawLine(
        pTarget + const Offset(11, 0), pTarget + const Offset(15, 0), crossPaint);
    canvas.drawLine(
        pTarget + const Offset(0, -15), pTarget + const Offset(0, -11), crossPaint);
    canvas.drawLine(
        pTarget + const Offset(0, 11), pTarget + const Offset(0, 15), crossPaint);
    _label(
      canvas,
      targetLabel,
      pTarget + const Offset(0, -30),
      const Color(0xFF2ECC71),
      align: TextAlign.center,
      background: isDark ? const Color(0xE60C1319) : const Color(0xE6FFFFFF),
      bold: true,
    );
    _label(
      canvas,
      'Tol. ${(toleranceM * 1000).toStringAsFixed(1)} mm',
      pTarget + Offset(0, tolRadius + 6),
      (isDark ? Colors.white : Colors.black).withValues(alpha: 0.7),
      align: TextAlign.center,
    );

    // Station: red triangle + label.
    final stationPaint = Paint()..color = const Color(0xFFE53935);
    final tri = Path()
      ..moveTo(pStation.dx, pStation.dy - 9)
      ..lineTo(pStation.dx - 8, pStation.dy + 7)
      ..lineTo(pStation.dx + 8, pStation.dy + 7)
      ..close();
    canvas.drawPath(tri, stationPaint);
    _label(
      canvas,
      station.name,
      pStation + const Offset(12, 4),
      const Color(0xFFE53935),
      background: isDark ? const Color(0xE60C1319) : const Color(0xE6FFFFFF),
      bold: true,
    );

    _drawScaleBar(canvas, size);
  }

  void _drawGrid(Canvas canvas, Size size) {
    final step = _gridStep();
    final leftWorld = worldCenter.dx - size.width / 2 / ppm;
    final rightWorld = worldCenter.dx + size.width / 2 / ppm;
    final bottomWorld = worldCenter.dy - size.height / 2 / ppm;
    final topWorld = worldCenter.dy + size.height / 2 / ppm;
    final paint = Paint()
      ..strokeWidth = 0.6
      ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: 0.07);

    var x = (leftWorld / step).floor() * step;
    while (x <= rightWorld) {
      final p = _toScreen(x, 0, size);
      canvas.drawLine(Offset(p.dx, 0), Offset(p.dx, size.height), paint);
      x += step;
    }
    var y = (bottomWorld / step).floor() * step;
    while (y <= topWorld) {
      final p = _toScreen(0, y, size);
      canvas.drawLine(Offset(0, p.dy), Offset(size.width, p.dy), paint);
      y += step;
    }
  }

  double _gridStep() {
    const candidates = [0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 50.0];
    for (final c in candidates) {
      if (c * ppm >= 55) return c;
    }
    return 100.0;
  }

  void _drawDashedCircle(Canvas canvas, Offset center, double radius,
      Paint paint) {
    const segments = 40;
    final rect = Rect.fromCircle(center: center, radius: radius);
    for (var i = 0; i < segments; i += 2) {
      canvas.drawArc(rect, i * 2 * math.pi / segments,
          2 * math.pi / segments * 0.6, false, paint);
    }
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint,
      {double dash = 6, double gap = 5}) {
    final total = (b - a).distance;
    if (total < 1) return;
    final dir = (b - a) / total;
    var done = 0.0;
    while (done < total) {
      final end = math.min(done + dash, total);
      canvas.drawLine(a + dir * done, a + dir * end, paint);
      done = end + gap;
    }
  }

  void _drawArrow(Canvas canvas, Offset from, Offset to, Paint paint) {
    final delta = to - from;
    final len = delta.distance;
    if (len < 2) return;
    final dir = delta / len;
    final tip = to - dir * 13;
    canvas.drawLine(from, tip, paint);
    final normal = Offset(-dir.dy, dir.dx);
    final head = Path()
      ..moveTo(to.dx, to.dy)
      ..lineTo(tip.dx + normal.dx * 6, tip.dy + normal.dy * 6)
      ..lineTo(tip.dx - normal.dx * 6, tip.dy - normal.dy * 6)
      ..close();
    canvas.drawPath(head, Paint()..color = paint.color);
  }

  void _drawScaleBar(Canvas canvas, Size size) {
    final step = _gridStep();
    final px = step * ppm;
    final y = size.height - 16;
    final start = 12.0;
    final paint = Paint()
      ..strokeWidth = 1.6
      ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: 0.6);
    canvas.drawLine(Offset(start, y), Offset(start + px, y), paint);
    canvas.drawLine(Offset(start, y - 4), Offset(start, y + 4), paint);
    canvas.drawLine(
        Offset(start + px, y - 4), Offset(start + px, y + 4), paint);
    _label(
      canvas,
      step < 1 ? '${(step * 100).toStringAsFixed(0)} cm' : '${step.toStringAsFixed(0)} m',
      Offset(start + px / 2, y - 16),
      (isDark ? Colors.white : Colors.black).withValues(alpha: 0.7),
      align: TextAlign.center,
    );
  }

  void _label(
    Canvas canvas,
    String text,
    Offset anchor,
    Color color, {
    TextAlign align = TextAlign.left,
    Color? background,
    bool bold = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 10.5,
          fontWeight: bold ? FontWeight.bold : FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: align,
    )..layout(maxWidth: 170);
    var pos = anchor;
    if (align == TextAlign.center) {
      pos = Offset(anchor.dx - tp.width / 2, anchor.dy - tp.height / 2);
    }
    pos = Offset(
      pos.dx.clamp(2.0, math.max(2.0, _canvasSize.width - tp.width - 2)),
      pos.dy.clamp(2.0, math.max(2.0, _canvasSize.height - tp.height - 2)),
    );
    if (background != null) {
      final r = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          pos.dx - 3,
          pos.dy - 2,
          tp.width + 6,
          tp.height + 4,
        ),
        const Radius.circular(4),
      );
      canvas.drawRRect(r, Paint()..color = background);
    }
    tp.paint(canvas, pos);
  }

  double _distance2D(double x1, double y1, double x2, double y2) =>
      math.sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1));

  @override
  bool shouldRepaint(covariant _StakeoutPainter oldDelegate) =>
      oldDelegate.live != live ||
      oldDelegate.worldCenter != worldCenter ||
      oldDelegate.ppm != ppm ||
      oldDelegate.inTolerance != inTolerance ||
      oldDelegate.tracking != tracking ||
      oldDelegate.isDark != isDark ||
      oldDelegate.toleranceM != toleranceM ||
      oldDelegate.target.observationId != target.observationId ||
      oldDelegate.station.id != station.id;
}
