import 'dart:async';

import 'package:flutter/services.dart';

import 'disto_hardware_service.dart';

class DiscoveredDistoDevice {
  final String name;
  final String address;
  final int rssi;

  const DiscoveredDistoDevice({
    required this.name,
    required this.address,
    required this.rssi,
  });
}

class RealDistoService extends DistoHardwareService {
  static const _methodChannel = MethodChannel('com.distocad/leica_disto');
  static const _eventChannel = EventChannel('com.distocad/leica_disto_events');

  DistoStatus _status = const DistoStatus(
    isConnected: false,
    deviceName: 'Leica DISTO (Réel)',
    batteryPercent: 100,
    bubbleLevelOk: true,
  );

  final List<DiscoveredDistoDevice> _discovered = [];
  StreamSubscription<dynamic>? _sub;
  final StreamController<RawDistoMeasurement> _measurementStream =
      StreamController<RawDistoMeasurement>.broadcast();

  List<DiscoveredDistoDevice> get discoveredDevices =>
      List.unmodifiable(_discovered);
  Stream<RawDistoMeasurement> get measurements => _measurementStream.stream;

  RealDistoService() {
    _sub = _eventChannel.receiveBroadcastStream().listen(_onNativeEvent);
  }

  void _onNativeEvent(dynamic event) {
    if (event is! Map) return;
    final type = event['type'] as String?;
    if (type == 'deviceFound') {
      final addr = event['address'] as String? ?? '';
      if (_discovered.every((d) => d.address != addr)) {
        _discovered.add(
          DiscoveredDistoDevice(
            name: event['name'] as String? ?? 'Leica DISTO',
            address: addr,
            rssi: (event['rssi'] as num?)?.toInt() ?? 0,
          ),
        );
        notifyListeners();
      }
    } else if (type == 'status') {
      _status = _status.copyWith(
        isConnected: event['connected'] as bool? ?? false,
        deviceName: event['deviceName'] as String? ?? 'Leica DISTO',
      );
      notifyListeners();
    } else if (type == 'measurement') {
      final m = RawDistoMeasurement(
        hzDeg: (event['hzDeg'] as num?)?.toDouble() ?? 0.0,
        vDeg: (event['vDeg'] as num?)?.toDouble() ?? 90.0,
        slopeDistM: (event['slopeDistM'] as num?)?.toDouble() ?? 0.0,
      );
      _measurementStream.add(m);
    }
  }

  @override
  DistoStatus get status => _status;

  @override
  bool get isSimulated => false;

  Future<void> startScan() async {
    _discovered.clear();
    notifyListeners();
    await _methodChannel.invokeMethod('requestPermissions');
    await _methodChannel.invokeMethod('scan');
  }

  Future<void> connectToAddress(String address) async {
    await _methodChannel.invokeMethod('connect', {'address': address});
  }

  @override
  Future<void> connect() async {
    await startScan();
  }

  @override
  Future<void> disconnect() async {
    await _methodChannel.invokeMethod('disconnect');
  }

  @override
  void setBubbleLevelOk(bool ok) {
    _status = _status.copyWith(bubbleLevelOk: ok);
    notifyListeners();
  }

  @override
  Future<RawDistoMeasurement> measureManual({
    required double hzDeg,
    required double vDeg,
    required double slopeDistM,
  }) async {
    if (!_status.isConnected) {
      throw StateError('Aucun DISTO réel connecté. Scannez et connectez un appareil.');
    }
    await _methodChannel.invokeMethod('triggerMeasure');
    return _measurementStream.stream.first.timeout(
      const Duration(seconds: 10),
    );
  }

  @override
  Future<List<RawDistoMeasurement>> simulateRectangularRoom() async {
    throw UnsupportedError('Non disponible en mode DISTO réel.');
  }

  @override
  void dispose() {
    _sub?.cancel();
    _measurementStream.close();
    super.dispose();
  }
}
