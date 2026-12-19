import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';

import '../../core/app_theme.dart';
import '../../core/constants.dart';
import '../canvas_2d/topo_canvas_view.dart';
import '../coding/coding_manager_screen.dart';
import '../diagnostics/diagnostics_service.dart';
import '../diagnostics/help_screen.dart';
import '../diagnostics/logs_screen.dart';
import '../hardware/disto_hardware_service.dart';
import '../photo_measure/photo_measure_view.dart';
import '../projects/topo_project_controller.dart';
import '../settings/settings_screen.dart';
import '../settings/settings_service.dart';
import '../smart_room/smart_room_view.dart';
import '../viewer_3d/topo_3d_view.dart';
import '../workspace_menus/menu_connection_view.dart';
import '../workspace_menus/menu_control_view.dart';
import '../workspace_menus/menu_exports_view.dart';
import '../workspace_menus/menu_facades_view.dart';
import '../workspace_menus/menu_live_telemetry_view.dart';
import '../workspace_menus/menu_points_view.dart';
import '../workspace_menus/menu_stakeout_view.dart';
import '../workspace_menus/menu_stations_view.dart';
import 'tachymeter_keypad.dart';

enum WorkspaceMenu {
  leve,
  smartRoom,
  photoCotee,
  connexion,
  tempsReel,
  stations,
  points,
  facades,
  controle,
  implantation,
  export,
}

/// Small-screen layout of the "Levé & Codes" menu.
enum MobilePaneLayout { map, keypad, both }

