import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../../src/rust/coding/parser.dart';
import '../../src/rust/db/models.dart';
import '../../src/rust/importers/dxf_importer.dart';
import '../../src/rust/math/facade.dart';

class TopoCanvasPainter extends CustomPainter {
  final List<StationDto> stations;
  final StationDto? activeStation;
  final List<MeasuredPointDto> points;
  final List<ManualEntityDto> manualEntities;
  final List<UnderlayDto> underlays;
  final double underlayOpacity;
  final bool underlayGreyscale;
  final CadSceneDto cadScene;
  final Set<String> hiddenLayers;
  final int? selectedPointId;
  final List<int> manualConnectIds;
  final bool isFacadeMode;
  final List<FacadeProjectedPointDto> facadePoints;
  final bool showFacadeDepth;
  final bool isMeasure2Pts;
  final ({double area, double perimeter, double cx, double cy})? areaBadge;
  final Offset worldCenter;
  final double pixelsPerMeter;
  final bool isDark;
  final bool isSunlight;
  final ({double x, double y, double z})? liveLaserPoint;
  final FacadePlaneDto? facadePlane;
  final double stationPreviewRotationRad;

  TopoCanvasPainter({
    required this.stations,
    required this.activeStation,
    required this.points,
    required this.manualEntities,
    this.underlays = const [],
    this.underlayOpacity = 0.45,
    this.underlayGreyscale = true,
    required this.cadScene,
    required this.hiddenLayers,
    required this.selectedPointId,
    required this.manualConnectIds,
    required this.isFacadeMode,
    required this.facadePoints,
    required this.showFacadeDepth,
    required this.isMeasure2Pts,
    required this.areaBadge,
    required this.worldCenter,
    required this.pixelsPerMeter,
    required this.isDark,
    this.isSunlight = false,
    this.liveLaserPoint,
    this.facadePlane,
    this.stationPreviewRotationRad = 0.0,
  });

  bool _visible(String layer) => !hiddenLayers.contains(layer);

  bool _inScreenBounds(Offset p, Size size, {double margin = 40}) {
    return p.dx >= -margin &&
        p.dx <= size.width + margin &&
        p.dy >= -margin &&
        p.dy <= size.height + margin;
  }

  Rect _visibleWorldRect(Size size) {
    final halfW = (size.width / 2) / pixelsPerMeter + 5.0;
    final halfH = (size.height / 2) / pixelsPerMeter + 5.0;
    return Rect.fromLTRB(
      worldCenter.dx - halfW,
      worldCenter.dy - halfH,
      worldCenter.dx + halfW,
      worldCenter.dy + halfH,
    );
  }

  Offset worldToScreen(double wx, double wy, Size size) {
    final sx = size.width / 2 + (wx - worldCenter.dx) * pixelsPerMeter;
    final sy = size.height / 2 - (wy - worldCenter.dy) * pixelsPerMeter;
    return Offset(sx, sy);
  }

  Color _parseHex(String hex) {
    final clean = hex.replaceAll('#', '');
    if (clean.length == 6) {
      return Color(int.parse('FF$clean', radix: 16));
    }
    return Colors.lightBlueAccent;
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
    if (isFacadeMode) {
      _drawFacadePoints(canvas, size);
      _drawLiveLaserCursor(canvas, size);
      return;
    }

    final bool rotateCloud =
        stationPreviewRotationRad.abs() > 1e-6 && activeStation != null;
    if (rotateCloud) {
      final pivot = worldToScreen(activeStation!.x, activeStation!.y, size);
      canvas.save();
      canvas.translate(pivot.dx, pivot.dy);
      canvas.rotate(stationPreviewRotationRad);
      canvas.translate(-pivot.dx, -pivot.dy);
    }

    if (_visible(AppConstants.sysLayerSightlines)) {
      _drawSightlines(canvas, size);
    }
    _drawUnderlays(canvas, size);
    _drawCadEntities(canvas, size);
    if (_visible(AppConstants.sysLayerManual)) {
      _drawManualEntities(canvas, size);
    }
    _drawPoints(canvas, size);
    _drawConnectPreview(canvas, size);
    _drawMeasure2PtsOverlay(canvas, size);
    _drawAreaBadgeOverlay(canvas, size);
    if (_visible(AppConstants.sysLayerStations)) {
      _drawStations(canvas, size);
    }

    if (rotateCloud) {
      canvas.restore();
    }
    _drawLiveLaserCursor(canvas, size);
  }

