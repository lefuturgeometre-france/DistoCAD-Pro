import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../../core/constants.dart';
import '../../src/rust/coding/parser.dart';
import '../../src/rust/db/models.dart';
import '../../src/rust/importers/dxf_importer.dart';
import '../../src/rust/math/facade.dart';

class Topo3DPainter extends CustomPainter {
  final List<StationDto> stations;
  final StationDto? activeStation;
  final List<MeasuredPointDto> points;
  final List<ManualEntityDto> manualEntities;
  final List<UnderlayDto> underlays;
  final double underlayOpacity;
  final CadSceneDto cadScene;
  final Set<String> hiddenLayers;
  final FacadePlaneDto? facadePlane;
  final vm.Vector3 target;
  final double yaw;
  final double pitch;
  final double distance;
  final bool isDark;
  final ({double x, double y, double z})? liveLaserPoint;

  Topo3DPainter({
    required this.stations,
    required this.activeStation,
    required this.points,
    required this.manualEntities,
    this.underlays = const [],
    this.underlayOpacity = 0.45,
    required this.cadScene,
    required this.hiddenLayers,
    required this.facadePlane,
    required this.target,
    required this.yaw,
    required this.pitch,
    required this.distance,
    required this.isDark,
    this.liveLaserPoint,
  });

  bool _visible(String layer) => !hiddenLayers.contains(layer);

  Color _parseHex(String hex) {
    final clean = hex.replaceAll('#', '');
    if (clean.length == 6) {
      return Color(int.parse('FF$clean', radix: 16));
    }
    return Colors.lightBlueAccent;
  }

  vm.Matrix4 _buildViewProj(Size size) {
    final camX = target.x + distance * math.cos(pitch) * math.sin(yaw);
    final camY = target.y + distance * math.cos(pitch) * math.cos(yaw);
    final camZ = target.z + distance * math.sin(pitch);

    final eye = vm.Vector3(camX, camY, camZ);
    final up = pitch.abs() > 1.50
        ? vm.Vector3(-math.sin(yaw), -math.cos(yaw), 0)
        : vm.Vector3(0, 0, 1);

    final view = vm.makeViewMatrix(eye, target, up);
    final aspect = size.width / math.max(size.height, 1.0);
    final proj = vm.makePerspectiveMatrix(
      vm.radians(45.0),
      aspect,
      0.1,
      5000.0,
    );
    return proj * view;
  }

  Offset? _project(vm.Matrix4 vp, double x, double y, double z, Size size) {
    final v = vm.Vector4(x, y, z, 1.0);
    final clip = vp * v;
    if (clip.w <= 0.05) return null;
    final ndcX = clip.x / clip.w;
    final ndcY = clip.y / clip.w;
    final sx = (ndcX * 0.5 + 0.5) * size.width;
    final sy = (0.5 - ndcY * 0.5) * size.height;
    return Offset(sx, sy);
  }

  double _depth(vm.Matrix4 vp, double x, double y, double z) {
    final clip = vp * vm.Vector4(x, y, z, 1.0);
    return clip.z / math.max(clip.w, 0.001);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final vp = _buildViewProj(size);
    final groundZ = activeStation?.z ?? AppConstants.defaultStationZ;

    _drawGroundGrid(canvas, vp, size, groundZ);
    _drawAxes(canvas, vp, size, groundZ);
    if (facadePlane != null) {
      _drawFacadePlane(canvas, vp, size, facadePlane!, groundZ);
    }
    if (_visible(AppConstants.sysLayerSightlines)) {
      _drawSightlines(canvas, vp, size);
    }
    _drawUnderlays(canvas, vp, size, groundZ);
    _drawCadEntities(canvas, vp, size, groundZ);
    if (_visible(AppConstants.sysLayerManual)) {
      _drawManualEntities(canvas, vp, size);
    }
    _drawStations(canvas, vp, size);
    _drawPoints(canvas, vp, size);
    _drawLiveLaser3D(canvas, vp, size);
  }

