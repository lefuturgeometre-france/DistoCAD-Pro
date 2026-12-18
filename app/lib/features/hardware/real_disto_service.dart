import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../diagnostics/diagnostics_service.dart';
import '../settings/settings_service.dart';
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
  String? _lastConnectedMac;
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

  static double _normalizeTiltAxisDeg(double angleDeg) {
    if (!angleDeg.isFinite) return 0.0;
    var a = angleDeg % 360.0;
    if (a > 180.0) a -= 360.0;
    if (a < -180.0) a += 360.0;
    if (a >= 45.0 && a <= 135.0) return a - 90.0;
    if (a <= -45.0 && a >= -135.0) return a + 90.0;
    return a;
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
      if (connected && (_lastConnectedMac ?? '').isNotEmpty) {
        _reconnectTimer?.cancel();
        _reconnectTimer = null;
        SettingsService.instance.saveDistoDevice(
          _status.deviceName,
          _lastConnectedMac!,
          makeDefault: true,
        );
      }
      if (!connected) {
        _trackingTimer?.cancel();
        _trackingTimer = null;
        _isMeasurementInFlight = false;
        _measurementRequestedByLoop = false;
        _telemetry = _telemetry.copyWith(
          isTracking: false,
          tiltValid: false,
          tiltSource: DistoTiltSource.none,
        );
        if (!_userDisconnected && (_lastConnectedMac ?? '').isNotEmpty) {
          _scheduleReconnect();
        }
      }
      _connStateCtrl.add(state);
      _telemetryCtrl.add(_telemetry);
      DiagnosticsService.instance.log(
        'BLE',
        'Statut: ${state.name} (${_status.deviceName}, bat=$battery%, DST360=$dst360)',
      );
      notifyListeners();
    } else if (type == 'telemetry') {
      final tiltValid =
          event['tiltValid'] as bool? ?? _telemetry.tiltValid;
      final tiltSource =
          event['tiltSource'] as String? ?? _telemetry.tiltSource;
      final rawTiltX = (event['tiltX'] as num?)?.toDouble() ?? _telemetry.tiltXDeg;
      final rawTiltY = (event['tiltY'] as num?)?.toDouble() ?? _telemetry.tiltYDeg;
      final tiltX = _normalizeTiltAxisDeg(rawTiltX);
      final tiltY = _normalizeTiltAxisDeg(rawTiltY);

      _telemetry = _telemetry.copyWith(
        distanceM: (event['distance'] as num?)?.toDouble() ?? _telemetry.distanceM,
        hzDeg: (event['hz'] as num?)?.toDouble() ?? _telemetry.hzDeg,
        vDeg: (event['v'] as num?)?.toDouble() ?? _telemetry.vDeg,
        tiltXDeg: tiltX,
        tiltYDeg: tiltY,
        tiltValid: tiltValid,
        // Use the device-side age: a repeated telemetry frame does not make an
        // old inclination sample fresh again.
        tiltAtMs: tiltValid
            ? DateTime.now().millisecondsSinceEpoch -
                ((event['tiltAgeMs'] as num?)?.toInt() ?? 0)
                    .clamp(0, 600000)
                    .toInt()
            : _telemetry.tiltAtMs,
        tiltSource: tiltSource,
        inclinationStatus: (event['inclinationStatus'] as num?)?.toInt() ??
            _telemetry.inclinationStatus,
        batteryPercent:
            (event['batteryPercent'] as num?)?.toInt() ?? _telemetry.batteryPercent,
        laserOn: event['laserOn'] as bool? ?? _telemetry.laserOn,
        // The 1 s loop is owned by Dart. Native frames must not overwrite
        // `isTracking` (the native tracking command is not used here).
        dst360Attached:
            event['dst360Attached'] as bool? ?? _telemetry.dst360Attached,
        errorCode: (event['errorCode'] as num?)?.toInt() ?? 0,
      );
      _status = _status.copyWith(
        batteryPercent: _telemetry.batteryPercent,
        bubbleLevelOk: _telemetry.bubbleInTolerance,
        dst360Attached: _telemetry.dst360Attached,
      );
      _telemetryCtrl.add(_telemetry);
      // Quaternion frames can arrive tens of times per second: the UI only
      // needs a smooth 6-7 Hz refresh.
      _notifyTelemetry();
    } else if (type == 'measurement') {
      _isMeasurementInFlight = false;
      final fromLoop = _measurementRequestedByLoop;
      _measurementRequestedByLoop = false;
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
      // While the continuous (1 s) loop runs, the samples are used for live
      // guidance only. They are never forwarded as points to record. A frame
      // requested by the loop and answered after "Stop" is also discarded.
      if (!_telemetry.isTracking && !fromLoop) {
        _measurementCtrl.add(m);
      }
      DiagnosticsService.instance.log(
        'DISTO',
        'Mesure ${_telemetry.isTracking ? "continue" : "validée"}: Di=${dist.toStringAsFixed(4)}m Hz=${hz.toStringAsFixed(3)}° V=${v.toStringAsFixed(3)}°',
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
  Timer? _reconnectTimer;
  bool _userDisconnected = false;
  bool _isMeasurementInFlight = false;
  DateTime? _inFlightStartedAt;
  bool _measurementRequestedByLoop = false;
  DateTime _lastTelemetryNotify = DateTime.fromMillisecondsSinceEpoch(0);

  void _notifyTelemetry() {
    final now = DateTime.now();
    if (now.difference(_lastTelemetryNotify) <
        const Duration(milliseconds: 150)) {
      return;
    }
    _lastTelemetryNotify = now;
    notifyListeners();
  }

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

  void _scheduleReconnect() {
    if (_userDisconnected || (_lastConnectedMac ?? '').isEmpty) return;
    if (_reconnectTimer?.isActive ?? false) return;
    DiagnosticsService.instance.log(
      'BLE',
      'Reconnexion automatique planifiée vers $_lastConnectedMac...',
    );
    _reconnectTimer = Timer.periodic(const Duration(seconds: 4), (t) {
      if (_userDisconnected ||
          _status.isConnected ||
          (_lastConnectedMac ?? '').isEmpty) {
        t.cancel();
        _reconnectTimer = null;
        return;
      }
      if (_status.connectionState != DistoConnectionState.connecting) {
        connect(_lastConnectedMac);
      }
    });
  }

  @override
  Future<void> connect([String? deviceId]) async {
    if (deviceId == null || deviceId.isEmpty) {
      await startScan();
      return;
    }
    _userDisconnected = false;
    _isScanning = false;
    _lastConnectedMac = deviceId;
    _status = _status.copyWith(connectionState: DistoConnectionState.connecting);
    _connStateCtrl.add(DistoConnectionState.connecting);
    DiagnosticsService.instance.log('BLE', 'Connexion en cours vers $deviceId...');
    notifyListeners();
    try {
      await _methodChannel.invokeMethod('connect', {'deviceId': deviceId});
    } on PlatformException catch (e) {
      _status = _status.copyWith(
        isConnected: false,
        connectionState: _userDisconnected
            ? DistoConnectionState.disconnected
            : DistoConnectionState.reconnecting,
      );
      _connStateCtrl.add(_status.connectionState);
      DiagnosticsService.instance
          .log('BLE_ERR', 'Connexion échouée (${e.code}): ${e.message}');
      notifyListeners();
      if (!_userDisconnected) {
        _scheduleReconnect();
      }
    }
  }

  @override
  Future<void> disconnect() async {
    _userDisconnected = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _trackingTimer?.cancel();
    _trackingTimer = null;
    _isMeasurementInFlight = false;
    _connStateCtrl.add(DistoConnectionState.disconnected);
    _status = _status.copyWith(
      isConnected: false,
      connectionState: DistoConnectionState.disconnected,
      dst360Attached: false,
      bubbleLevelOk: false,
    );
    _telemetry = _telemetry.copyWith(
      isTracking: false,
      tiltValid: false,
      tiltSource: DistoTiltSource.none,
    );
    _telemetryCtrl.add(_telemetry);
    notifyListeners();
    try {
      await _methodChannel.invokeMethod('disconnect');
    } catch (_) {}
  }

  @override
  void setBubbleLevelOk(bool ok) {
    _status = _status.copyWith(bubbleLevelOk: ok);
    notifyListeners();
  }

  /// Safety window for the anti-overlap lock. The DISTO X4 never gets a new
  /// request while one is still pending, but a lost answer cannot block the
  /// continuous loop forever.
  static const Duration inFlightTimeout = Duration(milliseconds: 2500);

  @override
  Future<void> triggerSingleMeasurement() async {
    if (!_status.isConnected) {
      throw StateError('Aucun DISTO réel connecté.');
    }
    await _sendMeasurementRequest();
  }

  Future<void> _sendMeasurementRequest({bool fromLoop = false}) async {
    _measurementRequestedByLoop = fromLoop;
    _isMeasurementInFlight = true;
    _inFlightStartedAt = DateTime.now();
    try {
      await _methodChannel.invokeMethod('triggerSingleMeasurement');
    } catch (_) {
      _isMeasurementInFlight = false;
      rethrow;
    }
  }

  Future<void> _pollSingleMeasurementForTracking() async {
    if (!_telemetry.isTracking || !_status.isConnected) return;
    if (_isMeasurementInFlight) {
      final started = _inFlightStartedAt;
      if (started != null && DateTime.now().difference(started) > inFlightTimeout) {
        _isMeasurementInFlight = false;
      } else {
        return;
      }
    }
    try {
      await _sendMeasurementRequest(fromLoop: true);
    } catch (e) {
      _isMeasurementInFlight = false;
      DiagnosticsService.instance.log('DISTO_ERR', 'Mesure continue: $e');
    }
  }

  @override
  Future<void> startContinuousMeasurement() async {
    if (!_status.isConnected) {
      throw StateError('Aucun DISTO réel connecté.');
    }
    _trackingTimer?.cancel();
    _trackingTimer = null;
    _isMeasurementInFlight = false;
    _telemetry = _telemetry.copyWith(isTracking: true, laserOn: true);
    _telemetryCtrl.add(_telemetry);
    notifyListeners();

    // One simple measurement per second. The lock + 2.5 s timeout keep the
    // DISTO X4 from being flooded (error 245) when a frame is slow.
    _trackingTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _pollSingleMeasurementForTracking(),
    );
    unawaited(_pollSingleMeasurementForTracking());
  }

  @override
  Future<void> stopContinuousMeasurement() async {
    _trackingTimer?.cancel();
    _trackingTimer = null;
    _isMeasurementInFlight = false;
    // Do not reset `_measurementRequestedByLoop`: a frame already requested by
    // the loop must still be recognised as "not a point" when it arrives.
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
    if (!_status.dst360Attached) {
      DiagnosticsService.instance.log(
        'BLE',
        'DST 360 non détecté : mode P2P ignoré (DISTO X4 seul).',
      );
      return;
    }
    DiagnosticsService.instance
        .log('BLE', 'Envoi commande officielle StartMeasurePlan (raiseEvent 100)...');
    await _methodChannel.invokeMethod('startP2PMode');
  }

  @override
  Future<void> startSmartRoomMode() async {
    if (!_status.isConnected) return;
    DiagnosticsService.instance
        .log('BLE', 'Activation Smart Room sur Leica (raiseEvent 200)...');
    await _methodChannel.invokeMethod('startSmartRoomMode');
  }

  @override
  Future<void> startBaseMode() async {
    if (!_status.isConnected) return;
    if (_status.dst360Attached) {
      // With DST 360 attached, stay in P2P mode to avoid Error 243 on DistanceDC
      DiagnosticsService.instance.log(
        'BLE',
        'DST 360 actif : maintien du mode P2P pour éviter l\'erreur 243 (utilisation de la distance P2P).',
      );
      return;
    }
    DiagnosticsService.instance
        .log('BLE', 'Activation Mode Normal / Plan Classique sur Leica (raiseEvent 300)...');
    await _methodChannel.invokeMethod('startBaseMode');
  }

  @override
  Future<void> refreshTilt() async {
    if (!_status.isConnected) return;
    try {
      await _methodChannel.invokeMethod('refreshTilt');
    } catch (_) {}
  }

  @override
  Future<RawDistoMeasurement> measureManual({
    required double hzDeg,
    required double vDeg,
    required double slopeDistM,
  }) async {
    // Subscribe before triggering so a fast answer cannot be missed.
    final answer =
        _measurementCtrl.stream.first.timeout(const Duration(seconds: 10));
    await triggerSingleMeasurement();
    return answer;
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
    _reconnectTimer?.cancel();
    _sub?.cancel();
    _scanCtrl.close();
    _connStateCtrl.close();
    _telemetryCtrl.close();
    _measurementCtrl.close();
    super.dispose();
  }
}
