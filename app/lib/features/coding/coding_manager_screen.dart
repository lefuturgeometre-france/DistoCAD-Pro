import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/topo_api.dart' as rust_api;
import '../../src/rust/coding/parser.dart';
import '../../src/rust/db/models.dart';
import '../projects/topo_project_controller.dart';

class CodingManagerScreen extends StatefulWidget {
  final TopoProjectController controller;

  const CodingManagerScreen({super.key, required this.controller});

  @override
  State<CodingManagerScreen> createState() => _CodingManagerScreenState();
}

class _CodingManagerScreenState extends State<CodingManagerScreen> {
  late int _selectedProfileId;

  @override
  void initState() {
    super.initState();
    _selectedProfileId = widget.controller.activeProfileId;
    widget.controller.refreshCodingProfiles();
  }

  CodingProfileDto? get _activeProfile => widget.controller.codingProfiles
      .where((p) => p.id.toInt() == _selectedProfileId)
      .firstOrNull;

  Future<void> _editRuleDialog({CodingRuleDto? existing}) async {
    final profile = _activeProfile;
    if (profile == null) return;

    final numCtrl = TextEditingController(text: existing?.numericCode ?? '');
    final codeCtrl = TextEditingController(text: existing?.code ?? '');
    final layerCtrl = TextEditingController(text: existing?.layerName ?? '');
    final colorCtrl =
        TextEditingController(text: existing?.colorHex ?? '#EF5350');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    String sym = existing?.symbolType ?? 'none';
    String lineType = existing?.lineType ?? 'CONTINUOUS';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Nouveau code' : 'Modifier ${existing.code}'),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: numCtrl,
                          decoration:
                              const InputDecoration(labelText: 'N° (2 chiffres)'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: codeCtrl,
                          decoration: const InputDecoration(labelText: 'Nom / Code'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: layerCtrl,
                    decoration: const InputDecoration(labelText: 'Calque'),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: colorCtrl,
                          decoration:
                              const InputDecoration(labelText: 'Couleur (#HEX)'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: lineType,
                          decoration:
                              const InputDecoration(labelText: 'Type de ligne'),
                          items: const [
                            DropdownMenuItem(
                                value: 'CONTINUOUS', child: Text('Continu')),
                            DropdownMenuItem(
                                value: 'DASHED', child: Text('Tirets')),
                          ],
                          onChanged: (v) {
                            if (v != null) setDialogState(() => lineType = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: sym,
                    decoration: const InputDecoration(labelText: 'Symbole'),
                    items: const [
                      DropdownMenuItem(value: 'none', child: Text('Aucun')),
                      DropdownMenuItem(value: 'circle', child: Text('Cercle')),
                      DropdownMenuItem(value: 'square', child: Text('Carré')),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => sym = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: descCtrl,
                    decoration: const InputDecoration(labelText: 'Description'),
                  ),
                ],
              ),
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

    if (ok == true && codeCtrl.text.trim().isNotEmpty) {
      final newRule = CodingRuleDto(
        code: codeCtrl.text.trim().toUpperCase(),
        numericCode: numCtrl.text.trim(),
        layerName: layerCtrl.text.trim(),
        colorHex: colorCtrl.text.trim(),
        symbolType: sym,
        defaultSize: existing?.defaultSize ?? 0.5,
        description: descCtrl.text.trim(),
        lineType: lineType,
      );
      final updatedRules = List<CodingRuleDto>.from(profile.rules);
      final idx = updatedRules.indexWhere((r) => r.code == newRule.code);
      if (idx >= 0) {
        updatedRules[idx] = newRule;
      } else {
        updatedRules.add(newRule);
      }
      await widget.controller.upsertCodingProfile(
        CodingProfileDto(
          id: profile.id,
          name: profile.name,
          rules: updatedRules,
        ),
      );
    }

    numCtrl.dispose();
    codeCtrl.dispose();
    layerCtrl.dispose();
    colorCtrl.dispose();
    descCtrl.dispose();
  }

  Future<void> _exportJson() async {
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Exporter la table de codes (.json)',
      fileName: 'codes_distocad.json',
      bytes: Uint8List(0),
    );
    final path = uri?.toFilePath();
    if (path == null) return;
    final json = await rust_api.exportCodingRulesJson();
    await File(path).writeAsString(json);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Table exportée : $path')),
    );
  }

  Future<void> _importJson() async {
    final res = await FilePicker.pickFiles(type: FileType.any);
    final path = res.singleOrNull?.path;
    if (path == null) return;
    final json = await File(path).readAsString();
    final count = await rust_api.importCodingRulesJson(json: json);
    await widget.controller.refreshCodingProfiles();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$count code(s) importé(s).')),
    );
  }

  Future<void> _newProfileDialog() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nouveau profil de codification'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Nom du profil'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Créer')),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      await widget.controller.upsertCodingProfile(
        CodingProfileDto(
          id: -1,
          name: ctrl.text.trim(),
          rules: widget.controller.codingRules,
        ),
      );
    }
    ctrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final profiles = widget.controller.codingProfiles;
        final profile = _activeProfile;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Gestionnaire de Codes & Profils'),
            actions: [
              TextButton.icon(
                onPressed: _exportJson,
                icon: const Icon(Icons.upload, size: 16),
                label: const Text('Exporter .json'),
              ),
              TextButton.icon(
                onPressed: _importJson,
                icon: const Icon(Icons.download, size: 16),
                label: const Text('Importer .json'),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _editRuleDialog(),
            icon: const Icon(Icons.add),
            label: const Text('Ajouter un code'),
          ),
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: profiles
                                .any((p) => p.id.toInt() == _selectedProfileId)
                            ? _selectedProfileId
                            : 0,
                        decoration:
                            const InputDecoration(labelText: 'Profil de codification'),
                        items: profiles
                            .map((p) => DropdownMenuItem<int>(
                                  value: p.id.toInt(),
                                  child: Text('${p.name} (${p.rules.length} codes)'),
                                ))
                            .toList(),
                        onChanged: (id) async {
                          if (id == null) return;
                          setState(() => _selectedProfileId = id);
                          await widget.controller
                              .selectProjectCodingProfile(id);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: _newProfileDialog,
                      icon: const Icon(Icons.add),
                      label: const Text('Nouveau profil'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: profile == null
                      ? const Center(child: Text('Aucun profil.'))
                      : ListView.separated(
                          itemCount: profile.rules.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, idx) {
                            final r = profile.rules[idx];
                            final hex = r.colorHex.replaceAll('#', '');
                            final col = hex.length == 6
                                ? Color(int.parse('FF$hex', radix: 16))
                                : Colors.blue;
                            return ListTile(
                              leading: CircleAvatar(
                                backgroundColor: col,
                                radius: 14,
                                child: Text(
                                  r.numericCode,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              title: Text('${r.numericCode} • ${r.code} — ${r.description}'),
                              subtitle: Text(
                                  'Calque : ${r.layerName} | Ligne : ${r.lineType} | Symbole : ${r.symbolType}'),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.edit_outlined),
                                    onPressed: () =>
                                        _editRuleDialog(existing: r),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () async {
                                      final updated = List<CodingRuleDto>.from(
                                          profile.rules)
                                        ..removeAt(idx);
                                      await widget.controller
                                          .upsertCodingProfile(
                                        CodingProfileDto(
                                          id: profile.id,
                                          name: profile.name,
                                          rules: updated,
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
