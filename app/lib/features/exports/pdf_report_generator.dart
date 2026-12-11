import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../src/rust/coding/parser.dart';
import '../../src/rust/db/models.dart';
import '../../src/rust/db/sqlite.dart';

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
}