  void _drawLiveLaserCursor(Canvas canvas, Size size) {
    final lp = liveLaserPoint;
    if (lp == null) return;

    final Offset pos;
    if (isFacadeMode) {
      final fp = facadePlane;
      if (fp == null) return;
      final dx = lp.x - fp.originX;
      final dy = lp.y - fp.originY;
      final u = dx * fp.dirX + dy * fp.dirY;
      pos = worldToScreen(u, lp.z, size);
    } else {
      pos = worldToScreen(lp.x, lp.y, size);
      if (activeStation != null) {
        final stPos = worldToScreen(activeStation!.x, activeStation!.y, size);
        final beamPaint = Paint()
          ..color = Colors.redAccent.withValues(alpha: 0.7)
          ..strokeWidth = 1.6;
        _drawDashedLine(canvas, stPos, pos, beamPaint, dash: 8, gap: 4);
      }
    }

    final ring = Paint()
      ..color = Colors.redAccent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    final dot = Paint()
      ..color = Colors.redAccent
      ..style = PaintingStyle.fill;
    canvas.drawCircle(pos, 11, ring);
    canvas.drawCircle(pos, 3.5, dot);
    canvas.drawLine(Offset(pos.dx - 15, pos.dy), Offset(pos.dx + 15, pos.dy), ring);
    canvas.drawLine(Offset(pos.dx, pos.dy - 15), Offset(pos.dx, pos.dy + 15), ring);

    _drawText(
      canvas,
      'LASER Z:${lp.z.toStringAsFixed(2)}',
      Offset(pos.dx + 14, pos.dy - 14),
      Colors.redAccent,
      11,
      bold: true,
    );
  }