  void _drawLiveLaser3D(Canvas canvas, vm.Matrix4 vp, Size size) {
    final lp = liveLaserPoint;
    if (lp == null) return;
    final p = _project(vp, lp.x, lp.y, lp.z, size);
    if (p == null) return;
    if (activeStation != null) {
      final stP = _project(
        vp,
        activeStation!.x,
        activeStation!.y,
        activeStation!.z + activeStation!.instrumentHeight,
        size,
      );
      if (stP != null) {
        canvas.drawLine(
          stP,
          p,
          Paint()
            ..color = Colors.redAccent.withValues(alpha: 0.75)
            ..strokeWidth = 1.8,
        );
      }
    }
    canvas.drawCircle(
      p,
      8,
      Paint()
        ..color = Colors.redAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
    canvas.drawCircle(p, 3.5, Paint()..color = Colors.redAccent);
  }

  void _drawUnderlays(Canvas canvas, vm.Matrix4 vp, Size size, double gz) {
    if (underlays.isEmpty) return;
    final paint = Paint()
      ..color = (isDark ? Colors.grey.shade400 : Colors.grey.shade700)
          .withValues(alpha: underlayOpacity.clamp(0.05, 1.0))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    for (final u in underlays) {
      if (!_visible('UNDERLAY_${u.id}')) continue;
      for (final DxfEntityDto e in u.entities) {
        if ((e.kind == 'LINE' || e.kind == 'POLYLINE') &&
            e.points.length >= 2) {
          final path = Path();
          var started = false;
          for (final v in e.points) {
            final p = _project(vp, v.x, v.y, v.z == 0 ? gz : v.z, size);
            if (p == null) continue;
            if (!started) {
              path.moveTo(p.dx, p.dy);
              started = true;
            } else {
              path.lineTo(p.dx, p.dy);
            }
          }
          if (started) {
            if (e.closed) path.close();
            canvas.drawPath(path, paint);
          }
        }
      }
    }
  }

  void _drawGroundGrid(Canvas canvas, vm.Matrix4 vp, Size size, double gz) {
    final gridPaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: 0.08)
      ..strokeWidth = 1.0;

    final cx = target.x.roundToDouble();
    final cy = target.y.roundToDouble();
    const half = 12;
    for (var i = -half; i <= half; i += 2) {
      final a1 = _project(vp, cx + i, cy - half, gz, size);
      final b1 = _project(vp, cx + i, cy + half, gz, size);
      if (a1 != null && b1 != null) canvas.drawLine(a1, b1, gridPaint);

      final a2 = _project(vp, cx - half, cy + i, gz, size);
      final b2 = _project(vp, cx + half, cy + i, gz, size);
      if (a2 != null && b2 != null) canvas.drawLine(a2, b2, gridPaint);
    }
  }

  void _drawAxes(Canvas canvas, vm.Matrix4 vp, Size size, double gz) {
    final ox = target.x;
    final oy = target.y;
    final o = _project(vp, ox, oy, gz, size);
    if (o == null) return;

    final px = _project(vp, ox + 2.0, oy, gz, size);
    final py = _project(vp, ox, oy + 2.0, gz, size);
    final pz = _project(vp, ox, oy, gz + 2.0, size);

    if (px != null) {
      canvas.drawLine(o, px, Paint()..color = Colors.red..strokeWidth = 2.0);
    }
    if (py != null) {
      canvas.drawLine(o, py, Paint()..color = Colors.green..strokeWidth = 2.0);
    }
    if (pz != null) {
      canvas.drawLine(o, pz, Paint()..color = Colors.blue..strokeWidth = 2.0);
    }
  }

