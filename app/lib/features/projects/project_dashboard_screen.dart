import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_theme.dart';
import '../../core/constants.dart';
import '../../src/rust/db/models.dart';
import '../coding/coding_manager_screen.dart';
import '../diagnostics/help_screen.dart';
import '../diagnostics/logs_screen.dart';
import '../settings/settings_screen.dart';
import 'project_hub_screen.dart';
import 'topo_project_controller.dart';
import '../hardware/disto_hardware_service.dart';

class ProjectDashboardScreen extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;
  final VoidCallback? onToggleHardwareMode;
  final AppThemeStyle themeStyle;
  final VoidCallback onToggleTheme;

  const ProjectDashboardScreen({
    super.key,
    required this.controller,
    required this.hardware,
    this.onToggleHardwareMode,
    required this.themeStyle,
    required this.onToggleTheme,
  });

  @override
  State<ProjectDashboardScreen> createState() => _ProjectDashboardScreenState();
}

class _ProjectDashboardScreenState extends State<ProjectDashboardScreen> {
  String _search = '';
  String? _typeFilter;

  Color _typeColor(String type) {
    return switch (type) {
      'PLAN_2D' => const Color(0xFF1E88E5),
      'FACADE' => const Color(0xFFFB8C00),
      'RELEVE_3D' => const Color(0xFF8E24AA),
      _ => const Color(0xFF2E7D32),
    };
  }

  String _typeLabel(String type) {
    for (final (code, label) in AppConstants.projectTypes) {
      if (code == type) return label;
    }
    return type;
  }

  Future<void> _showNewProjectWizard() async {
    final nameCtrl = TextEditingController();
    final clientCtrl = TextEditingController();
    final addressCtrl = TextEditingController();
    final refCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    String selectedType = 'COMPLET';

    final created = await showDialog<NewProjectInput>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Nouveau Projet'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Type de projet',
                    style: Theme.of(ctx).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: AppConstants.projectTypes.map((entry) {
                      final (code, label) = entry;
                      final selected = selectedType == code;
                      return ChoiceChip(
                        label: Text(label),
                        selected: selected,
                        onSelected: (_) =>
                            setDialogState(() => selectedType = code),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Nom du projet *',
                      hintText: 'Ex: Villa Martin — Relevé complet',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: clientCtrl,
                          decoration: const InputDecoration(labelText: 'Client'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: refCtrl,
                          decoration:
                              const InputDecoration(labelText: 'Référence'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: addressCtrl,
                    decoration: const InputDecoration(labelText: 'Adresse'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 3,
                    decoration:
                        const InputDecoration(labelText: 'Notes initiales'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) return;
                Navigator.pop(
                  ctx,
                  NewProjectInput(
                    name: nameCtrl.text.trim(),
                    projectType: selectedType,
                    clientName: clientCtrl.text.trim(),
                    address: addressCtrl.text.trim(),
                    notes: notesCtrl.text.trim(),
                    referenceCode: refCtrl.text.trim(),
                  ),
                );
              },
              child: const Text('Créer et ouvrir'),
            ),
          ],
        ),
      ),
    );

    nameCtrl.dispose();
    clientCtrl.dispose();
    addressCtrl.dispose();
    refCtrl.dispose();
    notesCtrl.dispose();

    if (created != null && mounted) {
      await widget.controller.createProject(created);
      if (mounted) {
        _openHub();
      }
    }
  }

  Future<void> _openProject(ProjectDto project) async {
    await widget.controller.openProject(project);
    if (mounted) {
      _openHub();
    }
  }

