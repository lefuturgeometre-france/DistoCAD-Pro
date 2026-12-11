import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/topo_api.dart' as rust_api;
import '../../src/rust/importers/points_importer.dart';
import '../projects/topo_project_controller.dart';

class ImportDialog extends StatefulWidget {
  final TopoProjectController controller;

  const ImportDialog({super.key, required this.controller});

  @override
  State<ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<ImportDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;

  // CSV/TXT state
  String _csvText = '';
  String _csvFileName = '';
  String _sep = ';';
  bool _hasHeader = true;
  bool _markRef = true;
  List<List<String>> _preview = [];
  int _colMat = 0;
  int _colX = 1;
  int _colY = 2;
  int _colZ = 3;
  int _colCode = 4;

  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickCsvFile() async {
    final res = await FilePicker.pickFiles(type: FileType.any);
    final path = res.singleOrNull?.path;
    if (path == null) return;
    final content = await File(path).readAsString();
    _csvFileName = path.split(Platform.pathSeparator).last;
    _csvText = content;
    await _refreshPreview();
  }

  Future<void> _refreshPreview() async {
    if (_csvText.isEmpty) return;
    final rows = await rust_api.parsePointsPreview(
      text: _csvText,
      separator: _sep,
    );
    setState(() {
      _preview = rows.take(4).toList();
    });
  }

  Future<void> _importCsv() async {
    if (_csvText.isEmpty) return;
    try {
      final count = await widget.controller.importCsvPoints(
        text: _csvText,
        separator: _sep,
        hasHeader: _hasHeader,
        columnMap: PointColumnMap(
          matricule: _colMat,
          x: _colX,
          y: _colY,
          z: _colZ,
          code: _colCode,
        ),
        markReference: _markRef,
      );
      setState(() => _statusMsg = '$count point(s) importé(s) avec succès.');
    } catch (e) {
      setState(() => _statusMsg = 'Erreur import CSV : $e');
    }
  }

  Future<void> _pickAndImportDxf() async {
    final res = await FilePicker.pickFiles(type: FileType.any);
    final path = res.singleOrNull?.path;
    if (path == null) return;
    final name = path.split(Platform.pathSeparator).last;
    try {
      final u = await widget.controller.importDxfUnderlay(name, path);
      setState(() {
        _statusMsg =
            'Fond DXF "$name" importé (${u?.entities.length ?? 0} entités).';
      });
    } catch (e) {
      setState(() => _statusMsg = 'Erreur import DXF : $e');
    }
  }

  Widget _colDropdown(String label, int value, ValueChanged<int> onChanged) {
    final maxCols = _preview.isNotEmpty ? _preview.first.length : 6;
    final items = <DropdownMenuItem<int>>[
      const DropdownMenuItem(value: -1, child: Text('— Ignorer —')),
      for (var i = 0; i < maxCols; i++)
        DropdownMenuItem(
          value: i,
          child: Text(
            'Col ${i + 1}${_preview.isNotEmpty && i < _preview.first.length ? " (${_preview.first[i]})" : ""}',
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];
    return Expanded(
      child: DropdownButtonFormField<int>(
        initialValue: value < maxCols ? value : -1,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: items,
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => AlertDialog(
        title: const Text('Importer Fond de Plan / Points'),
        content: SizedBox(
          width: 700,
          height: 500,
          child: Column(
            children: [
              TabBar(
                controller: _tabCtrl,
                tabs: const [
                  Tab(text: 'Points CSV / TXT'),
                  Tab(text: 'Fond de plan DXF'),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: TabBarView(
                  controller: _tabCtrl,
                  children: [
                    // Tab 1: CSV / TXT
                    SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              FilledButton.icon(
                                onPressed: _pickCsvFile,
                                icon: const Icon(Icons.upload_file),
                                label: Text(_csvFileName.isEmpty
                                    ? 'Choisir .csv / .txt'
                                    : _csvFileName),
                              ),
                              const SizedBox(width: 12),
                              DropdownButton<String>(
                                value: _sep,
                                items: const [
                                  DropdownMenuItem(
                                      value: ';', child: Text('Séparateur ;')),
                                  DropdownMenuItem(
                                      value: ',', child: Text('Séparateur ,')),
                                  DropdownMenuItem(
                                      value: '\t', child: Text('Tabulation')),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    _sep = v;
                                    _refreshPreview();
                                  }
                                },
                              ),
                              const SizedBox(width: 8),
                              FilterChip(
                                label: const Text('1ère ligne = en-tête'),
                                selected: _hasHeader,
                                onSelected: (v) =>
                                    setState(() => _hasHeader = v),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (_preview.isNotEmpty) ...[
                            Row(
                              children: [
                                _colDropdown('Matricule', _colMat,
                                    (v) => setState(() => _colMat = v)),
                                const SizedBox(width: 6),
                                _colDropdown('X', _colX,
                                    (v) => setState(() => _colX = v)),
                                const SizedBox(width: 6),
                                _colDropdown('Y', _colY,
                                    (v) => setState(() => _colY = v)),
                                const SizedBox(width: 6),
                                _colDropdown('Z', _colZ,
                                    (v) => setState(() => _colZ = v)),
                                const SizedBox(width: 6),
                                _colDropdown('Code', _colCode,
                                    (v) => setState(() => _colCode = v)),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: _preview
                                      .map((r) => Text(
                                            r.join('  |  '),
                                            style: const TextStyle(
                                              fontFamily: 'monospace',
                                              fontSize: 11,
                                            ),
                                          ))
                                      .toList(),
                                ),
                              ),
                            ),
                          ],
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                                'Marquer automatiquement comme Points de repère (Recalage)'),
                            value: _markRef,
                            onChanged: (v) =>
                                setState(() => _markRef = v ?? true),
                          ),
                          FilledButton(
                            onPressed: _csvText.isEmpty ? null : _importCsv,
                            child: const Text('Importer les points'),
                          ),
                        ],
                      ),
                    ),

                    // Tab 2: DXF Underlay
                    SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FilledButton.icon(
                            onPressed: _pickAndImportDxf,
                            icon: const Icon(Icons.layers_outlined),
                            label: const Text('Importer un fichier .DXF en fond de plan'),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Opacité du fond de plan : ${(widget.controller.underlayOpacity * 100).round()}%',
                          ),
                          Slider(
                            value: widget.controller.underlayOpacity,
                            min: 0.1,
                            max: 1.0,
                            onChanged: widget.controller.setUnderlayOpacity,
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Couleur grisée (fond neutre)'),
                            value: widget.controller.underlayGreyscale,
                            onChanged: widget.controller.setUnderlayGreyscale,
                          ),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                                'Accrochage OSNAP sur sommets/extrémités DXF'),
                            value: widget.controller.osnapEnabled,
                            onChanged: widget.controller.setOsnapEnabled,
                          ),
                          const Divider(),
                          Text(
                            'Fonds de plan actifs (${widget.controller.underlays.length})',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          ...widget.controller.underlays.map(
                            (u) => ListTile(
                              dense: true,
                              title: Text(u.name),
                              subtitle: Text('${u.entities.length} entités'),
                              trailing: IconButton(
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => widget.controller
                                    .deleteUnderlay(u.id.toInt()),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (_statusMsg != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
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
      ),
    );
  }
}
