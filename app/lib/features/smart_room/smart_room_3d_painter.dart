import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'smart_room_models.dart';

class SmartRoom3DPainter extends CustomPainter {
  final List<SmartRoomModel> rooms;
  final String? selectedRoomId;
  final double yawRad;
  final double pitchRad;
  final double zoom;
  final bool dark;

  SmartRoom3DPainter({
    required this.rooms,
    required this.selectedRoomId,
    required this.yawRad,
    required this.pitchRad,
    required this.zoom,
    required this.dark,
  });

  Offset _project(
    double x,
    double y,
    double z,
    double cx,
    double cy,
    Size size,
  ) {
    final dx = x - cx;
    final dy = y - cy;
    final dz = z - 1.2;

    final cosY = math.cos(yawRad);
    final sinY = math.sin(yawRad);
    final rx = dx * cosY - dy * sinY;
    final ry = dx * sinY + dy * cosY;

    final cosP = math.cos(pitchRad);
    final sinP = math.sin(pitchRad);
    final py = ry * cosP - dz * sinP;
    final pz = ry * sinP + dz * cosP;

    const camDist = 24.0;
    final persp = camDist / math.max(2.0, camDist + py);
    return Offset(
      size.width / 2 + rx * zoom * persp,
      size.height / 2 - pz * zoom * persp,
    );
  }