  void _openHub() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProjectHubScreen(
          controller: widget.controller,
          hardware: widget.hardware,
          onToggleHardwareMode: widget.onToggleHardwareMode,
          themeStyle: widget.themeStyle,
          onToggleTheme: widget.onToggleTheme,
        ),
      ),
    );
  }

  Future<void> _importArchive() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Importer un projet (.distocad / .zip)',
      type: FileType.custom,
      allowedExtensions: const ['distocad', 'zip'],
    );
    final path = files.singleOrNull?.path;
    if (path == null) return;
    try {
      final imported = await widget.controller.importDistocadArchive(path);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Projet "${imported.name}" importé.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erreur import archive : $e')),
        );
      }
    }
  }

  Future<void> _exportArchive(ProjectDto project) async {
    final safeName = project.name.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Exporter le projet (.distocad)',
      fileName: '$safeName.distocad',
      bytes: Uint8List(0),
    );
    final outPath = uri?.toFilePath();
    if (outPath == null || outPath.isEmpty) return;
    try {
      await widget.controller.exportDistocadArchive(project, outPath);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Archive exportée : $outPath')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erreur export archive : $e')),
        );
      }
    }
  }

  Future<void> _confirmDelete(ProjectDto project) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer le projet ?'),
        content: Text(
          'Voulez-vous supprimer "${project.name}" ainsi que tous ses plans, points, photos et notes ?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await widget.controller.deleteProject(project);
    }
  }

  String _formatDate(String iso) {
    if (iso.length >= 10) return iso.substring(0, 10);
    return iso;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        if (widget.controller.loading && !widget.controller.initialized) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        if (widget.controller.error != null && !widget.controller.initialized) {
          return Scaffold(
            body: Center(
              child: Text(
                'Erreur initialisation SQLite/Rust :\n${widget.controller.error}',
                style: const TextStyle(color: Colors.red),
              ),
            ),
          );
        }

        final filtered = widget.controller.projects.where((p) {
          final matchType = _typeFilter == null || p.projectType == _typeFilter;
          final q = _search.trim().toLowerCase();
          final matchQuery = q.isEmpty ||
              p.name.toLowerCase().contains(q) ||
              p.clientName.toLowerCase().contains(q) ||
              p.address.toLowerCase().contains(q);
          return matchType && matchQuery;
        }).toList();

        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.asset(
                    'assets/icon/distocad_logo.png',
                    width: 26,
                    height: 26,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.architecture, size: 22),
                  ),
                ),
                const SizedBox(width: 8),
                const Text('DistoCAD Pro — Projets'),
              ],
            ),
            actions: [
              TextButton.icon(
                onPressed: _importArchive,
                icon: const Icon(Icons.unarchive_outlined, size: 18),
                label: const Text('Importer .distocad'),
              ),
              TextButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        CodingManagerScreen(controller: widget.controller),
                  ),
                ),
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('Codes'),
              ),
              IconButton(
                tooltip: 'Logs & Diagnostic',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const LogsScreen()),
                ),
                icon: const Icon(Icons.terminal),
              ),
              IconButton(
                tooltip: 'Paramètres',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                ),
                icon: const Icon(Icons.settings_outlined),
              ),
              IconButton(
                tooltip: 'Aide & Documentation',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const HelpScreen()),
                ),
                icon: const Icon(Icons.help_outline),
              ),
              IconButton(
                tooltip: switch (widget.themeStyle) {
                  AppThemeStyle.dark => 'Passer en mode clair',
                  AppThemeStyle.light => 'Passer en mode Plein Soleil',
                  AppThemeStyle.sunlight => 'Passer en mode sombre',
                },
                onPressed: widget.onToggleTheme,
                icon: Icon(switch (widget.themeStyle) {
                  AppThemeStyle.dark => Icons.light_mode,
                  AppThemeStyle.light => Icons.wb_sunny,
                  AppThemeStyle.sunlight => Icons.dark_mode,
                }),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _showNewProjectWizard,
            icon: const Icon(Icons.add),
            label: const Text('Nouveau Projet'),
          ),
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 320,
                      child: TextField(
                        onChanged: (v) => setState(() => _search = v),
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search, size: 18),
                          hintText: 'Rechercher un projet, client, adresse...',
                        ),
                      ),
                    ),
                    FilterChip(
                      label: const Text('Tous'),
                      selected: _typeFilter == null,
                      onSelected: (_) => setState(() => _typeFilter = null),
                    ),
                    ...AppConstants.projectTypes.map((entry) {
                      final (code, label) = entry;
                      return FilterChip(
                        label: Text(label),
                        selected: _typeFilter == code,
                        onSelected: (_) => setState(
                          () => _typeFilter = _typeFilter == code ? null : code,
                        ),
                      );
                    }),
                  ],
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.folder_open,
                                size: 56,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurface
                                    .withValues(alpha: 0.35),
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'Aucun projet trouvé.\nCliquez sur "Nouveau Projet" pour commencer.',
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final cols = constraints.maxWidth >= 1050
                                ? 3
                                : (constraints.maxWidth >= 680 ? 2 : 1);
                            return GridView.builder(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: cols,
                                mainAxisSpacing: 12,
                                crossAxisSpacing: 12,
                                mainAxisExtent: 175,
                              ),
                              itemCount: filtered.length,
                              itemBuilder: (context, index) {
                                final p = filtered[index];
                                final badgeColor = _typeColor(p.projectType);
                                return Card(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () => _openProject(p),
                                    child: Padding(
                                      padding: const EdgeInsets.all(14),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 3,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: badgeColor
                                                      .withValues(alpha: 0.16),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  border: Border.all(
                                                    color: badgeColor
                                                        .withValues(alpha: 0.5),
                                                  ),
                                                ),
                                                child: Text(
                                                  _typeLabel(p.projectType),
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: badgeColor,
                                                  ),
                                                ),
                                              ),
                                              const Spacer(),
                                              PopupMenuButton<String>(
                                                onSelected: (action) {
                                                  if (action == 'open') {
                                                    _openProject(p);
                                                  } else if (action == 'dup') {
                                                    widget.controller
                                                        .duplicateProject(p);
                                                  } else if (action == 'exp') {
                                                    _exportArchive(p);
                                                  } else if (action == 'del') {
                                                    _confirmDelete(p);
                                                  }
                                                },
                                                itemBuilder: (_) => const [
                                                  PopupMenuItem(
                                                    value: 'open',
                                                    child: Text('Ouvrir'),
                                                  ),
                                                  PopupMenuItem(
                                                    value: 'dup',
                                                    child: Text('Dupliquer'),
                                                  ),
                                                  PopupMenuItem(
                                                    value: 'exp',
                                                    child: Text(
                                                        'Exporter (.distocad)'),
                                                  ),
                                                  PopupMenuItem(
                                                    value: 'del',
                                                    child: Text('Supprimer'),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            p.name,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          if (p.clientName.isNotEmpty)
                                            Text(
                                              'Client : ${p.clientName}',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          const Spacer(),
                                          Row(
                                            children: [
                                              const Icon(Icons.layers_outlined,
                                                  size: 14),
                                              const SizedBox(width: 4),
                                              Text(
                                                '${p.surveyCount} plans',
                                                style: const TextStyle(
                                                    fontSize: 12),
                                              ),
                                              const SizedBox(width: 12),
                                              const Icon(
                                                  Icons.photo_library_outlined,
                                                  size: 14),
                                              const SizedBox(width: 4),
                                              Text(
                                                '${p.photoCount} photos',
                                                style: const TextStyle(
                                                    fontSize: 12),
                                              ),
                                              const Spacer(),
                                              Text(
                                                _formatDate(p.updatedAt),
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodySmall,
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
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
