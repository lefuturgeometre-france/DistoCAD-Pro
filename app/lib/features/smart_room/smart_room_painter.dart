import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../src/rust/db/models.dart';
import '../../src/rust/math/smart_room.dart';
import '../settings/settings_service.dart';
import 'smart_room_models.dart';

class SmartRoomPainter extends CustomPainter {
  final List<SmartRoomModel> rooms;
  final Map<String, RoomMetricsDto> metricsByRoom;
  final List<SmartRoomWallModel> guidedPreviewWalls;
  final double guidedClosureErrMm;
  final double? nextPreviewHeadingDeg;
  final List<Offset> activeSketchVertices;
  final Offset? hoverSketchWorld;
  final List<MeasuredPointDto> p2pOverlayPoints;
  final bool showP2PLayer;
  final bool showSmartRoomLayer;
  final bool showPlanSimpleLayer;
  final String? selectedRoomId;
  final int? selectedWallIndex;
  final double scale; // px per meter
  final Offset pan;
  final bool dark;

  SmartRoomPainter({
    required this.rooms,
    required this.metricsByRoom,
    this.guidedPreviewWalls = const [],
    this.guidedClosureErrMm = 0.0,
    this.nextPreviewHeadingDeg,
    required this.activeSketchVertices,
    this.hoverSketchWorld,
    required this.p2pOverlayPoints,
    required this.showP2PLayer,
    required this.showSmartRoomLayer,
    required this.showPlanSimpleLayer,
    required this.selectedRoomId,
    required this.selectedWallIndex,
    required this.scale,
    required this.pan,
    required this.dark,
  });

