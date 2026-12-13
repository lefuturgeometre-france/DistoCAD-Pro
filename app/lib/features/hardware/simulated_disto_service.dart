import 'dart:async';
import 'dart:math' as math;

import 'disto_hardware_service.dart';

class SimulatedDistoService extends DistoHardwareService {
  DistoStatus _status = const DistoStatus(
    isConnected: true,
    deviceName: 'Sim. DISTO X4-90421',
    batteryPercent: 88,
    bubbleLevelOk: true,
    connectionState: DistoConnectionState.connected,
    dst360Attached: true,
  );

  DistoLiveTelemetry _telemetry = const DistoLiveTelemetry(
    distanceM: 5.0,
    hzDeg: 0.0,
    vDeg: 90.0,
    tiltXDeg: 0.08,
    tiltYDeg: -0.05,
    batteryPercent: 88,
    laserOn: false,
    isTracking: false,
    dst360Attached: true,
  );

  final _connStateCtrl = StreamController<DistoConnectionState>.broadcast();
  final _telemetryCtrl = StreamController<DistoLiveTelemetry>.broadcast();
  final _measurementCtrl = StreamController<RawDistoMeasurement>.broadcast();
  final _devicesCtrl = StreamController<List<DistoDevice>>.broadcast();
  final List<DistoDevice> _discovered = const [
    DistoDevice(
      id: 'SIM-X4-90421',
      name: 'Sim. DISTO X4-90421 (DST 360)',
      rssi: -42,
    ),
  ];
  bool _isScanning = false;

  Timer? _trackingTimer;
  double _sweepPhase = 0.0;

  @override
  DistoStatus get status => _status;

  @override
  DistoLiveTelemetry get latestTelemetry => _telemetry;

  @override
  bool get isSimulated => true;

  @override
  List<DistoDevice> get discoveredDevices => _discovered;

  @override
  bool get isScanning => _isScanning;

  @override
  Stream<List<DistoDevice>> get devicesStream => _devicesCtrl.stream;

  @override
  Stream<DistoConnectionState> get connectionStateStream =>
      _connStateCtrl.stream;

  @override
  Stream<DistoLiveTelemetry> get telemetryStream => _telemetryCtrl.stream;

  @override
  Stream<RawDistoMeasurement> get measurementStream => _measurementCtrl.stream;

  @override
  Stream<List<DistoDevice>> scanDevices() => _devicesCtrl.stream;

  @override
  Future<void> startScan({bool showAllBle = false}) async {
    if (_isScanning) return;
    _isScanning = true;
    _connStateCtrl.add(DistoConnectionState.scanning);
    notifyListeners();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    _devicesCtrl.add(_discovered);
    _isScanning = false;
    _connStateCtrl.add(_status.connectionState);
    notifyListeners();
  }

  @override
  Future<void> connect([String? deviceId]) async {
    _status = _status.copyWith(
      isConnected: true,
      connectionState: DistoConnectionState.connected,
    );
    _connStateCtrl.add(DistoConnectionState.connected);
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    await stopContinuousMeasurement();
    _status = _status.copyWith(
      isConnected: false,
      connectionState: DistoConnectionState.disconnected,
    );
    _connStateCtrl.add(DistoConnectionState.disconnected);
    notifyListeners();
  }

  @override
  void setBubbleLevelOk(bool ok) {
    _status = _status.copyWith(bubbleLevelOk: ok);
    _telemetry = _telemetry.copyWith(
      tiltXDeg: ok ? 0.08 : 2.85,
      tiltYDeg: ok ? -0.05 : -2.40,
      tiltValid: true,
      tiltAtMs: _nowMs,
      tiltSource: DistoTiltSource.simulated,
    );
    _telemetryCtrl.add(_telemetry);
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

  int get _nowMs => DateTime.now().millisecondsSinceEpoch;

  @override
  Future<void> triggerSingleMeasurement() async {
    _ensureReady();
    _telemetry = _telemetry.copyWith(
      laserOn: true,
      tiltValid: true,
      tiltAtMs: _nowMs,
      tiltSource: DistoTiltSource.simulated,
    );
    _telemetryCtrl.add(_telemetry);
    final m = RawDistoMeasurement(
      hzDeg: _telemetry.hzDeg,
      vDeg: _telemetry.vDeg,
      slopeDistM: _telemetry.distanceM > 0.05 ? _telemetry.distanceM : 5.0,
      fromDeviceButton: true,
    );
    _measurementCtrl.add(m);
    notifyListeners();
  }

  @override
  Future<void> startContinuousMeasurement() async {
    _ensureReady();
    _trackingTimer?.cancel();
    _trackingTimer = null;
    _telemetry = _telemetry.copyWith(
      laserOn: true,
      isTracking: true,
      tiltValid: true,
      tiltAtMs: _nowMs,
      tiltSource: DistoTiltSource.simulated,
    );
    _telemetryCtrl.add(_telemetry);
    notifyListeners();

    // Same 1 s cadence as the real DISTO: every tick asks for a simple
    // measurement, after moving the simulated laser.
    _trackingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_telemetry.isTracking) return;
      _sweepPhase += 0.35;
      final hz = (_sweepPhase * 18.0) % 360.0;
      final v = 90.0 + math.sin(_sweepPhase * 0.7) * 6.0;
      final dist = 6.5 +
          math.sin(_sweepPhase) * 2.2 +
          math.cos(_sweepPhase * 0.4) * 0.8;

      _telemetry = _telemetry.copyWith(
        distanceM: double.parse(dist.toStringAsFixed(4)),
        hzDeg: double.parse(hz.toStringAsFixed(2)),
        vDeg: double.parse(v.toStringAsFixed(2)),
        tiltXDeg: 0.06 + math.sin(_sweepPhase * 0.3) * 0.03,
        tiltYDeg: -0.04 + math.cos(_sweepPhase * 0.3) * 0.03,
        laserOn: true,
        isTracking: true,
        tiltValid: true,
        tiltAtMs: _nowMs,
        tiltSource: DistoTiltSource.simulated,
      );
      unawaited(triggerSingleMeasurement().catchError((Object _) {}));
    });
    unawaited(triggerSingleMeasurement().catchError((Object _) {}));
  }

  @override
  Future<void> stopContinuousMeasurement() async {
    _trackingTimer?.cancel();
    _trackingTimer = null;
    if (_telemetry.isTracking) {
      _telemetry = _telemetry.copyWith(isTracking: false);
      _telemetryCtrl.add(_telemetry);
      notifyListeners();
    }
  }

  @override
  Future<void> clearDevice() async {
    await stopContinuousMeasurement();
    _telemetry = _telemetry.copyWith(laserOn: false, errorCode: 0);
    _telemetryCtrl.add(_telemetry);
    notifyListeners();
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
    _telemetry = _telemetry.copyWith(
      hzDeg: hzDeg,
      vDeg: vDeg,
      distanceM: slopeDistM,
      laserOn: true,
    );
    _telemetryCtrl.add(_telemetry);
    final m = RawDistoMeasurement(
      hzDeg: hzDeg,
      vDeg: vDeg,
      slopeDistM: slopeDistM,
    );
    _measurementCtrl.add(m);
    notifyListeners();
    return m;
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

  @override
  void dispose() {
    _trackingTimer?.cancel();
    _connStateCtrl.close();
    _telemetryCtrl.close();
    _measurementCtrl.close();
    _devicesCtrl.close();
    super.dispose();
  }
}
