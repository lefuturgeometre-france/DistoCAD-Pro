import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../hardware/disto_hardware_service.dart';
import 'smart_room_models.dart';

class WallElevationSheet extends StatefulWidget {
  final SmartRoomModel room;
  final int wallIndex;
  final DistoHardwareService hardware;
  final Future<void> Function(double newLengthM) onRescaleLength;
  final Future<void> Function() onSave;
  final Future<void> Function(String kind) onAddOpening;
  final Future<void> Function() onSplitWall;
  final Future<void> Function() onDeleteWall;

  const WallElevationSheet({
    super.key,
    required this.room,
    required this.wallIndex,
    required this.hardware,
    required this.onRescaleLength,
    required this.onSave,
    required this.onAddOpening,
    required this.onSplitWall,
    required this.onDeleteWall,
  });

  @override
  State<WallElevationSheet> createState() => _WallElevationSheetState();
}

class _WallElevationSheetState extends State<WallElevationSheet> {
  static const _materials = [
    'Placo',
    'Béton',
    'Brique',
    'Parpaing',
    'Bois',
    'Pierre',
  ];

  bool _sideB = false; // Face A (Intérieur) vs Face B (Extérieur)
  String? _distoTarget; // 'len' | 'hLeft' | 'hRight' | 'thick'
  String _refEdgeMode = 'Bord bas'; // Bord bas (défaut) | Bord haut (épaisseur)
  String _prevRefEdgeMode = 'Bord bas';
  int? _draggingCorner; // 0 = left top, 1 = right top
  StreamSubscription<RawDistoMeasurement>? _sub;
  late TextEditingController _lenCtrl;
  late TextEditingController _thickCtrl;
  late TextEditingController _hLeftCtrl;
  late TextEditingController _hRightCtrl;
  late TextEditingController _noteCtrl;
  final FocusNode _lenFocus = FocusNode();
  final FocusNode _thickFocus = FocusNode();
  final FocusNode _hLeftFocus = FocusNode();
  final FocusNode _hRightFocus = FocusNode();
  final FocusNode _noteFocus = FocusNode();

  SmartRoomWallModel get _wall => widget.room.walls[widget.wallIndex];

  @override
  void initState() {
    super.initState();
    _lenCtrl = TextEditingController(text: _wall.lengthM.toStringAsFixed(3));
    _thickCtrl = TextEditingController(
        text: (_wall.thicknessM * 100.0).toStringAsFixed(1));
    _hLeftCtrl =
        TextEditingController(text: _wall.heightStartM.toStringAsFixed(2));
    _hRightCtrl =
        TextEditingController(text: _wall.heightEndM.toStringAsFixed(2));
    _noteCtrl = TextEditingController(text: _wall.note);
    _lenFocus.addListener(() {
      if (_lenFocus.hasFocus) setState(() => _distoTarget = 'len');
    });
    _thickFocus.addListener(() {
      if (_thickFocus.hasFocus) {
        setState(() {
          _distoTarget = 'thick';
          _prevRefEdgeMode = _refEdgeMode;
          _refEdgeMode = 'Bord haut';
        });
      }
    });
    _hLeftFocus.addListener(() {
      if (_hLeftFocus.hasFocus) setState(() => _distoTarget = 'hLeft');
    });
    _hRightFocus.addListener(() {
      if (_hRightFocus.hasFocus) setState(() => _distoTarget = 'hRight');
    });
    _noteFocus.addListener(() {
      if (_noteFocus.hasFocus) setState(() => _distoTarget = 'note');
    });
    _sub = widget.hardware.measurementStream.listen(_onDistoShot);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _lenCtrl.dispose();
    _thickCtrl.dispose();
    _hLeftCtrl.dispose();
    _hRightCtrl.dispose();
    _noteCtrl.dispose();
    _lenFocus.dispose();
    _thickFocus.dispose();
    _hLeftFocus.dispose();
    _hRightFocus.dispose();
    _noteFocus.dispose();
    super.dispose();
  }