  Offset _toScreen(double wx, double wy, Size size) {
    return Offset(
      size.width / 2 + pan.dx + wx * scale,
      size.height / 2 + pan.dy - wy * scale,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Background grid (1 m)
    final gridPaint = Paint()
      ..color = (dark ? Colors.white : Colors.black).withValues(alpha: 0.07)
      ..strokeWidth = 1;
    final stepPx = scale.clamp(12.0, 200.0);
    final ox = (size.width / 2 + pan.dx) % stepPx;
    final oy = (size.height / 2 + pan.dy) % stepPx;
    for (double x = ox; x < size.width; x += stepPx) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = oy; y < size.height; y += stepPx) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Optional P2P overlay layer
    if (showP2PLayer && p2pOverlayPoints.isNotEmpty) {
      final ptPaint = Paint()..color = Colors.amber.withValues(alpha: 0.8);
      for (final p in p2pOverlayPoints) {
        final s = _toScreen(p.x - 1000.0, p.y - 1000.0, size);
        canvas.drawCircle(s, 3.5, ptPaint);
      }
    }

    final settings = SettingsService.instance;

    // Rooms
    for (final room in rooms) {
      if (room.layerType == 'smart_room' && !showSmartRoomLayer) continue;
      if (room.layerType == 'plan_simple' && !showPlanSimpleLayer) continue;
      if (room.walls.isEmpty) continue;

      final isSelectedRoom = room.id == selectedRoomId;
      final fillPath = Path();
      for (int i = 0; i < room.walls.length; i++) {
        final w = room.walls[i];
        final p1 = _toScreen(w.x1, w.y1, size);
        if (i == 0) fillPath.moveTo(p1.dx, p1.dy);
        final p2 = _toScreen(w.x2, w.y2, size);
        fillPath.lineTo(p2.dx, p2.dy);
      }
      fillPath.close();

      canvas.drawPath(
        fillPath,
        Paint()
          ..color = (room.layerType == 'plan_simple'
                  ? Colors.teal
                  : Colors.cyan)
              .withValues(alpha: isSelectedRoom ? 0.14 : 0.06)
          ..style = PaintingStyle.fill,
      );

      // Draw walls & openings
      for (int i = 0; i < room.walls.length; i++) {
        final w = room.walls[i];
        final p1 = _toScreen(w.x1, w.y1, size);
        final p2 = _toScreen(w.x2, w.y2, size);
        final isSelWall = isSelectedRoom && selectedWallIndex == i;

        final wallPaint = Paint()
          ..color = isSelWall
              ? Colors.amberAccent
              : (w.isMeasured
                  ? (dark ? Colors.white : Colors.black87)
                  : Colors.orangeAccent)
          ..strokeWidth = (w.thicknessM * scale).clamp(3.0, 14.0)
          ..strokeCap = StrokeCap.round;

        canvas.drawLine(p1, p2, wallPaint);

        // Wall length label
        final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);
        final lenText = settings.formatLength(w.lengthM);
        _drawText(
          canvas,
          w.note.isNotEmpty ? '$lenText 📝' : lenText,
          mid + const Offset(0, -12),
          color: isSelWall
              ? Colors.amberAccent
              : (dark ? Colors.cyanAccent : Colors.blue.shade900),
          fontSize: 11,
          bold: true,
        );

        // Openings (doors, windows, remarks)
        final wallLen = w.lengthM;
        if (wallLen > 1e-4) {
          final ux = (p2.dx - p1.dx) / wallLen;
          final uy = (p2.dy - p1.dy) / wallLen;
          final nx = -uy;
          final ny = ux;
          for (final op in w.openings) {
            final t0 = op.offsetFromStartM.clamp(0.0, wallLen);
            final t1 = (op.offsetFromStartM + op.widthM).clamp(0.0, wallLen);
            final o1 = Offset(p1.dx + ux * t0, p1.dy + uy * t0);
            final o2 = Offset(p1.dx + ux * t1, p1.dy + uy * t1);

            if (op.kind.startsWith('door')) {
              canvas.drawLine(
                o1,
                o2,
                Paint()
                  ..color = dark ? const Color(0xFF0F172A) : Colors.white
                  ..strokeWidth = 6,
              );
              final rPx = (op.widthM * scale).clamp(8.0, 120.0);
              final sign = op.swingInward ? 1.0 : -1.0;
              final hinge = op.hingeLeft ? o1 : o2;
              final leafEnd = Offset(
                hinge.dx + (nx / scale) * sign * rPx,
                hinge.dy + (ny / scale) * sign * rPx,
              );
              canvas.drawLine(
                hinge,
                leafEnd,
                Paint()
                  ..color = Colors.lightGreenAccent
                  ..strokeWidth = 2,
              );
            } else if (op.kind == 'window' || op.kind == 'bay_window') {
              canvas.drawLine(
                o1,
                o2,
                Paint()
                  ..color = Colors.lightBlueAccent
                  ..strokeWidth = 5,
              );
            } else {
              // Remark pin
              canvas.drawCircle(
                o1,
                5,
                Paint()..color = Colors.pinkAccent,
              );
              _drawText(canvas, op.label, o1 + const Offset(6, -6),
                  color: Colors.pinkAccent, fontSize: 10);
            }
          }
        }
      }

      // Diagonals
      for (final d in room.diagonals) {
        if (d.fromCorner >= room.walls.length ||
            d.toCorner >= room.walls.length) {
          continue;
        }
        final a = room.walls[d.fromCorner];
        final b = room.walls[d.toCorner];
        final pa = _toScreen(a.x1, a.y1, size);
        final pb = _toScreen(b.x1, b.y1, size);
        _drawDashedLine(
          canvas,
          pa,
          pb,
          Paint()
            ..color = Colors.purpleAccent
            ..strokeWidth = 2.0,
        );
        final midD = Offset((pa.dx + pb.dx) / 2, (pa.dy + pb.dy) / 2);
        final sign = d.errorMm >= 0 ? '+' : '';
        _drawText(
          canvas,
          '${d.id}: ${settings.formatLength(d.measuredLengthM)} ($sign${d.errorMm.toStringAsFixed(1)} mm)',
          midD,
          color: Colors.purpleAccent,
          fontSize: 10.5,
          bold: true,
        );
      }

      // Room centroid label + metrics
      double cx = 0, cy = 0;
      for (final w in room.walls) {
        cx += w.x1;
        cy += w.y1;
      }
      cx /= room.walls.length;
      cy /= room.walls.length;
      final center = _toScreen(cx, cy, size);
      final metrics = metricsByRoom[room.id];
      final summary = metrics == null
          ? room.name
          : '${room.name}\n${settings.formatArea(metrics.floorAreaM2)}\nCarrez: ${settings.formatArea(metrics.carrezAreaM2)}';
      _drawText(
        canvas,
        summary,
        center,
        color: dark ? Colors.white : Colors.black87,
        fontSize: 11.5,
        bold: true,
        alignCenter: true,
      );
    }

    // Active Smart Room guided preview walls + dashed closure line
    if (guidedPreviewWalls.isNotEmpty) {
      final gp = Paint()
        ..color = Colors.cyanAccent
        ..strokeWidth = 4.0
        ..strokeCap = StrokeCap.round;
      for (int i = 0; i < guidedPreviewWalls.length; i++) {
        final w = guidedPreviewWalls[i];
        final p1 = _toScreen(w.x1, w.y1, size);
        final p2 = _toScreen(w.x2, w.y2, size);
        canvas.drawLine(p1, p2, gp);
        canvas.drawCircle(p1, 4.5, Paint()..color = Colors.white);
        final mid = Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2);
        _drawText(
          canvas,
          'M${i + 1}: ${settings.formatLength(w.lengthM)}',
          mid + const Offset(0, -14),
          color: Colors.cyanAccent,
          fontSize: 11,
          bold: true,
        );
      }
      final lastEnd = _toScreen(
          guidedPreviewWalls.last.x2, guidedPreviewWalls.last.y2, size);
      canvas.drawCircle(lastEnd, 5, Paint()..color = Colors.amberAccent);