class WorkspaceScreen extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;
  final VoidCallback? onToggleHardwareMode;
  final AppThemeStyle themeStyle;
  final VoidCallback onToggleTheme;

  const WorkspaceScreen({
    super.key,
    required this.controller,
    required this.hardware,
    this.onToggleHardwareMode,
    required this.themeStyle,
    required this.onToggleTheme,
  });

  @override
  State<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends State<WorkspaceScreen> {
  WorkspaceMenu _activeMenu = WorkspaceMenu.leve;
  MobilePaneLayout _mobilePane = MobilePaneLayout.both;
  final _pointCtrl = TextEditingController();
  final _labelCtrl = TextEditingController();
  final _htCtrl = TextEditingController(
    text: AppConstants.defaultTargetHeight.toStringAsFixed(2),
  );
  int? _lastSyncedPointId;
  StreamSubscription<RawDistoMeasurement>? _measSub;
  StreamSubscription<DistoLiveTelemetry>? _telSub;

  // Continuous measurement & auto-record in "Levé & Codes"
  bool _autoRecordContinuous = false;
  bool _autoRecordByDistance = false;
  int _autoRecordIntervalSec = 2;
  double _autoRecordDistStepM = 0.50;
  int _autoRecordCount = 0;
  DateTime? _lastAutoRecordAt;
  ({double x, double y, double z})? _lastAutoRecordPt;

  static const _menuDefs = <(WorkspaceMenu menu, IconData icon, String label)>[
    (WorkspaceMenu.leve, Icons.edit_location_alt_outlined, 'Levé & Codes'),
    (WorkspaceMenu.smartRoom, Icons.meeting_room_outlined, 'Smart Room'),
    (WorkspaceMenu.photoCotee, Icons.photo_camera_outlined, 'Photo Cotée'),
    (WorkspaceMenu.connexion, Icons.bluetooth, 'Connexion'),
    (WorkspaceMenu.tempsReel, Icons.speed, 'Temps Réel'),
    (WorkspaceMenu.stations, Icons.change_history, 'Stations'),
    (WorkspaceMenu.points, Icons.table_rows_outlined, 'Points'),
    (WorkspaceMenu.facades, Icons.view_quilt_outlined, 'Façades'),
    (WorkspaceMenu.controle, Icons.fact_check_outlined, 'Contrôle'),
    (WorkspaceMenu.implantation, Icons.navigation_outlined, 'Implantation'),
    (WorkspaceMenu.export, Icons.ios_share, 'Export'),
  ];

  @override
  void initState() {
    super.initState();
    _pointCtrl.text = widget.controller.nextPointNumber;
    widget.controller.addListener(_syncSelection);
    _subscribeHardware();
  }

  @override
  void didUpdateWidget(covariant WorkspaceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hardware != widget.hardware) {
      _measSub?.cancel();
      _telSub?.cancel();
      _subscribeHardware();
    }
  }

  void _subscribeHardware() {
    _measSub = widget.hardware.measurementStream.listen(_onHardwareMeasurement);
    _telSub = widget.hardware.telemetryStream.listen(_onHardwareTelemetry);
  }

  void _onHardwareTelemetry(DistoLiveTelemetry t) {
    if (!mounted) return;
    // Keep the laser cursor on the map for the live stream and for the last
    // measurement (handy right after a single shot).
    if (t.distanceM > 0) {
      widget.controller.setLiveLaserPoint(widget.controller.computeLivePoint(t));
    } else {
      widget.controller.setLiveLaserPoint(null);
    }
  }

  Future<void> _onHardwareMeasurement(RawDistoMeasurement m) async {
    if (!mounted) return;
    // Ignore simulated manual calls (handled directly by _quickMeasure)
    if (widget.hardware.isSimulated && !m.fromDeviceButton) return;
    if (!m.slopeDistM.isFinite ||
        m.slopeDistM <= 0 ||
        !m.hzDeg.isFinite ||
        !m.vDeg.isFinite) {
      return;
    }
    // Without DST 360, simple distance measurements MUST NOT touch the P2P survey!
    if (!widget.hardware.isSimulated &&
        !widget.hardware.status.dst360Attached) {
      return;
    }
    // Only "Levé & Codes" records automatically. Temps Réel, Implantation and
    // the other menus are display-only. The 1 s continuous loop never records.
    if (_activeMenu != WorkspaceMenu.leve) return;

    var codeToApply = '';
    if (widget.hardware.latestTelemetry.isTracking) {
      if (!_autoRecordContinuous) return;
      final now = DateTime.now();
      final livePt = widget.controller.computeLivePoint(
        widget.hardware.latestTelemetry.copyWith(
          distanceM: m.slopeDistM,
          hzDeg: m.hzDeg,
          vDeg: m.vDeg,
        ),
      );
      if (_autoRecordByDistance) {
        if (livePt != null && _lastAutoRecordPt != null) {
          final dx = livePt.x - _lastAutoRecordPt!.x;
          final dy = livePt.y - _lastAutoRecordPt!.y;
          final dz = livePt.z - _lastAutoRecordPt!.z;
          final d = math.sqrt(dx * dx + dy * dy + dz * dz);
          if (d < _autoRecordDistStepM) return;
        }
      } else {
        if (_lastAutoRecordAt != null &&
            now.difference(_lastAutoRecordAt!).inMilliseconds <
                _autoRecordIntervalSec * 1000) {
          return;
        }
      }
      _lastAutoRecordAt = now;
      _lastAutoRecordPt = livePt;
      _autoRecordCount++;
      codeToApply = widget.controller.lastUsedCode ?? '';
    }

    final ptNum = _pointCtrl.text.trim().isEmpty
        ? widget.controller.suggestNextPointNumber()
        : _pointCtrl.text.trim();
    DiagnosticsService.instance.log(
      'DISTO',
      'Enregistrement mesure $ptNum: Hz=${m.hzDeg.toStringAsFixed(2)}° V=${m.vDeg.toStringAsFixed(2)}° Di=${m.slopeDistM.toStringAsFixed(4)}m',
    );
    await widget.controller.recordMeasurement(
      measurement: m,
      pointNumber: ptNum,
      code: codeToApply,
      label: '',
      targetHeight: _targetHeight,
    );
    SettingsService.instance.playMeasurementFeedback();
    if (mounted) {
      _pointCtrl.text = widget.controller.nextPointNumber;
    }
  }

  void _syncSelection() {
    if (_pointCtrl.text.isEmpty) {
      _pointCtrl.text = widget.controller.nextPointNumber;
    }
    final sel = widget.controller.selectedPoint;
    if (sel != null && sel.observationId.toInt() != _lastSyncedPointId) {
      _lastSyncedPointId = sel.observationId.toInt();
      _labelCtrl.text = sel.label;
      _htCtrl.text = sel.targetHeight.toStringAsFixed(2);
    }
  }

  @override
  void dispose() {
    _measSub?.cancel();
    _telSub?.cancel();
    widget.controller.removeListener(_syncSelection);
    _pointCtrl.dispose();
    _labelCtrl.dispose();
    _htCtrl.dispose();
    super.dispose();
  }

  double get _targetHeight =>
      double.tryParse(_htCtrl.text.replaceAll(',', '.')) ??
      AppConstants.defaultTargetHeight;

  Future<void> _quickMeasure() async {
    try {
      final t = widget.hardware.latestTelemetry;
      final RawDistoMeasurement m;
      if (widget.hardware.isSimulated) {
        m = await widget.hardware.measureManual(
          hzDeg: t.hzDeg,
          vDeg: t.vDeg,
          slopeDistM: t.distanceM > 0.05 ? t.distanceM : 5.0,
        );
      } else {
        await widget.hardware.triggerSingleMeasurement();
        return;
      }
      DiagnosticsService.instance.log(
        'DISTO',
        'Mesure Levé: Hz=${m.hzDeg.toStringAsFixed(2)}° V=${m.vDeg.toStringAsFixed(2)}° Di=${m.slopeDistM.toStringAsFixed(4)}m',
      );
      await widget.controller.recordMeasurement(
        measurement: m,
        pointNumber: _pointCtrl.text.trim().isEmpty
            ? widget.controller.suggestNextPointNumber()
            : _pointCtrl.text.trim(),
        code: '',
        label: '',
        targetHeight: _targetHeight,
      );
      SettingsService.instance.playMeasurementFeedback();
      _pointCtrl.text = widget.controller.nextPointNumber;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _applyCodeToSelected(String code) async {
    // Remember the code even when no point is selected yet (the operator often
    // picks the code before measuring).
    widget.controller.setLastUsedCode(code);
    final sel = widget.controller.selectedPoint;
    if (sel == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Mesurez ou sélectionnez un point avant de le codifier.'),
        ),
      );
      return;
    }
    final upper = code.trim().toUpperCase();
    final isRefCode = upper == 'REF' || upper.startsWith('53');
    await widget.controller.updateObservationCoding(
      observationId: sel.observationId.toInt(),
      code: code,
      label: _labelCtrl.text.trim(),
      isReferencePoint: sel.isReferencePoint || isRefCode,
    );
  }

  void _showSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('Paramètres & Outils',
                  style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('Paramètres Généraux (Unités, Thème, Chantier)'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Éditeur de Table de Codes & Profils'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        CodingManagerScreen(controller: widget.controller),
                  ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.terminal),
              title: const Text('Logs & Diagnostic'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const LogsScreen()),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.help_outline),
              title: const Text('Aide & Documentation (Hors-ligne)'),
              onTap: () {
                Navigator.pop(ctx);
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const HelpScreen()),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPinnedMiniBanner() {
    if (!widget.controller.pinMiniBanner) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: widget.hardware,
      builder: (_, _) {
        final t = widget.hardware.latestTelemetry;
        final hasAngles =
            widget.hardware.isSimulated || widget.hardware.status.dst360Attached;
        final livePt =
            hasAngles ? widget.controller.computeLivePoint(t) : null;
        return Container(
          margin: const EdgeInsets.fromLTRB(8, 6, 8, 0),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF101923),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Wrap(
            spacing: 16,
            children: [
              Text('Di: ${t.distanceM.toStringAsFixed(3)} m',
                  style: const TextStyle(
                      color: Colors.cyanAccent,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold)),
              Text(
                'Hz: ${hasAngles ? "${t.hzDeg.toStringAsFixed(2)}°" : "--"}',
                style: const TextStyle(
                    color: Colors.white, fontFamily: 'monospace'),
              ),
              Text(
                !hasAngles || livePt == null
                    ? 'Z: --'
                    : 'X:${livePt.x.toStringAsFixed(2)} Y:${livePt.y.toStringAsFixed(2)} Z:${livePt.z.toStringAsFixed(2)}',
                style: const TextStyle(
                    color: Colors.amberAccent, fontFamily: 'monospace'),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCanvasArea(bool isWide) {
    final mode = widget.controller.viewMode;
    return switch (mode) {
      WorkspaceViewMode.plan2d => TopoCanvasView(
          controller: widget.controller,
          isFacadeMode: false,
        ),
      WorkspaceViewMode.facade => TopoCanvasView(
          controller: widget.controller,
          isFacadeMode: true,
        ),
      WorkspaceViewMode.view3d => Topo3DView(controller: widget.controller),
      WorkspaceViewMode.split2d3d => isWide
          ? Row(
              children: [
                Expanded(
                  child: TopoCanvasView(
                    controller: widget.controller,
                    isFacadeMode: false,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(child: Topo3DView(controller: widget.controller)),
              ],
            )
          : TopoCanvasView(
              controller: widget.controller,
              isFacadeMode: false,
            ),
    };
  }

  Widget _buildContinuousLeveBar({bool compact = false}) {
    final isTracking = widget.hardware.latestTelemetry.isTracking;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                style: isTracking
                    ? FilledButton.styleFrom(
                        backgroundColor: Colors.red.shade700,
                        foregroundColor: Colors.white,
                        padding: EdgeInsets.symmetric(
                            vertical: compact ? 8 : 10),
                      )
                    : FilledButton.styleFrom(
                        padding: EdgeInsets.symmetric(
                            vertical: compact ? 8 : 10),
                      ),
                onPressed: () async {
                  if (isTracking) {
                    setState(() => _autoRecordContinuous = false);
                    await widget.hardware.stopContinuousMeasurement();
                  } else {
                    setState(() {
                      _autoRecordCount = 0;
                      _lastAutoRecordAt = null;
                      _lastAutoRecordPt = null;
                    });
                    await widget.hardware.startContinuousMeasurement();
                  }
                },
                icon: Icon(isTracking ? Icons.stop : Icons.sensors, size: 17),
                label: Text(
                  isTracking ? 'STOP' : 'Mesure Continue (1 s)',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.bold),
                ),
              ),
            ),
            if (isTracking) ...[
              const SizedBox(width: 6),
              FilterChip(
                avatar: Icon(
                  Icons.fiber_manual_record,
                  size: 13,
                  color: _autoRecordContinuous ? Colors.red : Colors.grey,
                ),
                label: Text(
                  _autoRecordContinuous
                      ? 'REC CONTINU ($_autoRecordCount pts)'
                      : 'Enreg. Continu',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: _autoRecordContinuous ? Colors.red.shade200 : null,
                  ),
                ),
                selected: _autoRecordContinuous,
                visualDensity: VisualDensity.compact,
                onSelected: (v) => setState(() {
                  _autoRecordContinuous = v;
                  _lastAutoRecordAt = null;
                  _lastAutoRecordPt = null;
                  if (v) _autoRecordCount = 0;
                }),
              ),
            ],
          ],
        ),
        if (isTracking && _autoRecordContinuous) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ChoiceChip(
                label: Text('Temps: ${_autoRecordIntervalSec}s',
                    style: const TextStyle(fontSize: 11)),
                selected: !_autoRecordByDistance,
                visualDensity: VisualDensity.compact,
                onSelected: (_) {
                  setState(() {
                    if (!_autoRecordByDistance) {
                      _autoRecordIntervalSec =
                          _autoRecordIntervalSec == 1
                              ? 2
                              : (_autoRecordIntervalSec == 2 ? 5 : 1);
                    }
                    _autoRecordByDistance = false;
                  });
                },
              ),
              ChoiceChip(
                label: Text(
                    'Dist: ${_autoRecordDistStepM.toStringAsFixed(2)}m',
                    style: const TextStyle(fontSize: 11)),
                selected: _autoRecordByDistance,
                visualDensity: VisualDensity.compact,
                onSelected: (_) {
                  setState(() {
                    if (_autoRecordByDistance) {
                      _autoRecordDistStepM =
                          _autoRecordDistStepM == 0.50 ? 1.00 : 0.50;
                    }
                    _autoRecordByDistance = true;
                  });
                },
              ),
              if ((widget.controller.lastUsedCode ?? '').isNotEmpty)
                Text(
                  'Code: ${widget.controller.lastUsedCode}',
                  style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: Colors.amber),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildLeveKeypadPanel({bool isCompact = false}) {
    final sel = widget.controller.selectedPoint;
    final headerCard = Card(
      margin: isCompact ? EdgeInsets.zero : null,
      child: Padding(
        padding: EdgeInsets.all(isCompact ? 6 : 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  sel != null ? Icons.edit_location_alt : Icons.dialpad,
                  size: 16,
                  color: sel != null ? Colors.amber : null,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    sel != null
                        ? 'Point : ${sel.pointNumber} ${sel.code.isNotEmpty ? "[${sel.code}]" : ""}'
                        : 'Codification Tachéomètre',
                    style: Theme.of(context).textTheme.titleSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (sel != null)
                  FilterChip(
                    label: const Text('Repère',
                        style: TextStyle(fontSize: 11)),
                    selected: sel.isReferencePoint,
                    visualDensity: VisualDensity.compact,
                    onSelected: (v) {
                      widget.controller.updateObservationCoding(
                        observationId: sel.observationId.toInt(),
                        code: sel.code,
                        label: _labelCtrl.text,
                        isReferencePoint: v,
                      );
                    },
                  ),
              ],
            ),
            SizedBox(height: isCompact ? 4 : 6),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _pointCtrl,
                    decoration: const InputDecoration(
                        labelText: 'N°', isDense: true),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _htCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                        labelText: 'ht (m)', isDense: true),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _labelCtrl,
                    decoration: const InputDecoration(
                        labelText: 'Libellé', isDense: true),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    if (isCompact) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            headerCard,
            const SizedBox(height: 4),
            Expanded(
              child: Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: TachymeterKeypad(
                    currentCode: sel?.code ?? '',
                    lastUsedCode: widget.controller.lastUsedCode,
                    onApplyCode: _applyCodeToSelected,
                    compact: true,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: _quickMeasure,
            icon: const Icon(Icons.radar),
            label: Text(
              (!kReleaseMode && widget.hardware.isSimulated)
                  ? 'MESURER (Simulé)'
                  : 'MESURER (DISTO)',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(height: 6),
          _buildContinuousLeveBar(),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  headerCard,
                  const SizedBox(height: 8),
                  TachymeterKeypad(
                    currentCode: sel?.code ?? '',
                    lastUsedCode: widget.controller.lastUsedCode,
                    onApplyCode: _applyCodeToSelected,
                    compact: false,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLeveMenu(bool isWide) {
    final canvas = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildPinnedMiniBanner(),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: _buildCanvasArea(isWide),
          ),
        ),
      ],
    );

    if (isWide) {
      return Row(
        children: [
          Expanded(flex: 7, child: canvas),
          const VerticalDivider(width: 1),
          SizedBox(width: 340, child: _buildLeveKeypadPanel()),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_mobilePane == MobilePaneLayout.both) ...[
          Expanded(flex: 4, child: canvas),
          const Divider(height: 1),
          Expanded(flex: 6, child: _buildLeveKeypadPanel(isCompact: true)),
        ] else if (_mobilePane == MobilePaneLayout.map)
          Expanded(child: canvas)
        else
          Expanded(child: _buildLeveKeypadPanel(isCompact: true)),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.hardware.latestTelemetry.isTracking) ...[
                  _buildContinuousLeveBar(compact: true),
                  const SizedBox(height: 4),
                ],
                Row(
                  children: [
                    FilledButton.tonalIcon(
                      style: widget.hardware.latestTelemetry.isTracking
                          ? FilledButton.styleFrom(
                              backgroundColor: Colors.red.shade700,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 11),
                            )
                          : FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 11),
                            ),
                      onPressed: () async {
                        final isTracking =
                            widget.hardware.latestTelemetry.isTracking;
                        if (isTracking) {
                          setState(() => _autoRecordContinuous = false);
                          await widget.hardware.stopContinuousMeasurement();
                        } else {
                          setState(() {
                            _autoRecordCount = 0;
                            _lastAutoRecordAt = null;
                            _lastAutoRecordPt = null;
                          });
                          await widget.hardware.startContinuousMeasurement();
                        }
                      },
                      icon: Icon(
                        widget.hardware.latestTelemetry.isTracking
                            ? Icons.stop
                            : Icons.sensors,
                        size: 18,
                      ),
                      label: Text(
                        widget.hardware.latestTelemetry.isTracking
                            ? 'STOP'
                            : 'Continu',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 11),
                        ),
                        onPressed: _quickMeasure,
                        icon: const Icon(Icons.radar, size: 18),
                        label: Text(
                          (!kReleaseMode && widget.hardware.isSimulated)
                              ? 'MESURER (Simulé)'
                              : 'MESURER (DISTO)',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Compact live banner for phones.
  Widget _buildCompactTelemetryBanner() {
    final t = widget.hardware.latestTelemetry;
    final hasAngles =
        widget.hardware.isSimulated || widget.hardware.status.dst360Attached;
    return Material(
      color: const Color(0xFF101923),
      child: InkWell(
        onTap: () => setState(() => _activeMenu = WorkspaceMenu.tempsReel),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            children: [
              Icon(
                t.isTracking ? Icons.sensors : Icons.straighten,
                size: 14,
                color: t.isTracking ? const Color(0xFF2ECC71) : Colors.cyanAccent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _bannerValue(
                          'Di', '${t.distanceM.toStringAsFixed(3)} m'),
                      _bannerValue(
                          'Hz', hasAngles ? '${t.hzDeg.toStringAsFixed(2)}°' : '--'),
                      _bannerValue(
                          'V', hasAngles ? '${t.vDeg.toStringAsFixed(2)}°' : '--'),
                      _bannerValue(
                        'Bulle',
                        t.tiltValid
                            ? '${t.tiltTotalDeg.toStringAsFixed(2)}°'
                            : '--',
                        color: t.bubbleInTolerance
                            ? const Color(0xFF2ECC71)
                            : Colors.amberAccent,
                      ),
                    ],
                  ),
                ),
              ),
              // Always-visible 3-state selector, even outside "Levé & Codes".
              _compactPaneButton(
                icon: Icons.map_outlined,
                tooltip: 'Carte seule',
                mode: MobilePaneLayout.map,
              ),
              _compactPaneButton(
                icon: Icons.dialpad,
                tooltip: 'Clavier seul',
                mode: MobilePaneLayout.keypad,
              ),
              _compactPaneButton(
                icon: Icons.vertical_split_outlined,
                tooltip: 'Carte et clavier',
                mode: MobilePaneLayout.both,
              ),
              const Icon(Icons.chevron_right, size: 16, color: Colors.white54),
            ],
          ),
        ),
      ),
    );
  }

  Widget _compactPaneButton({
    required IconData icon,
    required String tooltip,
    required MobilePaneLayout mode,
  }) {
    final selected = _mobilePane == mode;
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 30, height: 30),
      onPressed: () => setState(() {
        _mobilePane = mode;
        _activeMenu = WorkspaceMenu.leve;
      }),
      icon: Icon(
        icon,
        size: 17,
        color: selected ? Colors.cyanAccent : Colors.white54,
      ),
    );
  }

  Widget _bannerValue(String label, String value, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.only(right: 14),
      child: Text(
        '$label $value',
        style: TextStyle(
          color: color ?? Colors.white,
          fontFamily: 'monospace',
          fontSize: 11.5,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildActiveMenuBody(bool isWide) {
    return switch (_activeMenu) {
      WorkspaceMenu.leve => _buildLeveMenu(isWide),
      WorkspaceMenu.smartRoom => SmartRoomView(
          controller: widget.controller,
          hardware: widget.hardware,
        ),
      WorkspaceMenu.photoCotee => PhotoMeasureView(
          controller: widget.controller,
          hardware: widget.hardware,
        ),
      WorkspaceMenu.connexion => MenuConnectionView(
          controller: widget.controller,
          hardware: widget.hardware,
          onToggleHardwareMode: widget.onToggleHardwareMode,
        ),
      WorkspaceMenu.tempsReel => MenuLiveTelemetryView(
          controller: widget.controller,
          hardware: widget.hardware,
        ),
      WorkspaceMenu.stations => MenuStationsView(
          controller: widget.controller,
          hardware: widget.hardware,
        ),
      WorkspaceMenu.points => MenuPointsView(
          controller: widget.controller,
          onCenterPoint: (pt) {
            widget.controller.selectPoint(pt.observationId.toInt());
            setState(() => _activeMenu = WorkspaceMenu.leve);
          },
        ),
      WorkspaceMenu.facades => MenuFacadesView(
          controller: widget.controller,
          onOpenFacadeOnCanvas: () {
            widget.controller.setViewMode(WorkspaceViewMode.facade);
            setState(() => _activeMenu = WorkspaceMenu.leve);
          },
        ),
      WorkspaceMenu.controle => MenuControlView(
          controller: widget.controller,
          onReturnToCanvas: () =>
              setState(() => _activeMenu = WorkspaceMenu.leve),
        ),
      WorkspaceMenu.implantation => MenuStakeoutView(
          controller: widget.controller,
          hardware: widget.hardware,
        ),
      WorkspaceMenu.export => MenuExportsView(controller: widget.controller),
    };
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.controller, widget.hardware]),
      builder: (context, _) {
        final surveyName = widget.controller.activeSurvey?.name ?? 'Relevé';
        final projectName =
            widget.controller.activeProject?.name ?? 'DistoCAD Pro';
        final disto = widget.hardware.status;
        final mode = widget.controller.viewMode;
        final facades = widget.controller.facades;

        return LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 900;
            final isNarrow = constraints.maxWidth < 700;

            return Scaffold(
              drawer: isWide
                  ? null
                  : Drawer(
                      child: SafeArea(
                        child: ListView(
                          children: [
                            DrawerHeader(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  Text(projectName,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 16)),
                                  Text(surveyName),
                                ],
                              ),
                            ),
                            for (final (menu, icon, label) in _menuDefs)
                              ListTile(
                                leading: Icon(icon),
                                title: Text(label),
                                selected: _activeMenu == menu,
                                onTap: () {
                                  Navigator.pop(context);
                                  setState(() => _activeMenu = menu);
                                },
                              ),
                            const Divider(),
                            ListTile(
                              leading: const Icon(Icons.settings_outlined),
                              title: const Text('Paramètres & Outils'),
                              onTap: () {
                                Navigator.pop(context);
                                _showSettingsSheet();
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
              appBar: AppBar(
                titleSpacing: isNarrow ? 4 : 8,
                title: isNarrow
                    ? Text(
                        surveyName,
                        style: const TextStyle(fontSize: 14),
                        overflow: TextOverflow.ellipsis,
                      )
                    : Row(
                        children: [
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(surveyName,
                                    style: const TextStyle(fontSize: 15),
                                    overflow: TextOverflow.ellipsis),
                                Text(projectName,
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                    overflow: TextOverflow.ellipsis),
                              ],
                            ),
                          ),
                        ],
                      ),
                actions: isNarrow
                    ? [
                        IconButton(
                          tooltip: disto.isConnected
                              ? 'DISTO connecté'
                              : 'Connecter le DISTO',
                          onPressed: () => setState(
                              () => _activeMenu = WorkspaceMenu.connexion),
                          icon: Icon(
                            disto.isConnected
                                ? Icons.bluetooth_connected
                                : Icons.bluetooth_disabled,
                            color: disto.isConnected ? Colors.green : Colors.red,
                            size: 20,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Thème',
                          onPressed: widget.onToggleTheme,
                          icon: Icon(
                            switch (widget.themeStyle) {
                              AppThemeStyle.dark => Icons.light_mode,
                              AppThemeStyle.light => Icons.wb_sunny,
                              AppThemeStyle.sunlight => Icons.dark_mode,
                            },
                            size: 20,
                          ),
                        ),
                        PopupMenuButton<String>(
                          tooltip: 'Outils',
                          icon: const Icon(Icons.more_vert, size: 20),
                          onSelected: (v) {
                            if (v == 'undo') {
                              widget.controller.undo();
                            } else if (v == 'redo') {
                              widget.controller.redo();
                            } else if (v == 'plan') {
                              widget.controller
                                  .setViewMode(WorkspaceViewMode.plan2d);
                            } else if (v == 'facade') {
                              widget.controller
                                  .setViewMode(WorkspaceViewMode.facade);
                            } else if (v == '3d') {
                              widget.controller
                                  .setViewMode(WorkspaceViewMode.view3d);
                            } else if (v == 'settings') {
                              _showSettingsSheet();
                            }
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'undo',
                              enabled: widget.controller.canUndo,
                              child: const Text('Annuler (Undo)'),
                            ),
                            PopupMenuItem(
                              value: 'redo',
                              enabled: widget.controller.canRedo,
                              child: const Text('Rétablir (Redo)'),
                            ),
                            const PopupMenuDivider(),
                            const PopupMenuItem(
                                value: 'plan', child: Text('Vue Plan 2D')),
                            const PopupMenuItem(
                                value: 'facade', child: Text('Vue Façade')),
                            const PopupMenuItem(
                                value: '3d', child: Text('Vue 3D')),
                            const PopupMenuDivider(),
                            const PopupMenuItem(
                              value: 'settings',
                              child: Text('Paramètres & Outils'),
                            ),
                          ],
                        ),
                      ]
                    : [
                  if (_activeMenu == WorkspaceMenu.leve) ...[
                    SegmentedButton<WorkspaceViewMode>(
                      segments: [
                        const ButtonSegment(
                          value: WorkspaceViewMode.plan2d,
                          label: Text('Plan 2D', style: TextStyle(fontSize: 11)),
                        ),
                        const ButtonSegment(
                          value: WorkspaceViewMode.facade,
                          label: Text('Façade', style: TextStyle(fontSize: 11)),
                        ),
                        const ButtonSegment(
                          value: WorkspaceViewMode.view3d,
                          label: Text('3D', style: TextStyle(fontSize: 11)),
                        ),
                        if (isWide)
                          const ButtonSegment(
                            value: WorkspaceViewMode.split2d3d,
                            label: Text('2D/3D', style: TextStyle(fontSize: 11)),
                          ),
                      ],
                      selected: {
                        (!isWide && mode == WorkspaceViewMode.split2d3d)
                            ? WorkspaceViewMode.plan2d
                            : mode
                      },
                      onSelectionChanged: (s) =>
                          widget.controller.setViewMode(s.first),
                    ),
                    if (mode == WorkspaceViewMode.facade && facades.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: DropdownButton<int>(
                          value: widget.controller.activeFacade?.id.toInt(),
                          items: facades
                              .map(
                                (f) => DropdownMenuItem<int>(
                                  value: f.id.toInt(),
                                  child: Text(f.name,
                                      style: const TextStyle(fontSize: 12)),
                                ),
                              )
                              .toList(),
                          onChanged: (id) {
                            final f = facades
                                .where((e) => e.id.toInt() == id)
                                .firstOrNull;
                            if (f != null) widget.controller.selectFacade(f);
                          },
                        ),
                      ),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Annuler (Undo)',
                      onPressed: widget.controller.canUndo
                          ? widget.controller.undo
                          : null,
                      icon: const Icon(Icons.undo, size: 19),
                    ),
                    IconButton(
                      tooltip: 'Rétablir (Redo)',
                      onPressed: widget.controller.canRedo
                          ? widget.controller.redo
                          : null,
                      icon: const Icon(Icons.redo, size: 19),
                    ),
                  ],
                  if (widget.controller.activeStation != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ActionChip(
                        avatar: const Icon(Icons.change_history,
                            size: 14, color: Colors.red),
                        label: Text(
                          widget.controller.activeStation!.name,
                          style: const TextStyle(fontSize: 11),
                        ),
                        onPressed: () =>
                            setState(() => _activeMenu = WorkspaceMenu.stations),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ActionChip(
                      avatar: Icon(
                        disto.isConnected
                            ? Icons.bluetooth_connected
                            : Icons.bluetooth_disabled,
                        size: 14,
                        color: disto.isConnected ? Colors.green : Colors.red,
                      ),
                      label: Text(
                        '${disto.batteryPercent}%',
                        style: const TextStyle(fontSize: 11),
                      ),
                      onPressed: () =>
                          setState(() => _activeMenu = WorkspaceMenu.connexion),
                    ),
                  ),
                  IconButton(
                    tooltip: switch (widget.themeStyle) {
                      AppThemeStyle.dark => 'Mode clair',
                      AppThemeStyle.light => 'Mode Plein Soleil',
                      AppThemeStyle.sunlight => 'Mode sombre',
                    },
                    onPressed: widget.onToggleTheme,
                    icon: Icon(switch (widget.themeStyle) {
                      AppThemeStyle.dark => Icons.light_mode,
                      AppThemeStyle.light => Icons.wb_sunny,
                      AppThemeStyle.sunlight => Icons.dark_mode,
                    }),
                  ),
                      ],
              ),
              body: Row(
                children: [
                  if (isWide)
                    LayoutBuilder(
                      builder: (ctx, railBox) => SingleChildScrollView(
                        child: ConstrainedBox(
                          constraints:
                              BoxConstraints(minHeight: railBox.maxHeight),
                          child: IntrinsicHeight(
                            child: NavigationRail(
                              selectedIndex: _activeMenu.index,
                              labelType: NavigationRailLabelType.all,
                              onDestinationSelected: (idx) {
                                final m = WorkspaceMenu.values[idx];
                                setState(() => _activeMenu = m);
                                if (m == WorkspaceMenu.leve) {
                                  widget.hardware.startP2PMode().catchError((_) {});
                                }
                              },
                              trailing: Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: IconButton(
                                  tooltip: 'Paramètres & Outils',
                                  icon: const Icon(Icons.settings_outlined),
                                  onPressed: _showSettingsSheet,
                                ),
                              ),
                              destinations: [
                                for (final (_, icon, label) in _menuDefs)
                                  NavigationRailDestination(
                                    icon: Icon(icon),
                                    label: Text(label,
                                        style: const TextStyle(fontSize: 10)),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (isWide) const VerticalDivider(width: 1),
                  Expanded(
                    child: isNarrow
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildCompactTelemetryBanner(),
                              Expanded(child: _buildActiveMenuBody(false)),
                            ],
                          )
                        : _buildActiveMenuBody(isWide),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