  double _depth(double x, double y, double z, double cx, double cy) {
    final dx = x - cx;
    final dy = y - cy;
    final dz = z - 1.2;
    final ry = dx * math.sin(yawRad) + dy * math.cos(yawRad);
    return ry * math.cos(pitchRad) - dz * math.sin(pitchRad);
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Compute scene centroid
    double cx = 0, cy = 0;
    int cnt = 0;
    for (final r in rooms) {
      for (final w in r.walls) {
        cx += w.x1 + w.x2;
        cy += w.y1 + w.y2;
        cnt += 2;
      }
    }
    if (cnt > 0) {
      cx /= cnt;
      cy /= cnt;
    }

    // Subtle 3D ground grid
    final gridPaint = Paint()
      ..color = (dark ? Colors.white : Colors.black).withValues(alpha: 0.08)
      ..strokeWidth = 1.0;
    for (int i = -6; i <= 6; i++) {
      final a = _project(cx + i * 1.0, cy - 6.0, 0, cx, cy, size);
      final b = _project(cx + i * 1.0, cy + 6.0, 0, cx, cy, size);
      canvas.drawLine(a, b, gridPaint);
      final c = _project(cx - 6.0, cy + i * 1.0, 0, cx, cy, size);
      final d = _project(cx + 6.0, cy + i * 1.0, 0, cx, cy, size);
      canvas.drawLine(c, d, gridPaint);
    }

    // Draw floor polygons
    for (final r in rooms) {
      if (r.walls.length < 3) continue;
      final floorPath = Path();
      for (int i = 0; i < r.walls.length; i++) {
        final p = _project(r.walls[i].x1, r.walls[i].y1, 0, cx, cy, size);
        if (i == 0) {
          floorPath.moveTo(p.dx, p.dy);
        } else {
          floorPath.lineTo(p.dx, p.dy);
        }
      }
      floorPath.close();
      canvas.drawPath(
        floorPath,
        Paint()
          ..color = (r.id == selectedRoomId ? Colors.cyan : Colors.blueGrey)
              .withValues(alpha: 0.22),
      );
    }

    // Painter's algorithm: sort wall faces back-to-front
    final quads = <(double depth, SmartRoomModel room, SmartRoomWallModel wall)>[];
    for (final r in rooms) {
      for (final w in r.walls) {
        final mx = (w.x1 + w.x2) / 2;
        final my = (w.y1 + w.y2) / 2;
        final mz = (w.heightStartM + w.heightEndM) / 4;
        quads.add((_depth(mx, my, mz, cx, cy), r, w));
      }
    }
    quads.sort((a, b) => b.$1.compareTo(a.$1));

    for (final (_, r, w) in quads) {
      final len = w.lengthM;
      if (len < 1e-4) continue;
      final nx = -(w.y2 - w.y1) / len;
      final ny = (w.x2 - w.x1) / len;
      final halfT = w.thicknessM / 2.0;

      // 8 corners of the 3D wall prism (with real thicknessM and sloped heights!)
      final f00 = _project(w.x1 + nx * halfT, w.y1 + ny * halfT, 0, cx, cy, size);
      final f10 = _project(w.x2 + nx * halfT, w.y2 + ny * halfT, 0, cx, cy, size);
      final f11 = _project(w.x2 + nx * halfT, w.y2 + ny * halfT, w.heightEndM, cx, cy, size);
      final f01 = _project(w.x1 + nx * halfT, w.y1 + ny * halfT, w.heightStartM, cx, cy, size);

      final b00 = _project(w.x1 - nx * halfT, w.y1 - ny * halfT, 0, cx, cy, size);
      final b10 = _project(w.x2 - nx * halfT, w.y2 - ny * halfT, 0, cx, cy, size);
      final b11 = _project(w.x2 - nx * halfT, w.y2 - ny * halfT, w.heightEndM, cx, cy, size);
      final b01 = _project(w.x1 - nx * halfT, w.y1 - ny * halfT, w.heightStartM, cx, cy, size);

      final baseColor = switch (w.material) {
        'Béton' => Colors.blueGrey,
        'Brique' => Colors.deepOrange,
        'Bois' => Colors.brown,
        'Pierre' => Colors.amber,
        'Parpaing' => Colors.grey,
        _ => Colors.cyan,
      };
      final alpha = r.id == selectedRoomId ? 0.45 : 0.30;
      final strokePaint = Paint()
        ..color = (dark ? Colors.white70 : Colors.black87)
        ..strokeWidth = 1.1
        ..style = PaintingStyle.stroke;

      void drawQuad(Offset a, Offset b, Offset c, Offset d, double shade) {
        final p = Path()
          ..moveTo(a.dx, a.dy)
          ..lineTo(b.dx, b.dy)
          ..lineTo(c.dx, c.dy)
          ..lineTo(d.dx, d.dy)
          ..close();
        canvas.drawPath(
          p,
          Paint()
            ..color = baseColor.withValues(alpha: (alpha * shade).clamp(0.15, 0.85))
            ..style = PaintingStyle.fill,
        );
        canvas.drawPath(p, strokePaint);
      }

      // Back face, front face, start/end caps, and sloped top thickness cap
      drawQuad(b00, b10, b11, b01, 0.85);
      drawQuad(f00, f10, f11, f01, 1.0);
      drawQuad(f00, b00, b01, f01, 0.9);
      drawQuad(f10, b10, b11, f11, 0.9);
      drawQuad(f01, f11, b11, b01, 1.25);

      // Render doors / windows / openings on the 3D wall
      if (len > 1e-4) {
        for (final op in w.openings) {
          final t0 = (op.offsetFromStartM / len).clamp(0.0, 1.0);
          final t1 = ((op.offsetFromStartM + op.widthM) / len).clamp(0.0, 1.0);
          final ox1 = w.x1 + (w.x2 - w.x1) * t0;
          final oy1 = w.y1 + (w.y2 - w.y1) * t0;
          final ox2 = w.x1 + (w.x2 - w.x1) * t1;
          final oy2 = w.y1 + (w.y2 - w.y1) * t1;
          final z0 = op.sillHeightM;
          final z1 = op.sillHeightM + op.heightM;

          final q00 = _project(ox1, oy1, z0, cx, cy, size);
          final q10 = _project(ox2, oy2, z0, cx, cy, size);
          final q11 = _project(ox2, oy2, z1, cx, cy, size);
          final q01 = _project(ox1, oy1, z1, cx, cy, size);

          final opPath = Path()
            ..moveTo(q00.dx, q00.dy)
            ..lineTo(q10.dx, q10.dy)
            ..lineTo(q11.dx, q11.dy)
            ..lineTo(q01.dx, q01.dy)
            ..close();

          final opColor = op.kind == 'opening'
              ? Colors.amberAccent
              : (op.kind.startsWith('door')
                  ? Colors.lightGreenAccent
                  : Colors.lightBlueAccent);
          canvas.drawPath(
            opPath,
            Paint()
              ..color = opColor.withValues(alpha: 0.35)
              ..style = PaintingStyle.fill,
          );
          canvas.drawPath(
            opPath,
            Paint()
              ..color = opColor
              ..strokeWidth = 1.5
              ..style = PaintingStyle.stroke,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant SmartRoom3DPainter old) => true;
}