  void _drawMeasure2PtsOverlay(Canvas canvas, Size size) {
    if (!isMeasure2Pts || manualConnectIds.length != 2) return;
    final ptMap = {for (final p in points) p.observationId.toInt(): p};
    final p1 = ptMap[manualConnectIds[0]];
    final p2 = ptMap[manualConnectIds[1]];
    if (p1 == null || p2 == null) return;

    final s1 = worldToScreen(p1.x, p1.y, size);
    final s2 = worldToScreen(p2.x, p2.y, size);
    canvas.drawLine(
      s1,
      s2,
      Paint()
        ..color = Colors.cyanAccent
        ..strokeWidth = 2.4,
    );

    final dx = p2.x - p1.x;
    final dy = p2.y - p1.y;
    final dz = p2.z - p1.z;
    final dh = math.sqrt(dx * dx + dy * dy);
    final di = math.sqrt(dh * dh + dz * dz);
    var g = math.atan2(dx, dy) * 180.0 / math.pi;
    if (g < 0) g += 360.0;
    final slopePct = dh > 1e-6 ? (dz / dh) * 100.0 : 0.0;

    final mid = Offset((s1.dx + s2.dx) / 2, (s1.dy + s2.dy) / 2);
    final label =
        'Dh: ${dh.toStringAsFixed(3)} m | Di: ${di.toStringAsFixed(3)} m\n'
        'ΔZ: ${dz.toStringAsFixed(3)} m | G: ${g.toStringAsFixed(2)}° | Pente: ${slopePct.toStringAsFixed(1)}%';

    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          color: Colors.cyanAccent,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final rect = Rect.fromCenter(
      center: mid + const Offset(0, -24),
      width: tp.width + 14,
      height: tp.height + 10,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(6)),
      Paint()..color = Colors.black.withValues(alpha: 0.85),
    );
    tp.paint(canvas, Offset(rect.left + 7, rect.top + 5));
  }

  void _drawAreaBadgeOverlay(Canvas canvas, Size size) {
    final badge = areaBadge;
    if (badge == null) return;
    final c = worldToScreen(badge.cx, badge.cy, size);
    final label =
        'Surface: ${badge.area.toStringAsFixed(2)} m²\nPérimètre: ${badge.perimeter.toStringAsFixed(2)} m';
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          color: Colors.lightGreenAccent,
          fontSize: 12,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final rect = Rect.fromCenter(
      center: c,
      width: tp.width + 16,
      height: tp.height + 12,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(6)),
      Paint()..color = Colors.black.withValues(alpha: 0.85),
    );
    tp.paint(canvas, Offset(rect.left + 8, rect.top + 6));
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
        isFacadeMode
            ? 'U ${x.toStringAsFixed(step < 1 ? 1 : 0)}'
            : x.toStringAsFixed(step < 1 ? 1 : 0),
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
        isFacadeMode
            ? 'Z ${y.toStringAsFixed(step < 1 ? 1 : 1)}'
            : y.toStringAsFixed(step < 1 ? 1 : 0),
        Offset(4, sy - 13),
        labelColor,
        10,
      );
    }
  }

  void _drawFacadePoints(Canvas canvas, Size size) {
    final crossPaint = Paint()
      ..color = isDark ? const Color(0xFF4FC3F7) : const Color(0xFF0277BD)
      ..strokeWidth = 1.8;
    final numColor = isDark ? Colors.white : const Color(0xFF111827);
    final wColor = isDark ? const Color(0xFFFFCA28) : const Color(0xFFBF360C);

    for (final fp in facadePoints) {
      final pos = worldToScreen(fp.u, fp.v, size);
      const r = 5.0;
      canvas.drawLine(
          Offset(pos.dx - r, pos.dy), Offset(pos.dx + r, pos.dy), crossPaint);
      canvas.drawLine(
          Offset(pos.dx, pos.dy - r), Offset(pos.dx, pos.dy + r), crossPaint);

      final label =
          fp.code.isEmpty ? fp.pointNumber : '${fp.pointNumber} [${fp.code}]';
      _drawText(canvas, label, Offset(pos.dx + 7, pos.dy - 12), numColor, 11,
          bold: true);
      if (showFacadeDepth) {
        _drawText(
          canvas,
          'Z:${fp.v.toStringAsFixed(2)} W:${fp.w.toStringAsFixed(2)}',
          Offset(pos.dx + 7, pos.dy + 1),
          wColor,
          10,
        );
      }
    }
  }

  void _drawSightlines(Canvas canvas, Size size) {
    final active = activeStation;
    if (active == null) return;

    final stationMap = {for (final s in stations) s.id: s};
    final linePaint = Paint()
      ..color = (isDark ? Colors.lightBlueAccent : Colors.blueGrey)
          .withValues(alpha: 0.35)
      ..strokeWidth = 1.0;

    for (final pt in points) {
      final st = stationMap[pt.stationId] ?? active;
      if (st.id != active.id) continue;
      final p1 = worldToScreen(st.x, st.y, size);
      final p2 = worldToScreen(pt.x, pt.y, size);
      _drawDashedLine(canvas, p1, p2, linePaint, dash: 6, gap: 4);
    }
  }

  void _drawUnderlays(Canvas canvas, Size size) {
    if (underlays.isEmpty) return;
    final worldBounds = _visibleWorldRect(size);
    final baseColor = (isDark ? Colors.grey.shade400 : Colors.grey.shade700)
        .withValues(alpha: underlayOpacity.clamp(0.05, 1.0));
    final colorAlt = (isSunlight
            ? Colors.black
            : (isDark ? const Color(0xFF80CBC4) : const Color(0xFF00695C)))
        .withValues(alpha: underlayOpacity.clamp(0.05, 1.0));

    final paint = Paint()
      ..color = underlayGreyscale ? baseColor : colorAlt
      ..style = PaintingStyle.stroke
      ..strokeWidth = isSunlight ? 1.8 : 1.2;

    for (final u in underlays) {
      if (!_visible('UNDERLAY_${u.id}')) continue;
      for (final DxfEntityDto e in u.entities) {
        if (e.points.isEmpty) continue;
        // Quick spatial culling check
        var anyIn = false;
        for (final v in e.points) {
          if (worldBounds.contains(Offset(v.x, v.y))) {
            anyIn = true;
            break;
          }
        }
        if (!anyIn && e.kind != 'CIRCLE' && e.kind != 'ARC') continue;

        switch (e.kind) {
          case 'LINE':
          case 'POLYLINE':
            if (e.points.length < 2) break;
            final path = Path();
            final p0 = worldToScreen(e.points.first.x, e.points.first.y, size);
            path.moveTo(p0.dx, p0.dy);
            for (var i = 1; i < e.points.length; i++) {
              final p = worldToScreen(e.points[i].x, e.points[i].y, size);
              path.lineTo(p.dx, p.dy);
            }
            if (e.closed) path.close();
            canvas.drawPath(path, paint);
            break;
          case 'CIRCLE':
            final c = worldToScreen(e.points.first.x, e.points.first.y, size);
            final rPx = e.radius * pixelsPerMeter;
            if (rPx > 0.5 && _inScreenBounds(c, size, margin: rPx + 20)) {
              canvas.drawCircle(c, rPx, paint);
            }
            break;
          case 'ARC':
            final c = worldToScreen(e.points.first.x, e.points.first.y, size);
            final rPx = e.radius * pixelsPerMeter;
            if (rPx > 0.5 && _inScreenBounds(c, size, margin: rPx + 20)) {
              final sDeg = e.startAngleDeg;
              final eDeg = e.endAngleDeg;
              var sweepDeg = eDeg - sDeg;
              if (sweepDeg <= 0) sweepDeg += 360;
              canvas.drawArc(
                Rect.fromCircle(center: c, radius: rPx),
                -sDeg * math.pi / 180.0,
                -sweepDeg * math.pi / 180.0,
                false,
                paint,
              );
            }
            break;
          case 'POINT':
            final p = worldToScreen(e.points.first.x, e.points.first.y, size);
            if (_inScreenBounds(p, size)) {
              canvas.drawCircle(p, 2.5, paint);
            }
            break;
          case 'TEXT':
            final p = worldToScreen(e.points.first.x, e.points.first.y, size);
            if (_inScreenBounds(p, size) && e.text.isNotEmpty) {
              _drawText(canvas, e.text, p, paint.color, 10);
            }
            break;
        }
      }
    }
  }

  void _drawCadEntities(Canvas canvas, Size size) {
    final worldBounds = _visibleWorldRect(size);
    for (final poly in cadScene.polylines) {
      if (!_visible(poly.layerName) || poly.points.length < 2) continue;
      double minX = poly.points.first.x, maxX = minX;
      double minY = poly.points.first.y, maxY = minY;
      for (var i = 1; i < poly.points.length; i++) {
        final pt = poly.points[i];
        if (pt.x < minX) minX = pt.x;
        if (pt.x > maxX) maxX = pt.x;
        if (pt.y < minY) minY = pt.y;
        if (pt.y > maxY) maxY = pt.y;
      }
      if (!worldBounds.overlaps(Rect.fromLTRB(minX, minY, maxX, maxY))) {
        continue;
      }
      final paint = Paint()
        ..color = isSunlight ? Colors.black : _parseHex(poly.colorHex)
        ..style = PaintingStyle.stroke
        ..strokeWidth = isSunlight ? 2.8 : 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      final path = Path();
      final first =
          worldToScreen(poly.points.first.x, poly.points.first.y, size);
      path.moveTo(first.dx, first.dy);
      for (var i = 1; i < poly.points.length; i++) {
        final p = worldToScreen(poly.points[i].x, poly.points[i].y, size);
        path.lineTo(p.dx, p.dy);
      }
      if (poly.closed) {
        path.close();
      }
      canvas.drawPath(path, paint);
    }

    for (final arc in cadScene.arcs) {
      if (!_visible(arc.layerName)) continue;
      final center = worldToScreen(arc.centerX, arc.centerY, size);
      final radiusPx = arc.radius * pixelsPerMeter;
      if (radiusPx <= 0.5) continue;

      final paint = Paint()
        ..color = _parseHex(arc.colorHex)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radiusPx),
        -arc.startAngle,
        -arc.sweepAngle,
        false,
        paint,
      );
    }

    for (final sym in cadScene.symbols) {
      if (!_visible(sym.layerName)) continue;
      final center = worldToScreen(sym.x, sym.y, size);
      final radiusPx = math.max(sym.size * pixelsPerMeter * 0.5, 6.0);
      final color = _parseHex(sym.colorHex);

      final fill = Paint()
        ..color = color.withValues(alpha: 0.2)
        ..style = PaintingStyle.fill;
      final stroke = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8;

      if (sym.symbolType == 'square') {
        final rect = Rect.fromCenter(
          center: center,
          width: radiusPx * 2,
          height: radiusPx * 2,
        );
        canvas.drawRect(rect, fill);
        canvas.drawRect(rect, stroke);
      } else {
        canvas.drawCircle(center, radiusPx, fill);
        canvas.drawCircle(center, radiusPx, stroke);
      }
    }
  }

  void _drawManualEntities(Canvas canvas, Size size) {
    final ptMap = {for (final p in points) p.observationId.toInt(): p};

    for (final ent in manualEntities) {
      final color = _parseHex(ent.color);
      if (ent.entityType == 'TEXT_FREE' || ent.entityType == 'TEXT_NOTE') {
        final pos = worldToScreen(ent.x, ent.y, size);
        final tp = TextPainter(
          text: TextSpan(
            text: ent.textContent,
            style: TextStyle(
              color: color,
              fontSize: ent.fontSize.clamp(8.0, 48.0),
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: 260);

        canvas.save();
        canvas.translate(pos.dx, pos.dy);
        canvas.rotate(-ent.angleDeg * math.pi / 180.0);
        tp.paint(canvas, Offset(4, -tp.height));
        canvas.restore();
      } else if (ent.entityType == 'SITE_NOTE') {
        final pos = worldToScreen(ent.x, ent.y, size);
        final pinPaint = Paint()
          ..color = const Color(0xFFFF7043)
          ..style = PaintingStyle.fill;
        final borderPaint = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5;
        canvas.drawCircle(pos + const Offset(0, -10), 8, pinPaint);
        canvas.drawCircle(pos + const Offset(0, -10), 8, borderPaint);
        canvas.drawLine(pos, pos + const Offset(0, -3), pinPaint..strokeWidth = 2);
        _drawText(canvas, '!', pos + const Offset(-2.5, -17), Colors.white, 11,
            bold: true);
      } else if (ent.entityType == 'ARC_3PTS') {
        final ids = (jsonDecode(ent.pointIdsJson) as List)
            .map((e) => (e as num).toInt())
            .toList();
        if (ids.length == 3) {
          final p1 = ptMap[ids[0]];
          final p2 = ptMap[ids[1]];
          final p3 = ptMap[ids[2]];
          if (p1 != null && p2 != null && p3 != null) {
            final d = 2.0 *
                (p1.x * (p2.y - p3.y) +
                    p2.x * (p3.y - p1.y) +
                    p3.x * (p1.y - p2.y));
            if (d.abs() > 1e-9) {
              final p1Sq = p1.x * p1.x + p1.y * p1.y;
              final p2Sq = p2.x * p2.x + p2.y * p2.y;
              final p3Sq = p3.x * p3.x + p3.y * p3.y;
              final ux = (p1Sq * (p2.y - p3.y) +
                      p2Sq * (p3.y - p1.y) +
                      p3Sq * (p1.y - p2.y)) /
                  d;
              final uy = (p1Sq * (p3.x - p2.x) +
                      p2Sq * (p1.x - p3.x) +
                      p3Sq * (p2.x - p1.x)) /
                  d;
              final radius =
                  math.sqrt(math.pow(p1.x - ux, 2) + math.pow(p1.y - uy, 2));
              final a1 = math.atan2(p1.y - uy, p1.x - ux);
              final a2 = math.atan2(p2.y - uy, p2.x - ux);
              final a3 = math.atan2(p3.y - uy, p3.x - ux);
              double norm(double a) {
                var r = a % (math.pi * 2);
                if (r < 0) r += math.pi * 2;
                return r;
              }

              final ccw12 = norm(a2 - a1);
              final ccw13 = norm(a3 - a1);
              final sweep = ccw12 <= ccw13 ? ccw13 : ccw13 - math.pi * 2;
              final center = worldToScreen(ux, uy, size);
              final rPx = radius * pixelsPerMeter;
              if (rPx > 0.5) {
                canvas.drawArc(
                  Rect.fromCircle(center: center, radius: rPx),
                  -a1,
                  -sweep,
                  false,
                  Paint()
                    ..color = color
                    ..style = PaintingStyle.stroke
                    ..strokeWidth = 2.2,
                );
              }
            }
          }
        }
      } else {
        final ids = (jsonDecode(ent.pointIdsJson) as List)
            .map((e) => (e as num).toInt())
            .toList();
        if (ids.length < 2) continue;
        final paint = Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0;

        final path = Path();
        var started = false;
        for (final id in ids) {
          final p = ptMap[id];
          if (p == null) continue;
          final s = worldToScreen(p.x, p.y, size);
          if (!started) {
            path.moveTo(s.dx, s.dy);
            started = true;
          } else {
            path.lineTo(s.dx, s.dy);
          }
        }
        if (started) canvas.drawPath(path, paint);
      }
    }
  }

  void _drawConnectPreview(Canvas canvas, Size size) {
    if (manualConnectIds.isEmpty) return;
    final ptMap = {for (final p in points) p.observationId.toInt(): p};
    final paint = Paint()
      ..color = Colors.amberAccent
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;

    final path = Path();
    var started = false;
    for (final id in manualConnectIds) {
      final p = ptMap[id];
      if (p == null) continue;
      final s = worldToScreen(p.x, p.y, size);
      canvas.drawCircle(s, 7, paint);
      if (!started) {
        path.moveTo(s.dx, s.dy);
        started = true;
      } else {
        path.lineTo(s.dx, s.dy);
      }
    }
    if (started && manualConnectIds.length >= 2) {
      canvas.drawPath(path, paint);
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
    final showCross = _visible(AppConstants.sysLayerPoints);
    final showNumbers = _visible(AppConstants.sysLayerNumbers);
    final showAltitudes = _visible(AppConstants.sysLayerAltitudes);
    final showRefs = _visible(AppConstants.sysLayerReferences);

    final crossPaint = Paint()
      ..color = isDark ? const Color(0xFF4FC3F7) : const Color(0xFF0277BD)
      ..strokeWidth = 1.6;
    final refPaint = Paint()
      ..color = const Color(0xFFFFB300)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    final selPaint = Paint()
      ..color = const Color(0xFFFFEA00)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2;
    final numColor = isDark ? Colors.white : const Color(0xFF111827);
    final zColor = isDark ? const Color(0xFFFFCA28) : const Color(0xFFBF360C);

    final showLabels = points.length <= 800 || pixelsPerMeter >= 12.0;

    for (final pt in points) {
      final pos = worldToScreen(pt.x, pt.y, size);
      if (!_inScreenBounds(pos, size)) continue;
      if (selectedPointId == pt.observationId.toInt()) {
        canvas.drawCircle(pos, 10, selPaint);
      }
      if (pt.isReferencePoint && showRefs) {
        canvas.drawCircle(pos, 8, refPaint);
        canvas.drawLine(
            Offset(pos.dx - 11, pos.dy), Offset(pos.dx + 11, pos.dy), refPaint);
        canvas.drawLine(
            Offset(pos.dx, pos.dy - 11), Offset(pos.dx, pos.dy + 11), refPaint);
      } else if (showCross) {
        const r = 5.0;
        canvas.drawLine(
            Offset(pos.dx - r, pos.dy), Offset(pos.dx + r, pos.dy), crossPaint);
        canvas.drawLine(
            Offset(pos.dx, pos.dy - r), Offset(pos.dx, pos.dy + r), crossPaint);
      }

      if (showNumbers && showLabels) {
        final label = pt.code.isEmpty
            ? pt.pointNumber
            : '${pt.pointNumber} [${pt.code}]';
        _drawText(canvas, label, Offset(pos.dx + 7, pos.dy - 12), numColor, 11,
            bold: true);
      }

      if (showAltitudes && showLabels) {
        _drawText(
          canvas,
          'Z ${pt.z.toStringAsFixed(2)}',
          Offset(pos.dx + 7, pos.dy + 1),
          zColor,
          10,
        );
      }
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
  bool shouldRepaint(covariant TopoCanvasPainter oldDelegate) => true;
}
