import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../src/rust/db/models.dart';
import '../../src/rust/math/smart_room.dart';
import '../settings/settings_service.dart';
import 'smart_room_models.dart';

class SnapGuide {
  final Offset fromWorld;
  final Offset toWorld;
  final Offset? snapPointWorld;

  const SnapGuide({
    required this.fromWorld,
    required this.toWorld,
    this.snapPointWorld,
  });
}

class SmartRoomPainter extends CustomPainter {
  final List<SmartRoomModel> rooms;
  final Map<String, RoomMetricsDto> metricsByRoom;
  final List<SmartRoomWallModel> guidedPreviewWalls;
  final double guidedClosureErrMm;
  final double? nextPreviewHeadingDeg;
  final Offset? guidedOrigin;
  final List<Offset> activeSketchVertices;
  final Offset? hoverSketchWorld;
  final List<SnapGuide> snapGuides;
  final List<MeasuredPointDto> p2pOverlayPoints;
  final bool showP2PLayer;
  final bool showSmartRoomLayer;
  final bool showPlanSimpleLayer;
  final String? selectedRoomId;
  final Set<String> selectedRoomIds;
  final int? selectedWallIndex;
  final int? selectedOpeningIndex;
  final Rect? marqueeScreenRect;
  final double scale; // px per meter
  final Offset pan;
  final bool dark;