  Future<void> _onDistoShot(RawDistoMeasurement m) async {
    if (!mounted || m.slopeDistM <= 0) return;
    final target = _distoTarget;
    if (target == null) return;
    if (target == 'len') {
      if (_wall.isLocked) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 2),
            content: Text(
                'Mur mesuré verrouillé — déverrouillez-le pour modifier sa longueur.'),
          ),
        );
        return;
      }
      _wall.isMeasured = true;
      _wall.isLocked = true;
      await widget.onRescaleLength(m.slopeDistM);
      if (mounted) {
        setState(() => _lenCtrl.text = _wall.lengthM.toStringAsFixed(3));
      }
    } else if (target == 'thick') {
      final newThickM = m.slopeDistM.clamp(0.02, 2.0);
      setState(() {
        _wall.thicknessM = newThickM;
        _thickCtrl.text = (newThickM * 100.0).toStringAsFixed(1);
        // Restore previous reference edge (Bord bas) right after wall thickness shot
        _refEdgeMode = _prevRefEdgeMode;
      });
      await widget.onSave();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(
              'Épaisseur mesurée : ${(newThickM * 100).toStringAsFixed(1)} cm — Retour en mode $_refEdgeMode',
            ),
          ),
        );
      }
    } else if (target == 'hLeft') {
      setState(() {
        if (_sideB) {
          _wall.heightEndM = m.slopeDistM.clamp(0.4, 8.0);
          _hRightCtrl.text = _wall.heightEndM.toStringAsFixed(2);
        } else {
          _wall.heightStartM = m.slopeDistM.clamp(0.4, 8.0);
          _hLeftCtrl.text = _wall.heightStartM.toStringAsFixed(2);
        }
      });
      await widget.onSave();
    } else if (target == 'hRight') {
      setState(() {
        if (_sideB) {
          _wall.heightStartM = m.slopeDistM.clamp(0.4, 8.0);
          _hLeftCtrl.text = _wall.heightStartM.toStringAsFixed(2);
        } else {
          _wall.heightEndM = m.slopeDistM.clamp(0.4, 8.0);
          _hRightCtrl.text = _wall.heightEndM.toStringAsFixed(2);
        }
      });
      await widget.onSave();
    } else if (target == 'note') {
      final token = '${m.slopeDistM.toStringAsFixed(3)} m';
      final cur = _noteCtrl.text.trim();
      setState(() {
        _noteCtrl.text = cur.isEmpty ? token : '$cur $token';
      });
    }
  }

  void _switchSide(bool toSideB) {
    if (_sideB) {
      _wall.sideBNote = _noteCtrl.text.trim();
    } else {
      _wall.note = _noteCtrl.text.trim();
    }
    setState(() {
      _sideB = toSideB;
      _noteCtrl.text = _sideB ? _wall.sideBNote : _wall.note;
    });
  }

  Future<void> _triggerDistoFor(String target) async {
    setState(() {
      _distoTarget = target;
      if (target == 'thick') {
        _prevRefEdgeMode = _refEdgeMode;
        _refEdgeMode = 'Bord haut';
      }
    });
    if (target == 'thick' && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 3),
          content: Text(
            'Mode Réf. Bord haut activé pour l\'épaisseur — retour automatique en Bord bas après la mesure.',
          ),
        ),
      );
    }
    try {
      await widget.hardware.triggerSingleMeasurement();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final w = _wall;
    final hDispLeft = _sideB ? w.heightEndM : w.heightStartM;
    final hDispRight = _sideB ? w.heightStartM : w.heightEndM;
    final activeMat = _sideB ? w.sideBMaterial : w.material;
    final openingsArea =
        w.openings.fold<double>(0.0, (s, o) => s + o.widthM * o.heightM);
    final netArea = math.max(0.0, w.grossElevationAreaM2 - openingsArea);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 12,
          bottom: MediaQuery.of(context).viewInsets.bottom + 14,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Mur ${w.id} (${w.lengthM.toStringAsFixed(3)} m)',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: w.isLocked
                        ? 'Mur verrouillé (mesuré) — cliquer pour déverrouiller'
                        : 'Mur libre — cliquer pour verrouiller',
                    icon: Icon(
                      w.isLocked ? Icons.lock : Icons.lock_open,
                      color: w.isLocked ? Colors.amber : Colors.grey,
                    ),
                    onPressed: () async {
                      setState(() => w.isLocked = !w.isLocked);
                      await widget.onSave();
                    },
                  ),
                  SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, label: Text('Face A')),
                      ButtonSegment(value: true, label: Text('Face B')),
                    ],
                    selected: {_sideB},
                    onSelectionChanged: (s) => _switchSide(s.first),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Glissez les 2 coins supérieurs pour régler une pente / sous-pente  •  Surface nette : ${netArea.toStringAsFixed(2)} m²${w.slopeDeg > 0.5 ? "  •  Pente : ${w.slopeDeg.toStringAsFixed(1)}°" : ""}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              // Interactive 2D Front Wall Elevation Canvas
              SizedBox(
                height: 210,
                child: LayoutBuilder(
                  builder: (ctx, box) {
                    final size = box.biggest;
                    final maxH =
                        math.max(3.2, math.max(hDispLeft, hDispRight) + 0.5);
                    const padX = 34.0;
                    const padTop = 22.0;
                    const padBot = 28.0;
                    final drawH = size.height - padTop - padBot;

                    double yToH(double py) =>
                        (((size.height - padBot) - py) / drawH * maxH)
                            .clamp(0.4, 6.0);

                    return GestureDetector(
                      onPanStart: (d) {
                        final leftX = padX;
                        final rightX = size.width - padX;
                        final leftY =
                            size.height - padBot - (hDispLeft / maxH) * drawH;
                        final rightY =
                            size.height - padBot - (hDispRight / maxH) * drawH;
                        if ((d.localPosition - Offset(leftX, leftY)).distance <
                            32) {
                          _draggingCorner = 0;
                        } else if ((d.localPosition - Offset(rightX, rightY))
                                .distance <
                            32) {
                          _draggingCorner = 1;
                        } else {
                          _draggingCorner = null;
                        }
                      },
                      onPanUpdate: (d) {
                        if (_draggingCorner == null) return;
                        final newH = (yToH(d.localPosition.dy) * 20).round() /
                            20.0; // snap 5 cm
                        setState(() {
                          if (_draggingCorner == 0) {
                            if (_sideB) {
                              w.heightEndM = newH;
                              _hRightCtrl.text = newH.toStringAsFixed(2);
                            } else {
                              w.heightStartM = newH;
                              _hLeftCtrl.text = newH.toStringAsFixed(2);
                            }
                          } else {
                            if (_sideB) {
                              w.heightStartM = newH;
                              _hLeftCtrl.text = newH.toStringAsFixed(2);
                            } else {
                              w.heightEndM = newH;
                              _hRightCtrl.text = newH.toStringAsFixed(2);
                            }
                          }
                        });
                      },
                      onPanEnd: (_) async {
                        if (_draggingCorner != null) {
                          _draggingCorner = null;
                          await widget.onSave();
                        }
                      },
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Theme.of(context)
                                .colorScheme
                                .outline
                                .withValues(alpha: 0.3),
                          ),
                        ),
                        child: CustomPaint(
                          size: Size.infinite,
                          painter: _WallElevationPainter(
                            wall: w,
                            sideB: _sideB,
                            maxH: maxH,
                            dark: Theme.of(context).brightness ==
                                Brightness.dark,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              // Simplified 1-line action bar: DISTO -> focused field + "+ Ajouter" menu
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () => _triggerDistoFor(_distoTarget ?? 'len'),
                      icon: const Icon(Icons.radar, size: 17),
                      label: Text(
                        _distoTarget == 'thick'
                            ? 'DISTO → Épaisseur'
                            : _distoTarget == 'hLeft'
                                ? 'DISTO → H. Gauche'
                                : _distoTarget == 'hRight'
                                    ? 'DISTO → H. Droite'
                                    : _distoTarget == 'note'
                                        ? 'DISTO → Note'
                                        : 'DISTO → Longueur',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  PopupMenuButton<String>(
                    tooltip: 'Ajouter porte, fenêtre ou ouverture',
                    onSelected: (kind) async {
                      await widget.onAddOpening(kind);
                      if (mounted) setState(() {});
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'door_single',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.door_front_door_outlined),
                          title: Text('+ Porte'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'window',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.window_outlined),
                          title: Text('+ Fenêtre'),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'opening',
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.crop_free),
                          title: Text('+ Ouverture'),
                        ),
                      ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add,
                              size: 16,
                              color: Theme.of(context).colorScheme.onPrimary),
                          const SizedBox(width: 4),
                          Text(
                            'Ajouter',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                              color: Theme.of(context).colorScheme.onPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // Numeric inputs for Length, H Left, H Right (focused field gets DISTO shot!)
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _lenCtrl,
                      focusNode: _lenFocus,
                      enabled: !w.isLocked,
                      decoration: InputDecoration(
                        labelText:
                            w.isLocked ? 'Longueur 🔒 (m)' : 'Longueur (m)',
                        isDense: true,
                      ),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onSubmitted: (v) async {
                        if (w.isLocked) return;
                        final nl = double.tryParse(v.replaceAll(',', '.'));
                        if (nl != null && nl > 0.05) {
                          w.isMeasured = true;
                          w.isLocked = true;
                          await widget.onRescaleLength(nl);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _sideB ? _hRightCtrl : _hLeftCtrl,
                      focusNode: _hLeftFocus,
                      decoration: const InputDecoration(
                        labelText: 'H. Gauche (m)',
                        isDense: true,
                      ),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (v) {
                        final nh = double.tryParse(v.replaceAll(',', '.'));
                        if (nh != null && nh >= 0.4 && nh <= 8.0) {
                          setState(() {
                            if (_sideB) {
                              w.heightEndM = nh;
                            } else {
                              w.heightStartM = nh;
                            }
                          });
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _sideB ? _hLeftCtrl : _hRightCtrl,
                      focusNode: _hRightFocus,
                      decoration: const InputDecoration(
                        labelText: 'H. Droite (m)',
                        isDense: true,
                      ),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (v) {
                        final nh = double.tryParse(v.replaceAll(',', '.'));
                        if (nh != null && nh >= 0.4 && nh <= 8.0) {
                          setState(() {
                            if (_sideB) {
                              w.heightStartM = nh;
                            } else {
                              w.heightEndM = nh;
                            }
                          });
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // Material & Thickness & Wall Type
              Text(
                'Matière (${_sideB ? "Face B" : "Face A"}) & Épaisseur',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _materials.contains(activeMat)
                          ? activeMat
                          : _materials.first,
                      isDense: true,
                      decoration: const InputDecoration(
                        labelText: 'Matière',
                        isDense: true,
                      ),
                      items: [
                        for (final mat in _materials)
                          DropdownMenuItem(value: mat, child: Text(mat)),
                      ],
                      onChanged: (mat) {
                        if (mat == null) return;
                        setState(() {
                          if (_sideB) {
                            w.sideBMaterial = mat;
                          } else {
                            w.material = mat;
                          }
                        });
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _thickCtrl,
                      focusNode: _thickFocus,
                      decoration: const InputDecoration(
                        labelText: 'Épaisseur (cm)',
                        isDense: true,
                      ),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (v) {
                        final cm = double.tryParse(v.replaceAll(',', '.'));
                        if (cm != null && cm >= 2.0 && cm <= 200.0) {
                          setState(() => w.thicknessM = cm / 100.0);
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 'porteur', label: Text('Porteur')),
                  ButtonSegment(value: 'cloison', label: Text('Cloison')),
                ],
                selected: {w.wallType},
                onSelectionChanged: (s) =>
                    setState(() => w.wallType = s.first),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _noteCtrl,
                focusNode: _noteFocus,
                decoration: InputDecoration(
                  labelText:
                      'Note ${_sideB ? "Face B (extérieur)" : "Face A (intérieur)"} — mesure DISTO acceptée',
                  isDense: true,
                ),
              ),
              if (w.openings.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('Ouvertures sur ce mur (${w.openings.length})',
                    style: Theme.of(context).textTheme.labelMedium),
                for (int i = 0; i < w.openings.length; i++)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      w.openings[i].kind.startsWith('door')
                          ? Icons.door_front_door
                          : Icons.window,
                      size: 18,
                    ),
                    title: Text(
                        '${w.openings[i].label} — ${w.openings[i].widthM.toStringAsFixed(2)} × ${w.openings[i].heightM.toStringAsFixed(2)} m'),
                    subtitle: Text(
                        'Pos: ${w.openings[i].offsetFromStartM.toStringAsFixed(2)} m  •  Allège: ${w.openings[i].sillHeightM.toStringAsFixed(2)} m'),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline,
                          size: 18, color: Colors.redAccent),
                      onPressed: () async {
                        setState(() => w.openings.removeAt(i));
                        await widget.onSave();
                      },
                    ),
                  ),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () async {
                      await widget.onSplitWall();
                      if (context.mounted) Navigator.pop(context);
                    },
                    icon: const Icon(Icons.content_cut, size: 16),
                    label: const Text('Scinder'),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      await widget.onDeleteWall();
                      if (context.mounted) Navigator.pop(context);
                    },
                    icon: const Icon(Icons.delete_outline,
                        size: 16, color: Colors.redAccent),
                    label: const Text('Supprimer',
                        style: TextStyle(color: Colors.redAccent)),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () async {
                      final nl = double.tryParse(
                          _lenCtrl.text.replaceAll(',', '.'));
                      if (nl != null &&
                          nl > 0.05 &&
                          (nl - w.lengthM).abs() > 0.002) {
                        await widget.onRescaleLength(nl);
                      }
                      if (_sideB) {
                        w.sideBNote = _noteCtrl.text.trim();
                      } else {
                        w.note = _noteCtrl.text.trim();
                      }
                      await widget.onSave();
                      if (context.mounted) Navigator.pop(context);
                    },
                    child: const Text('Enregistrer'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WallElevationPainter extends CustomPainter {
  final SmartRoomWallModel wall;
  final bool sideB;
  final double maxH;
  final bool dark;

  _WallElevationPainter({
    required this.wall,
    required this.sideB,
    required this.maxH,
    required this.dark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const padX = 34.0;
    const padTop = 22.0;
    const padBot = 28.0;
    final drawW = size.width - 2 * padX;
    final drawH = size.height - padTop - padBot;
    final baseY = size.height - padBot;

    final hLeft = sideB ? wall.heightEndM : wall.heightStartM;
    final hRight = sideB ? wall.heightStartM : wall.heightEndM;
    final len = math.max(0.2, wall.lengthM);

    final bl = Offset(padX, baseY);
    final br = Offset(padX + drawW, baseY);
    final tl = Offset(padX, baseY - (hLeft / maxH) * drawH);
    final tr = Offset(padX + drawW, baseY - (hRight / maxH) * drawH);

    final wallPath = Path()
      ..moveTo(bl.dx, bl.dy)
      ..lineTo(br.dx, br.dy)
      ..lineTo(tr.dx, tr.dy)
      ..lineTo(tl.dx, tl.dy)
      ..close();

    final mat = sideB ? wall.sideBMaterial : wall.material;
    final fillCol = switch (mat) {
      'Béton' => Colors.blueGrey.withValues(alpha: 0.35),
      'Brique' => Colors.deepOrange.withValues(alpha: 0.28),
      'Bois' => Colors.brown.withValues(alpha: 0.30),
      'Pierre' => Colors.amber.withValues(alpha: 0.25),
      'Parpaing' => Colors.grey.withValues(alpha: 0.35),
      _ => Colors.cyan.withValues(alpha: 0.22),
    };

    canvas.drawPath(wallPath, Paint()..color = fillCol);
    canvas.drawPath(
      wallPath,
      Paint()
        ..color = dark ? Colors.cyanAccent : Colors.blueGrey.shade800
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke,
    );

    // Draw openings in elevation
    for (final op in wall.openings) {
      final startM = sideB
          ? (len - op.offsetFromStartM - op.widthM).clamp(0.0, len)
          : op.offsetFromStartM.clamp(0.0, len);
      final endM = (startM + op.widthM).clamp(0.0, len);
      final ox1 = padX + (startM / len) * drawW;
      final ox2 = padX + (endM / len) * drawW;
      final oyBot = baseY - (op.sillHeightM / maxH) * drawH;
      final oyTop = baseY - ((op.sillHeightM + op.heightM) / maxH) * drawH;
      final rect = Rect.fromLTRB(ox1, oyTop, ox2, oyBot);

      if (op.kind.startsWith('door')) {
        canvas.drawRect(
            rect, Paint()..color = Colors.brown.withValues(alpha: 0.45));
        canvas.drawRect(
          rect,
          Paint()
            ..color = Colors.lightGreenAccent
            ..strokeWidth = 1.6
            ..style = PaintingStyle.stroke,
        );
        // Handle
        canvas.drawCircle(
          Offset(ox2 - 6, (oyTop + oyBot) / 2),
          2.5,
          Paint()..color = Colors.amberAccent,
        );
      } else if (op.kind == 'opening') {
        canvas.drawRect(
            rect, Paint()..color = Colors.amber.withValues(alpha: 0.18));
        canvas.drawRect(
          rect,
          Paint()
            ..color = Colors.amberAccent
            ..strokeWidth = 1.6
            ..style = PaintingStyle.stroke,
        );
      } else if (op.kind == 'window' || op.kind == 'bay_window') {
        canvas.drawRect(
            rect, Paint()..color = Colors.lightBlueAccent.withValues(alpha: 0.3));
        canvas.drawRect(
          rect,
          Paint()
            ..color = Colors.lightBlueAccent
            ..strokeWidth = 1.6
            ..style = PaintingStyle.stroke,
        );
        final panes = op.paneCount.clamp(1, 4);
        for (int p = 1; p < panes; p++) {
          final mx = ox1 + (ox2 - ox1) * (p / panes);
          canvas.drawLine(
            Offset(mx, oyTop),
            Offset(mx, oyBot),
            Paint()
              ..color = Colors.lightBlueAccent
              ..strokeWidth = 1.2,
          );
        }
      }
    }

    // Draggable top-left & top-right corner handles (for slope / sous-pente)
    for (final pt in [tl, tr]) {
      canvas.drawCircle(pt, 8.0, Paint()..color = Colors.amberAccent);
      canvas.drawCircle(
        pt,
        8.0,
        Paint()
          ..color = Colors.black87
          ..strokeWidth = 1.6
          ..style = PaintingStyle.stroke,
      );
    }

    _label(canvas, '${hLeft.toStringAsFixed(2)}m', tl + const Offset(-26, -14),
        dark ? Colors.amberAccent : Colors.orange.shade900);
    _label(canvas, '${hRight.toStringAsFixed(2)}m', tr + const Offset(-14, -14),
        dark ? Colors.amberAccent : Colors.orange.shade900);
    _label(canvas, '${len.toStringAsFixed(2)} m  •  $mat',
        Offset(size.width / 2 - 42, baseY + 7),
        dark ? Colors.white70 : Colors.black87);
  }

  void _label(Canvas canvas, String text, Offset pos, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style:
            TextStyle(color: color, fontSize: 10.5, fontWeight: FontWeight.bold),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, pos);
  }

  @override
  bool shouldRepaint(covariant _WallElevationPainter old) => true;
}
