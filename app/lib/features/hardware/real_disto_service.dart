import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../diagnostics/diagnostics_service.dart';
import 'disto_hardware_service.dart';

typedef DiscoveredDistoDevice = DistoDevice;

class RealDistoService extends DistoHardwareService {
  static const _methodChannel = MethodChannel('distocad/hardware_cmd');
  static const _eventChannel = EventChannel('distocad/hardware_stream');

  DistoStatus _status = const DistoStatus(
    isConnected: false,
    deviceName: 'Leica DISTO X4 (Réel)',
    batteryPercent: 100,
    bubbleLevelOk: true,
    connectionState: DistoConnectionState.disconnected,
  );

  DistoLiveTelemetry _telemetry = const DistoLiveTelemetry();
  final List<DistoDevice> _discovered = [];
  bool _isScanning = false;
  StreamSubscription<dynamic>? _sub;

  final _scanCtrl = StreamController<List<DistoDevice>>.broadcast();
  final _connStateCtrl = StreamController<DistoConnectionState>.broadcast();
  final _telemetryCtrl = StreamController<DistoLiveTelemetry>.broadcast();
  final _measurementCtrl = StreamController<RawDistoMeasurement>.broadcast();

  @override
  List<DistoDevice> get discoveredDevices => List.unmodifiable(_discovered);

  @override
  bool get isScanning => _isScanning;

  @override
  Stream<List<DistoDevice>> get devicesStream => _scanCtrl.stream;

  RealDistoService() {
    _sub = _eventChannel.receiveBroadcastStream().listen(
      _onNativeEvent,
      onError: (Object err) {
        DiagnosticsService.instance.log('BLE', 'Erreur EventChannel: $err');
      },
    );
  }

  DistoConnectionState _parseConnState(String? raw) {
    return switch (raw) {
      'scanning' => DistoConnectionState.scanning,
      'connecting' => DistoConnectionState.connecting,
      'connected' => DistoConnectionState.connected,
      'reconnecting' => DistoConnectionState.reconnecting,
      _ => DistoConnectionState.disconnected,
    };
  }

  void _onNativeEvent(dynamic event) {
    if (event is! Map) return;
    final type = event['type'] as String?;

    if (type == 'deviceFound') {
      final id = (event['id'] ?? event['address']) as String? ?? '';
      final name = event['name'] as String? ?? 'Leica DISTO';
      final rssi = (event['rssi'] as num?)?.toInt() ?? 0;
      if (id.isNotEmpty && _discovered.every((d) => d.id != id)) {
        _discovered.add(DistoDevice(id: id, name: name, rssi: rssi));
        _scanCtrl.add(List.unmodifiable(_discovered));
        DiagnosticsService.instance.log('BLE', 'Appareil détecté: $name ($id)');
        notifyListeners();
      }
    } else if (type == 'status') {
      final connected = event['connected'] as bool? ?? false;
      final state = _parseConnState(event['state'] as String? ??
          (connected ? 'connected' : 'disconnected'));
      final battery = (event['batteryPercent'] as num?)?.toInt() ??
          _status.batteryPercent;
      final dst360 =
          event['dst360Attached'] as bool? ?? _status.dst360Attached;

      _status = _status.copyWith(
        isConnected: connected,
        deviceName: event['deviceName'] as String? ?? _status.deviceName,
        batteryPercent: battery,
        connectionState: state,
        dst360Attached: dst360,
      );
      _telemetry = _telemetry.copyWith(
        batteryPercent: battery,
        dst360Attached: dst360,
      );
      _connStateCtrl.add(state);
      _telemetryCtrl.add(_telemetry);
      DiagnosticsService.instance.log(
        'BLE',
        'Statut: ${state.name} (${_status.deviceName}, bat=$battery%, DST360=$dst360)',
      );
      notifyListeners();
    } else if (type == 'telemetry') {
      final tiltX = (event['tiltX'] as num?)?.toDouble() ?? _telemetry.tiltXDeg;
      final tiltY = (event['tiltY'] as num?)?.toDouble() ?? _telemetry.tiltYDeg;
      final levelOk = tiltX.abs() <= 1.5 && tiltY.abs() <= 1.5;

      _telemetry = _telemetry.copyWith(
        distanceM: (event['distance'] as num?)?.toDouble() ?? _telemetry.distanceM,
        hzDeg: (event['hz'] as num?)?.toDouble() ?? _telemetry.hzDeg,
        vDeg: (event['v'] as num?)?.toDouble() ?? _telemetry.vDeg,
        tiltXDeg: tiltX,
        tiltYDeg: tiltY,
        batteryPercent:
            (event['batteryPercent'] as num?)?.toInt() ?? _telemetry.batteryPercent,
        laserOn: event['laserOn'] as bool? ?? _telemetry.laserOn,
        isTracking: event['isTracking'] as bool? ?? _telemetry.isTracking,
        dst360Attached:
            event['dst360Attached'] as bool? ?? _telemetry.dst360Attached,
        errorCode: (event['errorCode'] as num?)?.toInt() ?? 0,
      );
      _status = _status.copyWith(
        batteryPercent: _telemetry.batteryPercent,
        bubbleLevelOk: levelOk,
        dst360Attached: _telemetry.dst360Attached,
      );
      _telemetryCtrl.add(_telemetry);
      notifyListeners();
    } else if (type == 'measurement') {
      _isMeasurementInFlight = false;
      final dist =
          (event['slopeDistM'] ?? event['distance'] as num?)?.toDouble() ?? 0.0;
      final hz = (event['hzDeg'] ?? event['hz'] as num?)?.toDouble() ?? 0.0;
      final v = (event['vDeg'] ?? event['v'] as num?)?.toDouble() ?? 90.0;
      final m = RawDistoMeasurement(
        hzDeg: hz,
        vDeg: v,
        slopeDistM: dist,
        fromDeviceButton: event['fromDeviceButton'] as bool? ?? true,
      );
      _telemetry = _telemetry.copyWith(
        distanceM: dist,
        hzDeg: hz,
        vDeg: v,
      );
      _telemetryCtrl.add(_telemetry);
      _measurementCtrl.add(m);
      DiagnosticsService.instance.log(
        'DISTO',
        'Mesure validée: Di=${dist.toStringAsFixed(4)}m Hz=${hz.toStringAsFixed(3)}° V=${v.toStringAsFixed(3)}°',
      );
      notifyListeners();
    } else if (type == 'bleDbg') {
      final msg = event['message'] as String? ?? '';
      DiagnosticsService.instance.log('BLE_DBG', msg);
    } else if (type == 'error') {
      _isMeasurementInFlight = false;
      final code = (event['code'] as num?)?.toInt() ?? -1;
      final msg = event['message'] as String? ?? 'Erreur inconnue';
      _telemetry = _telemetry.copyWith(errorCode: code);
      _telemetryCtrl.add(_telemetry);
      DiagnosticsService.instance.log('DISTO_ERR', 'Code $code: $msg');
      notifyListeners();
    }
  }

