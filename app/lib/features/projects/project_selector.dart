import 'package:material_ui/material_ui.dart';

import '../../src/rust/db/models.dart';
import 'topo_project_controller.dart';

class ProjectSelector extends StatelessWidget {
  final TopoProjectController controller;

  const ProjectSelector({super.key, required this.controller});

  Future<void> _showNewProjectDialog(BuildContext context) async {
    final textController = TextEditingController();
    final created = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nouveau projet'),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nom du projet',
            hintText: 'Ex: Relevé Villa Dupont',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, textController.text),
            child: const Text('Créer'),
          ),
        ],
      ),
    );
    textController.dispose();
    if (created != null && created.trim().isNotEmpty) {
      await controller.createProject(created);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = controller.activeProject;
    return Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<int>(
            initialValue: active?.id.toInt(),
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Projet actif',
              prefixIcon: Icon(Icons.folder_outlined, size: 18),
            ),
            items: controller.projects
                .map(
                  (ProjectDto p) => DropdownMenuItem<int>(
                    value: p.id.toInt(),
                    child: Text(p.name, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(),
            onChanged: (id) {
              if (id == null) return;
              final found = controller.projects
                  .where((p) => p.id.toInt() == id)
                  .firstOrNull;
              if (found != null) controller.selectProject(found);
            },
          ),
        ),
        const SizedBox(width: 6),
        IconButton.outlined(
          tooltip: 'Nouveau projet',
          onPressed: () => _showNewProjectDialog(context),
          icon: const Icon(Icons.create_new_folder_outlined, size: 20),
        ),
      ],
    );
  }
}
