import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../src/rust/db/models.dart';

class TopoCanvasPainter extends CustomPainter {
  final List<StationDto> stations;
  final StationDto? activeStation;
  final List<MeasuredPointDto> points;
  final Offset worldCenter;
  final double pixelsPerMeter;
  final bool isDark;

  TopoCanvasPainter({
    required this.stations,
    required this.activeStation,
    required this.points,
    required this.worldCenter,
    required this.pixelsPerMeter,
    required this.isDark,
  });

  Offset worldToScreen(double wx, double wy, Size size) {
    final sx = size.width / 2 + (wx - worldCenter.dx) * pixelsPerMeter;
    final sy = size.height / 2 - (wy - worldCenter.dy) * pixelsPerMeter;
    return Offset(sx, sy);
  }

  double _niceGridStep(double targetPixels) {
    final rawMeters = targetPixels / pixelsPerMeter;
    if (rawMeters <= 0) return 1.0;
    final exp = (math.log(rawMeters) / math.ln10).floor();
    final base = math.pow(10.0, exp).toDouble();
    final frac = rawMeters / base;
    if (frac < 1.5) return 1.0 * base;
    if (frac < 3.5) return 2.0 * base;
    if (frac < 7.5) return 5.0 * base;
    return 10.0 * base;
  }

  @override
  void paint(Canvas canvas, Size size) {
    _drawGrid(canvas, size);
    _drawSightlines(canvas, size);
    _drawPoints(canvas, size);
    _drawStations(canvas, size);
  }

  void _drawGrid(Canvas canvas, Size size) {
    final step = _niceGridStep(75.0);
    final halfW = (size.width / 2) / pixelsPerMeter;
    final halfH = (size.height / 2) / pixelsPerMeter;

    final minX = ((worldCenter.dx - halfW) / step).floor() * step;
    final maxX = ((worldCenter.dx + halfW) / step).ceil() * step;
    final minY = ((worldCenter.dy - halfH) / step).floor() * step;
    final maxY = ((worldCenter.dy + halfH) / step).ceil() * step;

    final gridPaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: 0.08)
      ..strokeWidth = 1.0;

    final labelColor =
        (isDark ? Colors.white : Colors.black).withValues(alpha: 0.45);

    for (var x = minX; x <= maxX; x += step) {
      final sx = worldToScreen(x, worldCenter.dy, size).dx;
      canvas.drawLine(Offset(sx, 0), Offset(sx, size.height), gridPaint);
      _drawText(
        canvas,
        x.toStringAsFixed(step < 1 ? 1 : 0),
        Offset(sx + 3, 4),
        labelColor,
        10,
      );
    }

    for (var y = minY; y <= maxY; y += step) {
      final sy = worldToScreen(worldCenter.dx, y, size).dy;
      canvas.drawLine(Offset(0, sy), Offset(size.width, sy), gridPaint);
      _drawText(
        canvas,
        y.toStringAsFixed(step < 1 ? 1 : 0),
        Offset(4, sy - 13),
        labelColor,
        10,
      );
    }
  }

  void _drawSightlines(Canvas canvas, Size size) {
    final active = activeStation;
    if (active == null) return;

    final stationMap = {for (final s in stations) s.id: s};
    final linePaint = Paint()
      ..color = (isDark ? Colors.lightBlueAccent : Colors.blueGrey)
          .withValues(alpha: 0.45)
      ..strokeWidth = 1.1;

    for (final pt in points) {
      final st = stationMap[pt.stationId] ?? active;
      if (st.id != active.id) continue;
      final p1 = worldToScreen(st.x, st.y, size);
      final p2 = worldToScreen(pt.x, pt.y, size);
      _drawDashedLine(canvas, p1, p2, linePaint, dash: 6, gap: 4);
    }
  }

  void _drawDashedLine(
    Canvas canvas,
    Offset start,
    Offset end,
    Paint paint, {
    double dash = 6,
    double gap = 4,
  }) {
    final delta = end - start;
    final dist = delta.distance;
    if (dist <= 0.1) return;
    final dir = delta / dist;
    double progress = 0;
    while (progress < dist) {
      final next = math.min(progress + dash, dist);
      canvas.drawLine(start + dir * progress, start + dir * next, paint);
      progress += dash + gap;
    }
  }

  void _drawPoints(Canvas canvas, Size size) {
    final crossPaint = Paint()
      ..color = isDark ? const Color(0xFF4FC3F7) : const Color(0xFF0277BD)
      ..strokeWidth = 1.6;
    final numColor = isDark ? Colors.white : const Color(0xFF111827);
    final zColor = isDark ? const Color(0xFFFFCA28) : const Color(0xFFBF360C);

    for (final pt in points) {
      final pos = worldToScreen(pt.x, pt.y, size);
      const r = 5.0;
      canvas.drawLine(
        Offset(pos.dx - r, pos.dy),
        Offset(pos.dx + r, pos.dy),
        crossPaint,
      );
      canvas.drawLine(
        Offset(pos.dx, pos.dy - r),
        Offset(pos.dx, pos.dy + r),
        crossPaint,
      );

      final label = pt.code.isEmpty
          ? pt.pointNumber
          : '${pt.pointNumber} [${pt.code}]';
      _drawText(canvas, label, Offset(pos.dx + 7, pos.dy - 12), numColor, 11,
          bold: true);
      _drawText(
        canvas,
        'Z ${pt.z.toStringAsFixed(2)}',
        Offset(pos.dx + 7, pos.dy + 1),
        zColor,
        10,
      );
    }
  }

  void _drawStations(Canvas canvas, Size size) {
    final fillPaint = Paint()
      ..color = const Color(0xFFD32F2F)
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = isDark ? Colors.white : Colors.black87
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final activeRing = Paint()
      ..color = const Color(0xFFFFB300)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;

    for (final s in stations) {
      final c = worldToScreen(s.x, s.y, size);
      const radius = 8.0;
      final path = Path()
        ..moveTo(c.dx, c.dy - radius)
        ..lineTo(c.dx - radius * 0.86, c.dy + radius * 0.65)
        ..lineTo(c.dx + radius * 0.86, c.dy + radius * 0.65)
        ..close();

      canvas.drawPath(path, fillPaint);
      canvas.drawPath(path, strokePaint);

      if (activeStation?.id == s.id) {
        canvas.drawCircle(c, 13, activeRing);
      }

      _drawText(
        canvas,
        s.name,
        Offset(c.dx + 12, c.dy - 7),
        const Color(0xFFEF5350),
        12,
        bold: true,
      );
    }
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset offset,
    Color color,
    double fontSize, {
    bool bold = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: bold ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant TopoCanvasPainter oldDelegate) {
    return oldDelegate.stations != stations ||
        oldDelegate.activeStation != activeStation ||
        oldDelegate.points != points ||
        oldDelegate.worldCenter != worldCenter ||
        oldDelegate.pixelsPerMeter != pixelsPerMeter ||
        oldDelegate.isDark != isDark;
  }
}
