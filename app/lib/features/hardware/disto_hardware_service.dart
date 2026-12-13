import 'dart:math' as math;

import 'package:flutter/foundation.dart';

class DistoDevice {
  final String id;
  final String name;
  final int rssi;

  const DistoDevice({
    required this.id,
    required this.name,
    this.rssi = 0,
  });

  String get address => id;
}

enum DistoConnectionState {
  disconnected,
  scanning,
  connecting,
  connected,
  reconnecting,
}

/// Where the last bubble (tilt) sample comes from.
///
/// * [quaternion] : IMU quaternion of the DST 360 (continuous stream).
/// * [inclination] : inclination sensor of the DISTO X4 (sent with a
///   measurement only, so it is a **last measured** value).
/// * [simulated] : simulator.
/// * [none] : no tilt sample received yet.
class DistoTiltSource {
  static const none = 'none';
  static const quaternion = 'quaternion';
  static const inclination = 'inclination';
  static const simulated = 'simulated';
}

class DistoLiveTelemetry {
  static const double tiltToleranceDeg = 0.5;

  final double distanceM;
  final double hzDeg;
  final double vDeg;
  final double tiltXDeg;
  final double tiltYDeg;
  final int batteryPercent;
  final bool laserOn;
  final bool isTracking;
  final bool dst360Attached;
  final int errorCode;

  /// True when the device really sent a tilt sample.
  final bool tiltValid;

  /// Arrival time of the last tilt sample (epoch ms, 0 = never).
  final int tiltAtMs;

  /// One of [DistoTiltSource].
  final String tiltSource;

  /// Leica DST 360 inclination status code (0 = measured / valid).
  final int inclinationStatus;

  const DistoLiveTelemetry({
    this.distanceM = 0.0,
    this.hzDeg = 0.0,
    this.vDeg = 90.0,
    this.tiltXDeg = 0.0,
    this.tiltYDeg = 0.0,
    this.batteryPercent = 100,
    this.laserOn = false,
    this.isTracking = false,
    this.dst360Attached = false,
    this.errorCode = 0,
    this.tiltValid = false,
    this.tiltAtMs = 0,
    this.tiltSource = DistoTiltSource.none,
    this.inclinationStatus = 0,
  });

  double get hzRad => hzDeg * math.pi / 180.0;
  double get vRad => vDeg * math.pi / 180.0;
  double get horizontalDistM => distanceM * math.sin(vRad).abs();

  /// Horizontal bubble offset: tilt about the sighting axis (degrees).
  double get bubbleXDeg => tiltXDeg;

  /// Vertical bubble offset: tilt about the lateral axis (degrees).
  double get bubbleYDeg => tiltYDeg;

  double get tiltTotalDeg =>
      math.sqrt(tiltXDeg * tiltXDeg + tiltYDeg * tiltYDeg);

  /// Only a quaternion (DST 360) or the simulator gives both axes. A single
  /// inclination value is a last-measured fallback, not a real bubble.
  bool get tiltIsTwoAxis =>
      tiltSource == DistoTiltSource.quaternion ||
      tiltSource == DistoTiltSource.simulated;

  bool get bubbleInTolerance =>
      tiltValid && tiltIsTwoAxis && tiltTotalDeg <= tiltToleranceDeg;

  int get tiltAgeMs => tiltAtMs <= 0
      ? -1
      : DateTime.now().millisecondsSinceEpoch - tiltAtMs;

  /// A two-axis sample younger than 3 s means the device is streaming its level.
  bool get tiltIsLive =>
      tiltValid && tiltIsTwoAxis && tiltAgeMs >= 0 && tiltAgeMs < 3000;

