import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:app/features/exports/pdf_report_generator.dart';
import 'package:app/src/rust/db/sqlite.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PdfReportGenerator renders Unicode French & topo glyphs with NotoSans', () async {
    final tempDir = await Directory.systemTemp.createTemp('distocad_pdf_uni_');
    final outPath = '${tempDir.path}${Platform.pathSeparator}unicode_test.pdf';

    final report = StationDeviationReportDto(
      surveyId: 1,
      warnThresholdMm: 5.0,
      failThresholdMm: 10.0,
      globalRmsXyMm: 1.85,
      globalRmsZMm: 0.90,
      globalMaxDxyMm: 2.40,
      globalStatus: 'CONFORME',
      stations: [
        StationReportItemDto(
          stationId: 1,
          stationName: 'ST1 — Façade Nord (±1.5 m, 45°)',
          stationType: 'LIBRE_HELMERT',
          x: 1000.0,
          y: 1000.0,
          z: 100.0,
          g0Deg: 12.3456,
          instrumentHeight: 1.50,
          pointCount: 10,
          rmsXyMm: 1.85,
          rmsZMm: 0.90,
          maxDxyMm: 2.40,
          scaleFactor: 1.0,
          deltaG0Deg: 0.0,
          controlDistDiffMm: 0.0,
          status: 'CONFORME',
          residuals: [
            StationResidualReportDto(
              label: 'REP_É1',
              knownX: 1005.0,
              knownY: 1000.0,
              knownZ: 100.0,
              measuredX: 1005.001,
              measuredY: 1000.001,
              measuredZ: 100.001,
              dxMm: 1.0,
              dyMm: 1.0,
              dxyMm: 1.41,
              dzMm: 1.0,
            ),
          ],
        ),
      ],
    );

    await PdfReportGenerator.generateStationReportPdf(
      projectName: 'Chantier Église — Surface 120 m²',
      surveyName: 'Relevé Façade ±0.05 m',
      report: report,
      outputPath: outPath,
    );

    final file = File(outPath);
    expect(await file.exists(), isTrue);
    expect(await file.length(), greaterThan(1000));
    await tempDir.delete(recursive: true);
  });
}
