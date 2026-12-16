import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'package:app/features/canvas_2d/topo_canvas_painter.dart';
import 'package:app/features/viewer_3d/topo_3d_painter.dart';
import 'package:app/src/rust/coding/parser.dart';
import 'package:app/src/rust/db/models.dart';

void main() {
  test('TopoCanvasPainter & Topo3DPainter handle 5000 points and 500 polylines quickly', () {
    final points = List<MeasuredPointDto>.generate(5000, (i) {
      final row = i ~/ 100;
      final col = i % 100;
      return MeasuredPointDto(
        observationId: i + 1,
        projectId: 1,
        surveyId: 1,
        stationId: 1,
        pointNumber: 'P${i + 1}',
        hzRad: 0.0,
        vRad: 1.5707963,
        slopeDist: 10.0,
        targetHeight: 0.0,
        code: '2112',
        label: '',
        mode: 'PLAN',
        isReferencePoint: i % 500 == 0,
        timestamp: '2026-01-01T00:00:00Z',
        x: 1000.0 + col * 1.5,
        y: 1000.0 + row * 1.5,
        z: 100.0 + (i % 10) * 0.2,
      );
    });

    final polylines = List<CadPolylineDto>.generate(500, (i) {
      final baseX = 1000.0 + (i % 50) * 3.0;
      final baseY = 1000.0 + (i ~/ 50) * 15.0;
      return CadPolylineDto(
        layerName: 'BATI_MUR',
        colorHex: '#EF5350',
        closed: false,
        points: [
          CadPoint2D(x: baseX, y: baseY, z: 100.0),
          CadPoint2D(x: baseX + 2.0, y: baseY + 1.0, z: 100.0),
          CadPoint2D(x: baseX + 2.0, y: baseY + 3.0, z: 100.5),
        ],
      );
    });

    final scene = CadSceneDto(
      polylines: polylines,
      arcs: const [],
      symbols: const [],
      layers: [
        CadLayerDto(
          name: 'BATI_MUR',
          colorHex: '#EF5350',
          entityCount: 500,
        ),
      ],
    );

    final painter2d = TopoCanvasPainter(
      stations: [
        StationDto(
          id: 1,
          projectId: 1,
          surveyId: 1,
          name: 'ST1',
          x: 1000.0,
          y: 1000.0,
          z: 100.0,
          g0Orientation: 0.0,
          instrumentHeight: 1.5,
          isActive: true,
          calcX: 1000.0,
          calcY: 1000.0,
          calcZ: 100.0,
          calcG0Orientation: 0.0,
          isLocked: false,
        ),
      ],
      activeStation: null,
      points: points,
      manualEntities: const [],
      cadScene: scene,
      hiddenLayers: const {},
      selectedPointId: null,
      manualConnectIds: const [],
      isFacadeMode: false,
      facadePoints: const [],
      showFacadeDepth: false,
      isMeasure2Pts: false,
      areaBadge: null,
      worldCenter: const Offset(1020, 1020),
      pixelsPerMeter: 20.0,
      isDark: false,
      isSunlight: true,
    );

    final sw2d = Stopwatch()..start();
    final rec2d = ui.PictureRecorder();
    final canvas2d = Canvas(rec2d);
    painter2d.paint(canvas2d, const Size(1280, 720));
    rec2d.endRecording();
    sw2d.stop();

    expect(sw2d.elapsedMilliseconds, lessThan(500));

    final painter3d = Topo3DPainter(
      stations: const [],
      activeStation: null,
      points: points,
      manualEntities: const [],
      cadScene: scene,
      hiddenLayers: const {},
      facadePlane: null,
      target: vm.Vector3(1020, 1020, 100),
      yaw: 0.78,
      pitch: 0.55,
      distance: 30,
      isDark: true,
    );

    final sw3d = Stopwatch()..start();
    final rec3d = ui.PictureRecorder();
    final canvas3d = Canvas(rec3d);
    painter3d.paint(canvas3d, const Size(1280, 720));
    rec3d.endRecording();
    sw3d.stop();

    expect(sw3d.elapsedMilliseconds, lessThan(1000));
  });
}