      if (guidedPreviewWalls.length >= 3) {
        final firstStart = _toScreen(
            guidedPreviewWalls.first.x1, guidedPreviewWalls.first.y1, size);
        _drawDashedLine(
          canvas,
          lastEnd,
          firstStart,
          Paint()
            ..color = Colors.amberAccent
            ..strokeWidth = 2.0,
        );
        final midClose = Offset(
            (lastEnd.dx + firstStart.dx) / 2, (lastEnd.dy + firstStart.dy) / 2);
        _drawText(
          canvas,
          'Fermeture (${guidedClosureErrMm.toStringAsFixed(0)} mm)',
          midClose + const Offset(0, 10),
          color: Colors.amberAccent,
          fontSize: 10.5,
          bold: true,
        );
      }
    }

    // Live next-wall direction preview arrow (Smart Room)
    if (nextPreviewHeadingDeg != null) {
      final startW = guidedPreviewWalls.isNotEmpty
          ? Offset(guidedPreviewWalls.last.x2, guidedPreviewWalls.last.y2)
          : Offset.zero;
      final rad = nextPreviewHeadingDeg! * math.pi / 180.0;
      final endW = Offset(
        startW.dx + 1.5 * math.sin(rad),
        startW.dy + 1.5 * math.cos(rad),
      );
      final p1 = _toScreen(startW.dx, startW.dy, size);
      final p2 = _toScreen(endW.dx, endW.dy, size);
      _drawDashedLine(
        canvas,
        p1,
        p2,
        Paint()
          ..color = Colors.lightGreenAccent
          ..strokeWidth = 2.5,
      );
      final dir = (p2 - p1);
      final dLen = dir.distance;
      if (dLen > 8) {
        final u = dir / dLen;
        final perp = Offset(-u.dy, u.dx);
        canvas.drawLine(p2, p2 - u * 10 + perp * 6,
            Paint()..color = Colors.lightGreenAccent..strokeWidth = 2.5);
        canvas.drawLine(p2, p2 - u * 10 - perp * 6,
            Paint()..color = Colors.lightGreenAccent..strokeWidth = 2.5);
      }
      _drawText(
        canvas,
        'Prochain mur',
        p2 + const Offset(6, -6),
        color: Colors.lightGreenAccent,
        fontSize: 10,
        bold: true,
      );
    }

    // Active Plan Simple sketch vertices + live hover guide
    if (activeSketchVertices.isNotEmpty) {
      final p = Paint()
        ..color = Colors.tealAccent
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke;
      for (int i = 0; i < activeSketchVertices.length; i++) {
        final s = _toScreen(
            activeSketchVertices[i].dx, activeSketchVertices[i].dy, size);
        canvas.drawCircle(s, 5, Paint()..color = Colors.tealAccent);
        if (i > 0) {
          final prev = _toScreen(activeSketchVertices[i - 1].dx,
              activeSketchVertices[i - 1].dy, size);
          canvas.drawLine(prev, s, p);
        }
      }
      if (hoverSketchWorld != null) {
        final lastW = activeSketchVertices.last;
        final s1 = _toScreen(lastW.dx, lastW.dy, size);
        final s2 = _toScreen(hoverSketchWorld!.dx, hoverSketchWorld!.dy, size);
        _drawDashedLine(
          canvas,
          s1,
          s2,
          Paint()
            ..color = Colors.tealAccent.withValues(alpha: 0.7)
            ..strokeWidth = 1.8,
        );
        final segLen = (hoverSketchWorld! - lastW).distance;
        final angDeg =
            (math.atan2(hoverSketchWorld!.dx - lastW.dx,
                    hoverSketchWorld!.dy - lastW.dy) *
                180.0 /
                math.pi) %
                360.0;
        _drawText(
          canvas,
          '${settings.formatLength(segLen)} (${angDeg.toStringAsFixed(0)}°)',
          Offset((s1.dx + s2.dx) / 2, (s1.dy + s2.dy) / 2) +
              const Offset(6, -12),
          color: Colors.tealAccent,
          fontSize: 11,
          bold: true,
        );
      }
    }
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset pos, {
    required Color color,
    double fontSize = 11,
    bool bold = false,
    bool alignCenter = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        ),
      ),
      textAlign: alignCenter ? TextAlign.center : TextAlign.left,
      textDirection: TextDirection.ltr,
    )..layout();
    final drawAt = alignCenter
        ? pos - Offset(tp.width / 2, tp.height / 2)
        : pos;
    tp.paint(canvas, drawAt);
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    final total = (b - a).distance;
    if (total < 1e-3) return;
    const dash = 7.0;
    const gap = 5.0;
    final dir = (b - a) / total;
    double dist = 0.0;
    while (dist < total) {
      final p1 = a + dir * dist;
      final p2 = a + dir * math.min(dist + dash, total);
      canvas.drawLine(p1, p2, paint);
      dist += dash + gap;
    }
  }

  @override
  bool shouldRepaint(covariant SmartRoomPainter old) => true;
}

double snapAngle45Deg(double dx, double dy) {
  final angle = math.atan2(dy, dx);
  const step = math.pi / 4.0;
  return (angle / step).round() * step;
}