  SmartRoomPainter({
    required this.rooms,
    required this.metricsByRoom,
    this.guidedPreviewWalls = const [],
    this.guidedClosureErrMm = 0.0,
    this.nextPreviewHeadingDeg,
    this.guidedOrigin,
    required this.activeSketchVertices,
    this.hoverSketchWorld,
    this.snapGuides = const [],
    required this.p2pOverlayPoints,
    required this.showP2PLayer,
    required this.showSmartRoomLayer,
    required this.showPlanSimpleLayer,
    required this.selectedRoomId,
    this.selectedRoomIds = const {},
    required this.selectedWallIndex,
    this.selectedOpeningIndex,
    this.marqueeScreenRect,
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

      final isSelectedRoom =
          room.id == selectedRoomId || selectedRoomIds.contains(room.id);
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

      // Draw architectural walls & openings
      final bgColor = dark ? const Color(0xFF0B131E) : Colors.grey.shade100;
      for (int i = 0; i < room.walls.length; i++) {
        final w = room.walls[i];
        final p1 = _toScreen(w.x1, w.y1, size);
        final p2 = _toScreen(w.x2, w.y2, size);
        final isSelWall = isSelectedRoom && selectedWallIndex == i;
        final seg = p2 - p1;
        final segPx = seg.distance;
        final thickPx = (w.thicknessM * scale).clamp(4.0, 24.0);

        if (segPx > 1e-2) {
          final u = seg / segPx;
          final n = Offset(-u.dy, u.dx);
          final halfT = thickPx / 2.0;

          final wallQuad = Path()
            ..moveTo(p1.dx + n.dx * halfT, p1.dy + n.dy * halfT)
            ..lineTo(p2.dx + n.dx * halfT, p2.dy + n.dy * halfT)
            ..lineTo(p2.dx - n.dx * halfT, p2.dy - n.dy * halfT)
            ..lineTo(p1.dx - n.dx * halfT, p1.dy - n.dy * halfT)
            ..close();

          final fillCol = isSelWall
              ? Colors.amber.withValues(alpha: 0.45)
              : (w.wallType == 'cloison'
                  ? (dark
                      ? Colors.blueGrey.shade400
                      : Colors.blueGrey.shade300)
                  : (dark ? const Color(0xFFCBD5E1) : const Color(0xFF1E293B)));
          canvas.drawPath(
              wallQuad,
              Paint()
                ..color = fillCol
                ..style = PaintingStyle.fill);
          canvas.drawPath(
            wallQuad,
            Paint()
              ..color = isSelWall
                  ? Colors.amberAccent
                  : (w.isMeasured
                      ? (dark ? Colors.white : Colors.black87)
                      : Colors.orangeAccent)
              ..strokeWidth = isSelWall ? 2.0 : 1.2
              ..style = PaintingStyle.stroke,
          );

          // Architectural exterior dimension line with tick marks
          final dimOffset = n * (halfT + 14.0);
          final d1 = p1 + dimOffset;
          final d2 = p2 + dimOffset;
          final dimPaint = Paint()
            ..color = (isSelWall
                    ? Colors.amberAccent
                    : (dark ? Colors.cyanAccent : Colors.blue.shade800))
                .withValues(alpha: 0.75)
            ..strokeWidth = 1.0;
          canvas.drawLine(d1, d2, dimPaint);
          canvas.drawLine(d1 - n * 4, d1 + n * 4, dimPaint);
          canvas.drawLine(d2 - n * 4, d2 + n * 4, dimPaint);

          final lenText = settings.formatLength(w.lengthM);
          _drawText(
            canvas,
            w.isLocked ? '$lenText 🔒' : lenText,
            Offset((d1.dx + d2.dx) / 2, (d1.dy + d2.dy) / 2) + n * 10.0,
            color: isSelWall
                ? Colors.amberAccent
                : (dark ? Colors.cyanAccent : Colors.blue.shade900),
            fontSize: 10.5,
            bold: true,
            alignCenter: true,
          );

          // Openings (architectural door swing arcs, multi-pane windows, live sub-dimensions)
          final wallLen = w.lengthM;
          if (wallLen > 1e-4 && w.openings.isNotEmpty) {
            final sortedOps = List<SmartRoomOpeningModel>.from(w.openings)
              ..sort((a, b) => a.offsetFromStartM.compareTo(b.offsetFromStartM));

            // Leica-style sub-dimension chain (left dist | opening width | right dist)
            final subOffset = n * (halfT + 28.0);
            final subPaint = Paint()
              ..color = (dark ? Colors.white70 : Colors.black54)
              ..strokeWidth = 0.9;
            final breaks = <double>[0.0];
            for (final op in sortedOps) {
              final s0 = op.offsetFromStartM.clamp(0.0, wallLen);
              final s1 = (op.offsetFromStartM + op.widthM).clamp(0.0, wallLen);
              if (s0 > breaks.last + 0.01) breaks.add(s0);
              if (s1 > breaks.last + 0.01) breaks.add(s1);
            }
            if (wallLen > breaks.last + 0.01) breaks.add(wallLen);
            for (int k = 0; k < breaks.length - 1; k++) {
              final b0 = breaks[k];
              final b1 = breaks[k + 1];
              final segM = b1 - b0;
              if (segM < 0.02) continue;
              final sp1 = p1 + u * (b0 * scale) + subOffset;
              final sp2 = p1 + u * (b1 * scale) + subOffset;
              canvas.drawLine(sp1, sp2, subPaint);
              canvas.drawLine(sp1 - n * 3, sp1 + n * 3, subPaint);
              canvas.drawLine(sp2 - n * 3, sp2 + n * 3, subPaint);
              _drawText(
                canvas,
                settings.formatLength(segM),
                Offset((sp1.dx + sp2.dx) / 2, (sp1.dy + sp2.dy) / 2) + n * 9.0,
                color: dark ? Colors.amber.shade200 : Colors.grey.shade800,
                fontSize: 9.0,
                bold: true,
                alignCenter: true,
              );
            }

            for (int oi = 0; oi < w.openings.length; oi++) {
              final op = w.openings[oi];
              final isSelOp = isSelWall && selectedOpeningIndex == oi;
              final t0 = op.offsetFromStartM.clamp(0.0, wallLen);
              final t1 = (op.offsetFromStartM + op.widthM).clamp(0.0, wallLen);
              final o1 = p1 + u * (t0 * scale);
              final o2 = p1 + u * (t1 * scale);

              if (op.kind.startsWith('door')) {
                canvas.drawLine(
                  o1,
                  o2,
                  Paint()
                    ..color = bgColor
                    ..strokeWidth = thickPx + 2.0,
                );
                final rPx = ((t1 - t0) * scale).clamp(8.0, 140.0);
                final sign = op.swingInward ? 1.0 : -1.0;
                final doorPaint = Paint()
                  ..color = isSelOp
                      ? Colors.amberAccent
                      : (dark ? Colors.lightGreenAccent : Colors.green.shade800)
                  ..strokeWidth = isSelOp ? 2.5 : 1.8
                  ..style = PaintingStyle.stroke;

                if (op.openingType == 'coulissante' ||
                    op.kind == 'door_sliding') {
                  canvas.drawLine(
                    o1 + n * (halfT * 0.4),
                    o2 + n * (halfT * 0.4),
                    doorPaint..strokeWidth = 2.5,
                  );
                } else if (op.paneCount >= 2 || op.kind == 'door_double') {
                  final halfR = rPx / 2.0;
                  final midO =
                      Offset((o1.dx + o2.dx) / 2, (o1.dy + o2.dy) / 2);
                  _drawDoorSwing(canvas, o1, midO, n * sign, halfR, doorPaint);
                  _drawDoorSwing(canvas, o2, midO, n * sign, halfR, doorPaint);
                } else {
                  final hinge = op.hingeLeft ? o1 : o2;
                  final latch = op.hingeLeft ? o2 : o1;
                  _drawDoorSwing(canvas, hinge, latch, n * sign, rPx, doorPaint);
                }
              } else if (op.kind == 'opening') {
                // Archway / wall opening without door or window
                canvas.drawLine(
                  o1,
                  o2,
                  Paint()
                    ..color = bgColor
                    ..strokeWidth = thickPx + 2.0,
                );
                final opPaint = Paint()
                  ..color = isSelOp ? Colors.amberAccent : Colors.orangeAccent
                  ..strokeWidth = 1.6;
                canvas.drawLine(o1 + n * halfT, o1 - n * halfT, opPaint);
                canvas.drawLine(o2 + n * halfT, o2 - n * halfT, opPaint);
                _drawDashedLine(canvas, o1, o2, opPaint..strokeWidth = 1.2);
              } else {
                canvas.drawLine(
                  o1,
                  o2,
                  Paint()
                    ..color = bgColor
                    ..strokeWidth = thickPx + 1.5,
                );
                final winPaint = Paint()
                  ..color = isSelOp
                      ? Colors.amberAccent
                      : (dark ? Colors.lightBlueAccent : Colors.blue.shade700)
                  ..strokeWidth = isSelOp ? 2.2 : 1.5;
                canvas.drawLine(
                    o1 + n * (halfT * 0.45), o2 + n * (halfT * 0.45), winPaint);
                canvas.drawLine(
                    o1 - n * (halfT * 0.45), o2 - n * (halfT * 0.45), winPaint);
                final panes = op.paneCount.clamp(1, 4);
                for (int p = 0; p <= panes; p++) {
                  final mp = o1 + (o2 - o1) * (p / panes);
                  canvas.drawLine(mp + n * halfT, mp - n * halfT, winPaint);
                }
              }
            }
          }
        }
      }

      // Corner handles on selected room (for dragging vertices)
      if (isSelectedRoom) {
        for (final w in room.walls) {
          final c = _toScreen(w.x1, w.y1, size);
          canvas.drawCircle(c, 5.5, Paint()..color = Colors.amberAccent);
          canvas.drawCircle(
            c,
            5.5,
            Paint()
              ..color = Colors.black87
              ..strokeWidth = 1.5
              ..style = PaintingStyle.stroke,
          );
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

      // Free notes on the plan (draggable, Leica PDF style)
      for (final fn in room.freeNotes) {
        final np = _toScreen(fn.x, fn.y, size);
        canvas.drawCircle(np, 3.5, Paint()..color = Colors.amberAccent);
        _drawText(
          canvas,
          fn.text,
          np + const Offset(6, -8),
          color: dark ? Colors.amber.shade100 : Colors.black87,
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

    // Movable Smart Room origin crosshair handle
    if (guidedOrigin != null) {
      final og = _toScreen(guidedOrigin!.dx, guidedOrigin!.dy, size);
      final ogPaint = Paint()
        ..color = Colors.lightGreenAccent
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke;
      canvas.drawCircle(og, 9.0, ogPaint);
      canvas.drawLine(og + const Offset(-13, 0), og + const Offset(13, 0), ogPaint);
      canvas.drawLine(og + const Offset(0, -13), og + const Offset(0, 13), ogPaint);
      _drawText(
        canvas,
        'Origine',
        og + const Offset(12, -14),
        color: Colors.lightGreenAccent,
        fontSize: 10,
        bold: true,
      );
    }

    // Live next-wall direction preview arrow (Smart Room)
    if (nextPreviewHeadingDeg != null) {
      final startW = guidedPreviewWalls.isNotEmpty
          ? Offset(guidedPreviewWalls.last.x2, guidedPreviewWalls.last.y2)
          : (guidedOrigin ?? Offset.zero);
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

    // Magnetic snap alignment guides
    for (final g in snapGuides) {
      final s1 = _toScreen(g.fromWorld.dx, g.fromWorld.dy, size);
      final s2 = _toScreen(g.toWorld.dx, g.toWorld.dy, size);
      _drawDashedLine(
        canvas,
        s1,
        s2,
        Paint()
          ..color = Colors.cyanAccent
          ..strokeWidth = 1.6,
      );
      if (g.snapPointWorld != null) {
        final sp = _toScreen(g.snapPointWorld!.dx, g.snapPointWorld!.dy, size);
        canvas.drawCircle(
          sp,
          8.0,
          Paint()
            ..color = Colors.amberAccent
            ..strokeWidth = 2.0
            ..style = PaintingStyle.stroke,
        );
      }
    }

    // Marquee multi-selection box
    if (marqueeScreenRect != null) {
      canvas.drawRect(
        marqueeScreenRect!,
        Paint()..color = Colors.cyanAccent.withValues(alpha: 0.14),
      );
      canvas.drawRect(
        marqueeScreenRect!,
        Paint()
          ..color = Colors.cyanAccent
          ..strokeWidth = 1.5
          ..style = PaintingStyle.stroke,
      );
    }
  }

  void _drawDoorSwing(
    Canvas canvas,
    Offset hinge,
    Offset latch,
    Offset normalDir,
    double radiusPx,
    Paint paint,
  ) {
    final openEnd = hinge + normalDir * radiusPx;
    canvas.drawLine(hinge, openEnd, paint);
    final aStart = math.atan2(latch.dy - hinge.dy, latch.dx - hinge.dx);
    final aEnd = math.atan2(openEnd.dy - hinge.dy, openEnd.dx - hinge.dx);
    var sweep = aEnd - aStart;
    while (sweep > math.pi) {
      sweep -= 2 * math.pi;
    }
    while (sweep < -math.pi) {
      sweep += 2 * math.pi;
    }
    canvas.drawArc(
      Rect.fromCircle(center: hinge, radius: radiusPx),
      aStart,
      sweep,
      false,
      paint..strokeWidth = 1.2,
    );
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
