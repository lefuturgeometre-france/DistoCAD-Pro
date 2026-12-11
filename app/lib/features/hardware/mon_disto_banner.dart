import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';
import '../projects/topo_project_controller.dart';
import 'disto_hardware_service.dart';

enum TrackingRecordMode { freePreview, autoDistance, autoTime }

class MonDistoBanner extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;
  final VoidCallback? onToggleHardwareMode;

  const MonDistoBanner({
    super.key,
    required this.controller,
    required this.hardware,
    this.onToggleHardwareMode,
  });

  @override
  State<MonDistoBanner> createState() => _MonDistoBannerState();
}

class _MonDistoBannerState extends State<MonDistoBanner> {
  bool _expanded = false;
  StreamSubscription<DistoLiveTelemetry>? _telSub;
  StreamSubscription<RawDistoMeasurement>? _measSub;

  DistoLiveTelemetry _telemetry = const DistoLiveTelemetry();
  TrackingRecordMode _recordMode = TrackingRecordMode.freePreview;
  double _autoDistStepM = 0.50;
  double _autoTimeStepS = 1.0;

  double? _minDist;
  double? _maxDist;
  double? _minZ;
  double? _maxZ;
  ({double x, double y, double z})? _lastAutoPt;
  DateTime? _lastAutoTime;
  int _autoCount = 0;

