import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'disto_hardware_service.dart';

/// Real P2P bubble: it displays the inclination actually sent by the device.
///
/// * DST 360 attached: the IMU quaternion stream gives a live two-axis level.
/// * DISTO X4 alone: no tilt stream outside a measurement. The widget then
///   shows the last measured inclination and says so explicitly.
class P2PBubblePanel extends StatefulWidget {
  final DistoLiveTelemetry telemetry;
  final double bubbleSize;
  final bool showHint;

  const P2PBubblePanel({
    super.key,
    required this.telemetry,
    this.bubbleSize = 168,
    this.showHint = true,
  });

  @override
  State<P2PBubblePanel> createState() => _P2PBubblePanelState();
}

class _P2PBubblePanelState extends State<P2PBubblePanel> {
  Timer? _ageTimer;

  @override
  void initState() {
    super.initState();
    // Refresh the "age" wording even when no BLE frame arrives.
    _ageTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted || !widget.telemetry.tiltValid) return;
      setState(() {});
    });
  }

  @override
  void dispose() {
    _ageTimer?.cancel();
    super.dispose();
  }

  String get _sourceLabel => switch (widget.telemetry.tiltSource) {
        DistoTiltSource.quaternion => 'Centrale inertielle DST 360 (quaternion)',
        DistoTiltSource.inclination =>
          'Capteur d\'inclinaison du DISTO X4 (mesure)',
        DistoTiltSource.simulated => 'Simulateur',
        _ => 'Aucune source',
      };

  @override
  Widget build(BuildContext context) {
    final t = widget.telemetry;
    final theme = Theme.of(context);
    final ok = t.bubbleInTolerance;
    final live = t.tiltIsLive;

    final Color stateColor;
    if (!t.tiltValid) {
      stateColor = Colors.blueGrey;
    } else if (ok) {
      stateColor = const Color(0xFF2ECC71);
    } else if (t.tiltTotalDeg <= 2.0) {
      stateColor = const Color(0xFFFFB300);
    } else {
      stateColor = const Color(0xFFE53935);
    }

    final String status;
    if (!t.tiltValid) {
      status = 'Aucune inclinaison reçue';
    } else if (live) {
      status = ok
          ? 'Niveau en direct — dans la tolérance'
          : 'Niveau en direct — hors tolérance';
    } else if (t.tiltAgeMs >= 0) {
      final s = (t.tiltAgeMs / 1000).round();
      status = 'Dernière inclinaison mesurée — il y a $s s';
    } else {
      status = 'Dernière inclinaison mesurée';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: widget.bubbleSize,
              height: widget.bubbleSize,
              child: CustomPaint(
                painter: _P2PBubblePainter(
                  tiltXDeg: t.tiltValid ? t.tiltXDeg : 0.0,
                  tiltYDeg: t.tiltValid ? t.tiltYDeg : 0.0,
                  valid: t.tiltValid,
                  live: live,
                  color: stateColor,
                  dark: theme.brightness == Brightness.dark,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Inclinaison',
                    style: theme.textTheme.labelMedium
                        ?.copyWith(color: theme.hintColor),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    t.tiltValid
                        ? 'X: ${t.tiltXDeg >= 0 ? '+' : ''}${t.tiltXDeg.toStringAsFixed(1)}° | Y: ${t.tiltYDeg >= 0 ? '+' : ''}${t.tiltYDeg.toStringAsFixed(1)}°'
                        : 'X: -- | Y: --',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                      color: stateColor,
                    ),
                  ),
                  const SizedBox(height: 4),
                  _tiltRow('X', t.tiltXDeg, stateColor, t.tiltValid),
                  _tiltRow('Y', t.tiltYDeg, stateColor, t.tiltValid),
                  const Divider(height: 14),
                  Text(
                    'Écart total  ${t.tiltValid ? '${t.tiltTotalDeg.toStringAsFixed(2)}°' : '--'}',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  Text(
                    'Tolérance  ${DistoLiveTelemetry.tiltToleranceDeg.toStringAsFixed(1)}°',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: theme.hintColor,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(
              live ? Icons.sensors : Icons.history,
              size: 15,
              color: stateColor,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                status,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: stateColor,
                ),
              ),
            ),
          ],
        ),
        Text(
          'Source : $_sourceLabel',
          style: TextStyle(fontSize: 11, color: theme.hintColor),
        ),
        if (t.inclinationStatus != 0)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              'Statut d\'inclinaison DST 360 : code ${t.inclinationStatus} '
              '(0 = valide)',
              style: const TextStyle(fontSize: 11, color: Color(0xFFFFB300)),
            ),
          ),
        if (widget.showHint && !t.tiltValid)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Le DISTO X4 seul ne transmet pas son inclinaison en continu : '
              'elle arrive avec chaque mesure. Posez-le sur le DST 360 pour '
              'une bulle temps réel.',
              style: TextStyle(fontSize: 11, color: theme.hintColor),
            ),
          ),
      ],
    );
  }

  Widget _tiltRow(String axis, double value, Color color, bool valid) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Row(
        children: [
          SizedBox(
            width: 14,
            child: Text(
              axis,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontWeight: FontWeight.bold,
                fontSize: 12,
              ),
            ),
          ),
          Text(
            valid ? '${value >= 0 ? '+' : ''}${value.toStringAsFixed(2)}°' : '--',
            style: TextStyle(
              fontFamily: 'monospace',
              fontWeight: FontWeight.bold,
              fontSize: 16,
              color: valid ? color : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _P2PBubblePainter extends CustomPainter {
  /// Full radius of the vial covers ±5°.
  static const double rangeDeg = 5.0;

  final double tiltXDeg;
  final double tiltYDeg;
  final bool valid;
  final bool live;
  final Color color;
  final bool dark;

  _P2PBubblePainter({
    required this.tiltXDeg,
    required this.tiltYDeg,
    required this.valid,
    required this.live,
    required this.color,
    required this.dark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 4;

    final fill = Paint()
      ..shader = RadialGradient(
        colors: dark
            ? const [Color(0xFF17324A), Color(0xFF0B1117)]
            : const [Color(0xFFE8F1F8), Color(0xFFF7FAFC)],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, fill);

    // Vial rim.
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = (dark ? Colors.white : Colors.black).withValues(alpha: 0.25),
    );

    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = (dark ? Colors.white : Colors.black).withValues(alpha: 0.16);

    // 1°, 2°, 3° and 4° rings.
    for (var deg = 1.0; deg <= 4.0; deg += 1.0) {
      canvas.drawCircle(center, radius * deg / rangeDeg, gridPaint);
    }
    canvas.drawLine(
      Offset(center.dx - radius, center.dy),
      Offset(center.dx + radius, center.dy),
      gridPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - radius),
      Offset(center.dx, center.dy + radius),
      gridPaint,
    );

    // Tolerance circle: filled disc + ring.
    final tolR = radius * DistoLiveTelemetry.tiltToleranceDeg / rangeDeg;
    canvas.drawCircle(
      center,
      tolR,
      Paint()
        ..color = const Color(0xFF2ECC71).withValues(alpha: valid ? 0.18 : 0.08),
    );
    canvas.drawCircle(
      center,
      tolR,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = const Color(0xFF2ECC71).withValues(alpha: 0.8),
    );

    // Bubble. X is east-west, Y is north-south: screen Y grows downwards.
    final bx = center.dx + (tiltXDeg / rangeDeg) * radius;
    final by = center.dy - (tiltYDeg / rangeDeg) * radius;
    final bubble = Offset(bx, by);
    final maxR = radius - 12;
    final limited = (bubble - center).distance > maxR
        ? center + (bubble - center) / (bubble - center).distance * maxR
        : bubble;

    canvas.drawCircle(
      limited,
      13,
      Paint()..color = color.withValues(alpha: valid ? 0.28 : 0.12),
    );
    canvas.drawCircle(limited, 8.5, Paint()..color = color);
    canvas.drawCircle(
      limited,
      8.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Colors.white.withValues(alpha: 0.85),
    );

    // Axis labels.
    _text(canvas, 'X', Offset(center.dx + radius - 12, center.dy + 2),
        dark ? Colors.white70 : Colors.black54);
    _text(canvas, 'Y', Offset(center.dx + 4, center.dy - radius + 2),
        dark ? Colors.white70 : Colors.black54);

    if (!valid) {
      _text(
        canvas,
        '--',
        Offset(center.dx - 8, center.dy - 7),
        dark ? Colors.white38 : Colors.black38,
        size: 14,
      );
    } else if (live) {
      canvas.drawCircle(
        Offset(size.width - 14, 14),
        4,
        Paint()..color = const Color(0xFF2ECC71),
      );
    }
  }

  void _text(Canvas canvas, String text, Offset pos, Color color,
      {double size = 10}) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: size,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, pos);
  }

  @override
  bool shouldRepaint(covariant _P2PBubblePainter oldDelegate) =>
      oldDelegate.tiltXDeg != tiltXDeg ||
      oldDelegate.tiltYDeg != tiltYDeg ||
      oldDelegate.valid != valid ||
      oldDelegate.live != live ||
      oldDelegate.color != color ||
      oldDelegate.dark != dark;
}
