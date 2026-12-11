import 'package:material_ui/material_ui.dart';

import '../../src/rust/db/models.dart';
import '../../src/rust/math/cogo.dart';
import '../hardware/disto_hardware_service.dart';
import '../projects/topo_project_controller.dart';

class StakeoutDialog extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;
  final MeasuredPointDto initialTarget;

  const StakeoutDialog({
    super.key,
    required this.controller,
    required this.hardware,
    required this.initialTarget,
  });

  @override
  State<StakeoutDialog> createState() => _StakeoutDialogState();
}

class _StakeoutDialogState extends State<StakeoutDialog> {
  late MeasuredPointDto _target;
  final _hzCtrl = TextEditingController(text: '0.00');
  final _vCtrl = TextEditingController(text: '90.00');
  final _diCtrl = TextEditingController(text: '5.000');
  final _htCtrl = TextEditingController(text: '1.50');
  final _tolCtrl = TextEditingController(text: '5.0');
  StakeoutResultDto? _result;
  String? _error;

  @override
  void initState() {
    super.initState();
    _target = widget.initialTarget;
  }

  @override
  void dispose() {
    _hzCtrl.dispose();
    _vCtrl.dispose();
    _diCtrl.dispose();
    _htCtrl.dispose();
    _tolCtrl.dispose();
    super.dispose();
  }

  double _parse(TextEditingController c, double fallback) =>
      double.tryParse(c.text.replaceAll(',', '.')) ?? fallback;

  Future<void> _measureAndGuide() async {
    try {
      final m = await widget.hardware.measureManual(
        hzDeg: _parse(_hzCtrl, 0.0),
        vDeg: _parse(_vCtrl, 90.0),
        slopeDistM: _parse(_diCtrl, 5.0),
      );
      _hzCtrl.text = m.hzDeg.toStringAsFixed(2);
      _vCtrl.text = m.vDeg.toStringAsFixed(2);
      _diCtrl.text = m.slopeDistM.toStringAsFixed(4);

      final res = await widget.controller.computeStakeout(
        target: _target,
        hzDeg: m.hzDeg,
        vDeg: m.vDeg,
        slopeDistM: m.slopeDistM,
        targetHeightM: _parse(_htCtrl, 1.5),
        toleranceMm: _parse(_tolCtrl, 5.0),
      );
      setState(() {
        _result = res;
        _error = null;
      });
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  String _formatMm(double meters) {
    final mm = meters * 1000.0;
    if (mm.abs() >= 100.0) {
      return '${(meters * 100.0).toStringAsFixed(1)} cm';
    }
    return '${mm.toStringAsFixed(1)} mm';
  }

  @override
  Widget build(BuildContext context) {
    final res = _result;
    final ok = res?.withinTolerance ?? false;

    return AlertDialog(
      title: Text('Implantation (Piquetage) — ${_target.pointNumber}'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Cible : X=${_target.x.toStringAsFixed(3)} m  '
                'Y=${_target.y.toStringAsFixed(3)} m  '
                'Z=${_target.z.toStringAsFixed(3)} m',
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _hzCtrl,
                      decoration: const InputDecoration(labelText: 'Hz (°)'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: _vCtrl,
                      decoration: const InputDecoration(labelText: 'V (°)'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: _diCtrl,
                      decoration: const InputDecoration(labelText: 'Di (m)'),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: _tolCtrl,
                      decoration: const InputDecoration(labelText: 'Tol (mm)'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _measureAndGuide,
                icon: const Icon(Icons.radar),
                label: const Text('Viser / Actualiser guidage'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: const TextStyle(color: Colors.red)),
              ],
              if (res != null) ...[
                const SizedBox(height: 14),
                Card(
                  color: (ok ? Colors.green : Colors.orange)
                      .withValues(alpha: 0.16),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        Icon(
                          ok ? Icons.check_circle : Icons.my_location,
                          size: 48,
                          color: ok ? Colors.green : Colors.orange,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          ok
                              ? 'POINT EN TOLÉRANCE (ΔXY = ${_formatMm(res.deltaXy)})'
                              : 'GUIDAGE EN COURS (ΔXY = ${_formatMm(res.deltaXy)})',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: ok ? Colors.green : Colors.orange,
                          ),
                        ),
                        const Divider(),
                        ListTile(
                          dense: true,
                          leading: Icon(
                            res.deltaHzDeg >= 0
                                ? Icons.rotate_right
                                : Icons.rotate_left,
                          ),
                          title: Text(
                            res.deltaHzDeg >= 0
                                ? 'Tourner à DROITE'
                                : 'Tourner à GAUCHE',
                          ),
                          trailing: Text(
                            '${res.deltaHzDeg.abs().toStringAsFixed(2)}° (${res.deltaHzGon.abs().toStringAsFixed(2)} gon)',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        ListTile(
                          dense: true,
                          leading: Icon(
                            res.deltaDh >= 0
                                ? Icons.arrow_upward
                                : Icons.arrow_downward,
                          ),
                          title: Text(
                            res.deltaDh >= 0 ? 'Éloigner (Avancer)' : 'Rapprocher (Reculer)',
                          ),
                          trailing: Text(
                            _formatMm(res.deltaDh.abs()),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        ListTile(
                          dense: true,
                          leading: Icon(
                            res.deltaZ >= 0
                                ? Icons.vertical_align_top
                                : Icons.vertical_align_bottom,
                          ),
                          title: Text(res.deltaZ >= 0 ? 'Monter' : 'Descendre'),
                          trailing: Text(
                            _formatMm(res.deltaZ.abs()),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}
