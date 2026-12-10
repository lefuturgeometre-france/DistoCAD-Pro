import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../hardware/disto_hardware_service.dart';
import '../projects/topo_project_controller.dart';

class P2PLevelingDialog extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;

  const P2PLevelingDialog({
    super.key,
    required this.controller,
    required this.hardware,
  });

  @override
  State<P2PLevelingDialog> createState() => _P2PLevelingDialogState();
}

class _P2PLevelingDialogState extends State<P2PLevelingDialog> {
  double _tiltXDeg = 0.12;
  double _tiltYDeg = -0.08;
  late final TextEditingController _hiCtrl;
  Timer? _tiltTimer;

  @override
  void initState() {
    super.initState();
    final hi = widget.controller.activeStation?.instrumentHeight ?? 1.50;
    _hiCtrl = TextEditingController(text: hi.toStringAsFixed(2));
    _tiltTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted) return;
      final t = DateTime.now().millisecondsSinceEpoch / 1000.0;
      if (widget.hardware.status.bubbleLevelOk) {
        setState(() {
          _tiltXDeg = 0.08 * math.sin(t * 1.3);
          _tiltYDeg = 0.06 * math.cos(t * 1.1);
        });
      } else {
        setState(() {
          _tiltXDeg = 1.4;
          _tiltYDeg = -0.9;
        });
      }
    });
  }

  @override
  void dispose() {
    _tiltTimer?.cancel();
    _hiCtrl.dispose();
    super.dispose();
  }

  bool get _inTolerance =>
      _tiltXDeg.abs() <= 0.5 && _tiltYDeg.abs() <= 0.5;

  Future<void> _triggerRemoteLaser() async {
    try {
      final m = await widget.hardware.measureManual(
        hzDeg: 0.0,
        vDeg: 90.0,
        slopeDistM: 4.50,
      );
      await widget.controller.recordMeasurement(
        measurement: m,
        pointNumber: widget.controller.nextPointNumber,
        code: '',
        label: 'Mesure P2P',
        targetHeight: 1.50,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Mesure laser P2P enregistrée.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString()), backgroundColor: Colors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ok = _inTolerance;
    return AlertDialog(
      title: const Text('Assistant Mise en Station P2P (DST 360)'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              ok
                  ? 'Trépied nivelé (tolérance ≤ 0.5°)'
                  : 'Hors tolérance — Ajustez le trépied',
              style: TextStyle(
                color: ok ? Colors.green : Colors.red,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: 150,
              height: 150,
              child: CustomPaint(
                painter: _BubbleLevelPainter(
                  tiltXDeg: _tiltXDeg,
                  tiltYDeg: _tiltYDeg,
                  inTolerance: ok,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Inclinaison X : ${_tiltXDeg.toStringAsFixed(2)}°   •   Y : ${_tiltYDeg.toStringAsFixed(2)}°',
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _hiCtrl,
              keyboardType: TextInputType.number,
              decoration:
                  const InputDecoration(labelText: 'Hauteur d\'appareil hi (m)'),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _triggerRemoteLaser,
              icon: const Icon(Icons.radar),
              label: const Text('Déclencher laser à distance'),
            ),
          ],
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

class _BubbleLevelPainter extends CustomPainter {
  final double tiltXDeg;
  final double tiltYDeg;
  final bool inTolerance;

  _BubbleLevelPainter({
    required this.tiltXDeg,
    required this.tiltYDeg,
    required this.inTolerance,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 6;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.blueGrey.withValues(alpha: 0.15)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = inTolerance ? Colors.green : Colors.red
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    canvas.drawCircle(
      center,
      radius * 0.28,
      Paint()
        ..color = Colors.grey
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    final bx = (center.dx + (tiltXDeg / 2.0) * radius)
        .clamp(center.dx - radius + 10, center.dx + radius - 10);
    final by = (center.dy - (tiltYDeg / 2.0) * radius)
        .clamp(center.dy - radius + 10, center.dy + radius - 10);

    canvas.drawCircle(
      Offset(bx, by),
      10,
      Paint()..color = inTolerance ? Colors.green : Colors.orange,
    );
  }

  @override
  bool shouldRepaint(covariant _BubbleLevelPainter oldDelegate) => true;
}
