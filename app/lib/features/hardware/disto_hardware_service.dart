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

class DistoLiveTelemetry {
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
  });

  double get hzRad => hzDeg * math.pi / 180.0;
  double get vRad => vDeg * math.pi / 180.0;
  double get horizontalDistM => distanceM * math.sin(vRad).abs();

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

  Future<void> setLaser(bool on);
  Future<void> triggerSingleMeasurement();
  Future<void> startContinuousMeasurement();
  Future<void> stopContinuousMeasurement();
  Future<void> clearDevice();
  Future<void> startP2PMode() async {}

  Future<RawDistoMeasurement> measureManual({
    required double hzDeg,
    required double vDeg,
    required double slopeDistM,
  });

  Future<List<RawDistoMeasurement>> simulateRectangularRoom();
}
