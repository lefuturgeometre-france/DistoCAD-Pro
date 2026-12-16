import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../src/rust/coding/parser.dart';
import '../../src/rust/db/models.dart';
import '../../src/rust/db/sqlite.dart';
import '../../src/rust/math/smart_room.dart';
import '../photo_measure/photo_measure_view.dart';
import '../smart_room/smart_room_models.dart';

class PdfReportGenerator {
  static pw.ThemeData? _cachedTheme;

  static Future<pw.ThemeData> _loadUnicodeTheme() async {
    if (_cachedTheme != null) return _cachedTheme!;
    final regData = await rootBundle.load('assets/fonts/Roboto-Regular.ttf');
    final boldData = await rootBundle.load('assets/fonts/Roboto-Bold.ttf');
    final fontRegular = pw.Font.ttf(regData);
    final fontBold = pw.Font.ttf(boldData);
    _cachedTheme = pw.ThemeData.withFont(
      base: fontRegular,
      bold: fontBold,
    );
    return _cachedTheme!;
  }

  static double _polygonArea(List<CadPoint2D> pts) {
    if (pts.length < 3) return 0.0;
    double sum = 0.0;
    for (var i = 0; i < pts.length; i++) {
      final j = (i + 1) % pts.length;
      sum += pts[i].x * pts[j].y - pts[j].x * pts[i].y;
    }
    return sum.abs() * 0.5;
  }

  static double _polylinePerimeter(List<CadPoint2D> pts, bool closed) {
    if (pts.length < 2) return 0.0;
    double len = 0.0;
    for (var i = 0; i + 1 < pts.length; i++) {
      len += math.sqrt(
        math.pow(pts[i + 1].x - pts[i].x, 2) +
            math.pow(pts[i + 1].y - pts[i].y, 2),
      );
    }
    if (closed && pts.length >= 3) {
      len += math.sqrt(
        math.pow(pts.first.x - pts.last.x, 2) +
            math.pow(pts.first.y - pts.last.y, 2),
      );
    }
    return len;
  }