  @override
  void initState() {
    super.initState();
    _telemetry = widget.hardware.latestTelemetry;
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant MonDistoBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hardware != widget.hardware) {
      _telSub?.cancel();
      _measSub?.cancel();
      _telemetry = widget.hardware.latestTelemetry;
      _subscribe();
    }
  }

  void _subscribe() {
    _telSub = widget.hardware.telemetryStream.listen(_onTelemetry);
    _measSub = widget.hardware.measurementStream.listen(_onDeviceMeasurement);
  }

  Future<void> _onDeviceMeasurement(RawDistoMeasurement m) async {
    if (!m.fromDeviceButton) return;
    if (!mounted) return;
    // Record point triggered by physical DISTO button or triggerSingleMeasurement
    await widget.controller.recordMeasurement(
      measurement: m,
      pointNumber: widget.controller.suggestNextPointNumber(),
      code: '',
      label: '',
      targetHeight: AppConstants.defaultTargetHeight,
    );
  }

  void _onTelemetry(DistoLiveTelemetry t) {
    if (!mounted) return;
    final livePt = widget.controller.computeLivePoint(t);
    if (t.isTracking || t.laserOn) {
      widget.controller.setLiveLaserPoint(livePt);
    } else {
      widget.controller.setLiveLaserPoint(null);
    }

    if (t.isTracking && t.distanceM > 0) {
      _minDist = _minDist == null ? t.distanceM : math.min(_minDist!, t.distanceM);
      _maxDist = _maxDist == null ? t.distanceM : math.max(_maxDist!, t.distanceM);
      if (livePt != null) {
        _minZ = _minZ == null ? livePt.z : math.min(_minZ!, livePt.z);
        _maxZ = _maxZ == null ? livePt.z : math.max(_maxZ!, livePt.z);
        _maybeAutoRecord(t, livePt);
      }
    }

    setState(() => _telemetry = t);
  }

  Future<void> _maybeAutoRecord(
    DistoLiveTelemetry t,
    ({double x, double y, double z}) pt,
  ) async {
    if (_recordMode == TrackingRecordMode.freePreview) return;

    bool shouldRecord = false;
    if (_recordMode == TrackingRecordMode.autoDistance) {
      if (_lastAutoPt == null) {
        shouldRecord = true;
      } else {
        final dx = pt.x - _lastAutoPt!.x;
        final dy = pt.y - _lastAutoPt!.y;
        final dz = pt.z - _lastAutoPt!.z;
        final d3 = math.sqrt(dx * dx + dy * dy + dz * dz);
        if (d3 >= _autoDistStepM) shouldRecord = true;
      }
    } else if (_recordMode == TrackingRecordMode.autoTime) {
      final now = DateTime.now();
      if (_lastAutoTime == null ||
          now.difference(_lastAutoTime!).inMilliseconds >=
              (_autoTimeStepS * 1000).round()) {
        shouldRecord = true;
      }
    }

    if (shouldRecord) {
      _lastAutoPt = pt;
      _lastAutoTime = DateTime.now();
      _autoCount++;
      final activeCode = widget.controller.selectedPoint?.code ?? '';
      await widget.controller.recordMeasurement(
        measurement: RawDistoMeasurement(
          hzDeg: t.hzDeg,
          vDeg: t.vDeg,
          slopeDistM: t.distanceM,
        ),
        pointNumber: widget.controller.suggestNextPointNumber(),
        code: activeCode,
        label: 'Track #$_autoCount',
        targetHeight: AppConstants.defaultTargetHeight,
      );
    }
  }

  Future<void> _toggleTracking() async {
    if (_telemetry.isTracking) {
      await widget.hardware.stopContinuousMeasurement();
      widget.controller.setLiveLaserPoint(null);
    } else {
      setState(() {
        _minDist = null;
        _maxDist = null;
        _minZ = null;
        _maxZ = null;
        _lastAutoPt = null;
        _lastAutoTime = null;
        _autoCount = 0;
        _expanded = true;
      });
      await widget.hardware.startContinuousMeasurement();
    }
  }

  Future<void> _captureNow() async {
    final t = _telemetry;
    if (t.distanceM <= 0) return;
    await widget.controller.recordMeasurement(
      measurement: RawDistoMeasurement(
        hzDeg: t.hzDeg,
        vDeg: t.vDeg,
        slopeDistM: t.distanceM,
      ),
      pointNumber: widget.controller.suggestNextPointNumber(),
      code: widget.controller.selectedPoint?.code ?? '',
      label: 'Capture live',
      targetHeight: AppConstants.defaultTargetHeight,
    );
  }

  Future<void> _showBleDevicesDialog() async {
    await widget.hardware.connect();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Appareils Leica DISTO (BLE)'),
        content: SizedBox(
          width: 360,
          height: 240,
          child: StreamBuilder<List<DistoDevice>>(
            stream: widget.hardware.scanDevices(),
            builder: (ctx, snap) {
              final devices = snap.data ?? const [];
              if (devices.isEmpty) {
                return const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text('Recherche des DISTO X4 à proximité...'),
                    ],
                  ),
                );
              }
              return ListView.separated(
                itemCount: devices.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final d = devices[i];
                  return ListTile(
                    leading: const Icon(Icons.bluetooth),
                    title: Text(d.name),
                    subtitle: Text('${d.id} (${d.rssi} dBm)'),
                    onTap: () async {
                      Navigator.pop(ctx);
                      await widget.hardware.connect(d.id);
                    },
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Fermer'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _telSub?.cancel();
    _measSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.hardware,
      builder: (context, _) {
        final st = widget.hardware.status;
        final t = _telemetry;
        final livePt = widget.controller.computeLivePoint(t);
        final deltaZ =
            (_minZ != null && _maxZ != null) ? (_maxZ! - _minZ!) : 0.0;
        final levelOk = st.bubbleLevelOk;

        return Card(
          margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Compact status bar (always visible)
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          st.isConnected
                              ? Icons.bluetooth_connected
                              : Icons.bluetooth_disabled,
                          size: 18,
                          color: st.isConnected
                              ? Colors.greenAccent
                              : Colors.redAccent,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          st.deviceName,
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                        const SizedBox(width: 8),
                        Icon(Icons.battery_std,
                            size: 16,
                            color: st.batteryPercent > 20
                                ? Colors.green
                                : Colors.orange),
                        Text('${st.batteryPercent}%',
                            style: const TextStyle(fontSize: 12)),
                        if (st.dst360Attached) ...[
                          const SizedBox(width: 8),
                          const Chip(
                            label: Text('DST 360',
                                style: TextStyle(fontSize: 10)),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                        const SizedBox(width: 8),
                        Icon(
                          Icons.adjust,
                          size: 16,
                          color: levelOk ? Colors.green : Colors.red,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          'X:${t.tiltXDeg.toStringAsFixed(1)}° Y:${t.tiltYDeg.toStringAsFixed(1)}°',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: levelOk ? Colors.green : Colors.red,
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (!widget.hardware.isSimulated && !st.isConnected)
                          FilledButton.tonalIcon(
                            onPressed: _showBleDevicesDialog,
                            icon: const Icon(Icons.bluetooth_searching,
                                size: 16),
                            label: const Text('Scanner DISTO'),
                          ),
                        if (widget.onToggleHardwareMode != null)
                          TextButton(
                            onPressed: widget.onToggleHardwareMode,
                            child: Text(
                              widget.hardware.isSimulated
                                  ? 'Simu'
                                  : 'DISTO Réel',
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                        FilledButton.tonal(
                          onPressed: () => widget.hardware.setLaser(!t.laserOn),
                          child: Text(
                            t.laserOn ? 'Laser ON' : 'Laser OFF',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        FilledButton(
                          onPressed: () =>
                              widget.hardware.triggerSingleMeasurement(),
                          child: const Text('Mesurer (1 pt)',
                              style: TextStyle(fontSize: 11)),
                        ),
                        FilledButton.tonal(
                          style: t.isTracking
                              ? FilledButton.styleFrom(
                                  backgroundColor: Colors.red.shade700,
                                  foregroundColor: Colors.white,
                                )
                              : null,
                          onPressed: _toggleTracking,
                          child: Text(
                            t.isTracking ? 'Stop Continu' : 'Continu (ON)',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                        IconButton(
                          tooltip: _expanded
                              ? 'Replier Mon DISTO'
                              : 'Déplier Mon DISTO',
                          icon: Icon(_expanded
                              ? Icons.expand_less
                              : Icons.expand_more),
                          onPressed: () =>
                              setState(() => _expanded = !_expanded),
                        ),
                      ],
                    ),
                  ],
                ),

                // Expandable Virtual LCD & Tracking panel
                if (_expanded) ...[
                  const Divider(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF101923),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.cyanAccent.withValues(alpha: 0.35)),
                    ),
                    child: Wrap(
                      spacing: 18,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        _lcdCell('Di (inclinée)',
                            '${t.distanceM.toStringAsFixed(4)} m'),
                        _lcdCell('Dh (horiz.)',
                            '${t.horizontalDistM.toStringAsFixed(4)} m'),
                        _lcdCell('Hz', '${t.hzDeg.toStringAsFixed(2)}°'),
                        _lcdCell('V (zénith)', '${t.vDeg.toStringAsFixed(2)}°'),
                        _lcdCell(
                          'XYZ Direct',
                          livePt == null
                              ? '--'
                              : '${livePt.x.toStringAsFixed(3)}, ${livePt.y.toStringAsFixed(3)}, ${livePt.z.toStringAsFixed(3)}',
                        ),
                      ],
                    ),
                  ),
                  if (t.isTracking) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Chip(
                          label: Text(
                            'Tracking: Act=${t.distanceM.toStringAsFixed(3)}m | Min=${_minDist?.toStringAsFixed(3) ?? "--"}m | Max=${_maxDist?.toStringAsFixed(3) ?? "--"}m | ΔZ=${deltaZ.toStringAsFixed(3)}m',
                            style: const TextStyle(
                                fontFamily: 'monospace', fontSize: 11),
                          ),
                        ),
                        SegmentedButton<TrackingRecordMode>(
                          segments: const [
                            ButtonSegment(
                              value: TrackingRecordMode.freePreview,
                              label: Text('Aperçu libre',
                                  style: TextStyle(fontSize: 11)),
                            ),
                            ButtonSegment(
                              value: TrackingRecordMode.autoDistance,
                              label: Text('Auto (m)',
                                  style: TextStyle(fontSize: 11)),
                            ),
                            ButtonSegment(
                              value: TrackingRecordMode.autoTime,
                              label: Text('Auto (s)',
                                  style: TextStyle(fontSize: 11)),
                            ),
                          ],
                          selected: {_recordMode},
                          onSelectionChanged: (s) =>
                              setState(() => _recordMode = s.first),
                        ),
                        if (_recordMode == TrackingRecordMode.freePreview)
                          FilledButton.icon(
                            onPressed: _captureNow,
                            icon: const Icon(Icons.add_location_alt, size: 16),
                            label: const Text('Capturer'),
                          ),
                        if (_recordMode == TrackingRecordMode.autoDistance)
                          DropdownButton<double>(
                            value: _autoDistStepM,
                            items: const [
                              DropdownMenuItem(
                                  value: 0.25, child: Text('Tous les 0.25 m')),
                              DropdownMenuItem(
                                  value: 0.50, child: Text('Tous les 0.50 m')),
                              DropdownMenuItem(
                                  value: 1.00, child: Text('Tous les 1.00 m')),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _autoDistStepM = v);
                            },
                          ),
                        if (_recordMode == TrackingRecordMode.autoTime)
                          DropdownButton<double>(
                            value: _autoTimeStepS,
                            items: const [
                              DropdownMenuItem(
                                  value: 0.5, child: Text('Toutes les 0.5 s')),
                              DropdownMenuItem(
                                  value: 1.0, child: Text('Toutes les 1.0 s')),
                              DropdownMenuItem(
                                  value: 2.0, child: Text('Toutes les 2.0 s')),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _autoTimeStepS = v);
                            },
                          ),
                        TextButton.icon(
                          onPressed: widget.hardware.clearDevice,
                          icon: const Icon(Icons.clear, size: 16),
                          label: const Text('Clear'),
                        ),
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _lcdCell(String label, String val) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: Colors.cyanAccent, fontSize: 10),
        ),
        Text(
          val,
          style: const TextStyle(
            color: Colors.white,
            fontFamily: 'monospace',
            fontWeight: FontWeight.bold,
            fontSize: 15,
          ),
        ),
      ],
    );
  }
}