  void _drawFacadePlane(
    Canvas canvas,
    vm.Matrix4 vp,
    Size size,
    FacadePlaneDto plane,
    double gz,
  ) {
    final c1 = _project(vp, plane.originX, plane.originY, gz - 1.0, size);
    final c2 = _project(vp, plane.originX + plane.dirX * 10, plane.originY + plane.dirY * 10, gz - 1.0, size);
    final c3 = _project(vp, plane.originX + plane.dirX * 10, plane.originY + plane.dirY * 10, gz + 5.0, size);
    final c4 = _project(vp, plane.originX, plane.originY, gz + 5.0, size);
    if (c1 == null || c2 == null || c3 == null || c4 == null) return;

    final path = Path()
      ..moveTo(c1.dx, c1.dy)
      ..lineTo(c2.dx, c2.dy)
      ..lineTo(c3.dx, c3.dy)
      ..lineTo(c4.dx, c4.dy)
      ..close();

    canvas.drawPath(
      path,
      Paint()..color = Colors.cyan.withValues(alpha: 0.12),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.cyan.withValues(alpha: 0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
  }

  void _drawSightlines(Canvas canvas, vm.Matrix4 vp, Size size) {
    final active = activeStation;
    if (active == null) return;
    final stMap = {for (final s in stations) s.id: s};
    final paint = Paint()
      ..color = Colors.lightBlueAccent.withValues(alpha: 0.25)
      ..strokeWidth = 1.0;

    for (final pt in points) {
      final st = stMap[pt.stationId] ?? active;
      final p1 = _project(vp, st.x, st.y, st.z + st.instrumentHeight, size);
      final p2 = _project(vp, pt.x, pt.y, pt.z, size);
      if (p1 != null && p2 != null) {
        canvas.drawLine(p1, p2, paint);
      }
    }
  }

  void _drawCadEntities(
    Canvas canvas,
    vm.Matrix4 vp,
    Size size,
    double groundZ,
  ) {
    for (final poly in cadScene.polylines) {
      if (!_visible(poly.layerName) || poly.points.length < 2) continue;
      final paint = Paint()
        ..color = _parseHex(poly.colorHex)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2;

      final count = poly.points.length;
      for (var i = 0; i < count - 1; i++) {
        final a = poly.points[i];
        final b = poly.points[i + 1];
        final sa = _project(vp, a.x, a.y, a.z, size);
        final sb = _project(vp, b.x, b.y, b.z, size);
        if (sa != null && sb != null) canvas.drawLine(sa, sb, paint);
      }
      if (poly.closed && count >= 3) {
        final sa = _project(vp, poly.points.last.x, poly.points.last.y, poly.points.last.z, size);
        final sb = _project(vp, poly.points.first.x, poly.points.first.y, poly.points.first.z, size);
        if (sa != null && sb != null) canvas.drawLine(sa, sb, paint);
      }
    }

    for (final arc in cadScene.arcs) {
      if (!_visible(arc.layerName)) continue;
      final paint = Paint()
        ..color = _parseHex(arc.colorHex)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0;

      const segs = 24;
      for (var i = 0; i < segs; i++) {
        final a1 = arc.startAngle + arc.sweepAngle * (i / segs);
        final a2 = arc.startAngle + arc.sweepAngle * ((i + 1) / segs);
        final p1 = _project(
          vp,
          arc.centerX + arc.radius * math.cos(a1),
          arc.centerY + arc.radius * math.sin(a1),
          groundZ,
          size,
        );
        final p2 = _project(
          vp,
          arc.centerX + arc.radius * math.cos(a2),
          arc.centerY + arc.radius * math.sin(a2),
          groundZ,
          size,
        );
        if (p1 != null && p2 != null) canvas.drawLine(p1, p2, paint);
      }
    }
  }

  void _drawManualEntities(Canvas canvas, vm.Matrix4 vp, Size size) {
    final ptMap = {for (final p in points) p.observationId.toInt(): p};
    for (final ent in manualEntities) {
      final color = _parseHex(ent.color);
      if (ent.entityType == 'TEXT_FREE' ||
          ent.entityType == 'TEXT_NOTE' ||
          ent.entityType == 'SITE_NOTE') {
        final pos = _project(vp, ent.x, ent.y, ent.z, size);
        if (pos != null) {
          _drawText(canvas, ent.textContent, pos, color, 11, bold: true);
        }
      } else {
        final ids = (jsonDecode(ent.pointIdsJson) as List)
            .map((e) => (e as num).toInt())
            .toList();
        final paint = Paint()
          ..color = color
          ..strokeWidth = 2.0;
        for (var i = 0; i + 1 < ids.length; i++) {
          final a = ptMap[ids[i]];
          final b = ptMap[ids[i + 1]];
          if (a == null || b == null) continue;
          final sa = _project(vp, a.x, a.y, a.z, size);
          final sb = _project(vp, b.x, b.y, b.z, size);
          if (sa != null && sb != null) canvas.drawLine(sa, sb, paint);
        }
      }
    }
  }

  void _drawStations(Canvas canvas, vm.Matrix4 vp, Size size) {
    if (!_visible(AppConstants.sysLayerStations)) return;
    for (final s in stations) {
      final base = _project(vp, s.x, s.y, s.z, size);
      final top = _project(vp, s.x, s.y, s.z + s.instrumentHeight, size);
      if (base == null || top == null) continue;
      canvas.drawLine(
        base,
        top,
        Paint()..color = Colors.red..strokeWidth = 2.5,
      );
      canvas.drawCircle(top, 5, Paint()..color = Colors.red);
      _drawText(canvas, s.name, top + const Offset(8, -6), Colors.redAccent, 12,
          bold: true);
    }
  }

  void _drawPoints(Canvas canvas, vm.Matrix4 vp, Size size) {
    final showPts = _visible(AppConstants.sysLayerPoints);
    final showNum = _visible(AppConstants.sysLayerNumbers);
    if (!showPts && !showNum) return;

    final sorted = points
        .map((p) => (p, _depth(vp, p.x, p.y, p.z)))
        .toList()
      ..sort((a, b) => b.$2.compareTo(a.$2));

    final numColor = isDark ? Colors.white : Colors.black87;
    for (final (pt, _) in sorted) {
      final pos = _project(vp, pt.x, pt.y, pt.z, size);
      if (pos == null) continue;
      if (showPts) {
        canvas.drawCircle(
          pos,
          pt.isReferencePoint ? 5.0 : 3.5,
          Paint()
            ..color = pt.isReferencePoint
                ? Colors.amber
                : (isDark ? const Color(0xFF4FC3F7) : const Color(0xFF0277BD)),
        );
      }
      if (showNum) {
        _drawText(
          canvas,
          pt.pointNumber,
          pos + const Offset(6, -10),
          numColor,
          10,
        );
      }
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
    final tp = TextPainter(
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
    tp.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant Topo3DPainter oldDelegate) => true;
}
