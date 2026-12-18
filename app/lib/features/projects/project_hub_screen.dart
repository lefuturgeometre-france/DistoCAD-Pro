import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/app_theme.dart';
import '../../core/constants.dart';
import '../../src/rust/db/models.dart';
import '../hardware/disto_hardware_service.dart';
import '../measurement/workspace_screen.dart';
import '../stations/station_report_dialog.dart';
import 'topo_project_controller.dart';

class ProjectHubScreen extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;
  final VoidCallback? onToggleHardwareMode;
  final AppThemeStyle themeStyle;
  final VoidCallback onToggleTheme;

  const ProjectHubScreen({
    super.key,
    required this.controller,
    required this.hardware,
    this.onToggleHardwareMode,
    required this.themeStyle,
    required this.onToggleTheme,
  });

  @override
  State<ProjectHubScreen> createState() => _ProjectHubScreenState();
}

class _ProjectHubScreenState extends State<ProjectHubScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final _imagePicker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _addSurveyDialog() async {
    final nameCtrl = TextEditingController();
    String selectedMode = 'PLAN';

    final res = await showDialog<(String, String)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Ajouter un plan / relevé'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Nom du plan / relevé',
                  hintText: 'Ex: RDC, Façade Nord, Terrain...',
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                children: AppConstants.surveyModes.map((entry) {
                  final (mode, label) = entry;
                  return ChoiceChip(
                    label: Text(label),
                    selected: selectedMode == mode,
                    onSelected: (_) =>
                        setDialogState(() => selectedMode = mode),
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () {
                if (nameCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx, (nameCtrl.text.trim(), selectedMode));
              },
              child: const Text('Créer'),
            ),
          ],
        ),
      ),
    );
    nameCtrl.dispose();

    if (res != null) {
      await widget.controller.createSurvey(res.$1, res.$2);
    }
  }

  Future<void> _openSurvey(SurveyDto survey) async {
    await widget.controller.openSurvey(survey);
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WorkspaceScreen(
          controller: widget.controller,
          hardware: widget.hardware,
          onToggleHardwareMode: widget.onToggleHardwareMode,
          themeStyle: widget.themeStyle,
          onToggleTheme: widget.onToggleTheme,
        ),
      ),
    );
  }

  Future<String?> _askCaption({String initial = ''}) async {
    final ctrl = TextEditingController(text: initial);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Légende de la photo'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Légende (optionnel)',
            hintText: 'Ex: Façade Sud, Fissure angle...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('Ignorer'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  Future<void> _takePhotoMobile() async {
    final picked = await _imagePicker.pickImage(source: ImageSource.camera);
    if (picked == null || !mounted) return;
    final caption = await _askCaption() ?? '';
    await widget.controller.importPhotoFromPath(picked.path, caption);
  }

  Future<void> _importPhotoFile() async {
    final result = await FilePicker.pickFiles(
      type: FileType.image,
    );
    final path = result.singleOrNull?.path;
    if (path == null || !mounted) return;
    final caption = await _askCaption() ?? '';
    await widget.controller.importPhotoFromPath(path, caption);
  }

  Future<void> _editProjectInfoDialog(ProjectDto project) async {
    final nameCtrl = TextEditingController(text: project.name);
    final clientCtrl = TextEditingController(text: project.clientName);
    final addressCtrl = TextEditingController(text: project.address);
    final refCtrl = TextEditingController(text: project.referenceCode);
    final notesCtrl = TextEditingController(text: project.notes);
    String type = project.projectType;

    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Modifier les infos projet'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: type,
                    decoration: const InputDecoration(labelText: 'Type'),
                    items: AppConstants.projectTypes
                        .map(
                          (e) => DropdownMenuItem(
                            value: e.$1,
                            child: Text(e.$2),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setDialogState(() => type = v);
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Nom'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: clientCtrl,
                    decoration: const InputDecoration(labelText: 'Client'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: addressCtrl,
                    decoration: const InputDecoration(labelText: 'Adresse'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: refCtrl,
                    decoration: const InputDecoration(labelText: 'Référence'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: notesCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Notes'),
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

    if (save == true) {
      await widget.controller.updateProjectInfo(
        name: nameCtrl.text,
        projectType: type,
        clientName: clientCtrl.text,
        address: addressCtrl.text,
        notes: notesCtrl.text,
        referenceCode: refCtrl.text,
      );
    }

    nameCtrl.dispose();
    clientCtrl.dispose();
    addressCtrl.dispose();
    refCtrl.dispose();
    notesCtrl.dispose();
  }

  Future<void> _noteDialog({ProjectNoteDto? existing}) async {
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final contentCtrl = TextEditingController(text: existing?.content ?? '');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Nouvelle note' : 'Modifier la note'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Titre'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: contentCtrl,
                maxLines: 4,
                decoration: const InputDecoration(labelText: 'Contenu'),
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
    );

    if (ok == true && titleCtrl.text.trim().isNotEmpty) {
      if (existing == null) {
        await widget.controller.addNote(titleCtrl.text, contentCtrl.text);
      } else {
        await widget.controller.updateNote(
          existing.id.toInt(),
          titleCtrl.text,
          contentCtrl.text,
        );
      }
    }
    titleCtrl.dispose();
    contentCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final project = widget.controller.activeProject;
        if (project == null) {
          return const Scaffold(
            body: Center(child: Text('Aucun projet sélectionné.')),
          );
        }

        final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);

        return Scaffold(
          appBar: AppBar(
            title: Text(project.name),
            bottom: TabBar(
              controller: _tabController,
              tabs: const [
                Tab(icon: Icon(Icons.layers), text: 'Plans & Relevés'),
                Tab(icon: Icon(Icons.photo_library), text: 'Photos'),
                Tab(icon: Icon(Icons.note_alt), text: 'Infos & Notes'),
              ],
            ),
          ),
          body: TabBarView(
            controller: _tabController,
            children: [
              // Tab 1: Plans & Relevés
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Plans et relevés (${widget.controller.surveys.length})',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const Spacer(),
                        FilledButton.icon(
                          onPressed: _addSurveyDialog,
                          icon: const Icon(Icons.add),
                          label: const Text('Ajouter un plan / relevé'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.separated(
                        itemCount: widget.controller.surveys.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, idx) {
                          final s = widget.controller.surveys[idx];
                          return Card(
                            child: ListTile(
                              leading: const Icon(Icons.architecture),
                              title: Text(s.name),
                              subtitle: Text(
                                'Mode : ${s.mode} • ${s.pointCount} points',
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.assessment_outlined),
                                    tooltip: 'Rapport Écarts Stations',
                                    onPressed: () => showDialog(
                                      context: context,
                                      builder: (_) => StationReportDialog(
                                        controller: widget.controller,
                                        surveyIdOverride: s.id.toInt(),
                                        surveyNameOverride: s.name,
                                      ),
                                    ),
                                  ),
                                  if (widget.controller.surveys.length > 1)
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline),
                                      tooltip: 'Supprimer',
                                      onPressed: () =>
                                          widget.controller.deleteSurvey(s),
                                    ),
                                  const Icon(Icons.chevron_right),
                                ],
                              ),
                              onTap: () => _openSurvey(s),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),

              // Tab 2: Photos
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (isMobile)
                          FilledButton.icon(
                            onPressed: _takePhotoMobile,
                            icon: const Icon(Icons.camera_alt),
                            label: const Text('Prendre une photo'),
                          ),
                        FilledButton.tonalIcon(
                          onPressed: _importPhotoFile,
                          icon: const Icon(Icons.add_photo_alternate),
                          label: const Text('Importer une photo'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: widget.controller.photos.isEmpty
                          ? const Center(
                              child: Text('Aucune photo enregistrée.'),
                            )
                          : GridView.builder(
                              gridDelegate:
                                  const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 240,
                                mainAxisSpacing: 10,
                                crossAxisSpacing: 10,
                                childAspectRatio: 0.9,
                              ),
                              itemCount: widget.controller.photos.length,
                              itemBuilder: (context, idx) {
                                final ph = widget.controller.photos[idx];
                                return Card(
                                  clipBehavior: Clip.antiAlias,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        child: File(ph.filePath).existsSync()
                                            ? Image.file(
                                                File(ph.filePath),
                                                fit: BoxFit.cover,
                                              )
                                            : const Icon(Icons.broken_image),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                ph.caption.isEmpty
                                                    ? 'Sans légende'
                                                    : ph.caption,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                    fontSize: 12),
                                              ),
                                            ),
                                            IconButton(
                                              tooltip: 'Renommer',
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                                size: 16,
                                              ),
                                              onPressed: () async {
                                                final next =
                                                    await _askCaption(
                                                        initial: ph.caption);
                                                if (next != null) {
                                                  await widget.controller
                                                      .renamePhoto(ph, next);
                                                }
                                              },
                                            ),
                                            IconButton(
                                              tooltip: 'Supprimer',
                                              icon: const Icon(
                                                Icons.delete_outline,
                                                size: 16,
                                              ),
                                              onPressed: () => widget.controller
                                                  .deletePhoto(ph),
                                            ),
                                          ],
                                        ),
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

              // Tab 3: Infos & Notes
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  'Informations client & chantier',
                                  style:
                                      Theme.of(context).textTheme.titleSmall,
                                ),
                                const Spacer(),
                                TextButton.icon(
                                  onPressed: () =>
                                      _editProjectInfoDialog(project),
                                  icon: const Icon(Icons.edit, size: 16),
                                  label: const Text('Modifier'),
                                ),
                              ],
                            ),
                            Text('Client : ${project.clientName.isEmpty ? "—" : project.clientName}'),
                            Text('Adresse : ${project.address.isEmpty ? "—" : project.address}'),
                            Text('Référence : ${project.referenceCode.isEmpty ? "—" : project.referenceCode}'),
                            if (project.notes.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text('Notes : ${project.notes}'),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Text(
                          'Carnet de notes (${widget.controller.notes.length})',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const Spacer(),
                        FilledButton.icon(
                          onPressed: () => _noteDialog(),
                          icon: const Icon(Icons.note_add),
                          label: const Text('Ajouter une note'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ListView.separated(
                        itemCount: widget.controller.notes.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, idx) {
                          final n = widget.controller.notes[idx];
                          return Card(
                            child: ListTile(
                              title: Text(n.title),
                              subtitle: Text(n.content),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.edit_outlined),
                                    onPressed: () => _noteDialog(existing: n),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () => widget.controller
                                        .deleteNote(n.id.toInt()),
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
              ),
            ],
          ),
        );
      },
    );
  }
}