  DistoLiveTelemetry copyWith({
    double? distanceM,
    double? hzDeg,
    double? vDeg,
    double? tiltXDeg,
    double? tiltYDeg,
    int? batteryPercent,
    bool? laserOn,
    bool? isTracking,
    bool? dst360Attached,
    int? errorCode,
    bool? tiltValid,
    int? tiltAtMs,
    String? tiltSource,
    int? inclinationStatus,
  }) {
    return DistoLiveTelemetry(
      distanceM: distanceM ?? this.distanceM,
      hzDeg: hzDeg ?? this.hzDeg,
      vDeg: vDeg ?? this.vDeg,
      tiltXDeg: tiltXDeg ?? this.tiltXDeg,
      tiltYDeg: tiltYDeg ?? this.tiltYDeg,
      batteryPercent: batteryPercent ?? this.batteryPercent,
      laserOn: laserOn ?? this.laserOn,
      isTracking: isTracking ?? this.isTracking,
      dst360Attached: dst360Attached ?? this.dst360Attached,
      errorCode: errorCode ?? this.errorCode,
      tiltValid: tiltValid ?? this.tiltValid,
      tiltAtMs: tiltAtMs ?? this.tiltAtMs,
      tiltSource: tiltSource ?? this.tiltSource,
      inclinationStatus: inclinationStatus ?? this.inclinationStatus,
    );
  }
}

class RawDistoMeasurement {
  final double hzDeg;
  final double vDeg;
  final double slopeDistM;
  final String? suggestedCode;
  final String? suggestedLabel;
  final bool fromDeviceButton;

  const RawDistoMeasurement({
    required this.hzDeg,
    required this.vDeg,
    required this.slopeDistM,
    this.suggestedCode,
    this.suggestedLabel,
    this.fromDeviceButton = false,
  });
}

typedef DistoMeasurement = RawDistoMeasurement;

class DistoStatus {
  final bool isConnected;
  final String deviceName;
  final int batteryPercent;
  final bool bubbleLevelOk;
  final DistoConnectionState connectionState;
  final bool dst360Attached;

  const DistoStatus({
    required this.isConnected,
    required this.deviceName,
    required this.batteryPercent,
    required this.bubbleLevelOk,
    this.connectionState = DistoConnectionState.disconnected,
    this.dst360Attached = false,
  });

  DistoStatus copyWith({
    bool? isConnected,
    String? deviceName,
    int? batteryPercent,
    bool? bubbleLevelOk,
    DistoConnectionState? connectionState,
    bool? dst360Attached,
  }) {
    return DistoStatus(
      isConnected: isConnected ?? this.isConnected,
      deviceName: deviceName ?? this.deviceName,
      batteryPercent: batteryPercent ?? this.batteryPercent,
      bubbleLevelOk: bubbleLevelOk ?? this.bubbleLevelOk,
      connectionState: connectionState ?? this.connectionState,
      dst360Attached: dst360Attached ?? this.dst360Attached,
    );
  }
}

abstract class DistoHardwareService extends ChangeNotifier {
  DistoStatus get status;
  DistoLiveTelemetry get latestTelemetry;
  bool get isSimulated;
  List<DistoDevice> get discoveredDevices;
  bool get isScanning;

  Stream<List<DistoDevice>> get devicesStream;
  Stream<List<DistoDevice>> scanDevices();
  Future<void> startScan({bool showAllBle = false});
  Future<void> connect([String? deviceId]);
  Future<void> disconnect();
  void setBubbleLevelOk(bool ok);

  Stream<DistoConnectionState> get connectionStateStream;
  Stream<DistoLiveTelemetry> get telemetryStream;
  Stream<RawDistoMeasurement> get measurementStream;

  Future<void> triggerSingleMeasurement();
  Future<void> startContinuousMeasurement();
  Future<void> stopContinuousMeasurement();
  Future<void> clearDevice();
  Future<void> startP2PMode() async {}
  Future<void> startSmartRoomMode() async {}
  Future<void> startBaseMode() async {}
  Future<void> refreshTilt() async {}

  Future<RawDistoMeasurement> measureManual({
    required double hzDeg,
    required double vDeg,
    required double slopeDistM,
  });

  Future<List<RawDistoMeasurement>> simulateRectangularRoom();
}
