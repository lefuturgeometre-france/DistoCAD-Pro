import 'package:material_ui/material_ui.dart';

import '../../src/rust/db/models.dart';
import '../../src/rust/math/cogo.dart';
import '../projects/topo_project_controller.dart';

class CogoDialog extends StatefulWidget {
  final TopoProjectController controller;

  const CogoDialog({super.key, required this.controller});

  @override
  State<CogoDialog> createState() => _CogoDialogState();
}

class _CogoDialogState extends State<CogoDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;

  MeasuredPointDto? _i1, _i2, _i3, _i4;
  MeasuredPointDto? _pTarget, _pSegA, _pSegB;
  ProjectionResultDto? _projRes;

  final List<int> _offsetIds = [];
  final _offsetDistCtrl = TextEditingController(text: '0.20');
  bool _offsetLeft = true;
  bool _offsetClosed = false;

  MeasuredPointDto? _divA, _divB;
  final _divPartsCtrl = TextEditingController(text: '4');

  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 4, vsync: this);
    final pts = widget.controller.points;
    if (pts.length >= 4) {
      _i1 = pts[0];
      _i2 = pts[1];
      _i3 = pts[2];
      _i4 = pts[3];
    }
    if (pts.length >= 3) {
      _pTarget = pts[2];
      _pSegA = pts[0];
      _pSegB = pts[1];
    }
    if (pts.length >= 2) {
      _divA = pts[0];
      _divB = pts[1];
    }
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _offsetDistCtrl.dispose();
    _divPartsCtrl.dispose();
    super.dispose();
  }

  Widget _pointPicker(
    String label,
    MeasuredPointDto? value,
    ValueChanged<MeasuredPointDto?> onChanged,
  ) {
    final pts = widget.controller.points;
    return DropdownButtonFormField<int>(
      initialValue: value?.observationId.toInt(),
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: pts
          .map(
            (p) => DropdownMenuItem<int>(
              value: p.observationId.toInt(),
              child: Text(
                '${p.pointNumber} (${p.x.toStringAsFixed(2)}, ${p.y.toStringAsFixed(2)})',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
      onChanged: (id) {
        onChanged(pts.where((p) => p.observationId.toInt() == id).firstOrNull);
      },
    );
  }

  Future<void> _runIntersection() async {
    if (_i1 == null || _i2 == null || _i3 == null || _i4 == null) return;
    try {
      final created = await widget.controller.cogoIntersect(
        p1: _i1!,
        p2: _i2!,
        p3: _i3!,
        p4: _i4!,
      );
      setState(() => _statusMsg =
          'Intersection créée : ${created?.pointNumber} (${created?.x.toStringAsFixed(3)}, ${created?.y.toStringAsFixed(3)})');
    } catch (e) {
      setState(() => _statusMsg = 'Erreur : $e');
    }
  }

  Future<void> _runProjection() async {
    if (_pTarget == null || _pSegA == null || _pSegB == null) return;
    try {
      final res = await widget.controller.cogoProject(
        p: _pTarget!,
        a: _pSegA!,
        b: _pSegB!,
      );
      setState(() {
        _projRes = res;
        _statusMsg = null;
      });
    } catch (e) {
      setState(() => _statusMsg = 'Erreur : $e');
    }
  }

  Future<void> _runOffset() async {
    final pts = widget.controller.points
        .where((p) => _offsetIds.contains(p.observationId.toInt()))
        .toList();
    if (pts.length < 2) return;
    final dist =
        double.tryParse(_offsetDistCtrl.text.replaceAll(',', '.')) ?? 0.2;
    try {
      final n = await widget.controller.cogoOffsetPoints(
        sourcePoints: pts,
        distance: dist,
        left: _offsetLeft,
        closed: _offsetClosed,
      );
      setState(() => _statusMsg = '$n point(s) d\'offset créé(s).');
    } catch (e) {
      setState(() => _statusMsg = 'Erreur : $e');
    }
  }

  Future<void> _runDivide() async {
    if (_divA == null || _divB == null) return;
    final parts = int.tryParse(_divPartsCtrl.text) ?? 4;
    try {
      final n = await widget.controller.cogoDivideSegment(
        a: _divA!,
        b: _divB!,
        parts: parts,
      );
      setState(() => _statusMsg = '$n point(s) intermédiaire(s) créé(s).');
    } catch (e) {
      setState(() => _statusMsg = 'Erreur : $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final pts = widget.controller.points;
    return AlertDialog(
      title: const Text('Calculs COGO (Géométrie Topographique)'),
      content: SizedBox(
        width: 660,
        height: 440,
        child: Column(
          children: [
            TabBar(
              controller: _tabCtrl,
              isScrollable: true,
              tabs: const [
                Tab(text: 'Intersection'),
                Tab(text: 'Projection'),
                Tab(text: 'Offset (Parallèle)'),
                Tab(text: 'Division'),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: TabBarView(
                controller: _tabCtrl,
                children: [
                  // Intersection
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                              child: _pointPicker('Droite 1 - Pt A', _i1,
                                  (v) => setState(() => _i1 = v))),
                          const SizedBox(width: 8),
                          Expanded(
                              child: _pointPicker('Droite 1 - Pt B', _i2,
                                  (v) => setState(() => _i2 = v))),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                              child: _pointPicker('Droite 2 - Pt C', _i3,
                                  (v) => setState(() => _i3 = v))),
                          const SizedBox(width: 8),
                          Expanded(
                              child: _pointPicker('Droite 2 - Pt D', _i4,
                                  (v) => setState(() => _i4 = v))),
                        ],
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _runIntersection,
                        child: const Text('Calculer et créer le point'),
                      ),
                    ],
                  ),

                  // Projection
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _pointPicker('Point à projeter', _pTarget,
                          (v) => setState(() => _pTarget = v)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                              child: _pointPicker('Segment A', _pSegA,
                                  (v) => setState(() => _pSegA = v))),
                          const SizedBox(width: 8),
                          Expanded(
                              child: _pointPicker('Segment B', _pSegB,
                                  (v) => setState(() => _pSegB = v))),
                        ],
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _runProjection,
                        child: const Text('Projeter sur le segment'),
                      ),
                      if (_projRes != null) ...[
                        const SizedBox(height: 10),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  'Abscisse : ${_projRes!.abscissa.toStringAsFixed(3)} m\n'
                                  'Déport perpendiculaire : ${_projRes!.offset.toStringAsFixed(3)} m '
                                  '(${_projRes!.offset >= 0 ? "Gauche" : "Droite"})\n'
                                  'Pied : X=${_projRes!.footX.toStringAsFixed(3)}, Y=${_projRes!.footY.toStringAsFixed(3)}',
                                  style:
                                      const TextStyle(fontFamily: 'monospace'),
                                ),
                                const SizedBox(height: 8),
                                FilledButton.tonalIcon(
                                  onPressed: () async {
                                    final created =
                                        await widget.controller.addManualPoint(
                                      x: _projRes!.footX,
                                      y: _projRes!.footY,
                                      z: _pTarget?.z ?? 0.0,
                                      pointNumber:
                                          widget.controller.nextPointNumber,
                                      code: '',
                                      label: 'COGO Proj.',
                                    );
                                    if (mounted) {
                                      setState(() => _statusMsg =
                                          'Point projeté enregistré : ${created?.pointNumber ?? ""}');
                                    }
                                  },
                                  icon: const Icon(Icons.add_location_alt,
                                      size: 16),
                                  label: const Text(
                                      'Enregistrer ce point sur le relevé'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),

                  // Offset
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _offsetDistCtrl,
                              decoration: const InputDecoration(
                                  labelText: 'Distance décalage (m)'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ChoiceChip(
                            label: const Text('Gauche'),
                            selected: _offsetLeft,
                            onSelected: (_) =>
                                setState(() => _offsetLeft = true),
                          ),
                          const SizedBox(width: 4),
                          ChoiceChip(
                            label: const Text('Droite'),
                            selected: !_offsetLeft,
                            onSelected: (_) =>
                                setState(() => _offsetLeft = false),
                          ),
                          const SizedBox(width: 4),
                          FilterChip(
                            label: const Text('Fermé'),
                            selected: _offsetClosed,
                            onSelected: (v) =>
                                setState(() => _offsetClosed = v),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: ListView(
                          children: pts.map((p) {
                            final id = p.observationId.toInt();
                            return CheckboxListTile(
                              dense: true,
                              title: Text(p.pointNumber),
                              value: _offsetIds.contains(id),
                              onChanged: (v) {
                                setState(() {
                                  if (v == true) {
                                    _offsetIds.add(id);
                                  } else {
                                    _offsetIds.remove(id);
                                  }
                                });
                              },
                            );
                          }).toList(),
                        ),
                      ),
                      FilledButton(
                        onPressed: _runOffset,
                        child: const Text('Créer polyligne parallèle'),
                      ),
                    ],
                  ),

                  // Division
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                              child: _pointPicker('Point A', _divA,
                                  (v) => setState(() => _divA = v))),
                          const SizedBox(width: 8),
                          Expanded(
                              child: _pointPicker('Point B', _divB,
                                  (v) => setState(() => _divB = v))),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _divPartsCtrl,
                        keyboardType: TextInputType.number,
                        decoration:
                            const InputDecoration(labelText: 'Nombre de parties (N)'),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: _runDivide,
                        child: const Text('Créer les N-1 points'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (_statusMsg != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _statusMsg!,
                  style: const TextStyle(
                      color: Colors.green, fontWeight: FontWeight.bold),
                ),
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
