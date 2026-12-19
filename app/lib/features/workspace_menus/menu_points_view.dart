import 'package:material_ui/material_ui.dart';

import '../../src/rust/db/models.dart';
import '../projects/topo_project_controller.dart';

class MenuPointsView extends StatefulWidget {
  final TopoProjectController controller;
  final void Function(MeasuredPointDto pt) onCenterPoint;

  const MenuPointsView({
    super.key,
    required this.controller,
    required this.onCenterPoint,
  });

  @override
  State<MenuPointsView> createState() => _MenuPointsViewState();
}

class _MenuPointsViewState extends State<MenuPointsView> {
  final ScrollController _hScrollCtrl = ScrollController();
  final ScrollController _vScrollCtrl = ScrollController();
  String _search = '';
  int? _stationFilterId;
  String? _modeFilter;
  bool _onlyRefs = false;

  @override
  void dispose() {
    _hScrollCtrl.dispose();
    _vScrollCtrl.dispose();
    super.dispose();
  }

  void _showFiltersSheet() {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Filtres Points',
                    style: Theme.of(ctx).textTheme.titleMedium),
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  initialValue: _stationFilterId,
                  decoration: const InputDecoration(
                      labelText: 'Station', isDense: true),
                  items: [
                    const DropdownMenuItem(
                        value: null, child: Text('Toutes stations')),
                    ...widget.controller.stations.map(
                      (s) => DropdownMenuItem(
                          value: s.id.toInt(), child: Text(s.name)),
                    ),
                  ],
                  onChanged: (v) {
                    setState(() => _stationFilterId = v);
                    setS(() {});
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String?>(
                  initialValue: _modeFilter,
                  decoration:
                      const InputDecoration(labelText: 'Mode', isDense: true),
                  items: const [
                    DropdownMenuItem(value: null, child: Text('Tous modes')),
                    DropdownMenuItem(value: 'plan', child: Text('Plan')),
                    DropdownMenuItem(value: 'facade', child: Text('Façade')),
                    DropdownMenuItem(value: '3d', child: Text('3D')),
                  ],
                  onChanged: (v) {
                    setState(() => _modeFilter = v);
                    setS(() {});
                  },
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Points de repère uniquement'),
                  value: _onlyRefs,
                  onChanged: (v) {
                    setState(() => _onlyRefs = v);
                    setS(() {});
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _editPointDialog(MeasuredPointDto pt) async {
    final numCtrl = TextEditingController(text: pt.pointNumber);
    final xCtrl = TextEditingController(text: pt.x.toStringAsFixed(3));
    final yCtrl = TextEditingController(text: pt.y.toStringAsFixed(3));
    final zCtrl = TextEditingController(text: pt.z.toStringAsFixed(3));
    final codeCtrl = TextEditingController(text: pt.code);
    final labelCtrl = TextEditingController(text: pt.label);
    var isRef = pt.isReferencePoint;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text('Éditer le point ${pt.pointNumber}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: numCtrl,
                  decoration: const InputDecoration(labelText: 'Matricule / N°'),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: xCtrl,
                        decoration: const InputDecoration(labelText: 'X (m)'),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true, signed: true),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: yCtrl,
                        decoration: const InputDecoration(labelText: 'Y (m)'),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true, signed: true),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: zCtrl,
                        decoration: const InputDecoration(labelText: 'Z (m)'),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true, signed: true),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: codeCtrl,
                  decoration:
                      const InputDecoration(labelText: 'Code numérique'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: labelCtrl,
                  maxLines: 2,
                  decoration:
                      const InputDecoration(labelText: 'Libellé / Note'),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  dense: true,
                  title: const Text('Point de repère (recalage)'),
                  value: isRef,
                  onChanged: (v) => setDlg(() => isRef = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );

    if (ok == true) {
      final nx = double.tryParse(xCtrl.text.replaceAll(',', '.')) ?? pt.x;
      final ny = double.tryParse(yCtrl.text.replaceAll(',', '.')) ?? pt.y;
      final nz = double.tryParse(zCtrl.text.replaceAll(',', '.')) ?? pt.z;
      final newNum =
          numCtrl.text.trim().isEmpty ? pt.pointNumber : numCtrl.text.trim();
      final coordsChanged = (nx - pt.x).abs() > 1e-6 ||
          (ny - pt.y).abs() > 1e-6 ||
          (nz - pt.z).abs() > 1e-6 ||
          newNum != pt.pointNumber;
      if (coordsChanged) {
        await widget.controller.deleteObservation(pt.observationId.toInt());
        final added = await widget.controller.addManualPoint(
          x: nx,
          y: ny,
          z: nz,
          pointNumber: newNum,
          code: codeCtrl.text.trim(),
          label: labelCtrl.text.trim(),
        );
        if (added != null && isRef) {
          await widget.controller.updateObservationCoding(
            observationId: added.observationId.toInt(),
            code: codeCtrl.text.trim(),
            label: labelCtrl.text.trim(),
            isReferencePoint: true,
          );
        }
      } else {
        await widget.controller.updateObservationCoding(
          observationId: pt.observationId.toInt(),
          code: codeCtrl.text.trim(),
          label: labelCtrl.text.trim(),
          isReferencePoint: isRef,
        );
      }
    }
    numCtrl.dispose();
    xCtrl.dispose();
    yCtrl.dispose();
    zCtrl.dispose();
    codeCtrl.dispose();
    labelCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stationsMap = {
      for (final s in widget.controller.stations) s.id.toInt(): s.name,
    };

    final filtered = widget.controller.points.where((p) {
      if (_stationFilterId != null && p.stationId.toInt() != _stationFilterId) {
        return false;
      }
      if (_modeFilter != null && p.mode.toLowerCase() != _modeFilter) {
        return false;
      }
      if (_onlyRefs && !p.isReferencePoint) return false;
      final q = _search.trim().toLowerCase();
      if (q.isEmpty) return true;
      return p.pointNumber.toLowerCase().contains(q) ||
          p.code.toLowerCase().contains(q) ||
          p.label.toLowerCase().contains(q);
    }).toList();

    final isCompact = MediaQuery.of(context).size.width < 650;
    return Padding(
      padding: EdgeInsets.all(isCompact ? 8 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (isCompact)
            Row(
              children: [
                Text(
                  'Pts (${filtered.length})',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 15),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    onChanged: (v) => setState(() => _search = v),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search, size: 17),
                      hintText: 'Rechercher...',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  tooltip: 'Filtres',
                  onPressed: _showFiltersSheet,
                  icon: Icon(
                    Icons.filter_list,
                    color: (_stationFilterId != null ||
                            _modeFilter != null ||
                            _onlyRefs)
                        ? Colors.orange
                        : null,
                  ),
                ),
              ],
            )
          else
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Points (${filtered.length} / ${widget.controller.points.length})',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              SizedBox(
                width: 240,
                child: TextField(
                  onChanged: (v) => setState(() => _search = v),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: 'Rechercher matricule, code, libellé...',
                    isDense: true,
                  ),
                ),
              ),
              DropdownButton<int?>(
                value: _stationFilterId,
                hint: const Text('Toutes stations'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Toutes stations')),
                  ...widget.controller.stations.map(
                    (s) => DropdownMenuItem(
                      value: s.id.toInt(),
                      child: Text(s.name),
                    ),
                  ),
                ],
                onChanged: (v) => setState(() => _stationFilterId = v),
              ),
              DropdownButton<String?>(
                value: _modeFilter,
                hint: const Text('Tous modes'),
                items: const [
                  DropdownMenuItem(value: null, child: Text('Tous modes')),
                  DropdownMenuItem(value: 'plan', child: Text('Plan')),
                  DropdownMenuItem(value: 'facade', child: Text('Façade')),
                  DropdownMenuItem(value: '3d', child: Text('3D')),
                ],
                onChanged: (v) => setState(() => _modeFilter = v),
              ),
              FilterChip(
                label: const Text('Repères seuls'),
                selected: _onlyRefs,
                onSelected: (v) => setState(() => _onlyRefs = v),
              ),
            ],
          ),
          SizedBox(height: isCompact ? 6 : 12),
          Expanded(
            child: Card(
              margin: isCompact ? EdgeInsets.zero : null,
              child: filtered.isEmpty
                  ? const Center(child: Text('Aucun point correspondant.'))
                  : Scrollbar(
                      controller: _vScrollCtrl,
                      thumbVisibility: true,
                      child: SingleChildScrollView(
                        controller: _vScrollCtrl,
                        scrollDirection: Axis.vertical,
                        child: Scrollbar(
                          controller: _hScrollCtrl,
                          thumbVisibility: true,
                          notificationPredicate: (n) => n.depth == 0,
                          child: SingleChildScrollView(
                            controller: _hScrollCtrl,
                            scrollDirection: Axis.horizontal,
                            child: DataTable(
                          columns: const [
                            DataColumn(label: Text('Matricule')),
                            DataColumn(label: Text('Code')),
                            DataColumn(label: Text('Libellé')),
                            DataColumn(label: Text('X (m)')),
                            DataColumn(label: Text('Y (m)')),
                            DataColumn(label: Text('Z (m)')),
                            DataColumn(label: Text('Station')),
                            DataColumn(label: Text('Mode')),
                            DataColumn(label: Text('Actions')),
                          ],
                          rows: filtered.reversed.map((pt) {
                            return DataRow(
                              cells: [
                                DataCell(
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (pt.isReferencePoint)
                                        const Padding(
                                          padding: EdgeInsets.only(right: 4),
                                          child: Icon(Icons.my_location,
                                              size: 14, color: Colors.amber),
                                        ),
                                      Text(pt.pointNumber,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.bold)),
                                    ],
                                  ),
                                ),
                                DataCell(Text(pt.code)),
                                DataCell(Text(pt.label)),
                                DataCell(Text(pt.x.toStringAsFixed(3),
                                    style: const TextStyle(
                                        fontFamily: 'monospace'))),
                                DataCell(Text(pt.y.toStringAsFixed(3),
                                    style: const TextStyle(
                                        fontFamily: 'monospace'))),
                                DataCell(Text(pt.z.toStringAsFixed(3),
                                    style: const TextStyle(
                                        fontFamily: 'monospace'))),
                                DataCell(Text(
                                    stationsMap[pt.stationId.toInt()] ?? '')),
                                DataCell(Text(pt.mode)),
                                DataCell(
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: 'Centrer sur le croquis',
                                        icon: const Icon(
                                            Icons.center_focus_strong,
                                            size: 18),
                                        onPressed: () =>
                                            widget.onCenterPoint(pt),
                                      ),
                                      IconButton(
                                        tooltip: 'Modifier',
                                        icon: const Icon(Icons.edit_outlined,
                                            size: 18),
                                        onPressed: () => _editPointDialog(pt),
                                      ),
                                      IconButton(
                                        tooltip: 'Basculer Repère',
                                        icon: Icon(
                                          Icons.my_location,
                                          size: 18,
                                          color: pt.isReferencePoint
                                              ? Colors.amber
                                              : null,
                                        ),
                                        onPressed: () => widget.controller
                                            .updateObservationCoding(
                                          observationId:
                                              pt.observationId.toInt(),
                                          code: pt.code,
                                          label: pt.label,
                                          isReferencePoint:
                                              !pt.isReferencePoint,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Supprimer',
                                        icon: const Icon(Icons.delete_outline,
                                            size: 18),
                                        onPressed: () => widget.controller
                                            .deleteObservation(
                                                pt.observationId.toInt()),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  ),
                ),
            ),
          ),
        ],
      ),
    );
  }
}
