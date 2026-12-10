import 'package:flutter/foundation.dart';

class RawDistoMeasurement {
  final double hzDeg;
  final double vDeg;
  final double slopeDistM;
  final String? suggestedCode;
  final String? suggestedLabel;

  const RawDistoMeasurement({
    required this.hzDeg,
    required this.vDeg,
    required this.slopeDistM,
    this.suggestedCode,
    this.suggestedLabel,
  });
}

class DistoStatus {
  final bool isConnected;
  final String deviceName;
  final int batteryPercent;
  final bool bubbleLevelOk;

  const DistoStatus({
    required this.isConnected,
    required this.deviceName,
    required this.batteryPercent,
    required this.bubbleLevelOk,
  });

  DistoStatus copyWith({
    bool? isConnected,
    String? deviceName,
    int? batteryPercent,
    bool? bubbleLevelOk,
  }) {
    return DistoStatus(
      isConnected: isConnected ?? this.isConnected,
      deviceName: deviceName ?? this.deviceName,
      batteryPercent: batteryPercent ?? this.batteryPercent,
      bubbleLevelOk: bubbleLevelOk ?? this.bubbleLevelOk,
    );
  }
}

abstract class DistoHardwareService extends ChangeNotifier {
  DistoStatus get status;
  bool get isSimulated;

  Future<void> connect();
  Future<void> disconnect();
  void setBubbleLevelOk(bool ok);

  Future<RawDistoMeasurement> measureManual({
    required double hzDeg,
    required double vDeg,
    required double slopeDistM,
  });

  Future<List<RawDistoMeasurement>> simulateRectangularRoom();
}
