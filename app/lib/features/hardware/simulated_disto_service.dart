import 'dart:math' as math;

import 'disto_hardware_service.dart';

class SimulatedDistoService extends DistoHardwareService {
  DistoStatus _status = const DistoStatus(
    isConnected: true,
    deviceName: 'Sim. DISTO X4 + DST 360',
    batteryPercent: 88,
    bubbleLevelOk: true,
  );

  @override
  DistoStatus get status => _status;

  @override
  bool get isSimulated => true;

  @override
  Future<void> connect() async {
    _status = _status.copyWith(isConnected: true);
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    _status = _status.copyWith(isConnected: false);
    notifyListeners();
  }

  @override
  void setBubbleLevelOk(bool ok) {
    _status = _status.copyWith(bubbleLevelOk: ok);
    notifyListeners();
  }

  void _ensureReady() {
    if (!_status.isConnected) {
      throw StateError('DISTO non connecté. Activez le Bluetooth simulé.');
    }
    if (!_status.bubbleLevelOk) {
      throw StateError('Niveau à bulle hors tolérance.');
    }
  }

  @override
  Future<RawDistoMeasurement> measureManual({
    required double hzDeg,
    required double vDeg,
    required double slopeDistM,
  }) async {
    _ensureReady();
    if (slopeDistM <= 0) {
      throw ArgumentError('La distance inclinée doit être > 0.');
    }
    return RawDistoMeasurement(
      hzDeg: hzDeg,
      vDeg: vDeg,
      slopeDistM: slopeDistM,
    );
  }

  @override
  Future<List<RawDistoMeasurement>> simulateRectangularRoom() async {
    _ensureReady();
    // 6.0m x 4.0m rectangular room centered around the active station
    final corners = <(double dx, double dy, String label)>[
      (3.0, 2.0, 'Coin NE'),
      (3.0, -2.0, 'Coin SE'),
      (-3.0, -2.0, 'Coin SO'),
      (-3.0, 2.0, 'Coin NO'),
    ];

    return corners.map((c) {
      final (dx, dy, label) = c;
      final dist = math.sqrt(dx * dx + dy * dy);
      var hzDeg = math.atan2(dx, dy) * 180.0 / math.pi;
      if (hzDeg < 0) hzDeg += 360.0;
      return RawDistoMeasurement(
        hzDeg: double.parse(hzDeg.toStringAsFixed(2)),
        vDeg: 90.0,
        slopeDistM: double.parse(dist.toStringAsFixed(4)),
        suggestedCode: 'ANG',
        suggestedLabel: label,
      );
    }).toList();
  }
}