  Timer? _trackingTimer;
  bool _isMeasurementInFlight = false;
  DateTime? _inFlightStartedAt;

  @override
  DistoStatus get status => _status;

  @override
  DistoLiveTelemetry get latestTelemetry => _telemetry;

  @override
  bool get isSimulated => false;

  @override
  Stream<DistoConnectionState> get connectionStateStream =>
      _connStateCtrl.stream;

  @override
  Stream<DistoLiveTelemetry> get telemetryStream => _telemetryCtrl.stream;

  @override
  Stream<RawDistoMeasurement> get measurementStream => _measurementCtrl.stream;

  Future<void> _ensurePermissions() async {
    if (Platform.isAndroid) {
      await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.locationWhenInUse,
      ].request();
    }
    await _methodChannel.invokeMethod('requestPermissions');
  }

  @override
  Future<void> startScan({bool showAllBle = false}) async {
    if (_isScanning) return;
    _isScanning = true;
    _discovered.clear();
    _scanCtrl.add(const []);
    _status = _status.copyWith(connectionState: DistoConnectionState.scanning);
    _connStateCtrl.add(DistoConnectionState.scanning);
    DiagnosticsService.instance.log(
      'BLE',
      'Scan démarré (${showAllBle ? "tous appareils BLE" : "filtre Leica DISTO"})...',
    );
    notifyListeners();
    try {
      await _ensurePermissions();
      await _methodChannel.invokeMethod('scan', {'showAll': showAllBle});
      Future<void>.delayed(const Duration(seconds: 10), () {
        if (_isScanning) {
          _isScanning = false;
          if (!_status.isConnected) {
            _status =
                _status.copyWith(connectionState: DistoConnectionState.disconnected);
            _connStateCtrl.add(DistoConnectionState.disconnected);
          }
          notifyListeners();
        }
      });
    } on PlatformException catch (e) {
      _isScanning = false;
      _status = _status.copyWith(
        isConnected: false,
        connectionState: DistoConnectionState.disconnected,
      );
      _connStateCtrl.add(DistoConnectionState.disconnected);
      DiagnosticsService.instance
          .log('BLE_ERR', 'Scan impossible (${e.code}): ${e.message}');
      notifyListeners();
    }
  }

  @override
  Stream<List<DistoDevice>> scanDevices() => _scanCtrl.stream;

  Future<void> connectToAddress(String address) => connect(address);

  @override
  Future<void> connect([String? deviceId]) async {
    if (deviceId == null || deviceId.isEmpty) {
      await startScan();
      return;
    }
    _isScanning = false;
    _status = _status.copyWith(connectionState: DistoConnectionState.connecting);
    _connStateCtrl.add(DistoConnectionState.connecting);
    DiagnosticsService.instance.log('BLE', 'Connexion en cours vers $deviceId...');
    notifyListeners();
    try {
      await _methodChannel.invokeMethod('connect', {'deviceId': deviceId});
    } on PlatformException catch (e) {
      _status = _status.copyWith(
        isConnected: false,
        connectionState: DistoConnectionState.disconnected,
      );
      _connStateCtrl.add(DistoConnectionState.disconnected);
      DiagnosticsService.instance
          .log('BLE_ERR', 'Connexion échouée (${e.code}): ${e.message}');
      notifyListeners();
    }
  }

  @override
  Future<void> disconnect() async {
    _trackingTimer?.cancel();
    _trackingTimer = null;
    _isMeasurementInFlight = false;
    await _methodChannel.invokeMethod('disconnect');
  }

  @override
  void setBubbleLevelOk(bool ok) {
    _status = _status.copyWith(bubbleLevelOk: ok);
    notifyListeners();
  }

  @override
  Future<void> triggerSingleMeasurement() async {
    if (!_status.isConnected) {
      throw StateError('Aucun DISTO réel connecté.');
    }
    await _methodChannel.invokeMethod('triggerSingleMeasurement');
  }

  Future<void> _pollSingleMeasurementForTracking() async {
    if (!_telemetry.isTracking || !_status.isConnected) return;
    if (_isMeasurementInFlight) {
      if (_inFlightStartedAt != null &&
          DateTime.now().difference(_inFlightStartedAt!) >
              const Duration(seconds: 2)) {
        _isMeasurementInFlight = false;
      } else {
        return;
      }
    }
    _isMeasurementInFlight = true;
    _inFlightStartedAt = DateTime.now();
    try {
      await triggerSingleMeasurement();
    } catch (_) {
      _isMeasurementInFlight = false;
    }
  }

  @override
  Future<void> startContinuousMeasurement() async {
    if (!_status.isConnected) {
      throw StateError('Aucun DISTO réel connecté.');
    }
    _trackingTimer?.cancel();
    _isMeasurementInFlight = false;
    _telemetry = _telemetry.copyWith(isTracking: true);
    _telemetryCtrl.add(_telemetry);
    notifyListeners();

    _trackingTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _pollSingleMeasurementForTracking(),
    );
    unawaited(_pollSingleMeasurementForTracking());
  }

  @override
  Future<void> stopContinuousMeasurement() async {
    _trackingTimer?.cancel();
    _trackingTimer = null;
    _isMeasurementInFlight = false;
    _telemetry = _telemetry.copyWith(isTracking: false);
    _telemetryCtrl.add(_telemetry);
    notifyListeners();
  }

  @override
  Future<void> clearDevice() async {
    _trackingTimer?.cancel();
    _trackingTimer = null;
    _isMeasurementInFlight = false;
    await _methodChannel.invokeMethod('clearDevice');
    _telemetry = _telemetry.copyWith(isTracking: false, errorCode: 0);
    _telemetryCtrl.add(_telemetry);
    notifyListeners();
  }

  @override
  Future<void> startP2PMode() async {
    if (!_status.isConnected) {
      throw StateError('Aucun DISTO réel connecté.');
    }
    DiagnosticsService.instance
        .log('BLE', 'Envoi commande officielle StartMeasurePlan (raiseEvent 100)...');
    await _methodChannel.invokeMethod('startP2PMode');
  }

  @override
  Future<RawDistoMeasurement> measureManual({
    required double hzDeg,
    required double vDeg,
    required double slopeDistM,
  }) async {
    await triggerSingleMeasurement();
    return _measurementCtrl.stream.first.timeout(
      const Duration(seconds: 10),
    );
  }

  @override
  Future<List<RawDistoMeasurement>> simulateRectangularRoom() async {
    throw UnsupportedError(
      'La simulation de pièce est réservée au Mode Simulateur.',
    );
  }

  @override
  void dispose() {
    _trackingTimer?.cancel();
    _sub?.cancel();
    _scanCtrl.close();
    _connStateCtrl.close();
    _telemetryCtrl.close();
    _measurementCtrl.close();
    super.dispose();
  }
}
