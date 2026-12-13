import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/db/models.dart';
import '../../src/rust/math/cogo.dart';
import '../hardware/disto_hardware_service.dart';
import '../projects/topo_project_controller.dart';
import '../stakeout/stakeout_map_view.dart';

/// Implantation menu: live 2D map + numeric guidance.
///
/// The map shows the active station, the target (with its tolerance circle) and
/// the point currently sighted by the DISTO. The guidance vector turns green as
/// soon as the target is inside tolerance. The 1 s continuous loop can be
/// started directly from here.
class MenuStakeoutView extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;

  const MenuStakeoutView({
    super.key,
    required this.controller,
    required this.hardware,
  });

  @override
  State<MenuStakeoutView> createState() => _MenuStakeoutViewState();
}

class _MenuStakeoutViewState extends State<MenuStakeoutView> {
  String _search = '';
  MeasuredPointDto? _target;
  final _tolCtrl = TextEditingController(text: '5.0');
  final _htCtrl = TextEditingController(text: '1.50');
  StakeoutResultDto? _result;
  ({double x, double y, double z})? _live;
  StreamSubscription<DistoLiveTelemetry>? _sub;
  bool _computing = false;
  DateTime _lastUpdateAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _sub = widget.hardware.telemetryStream.listen(_onTelemetry);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tolCtrl.dispose();
    _htCtrl.dispose();
    super.dispose();
  }

  double get _tolMm =>
      (double.tryParse(_tolCtrl.text.replaceAll(',', '.')) ?? 5.0)
          .clamp(0.1, 1000.0);

  double get _targetHeight =>
      double.tryParse(_htCtrl.text.replaceAll(',', '.')) ?? 1.50;

  void _onTelemetry(DistoLiveTelemetry t) {
    if (!mounted || _target == null) return;
    // Tilt frames can arrive tens of times per second; the guidance only needs
    // the distance/angles, so cap the UI + Rust update rate at 5 Hz.
    final now = DateTime.now();
    if (now.difference(_lastUpdateAt) < const Duration(milliseconds: 200)) {
      return;
    }
    _lastUpdateAt = now;
    final live = widget.controller.computeLivePoint(t);
    setState(() => _live = live);
    if (t.distanceM <= 0) return;
    unawaited(_refreshGuidance(t));
  }

  Future<void> _refreshGuidance(DistoLiveTelemetry? t) async {
    final target = _target;
    if (target == null || _computing) return;
    final telemetry = t ?? widget.hardware.latestTelemetry;
    if (telemetry.distanceM <= 0) return;
    _computing = true;
    try {
      final res = await widget.controller.computeStakeout(
        target: target,
        hzDeg: telemetry.hzDeg,
        vDeg: telemetry.vDeg,
        slopeDistM: telemetry.distanceM,
        targetHeightM: _targetHeight,
        toleranceMm: _tolMm,
      );
      if (mounted) setState(() => _result = res);
    } catch (_) {
      // No active station yet: the panel already explains what to do.
    } finally {
      _computing = false;
    }
  }

  void _selectTarget(MeasuredPointDto pt) {
    final t = widget.hardware.latestTelemetry;
    setState(() {
      _target = pt;
      _result = null;
      _live = widget.controller.computeLivePoint(t);
    });
    if (t.distanceM > 0) unawaited(_refreshGuidance(t));
  }

  String _mm(double meters) {
    final mm = meters * 1000.0;
    if (mm.abs() >= 100) return '${(meters * 100).toStringAsFixed(1)} cm';
    return '${mm.toStringAsFixed(1)} mm';
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 980;
        final target = _target;

        if (wide) {
          return Row(
            children: [
              SizedBox(width: 340, child: _buildTargetList(context)),
              const VerticalDivider(width: 1),
              Expanded(
                child: target == null
                    ? const _EmptyStakeout()
                    : _buildDetail(context, narrow: false),
              ),
            ],
          );
        }

        if (target == null) return _buildTargetList(context);
        return _buildDetail(context, narrow: true);
      },
    );
  }

  Widget _buildTargetList(BuildContext context) {
    final q = _search.trim().toLowerCase();
    final pts = widget.controller.points.where((p) {
      if (q.isEmpty) return true;
      return p.pointNumber.toLowerCase().contains(q) ||
          p.code.toLowerCase().contains(q) ||
          p.label.toLowerCase().contains(q);
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Implantation (Piquetage)',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              TextField(
                onChanged: (v) => setState(() => _search = v),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search, size: 18),
                  hintText: 'Filtrer le point cible...',
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        if (widget.controller.activeStation == null)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.orange.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Text(
              'Aucune station active : activez une station dans le menu '
              'Stations pour calculer le guidage.',
              style: TextStyle(fontSize: 12),
            ),
          ),
        Expanded(
          child: pts.isEmpty
              ? const Center(
                  child: Text('Aucun point disponible pour l\'implantation.'),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: pts.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (_, i) {
                    final p = pts[pts.length - 1 - i];
                    final selected = _target?.observationId == p.observationId;
                    return Card(
                      color: selected
                          ? Theme.of(context)
                              .colorScheme
                              .primaryContainer
                              .withValues(alpha: 0.35)
                          : null,
                      child: ListTile(
                        leading: const Icon(Icons.navigation_outlined,
                            color: Colors.greenAccent),
                        title: Text(
                          '${p.pointNumber} ${p.code.isNotEmpty ? "[${p.code}]" : ""} ${p.label}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          'X=${p.x.toStringAsFixed(3)}  Y=${p.y.toStringAsFixed(3)}  Z=${p.z.toStringAsFixed(3)}',
                          style: const TextStyle(
                              fontFamily: 'monospace', fontSize: 12),
                        ),
                        trailing: FilledButton.icon(
                          onPressed: () => _selectTarget(p),
                          icon: const Icon(Icons.my_location, size: 16),
                          label: const Text('Guider'),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildDetail(BuildContext context, {required bool narrow}) {
    final target = _target!;
    final station = widget.controller.activeStation;
    final telemetry = widget.hardware.latestTelemetry;
    final res = _result;
    final inTolerance = res?.withinTolerance ?? false;

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (narrow)
                IconButton(
                  tooltip: 'Retour à la liste',
                  onPressed: () => setState(() {
                    _target = null;
                    _result = null;
                  }),
                  icon: const Icon(Icons.arrow_back),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Implantation — ${target.pointNumber}',
                      style: Theme.of(context).textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'Cible X=${target.x.toStringAsFixed(3)}  '
                      'Y=${target.y.toStringAsFixed(3)}  '
                      'Z=${target.z.toStringAsFixed(3)}',
                      style: const TextStyle(
                          fontFamily: 'monospace', fontSize: 11),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (inTolerance)
                const Chip(
                  avatar: Icon(Icons.check_circle,
                      size: 16, color: Color(0xFF2ECC71)),
                  label: Text('EN TOLÉRANCE', style: TextStyle(fontSize: 10)),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 96,
                child: TextField(
                  controller: _tolCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Tol. (mm)',
                    isDense: true,
                  ),
                  onChanged: (_) => unawaited(_refreshGuidance(null)),
                ),
              ),
              SizedBox(
                width: 96,
                child: TextField(
                  controller: _htCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'ht cible (m)',
                    isDense: true,
                  ),
                  onChanged: (_) => unawaited(_refreshGuidance(null)),
                ),
              ),
              FilledButton.tonalIcon(
                style: telemetry.isTracking
                    ? FilledButton.styleFrom(
                        backgroundColor: Colors.red.shade700,
                        foregroundColor: Colors.white,
                      )
                    : null,
                onPressed: () => telemetry.isTracking
                    ? widget.hardware.stopContinuousMeasurement()
                    : widget.hardware.startContinuousMeasurement(),
                icon: Icon(
                  telemetry.isTracking ? Icons.stop : Icons.play_arrow,
                  size: 17,
                ),
                label: Text(
                  telemetry.isTracking ? 'Stop 1 s' : 'Suivi 1 s',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
              IconButton(
                tooltip: 'Mesure simple',
                visualDensity: VisualDensity.compact,
                onPressed: () async {
                  try {
                    await widget.hardware.triggerSingleMeasurement();
                  } catch (e) {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                          content: Text('$e'), backgroundColor: Colors.red),
                    );
                  }
                },
                icon: const Icon(Icons.radar, size: 20),
              ),
            ],
          ),
        ],
      ),
    );

    final map = station == null
        ? const Center(child: Text('Aucune station active.'))
        : StakeoutMapView(
            station: station,
            target: target,
            livePoint: _live,
            toleranceM: _tolMm / 1000.0,
            inTolerance: inTolerance,
            tracking: telemetry.isTracking,
          );

    final indicators = _buildIndicators(context, res);

    if (narrow) {
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            SizedBox(
              height: 300,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: map,
              ),
            ),
            const SizedBox(height: 8),
            indicators,
            const SizedBox(height: 12),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: map,
          ),
        ),
        const SizedBox(height: 8),
        indicators,
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _buildIndicators(BuildContext context, StakeoutResultDto? res) {
    final ok = res?.withinTolerance ?? false;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          _metric(
            context,
            label: 'ΔHz',
            value: res == null
                ? '--'
                : '${res.deltaHzDeg >= 0 ? "+" : ""}${res.deltaHzDeg.toStringAsFixed(2)}°',
            hint: res == null
                ? 'En attente de visée'
                : (res.deltaHzDeg >= 0 ? 'Tourner à DROITE' : 'Tourner à GAUCHE'),
            icon: res == null
                ? Icons.explore_outlined
                : (res.deltaHzDeg >= 0
                    ? Icons.rotate_right
                    : Icons.rotate_left),
            color: Colors.cyanAccent,
          ),
          _metric(
            context,
            label: 'ΔDh',
            value: res == null ? '--' : _mm(res.deltaDh),
            hint: res == null
                ? 'Distance horizontale'
                : (res.deltaDh >= 0 ? 'Éloigner / avancer' : 'Rapprocher / reculer'),
            icon: res == null
                ? Icons.straighten
                : (res.deltaDh >= 0
                    ? Icons.arrow_upward
                    : Icons.arrow_downward),
            color: Colors.amberAccent,
          ),
          _metric(
            context,
            label: 'ΔZ',
            value: res == null ? '--' : _mm(res.deltaZ),
            hint: res == null
                ? 'Altitude'
                : (res.deltaZ >= 0 ? 'Monter' : 'Descendre'),
            icon: res == null
                ? Icons.height
                : (res.deltaZ >= 0
                    ? Icons.vertical_align_top
                    : Icons.vertical_align_bottom),
            color: Colors.lightGreenAccent,
          ),
          _metric(
            context,
            label: 'ΔXY',
            value: res == null ? '--' : _mm(res.deltaXy),
            hint: 'Tolérance ${_tolMm.toStringAsFixed(1)} mm',
            icon: ok ? Icons.check_circle : Icons.my_location,
            color: ok ? const Color(0xFF2ECC71) : const Color(0xFFFF9800),
          ),
        ],
      ),
    );
  }

  Widget _metric(
    BuildContext context, {
    required String label,
    required String value,
    required String hint,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      width: 176,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: TextStyle(fontSize: 10, color: Theme.of(context).hintColor)),
                Text(
                  value,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
                Text(
                  hint,
                  style: const TextStyle(fontSize: 9.5),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyStakeout extends StatelessWidget {
  const _EmptyStakeout();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.navigation_outlined, size: 48, color: Colors.greenAccent),
            const SizedBox(height: 10),
            Text(
              'Choisissez un point cible dans la liste.',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              'La carte affichera la station, la cible, le cercle de tolérance '
              'et la visée du DISTO en direct.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
            ),
          ],
        ),
      ),
    );
  }
}