  static Future<String> generatePdf({
    required ProjectDto project,
    required SurveyDto survey,
    required List<StationDto> stations,
    required List<MeasuredPointDto> points,
    required CadSceneDto cadScene,
    required List<ProjectPhotoDto> photos,
    required String outputPath,
    StationDeviationReportDto? stationReport,
  }) async {
    final theme = await _loadUnicodeTheme();
    final doc = pw.Document(theme: theme);

    final closedPolys = cadScene.polylines.where((p) => p.closed).toList();
    final photoImages = <(ProjectPhotoDto, pw.MemoryImage)>[];
    for (final ph in photos) {
      final f = File(ph.filePath);
      if (await f.exists()) {
        final bytes = await f.readAsBytes();
        photoImages.add((ph, pw.MemoryImage(bytes)));
      }
    }

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          // Header
          pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              color: PdfColors.blueGrey900,
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'DistoCAD Pro — Rapport de Relevé',
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 16,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      '${project.name}  |  Plan : ${survey.name} (${survey.mode})',
                      style: const pw.TextStyle(
                          color: PdfColors.grey300, fontSize: 11),
                    ),
                  ],
                ),
                pw.Text(
                  DateTime.now().toIso8601String().substring(0, 10),
                  style: const pw.TextStyle(
                      color: PdfColors.grey300, fontSize: 10),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),

          // Project info
          pw.Text(
            'Client : ${project.clientName.isEmpty ? "—" : project.clientName}   |   '
            'Adresse : ${project.address.isEmpty ? "—" : project.address}   |   '
            'Réf. : ${project.referenceCode.isEmpty ? "—" : project.referenceCode}',
            style: const pw.TextStyle(fontSize: 10),
          ),
          if (project.notes.isNotEmpty)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 4),
              child: pw.Text(
                'Notes : ${project.notes}',
                style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
              ),
            ),
          pw.SizedBox(height: 14),

          // Vector 2D Sketch
          pw.Text(
            'Croquis 2D (${points.length} points)',
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          pw.Container(
            height: 240,
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey400),
              borderRadius: pw.BorderRadius.circular(4),
            ),
            child: pw.CustomPaint(
              size: const PdfPoint(500, 240),
              painter: (canvas, size) {
                final xs = <double>[
                  ...stations.map((s) => s.x),
                  ...points.map((p) => p.x),
                ];
                final ys = <double>[
                  ...stations.map((s) => s.y),
                  ...points.map((p) => p.y),
                ];
                if (xs.isEmpty || ys.isEmpty) return;

                final minX = xs.reduce(math.min);
                final maxX = xs.reduce(math.max);
                final minY = ys.reduce(math.min);
                final maxY = ys.reduce(math.max);
                final spanX = math.max(maxX - minX, 2.0);
                final spanY = math.max(maxY - minY, 2.0);
                final scale = math.min(
                  (size.x - 30) / spanX,
                  (size.y - 30) / spanY,
                );
                final cx = (minX + maxX) * 0.5;
                final cy = (minY + maxY) * 0.5;

                double sx(double wx) => size.x * 0.5 + (wx - cx) * scale;
                double sy(double wy) => size.y * 0.5 + (wy - cy) * scale;

                // Polylines
                canvas
                  ..setStrokeColor(PdfColors.red700)
                  ..setLineWidth(1.3);
                for (final poly in cadScene.polylines) {
                  if (poly.points.length < 2) continue;
                  canvas.moveTo(
                      sx(poly.points.first.x), sy(poly.points.first.y));
                  for (var i = 1; i < poly.points.length; i++) {
                    canvas.lineTo(sx(poly.points[i].x), sy(poly.points[i].y));
                  }
                  if (poly.closed) canvas.closePath();
                  canvas.strokePath();
                }

                // Points
                canvas.setFillColor(PdfColors.blue700);
                for (final pt in points) {
                  canvas.drawEllipse(sx(pt.x), sy(pt.y), 2.2, 2.2);
                  canvas.fillPath();
                }

                // Stations
                canvas.setFillColor(PdfColors.red);
                for (final s in stations) {
                  canvas.drawEllipse(sx(s.x), sy(s.y), 3.2, 3.2);
                  canvas.fillPath();
                }
              },
            ),
          ),
          pw.SizedBox(height: 14),

          // Stations table
          pw.Text(
            'Stations (${stations.length})',
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.TableHelper.fromTextArray(
            headerStyle:
                pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
            cellStyle: const pw.TextStyle(fontSize: 9),
            headers: ['Nom', 'X (m)', 'Y (m)', 'Z (m)', 'G0 (°)', 'hi (m)'],
            data: stations
                .map((s) => [
                      s.name,
                      s.x.toStringAsFixed(3),
                      s.y.toStringAsFixed(3),
                      s.z.toStringAsFixed(3),
                      (s.g0Orientation * 180 / math.pi).toStringAsFixed(3),
                      s.instrumentHeight.toStringAsFixed(2),
                    ])
                .toList(),
          ),
          pw.SizedBox(height: 14),

          // Surfaces & Perimeters
          if (closedPolys.isNotEmpty) ...[
            pw.Text(
              'Surfaces & Périmètres',
              style:
                  pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            pw.TableHelper.fromTextArray(
              headerStyle:
                  pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
              cellStyle: const pw.TextStyle(fontSize: 9),
              headers: ['Zone / Calque', 'Surface (m²)', 'Périmètre (m)'],
              data: closedPolys.asMap().entries.map((e) {
                final area = _polygonArea(e.value.points);
                final perim = _polylinePerimeter(e.value.points, true);
                return [
                  'Zone ${e.key + 1} (${e.value.layerName})',
                  area.toStringAsFixed(2),
                  perim.toStringAsFixed(2),
                ];
              }).toList(),
            ),
            pw.SizedBox(height: 14),
          ],

          // Points listing
          pw.Text(
            'Listing des points',
            style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.TableHelper.fromTextArray(
            headerStyle:
                pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 8),
            cellStyle: const pw.TextStyle(fontSize: 8),
            headers: ['Matricule', 'X (m)', 'Y (m)', 'Z (m)', 'Code', 'Libellé'],
            data: points
                .map((p) => [
                      p.pointNumber,
                      p.x.toStringAsFixed(3),
                      p.y.toStringAsFixed(3),
                      p.z.toStringAsFixed(3),
                      p.code,
                      p.label,
                    ])
                .toList(),
          ),

          // Contact sheet of photos
          if (photoImages.isNotEmpty) ...[
            pw.SizedBox(height: 16),
            pw.Text(
              'Planche contact photos (${photoImages.length})',
              style:
                  pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 6),
            pw.Wrap(
              spacing: 10,
              runSpacing: 10,
              children: photoImages.map((entry) {
                final (ph, img) = entry;
                return pw.SizedBox(
                  width: 155,
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Container(
                        height: 105,
                        decoration: pw.BoxDecoration(
                          border: pw.Border.all(color: PdfColors.grey300),
                        ),
                        child: pw.Image(img, fit: pw.BoxFit.cover),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        ph.caption.isEmpty ? 'Photo' : ph.caption,
                        style: const pw.TextStyle(fontSize: 8),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
          if (stationReport != null && stationReport.stations.isNotEmpty) ...[
            pw.SizedBox(height: 16),
            pw.Text(
              'Contrôle des Stations & Écarts (${stationReport.globalStatus})',
              style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              'RMS Global XY: ${stationReport.globalRmsXyMm.toStringAsFixed(2)} mm | RMS Z: ${stationReport.globalRmsZMm.toStringAsFixed(2)} mm | Max dXY: ${stationReport.globalMaxDxyMm.toStringAsFixed(2)} mm',
              style: const pw.TextStyle(fontSize: 9),
            ),
            pw.SizedBox(height: 4),
            pw.TableHelper.fromTextArray(
              headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
              cellStyle: const pw.TextStyle(fontSize: 8),
              headers: ['Station', 'Type', 'Points', 'RMS XY (mm)', 'RMS Z (mm)', 'Max (mm)', 'Statut'],
              data: stationReport.stations.map((s) => [
                s.stationName,
                s.stationType,
                '${s.pointCount}',
                s.rmsXyMm.toStringAsFixed(2),
                s.rmsZMm.toStringAsFixed(2),
                s.maxDxyMm.toStringAsFixed(2),
                s.status,
              ]).toList(),
            ),
          ],
        ],
      ),
    );

    final bytes = await doc.save();
    await File(outputPath).writeAsBytes(bytes);
    return outputPath;
  }

  static Future<String> generateStationReportPdf({
    required String projectName,
    required String surveyName,
    required StationDeviationReportDto report,
    required String outputPath,
  }) async {
    final theme = await _loadUnicodeTheme();
    final doc = pw.Document(theme: theme);
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Text(
            'DistoCAD Pro — Rapport de Stations & Écarts',
            style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Text('Projet : $projectName  |  Relevé : $surveyName',
              style: const pw.TextStyle(fontSize: 10)),
          pw.Text(
            'Statut global : ${report.globalStatus}  |  RMS XY : ${report.globalRmsXyMm.toStringAsFixed(2)} mm  |  RMS Z : ${report.globalRmsZMm.toStringAsFixed(2)} mm  |  Max dXY : ${report.globalMaxDxyMm.toStringAsFixed(2)} mm',
            style: const pw.TextStyle(fontSize: 10),
          ),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
            cellStyle: const pw.TextStyle(fontSize: 8),
            headers: ['Station', 'Type', 'Xs, Ys, Zs (m)', 'G0 (°)', 'Pts', 'RMS XY', 'Max dXY', 'Statut'],
            data: report.stations.map((s) => [
              s.stationName,
              s.stationType,
              '${s.x.toStringAsFixed(3)}, ${s.y.toStringAsFixed(3)}, ${s.z.toStringAsFixed(3)}',
              s.g0Deg.toStringAsFixed(4),
              '${s.pointCount}',
              '${s.rmsXyMm.toStringAsFixed(2)} mm',
              '${s.maxDxyMm.toStringAsFixed(2)} mm',
              s.status,
            ]).toList(),
          ),
          for (final s in report.stations)
            if (s.residuals.isNotEmpty) ...[
              pw.SizedBox(height: 10),
              pw.Text(
                'Résidus de recalage — ${s.stationName}',
                style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
              ),
              pw.TableHelper.fromTextArray(
                headerStyle: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
                cellStyle: const pw.TextStyle(fontSize: 8),
                headers: ['Repère', 'ΔX (mm)', 'ΔY (mm)', 'ΔXY (mm)', 'ΔZ (mm)'],
                data: s.residuals.map((r) => [
                  r.label,
                  r.dxMm.toStringAsFixed(2),
                  r.dyMm.toStringAsFixed(2),
                  r.dxyMm.toStringAsFixed(2),
                  r.dzMm.toStringAsFixed(2),
                ]).toList(),
              ),
            ],
        ],
      ),
    );
    final bytes = await doc.save();
    await File(outputPath).writeAsBytes(bytes);
    return outputPath;
  }

  /// Helper: builds a high-resolution vector sketch widget (CAD polylines + Smart Rooms + North arrow).
  static pw.Widget _buildVectorPlanCanvas({
    required List<MeasuredPointDto> points,
    required CadSceneDto cadScene,
    required List<SmartRoomModel> smartRooms,
    double width = 520,
    double height = 380,
  }) {
    double minX = double.infinity, maxX = -double.infinity;
    double minY = double.infinity, maxY = -double.infinity;
    void expand(double x, double y) {
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }

    for (final p in points) {
      expand(p.x, p.y);
    }
    for (final poly in cadScene.polylines) {
      for (final pt in poly.points) {
        expand(pt.x, pt.y);
      }
    }
    for (final r in smartRooms) {
      for (final w in r.walls) {
        expand(w.x1, w.y1);
        expand(w.x2, w.y2);
      }
    }
    if (!minX.isFinite) {
      minX = 0;
      maxX = 10;
      minY = 0;
      maxY = 10;
    }
    final spanX = math.max(1.0, maxX - minX);
    final spanY = math.max(1.0, maxY - minY);
    final pad = 24.0;
    final scale = math.min((width - 2 * pad) / spanX, (height - 2 * pad) / spanY);

    double sx(double x) => pad + (x - minX) * scale;
    double sy(double y) => height - pad - (y - minY) * scale;

    return pw.Container(
      width: width,
      height: height,
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.blueGrey400),
        color: PdfColors.white,
      ),
      child: pw.Stack(
        children: [
          pw.CustomPaint(
            size: PdfPoint(width, height),
            painter: (canvas, size) {
              // CAD Polylines
              canvas
                ..setStrokeColor(PdfColors.blueGrey800)
                ..setLineWidth(1.0);
              for (final poly in cadScene.polylines) {
                if (poly.points.length < 2) continue;
                canvas.moveTo(sx(poly.points.first.x), sy(poly.points.first.y));
                for (var i = 1; i < poly.points.length; i++) {
                  canvas.lineTo(sx(poly.points[i].x), sy(poly.points[i].y));
                }
                if (poly.closed) canvas.closePath();
                canvas.strokePath();
              }

              // Smart Room walls & openings
              for (final r in smartRooms) {
                for (final w in r.walls) {
                  canvas
                    ..setStrokeColor(PdfColors.black)
                    ..setLineWidth(2.0)
                    ..moveTo(sx(w.x1), sy(w.y1))
                    ..lineTo(sx(w.x2), sy(w.y2))
                    ..strokePath();
                  for (final op in w.openings) {
                    final wl = w.lengthM;
                    if (wl <= 1e-4) continue;
                    final ux = (w.x2 - w.x1) / wl;
                    final uy = (w.y2 - w.y1) / wl;
                    final ox1 = w.x1 + ux * op.offsetFromStartM;
                    final oy1 = w.y1 + uy * op.offsetFromStartM;
                    final ox2 = w.x1 + ux * (op.offsetFromStartM + op.widthM);
                    final oy2 = w.y1 + uy * (op.offsetFromStartM + op.widthM);
                    canvas
                      ..setStrokeColor(op.kind.startsWith('door')
                          ? PdfColors.green700
                          : PdfColors.blue600)
                      ..setLineWidth(2.4)
                      ..moveTo(sx(ox1), sy(oy1))
                      ..lineTo(sx(ox2), sy(oy2))
                      ..strokePath();
                  }
                }
              }

              // Points
              canvas.setFillColor(PdfColors.red700);
              for (final p in points) {
                canvas.drawEllipse(sx(p.x), sy(p.y), 2.0, 2.0);
                canvas.fillPath();
              }

              // North Arrow (top-right)
              final nx = width - 26;
              final ny = height - 42;
              canvas
                ..setStrokeColor(PdfColors.black)
                ..setLineWidth(1.5)
                ..moveTo(nx, ny)
                ..lineTo(nx, ny + 24)
                ..lineTo(nx - 5, ny + 16)
                ..moveTo(nx, ny + 24)
                ..lineTo(nx + 5, ny + 16)
                ..strokePath();
            },
          ),
          pw.Positioned(
            right: 22,
            top: 8,
            child: pw.Text('N',
                style: pw.TextStyle(
                    fontSize: 9, fontWeight: pw.FontWeight.bold)),
          ),
          pw.Positioned(
            left: 8,
            bottom: 6,
            child: pw.Text(
              'Échelle approx. 1:${math.max(1, (100.0 / math.max(0.01, scale * 0.3527)).round())}  |  ${smartRooms.length} pièce(s) Smart Room',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
            ),
          ),
        ],
      ),
    );
  }

  /// 1. PDF Plan seul : cartouche pro + rendu vectoriel haute définition.
  static Future<String> generatePlanOnlyPdf({
    required ProjectDto project,
    required SurveyDto survey,
    required List<MeasuredPointDto> points,
    required CadSceneDto cadScene,
    required List<SmartRoomModel> smartRooms,
    required String outputPath,
  }) async {
    final theme = await _loadUnicodeTheme();
    final doc = pw.Document(theme: theme);
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.all(10),
              decoration: pw.BoxDecoration(
                color: PdfColors.blueGrey900,
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'PLAN TOPOGRAPHIQUE & ARCHITECTURAL — ${project.name}',
                        style: pw.TextStyle(
                            color: PdfColors.white,
                            fontSize: 13,
                            fontWeight: pw.FontWeight.bold),
                      ),
                      pw.Text(
                        'Relevé : ${survey.name} (${survey.mode})  |  Client : ${project.clientName.isEmpty ? "-" : project.clientName}',
                        style: const pw.TextStyle(
                            color: PdfColors.grey300, fontSize: 9),
                      ),
                    ],
                  ),
                  pw.Text(
                    DateTime.now().toIso8601String().substring(0, 10),
                    style: const pw.TextStyle(
                        color: PdfColors.grey200, fontSize: 10),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 10),
            pw.Expanded(
              child: pw.Center(
                child: _buildVectorPlanCanvas(
                  points: points,
                  cadScene: cadScene,
                  smartRooms: smartRooms,
                  width: 780,
                  height: 450,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    await File(outputPath).writeAsBytes(await doc.save());
    return outputPath;
  }

  /// 2. PDF Photo cotée : grande photo + tableau des cotes & remarques.
  static Future<String> generateAnnotatedPhotoPdf({
    required ProjectDto project,
    required ProjectPhotoDto photo,
    required List<PhotoAnnotationItem> annotations,
    required String outputPath,
  }) async {
    final theme = await _loadUnicodeTheme();
    final doc = pw.Document(theme: theme);
    pw.MemoryImage? memImg;
    final f = File(photo.filePath);
    if (await f.exists()) {
      memImg = pw.MemoryImage(await f.readAsBytes());
    }

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => [
          pw.Text(
            'PHOTO COTÉE — ${project.name}',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(
            photo.caption.isEmpty ? 'Photo #${photo.id}' : photo.caption,
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 10),
          if (memImg != null)
            pw.Center(
              child: pw.Image(memImg, height: 340, fit: pw.BoxFit.contain),
            ),
          pw.SizedBox(height: 12),
          pw.Text(
            'Tableau des cotes et annotations',
            style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            headerStyle:
                pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
            cellStyle: const pw.TextStyle(fontSize: 9),
            headers: ['Type', 'Mesure / Dimensions', 'Surface', 'Remarque'],
            data: annotations.map((a) {
              final dim = a.kind == 'rectangle'
                  ? '${a.measuredWidthM?.toStringAsFixed(3) ?? "-"} × ${a.measuredHeightM?.toStringAsFixed(3) ?? "-"} m'
                  : (a.measuredLengthM != null
                      ? '${a.measuredLengthM!.toStringAsFixed(3)} m'
                      : '-');
              final area = a.areaM2 != null
                  ? '${a.areaM2!.toStringAsFixed(2)} m²'
                  : '-';
              return [a.kind, dim, area, a.text];
            }).toList(),
          ),
        ],
      ),
    );
    await File(outputPath).writeAsBytes(await doc.save());
    return outputPath;
  }

  /// 3. PDF Rapport Technique : stations, écarts mm + tableau des surfaces Smart Room.
  static Future<String> generateTechnicalReportPdf({
    required ProjectDto project,
    required SurveyDto survey,
    required StationDeviationReportDto stationReport,
    required List<(SmartRoomModel, RoomMetricsDto)> roomsWithMetrics,
    required String outputPath,
  }) async {
    final theme = await _loadUnicodeTheme();
    final doc = pw.Document(theme: theme);
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => [
          pw.Text(
            'RAPPORT TECHNIQUE & MÉTRÉS — ${project.name}',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(
            'Relevé : ${survey.name}  |  Statut stations : ${stationReport.globalStatus}  |  RMS XY : ${stationReport.globalRmsXyMm.toStringAsFixed(2)} mm',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 12),
          pw.Text('1. Stations et tolérances',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          pw.TableHelper.fromTextArray(
            headerStyle:
                pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
            cellStyle: const pw.TextStyle(fontSize: 8),
            headers: ['Station', 'Type', 'Xs, Ys, Zs (m)', 'G0 (°)', 'RMS XY', 'Statut'],
            data: stationReport.stations
                .map((s) => [
                      s.stationName,
                      s.stationType,
                      '${s.x.toStringAsFixed(3)}, ${s.y.toStringAsFixed(3)}, ${s.z.toStringAsFixed(3)}',
                      s.g0Deg.toStringAsFixed(4),
                      '${s.rmsXyMm.toStringAsFixed(2)} mm',
                      s.status,
                    ])
                .toList(),
          ),
          pw.SizedBox(height: 14),
          pw.Text('2. Tableau récapitulatif des surfaces (Smart Room)',
              style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 6),
          if (roomsWithMetrics.isEmpty)
            pw.Text('Aucune pièce Smart Room enregistrée sur ce relevé.',
                style: const pw.TextStyle(fontSize: 9))
          else
            pw.TableHelper.fromTextArray(
              headerStyle:
                  pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
              cellStyle: const pw.TextStyle(fontSize: 8),
              headers: [
                'Pièce',
                'Sol (m²)',
                'Carrez (m²)',
                'Périm. (m)',
                'Murs nets (m²)',
                'Ouvert. (m²)',
                'Volume (m³)'
              ],
              data: roomsWithMetrics
                  .map((rm) => [
                        rm.$1.name,
                        rm.$2.floorAreaM2.toStringAsFixed(2),
                        rm.$2.carrezAreaM2.toStringAsFixed(2),
                        rm.$2.perimeterM.toStringAsFixed(2),
                        rm.$2.netWallAreaM2.toStringAsFixed(2),
                        rm.$2.openingsAreaM2.toStringAsFixed(2),
                        rm.$2.volumeM3.toStringAsFixed(2),
                      ])
                  .toList(),
            ),
          if (roomsWithMetrics.any((rm) => rm.$1.diagonals.isNotEmpty)) ...[
            pw.SizedBox(height: 14),
            pw.Text('3. Contrôle des Diagonales & Erreurs (Smart Room)',
                style:
                    pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 6),
            pw.TableHelper.fromTextArray(
              headerStyle:
                  pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
              cellStyle: const pw.TextStyle(fontSize: 8),
              headers: [
                'Pièce',
                'Diagonale',
                'Théorique (m)',
                'Mesurée (m)',
                'Écart (mm)',
              ],
              data: [
                for (final rm in roomsWithMetrics)
                  for (final d in rm.$1.diagonals)
                    [
                      rm.$1.name,
                      '${d.id} (A${d.fromCorner + 1}-A${d.toCorner + 1})',
                      d.theoreticalLengthM.toStringAsFixed(3),
                      d.measuredLengthM.toStringAsFixed(3),
                      '${d.errorMm >= 0 ? "+" : ""}${d.errorMm.toStringAsFixed(1)} mm',
                    ],
              ],
            ),
          ],
        ],
      ),
    );
    await File(outputPath).writeAsBytes(await doc.save());
    return outputPath;
  }

  /// 4. PDF Projet Entier (Dossier Complet) : Page de garde, Sommaire, Infos/Notes, Plans, Smart Rooms, Écarts, Photos cotées.
  static Future<String> generateFullProjectPdf({
    required ProjectDto project,
    required List<ProjectNoteDto> notes,
    required List<({
      SurveyDto survey,
      List<MeasuredPointDto> points,
      CadSceneDto cadScene,
      List<SmartRoomModel> smartRooms,
      List<RoomMetricsDto> roomMetrics,
      StationDeviationReportDto stationReport,
    })> surveysData,
    required List<(ProjectPhotoDto, List<PhotoAnnotationItem>)> annotatedPhotos,
    required String outputPath,
  }) async {
    final theme = await _loadUnicodeTheme();
    final doc = pw.Document(theme: theme);
    pw.MemoryImage? logoImg;
    try {
      final ld = await rootBundle.load('assets/icon/distocad_logo.png');
      logoImg = pw.MemoryImage(ld.buffer.asUint8List());
    } catch (_) {}

    // Cover page + TOC
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            if (logoImg != null)
              pw.Image(logoImg, width: 64, height: 64),
            pw.SizedBox(height: 16),
            pw.Text('DOSSIER TECHNIQUE COMPLET',
                style: pw.TextStyle(
                    fontSize: 22,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.blueGrey900)),
            pw.SizedBox(height: 6),
            pw.Text(project.name,
                style: pw.TextStyle(
                    fontSize: 16,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.cyan700)),
            pw.Divider(height: 24),
            pw.Text('Client : ${project.clientName.isEmpty ? "-" : project.clientName}'),
            pw.Text('Adresse : ${project.address.isEmpty ? "-" : project.address}'),
            pw.Text('Référence : ${project.referenceCode.isEmpty ? "-" : project.referenceCode}'),
            pw.Text('Date : ${DateTime.now().toIso8601String().substring(0, 10)}'),
            pw.SizedBox(height: 20),
            pw.Text('SOMMAIRE',
                style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 6),
            pw.Text('1. Informations chantier & Notes (${notes.length})'),
            pw.Text('2. Plans, Relevés & Pièces Smart Room (${surveysData.length})'),
            pw.Text('3. Rapport des stations & résidus de recalage'),
            pw.Text('4. Photos cotées du projet (${annotatedPhotos.length})'),
          ],
        ),
      ),
    );

    // Notes page
    if (notes.isNotEmpty || project.notes.isNotEmpty) {
      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          build: (_) => [
            pw.Text('1. NOTES DE CHANTIER',
                style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 8),
            if (project.notes.isNotEmpty) pw.Text(project.notes),
            for (final n in notes) ...[
              pw.SizedBox(height: 8),
              pw.Text(n.title,
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              pw.Text(n.content),
            ],
          ],
        ),
      );
    }

    // Surveys & Smart Rooms
    for (final s in surveysData) {
      doc.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          build: (_) => [
            pw.Text('RELEVÉ : ${s.survey.name} (${s.survey.mode})',
                style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 8),
            _buildVectorPlanCanvas(
              points: s.points,
              cadScene: s.cadScene,
              smartRooms: s.smartRooms,
              width: 530,
              height: 320,
            ),
            pw.SizedBox(height: 10),
            pw.Text(
              'Stations : ${s.stationReport.stations.length}  |  Statut : ${s.stationReport.globalStatus}  |  RMS XY : ${s.stationReport.globalRmsXyMm.toStringAsFixed(2)} mm',
              style: const pw.TextStyle(fontSize: 9),
            ),
            if (s.smartRooms.isNotEmpty) ...[
              pw.SizedBox(height: 10),
              pw.TableHelper.fromTextArray(
                headerStyle:
                    pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
                cellStyle: const pw.TextStyle(fontSize: 8),
                headers: ['Pièce', 'Sol (m²)', 'Carrez (m²)', 'Murs nets (m²)', 'Volume (m³)'],
                data: List.generate(s.smartRooms.length, (i) {
                  final r = s.smartRooms[i];
                  final m = s.roomMetrics[i];
                  return [
                    r.name,
                    m.floorAreaM2.toStringAsFixed(2),
                    m.carrezAreaM2.toStringAsFixed(2),
                    m.netWallAreaM2.toStringAsFixed(2),
                    m.volumeM3.toStringAsFixed(2),
                  ];
                }),
              ),
              if (s.smartRooms.any((r) => r.diagonals.isNotEmpty)) ...[
                pw.SizedBox(height: 8),
                pw.TableHelper.fromTextArray(
                  headerStyle: pw.TextStyle(
                      fontSize: 8, fontWeight: pw.FontWeight.bold),
                  cellStyle: const pw.TextStyle(fontSize: 8),
                  headers: [
                    'Pièce',
                    'Diagonale',
                    'Théo (m)',
                    'Mesurée (m)',
                    'Écart (mm)'
                  ],
                  data: [
                    for (final r in s.smartRooms)
                      for (final d in r.diagonals)
                        [
                          r.name,
                          '${d.id} (A${d.fromCorner + 1}-A${d.toCorner + 1})',
                          d.theoreticalLengthM.toStringAsFixed(3),
                          d.measuredLengthM.toStringAsFixed(3),
                          '${d.errorMm >= 0 ? "+" : ""}${d.errorMm.toStringAsFixed(1)} mm',
                        ],
                  ],
                ),
              ],
              // Wall Elevation Views (Face A only unless shared/custom Face B)
              pw.SizedBox(height: 10),
              pw.Text(
                'Vues de face des murs (Élévations & Métadonnées)',
                style: pw.TextStyle(
                    fontSize: 10, fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 4),
              pw.TableHelper.fromTextArray(
                headerStyle: pw.TextStyle(
                    fontSize: 7.5, fontWeight: pw.FontWeight.bold),
                cellStyle: const pw.TextStyle(fontSize: 7.5),
                headers: [
                  'Pièce / Mur',
                  'Long. (m)',
                  'H. G/D (m)',
                  'Ép. (cm)',
                  'Matière / Face',
                  'Ouvertures & Notes',
                ],
                data: [
                  for (final r in s.smartRooms)
                    for (final w in r.walls) ...[
                      [
                        '${r.name} — ${w.id} (Face A)',
                        w.lengthM.toStringAsFixed(3),
                        '${w.heightStartM.toStringAsFixed(2)} / ${w.heightEndM.toStringAsFixed(2)}',
                        (w.thicknessM * 100).toStringAsFixed(1),
                        '${w.material} (${w.wallType})',
                        [
                          ...w.openings.map((o) =>
                              '${o.label} ${o.widthM.toStringAsFixed(2)}×${o.heightM.toStringAsFixed(2)}m (${o.paneCount}v)'),
                          if (w.note.isNotEmpty) w.note,
                        ].join(' | '),
                      ],
                      if (w.sideBNote.isNotEmpty ||
                          w.sideBMaterial != w.material)
                        [
                          '${r.name} — ${w.id} (Face B)',
                          w.lengthM.toStringAsFixed(3),
                          '${w.heightEndM.toStringAsFixed(2)} / ${w.heightStartM.toStringAsFixed(2)}',
                          (w.thicknessM * 100).toStringAsFixed(1),
                          w.sideBMaterial,
                          w.sideBNote,
                        ],
                    ],
                ],
              ),
            ],
          ],
        ),
      );
    }

    // Annotated Photos
    for (final (ph, anns) in annotatedPhotos) {
      final f = File(ph.filePath);
      if (!await f.exists()) continue;
      final img = pw.MemoryImage(await f.readAsBytes());
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'PHOTO COTÉE : ${ph.caption.isEmpty ? "Photo #${ph.id}" : ph.caption}',
                style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 8),
              pw.Image(img, height: 340, fit: pw.BoxFit.contain),
              pw.SizedBox(height: 8),
              if (anns.isNotEmpty)
                pw.TableHelper.fromTextArray(
                  headerStyle:
                      pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
                  cellStyle: const pw.TextStyle(fontSize: 8),
                  headers: ['Type', 'Dimensions', 'Surface', 'Note'],
                  data: anns
                      .map((a) => [
                            a.kind,
                            a.measuredLengthM?.toStringAsFixed(3) ?? '-',
                            a.areaM2?.toStringAsFixed(2) ?? '-',
                            a.text,
                          ])
                      .toList(),
                ),
            ],
          ),
        ),
      );
    }

    await File(outputPath).writeAsBytes(await doc.save());
    return outputPath;
  }
}
