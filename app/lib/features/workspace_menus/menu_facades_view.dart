import 'package:material_ui/material_ui.dart';

import '../../src/rust/db/sqlite.dart';
import '../projects/topo_project_controller.dart';

class MenuFacadesView extends StatefulWidget {
  final TopoProjectController controller;
  final VoidCallback onOpenFacadeOnCanvas;

  const MenuFacadesView({
    super.key,
    required this.controller,
    required this.onOpenFacadeOnCanvas,
  });

  @override
  State<MenuFacadesView> createState() => _MenuFacadesViewState();
}

class _MenuFacadesViewState extends State<MenuFacadesView> {
  Future<void> _createFacadeDialog() async {
    final pts = widget.controller.points;
    if (pts.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Mesurez au moins 2 points avant de créer une façade.'),
        ),
      );
      return;
    }

    final nameCtrl = TextEditingController(
      text: 'Façade ${widget.controller.facades.length + 1}',
    );
    final tolCtrl = TextEditingController(text: '1.50');
    final selectedIds = <int>{};

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Nouvelle Façade'),
          content: SizedBox(
            width: 440,
            height: 400,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Nom de la façade'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: tolCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Tolérance profondeur W (± m, 0 = sans filtre)',
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Sélectionnez 2 points (axe U) ou N points (moindres carrés) : (${selectedIds.length} sél.)',
                  style: const TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: ListView.builder(
                    itemCount: pts.length,
                    itemBuilder: (_, i) {
                      final p = pts[i];
                      final id = p.observationId.toInt();
                      final sel = selectedIds.contains(id);
                      return CheckboxListTile(
                        dense: true,
                        value: sel,
                        title: Text(
                          '${p.pointNumber} ${p.code.isNotEmpty ? "[${p.code}]" : ""}',
                        ),
                        subtitle: Text(
                          'X=${p.x.toStringAsFixed(2)} Y=${p.y.toStringAsFixed(2)} Z=${p.z.toStringAsFixed(2)}',
                          style: const TextStyle(fontSize: 11),
                        ),
                        onChanged: (v) {
                          setDlg(() {
                            if (v == true) {
                              selectedIds.add(id);
                            } else {
                              selectedIds.remove(id);
                            }
                          });
                        },
                      );
                    },
                  ),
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
              onPressed: selectedIds.length >= 2
                  ? () => Navigator.pop(ctx, true)
                  : null,
              child: const Text('Créer'),
            ),
          ],
        ),
      ),
    );

    if (ok == true) {
      final tol =
          double.tryParse(tolCtrl.text.replaceAll(',', '.')) ?? 1.5;
      await widget.controller.createFacade(
        name: nameCtrl.text.trim().isEmpty ? 'Façade' : nameCtrl.text.trim(),
        pointIds: selectedIds.toList(),
        toleranceM: tol,
      );
    }
    nameCtrl.dispose();
    tolCtrl.dispose();
  }

  Future<void> _renameDialog(FacadeRecordDto fac) async {
    final ctrl = TextEditingController(text: fac.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Renommer la façade'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Nom'),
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
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      await widget.controller.renameFacade(fac.id.toInt(), ctrl.text.trim());
    }
    ctrl.dispose();
  }

  Future<void> _toleranceDialog(FacadeRecordDto fac) async {
    final ctrl =
        TextEditingController(text: fac.thicknessTolerance.toStringAsFixed(2));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Tolérance profondeur W — ${fac.name}'),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Tolérance ± W (m) (0 = afficher tous les points)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Appliquer'),
          ),
        ],
      ),
    );
    if (ok == true) {
      final v = double.tryParse(ctrl.text.replaceAll(',', '.')) ?? 1.5;
      await widget.controller.updateFacadeTolerance(fac.id.toInt(), v);
    }
    ctrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final facades = widget.controller.facades;
    final active = widget.controller.activeFacade;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Gestion Multi-Façades (${facades.length})',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                    label: const Text('Filtrer par profondeur ±W'),
                    selected: widget.controller.facadeDepthFilter,
                    onSelected: widget.controller.setFacadeDepthFilter,
                  ),
                  FilledButton.icon(
                    onPressed: _createFacadeDialog,
                    icon: const Icon(Icons.add),
                    label: const Text('Nouvelle Façade'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: facades.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.view_quilt_outlined, size: 52),
                        const SizedBox(height: 8),
                        const Text(
                          'Aucune façade définie dans ce relevé.\nCréez Façade Nord, Façade Sud, Pignon...',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _createFacadeDialog,
                          icon: const Icon(Icons.add),
                          label: const Text('Créer une façade'),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    itemCount: facades.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (ctx, i) {
                      final f = facades[i];
                      final isActive = active?.id == f.id;
                      return Card(
                        color: isActive
                            ? Theme.of(context)
                                .colorScheme
                                .primaryContainer
                                .withValues(alpha: 0.35)
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    isActive
                                        ? Icons.check_circle
                                        : Icons.view_quilt_outlined,
                                    color: isActive ? Colors.greenAccent : null,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      f.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 15,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Origine (${f.originX.toStringAsFixed(2)}, ${f.originY.toStringAsFixed(2)}) • Tolérance W : ±${f.thicknessTolerance.toStringAsFixed(2)} m',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  FilledButton.tonalIcon(
                                    onPressed: () async {
                                      await widget.controller.selectFacade(f);
                                      widget.onOpenFacadeOnCanvas();
                                    },
                                    icon: const Icon(Icons.visibility_outlined,
                                        size: 16),
                                    label: const Text('Afficher'),
                                  ),
                                  IconButton(
                                    tooltip: 'Tolérance W',
                                    icon: const Icon(Icons.tune),
                                    onPressed: () => _toleranceDialog(f),
                                  ),
                                  IconButton(
                                    tooltip: 'Renommer',
                                    icon: const Icon(Icons.edit_outlined),
                                    onPressed: () => _renameDialog(f),
                                  ),
                                  IconButton(
                                    tooltip: 'Supprimer',
                                    icon: const Icon(Icons.delete_outline,
                                        color: Colors.redAccent),
                                    onPressed: () => widget.controller
                                        .deleteFacade(f.id.toInt()),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
